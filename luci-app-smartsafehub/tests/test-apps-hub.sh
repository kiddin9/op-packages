#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
set -eu
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
HELPER="$ROOT/root/usr/libexec/smartsafehub-apps-hub"
DEVICE="$ROOT/root/usr/libexec/smartsafehub-device"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT HUP INT TERM
fail() { echo "FAIL: $*" >&2; exit 1; }
mkdir -p "$TMP/bin" "$TMP/runtime"
cat > "$TMP/bin/jsonfilter" <<'PY'
#!/usr/bin/env python3
import json, sys
args = sys.argv[1:]
try:
    obj = json.load(open(args[args.index('-i') + 1]))
except ValueError:
    sys.exit(1)
key = args[args.index('-e') + 1][2:]
if key == 'apps[*].id':
    for app in obj.get('apps', []): print(app['id'])
elif key in obj:
    print(obj[key] if isinstance(obj[key], str) else json.dumps(obj[key]))
PY
# Record method, URL and body. The token is checked here, never logged.
cat > "$TMP/bin/backend" <<'SH2'
#!/bin/sh
method=GET; body=''; auth=''
while [ "$#" -gt 0 ]; do
 case "$1" in
  -O) out="$2"; shift 2;;
  -T) shift 2;;
  --method=*) method="${1#*=}"; shift;;
  --post-file=*) body="$(cat "${1#*=}")"; shift;;
  --header=Authorization:*) auth="$1"; shift;;
  https://*) url="$1"; shift;;
  *) shift;;
 esac
done
[ "$auth" = "--header=Authorization: Device $HUB_TEST_TOKEN" ] || exit 1
printf '%s %s %s\n' "$method" "$url" "$body" >> "$HUB_TEST_LOG"
[ -z "${HUB_TEST_HOOK:-}" ] || sh -c "$HUB_TEST_HOOK"
printf '%s' "${HUB_TEST_RESPONSE:-}" > "$out"
SH2
chmod +x "$TMP/bin/"*
HUB_TEST_TOKEN="ssh_dev_$(printf '%064d' 7)"
export HUB_TEST_TOKEN HUB_TEST_LOG="$TMP/requests"
export SMARTSAFEHUB_APPS_RUNTIME_DIR="$TMP/runtime"
export SMARTSAFEHUB_APPS_REMOVALS_DIR="$TMP/removals"
export SMARTSAFEHUB_APPS_CREDENTIAL="$TMP/credential.json"
export SMARTSAFEHUB_APPS_JSONFILTER_BIN="$TMP/bin/jsonfilter"
export SMARTSAFEHUB_HTTP_CURL_BIN="$ROOT/tests/support/mock-curl" MOCK_CURL_BACKEND="$TMP/bin/backend"
API=https://www.smartsafehub.com/api/v1/app-store
: > "$HUB_TEST_LOG"
# expect CODE COMMAND...: check the exit code and that the token never leaks.
expect() {
 want="$1"; shift; rc=0
 "$HELPER" "$@" > "$TMP/out" 2>&1 || rc=$?
 [ "$rc" -eq "$want" ] || fail "$* returned $rc instead of $want: $(cat "$TMP/out")"
 ! grep -Fq ssh_dev_ "$TMP/out" || fail "$* printed the device token"
 [ ! -e "$TMP/runtime/apps-hub.lock" ] || fail "$* left its lock behind"
 [ -z "$(find "$TMP/runtime" -name 'apps-hub.*')" ] || fail "$* left temporary files behind"
}
# with NAME=VALUE... COMMAND: in POSIX mode sh keeps assignments made before a
# function call, so scope them to a subshell.
with() (
 while case "$1" in *=*) true;; *) false;; esac; do export "${1?}"; shift; done
 "$@"
)

# No, malformed or unsafe credentials never reach the network.
expect 3 purchase retro-arcade
expect 3 list
for bad in 'ssh_dev_short' "ssh_dev_$(printf '%063d' 0)X" "other_$(printf '%066d' 0)"; do
 printf '{"token":"%s"}\n' "$bad" > "$TMP/credential.json"
 expect 3 purchase retro-arcade
done
[ ! -s "$HUB_TEST_LOG" ] || fail 'invalid credential was sent'
printf '{"token":"%s"}\n' "$HUB_TEST_TOKEN" > "$TMP/credential.json"
expect 2 purchase '../../etc/passwd'
expect 2 forget 'bad/id'
expect 2 purchase
expect 2 unknown

# Only a confirmed purchase permits installation.
with HUB_TEST_RESPONSE='{"status":"recorded"}' expect 0 purchase retro-arcade
[ "$(cat "$HUB_TEST_LOG")" = "POST $API/purchases {\"app_id\":\"retro-arcade\"}" ] || fail 'purchase request is wrong'
with HUB_TEST_RESPONSE='{"status":"owned"}' expect 0 purchase retro-arcade
with HUB_TEST_RESPONSE='{"status":"pending"}' expect 1 purchase retro-arcade
with HUB_TEST_RESPONSE='not json' expect 1 purchase retro-arcade
for case in 401:3 403:4 404:5 500:1 302:1; do
 with MOCK_CURL_STATUS="${case%%:*}" expect "${case#*:}" purchase retro-arcade
done
with MOCK_CURL_BACKEND=/usr/bin/false expect 1 purchase retro-arcade

