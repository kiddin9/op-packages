#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
set -eu
ROOT_DIR="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
CGI="$ROOT_DIR/root/www/cgi-bin/smartsafehub-install-status"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT HUP INT TERM
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
[ -x "$CGI" ] || fail 'CGI must be executable'
IDENTITY_CGI="$ROOT_DIR/root/www/cgi-bin/smartsafehub-install-identity"
[ -x "$IDENTITY_CGI" ] || fail 'identity CGI must be executable'
grep -Fxq 'exec /rom/www/cgi-bin/smartsafehub-install-status' "$IDENTITY_CGI" || fail 'identity CGI must execute the ROM version'
# ax3000q_v1: the firmware build and released Installers pin these bytes. See docs/INSTALLER.md.
for pin in \
	"$IDENTITY_CGI 393a2e2dd1a6ddea2bd32325d66a49c7c32cc20f2ffd89c078a5f0e2a2605062" \
	"$CGI 0c89adcaa6fcb5a8e1b278283b9a2b93e9b10bac935533ef9d4a54741498377b"; do
	file="${pin% *}"
	[ "$(sha256sum "$file" | cut -d ' ' -f 1)" = "${pin##* }" ] || fail "AX3000Q ROM contract changed: ${file##*/}"
done
QUERY_STRING=schema=4 "$IDENTITY_CGI" | grep -q '400 Bad Request' || fail 'identity CGI must reject legacy query'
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
 rm -f "$TMP/fw-env-config-path"
 "$CGI" > "$TMP/out" 2> "$TMP/cgi.err" || fail "CGI failed: $(cat "$TMP/cgi.err")"
 [ ! -s "$TMP/cgi.err" ] || fail "unexpected CGI stderr: $(cat "$TMP/cgi.err")"
 if [ -f "$TMP/fw-env-config-path" ]; then
  config_path="$(cat "$TMP/fw-env-config-path")"
  [ ! -e "${config_path%/*}" ] || fail "U-Boot temporary directory was not removed: ${config_path%/*}"
 fi
 tr -d '\r' < "$TMP/out" > "$TMP/response"
 grep -Fxq "Status: $1" "$TMP/response" || fail "expected $1: $(cat "$TMP/response")"
 grep -Fxq 'Cache-Control: no-store, max-age=0' "$TMP/response" || fail 'missing cache policy'
 if grep -qi '^Access-Control-Allow-' "$TMP/response"; then fail 'CORS enabled'; fi
 tail -n 1 "$TMP/response" | jq -e "$2" >/dev/null || fail "unexpected response: $(cat "$TMP/response")"
}
export SMARTSAFEHUB_INSTALL_MOUNTS="$TMP/mounts" SMARTSAFEHUB_INSTALL_INIT_MOUNTS="$TMP/init-mounts" SMARTSAFEHUB_INSTALL_SYS="$TMP/sys"
mkdir -p "$TMP/sys/ubi/ubi0" "$TMP/sys/ubi/ubi0_2" "$TMP/sys/mtd/mtd7"
for entry in ubi/ubi0/mtd_num:7 ubi/ubi0/eraseblock_size:126976 ubi/ubi0/ro_mode:0 ubi/ubi0_2/name:rootfs_data ubi/ubi0_2/type:dynamic ubi/ubi0_2/corrupted:0 ubi/ubi0_2/upd_marker:0 mtd/mtd7/name:ubi mtd/mtd7/size:115343360 mtd/mtd7/erasesize:131072; do
 printf '%s\n' "${entry#*:}" > "$TMP/sys/${entry%:*}"
