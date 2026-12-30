#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
set -eu
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
stage='fixture setup'
cleanup() {
 status=$?
 trap - EXIT
 if [ "$status" -ne 0 ]; then
  printf 'FAIL: Apps launcher [%s] (exit %s)\n' "$stage" "$status" >&2
 fi
 rm -rf "$TMP"
 exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

expect_lines() {
 actual_lines="$(wc -l < "$2" | tr -d '[:space:]')"
 if [ "$actual_lines" != "$1" ]; then
  printf 'FAIL: %s: expected %s lines, got %s\n' "$2" "$1" "$actual_lines" >&2
  cat "$2" >&2
  return 1
 fi
}
mkdir -p "$TMP/bin" "$TMP/runtime" "$TMP/lists" "$TMP/www/future-game" "$TMP/www/arcdrop" "$TMP/www/cgi-bin"
export PATH="$TMP/bin:$PATH"
export SMARTSAFEHUB_APPS_RUNTIME_DIR="$TMP/runtime" SMARTSAFEHUB_APPS_LAUNCHER_CACHE="$TMP/launcher.tsv" SMARTSAFEHUB_APPS_WEB_ROOT="$TMP/www" SMARTSAFEHUB_APPS_PACKAGE_LIST_DIR="$TMP/lists"
export SMARTSAFEHUB_APPS_MANAGER_BIN="$ROOT/root/usr/libexec/smartsafehub-apps-manager"
export SMARTSAFEHUB_LAUNCHER_ASSETS="$ROOT/root/usr/lib/smartsafehub/launcher"
# The public page may only request the existing bounded catalog job, never
# fetch icon bytes or launch a caller-selected command.
export SMARTSAFEHUB_LAUNCHER_JOBS_BIN="$TMP/bin/jobs" TEST_JOB_REQUESTS="$TMP/job-requests"
export SMARTSAFEHUB_HTTP_CURL_BIN="$TMP/bin/no-network" TEST_NETWORK_REQUESTS="$TMP/network-requests"
: > "$TEST_JOB_REQUESTS"
: > "$TEST_NETWORK_REQUESTS"
cat > "$TMP/bin/jobs" <<'EOF'
#!/bin/sh
[ "$#" -eq 2 ] && [ "$1" = ensure ] && [ "$2" = catalog ] || exit 1
printf '%s\n' "$*" >> "$TEST_JOB_REQUESTS"
EOF
cat > "$TMP/bin/no-network" <<'EOF'
#!/bin/sh
printf 'unexpected network request\n' >> "$TEST_NETWORK_REQUESTS"
exit 1
EOF
chmod +x "$TMP/bin/jobs" "$TMP/bin/no-network"
export TEST_DNS_RUNNING=1 TEST_LAN_IP=192.168.44.1 TEST_PEER_DEV=br-lan TEST_ROUTE_VIA='' TEST_STATE="$TMP/dns" TEST_RELOAD="$TMP/reloads" TEST_DNS_ANSWER="$TMP/answer" TEST_DNS_MODE="$TMP/mode" TEST_COMMITS="$TMP/commits"
cat > "$TMP/bin/jsonfilter" <<'PY'
#!/usr/bin/python3
import json, re, sys
args=sys.argv[1:]
data=json.load(open(args[args.index('-i')+1])) if '-i' in args else json.load(sys.stdin)
expr=args[args.index('-e')+1][1:]
items=[data]
for part in re.findall(r'\.([\w-]+)|\["([^"]+)"\]|\[(\d+|\*)\]',expr):
    key=next(p for p in part if p)
    new=[]
    for item in items:
        if key=='*' and isinstance(item,list): new.extend(item)
        elif isinstance(item,list) and key.isdigit() and int(key)<len(item): new.append(item[int(key)])
        elif isinstance(item,dict) and key in item: new.append(item[key])
    items=new
for item in items:
    print(str(item).lower() if isinstance(item,bool) else item)
PY
cat > "$TMP/bin/apk" <<'EOF'
#!/bin/sh
[ "$1" = info ] && [ "$2" = -e ] && [ -f "$SMARTSAFEHUB_APPS_PACKAGE_LIST_DIR/$3.list" ]
EOF
cat > "$TMP/bin/ubus" <<'EOF'
#!/bin/sh
printf '{"up":true,"l3_device":"br-lan","ipv4-address":[{"address":"%s"}],"ipv6-prefix-assignment":[{"local-address":{"address":"fd00::1"}}]}\n' "$TEST_LAN_IP"
EOF
cat > "$TMP/bin/ip" <<'EOF'
#!/bin/sh
[ "$2" = route ] && [ "$3" = get ] || exit 1
printf '%s %s dev %s src %s\n' "$4" "$TEST_ROUTE_VIA" "$TEST_PEER_DEV" "$TEST_LAN_IP"
EOF
cat > "$TMP/bin/uci" <<'EOF'
#!/bin/sh
[ "$1" = -q ] && shift
case "$1:$2" in
 get:dhcp.lan) echo dhcp;;
 'get:dhcp.@dnsmasq[0]') echo dnsmasq;;
 'get:dhcp.@dnsmasq[0].server') cat "$TEST_STATE.servers";;
 'get:dhcp.@dnsmasq[0].smartsafehub_apps_local') cat "$TEST_STATE.owner" 2>/dev/null;;
 'set:dhcp.@dnsmasq[0].smartsafehub_apps_local=1') echo 1 > "$TEST_STATE.owner";;
 'delete:dhcp.@dnsmasq[0].smartsafehub_apps_local') rm "$TEST_STATE.owner";;
 'add_list:dhcp.@dnsmasq[0].server=/apps.smartsafehub.com/') echo /apps.smartsafehub.com/ >> "$TEST_STATE.servers";;
 'del_list:dhcp.@dnsmasq[0].server=/apps.smartsafehub.com/')
  awk '$0 != "/apps.smartsafehub.com/"' "$TEST_STATE.servers" > "$TEST_STATE.servers.tmp" &&
   mv "$TEST_STATE.servers.tmp" "$TEST_STATE.servers";;
 changes:dhcp) echo "${TEST_PENDING:-}";;
 get:dhcp.lan.interface) echo lan;;
 get:dhcp.lan.interface_name) cat "$TEST_STATE";;
 add_list:dhcp.lan.interface_name=apps.smartsafehub.com) printf ' apps.smartsafehub.com\n' >> "$TEST_STATE";;
 del_list:dhcp.lan.interface_name=apps.smartsafehub.com) printf 'other.home\n' > "$TEST_STATE";;
 commit:dhcp) echo commit >> "$TEST_COMMITS";;
 *) exit 1;;
