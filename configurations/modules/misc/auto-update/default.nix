# configurations/modules/misc/auto-update/default.nix — GLF-OS style automatic
# system updates: a machine follows the CI-composed *buffer* branch and stages
# new generations with `nixos-rebuild boot` (no immediate activation).
#
# Layout (one concern per file, contracts in each header):
#   errors.nix      — CODE -> FR/EN catalogue + _err_lookup generator
#   output.nix      — { core, render, full }: _status, logging, git filter
#   notifier.nix    — { user, full }: queue/deliver/notify/failure (bilingual)
#   transaction.nix — state machine: lock, traps, phases, recovery, _fail
#   sync.nix        — channel force-sync, flake inputs, rebuild (network/build)
#   health.nix      — post-boot validation (the `validating` phase)
#   default.nix     — this file: options + assertions
#   services.nix    — systemd assembly + main flows (imports the fragments)
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.system.autoUpdate;

  ### Repo location parsed once (forge-agnostic: GitHub, GitLab, generic
  ### git) — lib/repo.nix stays the single source of truth for the URL.
  repo = import ../../../../lib/repo-info.nix {
    url = (import ../../../../lib/repo.nix).url;
    inherit (cfg) channel;
  };
in
{
  options.system.autoUpdate = {
    enable = lib.mkEnableOption "automatic system updates from a channel branch (GLF-OS style)";

    channel = lib.mkOption {
      type = lib.types.str;
      default = "flake-autoupdate";
      description = "Channel branch followed by auto-update: the last soaked-green source commit (pure mirror pointer), not the local .branch.";
    };

    configuration = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "vm-cli-efi";
      description = "Flake attribute to build (nixosConfigurations.<name>). Must be set when enable is true — it intentionally differs from networking.hostName.";
    };

    checkInterval = lib.mkOption {
      type = lib.types.str;
      default = "12h";
      description = "How often to check for updates (systemd monotonic OnUnitInactiveSec — counted from the previous run's end, unlike GLF-OS OnUnitActiveSec which counts from its start). Twice-daily checks absorb manual rev bumps (every 3-4 days) within half a day; wall-clock drifting is intended — updates spread themselves.";
    };

    startDelay = lib.mkOption {
      type = lib.types.str;
      default = "5min";
      description = "Delay after boot before the first check (systemd OnBootSec). Short like GLF-OS (1min) so machines catch up promptly, with room for the desktop to settle (network-online.target orders anyway).";
    };

    randomizedDelay = lib.mkOption {
      type = lib.types.str;
      default = "10min";
      description = "RandomizedDelaySec for the update timer (spread a fleet). Applies on top of startDelay at boot too, so keep it small: worst case the first check runs startDelay + randomizedDelay after boot.";
    };

    allowReboot = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Automatically reboot when the new generation changes kernel or init (PID 1); an initrd-only change does not count, since its content only applies at the next boot and unrelated bumps (plymouth, firmware, microcode) rebuild it constantly. The reboot waits out rebootDelayMinutes first and can be cancelled by creating the cancel marker file. A countdown interrupted before it could reboot (suspend, service stop, power-off) is rescheduled by the next run while the staged generation still differs from the running one.";
    };

    rebootDelayMinutes = lib.mkOption {
      type = lib.types.ints.positive;
      default = 60;
      description = "Countdown before an automatic reboot (allowReboot), in minutes, checked once per minute. Touch /var/lib/nixos-auto-update/cancel-reboot during the window to cancel the reboot (the marker is consumed); the refusal is then persisted in /var/lib/nixos-auto-update/reboot-cancelled so later runs do not reschedule it — delete that file to resume; reboot manually afterwards to activate the staged generation.";
    };

    requireACPower = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Only run on AC power (systemd ConditionACPower). Disable on machines that are effectively always plugged in (e.g. transportables): a full rebuild is CPU/IO-heavy and will drain a battery fast.";
    };

    wakeFromSuspend = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Wake the machine from suspend when the update timer elapses (systemd WakeSystem via an RTC wake alarm). No effect when powered off (Persistent covers the boot catch-up instead). Requires RTC wake-alarm support.";
    };

    inhibitSleep = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Block suspend/hibernate and lid-switch handling (logind block locks on sleep + handle-lid-switch) while an update run downloads, builds and installs. Acquired right after the run lock and held for the whole run (reboot countdown included), released on every exit path, success or failure. The lid lock is required because logind's own lid handling ignores sleep blockers by default (LidSwitchIgnoreInhibited=yes): closing the lid mid-run would otherwise suspend the machine. Fail-open: when the locks cannot be taken the run proceeds with a warning. The holder is bounded to 24h as a crash backstop.";
    };

    notify = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Desktop notification on success/failure. Only effective with a real DE installed and an active graphical session; otherwise journal-only (queued delivery applies only to desktop builds with no live session).";
    };

    notifyIcon = lib.mkOption {
      type = lib.types.str;
      default = "nix-snowflake-white";
      description = "Icon name for desktop notifications (hicolor theme, shown with the title by the shell).";
    };

    notifyTimeout = lib.mkOption {
      type = lib.types.ints.positive;
      default = 15000;
      description = "Notification display time in milliseconds (-t). Per notify-send(1), GNOME Shell ignores -t entirely (only critical persists there); honored by dunst/mako, and by Plasma except for critical urgency.";
    };

    logFile = lib.mkOption {
      type = lib.types.str;
      default = "/var/log/nixos-auto-update.log";
      description = "Persistent text log (journald stays the binary source of truth). Rotated by logrotate.";
    };

    minDiskGB = lib.mkOption {
      type = lib.types.ints.positive;
      default = 10;
      description = "Minimum free space on /nix/store (GiB) to start an update run.";
    };

    buildMaxAttempts = lib.mkOption {
      type = lib.types.ints.positive;
      default = 3;
      description = "How many times to retry nixos-rebuild build within one run (in-memory loop, 60s pause). A pure build never mutates the system profile, so retrying is safe; systematic failures are retried again on the next timer run.";
    };

    buildRetryDelaySeconds = lib.mkOption {
      type = lib.types.ints.positive;
      default = 60;
      description = "Pause in seconds between two build attempts (sleep, already in the main service PATH).";
    };

    minBootMB = lib.mkOption {
      type = lib.types.ints.positive;
      default = 200;
      description = "Free space on /boot (MiB) below which a run logs a warning only — never a failure. The EFI partition hosts one kernel+initrd copy per kept generation (~60 MiB each): a truly full ESP still fails the boot install with ENOSPC after a successful build, reported as rebuild-boot.";
    };

    timeouts = {
      lsRemote = lib.mkOption {
        type = lib.types.str;
        default = "5m";
        description = "Budget for resolving the channel revision (git ls-remote).";
      };

      fetch = lib.mkOption {
        type = lib.types.str;
        default = "10m";
        description = "Budget for the incremental channel force-sync (git fetch).";
      };

      clone = lib.mkOption {
        type = lib.types.str;
        default = "30m";
        description = "Budget for a fresh channel clone (fallback path).";
      };

      build = lib.mkOption {
        type = lib.types.str;
        default = "10h";
        description = "Budget for nixos-rebuild build.";
      };

      boot = lib.mkOption {
        type = lib.types.str;
        default = "1h";
        description = "Budget for nixos-rebuild boot / switch-to-configuration boot.";
      };

      internetWait = lib.mkOption {
        type = lib.types.ints.positive;
        default = 600;
        description = "How long to wait for internet connectivity (seconds) before giving up.";
      };
    };

    healthCheck = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = cfg.enable;
        description = "Validate staged generations after boot (healthcheck service).";
      };

      units = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default =
          if config.marker.hostProfile == "desktop" then
            [ "display-manager.service" ]
          else
            [ "sshd.service" ];
        example = [
          "sshd.service"
          "NetworkManager.service"
        ];
        description = "Systemd units that must be active after a staged boot. Overridable per machine.";
      };

      requireNetwork = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Require a default IPv4 route after a staged boot.";
      };

      checkFailedUnits = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Fail validation when any unit is in failed state after a staged boot (essential-boot signal).";
      };

      failedUnitsIgnore = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [ "NetworkManager-wait-online.service" ];
        description = "Unit names that checkFailedUnits ignores. Use for known-benign failures unrelated to the staged generation (e.g. a connectivity waiter that lost a race without affecting the required route).";
      };

      autoRollback = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Restore the previous healthy system as next boot generation when a staged boot is unhealthy (one-shot per staged generation; the inhibit gate is kept regardless — a human must clear it). Off by default: manual rollback via the kept boot entries.";
      };

      timeout = lib.mkOption {
        type = lib.types.ints.positive;
        default = 120;
        description = "Settle budget in seconds for units that start after multi-user.target and for the default IPv4 route (the healthcheck polls instead of failing on the first probe; the service allows 2h for an auto-rollback).";
      };
    };

    debug = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Verbose logging and debug-labeled generations. When enabled, the auto-update service emits extra diagnostic output (transaction phases, state dumps, command details) and the generated system profile is labeled \"debug\" so debug-built generations are identifiable in `nix-env --list-generations` and `systemctl status`.";
    };
  };
  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        assertions = [
          {
            assertion = cfg.configuration != null && cfg.configuration != "";
            message = "system.autoUpdate.configuration must be set to a nixosConfigurations attribute (e.g. \"vm-cli-efi\") when system.autoUpdate.enable is true.";
          }
        ];
      }

      (import ./services.nix {
        inherit
          lib
          pkgs
          config
          cfg
          repo
          ;
      })
    ]
  );
}
