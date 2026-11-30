#!/usr/bin/env bash
### Script guards (the `cmp: command not found` and unbound-variable classes):
###  1. every external command used by each auto-update service script must
###     resolve to a package in THAT service's explicit environment.PATH.
###     Scripts are assembled from fragments (see assemble() below — keep in
###     sync with configurations/modules/misc/auto-update/default.nix);
###     when a fragment gains commands, extend NEED and/or the service PATH.
###  2. no `export PATH=` clobbering in home-manager activation blocks.
###  3. no unbound uppercase variable in an assembled flow (the
###     `ROLLED_BACK_FILE: unbound variable` class): `set -u` aborts without
###     the ERR trap, so only the EXIT trap's misleading rollback shows.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=test/lib-fragments.sh
source "$REPO/test/lib-fragments.sh"
AUDIR="$REPO/configurations/modules/misc/auto-update"
SVCNIX="$AUDIR/services.nix"
ENVNIX="$AUDIR/env.nix"
T=/tmp/opencode/shell-paths-test
rm -rf "$T"; mkdir -p "$T"

pass=0; fail=0
ok(){ pass=$((pass+1)); echo "PASS: $*"; }
ko(){ fail=$((fail+1)); echo "FAIL: $*" >&2; }

# kill/wait are shell builtins (reaping reboot waiters / the sleep-inhibitor
# holder); the rest are either shell syntax or covered by NEED/FUNCS/LOCALS below.
KEYWORDS='then if fi else elif do done while for continue return local set shift exit echo true break case esac in printf exec trap kill wait'

# command -> explicit PATH entry (keep in sync with environment.PATH).
# When services use the tight envs (env.nix), the actual PATH is a
# single ${env.<tier>}/bin — the test expands that env to its
# underlying pkgs/config constituents via ENV_CONTENTS below.
declare -A NEED=(
  [git]=pkgs.gitMinimal
  [nix]=config.nix.package
  [nix-env]=config.nix.package
  [nixos-rebuild]=config.system.build.nixos-rebuild
  [curl]=pkgs.curl
  [awk]=pkgs.gawk
  [sed]=pkgs.gnused
  [nvd]=pkgs.nvd
  [grep]=pkgs.gnugrep
  [sha256sum]=pkgs.coreutils
  [cut]=pkgs.coreutils
  [cat]=pkgs.coreutils
  [rm]=pkgs.coreutils
  [mkdir]=pkgs.coreutils
  [readlink]=pkgs.coreutils
  [cmp]=pkgs.diffutils
  [date]=pkgs.coreutils
  [head]=pkgs.coreutils
  [id]=pkgs.coreutils
  [basename]=pkgs.coreutils
  [env]=pkgs.coreutils
  [timeout]=pkgs.coreutils
  [sync]=pkgs.coreutils
  [mktemp]=pkgs.coreutils
  [chmod]=pkgs.coreutils
  [mv]=pkgs.coreutils
  [base64]=pkgs.coreutils
  [sleep]=pkgs.coreutils
  [df]=pkgs.coreutils
  [stat]=pkgs.coreutils
  [flock]=pkgs.util-linux.bin
  [wall]=pkgs.util-linux.bin
  [touch]=pkgs.coreutils
  [systemctl]=config.systemd.package
  [systemd-inhibit]=config.systemd.package
  [systemd-run]=config.systemd.package
  [runuser]=pkgs.util-linux.bin
  [notify-send]=pkgs.libnotify
)
declare -A ENV_CONTENTS=(
  [env.core]="pkgs.coreutils
pkgs.libnotify"
  [env.health]="pkgs.coreutils
pkgs.util-linux.bin
pkgs.libnotify
config.systemd.package
pkgs.gnugrep"
  [env.main]="pkgs.coreutils
pkgs.util-linux.bin
pkgs.libnotify
config.systemd.package
pkgs.gnugrep
config.nix.package
config.system.build.nixos-rebuild
pkgs.gitMinimal
pkgs.diffutils
pkgs.curl
pkgs.gawk
pkgs.gnused
pkgs.nvd"
)

