# configurations/modules/misc/auto-update/sync.nix — channel synchronisation
# and system rebuild (the network/build half; state machine in
# transaction.nix).
#
# Contract (functions exported; globals set: SRC_ID, FLAKE, LOCK_HASH):
#   _check_disk_space              — _fail disk-space below cfg.minDiskGB on /nix/store
#   _check_boot_space              — WARNING only below cfg.minBootMB on /boot,
#                                    never fails the run (advisory: one
#                                    kernel+initrd copy per kept generation);
#                                    unreadable /boot → warning, continue
#   _check_internet_once         — curl cache.nixos.org + StoreDir content check
#                                  (a captive portal answers HTTP 200 with a
#                                  login page — status alone lies)
#   _check_forge_once GIT_URL    — short git ls-remote probe of the forge
#                                  actually followed (cache reachable does not
#                                  imply the forge is: partial DNS, broken
#                                  IPv6, half-back wifi at resume)
#   _wait_for_internet [MAXWAIT=600] [RETRY=10]
#                                — cache + forge loop, _fail network-offline
#   _mirror_usable GIT_URL         — 0 iff $WORKDIR/flake is a healthy clone of GIT_URL
#   _force_sync_mirror GIT_URL     — fetch --force + reset --hard + clean +
#                                    verify rev==SRC_ID and flake.lock present
#   _fresh_clone GIT_URL           — clone --depth 1 --no-tags into flake.new,
#                                    verify rev, atomic mv into place
#   _sync_channel_clone            — reuse | force-sync | fresh clone; sets
#                                    SRC_ID, FLAKE=$WORKDIR/flake; ls-remote
#                                    retried 3x/30s, then _fail
#                                    channel-resolve / flake-sync /
#                                    flake-lock-missing
#   _run_nixos_build / _install_boot_configuration / _rebuild_system
#                                — build (in-memory retry loop, pure: no profile
#                                  mutation, safe before phase applying),
#                                  boot-install (attempt-counted by the
#                                  caller via _attempt_boot_installation), nvd diff
#
# Callers must set before use: WORKDIR,
# AUTO_UPDATE_NIX_LOG_FORMAT (via _init_output).
{ cfg, repo }:

let
  channel = cfg.channel;