done
cat > "$TMP/mounts" <<'MOUNTS'
/dev/root /rom squashfs ro 0 0
/dev/ubi0_2 /overlay ubifs rw 0 0
overlayfs:/overlay / overlay rw,lowerdir=/,upperdir=/overlay/upper,workdir=/overlay/work 0 0
MOUNTS
cp "$TMP/mounts" "$TMP/init-mounts"
valid='{"schema":1,"device_code":"iptime-ax3000sm","build_id":"20260913T070000Z-abcdef123456","secret":"never-return"}'
write_metadata "$valid"
printf '%s\n' iptime,ax3000sm > "$SMARTSAFEHUB_INSTALL_BOARD_FILE"
expect '200 OK' '. == {schema:2,device_code:"iptime-ax3000sm",build_id:"20260913T070000Z-abcdef123456"}'
(export QUERY_STRING=schema=3; expect '200 OK' '.schema==3 and .storage=="persistent"')
(export QUERY_STRING=schema=5; expect '503 Service Unavailable' '.error=="unavailable"')
mkdir -p "$TMP/sys/net/br-lan" "$TMP/sys/mtd/mtd1" "$TMP/dev"
printf 'b0:38:6c:02:35:4b\n' > "$TMP/sys/net/br-lan/address"
printf 'u-boot-env\n' > "$TMP/sys/mtd/mtd1/name"
printf '524288\n' > "$TMP/sys/mtd/mtd1/size"
printf '131072\n' > "$TMP/sys/mtd/mtd1/erasesize"
ln -s /dev/null "$TMP/dev/mtd1"
cat > "$TMP/bin/fw_printenv" <<'STUB'
#!/bin/sh
[ "$1" = -c ] && [ "$3" = product_id ] && [ "$4" = ethaddr ] || exit 1
[ "$(cat "$2")" = "$SMARTSAFEHUB_INSTALL_DEV/mtd1 0x0 0x20000 0x20000 1" ] || exit 1
if [ -n "${SMARTSAFEHUB_INSTALL_TEST_CONFIG_PATH:-}" ]; then
 printf '%s\n' "$2" > "$SMARTSAFEHUB_INSTALL_TEST_CONFIG_PATH"
fi
[ "${ENV_EXIT:-0}" = 0 ] || exit 1
[ "${ENV_WARN:-0}" = 0 ] || echo 'Bad CRC' >&2
printf 'product_id=%s\nethaddr=%s\n' "${PRODUCT_ID:-ax3ksm}" "${BOOT_MAC:-b0:38:6c:02:35:48}"
STUB
chmod +x "$TMP/bin/fw_printenv"
export SMARTSAFEHUB_INSTALL_DEV="$TMP/dev" SMARTSAFEHUB_INSTALL_FW_PRINTENV="$TMP/bin/fw_printenv"
export SMARTSAFEHUB_INSTALL_ACTIVE_FILE="$TMP/active.json"
export SMARTSAFEHUB_INSTALL_TEST_CONFIG_PATH="$TMP/fw-env-config-path"
cp "$SMARTSAFEHUB_INSTALL_ROM_FILE" "$SMARTSAFEHUB_INSTALL_ACTIVE_FILE"
(export QUERY_STRING=schema=5; expect '200 OK' '.schema==5 and .storage=="persistent" and .bootloader_mac=="b0:38:6c:02:35:48" and .lan_mac=="b0:38:6c:02:35:4b" and .overlay_metadata=="matches"')
# Isolate Q fixtures from SM, including both mount namespaces and product ID.
# AX3000SE has the same volumes and differs only in its names.
for DEVICE_CODE in iptime-ax3000q iptime-ax3000se; do (
 case "$DEVICE_CODE" in *q) PRODUCT_ID=ax3000q; other=ax3kse ;; *) PRODUCT_ID=ax3kse; other=ax3000q ;; esac
 export QUERY_STRING=schema=6 PRODUCT_ID DEVICE_CODE
 rm -rf "$TMP/q-sys" "$TMP/q-old" "$TMP/data" "$TMP/extra-data"
 export SMARTSAFEHUB_INSTALL_BOARD_FILE="$TMP/q-board" SMARTSAFEHUB_INSTALL_ROM_FILE="$TMP/q-rom"
 export SMARTSAFEHUB_INSTALL_ACTIVE_FILE="$TMP/q-active" SMARTSAFEHUB_INSTALL_SYS="$TMP/q-sys"
 export SMARTSAFEHUB_INSTALL_MOUNTS="$TMP/q-mounts" SMARTSAFEHUB_INSTALL_INIT_MOUNTS="$TMP/q-init"
 printf '%s\n' "iptime,${DEVICE_CODE#iptime-}" > "$SMARTSAFEHUB_INSTALL_BOARD_FILE"
 write_metadata "$valid"
 expect '503 Service Unavailable' '.error=="unavailable"'
 write_metadata "{\"schema\":1,\"device_code\":\"$DEVICE_CODE\",\"build_id\":\"20261222T064558Z-252b729f6060\"}"
 cp "$SMARTSAFEHUB_INSTALL_ROM_FILE" "$SMARTSAFEHUB_INSTALL_ACTIVE_FILE"
 cp -R "$TMP/sys" "$TMP/q-sys"
 mv "$TMP/q-sys/mtd/mtd7" "$TMP/q-sys/mtd/mtd4"
 b="$TMP/q-sys/ubi/ubi0"
 printf '4\n' > "$b/mtd_num"
 printf '502\n' > "$b/avail_eraseblocks"
 printf '880\n' > "$b/total_eraseblocks"
 for row in 1:kernel:36 2:rootfs:52 3:rootfs_data:265; do
  d="${b}_${row%%:*}"; fields="${row#*:}"
  mkdir -p "$d"
  printf '%s\n' "${fields%:*}" > "$d/name"
  printf '%s\n' "${fields#*:}" > "$d/reserved_ebs"
  printf 'dynamic\n' > "$d/type"
  printf '0\n' > "$d/corrupted"; printf '0\n' > "$d/upd_marker"
 done
 sed 's/ubi0_2/ubi0_3/' "$TMP/mounts" > "$TMP/q-mounts"
 cp "$TMP/q-mounts" "$TMP/q-init"
 cat > "$TMP/bin/df" <<'STUB'
