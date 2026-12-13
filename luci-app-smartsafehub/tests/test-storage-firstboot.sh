#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Fixtures only: never execute any real NAND, mount or reboot command.
set -eu
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
reject() { if "$@" >/dev/null 2>&1; then fail "unexpected success: $*"; fi; }
boot_hook_add() { [ "$1:$2" = preinit_main:sshstorage_preinit ]; }
. "$ROOT/root/lib/preinit/79_smartsafehub_storage"
. "$ROOT/root/usr/lib/smartsafehub/recovery-prepare.sh"

sshstorage_channel_supported beta || fail beta_channel
sshstorage_channel_supported stable || fail stable_channel
reject sshstorage_channel_supported ""
reject sshstorage_channel_supported production

mkdir -p "$TMP/oem/etc/econf" "$TMP/oem/otf"
printf 'opaque OEM data\n' > "$TMP/oem/etc/econf/test"
sshstorage_oem_layout "$TMP/oem" || fail oem_layout
for name in upper work sysupgrade.tgz .fs_state .smartsafehub-recovery.request other; do
    mkdir "$TMP/oem/$name"
    reject sshstorage_oem_layout "$TMP/oem"
    rmdir "$TMP/oem/$name"
done
mkdir "$TMP/oem/etc/config"
reject sshstorage_oem_layout "$TMP/oem"
rmdir "$TMP/oem/etc/config"
ln -s / "$TMP/oem/.hidden"
reject sshstorage_oem_layout "$TMP/oem"
rm "$TMP/oem/.hidden"
mv "$TMP/oem/etc/econf" "$TMP/econf"
ln -s "$TMP/econf" "$TMP/oem/etc/econf"
reject sshstorage_oem_layout "$TMP/oem"
rm "$TMP/oem/etc/econf"
mv "$TMP/econf" "$TMP/oem/etc/econf"
mkdir -p "$TMP/empty/etc/econf" "$TMP/empty/otf"
reject sshstorage_oem_layout "$TMP/empty"
reject sshstorage_oem_layout "$TMP"

