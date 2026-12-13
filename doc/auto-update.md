# Auto-update

GLF-OS style automatic system updates: a machine follows the CI-composed *buffer* branch, bumps flake inputs, and stages the new generation with `nixos-rebuild boot` (no immediate activation). Opt-in per machine, off by default.

Module: `configurations/modules/misc/auto-update/` (options under `system.autoUpdate.*`).
CI: `.github/workflows/flake-autoupdate.yml` (see Lifecycle below).

Layout (one concern per file, contracts in each header): `default.nix`
(options + assertions), `services.nix` (systemd assembly + main flows),
`env.nix` (tight per-service `$out/bin` envs, single `PATH` entry per
service), `debug.nix` (verbose logging + dry-run transaction tests),
`errors.nix` (CODE → FR/EN catalogue, single source of truth for messages),
`output.nix` (status, logging, git filter), `notifier.nix` (immediate +
deferred bilingual notifications), `transaction.nix` (lock, traps, phases,
recovery, `_fail`), `sync.nix` (channel force-sync, flake inputs, rebuild),
`health.nix` (post-boot validation, the `validating` phase).

## Runtime envs (`env.nix`)

Each service gets a single `$out/bin` (no host `PATH` inherited) built by `env.nix` via `pkgs.runCommand` with explicit `ln -s` per binary — the closure stays minimal while the binaries keep their original store RPATHs to their libs. Three tiers (audit of every bare invocation in `configurations/modules/misc/auto-update/*.nix`, checked by `test/test-shell-paths.sh`):

- `core` (14): `base64 cat chmod date mkdir mktemp mv rm stat sync test timeout true notify-send`
- `health` (26): `core` + `basename env id readlink sleep touch flock runuser systemctl systemd-run systemd-inhibit grep`
- `main` (42): `core` + `basename cut df env head id readlink rm sha256sum sleep timeout touch flock runuser wall notify-send systemctl systemd-run systemd-inhibit nix nix-env nix-store nix-build nix-instantiate nixos-rebuild git cmp curl awk sed nvd`

Only bare invocations that rely on `PATH` are kept — absolute `${pkgs.*}/bin/*` calls and shell builtins (`printf`) are excluded. `services.nix` wires them as `pathCore` (per-user pending service), `pathHealth` (healthcheck + notify-failure services), `pathMain` (updater service).

Binary-level guard: `test/test-shell-paths.sh` also requires every bare command to be *symlinked* into its tier's bin list, not merely covered by a package — the package-granularity check alone passed while `timeout` was missing from `core` (2026-09-26 incident: `_deliver_pending_notification` died with `command not found`, so queued notifications were never delivered at login). The command scan only sees the *first* word of a continuation-joined line, so anything behind `runuser … env …` (`notify-send`, `systemd-run`) is invisible to both checks and gets a direct `/bin` assertion instead. Same hole for commands passed as *arguments* to another program: `systemd-inhibit … true` (the sleep/lid inhibitor probe) `execvp`s `true` through the tight PATH, and `true` is also a shell keyword the scanner skips — a missing link made the probe die with `Failed to execute 'true': No such file or directory` and the inhibitor failed open (2026-11-15 incident), so it gets a direct `/bin` assertion too.

Unbound-variable guard (same test): every uppercase name an assembled flow references must be assigned in that flow, or be allowlisted (environment-provided, or only reachable from functions the flow never calls). Under `set -u` an unbound expansion aborts the script *without* the ERR trap — an expansion error is not a simple-command failure — so there is no ERROR line, no `_fail`, no state file: only the EXIT trap's misleading `Rolling back the unfinished update transaction...` follows a fully built and boot-installed update (2026-11-04 hp-240 incident: `ROLLED_BACK_FILE` was referenced by the main flow but defined only in the health flow, so every run died right after the `nvd` diff and staged nothing).

`main` also covers nixos-rebuild-ng's own subprocess calls (audited from its 26.11 Python source — `test/test-auto-update-env-runtime.sh` pins them). Python has no shell, so bash builtins don't help: `test` (`set_profile`, `switch_to_configuration` — the 2026-09-20 `rebuild-boot` incident), `systemd-run` (boot prefix when systemd is up), `mkdir`/`nix-env` (profile set), `env -i` (elevated runs), plus `nix-store`/`nix-build`/`nix-instantiate` as edge-case insurance. `ssh`/`nix-copy-closure` (remote-only) and `$EDITOR` (edit action) stay out — unreachable from build/boot.