#!/bin/sh
printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/ubi0_3 28440 60 26931 0%% /overlay\n'
STUB
 chmod +x "$TMP/bin/df"
 expect '200 OK' '.schema==6 and .device_code==env.DEVICE_CODE and .storage=="persistent" and .overlay_metadata=="matches" and .allocation=={overlay_lebs:265,available_lebs:502,overlay_total_kib:28440}'
 (export QUERY_STRING=schema=5; expect '200 OK' '.schema==5 and .storage=="persistent" and (has("allocation")|not)')
 python3 "$ROOT_DIR/tools/check_cgi_http.py" install-q "$CGI"
 for wrong in ax3ksm "$other"; do (export PRODUCT_ID="$wrong"; expect '503 Service Unavailable' '.error=="unavailable"'); done
 (export ENV_WARN=1; expect '503 Service Unavailable' '.error=="unavailable"')
 (export SMARTSAFEHUB_INSTALL_INIT_MOUNTS="$TMP/mounts"; expect '200 OK' '.storage=="invalid" and .allocation==null')
 printf '1\n' > "${b}_1/corrupted"
 expect '200 OK' '.storage=="invalid" and .allocation==null'
 printf '0\n' > "${b}_1/corrupted"
 # Reinstall after OEM restore. Reject duplicate data IDs and stale mount/df sources.
 cp -R "${b}_3" "${b}_0"
 expect '200 OK' '.storage=="invalid" and .allocation==null'
 mv "${b}_3" "$TMP/q-old"
 sed 's/ubi0_2/ubi0_0/' "$TMP/mounts" > "$TMP/q-mounts"
 expect '200 OK' '.storage=="invalid" and .allocation==null'
 cp "$TMP/q-mounts" "$TMP/q-init"
 expect '200 OK' '.storage=="persistent" and .allocation==null'
 sed 's/ubi0_3/ubi0_0/;s/28467/28440/' "$TMP/bin/df" > "$TMP/df-zero"
 cp "$TMP/df-zero" "$TMP/bin/df"
 chmod +x "$TMP/bin/df"
 expect '200 OK' '.schema==6 and .storage=="persistent" and .allocation=={overlay_lebs:265,available_lebs:502,overlay_total_kib:28440}'
 (export QUERY_STRING=schema=5; expect '200 OK' '.storage=="persistent" and (has("allocation")|not)')
 for flag in corrupted upd_marker; do
  printf '1\n' > "${b}_0/$flag"
  expect '200 OK' '.storage=="invalid" and .allocation==null'
  printf '0\n' > "${b}_0/$flag"
 done
 # Simulate NAND recreation with kernel/rootfs/data at 0/1/2. Sizes may vary.
 (
  mv "${b}_0" "$TMP/data"
  mv "${b}_1" "${b}_0"
  mv "${b}_2" "${b}_1"
  mv "$TMP/data" "${b}_2"
  printf '767\n' > "${b}_2/reserved_ebs"
  printf '0\n' > "$b/avail_eraseblocks"
  expect '200 OK' '.storage=="invalid" and .allocation==null'
  cp "$TMP/mounts" "$TMP/q-mounts"
  cp "$TMP/mounts" "$TMP/q-init"
  expect '200 OK' '.storage=="persistent" and .allocation==null'
  sed 's/ubi0_0/ubi0_2/;s/28440/87000/' "$TMP/df-zero" > "$TMP/bin/df"
  expect '200 OK' '.storage=="persistent" and .allocation=={overlay_lebs:767,available_lebs:0,overlay_total_kib:87000}'
  (export QUERY_STRING=schema=5; expect '200 OK' '.storage=="persistent" and (has("allocation")|not)')
  cp -R "${b}_2" "${b}_3"
  expect '200 OK' '.storage=="invalid" and .allocation==null'
  mv "${b}_3" "$TMP/extra-data"
  printf '1\n' > "${b}_2/upd_marker"
  expect '200 OK' '.storage=="invalid" and .allocation==null'
  printf '0\n' > "${b}_2/upd_marker"
  printf 'kernel\n' > "${b}_1/name"
  expect '200 OK' '.storage=="invalid" and .allocation==null'
  printf 'rootfs\n' > "${b}_0/name"
  expect '200 OK' '.storage=="invalid" and .allocation==null'
 )
 printf 'rootfs\n' > "${b}_0/name"
 expect '200 OK' '.storage=="invalid" and .allocation==null'
 (export QUERY_STRING=schema=2; expect '503 Service Unavailable' '.error=="unavailable"')
 rm "$TMP/bin/df"
) || exit 1; done
# Schema 6 is read-only and leaves legacy schema 5 response unchanged.
(
 for entry in 0:kernel:36 1:rootfs:52 3:kernel2:31 4:rootfs2:32; do
  id="${entry%%:*}"; rest="${entry#*:}"; vol="$TMP/sys/ubi/ubi0_$id"
  mkdir "$vol"; printf '%s\n' "${rest%:*}" > "$vol/name"
  printf 'dynamic\n' > "$vol/type"; printf '0\n' > "$vol/corrupted"; printf '0\n' > "$vol/upd_marker"
  printf '%s\n' "${rest#*:}" > "$vol/reserved_ebs"
 done
 printf '265\n' > "$TMP/sys/ubi/ubi0_2/reserved_ebs"
 printf '439\n' > "$TMP/sys/ubi/ubi0/avail_eraseblocks"
 printf '880\n' > "$TMP/sys/ubi/ubi0/total_eraseblocks"
 cat > "$TMP/bin/df" <<'STUB'
#!/bin/sh
[ "$*" = '-Pk /overlay' ] || exit 1
printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/ubi0_2 %s 100 28000 1%% /overlay\n' "${DF_KIB:-28467}"
STUB
 chmod +x "$TMP/bin/df"
 (export QUERY_STRING=schema=6; expect '200 OK' '.schema==6 and .allocation=={overlay_lebs:265,available_lebs:439,overlay_total_kib:28467}')
 (export QUERY_STRING=schema=5; expect '200 OK' 'has("allocation")|not')
 (export QUERY_STRING=schema=6 DF_KIB=999999; expect '200 OK' '.allocation==null')
 for bad in 999 -1 0439 invalid; do
  printf '%s\n' "$bad" > "$TMP/sys/ubi/ubi0/avail_eraseblocks"
  (export QUERY_STRING=schema=6; expect '200 OK' '.allocation==null')
 done
 printf '439\n' > "$TMP/sys/ubi/ubi0/avail_eraseblocks"
 printf '1\n' > "$TMP/sys/ubi/ubi0_4/corrupted"
 (export QUERY_STRING=schema=6; expect '200 OK' '.allocation==null')
 printf '0\n' > "$TMP/sys/ubi/ubi0_4/corrupted"
 mkdir "$TMP/sys/ubi/ubi0_5"
 (export QUERY_STRING=schema=6; expect '200 OK' '.allocation==null')
 rmdir "$TMP/sys/ubi/ubi0_5"
 printf '{"build_id":"older"}\n' > "$SMARTSAFEHUB_INSTALL_ACTIVE_FILE"
 (export QUERY_STRING=schema=6; expect '200 OK' '.allocation==null and .overlay_metadata=="stale"')
 cp "$SMARTSAFEHUB_INSTALL_ROM_FILE" "$SMARTSAFEHUB_INSTALL_ACTIVE_FILE"
 printf '704\n' > "$TMP/sys/ubi/ubi0_2/reserved_ebs"
 printf '0\n' > "$TMP/sys/ubi/ubi0/avail_eraseblocks"
 (export QUERY_STRING=schema=6 DF_KIB=78643; expect '200 OK' '.allocation.overlay_lebs==704 and .allocation.available_lebs==0 and .allocation.overlay_total_kib==78643')
 rm -rf "$TMP/sys/ubi/ubi0_0" "$TMP/sys/ubi/ubi0_1" "$TMP/sys/ubi/ubi0_3" "$TMP/sys/ubi/ubi0_4"
 rm "$TMP/bin/df" "$TMP/sys/ubi/ubi0_2/reserved_ebs" "$TMP/sys/ubi/ubi0/avail_eraseblocks" "$TMP/sys/ubi/ubi0/total_eraseblocks"
)
printf '{"build_id":"older"}\n' > "$SMARTSAFEHUB_INSTALL_ACTIVE_FILE"
(export QUERY_STRING=schema=5; expect '200 OK' '.overlay_metadata=="stale"')
rm "$SMARTSAFEHUB_INSTALL_ACTIVE_FILE"
(export QUERY_STRING=schema=5; expect '200 OK' '.overlay_metadata=="unknown"')
(export QUERY_STRING=schema=5 ENV_EXIT=1; expect '503 Service Unavailable' '.error=="unavailable"')
(export QUERY_STRING=schema=5 ENV_WARN=1; expect '503 Service Unavailable' '.error=="unavailable"')
(export QUERY_STRING=schema=5 PRODUCT_ID=wrong; expect '503 Service Unavailable' '.error=="unavailable"')
for mac in 00:00:00:00:00:00 ff:ff:ff:ff:ff:ff 'invalid'; do
 (export QUERY_STRING=schema=5 BOOT_MAC="$mac"; expect '503 Service Unavailable' '.error=="unavailable"')
