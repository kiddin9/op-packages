#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Only sourced by the authenticated, serialized ROM forced command.
. /usr/lib/smartsafehub/recovery-prepare.sh
# SMARTSAFEHUB_OEM_STORAGE_CONTRACT=2
recovery_auto=1
recovery_oem_reserved=265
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
	[ "$found" = 1 ] && recovery_find_create_tool || return 1
}

# These fixed labels contain no session IDs, keys, addresses or environment values.
# Preinit has no logd yet. Console output is separate from the SSH protocol.
sshrec_inspect_log() {
	[ ! -c /dev/console ] || printf 'SmartSafeHub recovery inspect: %s\n' "$1" 2>/dev/null > /dev/console || :
}

sshrec_inspect_fail() {
	sshrec_inspect_log "$1 failed"
	printf 'RECOVERY_INSPECT_ERROR %s\n' "$1" >&2
	return 1
}

sshrec_restore_inspect() (
	sshrec_inspect_log STATE
	recovery_verify_state && [ ! -e "$sshrec_ram/destructive" ] || { sshrec_inspect_fail STATE; exit 1; }
	sshrec_inspect_log TOOLS
	sshrec_restore_tools || { sshrec_inspect_fail TOOLS; exit 1; }
	local snapshot available overlay mac final_available
	sshrec_inspect_log LAYOUT
	snapshot="$(recovery_snapshot /sys)" || { sshrec_inspect_fail LAYOUT; exit 1; }
	set -- $snapshot
	available="$1"; overlay="$2"
	[ "$overlay" -gt 0 ] && final_available="$(recovery_free_after "$available" "$overlay" "$restore_minimum")" || { sshrec_inspect_fail SPACE; exit 1; }
	# Only RAM writes; no flash changes or UBI deletion during inspection.
	recovery_lock_dir="$sshrec_ram/inspect"
	mkdir -m 700 "$recovery_lock_dir" || { sshrec_inspect_fail RAM; exit 1; }
	sshrec_inspect_log BOOT_MAC
	# Use the read-only bounded query only for inspection; preparation keeps its existing engine.
	recovery_inspect=1
	mac="$(recovery_boot_mac)" || { sshrec_inspect_fail BOOT_MAC; exit 1; }
	recovery_verify_state || { sshrec_inspect_fail STATE; exit 1; }
	printf '%s\n' "$snapshot" > "$recovery_lock_dir/snapshot" &&
		printf '%s\n' "$mac" > "$recovery_lock_dir/mac" &&
		printf '%s\n' "$restore_minimum" > "$recovery_lock_dir/minimum" || { sshrec_inspect_fail RAM; exit 1; }
	sshrec_inspect_log READY
	printf 'RECOVERY_RESTORE_READY session=%s PREPARED available_pebs=%s released_pebs=%s oem_reserved_pebs=%s boot_mac=%s\n' \
		"$restore_session" "$final_available" "$overlay" "$recovery_oem_reserved" "$mac"
)

sshrec_restore_prepare() (
	recovery_verify_state && [ ! -e "$sshrec_ram/destructive" ] || exit 1
	[ "$(cat "$sshrec_ram/inspect/minimum")" = "$restore_minimum" ] || exit 1
	recovery_expected_snapshot="$(cat "$sshrec_ram/inspect/snapshot")" || exit 1
	recovery_expected_mac="$(cat "$sshrec_ram/inspect/mac")" || exit 1
	[ -n "$recovery_expected_snapshot" ] && [ -n "$recovery_expected_mac" ] &&
		[ "$(recovery_snapshot /sys)" = "$recovery_expected_snapshot" ] || exit 1
	sshrec_restore_tools || exit 1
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
