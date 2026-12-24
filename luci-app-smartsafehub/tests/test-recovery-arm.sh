#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Host-only: run the real control flow against private files and mock hardware.
set -eu
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
trap 'exit 1' HUP INT TERM
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
SESSION=0123456789abcdef0123456789abcdef
OTHER=1123456789abcdef0123456789abcdef
KEY=AAAAC3NzaC1lZDI1NTE5AAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
WORK="$TMP/work"
HOST_OS="$(uname -s)"; HOST_UID="$(id -u)"
export WORK SESSION KEY HOST_OS HOST_UID TMP
# Rewrite only fixed router paths in disposable copies; never change shipped code.
# The actual ROM/overlay/shadow checks, gate, parser and arm/cancel branches run.
sed \
    -e 's|^\. /usr/lib/smartsafehub/recovery-pilot.sh$|. "$TMP/helper"; . "$TMP/mocks"|' \
    -e 's| /proc/mounts| "$WORK/mounts"|g' \
    -e 's| /etc/shadow| "$WORK/shadow"|g' \
    -e '/^awk /!s|/overlay|${WORK}/overlay|g' \
    -e '/^awk /!s| /rom| "$WORK/rom"|g' \
    -e 's|mktemp ${WORK}/overlay/.smartsafehub-recovery.XXXXXX|mktemp "${WORK}/overlay/.smartsafehub-recovery.XXXXXX"|' \
    "$ROOT/root/usr/libexec/smartsafehub-recovery" > "$TMP/control"
sed \
    -e 's|^sshrec_read_request()|real_read_request()|' \
    -e 's|/tmp/sysinfo/board_name|"$WORK/board"|g' \
    -e 's|/proc/device-tree/compatible|"$WORK/compatible"|g' \
    -e 's|/usr/sbin/dropbear|${WORK}/live/usr/sbin/dropbear|g' \
    -e 's|/usr/bin/dropbearkey|${WORK}/live/usr/bin/dropbearkey|g' \
    -e 's|/usr/share/smartsafehub/recovery-restore-v1|${WORK}/live/usr/share/smartsafehub/recovery-restore-v1|g' \
    -e 's|/usr/lib/smartsafehub/recovery-prepare.sh|${WORK}/live/usr/lib/smartsafehub/recovery-prepare.sh|g' \
    -e 's|/usr/lib/smartsafehub/recovery-restore.sh|${WORK}/live/usr/lib/smartsafehub/recovery-restore.sh|g' \
    "$ROOT/root/usr/lib/smartsafehub/recovery-pilot.sh" > "$TMP/helper"
