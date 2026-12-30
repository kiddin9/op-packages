#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
set -eu
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
export TMP
# Run the real LAN1 predicate against a private sysfs snapshot and mock route/neighbor.
sed "s|/sys/class/net|$TMP/net|g" "$ROOT/root/usr/lib/smartsafehub/recovery-pilot.sh" > "$TMP/helper"
. "$TMP/helper"
mkdir -p "$TMP/net/br-lan/brif/lan1" "$TMP/net/lan1/brport"
printf '1\n' > "$TMP/net/lan1/carrier"
printf '0x101\n' > "$TMP/net/lan1/brport/port_no"
ROUTE='192.168.1.100 dev br-lan src 192.168.1.1'
NEIGH='192.168.1.100 lladdr 02:11:22:33:44:55 REACHABLE'
ip() {
    case "$*" in
        '-4 route get 192.168.1.100') printf '%s\n' "$ROUTE" ;;
        '-4 neigh show dev br-lan') printf '%s\n' "$NEIGH" ;;
        *) return 1 ;;
    esac
}
# Use the system hexdump where available, or the real BusyBox applet on Linux CI.
if ! command -v hexdump >/dev/null 2>&1; then
    hexdump() { busybox hexdump "$@"; }
fi
FDB="$TMP/net/br-lan/brforward"
# MAC, low port, is_local, age (4 bytes), high port, padding (3 bytes).
valid_fdb() { printf '\002\021\042\063\104\125\001\000\000\000\000\000\001\000\000\000' > "$FDB"; }
reject() { if sshrec_lan1_peer "$1"; then fail "$2"; fi; }
valid_fdb; sshrec_lan1_peer 192.168.1.100 || fail lan1
reject 192.168.1.101 wrong_source
ROUTE='192.168.1.100 via 192.168.1.254 dev br-lan src 192.168.1.1'; reject 192.168.1.100 gateway
ROUTE='192.168.1.100 dev wlan0 src 192.168.1.1'; reject 192.168.1.100 wlan_route
ROUTE='192.168.1.100 dev br-lan src 192.168.1.1'
NEIGH='192.168.1.100 INCOMPLETE'; reject 192.168.1.100 incomplete_neighbor
NEIGH='192.168.1.100 lladdr 02:11:22:33:44:55 REACHABLE'
printf '0x102\n' > "$TMP/net/lan1/brport/port_no"; reject 192.168.1.100 lan2_fdb
printf '0x101\n' > "$TMP/net/lan1/brport/port_no"
printf '\002\021\042\063\104\125\001\001\000\000\000\000\001\000\000\000' > "$FDB"; reject 192.168.1.100 local_fdb
valid_fdb; cat "$FDB" > "$TMP/duplicate"; cat "$TMP/duplicate" >> "$FDB"; reject 192.168.1.100 duplicate_fdb
valid_fdb; printf '0\n' > "$TMP/net/lan1/carrier"; reject 192.168.1.100 link_down
printf '1\n' > "$TMP/net/lan1/carrier"; rm "$FDB"; reject 192.168.1.100 missing_fdb
# Exercise CGI independently: command mocked, no passwords or other actions.
KEY=AAAAC3NzaC1lZDI1NTE5AAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
export KEY
cat > "$TMP/control" <<'EOF'
#!/bin/sh
[ "$*" = web-host-key ] || exit 1
[ "${MOCK_DENY:-}" != 1 ] || exit 1
printf '%s\n' "$KEY"
EOF
chmod +x "$TMP/control"
printf 'iptime,ax3000sm\n' > "$TMP/board"
sed -e "s|/usr/libexec/smartsafehub-recovery|$TMP/control|g" -e "s|/tmp/sysinfo/board_name|$TMP/board|g" "$ROOT/root/www/cgi-bin/smartsafehub-recovery-key" > "$TMP/cgi"
REQUEST_METHOD=GET SERVER_ADDR=192.168.1.1 REMOTE_ADDR=192.168.1.100 HTTP_HOST=192.168.1.1 QUERY_STRING=schema=1
export REQUEST_METHOD SERVER_ADDR REMOTE_ADDR HTTP_HOST QUERY_STRING
sh "$TMP/cgi" > "$TMP/out"; grep -q '^Status: 200 OK' "$TMP/out" || fail cgi_ok
grep -Fq "\"publicKey\":\"$KEY\"" "$TMP/out" || fail cgi_key
grep -Fq '"model":"iptime-ax3000sm"' "$TMP/out" || fail cgi_model
check_denied() { "$@" sh "$TMP/cgi" > "$TMP/out"; grep -q '^Status: 403 Forbidden' "$TMP/out" || fail cgi_deny; if grep -q publicKey "$TMP/out"; then fail key_leak; fi; }
check_denied env REMOTE_ADDR=192.168.1.101
check_denied env SERVER_ADDR=192.168.0.1
check_denied env HTTP_HOST=example.com
check_denied env QUERY_STRING=
check_denied env QUERY_STRING= HTTP_X_SMARTSAFEHUB_RECOVERY=1
check_denied env REQUEST_METHOD=POST
for query in anything schema=2 schema=%31 schema=01 'schema=1&schema=1' 'schema=1&x=1'; do
    check_denied env QUERY_STRING="$query"
done
check_denied env PATH_INFO=/extra
for model in ax3000q ax3000se; do
    printf 'iptime,%s\n' "$model" > "$TMP/board"
    sh "$TMP/cgi" | grep -Fq "\"model\":\"iptime-$model\"" || fail "cgi_model $model"
done
printf 'iptime,a3004t\n' > "$TMP/board"; check_denied env
rm "$TMP/board"; check_denied env
printf 'iptime,ax3000sm\n' > "$TMP/board"
check_denied env HTTP_AUTHORIZATION=secret
check_denied env HTTP_COOKIE=secret
check_denied env CONTENT_LENGTH=2
check_denied env MOCK_DENY=1
python3 "$ROOT/tools/check_cgi_http.py" recovery "$TMP/cgi"
printf 'PASS: LAN1 bridge FDB and route/neighbor checks, credential-free CGI request gates\n'
