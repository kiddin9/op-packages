#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Host-only fixtures. Never mount a real volume, reboot or start Dropbear.
set -eu
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
trap 'exit 1' HUP INT TERM
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
reject() { if "$@" >/dev/null 2>&1; then fail "unexpected success: $1"; fi; }
. "$ROOT/root/usr/lib/smartsafehub/recovery-pilot.sh"
boot_hook_add() { [ "$*" = 'preinit_main sshrec_pilot_preinit' ]; }
. "$ROOT/root/lib/preinit/35_smartsafehub_recovery"
# Emulate BusyBox numeric ls metadata using actual host stat data. BSD ls
# can append ACL/xattr markers to the mode field, unlike the router applet.
# Only the host fixture owner is mapped to root; mode and link count remain
# real. No production permissions or parser checks are relaxed.
HOST_OS="$(uname -s)"
HOST_UID="$(id -u)"
ls() {
    [ "$#" = 2 ] && [ "$1" = -ldn ] || return 1
    local metadata
    case "$HOST_OS" in
        Darwin|FreeBSD|OpenBSD|NetBSD) metadata="$(stat -f '%Sp %l %u' "$2")" || return 1 ;;
        *) metadata="$(stat -c '%A %h %u' "$2")" || return 1 ;;
    esac
    printf '%s\n' "$metadata" | awk -v uid="$HOST_UID" 'NF==3 {if ($3==uid) $3=0; print $1, $2, $3; ok=1} END {exit !ok}'
}
SESSION=0123456789abcdef0123456789abcdef
KEY=AAAAC3NzaC1lZDI1NTE5AAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
[ "${#KEY}" = 68 ] || fail fixture
sshrec_session_valid "$SESSION" || fail session
sshrec_key_valid "$KEY" || fail key
reject sshrec_session_valid '0123456789abcdef0123456789abcde;'
reject sshrec_key_valid "$KEY extra"
reject sshrec_key_valid 'ssh-ed25519'
write_request() { printf '1\niptime,ax3000sm\n%s\n%s\n%s\n' "$SESSION" "$KEY" "$KEY" > "$1"; chmod 600 "$1"; }
write_request "$TMP/request"
sshrec_regular "$TMP/request" 256 || fail "canonical metadata: $(ls -ldn "$TMP/request")"
sshrec_read_request "$TMP/request" || fail "canonical contents"
[ "$sshrec_session" = "$SESSION" ] || fail parsed_session
printf 'extra\n' >> "$TMP/request"; reject sshrec_read_request "$TMP/request"
write_request "$TMP/request"; printf '\000' >> "$TMP/request"; reject sshrec_read_request "$TMP/request"
write_request "$TMP/request"; chmod 644 "$TMP/request"; reject sshrec_read_request "$TMP/request"
chmod 600 "$TMP/request"; ln "$TMP/request" "$TMP/hardlink"; reject sshrec_read_request "$TMP/request"
rm "$TMP/hardlink"; ln -s "$TMP/request" "$TMP/link"; reject sshrec_read_request "$TMP/link"
printf '2\niptime,ax3000sm\n%s\n%s\n%s\n' "$SESSION" "$KEY" "$KEY" > "$TMP/request"; reject sshrec_read_request "$TMP/request"
printf '1\niptime,ax3000se\n%s\n%s\n%s\n' "$SESSION" "$KEY" "$KEY" > "$TMP/request"; reject sshrec_read_request "$TMP/request"

