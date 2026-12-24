#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
set -eu

ROOT_DIR="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
COMMON_LIB="$ROOT_DIR/root/usr/lib/smartsafehub/common.sh"

fail() {
	printf 'FAIL: %s\n' "$*" >&2
	exit 1
}

[ -r "$COMMON_LIB" ] || fail 'SmartSafeHub 공통 shell library가 존재해야 합니다.'
sh -n "$COMMON_LIB" || fail '공통 shell library가 POSIX shell 문법 검사를 통과해야 합니다.'

# shellcheck disable=SC1090
. "$COMMON_LIB"
command -v json_escape >/dev/null 2>&1 || fail '공통 library가 json_escape 함수를 제공해야 합니다.'
command -v ascii_upper >/dev/null 2>&1 || fail '공통 library가 ascii_upper 함수를 제공해야 합니다.'
command -v ascii_lower >/dev/null 2>&1 || fail '공통 library가 ascii_lower 함수를 제공해야 합니다.'
command -v ssh_lock_acquire >/dev/null 2>&1 || fail '공통 library가 잠금 기능을 제공해야 합니다.'
command -v ssh_lock_release >/dev/null 2>&1 || fail '공통 library가 안전한 잠금 해제를 제공해야 합니다.'

[ "$(ascii_upper 'pro-Ultimate_1')" = 'PRO-ULTIMATE_1' ] || fail 'ascii_upper는 라이선스 토큰을 명시적 ASCII 매핑으로 대문자화해야 합니다.'
[ "$(ascii_lower 'PRO-Ultimate_1')" = 'pro-ultimate_1' ] || fail 'ascii_lower는 라이선스 토큰을 명시적 ASCII 매핑으로 소문자화해야 합니다.'

actual="$(json_escape "$(printf 'path\\name"value\r\nnext')")"
expected='path\\name\"value  next'
[ "$actual" = "$expected" ] || fail "json_escape 결과가 올바르지 않습니다: $actual"
[ -z "$(json_escape '')" ] || fail 'json_escape는 빈 문자열을 그대로 처리해야 합니다.'

# JSON string literals must not contain raw U+0001-U+001F control characters.
# TAB/ESC/VT/FF and the range boundaries must all become spaces, while
# printable ASCII, DEL and UTF-8 bytes stay untouched.
actual="$(json_escape "$(printf 'a\tb\033c\001d\037e\013f\014g')")"
[ "$actual" = 'a b c d e f g' ] || fail "json_escape가 제어 문자를 공백으로 바꿔야 합니다: $actual"
actual="$(json_escape "$(printf 'tab\t\\"q\177 한글 ~')")"
expected="$(printf 'tab \\\\\\"q\177 한글 ~')"
[ "$actual" = "$expected" ] || fail "json_escape가 제어 문자 정규화 후 이스케이프를 유지해야 합니다: $actual"
if printf '%s' "$(json_escape "$(printf 'x\001\002\003\004\005\006\007\010\t\016\017\020\021\022\023\024\025\026\027\030\031\032\033\034\035\036\037y')")" | LC_ALL=C grep -q "$(printf '[\001-\037]')"; then
	fail 'json_escape 결과에 JSON 금지 제어 문자가 남아 있으면 안 됩니다.'
fi

# The actual reader may return plausible partial output and then fail.
# Never trust that output or leak transient open/read errors to package hooks.
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT HUP INT TERM
printf 'first\nsecond\n' > "$TMP/input"
[ "$(ssh_read_complete "$TMP/input" cat)" = "$(cat "$TMP/input")" ] || fail 'complete read changed output'
partial_reader() { printf 'valid-looking output'; printf 'read error\n' >&2; return 1; }
if ssh_read_complete "$TMP/input" partial_reader > "$TMP/out" 2> "$TMP/err"; then
	fail 'partial failed read returned success'
fi
[ ! -s "$TMP/out" ] && [ ! -s "$TMP/err" ] || fail 'partial failed read leaked output'
if ssh_read_complete "$TMP/disappeared" cat > "$TMP/out" 2> "$TMP/err"; then
	fail 'disappeared file returned success'
fi
[ ! -s "$TMP/out" ] && [ ! -s "$TMP/err" ] || fail 'disappeared file leaked diagnostics'
: > "$TMP/empty"
ssh_read_complete "$TMP/empty" cat > "$TMP/out" || fail 'empty successful read must remain distinct from failure'
[ ! -s "$TMP/out" ] || fail 'empty read produced output'

for file in \
	root/usr/libexec/smartsafehub-events \
	root/usr/libexec/smartsafehub-updater \
	root/usr/libexec/smartsafehub-firmware \
	root/usr/libexec/smartsafehub-health \
	root/usr/libexec/smartsafehub-device \
	root/usr/libexec/smartsafehub-activity-sync; do
	path="$ROOT_DIR/$file"
	grep -Fq '../lib/smartsafehub/common.sh' "$path" || fail "$file 이 공통 shell library를 사용해야 합니다."
	grep -Fq '. "$COMMON_LIB"' "$path" || fail "$file 이 공통 shell library를 source해야 합니다."
	if grep -Eq '^json_escape\(\)[[:space:]]*\{' "$path"; then
		fail "$file 에 json_escape 중복 구현이 남아 있으면 안 됩니다."
	fi
done

printf 'PASS: shared SmartSafeHub shell helpers and consumers are valid\n'
