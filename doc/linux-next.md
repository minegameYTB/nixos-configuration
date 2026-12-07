# Custom test kernels (linux-next + pinned stable)

## Overview

Experimental, manually-pinned `linux-next` kernel (`7.3.0-rc5-next-20261002`
at the time of writing). Usage paths:

- **Flake package** — `nix build '.#linux-next'` (kernel derivation only).
- **From a module** — `pkgs.pkgsConfig.linux-next` to force
  `boot.kernelPackages` on a throwaway test machine (inline module,
  `lib.mkForce` + `lib.recurseIntoAttrs`).

## Architecture

```
pkgs/linux-next/default.nix   # buildLinux + shallow fetchgit of linux-next.git
pkgs/linux-next/update.sh     # refresh the rev/hash/version pin
pkgs/default.nix              # exposes it as pkgsConfig.linux-next (=> '.#linux-next')
```

Deliberately excluded: extra patches/options, ZFS (doesn't build against
`-next`).
NixOS `common-config.nix` stays enabled so systemd/initrd requirements are met;
`ignoreConfigErrors = true` tolerates options that `-next` renamed or removed.

## Updating the pin

```bash
# Print the pin for current HEAD (read-only)
./pkgs/linux-next/update.sh

# Print the pin for a specific commit (e.g. a next-YYYYMMDD tag)
./pkgs/linux-next/update.sh --rev <sha1>

# Patch pkgs/linux-next/default.nix in place
./pkgs/linux-next/update.sh --write
```

Daily tags (`next-YYYYMMDD`) can be listed with
`git ls-remote --tags <url> 'next-*'` (use the `^{}` peeled commits).
`version` must equal the real `kernelrelease`
(`VERSION.PATCHLEVEL.SUBLEVEL` + `EXTRAVERSION` + `localversion*`) —
the script derives it from the prefetched source.

## Building

```bash
# Kernel derivation only (iterate here on version/modDirVersion issues)
nix build '.#linux-next' --no-link
```

Full build from source: ~30–60 min, ~20 GiB, no binary cache.

## Troubleshooting

- `modDirVersion X is wrong, it should be: Y` → set `version` to `Y`
  (or re-run `update.sh --write`, which computes it).
- Out-of-tree modules (`boot.extraModulePackages`) failing to compile
  against `-next` → disable them case by case.
- `error: ... is not tracked by Git` → `git add` new files (flakes only
  see tracked files).

## Rollback

Nothing consumes the package by default. To remove it entirely: drop the
`linux-next = callPackage ./linux-next/default.nix { };` line from
`pkgs/default.nix`, then this page, `pkgs/linux-next/` and its
`script/run-shellcheck` entry.

## Choosing the GCC version

Both kernel packages accept a `gccVersion` parameter (`null` by default =
current default toolchain, GCC 16.2.0). Set it to `"13"`, `"14"` or `"15"`
to build with `pkgs.gcc<version>Stdenv` instead — e.g. to bisect a toolchain
regression. Anything else throws. Only the target compiler changes;
build-time tools stay on the default `buildPackages`.

```nix
# In pkgs/linux-next/default.nix or pkgs/linux-pinned/default.nix:
gccVersion ? "14",
```

```nix
# Ad hoc, without editing the file (works because the wrapper forwards
# every argument to buildLinux):
pkgs.pkgsConfig.linux-pinned.override { stdenv = pkgs.gcc14Stdenv; }
```

Check the active compiler with `nix eval '.#linux-pinned.stdenv.cc.version`.

## Pinned stable kernel (linux-pinned)

Frozen vanilla reference: a stable kernel (`7.2.8`) with the stock NixOS
defconfig (`pkgs/linux-pinned/default.nix`, exposed as `pkgsConfig.linux-pinned`
and flake package `.#linux-pinned`).

Use it when a kernel update misbehaves, to tell a packaging/patch problem
apart from an upstream regression. ZFS-compatible (unlike linux-next),
so it can also serve as a fallback on ZFS machines.

To use it instead of linux-next on a test machine, point the inline
module at it:

```nix
boot.kernelPackages = lib.mkForce (
  lib.recurseIntoAttrs (pkgs.linuxPackagesFor pkgs.pkgsConfig.linux-pinned)
);
```

To re-pin to another stable release: take `version` + `hash` from
`pkgs/os-specific/linux/kernel/kernels-org.json` in nixpkgs (at the
revision locked in `flake.lock`) and update those two fields in
`pkgs/linux-pinned/default.nix` (`src.url` and `modDirVersion` follow
`version` automatically; verify the tarball with
`nix store prefetch-file <url>`).
