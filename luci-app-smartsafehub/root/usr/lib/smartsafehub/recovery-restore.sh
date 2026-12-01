#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Only sourced by the authenticated, serialized ROM forced command.
. /usr/lib/smartsafehub/recovery-prepare.sh
recovery_auto=1
recovery_lock_dir="$sshrec_ram/oem.lock"
recovery_verify_state() {
	sshrec_restore_gate '' && sshrec_local_peer "${SSH_CONNECTION:-}" &&
		[ -f "$sshrec_ram/restore-mode" ] && [ -f "$sshrec_ram/active" ] &&
		[ ! -e /tmp/failsafe ] && sshrec_live && sshrec_mount_safe &&
		[ "$(cat "$sshrec_ram/session")" = "$restore_session" ]
}

sshrec_restore_tools() {
	[ -c /dev/ubi0 ] || return 1
	local tool found=0
	for tool in /usr/sbin/ubirmvol /sbin/ubirmvol /usr/bin/ubirmvol /bin/ubirmvol; do
		[ ! -x "$tool" ] || found=1
	done
	[ "$found" = 1 ] || return 1
}

sshrec_restore_inspect() (
	recovery_verify_state && [ ! -e "$sshrec_ram/destructive" ] || exit 1
	sshrec_restore_tools || exit 1
	local snapshot available overlay mac
	snapshot="$(recovery_snapshot /sys)" || exit 1
	set -- $snapshot
	available="$1"; overlay="$2"
	[ "$overlay" -gt 0 ] && [ "$((available + overlay))" -ge "$restore_minimum" ] || exit 1
	# Only RAM writes; no flash changes or UBI deletion during inspection.
	recovery_lock_dir="$sshrec_ram/inspect"
	mkdir -m 700 "$recovery_lock_dir" || exit 1
	mac="$(recovery_boot_mac)" || exit 1
	printf '%s\n' "$snapshot" > "$recovery_lock_dir/snapshot" &&
		printf '%s\n' "$mac" > "$recovery_lock_dir/mac" &&
		printf '%s\n' "$restore_minimum" > "$recovery_lock_dir/minimum" || exit 1
	printf 'RECOVERY_RESTORE_READY session=%s PREPARED available_pebs=%s released_pebs=%s boot_mac=%s\n' \
		"$restore_session" "$((available + overlay))" "$overlay" "$mac"
)

sshrec_restore_prepare() (
	recovery_verify_state && [ ! -e "$sshrec_ram/destructive" ] || exit 1
	[ "$(cat "$sshrec_ram/inspect/minimum")" = "$restore_minimum" ] || exit 1
	recovery_expected_snapshot="$(cat "$sshrec_ram/inspect/snapshot")" || exit 1
	recovery_expected_mac="$(cat "$sshrec_ram/inspect/mac")" || exit 1
	[ -n "$recovery_expected_snapshot" ] && [ -n "$recovery_expected_mac" ] &&
		[ "$(recovery_snapshot /sys)" = "$recovery_expected_snapshot" ] || exit 1
	# Latch BEFORE entering the shared engine. All subsequent outcomes are
	# ambiguous until verified; never cancel, retry or automatically reboot.
	: > "$sshrec_ram/destructive" || exit 1
	recovery_entry "$restore_minimum"
)

sshrec_restore_dispatch() {
	local restore_session="$1" command="$2" restore_minimum
	sshrec_session_valid "$restore_session" || return 1
	case "$command" in
		"inspect $restore_session "*|"prepare $restore_session "*)
			restore_minimum="${command##* }"
			recovery_uint "$restore_minimum" && [ "$restore_minimum" -gt 0 ] && [ "$restore_minimum" -le 880 ] || return 1
			case "$command" in
				"inspect $restore_session $restore_minimum") sshrec_restore_inspect ;;
				"prepare $restore_session $restore_minimum") sshrec_restore_prepare ;;
				*) return 1 ;;
			esac ;;
		*) sshrec_dispatch "$restore_session" "$command" ;;
	esac
}
