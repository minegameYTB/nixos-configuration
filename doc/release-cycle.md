# Release cycle — values coupled to the NixOS release

Everything in this repo that embeds the release number (`YY.MM`), and what to do
with it when the repo moves to a new NixOS release.

Generalized from the 26.11 promotion: the Zen Browser search whitelist
(`knownReleases`) was the one functional value missed by the squash — `@nx` /
`@nxOpt` silently pointed at `unstable` because `"26.11"` was absent from the
list. Everything else was already handled (channel bump, `stateVersion`,
branch model), so this page exists to make the next cycle a checklist instead
of a memory test.

> Branch mechanics for a cycle (`.branch`, `SOURCE_BRANCH`, buffer soak) are
> documented in [`auto-update.md`](auto-update.md); this page only covers
> **release-numbered values**.

## 1. Functional — must change

### 1.1 `nixpkgs-main` channel — `flake.nix`

```nix
nixpkgs-main.url = "github:NixOS/nixpkgs/nixos-26.11";
```

The actual bump. Everything derived (`lib.trivial.release`, ISO names,
`system.nixos.label`, package versions) follows from this one line.

### 1.2 Zen Browser search channels — `home-manager/config-modules/zen-browser/default.nix`

The `@nx` (packages) and `@nxOpt` (options) search engines build their URL from
a **whitelist of releases search.nixos.org exposes**:

```nix
knownReleases = [
  "26.05"
  "26.11"
];
mm = lib.trivial.release;
channelVersion = if builtins.elem mm knownReleases then mm else "unstable";
```

- Add the new release to the list when it appears on search.nixos.org.
- Drop a release when the site drops it (a stale id still works — the site
  redirects unknown/removed channels to its default — but you search the wrong
  channel without noticing).
- The `unstable` fallback is only correct for a pre-release cycle that is not
  published yet; a released-but-forgotten entry is the failure mode this page
  exists for.

**Discover the current channel list** (the site is a JS app; the list is baked
into its bundle as `nixosChannels`):

```bash
js=$(curl -s https://search.nixos.org/packages | grep -o '/static/js/index\.[a-z0-9]*\.js' | head -1)
curl -s "https://search.nixos.org$js" \
  | grep -o "nixosChannels:JSON.parse('[^']*'" \
  | sed "s/.*JSON.parse('//; s/'$//" \
  | jq -r '.channels[] | "\(.id)\t\(.status)"'
```

Current output (2026-12-06):

```
26.05	deprecated
26.11	stable
unstable	rolling
```

### 1.3 Branch model — `.branch` + workflow + `doc/auto-update.md`

Hand-duplicated in three places; update them together (details in
[`auto-update.md`](auto-update.md), "Changing the base"):

1. `.branch` (repo root)
2. `SOURCE_BRANCH` in `.github/workflows/flake-autoupdate.yml`
3. The diagrams/steps in `doc/auto-update.md`

## 2. Review — decide each cycle, do not change blindly

### 2.1 Previous-stable pin — `nixpkgs-25-11` / `pkgs2511` (dropped)

The previous-stable pin existed only to ship `catppuccin-cursors.mochaDark`
at version `2.0.0`, the same version `nixpkgs-main` already carried on 26.11
(the stylix cursor had meanwhile moved to the NUR `aosp-cursors` theme). It
bought no different version, so it was **dropped**: the input
`nixpkgs-25-11`, the overlay attribute `pkgs2511` and the
`home-manager/features/desktop-core.nix` call site are gone —
`catppuccin-cursors.mochaDark` came straight from `pkgs`. That cursor
package has since been dropped from `desktop-core.nix` entirely (only
the NUR `aosp-cursors` theme remains).

If a previous-stable pin is ever needed again, add it back as
`nixpkgs-<release>` / `pkgs<release>` in `flake.nix` + `overlay.nix` and
point the call sites at it (e.g. `nixpkgs-27-05` / `pkgs2705`).

### 2.2 Pinned inputs carrying a release comment — `flake.nix`

```nix
# Home-manager - release-26.11 (30 Nov 2026)
# Stylix - master (28 Nov 2026)
```

Comment-only, but they record which release a pin tracks — refresh when the
pin moves. `nixpkgs-pr` is independent of the release cycle and needs no
action here.

## 3. Do NOT change

| Value | Where | Why |
|---|---|---|
| `system.stateVersion = "24.05"` | `configurations/configuration.nix` | Set once at install; bumping it changes migration semantics. Never bump casually. |
| `home.stateVersion = "26.05"` | `home-manager/home.nix` | Same, Home Manager side. |

Containers inherit the host value automatically
(`nixos-containers.nix` passes `config.system.stateVersion`), so no container
file is release-coupled.

## 4. Auto-derived — no action

These read the release from nixpkgs itself and follow `nixpkgs-main`
automatically:

- `iso/common.nix` — image `baseName`, `volumeID`, `versionStr`
- `pkgs/nixos-config/default.nix` — package `version`
- `configurations/configs/common/system-opts/version.nix` — `IMAGE_VERSION` /
  `system.nixos.label` (the initrd's copy of the file deliberately strips
  `IMAGE_VERSION`, see the comment there — that keeps the initrd from being
  rebuilt on every bump)
- `script/update-flake` — reads `lib.version` from the lock for the commit
  subject

## 5. Cosmetic — doc/comment examples

Stale examples are harmless but accumulate; refresh opportunistically:

- `doc/ISO.md` — naming examples (`nixos-26.05.a1b2c3d.main-GNOME.iso`) and
  GRUB label examples
- `doc/containers.md` — `stateVersion` comment in the module signature block
  (said `(26.05)`, actual host value is `24.05` — fixed alongside this page)
- `configurations/configs/common/system-opts/version.nix` — bootspec label
  comment example
- `configurations/configs/overlays/xz.nix` — `Downgrade 5.8.3 (nixpkgs 26.05)`
  comment (xz is 5.8.4 on both 26.05 and 26.11; the override forces 5.8.1
  regardless, so only the parenthetical is stale)
- `.github/workflows/flake-autoupdate.yml` — migration-path comment
  (historical record, fine to keep)
- `home-manager/home.nix.bak` — tracked backup still carrying
  `home.stateVersion = "24.05"`; picked up by the §6 sweep, not the live value

## 6. Verification

```bash
# 1. Which release does the config actually evaluate to?
nix eval --raw .#nixosConfigurations.hp-probook.config.system.nixos.release
# → 26.11

# 2. What channels does search.nixos.org expose? (§1.2 one-liner)
# → must contain the release from step 1

# 3. What channel do the @nx / @nxOpt engines hit?
nix eval --json \
  '.#homeConfigurations."minegame@x86_64-linux".config.programs.zen-browser.profiles.default.search.engines.nixosPkgSearch.urls'
# → [{"template":"https://search.nixos.org/packages?channel=26.11&query={searchTerms}"}]

# 4. Sweep for leftover release literals
grep -rn --exclude-dir=.git --exclude=flake.lock \
  -E '"2[0-9]\.[0-9]{2}"|nixos-2[0-9]\.[0-9]{2}' \
  --include='*.nix' --include='*.sh' --include='*.yml' --include='*.md' .
# → only the values listed in §3 (stateVersion), §1 (current release) and §5 (cosmetic)
```

## 7. History

| Cycle | What happened |
|---|---|
| 26.11 (2026-11-30, squash `791b97f`) | `knownReleases` missed → `@nx`/`@nxOpt` on `unstable`; fixed later in `c57f0fa`. Everything else clean (verified by audit: `.branch`, `SOURCE_BRANCH`, `nixpkgs-main`, `stateVersion` all correct). |