esac
EOF
cat > "$TMP/bin/pidof" <<'EOF'
#!/bin/sh
[ "$1" = dnsmasq ] && [ "${TEST_DNS_RUNNING:-1}" = 1 ] && echo 1234
EOF
cat > "$TMP/bin/nslookup" <<'EOF'
#!/bin/sh
[ "$1" = -timeout=2 ] && [ "$2" = -retry=1 ] && [ "$3" = -type=A ] && [ "$4" = apps.smartsafehub.com ] && [ "$5" = 127.0.0.1 ] || exit 1
printf 'Server: 127.0.0.1\nAddress: 127.0.0.1:53\n\n'
[ -s "$TEST_DNS_ANSWER" ] || { echo "** server can't find apps.smartsafehub.com: NXDOMAIN"; exit 1; }
printf 'Name: apps.smartsafehub.com\nAddress: %s\n' "$(cat "$TEST_DNS_ANSWER")"
EOF
cat > "$TMP/bin/sleep" <<'EOF'
#!/bin/sh
:
EOF
cat > "$TMP/bin/logger" <<'EOF'
#!/bin/sh
:
EOF
cat > "$TMP/dnsmasq" <<'EOF'
#!/bin/sh
[ "$1" = restart ] || exit 1
echo restart >> "$TEST_RELOAD"
[ "$(cat "$TEST_DNS_MODE")" != restart-fails ] || exit 1
if [ "$(cat "$TEST_DNS_MODE")" = healthy ] && grep -q 'apps.smartsafehub.com' "$TEST_STATE"; then
 printf '%s\n' "$TEST_LAN_IP" > "$TEST_DNS_ANSWER"
else
 : > "$TEST_DNS_ANSWER"