done
(export QUERY_STRING=schema=5 REMOTE_ADDR=10.0.0.2; expect '403 Forbidden' '.error=="forbidden"')
(export QUERY_STRING=schema=4; expect '200 OK' '.schema==4 and .storage=="persistent"')
(export QUERY_STRING=schema=2; expect '200 OK' '.schema==2')
(export HTTP_X_SMARTSAFEHUB_INSTALL_SCHEMA=4; expect '200 OK' '.schema==2')
for query in 'schema=99' 'schema=' 'schema=04' 'schema=%34' 'schema=4&schema=4' 'schema=4&x=1' 'schema=4;' 'schema=4+'; do
 (export QUERY_STRING="$query"; expect '400 Bad Request' '.error=="schema"')
done
python3 "$ROOT_DIR/tools/check_cgi_http.py" install-persistent "$CGI"

cp "$TMP/mounts" "$TMP/good"
# Known missing data volume is distinguished from arbitrary RAM or corruption.
mv "$TMP/sys/ubi/ubi0_2" "$TMP/data-volume"
for entry in 0:kernel 1:rootfs 3:kernel2 4:rootfs2; do
 vol="$TMP/sys/ubi/ubi0_${entry%:*}";mkdir "$vol"
 printf '%s\n' "${entry#*:}" > "$vol/name"
 printf 'dynamic\n' > "$vol/type";printf '0\n' > "$vol/corrupted";printf '0\n' > "$vol/upd_marker"
