#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
set -eu
ROOT_DIR="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
CGI="$ROOT_DIR/root/www/cgi-bin/smartsafehub-install-status"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT HUP INT TERM
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
[ -x "$CGI" ] || fail 'CGI must be executable'
mkdir -p "$TMP/bin"
cat > "$TMP/bin/ubus" <<'STUB'
#!/bin/sh
[ "$*" = '-t 2 call network.interface.lan status' ] || exit 1
printf '%s\n' "$LAN_JSON"
STUB
cat > "$TMP/bin/ip" <<'STUB'
#!/bin/sh
[ "$*" = "-4 route get $REMOTE_ADDR" ] || exit 1
printf '%s\n' "$ROUTE"
STUB
cat > "$TMP/bin/jsonfilter" <<'STUB'
#!/bin/sh
if [ "$1" = -i ]; then file="$2"; shift 2; else file=-; fi
[ "$1" = -e ] || exit 1
case "$2" in
 '@.up') expr='.up';;
 '@.l3_device') expr='.l3_device';;
 '@["ipv4-address"][*].address') expr='.["ipv4-address"][].address';;
 '@.schema') expr='.schema';;
 '@.device_code') expr='.device_code';;
 '@.build_id') expr='.build_id';;
 *) exit 1;;
esac
if [ "$file" = - ]; then jq -er "$expr"; else jq -er "$expr" "$file"; fi
STUB
chmod +x "$TMP/bin/"*
export PATH="$TMP/bin:$PATH"
export SMARTSAFEHUB_INSTALL_ROM_FILE="$TMP/rom.json" SMARTSAFEHUB_INSTALL_BOARD_FILE="$TMP/board"
export REQUEST_METHOD=GET SERVER_ADDR=192.168.1.1 REMOTE_ADDR=192.168.1.2 HTTP_HOST=192.168.1.1 QUERY_STRING= PATH_INFO=
export LAN_JSON='{"up":true,"l3_device":"br-lan","ipv4-address":[{"address":"192.168.1.1","mask":24}]}'
export ROUTE='192.168.1.2 dev br-lan src 192.168.1.1 uid 0'
write_metadata() { printf '%s\n' "$1" > "$SMARTSAFEHUB_INSTALL_ROM_FILE"; }
expect() {
 "$CGI" > "$TMP/out"
 tr -d '\r' < "$TMP/out" > "$TMP/response"
 grep -Fxq "Status: $1" "$TMP/response" || fail "expected $1: $(cat "$TMP/response")"
 grep -Fxq 'Cache-Control: no-store, max-age=0' "$TMP/response" || fail 'missing cache policy'
 if grep -qi '^Access-Control-Allow-' "$TMP/response"; then fail 'CORS enabled'; fi
 tail -n 1 "$TMP/response" | jq -e "$2" >/dev/null || fail "unexpected response: $(cat "$TMP/response")"
}
valid='{"schema":1,"device_code":"iptime-ax3000sm","build_id":"20260913T070000Z-abcdef123456","secret":"never-return"}'
write_metadata "$valid"
printf '%s\n' iptime,ax3000sm > "$SMARTSAFEHUB_INSTALL_BOARD_FILE"
expect '200 OK' '. == {schema:2,device_code:"iptime-ax3000sm",build_id:"20260913T070000Z-abcdef123456"}'
write_metadata '{"schema":1,"device_code":"iptime-ax3000se","build_id":"build-2"}'
printf '%s\n' iptime,ax3000se > "$SMARTSAFEHUB_INSTALL_BOARD_FILE"
expect '200 OK' '. == {schema:2,device_code:"iptime-ax3000se",build_id:"build-2"}'
printf '%s\n' iptime,ax3000sm > "$SMARTSAFEHUB_INSTALL_BOARD_FILE"
expect '503 Service Unavailable' '.error=="unavailable"'
write_metadata "$valid"
for method in POST HEAD DELETE ''; do (export REQUEST_METHOD="$method"; expect '405 Method Not Allowed' '.error=="method"'); done
(export QUERY_STRING='x=1'; expect '400 Bad Request' '.error=="query"')
for peer in 192.168.2.2 10.0.0.2 192.168.1.1 192.168.1.255 192.168.1.02 192.168.1.0 192.168.1.999 '::1' '192.168.1.2;foo' ''; do (export REMOTE_ADDR="$peer"; expect '403 Forbidden' '.error=="forbidden"'); done
(export HTTP_HOST=example.com; expect '403 Forbidden' '.error=="forbidden"')
(export PATH_INFO=/extra; expect '404 Not Found' '.error=="path"')
(export SERVER_ADDR=10.0.0.1; expect '403 Forbidden' '.error=="forbidden"')
(export HTTP_X_FORWARDED_FOR=192.168.1.2 REMOTE_ADDR=10.0.0.2; expect '403 Forbidden' '.error=="forbidden"')
for route in '192.168.1.2 dev eth0 src 192.168.1.1' '192.168.1.2 via 192.168.1.254 dev br-lan src 192.168.1.1' '192.168.1.2 dev br-lan src 10.0.0.1' 'local 192.168.1.2 dev br-lan src 192.168.1.1' '192.168.1.2 dev br-lan' ''; do (export ROUTE="$route"; expect '403 Forbidden' '.error=="forbidden"'); done
for lan in '{"up":false}' '{"up":true,"l3_device":"br-lan","ipv4-address":[{"address":"10.0.0.1"}]}' '{}'; do (export LAN_JSON="$lan"; expect '403 Forbidden' '.error=="forbidden"'); done
for metadata in '{}' '{"schema":2,"device_code":"iptime-ax3000sm","build_id":"valid"}' '{"schema":1,"device_code":"iptime-ax3000sm","build_id":"../invalid"}' '{"schema":1,"device_code":"iptime-ax3000sm","build_id":"a\"b"}' 'not-json'; do write_metadata "$metadata"; expect '503 Service Unavailable' '.error=="unavailable"'; done
write_metadata "$valid"
printf '%s\n' iptime,a3004t > "$SMARTSAFEHUB_INSTALL_BOARD_FILE"
expect '503 Service Unavailable' '.error=="unavailable"'
printf '%s\n' iptime,ax3000sm > "$SMARTSAFEHUB_INSTALL_BOARD_FILE"
printf "%17000s" x > "$SMARTSAFEHUB_INSTALL_ROM_FILE"
expect '503 Service Unavailable' '.error=="unavailable"'
rm "$SMARTSAFEHUB_INSTALL_ROM_FILE"
expect '503 Service Unavailable' '.error=="unavailable"'
printf 'PASS: installation status validates ROM identity, methods and direct LAN routing\n'