fi
EOF
chmod +x "$TMP/bin/"* "$TMP/dnsmasq"
export SMARTSAFEHUB_DNSMASQ_INIT="$TMP/dnsmasq"
printf 'other.home\n' > "$TEST_STATE"
echo healthy > "$TEST_DNS_MODE"
: > "$TEST_RELOAD"; : > "$TEST_COMMITS"; : > "$TEST_DNS_ANSWER"
DNS="$ROOT/root/usr/libexec/smartsafehub-apps-dns"
# Keep the outer ShellSpec contract quiet, but verify every diagnostic and
# exit status explicitly. Unexpected output is printed only on test failure.
expect_dns() {
 expected_status="$1"; expected_out="$2"; expected_err="$3"; shift 3
 actual_status=0
 "$DNS" "$@" > "$TMP/dns.stdout" 2> "$TMP/dns.stderr" || actual_status=$?
 if [ "$actual_status" != "$expected_status" ] ||
    [ "$(cat "$TMP/dns.stdout")" != "$expected_out" ] ||
    [ "$(cat "$TMP/dns.stderr")" != "$expected_err" ]; then
  printf 'FAIL: DNS %s (expected exit %s, got %s)\n' "$*" "$expected_status" "$actual_status" >&2
  printf 'Expected stdout: %s\nActual stdout:\n' "$expected_out" >&2
  cat "$TMP/dns.stdout" >&2
  printf 'Expected stderr: %s\nActual stderr:\n' "$expected_err" >&2
  cat "$TMP/dns.stderr" >&2
  return 1
 fi
}
prefix='smartsafehub-apps-dns:'
restart_msg="$prefix app DNS configuration changed or answer missing; restarting dnsmasq once"
ready_msg="$prefix local DNS ready: apps.smartsafehub.com -> $TEST_LAN_IP"
check_msg="apps.smartsafehub.com resolves to $TEST_LAN_IP via 127.0.0.1"
recovered_msg="$restart_msg
$ready_msg"
echo 9.9.9.9 > "$TEST_STATE.servers"
export SMARTSAFEHUB_APPS_DNS_RUNTIME="$TMP/runtime"
stage='DNS first boot'
# First boot writes only UCI.
expect_dns 0 '' '' --install
[ ! -s "$TEST_RELOAD" ]
expect_lines 1 "$TEST_COMMITS"
grep -Fxq /apps.smartsafehub.com/ "$TEST_STATE.servers"
stage='DNS NXDOMAIN recovery'
# Field regression: UCI already present, runtime returns NXDOMAIN.
expect_dns 1 '' "$prefix local DNS check failed (LAN unavailable or DNS answer missing/stale)" --check
expect_dns 0 '' "$recovered_msg" --install --reload
expect_dns 0 "$check_msg" '' --check
expect_dns 0 '' '' --install --reload
expect_lines 1 "$TEST_RELOAD"
expect_lines 1 "$TEST_COMMITS"
grep -q 'other.home' "$TEST_STATE"
grep -q 'apps.smartsafehub.com' "$TEST_STATE"
stage='DNS stale address recovery'
# Stale address must be repaired even when DNS lookup returns success.
printf '192.168.99.1\n' > "$TEST_DNS_ANSWER"
expect_dns 0 '' "$recovered_msg" --install --reload
expect_lines 2 "$TEST_RELOAD"
stage='DNS unrecoverable response'
# Unrecoverable DNS: one restart only, report failure, preserve UCI.
: > "$TEST_DNS_ANSWER"
echo broken > "$TEST_DNS_MODE"
expect_dns 1 '' "$restart_msg
$prefix local DNS still unavailable after one restart; check dnsmasq and LAN configuration" --install --reload
expect_lines 3 "$TEST_RELOAD"
stage='DNS restart failure'
echo restart-fails > "$TEST_DNS_MODE"
expect_dns 1 '' "$restart_msg
$prefix dnsmasq restart failed" --install --reload
expect_lines 4 "$TEST_RELOAD"
stage='DNS stopped daemon'
# Some shells (including older bash in POSIX mode) may retain a temporary
# assignment on a function call. Isolate the stopped-daemon fixture explicitly.
(
 export TEST_DNS_RUNNING=0
 expect_dns 0 '' "$prefix dnsmasq not running; DNS configuration saved for normal service startup" --install --reload
)
[ "$TEST_DNS_RUNNING" = 1 ] || { echo 'FAIL: stopped DNS fixture leaked into parent shell' >&2; exit 1; }
expect_lines 4 "$TEST_RELOAD"
stage='DNS remove and idempotence'
echo healthy > "$TEST_DNS_MODE"
expect_dns 0 '' '' --remove --reload
expect_dns 0 '' '' --remove --reload
expect_lines 5 "$TEST_RELOAD"
[ "$(cat "$TEST_STATE")" = other.home ]
expect_lines 2 "$TEST_COMMITS"
[ "$(cat "$TEST_STATE.servers")" = 9.9.9.9 ]
stage='auto recovery, cooldown and administrator-owned local zone'
echo /apps.smartsafehub.com/ >> "$TEST_STATE.servers"
export SMARTSAFEHUB_APPS_DNS_UPTIME_FILE="$TMP/uptime"
# No Linux procfs dependency. A missing or malformed clock must not restart DNS.
expect_dns 0 '' '' --recover
echo invalid > "$SMARTSAFEHUB_APPS_DNS_UPTIME_FILE"
expect_dns 0 '' '' --recover
expect_lines 5 "$TEST_RELOAD"
echo '100.00 50.00' > "$SMARTSAFEHUB_APPS_DNS_UPTIME_FILE"
TEST_PENDING=unsaved "$DNS" --recover
expect_lines 5 "$TEST_RELOAD"
expect_dns 0 '' "$recovered_msg" --recover
expect_lines 6 "$TEST_RELOAD"
echo 203.0.113.5 > "$TEST_DNS_ANSWER"
echo '1899.99 800.00' > "$SMARTSAFEHUB_APPS_DNS_UPTIME_FILE"
expect_dns 0 '' '' --recover
expect_lines 6 "$TEST_RELOAD"
echo '1900.00 800.00' > "$SMARTSAFEHUB_APPS_DNS_UPTIME_FILE"
expect_dns 0 '' "$recovered_msg" --recover
expect_lines 7 "$TEST_RELOAD"
"$DNS" --remove
grep -Fxq /apps.smartsafehub.com/ "$TEST_STATE.servers"

