#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# AX3000SM pilot only. This script does not change the bootloader or flash
# layout. All paths passed by the production wrapper are fixed system paths.

recovery_error() { printf 'ERROR: %s\n' "$*" >&2; return 1; }
recovery_uint() {
    case "$1" in ''|*[!0-9]*|0[0-9]*) return 1 ;; esac
    [ "${#1}" -le 9 ]
}

# Print a snapshot: available blocks, overlay blocks, then each preserved volume.
# Refuse unknown layouts instead of guessing which volume may be removed.
recovery_snapshot() (
    set +f # fixed sysfs glob, even under the forced-command wrapper
    sys="$1"
    base="$sys/class/ubi/ubi0"
    mtd="$(cat "$base/mtd_num")" || exit 1
    recovery_uint "$mtd" || exit 1
    mtd="$sys/class/mtd/mtd$mtd"
    [ "$(cat "$mtd/name")" = ubi ] &&
        [ "$(cat "$mtd/size")" = 115343360 ] &&
        [ "$(cat "$mtd/erasesize")" = 131072 ] &&
        [ "$(cat "$base/eraseblock_size")" = 126976 ] &&
        [ "$(cat "$base/ro_mode")" = 0 ] || {
        recovery_error UBI_GEOMETRY; exit 1;
    }
    available="$(cat "$base/avail_eraseblocks")" || exit 1
    recovery_uint "$available" && [ "$available" -le 880 ] || exit 1
    overlay=0; count=0; kernel=0; rootfs=0; kernel2=0; rootfs2=0
    preserved=''
    for vol in "$sys"/class/ubi/ubi0_*; do
        [ -d "$vol" ] || continue
        id="${vol##*_}"
        name="$(cat "$vol/name")" || exit 1
        blocks="$(cat "$vol/reserved_ebs")" || exit 1
        kind="$(cat "$vol/type")" || exit 1
        recovery_uint "$blocks" && [ "$blocks" -gt 0 ] && [ "$blocks" -le 880 ] || exit 1
        [ "$(cat "$vol/corrupted")" = 0 ] && [ "$(cat "$vol/upd_marker")" = 0 ] &&
            [ "$(cat "$vol/usable_eb_size")" = 126976 ] || exit 1
        case "$kind" in dynamic|static) ;; *) exit 1 ;; esac
        case "$id:$name" in
            0:kernel) kernel=1 ;;
            1:rootfs) rootfs=1 ;;
            2:rootfs_data) [ "$kind" = dynamic ] || exit 1; overlay="$blocks" ;;
            3:kernel2) kernel2=1 ;;
            4:rootfs2) rootfs2=1 ;;
            *) recovery_error UNKNOWN_VOLUME; exit 1 ;;
        esac
        if [ "$name" != rootfs_data ]; then
            preserved="$preserved $id:$name:$kind:$blocks"
        fi
        count=$((count + 1))
    done
    [ "$kernel" = 1 ] && [ "$rootfs" = 1 ] && [ "$kernel2" = "$rootfs2" ] &&
        [ "$(cat "$base/volumes_count")" = "$count" ] &&
        [ "$((available + overlay))" -le 880 ] || {
        recovery_error UBI_LAYOUT; exit 1;
    }
    printf '%s %s%s\n' "$available" "$overlay" "$preserved"
)

# Fail closed: a real failsafe boot, read-only squashfs root, no overlay/UBIFS
# in our or PID 1's mount namespace. The UBI kernel also rejects busy volumes.
recovery_mount_safe() {
    for mount_file in "$1/self/mountinfo" "$1/1/mountinfo"; do
        [ -r "$mount_file" ] || return 1
        awk '
            { for (i=7; i<=NF && $i!="-"; i++) {};
              if (i+2>NF) { bad=1; next }
              fs=$(i+1); src=$(i+2);
              if ($5=="/overlay" || fs=="overlay" || fs=="ubifs" ||
                  src ~ /rootfs_data/ || src ~ /ubi(block)?0_2$/) bad=1;
              if ($5=="/" && fs=="squashfs" && $6 ~ /(^|,)ro(,|$)/ &&
                  $(i+3) ~ /(^|,)ro(,|$)/) root_ro=1;
            } END { exit !(root_ro && !bad) }' "$mount_file" || return 1
    done
}

recovery_remove_overlay() {
    # Both the standalone mtd-utils and the BusyBox applet support -N.
    "$recovery_tool" /dev/ubi0 -N rootfs_data >&2
}

# Inputs are a sysfs root and procfs root; tests substitute fixtures, never the CLI.
recovery_prepare() (
    sys="$1"; proc="$2"; minimum="$3"
    before="$(recovery_snapshot "$sys")" || exit 1
    [ -z "${recovery_expected_snapshot:-}" ] || [ "$before" = "$recovery_expected_snapshot" ] || exit 1
    set -- $before
    available="$1"; overlay="$2"; shift 2; preserved="$*"
    [ "$overlay" -gt 0 ] || { recovery_error OVERLAY_ABSENT_NO_RECEIPT; exit 1; }
    [ "$((available + overlay))" -ge "$minimum" ] || { recovery_error INSUFFICIENT_SPACE; exit 1; }
    recovery_mount_safe "$proc" || { recovery_error OVERLAY_OR_ROOT_UNSAFE; exit 1; }
    sync || exit 1
    # Recheck immediately before the only destructive operation.
    [ "$(recovery_snapshot "$sys")" = "$before" ] && recovery_mount_safe "$proc" || exit 1
    # Automatic wrapper supplies a live authenticated state check at the final boundary.
    if [ "${recovery_auto:-}" = 1 ]; then recovery_verify_state || exit 1; fi
    recovery_remove_overlay || { recovery_error REMOVE_FAILED; exit 1; }
    sync || exit 1
    after="$(recovery_snapshot "$sys")" || { recovery_error POSTCHECK_FAILED; exit 1; }
    set -- $after
    new_available="$1"; new_overlay="$2"; shift 2
    [ "$new_overlay" = 0 ] && [ "$*" = "$preserved" ] &&
        [ "$new_available" -ge "$((available + overlay))" ] && [ "$new_available" -ge "$minimum" ] || {
        recovery_error POSTCHECK_FAILED; exit 1;
    }
    printf 'PREPARED available_pebs=%s released_pebs=%s\n' "$new_available" "$overlay"
)

