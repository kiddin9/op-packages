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

# AX3000SM OEM trial: fixed model policy, never supplied by the client.
# Creating an empty dynamic UBI volume leaves filesystem initialization to OEM.
recovery_oem_reserved=0
recovery_oem_log() {
    [ ! -c /dev/console ] || printf 'SmartSafeHub OEM storage: %s\n' "$1" 2>/dev/null > /dev/console || :
}
recovery_find_create_tool() {
    recovery_create_tool=''
    for tool in /usr/sbin/ubimkvol /sbin/ubimkvol /usr/bin/ubimkvol /bin/ubimkvol; do
        if [ -x "$tool" ]; then recovery_create_tool="$tool"; break; fi
    done
    [ -n "$recovery_create_tool" ]
}
recovery_create_oem() {
    "$recovery_create_tool" /dev/ubi0 -n 2 -N rootfs_data -s 33648640 -t dynamic >&2
}
recovery_free_after() {
    # Existing minimum is the conservative transport bound, IN ADDITION to OEM reserve.
    [ "$(( $1 + $2 ))" -ge "$(( $3 + recovery_oem_reserved ))" ] || return 1
    printf '%s\n' "$(( $1 + $2 - recovery_oem_reserved ))"
}

# Inputs are a sysfs root and procfs root; tests substitute fixtures, never the CLI.
recovery_prepare() (
    sys="$1"; proc="$2"; minimum="$3"
    before="$(recovery_snapshot "$sys")" || exit 1
    [ -z "${recovery_expected_snapshot:-}" ] || [ "$before" = "$recovery_expected_snapshot" ] || exit 1
    set -- $before
    available="$1"; overlay="$2"; shift 2; preserved="$*"
    [ "$overlay" -gt 0 ] || { recovery_error OVERLAY_ABSENT_NO_RECEIPT; exit 1; }
    recovery_free_after "$available" "$overlay" "$minimum" >/dev/null || { recovery_error INSUFFICIENT_SPACE; exit 1; }
    if [ "$recovery_oem_reserved" -gt 0 ]; then recovery_find_create_tool || { recovery_error UBIMKVOL_MISSING; exit 1; }; fi
    recovery_mount_safe "$proc" || { recovery_error OVERLAY_OR_ROOT_UNSAFE; exit 1; }
    sync || exit 1
    # Recheck immediately before removing the old volume.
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
    if [ "$recovery_oem_reserved" -gt 0 ]; then
        # No mount, mkfs, or raw flash write; only recreate the named volume.
        # The destructive latch is already held. A failure must not be retried.
        [ "$new_available" -ge "$((minimum + recovery_oem_reserved))" ] &&
            recovery_mount_safe "$proc" && [ "$(recovery_snapshot "$sys")" = "$after" ] || exit 1
        if [ "${recovery_auto:-}" = 1 ]; then recovery_verify_state || exit 1; fi
        recovery_oem_log CREATE
        recovery_create_oem || { recovery_oem_log CREATE_FAILED; recovery_error OEM_CREATE_FAILED; exit 1; }
        sync || exit 1
        final="$(recovery_snapshot "$sys")" || { recovery_error OEM_POSTCHECK_FAILED; exit 1; }
        set -- $final
        final_available="$1"; final_overlay="$2"; shift 2
        [ "$final_overlay" = "$recovery_oem_reserved" ] && [ "$*" = "$preserved" ] &&
            [ "$final_available" -eq "$((new_available - recovery_oem_reserved))" ] &&
            [ "$final_available" -ge "$minimum" ] && recovery_mount_safe "$proc" || {
            recovery_error OEM_POSTCHECK_FAILED; exit 1;
        }
        recovery_oem_log READY
        printf 'PREPARED available_pebs=%s released_pebs=%s oem_reserved_pebs=%s\n' "$final_available" "$overlay" "$final_overlay"
    else
        printf 'PREPARED available_pebs=%s released_pebs=%s\n' "$new_available" "$overlay"
    fi
)

# Inspect-only fw_printenv: avoid an unbounded userspace read while holding the
# restore command lock. If the kernel cannot terminate a blocked child, wait
# deliberately keeps the lock held (fail closed, no automatic destructive action).
recovery_inspect_env() (
    local tool="$1" dir="$2" pid elapsed=0
    "$tool" -c "$dir/fw_env.config" product_id ethaddr >"$dir/env.out" 2>"$dir/env.err" &
    pid=$!
    trap 'kill -KILL "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; exit 1' HUP INT TERM
    while kill -0 "$pid" 2>/dev/null; do
        if [ "$elapsed" -ge 10 ]; then
            kill -KILL "$pid" 2>/dev/null || :
            wait "$pid" 2>/dev/null || :
            exit 1
        fi
        sleep 1
        elapsed="$((elapsed + 1))"
    done
    wait "$pid" || exit 1
    cat "$dir/env.out"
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
    if [ "${recovery_inspect:-0}" = 1 ]; then
        values="$(recovery_inspect_env "$tool" "$dir")" || exit 1
    else
        values="$("$tool" -c "$dir/fw_env.config" product_id ethaddr 2>"$dir/env.err")" || exit 1
    fi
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
    local compatible board
    [ "$(id -u)" = 0 ] && [ -f /tmp/failsafe ] &&
        board="$(cat /tmp/sysinfo/board_name)" && [ "$board" = iptime,ax3000sm ] &&
        compatible="$(tr '\000' '\n' < /proc/device-tree/compatible)" &&
        printf '%s\n' "$compatible" | grep -x 'iptime,ax3000sm' >/dev/null || {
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