in
''
  # >>>BEGIN sync
  _check_disk_space() {
    local min_space_gb=${toString cfg.minDiskGB}
    local available_kb
    local available_gb

    # df -P forces one line per filesystem: long device names (LVM,
    # mapper, btrfs subvolumes) wrap in the default format, so NR==2 then
    # reads a continuation row and Available becomes 0/garbage. A failing
    # df or non-numeric output must fail closed: auto-update cannot safely
    # build without knowing the free space.
    if ! available_kb=$(df -P /nix/store 2>/dev/null | awk 'NR==2 {print $4}') \
      || [[ ! "$available_kb" =~ ^[0-9]+$ ]]; then
      _fail disk-space "unable to read free space on /nix/store"
    fi
    available_gb=$((available_kb / 1024 / 1024))

    if [ "$available_gb" -lt "$min_space_gb" ]; then
      _fail disk-space "$available_gb < $min_space_gb"
    fi

    _status INFO "Disk space OK: $available_gb GB available"
  }

  _check_boot_space() {
    # Advisory only: a low ESP must never block the run (the 850 default
    # blocked every 1G ESP with 2+ kept generations — false boot-space
    # failures, updates frozen). Below the threshold the run continues and
    # the real failure, if any, surfaces later as rebuild-boot (ENOSPC).
    # df -P keeps the row on a single line (long device names wrap in the
    # default format, NR==2 then reads garbage); a failing df means an
    # unreadable/unmounted /boot — warn and continue, never treat as 0.
    local min_space_mb=${toString cfg.minBootMB}
    local available_kb
    local available_mb

    if ! available_kb=$(df -P /boot 2>/dev/null | awk 'NR==2 {print $4}') \
      || [[ ! "$available_kb" =~ ^[0-9]+$ ]]; then
      _status WARNING "Unable to determine free space on /boot; continuing."
      return 0
    fi
    available_mb=$((available_kb / 1024))

    if [ "$available_mb" -lt "$min_space_mb" ]; then
      _status WARNING "Boot space low: $available_mb MB < $min_space_mb MB — continuing (boot install may fail with ENOSPC; prune old generations if so)."
      return 0
    fi

    _status INFO "Boot space OK: $available_mb MB available"
  }

  _check_internet_once() {
    local cache_body
    # Content-checked, not just HTTP 200: a captive portal (wifi associé
    # sans accès) answers 200 with a login page — --output /dev/null would
    # call that "online" and the very next git ls-remote would fail.
    # nix-cache-info always carries a StoreDir line; anything else is not
    # the real cache.
    if ! cache_body=$(curl \
      --connect-timeout 10 \
      --max-time 20 \
      --fail \
      --location \
      --silent \
      "https://cache.nixos.org/nix-cache-info"); then
      return 1
    fi
    [[ "$cache_body" == *"StoreDir"* ]]
  }

  _check_forge_once() {
    # Lightweight probe of the forge actually used (git protocol, not just
    # HTTP): cache.nixos.org reachable does NOT imply the channel forge is —
    # partial DNS, broken IPv6, or a half-back wifi at resume from suspend
    # all produce exactly that split.
    local git_url="$1"
    timeout \
      --signal=TERM \
      --kill-after=30s \
      30s \
      git ls-remote "$git_url" "refs/heads/${channel}" >/dev/null 2>&1
  }

  _wait_for_internet() {
    local max_wait="''${1:-${toString cfg.timeouts.internetWait}}"
    local retry_delay="''${2:-10}"
    local git_url="''${AUTO_UPDATE_GIT_URL:-${repo.gitUrl}}"
    local wait_started_at
    local internet_available=0
    local wait_elapsed

    _status INFO "Waiting for internet connectivity (max $max_wait sec)..."
    wait_started_at=$(date +%s)
    while true; do
      # Both gates in one iteration: the cache check alone goes green on a
      # captive portal or while the forge is still unreachable (wifi
      # associated without upstream at resume) — the very next git
      # ls-remote would then fail the run as channel-resolve.
      if _check_internet_once && _check_forge_once "$git_url"; then
        _status INFO "Internet connectivity is available."
        internet_available=1
        break
      fi

      wait_elapsed=$(($(date +%s) - wait_started_at))
      [ "$wait_elapsed" -ge "$max_wait" ] && break
      _status WAIT "Still no internet... waited $wait_elapsed sec"
      sleep "$retry_delay"
    done

    if [ "$internet_available" -ne 1 ]; then
      _fail network-offline
    fi
  }

  _mirror_usable() {
    local git_url="$1"

    [ -d "$WORKDIR/flake/.git" ] || return 1
    [ "$(git -C "$WORKDIR/flake" remote get-url origin 2>/dev/null || true)" = "$git_url" ] || return 1
    git -C "$WORKDIR/flake" rev-parse --verify HEAD >/dev/null 2>&1 || return 1
  }

  _force_sync_mirror() {
    local git_url="$1"

    timeout \
      --signal=TERM \
      --kill-after=1m \
      "${cfg.timeouts.fetch}" \
      git -C "$WORKDIR/flake" fetch --force --depth 1 --update-shallow --atomic --no-tags \
      origin "+refs/heads/${channel}:refs/remotes/origin/${channel}" \
      2>&1 | _filter_git_progress || return 1
    git -C "$WORKDIR/flake" reset --hard "origin/${channel}" || return 1
    git -C "$WORKDIR/flake" clean -fdx || return 1
    [ "$(git -C "$WORKDIR/flake" rev-parse HEAD)" = "$SRC_ID" ] || return 1
    [ -f "$WORKDIR/flake/flake.lock" ] || return 1
    git -C "$WORKDIR/flake" reflog expire --expire=now --all 2>/dev/null || true
    git -C "$WORKDIR/flake" gc --prune=now 2>/dev/null || true
    return 0
  }

  _fresh_clone() {
    local git_url="$1"
    local clone_tmp="$WORKDIR/flake.new"

    rm -rf -- "$clone_tmp"
    timeout \
      --signal=TERM \
      --kill-after=1m \
      "${cfg.timeouts.clone}" \
      git clone --depth 1 --no-tags --branch "${channel}" "$git_url" "$clone_tmp" \
      2>&1 | _filter_git_progress || return 1
    [ "$(git -C "$clone_tmp" rev-parse HEAD 2>/dev/null || true)" = "$SRC_ID" ] || return 1
    # Verified content only: drop the previous tree (if any), then move the
    # new one into place atomically. A crash between the two leaves no tree
    # at all, which the next run heals with a fresh clone.
    rm -rf -- "$WORKDIR/flake"
    mv -T -- "$clone_tmp" "$WORKDIR/flake"
    sync -f "$WORKDIR" || true
    return 0
  }

  _sync_channel_clone() {
    local git_url="''${AUTO_UPDATE_GIT_URL:-${repo.gitUrl}}"
    local resolve_attempt=1
    local resolve_max_attempts=3
    local resolve_retry_delay=30

    # First real forge round-trip: right after resume from suspend the wifi
    # flaps, so one ls-remote can fail seconds after the connectivity wait
    # just passed. Retry in-run before failing as channel-resolve.
    SRC_ID=""
    while true; do
      if SRC_ID=$(timeout \
        --signal=TERM \
        --kill-after=30s \
        "${cfg.timeouts.lsRemote}" \
        git ls-remote "$git_url" "refs/heads/${channel}" | cut -f1); then
        if [ -n "$SRC_ID" ]; then
          break
        fi
      else
        SRC_ID=""
      fi
      if [ "$resolve_attempt" -ge "$resolve_max_attempts" ]; then
        break
      fi
      _status WARNING "Channel resolution attempt $resolve_attempt/$resolve_max_attempts failed; retrying in $resolve_retry_delay seconds..."
      sleep "$resolve_retry_delay"
      resolve_attempt=$((resolve_attempt + 1))
    done
    [ -n "$SRC_ID" ] || _fail channel-resolve

    if [ -d "$WORKDIR/flake/.git" ] \
      && [ "$(git -C "$WORKDIR/flake" rev-parse HEAD 2>/dev/null || true)" = "$SRC_ID" ]; then
      _status INFO "Channel still at $SRC_ID, reusing previous clone."
    elif _mirror_usable "$git_url"; then
      _status INFO "Force-syncing channel @ $SRC_ID."
      if ! _force_sync_mirror "$git_url"; then
        _status WARNING "Incremental sync failed, falling back to fresh clone."
        _fresh_clone "$git_url" || _fail flake-sync
      fi
    else
      _status INFO "Cloning channel @ $SRC_ID."
      _fresh_clone "$git_url" || _fail flake-sync
    fi
    FLAKE="$WORKDIR/flake"
    [ -f "$FLAKE/flake.lock" ] || _fail flake-lock-missing
  }

  _run_nixos_build() {
    local nixos_label_env=()
    local build_attempt=1
    local build_max_attempts=${toString cfg.buildMaxAttempts}
    local build_retry_delay=${toString cfg.buildRetryDelaySeconds}
    if [ "$DEBUG_MODE" -eq 1 ]; then
      nixos_label_env=(NIXOS_LABEL=debug)
      _debug "Debug mode: generation will be labeled 'debug'"
    fi

    # In-memory retry loop (no persistent counter): a pure `build` never
    # mutates /nix/var/nix/profiles/system, so retrying before phase
    # `applying` is safe. Covers transient failures (large updates,
    # substituter hiccups, temporary nixpkgs breakage). Systematic errors
    # fail again on the next timer run with a fresher channel tree.
    while true; do
      if [ "$build_max_attempts" -gt 1 ]; then
        _status INFO "Building the new system configuration (attempt $build_attempt/$build_max_attempts)..."
      fi
      ### --no-link: without it `nixos-rebuild build` creates a `result`
      ### out-link in CWD — `/` for this systemd service — leaving /result at
      ### the filesystem root (and pinning the staged generation as a GC
      ### root). The boot action already passes --no-link internally.
      if "''${nixos_label_env[@]}" timeout \
        --signal=TERM \
        --kill-after=1m \
        "${cfg.timeouts.build}" \
        nixos-rebuild build \
        --no-link \
        --flake "$FLAKE#${cfg.configuration}" \
        --log-format "$AUTO_UPDATE_NIX_LOG_FORMAT"; then
        return 0
      fi
      if [ "$build_attempt" -ge "$build_max_attempts" ]; then
        return 1
      fi
      _status WARNING "Build attempt $build_attempt/$build_max_attempts failed; retrying in $build_retry_delay seconds..."
      sleep "$build_retry_delay"
      build_attempt=$((build_attempt + 1))
    done
  }

  _install_boot_configuration() {
    local command_status=0
    local pipeline_status="0 0"
    local nixos_label_env=()

    if [ "$DEBUG_MODE" -eq 1 ]; then
      nixos_label_env=(NIXOS_LABEL=debug)
    fi

    _status INFO "Installing the validated system as the next boot generation..."
    if "''${nixos_label_env[@]}" timeout \
      --signal=TERM \
      --kill-after=1m \
      "${cfg.timeouts.boot}" \
      nixos-rebuild boot \
      --flake "$FLAKE#${cfg.configuration}" \
      --print-build-logs \
      --log-format "$AUTO_UPDATE_NIX_LOG_FORMAT" 2>&1 | _prefix_lines INFO; then
      pipeline_status="0 0"
    else
      pipeline_status="''${PIPESTATUS[@]}"
    fi
    command_status=$(echo "$pipeline_status" | cut -d' ' -f1)
    # pipeline_status[1] is the logging-only prefix loop; its failure is
    # noise, the producer status above decides.

    if [ "$command_status" -ne 0 ]; then
      return 1
    fi
  }

  _nvd_diff_profile() {
    # Package summary between the previous profile generation and the staged
    # profile. Same generation resolution as the report-changes activation
    # hook (configurations/configs/common/system-opts/system-settings.nix):
    # the generation before `(current)` in `nix-env --list-generations`.
    # Incremental by design: if a generation was staged without rebooting,
    # only the delta since that staged generation is shown (already-notified
    # changes are not repeated). The hook's initrd/first-install guards do
    # not apply here — this service only runs on booted systems.
    local current_profile="$SYSTEM_PROFILE"
    local old_generation="" old_system="" new_system=""

    new_system=$(readlink -f "$current_profile" 2>/dev/null || true)
    if [ -z "$new_system" ]; then
      _status WARNING "Unable to resolve the staged system profile; skipping package summary."
      return 0
    fi
    old_generation=$(nix-env --list-generations -p "$current_profile" 2>/dev/null \
      | awk '/\(current\)/{print prev} {prev=$1}')
    if [ -z "$old_generation" ]; then
      _status INFO "No previous generation found; skipping package summary."
      return 0
    fi
    old_system=$(readlink -f "$current_profile-$old_generation-link" 2>/dev/null || true)
    if [ -z "$old_system" ]; then
      _status WARNING "Unable to resolve previous generation $old_generation; skipping package summary."
      return 0
    fi
    if [ "$old_system" = "$new_system" ]; then
      _status INFO "Staged profile matches the previous generation; no package changes."
      return 0
    fi

    # nvd is deliberately not wrapped in a pseudo-terminal: PTY carriage
    # returns can corrupt the persistent log when they redraw a line.
    # Its output goes through the uniform prefix (service PID everywhere).
    if [ "$INTERACTIVE_OUTPUT" -eq 1 ]; then
      nvd --color always diff "$old_system" "$new_system" 2>&1 | _prefix_lines INFO || \
        _status WARNING "Unable to display the package change summary."
    else
      nvd diff "$old_system" "$new_system" 2>&1 | _prefix_lines INFO || \
        _status WARNING "Unable to display the package change summary."
    fi
  }

  _rebuild_system() {
    # The service runs as root, so nh cannot be used: it deliberately
    # refuses root execution. Package summary comes from nvd.
    _status INFO "Validating and building the new system configuration..."
    if ! _run_nixos_build 2>&1 | _prefix_lines INFO; then
      return 1
    fi

    _set_transaction_phase "applying"
    if ! _attempt_boot_installation; then
      if _transaction_profile_advanced; then
        _preserve_transaction_for_recovery
      fi
      return 1
    fi

    _status INFO "Package changes:"
    _nvd_diff_profile
  }
  # <<<END sync
''
