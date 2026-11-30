#!/usr/bin/env bash
### Logic tests for the auto-update shell fragments (no duplication):
### sources the real functions from configurations/modules/misc/auto-update/
### via test/lib-fragments.sh, stubs runuser/id/notify-send, and checks the
### bilingual notifier + dedup + health logic.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=test/lib-fragments.sh
source "$REPO/test/lib-fragments.sh"
T=/tmp/opencode/autoupdate-test
rm -rf "$T"; mkdir -p "$T/fakebin" "$T/rundir"

pass=0; fail=0
ok(){ pass=$((pass+1)); echo "PASS: $*"; }
ko(){ fail=$((fail+1)); echo "FAIL: $*" >&2; }

# ── resolve Nix interpolations in fragments with test values ──
fragment errors.nix errors > "$T/errors.func"
fragment output.nix output-core > "$T/output.func"
fragment output.nix output-render > "$T/output-render.func"
fragment notifier.nix notifier-user > "$T/notifier-user.func"
fragment notifier.nix notifier-root > "$T/notifier-root.func"
fragment notifier.nix notifier-once > "$T/notifier-once.func"
fragment notifier.nix reboot-waiter > "$T/notifier-waiter.func"
fragment health.nix health > "$T/health.func"
fragment transaction.nix write-marker > "$T/write-marker.func"
fragment transaction.nix transaction > "$T/transaction.func"
sed -i "s|''\${|\${|g" "$T/transaction.func"
# shellcheck disable=SC2016 # literal ${...} pattern, must not expand
sed -e 's|\${toString notifyTimeout}|15000|' -e 's|\${notifyIcon}|nix-snowflake-white|' \
  "$T/notifier-user.func" > "$T/nu.func"
# shellcheck disable=SC2016 # literal ${...} pattern, must not expand
sed -e 's|\${toString notifyTimeout}|15000|' -e 's|\${notifyIcon}|nix-snowflake-white|' \
    -e 's|\${openLogScript}|/nix/store/test-open-log|' \
  "$T/notifier-root.func" > "$T/nr.func"
# shellcheck disable=SC2016 # literal ${...} pattern, must not expand
sed -e 's|\${notifyIcon}|nix-snowflake-white|' \
  "$T/notifier-waiter.func" > "$T/nw.func"
# Fragments carry Nix `''${...}` escapes: resolve them to plain bash ${...}.
sed -i "s|''\${|\${|g" "$T/nu.func" "$T/nr.func" "$T/nw.func" "$T/output-render.func"
# ── click-to-open waiter body (failure notice → xdg-open the log) ──
fragment notifier.nix open-log-waiter-script > "$T/ol.func"
# shellcheck disable=SC2016 # literal ${...} pattern, must not expand
sed -e "s|''\${|\${|g" \
    -e 's|\${notifyIcon}|nix-snowflake-white|g' \
    -e 's|\${pkgs\.[a-zA-Z0-9._-]*}|/nix/store/test-pkg|g' \
  "$T/ol.func" > "$T/ol.sh"
if bash -n "$T/ol.sh"; then ok "open-log waiter extracted intact"; else ko "open-log waiter extraction broken"; fi
# errors.toBash is Nix-generated; emulate the two codes under test.
cat > "$T/errors.func" <<'EOF'
_err_lookup() {
  case "$1:$2" in
    rebuild-boot:urgency) printf '%s' "critical" ;;
    rebuild-boot:title_fr) printf '%s' "Mise à jour NixOS — Reconstruction échouée" ;;
    rebuild-boot:body_fr) printf '%s' "La reconstruction du système a échoué." ;;
    rebuild-boot:title_en) printf '%s' "NixOS Update — Rebuild failed" ;;
    rebuild-boot:body_en) printf '%s' "System rebuild failed." ;;
    state-error:urgency) printf '%s' "critical" ;;
    state-error:title_fr) printf '%s' "Mise à jour NixOS — État incohérent" ;;
    state-error:body_fr) printf '%s' "L’état interne de mise à jour est corrompu." ;;
    state-error:title_en) printf '%s' "NixOS Update — Inconsistent state" ;;
    state-error:body_en) printf '%s' "The updater internal state is inconsistent." ;;
    *) printf '%s' "" ;;
  esac
}
EOF
# shellcheck disable=SC2016 # literal ${...} pattern, must not expand
sed -e 's|\${lib.escapeShellArgs cfg.healthCheck.units}|sshd.service cron.service|' \
    -e 's|\${lib.boolToString cfg.healthCheck.requireNetwork}|true|' \
    -e 's|\${lib.boolToString cfg.healthCheck.checkFailedUnits}|true|' \
    -e "s|''\\\${PROC_NET_ROUTE:-/proc/net/route}|\${PROC_NET_ROUTE}|" \
    -e "s|''\\\${AUTO_UPDATE_BOOTED_SYSTEM:-/run/booted-system}|\${AUTO_UPDATE_BOOTED_SYSTEM}|" \
    -e 's|\${lib.boolToString cfg.healthCheck.autoRollback}|false|' \
    -e 's|\${lib.boolToString cfg.allowReboot}|false|' \
  "$T/health.func" > "$T/health.resolved"
# (Nix `''${...}` escapes resolved globally below with the `true` variant.)
# shellcheck disable=SC2016 # literal ${...} pattern, must not expand
sed -e 's|\${lib.escapeShellArgs cfg.healthCheck.units}|sshd.service cron.service|' \
    -e 's|\${lib.boolToString cfg.healthCheck.requireNetwork}|true|' \
    -e 's|\${lib.boolToString cfg.healthCheck.checkFailedUnits}|true|' \
    -e "s|''\\\${PROC_NET_ROUTE:-/proc/net/route}|\${PROC_NET_ROUTE}|" \
    -e "s|''\\\${AUTO_UPDATE_BOOTED_SYSTEM:-/run/booted-system}|\${AUTO_UPDATE_BOOTED_SYSTEM}|" \
    -e 's|\${lib.boolToString cfg.healthCheck.autoRollback}|true|' \
    -e 's|\${lib.boolToString cfg.allowReboot}|false|' \
  "$T/health.func" > "$T/health.true"
# shellcheck disable=SC2016 # literal ${...} pattern, must not expand
sed -e 's|\${lib.escapeShellArgs cfg.healthCheck.units}|sshd.service cron.service|' \
    -e 's|\${lib.boolToString cfg.healthCheck.requireNetwork}|true|' \
    -e 's|\${lib.boolToString cfg.healthCheck.checkFailedUnits}|true|' \
    -e "s|''\\\${PROC_NET_ROUTE:-/proc/net/route}|\${PROC_NET_ROUTE}|" \
    -e "s|''\\\${AUTO_UPDATE_BOOTED_SYSTEM:-/run/booted-system}|\${AUTO_UPDATE_BOOTED_SYSTEM}|" \
    -e 's|\${lib.boolToString cfg.healthCheck.autoRollback}|true|' \
    -e 's|\${lib.boolToString cfg.allowReboot}|true|' \
  "$T/health.func" > "$T/health.rb"
