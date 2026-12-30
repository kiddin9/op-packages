#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Run the AX3000Q parts of the shared recovery files in a mock file tree.
# AX3000SE uses the same parts, so every check runs once for each board.
set -eu
BOARD="${1:-iptime,ax3000q}"
ROOT="$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP:?}"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
MARKER=usr/share/smartsafehub/ax3000q-recovery-v1
LIB=usr/lib/smartsafehub/recovery-pilot.sh
CONTROL=usr/libexec/smartsafehub-recovery
HOOK=lib/preinit/35_smartsafehub_recovery
TOKEN=abababababababababababababababab
BUILD=20261223T123456Z-252b729f6060
DATA='test binary data'
SIZE=16
DIGEST=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
KEY=AAAAC3NzaC1lZDI1NTE5AAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
HOST_OS="$(uname -s)"
HOST_UID="$(id -u)"
export TMP TOKEN BUILD DIGEST KEY HOST_OS HOST_UID

# Only an AX3000Q image build may add the marker.
[ ! -e "$ROOT/root/$MARKER" ] || fail 'package contains the ROM marker'

cat > "$TMP/mocks" <<'EOF'
id() { echo 0; }
ls() {
    case "$HOST_OS" in
        Darwin|FreeBSD|OpenBSD|NetBSD) meta="$(stat -f '%Sp %l %u' "$2")" || return 1 ;;
        *) meta="$(stat -c '%A %h %u' "$2")" || return 1 ;;
    esac
    printf '%s\n' "$meta" | awk -v uid="$HOST_UID" '{ if($3==uid) $3=0; print $1,$2,$3 }'
}
jsonfilter() { echo "$BUILD"; }
sync() { :; }
sleep() { :; }
boot_hook_add() { [ "$*" = 'preinit_main sshrec_pilot_preinit' ]; }
# A fixture file "release <hash>" stands for that released ROM file.
sha256sum() {
    case "$(cat "$1")" in 'release '*) sed 's/^release //' "$1" ;; *) echo "$DIGEST  $1" ;; esac
}
mockreboot() { : > reset; }
mockupgrade() { [ "$1" = -T ] || { : > reset; return; }; [ "${FAIL_CHECK:-0}" = 0 ]; }
sshrec_lan1_peer() { [ "$1" = 192.168.1.100 ] && [ "${FAIL_LAN1:-0}" = 0 ]; }
sshrec_host_public() { echo "$KEY"; }
# The mounted UBI volume is a directory; the first mount supplies the token.
mount() {
    [ "${FAIL_MOUNT:-0}" = 0 ] || return 1
    case "$*" in
        *remount,rw*) [ "${FAIL_REMOUNT:-0}" = 0 ] ;;
        *) echo "mount $5" >> mounts; [ -z "${VOLUME_TOKEN-$TOKEN}" ] ||
            (umask 077; printf '%s\n' "${VOLUME_TOKEN-$TOKEN}" > tmp/smartsafehub/recovery-overlay/.smartsafehub-failsafe.request) ;;
    esac
}
umount() { [ "${FAIL_UMOUNT:-0}" = 0 ]; }
EOF
# Point every fixed router path at the fixture and every reset command at a mock.
for name in "$LIB" "$CONTROL" "$HOOK"; do
    copy="$TMP/${name##*/}"
    sed -E -e 's#/sbin/reboot#mockreboot#g; s#/sbin/sysupgrade#mockupgrade#g' \
        -e 's#^([[:space:]]*)\. /usr/lib/smartsafehub/recovery-pilot.sh$#\1. "$TMP/recovery-pilot.sh"; . "$TMP/mocks"#' \
        -e "s#(^|[[:space:]\"'(=])/(tmp|sys|proc|overlay|rom|etc|usr|lib)/#\\1./\\2/#g" \
        -e 's#"/overlay\$#"./overlay$#g; s#(_gate) /rom #\1 ./rom #g' "$ROOT/root/$name" > "$copy"
    if grep -Eq '/sbin/(reboot|sysupgrade)|(^|[^.a-z0-9])/(tmp|sys|proc|overlay|rom|etc|usr|lib)/|"/overlay\$|_gate /rom ' "$copy"; then
        fail "unmocked reset command or device path: $name"
    fi
done
cat > "$TMP/boot" <<'EOF'
. "$TMP/mocks"
. "$TMP/35_smartsafehub_recovery"
sshrec_pilot_preinit
echo "${FAILSAFE:-normal}"
EOF
sed -e "s#/usr/libexec/smartsafehub-recovery#sh $TMP/smartsafehub-recovery#" -e 's# /tmp/sysinfo# ./tmp/sysinfo#' \
    "$ROOT/root/www/cgi-bin/smartsafehub-recovery-key" > "$TMP/cgi"

