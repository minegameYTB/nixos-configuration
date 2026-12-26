# Fingerprint reader (Validity VFS495) on hp-probook

Phase 1: enroll/verify only, no PAM. This document records where the
driver comes from, why its output must not be redistributed, how to
test it on the hardware, and what has to be true before fingerprint
authentication is wired into login.

## Hardware and driver provenance

- Reader: Validity VFS495 swipe sensor, USB `138a:003f`, as fitted to
  the HP ProBook (450 G3). No mainline libfprint driver supports it.
- Driver: [Ahmad-b1995/vfs495-driver](https://github.com/Ahmad-b1995/vfs495-driver),
  version 0.6.0, pinned at commit
  `a30ad91b81f56fc1681c9346b2d0103b97c0d277`. It is a libfprint TOD
  (touch OEM driver) module, `libfprint-tod-vfs495.so`, loaded by
  fprintd through libfprint-tod. The driver code is
  LGPL-2.1-or-later (see upstream `LICENSE`/`NOTICE`).
- Packaging: `pkgs/libfprint-2-tod1-vfs495/default.nix`, registered in
  `pkgs/default.nix` as `pkgs.pkgsConfig.libfprint-2-tod1-vfs495`
  (also `nix build '.#libfprint-2-tod1-vfs495'`). It builds against
  nixpkgs' `libfprint-tod` only, not the stock `libfprint`: the TOD
  fork is the ABI fprintd loads the module into.
- Wiring: `configurations/hardware-configuration/specific/fingerprint-vfs495.nix`,
  imported only by `profiles/hp-probook-profile.nix`. No other machine
  gets fprintd or the driver.

## commands.bin and non-redistribution

The driver needs a `commands.bin` command file derived from HP's own
Linux driver package, SoftPaq `sp84530`
(<https://ftp.hp.com/pub/softpaq/sp84501-85000/sp84530.tar>). The
package generates it at build time with the upstream recipe script
(`driver/recipe/build-commands.py`), which MD5-checks the SoftPaq and
SHA-256-checks the program inside it. The generated file is
HP-derived: upstream's README says to build it yourself and not
redistribute the resulting package.

Consequences for this repository:

- The built package (and any toplevel closure containing it, i.e.
  `hp-probook`) must never be uploaded as a CI artifact or pushed to a
  public binary cache. Building it in CI is fine; publishing the
  output is not.
- `meta.license` is `[ lgpl21Plus unfree ]` and
  `meta.hydraPlatforms = [ ]` to encode that.
- The driver reads the file from a default path patched to
  `/var/lib/vfs495-driver/commands.bin` (upstream default
  `/usr/lib/vfs495-driver/commands.bin`), and the NixOS module also
  pins `VFS495_COMMANDS` to that path in fprintd's environment.
  `VFS495_DIAG_DIR` and `FP_DEVICE_EMULATION` are deliberately not
  set anywhere, and no diagnostics directory is created.

## Phase-1 scope

`services.fprintd.enable = true` with the TOD driver, and
`services.fprintd.enablePam = false`. fprintd runs and can enroll and
verify prints, but no PAM service consults it: GDM login, the GNOME
lock screen, sudo and polkit keep using the password exactly as
before. Nothing about authentication changes until the hardware test
below passes and PAM is enabled deliberately, service by service.

## CI coverage

Current state of the existing workflows (`.github/workflows/`):

- `config-check.yml` (pull requests to `flake`, weekly schedule,
  manual dispatch) evaluates and builds the toplevels of `hp-240`,
  `vm-cli-efi-zfs` and `vm-cli-bios`. It does not build the
  `hp-probook` toplevel, nor the `libfprint-2-tod1-vfs495` package.
- `flake-autoupdate.yml` (pushes to `flake`/`prepare/**`/`feat/**`,
  soak schedule) only evaluates `vm-cli-efi`/`vm-cli-bios` toplevels
  and builds the auto-update service envs and the VM check. It does
  not build `hp-probook` or the package either.

So a green CI on this change does not by itself prove the package or
the hp-probook toplevel builds; that proof comes from building
`.#libfprint-2-tod1-vfs495` and
`.#nixosConfigurations.hp-probook.config.system.build.toplevel`
explicitly, e.g. locally on the ProBook. Note both existing workflows
use `magic-nix-cache-action`, which uploads built paths to the GitHub
Actions cache: the package must not be added to a job that keeps that
step, and CI is intentionally left unmodified by this change.

## Hardware test protocol (after the fan repair)

Prerequisites: the new generation is booted on the ProBook, the
machine is on AC power, and a password login session is available as
fallback at all times. Do not enable PAM as part of this test.

1. Reader present and claimed:
   - `lsusb` shows `138a:003f`.
   - `systemctl status fprintd` is active;
     `journalctl -u fprintd -b` shows the TOD driver loading without
     errors (no missing `commands.bin`, no USB claim failure).
   - `fprintd-list "$USER"` runs without error (no prints enrolled
     yet is expected).
2. Enrollment:
   - `fprintd-enroll` and swipe the same finger until enrollment
     completes (upstream reports 8 swipes for this driver). Note any
     retries and how consistent the swipe feedback is.
   - `fprintd-list "$USER"` now shows the enrolled finger.
3. Verification:
   - `fprintd-verify` with the enrolled finger: must match, several
     times in a row, including after a pause.
   - `fprintd-verify` with a different, non-enrolled finger: must
     not match. A false accept here stops the whole project.
   - Check `journalctl -u fprintd` after each step for errors,
     timeouts or USB resets.
4. Suspend/resume:
   - Suspend the machine, resume, unlock with the password as usual,
     then `fprintd-verify` again. The reader must still answer
     without restarting fprintd. Repeat once with a longer suspend.
5. Reboot:
   - Reboot, log in with the password, `fprintd-verify` again.
     Enrollment must persist across reboots.
6. Fallback sanity:
   - Confirm password login, lock screen unlock and `sudo` behave
     exactly as before phase 1 (they must: PAM does not consult
     fprintd yet).

Record the outcome (swipe count, retries, any journal errors,
suspend behaviour) before deciding on phase 2.

## Audit summary (2026-12-26, static, pinned commit)

Verdict: acceptable for phase 1 under the conditions implemented
here; not acceptable for PAM as-is. Main findings: the sensor is not
authenticated (its RSA modulus is read from its own flash, no
certificate check) and the server Finished is not verified, so a
fake `138a:003f` device could inject an arbitrary image — tolerable
for enroll/verify testing, not for authentication. Beta diagnostics
(off by default, not ported) would record every swipe. No network,
subprocess or telemetry in the module; parsers are bounded; the
libfprint match threshold is not lowered; enrollment uses 8 stages.
The repository is young (2026-10-29, 16 commits, no release) and was
tested on a single sensor. Full report kept with the audit notes.

## Phase 2 (later, separate change): selective PAM

Only after the protocol above passes, including the wrong-finger
rejection and suspend/resume:

- Enable fingerprint auth per PAM service via
  `security.pam.services.<name>.fprintAuth` (e.g. `login`, `sudo`,
  `polkit-1`, the GNOME lock screen service), one or two services at
  a time, keeping the password as fallback. Do not flip everything at
  once.
- GNOME keyring caveat: fingerprint login cannot unlock the GNOME
  keyring, which needs the login password. With fingerprint-only GDM
  login the keyring stays locked and prompts separately (or apps
  fail to read secrets). Decide explicitly whether that trade-off is
  acceptable, or keep password login at GDM and use the fingerprint
  only for sudo/polkit/lock-screen re-authentication.
- Swipe-reader ergonomics: expect occasional retries; PAM timeouts
  and retry counts should be checked so a bad swipe never locks the
  user out of sudo.
