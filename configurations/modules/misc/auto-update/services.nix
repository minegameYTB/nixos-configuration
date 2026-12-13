# configurations/modules/misc/auto-update/services.nix — systemd assembly
# for the auto-update services (GLF-OS services.nix style).
#
# Takes the resolved module config (cfg), repo info and toolchain handles,
# assembles the fragment scripts and declares: nixos-auto-update (+ the
# onFailure notify-failure unit), nixos-autoupdate-healthcheck, the per-user
# notify-pending unit, the timer and the logrotate rotation. default.nix
# keeps options + assertions and imports this file. Fragment contracts live
# in their own headers; each PATH block mirrors exactly what its assembled
# script uses (checked by test-shell-paths.sh).
{
  lib,
  pkgs,
  config,
  cfg,
  repo,
}:

let
  errors = import ./errors.nix { inherit lib; };
  errBash = errors.toBash { };
  output = import ./output.nix { };
  notifier = import ./notifier.nix {
    inherit (cfg) notifyIcon notifyTimeout;
    inherit pkgs;
  };
  transactionScript = import ./transaction.nix { };
  syncScript = import ./sync.nix { inherit cfg repo; };
  healthScript = import ./health.nix { inherit lib cfg; };
  debugScript = import ./debug.nix { inherit pkgs; };

  ### Single source for the service state dir (StateDirectory + scripts).
  stateDir = "nixos-auto-update";

  ### Real desktop = GNOME actually enabled, not just marker.hostProfile.
  ### Notifications are only attempted in that case (plus an active graphical
  ### session checked at runtime) — servers stay journal-only.
  hasRealDesktop = config.services.desktopManager.gnome.enable;

  ### Tight per-service envs: each service gets exactly one /bin with
  ### only the binaries it calls (see env.nix + test-shell-paths.sh).
  ### The host PATH is never inherited. Three tiers: core for the
  ### unprivileged pending service, health for the small root services
  ### (healthcheck + notify-failure), main for the updater itself.
  env = import ./env.nix { inherit pkgs config lib; };
  pathCore = [ "${env.core}/bin" ];
  pathHealth = [ "${env.health}/bin" ];
  pathMain = [ "${env.main}/bin" ];