put() { mkdir -p "$(dirname "$1")"; printf '%s\n' "$2" > "$1"; }
# device <volume> <reserved> <available>: enter a fresh, valid AX3000Q fixture.
COUNT=0
device() {
    COUNT=$((COUNT + 1))
    mkdir -p "$TMP/device-$COUNT/overlay" "$TMP/device-$COUNT/tmp/smartsafehub"
    cd "$TMP/device-$COUNT"
    chmod 755 tmp/smartsafehub
    # "./rom" + "./usr/..." is one path below; let it reach the ROM fixture.
    ln -s rom rom.
    VOLUME="sys/class/ubi/ubi0_$1"
    board "$BOARD"
    for name in "$LIB" "$CONTROL" "$HOOK" usr/sbin/dropbear usr/bin/dropbearkey; do
        put "$name" "current ${name##*/}"
        put "rom/$name" "current ${name##*/}"
        chmod 755 "$name" "rom/$name"
    done
    put "rom/$MARKER" ax3000q-recovery-v1
    put "$MARKER" ax3000q-recovery-v1
    put "$VOLUME/corrupted" 0
    put "$VOLUME/name" rootfs_data
    put "$VOLUME/upd_marker" 0
    put "$VOLUME/reserved_ebs" "$2"
    put sys/class/ubi/ubi0/avail_eraseblocks "$3"
    mounts "/dev/ubi0_$1 /overlay ubifs rw,noatime 0 0"
    # shellcheck disable=SC2016 # A literal password hash.
    put etc/shadow 'root:$5$mock:1::::::'
}
board() {
    put tmp/sysinfo/board_name "$1"
    mkdir -p proc/device-tree
    printf '%s\000mediatek,mt7981\000' "$1" > proc/device-tree/compatible
}
mounts() { put proc/mounts "/dev/root /rom squashfs ro 0 0
$1"; }
expanded() { device "${1:-2}" 767 0; }
compact() { device "${1:-0}" 265 502; }
CLIENT=192.168.1.100
control() {
    printf %s "$DATA" | SSH_CONNECTION="$CLIENT 3000 192.168.1.1 22" sh "$TMP/smartsafehub-recovery" "$@" 2>error
}
arm() { control arm-failsafe "$BUILD" "$TOKEN"; }
expand() { control expand "$BUILD" "$DIGEST" "$SIZE"; }
refused() {
    code="$1"
    shift
    if out="$("$@")"; then fail "accepted instead of $code: $*"; fi
    [ -z "$out" ] || fail "output on refusal: $*"
    grep -Fqx "RECOVERY_ERROR $code" error || fail "expected $code: $* ($(cat error))"
    [ ! -e reset ] || fail "reset after refusal: $*"
}
# A successful command answers first, then schedules exactly one reset.
scheduled() {
    tries=0
    until [ -e reset ]; do
        tries=$((tries + 1))
        [ "$tries" -le 50 ] || fail "no reset scheduled: $1"
        sleep 0.1
    done
    rm reset
}
boot() { sh "$TMP/boot" 2>/dev/null; }
REQUEST=overlay/.smartsafehub-failsafe.request

# arm-failsafe: expanded storage only, exact build and token, one time per boot.
expanded
refused BUILD control arm-failsafe other "$TOKEN"
refused BUILD control arm-failsafe '' "$TOKEN"
refused ARGUMENTS control arm-failsafe "$BUILD" 1
refused ARGUMENTS control arm-failsafe "$BUILD" "$TOKEN" extra
refused ARGUMENTS control support
CLIENT=192.168.1.99
refused LOCAL_SSH_REQUIRED arm
CLIENT=192.168.1.100
[ ! -e "$REQUEST" ] || fail 'refused command wrote a token'
[ "$(arm)" = "RECOVERY_FAILSAFE_ARMED session=$TOKEN" ] || fail "arm: $(cat error)"
[ "$(cat "$REQUEST")" = "$TOKEN" ] || fail 'token not stored'
scheduled arm
refused BUSY arm
expanded
put "$REQUEST" old
refused PENDING arm
[ "$(cat "$REQUEST")" = old ] || fail 'pending token replaced'
compact
refused UBI_LAYOUT arm

# preinit: the token is consumed before Failsafe and never reused.
expanded
[ "$(boot)" = true ] || fail 'token did not enter Failsafe'
[ -e tmp/failsafe ] && [ "$(cat tmp/smartsafehub/failsafe-session)" = "$TOKEN" ] || fail 'Failsafe state missing'
[ ! -e tmp/smartsafehub/recovery-overlay/.smartsafehub-failsafe.request ] || fail 'token kept'
# First-boot expansion keeps the Factory volume ID.
for volume in 0 3; do
    expanded "$volume"
    [ "$(arm)" = "RECOVERY_FAILSAFE_ARMED session=$TOKEN" ] || fail "arm on volume $volume: $(cat error)"
    scheduled arm
    expanded "$volume"
    [ "$(boot)" = true ] && [ -e tmp/failsafe ] || fail "no Failsafe on volume $volume"
    [ "$(cat mounts)" = "mount /dev/ubi0_$volume" ] || fail "wrong volume mounted: $(cat mounts)"
done
for setting in VOLUME_TOKEN= VOLUME_TOKEN=short pi_preinit_no_failsafe=y FAIL_MOUNT=1 FAIL_REMOUNT=1 FAIL_UMOUNT=1; do
    expanded
    [ "$(export "${setting?}"; boot)" = normal ] || fail "Failsafe with $setting"
    [ ! -e tmp/failsafe ] && [ ! -e tmp/smartsafehub/failsafe-session ] || fail "Failsafe file with $setting"
done
compact 2
[ "$(boot)" = normal ] && [ ! -e mounts ] || fail 'Failsafe on compact storage'

# expand: compact storage at any Factory volume ID, exact image, one time per boot.
for volume in 0 2 3; do
    compact "$volume"
    [ "$(expand)" = "RECOVERY_EXPAND_SCHEDULED sha256=$DIGEST" ] || fail "expand on volume $volume: $(cat error)"
    [ "$(cat tmp/smartsafehub/recovery-control.lock/image)" = "$DATA" ] || fail 'image changed'
    scheduled expand
    refused BUSY expand
done
image_refused() {
    refused "$@"
    [ ! -e tmp/smartsafehub/recovery-control.lock/image ] || fail 'rejected image kept in RAM'
}
expanded
refused UBI_LAYOUT expand
compact
image_refused IMAGE_SIZE control expand "$BUILD" "$DIGEST" 999
compact
image_refused IMAGE_HASH control expand "$BUILD" "$(printf '%064d' 0)" "$SIZE"
compact
export FAIL_CHECK=1
image_refused IMAGE_REJECTED expand
unset FAIL_CHECK
compact
refused BUILD control expand other "$DIGEST" "$SIZE"
for size in 0 -1 1x 33554433 99999999999999999999; do
    refused ARGUMENTS control expand "$BUILD" "$DIGEST" "$size"
done
geometry() {
    compact 2
    if [ "$1" = mounts ]; then mounts "$2"; else put "$1" "$2"; fi
    refused UBI_LAYOUT expand
    [ ! -e tmp/smartsafehub/recovery-control.lock ] || fail "image accepted before checking $1"
}
compact 2
geometry "$VOLUME/name" kernel
geometry "$VOLUME/reserved_ebs" 767
geometry "$VOLUME/upd_marker" 1
geometry "$VOLUME/corrupted" 1
geometry sys/class/ubi/ubi0/avail_eraseblocks 501
geometry mounts '/dev/ubi0_2 /overlay ubifs ro 0 0'
geometry mounts '/dev/ubi0_3 /overlay ubifs rw 0 0'
geometry mounts '/dev/ubi0_2 /overlay ubifs rw 0 0
/dev/ubi0_0 /overlay ubifs rw 0 0'

# Public key: the shared endpoint reports the actual model.
key_request() {
    REQUEST_METHOD=GET QUERY_STRING=schema=1 HTTP_HOST=192.168.1.1 REMOTE_ADDR="$CLIENT" \
        SERVER_ADDR=192.168.1.1 sh "$TMP/cgi" > cgi
}
denied() {
    key_request
    grep -q '^Status: 403 Forbidden' cgi || fail "no refusal: $1"
    if grep -q publicKey cgi; then fail "key leaked: $1"; fi
}
for state in expanded compact; do
    "$state"
    key_request
    grep -Fq "{\"schema\":1,\"model\":\"iptime-${BOARD#iptime,}\",\"publicKey\":\"$KEY\"}" cgi || fail "public key: $state"
done
put etc/shadow 'root::1::::::'
denied 'no administrator password'
expanded
put tmp/failsafe ''
denied Failsafe
expanded
export FAIL_LAN1=1
denied 'not on LAN1'
refused LAN1_REQUIRED arm
unset FAIL_LAN1

# Every model installs these files. Another board, a missing or changed marker,
# or a ROM that differs from the package must not react.
other_board() { board iptime,a3004t; }
# The board name and the device tree must name the same model.
mixed_board() {
    put tmp/sysinfo/board_name iptime,ax3000q
    [ "$BOARD" != iptime,ax3000q ] || put tmp/sysinfo/board_name iptime,ax3000se
}
sm_board() { board iptime,ax3000sm; }
no_marker() { rm "$MARKER" "rom/$MARKER"; }
bad_marker() { put "$MARKER" other; put "rom/$MARKER" other; }
old_rom() { put "rom/$CONTROL" older; }
for condition in other_board mixed_board sm_board no_marker bad_marker old_rom; do
    expanded
    "$condition"
    refused ROM_UNSUPPORTED arm
    [ ! -e "$REQUEST" ] || fail "token written: $condition"
    denied "$condition"
    if [ "$condition" != old_rom ]; then
        [ "$(boot)" = normal ] && [ ! -e tmp/failsafe ] || fail "Failsafe: $condition"
        # Preinit must not even mount the volume.
        [ ! -e mounts ] || fail "volume touched: $condition"
    fi
    compact
    "$condition"
    refused ROM_UNSUPPORTED expand
done

# After an APK update the older ROM keeps its scripts. Accept only one complete
# released set, and never the set released before AX3000Q support.
rom_set() {
    put "rom/$LIB" "release $1"; put "rom/$CONTROL" "release $2"; put "rom/$HOOK" "release $3"
    chmod 755 "rom/$CONTROL" "rom/$HOOK"
}
R2_LIB=d45276beb04f2c0aac0dfd1eb8f9d4b4fb1daaaf9ba8acbf097f22bce3c2847d
R2_CONTROL=afc5070b4373edd7a450d0fce89aa9c6b58cf5d5b401ff7d6b4be956af5b34e6
R2_HOOK=3f9db948195bcba5cfd320c9ea45f836958d677162c059190a0ffc268db05eb0
R1_LIB=eb2f77e4ba0f77fef66b6ab52840ed491295867fd1a358135b16552d4be3e0ab
R1_CONTROL=989af1a1596da62291454b24d93c85ab724ea09f612941a324a4ce4e86f8b9fe
R1_HOOK=0c23ed847193a6c6912f5c300f132cc7956e8c064091e5477b5f1dbf52158a52
R3_LIB=b2e4a0349e42336f945174e76c9d0225d2f3c45199ec604d36c72a768dbaa192
R3_HOOK=cc3a8db6a28ed198806a9ec361096dbbbb9c856564a35e590eb4af0b51f770d1
released() {
    expanded
    rom_set "$1" "$2" "$3"
    # No AX3000SE ROM with the marker was released with these files.
    if [ "$BOARD" = iptime,ax3000se ]; then refused ROM_UNSUPPORTED arm; return; fi
    [ "$(arm)" = "RECOVERY_FAILSAFE_ARMED session=$TOKEN" ] || fail "released ROM: $(cat error)"
    scheduled arm
}
released "$R2_LIB" "$R2_CONTROL" "$R2_HOOK"
released "$R3_LIB" "$R2_CONTROL" "$R3_HOOK"
for mixed in "$R2_LIB $R1_HOOK" "$R2_LIB $R3_HOOK" "$R3_LIB $R2_HOOK"; do
    expanded
    rom_set "${mixed% *}" "$R2_CONTROL" "${mixed#* }"
    refused ROM_UNSUPPORTED arm
done
expanded
rom_set "$R1_LIB" "$R1_CONTROL" "$R1_HOOK"
refused ROM_UNSUPPORTED arm
gate() { (. "$TMP/recovery-pilot.sh"; . "$TMP/mocks"; sshrec_gate ./rom); }
sm_rom() {
    expanded
    sm_board
    put usr/share/smartsafehub/recovery-pilot-v1 pilot-v1
    put rom/usr/share/smartsafehub/recovery-pilot-v1 pilot-v1
    rom_set "$@"
}
sm_rom "$R1_LIB" "$R1_CONTROL" "$R1_HOOK"
gate || fail 'AX3000SM ROM before AX3000Q support refused'
sm_rom "$R2_LIB" "$R2_CONTROL" "$R2_HOOK"
gate || fail 'AX3000SM ROM 1.1.0-r1 refused'
sm_rom "$R3_LIB" "$R2_CONTROL" "$R3_HOOK"
gate || fail 'AX3000SM ROM 1.1.1-r2 refused'
sm_rom "$R1_LIB" "$R2_CONTROL" "$R2_HOOK"
if gate; then fail 'mixed AX3000SM ROM accepted'; fi

printf 'PASS: %s commands in the shared recovery files are marker-gated, one-time and board-specific\n' "$BOARD"
[ "$BOARD" != iptime,ax3000q ] || sh "$ROOT/tests/${0##*/}" iptime,ax3000se