# assemble <out> <fragment-spec>... — fragment-spec is "file:marker".
# Nix ${...} interpolations are stripped (values do not matter for PATH
# scanning; multi-line lib.optionalString wrappers stay inert).
assemble(){
  local out="$1"; shift
  : > "$out"
  local spec f m
  for spec in "$@"; do
    f="${spec%%:*}"; m="${spec#*:}"
    fragment "$f" "$m" >> "$out"
  done
  sed -E -i 's/\$\{[a-zA-Z0-9_.]+\}//g' "$out"
}

# Expected PATH contents per service are read live from default.nix pathX
# blocks (drift guard below); NEED above maps commands to those entries.
# Path blocks compose via `++` (pathMain = pathHealth ++ [...]); resolve the
# full entry set recursively so inherited packages count.
declare -A _PATH_SEEN=()
_path_block_recurse(){
  local block="$1" dep raw
  [[ -n "${_PATH_SEEN[$block]:-}" ]] && return 0
  _PATH_SEEN[$block]=1
  local text
  text=$(awk "/^  $block =/{f=1} f{print} f&&/\];/{exit}" "$SVCNIX")
  while IFS= read -r raw; do
    raw=$(sed -E 's/^\$\{//; s/\}$//' <<<"$raw")
    if [[ "$raw" == env.* ]]; then
      # expand tight env to its underlying pkgs/config set
      if [[ -n "${ENV_CONTENTS[$raw]:-}" ]]; then
        printf '%s\n' "${ENV_CONTENTS[$raw]}"
      else
        echo "$raw"
      fi
    else
      echo "$raw"
    fi
  done < <(grep -oE '\$\{(pkgs\.[a-zA-Z0-9_.-]+|config\.[a-zA-Z0-9_.-]+|env\.[a-z]+)\}' <<<"$text")
  for dep in $(grep -oE '\bpath[A-Z][A-Za-z]*\b' <<<"$text" | sort -u); do
    [[ "$dep" == "$block" ]] && continue
    _path_block_recurse "$dep"
  done
}
path_block_pkgs(){
  _PATH_SEEN=()
  _path_block_recurse "$1" | tr ' ' '\n' | grep -v '^$' | sort -u
}

# scan_prep <in> <out> — strip scanner noise, keep code:
# full-line comments, case labels (no parens, ending in `)` — `foo() {`
# definitions are kept — and `|`, `;`, `&&` inside double-quoted strings
# (state `"a|b|c"`, `"...; ..."` message texts). $(...) stays intact.
scan_prep(){
  sed -e ':j' -e '/\\$/N; s/\\\n//; tj' "$1" \
    | grep -v '^[ \t]*#' \
    | grep -v '^[ \t]*[^ ()]*).*' \
    | sed -e ':a' -e 's/\("[^"]*\)[|;]\([^"]*"\)/\1 \2/;ta' \
          -e ':b' -e 's/\("[^"]*\)&&\([^"]*"\)/\1 \2/;tb' > "$2"
}

check_service(){
  local svc="$1" script="$2" pathname="$3"
  local CANDS FUNCS LOCALS PATHPKGS cmd covered=0
  scan_prep "$script" "$T/prep-code.sh"
  CANDS=$(grep -oE '(^[ \t]*|[;&|][ \t]*|&&[ \t]*|\|\|[ \t]*|\$\([ \t]*)[a-z][a-z0-9_.-]*' "$T/prep-code.sh" \
    | sed -E 's/^[^a-z]*//' | sort -u)
  FUNCS=$(grep -oE '^[ \t]*[a-z_][a-z0-9_]*\(\)' "$T/prep-code.sh" \
    | sed -E 's/^[ \t]*([a-z_][a-z0-9_]*)\(\).*/\1/')
  LOCALS=$(grep -oE '^[ \t]*local [a-z0-9_ =]+' "$T/prep-code.sh" \
    | sed -E 's/^[ \t]*local //; s/=[^ ]*//g; s/ +/\n/g' | sort -u)
  PATHPKGS=$(path_block_pkgs "$pathname")
  while read -r cmd; do
    [[ -z "$cmd" ]] && continue
    if [[ " $KEYWORDS " == *" $cmd "* ]]; then continue; fi
    if grep -qFx "$cmd" <<<"$FUNCS"; then continue; fi
    if grep -qFx "$cmd" <<<"$LOCALS"; then continue; fi
    if grep -qF "\$$cmd" <<<"$(cat "$T/prep-code.sh")"; then continue; fi
    if [[ -n "${NEED[$cmd]:-}" ]] && grep -qFx "${NEED[$cmd]}" <<<"$PATHPKGS"; then
      covered=$((covered+1)); continue
    fi
    ko "[$svc] command '$cmd' has no package in service path (extend path, or NEED if new)"
  done <<<"$CANDS"
  ok "[$svc] path covers $covered external commands"
}