done
printf '704\n' > "$TMP/sys/ubi/ubi0/avail_eraseblocks"
cat > "$TMP/mounts" <<'MOUNTS'
/dev/root /rom squashfs ro 0 0
tmpfs /tmp/root tmpfs rw 0 0
overlayfs:/tmp/root / overlay rw,lowerdir=/,upperdir=/tmp/root/upper,workdir=/tmp/root/work 0 0
MOUNTS
cp "$TMP/mounts" "$TMP/init-mounts"
(export QUERY_STRING=schema=4; expect '200 OK' '.storage=="factory_pending"')
(export QUERY_STRING=schema=5; expect '200 OK' '.storage=="factory_pending" and .overlay_metadata=="unknown"')
(export QUERY_STRING=schema=6; expect '200 OK' '.storage=="factory_pending" and .allocation==null')
python3 "$ROOT_DIR/tools/check_cgi_http.py" install-pending "$CGI"
(export QUERY_STRING=schema=3; expect '200 OK' '.storage=="volatile"')
expect '503 Service Unavailable' '.error=="unavailable"'
for setting in ubi0_4/name:rootfs_data ubi0_4/corrupted:1 ubi0_4/upd_marker:1 ubi0_4/type:static ubi0/avail_eraseblocks:1 ubi0/ro_mode:1; do
 f="$TMP/sys/ubi/${setting%:*}";old="$(cat "$f")";printf '%s\n' "${setting#*:}" > "$f"
 (export QUERY_STRING=schema=4; expect '200 OK' '.storage!="factory_pending"')
 printf '%s\n' "$old" > "$f"