Build / inspect independently (no full system rebuild):

```bash
# which env will the service see? (system-wired, single PATH)
nix eval --raw '.#nixosConfigurations.vm-desktop-efi.config.systemd.services.nixos-auto-update.environment.PATH'
nix eval --raw '.#nixosConfigurations.vm-desktop-efi.config.systemd.user.services.nixos-auto-update-notify-pending.environment.PATH'

# what is inside each env? — standalone flake packages (no system eval)
nix build '.#nixos-auto-update-env-main'  && ls -1 result/bin | tr '\n' ' ' # 42
nix build '.#nixos-auto-update-env-health' && ls -1 result/bin | tr '\n' ' ' # 26
nix build '.#nixos-auto-update-env-core'   && ls -1 result/bin | tr '\n' ' ' # 14
# or all at once:
make env

# PATH hygiene guards (must stay green):
bash test/test-shell-paths.sh
bash test/test-auto-update-env-runtime.sh

# booted VM integration test (test/nixos/auto-update-vm.nix, healthcheck + one-shot rollback wiring, ~1 min):
# Uses the stock nixpkgs kernel and no QEMU user-mode NIC (eth0): the VM closure stays
# cacheable and the guests cannot reach the host or the Internet, only the test VLAN.
nix build '.#checks.x86_64-linux.auto-update-vm'

## How it works

Each timer run (`nixos-auto-update.service`, oneshot, low CPU/IO priority, skipped on battery via `ConditionACPower` unless `requireACPower = false`). The timer is monotonic (`OnBootSec` + `OnUnitInactiveSec`, default every 12h) — cadence drifts by design, no wall-clock anchoring. While suspended the monotonic clock is frozen, so the timer neither elapses nor wakes the machine by default; opt-in `wakeFromSuspend = true` (e.g. hp-240) programs an RTC wake alarm (`WakeSystem`) so a suspended machine resumes for its check — no effect when powered off (`Persistent` still covers the boot catch-up instead). Pre-checks first: free disk on `/nix/store` (`minDiskGB`) and on `/boot` (`minBootMB` — advisory only: below the threshold the run logs a warning and continues, it is never blocked there; a genuinely full ESP still fails the boot install with ENOSPC after a successful build, reported as `rebuild-boot`), internet connectivity with wait + retries (double gate: `cache.nixos.org` body must contain `StoreDir` — a captive portal answers HTTP 200 with a login page — *and* a short `git ls-remote` probe of the channel forge must succeed; the channel resolve itself is then retried in-run 3x/30s before failing as `channel-resolve`), per-phase `timeouts.*`; a colliding run exits `75` (stays green). Each run holds logind `sleep` + `handle-lid-switch` block inhibitors (`inhibitSleep`) for its whole execution (reboot countdown included), so no suspend/hibernate can freeze it mid-flight; the inhibitor holder has a 24h backstop in case the run dies without releasing it. The `sleep` lock makes logind refuse GNOME's idle suspend (gsd-power only consults gnome-session inhibitors, so it still attempts one at each idle timeout — the request fails); the `handle-lid-switch` lock covers logind's own lid handling, which ignores sleep blockers by default (`LidSwitchIgnoreInhibited=yes`) — without it, closing the lid would suspend the machine mid-run.

Smart behavior — unchanged state costs nothing:

1. **Source** — the channel revision is resolved fresh via `git ls-remote` (no nix tarball-cache staleness), then the machine-owned mirror clone in `/var/lib/nixos-auto-update/flake` is force-synced (`git fetch --force --depth 1 --update-shallow` + `reset --hard` + `clean -fdx`, verified against the resolved rev). The force-sync follows channel force-pushes (soak advances, phase jumps). Any incremental failure falls back to a fresh `git clone --depth 1 --no-tags` into `flake.new` + atomic `mv` (the previous tree is only dropped after the new one verifies). Tags are never fetched (`--no-tags` everywhere).
2. **Skip** — `(source-rev, lock-hash)` identical to the last fully successful run → exit immediately: no update, no rebuild, no generation spam.
3. **Build** — the channel tree is built tel quel, exactly as validated (`nixos-rebuild build` retried in-memory up to `buildMaxAttempts`, default 3, with `buildRetryDelaySeconds` between attempts — a pure build never mutates the system profile, so retrying before phase `applying` is safe — then `nixos-rebuild boot --flake <ref>#<configuration> --print-build-logs`). Explicit `--flake` is respected by the repo's `nixos-rebuild` wrapper (no auto-injection). Followed by an `nvd diff` summary between the previous profile generation and the staged profile — same generation resolution as the `report-changes` activation hook (`nix-env --list-generations`, incremental across double-stages). Failure keeps the running generation and logs an error (failures always notify, see below).
4. **Reboot** — only when the new generation changes `kernel` or `init` (the toplevel `init` is systemd, i.e. PID 1), and only when `allowReboot = true` (opt-in, e.g. hp-240). An `initrd`-only change deliberately does **not** count: the initrd is rebuilt by bumps that change nothing at runtime (hp-240 measured between nixpkgs `4d32be5` and `66c57d8`: kernel and systemd byte-identical, initrd moved on `plymouth-initrd-plugins`/`plymouth-initrd-themes` + `initrd-release`), and its content only applies at the next boot — which the staged generation already owns. The reboot then waits out a `rebootDelayMinutes` countdown (default 60): a critical notification announces the deadline — exactly one notice per run: the interactive one (with the "Ne pas redémarrer maintenant" button) when a graphical session is live, otherwise the actionless one — and the reboot is cancelled by clicking "Ne pas redémarrer maintenant" on it or by creating `/var/lib/nixos-auto-update/cancel-reboot` (e.g. `sudo touch …`) — the marker is consumed and a "reboot manually" notice is emitted instead. Only markers created once the deadline is announced count: stale ones (forgotten manual touch, late click on an old notice) are dropped. Each milestone (deadline, imminent, cancelled) is also broadcast with `wall` to all logged-in terminals (including terminal emulators), so CLI sessions see it too — `notify-send` alone only reaches graphical ones. Queued (headless) reboot notices are deliberately actionless: a late click must never decide anything. Otherwise a "reboot required / staged" notice is emitted — once per generation (see anti-spam).

   An interrupted countdown is never lost: while the running generation still differs from the profile one in `kernel`/`init`, the *unchanged-source* path (the only one that runs again once the source stops changing) detects it via `_reboot_pending`, logs a warning and runs the countdown again (2026-11-15 hp-240: a suspend froze the window for 10 h and a desktop-initiated reboot killed the run — nothing ever retried it, so the staged kernel sat unbooted behind a one-shot notice). A refusal is durable rather than one-shot: cancelling writes `/var/lib/nixos-auto-update/reboot-cancelled`, which suppresses every later reschedule until a new generation is staged or the machine boots into the current one (`rm` that file to resume); a stale refusal is dropped as soon as nothing is pending. Stopping the service while no transaction is in flight (systemd stop, desktop reboot during the countdown, `Ctrl-C` before the build) exits cleanly instead of reporting a bogus `boot-recovery` failure.