# ── assemble the four service scripts ──
assemble "$T/main.sh" \
  errors.nix:errors output.nix:output-core output.nix:output-render \
  notifier.nix:notifier-user notifier.nix:notifier-root \
  transaction.nix:transaction sync.nix:sync services.nix:main-flow
assemble "$T/failure.sh" \
  errors.nix:errors output.nix:output-core \
  notifier.nix:notifier-user notifier.nix:notifier-root \
  services.nix:failure-flow
assemble "$T/health.sh" \
  errors.nix:errors output.nix:output-core \
  notifier.nix:notifier-user notifier.nix:notifier-root \
  transaction.nix:transaction health.nix:health services.nix:health-flow
assemble "$T/pending.sh" \
  notifier.nix:notifier-user

for spec in "nixos-auto-update:$T/main.sh:pathMain" \
            "nixos-auto-update-notify-failure:$T/failure.sh:pathHealth" \
            "nixos-autoupdate-healthcheck:$T/health.sh:pathHealth"; do
  svc="${spec%%:*}"; rest="${spec#*:}"; script="${rest%%:*}"; pname="${rest##*:}"
  check_service "$svc" "$script" "$pname"
done

# user pending service: via env.core (coreutils + libnotify)
path_block_pkgs "pathCore" > "$T/pending-path"
CANDS=$(scan_prep "$T/pending.sh" "$T/prep-pending.sh" \
  && grep -oE '(^[ \t]*|[;&|][ \t]*|&&[ \t]*|\|\|[ \t]*|\$\([ \t]*)[a-z][a-z0-9_.-]*' "$T/prep-pending.sh" \
  | sed -E 's/^[^a-z]*//' | sort -u)
FUNCS=$(grep -oE '^[ \t]*[a-z_][a-z0-9_]*\(\)' "$T/prep-pending.sh" \
  | sed -E 's/^[ \t]*([a-z_][a-z0-9_]*)\(\).*/\1/')
LOCALS=$(grep -oE '^[ \t]*local [a-z0-9_ =]+' "$T/prep-pending.sh" \
  | sed -E 's/^[ \t]*local //; s/=[^ ]*//g; s/ +/\n/g' | sort -u)
covered=0
while read -r cmd; do
  [[ -z "$cmd" ]] && continue
  if [[ " $KEYWORDS " == *" $cmd "* ]]; then continue; fi
  if grep -qFx "$cmd" <<<"$FUNCS"; then continue; fi
  if grep -qFx "$cmd" <<<"$LOCALS"; then continue; fi
  if grep -qF "\$$cmd" <<<"$(cat "$T/prep-pending.sh")"; then continue; fi
  if [[ -n "${NEED[$cmd]:-}" ]] && grep -qFx "${NEED[$cmd]}" <<<"$(cat "$T/pending-path")"; then
    covered=$((covered+1)); continue
  fi
  ko "[pending] command '$cmd' has no package in service path"
done <<<"$CANDS"
ok "[pending] path covers $covered external commands"

# ── binary-level coverage (2026-09-26 `timeout`-in-core incident) ──
# The NEED/ENV_CONTENTS checks above match at *package* granularity, so a
# command whose binary was never ln -s'ed into the tier's $out/bin still
# passed: coreutils is in env.core while `timeout` was not linked there,
# so _deliver_pending_notification died with `command not found` and
# queued notifications were never delivered at login. Require the exact
# /bin/<cmd> link in the tier's bin list (env.nix coreBins + tier block).
tier_bins(){
  local tier="$1"
  {
    awk '/^  coreBins =/{f=1} f{print} f&&/^[[:space:]]*\];/{exit}' "$ENVNIX"
    if [[ "$tier" != core ]]; then
      awk "/^  ${tier}Bins =/{f=1} f{print} f&&/^[[:space:]]*\];/{exit}" "$ENVNIX"
    fi
  } | grep -oE '/bin/[a-zA-Z0-9_.+-]+' | sed 's|/bin/||' | sort -u
}