stage='DNS live installation'
# Live new installation also repairs DNS.
expect_dns 0 '' "$recovered_msg" --install --reload
expect_dns 0 "$check_msg" '' --check
expect_lines 8 "$TEST_RELOAD"
stage='app catalog fixture'
cat > "$TMP/runtime/apps-catalog.json" <<'JSON'
{"schema":1,"apps":[
{"id":"future-game","name":"<script>alert(1)</script>","summary":"<img src=x onerror=alert(1)>","category":"entertainment","icon_image_url":"https://www.smartsafehub.com/media/app-icons/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.png","runtime":"router","installer":"apk","web_ui":{"type":"static","path":"/future-game/","package":"future-game"},"packages":[{"name":"future-game"}]},
{"id":"arcdrop","name":"ArcDrop","category":"utilities","icon_image_url":"https://evil.example/media/app-icons/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb.png","runtime":"router","installer":"apk","web_ui":{"type":"static","path":"/arcdrop/","package":"smartsafehub-app-arcdrop"},"packages":[{"name":"smartsafehub-app-arcdrop"}]},
{"id":"uninstalled","name":"Absent","runtime":"router","installer":"apk","web_ui":{"type":"static","path":"/uninstalled/","package":"uninstalled"},"packages":[{"name":"uninstalled"}]},
{"id":"cgi-bin","name":"Admin","runtime":"router","installer":"apk","web_ui":{"type":"static","path":"/cgi-bin/","package":"cgi-bin"},"packages":[{"name":"cgi-bin"}]},
{"id":"wake-on-lan","name":"Admin UI","runtime":"router","installer":"apk","web_ui":{"type":"luci","path":"/cgi-bin/luci/admin/services/wol","package":"luci-app-wol"},"packages":[{"name":"luci-app-wol"}]},
{"id":"other-game","name":"Wrong route","runtime":"router","installer":"apk","web_ui":{"type":"static","path":"/future-game/","package":"other-game"},"packages":[{"name":"other-game"}]}]}
JSON
printf 'entry\n' > "$TMP/www/future-game/index.html"
printf 'entry\n' > "$TMP/www/arcdrop/index.html"
printf '/www/future-game/index.html\n' > "$TMP/lists/future-game.list"
printf '/www/arcdrop/index.html\n' > "$TMP/lists/smartsafehub-app-arcdrop.list"
manager="$SMARTSAFEHUB_APPS_MANAGER_BIN"
stage='app catalog cache'
"$manager" launcher-cache
expect_lines 4 "$SMARTSAFEHUB_APPS_LAUNCHER_CACHE"
stage='installed app list'
"$manager" launcher-list > "$TMP/out"
expect_lines 1 "$TMP/out"
grep -q '^future-game' "$TMP/out"
stage='store state before ArcDrop CGI is ready'
"$manager" launcher-store > "$TMP/store"
expect_lines 4 "$TMP/store"
grep -Eq '^future-game[[:space:]].*[[:space:]]installed[[:space:]]static$' "$TMP/store"
grep -Eq '^arcdrop[[:space:]].*[[:space:]]unavailable[[:space:]]static$' "$TMP/store"
grep -Eq '^uninstalled[[:space:]].*[[:space:]]uninstalled[[:space:]]static$' "$TMP/store"
grep -Eq '^wake-on-lan[[:space:]].*[[:space:]]uninstalled[[:space:]]admin$' "$TMP/store"
! grep -Eq '^(cgi-bin|other-game)[[:space:]]' "$TMP/store" || exit 1
stage='ArcDrop readiness'
printf '#!/bin/sh\n' > "$TMP/www/cgi-bin/arcdrop"
chmod +x "$TMP/www/cgi-bin/arcdrop"
# Drain the producer completely before grep -q. An early match on a live
# pipe can cause EPIPE (reported as printf I/O error if SIGPIPE is ignored,
# as in the ShellSpec runner) and can hide a producer's exit status.
"$manager" launcher-list > "$TMP/out"
expect_lines 2 "$TMP/out"
grep -q '^arcdrop' "$TMP/out"
grep -q '^future-game' "$TMP/out"
stage='catalog metadata, direct icon URLs and legacy format'
"$manager" launcher-details > "$TMP/details"
grep -Fq "$(printf 'future-game\t<script>alert(1)</script>\tentertainment\t<img src=x onerror=alert(1)>\thttps://www.smartsafehub.com/media/app-icons/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.png')" "$TMP/details"
grep -Fq "$(printf 'arcdrop\tArcDrop\tutilities\t-\t-')" "$TMP/details"
cp "$SMARTSAFEHUB_APPS_LAUNCHER_CACHE" "$TMP/new-cache"
# r14 caches remain usable offline and do not misparse missing fields.
cut -f1-3 "$TMP/new-cache" > "$SMARTSAFEHUB_APPS_LAUNCHER_CACHE"
"$manager" launcher-details > "$TMP/details"
expect_lines 2 "$TMP/details"
grep -Fq "$(printf 'arcdrop\tArcDrop\tutilities\t-\t-')" "$TMP/details"
cp "$TMP/new-cache" "$SMARTSAFEHUB_APPS_LAUNCHER_CACHE"
# r15 basename cache converts to the exact same URL while offline.
sed 's#https://www.smartsafehub.com/media/app-icons/##g' "$TMP/new-cache" > "$SMARTSAFEHUB_APPS_LAUNCHER_CACHE"
"$manager" launcher-details > "$TMP/details"
grep -Fq 'https://www.smartsafehub.com/media/app-icons/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.png' "$TMP/details"
cp "$TMP/new-cache" "$SMARTSAFEHUB_APPS_LAUNCHER_CACHE"
# A changed Hub URL must be reflected without an image download or install.
cp "$TMP/runtime/apps-catalog.json" "$TMP/original-catalog"
sed 's/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/cccccccccccccccccccccccccccccccc/g' "$TMP/original-catalog" > "$TMP/runtime/apps-catalog.json"
"$manager" launcher-cache
"$manager" launcher-details > "$TMP/details"
grep -Fq 'https://www.smartsafehub.com/media/app-icons/cccccccccccccccccccccccccccccccc.png' "$TMP/details"
! grep -Fq 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.png' "$TMP/details" || exit 1
# Reject query, credentials, nested path, non-HTTPS, and arbitrary hosts.
python3 - "$TMP/original-catalog" "$TMP" <<'PYURL'
import json,sys
from pathlib import Path
source=json.loads(Path(sys.argv[1]).read_text())
base='https://www.smartsafehub.com/media/app-icons/'
key='a'*32+'.png'
for i,url in enumerate([base+key+'?v=1', base+'nested/'+key, base+key+'#x', base+key+'" onerror="x', 'http://www.smartsafehub.com/media/app-icons/'+key, 'https://www.smartsafehub.com@evil.example/media/app-icons/'+key, base+key.replace('.png','.svg')]):
    source['apps'][0]['icon_image_url']=url
    (Path(sys.argv[2])/f'bad-url-{i}.json').write_text(json.dumps(source))
