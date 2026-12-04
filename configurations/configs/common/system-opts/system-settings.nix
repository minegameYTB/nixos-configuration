{
  lib,
  config,
  pkgs,
  ...
}:

{
  ### Nvd diff hook
  system.activationScripts.report-changes =
    let
      binPath = lib.makeBinPath (
        with pkgs;
        [
          nvd
          coreutils
          gawk
        ]
        ++ [ config.nix.package ]
      );
    in
    {
      supportsDryActivation = true;
      text = ''
        report-changes() {
          local PATH="${binPath}:$PATH"
          currentProfile=/nix/var/nix/profiles/system
          newSystem="$1"

          # dry-activate: $1 is empty, exit cleanly
          if [ -z "$newSystem" ]; then
            return 0
          fi

          # initrd: /etc/initrd-release is only present in the initrd environment
          if [ -e /etc/initrd-release ] || [ "''${SYSTEMD_IN_INITRD:-}" = "1" ]; then
            echo "=== initrd detected: skipping nvd diff ==="
            return 0
          fi

          # nixos-install: system profile does not exist yet
          if [ ! -L "$currentProfile" ]; then
            echo "=== first activation / nixos-install: skipping nvd diff ==="
            return 0
          fi

          # Resolve the previous generation store path
          # (NixOS updates the symlink before running activation scripts)
          oldGeneration=$(nix-env --list-generations -p "$currentProfile" 2>/dev/null \
            | awk '/\(current\)/{print prev} {prev=$1}')
          if [ -z "$oldGeneration" ]; then
            echo "=== no previous generation found: skipping nvd diff ==="
            return 0
          fi
          oldSystem=$(readlink -f "${"\${currentProfile}"}-''${oldGeneration}-link" 2>/dev/null)
          if [ -z "$oldSystem" ]; then
            echo "=== could not resolve previous generation: skipping nvd diff ==="
            return 0
          fi

          # Nothing changed, skip diff
          if [ "$oldSystem" = "$newSystem" ]; then
            return 0
          fi

          ### Padding lines carry a single space: journald's stdout stream
          ### (--output=cat, ng 26.11) drops lines that are completely
          ### empty, while a whitespace-only line survives the round trip.
          echo -e " \n===================================="
          echo    "| Running nvd diff to show changes |"
          echo -e "====================================\n "
          ### --color always: activation runs under systemd-run --output=cat
          ### (ng 26.11 + systemd 261+), so nvd's stdout is a pipe — its
          ### 'auto' mode checks isatty() and drops the colors (they used
          ### to survive through --pipe, which passes the real TTY fds on).
          ### --color is a global nvd flag: it must precede the subcommand
          ### (nvd --color always diff …); after 'diff' argparse rejects it.
          nvd --color always diff "$oldSystem" "$newSystem" || true
          echo " "
        }

        report-changes "$1"
      '';
    };

  ### Ssh cli package (replace openssl by libressl)
  programs.ssh.package = pkgs.symlinkJoin {
    name = "openssh-libressl-${pkgs.openssh.version}";
    paths = [
      (pkgs.openssh.override {
        openssl = pkgs.libressl;
      })
    ];
    buildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/ssh \
        --set TERM "xterm-256color" \
    '';
  };

  ### Zram
  zramSwap.enable = true;

  ### Fstrim
  services.fstrim.enable = true;

  ### Fwupd
  services.fwupd.enable = true;

  ### Nix-ld
  programs.nix-ld.enable = true;

  ### GVFS
  services.gvfs.enable = true;

  ### Udev
  services.udev.packages = [ pkgs.gnome-settings-daemon ];

  ### Expose flake in top level derivation
  system.copyFlakeConfiguration = true;

  ### Disabled: breaks nixos-install (NixOS/nixpkgs#408507, no /etc/passwd in chroot).
  services.userborn = {
    enable = false;
    importLegacyState = true;
  };

  ### Appimage support
  programs.appimage = {
    enable = true;
    binfmt = true;
  };
}