check_binaries(){
  local svc="$1" script="$2" tier="$3"
  local bins cands funcs locals cmd found=0
  scan_prep "$script" "$T/prep-code.sh"
  cands=$(grep -oE '(^[ \t]*|[;&|][ \t]*|&&[ \t]*|\|\|[ \t]*|\$\([ \t]*)[a-z][a-z0-9_.-]*' "$T/prep-code.sh" \
    | sed -E 's/^[^a-z]*//' | sort -u)
  funcs=$(grep -oE '^[ \t]*[a-z_][a-z0-9_]*\(\)' "$T/prep-code.sh" \
    | sed -E 's/^[ \t]*([a-z_][a-z0-9_]*)\(\).*/\1/')
  locals=$(grep -oE '^[ \t]*local [a-z0-9_ =]+' "$T/prep-code.sh" \
    | sed -E 's/^[ \t]*local //; s/=[^ ]*//g; s/ +/\n/g' | sort -u)
  bins=$(tier_bins "$tier" || true)
  while read -r cmd; do
    [[ -z "$cmd" ]] && continue
    if [[ " $KEYWORDS " == *" $cmd "* ]]; then continue; fi
    if grep -qFx "$cmd" <<<"$funcs"; then continue; fi
    if grep -qFx "$cmd" <<<"$locals"; then continue; fi
    if grep -qF "\$$cmd" <<<"$(cat "$T/prep-code.sh")"; then continue; fi
    if grep -qFx "$cmd" <<<"$bins"; then
      found=$((found+1))
    else
      ko "[$svc] '$cmd' has no /bin link in the $tier env bin list (binary-level coverage)"
    fi
  done <<<"$cands"
  ok "[$svc] $found binaries symlinked in $tier env"
}

for spec in "nixos-auto-update:$T/main.sh:main" \
            "nixos-auto-update-notify-failure:$T/failure.sh:health" \
            "nixos-autoupdate-healthcheck:$T/health.sh:health" \
            "pending:$T/pending.sh:core"; do
  svc="${spec%%:*}"; rest="${spec#*:}"; script="${rest%%:*}"; tier="${rest##*:}"
  check_binaries "$svc" "$script" "$tier"
done

# ── scanner hole: `systemd-run` sits mid-chain in notifier-root ──
# scan_prep only sees the first word of a continuation-joined line, so
# `runuser … env … systemd-run` never reaches the loops above (same for the
# `notify-send` right next to it) — the NEED entry alone would then protect
# nothing. The click-to-open waiter (notifier.nix) needs the real binary in
# every tier carrying that fragment, so assert the /bin link directly.
for tier in main health; do
  if tier_bins "$tier" | grep -qx 'systemd-run'; then
    ok "[$tier] systemd-run symlinked (open-log waiter, scanner-invisible)"
  else
    ko "[$tier] systemd-run missing from the $tier env bin list (open-log waiter)"
  fi
done

# ── scanner hole: `true` is an *argument* to systemd-inhibit, not a command ──
# transaction.nix probes the sleep/lid inhibitor with
# `systemd-inhibit … true`, and systemd-inhibit execvp's that argument
# through the tight PATH: `true` sits at no command position (the CANDS
# regex never sees it) and it is a shell keyword anyway, so both checks
# above skip it. A missing link made the probe die with
# `Failed to execute 'true': No such file or directory` and the inhibitor
# failed open (2026-11-15 incident). Assert the /bin link directly, in
# every tier carrying transaction.nix (main drives it; health shares it).
for tier in main health; do
  if tier_bins "$tier" | grep -qx 'true'; then
    ok "[$tier] true symlinked (systemd-inhibit probe, scanner-invisible)"
  else
    ko "[$tier] true missing from the $tier env bin list (sleep/lid inhibitor probe fails open)"
  fi
done