sshrec_local_peer '192.168.1.100 1234 192.168.1.1 22' || fail peer
reject sshrec_local_peer '192.168.1.101 1234 192.168.1.1 22'
reject sshrec_local_peer '192.168.1.100 1234 192.168.2.1 22'
# The read-only root check applies independently to our and PID 1 mountinfo.
cat > "$TMP/self-mountinfo" <<'MOUNTS'
10 1 31:0 / / ro,relatime - squashfs /dev/root ro
11 10 0:11 / /tmp rw,nosuid - tmpfs tmpfs rw
MOUNTS
cp "$TMP/self-mountinfo" "$TMP/pid1-mountinfo"
sshrec_mountinfo_safe "$TMP/self-mountinfo" "$TMP/pid1-mountinfo" || fail mountinfo
printf '12 10 0:12 / /overlay rw - ubifs ubi0:rootfs_data rw\n' >> "$TMP/pid1-mountinfo"
reject sshrec_mountinfo_safe "$TMP/self-mountinfo" "$TMP/pid1-mountinfo"
sed 's/ro,relatime/rw,relatime/' "$TMP/self-mountinfo" > "$TMP/pid1-mountinfo"
reject sshrec_mountinfo_safe "$TMP/self-mountinfo" "$TMP/pid1-mountinfo"
reject sshrec_mountinfo_safe "$TMP/self-mountinfo" "$TMP/nonexistent"

[ "$sshrec_runtime" = /tmp/smartsafehub ] &&
    [ "$sshrec_ram" = "$sshrec_runtime/recovery-pilot" ] &&
    [ "$sshrec_mount" = "$sshrec_runtime/recovery-overlay" ] &&
    [ "$sshrec_lock" = "$sshrec_runtime/recovery-control.lock" ] || fail runtime_paths
sshrec_runtime="$TMP/runtime"
sshrec_ram="$sshrec_runtime/recovery-pilot"
sshrec_mount="$sshrec_runtime/recovery-overlay"
sshrec_lock="$sshrec_runtime/recovery-control.lock"
disk="$TMP/disk"
sshrec_runtime_ready || fail runtime_create
sshrec_runtime_ready || fail runtime_reuse
chmod 777 "$sshrec_runtime"; reject sshrec_runtime_ready
chmod 755 "$sshrec_runtime"
rmdir "$sshrec_runtime"; ln -s "$TMP" "$sshrec_runtime"; reject sshrec_runtime_ready
rm "$sshrec_runtime"; sshrec_runtime_ready || fail runtime_recreate
mkdir "$sshrec_ram"
sshrec_dispatch "$SESSION" "status $SESSION" | grep -q 'root=ro-squashfs overlay=unmounted' || fail status
reject sshrec_dispatch "$SESSION" 'status wrong'
reject sshrec_dispatch "$SESSION" "status $SESSION; reboot"
reject sshrec_dispatch "$SESSION" 'mount_root'
reject sshrec_dispatch "$SESSION" 'prepare 100'
reject sshrec_dispatch "$SESSION" ''
sshrec_uptime() { printf '%s\n' "$clock"; }
clock=10; printf '11\n' > "$sshrec_ram/deadline"; sshrec_live || fail live
clock=11; reject sshrec_live
clock=10; sshrec_dispatch "$SESSION" "cancel $SESSION" >/dev/null || fail cancel
reject sshrec_live
rm -rf "$sshrec_ram"