cat > "$TMP/mocks" <<'MOCKS'
tr() {
    if [ "$FAULT" = partial_compatible ] && [ "$*" = '\000 \n' ]; then
        printf 'iptime,ax3000sm\n'
        return 1
    fi
    command tr "$@"
}
# All paths are private fixtures. The ROM prefix is prepended by the real gate.
sshrec_marker="$WORK/live/usr/share/smartsafehub/recovery-pilot-v1"
sshrec_helper="$WORK/live/usr/lib/smartsafehub/recovery-pilot.sh"
sshrec_control="$WORK/live/usr/libexec/smartsafehub-recovery"
sshrec_hook="$WORK/live/lib/preinit/35_smartsafehub_recovery"
sshrec_runtime="$WORK/runtime"
sshrec_lock="$sshrec_runtime/recovery-control.lock"
request="$WORK/overlay$sshrec_path"
record() { command printf '%s\n' "$1" >> "$WORK/trace"; }
id() { [ "$*" = '-u' ] || exit 98; command printf '0\n'; }
ls() {
    [ "$#" = 2 ] && [ "$1" = -ldn ] || return 1
    case "$HOST_OS" in
        Darwin|FreeBSD|OpenBSD|NetBSD) meta="$(stat -f '%Sp %l %u' "$2")" || return 1 ;;
        *) meta="$(stat -c '%A %h %u' "$2")" || return 1 ;;
    esac
    command printf '%s\n' "$meta" | awk -v uid="$HOST_UID" 'NF==3 {if ($3==uid) $3=0; print $1,$2,$3; ok=1} END {exit !ok}'
}
# Map fixture contents to the digests of the released files.
sha256sum() {
    [ "${RELEASED:-0}" = 1 ] || return 1
    case "$(cat "$1")" in
        'released recovery-pilot.sh') command printf 'eb2f77e4ba0f77fef66b6ab52840ed491295867fd1a358135b16552d4be3e0ab  %s\n' "$1" ;;
        'released smartsafehub-recovery') command printf '989af1a1596da62291454b24d93c85ab724ea09f612941a324a4ce4e86f8b9fe  %s\n' "$1" ;;
        'released 35_smartsafehub_recovery') command printf '0c23ed847193a6c6912f5c300f132cc7956e8c064091e5477b5f1dbf52158a52  %s\n' "$1" ;;
        *) command printf '%064d  %s\n' 0 "$1" ;;
    esac
}
sshrec_geometry() { [ "$FAULT" != geometry ]; }
sshrec_lan1_peer() { [ "$1" = 192.168.1.100 ] && [ "$FAULT" != wrong_port ]; }
sshrec_host_public() { command printf '%s\n' "$KEY"; }
# Inject only the final validation fault; all other checks use the real parser.
sshrec_read_request() {
    if [ "$1" = "$request" ] && [ "$FAULT" = final_read ]; then return 1; fi
    if [ "$1" != "$request" ] && [ "$FAULT" = bad_temp ]; then
        command printf 'extra\n' >> "$1"
    fi
    real_read_request "$@"
}
mktemp() {
    [ "$#" = 1 ] && [ "$1" = "$WORK/overlay/.smartsafehub-recovery.XXXXXX" ] || exit 98
    record mktemp
    [ "$FAULT" != mktemp ] || return 1
    command mktemp "$@"
}
printf() {
    if [ "$FAULT" = write ] && [ "$1" = '%s\niptime,ax3000sm\n%s\n%s\n%s\n' ]; then
        command printf '1\npartial\n'; return 1
    fi
    command printf "$@"
}
mv() {
    [ "$#" = 2 ] && [ "$2" = "$request" ] || exit 98
    case "$1" in "$WORK/overlay/.smartsafehub-recovery."*) ;; *) exit 98 ;; esac
    record rename
    [ "$FAULT" != rename ] || return 1
    command mv "$@"
}
sync() {
    [ "$#" = 0 ] || exit 98
    record sync
    count="$(grep -c '^sync$' "$WORK/trace")"
    case "$FAULT:$count" in
        sync_first:1|sync_all:*|cleanup_rm:1|reboot_sync:2) return 1 ;;
    esac
    return 0
}
rm() {
    [ "$#" = 2 ] && [ "$1" = -f ] || exit 98
    case "$2" in "$WORK/overlay/.smartsafehub-recovery."*) ;; *) exit 98 ;; esac
    if [ "$2" = "$request" ]; then
        record remove
        case "$FAULT" in cleanup_rm|reboot_rm) return 1 ;; esac
    fi
    command rm "$@"
}
reboot() {
    [ "$#" = 0 ] || exit 98
    # Assert ordering, not just that a reboot function was reached.
    [ "$(cat "$WORK/trace")" = "$(command printf 'mktemp\nrename\nsync')" ] || exit 98
    real_read_request "$request" || exit 98
    record reboot
    case "$FAULT" in reboot|reboot_rm|reboot_sync) return 1 ;; esac
    return 0
}
# Explicitly block accidental hardware calls if the control script changes.
mount() { exit 98; }; umount() { exit 98; }; ubirmvol() { exit 98; }
MOCKS
# Verify the source transformations took effect before ever executing the copy.
grep -Fq '. "$TMP/helper"; . "$TMP/mocks"' "$TMP/control" || fail source_redirect
grep -Fq 'mktemp "${WORK}/overlay/' "$TMP/control" || fail overlay_redirect
grep -Fq 'sshrec_gate "$WORK/rom"' "$TMP/control" || fail rom_redirect
if grep -Eq '(^|[[:space:]"=])/overlay/| /proc/mounts| /etc/shadow|^\. /usr/' "$TMP/control"; then fail unsafe_control_path; fi
REQUEST="$WORK/overlay/.smartsafehub-recovery.request"
reset() {
    rm -rf "$WORK"
    mkdir -p "$WORK/overlay/upper/etc/dropbear" "$WORK/runtime"
    chmod 755 "$WORK/runtime"
    printf 'iptime,ax3000sm\n' > "$WORK/board"
    printf 'iptime,ax3000sm\000mediatek,mt7981\000' > "$WORK/compatible"
    printf '/dev/root /rom squashfs ro 0 0\n/dev/ubi0_2 /overlay ubifs rw 0 0\n' > "$WORK/mounts"
    printf 'root:$fixture:0:0:0:0:0:0:0\n' > "$WORK/shadow"
    : > "$WORK/trace"
    for rel in usr/share/smartsafehub/recovery-pilot-v1 usr/lib/smartsafehub/recovery-pilot.sh usr/libexec/smartsafehub-recovery lib/preinit/35_smartsafehub_recovery usr/sbin/dropbear usr/bin/dropbearkey usr/lib/smartsafehub/recovery-prepare.sh usr/lib/smartsafehub/recovery-restore.sh; do
        p="$WORK/live/$rel"; q="$WORK/rom$p"
        mkdir -p "$(dirname "$p")" "$(dirname "$q")"
        printf 'pilot-v1\n' > "$p"; chmod 755 "$p"; cp -p "$p" "$q"
    done
    FAULT=none; SSH_CONNECTION='192.168.1.100 1234 192.168.1.1 22'
    REMOTE_ADDR=192.168.1.100
    export FAULT SSH_CONNECTION REMOTE_ADDR
}
run() {
    code=0
    sh "$TMP/control" "$@" > "$WORK/out" 2> "$WORK/err" || code=$?
    [ "$code" != 98 ] || fail "unsafe mock invocation: $*"
}
error() {
    [ "$code" = 1 ] && grep -qx "RECOVERY_ERROR $1" "$WORK/err" || fail "expected $1 (exit=$code): $(cat "$WORK/err")"
}
no_reboot() { if grep -qx reboot "$WORK/trace"; then fail unexpected_reboot; fi; }
no_pending() { [ ! -e "$REQUEST" ] && [ ! -L "$REQUEST" ] || fail pending_request; }
clean() {
    [ ! -e "$WORK/runtime/recovery-control.lock" ] || fail leaked_lock
    [ -z "$(find "$WORK/overlay" -maxdepth 1 -name '.smartsafehub-recovery.*' ! -name '.smartsafehub-recovery.request' -print)" ] || fail leaked_temp
}
arm() { run arm "$SESSION" "$KEY" "$KEY"; }
no_armed() { [ ! -s "$WORK/out" ] || fail unexpected_armed; }
reset; arm
[ "$code" = 0 ] && grep -qx "RECOVERY_PILOT_ARMED session=$SESSION" "$WORK/out" || fail arm_success
[ -f "$REQUEST" ] && [ "$(sed -n '1p' "$REQUEST")" = 1 ] || fail schema1
clean
run arm "$OTHER" "$KEY" "$KEY"; error PENDING; clean
run cancel "$OTHER"; error SESSION; [ -f "$REQUEST" ] || fail wrong_cancel; clean
run cancel "$SESSION"; [ "$code" = 0 ] && grep -qx RECOVERY_PILOT_CANCELLED "$WORK/out" || fail cancel
no_pending; clean
for fault in mktemp write bad_temp rename sync_first final_read; do
    reset; FAULT="$fault"; arm; error STORE; no_reboot; no_pending; no_armed; clean
    case "$fault" in mktemp|write|bad_temp|rename) ! grep -qx sync "$WORK/trace" || fail premature_sync ;;
        sync_first|final_read) [ "$(cat "$WORK/trace")" = "$(printf 'mktemp\nrename\nsync\nremove\nsync')" ] || fail store_cleanup_order ;;
    esac