# Read (never write) the actual bootloader Ethernet MAC. OpenWrt's LAN MAC
# may differ from U-Boot's ethaddr. AX3000SM's observed non-redundant environment
# occupies one 128 KiB eraseblock in its 512 KiB u-boot-env partition.
recovery_boot_mac() (
    set +f # fixed MTD sysfs glob
    envdev=''
    for entry in /sys/class/mtd/mtd[0-9]*; do
        [ -r "$entry/name" ] || continue
        [ "$(cat "$entry/name")" = u-boot-env ] || continue
        [ -z "$envdev" ] && [ "$(cat "$entry/size")" = 524288 ] &&
            [ "$(cat "$entry/erasesize")" = 131072 ] || exit 1
        envdev="/dev/${entry##*/}"
    done
    [ -n "$envdev" ] && [ -c "$envdev" ] || exit 1
    tool=''
    for p in /usr/sbin/fw_printenv /sbin/fw_printenv /usr/bin/fw_printenv /bin/fw_printenv; do
        [ -x "$p" ] && { tool="$p"; break; }
    done
    [ -n "$tool" ] || exit 1
    # A bad CRC/default environment warning is never accepted. Keep all files in RAM.
    dir="$recovery_lock_dir"
    printf '%s 0x0 0x20000 0x20000 1\n' "$envdev" > "$dir/fw_env.config" || exit 1
    values="$("$tool" -c "$dir/fw_env.config" product_id ethaddr 2>"$dir/env.err")" || exit 1
    [ ! -s "$dir/env.err" ] || exit 1
    [ "$(printf '%s\n' "$values" | grep -c '^product_id=ax3ksm$')" = 1 ] || exit 1
    [ "$(printf '%s\n' "$values" | grep -c '^ethaddr=')" = 1 ] || exit 1
    mac="$(printf '%s\n' "$values" | sed -n 's/^ethaddr=//p')"
    [ "${#mac}" = 17 ] || exit 1
    printf '%s\n' "$mac" | grep -Eq '^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$' || exit 1
    printf '%s\n' "$mac" | grep -Eq '^[0-9a-fA-F][02468aAcCeE]:' || exit 1
    [ "$mac" != '00:00:00:00:00:00' ] || exit 1
    printf '%s\n' "$mac" | tr 'a-f:' 'A-F-'
)

recovery_verify_state() {
    [ "$(id -u)" = 0 ] && [ -f /tmp/failsafe ] &&
        [ "$(cat /tmp/sysinfo/board_name)" = iptime,ax3000sm ] &&
        tr '\000' '\n' < /proc/device-tree/compatible | grep -qx 'iptime,ax3000sm' || {
        recovery_error NOT_AX3000SM_FAILSAFE; return 1;
    }
    recovery_mount_safe /proc || { recovery_error OVERLAY_OR_ROOT_UNSAFE; return 1; }
}

# Read-only entry: no lock, sync, environment read, or volume deletion.
recovery_verify_entry() {
    recovery_verify_state || return 1
    printf 'FAILSAFE_READY\n'
}

recovery_lock_dir=/tmp/smartsafehub/oem-recovery.lock
recovery_auto=0
recovery_expected_snapshot=
recovery_expected_mac=

# Only a numeric transport-space bound is supplied by the native installer.
# No user-provided shell, file path or model reaches this script.
recovery_entry() {
    [ "$#" -eq 1 ] && recovery_uint "$1" && [ "$1" -gt 0 ] && [ "$1" -le 880 ] || return 1
    recovery_verify_state || return 1
    [ -c /dev/ubi0 ] || { recovery_error UBI_DEVICE_MISSING; return 1; }
    # Only tools already available in the read-only firmware. No downloads or installs.
    recovery_tool=''
    for tool in /usr/sbin/ubirmvol /sbin/ubirmvol /usr/bin/ubirmvol /bin/ubirmvol; do
        if [ -x "$tool" ]; then recovery_tool="$tool"; break; fi
    done
    [ -n "$recovery_tool" ] || { recovery_error UBIRMVOL_MISSING; return 1; }
    # Leave the lock on success OR failure; do not retry a possibly destructive operation.
    mkdir "$recovery_lock_dir" || { recovery_error ALREADY_ATTEMPTED; return 1; }
    boot_mac="$(recovery_boot_mac)" || { recovery_error BOOT_MAC_UNAVAILABLE; return 1; }
    [ -z "${recovery_expected_mac:-}" ] || [ "$boot_mac" = "$recovery_expected_mac" ] || return 1
    # Capture the exact success line, then add the independently read U-Boot MAC.
    result="$(recovery_prepare /sys /proc "$1")" || return 1
    printf '%s boot_mac=%s\n' "$result" "$boot_mac"
}