sed -i "s|''\${|\${|g" "$T/health.resolved" "$T/health.true" "$T/health.rb"

if grep -q '^[ \t]*_notify_all_users() {' "$T/nr.func" && grep -q '_notify_user' "$T/nr.func"; then
  ok "notifier-root extracted intact"
else
  ko "notifier-root extraction broken"
fi
if grep -q '^[ \t]*_notify_reboot_waiter() {' "$T/nw.func" && grep -q '_notify_reboot_with_actions' "$T/nw.func"; then
  ok "reboot-waiter extracted intact"
else
  ko "reboot-waiter extraction broken"
fi
if grep -q '^[ \t]*check_health() {' "$T/health.resolved"; then
  ok "health extracted intact"
else
  ko "health extraction broken"
fi
if grep -q '^_err_lookup() {' "$T/errors.func"; then ok "errors stub in place"; else ko "errors stub missing"; fi
if grep -q '^[ \t]*_write_marker() {' "$T/write-marker.func"; then
  ok "write-marker extracted intact"
else
  ko "write-marker extraction broken"
fi
if grep -q '^[ \t]*_attempt_boot_installation() {' "$T/transaction.func"; then
  ok "transaction extracted intact"
else
  ko "transaction extraction broken"
fi

# ── stubs ──
cat > "$T/fakebin/id" <<'EOF'
#!/usr/bin/env bash
# maps Codes/uids/1000... no: id -nu <uid>
if [[ "${1:-}" == "-nu" ]]; then
  case "${2:-}" in
    1000) echo minegame;;
    120) echo gdm;;
    121) echo lightdm;;
    122) echo other;;
    *) exit 1;;
  esac
else
  exit 1
fi
EOF
cat > "$T/fakebin/runuser" <<'EOF'
#!/usr/bin/env bash
echo "RUNUSER: $*" >> "$CALLS"
exit 0
EOF
cat > "$T/fakebin/timeout" <<'EOF'
#!/usr/bin/env bash
# drop --signal/--kill-after/duration, exec the rest
args=()
skip=0
for a in "$@"; do
  if (( skip > 0 )); then skip=$((skip-1)); continue; fi
  case "$a" in
    --signal|--kill-after) skip=1; continue;;
    --signal=*|--kill-after=*) continue;;
    --) continue;;
    [0-9]*s|[0-9]*m|[0-9]*h) [[ "${#args[@]}" -eq 0 ]] && continue;;
  esac
  args+=("$a")
done
exec "${args[@]}"
EOF
chmod +x "$T/fakebin/"*
export PATH="$T/fakebin:$PATH"
export CALLS="$T/calls.log"

