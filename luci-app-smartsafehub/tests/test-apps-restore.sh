#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
set -eu
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
RESTORE="$ROOT/root/usr/libexec/smartsafehub-apps-restore"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT HUP INT TERM
fail() { echo "FAIL: $*" >&2; exit 1; }
mkdir -p "$TMP/runtime" "$TMP/owned" "$TMP/bin"
cat > "$TMP/bin/apk" <<'MOCK'
#!/bin/sh
[ "$1" = info ] && [ "$2" = -e ] || exit 2
grep -qxF "$3" "$RESTORE_TEST_INSTALLED" 2>/dev/null
MOCK
cat > "$TMP/bin/manager" <<'MOCK'
#!/bin/sh
[ "$1" = start ] && [ "$2" = install ] && [ "$4" = restore ] || exit 4
printf '%s\n' "$3" >> "$RESTORE_TEST_CALLS"
detail=''
mode="${RESTORE_TEST_MODE:-success}"
case "$mode" in
 busy) exit 3;;
 offline) code=E21; phase=failed;;
 revoked) code=E22; phase=failed;;
 apk_once|index_once)
  if [ "$(wc -l < "$RESTORE_TEST_CALLS" | tr -d ' ')" -eq 1 ]; then
   code=E34; phase=failed
   if [ "$mode" = index_once ]; then detail=apk_index; else detail=apk_simulate; fi
  else
   printf 'nlbwmon\nluci-app-nlbwmon\nluci-lib-chartjs\n' > "$RESTORE_TEST_INSTALLED"
   code=NONE; phase=success
  fi;;
 apk_always) code=E34; phase=failed; detail=apk_simulate;;
 apk_rejected) code=E34; phase=failed; detail=plan_rejected;;
 apk_unknown) code=E34; phase=failed;;
 mismatch) code=E28; phase=failed;;
 present) code=E29; phase=failed;;
 removed_meanwhile)
  # The user removes the app while the worker waits to retry.
  : > "$SMARTSAFEHUB_APPS_REMOVALS_DIR/$3"; code=E31; phase=failed;;
 success)
  # The real manager records ownership of what it installs.
  [ -e "$SMARTSAFEHUB_APPS_OWNED_DIR/$3" ] || cp "$RESTORE_TEST_RECEIPT" "$SMARTSAFEHUB_APPS_OWNED_DIR/$3"
  printf 'nlbwmon\nluci-app-nlbwmon\nluci-lib-chartjs\n' > "$RESTORE_TEST_INSTALLED"
  code=NONE; phase=success;;
