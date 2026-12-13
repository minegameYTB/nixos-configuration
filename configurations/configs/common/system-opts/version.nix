{
  lib,
  config,
  pkgs,
  rev,
  branch,
  ...
}:

let
  repoUrl = (import ../../../../lib/repo.nix).url;

  ### Same file the initrd gets, minus IMAGE_VERSION. boot.initrd.osRelease
  ### is readOnly in nixpkgs (modules/misc/version.nix), so the only place
  ### to filter is where the initrd consumes it: its two /etc entries below.
  initrdRelease = pkgs.runCommand "initrd-release" { } ''
    grep -v '^IMAGE_VERSION=' ${config.boot.initrd.osRelease} > "$out"
  '';
in
{
  ### Git revision (short hash, or "<hash>-dirty") of the top-level flake.
  ### Populates the "Configuration Revision" column of `nixos-rebuild
  ### list-generations` and `nixos-version --configuration-revision`.
  system.configurationRevision = rev;

  ### Branch name in boot entry label (bootspec) — e.g. "…26.05.20260731.5b4f72e.add-nspawn-utilities" (disable via marker.debug.verboseOsRelease)
  system.nixos.label = lib.mkIf (branch != null && config.marker.debug.verboseOsRelease) (
    config.system.nixos.version + ".${branch}"
  );

  ### custom /etc/os-release file (with system.nixos.extraOSReleaseArgs) (https://github.com/NixOS/nixpkgs/blob/28096cc5e3d8334fbe1845925f000f8c8c5e0aac/nixos/modules/misc/version.nix#L163)
  system.nixos.extraOSReleaseArgs = rec {
    CONFIG_URL = repoUrl;
    #BUG_REPORT_URL = CONFIG_URL + "/issues"; # To use concatened text with a variable

    ### GNOME "About" > "System Version" row reads IMAGE_VERSION (nixpkgs issue #480818)
    IMAGE_VERSION = config.system.nixos.version;

    ### Tests
    #NAME = "Minegame OS";
    #PRETTY_NAME = NAME + " " + lib.trivial.release + " " + "(${lib.trivial.codeName})";
  };

  ### The initrd's copy of the file (/etc/os-release and /etc/initrd-release
  ### both point at boot.initrd.osRelease) keeps everything except
  ### IMAGE_VERSION: NixOS already drops BUILD_ID there for exactly this
  ### reason, but our IMAGE_VERSION carries the same volatile value
  ### (system.nixos.version = 26.11.<date>.<rev>), so the initrd used to be
  ### rebuilt on *every* channel bump — measured on hp-240: between the two
  ### soak revisions 4d32be5 and 66c57d8 the kernel and systemd were
  ### byte-identical while initrd-release differed only on
  ### IMAGE_VERSION="26.11.20261208.4d32be5" → "26.11.20261211.66c57d8".
  ### The field stays in the running system's /etc/os-release, where GNOME
  ### "About" reads it. The file is now byte-stable across bumps (the
  ### plymouth/stylix chain can still move it, occasionally).
  boot.initrd.systemd.contents."/etc/os-release".source = lib.mkForce initrdRelease;
  boot.initrd.systemd.contents."/etc/initrd-release".source = lib.mkForce initrdRelease;
}
