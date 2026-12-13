#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
set -eu

ROOT_DIR="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
CHECKER="$ROOT_DIR/tools/check_openwrt_commands.py"
POLICY="$ROOT_DIR/tools/openwrt-25.12-commands.txt"
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

# Never silently enlarge the allowlist to hide a build failure. These applets
# are specifically disabled by OpenWrt 25.12 stock BusyBox configuration.
for applet in od xxd realpath stat wget timeout; do
    if grep -Eq "^${applet}$" "$POLICY"; then
        fail "$applet must not be listed as an OpenWrt 25.12 default command"
    fi
done
for applet in dd sha256sum hexdump cmp nslookup; do
    grep -Eq "^${applet}$" "$POLICY" || fail "missing default BusyBox applet: $applet"
done

python3 "$CHECKER" >/dev/null || fail 'current router sources violate the OpenWrt 25.12 command policy'

# ShellSpec checks real router sources on every run. CI separately executes the
# slower mutation suite once, before installing dependencies.
case "${1:-}" in
    '') printf 'PASS: OpenWrt 25.12 BusyBox and performance source audit\n'; exit 0 ;;
    --self-test) ;;
    *) fail "unknown test mode: $1" ;;
esac
[ "$#" -le 1 ] || fail 'too many test arguments'
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT INT TERM

mkdir -p "$TMP/root/usr/libexec" "$TMP/root/etc/init.d"
FILE="$TMP/root/usr/libexec/smartsafehub-fixture"

check_allowed() {
    python3 "$CHECKER" --root "$TMP" >"$TMP/out" 2>"$TMP/err" || \
        fail "supported commands or quoted shell data were rejected: $(cat "$TMP/err")"
}
check_blocked() {
    applet="$1"
    if python3 "$CHECKER" --root "$TMP" >"$TMP/out" 2>"$TMP/err"; then
        fail "unsupported command $applet escaped the audit"
    fi
    grep -E "unsupported command: ${applet}|unsupported command default: [A-Z_]+=${applet}" "$TMP/err" >/dev/null || \
        fail "failed for the wrong reason (expected $applet): $(cat "$TMP/err")"
}

cat > "$FILE" <<'EOF'
#!/bin/sh
# od -An -tx1 must be ignored: comment, not a command
printf '%s\n' 'od -An -tx1' "xxd and curl are ordinary text"
dd if=/dev/urandom bs=8 count=1 2>/dev/null | sha256sum
awk 'BEGIN { print "xxd is a literal" }'
EOF
check_allowed

# A POSIX function with a nested subshell keeps temporary variables isolated
# while remaining visible as a shell function to the OpenWrt command audit.
# This catches the status-parser regression where the audit previously read a
# `name() (` function declaration as an unsupported external command.
cat > "$FILE" <<'EOF'
#!/bin/sh
count=7
parse_catalog() {
    (
        count=12
        printf '%s\n' "$count" > /dev/null
    )
}
parse_catalog
[ "$count" -eq 7 ]
EOF
check_allowed
sh "$FILE" || fail 'subshell helper changed the caller variables'

# POSIX also permits a subshell directly as the function body. Recognize
# both local calls and functions imported from another shipped shell file.
mkdir -p "$TMP/root/usr/lib/smartsafehub"
HELPER="$TMP/root/usr/lib/smartsafehub/recovery-fixture.sh"
cat > "$HELPER" <<'EOF'
#!/bin/sh
fixture_snapshot() (
    count=12
    printf '%s\n' "$count"
)
EOF
cat > "$FILE" <<'EOF'
#!/bin/sh
count=7
local_snapshot() (
    count=9
    printf '%s\n' "$count"
)
. /usr/lib/smartsafehub/recovery-fixture.sh
[ "$(local_snapshot)" = 9 ]
[ "$(fixture_snapshot)" = 12 ]
[ "$count" -eq 7 ]
EOF
check_allowed
# Execute the fixture without requiring the production absolute source path.
sed "s|/usr/lib/smartsafehub/recovery-fixture.sh|$HELPER|" "$FILE" > "$TMP/run.sh"
sh -e "$TMP/run.sh" || fail 'direct subshell function changed caller state'

# Recognizing a function must not exempt unsupported commands in its body.
cat > "$HELPER" <<'EOF'
#!/bin/sh
fixture_snapshot() (
    od -An -tx1 /dev/urandom
)
EOF
check_blocked od
rm "$HELPER"
# Remove the sourced call before subsequent independent mutation cases.
cat > "$FILE" <<'EOF'
#!/bin/sh
printf '%s\n' ok
EOF

cat >> "$FILE" <<'EOF'
od -An -tx1 /dev/urandom
EOF
check_blocked od

cat > "$FILE" <<'EOF'
#!/bin/sh
value="$(xxd /dev/urandom)"
EOF
check_blocked xxd

cat > "$FILE" <<'EOF'
#!/bin/sh
sha256sum /dev/null | base64
EOF
check_blocked base64

cat > "$FILE" <<'EOF'
#!/bin/sh
command -v od >/dev/null || :
EOF
check_blocked od

cat > "$FILE" <<'EOF'
#!/bin/sh
if [ -e /dev/null ]; then python3 --version; fi
EOF
check_blocked python3