esac
printf 'phase\t%s\naction\tinstall\napp_id\t%s\ncode\t%s\n' "$phase" "$3" "$code" > "$SMARTSAFEHUB_APPS_RUNTIME_DIR/apps-operation.state"
[ -z "$detail" ] || printf 'detail\t%s\n' "$detail" >> "$SMARTSAFEHUB_APPS_RUNTIME_DIR/apps-operation.state"
MOCK
cat > "$TMP/bin/sleep" <<'MOCK'
#!/bin/sh
printf '%s\n' "$1" >> "$RESTORE_TEST_SLEEPS"
MOCK
# Hub list: RESTORE_TEST_LIST_RC selects the smartsafehub-apps-hub exit code.
cat > "$TMP/bin/hub" <<'MOCK'
#!/bin/sh
[ "$*" = list ] || exit 2
printf 'list\n' >> "$RESTORE_TEST_LISTS"
[ "${RESTORE_TEST_LIST_RC:-0}" -eq 0 ] || exit "$RESTORE_TEST_LIST_RC"
cat "$RESTORE_TEST_LIST"
MOCK
chmod +x "$TMP/bin/"*
export SMARTSAFEHUB_APPS_MANAGER_BIN="$TMP/bin/manager"
export SMARTSAFEHUB_APPS_APK_BIN="$TMP/bin/apk"
export SMARTSAFEHUB_APPS_RESTORE_SLEEP_BIN="$TMP/bin/sleep"
export SMARTSAFEHUB_APPS_RESTORE_START_DELAY=0
export SMARTSAFEHUB_APPS_RESTORE_RETRIES=4
export SMARTSAFEHUB_APPS_RESTORE_APK_RETRIES=3
export SMARTSAFEHUB_APPS_RESTORE_APK_RETRY_DELAY=0
export SMARTSAFEHUB_APPS_RESTORE_RETRY_DELAY=0
export SMARTSAFEHUB_APPS_RESTORE_POLL_INTERVAL=0
export SMARTSAFEHUB_APPS_RESTORE_POLL_LIMIT=2
export SMARTSAFEHUB_APPS_RUNTIME_DIR="$TMP/runtime"
export SMARTSAFEHUB_APPS_OWNED_DIR="$TMP/owned"
export SMARTSAFEHUB_APPS_REMOVALS_DIR="$TMP/removals"
export SMARTSAFEHUB_APPS_HUB_BIN="$TMP/bin/hub"
export RESTORE_TEST_RECEIPT="$TMP/receipt" RESTORE_TEST_LIST="$TMP/list" RESTORE_TEST_LISTS="$TMP/lists" RESTORE_TEST_SLEEPS="$TMP/sleeps"
mkdir -p "$TMP/removals"
: > "$RESTORE_TEST_LISTS"; : > "$RESTORE_TEST_SLEEPS"
state_is() { grep -Fqx "$(printf '%s\t%s' "$1" "$2")" "$TMP/runtime/apps-restore.state"; }
calls() { wc -l < "$RESTORE_TEST_CALLS" | tr -d ' '; }
export RESTORE_TEST_INSTALLED="$TMP/installed"
export RESTORE_TEST_CALLS="$TMP/calls"
: > "$RESTORE_TEST_CALLS"
: > "$RESTORE_TEST_INSTALLED"
HASH="$(printf %064d 0)"
printf 'nlbwmon\t2025.06.02~29236be6-r1\t%s\nluci-app-nlbwmon\t26.288.56989~75a306d\t%s\n' "$HASH" "$HASH" > "$RESTORE_TEST_RECEIPT"
# Only the Hub list selects apps. Apps installed before purchases existed keep
# a local record, but are not restored.
: > "$RESTORE_TEST_LIST"
cp "$RESTORE_TEST_RECEIPT" "$TMP/owned/network-usage-monitor"
"$RESTORE" run
[ ! -s "$RESTORE_TEST_CALLS" ] || fail 'an app outside the Hub list was restored'
state_is phase idle && state_is code NONE || fail 'empty list must finish quietly'
rm -f "$TMP/owned/network-usage-monitor"
printf 'network-usage-monitor\n' > "$RESTORE_TEST_LIST"
# Not linked yet: stop at once, stay idle and leave the marker for device sync.
RESTORE_TEST_LIST_RC=3 "$RESTORE" run
state_is phase idle && state_is code ACCOUNT || fail 'unlinked router state missing'
[ "$(wc -l < "$RESTORE_TEST_LISTS" | tr -d ' ')" -eq 2 ] || fail 'unlinked router kept asking Hub'
# Linked later on a reset router: no local record, restore without boot delay.
: > "$RESTORE_TEST_SLEEPS"
SMARTSAFEHUB_APPS_RESTORE_START_DELAY=777 "$RESTORE" run
[ "$(calls)" -eq 1 ] && state_is phase success || fail 'reset router did not restore after linking'
! grep -Fqx 777 "$RESTORE_TEST_SLEEPS" || fail 'restore after linking waited for the boot delay'
# An outage is retried within bounds and never shown as a running restore.
: > "$RESTORE_TEST_CALLS"; : > "$RESTORE_TEST_INSTALLED"; : > "$RESTORE_TEST_LISTS"
RESTORE_TEST_LIST_RC=1 "$RESTORE" run
[ "$(wc -l < "$RESTORE_TEST_LISTS" | tr -d ' ')" -eq 4 ] || fail 'list retry was not bounded'
state_is phase idle && state_is code E21 || fail 'list outage must stay idle but retry on WAN ifup'
[ ! -s "$RESTORE_TEST_CALLS" ] || fail 'apps were installed without the Hub list'
# A removal Hub has not confirmed yet wins over the list.
: > "$TMP/removals/network-usage-monitor"
"$RESTORE" run
[ ! -s "$RESTORE_TEST_CALLS" ] || fail 'removed app was restored before Hub learned of it'
rm -f "$TMP/removals/network-usage-monitor" "$TMP/owned/network-usage-monitor"
RESTORE_TEST_MODE=removed_meanwhile "$RESTORE" run
[ "$(calls)" -eq 1 ] || fail 'app removed during a retry delay was reinstalled'
rm -f "$TMP/removals/network-usage-monitor"
# Unsafe IDs are ignored. Skipping one app never blocks the others.
: > "$RESTORE_TEST_CALLS"
printf '../../etc/passwd\nnot-in-catalog\nnetwork-usage-monitor\n' > "$RESTORE_TEST_LIST"
for mode in revoked present; do
 : > "$RESTORE_TEST_CALLS"
 RESTORE_TEST_MODE="$mode" "$RESTORE" run
 [ "$(cat "$RESTORE_TEST_CALLS")" = "$(printf 'not-in-catalog\nnetwork-usage-monitor')" ] || fail "$mode app was retried or stopped the restore"
 state_is phase success || fail "skipping a $mode app was reported as a failure"
