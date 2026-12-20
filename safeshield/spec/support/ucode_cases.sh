#!/bin/sh
# shellcheck shell=sh

ss_case_ucode() (
	set -eu
	MODULE_DIR="$SS_SPEC_ROOT/files/usr/share/rpcd/ucode/safeshield"
	ENTRY="$SS_SPEC_ROOT/files/usr/share/rpcd/ucode/safeshield.uc"
	STATUS_STORE="$SS_SPEC_ROOT/files/usr/lib/safeshield/status-store.uc"
	UCODE_BIN="${UCODE:-ucode}"
	if ! command -v "$UCODE_BIN" >/dev/null 2>&1; then
		[ "${REQUIRE_UCODE:-0}" != '1' ]
		return 0
	fi
	TMPDIR="$(ss_spec_tmpdir)"
	trap 'rm -rf "$TMPDIR"' EXIT HUP INT TERM
	compile_ucode() {
		file="$1"
		output="$TMPDIR/$(basename -- "$file").ucb"
		"$UCODE_BIN" -c -o "$output" "$file" >/dev/null
	}
	compile_ucode "$ENTRY"
	compile_ucode "$STATUS_STORE"
	PROJECT="$SS_SPEC_ROOT/files/usr/libexec/safeshield-statistics-project"
	compile_ucode "$PROJECT"
	NEXT="$SS_SPEC_ROOT/files/usr/libexec/safeshield-privacy-next"
	compile_ucode "$NEXT"
	printf '%s\n' '[{"consent_epoch":1800000001},{"consent_epoch":1800000002}]' >"$TMPDIR/events.json"
	"$UCODE_BIN" "$NEXT" "$TMPDIR/events.json" 1800000001 | grep -Fq '1800000002'
	if "$UCODE_BIN" "$NEXT" "$TMPDIR/events.json" 1800000002 >/dev/null; then return 1; fi
	cat >"$TMPDIR/raw-statistics.json" <<'EOF_STATISTICS'
{"schema":{"name":"safeshield.statistics","version":3},"generation_id":"generation-privacy","snapshot_seq":7,"updated_at":1800007200,"retention_hours":168,"source":{"available":true,"instance_id":"private-instance"},"hourly":[{"bucket_start":1800000000,"queries":50,"blocked":10},{"bucket_start":1800003600,"queries":20,"blocked":3,"hostname":"private-host"},{"bucket_start":1800007200,"queries":10,"blocked":2}],"devices":[{"id":"aa:bb:cc:dd:ee:ff","identified":true,"mac":"aa:bb:cc:dd:ee:ff","ip":"192.168.1.2","hostname":"Benjamins-MBP","identities":[{"type":"dhcpv6_duid","value":"private-duid"}],"hourly":[{"bucket_start":1800000000,"queries":4,"blocked":1},{"bucket_start":1800003600,"queries":5,"blocked":1}]}]}
EOF_STATISTICS
	out="$("$UCODE_BIN" "$PROJECT" "$TMPDIR/raw-statistics.json" 1800000001 '{}' 0 1800000002)"
	printf '%s\n' "$out" >"$TMPDIR/projected.json"
	# Validate the complete projection, including nested keys and recalculated sums.
	"$UCODE_BIN" "$SS_SPEC_ROOT/tests/ucode/test_statistics_project.uc" "$TMPDIR/projected.json" >/dev/null
	GRANTS='{"aa:bb:cc:dd:ee:ff":"11111111-1111-4111-8111-111111111111"}'
	for names in 0 1; do
		"$UCODE_BIN" "$PROJECT" "$TMPDIR/raw-statistics.json" 1800000001 "$GRANTS" "$names" 1800000002 >"$TMPDIR/private.json"
		"$UCODE_BIN" "$SS_SPEC_ROOT/tests/ucode/test_private_statistics_project.uc" "$TMPDIR/private.json" "$names"
	done
	cat >"$TMPDIR/leases" <<'EOF_LEASES'
0 aa:bb:cc:dd:ee:ff 192.168.1.2 Benjamins-MBP private-dhcp-id
0 aa:bb:cc:dd:ee:11 192.168.1.3 Unapproved private-dhcp-id
0 aa:bb:cc:dd:ee:22 192.168.1.4 shelly-083af2d1329c private-dhcp-id
1 aa:bb:cc:dd:ee:33 192.168.1.5 Expired private-dhcp-id
EOF_LEASES
	NAME_GRANTS='{"aa:bb:cc:dd:ee:ff":"11111111-1111-4111-8111-111111111111","aa:bb:cc:dd:ee:22":"22222222-2222-4222-8222-222222222222","aa:bb:cc:dd:ee:33":"33333333-3333-4333-8333-333333333333"}'
	"$UCODE_BIN" "$PROJECT" names "$TMPDIR/leases" "$NAME_GRANTS" 1800000002 11111111-1111-4111-8111-111111111111 >"$TMPDIR/names.json" || return 1
	"$UCODE_BIN" "$SS_SPEC_ROOT/tests/ucode/test_private_names.uc" "$TMPDIR/names.json" || return 1
	# No approved leases must return the normal no-work status without output.
	rc=0
	"$UCODE_BIN" "$PROJECT" names "$TMPDIR/leases" '{}' 1800000002 11111111-1111-4111-8111-111111111111 >"$TMPDIR/no-names.json" || rc=$?
	[ "$rc" -eq 2 ] || return 1
	[ ! -s "$TMPDIR/no-names.json" ] || return 1
	if "$UCODE_BIN" "$PROJECT" "$TMPDIR/raw-statistics.json" 1800007201 '{}' 0 1800007202 >/dev/null 2>&1; then
		return 1
	fi
	if "$UCODE_BIN" "$PROJECT" "$TMPDIR/raw-statistics.json" 0 '{}' 0 1800000002 >/dev/null 2>&1; then
		return 1
	fi
	for file in "$MODULE_DIR"/*.uc; do
		compile_ucode "$file"
	done
	run_ucode_test() {
		name="$1"
		mock_dir="$SS_SPEC_ROOT/tests/ucode/mocks/$name"
		test_file="$SS_SPEC_ROOT/tests/ucode/test_$name.uc"
		test_tmp="$TMPDIR/$name"
		test_modules="$TMPDIR/modules/$name"
		mkdir -p "$test_tmp" "$test_modules"
		cp "$MODULE_DIR/$name.uc" "$test_modules/$name.uc"
		cp "$mock_dir"/*.uc "$test_modules/"
		"$UCODE_BIN" -L "$test_modules" -D "TEST_TMP=\"$test_tmp\"" "$test_file" >/dev/null
	}
	for name in core config refresh rules statistics status runtime; do
		run_ucode_test "$name"
	done

	status_file="$TMPDIR/status-store.json"
	printf '%s\n' 'not-json' >"$status_file"
	out="$("$UCODE_BIN" "$STATUS_STORE" "$status_file" dump)"
	printf '%s\n' "$out" | grep -F '"data":{}' >/dev/null
	printf '%s\n' "$out" | grep -F '"warnings":[]' >/dev/null
	printf '%s\n' "$out" | grep -F '"errors":[]' >/dev/null

	out="$("$UCODE_BIN" "$STATUS_STORE" "$status_file" set stage running)"
	printf '%s\n' "$out" >"$status_file"
	printf '%s\n' "$out" | grep -F '"stage":"running"' >/dev/null
	# One invocation must update every pair without dropping existing status.
	out="$("$UCODE_BIN" "$STATUS_STORE" "$status_file" set_many status ready stage 'done' count 0 optional '')"
	printf '%s\n' "$out" >"$status_file"
	printf '%s\n' "$out" | grep -F '"status":"ready"' >/dev/null
	printf '%s\n' "$out" | grep -F '"stage":"done"' >/dev/null
	printf '%s\n' "$out" | grep -F '"count":"0"' >/dev/null
	printf '%s\n' "$out" | grep -F '"optional":""' >/dev/null
	printf '%s\n' "$out" | grep -F '"stage":"running"' >/dev/null && return 1
	# Reject malformed pair lists, never serialize partial changes.
	if "$UCODE_BIN" "$STATUS_STORE" "$status_file" set_many incomplete >/dev/null 2>&1; then
		return 1
	fi
	if "$UCODE_BIN" "$STATUS_STORE" "$status_file" set_many '' value >/dev/null 2>&1; then
		return 1
	fi
	out="$("$UCODE_BIN" "$STATUS_STORE" "$status_file" add_warning dnsmasq_warning)"
	printf '%s\n' "$out" >"$status_file"
	printf '%s\n' "$out" | grep -F '"code":"dnsmasq_warning"' >/dev/null
	out="$("$UCODE_BIN" "$STATUS_STORE" "$status_file" add_error artifact_download_failed)"
	printf '%s\n' "$out" >"$status_file"
	printf '%s\n' "$out" | grep -F '"code":"artifact_download_failed"' >/dev/null
	out="$("$UCODE_BIN" "$STATUS_STORE" "$status_file" clear_messages)"
	printf '%s\n' "$out" | grep -F '"warnings":[]' >/dev/null
	printf '%s\n' "$out" | grep -F '"errors":[]' >/dev/null
	out="$("$UCODE_BIN" "$STATUS_STORE" "$status_file" reset)"
	printf '%s\n' "$out" | grep -F '"data":{}' >/dev/null
	if "$UCODE_BIN" "$STATUS_STORE" "$status_file" set >/dev/null 2>&1; then
		return 1
	fi
	if "$UCODE_BIN" "$STATUS_STORE" "$status_file" unknown >/dev/null 2>&1; then
		return 1
	fi
)
