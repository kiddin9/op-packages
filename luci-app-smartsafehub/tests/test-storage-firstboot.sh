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
[ "$sshstorage_kmsg" = /dev/kmsg ] || fail kernel_log
sshstorage_kmsg="$TMP/kmsg" # Never write to the kernel log of the test host.
. "$ROOT/root/usr/lib/smartsafehub/recovery-prepare.sh"

sshstorage_channel_supported beta || fail beta_channel
sshstorage_channel_supported stable || fail stable_channel
reject sshstorage_channel_supported ""
reject sshstorage_channel_supported production

mkdir -p "$TMP/oem/etc/econf" "$TMP/oem/otf"
printf 'opaque OEM data\n' > "$TMP/oem/etc/econf/test"
# AX3000SM on 2026-12-26: OEM restored, installed again without saving a setting.
mkdir -p "$TMP/unsaved/otf"
mkdir -p "$TMP/other/.hidden" "$TMP/other/etc/config" "$TMP/other/upper"; : > "$TMP/other/file"

# The same rule as mount_root, whatever files the OEM firmware left.
mkdir -p "$TMP/unused/any" "$TMP/unused/upper"; : > "$TMP/unused/any/file"
sshstorage_unused "$TMP/unused" || fail q_no_state
for name in oem unsaved other; do sshstorage_unused "$TMP/$name" || fail "unused $name"; done
ln -s 1 "$TMP/unused/.fs_state"
sshstorage_unused "$TMP/unused" || fail q_pending
for link in 2 0 3 11; do
    rm "$TMP/unused/.fs_state"; ln -s "$link" "$TMP/unused/.fs_state"
    reject sshstorage_unused "$TMP/unused"
done
rm "$TMP/unused/.fs_state"; echo 1 > "$TMP/unused/.fs_state"
reject sshstorage_unused "$TMP/unused"
rm "$TMP/unused/.fs_state"
: > "$TMP/unused/sysupgrade.tgz"
reject sshstorage_unused "$TMP/unused"
rm "$TMP/unused/sysupgrade.tgz"; ln -s missing "$TMP/unused/sysupgrade.tgz"
reject sshstorage_unused "$TMP/unused"
rm "$TMP/unused/sysupgrade.tgz"
reject sshstorage_unused "$TMP/missing"
(ls() { return 1; }; reject sshstorage_unused "$TMP/unused")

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
        cp -R "$TMP/${content:-oem}/." "$6/"
        [ -z "${state:-}" ] || ln -s "$state" "$6/.fs_state"
        [ "${backup:-0}" = 0 ] || : > "$6/sysupgrade.tgz"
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
    sshstorage_expand > "$TMP/log" 2>/dev/null
    grep -q "$1" "$TMP/log" || fail "$1"
    ! grep -Eq 'REMOVE|CREATE|RW' "$calls" || fail destructive_skip
}
reset; sshstorage_expand > "$TMP/log"
grep -qx 'SmartSafeHub firstboot storage: READY overlay_lebs=704' "$TMP/log" || fail success
[ "$(cat "$calls")" = "$(printf 'RO\nUNMOUNT\nREMOVE\nCREATE\nRW\nUNMOUNT')" ] || fail order
reset; (state=2; expect_skip SKIP_IN_USE)
reset; (old=704; free=0; expect_skip SKIP_CAPACITY)
reset; (old=300; expect_skip SKIP_SIZE)
reset; (tools=0; expect_skip SKIP_TOOLS)
reset; (probe_ok=0; expect_skip SKIP_READONLY_PROBE)
reset; (mount_identity_ok=0; expect_skip SKIP_MOUNT_CHECK)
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