done
printf 'network-usage-monitor\n' > "$RESTORE_TEST_LIST"
: > "$RESTORE_TEST_CALLS"
# A malformed manifest must never invoke the package manager.
printf 'evil\t1\tbadsha\n' > "$TMP/owned/network-usage-monitor"
"$RESTORE" run
[ ! -s "$RESTORE_TEST_CALLS" ] || fail 'invalid manifest triggered package installation'
grep -Fqx "$(printf 'code\tINVALID_MANIFEST')" "$TMP/runtime/apps-restore.state" || fail 'invalid manifest was not diagnosed'
# The persisted manifest contains only Apps-owned packages. A previously shared
# chart dependency must not be recorded as owned.
cp "$RESTORE_TEST_RECEIPT" "$TMP/owned/network-usage-monitor"
export SMARTSAFEHUB_APPS_RESTORE_RETRIES=2
export RESTORE_TEST_MODE=offline
"$RESTORE" run
[ "$(wc -l < "$RESTORE_TEST_CALLS" | tr -d ' ')" -eq 2 ] || fail 'network error retry was not bounded'
grep -Fqx "$(printf 'code\tE21')" "$TMP/runtime/apps-restore.state" || fail 'network failure state missing'
export SMARTSAFEHUB_APPS_RESTORE_RETRIES=4
: > "$RESTORE_TEST_CALLS"
# 부팅 직후 일시적인 E34 는 정확히 확인된 단계에서만 다시 검증합니다.
for mode in apk_once index_once; do
 : > "$RESTORE_TEST_CALLS"
 export RESTORE_TEST_MODE="$mode"
 "$RESTORE" run
 [ "$(wc -l < "$RESTORE_TEST_CALLS" | tr -d ' ')" -eq 2 ] || fail "recoverable $mode not retried once"
 grep -Fqx "$(printf 'phase\tsuccess')" "$TMP/runtime/apps-restore.state" || fail "recoverable $mode not restored"
 : > "$RESTORE_TEST_INSTALLED"