done
mkdir "$TMP/sys/ubi/ubi0_5"
(export QUERY_STRING=schema=4; expect '200 OK' '.storage!="factory_pending"')
rmdir "$TMP/sys/ubi/ubi0_5"
cp "$TMP/good" "$TMP/init-mounts"
(export QUERY_STRING=schema=4; expect '200 OK' '.storage!="factory_pending"')
mv "$TMP/data-volume" "$TMP/sys/ubi/ubi0_2"
cp "$TMP/good" "$TMP/mounts"
printf '%s\n' 'tmpfs /tmp/root tmpfs rw 0 0' > "$TMP/mounts"
(export QUERY_STRING=schema=3; expect '200 OK' '.storage=="volatile"')
expect '503 Service Unavailable' '.error=="unavailable"'
cp "$TMP/good" "$TMP/mounts"
sed 's@workdir=/overlay/work@workdir=/tmp/work@' "$TMP/good" > "$TMP/init-mounts"
(export QUERY_STRING=schema=3; expect '200 OK' '.storage=="invalid"')
cp "$TMP/good" "$TMP/init-mounts"
printf '1\n' > "$TMP/sys/ubi/ubi0_2/corrupted"
(export QUERY_STRING=schema=3; expect '200 OK' '.storage=="invalid"')
printf '0\n' > "$TMP/sys/ubi/ubi0_2/corrupted"
sed 's@/dev/ubi0_2@/dev/ubi0_4@' "$TMP/good" > "$TMP/mounts"
(export QUERY_STRING=schema=3; expect '200 OK' '.storage=="invalid"')
cp "$TMP/good" "$TMP/mounts"
(export SMARTSAFEHUB_INSTALL_MOUNTS="$TMP/nonexistent" QUERY_STRING=schema=3; expect '200 OK' '.storage=="unknown"')
write_metadata '{"schema":1,"device_code":"iptime-ax3000se","build_id":"build-2"}'
printf '%s\n' iptime,ax3000se > "$SMARTSAFEHUB_INSTALL_BOARD_FILE"
# An AX3000SM layout never counts as persistent AX3000SE storage.
expect '503 Service Unavailable' '.error=="unavailable"'
(export QUERY_STRING=schema=3; expect '200 OK' '.schema==3 and .device_code=="iptime-ax3000se" and .storage=="invalid"')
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