# Reject indirect executable defaults as well; this catches a common pattern
# used for configurable commands on production routers.
cat > "$FILE" <<'EOF'
#!/bin/sh
OD_BIN="${SMARTSAFEHUB_TEST_OD_BIN:-od}"
"$OD_BIN" -An -tx1 /dev/urandom
EOF
check_blocked od

# Commands must be audited in init.d and the other shipped shell entry points,
# not only in /usr/libexec.
cat > "$FILE" <<'EOF'
#!/bin/sh
printf 'ok\n'
EOF
cat > "$TMP/root/etc/init.d/smartsafehub-fixture" <<'EOF'
#!/bin/sh /etc/rc.common
xxd /dev/urandom
EOF
check_blocked xxd
rm "$TMP/root/etc/init.d/smartsafehub-fixture"

# A sourced Preinit entry must be audited too, without adding stat to stock BusyBox.
mkdir -p "$TMP/root/lib/preinit"
cat > "$TMP/root/lib/preinit/35-fixture" <<'EOF'
#!/bin/sh
stat /tmp
EOF
check_blocked stat
cat > "$TMP/root/lib/preinit/35-fixture" <<'EOF'
#!/bin/sh
fixture() { ls -ldn /tmp; }
boot_hook_add preinit_main fixture
EOF
check_allowed
rm "$TMP/root/lib/preinit/35-fixture"

# curl is guaranteed by LUCI_DEPENDS. The shared HTTP helper enforces
# no-redirect and TLS policy (verified by test-http-transport.sh).
grep -Eq '^curl$' "$POLICY" || fail 'curl must be in the required package command policy'
cat > "$FILE" <<'EOF'
#!/bin/sh
curl --version >/dev/null
EOF
check_allowed

cat > "$TMP/root/usr/libexec/smartsafehub-bad-interpreter" <<'EOF'
#!/bin/bash
echo hello
EOF
if python3 "$CHECKER" --root "$TMP" >"$TMP/out" 2>"$TMP/err"; then
    fail 'bash interpreter escaped the audit'
fi
grep -F 'unsupported interpreter' "$TMP/err" >/dev/null || \
    fail 'bash interpreter was not identified correctly'
rm "$TMP/root/usr/libexec/smartsafehub-bad-interpreter"

# Performance mutations use the SAME checker/CI entry point as the BusyBox
# applet audit. A newly added high-cost router command must fail at build time.
check_slow() {
    label="$1"
    if python3 "$CHECKER" --root "$TMP" >"$TMP/out" 2>"$TMP/err"; then
        fail "high-cost router operation escaped the audit: $label"
    fi
    grep -F 'performance risk:' "$TMP/err" >/dev/null || \
        fail "failed for an unrelated reason ($label): $(cat "$TMP/err")"
}

cat > "$FILE" <<'EOF'
#!/bin/sh
# Quoted strings and heredoc content do not execute high-cost commands.
printf '%s\n' 'find /' 'grep -R /' 'while true; do :; done'
cat <<'DATA'
find / -type f
grep -R word /tmp
while true; do echo spin; done
DATA
find /etc/config -maxdepth 1 -type f
while :; do
    [ -r /tmp/done ] && break
    sleep 1
done
EOF
check_allowed

cat > "$FILE" <<'EOF'
#!/bin/sh
find / -type f
EOF
check_slow 'unbounded find /'

cat > "$FILE" <<'EOF'
#!/bin/sh
find "/" -type f
EOF
check_slow 'quoted root scan'

cat > "$FILE" <<'EOF'
#!/bin/sh
LC_ALL=C grep -Rn 'password' /etc
EOF
check_slow 'recursive grep through env prefix'

cat > "$FILE" <<'EOF'
#!/bin/sh
if grep --recursive 'key' /tmp/config; then echo found; fi
EOF
check_slow 'recursive grep long option'

cat > "$FILE" <<'EOF'
#!/bin/sh
du -a /tmp
EOF
check_slow 'per-file du traversal'

cat > "$FILE" <<'EOF'
#!/bin/sh
ls -lR /tmp
EOF
check_slow 'recursive ls'

cat > "$FILE" <<'EOF'
#!/bin/sh
dd if=/dev/urandom bs=1024 of=/tmp/random
EOF
check_slow 'unbounded random read'

cat > "$FILE" <<'EOF'
#!/bin/sh
printf 'x\n' | xargs -P 0 echo
EOF
check_slow 'unbounded xargs parallelism'

cat > "$FILE" <<'EOF'
#!/bin/sh
sleep 0
EOF
check_slow 'zero-delay sleep'

cat > "$FILE" <<'EOF'
#!/bin/sh
while true; do
  echo spin
  :
done
EOF
check_slow 'infinite loop without sleep/break'

cat > "$FILE" <<'EOF'
#!/bin/sh
while true; do printf '%s\n' busy; done
EOF
check_slow 'inline infinite loop without delay'

# A finite, explicitly bounded batch and a throttled daemon are legitimate.
cat > "$FILE" <<'EOF'
#!/bin/sh
dd if=/dev/urandom bs=8 count=1 2>/dev/null | sha256sum
du -s /tmp/smartsafehub
find /etc/smartsafehub -maxdepth 1 -type f
n=0
while :; do
    n=$((n + 1))
    [ "$n" -le 32 ] || break
done
while true; do
    echo periodic
    sleep "$TICK_S"
done
EOF
check_allowed

printf 'PASS: OpenWrt 25.12 BusyBox and performance command audit (mutation tests)\n'
