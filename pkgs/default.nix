{
  callPackage,
  pkgs,
  lib,
  flakePath,
  rev,
  branch,
  buildDate,
  repoUrl ? null,
  ...
}:

let
  # Tight per-service envs also exposed as standalone flake packages
  # (so `nix build '.#nixos-auto-update-env-main' && ls result/bin` works
  # without evaluating a full NixOS config). The system wiring in
  # services.nix uses the real `config.systemd.package` / `config.nix.package`
  # / `config.system.build.nixos-rebuild`; here we use the pkgs equivalents
  # plus a dummy nixos-rebuild for the standalone build.
  autoUpdateEnvs = pkgs.callPackage ../configurations/modules/misc/auto-update/env.nix {
    inherit lib;
    config = {
      systemd.package = pkgs.systemd;
      nix.package = pkgs.nix;
      system.build.nixos-rebuild = pkgs.writeScriptBin "nixos-rebuild" ''exec echo "dummy nixos-rebuild for env check" "$@"'';
    };
  };
in
{
  nixos-config = callPackage ./nixos-config/default.nix {
    inherit
      flakePath
      rev
      branch
      buildDate
      repoUrl
      ;
  };

  nspawnctl = callPackage ./nspawnctl/default.nix { };

  # Linux-next test kernel (pinned commit, see ./linux-next/default.nix).
  # Exposed as `pkgs.pkgsConfig.linux-next` (overridable) and buildable
  # directly via `nix build '.#linux-next'`.
  linux-next = callPackage ./linux-next/default.nix { };

  # Pinned vanilla kernel (frozen reference, see ./linux-pinned/default.nix).
  # Same usage: `pkgs.pkgsConfig.linux-pinned`, `nix build '.#linux-pinned'`.
  linux-pinned = callPackage ./linux-pinned/default.nix { };

  # Validity VFS495 (138a:003f) libfprint TOD driver for hp-probook.
  # Exposed as `pkgs.pkgsConfig.libfprint-2-tod1-vfs495` and buildable
  # directly via `nix build '.#libfprint-2-tod1-vfs495'`. The output
  # embeds commands.bin, derived at build time from HP's SoftPaq:
  # non-redistributable, never upload it as a CI artifact or push it
  # to a public cache (see doc/fingerprint-vfs495.md).
  libfprint-2-tod1-vfs495 = callPackage ./libfprint-2-tod1-vfs495/default.nix { };

  nixos-auto-update-env-core = autoUpdateEnvs.core;
  nixos-auto-update-env-health = autoUpdateEnvs.health;
  nixos-auto-update-env-main = autoUpdateEnvs.main;
  nixos-auto-update-envs = pkgs.symlinkJoin {
    name = "nixos-auto-update-envs";
    # Explicit list: callPackage wraps the result with makeOverridable, so
    # builtins.attrValues would also yield `override`/`overrideDerivation`
    # (callable sets, not derivations) and symlinkJoin fails to coerce them.
    paths = [
      autoUpdateEnvs.core
      autoUpdateEnvs.health
      autoUpdateEnvs.main
    ];
  };
}
