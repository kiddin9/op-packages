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
# Exercise the real log functions without opening the host console. Keep the
# character-device guard true, but redirect writes to a controlled host path.
# An open failure must not leak stderr into the forced-command protocol.
(
    for target in "$TMP/console.log" "$TMP/missing/console"; do
        sed "s|\[ ! -c /dev/console \]|[ ! -c /dev/null ]|; s|> /dev/console|> '$target'|" \
            "$ROOT/root/usr/lib/smartsafehub/recovery-prepare.sh" > "$TMP/log-prepare.sh"
        sed "s|^\. /usr/lib/smartsafehub/recovery-prepare.sh$|. '$TMP/log-prepare.sh'|; s|\[ ! -c /dev/console \]|[ ! -c /dev/null ]|; s|> /dev/console|> '$target'|" \
            "$ROOT/root/usr/lib/smartsafehub/recovery-restore.sh" > "$TMP/log-restore.sh"
        . "$TMP/log-restore.sh"
        recovery_oem_log CREATE > "$TMP/log.out" 2> "$TMP/log.err" || fail oem_log_status
        [ ! -s "$TMP/log.out" ] && [ ! -s "$TMP/log.err" ] || fail oem_log_protocol
        if [ "$target" = "$TMP/console.log" ]; then
            grep -qx 'SmartSafeHub OEM storage: CREATE' "$target" || fail oem_log_output
        fi
        sshrec_inspect_log READY > "$TMP/log.out" 2> "$TMP/log.err" || fail inspect_log_status
        [ ! -s "$TMP/log.out" ] && [ ! -s "$TMP/log.err" ] || fail inspect_log_protocol
        if [ "$target" = "$TMP/console.log" ]; then
            grep -qx 'SmartSafeHub recovery inspect: READY' "$target" || fail inspect_log_output
        fi
    done
)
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
# The actual bounded helper must preserve stdout and return failure on tool errors.
mkdir "$TMP/env"
printf '#!/bin/sh\nprintf "product_id=ax3ksm\\nethaddr=B0:38:6C:02:35:48\\n"\n' > "$TMP/env/tool"
chmod +x "$TMP/env/tool"
recovery_inspect_env "$TMP/env/tool" "$TMP/env" | grep -q '^product_id=ax3ksm$' || fail env_read
printf '#!/bin/sh\nexit 1\n' > "$TMP/env/tool"
reject recovery_inspect_env "$TMP/env/tool" "$TMP/env"
# Test timeout without waiting ten real seconds; the synthetic child only sleeps.
printf '#!/bin/sh\nexec sleep 60\n' > "$TMP/env/tool"
(sleep() { :; }; reject recovery_inspect_env "$TMP/env/tool" "$TMP/env")
sshrec_inspect_log() { printf '%s\n' "$1" >> "$TMP/stages"; }
recovery_boot_mac() { [ "${mac_read:-ok}" = ok ] || return 1; printf '%s\n' B0-38-6C-02-35-48; }
recovery_entry() { [ -f "$sshrec_ram/destructive" ] || fail missing_latch; : > "$TMP/deleted"; [ "${remove:-ok}" = ok ]; }
reject sshrec_restore_dispatch "$SESSION" "prepare $SESSION 180"
reject sshrec_restore_dispatch "$SESSION" "inspect $OTHER 180"
reject sshrec_restore_dispatch "$SESSION" "inspect $SESSION 180;reboot"
if sshrec_restore_dispatch "$SESSION" "inspect $SESSION 880" >"$TMP/inspect.out" 2>"$TMP/inspect.err"; then fail insufficient_space; fi
grep -qx 'RECOVERY_INSPECT_ERROR SPACE' "$TMP/inspect.err" || fail inspect_error
[ ! -e "$sshrec_ram/destructive" ] || fail inspect_latch
reject sshrec_restore_dispatch "$SESSION" "inspect $SESSION 0180"
reject sshrec_restore_dispatch "$SESSION" "inspect $SESSION 393"
mac_read=failed
if sshrec_restore_dispatch "$SESSION" "inspect $SESSION 180" >"$TMP/inspect.out" 2>"$TMP/inspect.err"; then fail mac_failure; fi
grep -qx 'RECOVERY_INSPECT_ERROR BOOT_MAC' "$TMP/inspect.err" || fail mac_error
[ ! -e "$sshrec_ram/destructive" ] && [ ! -e "$TMP/deleted" ] || fail mac_latch
reject sshrec_restore_dispatch "$SESSION" "prepare $SESSION 180"
# Simulate the next fresh RAM session, never retry inspect in the same one.
rm -rf "$sshrec_ram"; mkdir "$sshrec_ram"; mac_read=ok
sshrec_restore_dispatch "$SESSION" "inspect $SESSION 180" | grep -q '^RECOVERY_RESTORE_READY session=.* PREPARED available_pebs=392 released_pebs=647 oem_reserved_pebs=265 boot_mac=B0-38-6C-02-35-48$' || fail inspect
[ ! -e "$TMP/deleted" ] && [ ! -e "$sshrec_ram/destructive" ] || fail readonly
grep -qx BOOT_MAC "$TMP/stages" &&grep -qx READY "$TMP/stages" || fail inspect_stages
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
# Test the actual shared engine in an isolated subshell with mocked hardware.
(
    . "$ROOT/root/usr/lib/smartsafehub/recovery-prepare.sh"
    recovery_oem_reserved=265
    recovery_auto=1
    preserved='0:kernel:dynamic:36 1:rootfs:dynamic:52 3:kernel2:dynamic:31 4:rootfs2:dynamic:32'
    phase="$TMP/phase"; calls="$TMP/calls"
    recovery_snapshot() {
        case "$(cat "$phase")" in
            before) printf '439 265 %s\n' "$preserved" ;;
            removed) printf '704 0 %s\n' "$preserved" ;;
            created) printf '439 265 %s\n' "$preserved" ;;
            wrong) printf '438 266 %s\n' "$preserved" ;;
        esac
    }
    recovery_mount_safe() { [ "${unsafe:-0}" = 0 ]; }
    recovery_verify_state() { :; }
    recovery_find_create_tool() { [ "${missing:-0}" = 0 ]; }
    sync() { :; }
    recovery_remove_overlay() { echo remove >> "$calls"; echo removed > "$phase"; }
    recovery_create_oem() {
        echo create >> "$calls"
        [ "${create_fail:-0}" = 0 ] || return 1
        echo "${created_state:-created}" > "$phase"
    }
    fresh() { echo before > "$phase"; : > "$calls"; }
    fresh
    [ "$(recovery_prepare /unused /unused 177)" = 'PREPARED available_pebs=439 released_pebs=265 oem_reserved_pebs=265' ] || fail oem_receipt
    [ "$(cat "$calls")" = "$(printf 'remove\ncreate')" ] || fail oem_order
    fresh; reject recovery_prepare /unused /unused 440
    [ ! -s "$calls" ] || fail oem_insufficient_mutated
    fresh; missing=1; reject recovery_prepare /unused /unused 177; missing=0
    [ ! -s "$calls" ] || fail oem_missing_tool_mutated
    fresh; unsafe=1; reject recovery_prepare /unused /unused 177; unsafe=0
    [ ! -s "$calls" ] || fail oem_mounted_mutated
    fresh; create_fail=1; reject recovery_prepare /unused /unused 177; create_fail=0
    [ "$(cat "$phase")" = removed ] || fail oem_create_fail
    fresh; created_state=wrong; reject recovery_prepare /unused /unused 177; unset created_state
    [ "$(cat "$phase")" = wrong ] || fail oem_wrong_size
    # Check exact argument vector without invoking a UBI tool.
    . "$ROOT/root/usr/lib/smartsafehub/recovery-prepare.sh"
    recovery_create_tool=mock_create
    mock_create() { [ "$*" = '/dev/ubi0 -n 2 -N rootfs_data -s 33648640 -t dynamic' ]; }
    recovery_create_oem || fail oem_args
)
echo 'PASS: restore protocol gate, inspection, session/minimum/snapshot binding, failed attempt latch, expiry and cancel guard'