# Purchased apps only label cards: keep the last answer during an outage, drop
# it when this router loses its registration.
OWNED="$TMP/runtime/apps-purchased"
[ "$(cat "$OWNED")" = retro-arcade ] || fail 'a confirmed purchase must be noted once'
: > "$HUB_TEST_LOG"
with HUB_TEST_RESPONSE='{"apps":[{"id":"arcdrop"},{"id":"wake-on-lan"}]}' expect 0 purchased
[ "$(cat "$HUB_TEST_LOG")" = "GET $API/purchases " ] || fail 'purchased list request is wrong'
[ "$(cat "$OWNED")" = "$(printf 'arcdrop\nwake-on-lan')" ] || fail 'purchased list was not replaced'
with HUB_TEST_RESPONSE='{"status":"recorded"}' expect 0 purchase retro-arcade
for status in 405 500; do with MOCK_CURL_STATUS="$status" expect 1 purchased; done
with HUB_TEST_RESPONSE='not json' expect 1 purchased
[ "$(cat "$OWNED")" = "$(printf 'arcdrop\nwake-on-lan\nretro-arcade')" ] || fail 'outage changed the purchased list'
with MOCK_CURL_STATUS=403 expect 4 purchase jarbis
! grep -Fxq jarbis "$OWNED" || fail 'refused purchase was noted'
with HUB_TEST_RESPONSE='{"apps":[]}' expect 0 purchased
[ -f "$OWNED" ] && [ ! -s "$OWNED" ] || fail 'empty purchased list was not stored'
printf 'arcdrop\n' > "$OWNED"
with MOCK_CURL_STATUS=401 expect 3 purchased
[ ! -e "$OWNED" ] || fail 'unregistered router kept purchases'

# Restore list: an unlinked router differs from an outage or a bad answer.
with HUB_TEST_RESPONSE='{"apps":[{"id":"retro-arcade"},{"id":"wake-on-lan"}]}' expect 0 list
[ "$(cat "$TMP/out")" = "$(printf 'retro-arcade\nwake-on-lan')" ] || fail 'restore list is wrong'
with HUB_TEST_RESPONSE='{"apps":[]}' expect 0 list
[ ! -s "$TMP/out" ] || fail 'empty restore list is not empty'
with HUB_TEST_RESPONSE='{}' expect 1 list
with HUB_TEST_RESPONSE='not json' expect 1 list
for case in 401:3 403:3 404:1 500:1; do
 with MOCK_CURL_STATUS="${case%%:*}" expect "${case#*:}" list
done

# A removal stays queued until Hub confirms it.
expect 0 flush
expect 0 forget retro-arcade
expect 0 forget wake-on-lan
mv "$TMP/credential.json" "$TMP/credential.off"
expect 0 flush
mv "$TMP/credential.off" "$TMP/credential.json"
for status in 401 500; do with MOCK_CURL_STATUS="$status" expect 1 flush; done
with MOCK_CURL_BACKEND=/usr/bin/false expect 1 flush
[ -f "$TMP/removals/retro-arcade" ] && [ -f "$TMP/removals/wake-on-lan" ] || fail 'failed request lost a removal'
# A reinstall that Hub refused keeps the removal; a confirmed one cancels it.
with MOCK_CURL_STATUS=403 expect 4 purchase retro-arcade
[ -f "$TMP/removals/retro-arcade" ] || fail 'refused reinstall cancelled the removal'
with HUB_TEST_RESPONSE='{"status":"owned"}' expect 0 purchase retro-arcade
: > "$HUB_TEST_LOG"
expect 0 flush
[ "$(cat "$HUB_TEST_LOG")" = "DELETE $API/device-apps/wake-on-lan " ] || fail 'flush must send only the app that stayed removed'
[ -z "$(ls "$TMP/removals")" ] || fail 'confirmed removal was not cleared'
# Reinstalling while flush waits its turn must also cancel the removal.
expect 0 forget arcdrop
expect 0 forget retro-arcade
: > "$HUB_TEST_LOG"
with HUB_TEST_HOOK="rm -f '$TMP/removals/retro-arcade'" expect 0 flush
[ "$(cat "$HUB_TEST_LOG")" = "DELETE $API/device-apps/arcdrop " ] || fail 'reinstalled app was removed from the list'
# A purchase in progress is never overtaken by a removal.
expect 0 forget retro-arcade
: > "$HUB_TEST_LOG"
mkdir "$TMP/runtime/apps-hub.lock"; printf '%s\n' "$$" > "$TMP/runtime/apps-hub.lock/pid"
"$HELPER" flush || fail 'busy flush must wait for the next sync'
[ ! -s "$HUB_TEST_LOG" ] && [ -f "$TMP/removals/retro-arcade" ] || fail 'flush ran during another Hub request'
rm -rf "$TMP/runtime/apps-hub.lock"

grep -Fq '"$APPS_HUB" flush' "$DEVICE" || fail 'device sync does not retry removals'
grep -Fxq '/etc/smartsafehub/apps-removals-pending/' "$ROOT/root/lib/upgrade/keep.d/smartsafehub-apps" || fail 'sysupgrade loses queued removals'
[ -x "$HELPER" ] || fail 'Hub helper is not executable'
printf 'PASS: Apps purchase, restore list and removal queue against Hub\n'