# Both models: the real snapshot readers against a sysfs fixture, one file per value.
SYS="$TMP/q/sys"; UBI="$SYS/class/ubi/ubi0"
sed -e "s# /sys\\([ );]\\)# $SYS\\1#g" -e 's/ ! -c / ! -f /' "$ROOT/root/lib/preinit/79_smartsafehub_storage" > "$TMP/hook"
! grep -Eq '(^|[ "])/sys' "$TMP/hook" || fail real_sysfs
. "$TMP/hook"
sshstorage_kmsg="$TMP/kmsg"; : > "$TMP/kmsg" # A regular file stands in for the device.
. "$ROOT/root/usr/lib/smartsafehub/recovery-prepare.sh" # Drop the snapshot mock.
recovery_find_create_tool() { recovery_create_tool=mock_create; }
# The real check: 265 LEBs that read as 0xff, nothing shorter or different.
head -c 33648640 /dev/zero | LC_ALL=C tr '\000' '\377' > "$TMP/volume"
sshstorage_empty "$TMP/volume" || fail q_empty_volume
printf '\000' | dd of="$TMP/volume" bs=1 seek=20000000 conv=notrunc 2>/dev/null
reject sshstorage_empty "$TMP/volume"
head -c 33521664 /dev/zero | LC_ALL=C tr '\000' '\377' > "$TMP/volume"
reject sshstorage_empty "$TMP/volume"
rm "$TMP/volume"
reject sshstorage_empty "$TMP/volume"
sshstorage_empty() { [ "${empty:-0}" = 1 ] && [ "$1" = "/dev/ubi0_$data_id" ]; }
sshstorage_find_remove_tool() { :; }
sshstorage_mount_is() { [ "${mount_identity_ok:-1}" = 1 ] && [ "$sshstorage_id" = "$data_id" ] && [ -e "$TMP/mounted" ]; }
put() { mkdir -p "${1%/*}"; printf '%s\n' "$2" > "$1"; }
volume() {
    for pair in "name $2" "reserved_ebs $3" 'type dynamic' 'corrupted 0' 'upd_marker 0' 'usable_eb_size 126976'; do
        put "${UBI}_$1/${pair%% *}" "${pair#* }"
    done
}
# q_device <data ID or none> <data LEBs> <free LEBs>
q_device() {
    rm -rf "$sshrec_runtime" "$TMP/mounted" "$SYS"; : > "$calls"
    data_id="$1"; kernel=1; [ "$1" != 2 ] || kernel=0
    put "$SYS/class/mtd/mtd4/name" ubi
    put "$SYS/class/mtd/mtd4/size" 115343360
    put "$SYS/class/mtd/mtd4/erasesize" 131072
    for pair in 'mtd_num 4' 'eraseblock_size 126976' 'ro_mode 0' "avail_eraseblocks $3" 'volumes_count 3'; do
        put "$UBI/${pair%% *}" "${pair#* }"
    done
    volume "$kernel" kernel 36
    volume "$((kernel + 1))" rootfs 52
    if [ "$1" = none ]; then put "$UBI/volumes_count" 2; else volume "$1" rootfs_data "$2"; fi
    total=767; bytes=97390592
}
# sm_device <data LEBs, 0 if absent> <free LEBs>
sm_device() {
    q_device 2 "${1#0}" "$2"
    volume 3 kernel2 31; volume 4 rootfs2 32; put "$UBI/volumes_count" 5
    if [ "$1" = 0 ]; then rm -r "${UBI}_2"; put "$UBI/volumes_count" 4; fi
    total=704; bytes=89391104
}
new_device() { if [ "$1" = sm ]; then sshstorage_q=0; sm_device 265 439; else sshstorage_q=1; q_device "$1" 265 502; fi; }
recovery_remove_overlay() {
    [ ! -e "$TMP/mounted" ] || fail q_remove_mounted
    echo REMOVE >> "$calls"
    rm -r "${UBI}_$data_id"
    put "$UBI/volumes_count" "$(($(cat "$UBI/volumes_count") - 1))"; put "$UBI/avail_eraseblocks" "$total"
}
mock_create() {
    [ "$*" = "/dev/ubi0 -n $data_id -N rootfs_data -s $bytes -t dynamic" ] || fail "create_args: $*"
    echo CREATE >> "$calls"; echo created > "$phase"
    volume "$data_id" rootfs_data "$total"
    put "$UBI/volumes_count" "$(($(cat "$UBI/volumes_count") + 1))"; put "$UBI/avail_eraseblocks" 0
}
sshstorage_q=1
for id in 0 2 3; do
    q_device "$id" 265 502
    before_kernel="$(ls "$SYS/class/ubi")"
    sshstorage_expand > "$TMP/log"
    grep -qx 'SmartSafeHub firstboot storage: READY overlay_lebs=767' "$TMP/log" || fail "q_success $id: $(cat "$TMP/log")"
    [ "$(cat "$calls")" = "$(printf 'RO\nUNMOUNT\nREMOVE\nCREATE\nRW\nUNMOUNT')" ] || fail "q_order $id"
    [ "$(ls "$SYS/class/ubi")" = "$before_kernel" ] || fail "q_volume_ids $id"
    : > "$calls"; expect_skip SKIP_CAPACITY