done
: > "$RESTORE_TEST_CALLS"
export RESTORE_TEST_MODE=apk_always
"$RESTORE" run
[ "$(wc -l < "$RESTORE_TEST_CALLS" | tr -d ' ')" -eq 3 ] || fail 'E34 retries exceeded bounded limit'
grep -Fqx "$(printf 'detail\tapk_simulate')" "$TMP/runtime/apps-restore.state" || fail 'E34 failure stage was not persisted'
for mode in apk_rejected apk_unknown mismatch; do
 : > "$RESTORE_TEST_CALLS"
 export RESTORE_TEST_MODE="$mode"
 "$RESTORE" run
 [ "$(wc -l < "$RESTORE_TEST_CALLS" | tr -d ' ')" -eq 1 ] || fail "unsafe $mode was retried"
done
: > "$RESTORE_TEST_CALLS"
export RESTORE_TEST_MODE=success
"$RESTORE" run
[ "$(wc -l < "$RESTORE_TEST_CALLS" | tr -d ' ')" -eq 1 ] || fail 'owned app not restored exactly once'
grep -Fqx "$(printf 'phase\tsuccess')" "$TMP/runtime/apps-restore.state" || fail 'restore success not recorded'
"$RESTORE" run
[ "$(wc -l < "$RESTORE_TEST_CALLS" | tr -d ' ')" -eq 1 ] || fail 'already installed app was reinstalled'
# Once Hub confirmed a removal the app is off the list. Never bring it back.
rm -f "$TMP/owned/network-usage-monitor"
: > "$RESTORE_TEST_LIST"
: > "$RESTORE_TEST_INSTALLED"
"$RESTORE" run
[ "$(wc -l < "$RESTORE_TEST_CALLS" | tr -d ' ')" -eq 1 ] || fail 'removed app was restored'
# Structural contracts: ownership backup, existing firmware service hook and
# shared RPC status. Do not regress to another procd/init daemon.
grep -Fxq '/etc/smartsafehub/apps-installed/' "$ROOT/root/lib/upgrade/keep.d/smartsafehub-apps" || fail 'sysupgrade backup missing'
[ ! -e "$ROOT/root/etc/init.d/smartsafehub-apps-restore" ] || fail 'extra Apps restore init service introduced'
[ ! -e "$ROOT/root/etc/uci-defaults/93-smartsafehub-apps-restore" ] || fail 'extra Apps restore service enable introduced'
grep -Fq 'start_apps_restore_once' "$ROOT/root/usr/libexec/smartsafehub-firmware" || fail 'existing firmware daemon does not schedule restore'
grep -Fq '"$APPS_RESTORE_BIN" run </dev/null >/dev/null 2>&1 &' "$ROOT/root/usr/libexec/smartsafehub-firmware" || fail 'restore is not a detached one-shot'
grep -Fq 'restore: restore_status()' "$ROOT/root/usr/share/rpcd/ucode/smartsafehub/apps-manager.uc" || fail 'restore status missing from RPC'
! grep -Fq 'apps-installed' "$ROOT/root/etc/hotplug.d/iface/98-smartsafehub-apps-restore" || fail 'WAN retry must not need a local ownership record'
! grep -Fq SMARTSAFEHUB_APPS_OWNED_DIR "$ROOT/root/usr/libexec/smartsafehub-firmware" || fail 'boot restore must not need a local ownership record'
grep -Fq 'E21|E25|E31|E35|BUSY' "$ROOT/root/etc/hotplug.d/iface/98-smartsafehub-apps-restore" || fail 'WAN retry safety contract missing'
grep -Fq '"$RUNNER" run </dev/null >/dev/null 2>&1 &' "$ROOT/root/etc/hotplug.d/iface/98-smartsafehub-apps-restore" || fail 'WAN should trigger the one-shot worker directly'
! grep -Fq '"$APK" add' "$RESTORE" || fail 'restore runner must not invoke APK directly'
[ -x "$RESTORE" ] || fail 'restore worker is not executable'
printf 'PASS: sysupgrade Apps restoration without new daemon, retry, revocation and ownership\n'