# ── bash -n syntax gate on assembled flows (catches broken `\`
# continuations and bad nesting — the PATH scan cannot see those) ──
check_syntax(){
  local svc="$1" script="$2"
  local resolved="$T/syntax-$svc.sh"
  # Resolve Nix interpolations to inert values, drop lib.optionalString
  # wrapper lines (keep their inner bash), de-escape ''${...} to ${...}.
  sed -e 's|\${lib\.optionalString.*'"''"'$|REMOVED_NIX_WRAPPER|' \
      -e "s|^ *''}$|REMOVED_NIX_WRAPPER|" \
      -e 's|\${lib[^}]*}|_lib_|g' \
      -e 's|\${[a-zA-Z0-9_.]*}|_|g' \
      -e "s|''\\\${|\\\${|g" \
      -e '/^ *REMOVED_NIX_WRAPPER$/d' \
      -e '/^ *_lib_$/d' "$script" > "$resolved"
  if bash -n "$resolved"; then
    ok "[$svc] bash -n clean"
  else
    ko "[$svc] bash syntax error"
  fi
}

for spec in "nixos-auto-update:$T/main.sh" \
            "nixos-auto-update-notify-failure:$T/failure.sh" \
            "nixos-autoupdate-healthcheck:$T/health.sh" \
            "pending:$T/pending.sh"; do
  svc="${spec%%:*}"; script="${spec#*:}"
  check_syntax "$svc" "$script"
done

# ── unbound-variable gate (the 2026-11-04 hp-240 incident) ──
# A `$VAR` referenced but never assigned kills the script under `set -u`
# *without* the ERR trap: an expansion error is not a simple-command failure,
# so there is no ERROR line and no `_fail` — only the EXIT trap's misleading
# "Rolling back the unfinished update transaction..." after a fully staged
# update. Static scan of the assembled flows: every referenced uppercase name
# must be assigned somewhere in that flow, or be listed in its allowlist
# (environment-provided names, plus names only reachable from functions the
# flow never calls — e.g. the transaction state the healthcheck includes but
# does not drive).
check_unbound(){
  local svc="$1" script="$2" allow="$3"
  local resolved="$T/unbound-$svc.sh" nostrings="$T/unbound-assign-$svc.sh" refs assigned missing
  # Nix ''${...} → bash ${...}; then drop Nix interpolations carrying spaces
  # (${lib...}, ${toString ...}, ${if ... then ... else ...}), bash refs with
  # a default/operator (${VAR:-x} is safe under `set -u`) and array indexes
  # (${PIPESTATUS[@]} — allowlisted below). Full-line comments go too: a
  # commented-out `ROLLED_BACK_FILE=...` must not count as an assignment.
  sed -e "s|''\\\${|\\\${|g" \
      -e '/^[[:space:]]*#/d' \
      -e 's|\${[^{}]* [^{}]*}||g' \
      -e 's|\${[A-Z][A-Z0-9_]*[-:+?=][^}]*}||g' \
      -e 's|\${[A-Z][A-Z0-9_]*\[[^}]*\]}||g' "$script" > "$resolved"
  refs=$(grep -oE '\$\{?[A-Z][A-Z0-9_]*\}?' "$resolved" \
    | sed -E 's/^\$\{?//; s/\}$//' | grep -v '^$' | sort -u || true)
  # Assignments are matched anywhere in the file (no order tracking): the
  # gate targets never-assigned names, the class that aborts every run.
  # Quoted strings are stripped first so `echo "FOO=1"` / `_debug "FLAKE=..."`
  # cannot masquerade as an assignment (the reference pass keeps them: refs
  # live inside quotes).
  sed -e 's/"[^"]*"//g' -e "s/'[^']*'//g" "$resolved" > "$nostrings"
  assigned=$({
    grep -oE '[A-Z][A-Z0-9_]*=' "$nostrings" | sed 's/=$//' || true
    grep -oE '\b(local|declare|readonly|export|typeset) +(-[a-zA-Z]+ +)*[A-Z][A-Z0-9_]*' \
      "$nostrings" | awk '{print $NF}' || true
    grep -oE '\bfor +[A-Z][A-Z0-9_]*' "$nostrings" | awk '{print $NF}' || true
  } | grep -v '^$' | sort -u || true)
  { printf '%s\n' "$allow" | tr ' ' '\n'; } | grep -v '^$' > "$T/unbound-allow-$svc" || true
  if [[ -s "$T/unbound-allow-$svc" ]]; then
    missing=$(comm -23 <(printf '%s\n' "$refs") <(printf '%s\n' "$assigned") \
      | { grep -vxF -f "$T/unbound-allow-$svc" || true; })
  else
    missing=$(comm -23 <(printf '%s\n' "$refs") <(printf '%s\n' "$assigned"))
  fi
  if [[ -n "$missing" ]]; then
    ko "[$svc] referenced but never assigned (dies under set -u, no ERR trap): $(tr '\n' ' ' <<<"$missing")"
  else
    ok "[$svc] no unbound uppercase variables"
  fi
}