done
# A power loss after removal leaves two volumes. Create only, at ID 3.
q_device none 0 767; data_id=3
sshstorage_expand > "$TMP/log"
grep -q 'READY overlay_lebs=767' "$TMP/log" && ! grep -Eq 'REMOVE|RO' "$calls" || fail q_absent_volume
# AX3000SM: the same after a power loss, always at ID 2.
sshstorage_q=0; sm_device 0 704
sshstorage_expand > "$TMP/log"
grep -q 'READY overlay_lebs=704' "$TMP/log" && ! grep -Eq 'REMOVE|RO' "$calls" || fail sm_absent_volume
: > "$calls"; expect_skip SKIP_CAPACITY

# Every volume state must give the same result on both models. A state that one
# model handles and the other does not is a defect, not a model difference.
for id in sm 0 2 3; do
    # Volumes that mount_root would clear: any OEM files, or an unfinished start.
    for content in oem unsaved other; do
        for state in '' 1; do
            new_device "$id"; before_ids="$(ls "$SYS/class/ubi")"
            sshstorage_expand > "$TMP/log"
            grep -qx "SmartSafeHub firstboot storage: READY overlay_lebs=$total" "$TMP/log" || fail "unused $id $content '$state': $(cat "$TMP/log")"
            [ "$(cat "$calls")" = "$(printf 'RO\nUNMOUNT\nREMOVE\nCREATE\nRW\nUNMOUNT')" ] || fail "unused_order $id"
            [ "$(ls "$SYS/class/ubi")" = "$before_ids" ] || fail "volume_ids $id"
            state=''; : > "$calls"; expect_skip SKIP_CAPACITY # The next boot changes nothing.
        done
        # Volumes that hold user data, whatever else is in them.
        for state in 2 0 3 11; do new_device "$id"; expect_skip SKIP_IN_USE; done
        state=''
        new_device "$id"; (backup=1; expect_skip SKIP_IN_USE)
        new_device "$id"; (backup=1; state=1; expect_skip SKIP_IN_USE)
    done
    content=oem
    new_device "$id"; (mount_identity_ok=0; expect_skip SKIP_MOUNT_CHECK)
    new_device "$id"; (unmount_ok=0; if sshstorage_expand > "$TMP/log"; then fail unmount_continued; else [ "$?" = 77 ]; fi)
    ! grep -Eq 'REMOVE|CREATE|RW' "$calls" || fail unsafe_write
    new_device "$id"; (probe_ok=0; expect_skip SKIP_READONLY_PROBE)
    [ "$(cat "$TMP/kmsg")" = 'SmartSafeHub firstboot storage: SKIP_READONLY_PROBE' ] || fail kernel_log
    # Existing data wins even if the volume check were wrong.
    new_device "$id"; (empty=1; state=2; expect_skip SKIP_IN_USE)
    new_device "$id"; (empty=1; probe_ok=0; unsafe=1; expect_skip SKIP_LAYOUT)
    # OEM restoration or the bootloader may leave a new, empty volume.
    new_device "$id"; (empty=1; probe_ok=0; sshstorage_expand > "$TMP/log")
    grep -q "EMPTY id=$data_id" "$TMP/log" && grep -q "READY overlay_lebs=$total" "$TMP/log" || fail "empty $id: $(cat "$TMP/log")"
    [ "$(cat "$calls")" = "$(printf 'REMOVE\nCREATE\nRW\nUNMOUNT')" ] || fail "empty_order $id"
    new_device "$id"; (unsafe=1; expect_skip SKIP_LAYOUT)
    new_device "$id"; put "${UBI}_$data_id/reserved_ebs" 264
    put "$UBI/avail_eraseblocks" "$(($(cat "$UBI/avail_eraseblocks") + 1))"; expect_skip SKIP_SIZE
    for change in "${UBI}_$data_id/corrupted 1" "${UBI}_$data_id/upd_marker 1" "${UBI}_$data_id/type static" \
        "${UBI}_1/name other" "$UBI/ro_mode 1" "$UBI/volumes_count 9" "$SYS/class/mtd/mtd4/size 1"; do
        new_device "$id"; put "${change% *}" "${change##* }"; expect_skip SKIP_LAYOUT
    done