PYURL
for fixture in "$TMP"/bad-url-*.json; do
 cp "$fixture" "$TMP/runtime/apps-catalog.json"
 "$manager" launcher-cache
 "$manager" launcher-details > "$TMP/details"
 grep -Fq "$(printf 'future-game\t<script>alert(1)</script>\tentertainment\t<img src=x onerror=alert(1)>\t-')" "$TMP/details"
done
sed 's/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/cccccccccccccccccccccccccccccccc/g' "$TMP/original-catalog" > "$TMP/runtime/apps-catalog.json"
"$manager" launcher-cache
[ ! -s "$TEST_NETWORK_REQUESTS" ]
stage='updated Hub name and summary for a known app'
python3 - "$TMP/runtime/apps-catalog.json" <<'PYMETA'
import json,sys
from pathlib import Path
p=Path(sys.argv[1])
data=json.loads(p.read_text())
app=next(a for a in data['apps'] if a['id']=='arcdrop')
app.update(name='ArcDrop Hub updated', summary='Hub updated summary & details')
p.write_text(json.dumps(data))
PYMETA
"$manager" launcher-cache
"$manager" launcher-details > "$TMP/details"
grep -Fq "$(printf 'arcdrop\tArcDrop Hub updated\tutilities\tHub updated summary & details\t-')" "$TMP/details"
stage='offline app list'
rm "$TMP/runtime/apps-catalog.json"
"$manager" launcher-list > "$TMP/out"
expect_lines 2 "$TMP/out"
grep -q '^future-game' "$TMP/out"
grep -q '^arcdrop' "$TMP/out"
stage='launcher HTML and origin'
CGI="$ROOT/root/www/cgi-bin/smartsafehub-app-launcher"
expect_cgi() {
 expected_pattern="$1"; shift
 # Capture the complete response, preserving stderr and the CGI exit status.
 # grep -q is safe on a regular file, not on a live CGI output pipe.
 if ! env "$@" "$CGI" > "$TMP/page"; then
  printf 'FAIL: CGI execution [%s]\n' "$stage" >&2
  cat "$TMP/page" >&2
  return 1
 fi
 if ! grep -Fq -- "$expected_pattern" "$TMP/page"; then
  printf 'FAIL: CGI response [%s]: missing %s\n' "$stage" "$expected_pattern" >&2
  cat "$TMP/page" >&2
  return 1
 fi
}
expect_cgi_page() {
 expect_cgi "$@" || return 1
 # A matching link alone does not prove the response finished successfully.
 if ! grep -Fq '</dialog></body></html>' "$TMP/page"; then
  printf 'FAIL: incomplete CGI HTML [%s]\n' "$stage" >&2
  cat "$TMP/page" >&2
  return 1
 fi
}
# Do not inherit CGI request values from the invoking environment.
export HTTPS='' PATH_INFO='' QUERY_STRING=''
export REQUEST_METHOD=GET HTTP_HOST=apps.smartsafehub.com SERVER_ADDR="$TEST_LAN_IP" REMOTE_ADDR=192.168.44.20
expect_cgi_page 'href="http://192.168.44.1/future-game/" target="_blank" rel="noopener noreferrer"'
grep -Fq 'class="app-name">ArcDrop Hub updated</h3><p class="description">Hub updated summary &amp; details</p>' "$TMP/page"
grep -Fq 'class="app-name">Absent</h3><p class="description"></p>' "$TMP/page"
grep -Fq '&lt;script&gt;alert(1)&lt;/script&gt;' "$TMP/page"
! grep -Fq '<script>' "$TMP/page" || exit 1
grep -Fq '&lt;img src=x onerror=alert(1)&gt;' "$TMP/page"
! grep -Fq '<img src=x onerror=alert(1)>' "$TMP/page" || exit 1
grep -Fq 'src="https://www.smartsafehub.com/media/app-icons/cccccccccccccccccccccccccccccccc.png"' "$TMP/page"
grep -Fq 'src="/cgi-bin/smartsafehub-app-launcher/launcher.mjs"' "$TMP/page"
grep -Fq "script-src 'self'; style-src 'self'; img-src 'self' https://www.smartsafehub.com/media/app-icons/;" "$TMP/page"
grep -Fq 'referrerpolicy="no-referrer"' "$TMP/page"
expect_lines 1 "$TEST_JOB_REQUESTS"
! grep -Fq 'https://evil.example' "$TMP/page" || exit 1
grep -Fq 'data-id="uninstalled" data-category="other" data-status="uninstalled"><a class="app" href="http://192.168.44.1/#apps" target="_blank" rel="noopener noreferrer"' "$TMP/page"
grep -Fq 'data-i18n="installGuide">설치 안내' "$TMP/page"
grep -Fq 'data-status-filter="installed"' "$TMP/page"
grep -Fq 'data-status-filter="uninstalled"' "$TMP/page"
! grep -Fq 'href="http://192.168.44.1/uninstalled/' "$TMP/page" || exit 1
! grep -Fq '/cgi-bin/luci' "$TMP/page" || exit 1
stage='LAN-only launcher confirmation'
origin=https://apps.smartsafehub.com
probe() { wanted="$1"; shift; expect_cgi "$wanted" PATH_INFO=/ready HTTP_HOST="$TEST_LAN_IP" HTTP_ORIGIN="$origin" "$@"; }
probe 'SmartSafeHub-Launcher/1'
grep -Fq "Access-Control-Allow-Origin: $origin" "$TMP/page"
if grep -Eq 'arcdrop|future-game|192[.]168|Allow-Credentials' "$TMP/page"; then exit 1; fi
probe '403 Forbidden' HTTP_ORIGIN=
probe '403 Forbidden' HTTP_ORIGIN=http://apps.smartsafehub.com
probe '403 Forbidden' HTTP_ORIGIN=https://other.example
probe '403 Forbidden' HTTP_HOST=apps.smartsafehub.com
probe '403 Forbidden' TEST_ROUTE_VIA='via 192.168.44.10'
probe '403 Forbidden' TEST_PEER_DEV=wan
probe '403 Forbidden' SERVER_ADDR=203.0.113.10
probe '404 Not Found' QUERY_STRING=next
probe '405 Method Not Allowed' REQUEST_METHOD=POST
probe "Access-Control-Allow-Private-Network: true" REQUEST_METHOD=OPTIONS
probe 'Access-Control-Allow-Private-Network: true' REQUEST_METHOD=OPTIONS HTTP_ACCESS_CONTROL_REQUEST_METHOD=GET HTTP_ACCESS_CONTROL_REQUEST_PRIVATE_NETWORK=true
expect_lines 1 "$TEST_JOB_REQUESTS"
stage='local assets and icon ACL'
expect_cgi 'Content-Type: text/css' PATH_INFO=/style.css
expect_cgi 'Content-Type: text/javascript' PATH_INFO=/launcher.mjs
expect_cgi 'Content-Type: image/svg+xml' PATH_INFO=/qr.svg
expect_cgi 'Content-Type: text/javascript' PATH_INFO=/qr.mjs
expect_cgi '403 Forbidden' PATH_INFO=/qr.mjs HTTP_HOST=evil.example
expect_cgi '404 Not Found' PATH_INFO=/icon/future-game
expect_cgi '404 Not Found' PATH_INFO=/icon/arcdrop
expect_cgi '404 Not Found' PATH_INFO=/icon/uninstalled
expect_cgi '404 Not Found' PATH_INFO=/icon/../future-game
expect_cgi '403 Forbidden' PATH_INFO=/style.css TEST_PEER_DEV=eth0
expect_cgi '403 Forbidden' PATH_INFO=/qr.svg HTTP_HOST=evil.example
expect_cgi '405 Method Not Allowed' PATH_INFO=/launcher.mjs REQUEST_METHOD=POST
expect_cgi '404 Not Found' PATH_INFO=/qr.svg QUERY_STRING=foo
expect_cgi 'Content-Type: text/css' PATH_INFO=/style.css REQUEST_METHOD=HEAD
python3 - "$TMP/page" <<'PYHEAD'
from pathlib import Path
import sys
assert Path(sys.argv[1]).read_bytes().endswith(b'\r\n\r\n')
PYHEAD
expect_lines 1 "$TEST_JOB_REQUESTS"
[ ! -s "$TEST_NETWORK_REQUESTS" ]
stage='launcher changed LAN IP'
expect_cgi_page 'http://10.20.30.1/future-game/' TEST_LAN_IP=10.20.30.1 SERVER_ADDR=10.20.30.1 REMOTE_ADDR=10.20.30.20
stage='launcher IPv6 destination'
expect_cgi_page 'http://192.168.44.1/future-game/' SERVER_ADDR=fd00::1 REMOTE_ADDR=fd00::20
stage='launcher IP fallback'
expect_cgi_page 'future-game/' HTTP_HOST=192.168.44.1
stage='launcher LAN isolation'
expect_cgi '403 Forbidden' TEST_PEER_DEV=eth0
expect_cgi '403 Forbidden' 'TEST_ROUTE_VIA=via 192.168.44.254'
expect_cgi '403 Forbidden' SERVER_ADDR=203.0.113.1
stage='launcher host restriction'
expect_cgi '403 Forbidden' HTTP_HOST=evil.example
stage='launcher method restriction'
expect_cgi '405 Method Not Allowed' REQUEST_METHOD=POST
stage='launcher path and query restriction'
expect_cgi '404 Not Found' PATH_INFO=/extra
expect_cgi '404 Not Found' QUERY_STRING=foo
expect_cgi 'Content-Type: text/html' REQUEST_METHOD=HEAD
expect_lines 4 "$TEST_JOB_REQUESTS"
[ ! -s "$TEST_NETWORK_REQUESTS" ]
stage='repair link opens a new tab'
chmod -x "$TMP/www/cgi-bin/arcdrop"
expect_cgi_page 'data-id="arcdrop" data-category="utilities" data-status="unavailable"><a class="app" href="http://192.168.44.1/#apps" target="_blank" rel="noopener noreferrer"'
chmod +x "$TMP/www/cgi-bin/arcdrop"
stage='launcher removal and empty list'
rm "$TMP/lists/future-game.list"
"$manager" launcher-list > "$TMP/out"
! grep -q '^future-game' "$TMP/out" || exit 1
expect_cgi '404 Not Found' PATH_INFO=/icon/future-game
rm "$TMP/lists/smartsafehub-app-arcdrop.list"
expect_cgi_page 'data-id="future-game" data-category="entertainment" data-status="uninstalled"><a class="app" href="http://192.168.44.1/#apps" target="_blank" rel="noopener noreferrer"'
! grep -Fq 'href="http://192.168.44.1/future-game/' "$TMP/page" || exit 1
! grep -Fq 'data-status="installed"' "$TMP/page" || exit 1
# A zero-installed library still shows approved apps; a truly empty catalog does not.
: > "$SMARTSAFEHUB_APPS_LAUNCHER_CACHE"
expect_cgi_page '열 수 있는 앱이 없습니다'
stage='reviewed native apps and offline state'
cat > "$TMP/runtime/apps-catalog.json" <<'JSON'
{"schema":1,"apps":[
{"id":"jarbis","name":"Jarbis","icon_image_url":"https://www.smartsafehub.com/media/app-icons/dddddddddddddddddddddddddddddddd.png","runtime":"router","installer":"apk","web_ui":{"type":"smartsafehub","path":"#smarthome","package":"jarbis"},"packages":[{"name":"jarbis"}]},
{"id":"travelmate","name":"Travelmate","runtime":"router","installer":"apk","web_ui":{"type":"luci","path":"/cgi-bin/luci/admin/services/travelmate","package":"luci-app-travelmate"},"packages":[{"name":"luci-app-travelmate"}]},
{"id":"wake-on-lan","name":"Wake-on-LAN","runtime":"router","installer":"apk","web_ui":{"type":"luci","path":"/cgi-bin/luci/admin/services/wol","package":"luci-app-wol"},"packages":[{"name":"luci-app-wol"}]},
{"id":"network-usage-monitor","name":"Network usage","runtime":"router","installer":"apk","web_ui":{"type":"luci","path":"/cgi-bin/luci/admin/services/nlbw/display","package":"luci-app-nlbwmon"},"packages":[{"name":"luci-app-nlbwmon"}]},
{"id":"unknown-native","name":"Wrong route","runtime":"router","installer":"apk","web_ui":{"type":"luci","path":"/cgi-bin/luci/admin/services/wol","package":"luci-app-wol"},"packages":[{"name":"luci-app-wol"}]}
]}
JSON
cp "$TMP/runtime/apps-catalog.json" "$TMP/native-catalog"
"$manager" launcher-cache
expect_lines 4 "$SMARTSAFEHUB_APPS_LAUNCHER_CACHE"
rm "$TMP/runtime/apps-catalog.json"
: > "$TMP/lists/jarbis.list"
: > "$TMP/lists/luci-app-travelmate.list"
: > "$TMP/lists/luci-app-nlbwmon.list"
"$manager" launcher-store > "$TMP/store"
expect_lines 4 "$TMP/store"
grep -Eq '^jarbis[[:space:]].*[[:space:]]installed[[:space:]]admin$' "$TMP/store"
grep -Eq '^wake-on-lan[[:space:]].*[[:space:]]uninstalled[[:space:]]admin$' "$TMP/store"
"$manager" launcher-list > "$TMP/out"
expect_lines 0 "$TMP/out"
expect_cgi_page 'href="http://192.168.44.1/#smarthome"'
grep -Fq 'href="http://192.168.44.1/cgi-bin/luci/admin/services/travelmate"' "$TMP/page"
grep -Fq 'href="http://192.168.44.1/cgi-bin/luci/admin/services/nlbw/display"' "$TMP/page"
grep -Fq 'data-id="wake-on-lan" data-category="network" data-status="uninstalled"><a class="app" href="http://192.168.44.1/#apps" target="_blank" rel="noopener noreferrer"' "$TMP/page"
! grep -Fq 'href="http://192.168.44.1/cgi-bin/luci/admin/services/wol"' "$TMP/page" || exit 1
grep -Fq 'src="https://www.smartsafehub.com/media/app-icons/dddddddddddddddddddddddddddddddd.png"' "$TMP/page"
grep -Fq 'data-i18n="adminRequired">관리자 전용' "$TMP/page"
grep -Fq 'data-i18n="openAdmin">관리 화면 열기' "$TMP/page"
: > "$TMP/lists/luci-app-wol.list"
expect_cgi_page 'href="http://192.168.44.1/cgi-bin/luci/admin/services/wol"'
rm "$TMP/lists/luci-app-travelmate.list"
expect_cgi_page 'data-id="travelmate" data-category="network" data-status="uninstalled"><a class="app" href="http://192.168.44.1/#apps" target="_blank" rel="noopener noreferrer"'
! grep -Fq 'href="http://192.168.44.1/cgi-bin/luci/admin/services/travelmate"' "$TMP/page" || exit 1
stage='native route and package validation'
python3 - "$TMP/native-catalog" "$TMP/runtime/apps-catalog.json" <<'PYNATIVE'
import json,sys
with open(sys.argv[1]) as f: data=json.load(f)
data['apps'][0]['web_ui']['path']='#apps'
data['apps'][1]['packages']=[{'name':'unrelated'}]
data['apps'][2]['web_ui']['path']='/cgi-bin/luci/admin/system/reboot'
data['apps'][3]['web_ui']={'type':'none','path':'','package':''}
with open(sys.argv[2],'w') as f: json.dump(data,f)
PYNATIVE
"$manager" launcher-cache
expect_lines 0 "$SMARTSAFEHUB_APPS_LAUNCHER_CACHE"
expect_cgi_page '열 수 있는 앱이 없습니다'
stage='exact resource allowlist'
python3 - "$ROOT/root/etc/uhttpd/smartsafehub-root.json" <<'PYROUTE'
import json,re,sys
with open(sys.argv[1]) as f: handler=json.load(f)
pattern=handler['request'][0][2][3][1][1][2]
base='/cgi-bin/smartsafehub-app-launcher'
for suffix in ['', '/style.css','/launcher.mjs','/qr.mjs','/qr.svg']:
    assert re.fullmatch(pattern,base+suffix), suffix