check_unbound nixos-auto-update "$T/main.sh" \
  "AUTO_UPDATE_NOTIFY PIPESTATUS"
check_unbound nixos-auto-update-notify-failure "$T/failure.sh" \
  "AUTO_UPDATE_NOTIFY NOTIFIED_FILE"
check_unbound nixos-autoupdate-healthcheck "$T/health.sh" \
  "AUTO_UPDATE_NOTIFY BOOT_INSTALL_MAX_ATTEMPTS DEBUG_MODE LOCK_FILE NOTIFIED_FILE \
SYSTEM_PROFILE TRANSACTION_DIR TRANSACTION_ROOT"
check_unbound pending "$T/pending.sh" \
  "STATE_DIR"

# ── continuation gate: a lone `"..."` line is only valid as a `\`-continued
# argument. A missing backslash turns it into a bogus command (`"normal":
# command not found` seen in prod). bash -n cannot see this — scan payloads.
{
  for spec in errors.nix:errors output.nix:output-core output.nix:output-render \
              notifier.nix:notifier-user notifier.nix:notifier-root \
              transaction.nix:transaction sync.nix:sync health.nix:health \
              services.nix:main-flow services.nix:failure-flow services.nix:health-flow; do
    f="${spec%%:*}"; m="${spec#*:}"
    echo "FILE:$f:$m"
    fragment "$f" "$m"
  done
} > "$T/allfrag.txt"
if awk '/^FILE:/ { cur = $0; prev_bs = 0; next }
  {
    if ($0 ~ /^[ \t]*"[^"]*"[ \t]*$/ && ! prev_bs) {
      print "VIOLATION " cur " :: " $0
      bad = 1
    }
    prev_bs = ($0 ~ /\\$/)
  }
  END { exit bad }' "$T/allfrag.txt"; then
  ok "no orphaned quoted-string commands (continuations intact)"
else
  ko "orphaned quoted-string line would run as a command"
fi

# ── drift guard: EXPECTED path blocks exist in services.nix ──
for pname in pathMain pathHealth pathCore; do
  if grep -q "^  $pname =" "$SVCNIX"; then
    ok "path block $pname present in services.nix"
  else
    ko "path block $pname missing in services.nix"
  fi
done

# ── no mount-sandboxing on root services ──
BANNED='ProtectSystem|ProtectHome|PrivateTmp|PrivateDevices|ProtectKernelTunables|ProtectKernelModules|ProtectControlGroups|RestrictNamespaces|NoNewPrivileges|ReadWritePaths|ReadOnlyPaths'
for svc in nixos-auto-update nixos-auto-update-notify-failure nixos-autoupdate-healthcheck; do
  if awk "/systemd.services.$svc =.*\{/{f=1} f{print} f&&/^    \};\$/{exit}" "$SVCNIX" \
    | grep -Eq "^\s*($BANNED)\s*="; then
    ko "[$svc] mount-sandboxing key present (breaks nix builds, see module comments)"
  else
    ok "[$svc] no mount-sandboxing keys"
  fi
done

# ── no PATH clobbering in home-manager activation ──
if grep -rn 'export PATH=' "$REPO/home-manager/" | grep -v '\$PATH' | grep -q .; then
  grep -rn 'export PATH=' "$REPO/home-manager/" | grep -v '\$PATH' >&2
  ko "export PATH= without :\$PATH suffix in home-manager (clobbers later activation steps)"
else
  ok "no PATH clobbering in home-manager activation"
fi

echo "--- $pass passed, $fail failed ---"
(( fail == 0 ))