done
reset; FAULT=sync_all; arm; error STORE_AND_CANCEL; no_reboot; no_pending; no_armed; clean
reset; FAULT=cleanup_rm; arm; error STORE_AND_CANCEL; no_reboot; no_armed; clean
[ -f "$REQUEST" ] || fail ambiguous_cleanup_fixture
reset; FAULT=reboot; arm; error REBOOT; no_pending; clean
[ "$(cat "$WORK/trace")" = "$(printf 'mktemp\nrename\nsync\nreboot\nremove\nsync')" ] || fail reboot_cleanup_order
for fault in reboot_rm reboot_sync; do
    reset; FAULT="$fault"; arm; error REBOOT_AND_CANCEL; clean
    grep -qx reboot "$WORK/trace" || fail missing_reboot_attempt
    if [ "$fault" = reboot_rm ]; then [ -f "$REQUEST" ] || fail ambiguous_reboot_fixture; else no_pending; fi
done
# Real normal-entry gates use fixtures (no physical hardware).
reset; run arm-restore "$SESSION" "$KEY" "$KEY"; error ROM_UNSUPPORTED; no_reboot; no_pending; clean
reset; rm "$WORK/rom$WORK/live/usr/share/smartsafehub/recovery-pilot-v1"; arm; error ROM_UNSUPPORTED; no_reboot; no_pending
reset; printf 'iptime,ax3000se\n' > "$WORK/board"; arm; error ROM_UNSUPPORTED; no_reboot; no_pending
reset; printf 'iptime,ax3000se\000' > "$WORK/compatible"; arm; error ROM_UNSUPPORTED; no_reboot; no_pending
reset; FAULT=partial_compatible; arm; error ROM_UNSUPPORTED; no_reboot; no_pending; clean
reset; printf 'changed\n' >> "$WORK/live/usr/libexec/smartsafehub-recovery"; arm; error ROM_UNSUPPORTED; no_reboot; no_pending
# Automatic package updates reach Stable routers before new firmware. Exactly the
# released ROM files stay accepted; one changed byte or another old file does not.
released() {
    reset; export RELEASED=1
    for rel in usr/lib/smartsafehub/recovery-pilot.sh usr/libexec/smartsafehub-recovery lib/preinit/35_smartsafehub_recovery; do
        printf 'released %s\n' "${rel##*/}" > "$WORK/rom$WORK/live/$rel"
    done
}
released; arm
[ "$code" = 0 ] && grep -qx "RECOVERY_PILOT_ARMED session=$SESSION" "$WORK/out" || fail released_rom
clean
for rel in usr/lib/smartsafehub/recovery-pilot.sh usr/libexec/smartsafehub-recovery lib/preinit/35_smartsafehub_recovery; do
    released; printf 'x' >> "$WORK/rom$WORK/live/$rel"; arm; error ROM_UNSUPPORTED; no_reboot; no_pending