for suffix in ['/styleXcss','/style.css?foo','/icon/future-game','/icon/../luci','/icon/'+('a'*81),'/icon/a%2fb','/unknown','/style.css/']:
    assert not re.fullmatch(pattern,base+suffix), suffix
PYROUTE
stage='uhttpd routing integration'
# Use the real uhttpd JSON script engine in CI. Test the actual CGI separately
# above, with mocked network/APK state; no root or router is required.
if command -v uhttpd >/dev/null 2>&1; then
 python3 - "$ROOT" "$TMP" <<'PY'
from pathlib import Path
import http.client, os, socket, subprocess, sys, time
root, tmp=map(Path,sys.argv[1:]); www=tmp/'http-www'; (www/'cgi-bin').mkdir(parents=True)
for name, marker in [('smartsafehub-app-launcher','LAUNCHER'),('luci','MANAGEMENT'),('arcdrop','PRIVATE')]:
    path=www/'cgi-bin'/name; path.write_text('#!/bin/sh\nprintf "Content-Type: text/plain\\r\\n\\r\\n'+marker+':%s\\n" "${PATH_INFO:-}"\n'); path.chmod(0o755)
(www/'secret.txt').write_text('PRIVATE')
with socket.socket() as s:
    s.bind(('127.0.0.1',0)); port=s.getsockname()[1]
