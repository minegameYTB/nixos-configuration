{
  lib,
  pkgs,
  ...
}:

{
  ### CLI nixpkgs source: the sources actually used to build this system
  ### (follows pkgsPatched). Upstream nixpkgs-flake.nix derives the flake
  ### registry and NIX_PATH (nixpkgs=flake:nixpkgs) from it. mkForce beats
  ### the auto-set outPath (plain, misses the patched tree).
  ###
  ### Passing the *path value* keeps the string context the registry needs:
  ### /etc/nix/registry.json then references the source for real, so the GC
  ### cannot free it while the registry still points at it (toString strips
  ### that context: nix build nixpkgs#... used to fail after a GC with "No
  ### such file or directory"). builtins.appendContext could attach the same
  ### context to a string, but it validates its keys eagerly and fails on
  ### Determinate Nix runners, where pkgs.path is a lazily-materialised,
  ### never-registered store path ("is required, but there is no substituter
  ### that can build it"). A plain path value has no such evaluation-time
  ### requirement. ISOs keep the bundled channel (installer/cd-dvd/channel.nix,
  ### plain).
  nixpkgs.flake.source = lib.mkForce pkgs.path;

  ### Nix Settings
  nix = {
    ### Directory relative to channel are removed with the service "nix-channel-rm-dirs.service"
    channel.enable = false;

    #registry.nix-custom-repo.to =
    #  owner = "minegameYTB";
    #  repo = "nix-custom-repo";
    #  type = "github";
    #};
    settings = {
      warn-dirty = false;
      auto-optimise-store = true;
      trusted-users = [ "@wheel" ];
      ### Who may talk to the daemon at all (default "*", anyone). Trusted
      ### users are always allowed; the whole stack (auto-update, nspawnctl,
      ### nixos-rebuild) runs as root/wheel so nothing else needs in.
      allowed-users = [
        "root"
        "@wheel"
      ];
      ### Refuse flake nixConfig (incl. the nix-cachyos-kernel input, which
      ### injects the dead attic.xuyh0120.win substituter).
      accept-flake-config = false;
      ### Third-party binary substituters disabled (incl. attic.xuyh0120.win,
      ### URL/key kept as comments in cachyos-kernel.nix).
      ### Empty lists = no extra substituters.
      extra-substituters = [ ];
      extra-trusted-public-keys = [ ];
      download-buffer-size = 134217728; # 128M for download buffer
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      max-jobs = 2;
      cores = 2;
      substituters = [
        #"https://cache.nixos.org/"
      ];
      trusted-public-keys = [
        #"cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
      ];
    };
    gc = {
      automatic = true;
      dates = "weekly";
      persistent = true;
      randomizedDelaySec = "45min";
      options = "--delete-older-than 14d";
    };
    optimise = {
      automatic = true;
      dates = [ "monthly" ];
    };
  };

  ### nix-daemon socket: default is world-connectable (0666) — pair with
  ### allowed-users above so only root/wheel can even reach the socket.
  ### Re-login needed for the group change to matter; root always connects.
  systemd.sockets.nix-daemon.socketConfig = {
    SocketMode = "0660";
    SocketGroup = "wheel";
  };

  ### nix-daemon unit hardening (Tier A: zero functional risk on top of the
  ### upstream unit, which ships none of these). Deliberately NOT set here —
  ### each one breaks builds or the daemon itself:
  ###   MemoryDenyWriteExecute  — JIT/lang runtime builds (rustc, V8, java)
  ###   LockPersonality         — kills 32-bit builds (enable32Bit, games)
  ###   SystemCallFilter        — sandbox/seccomp interaction with the builder
  ###   RestrictNamespaces      — the nix sandbox IS unshare/namespaces
  ###   NoNewPrivileges         — inherited by build children, setuid fixups
  ###   PrivateTmp              — nested sandbox mount setup
  ### ProtectSystem=full keeps /nix and /tmp writable (builds, profiles,
  ### downloads), only /etc /usr /boot go read-only for the daemon.
  #systemd.services.nix-daemon.serviceConfig = {
  #  ProtectKernelTunables = true;
  #  ProtectKernelModules = true;
  #  ProtectKernelLogs = true;
  #  ProtectControlGroups = true;
  #  ProtectClock = true;
  #  ProtectHostname = true;
  #  RestrictRealtime = true;
  #  ProtectSystem = "full";
  #};

  #specialisation.all-cores = {
  #  configuration = {
  #    nix.settings = {
  #      max-jobs = lib.mkForce "auto";
  #      cores = lib.mkForce 0;
  #    };
  #  };
  #};

  ### Ctrl-os substitutes (custom option (defined in /configurations/modules/nix/ctrl-os-substitutes.nix))
  #ctrl-os.substitutes.enable = true;

  system = {
    ### Disable some nixos other command
    tools = {
      nixos-option.enable = false;
      nixos-build-vms.enable = false;
      nixos-install.enable = false;
    };
  };

  ### Override nixos-rebuild to use -F flag by default
  nixpkgs.overlays = [
    (self: super: {
      nixos-rebuild-ng = super.nixos-rebuild-ng.overrideAttrs (
        oldAttrs:
        let
          flakeWrapper = super.writeShellScript "nixos-rebuild-flake-wrapper" ''
            set -euo pipefail
            REAL_NRB="''${NIX_REAL_NRB}"
            DEFAULT_FLAKE="''${NRB_FLAKE:-}"
            EXTRA_OPTS=""
            # nixos-rebuild wrapper: auto-injects --flake for build actions
            # (`switch` instead of `switch --flake .#host`), reorders a leading
            # `.#host` flake ref, and adds personal commands (cmds/status/hello/turbo).
            # Pin a default flake with NRB_FLAKE; NO_COLOR=1 disables colors.
            # New build actions go in BUILD_ACTIONS, new commands via register_cmd + case.
            # --- colors ---
            if [[ -n "''${NO_COLOR:-}" ]] || [[ "''${TERM:-dumb}" == "dumb" ]] || ! [[ -t 1 ]]; then
                BOLD="" RED="" GREEN="" YELLOW="" BLUE="" MAGENTA="" CYAN="" RESET=""
            else
                BOLD='\033[1m'
                RED='\033[0;31m'
                GREEN='\033[0;32m'
                YELLOW='\033[0;33m'
                BLUE='\033[1;34m'
                MAGENTA='\033[1;35m'
                CYAN='\033[1;36m'
                RESET='\033[0m'
            fi

            warn() {
              printf "''${MAGENTA}warning:''${RESET} %s\n" "$*" >&2;
            }
            info() {
              printf "''${CYAN}info:''${RESET} %s\n" "$*";
            }

            # --- core logic ---
            BUILD_ACTIONS=( switch boot test build dry-build dry-activate build-vm build-vm-with-bootloader build-image repl edit )
            is_build_action() {
              local a="$1"; for x in "''${BUILD_ACTIONS[@]}"; do [[ "$x" == "$a" ]] && return 0; done; return 1;
            }
            has_flake_flag() {
              for a in "$@"; do [[ "$a" == "-F" || "$a" == "--flake" ]] && return 0; done; return 1;
            }
            looks_like_flake() {
              case "$1" in *\#*|./*|../*|/*) return 0;; *) return 1;; esac;
            }

            # --- personal command helper ---
            declare -A PERSONAL_CMDS
            register_cmd() { PERSONAL_CMDS["$1"]="$2"; }
            show_personal_help() {
              printf "''${BOLD}Personal commands:''${RESET}\n"
              for cmd in "''${!PERSONAL_CMDS[@]}"; do
                printf "  ''${GREEN}%-10s''${RESET} %s\n" "$cmd" "''${PERSONAL_CMDS[$cmd]}"
              done
              echo
              printf "''${YELLOW}Tip:''${RESET} run 'nixos-rebuild --help' for upstream help\n"
            }

            # register personal commands here
            register_cmd "cmds"   "show this help for custom commands"
            register_cmd "status" "show host, flake, current system and generations"
            register_cmd "hello"  "says hi !"
            register_cmd "turbo"  "rebuild with all cores (max-jobs=auto, cores=0)"

            # dispatch personal commands
            case "''${1:-}" in
              cmds|personal)
                show_personal_help
                exit 0
                ;;
              turbo)
                info "turbo mode: using all available cores (max-jobs=auto, cores=0)"
                EXTRA_OPTS+=" --option max-jobs auto --option cores 0"
                shift
                ;;
              status)
                info "host: $(hostname)"
                info "flake: ''${DEFAULT_FLAKE:-$(pwd)#$(hostname | tr '[:upper:]' '[:lower:]')}"
                if [[ -L /run/current-system ]]; then
                  info "current: $(readlink -f /run/current-system)"
                else
                  warn "no /run/current-system symlink"
                fi
                if [[ -e /nix/var/nix/profiles/system ]]; then
                  echo "generations (last 5):"
                  { "$REAL_NRB" list-generations 2>/dev/null || true; } | head -6
                else
                  warn "no system profile found (not an active NixOS install?)"
                fi
                exit 0
                ;;
              hello)
                echo "Hi !"
                exit 0
                ;;
              ### Other custom command here
            esac

            # fix argument order: ".#host switch [flags]" -> "switch .#host [flags]"
            if looks_like_flake "''${1:-}"; then
              flake="$1"; shift
              action=""
              remaining=()
              for arg in "$@"; do
                if [[ -z "$action" ]] && is_build_action "$arg"; then
                  action="$arg"
                else
                  remaining+=( "$arg" )
                fi
              done
              if [[ -n "$action" ]]; then
                info "reordering args + injecting --flake $flake"
                set -- "$action" --flake "$flake" "''${remaining[@]}"
              else
                info "injecting --flake $flake"
                set -- --flake "$flake" "$@"
              fi
            fi

            # auto-inject --flake for build actions
            if is_build_action "''${1:-}" && ! has_flake_flag "$@"; then
              if (( $# >= 2 )) && looks_like_flake "$2"; then
                info "injecting --flake $2"
                set -- "$1" --flake "$2" "''${@:3}"
              else
                _injected_flake="''${DEFAULT_FLAKE:-$(pwd)#$(hostname | tr '[:upper:]' '[:lower:]')}"
                if [[ -z "$_injected_flake" ]]; then
                  warn "no flake specified and NRB_FLAKE is unset, passing through"
                  exec "$REAL_NRB" "$@"
                fi
                info "injecting --flake $_injected_flake"
                set -- "$1" --flake "$_injected_flake" "''${@:2}"
              fi
            fi

            # shellcheck disable=SC2086
            exec "$REAL_NRB" "$@" $EXTRA_OPTS
          '';
        in
        {
          nativeBuildInputs = (oldAttrs.nativeBuildInputs or [ ]) ++ [ super.makeWrapper ];
          postInstall = (oldAttrs.postInstall or "") + ''
            mv $out/bin/nixos-rebuild $out/bin/.nixos-rebuild-wrapped
            makeWrapper ${flakeWrapper} $out/bin/nixos-rebuild \
              --set NIX_REAL_NRB "$out/bin/.nixos-rebuild-wrapped"
          '';
        }
      );
    })
  ];
}