# The full mutation path below runs only shell-function mocks.
# Bash and ash use dynamically scoped locals; do not shadow the fixture with
# sshstorage_expand's local 'preserved' (unset on the first snapshot).
fixture_preserved_volumes='0:kernel:dynamic:36 1:rootfs:dynamic:52 3:kernel2:dynamic:31 4:rootfs2:dynamic:32'
sshstorage_layout "439 265 $fixture_preserved_volumes" || fail layout
reject sshstorage_layout '439 265 0:kernel:dynamic:36 1:rootfs:dynamic:52'
reject sshstorage_layout '439 265 0:kernel:dynamic:36 1:rootfs:dynamic:52 3:other:dynamic:31 4:rootfs2:dynamic:32'
phase="$TMP/phase"; calls="$TMP/calls"
sshrec_runtime="$TMP/runtime"
sshrec_runtime_ready() { mkdir -p "$sshrec_runtime"; }
sshrec_mount_safe() { [ "${unsafe:-0}" = 0 ] && [ ! -e "$TMP/mounted" ]; }
sshrec_pilot_stop() { exit 77; }
sshstorage_mount_is() { [ "${mount_identity_ok:-1}" = 1 ] && [ -e "$TMP/mounted" ]; }
recovery_snapshot() {
    case "$(cat "$phase")" in
        before) printf '%s %s %s\n' "${free:-439}" "${old:-265}" "$fixture_preserved_volumes" ;;
        removed) printf '704 0 %s\n' "$fixture_preserved_volumes" ;;
        created) printf '0 704 %s\n' "$fixture_preserved_volumes" ;;
        wrong) printf '0 703 %s\n' "$fixture_preserved_volumes" ;;
        *) return 1 ;;
    esac
}
recovery_find_create_tool() { [ "${tools:-1}" = 1 ] && recovery_create_tool=mock_create; }
sshstorage_find_remove_tool() { [ "${tools:-1}" = 1 ]; }
recovery_remove_overlay() {
    [ ! -e "$TMP/mounted" ] || fail remove_mounted
    printf 'REMOVE\n' >> "$calls"
    [ "${remove_ok:-1}" = 1 ] || return 1
    printf 'removed\n' > "$phase"
}
mock_create() {
    [ "$*" = '/dev/ubi0 -n 2 -N rootfs_data -s 89391104 -t dynamic' ] || fail create_args
    printf 'CREATE\n' >> "$calls"
    [ "${create_ok:-1}" = 1 ] || return 1
    printf '%s\n' "${create_phase:-created}" > "$phase"
}
sync() { :; }
mount() {
    case "$3:$4" in -o:ro,noatime)
        [ "${probe_ok:-1}" = 1 ] || return 1
        cp -R "$TMP/oem/." "$6/"
        [ "${existing:-0}" = 0 ] || mkdir "$6/upper"
        printf 'RO\n' >> "$calls" ;;
    -o:rw,noatime)
        [ "$(cat "$phase")" = created ] || fail rw_before_create
        printf 'RW\n' >> "$calls"
        [ "${init_ok:-1}" = 1 ] || return 1 ;;
    *) fail mount_args ;;
    esac
    : > "$TMP/mounted"
}
umount() {
    [ "${unmount_ok:-1}" = 1 ] || return 1
    rm -f "$TMP/mounted"
    printf 'UNMOUNT\n' >> "$calls"
}
reset() {
    rm -rf "$sshrec_runtime" "$TMP/mounted"
    : > "$calls"
    printf 'before\n' > "$phase"
}
expect_skip() {
    sshstorage_expand > "$TMP/log"
    grep -q "$1" "$TMP/log" || fail "$1"
    ! grep -Eq 'REMOVE|CREATE|RW' "$calls" || fail destructive_skip
}
reset; sshstorage_expand > "$TMP/log"
grep -qx 'SmartSafeHub firstboot storage: READY overlay_lebs=704' "$TMP/log" || fail success
[ "$(cat "$calls")" = "$(printf 'RO\nUNMOUNT\nREMOVE\nCREATE\nRW\nUNMOUNT')" ] || fail order
reset; (existing=1; expect_skip SKIP_NOT_OEM)
reset; (old=704; free=0; expect_skip SKIP_CAPACITY)
reset; (old=300; expect_skip SKIP_SIZE)
reset; (tools=0; expect_skip SKIP_TOOLS)
reset; (probe_ok=0; expect_skip SKIP_READONLY_PROBE)
reset; (mount_identity_ok=0; expect_skip SKIP_NOT_OEM)
reset; (unsafe=1; expect_skip SKIP_LAYOUT)
reset; (unmount_ok=0; if sshstorage_expand > "$TMP/log"; then fail unmount_continued; else [ "$?" = 77 ]; fi)
! grep -Eq 'REMOVE|CREATE|RW' "$calls" || fail unsafe_write
reset; (remove_ok=0; sshstorage_expand > "$TMP/log")
grep -q REMOVE_FAILED "$TMP/log" && ! grep -Eq 'CREATE|RW' "$calls" || fail removal_failure
reset; (create_ok=0; sshstorage_expand > "$TMP/log")
grep -q CREATE_FAILED "$TMP/log" && ! grep -q RW "$calls" || fail creation_failure
reset; (create_phase=wrong; sshstorage_expand > "$TMP/log")
grep -q POSTCHECK_FAILED "$TMP/log" && ! grep -q RW "$calls" || fail wrong_geometry
reset; (init_ok=0; sshstorage_expand > "$TMP/log")
grep -q INIT_FAILED "$TMP/log" && ! grep -q READY "$TMP/log" || fail init_failure
reset; (old=0; free=704; recovery_snapshot() { case "$(cat "$phase")" in before) printf '704 0 %s\n' "$fixture_preserved_volumes";; created) printf '0 704 %s\n' "$fixture_preserved_volumes";; esac; }; sshstorage_expand > "$TMP/log")
grep -q READY "$TMP/log" && ! grep -Eq 'REMOVE|RO' "$calls" || fail absent_volume
# Unapproved package must never ship the enabling marker.
[ ! -e "$ROOT/root/usr/share/smartsafehub/storage-firstboot-v1" ] || fail shipped_marker
printf 'PASS: firstboot OEM layout, non-destructive skips and volume preparation\n'
