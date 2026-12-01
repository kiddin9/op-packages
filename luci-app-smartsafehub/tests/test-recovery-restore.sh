#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# No actual flash, mount, SSH or reboot is used.
set -eu
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
reject() { if "$@" >/dev/null 2>&1; then fail "unexpected success: $*"; fi; }
. "$ROOT/root/usr/lib/smartsafehub/recovery-pilot.sh"
boot_hook_add() { :; }
. "$ROOT/root/lib/preinit/35_smartsafehub_recovery"
sshrec_ram="$TMP/ram"; mkdir "$sshrec_ram"
# Substitute source location in a host-only copy, then stub hardware boundaries.
sed "s|^\. /usr/lib/smartsafehub/recovery-prepare.sh$|. '$ROOT/root/usr/lib/smartsafehub/recovery-prepare.sh'|" "$ROOT/root/usr/lib/smartsafehub/recovery-restore.sh" > "$TMP/wrapper"
. "$TMP/wrapper"
SESSION=0123456789abcdef0123456789abcdef
OTHER=1123456789abcdef0123456789abcdef
KEY=AAAAC3NzaC1lZDI1NTE5AAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
printf '2\niptime,ax3000sm\n%s\n%s\n%s\n' "$SESSION" "$KEY" "$KEY" > "$TMP/request"; chmod 600 "$TMP/request"
sshrec_regular() { [ -f "$1" ]; }
sshrec_restore_gate() { return 1; }
reject sshrec_read_request "$TMP/request"
sshrec_restore_gate() { return 0; }
sshrec_read_request "$TMP/request" || fail restore_schema
[ "$sshrec_schema" = 2 ] || fail schema
# Pilot dispatch never handles restore commands, even with a valid session.
reject sshrec_dispatch "$SESSION" "prepare $SESSION 180"
reject sshrec_dispatch "$SESSION" "inspect $SESSION 180"
recovery_verify_state() { [ "${state:-ok}" = ok ]; }
sshrec_restore_tools() { :; }
recovery_snapshot() { printf '%s\n' "${snapshot:-10 647 0:kernel:dynamic:36 1:rootfs:dynamic:109}"; }
recovery_boot_mac() { printf '%s\n' B0-38-6C-02-35-48; }
recovery_entry() { [ -f "$sshrec_ram/destructive" ] || fail missing_latch; : > "$TMP/deleted"; [ "${remove:-ok}" = ok ]; }
reject sshrec_restore_dispatch "$SESSION" "prepare $SESSION 180"
reject sshrec_restore_dispatch "$SESSION" "inspect $OTHER 180"
reject sshrec_restore_dispatch "$SESSION" "inspect $SESSION 180;reboot"
reject sshrec_restore_dispatch "$SESSION" "inspect $SESSION 880"
reject sshrec_restore_dispatch "$SESSION" "inspect $SESSION 0180"
sshrec_restore_dispatch "$SESSION" "inspect $SESSION 180" | grep -q '^RECOVERY_RESTORE_READY session=.* PREPARED available_pebs=657 released_pebs=647 boot_mac=B0-38-6C-02-35-48$' || fail inspect
[ ! -e "$TMP/deleted" ] && [ ! -e "$sshrec_ram/destructive" ] || fail readonly
reject sshrec_restore_dispatch "$SESSION" "prepare $SESSION 181"
state=expired; reject sshrec_restore_dispatch "$SESSION" "prepare $SESSION 180"; state=ok
snapshot='11 647 0:kernel:dynamic:36 1:rootfs:dynamic:109'; reject sshrec_restore_dispatch "$SESSION" "prepare $SESSION 180"; unset snapshot
[ ! -e "$TMP/deleted" ] || fail mismatch
remove=failed; reject sshrec_restore_dispatch "$SESSION" "prepare $SESSION 180"
[ -f "$TMP/deleted" ] && [ -f "$sshrec_ram/destructive" ] || fail failed_attempt_latched
reject sshrec_restore_dispatch "$SESSION" "prepare $SESSION 180"
reject sshrec_restore_dispatch "$SESSION" "cancel $SESSION"
# The preinit teardown must stop, not proceed to reboot, after a latched attempt.
: > "$sshrec_ram/restore-mode"; : > "$sshrec_ram/active"
sshrec_pilot_stop() { exit 77; }
if (sshrec_pilot_finish_guard) 2>"$TMP/hold.log"; then fail teardown_returned; else [ "$?" = 77 ] || fail teardown_status; fi
[ ! -e "$sshrec_ram/active" ] || fail active_after_stop
rm -rf "$sshrec_ram"; mkdir "$sshrec_ram"; : > "$sshrec_ram/restore-mode"; : > "$sshrec_ram/active"
sshrec_pilot_finish_guard || fail normal_teardown
[ ! -e "$sshrec_ram/active" ] || fail active_after_cancel
# An accepted prepare is also one-use; its success cannot restore cancel rights.
rm -rf "$sshrec_ram"; mkdir "$sshrec_ram"; rm -f "$TMP/deleted"
remove=ok
sshrec_restore_dispatch "$SESSION" "inspect $SESSION 180" >/dev/null || fail success_inspect
sshrec_restore_dispatch "$SESSION" "prepare $SESSION 180" || fail success_prepare
[ -f "$TMP/deleted" ] && [ -f "$sshrec_ram/destructive" ] || fail success_latch
reject sshrec_restore_dispatch "$SESSION" "cancel $SESSION"
reject sshrec_restore_dispatch "$SESSION" "prepare $SESSION 180"
# Simulate expiry while the authenticated command owns the teardown lock.
rm -rf "$sshrec_ram"; mkdir "$sshrec_ram"; mkdir "$sshrec_ram/command.lock"
: > "$sshrec_ram/restore-mode"; : > "$sshrec_ram/active"
(sshrec_pilot_finish_guard) >"$TMP/race.log" 2>&1 & guard_pid=$!
: > "$sshrec_ram/destructive"; rmdir "$sshrec_ram/command.lock"
if wait "$guard_pid"; then fail race_reboot_allowed; else [ "$?" = 77 ] || fail race_status; fi
[ ! -e "$sshrec_ram/active" ] || fail race_active
[ ! -e "$ROOT/root/usr/share/smartsafehub/recovery-restore-v1" ] || fail marker_shipped
echo 'PASS: restore protocol gate, inspection, session/minimum/snapshot binding, failed attempt latch, expiry and cancel guard'
