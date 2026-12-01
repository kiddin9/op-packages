#!/bin/sh
# Run in the OpenWrt integration containers with util-linux flock installed.
set -eu

repo=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
probe=$(mktemp -d /tmp/carbon-opkg-lock.XXXXXX)
trap 'rm -rf "$probe"' EXIT HUP INT TERM
export CARBON_LOCK_TEST_DIR="$probe"
mkdir "$probe/bin" "$probe/state"

# Exercise the production wrapper with real flock and an external opkg stand-in.
# The stand-in holds a mock native lock long enough for concurrent calls to meet.
sed -n '/^opkg_call() (/,/^)/p' "$repo/root/usr/libexec/rpcd/luci.carbon_update" > "$probe/function.sh"
test -s "$probe/function.sh"
cat > "$probe/bin/opkg" <<'EOF'
#!/bin/sh
set -eu
# Emulators may reuse fd 7 for their own executable; check the lock identity.
if [ "$(readlink /proc/$$/fd/7 2>/dev/null || :)" = "$CARBON_LOCK_TEST_DIR/state/opkg.lock" ]; then
	echo 'opkg inherited the Carbon lock descriptor' >&2
	exit 1
fi
case "$1" in fail) exit 23 ;; esac
mkdir "$CARBON_LOCK_TEST_DIR/native-lock" 2>/dev/null || {
	echo 'concurrent opkg calls overlapped' >&2
	exit 1
}
trap 'rmdir "$CARBON_LOCK_TEST_DIR/native-lock"' EXIT
sleep 1
printf '%s\n' "$1" >> "$CARBON_LOCK_TEST_DIR/completed"
EOF
chmod 755 "$probe/bin/opkg"
export PATH="$probe/bin:$PATH"
cat > "$probe/call.sh" <<'EOF'
#!/bin/sh
state_dir="$CARBON_LOCK_TEST_DIR/state"
. "$CARBON_LOCK_TEST_DIR/function.sh"
opkg_call "$@"
EOF

pids=''
for call in 1 2 3; do
	sh "$probe/call.sh" "call-$call" &
	pids="$pids $!"
done
failed=0
for pid in $pids; do wait "$pid" || failed=1; done
[ "$failed" = 0 ] || { echo 'FAIL: opkg calls must be serialized' >&2; exit 1; }
[ "$(wc -l < "$probe/completed")" -eq 3 ]

result=0
sh "$probe/call.sh" fail || result=$?
[ "$result" -eq 23 ] || { echo "FAIL: opkg exit status changed to $result" >&2; exit 1; }
sh "$probe/call.sh" after-failure
[ "$(wc -l < "$probe/completed")" -eq 4 ]
echo 'opkg lock serialization and exit status OK'