done
# Only AX3000Q has a fixed expanded size. Neither model accepts the other layout.
sshstorage_q=1; q_device 2 265 501; expect_skip SKIP_CAPACITY
sshstorage_q=1; sm_device 265 439; expect_skip SKIP_LAYOUT
sshstorage_q=0; q_device 2 265 502; expect_skip SKIP_LAYOUT
sshstorage_q=1
# Volume IDs of two different layouts must not be mixed.
q_device 3 265 502; mv "${UBI}_3" "${UBI}_4"; expect_skip SKIP_LAYOUT
q_device 2 265 502; mv "${UBI}_2" "${UBI}_3"; expect_skip SKIP_LAYOUT
q_device 3 265 502; volume 4 kernel2 31; put "$UBI/volumes_count" 4; expect_skip SKIP_LAYOUT
sshstorage_q=0

# The ROM gate alone selects the model. A mismatched firmware record is refused.
sed -e 's#/usr/share/smartsafehub/storage-firstboot-v1#$TMP/marker#' -e '/^ *\. \/usr\/lib\//d' \
    "$ROOT/root/lib/preinit/79_smartsafehub_storage" > "$TMP/hook"
. "$TMP/hook"
sshstorage_kmsg="$TMP/kmsg"
sshrec_mount_safe() { [ "${unsafe:-0}" = 0 ]; }
sshstorage_expand() { echo "expand q=$sshstorage_q"; }
sshrec_q_gate() { [ "$rom" = q ]; }
sshrec_q_model() { echo "$model"; }
sshrec_restore_gate() { [ "$rom" = sm ]; }
jsonfilter() { case "$4" in @.channel) echo stable ;; @.device_code) echo "$code" ;; esac; }
rom=q; code=iptime-ax3000q; model=iptime,ax3000q
[ -z "$(sshstorage_preinit)" ] || fail no_marker
echo storage-firstboot-v1 > "$TMP/marker"
[ "$(sshstorage_preinit)" = 'expand q=1' ] || fail q_preinit
model=iptime,ax3000se
[ "$(sshstorage_preinit)" = 'SmartSafeHub firstboot storage: SKIP_RECORD' ] || fail se_wrong_record
code=iptime-ax3000se
[ "$(sshstorage_preinit)" = 'expand q=1' ] || fail se_preinit
code=iptime-ax3000q; model=iptime,ax3000q
[ -z "$(FAILSAFE=true; sshstorage_preinit)" ] || fail q_failsafe
skipped() { [ "$(sshstorage_preinit)" = "SmartSafeHub firstboot storage: $1" ]; }
(unsafe=1; skipped SKIP_MOUNTED) || fail q_mounted
code=iptime-ax3000sm
skipped SKIP_RECORD || fail q_wrong_record
rom=sm
[ "$(sshstorage_preinit)" = 'expand q=0' ] || fail sm_preinit
rom=other
skipped SKIP_ROM || fail other_preinit
# Unapproved package must never ship the enabling marker.
[ ! -e "$ROOT/root/usr/share/smartsafehub/storage-firstboot-v1" ] || fail shipped_marker
printf 'PASS: firstboot volume states, non-destructive skips and volume preparation\n'