# ── durable atomic markers ──
marker_out=$(WORKDIR="$T/rundir" MARKER_VALUE="src lock" bash -c '
  source "$1"
  _write_marker "$WORKDIR/marker" "$MARKER_VALUE"
  cat "$WORKDIR/marker"
' _ "$T/write-marker.func")
if [[ "$marker_out" == "src lock" ]] && ! ls "$T/rundir"/.marker.* >/dev/null 2>&1; then
  ok "marker write is atomic (no temp left)"
else
  ko "marker write broken"
fi

# shellcheck disable=SC2016 # literal ${...} pattern, must not expand
stage_line=$(grep -n '^      _write_marker "\$STAGED_FILE"' configurations/modules/misc/auto-update/services.nix | cut -d: -f1 | head -1)
commit_line=$(grep -n '^      _commit_transaction$' configurations/modules/misc/auto-update/services.nix | cut -d: -f1 | head -1)
if [[ -n "$stage_line" && -n "$commit_line" && "$stage_line" -lt "$commit_line" ]]; then
  ok "staged marker written before transaction commit"
else
  ko "marker/commit order broken"
fi

# The unchanged-source shortcut exits 0; it must commit the (empty)
# transaction it opened first, or the EXIT trap logs a bogus rollback.
# shellcheck disable=SC2016 # literal ${...} pattern, must not expand
skip_line=$(grep -nF 'if [[ -n "$last_ok" && "$last_ok" == "$SRC_ID $LOCK_HASH" ]]; then' \
  configurations/modules/misc/auto-update/services.nix | cut -d: -f1 | head -1)
skip_block=$(awk -v s="$skip_line" 'NR >= s { print; if (NR > s && /^      fi$/) exit }' \
  configurations/modules/misc/auto-update/services.nix)
skip_commit=$(grep -n '^        _commit_transaction$' <<<"$skip_block" | cut -d: -f1)
skip_exit=$(grep -n '^        exit 0$' <<<"$skip_block" | cut -d: -f1)
if [[ -n "$skip_line" && -n "$skip_commit" && -n "$skip_exit" && "$skip_commit" -lt "$skip_exit" ]]; then
  ok "unchanged-source skip commits its empty transaction before exit"
else
  ko "unchanged-source skip exits with an active transaction"
fi

# ── recovery installs from the built profile, not an empty flake ──
attempt_out=$(WORKDIR="$T/rundir" bash -c '
  set -euo pipefail
  source "$1"
  _status() { :; }
  TRANSACTION_DIR="$WORKDIR/attempt-txn"
  BOOT_INSTALL_MAX_ATTEMPTS=3
  mkdir -p "$TRANSACTION_DIR"
  printf "0\n" > "$TRANSACTION_DIR/boot-install-attempts"
  _switch_boot_to_system() { echo "SWITCH:$1"; }
  _install_boot_configuration() { echo INSTALL; }
  _attempt_boot_installation /nix/store/new-system
  _attempt_boot_installation
  cat "$TRANSACTION_DIR/boot-install-attempts"
' _ "$T/transaction.func")
if [[ "$attempt_out" == *"SWITCH:/nix/store/new-system"* && "$attempt_out" == *"INSTALL"* \
  && "$(tail -1 <<<"$attempt_out")" == "2" ]]; then
  ok "recovery boots the built profile; normal path still rebuilds"
else
  ko "boot-install dispatch broken"
fi

recovery_out=$(WORKDIR="$T/rundir" bash -c '
  set -euo pipefail
  source "$1"
  _status() { :; }
  T="$2"
  TRANSACTION_DIR="$T/txn"
  SYSTEM_PROFILE="$T/profile"
  PREVIOUS_FILE="$T/previous-system"
  STAGED_FILE="$T/staged-system"
  ROLLED_BACK_FILE="$T/rolled-back"
  BOOT_INSTALL_MAX_ATTEMPTS=3
  TRANSACTION_ACTIVE=1
  TRANSACTION_RECOVERED=0
  TRANSACTION_AUTO_ROLLED_BACK=0
  mkdir -p "$TRANSACTION_DIR" "$T/new/bin" "$T/old/bin"
  ln -s "$T/new" "$SYSTEM_PROFILE"
  printf "%s\n" "$T/old" > "$TRANSACTION_DIR/old-system"
  printf "0\n" > "$TRANSACTION_DIR/boot-install-attempts"
  printf "applying\n" > "$TRANSACTION_DIR/phase"
  _attempt_boot_installation() { echo "ATTEMPT:$1"; }
  _commit_transaction() { echo COMMITTED; }
  _write_marker() { echo "MARKER:$(basename "$1"):$2"; }
  _preserve_transaction_for_recovery() { echo PRESERVED; }
  _restore_previous_system() { echo RESTORED; }
  _recover_transaction
  echo "RECOVERED:$TRANSACTION_RECOVERED"
' _ "$T/transaction.func" "$T/recovery")
if [[ "$recovery_out" == *"ATTEMPT:$T/recovery/new"* \
  && "$recovery_out" == *"MARKER:previous-system:$T/recovery/old"* \
  && "$recovery_out" == *"MARKER:staged-system:$T/recovery/new"* \
  && "$recovery_out" == *"COMMITTED"* && "$recovery_out" == *"RECOVERED:1"* ]]; then
  ok "recovery records staged/previous and commits"
else
  ko "recovery markers broken"
fi

retry_out=$(WORKDIR="$T/rundir" bash -c '
  set -euo pipefail
  source "$1"
  _status() { :; }
  T="$2"
  TRANSACTION_DIR="$T/txn"
  TRANSACTION_ROOT="$T"
  SYSTEM_PROFILE="$T/profile"
  BOOT_INSTALL_MAX_ATTEMPTS=3
  TRANSACTION_ACTIVE=1
  TRANSACTION_PRESERVE_ON_FAILURE=0
  mkdir -p "$TRANSACTION_DIR" "$T/old"
  ln -s "$T/old" "$SYSTEM_PROFILE"
  printf "%s\n" "$T/old" > "$TRANSACTION_DIR/old-system"
  printf "1\n" > "$TRANSACTION_DIR/boot-install-attempts"
  printf "applying\n" > "$TRANSACTION_DIR/phase"
  _restore_previous_system() { echo RESTORED; }
  _recover_transaction
  echo "ACTIVE:$TRANSACTION_ACTIVE"
' _ "$T/transaction.func" "$T/retry")
if [[ "$retry_out" == *"ACTIVE:0"* && "$retry_out" != *"RESTORED"* && ! -d "$T/retry/txn" ]]; then
  ok "unchanged profile after boot failure → fresh retry, no restore"
else
  ko "unchanged-profile recovery restored instead of retrying"
fi

# shellcheck disable=SC2016 # literal ${...} pattern, must not expand
BASE_PRELUDE='
log() { :; }
_status() { :; }
STATE_DIR="/tmp/opencode/autoupdate-test/state"
STATE_FILE="$STATE_DIR/last-rebuild-status"
LOG_FILE="$STATE_DIR/test.log"
PENDING_NOTIFICATION_FILE="$STATE_DIR/pending-notification"
NOTIFICATION_TIMEOUT=15s
mkdir -p "$STATE_DIR"
'

run_notify_all(){
  local rundir="$1" notif="$2" lang="${3:-en}"
  : > "$CALLS"
  AUTO_UPDATE_RUN_USER_DIR="$rundir" NOTIFICATIONS_ENABLED="$notif" LANG="$lang" bash -c "
    $BASE_PRELUDE
    source "$T/nu.func"
    source "$T/nr.func"
    _notify 'titre FR' 'corps FR' 'title EN' 'body EN' normal
  " 2>/dev/null || true
}

mksock(){
  # $1 = dir/uid : create a real unix socket at <dir>/bus
  mkdir -p "$1"
  python3 -c "import socket; s = socket.socket(socket.AF_UNIX); s.bind('$1/bus')"
}

# ── notify cases ──
mkdir -p "$T/rundir-user/1000"
mksock "$T/rundir-user/1000"
run_notify_all "$T/rundir-user" 1
if grep -q 'RUNUSER:.*-u minegame.*notify-send' "$CALLS"; then
  ok "active user → notify-send via runuser"
else
  ko "active user not notified"
fi
if grep -q 'DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus' "$CALLS"; then
  ok "dbus env targets user bus"
else
  ko "dbus env wrong"
fi
if grep -q 'notify-send .* -t 15000' "$CALLS"; then
  ok "notification carries a timeout"
else
  ko "notification timeout missing"
fi
if grep -q 'notify-send -u normal' "$CALLS"; then
  ok "urgency flag carries a real urgency (arg-order regression)"
else
  ko "urgency flag broken"
fi

run_notify_all "$T/rundir-empty" 1
if [[ ! -s "$CALLS" ]]; then ok "no session → silent (journal only)"; else ko "notified with no session"; fi

mkdir -p "$T/rundir-gdm/120"
mksock "$T/rundir-gdm/120"
run_notify_all "$T/rundir-gdm" 1
if [[ ! -s "$CALLS" ]]; then ok "gdm greeter session ignored"; else ko "gdm was notified"; fi

mkdir -p "$T/rundir-lightdm/121"
mksock "$T/rundir-lightdm/121"
run_notify_all "$T/rundir-lightdm" 1
if [[ ! -s "$CALLS" ]]; then ok "lightdm greeter session ignored"; else ko "lightdm was notified"; fi

run_notify_all "$T/rundir-user" 0
if [[ ! -s "$CALLS" ]]; then ok "notify disabled → silent"; else ko "notified while disabled"; fi

LANG=fr AUTO_UPDATE_RUN_USER_DIR="$T/rundir-user" NOTIFICATIONS_ENABLED=1 bash -c "
  $BASE_PRELUDE
  source \"$T/nu.func\"
  source \"$T/nr.func\"
  _notify 'titre FR' 'corps FR' 'title EN' 'body EN' normal
" 2>/dev/null || true
if grep -q 'titre FR' "$CALLS"; then ok "LANG=fr picks French title"; else ko "French title not picked"; fi

# ── _notify_or_queue fallback: no session → queued bilingual ──
rm -f "$T/state/pending-notification"
AUTO_UPDATE_RUN_USER_DIR="$T/rundir-empty" NOTIFICATIONS_ENABLED=1 bash -c "
  $BASE_PRELUDE
  source \"$T/nu.func\"
  source \"$T/nr.func\"
  _notify_or_queue 'titre FR' 'corps FR' 'title EN' 'body EN' normal
" 2>/dev/null || true
if [[ -f "$T/state/pending-notification" ]]; then
  ok "headless notify → queued for next login"
else
  ko "headless notify not queued"
fi

# Neither an active session nor a writable queue: _notify_or_queue must
# report failure so _fail/note_once do not mark it as delivered.
if AUTO_UPDATE_RUN_USER_DIR="$T/rundir-empty" NOTIFICATIONS_ENABLED=1 bash -c "
    ${BASE_PRELUDE}
    source \"$T/nu.func\"
    source \"$T/nr.func\"
    STATE_DIR=/proc/nixos-auto-update-test
    _notify_or_queue 'titre FR' 'corps FR' 'title EN' 'body EN' normal
  " 2>/dev/null; then
  NQRC=0
else
  NQRC=$?
fi
if (( NQRC != 0 )); then ok "no session + unwritable queue → failure reported"; else ko "silent notification loss"; fi

# Partial fan-out: one session notified, one failing -> 2, so the caller
# keeps the pending copy instead of dropping the unreachable user.
mkdir -p "$T/rundir-mixed/1000" "$T/rundir-mixed/122"
mksock "$T/rundir-mixed/1000"
mksock "$T/rundir-mixed/122"
if AUTO_UPDATE_RUN_USER_DIR="$T/rundir-mixed" NOTIFICATIONS_ENABLED=1 bash -c "
  ${BASE_PRELUDE}
  source \"$T/nu.func\"
  source \"$T/nr.func\"
  _notify_user() { [[ \"\$2\" == minegame ]]; }
  _notify_all_users 'titre FR' 'corps FR' 'title EN' 'body EN' normal
" 2>/dev/null; then
  MIXRC=0
else
  MIXRC=$?
fi
if (( MIXRC == 2 )); then
  ok "partial fan-out → queued for unreachable users (rc=2)"
else
  ko "partial fan-out reported rc=$MIXRC"
fi

# ── pending delivery dedup (user service path) ──
export HOME="$T/home" XDG_STATE_HOME="$T/home/.local/state"
mkdir -p "$HOME"
DELIVER='
source "'"$T/nu.func"'"
STATE_DIR="'"$T/state"'"
_init_notifier
PENDING_NOTIFICATION_FILE="'"$T/state/pending-notification"'"
_deliver_pending_notification
'
cat > "$T/fakebin/notify-send" <<'EOF'
#!/usr/bin/env bash
echo "NOTIFY-SEND: $*" >> "$CALLS"
exit 0
EOF
chmod +x "$T/fakebin/notify-send"
: > "$CALLS"
bash -c "$DELIVER" 2>/dev/null || true
if grep -q 'NOTIFY-SEND' "$CALLS"; then
  ok "pending notification delivered at login"
else
  ko "pending delivery failed"
fi
: > "$CALLS"
bash -c "$DELIVER" 2>/dev/null || true
if [[ ! -s "$CALLS" ]]; then ok "delivered notification not repeated (id dedup)"; else ko "pending delivered twice"; fi

# ── stale delivery carries the event date (no "just happened" confusion) ──
rm -f "$T/home/.local/state/nixos-auto-update/last-notification"
AUTO_UPDATE_RUN_USER_DIR="$T/rundir-empty" NOTIFICATIONS_ENABLED=1 bash -c "
  $BASE_PRELUDE
  source \"$T/nu.func\"
  source \"$T/nr.func\"
  _notify_or_queue 'titre FR' 'corps FR' 'title EN' 'body EN' normal
" 2>/dev/null || true
touch -d '3 hours ago' "$T/state/pending-notification"
: > "$CALLS"
bash -c "$DELIVER" 2>/dev/null || true
if grep -q 'NOTIFY-SEND' "$CALLS" && grep -qE 'événement du [0-9]{4}|event of [0-9]{4}' "$CALLS"; then
  ok "stale delivery annotates the event date"
else
  ko "stale delivery not annotated"
fi
rm -f "$T/home/.local/state/nixos-auto-update/last-notification"
AUTO_UPDATE_RUN_USER_DIR="$T/rundir-empty" NOTIFICATIONS_ENABLED=1 bash -c "
  $BASE_PRELUDE
  source \"$T/nu.func\"
  source \"$T/nr.func\"
  _notify_or_queue 'titre FR' 'corps FR' 'title EN' 'body EN' normal
" 2>/dev/null || true
: > "$CALLS"
bash -c "$DELIVER" 2>/dev/null || true
if grep -q 'NOTIFY-SEND' "$CALLS" && ! grep -qE 'événement du|event of' "$CALLS"; then
  ok "fresh delivery has no event-date annotation"
else
  ko "fresh delivery wrongly annotated"
fi

# ── _prefix_lines + _filter_git_progress (uniform log rendering) ──
# shellcheck disable=SC2016 # literal ${...} pattern, must not expand
PREFIX_PRE='
source "'"$T/output-render.func"'"
_status() { printf "STATUS[%s]: %s\n" "$1" "$2" >> "'"$CALLS"'"; }
INTERACTIVE_OUTPUT=0
'
: > "$CALLS"
printf 'plain\n\033[1;31mred\033[0m\nmixed \033[36mcyan\033[0m end\nend\rof\n' \
  | bash -c "$PREFIX_PRE
_prefix_lines INFO" 2>/dev/null || true
if grep -q 'STATUS\[INFO\]: plain' "$CALLS" \
  && grep -q 'STATUS\[INFO\]: red$' "$CALLS" \
  && grep -q 'STATUS\[INFO\]: mixed cyan end' "$CALLS" \
  && grep -q 'STATUS\[INFO\]: endof' "$CALLS" \
  && ! grep -q "$(printf '\033')" "$CALLS" \
  && ! grep -q "$(printf '\r')" "$CALLS"; then
  ok "prefix_lines: [INFO] prefix, ANSI + CR stripped"
else
  ko "prefix_lines broken"
fi
: > "$CALLS"
printf '%s\n' 'remote: Enumerating objects: 10, done.' 'Receiving objects:  50% (5/10)' 'remote: useful warning' 'Update completed.' \
  | bash -c "$PREFIX_PRE
_filter_git_progress" > "$T/filter.out" 2>/dev/null || true
if grep -q 'useful warning' "$T/filter.out" && grep -q 'Update completed' "$T/filter.out" \
  && ! grep -q 'Enumerating\|50% (5/10)' "$T/filter.out"; then
  ok "git progress filter drops counters, keeps useful output"
else
  ko "git progress filter broken"
fi

# ── note_once dedup + arg order (generation spam guard) ──
run_note(){
  local last="$1" sys="$2"
  : > "$CALLS"; rm -f "$T/nstate"; [[ -n "$last" ]] && echo "$last" > "$T/nstate"
  bash -c "
    _status() { echo \"STATUS: \$*\"; }
    _notify_or_queue() { echo \"NOTIFY: \$*\" >> \"$CALLS\"; }
    NOTIFIED_FILE=\"$T/nstate\"
    last_notified=\$(cat \"\$NOTIFIED_FILE\" 2>/dev/null || true)
    source \"$T/notifier-once.func\"
    note_once \"$sys\" 'titre FR' 'corps FR' 'title EN' 'body EN' normal
  " > "$T/note.out" 2>&1 || true
}

run_note "" "/sys-A"
if grep -q 'NOTIFY: titre FR corps FR title EN body EN normal' "$CALLS" \
  && [[ "$(cat "$T/nstate")" == "/sys-A" ]]; then
  ok "first sight → notify (texts first, urgency last) + state stored"
else
  ko "first sight failed"
fi

run_note "/sys-A" "/sys-A"
if ! grep -q 'NOTIFY' "$CALLS" && grep -q 'already notified, silent' "$T/note.out"; then
  ok "unchanged generation → silent, journal only"
else
  ko "spam on unchanged generation"
fi

run_note "/sys-A" "/sys-B"
if grep -q 'NOTIFY' "$CALLS" && [[ "$(cat "$T/nstate")" == "/sys-B" ]]; then
  ok "new generation → notify + state updated"
else
  ko "new generation not notified"
fi

# ── _notify_failure paths ──
# shellcheck disable=SC2016 # literal ${...} pattern, must not expand
FAIL_PRE='
source "'"$T/errors.func"'"
source "'"$T/nu.func"'"
source "'"$T/nr.func"'"
_status() { echo "STATUS: $*" >> "'"$CALLS"'"; }
STATE_DIR="'"$T/state"'"
STATE_FILE="$STATE_DIR/last-rebuild-status"
LOG_FILE="$STATE_DIR/test.log"
PENDING_NOTIFICATION_FILE="$STATE_DIR/pending-notification"
NOTIFICATION_TIMEOUT=15s
NOTIFICATIONS_ENABLED=1
'
printf 'failed|2026-01-01T00:00:00|rebuild-boot|pending' > "$T/state/last-rebuild-status"
rm -f "$T/state/pending-notification"
: > "$CALLS"
LANG=C AUTO_UPDATE_RUN_USER_DIR="$T/rundir-user" bash -c "$FAIL_PRE
_notify_failure" 2>/dev/null || true
if grep -q 'RUNUSER:.*Rebuild failed' "$CALLS"; then
  ok "failure with session → immediate bilingual notify (catalogue)"
else
  ko "failure notify broken"
fi

printf 'failed|2026-01-01T00:00:00|rebuild-boot|notified' > "$T/state/last-rebuild-status"
: > "$CALLS"
AUTO_UPDATE_RUN_USER_DIR="$T/rundir-user" bash -c "$FAIL_PRE
_notify_failure" 2>/dev/null
if [[ ! -s "$CALLS" ]]; then ok "already-notified failure → silent"; else ko "already-notified failure re-notified"; fi

printf 'failed|2026-01-01T00:00:00|rebuild-boot|pending' > "$T/state/last-rebuild-status"
rm -f "$T/state/pending-notification"
: > "$CALLS"
AUTO_UPDATE_RUN_USER_DIR="$T/rundir-empty" bash -c "$FAIL_PRE
_notify_failure" 2>/dev/null
if [[ -f "$T/state/pending-notification" ]]; then
  ok "headless failure → queued"
else
  ko "headless failure not queued"
fi

printf 'corrupt-state-without-pipes' > "$T/state/last-rebuild-status"
: > "$CALLS"
LANG=C AUTO_UPDATE_RUN_USER_DIR="$T/rundir-user" bash -c "$FAIL_PRE
_notify_failure" 2>/dev/null || true
if grep -q 'RUNUSER:.*Inconsistent state' "$CALLS"; then
  ok "corrupt state → state-error notification"
else
  ko "corrupt state not reported"
fi

# ── click-to-open: failure notice → transient user unit → xdg-open the log ──
# The waiter body runs with absolute store paths (a transient unit has no
# service PATH), so the fakes are injected through AU_NOTIFY_SEND/AU_XDG_OPEN.
mkdir -p "$T/clickbin"
cat > "$T/clickbin/notify-send" <<'EOF'
#!/usr/bin/env bash
# records the call, then answers with $CLICK_ACTION (the clicked action id,
# empty = dismissed) or fails with $CLICK_RC.
echo "CLICK-NOTIFY: $*" >> "$CALLS"
if [[ "${CLICK_RC:-0}" -ne 0 ]]; then exit "$CLICK_RC"; fi
printf '%s' "${CLICK_ACTION:-}"
EOF
cat > "$T/clickbin/xdg-open" <<'EOF'
#!/usr/bin/env bash
echo "XDG-OPEN: $*" >> "$CALLS"
EOF
chmod +x "$T/clickbin/"*

run_open_log_waiter(){
  local action="$1" rc="$2"
  : > "$CALLS"
  if CLICK_ACTION="$action" CLICK_RC="$rc" \
      AU_NOTIFY_SEND="$T/clickbin/notify-send" \
      AU_XDG_OPEN="$T/clickbin/xdg-open" \
      AU_LOG_FILE="/var/log/nixos-auto-update.log" \
      AU_ACTION_LABEL="Ouvrir le log" \
      AU_TITLE="titre" AU_BODY="corps" \
      bash "$T/ol.sh" > "$T/ol.out" 2>&1; then
    OLRC=0
  else
    OLRC=$?
  fi
}
run_open_log_waiter default 0
if (( OLRC == 0 )) && grep -q 'CLICK-NOTIFY:' "$CALLS" \
  && grep -q 'XDG-OPEN: /var/log/nixos-auto-update.log' "$CALLS"; then
  ok "click on the failure notice → xdg-open the log"
else
  ko "click did not open the log (rc=$OLRC): $(tr '\n' ' ' < "$CALLS")"
fi
run_open_log_waiter "" 0
if (( OLRC == 0 )) && grep -q 'CLICK-NOTIFY:' "$CALLS" && ! grep -q 'XDG-OPEN' "$CALLS"; then
  ok "dismissed failure notice → no editor, quiet exit"
else
  ko "dismiss mishandled (rc=$OLRC): $(tr '\n' ' ' < "$CALLS")"
fi
run_open_log_waiter "" 1
if (( OLRC != 0 )) && ! grep -q 'XDG-OPEN' "$CALLS"; then
  ok "notify-send failure → waiter reports non-zero"
else
  ko "waiter masked a notify-send failure (rc=$OLRC)"
fi

# _notify_failure must route the notice through the waiter unit; the runuser
# stub only records the call, so no real systemd-run ever runs here.
printf 'failed|2026-01-01T00:00:00|rebuild-boot|pending' > "$T/state/last-rebuild-status"
rm -f "$T/state/pending-notification"
: > "$CALLS"
LANG=C AUTO_UPDATE_RUN_USER_DIR="$T/rundir-user" bash -c "$FAIL_PRE
_notify_failure" 2>/dev/null || true
if grep -q 'RUNUSER:.*systemd-run --user' "$CALLS" \
  && grep -q -- '--setenv=AU_TITLE=' "$CALLS" \
  && grep -q -- '--setenv=AU_LOG_FILE=' "$CALLS" \
  && grep -q -- '--setenv=AU_ACTION_LABEL=Open log' "$CALLS"; then
  ok "failure notice → transient user unit carrying the click action"
else
  ko "open-log waiter not spawned: $(tr '\n' ' ' < "$CALLS")"
fi

# Scope guard: only failures get the click target (success notices keep the
# plain, non-blocking delivery).
run_notify_all "$T/rundir-user" 1
if grep -q 'systemd-run' "$CALLS"; then
  ko "success notice spawned a waiter unit"
elif grep -q 'notify-send' "$CALLS"; then
  ok "success notice stays actionless (no waiter unit)"
else
  ko "success notice not delivered at all"
fi

# ── check_health cases ──
cat > "$T/fakebin/systemctl" <<'EOF'
#!/usr/bin/env bash
# is-active --quiet <unit> -> 0 iff listed in $ACTIVE_UNITS; otherwise the
# optional ACTIVE_AFTER counter lets a test simulate a unit that starts late.
if [[ "${1:-}" == "is-active" ]]; then
  [[ " $ACTIVE_UNITS " == *" ${@: -1} "* ]] && exit 0
  if [[ -n "${ACTIVE_AFTER:-}" ]]; then
    count=$(cat "$ACTIVE_AFTER" 2>/dev/null || echo 0)
    count=$((count + 1))
    printf '%s\n' "$count" > "$ACTIVE_AFTER"
    (( count >= ${ACTIVE_AFTER_CALLS:-1} )) && exit 0
  fi
  exit 3
fi
# list-units -> lines from $FAILED_UNITS (empty = none failed)
if [[ "${1:-}" == "list-units" ]]; then
  printf '%s' "$FAILED_UNITS"
  exit 0
fi
exit 0
EOF
chmod +x "$T/fakebin/systemctl"
printf 'Iface\tDestination\tGateway\tFlags\neth0\t00000000\t0101A8C0\t0003\nlo\t00000000\t00000000\t0001\n' > "$T/route-good"
printf 'Iface\tDestination\tGateway\tFlags\nlo\t00000000\t00000000\t0001\n' > "$T/route-bad"

run_health(){
  local units="$1" route="$2" failed="${3:-}" ignore="${4:-}"
  if ACTIVE_UNITS="$units" PROC_NET_ROUTE="$route" FAILED_UNITS="$failed" \
    FAILED_UNITS_IGNORE="$ignore" \
    bash -c "_status() { echo \"STATUS: \$*\"; }; source \"$T/health.resolved\"; check_health" > "$T/health.out" 2>&1; then
    rc=0
  else
    rc=$?
  fi
  HRc=$rc
}

run_health "sshd.service cron.service" "$T/route-good"
if (( HRc == 0 )); then ok "healthy units + route → 0"; else ko "healthy case failed"; fi

run_health "sshd.service" "$T/route-good"
if (( HRc != 0 )) && grep -q 'unhealthy unit: cron.service' "$T/health.out"; then
  ok "down unit → 1 + logged"
else
  ko "down unit not detected"
fi

# A unit may become active after multi-user.target (display-manager is the
# real case): check_health must poll within HEALTH_WAIT_TIMEOUT.
rm -f "$T/active-count"
if ACTIVE_UNITS="" ACTIVE_AFTER="$T/active-count" ACTIVE_AFTER_CALLS=2 \
  HEALTH_WAIT_TIMEOUT=10 HEALTH_WAIT_INTERVAL=0 \
  PROC_NET_ROUTE="$T/route-good" FAILED_UNITS="" \
  bash -c "_status() { echo \"STATUS: \$*\"; }; source \"$T/health.resolved\"; check_health" > "$T/health.out" 2>&1; then
  HRc=0
else
  HRc=$?
fi
if (( HRc == 0 )); then ok "late unit → polled until active"; else ko "late unit not polled"; fi

run_health "sshd.service cron.service" "$T/route-bad"
if (( HRc != 0 )) && grep -q 'no default IPv4 route' "$T/health.out"; then
  ok "missing route → 1 + logged"
else
  ko "missing route not detected"
fi

# The route may appear just after multi-user.target (NetworkManager is
# async): poll within the same settle budget instead of requiring
# network-online.target.
cp "$T/route-bad" "$T/route-late"
( sleep 0.2; cp "$T/route-good" "$T/route-late" ) &
route_pid=$!
if ACTIVE_UNITS="sshd.service cron.service" PROC_NET_ROUTE="$T/route-late" FAILED_UNITS="" \
  HEALTH_WAIT_TIMEOUT=10 HEALTH_WAIT_INTERVAL=0 \
  bash -c "_status() { echo \"STATUS: \$*\"; }; source \"$T/health.resolved\"; check_health" > "$T/health.out" 2>&1; then
  HRc=0
else
  HRc=$?
fi
wait "$route_pid" || true
if (( HRc == 0 )); then ok "late default route → polled until present"; else ko "late route not polled"; fi

run_health "sshd.service cron.service" "$T/route-good" "● foo.service loaded failed failed Foo"
if (( HRc != 0 )) && grep -q 'failed unit: foo.service' "$T/health.out"; then
  ok "failed unit → 1 + logged"
else
  ko "failed unit not detected"
fi

run_health "sshd.service cron.service" "$T/route-good" "● foo.service loaded failed failed Foo" "foo.service"
if (( HRc == 0 )) && [[ ! -s "$T/health.out" ]]; then
  ok "ignored failed unit → 0"
else
  ko "failedUnitsIgnore not honoured"
fi

run_health "sshd.service cron.service" "$T/route-good" "● bar.service loaded failed failed Bar" "foo.service"
if (( HRc != 0 )) && grep -q 'failed unit: bar.service' "$T/health.out"; then
  ok "non-ignored failed unit still fails"
else
  ko "ignore list masked another failure"
fi

# ── _validate_staged_boot (phase validating) ──
setup_vstate(){
  local dir="$T/vstate-$1"
  rm -rf "$dir"; mkdir -p "$dir"
  VDIR="$dir"
}
run_validate(){
  local healthfile="$1" healthy="$2" verdict vdir booted
  vdir="$VDIR"
  booted="$vdir/booted"
  if HEALTHY="$healthy" VDIR="$vdir" BOOTED_SYS="$booted" bash -c "
    _status() { echo \"STATUS: \$*\" >> \"\$VDIR/calls\"; }
    _write_state() { echo \"STATE: \$*\" >> \"\$VDIR/calls\"; }
    _notify_or_queue() { echo \"NOTIFY: \$*\" >> \"\$VDIR/calls\"; return 0; }
    _switch_boot_to_system() { echo \"SWITCH: \$*\" >> \"\$VDIR/calls\"; return 0; }
    systemctl() { echo \"SYSTEMCTL: \$*\" >> \"\$VDIR/calls\"; return 0; }
    source \"$healthfile\"
    check_health() { return \"\$HEALTHY\"; }
    STATE_DIR=\"\$VDIR\" STATE_FILE=\"\$VDIR/status\" LOG_FILE=\"\$VDIR/log\"
    STAGED_FILE=\"\$VDIR/staged\" INHIBITED_FILE=\"\$VDIR/inhibited\"
    PREVIOUS_FILE=\"\$VDIR/previous\" ROLLED_BACK_FILE=\"\$VDIR/rolled-back\"
    LAST_OK_FILE=\"\$VDIR/last-ok\" PENDING_NOTIFICATION_FILE=\"\$VDIR/pending\"
    REBUILD_BOOT_TIMEOUT=1h NOTIFICATIONS_ENABLED=1
    AUTO_UPDATE_BOOTED_SYSTEM=\"\$BOOTED_SYS\"
    _validate_staged_boot
  " > /dev/null 2>&1; then
    verdict=0
  else
    verdict=$?
  fi
  VRC=$verdict
}

setup_vstate no-staged
: > "$VDIR/calls"
run_validate "$T/health.resolved" 0
if (( VRC == 0 )) && grep -q 'nothing to validate' "$VDIR/calls"; then
  ok "no staged file → silent 0"
else
  ko "no-staged path broken"
fi

setup_vstate mismatch
echo "/nix/store/aaa-system" > "$VDIR/staged"
ln -sfn /nix/store/bbb-system "$VDIR/booted"
: > "$VDIR/calls"
run_validate "$T/health.resolved" 0
if (( VRC == 0 )) && grep -q 'not the staged' "$VDIR/calls"; then
  ok "booted != staged → silent 0"
else
  ko "mismatch path broken"
fi

setup_vstate healthy
echo "/nix/store/aaa-system" > "$VDIR/staged"
echo stale > "$VDIR/pending"
ln -sfn /nix/store/aaa-system "$VDIR/booted"
: > "$VDIR/calls"
run_validate "$T/health.resolved" 0
if (( VRC == 0 )) && [[ ! -f "$VDIR/staged" && ! -f "$VDIR/pending" ]] \
  && grep -q 'STATE: ok|' "$VDIR/calls" && grep -q 'adopted' "$VDIR/calls"; then
  ok "healthy staged boot → adopted, state ok, pending cleared"
else
  ko "healthy path broken"
fi

setup_vstate sick
echo "/nix/store/aaa-system" > "$VDIR/staged"
echo "src lock" > "$VDIR/last-ok"
ln -sfn /nix/store/aaa-system "$VDIR/booted"
: > "$VDIR/calls"
run_validate "$T/health.resolved" 1
if (( VRC != 0 )) && [[ -f "$VDIR/inhibited" && ! -f "$VDIR/last-ok" ]] \
  && grep -q 'NOTIFY' "$VDIR/calls" && ! grep -q 'SWITCH' "$VDIR/calls"; then
  ok "sick staged boot → inhibited, last-ok cleared, no auto-rollback by default"
else
  ko "sick path broken"
fi

setup_vstate sick-rb
echo "/nix/store/aaa-system" > "$VDIR/staged"
echo "/nix/store/old-healthy-system" > "$VDIR/previous"
ln -sfn /nix/store/aaa-system "$VDIR/booted"
: > "$VDIR/calls"
run_validate "$T/health.true" 1
if (( VRC != 0 )) && grep -q 'SWITCH: /nix/store/old-healthy-system' "$VDIR/calls" \
  && [[ -f "$VDIR/rolled-back" && -f "$VDIR/inhibited" ]] \
  && ! grep -q 'SYSTEMCTL' "$VDIR/calls"; then
  ok "sick + autoRollback → previous restored (one-shot, inhibit kept)"
else
  ko "rollback path broken"
fi

setup_vstate sick-rb-reboot
echo "/nix/store/aaa-system" > "$VDIR/staged"
echo "/nix/store/old-healthy-system" > "$VDIR/previous"
ln -sfn /nix/store/aaa-system "$VDIR/booted"
: > "$VDIR/calls"
run_validate "$T/health.rb" 1
if (( VRC != 0 )) && grep -q 'SWITCH: /nix/store/old-healthy-system' "$VDIR/calls" \
  && grep -q 'SYSTEMCTL: reboot' "$VDIR/calls" \
  && [[ -f "$VDIR/rolled-back" && -f "$VDIR/inhibited" ]]; then
  ok "sick + autoRollback + allowReboot → restored + reboot"
else
  ko "rollback+reboot path broken"
fi

# ── _notify_reboot_waiter (interactive reboot notice) ──
# runuser stub: drop the `-u <uid> --` prefix, exec the rest (real env
# assignments + fake notify-send from PATH). notify-send stub: print
# $WAIT_ACTION (the clicked action id, empty = dismissed), exit $WAIT_RC.
cat > "$T/fakebin/runuser" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-u" ]]; then shift 2; fi
if [[ "${1:-}" == "--" ]]; then shift; fi
exec "$@"
EOF
cat > "$T/fakebin/notify-send" <<'EOF'
#!/usr/bin/env bash
printf '%s' "${WAIT_ACTION:-}"
exit "${WAIT_RC:-0}"
EOF
chmod +x "$T/fakebin/runuser" "$T/fakebin/notify-send"
run_waiter(){
  local action="$1" rc="$2"
  local marker="$T/waiter-marker"
  rm -f -- "$marker"
  if WAIT_ACTION="$action" WAIT_RC="$rc" bash -c "
    source \"$T/nw.func\"
    _notify_reboot_waiter 1000 minegame \"$marker\" 'Ne pas redémarrer maintenant' 'titre' 'corps'
  " 2>/dev/null; then
    WRC=0
  else
    WRC=$?
  fi
}
run_waiter cancel 0
if (( WRC == 0 )) && [[ -f "$T/waiter-marker" ]]; then
  ok "click cancel button → cancel marker created"
else
  ko "click did not create the marker"
fi
run_waiter "" 0
if (( WRC == 0 )) && [[ ! -f "$T/waiter-marker" ]]; then
  ok "dismissed notice → no marker, waiter stays green"
else
  ko "dismiss wrongly handled"
fi
run_waiter "" 1
if (( WRC != 0 )) && [[ ! -f "$T/waiter-marker" ]]; then
  ok "failing notify-send → no marker, waiter reports failure"
else
  ko "backend failure wrongly handled"
fi

# ── _notify_reboot_with_actions (dedup signal for the deadline notice) ──
# Return 0 => at least one session got the interactive notice, so the
# caller must skip the actionless copy. Return 1 => nothing interactive,
# so the caller must fall back to the queue-able actionless notice.
run_reboot_fanout(){
  local rundir="$1" notif="$2"
  local pidfile="$T/fanout-pids"
  rm -f -- "$pidfile"
  if AUTO_UPDATE_RUN_USER_DIR="$rundir" NOTIFICATIONS_ENABLED="$notif" bash -c "
    $BASE_PRELUDE
    source \"$T/nw.func\"
    _notify_reboot_with_actions \"$T/waiter-marker\" \"$pidfile\" 'titre FR' 'corps FR' 'title EN' 'body EN'
  " 2>/dev/null; then
    FRC=0
  else
    FRC=$?
  fi
  # Waiters block on the stub; give them a beat to flush the pidfile.
  sleep 0.2
}
run_reboot_fanout "$T/rundir-user" 1
if (( FRC == 0 )) && [[ -s "$T/fanout-pids" ]]; then
  ok "live session → interactive notice claimed (no actionless duplicate)"
else
  ko "interactive fan-out did not claim the session"
fi
run_reboot_fanout "$T/rundir-empty" 1
if (( FRC == 1 )); then
  ok "headless → caller falls back to the queue-able notice"
else
  ko "headless fan-out must request the fallback"
fi
run_reboot_fanout "$T/rundir-gdm" 1
if (( FRC == 1 )); then
  ok "gdm-only → caller falls back (greeter is not a session)"
else
  ko "gdm greeter wrongly counted as a session"
fi
run_reboot_fanout "$T/rundir-user" 0
if (( FRC == 1 )); then
  ok "notify disabled → no interactive notice, fallback no-ops"
else
  ko "interactive fan-out ignored NOTIFICATIONS_ENABLED"
fi
WAIT_RC=1 run_reboot_fanout "$T/rundir-user" 1
if (( FRC == 1 )); then
  ok "failing interactive delivery → caller falls back"
else
  ko "interactive delivery failure did not request fallback"
fi

# ── sleep/lid inhibitor acquire/release (transaction.nix, fail-open) ──
if grep -q '_acquire_sleep_inhibitor' "$REPO/configurations/modules/misc/auto-update/services.nix" \
  && ! grep -q '_release_sleep_inhibitor' "$REPO/configurations/modules/misc/auto-update/services.nix" \
  && grep -q 'inhibitSleep' "$REPO/configurations/modules/misc/auto-update/default.nix"; then
  ok "sleep/lid inhibitor wired: acquired for the whole run, no early release in services.nix"
else
  ko "sleep/lid inhibitor wiring missing (or early release came back)"
fi
fragment transaction.nix transaction > "$T/transaction.func"
sed -i "s|''\${|\${|g" "$T/transaction.func"
if grep -q '^[ \t]*_acquire_sleep_inhibitor() {' "$T/transaction.func" \
  && grep -q '^[ \t]*_release_sleep_inhibitor() {' "$T/transaction.func" \
  && grep -A5 '^[ \t]*_cleanup() {' "$T/transaction.func" | grep -q '_release_sleep_inhibitor' \
  && ! grep -Eq '\$\{(cfg|repo|lib)\.' "$T/transaction.func"; then
  ok "sleep-inhibitor functions extracted intact (cleanup releases on every exit)"
else
  ko "sleep-inhibitor extraction broken"
fi

# Stub tier: systemd-inhibit dispatches on the probe command (last arg);
# the holder execs `sleep infinity` through the sleep stub (infinity is
# capped so a missed kill can never strand a process forever).
REALSLEEP=$(command -v sleep)
mkdir -p "$T/fakebin2"
cat > "$T/fakebin2/sleep" <<EOF
#!/usr/bin/env bash
echo "SLEEP2: \$*" >> "$CALLS"
if [[ "\${1:-}" == "infinity" ]]; then
  exec "$REALSLEEP" 30
fi
exec "$REALSLEEP" "\$@"
EOF
cat > "$T/fakebin2/systemd-inhibit" <<'EOF'
#!/usr/bin/env bash
echo "INHIBIT: $*" >> "$CALLS"
if [[ "${@: -1}" == "true" ]]; then exit "${PROBE_RC:-0}"; fi
exec sleep infinity
EOF
chmod +x "$T/fakebin2/"*
# Driver via file (not `bash -c "...$script..."`): a $2 expansion inside
# double quotes is not re-processed, so `\$` escapes would reach the child
# literally. Case scripts below use plain `$` and are written verbatim.
run_inhibit(){
  local probe_rc="$1" script="$2"
  {
    printf '_status() { echo "STATUS: $*" >> "%s"; }\n' "$CALLS"
    printf 'SLEEP_INHIBITOR_PID=""\nLOG_FILE=/tmp/inhibit-test.log\nsource "%s"\n' "$T/transaction.func"
    printf '%s\n' "$script"
  } > "$T/inhibit-driver.sh"
  if PATH="$T/fakebin2:$PATH" PROBE_RC="$probe_rc" bash "$T/inhibit-driver.sh" > "$T/inhibit.out" 2>&1; then
    IRC=0
  else
    IRC=$?
  fi
}

: > "$CALLS"
# shellcheck disable=SC2016 # literal ${...} pattern, must not expand
run_inhibit 0 '
_acquire_sleep_inhibitor
# The holder is backgrounded: let it get scheduled (log its start) before
# killing it, otherwise the kill wins the race and the start is never logged.
for ((i=0; i<100; i++)); do
  if grep -q "SLEEP2: infinity" "$CALLS" 2>/dev/null; then break; fi
  sleep 0.05
done
echo "PID=$SLEEP_INHIBITOR_PID"
HOLDER="$SLEEP_INHIBITOR_PID"
if kill -0 "$HOLDER" 2>/dev/null; then echo HOLDER-ALIVE; else echo HOLDER-DEAD-EARLY; fi
_release_sleep_inhibitor
echo "PID-AFTER=$SLEEP_INHIBITOR_PID"
if kill -0 "$HOLDER" 2>/dev/null; then echo HOLDER-STILL-ALIVE; else echo HOLDER-REAPED; fi
'
if (( IRC == 0 )) \
  && grep -q 'HOLDER-ALIVE' "$T/inhibit.out" \
  && grep -q 'HOLDER-REAPED' "$T/inhibit.out" \
  && grep -q 'PID-AFTER=$' "$T/inhibit.out" \
  && [[ "$(grep -c '^INHIBIT:.*--what=sleep:handle-lid-switch.*--mode=block' "$CALLS" || true)" == 2 ]] \
  && grep -q 'SLEEP2: infinity' "$CALLS" \
  && grep -q 'STATUS: INFO Suspend/hibernate and lid-switch inhibited' "$CALLS" \
  && grep -q 'STATUS: INFO Suspend/hibernate and lid-switch inhibition released' "$CALLS"; then
  ok "acquire holds a live holder, release kills + clears (block sleep + lid-switch)"
else
  ko "acquire/release broken (rc=$IRC): $(cat "$T/inhibit.out") // $(cat "$CALLS")"
fi

: > "$CALLS"
# shellcheck disable=SC2016 # literal ${...} pattern, must not expand
run_inhibit 1 '
_acquire_sleep_inhibitor
echo "PID=$SLEEP_INHIBITOR_PID"
'
if (( IRC == 0 )) \
  && grep -q 'PID=$' "$T/inhibit.out" \
  && grep -q 'STATUS: WARNING Unable to inhibit suspend/hibernate and lid-switch' "$CALLS" \
  && [[ "$(grep -c '^INHIBIT:' "$CALLS" || true)" == 1 ]] \
  && ! grep -q 'SLEEP2:' "$CALLS"; then
  ok "probe refused → WARNING, empty PID, rc 0 (fail-open, no holder)"
else
  ko "fail-open broken (rc=$IRC): $(cat "$T/inhibit.out") // $(cat "$CALLS")"
fi

: > "$CALLS"
run_inhibit 0 '
_release_sleep_inhibitor
echo RELEASE-RC-OK
'
if (( IRC == 0 )) \
  && grep -q 'RELEASE-RC-OK' "$T/inhibit.out" \
  && [[ ! -s "$CALLS" ]]; then
  ok "release with no holder → silent no-op"
else
  ko "empty release not silent (rc=$IRC): $(cat "$T/inhibit.out") // $(cat "$CALLS")"
fi

: > "$CALLS"
run_inhibit 0 '
_acquire_sleep_inhibitor
_release_sleep_inhibitor
_release_sleep_inhibitor
echo DOUBLE-DONE
'
if (( IRC == 0 )) \
  && grep -q 'DOUBLE-DONE' "$T/inhibit.out" \
  && [[ "$(grep -c 'inhibition released' "$CALLS" || true)" == 1 ]]; then
  ok "double release → single release log, still green"
else
  ko "double release broken (rc=$IRC): $(cat "$T/inhibit.out") // $(cat "$CALLS")"
fi

echo "--- $pass passed, $fail failed ---"
(( fail == 0 ))