in
{
  services.logrotate.settings.nixos-auto-update = {
    files = [ cfg.logFile ];
    frequency = "daily";
    rotate = 7;
    compress = true;
    copytruncate = true;
    missingok = true;
    notifempty = true;
  };

  systemd.services.nixos-auto-update = {
    description = "Automatic system update from channel ${cfg.channel}";

    unitConfig = {
      ### Network is mandatory (fetch channel + substituters).
      ### Order after nix-gc when both run: GC reclaims store space first
      ### (the disk-space precheck sees the real free space) and avoids
      ### GC/build I/O contention. Deliberately NOT in Wants: GC is weekly,
      ### updates are daily — pulling it in would GC on every run.
      After = [
        "network-online.target"
        "nix-gc.service"
      ];
      Wants = [ "network-online.target" ];

      ### Bootloader writes must land on the mounted ESP, never on a
      ### stale /boot dir — order after it (harmless where /boot is no
      ### separate mount: requires the parent mount instead).
      RequiresMountsFor = [ "/boot" ];

      ### Laptops: never update on battery unless requireACPower is
      ### disabled (transportables that are effectively always plugged in).
      ConditionACPower = lib.mkIf cfg.requireACPower true;
    };

    ### Detailed failures are delivered by the onFailure unit even when
    ### this service dies before notifying itself.
    onFailure = [ "nixos-auto-update-notify-failure.service" ];

    ### Low I/O + CPU priority: updates must never disturb the running system.
    ### NO mount-namespacing sandbox here (ProtectSystem/PrivateTmp/...):
    ### this service drives nix builds, and the nix sandbox needs its own
    ### user+mount namespaces — nesting it inside a systemd sandbox fails
    ### with "VFS: Mount too revealing" / "no kernel namespaces" (seen in
    ### prod). Confinement stays on: restrictive PATH + low priority +
    ### ConditionACPower. (Checked by test-shell-paths.sh: no sandbox keys.)
    serviceConfig = {
      Type = "oneshot";
      Nice = 19;
      IOSchedulingClass = "idle";
      IOSchedulingPriority = 7;
      StateDirectory = stateDir;
      ### A colliding run (manual start over a timer run) exits 75 and
      ### stays green instead of flagging the timer as failed.
      SuccessExitStatus = [ 75 ];
      ### Kill nix/nixos-rebuild children with the service on timeout.
      KillMode = "control-group";
      ### No start timeout: every phase is self-bounded via timeout(1)
      ### (fetch/clone/build/boot budgets, internet wait, GC-wait
      ### ExecStartPre, reboot countdown) — a manager default would kill
      ### long but healthy runs mid-flight.
      TimeoutStartSec = "infinity";
      ### Mirror of the nix-gc flock gate: After= cannot order against an
      ### already-active unit (same-transaction jobs only), so if a weekly
      ### GC is running when the timer fires, wait for it here (up to 2h,
      ### then fail the run). Fail-open when the unit is absent. Absolute
      ### paths: the restricted service PATH applies to ExecStartPre too.
      ExecStartPre = [
        "${pkgs.bash}/bin/bash -c 'for ((i=0; i<120; i++)); do ${config.systemd.package}/bin/systemctl is-active --quiet nix-gc.service || exit 0; ${pkgs.coreutils}/bin/sleep 60; done; exit 1'"
      ];
    };

    ### Explicit restrictive PATH (one package dir per entry, output-aware):
    ### only these directories exist for the script — nothing inherited
    ### and nothing from the host (/run/current-system is never used).
    environment = {
      AUTO_UPDATE_NOTIFY = if (cfg.notify && hasRealDesktop) then "1" else "0";
      PATH = lib.mkForce (lib.concatStringsSep ":" pathMain);
    };

    script = ''
      # >>>BEGIN main-flow
      set -euo pipefail
      WORKDIR=/var/lib/${stateDir}
      STATE_DIR="$WORKDIR"
      STATE_FILE="$WORKDIR/last-rebuild-status"
      LOG_FILE="${cfg.logFile}"
      LOCK_FILE=/run/lock/nixos-auto-update.lock
      TRANSACTION_ROOT="$WORKDIR/update-transactions"
      TRANSACTION_DIR="$TRANSACTION_ROOT/current"
      TRANSACTION_ACTIVE=0
      TRANSACTION_PRESERVE_ON_FAILURE=0
      TRANSACTION_RECOVERED=0
      TRANSACTION_AUTO_ROLLED_BACK=0
      BOOT_INSTALL_MAX_ATTEMPTS=3
      REBUILD_BOOT_TIMEOUT="${cfg.timeouts.boot}"
      DEBUG_MODE=${if cfg.debug then "1" else "0"}
      SYSTEM_PROFILE=/nix/var/nix/profiles/system
      FLAKE=""
      LAST_OK_FILE="$WORKDIR/last-ok"
      STAGED_FILE="$WORKDIR/staged-system"
      PREVIOUS_FILE="$WORKDIR/previous-system"
      INHIBITED_FILE="$WORKDIR/inhibited"
      ### Persistent refusal of the automatic reboot (allowReboot): written
      ### when a countdown is cancelled, dropped when a new generation is
      ### staged or the machine finally boots into the current one. The
      ### in-window cancel marker alone is consumed by the window, so
      ### without this file the unchanged-source path would reschedule the
      ### very reboot the user just declined.
      REBOOT_CANCELLED_FILE="$WORKDIR/reboot-cancelled"
      ### One-shot auto-rollback guard of the *previous* staged generation,
      ### dropped when a new one is staged (see the marker block below). Must
      ### be defined here: under `set -u` an unbound reference aborts the run
      ### without the ERR trap (expansion errors are not command failures), so
      ### only the EXIT trap's misleading rollback would show in the log.
      ROLLED_BACK_FILE="$WORKDIR/rolled-back"
      NOTIFIED_FILE="$WORKDIR/notified-generation"
       SRC_ID=""
       LOCK_HASH=""
       SLEEP_INHIBITOR_PID=""

      ${errBash}
      ${output.full}
      ${notifier.full}
      ${transactionScript}
      ${syncScript}
      ${debugScript}

      # >>>BEGIN reboot-needed
      _needs_reboot() {
        # Only what runs *now* counts: the kernel and PID 1 (the toplevel
        # `init` is systemd, cp'd from $systemd/lib/systemd/systemd). The
        # initrd is deliberately NOT compared: it is rebuilt by bumps that
        # change nothing at runtime — measured on hp-240 between nixpkgs
        # 4d32be5 and 66c57d8, kernel and systemd were byte-identical while
        # the initrd moved on plymouth-initrd-plugins/themes and
        # initrd-release, which fired a reboot countdown for a splash
        # screen update. initrd content only matters at the next boot, and
        # the staged generation is already the boot default. Missing
        # kernel/init means the comparison cannot be trusted, so prefer a
        # reboot over silently booting stale boot files.
        local booted="$1" new="$2" f
        for f in kernel init; do
          cmp -s "$booted/$f" "$new/$f" || return 0
        done
        return 1
      }

      _reboot_pending() {
        # Is a reboot still owed to an earlier run? True while the running
        # generation differs from the profile one in kernel/init —
        # i.e. a staged update whose countdown never reached
        # `systemctl reboot` (suspend froze it, the service was stopped,
        # the machine was powered off mid-window). Derived from the live
        # symlinks, never from a marker, so a completed reboot clears it
        # by itself.
        local booted new
        booted=$(readlink -f "''${AUTO_UPDATE_BOOTED_SYSTEM:-/run/booted-system}") || return 1
        new=$(readlink -f "''${AUTO_UPDATE_SYSTEM_PROFILE:-/nix/var/nix/profiles/system}") || return 1
        ### Both ends must be real generations: readlink -f succeeds on a
        ### missing leaf, and a vanished profile must never read as
        ### "reboot pending" (a machine could then reboot on every run).
        [ -d "$booted" ] && [ -d "$new" ] || return 1
        [ "$booted" != "$new" ] || return 1
        _needs_reboot "$booted" "$new"
      }
      # <<<END reboot-needed

      # >>>BEGIN reboot-countdown
      _await_reboot_window() {
        # Countdown before an automatic reboot (allowReboot): sleeps
        # $1 minutes in 1-minute slices so a cancel marker ($2)
        # is honoured promptly. Returns 0 when the window expires
        # (reboot), 1 when cancelled (marker consumed). Only markers
        # created at/after $3 (window start epoch) count: stale ones
        # (forgotten manual touch, late notification clicks) are
        # dropped. Callers timestamp $3 before announcing the
        # deadline, so nothing created afterwards can be missed.
        local delay_min="$1" cancel_file="$2" window_start="$3"
        local waited=0 marker_mtime
        # No cleanup up front: a marker touched between the deadline
        # announcement and this loop must still qualify (its mtime is
        # >= window_start). Found markers are consumed below whether
        # honoured or stale, so nothing accumulates.
        _status INFO "Automatic reboot in $delay_min min (touch $cancel_file to cancel the automatic reboot)."
        while (( waited < delay_min )); do
          sleep 60
          waited=$((waited + 1))
          if [[ -f "$cancel_file" ]]; then
            marker_mtime=$(stat -c %Y "$cancel_file" 2>/dev/null || echo 0)
            rm -f -- "$cancel_file"
            if (( marker_mtime >= window_start )); then
              return 1
            fi
          fi
        done
        return 0
      }

      # TTY broadcast for CLI sessions (notify-send only reaches
      # graphical ones): best-effort, never fails the run.
      _wall_tty() {
        wall "$1" 2>/dev/null || _status WARNING "Unable to broadcast to logged-in terminals."
      }

      _run_reboot_countdown() {
        # Announce the deadline, wait out the postponable window, then
        # reboot into the staged generation — or record the refusal so a
        # later run never reschedules a reboot the user already declined.
        # Defined up here, outside the staging branch: the
        # unchanged-source path calls it too when a previous countdown
        # was interrupted before it could reboot (2026-11-15 hp-240:
        # suspend froze the window for 10 h, then a manual desktop
        # reboot killed the run — nothing ever retried it).
        REBOOT_CANCEL_FILE="$WORKDIR/cancel-reboot"
        REBOOT_WAITER_PIDS="$WORKDIR/reboot-waiter-pids"
        # Timestamped before any announcement: a marker touched from
        # the moment the deadline is known always qualifies.
        REBOOT_WINDOW_START=$(date +%s)
        # One text per channel (desktop notice, TTY wall, action
        # buttons): same wording everywhere, resolved once.
        REBOOT_TITLE_FR="Mise à jour NixOS — Redémarrage dans ${toString cfg.rebootDelayMinutes} min"
        REBOOT_MSG_FR="Nouveau noyau ou init. Redémarrage automatique dans ${toString cfg.rebootDelayMinutes} minutes — pour annuler le redémarrage automatique : cliquer « Ne pas redémarrer maintenant », ou sudo touch $REBOOT_CANCEL_FILE, puis redémarrez manuellement quand vous êtes prêt."
        REBOOT_TITLE_EN="NixOS Update — Rebooting in ${toString cfg.rebootDelayMinutes} min"
        REBOOT_MSG_EN="New kernel/init. Automatic reboot in ${toString cfg.rebootDelayMinutes} minutes — to cancel the automatic reboot: click “Don't reboot now”, or sudo touch $REBOOT_CANCEL_FILE, then reboot manually when ready."
        # Exactly ONE desktop notice for the deadline: the interactive
        # one (with the "Ne pas redémarrer maintenant" button) when a graphical
        # session is live, otherwise the actionless one so headless runs
        # still queue it for the next login. Sending both is what made
        # the deadline pop up twice in the same session — the same title
        # and body, once with and once without the button.
        if _notify_reboot_with_actions "$REBOOT_CANCEL_FILE" "$REBOOT_WAITER_PIDS" \
          "$REBOOT_TITLE_FR" "$REBOOT_MSG_FR" "$REBOOT_TITLE_EN" "$REBOOT_MSG_EN"; then
          _status INFO "Reboot deadline notified with a cancel button."
        else
          _notify_or_queue "$REBOOT_TITLE_FR" "$REBOOT_MSG_FR" "$REBOOT_TITLE_EN" "$REBOOT_MSG_EN" "critical"
        fi
        _wall_tty "NixOS update: automatic reboot in ${toString cfg.rebootDelayMinutes} min (kernel/init change). To cancel the automatic reboot: sudo touch $REBOOT_CANCEL_FILE, then reboot manually when ready. / Mise à jour NixOS : redémarrage automatique dans ${toString cfg.rebootDelayMinutes} min (noyau/init). Pour annuler le redémarrage automatique : sudo touch $REBOOT_CANCEL_FILE, puis redémarrez manuellement."
        if _await_reboot_window ${toString cfg.rebootDelayMinutes} "$REBOOT_CANCEL_FILE" "$REBOOT_WINDOW_START"; then
          _status WARNING "Reboot countdown expired, rebooting into the staged generation."
          _notify_or_queue \
            "Mise à jour NixOS — Redémarrage imminent" \
            "Le système redémarre maintenant sur la nouvelle génération." \
            "NixOS Update — Rebooting now" \
            "Rebooting into the new generation now." \
            "critical"
          _wall_tty "NixOS update: rebooting into the new generation now. / Mise à jour NixOS : redémarrage immédiat sur la nouvelle génération."
          systemctl reboot
        else
          ### Explicit refusal: persist it across runs (the in-window
          ### marker is consumed by the window itself), otherwise the
          ### unchanged-source path would reschedule the very reboot the
          ### user just declined. Dropped as soon as a new generation is
          ### staged or the machine boots into the current one.
          _write_marker "$REBOOT_CANCELLED_FILE" "$(date -Is)"
          _status INFO "Automatic reboot cancelled and recorded in $REBOOT_CANCELLED_FILE."
          _notify_or_queue \
            "Mise à jour NixOS — Redémarrage automatique annulé" \
            "Le redémarrage automatique est annulé. Redémarrez manuellement pour activer la génération staged." \
            "NixOS Update — Automatic reboot cancelled" \
            "The automatic reboot was cancelled. Reboot manually to activate the staged generation." \
            "normal"
          _wall_tty "NixOS update: automatic reboot cancelled, reboot manually when ready. / Mise à jour NixOS : redémarrage automatique annulé, redémarrez manuellement quand vous êtes prêt."
        fi
        ### Reboot waiters only live for the window: reap them so a late
        ### click cannot touch the marker afterwards (the mtime guard
        ### would ignore it anyway). Stragglers also die with the
        ### service (control-group).
        if [[ -f "$REBOOT_WAITER_PIDS" ]]; then
          while IFS= read -r reboot_waiter_pid || [ -n "$reboot_waiter_pid" ]; do
            kill "$reboot_waiter_pid" 2>/dev/null || true
          done < "$REBOOT_WAITER_PIDS"
          rm -f -- "$REBOOT_WAITER_PIDS"
        fi
      }
      # <<<END reboot-countdown

      ### Anti-spam state for note_once (see notifier.nix): each generation
      ### notifies at most once.
      last_notified=""

      _init_output
      _init_notifier
      NOTIFICATIONS_ENABLED="$AUTO_UPDATE_NOTIFY"
      _handle_debug_mode
      _debug "FLAKE=$FLAKE CONFIG=${cfg.configuration} DEBUG=$DEBUG_MODE NOTIFY=$AUTO_UPDATE_NOTIFY"

      last_notified=$(cat "$NOTIFIED_FILE" 2>/dev/null || true)
      last_ok=$(cat "$LAST_OK_FILE" 2>/dev/null || true)
      _debug "last_ok=$last_ok last_notified=$last_notified"

      ### Healthcheck inhibit: a failed post-boot validation blocks further
      ### auto-updates until a human clears $WORKDIR/inhibited explicitly.
      if [[ -f "$INHIBITED_FILE" ]]; then
        _debug "INHIBIT active: $(cat "$INHIBITED_FILE")"
        _status WARNING "auto-update inhibited ($(head -n1 "$INHIBITED_FILE"), clear $INHIBITED_FILE to resume)"
        exit 0
      fi
      _debug "No inhibit file, proceeding"

      _acquire_lock
      mkdir -p "$STATE_DIR"
      touch "$LOG_FILE" 2>/dev/null || true
      STATUS_LOGGING_ENABLED=1
       _install_transaction_traps
       ### Sleep/lid inhibitor right after the traps (and the run lock
       ### above): a machine woken for its check must not suspend again
       ### during the connectivity wait or mid-build, and a lid close must
       ### not suspend it while it waits for the reboot countdown to
       ### expire. Held for the whole run (see _acquire_sleep_inhibitor)
       ### and released in _cleanup, so every exit path stays covered.
       if ${lib.boolToString cfg.inhibitSleep}; then
         _acquire_sleep_inhibitor
       fi
       _debug "Lock acquired, traps installed"

      if ! _write_state "running|$(date -Is)|update-interrupted|pending"; then
        rm -f -- "$STATE_FILE"
        _status ERROR "Unable to initialize the update state."
        exit 1
      fi

      _status INFO "===== NixOS update started at $(date -Is) ====="
      _debug "DEBUG_MODE=$DEBUG_MODE FLAKE=$FLAKE CONFIG=${cfg.configuration}"
      _debug "STAGED=$STAGED_FILE PREVIOUS=$PREVIOUS_FILE LAST_OK=$LAST_OK_FILE"
      _debug "TRANSACTION_ROOT=$TRANSACTION_ROOT"

      _begin_transaction

      if [[ "$TRANSACTION_AUTO_ROLLED_BACK" -eq 1 ]]; then
        _debug "AUTO_ROLLED_BACK=1, failing"
        _fail boot-recovery-rolled-back
      fi
      if [[ "$TRANSACTION_RECOVERED" -eq 1 ]]; then
        _debug "RECOVERED=1, recovery succeeded — notifying and exiting"
        _write_state "ok|$(date -Is)||none"
        _notify_or_queue \
          "Mise à jour NixOS — Reprise réussie" \
          "L’installation interrompue a été reprise avec succès. La nouvelle génération sera utilisée au prochain démarrage." \
          "NixOS Update — Recovery successful" \
          "The interrupted installation resumed successfully. The new generation will be used on the next boot." \
          "normal"
        exit 0
      fi

      _check_disk_space
      _check_boot_space
      _wait_for_internet

      ### --- channel: force-sync the machine-owned mirror clone. ---
      ### The mirror is disposable cache, so fetch --force + reset --hard
      ### follows channel force-pushes (soak advances, phase jumps). Tags
      ### are unwanted update ballast: --no-tags everywhere.
      _debug "Syncing channel clone"
      _sync_channel_clone

      LOCK_HASH=$(sha256sum "$FLAKE/flake.lock" | cut -d' ' -f1) || _fail flake-lock-missing "$FLAKE"
      _debug "SRC_ID=$SRC_ID LOCK_HASH=$LOCK_HASH"

      ### Smart state: (source-id, lock-hash) of the last fully successful
      ### run. Identical state → nothing changed upstream: skip update AND
      ### rebuild (no generation spam; the channel sync above already ran).
      if [[ -n "$last_ok" && "$last_ok" == "$SRC_ID $LOCK_HASH" ]]; then
        _debug "Unchanged since last run, skipping"
        _status INFO "Source and inputs unchanged since last successful run, skipping."
        ### Close the transaction opened for this run: it did no work. Without
        ### this commit, the EXIT trap treats it as unfinished and logs a
        ### misleading rollback after every unchanged run.
        _commit_transaction
        ### A reboot owed to an earlier run may still be pending: the
        ### previous countdown was interrupted (suspend froze it, the
        ### service was stopped, the machine was powered off mid-window).
        ### This skip path is the only one that runs again once the source
        ### stops changing, so it is also the only place that can retry —
        ### without it the staged generation would sit forever behind a
        ### one-shot notification (2026-11-15 hp-240 incident).
        if _reboot_pending; then
          if ${lib.boolToString cfg.allowReboot}; then
            if [ -f "$REBOOT_CANCELLED_FILE" ]; then
              _status INFO "Reboot into the staged generation was declined earlier; not rescheduling (delete $REBOOT_CANCELLED_FILE to resume)."
            else
              _status WARNING "Staged generation still requires a reboot — rescheduling the automatic reboot countdown."
              _run_reboot_countdown
            fi
          fi
        else
          ### Nothing left to reboot into: drop a stale refusal so it can
          ### never suppress a future, unrelated countdown.
          rm -f -- "$REBOOT_CANCELLED_FILE"
        fi
        exit 0
      fi
      _debug "Source or inputs changed, proceeding to rebuild"

      _status INFO "Rebuilding ${cfg.configuration} (boot, no immediate activation)."
      ### Store-resolved wrapper (system build handle, carries the repo's
      ### flake wrapper): no host dependency, and the explicit --flake
      ### bypasses its auto-injection.
      if ! _rebuild_system; then
        _fail rebuild-boot
      fi

      NEW_SYSTEM=$(readlink -f /nix/var/nix/profiles/system)
      BOOTED_SYSTEM=$(readlink -f /run/booted-system)
      if [[ "$NEW_SYSTEM" == "$BOOTED_SYSTEM" ]]; then
        rm -f "$STAGED_FILE" "$PREVIOUS_FILE"
        ### Running the current profile: any earlier reboot refusal refers
        ### to a reboot that is no longer owed.
        rm -f -- "$REBOOT_CANCELLED_FILE"
        _write_marker "$LAST_OK_FILE" "$SRC_ID $LOCK_HASH"
        _commit_transaction
        note_once "$NEW_SYSTEM" \
          "Mise à jour NixOS — Déjà à jour" \
          "La génération en cours est la plus récente." \
          "NixOS Update — Already up to date" \
          "The running generation is current." \
          "normal"
        exit 0
      fi

      NEEDS_REBOOT=0
      if _needs_reboot "$BOOTED_SYSTEM" "$NEW_SYSTEM"; then
        NEEDS_REBOOT=1
      fi

      ### Record both ends for post-boot validation (healthcheck) and then
      ### last-ok, all atomically and all BEFORE committing the transaction:
      ### a crash after any marker leaves last-ok behind, so the next run
      ### redoes everything idempotently. Never commit first: that used to
      ### leave a bootable generation with no staged file, invisible to the
      ### healthcheck, when the process died between commit and markers.
      ### Staged target first, then the healthy pre-update generation.
      ### A new staging re-arms auto-rollback: the one-shot guard belongs
      ### to the previous staged generation, not to this one.
      rm -f "$ROLLED_BACK_FILE"
      ### A fresh staging supersedes any refusal recorded for the previous
      ### generation: the new countdown starts with a clean slate.
      rm -f -- "$REBOOT_CANCELLED_FILE"
      _write_marker "$PREVIOUS_FILE" "$BOOTED_SYSTEM"
      _write_marker "$STAGED_FILE" "$NEW_SYSTEM"
      _write_marker "$LAST_OK_FILE" "$SRC_ID $LOCK_HASH"
      _commit_transaction

      ### The sleep/lid inhibitor deliberately stays held until the run
       ### exits: releasing it before the reboot countdown below would let
       ### GNOME suspend an idle machine — `sleep` follows the monotonic
       ### clock, so the countdown would freeze and the automatic reboot
       ### of a machine woken for its check would stall indefinitely.
       ### _cleanup releases on every exit path.

       if (( NEEDS_REBOOT )); then
        if ${lib.boolToString cfg.allowReboot}; then
          _run_reboot_countdown
        else
          note_once "$NEW_SYSTEM" \
            "Mise à jour NixOS — Redémarrage requis" \
            "Nouvelle génération staged, redémarrez pour l’activer." \
            "NixOS Update — Reboot required" \
            "New generation staged, reboot to activate." \
            "normal"
        fi
      else
        note_once "$NEW_SYSTEM" \
          "Mise à jour NixOS — Mise à jour staged" \
          "La nouvelle génération s’activera au prochain démarrage." \
          "NixOS Update — Update staged" \
          "New generation will activate on next boot." \
          "normal"
      fi
      # <<<END main-flow
    '';
  };

  ### GC ordering: the main service waits for nix-gc via After=, and nix-gc
  ### waits for a running update through ExecStartPre (flock on the update
  ### lock, held for the whole run — instant no-op when idle). Do NOT add
  ### After=nixos-auto-update.service here too: combined with the update's
  ### own After=nix-gc.service that is a systemd ordering cycle.
  ### On timeout the GC fails instead of collecting mid-build (weekly retry);
  ### TimeoutStartSec must exceed the flock wait since ExecStartPre counts
  ### toward start timeout (stock default is 90s). Absolute flock path: the
  ### stock nix-gc unit has no restrictive PATH of ours. Scoped to
  ### autoUpdate-enabled machines like the rest of this file.
  systemd.services.nix-gc = {
    serviceConfig = {
      ExecStartPre = [
        "+${pkgs.util-linux.bin}/bin/flock -w 10800 /run/lock/nixos-auto-update.lock -c true"
      ];
      # Keep the stock oneshot default (disabled start timeout): only the
      # flock wait above is bounded (3h); a long GC run itself must never
      # be killed for our gating.
      TimeoutStartSec = "infinity";
    };
  };

  systemd.services.nixos-auto-update-notify-failure = {
    description = "Notify users when nixos-auto-update failed unexpectedly";

    serviceConfig = {
      Type = "oneshot";
      StateDirectory = stateDir;
    };

    environment = {
      AUTO_UPDATE_NOTIFY = if (cfg.notify && hasRealDesktop) then "1" else "0";
      PATH = lib.mkForce (lib.concatStringsSep ":" pathHealth);
    };

    script = ''
      # >>>BEGIN failure-flow
      set -euo pipefail
      STATE_DIR=/var/lib/${stateDir}
      STATE_FILE="$STATE_DIR/last-rebuild-status"
      LOG_FILE="${cfg.logFile}"

      ${errBash}
      ${output.core}
      ${notifier.full}

      _init_output
      _init_notifier
      NOTIFICATIONS_ENABLED="$AUTO_UPDATE_NOTIFY"

      _notify_failure
      # <<<END failure-flow
    '';
  };

  systemd.services.nixos-autoupdate-healthcheck = lib.mkIf cfg.healthCheck.enable {
    description = "Validate staged auto-update generation after boot";

    wantedBy = [ "multi-user.target" ];

    serviceConfig = {
      Type = "oneshot";
      ### Must outlive the check budget and the boot rollback: autoRollback
      ### runs `switch-to-configuration boot` under cfg.timeouts.boot (1h
      ### default). The old check+60s killed that rollback mid-write.
      TimeoutStartSec = "2h";
      StateDirectory = stateDir;
    };

    ### Explicit restrictive PATH (hand-picked bin dirs, output-aware).
    environment = {
      AUTO_UPDATE_NOTIFY = if (cfg.notify && hasRealDesktop) then "1" else "0";
      PATH = lib.mkForce (lib.concatStringsSep ":" pathHealth);
    };

    script = ''
      # >>>BEGIN health-flow
      set -euo pipefail
      WORKDIR=/var/lib/${stateDir}
      STATE_DIR="$WORKDIR"
      STATE_FILE="$WORKDIR/last-rebuild-status"
      LOG_FILE="${cfg.logFile}"
      STAGED_FILE="$WORKDIR/staged-system"
      PREVIOUS_FILE="$WORKDIR/previous-system"
      INHIBITED_FILE="$WORKDIR/inhibited"
      ROLLED_BACK_FILE="$WORKDIR/rolled-back"
      LAST_OK_FILE="$WORKDIR/last-ok"
      REBUILD_BOOT_TIMEOUT="${cfg.timeouts.boot}"
      HEALTH_WAIT_TIMEOUT="${toString cfg.healthCheck.timeout}"
      HEALTH_WAIT_INTERVAL=5
      FAILED_UNITS_IGNORE="${lib.concatStringsSep " " cfg.healthCheck.failedUnitsIgnore}"

      ${errBash}
      ${output.core}
      ${notifier.full}
      ${transactionScript}
      ${healthScript}

      _init_output
      _init_notifier
      NOTIFICATIONS_ENABLED="$AUTO_UPDATE_NOTIFY"
      STATUS_LOGGING_ENABLED=1

      _validate_staged_boot
      # <<<END health-flow
    '';
  };

  ### Deferred delivery: shows the queued notification at next graphical
  ### login (the root services can only queue when headless). Runs unprivileged.
  systemd.user.services.nixos-auto-update-notify-pending = {
    description = "Deliver a pending NixOS update notification";
    wantedBy = [ "graphical-session.target" ];
    unitConfig = {
      StartLimitIntervalSec = 360;
      StartLimitBurst = 30;
    };
    serviceConfig = {
      Type = "oneshot";
      ExecStart = pkgs.writeShellScript "nixos-auto-update-notify-pending" ''
        set -euo pipefail
        STATE_DIR=/var/lib/${stateDir}
        ${notifier.user}
        _init_notifier
        _deliver_pending_notification
      '';
      Restart = "on-failure";
      RestartSec = "10s";
    };
    environment = {
      PATH = lib.mkForce (lib.concatStringsSep ":" pathCore);
    };
  };

  systemd.timers.nixos-auto-update = {
    description = "Timer for automatic system updates";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = cfg.startDelay;
      OnUnitInactiveSec = cfg.checkInterval;
      RandomizedDelaySec = cfg.randomizedDelay;
      Persistent = true;
      WakeSystem = cfg.wakeFromSuspend;
      Unit = "nixos-auto-update.service";
    };
  };
}
