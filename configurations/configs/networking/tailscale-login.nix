### withOperator: grant `--operator` to the graphical user (desktop
### clients whose GNOME extension drives the local CLI). Headless
### imports (gateway VM) leave it off — nobody there needs to drive
### tailscaled without sudo.
###
### motdNotice: also publish the pending login URL as a session MOTD
### (pam_motd on console/SSH login) and as a pre-login issue file
### (/run/issue.d, shown by kmscon/agetty above the login prompt). For
### headless imports, where no graphical session exists to notify:
### whoever reaches the console sees the URL to open instead of
### digging through the journal.
{
  withOperator ? false,
  motdNotice ? false,
}:

{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.tailscale;

  ### Written by the login helper while a login is pending, removed when
  ### it completes or times out. Lives in the unit's RuntimeDirectory:
  ### /run is tmpfs, so a reboot can never resurrect a stale URL.
  motdFile = "/run/tailscale-login-notify/motd";
  ### Same notice for the pre-login prompt: kmscon (--issue, on by
  ### default) and agetty display /run/issue.d/*.issue above the login
  ### prompt. Read when the prompt spawns, so a prompt already on
  ### screen picks it up at the next cycle (logout, VT switch).
  issueFile = "/run/issue.d/tailscale.issue";

  ### Flags re-applied by `tailscale set` once the node is authenticated:
  ### the NixOS `tailscaled-set` unit runs before login and may fail on an
  ### unauthenticated node, so the login helper applies them again here.
  ### `--operator` lets the graphical user drive the local CLI (GNOME
  ### extension) without sudo; target the first normal user in
  ### users.users (attrset order, i.e. alphabetical by username — there
  ### is exactly one normal user on these machines). Only granted when
  ### the import asks for it (withOperator). `extraSetFlags` carries
  ### server flags such as `--advertise-exit-node`.
  firstNormalUser = lib.findFirst (u: u.isNormalUser) null (
    lib.attrValues (lib.filterAttrs (_: u: u.isNormalUser) config.users.users)
  );
  setFlags = lib.unique (
    cfg.extraSetFlags
    ++ lib.optionals (withOperator && firstNormalUser != null) [
      "--operator=${firstNormalUser.name}"
    ]
  );

  ### Runs inside a transient systemd *user* unit: shows a clickable
  ### notification and opens the Tailscale login URL in the user's browser
  ### when clicked. Every binary is an absolute store path (a transient unit
  ### gets no service PATH); TS_* variables arrive through systemd-run.
  openLoginScript = pkgs.writeShellScript "tailscale-open-login" ''
    set -euo pipefail
    notify_send="${pkgs.libnotify}/bin/notify-send"
    xdg_open="${pkgs.xdg-utils}/bin/xdg-open"
    sleep="${pkgs.coreutils}/bin/sleep"
    # The session bus appears before GNOME Shell registers the notification
    # server at login: retry briefly instead of losing the notice.
    attempt=0
    until action=$("$notify_send" \
      -u "normal" \
      -a "Tailscale" \
      -i "network-vpn" \
      -t 0 \
      -A "default=''${TS_ACTION_LABEL:?TS_ACTION_LABEL is required}" \
      "''${TS_TITLE:?TS_TITLE is required}" \
      "''${TS_BODY:?TS_BODY is required}"); do
      attempt=$((attempt + 1))
      if [ "$attempt" -ge 15 ]; then
        exit 1
      fi
      "$sleep" 2
    done
    # -t 0: no server-side expiry — the notice stays clickable as long as
    # it has not been read (GNOME keeps notices, and RuntimeMaxSec on the
    # unit bounds the wait instead).
    [ "$action" = "default" ] || exit 0
    exec "$xdg_open" "''${TS_URL:?TS_URL is required}"
  '';

  ### First-login helper: if the node is not logged in yet, triggers the
  ### interactive login flow once, publishes the auth URL in the journal,
  ### and notifies every live graphical session (with a clickable "open"
  ### action) — retrying until a session shows up or the login completes.
  ### Once the node is authenticated, tailscaled remembers its state in
  ### /var/lib/tailscale/tailscaled.state and this is a no-op at next boot.
  loginNotifyScript = pkgs.writeShellScript "tailscale-login-notify" ''
    set -uo pipefail
    ts="${cfg.package}/bin/tailscale"
    jq="${pkgs.jq}/bin/jq"
    runuser="${pkgs.util-linux}/bin/runuser"
    systemd_run="${pkgs.systemd}/bin/systemd-run"
    notify_script="${openLoginScript}"
    notified_dir="/run/tailscale-login-notify"
    motd_file="${motdFile}"
    issue_file="${issueFile}"
    motd_notice=${if motdNotice then "1" else "0"}
    set_flags=(${lib.concatMapStringsSep " " lib.escapeShellArg setFlags})

    apply_set_flags() {
      if [ "''${#set_flags[@]}" -gt 0 ]; then
        echo "Applying: tailscale set ''${set_flags[*]}"
        if ! "$ts" set "''${set_flags[@]}"; then
          echo "WARNING: tailscale set ''${set_flags[*]} failed"
        fi
      fi
    }

    ### Session MOTD (headless imports): publish the pending login URL
    ### where the next console/SSH login will see it. The file is removed
    ### with the rest of the runtime directory contents when the helper
    ### exits (login done or timed out), so it never outlives the URL.
    write_motd() {
      [ "$motd_notice" -eq 1 ] || return 0
      {
        echo ""
        echo "Tailscale: this machine is not connected to the tailnet yet."
        echo "To connect it, open this URL in a browser:"
        echo "  $url"
        echo "(URL valid while the login request is pending, 30 min max.)"
        echo ""
      } > "$motd_file"
      ### pam_motd reads the file with the credentials of the user
      ### logging in, not root's: under this unit's UMask=0077 the file
      ### would be 0600 root and silently skipped. The URL is already in
      ### the journal; make it readable by local users.
      chmod 0644 "$motd_file"
      ### Pre-login copy for kmscon/agetty (see issueFile above)
      mkdir -p "''${issue_file%/*}"
      ### Same UMask trap as the motd file: mkdir under UMask=0077
      ### creates /run/issue.d as 0700 root, and the issue reader
      ### cannot traverse it.
      chmod 0755 "''${issue_file%/*}"
      cp "$motd_file" "$issue_file"
      chmod 0644 "$issue_file"
      ### kmscon reads issue files when the login prompt spawns, and
      ### the first prompt of the boot predates this URL. Restart the
      ### console once so the notice shows above the mire without
      ### waiting for a logout/VT cycle — but only while nobody is
      ### logged in on tty1 (a live session gets the MOTD instead,
      ### and restarting would kill it).
      if ! loginctl list-sessions --no-legend 2>/dev/null | grep -qw tty1; then
        systemctl try-restart kmsconvt@tty1.service 2>/dev/null || true
      fi
    }

    remove_motd() {
      rm -f "$motd_file" "$issue_file"
    }

    ### Per-boot dedup: don't re-notify the same session for the same URL
    ### (the directory itself is created/removed by RuntimeDirectory= —
    ### /run is read-only under ProtectSystem=strict, only its contents are
    ### writable)
    rm -rf "''${notified_dir:?}"/*
    remove_motd

    status_out="$("$ts" status --json --peers=false 2>&1)"
    state="$(printf '%s' "$status_out" | "$jq" -r '.BackendState // "NoState"' 2>/dev/null || true)"
    echo "Tailscale backend state: ''${state:-unknown}"
    if [ -z "$state" ] || [ "$state" = "unknown" ]; then
      echo "$status_out"
    fi
    ### Already authenticated: nothing to notify (state persists in /var),
    ### but re-apply the persistent tailscale set flags
    if [ "$state" = "Running" ]; then
      apply_set_flags
      exit 0
    fi

    ### Trigger the login flow in the background; it stays pending until the
    ### browser validation (or the timeout). Output (incl. the login URL) goes
    ### to the journal.
    "$ts" up --timeout=30m &
    up_pid=$!

    ### Wait for tailscaled to publish the auth URL
    url=""
    for _ in $(seq 1 45); do
      status_out="$(timeout 10 "$ts" status --json 2>&1)"
      url="$(printf '%s' "$status_out" | "$jq" -r '.AuthURL // empty' 2>/dev/null || true)"
      [ -n "$url" ] && break
      if ! kill -0 "$up_pid" 2>/dev/null; then
        up_rc=0
        wait "$up_pid" || up_rc=$?
        echo "tailscale up exited before publishing an auth URL (exit status $up_rc)"
        break
      fi
      sleep 1
    done
    if [ -z "$url" ]; then
      echo "ERROR: no Tailscale auth URL obtained — check 'systemctl status tailscaled' and the journal above"
      exit 0
    fi

    echo "Tailscale login URL: $url"
    write_motd

    ### The CLI may exit early while tailscaled keeps the auth pending
    if ! kill -0 "$up_pid" 2>/dev/null; then
      up_rc=0
      wait "$up_pid" || up_rc=$?
      echo "tailscale up CLI exited early (status $up_rc); tailscaled keeps the auth URL pending"
    fi

    ### Notify every live graphical session not notified yet this boot
    no_session_logged=0
    notify_sessions() {
      local path uid user lang title body action_label unit
      local live=0
      for path in /run/user/*; do
        [ -S "$path/bus" ] || continue
        uid="''${path#/run/user/}"
        case "$uid" in
          ""|*[!0-9]*) continue ;;
        esac
        user="$(id -nu "$uid" 2>/dev/null || true)"
        [ -n "$user" ] || continue
        ### Never notify a display-manager greeter itself (NixOS 26.11 GDM
        ### runs the greeter as gdm-greeter / gdm-greeter-N)
        case "$user" in
          gdm|gdm-*|lightdm|sddm|greeter|*greeter) continue ;;
        esac
        live=1
        [ -e "$notified_dir/$uid" ] && continue

        lang="$(timeout 10 "$runuser" -u "$user" -- env \
          XDG_RUNTIME_DIR="/run/user/$uid" \
          DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" \
          systemctl --user show-environment 2>/dev/null \
          | sed -n 's/^LANG=//p' | head -n1 || true)"
        case "''${lang:-fr}" in
          fr*)
            title="Tailscale — Connexion requise"
            body="Cliquez pour ouvrir la page de connexion Tailscale et associer cette machine au tailnet : $url"
            action_label="Ouvrir la page de connexion"
            ;;
          *)
            title="Tailscale — Login required"
            body="Click to open the Tailscale login page and add this machine to the tailnet: $url"
            action_label="Open login page"
            ;;
        esac

        unit="tailscale-login-notify-$uid-$(date +%s%N)-$$"
        if timeout 15 "$runuser" -u "$user" -- env \
          XDG_RUNTIME_DIR="/run/user/$uid" \
          DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" \
          "$systemd_run" --user --collect --unit="$unit" \
            --property=RuntimeMaxSec=3600 \
            --setenv=TS_URL="$url" \
            --setenv=TS_TITLE="$title" \
            --setenv=TS_BODY="$body" \
            --setenv=TS_ACTION_LABEL="$action_label" \
            "$notify_script"; then
          touch "$notified_dir/$uid"
          no_session_logged=0
          echo "Notified user $user (uid $uid)"
        else
          echo "WARNING: failed to spawn the notification unit for user $user (uid $uid)"
        fi
      done
      if [ "$live" -eq 0 ] && [ "$no_session_logged" -eq 0 ]; then
        echo "No graphical session to notify yet; watching..."
        no_session_logged=1
      fi
    }

    ### Keep watching for late sessions (login happens after boot) and for
    ### the login to complete — independent of the CLI process lifetime.
    deadline=$(( $(date +%s) + 1800 ))
    while true; do
      status_out="$(timeout 10 "$ts" status --json --peers=false 2>&1)"
      state="$(printf '%s' "$status_out" | "$jq" -r '.BackendState // empty' 2>/dev/null || true)"
      if [ "$state" = "Running" ]; then
        echo "Tailscale is now authenticated"
        apply_set_flags
        break
      fi
      new_url="$(printf '%s' "$status_out" | "$jq" -r '.AuthURL // empty' 2>/dev/null || true)"
      if [ -n "$new_url" ] && [ "$new_url" != "$url" ]; then
        url="$new_url"
        rm -rf "''${notified_dir:?}"/*
        no_session_logged=0
        echo "Tailscale login URL: $url"
        write_motd
      fi
      if [ "$(date +%s)" -ge "$deadline" ]; then
        echo "Timed out waiting for Tailscale authentication (30 min)"
        break
      fi
      notify_sessions
      sleep 5
    done

    if kill -0 "$up_pid" 2>/dev/null; then
      kill "$up_pid" 2>/dev/null || true
    fi
    wait "$up_pid" 2>/dev/null || true
    remove_motd
    rm -rf "''${notified_dir:?}"/*
  '';
in
{
  ### First-login helper for the interactive login flow (no auth key in the
  ### repo). Only meaningful where services.tailscale is enabled.
  systemd.services.tailscale-login-notify = lib.mkIf cfg.enable {
    description = "Notify Tailscale login URL to graphical sessions";
    after = [
      "network-online.target"
      "tailscaled.service"
    ];
    wants = [
      "network-online.target"
      "tailscaled.service"
    ];
    wantedBy = [ "multi-user.target" ];
    path = [
      pkgs.coreutils
      pkgs.util-linux
      pkgs.systemd
      pkgs.jq
      pkgs.gnused
      pkgs.gnugrep
    ];
    serviceConfig = {
      Type = "oneshot";
      ### tailscale up --timeout=30m: the unit must outlive the pending login
      TimeoutStartSec = "35min";

      ### Sandboxing
      RuntimeDirectory = "tailscale-login-notify";
      ### pam_motd (as the logging-in user) must be able to traverse
      ### this directory to reach the motd file inside.
      RuntimeDirectoryMode = "0755";
      ### NO mount-namespace sandbox here (ProtectSystem/ProtectHome/
      ### PrivateTmp/PrivateDevices/ProtectKernel*/ProtectControlGroups):
      ### the unit starts at boot BEFORE the user logs in, and /run/user/<uid>
      ### is a separate tmpfs mounted by logind at login. A private mount
      ### namespace never sees that later mount, so the session scan
      ### (/run/user/*/bus) stayed empty forever in the build-vm.
      ProtectClock = true;
      ProtectHostname = true;
      RestrictNamespaces = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      LockPersonality = true;
      MemoryDenyWriteExecute = true;
      SystemCallArchitectures = "native";
      SystemCallFilter = [ "@system-service" ];
      SystemCallErrorNumber = "EPERM";
      ### Only unix sockets (tailscaled localapi, D-Bus/systemd user bus)
      RestrictAddressFamilies = [
        "AF_UNIX"
        "AF_NETLINK"
      ];
      ### runuser needs CAP_SETUID/CAP_SETGID; the session scan needs
      ### CAP_DAC_READ_SEARCH to stat /run/user/<uid>/bus: /run/user/<uid>
      ### is mode 0700 owned by the session user, so a root process without
      ### DAC override/search silently fails [ -S .../bus ] and never sees
      ### any graphical session.
      CapabilityBoundingSet = [
        "CAP_SETUID"
        "CAP_SETGID"
        "CAP_DAC_READ_SEARCH"
      ];
      AmbientCapabilities = [ ];
      UMask = "0077";
    };
    ### `script` is types.lines: interpolate the store path of the
    ### writeShellScript derivation (same convention as ExecStart wrappers)
    script = "${loginNotifyScript}";
  };

  ### Show the pending login URL at console/SSH session start (headless
  ### imports only). pam_motd shows nothing when the file is absent,
  ### i.e. whenever no login is pending; `optional` so a missing or
  ### unreadable file can never block a login.
  security.pam.services = lib.mkIf (cfg.enable && motdNotice) (
    lib.genAttrs [ "login" "sshd" ] (service: {
      rules.session.tailscale-motd = {
        control = "optional";
        modulePath = "${pkgs.pam}/lib/security/pam_motd.so";
        args = [ "motd=${motdFile}" ];
        ### Right after pam_systemd, with the other session notices;
        ### relative order so a nixpkgs renumbering cannot collide.
        order = config.security.pam.services.${service}.rules.session.systemd.order + 10;
      };
    })
  );
}