proc=subprocess.Popen(['uhttpd','-f','-p',f'127.0.0.1:{port}','-h',str(www),'-x','/cgi-bin','-H',str(root/'root/etc/uhttpd/smartsafehub-root.json')],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
def request(host,path):
    c=http.client.HTTPConnection('127.0.0.1',port,timeout=3)
    try:
        c.request('GET',path,headers={'Host':host}); res=c.getresponse(); return res.status,res.read()
    finally: c.close()
try:
    for _ in range(50):
        try: request('apps.smartsafehub.com','/'); break
        except OSError: time.sleep(.05)
    for host in ['apps.smartsafehub.com','APPS.SmartSafeHub.COM:80','apps.smartsafehub.com.']:
        status,body=request(host,'/'); assert status==200 and b'LAUNCHER' in body,(host,status,body)
        for asset in ['/style.css','/launcher.mjs','/qr.mjs','/qr.svg']:
            status,body=request(host,'/cgi-bin/smartsafehub-app-launcher'+asset); assert status==200 and ('LAUNCHER:'+asset).encode() in body,(host,asset,status,body)
        for path in ['/cgi-bin/luci/','/cgi-bin/arcdrop','/ubus','/secret.txt','/%63gi-bin/luci/','/cgi-bin/smartsafehub-app-launcher/../luci/','/cgi-bin/smartsafehub-app-launcher/icon/future-game','/cgi-bin/smartsafehub-app-launcher/icon/../luci','/cgi-bin/smartsafehub-app-launcher/style.css?x=1','/cgi-bin/smartsafehub-app-launcher/secret.txt','/?x=1']:
            status,body=request(host,path); assert status==403 and b'PRIVATE' not in body and b'MANAGEMENT' not in body,(host,path,status,body)
    status,body=request('192.168.1.1','/'); assert status==200 and b'MANAGEMENT' in body,(status,body)
    status,body=request('192.168.1.1','/cgi-bin/smartsafehub-app-launcher'); assert status==200 and b'LAUNCHER' in body
finally:
    proc.terminate(); proc.wait(timeout=5)
PY
else
 [ "${SMARTSAFEHUB_REQUIRE_UHTTPD:-0}" != 1 ] || { echo 'FAIL: uhttpd is required but not installed' >&2; exit 1; }
fi
printf 'PASS: Apps launcher DNS lifecycle, offline list, HTML safety, LAN isolation and routing\n'