No garbage collection is performed (default nix behavior kept); rollback uses the 30 kept boot entries plus snapper/sanoid snapshots.

## Options

| Option | Default | Description |
|---|---|---|
| `enable` | `false` | Opt-in per machine profile. |
| `channel` | `"flake-autoupdate"` | Last soaked-green source commit followed (not the local `.branch`). |
| `configuration` | `null` (required) | `nixosConfigurations.<name>` to build — intentionally not `networking.hostName`. |
| `checkInterval` | `"12h"` | Check cadence (`OnUnitInactiveSec`, from previous run's end). Twice-daily absorbs manual rev bumps (every 3-4 days) within half a day. |
| `startDelay` | `"5min"` | First-check delay after boot (`OnBootSec`). Short like GLF-OS (`1min`) for prompt catch-up. |
| `randomizedDelay` | `"10min"` | Jitter per trigger (spread a fleet). Added on top of `startDelay` at boot, so worst case the first check runs ~15min after boot. |
| `allowReboot` | `false` | Reboot automatically on kernel/init change (behind a `rebootDelayMinutes` countdown, postponable). An initrd-only change never triggers it. |
| `rebootDelayMinutes` | `60` | Countdown before an automatic reboot, in minutes (checked once per minute). Touch `/var/lib/nixos-auto-update/cancel-reboot` during the window to cancel it (marker consumed — the refusal is then persisted in `reboot-cancelled`, so later runs do not reschedule it; delete that file to resume, reboot manually to activate the staged generation). An interrupted countdown (suspend/stop/power-off) is rescheduled by the next run. |
| `requireACPower` | `true` | Only run on AC power (`ConditionACPower`). Set `false` on transportables that are effectively always plugged in. |
| `wakeFromSuspend` | `false` | Wake the machine from suspend when the timer elapses (`WakeSystem`, RTC wake alarm). Needs RTC wake-alarm support; no effect when powered off. |
| `inhibitSleep` | `true` | Block suspend/hibernate and lid-switch handling (logind `sleep` + `handle-lid-switch` block locks) for the whole run — acquired after the run lock, held through the reboot countdown, released on every exit. The lid lock covers logind's own lid handling, which ignores sleep blockers by default: closing the lid mid-run would otherwise suspend. Fail-open with a warning when the locks cannot be taken; the holder is bounded to 24h as a crash backstop. |
| `notify` | `true` | Desktop notification on success/failure (see below). |
| `notifyIcon` | `"nix-snowflake-white"` | Icon name for desktop notifications. |
| `notifyTimeout` | `15000` | Display time in milliseconds (`-t`). Per notify-send(1), GNOME Shell ignores `-t` entirely (only critical persists there); honored by dunst/mako and Plasma (except critical). |
| `logFile` | `"/var/log/nixos-auto-update.log"` | Persistent text log (journald stays the binary source of truth). Rotated by logrotate (daily, 7 kept). |
| `minDiskGB` | `10` | Minimum free space on `/nix/store` (GiB) to start a run. |
| `minBootMB` | `200` | `/boot` free space (MiB) below which the run logs a warning only — never blocks. Advisory: one kernel+initrd copy per kept generation (~60 MiB each). |
| `buildMaxAttempts` | `3` | How many times to retry `nixos-rebuild build` within one run (in-memory loop). Systematic failures are retried again on the next timer run. |
| `buildRetryDelaySeconds` | `60` | Pause in seconds between two build attempts. |
| `timeouts.lsRemote` | `"5m"` | Budget for `git ls-remote` channel resolution. |
| `timeouts.fetch` | `"10m"` | Budget for the incremental channel force-sync. |
| `timeouts.clone` | `"30m"` | Budget for a fresh channel clone (fallback). |
| `timeouts.build` | `"1h"` | Budget for `nixos-rebuild build`. |
| `timeouts.boot` | `"1h"` | Budget for `nixos-rebuild boot` / `switch-to-configuration boot`. |
| `timeouts.internetWait` | `600` | How long to wait for connectivity (seconds) before giving up. |
| `healthCheck.enable` | `= enable` | Validate staged generations after boot. |
| `healthCheck.units` | desktop `display-manager`, else `sshd` | Units that must be active after a staged boot. |
| `healthCheck.requireNetwork` | `true` | Require a default IPv4 route (loopback excluded). |
| `healthCheck.checkFailedUnits` | `true` | Fail validation when any unit is failed (essential-boot signal). |
| `healthCheck.failedUnitsIgnore` | `[ ]` | Unit names ignored by `checkFailedUnits` (known-benign, unrelated failures). |
| `healthCheck.autoRollback` | `false` | Restore the previous healthy system as next boot generation on unhealthy staged boot (one-shot per staged generation; inhibit gate kept — human must clear it). |
| `healthCheck.timeout` | `120` | Settle budget in seconds for units that start after `multi-user.target` and for the default IPv4 route (the healthcheck polls instead of failing on the first probe). |

Example (test VM profile):

```nix
system.autoUpdate = {
  enable = true;
  configuration = "vm-cli-efi";
};
```

## Notifications

Journal (`journalctl -u nixos-auto-update.service`) is always written and is the source of truth; `logFile` keeps the persistent text copy. Every substantive line goes through `_status` (fd 5) or `_prefix_lines` (streamed command output: rebuild logs, `nvd` diff): uniform `[LEVEL]` lines under a single PID per run in both sinks, ANSI control sequences stripped. Desktop `notify-send` is best-effort, bilingual (FR/EN per user, from the systemd user session `LANG` when available), with a double gate:

- **Eval time**: real DE installed (`services.desktopManager.gnome.enable`), not just `marker.hostProfile`. Servers and headless profiles stay journal-only; queued delivery only applies to desktop builds with no active session at that moment.
- **Runtime**: an active graphical session must own `/run/user/<uid>/bus` (user other than a display-manager greeter: `gdm`, `lightdm`, `sddm`, `greeter`); otherwise the bilingual notification is queued in `/var/lib/nixos-auto-update/pending-notification` and delivered at the next graphical login by the per-user `nixos-auto-update-notify-pending.service` (dedup by id).
- **Failures**: a crash before notifying is covered by `nixos-auto-update-notify-failure.service` (`onFailure`), which reads the machine-readable CODE from the state file and notifies (or queues) accordingly.
- **Click to open the log**: failure notices (from `_fail`, `_notify_failure` and the healthcheck) carry a default action — "Ouvrir le log" / "Open log", in the recipient's language — that runs `xdg-open` on `logFile` in the default editor. The notice is sent from a transient systemd *user* unit (`_spawn_open_log_waiter`) because the root service exits right after notifying: a backgrounded `notify-send --wait` would die with it, while a user unit outlives the service, keeps the session's `DISPLAY`/`WAYLAND_DISPLAY` (imported by `systemd --user` at login) for the `xdg-open`, and is reaped at logout — `RuntimeMaxSec=86400` bounds a wait nobody ever clicks. Success notices stay actionless, and so does a *queued* copy: one delivered at the next login has no waiter behind it, so a headless failure is the one case where clicking is unavailable.
- **Anti-spam**: each generation notifies at most once — re-runs on an unchanged tree stay journal-only. Failures always notify.
- Icon: `notifyIcon` (default `nix-snowflake-white` monochrome, from the hicolor theme — rendered with the title by GNOME Shell).
- Branding: `--app-name="NixOS"` puts "NixOS" in the header (instead of "notify-send") with the event as title. A header *icon* would require a `.desktop` entry shipping the snowflake — none exists, so the icon stays with the title.

## Error catalogue

Every failure goes through `_fail CODE [detail]` (see `errors.nix`, the single source of truth — edit messages there, never in the fragments). The CODE lands in the journal, the state file (`failed|<date>|<CODE>|<pending|notified>`), and the notification:

| CODE | Meaning |
|---|---|
| `channel-resolve` | `git ls-remote` empty/failed after 3 in-run attempts (30s apart) — network or forge unreachable. |
| `flake-sync` | Incremental force-sync then fresh clone both failed. |
| `flake-lock-missing` | Synced tree has no `flake.lock`. |
| `rebuild-boot` | `nixos-rebuild boot` failed — running generation kept. |
| `disk-space` | `/nix/store` below `minDiskGB`. |
| `network-offline` | No connectivity after `timeouts.internetWait`. |
| `state-error` | Internal state unreadable/corrupt — manual action. |
| `boot-recovery` | Interrupted-transaction recovery incomplete — retried next run. |
| `boot-recovery-rolled-back` | Boot install kept failing — previous system restored. |
| `healthcheck-failed` | Staged boot unhealthy — updates inhibited until manual clear. |

## Monitoring

```bash
systemctl list-timers nixos-auto-update.timer
systemctl status nixos-auto-update.service
journalctl -u nixos-auto-update.service -n 50
sudo /run/current-system/sw/bin/nixos-rebuild list-generations | head
```

Manual run: `sudo systemctl start nixos-auto-update.service`.

## Lifecycle (OSTree-style buffer)

`flake-autoupdate` is a pointer at the last soaked-green source commit — pure mirror, never any robot commit. Humans write to the source, the workflow validates the exact committed tree and advances the pointer, machines follow the pointer and build the channel tree tel quel:

```
feat/auto-update ─┐ (earlier phases — validation only, never the pointer)
prepare/nixos-26.11┤
flake ────────────┘ (SOURCE_BRANCH: steady state)
        │  validate exact tree: test/*.sh + toplevel evals (green only)
        ▼
flake-autoupdate ◄── pointer advance after SOAK_RUNS (3) consecutive green
                     runs (the current green check counts as the Nth)
```

Soak rules (hardened): the pointer only ever moves to the exact SHA the
current run validated — if the source moved mid-run, the run defers to the
next one (no stale-tip advance on rapid pushes). History is explicitly
sorted by `createdAt` (API order is not contractual) and filtered to the
validated branch, so a red run elsewhere never stalls the soak.

Soak accounting lesson (learned the hard way): every green run on
`SOURCE_BRANCH` counts toward the soak — ordinary pushes included, not just
scheduled runs. Once the soak is banked, the *next* green run advances the
pointer immediately with no separate arming step (an empty commit does not
trigger a run at all: `paths-ignore` sees zero changed paths — use an
explicit `workflow_dispatch` instead). To freeze the pointer while testing,
point `SOURCE_BRANCH` away from the work branch: its runs then validate
only and can never advance the buffer.

- Workflow variables (top `env`): `SOURCE_BRANCH`, `BUFFER_BRANCH`, `SOAK_RUNS`, `MACHINES` (`vm-cli-efi vm-cli-bios` — EFI + BIOS with the real autoUpdate wiring, evaled only), `DRY_RUN`.
- CI builds the 3 `nixos-auto-update-env-*` packages instead of full toplevels: KBs not GBs (14G runners, throttled cache), and full builds can't catch runtime-only failures anyway — symlink envs always build green; the 2026-09-20 `test` incident only fires when nixos-rebuild-ng execs at service runtime, covered by `test-auto-update-env-runtime.sh`.
- Triggers: push to `flake` / `prepare/**` / `feat/**` (doc-only changes ignored) + cron every 2 days (`0 3 */2 * *`, only fires on the default branch, liveness) + manual `workflow_dispatch` (`advance_now`, `dry_run`). Every push is validated on its own branch; the pointer only follows `SOURCE_BRANCH`.
- `advance_now: true` (manual): moves the pointer immediately after green checks, skipping the soak — for phase changes.
- Broken tree: pointer stays, red run, manual arbitration. `GITHUB_TOKEN` (`contents: write`, `actions: read`) suffices while branches stay unprotected.
- Never move `flake-autoupdate` by hand — use `advance_now`.
- Input bumps are the human's job (`script/update-flake` on work branches); machines build the channel tree tel quel. The CI never touches `flake.lock`.

### Changing the base (phase change: feat → prepare → flake)

1. Edit `SOURCE_BRANCH` in `.github/workflows/flake-autoupdate.yml`, commit + push.
2. Actions tab → `flake-autoupdate` → Run workflow → branch holding the edit → check `advance_now` → Run. This moves the pointer to the new base (single force-push with lease); machines absorb the jump via their remote-clone fallback.
3. Done: later runs validate the new base and advance on soak; machines follow without any change.
4. Note: the soak counter counts runs, not content — the first runs after a repoint may advance quickly if soak was already banked. Watch the first advance, or wait one extra cycle before trusting it.

## Test protocol (persistent VM, not `build-vm`)

Target: `vm-cli-efi` (btrfs, ~2 vCPU / 2–3 GiB RAM / 40 GiB qcow2). ZFS specifics (`/export` ordering, snapshots) are validated on the ZFS host directly. `vm-cli-efi` and `vm-desktop-efi` carry the `autoUpdate` preset, centralized per machine in `machine.nix`.

1. On `prepare/nixos-26.11`: `nix build '.#iso-minimal'` → persistent ISO.
2. Create a persistent libvirt VM (EFI/OVMF, NAT): fresh qcow2 + ISO as cdrom.
3. Install inside the VM with `./install.sh` (disko layout).
4. In the VM, enable the block above, `nixos-rebuild switch --flake .#vm-cli-efi`.
5. Scenarios:
    - **a.** Timer fires → new generation staged (`boot`), running system untouched.
    - **b.** Reboot → new generation active, previous one still bootable from the menu.
    - **c.** Broken channel tree (bad input URL) → build fails, running generation kept, error in journal.
    - **d.** Channel force-push (soak advance, phase jump) → mirror follows via force-sync, no manual intervention.
    - **e.** CLI VM → journal-only, proving no desktop notification is attempted headless.
  - **f.** Unhealthy staged boot → on the VM as root, append `systemd.mask=display-manager.service` (desktop) or `systemd.mask=sshd.service` (server) to a copy of the current `/boot/loader/entries/*.conf`, reboot into it → healthcheck fails, `inhibited` written, updates stop; with `healthCheck.autoRollback = true` (temporary local rebuild) the previous system is re-pointed (one-shot). Delete the sabotaged entry afterwards.
  - **g.** Power cut during update → start the service, then `kill -KILL` its MainPID (or power off the VM) mid-run → `verify` shows the recovery lines and a clean rerun instead of a blind rebuild; needs `/nix/store` writable.
6. Acceptance: staged generations accumulate, rollback boots, timer + journal clean.

## Transaction (`prepared → applying → committed`, then `staged`/`validating` via markers)

Each run opens a transaction in `/var/lib/nixos-auto-update/update-transactions/current`
(`phase`, `old-system`, `boot-install-attempts`, max 3) under `flock --nonblock`
(collision exits `75`, kept green via `SuccessExitStatus`) with `ERR/HUP/INT/TERM/EXIT`
traps. `_recover_transaction()` runs first every time:

- `applying` + profile advanced (crash after `boot`, before `staged-system` was
  written) → reinstall boot from the already-built system profile (no flake or
  network needed), record `staged-system`/`previous-system`, then commit — the
  interrupted run is recovered, not replayed;
- `applying` + profile unchanged + attempts > 0 → drop the stale transaction and
  rebuild on this run: nixos-rebuild-ng updates the profile *before*
  `switch-to-configuration`, so there is no built generation to reinstall and
  the previous system is already the running one. The 3-attempt cap only applies
  when the profile advanced; a repeated pre-profile failure is retried on the
  next run. Exhausted advanced-profile attempts restore the previous system
  (`boot-recovery-rolled-back`) or preserve the transaction (`boot-recovery`);
- `restoring-*` → resume the restoration; anything else → drop the tracking dir.

`staged` and `validating` are logical stages after the transaction dir is gone:
`staged-system`/`previous-system` markers hand over to the post-boot healthcheck.
Rollback only drops the updater's own tracking state (plus a leftover `flake.new`).

## Post-boot healthcheck (the `validating` phase)

When the service stages a generation it records its store path in `/var/lib/nixos-auto-update/staged-system` plus the healthy pre-update generation in `previous-system`. After the next boot, `nixos-autoupdate-healthcheck.service` (oneshot, wanted by `multi-user.target`) compares: booted system ≠ staged → nothing to validate, silent exit. Booted == staged → validation boot:

- units in `healthCheck.units` must be `active` (default: `display-manager.service` on desktop profiles, `sshd.service` on servers — overridable per machine),
- default IPv4 route required when `healthCheck.requireNetwork` (loopback excluded, polled within `healthCheck.timeout` instead of depending on `network-online.target`),
- no unit in `failed` state when `healthCheck.checkFailedUnits` (essential-boot signal; names in `healthCheck.failedUnitsIgnore` are skipped),
- healthy → markers deleted, generation adopted, journal only (success never notifies),
- unhealthy → persistent `critical` bilingual notification + `inhibited` file (reason + date) + failed unit + structured state (`healthcheck-failed`). **Further auto-update runs stop** on the inhibit flag until a human deletes it — deliberate gate.
- with `healthCheck.autoRollback = true` (opt-in, default `false`): the previous healthy system is restored as next boot generation via `switch-to-configuration boot` (one-shot guard `rolled-back` per staged generation; the inhibit gate is kept regardless — a human must still clear it). With `allowReboot` also true the machine reboots into the restored system immediately, otherwise the notification explicitly says to reboot manually (until then the unhealthy system keeps running). No automatic reboot unless `allowReboot` is also true.

Options: `healthCheck.enable` (defaults to master `enable`), `units`, `requireNetwork` (default true), `checkFailedUnits` (default true), `failedUnitsIgnore` (default empty), `autoRollback` (default false), `timeout` (default 120s; the service allows 2h so a boot rollback can finish).

## Troubleshooting

- **CI `options.json` warning** (`builtins.derivation ... without a proper context`): known benign nix evaluation quirk, filtered in the workflow (exit code and real errors preserved).
- **Automatic boot rollback**: `boot.loader.systemd-boot.bootCounting` is enabled (3 tries) on all systemd-boot machines — a generation that never reaches `boot-complete.target` falls back to the previous one by itself. This only covers *unbootable* generations; a *bootable-but-sick* staged boot is still caught by the healthcheck inhibit (+ opt-in `healthCheck.autoRollback`), which also remains the only net on GRUB/BIOS machines. Manual rollback via the kept entries (`configurationLimit`) always works.
- **Service skipped on laptop**: `ConditionACPower` (default `requireACPower = true`) — plug in AC power, or set `requireACPower = false` on transportables.
- **Boot install fails with `ENOSPC` on `/boot` (seen 2026-10-04 on hp-240)**: the ESP fills up with one kernel+initrd copy per kept generation (`configurationLimit = 30`, ~60 MiB each — 30 copies ≈ 1.8 GiB on a 1 GiB ESP). The `minBootMB` pre-check only *warns* (it never blocks a run, since the 850 default produced false `boot-space` failures and froze updates); the real failure surfaces as `rebuild-boot` after the build. If stuck, delete old system generations (`nix-env -p /nix/var/nix/profiles/system --delete-generations …`, keep recent ones for rollback) then `switch-to-configuration boot` to prune `/boot`, and restart the service (the preserved transaction resumes the boot install without rebuilding). Structural fix: lower `configurationLimit` (`configurations/configs/bootloader/common.nix`) so kept copies fit the ESP.
- **Wake from suspend never fires**: `wakeFromSuspend` needs an RTC wake alarm (`/sys/class/rtc/rtc0/wakealarm` must exist and be writable); check `journalctl -u nixos-auto-update.timer` for wake-programming errors. It only resumes from suspend, never powers on a machine that is off.
- **Run fails as `channel-resolve` right after resume from suspend**: the service starts immediately on wake (`network-online.target` is already satisfied from before suspend, NetworkManager reconnects async) while the wifi is only half back (associated without upstream, captive portal). The connectivity wait now gates on both the cache body and a forge probe, and the resolve is retried 3x/30s in-run — a failure at this point means the forge stayed unreachable for minutes, will retry on the next run.
- **No network at boot-time runs**: service orders after `network-online.target`; check `journalctl` for fetch errors.
- **Update vs GC ordering**: the service has `After=nix-gc.service`, and `nix-gc` has an `ExecStartPre` `flock -w 3h` on the update lock plus the service's own `ExecStartPre` polling `systemctl is-active nix-gc` (2h cap). `nix-gc` must not carry `After=nixos-auto-update.service` too: together with the updater's `After=nix-gc.service` that is a systemd ordering cycle. Whichever starts second waits; a GC timeout fails the weekly run rather than collecting mid-build.
- **`configuration` assertion**: set it to the exact `machine.nix` key (`vm-cli-efi`, `hp-probook`, …), not the hostname.
- **Fails behind proxy/VPN**: same requirements as a manual `nixos-rebuild boot`.
- **`[Errno 2]` on a binary right after an env fix (`test`, `systemd-run`, …)**: the service executes under the *running* generation's `PATH`, not the staged one — a tight-PATH service cannot self-heal a PATH gap (seen 2026-09-20: `test` fixed in `04c9469`, next run failed on `systemd-run` from the old env). One-time manual recovery with a full user PATH, then the timer resumes on the fixed env — do NOT delete the transaction dir, recovery commits it:
  ```bash
  sudo nixos-rebuild switch --flake /var/lib/nixos-auto-update/flake#vm-desktop-efi
  # (or `boot` + reboot; replace vm-desktop-efi with your configuration)
  ```