done
released; printf 'released smartsafehub-recovery\n' > "$WORK/rom$WORK/live/lib/preinit/35_smartsafehub_recovery"
arm; error ROM_UNSUPPORTED; no_reboot; no_pending
released; cp "$WORK/live/usr/libexec/smartsafehub-recovery" "$WORK/rom$WORK/live/usr/libexec/smartsafehub-recovery"
arm; error ROM_UNSUPPORTED; no_reboot; no_pending
unset RELEASED
reset; SSH_CONNECTION='192.168.1.101 1234 192.168.1.1 22'; arm; error LOCAL_SSH_REQUIRED; no_reboot; no_pending
reset; run expand build "$SESSION" 1; error ARGUMENTS; no_reboot; no_pending; clean
reset; run arm-failsafe build "$SESSION"; error ARGUMENTS; no_reboot; no_pending; clean
reset; run arm "$SESSION" "$KEY" "$OTHER"; error ARGUMENTS; no_reboot; no_pending; clean
reset; FAULT=geometry; arm; error UBI_LAYOUT; no_reboot; no_pending
reset; mkdir "$WORK/runtime/recovery-control.lock"; arm; error BUSY; no_reboot; no_pending
[ -d "$WORK/runtime/recovery-control.lock" ] || fail foreign_lock_removed
reset; p="$WORK/live/usr/share/smartsafehub/recovery-restore-v1"; q="$WORK/rom$p"
printf 'restore-v1\n' > "$p"; cp "$p" "$q"
run arm-restore "$SESSION" "$KEY" "$KEY"
[ "$code" = 0 ] && [ "$(sed -n '1p' "$REQUEST")" = 2 ] || fail schema2
clean
# Public-key lookup is read-only on a pilot-enabled ROM, even without SSH login.
reset; SSH_CONNECTION=''; run web-host-key
[ "$code" = 0 ] && [ "$(cat "$WORK/out")" = "$KEY" ] || fail web_key
[ ! -s "$WORK/trace" ] || fail web_key_mutation
no_pending; no_reboot; clean
run web-host-key extra; error LOCAL_SSH_REQUIRED; no_pending
arm; error LOCAL_SSH_REQUIRED; no_pending; no_reboot
reset; REMOTE_ADDR=192.168.1.101; run web-host-key; error LAN1_REQUIRED; no_pending; no_reboot
reset; FAULT=wrong_port; run web-host-key; error LAN1_REQUIRED; no_pending; no_reboot
arm; error LAN1_REQUIRED; no_pending; no_reboot
reset; rm "$WORK/rom$WORK/live/usr/share/smartsafehub/recovery-pilot-v1"; run web-host-key; error ROM_UNSUPPORTED; no_pending
# No generic LuCI RPC or user-facing key display remains.
RPC="$ROOT/root/usr/share/rpcd/ucode/smartsafehub.uc"
ACL="$ROOT/root/usr/share/rpcd/acl.d/luci-app-smartsafehub.json"
if grep -q recovery_host_key "$RPC" "$ACL" "$ROOT/frontend/src/pages/SettingsPage.tsx"; then fail old_key_rpc; fi
printf 'PASS: recovery arm/cancel, LAN1-only public-key lookup, ROM/model gates, store/rename/sync/reboot failures and cleanup uncertainty\n'