# Mock the mount lifecycle and persist removals only on RW unmount.
# A real UBIFS mount or sync is never called in this test.
sshrec_mount_safe() { [ "${mounted:-}" = '' ]; }
sshrec_host_public() { printf '%s\n' "${host_key:-$KEY}"; }
sshrec_pilot_stop() { exit 99; }
mount() {
    [ "$#" = 6 ] && [ "$1 $2 $3 $5 $6" = "-t ubifs -o ubi0:rootfs_data $sshrec_mount" ] || fail mock_mount_arguments
    [ -z "${mounted:-}" ] || fail double_mount
    [ "${fail_mount:-}" != "$4" ] || return 1
    mounted="$4"; printf '%s\n' "$mounted" >> "$TMP/mount-log"
    cp -R "$disk/." "$sshrec_mount/"
}
umount() {
    [ "$1" = "$sshrec_mount" ] && [ -n "$mounted" ] || fail mock_umount
    [ "${fail_unmount:-0}" != 1 ] && [ "${fail_unmount:-0}" != "$mounted" ] || return 1
    if [ "$mounted" = rw,noatime ] && [ ! -e "$sshrec_mount$sshrec_path" ] && [ "${fail_sync:-0}" = 0 ]; then rm -f "$disk$sshrec_path"; fi
    rm -rf "$sshrec_mount/upper" "$sshrec_mount$sshrec_path"
    mounted=''
}
sync() { [ "${fail_sync:-0}" = 0 ]; }
rm() {
    if [ "${fail_remove:-0}" = 1 ] && [ "$#" = 2 ] && [ "$1" = -f ] && [ "$2" = "$sshrec_mount$sshrec_path" ]; then return 1; fi
    command rm "$@"
}
reset() {
    rm -rf "$sshrec_mount" "$sshrec_ram" "$disk"
    mkdir -p "$disk/upper/etc/dropbear"
    printf 'mock key\n' > "$disk/upper$sshrec_host"
    chmod 600 "$disk/upper$sshrec_host"
    : > "$TMP/mount-log"; mounted=''; fail_sync=0; fail_unmount=0; fail_mount=''; fail_remove=0; host_key="$KEY"
}
reset; reject sshrec_pilot_consume false
[ "$(cat "$TMP/mount-log")" = ro,noatime ] || fail unnecessary_rw_mount
reset; write_request "$disk$sshrec_path"
sshrec_pilot_consume false || fail consume
[ ! -e "$disk$sshrec_path" ] && [ -z "$mounted" ] && [ -f "$sshrec_ram/authorized_keys" ] || fail consume_state
[ "$(cat "$sshrec_ram/session")" = "$SESSION" ] || fail consume_session
rmdir "$sshrec_mount"; rm -rf "$sshrec_ram"; reject sshrec_pilot_consume false
reset; write_request "$disk$sshrec_path"; reject sshrec_pilot_consume true
[ ! -e "$disk$sshrec_path" ] && [ ! -e "$sshrec_ram" ] || fail manual_collision
reset; write_request "$disk$sshrec_path"; printf 'extra\n' >> "$disk$sshrec_path"
reject sshrec_pilot_consume false; [ ! -e "$disk$sshrec_path" ] && [ ! -e "$sshrec_ram" ] || fail malformed
reset; write_request "$disk$sshrec_path"; host_key=wrong
reject sshrec_pilot_consume false; [ ! -e "$disk$sshrec_path" ] && [ ! -e "$sshrec_ram" ] || fail wrong_pin
reset; write_request "$disk$sshrec_path"; fail_sync=1
reject sshrec_pilot_consume false; [ ! -e "$sshrec_ram" ] && [ -e "$disk$sshrec_path" ] || fail sync_failure
reset; write_request "$disk$sshrec_path"; fail_unmount=1
code=0; (sshrec_pilot_consume false) || code=$?
[ "$code" = 99 ] || fail unmount_must_stop
# Failures at the second mount/unmount are independent of the RO probe.
for mode in ro,noatime rw,noatime; do
    reset; write_request "$disk$sshrec_path"; fail_mount="$mode"
    reject sshrec_pilot_consume false
    [ -e "$disk$sshrec_path" ] && [ ! -e "$sshrec_ram" ] && [ -z "$mounted" ] || fail mount_failure_state
done
reset; write_request "$disk$sshrec_path"; fail_remove=1
reject sshrec_pilot_consume false
[ -e "$disk$sshrec_path" ] && [ ! -e "$sshrec_ram" ] && [ -z "$mounted" ] || fail remove_failure_state
reset; write_request "$disk$sshrec_path"; fail_unmount=rw,noatime
code=0; (sshrec_pilot_consume false) || code=$?
[ "$code" = 99 ] && [ "$(cat "$TMP/mount-log")" = "$(printf 'ro,noatime\nrw,noatime')" ] || fail rw_unmount_must_stop
[ -e "$disk$sshrec_path" ] && [ ! -e "$sshrec_ram/active" ] || fail rw_unmount_state
[ ! -e "$ROOT/root/usr/share/smartsafehub/recovery-pilot-v1" ] || fail pilot_marker_must_not_ship
# Explicit gate: preserve original path when failsafe is disabled upstream.
pi_preinit_no_failsafe=y; sshrec_pilot_preinit || fail disabled
printf 'PASS: recovery request parser, restricted commands, expiry, shared runtime paths, one-shot consumption and fail-closed mount lifecycle\n'
