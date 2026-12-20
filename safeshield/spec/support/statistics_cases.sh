#!/bin/sh
# shellcheck shell=sh

ss_statistics_awk() {
	case " $* " in
		*" generation_seed="*) ;;
		*) set -- -v generation_seed=fixture-generation "$@" ;;
	esac
	awk "$@" \
		-f "$SS_SPEC_ROOT/files/usr/lib/safeshield/statistics/00-common.awk" \
		-f "$SS_SPEC_ROOT/files/usr/lib/safeshield/statistics/10-recovery.awk" \
		-f "$SS_SPEC_ROOT/files/usr/lib/safeshield/statistics/20-identity.awk" \
		-f "$SS_SPEC_ROOT/files/usr/lib/safeshield/statistics/30-aggregate.awk" \
		-f "$SS_SPEC_ROOT/files/usr/lib/safeshield/statistics/40-persistence.awk" \
		-f "$SS_SPEC_ROOT/files/usr/lib/safeshield/statistics/50-output.awk" \
		-f "$SS_SPEC_ROOT/files/usr/lib/safeshield/statistics/90-main.awk"
}

ss_case_statistics() (
	set -eu
	TMP="$(ss_spec_tmpdir)"
	trap 'rm -rf "$TMP"' EXIT HUP INT TERM
	# shellcheck disable=SC1091
	. "$SS_SPEC_ROOT/files/usr/lib/safeshield/statistics.sh"

	ss_spec_assert_eq "$(ss_statistics_effective_snapshot_interval 60)" '60'
	ss_spec_assert_eq "$(ss_statistics_effective_snapshot_interval 120)" '120'
	ss_statistics_persistence_enabled
	SS_IDENTITY_PROFILE='gl_mt300n_v2'
	export SS_IDENTITY_PROFILE
	ss_spec_assert_eq "$(ss_statistics_effective_snapshot_interval 60)" '300'
	ss_spec_assert_eq "$(ss_statistics_effective_snapshot_interval 120)" '120'
	! ss_statistics_persistence_enabled
	SS_IDENTITY_PROFILE=''
	export SS_IDENTITY_PROFILE
	ss_statistics_persistence_enabled

	STATE="$TMP/state.tsv"
	JSON="$TMP/statistics.json"
	FIXTURE="$TMP/poll.tsv"
	LEASES="$TMP/dhcp.leases"
	cat >"$LEASES" <<'LEASES'
1788000000 aa:bb:cc:dd:ee:ff 192.168.1.20 iphone *
1788000000 11:22:33:44:55:66 192.168.1.30 laptop *
LEASES
	cat >"$FIXTURE" <<'DATA'
daemon.info dnsmasq[1]: query[A] ads.example from 192.168.1.20
daemon.info dnsmasq[1]: 11 192.168.1.20/50001 config ads.example is 0.0.0.0
snapshot	fixture	udp	128	0	0	0	0	0
commit
snapshot	fixture	udp	128	2	0	0	3	2
client	192.168.1.10	1	0
client	192.168.1.20	2	2
commit
DATA
	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v lease_file="$LEASES" \
		-v fixed_now=1787950800 \
		<"$FIXTURE"
	ss_spec_assert_eq "$(awk -F '\t' '$1 == "meta" { print $4 " " $5 }' "$STATE")" '3 2'
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":3,"blocked":2}'
	! grep -F 'ads.example' "$STATE" "$JSON" >/dev/null
	ss_spec_assert_file_contains "$JSON" '"id":"aa:bb:cc:dd:ee:ff","mac":"aa:bb:cc:dd:ee:ff","ip":"192.168.1.20","hostname":"iphone","identified":true,"queries":2,"blocked":2'
	ss_spec_assert_file_contains "$JSON" '"id":"unknown","mac":"","ip":"","hostname":"Unknown devices","identified":false,"queries":1,"blocked":0'

	cat >"$FIXTURE" <<'DATA'
snapshot	fixture	udp	128	3	0	0	4	2
client	192.168.1.10	1	0
client	192.168.1.20	2	2
client	192.168.1.30	1	0
commit
DATA
	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v lease_file="$LEASES" \
		-v fixed_now=1787954400 \
		<"$FIXTURE"
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":4,"blocked":2}'
	ss_spec_assert_file_contains "$JSON" '"id":"11:22:33:44:55:66","mac":"11:22:33:44:55:66","ip":"192.168.1.30","hostname":"laptop","identified":true,"queries":1,"blocked":0'
	ss_spec_assert_eq "$(grep -c '^bucket' "$STATE")" '2'

	MIGRATE_STATE="$TMP/migrate-state.tsv"
	MIGRATE_JSON="$TMP/migrate-statistics.json"
	MIGRATE_LEASES="$TMP/migrate-dhcp.leases"
	MIGRATE_LOG="$TMP/migrate.log"
	: >"$MIGRATE_LEASES"
	cat >"$MIGRATE_LOG" <<'DATA'
snapshot	fixture	udp	128	0	0	0	0	0
commit
snapshot	fixture	udp	128	1	0	0	1	0
client	192.168.1.40	1	0
commit
DATA
	ss_statistics_awk -v state_file="$MIGRATE_STATE" -v json_file="$MIGRATE_JSON" -v lease_file="$MIGRATE_LEASES" -v snapshot_interval=60 -v retention_hours=168 -v fixed_now=1787958000 <"$MIGRATE_LOG"
	printf '%s\n' '1788000000 de:ad:be:ef:00:01 192.168.1.40 tablet *' >"$MIGRATE_LEASES"
	cat >"$MIGRATE_LOG" <<'DATA'
snapshot	fixture	udp	128	1	0	0	2	0
client	192.168.1.40	2	0
commit
DATA
	ss_statistics_awk -v state_file="$MIGRATE_STATE" -v json_file="$MIGRATE_JSON" -v lease_file="$MIGRATE_LEASES" -v snapshot_interval=60 -v retention_hours=168 -v fixed_now=1787958061 <"$MIGRATE_LOG"
	ss_spec_assert_file_contains "$MIGRATE_JSON" '"id":"de:ad:be:ef:00:01","mac":"de:ad:be:ef:00:01","ip":"192.168.1.40","hostname":"tablet","identified":true,"queries":2,"blocked":0'
	! grep -F '"id":"ip:192.168.1.40"' "$MIGRATE_JSON" >/dev/null

	ARP_STATE="$TMP/arp-state.tsv"
	ARP_JSON="$TMP/arp-statistics.json"
	ARP_LEASES="$TMP/arp-dhcp.leases"
	ARP_TABLE="$TMP/arp-table"
	ARP_LOG="$TMP/arp.log"
	: >"$ARP_LEASES"
	: >"$ARP_LOG"
	cat >"$ARP_TABLE" <<'ARP'
IP address       HW type     Flags       HW address            Mask     Device
192.168.1.50     0x1         0x2         de:ad:be:ef:00:02     *        br-lan
ARP
	cat >"$ARP_STATE" <<'STATE'
meta	1787950800	1787954400	6	2	0	0	2	1787954400
device	ip:192.168.1.50	*	192.168.1.50	*	4	1
device	de:ad:be:ef:00:02	de:ad:be:ef:00:02	192.168.1.50	workstation	2	1
device_bucket	ip:192.168.1.50	1787950800	2	1
device_bucket	ip:192.168.1.50	1787954400	2	0
device_bucket	de:ad:be:ef:00:02	1787950800	1	0
device_bucket	de:ad:be:ef:00:02	1787954400	1	1
bucket	1787950800	3	1
bucket	1787954400	3	1
STATE
	ss_statistics_awk -v state_file="$ARP_STATE" -v json_file="$ARP_JSON" -v lease_file="$ARP_LEASES" -v arp_file="$ARP_TABLE" -v snapshot_interval=60 -v retention_hours=168 -v fixed_now=1787954400 <"$ARP_LOG"
	ss_spec_assert_file_contains "$ARP_JSON" '"id":"de:ad:be:ef:00:02","mac":"de:ad:be:ef:00:02","ip":"192.168.1.50","hostname":"workstation","identified":true,"queries":6,"blocked":2'
	! grep -F '"id":"ip:192.168.1.50"' "$ARP_JSON" >/dev/null
	! grep -F "$(printf 'device_bucket\tip:192.168.1.50\t')" "$ARP_STATE" >/dev/null

	DIRTY_STATE="$TMP/dirty-state.tsv"
	DIRTY_JSON="$TMP/dirty-statistics.json"
	DIRTY_LOG="$TMP/dirty.log"
	MV_COUNT_FILE="$TMP/mv-count"
	FAKE_BIN="$TMP/fake-bin"
	REAL_MV="$(command -v mv)"
	mkdir -p "$FAKE_BIN"
	cat >"$FAKE_BIN/mv" <<'EOF_MV'
#!/bin/sh
printf '%s\n' '1' >>"$MV_COUNT_FILE"
exec "$REAL_MV" "$@"
EOF_MV
	chmod 755 "$FAKE_BIN/mv"
	: >"$DIRTY_LOG"
	: >"$MV_COUNT_FILE"
	PATH="$FAKE_BIN:$PATH" MV_COUNT_FILE="$MV_COUNT_FILE" REAL_MV="$REAL_MV" \
		ss_statistics_awk \
		-v state_file="$DIRTY_STATE" \
		-v json_file="$DIRTY_JSON" \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v fixed_now=1787954400 \
		<"$DIRTY_LOG"
	ss_spec_assert_eq "$(wc -l <"$MV_COUNT_FILE" | tr -d '[:space:]')" '2'
)

ss_case_statistics_ubus_source() (
	set -eu
	TMP="$(ss_spec_tmpdir)"
	trap 'rm -rf "$TMP"' EXIT HUP INT TERM
	STATE="$TMP/state.tsv"
	JSON="$TMP/statistics.json"
	LEASES="$TMP/dhcp.leases"
	INPUT="$TMP/source.tsv"
	printf '%s\n' '1788000000 aa:bb:cc:dd:ee:ff 192.168.1.20 iphone *' >"$LEASES"

	cat >"$INPUT" <<'DATA'
snapshot	epoch-1	udp	128	2	0	0	10	2
client	192.168.1.20	6	2
client	127.0.0.1	1	0
commit
DATA
	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v lease_file="$LEASES" \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v fixed_now=1787950800 \
		<"$INPUT"
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":0,"blocked":0}'
	ss_spec_assert_file_contains "$JSON" '"source":{"backend":"dnsmasq_ubus","available":true,"instance_id":"epoch-1","transport_scope":"udp","client_capacity":128,"tracked_clients":2,"untracked_queries":0,"untracked_blocked":0'
	ss_spec_assert_file_contains "$STATE" "$(printf 'source	epoch-1	udp	128	2	0	10	2')"

	cat >"$INPUT" <<'DATA'
snapshot	epoch-1	udp	128	2	1	1	14	3
client	192.168.1.20	9	3
client	127.0.0.1	2	0
commit
DATA
	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v lease_file="$LEASES" \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v fixed_now=1787950860 \
		<"$INPUT"
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":3,"blocked":1}'
	ss_spec_assert_file_contains "$JSON" '"id":"aa:bb:cc:dd:ee:ff","mac":"aa:bb:cc:dd:ee:ff","ip":"192.168.1.20","hostname":"iphone","identified":true,"queries":3,"blocked":1'
	! grep -F '"ip":"127.0.0.1"' "$JSON" >/dev/null
	ss_spec_assert_file_contains "$JSON" '"untracked_queries":1,"untracked_blocked":1'

	cat >"$INPUT" <<'DATA'
snapshot	epoch-2	udp	128	1	0	0	2	1
client	192.168.1.20	2	1
commit
DATA
	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v lease_file="$LEASES" \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v fixed_now=1787950920 \
		<"$INPUT"
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":5,"blocked":2}'
	ss_spec_assert_file_contains "$JSON" '"instance_id":"epoch-2"'
	ss_spec_assert_file_contains "$JSON" '"queries":5,"blocked":2'

	REBASELINE="$TMP/rebaseline"
	: >"$REBASELINE"
	cat >"$INPUT" <<'DATA'
snapshot	epoch-2	udp	128	1	0	0	50	10
client	192.168.1.20	50	10
commit
DATA
	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v lease_file="$LEASES" \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v force_rebaseline=1 \
		-v rebaseline_file="$REBASELINE" \
		-v fixed_now=1787950950 \
		<"$INPUT"
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":5,"blocked":2}'
	[ ! -e "$REBASELINE" ]

	cat >"$INPUT" <<'DATA'
snapshot	epoch-2	udp	128	1	0	0	53	11
client	192.168.1.20	53	11
commit
DATA
	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v lease_file="$LEASES" \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v fixed_now=1787950970 \
		<"$INPUT"
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":8,"blocked":3}'

	printf '%s\n' 'error	dnsmasq_ubus_poll_failed' >"$INPUT"
	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v lease_file="$LEASES" \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v fixed_now=1787950980 \
		<"$INPUT"
	ss_spec_assert_file_contains "$JSON" '"source":{"backend":"dnsmasq_ubus","available":false,"instance_id":"epoch-2"'
	ss_spec_assert_file_contains "$JSON" '"poll_error_count":1'
)

# Exercise the collector's explicit rejection path even on awk without systime().
# Keep stderr visible to ShellSpec and reject unexpected interpreter exit codes.
ss_statistics_expect_invalid_config() (
	rc=0
	ss_statistics_awk -v fixed_now=1787961600 "$@" </dev/null || rc=$?
	ss_spec_assert_eq "$rc" '1'
)

ss_case_statistics_persistence() (
	set -eu
	TMP="$(ss_spec_tmpdir)"
	trap 'rm -rf "$TMP"' EXIT HUP INT TERM
	STATE="$TMP/state.tsv"
	JSON="$TMP/statistics.json"
	PERSISTENT="$TMP/statistics-state.tsv"
	LEASES="$TMP/dhcp.leases"
	LOG="$TMP/poll.tsv"
	printf '%s\n' '1788000000 aa:bb:cc:dd:ee:ff 192.168.1.20 iphone *' >"$LEASES"
	cat >"$LOG" <<'DATA'
snapshot	fixture	udp	128	0	0	0	0	0
commit
snapshot	fixture	udp	128	1	0	0	1	1
client	192.168.1.20	1	1
commit
DATA
	ss_statistics_awk -v state_file="$STATE" -v json_file="$JSON" -v persistent_state_file="$PERSISTENT" -v persistent_journal_file="$PERSISTENT.journal" -v persistent_interval=3600 -v snapshot_interval=60 -v retention_hours=168 -v lease_file="$LEASES" -v fixed_now=1787950800 <"$LOG"
	ss_spec_assert_nonempty "$PERSISTENT.journal"
	ss_spec_assert_file_contains "$JSON" '"version":3'
	ss_spec_assert_file_contains "$JSON" '"volatile":false'
	ss_spec_assert_file_contains "$JSON" '"storage":"tmpfs+flash"'
	ss_spec_assert_file_contains "$JSON" '"persistent":true'
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":1,"blocked":1}'
	ss_spec_assert_file_contains "$JSON" '"persistence_mode":"journal"'

	rm -f "$STATE" "$JSON"
	cat >"$LOG" <<'DATA'
snapshot	fixture	udp	128	0	0	0	0	0
commit
snapshot	fixture	udp	128	1	0	0	1	0
client	192.168.1.20	1	0
commit
DATA
	ss_statistics_awk -v state_file="$STATE" -v json_file="$JSON" -v persistent_state_file="$PERSISTENT" -v persistent_journal_file="$PERSISTENT.journal" -v persistent_interval=3600 -v snapshot_interval=60 -v retention_hours=168 -v lease_file="$LEASES" -v fixed_now=1787954400 <"$LOG"
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":2,"blocked":1}'
	ss_spec_assert_file_contains "$JSON" '{"bucket_start":1787950800,"queries":1,"blocked":1}'
	ss_spec_assert_file_contains "$JSON" '{"bucket_start":1787954400,"queries":1,"blocked":0}'
	ss_spec_assert_file_contains "$JSON" '"session_started_at":1787954400'

	# A device total without hourly evidence must not become a new hourly count.
	cat >"$STATE" <<'STATE'
meta	1787950800	1787950800	3	1	0
bucket	1787950800	3	1
device	aa:bb:cc:dd:ee:ff	aa:bb:cc:dd:ee:ff	192.168.1.20	iphone	3	1
STATE
	: >"$LOG"
	ss_statistics_awk -v state_file="$STATE" -v json_file="$JSON" -v lease_file="$LEASES" -v fixed_now=1787950800 <"$LOG"
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":3,"blocked":1}'
	ss_spec_assert_file_not_contains "$STATE" "$(printf 'device_bucket\taa:bb:cc:dd:ee:ff\t')"

	LATEST_STATE="$TMP/latest-state.tsv"
	LATEST_JSON="$TMP/latest-statistics.json"
	LATEST_PERSISTENT="$TMP/latest-persistent.tsv"
	cat >"$LATEST_STATE" <<'STATE'
meta	1787950800	1787950800	1	0	0	0	2	1787950800
bucket	1787950800	1	0
STATE
	cat >"$LATEST_PERSISTENT" <<'STATE'
meta	1787950800	1787954400	2	1	0	1787954400	2	1787954400
bucket	1787950800	1	0
bucket	1787954400	1	1
STATE
	: >"$LOG"
	ss_statistics_awk \
		-v state_file="$LATEST_STATE" \
		-v json_file="$LATEST_JSON" \
		-v persistent_state_file="$LATEST_PERSISTENT" \
		-v persistent_journal_file="$LATEST_PERSISTENT.journal" \
		-v persistent_interval=3600 \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v lease_file="$LEASES" \
		-v fixed_now=1787958000 \
		<"$LOG"
	ss_spec_assert_file_contains "$LATEST_JSON" '"totals":{"queries":2,"blocked":1}'

	CORRUPT_STATE="$TMP/corrupt-state.tsv"
	CORRUPT_JSON="$TMP/corrupt-statistics.json"
	CORRUPT_PERSISTENT="$TMP/corrupt-persistent.tsv"
	cat >"$CORRUPT_STATE" <<'STATE'
meta	1787950800	1787954400	2	1	0	0	2	1787954400
bucket	1787950800	1	0
bucket	1787954400	1	1
STATE
	cat >"$CORRUPT_PERSISTENT" <<'STATE'
meta	1787950800	1787958000	999	999	0	1787958000	2	1787958000
bucket	1787958000	1	1
STATE
	: >"$LOG"
	ss_statistics_awk \
		-v state_file="$CORRUPT_STATE" \
		-v json_file="$CORRUPT_JSON" \
		-v persistent_state_file="$CORRUPT_PERSISTENT" \
		-v persistent_journal_file="$CORRUPT_PERSISTENT.journal" \
		-v persistent_interval=3600 \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v lease_file="$LEASES" \
		-v fixed_now=1787961600 \
		<"$LOG"
	ss_spec_assert_file_contains "$CORRUPT_JSON" '"totals":{"queries":2,"blocked":1}'

	# Reject incomplete flash configuration without overwriting either file.
	cp "$STATE" "$TMP/before.tsv"
	ss_statistics_expect_invalid_config -v state_file="$STATE" -v json_file="$JSON" -v persistent_state_file="$TMP/unpaired.tsv"
	cmp "$STATE" "$TMP/before.tsv"
	ss_spec_assert_not_exists "$TMP/unpaired.tsv"
	ss_statistics_expect_invalid_config -v state_file="$STATE" -v json_file="$JSON" -v persistent_journal_file="$TMP/orphan.tsv"
	ss_spec_assert_not_exists "$TMP/orphan.tsv"
	cmp "$STATE" "$TMP/before.tsv"
	# Without a restored generation a missing candidate must not write any files.
	ss_statistics_expect_invalid_config -v state_file="$TMP/new.tsv" -v json_file="$TMP/new.json" -v generation_seed=''
	ss_spec_assert_not_exists "$TMP/new.tsv"
	ss_spec_assert_not_exists "$TMP/new.json"

	STATISTICS_UC="$SS_SPEC_ROOT/files/usr/share/rpcd/ucode/safeshield/statistics.uc"
	ss_spec_assert_file_contains "$STATISTICS_UC" 'hourly: sanitize_hourly(item.hourly)'
	ss_spec_assert_eq "$(grep -Fc 'hourly: sanitize_hourly(item.hourly)' "$STATISTICS_UC")" '1'
	ss_spec_assert_file_contains "$STATISTICS_UC" 'persistence_healthy: to_bool(data.persistence_healthy, false)'

	VOLATILE_STATE="$TMP/volatile-state.tsv"
	VOLATILE_JSON="$TMP/volatile-statistics.json"
	cat >"$VOLATILE_STATE" <<'STATE'
meta	1787950800	1787950800	1	0	0	1787950700	3	1787950800	0	2	1787950600	1787950500	1787947200
bucket	1787950800	1	0
STATE
	: >"$LOG"
	ss_statistics_awk -v state_file="$VOLATILE_STATE" -v json_file="$VOLATILE_JSON" -v snapshot_interval=300 -v retention_hours=168 -v lease_file="$LEASES" -v fixed_now=1787954400 <"$LOG"
	for expected in \
		'"persistence_enabled":false' \
		'"persistence_healthy":true' \
		'"persistence_mode":"none"' \
		'"persistent_error_count":0' \
		'"persistent_last_error_at":0' \
		'"persistent_updated_at":0' \
		'"persistent_compacted_at":0' \
		'"snapshot_interval_s":300'; do
		ss_spec_assert_file_contains "$VOLATILE_JSON" "$expected"
	done
)

ss_case_statistics_journal() (
	set -eu
	TMP="$(ss_spec_tmpdir)"
	trap 'rm -rf "$TMP"' EXIT HUP INT TERM
	STATE="$TMP/state.tsv"
	JSON="$TMP/statistics.json"
	PERSISTENT="$TMP/statistics-state.tsv"
	JOURNAL="$TMP/statistics-journal.tsv"
	LEASES="$TMP/dhcp.leases"
	ARP="$TMP/arp"
	LOG="$TMP/poll.tsv"
	printf '%s\n' '1788000000 aa:bb:cc:dd:ee:ff 192.168.1.20 iphone *' >"$LEASES"
	printf '%s\n' 'IP address       HW type     Flags       HW address            Mask     Device' >"$ARP"
	cat >"$PERSISTENT" <<'STATE'
meta	1787950800	1787950800	1	1	0	1787950800	2	1787950800	1	0	0
bucket	1787950800	1	1
device	aa:bb:cc:dd:ee:ff	aa:bb:cc:dd:ee:ff	192.168.1.20	iphone	1	1
device_bucket	aa:bb:cc:dd:ee:ff	1787950800	1	1
STATE
	before_base="$(cksum "$PERSISTENT")"
	cat >"$LOG" <<'DATA'
snapshot	fixture	udp	128	0	0	0	0	0
commit
snapshot	fixture	udp	128	1	0	0	1	0
client	192.168.1.20	1	0
commit
DATA
	ss_statistics_awk -v state_file="$STATE" -v json_file="$JSON" -v persistent_state_file="$PERSISTENT" -v persistent_journal_file="$JOURNAL" -v persistent_interval=3600 -v persistent_compact_interval=604800 -v snapshot_interval=60 -v retention_hours=168 -v lease_file="$LEASES" -v arp_file="$ARP" -v fixed_now=1787954400 <"$LOG"
	ss_spec_assert_eq "$before_base" "$(cksum "$PERSISTENT")"
	ss_spec_assert_nonempty "$JOURNAL"
	ss_spec_assert_file_contains "$JOURNAL" 'begin'
	ss_spec_assert_file_contains "$JOURNAL" 'commit'
	ss_spec_assert_file_contains "$JOURNAL" "$(printf 'bucket\t1787954400\t1\t0')"
	ss_spec_assert_file_contains "$JOURNAL" "$(printf 'device_bucket\taa:bb:cc:dd:ee:ff\t1787954400\t1\t0')"
	! grep -F 'openwrt.org' "$JOURNAL" >/dev/null
	ss_spec_assert_file_contains "$JSON" '"persistence_mode":"journal"'
	ss_spec_assert_file_contains "$JSON" '"persistent_compact_interval_s":604800'
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":2,"blocked":1}'

	rm -f "$STATE" "$JSON"
	: >"$LOG"
	ss_statistics_awk -v state_file="$STATE" -v json_file="$JSON" -v persistent_state_file="$PERSISTENT" -v persistent_journal_file="$JOURNAL" -v persistent_interval=3600 -v persistent_compact_interval=604800 -v snapshot_interval=60 -v retention_hours=168 -v lease_file="$LEASES" -v arp_file="$ARP" -v fixed_now=1787958000 <"$LOG"
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":2,"blocked":1}'
	ss_spec_assert_file_contains "$JSON" '{"bucket_start":1787950800,"queries":1,"blocked":1}'
	ss_spec_assert_file_contains "$JSON" '{"bucket_start":1787954400,"queries":1,"blocked":0}'

	cat >>"$JOURNAL" <<'PARTIAL'
begin	interrupted	1	1787961600	1787950800	0	1787961600	1787958000	1	0	0
bucket	1787954400	999	999
PARTIAL
	rm -f "$STATE" "$JSON"
	ss_statistics_awk -v state_file="$STATE" -v json_file="$JSON" -v persistent_state_file="$PERSISTENT" -v persistent_journal_file="$JOURNAL" -v persistent_interval=3600 -v persistent_compact_interval=604800 -v snapshot_interval=60 -v retention_hours=168 -v lease_file="$LEASES" -v arp_file="$ARP" -v fixed_now=1787961600 <"$LOG"
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":2,"blocked":1}'
	! grep -F '"queries":999' "$JSON" >/dev/null

	rm -f "$STATE" "$JSON"
	: >"$LOG"
	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v persistent_state_file="$PERSISTENT" \
		-v persistent_journal_file="$JOURNAL" \
		-v persistent_interval=3600 \
		-v persistent_compact_interval=604800 \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v lease_file="$LEASES" \
		-v arp_file="$ARP" \
		-v fixed_now=1787965200 \
		<"$LOG"
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":2,"blocked":1}'
	! grep -F '"queries":999' "$JSON" >/dev/null

	COMPACT_STATE="$TMP/compact-state.tsv"
	COMPACT_JSON="$TMP/compact-statistics.json"
	COMPACT_BASE="$TMP/compact-base.tsv"
	COMPACT_JOURNAL="$TMP/compact-journal.tsv"
	COMPACT_LOG="$TMP/compact.tsv"
	cat >"$COMPACT_BASE" <<'STATE'
meta	1787954400	1787954400	1	0	0	1787954400	3	1787954400	1	0	0	1787954400	1787950800
bucket	1787954400	1	0
device	aa:bb:cc:dd:ee:ff	aa:bb:cc:dd:ee:ff	192.168.1.20	iphone	1	0
device_bucket	aa:bb:cc:dd:ee:ff	1787954400	1	0
STATE
	cat >"$COMPACT_LOG" <<'DATA'
snapshot	fixture	udp	128	0	0	0	0	0
commit
snapshot	fixture	udp	128	1	0	0	1	0
client	192.168.1.20	1	0
commit
snapshot	fixture	udp	128	1	0	0	2	0
client	192.168.1.20	2	0
commit
DATA
	ss_statistics_awk \
		-v state_file="$COMPACT_STATE" \
		-v json_file="$COMPACT_JSON" \
		-v persistent_state_file="$COMPACT_BASE" \
		-v persistent_journal_file="$COMPACT_JOURNAL" \
		-v persistent_interval=3600 \
		-v persistent_compact_interval=3600 \
		-v snapshot_interval=1 \
		-v retention_hours=168 \
		-v lease_file="$LEASES" \
		-v arp_file="$ARP" \
		-v fixed_now=1787950800 \
		-v fixed_step=3600 \
		<"$COMPACT_LOG"
	ss_spec_assert_file_contains "$COMPACT_BASE" "$(printf 'meta\t1787954400\t1787958000\t3\t0')"
	ss_spec_assert_file_contains "$COMPACT_JSON" '"totals":{"queries":3,"blocked":0}'
	ss_spec_assert_nonempty "$COMPACT_JOURNAL"
	! grep -F "$(printf 'bucket\t1787954400')" "$COMPACT_JOURNAL" >/dev/null
	ss_spec_assert_file_contains "$COMPACT_JOURNAL" "$(printf 'bucket\t1787958000\t1\t0')"

	MIGRATE_STATE="$TMP/migrate-state.tsv"
	MIGRATE_JSON="$TMP/migrate-statistics.json"
	MIGRATE_BASE="$TMP/migrate-base.tsv"
	MIGRATE_JOURNAL="$TMP/migrate-journal.tsv"
	MIGRATE_LEASES="$TMP/migrate-leases"
	MIGRATE_EMPTY_LEASES="$TMP/migrate-empty-leases"
	cat >"$MIGRATE_BASE" <<'STATE'
meta	1787950800	1787954400	6	2	0	1787954400	2	1787954400	1	0	0
bucket	1787950800	3	1
bucket	1787954400	3	1
device	ip:192.168.1.50	*	192.168.1.50	*	4	1
device	de:ad:be:ef:00:02	de:ad:be:ef:00:02	192.168.1.50	workstation	2	1
device_bucket	ip:192.168.1.50	1787950800	2	1
device_bucket	ip:192.168.1.50	1787954400	2	0
device_bucket	de:ad:be:ef:00:02	1787950800	1	0
device_bucket	de:ad:be:ef:00:02	1787954400	1	1
STATE
	printf '%s\n' '1788000000 de:ad:be:ef:00:02 192.168.1.50 workstation *' >"$MIGRATE_LEASES"
	: >"$MIGRATE_EMPTY_LEASES"
	: >"$LOG"
	ss_statistics_awk -v state_file="$MIGRATE_STATE" -v json_file="$MIGRATE_JSON" -v persistent_state_file="$MIGRATE_BASE" -v persistent_journal_file="$MIGRATE_JOURNAL" -v persistent_interval=3600 -v persistent_compact_interval=604800 -v snapshot_interval=60 -v retention_hours=168 -v lease_file="$MIGRATE_LEASES" -v arp_file="$ARP" -v fixed_now=1787954400 <"$LOG"
	ss_spec_assert_file_contains "$MIGRATE_JOURNAL" "$(printf 'delete_device\tip:192.168.1.50')"
	ss_spec_assert_file_contains "$MIGRATE_JOURNAL" "$(printf 'device_bucket\tde:ad:be:ef:00:02\t1787950800\t3\t1')"
	ss_spec_assert_file_contains "$MIGRATE_JOURNAL" "$(printf 'device_bucket\tde:ad:be:ef:00:02\t1787954400\t3\t1')"
	rm -f "$MIGRATE_STATE" "$MIGRATE_JSON"
	ss_statistics_awk -v state_file="$MIGRATE_STATE" -v json_file="$MIGRATE_JSON" -v persistent_state_file="$MIGRATE_BASE" -v persistent_journal_file="$MIGRATE_JOURNAL" -v persistent_interval=3600 -v persistent_compact_interval=604800 -v snapshot_interval=60 -v retention_hours=168 -v lease_file="$MIGRATE_EMPTY_LEASES" -v arp_file="$ARP" -v fixed_now=1787958000 <"$LOG"
	ss_spec_assert_file_contains "$MIGRATE_JSON" '"id":"de:ad:be:ef:00:02"'
	ss_spec_assert_file_contains "$MIGRATE_JSON" '{"bucket_start":1787950800,"queries":3,"blocked":1}'
	ss_spec_assert_file_contains "$MIGRATE_JSON" '{"bucket_start":1787954400,"queries":3,"blocked":1}'
	! grep -F '"id":"ip:192.168.1.50"' "$MIGRATE_JSON" >/dev/null

	FAIL_STATE="$TMP/journal-fail-state.tsv"
	FAIL_JSON="$TMP/journal-fail-statistics.json"
	FAIL_BASE="$TMP/journal-fail-base.tsv"
	FAIL_JOURNAL="$TMP/journal-fail.tsv"
	FAIL_BIN="$TMP/journal-fail-bin"
	mkdir "$FAIL_BIN"
	cat >"$FAIL_BIN/cat" <<'CAT'
#!/bin/sh
exit 1
CAT
	chmod 755 "$FAIL_BIN/cat"
	PATH="$FAIL_BIN:$PATH" ss_statistics_awk -v state_file="$FAIL_STATE" -v json_file="$FAIL_JSON" -v persistent_state_file="$FAIL_BASE" -v persistent_journal_file="$FAIL_JOURNAL" -v persistent_interval=3600 -v persistent_retry_interval=300 -v persistent_compact_interval=604800 -v snapshot_interval=60 -v retention_hours=168 -v lease_file="$LEASES" -v arp_file="$ARP" -v fixed_now=1787968800 <"$LOG"
	ss_spec_assert_file_contains "$FAIL_JSON" '"persistence_mode":"journal"'
	ss_spec_assert_file_contains "$FAIL_JSON" '"persistence_healthy":false'
	ss_spec_assert_file_contains "$FAIL_JSON" '"persistent_error_count":1'
	ss_spec_assert_file_contains "$FAIL_JSON" '"persistent_last_error_at":1787968800'
	ss_spec_assert_nonempty "$FAIL_STATE"
	# Statistics persistence survives ordinary reboots, not sysupgrade backups.
	ss_spec_assert_file_not_contains "$SS_SPEC_ROOT/files/lib/upgrade/keep.d/safeshield" '/etc/safeshield/statistics-state.tsv' || return 1
	ss_spec_assert_file_not_contains "$SS_SPEC_ROOT/files/lib/upgrade/keep.d/safeshield" '/etc/safeshield/statistics-journal.tsv' || return 1
	ss_spec_assert_file_contains "$SS_SPEC_ROOT/files/usr/share/rpcd/ucode/safeshield/statistics.uc" "persistence_mode: sprintf('%s', data.persistence_mode || 'none')"
	ss_spec_assert_file_contains "$SS_SPEC_ROOT/files/usr/share/rpcd/ucode/safeshield/statistics.uc" 'persistent_compact_interval_s: to_int(data.persistent_compact_interval_s, 604800)'
)

ss_case_statistics_stale_journal() (
	set -eu
	TMP="$(ss_spec_tmpdir)"
	trap 'rm -rf "$TMP"' EXIT HUP INT TERM
	STATE="$TMP/state.tsv"
	JSON="$TMP/statistics.json"
	PERSISTENT="$TMP/statistics-state.tsv"
	JOURNAL="$TMP/statistics-journal.tsv"
	LEASES="$TMP/dhcp.leases"
	ARP="$TMP/arp"
	LOG="$TMP/poll.tsv"
	: >"$LEASES"
	printf '%s\n' 'IP address       HW type     Flags       HW address            Mask     Device' >"$ARP"
	: >"$LOG"

	cat >"$PERSISTENT" <<'STATE'
meta	1787950800	1787958000	5	2	0	1787958000	4	1787958000	1	0	0	1787958000	1787954400	generation-base
bucket	1787954400	5	2
STATE
	cat >"$JOURNAL" <<'JOURNAL'
begin	stale-transaction	2	1787954400	1787950800	0	1787954400	1787950800	1	0	0	generation-base
bucket	1787954400	1	0
commit	stale-transaction
JOURNAL

	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v persistent_state_file="$PERSISTENT" \
		-v persistent_journal_file="$JOURNAL" \
		-v persistent_interval=3600 \
		-v persistent_compact_interval=604800 \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v lease_file="$LEASES" \
		-v arp_file="$ARP" \
		-v generation_seed='generation-new-candidate' \
		-v fixed_now=1787961600 \
		<"$LOG"

	ss_spec_assert_file_contains "$JSON" '"generation_id":"generation-base"'
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":5,"blocked":2}'
	ss_spec_assert_file_contains "$JSON" '{"bucket_start":1787954400,"queries":5,"blocked":2}'
	! grep -F '{"bucket_start":1787954400,"queries":1,"blocked":0}' "$JSON" >/dev/null
)

ss_case_statistics_internal_queries() (
	set -eu
	TMP="$(ss_spec_tmpdir)"
	trap 'rm -rf "$TMP"' EXIT HUP INT TERM
	STATE="$TMP/state.tsv"
	JSON="$TMP/statistics.json"
	LEASES="$TMP/dhcp.leases"
	ARP="$TMP/arp"
	LOG="$TMP/poll.tsv"
	: >"$LEASES"
	printf '%s\n' 'IP address       HW type     Flags       HW address            Mask     Device' >"$ARP"
	cat >"$LOG" <<'DATA'
snapshot	fixture	udp	128	0	0	0	0	0
commit
snapshot	fixture	udp	128	3	0	0	3	3
client	127.0.0.1	1	1
client	::1	1	1
client	192.168.1.20	1	1
commit
DATA

	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v lease_file="$LEASES" \
		-v arp_file="$ARP" \
		-v generation_seed='generation-internal' \
		-v fixed_now=1787950800 \
		<"$LOG"

	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":1,"blocked":1}'
	ss_spec_assert_file_contains "$JSON" '"id":"unknown"'
	! grep -F '"id":"ip:127.' "$JSON" >/dev/null
	! grep -F '"id":"ip:::1"' "$JSON" >/dev/null
)

ss_case_statistics_generation() (
	set -eu
	TMP="$(ss_spec_tmpdir)"
	trap 'rm -rf "$TMP"' EXIT HUP INT TERM
	STATE="$TMP/state.tsv"
	JSON="$TMP/statistics.json"
	LEASES="$TMP/dhcp.leases"
	ARP="$TMP/arp"
	LOG="$TMP/poll.tsv"
	: >"$LEASES"
	printf '%s\n' 'IP address       HW type     Flags       HW address            Mask     Device' >"$ARP"
	: >"$LOG"

	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v lease_file="$LEASES" \
		-v arp_file="$ARP" \
		-v generation_seed='generation-one' \
		-v fixed_now=1787950800 \
		<"$LOG"

	ss_spec_assert_file_contains "$JSON" '"generation_id":"generation-one","snapshot_seq":1'
	ss_spec_assert_file_contains "$JSON" '"started_at":1787950800,"session_started_at":1787950800'
	ss_spec_assert_eq "$(awk -F '\t' '$1 == "meta" { print $8 " " $15 " " $16 }' "$STATE")" '6 generation-one 1'

	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v lease_file="$LEASES" \
		-v arp_file="$ARP" \
		-v generation_seed='generation-two' \
		-v fixed_now=1787950860 \
		<"$LOG"

	ss_spec_assert_file_contains "$JSON" '"generation_id":"generation-one","snapshot_seq":2'
	ss_spec_assert_file_contains "$JSON" '"started_at":1787950800,"session_started_at":1787950860'
	! grep -F '"generation_id":"generation-two"' "$JSON" >/dev/null

	rm -f "$STATE" "$JSON"
	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v lease_file="$LEASES" \
		-v arp_file="$ARP" \
		-v generation_seed='generation-two' \
		-v fixed_now=1787950920 \
		<"$LOG"

	ss_spec_assert_file_contains "$JSON" '"generation_id":"generation-two","snapshot_seq":1'
	ss_spec_assert_file_contains "$JSON" '"started_at":1787950920,"session_started_at":1787950920'
)

ss_case_statistics_snapshot_sequence() (
	set -eu
	TMP="$(ss_spec_tmpdir)"
	trap 'rm -rf "$TMP"' EXIT HUP INT TERM
	STATE="$TMP/state.tsv"
	JSON="$TMP/statistics.json"
	PERSISTENT="$TMP/statistics-state.tsv"
	SEQUENCE="$TMP/statistics-sequence.tsv"
	LEASES="$TMP/dhcp.leases"
	ARP="$TMP/arp"
	LOG="$TMP/poll.tsv"
	: >"$LEASES"
	printf '%s\n' 'IP address       HW type     Flags       HW address            Mask     Device' >"$ARP"
	: >"$LOG"

	# Persistence-enabled generations reserve sequence numbers ahead on durable
	# storage, but ordinary snapshots consume the reservation without rewriting it.
	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v persistent_state_file="$PERSISTENT" \
		-v persistent_journal_file="$PERSISTENT.journal" \
		-v sequence_file="$SEQUENCE" \
		-v snapshot_seq_reservation_size=64 \
		-v persistent_interval=3600 \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v lease_file="$LEASES" \
		-v arp_file="$ARP" \
		-v generation_seed='generation-sequence' \
		-v fixed_now=1787950800 \
		<"$LOG"

	first_seq="$(sed -n 's/.*"snapshot_seq":\([0-9][0-9]*\).*/\1/p' "$JSON")"
	ss_spec_assert_eq "$first_seq" '2' || return 1
	ss_spec_assert_eq "$(cat "$SEQUENCE")" "$(printf 'reserve\tgeneration-sequence\t64')" || return 1

	# A collector restart in the same boot restores the exact tmpfs sequence and
	# therefore consumes the next value without burning the unused reservation.
	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v persistent_state_file="$PERSISTENT" \
		-v persistent_journal_file="$PERSISTENT.journal" \
		-v sequence_file="$SEQUENCE" \
		-v snapshot_seq_reservation_size=64 \
		-v persistent_interval=3600 \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v lease_file="$LEASES" \
		-v arp_file="$ARP" \
		-v generation_seed='unused-restart-candidate' \
		-v fixed_now=1787950860 \
		<"$LOG"
	second_seq="$(sed -n 's/.*"snapshot_seq":\([0-9][0-9]*\).*/\1/p' "$JSON")"
	ss_spec_assert_eq "$second_seq" '4' || return 1

	# Simulate a reboot by dropping tmpfs. Flash recovery skips the remainder of
	# the previously reserved range before emitting another Hub-visible snapshot.
	rm -f "$STATE" "$JSON"
	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v persistent_state_file="$PERSISTENT" \
		-v persistent_journal_file="$PERSISTENT.journal" \
		-v sequence_file="$SEQUENCE" \
		-v snapshot_seq_reservation_size=64 \
		-v persistent_interval=3600 \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v lease_file="$LEASES" \
		-v arp_file="$ARP" \
		-v generation_seed='unused-reboot-candidate' \
		-v fixed_now=1787954400 \
		<"$LOG"
	reboot_seq="$(sed -n 's/.*"snapshot_seq":\([0-9][0-9]*\).*/\1/p' "$JSON")"
	[ "$reboot_seq" -gt 64 ] || return 1
	ss_spec_assert_file_contains "$JSON" '"generation_id":"generation-sequence"' || return 1
	ss_spec_assert_file_not_contains "$SS_SPEC_ROOT/files/lib/upgrade/keep.d/safeshield" '/etc/safeshield/statistics-sequence.tsv' || return 1

	# Unlike a reboot, a sysupgrade without retained statistics starts a new
	# generation. Sequence numbers may restart only with that new generation.
	rm -f "$STATE" "$JSON" "$PERSISTENT" "$PERSISTENT.journal" "$SEQUENCE"
	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v persistent_state_file="$PERSISTENT" \
		-v persistent_journal_file="$PERSISTENT.journal" \
		-v sequence_file="$SEQUENCE" \
		-v snapshot_seq_reservation_size=64 \
		-v persistent_interval=3600 \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v lease_file="$LEASES" \
		-v arp_file="$ARP" \
		-v generation_seed='generation-after-upgrade' \
		-v fixed_now=1787958000 \
		<"$LOG"
	ss_spec_assert_file_contains "$JSON" '"generation_id":"generation-after-upgrade","snapshot_seq":2' || return 1
	ss_spec_assert_eq "$(cat "$SEQUENCE")" "$(printf 'reserve\tgeneration-after-upgrade\t64')"
)

ss_case_statistics_snapshot_freshness() (
	set -eu
	TMP="$(ss_spec_tmpdir)"
	trap 'rm -rf "$TMP"' EXIT HUP INT TERM
	STATE="$TMP/state.tsv"
	JSON="$TMP/statistics.json"
	PERSISTENT="$TMP/statistics-state.tsv"
	SEQUENCE="$TMP/statistics-sequence.tsv"
	LEASES="$TMP/dhcp.leases"
	ARP="$TMP/arp"
	LOG="$TMP/poll.tsv"
	: >"$LEASES"
	printf '%s\n' 'IP address       HW type     Flags       HW address            Mask     Device' >"$ARP"
	: >"$LOG"

	# tmpfs has the newer sequence but an older wall-clock timestamp, which can
	# happen after NTP corrects the clock backwards. Sequence freshness must win.
	cat >"$STATE" <<'STATE'
meta	1787950800	1787950860	7	1	0	0	5	1787950860	1	0	0	0	0	generation-clock	10	64
bucket	1787950800	7	1
STATE
	cat >"$PERSISTENT" <<'STATE'
meta	1787950800	1787958000	1	0	0	1787958000	5	1787958000	1	0	0	1787958000	1787954400	generation-clock	9	64
bucket	1787950800	1	0
STATE
	printf 'reserve\tgeneration-clock\t64\n' >"$SEQUENCE"

	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v persistent_state_file="$PERSISTENT" \
		-v persistent_journal_file="$PERSISTENT.journal" \
		-v sequence_file="$SEQUENCE" \
		-v snapshot_seq_reservation_size=64 \
		-v persistent_interval=3600 \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v lease_file="$LEASES" \
		-v arp_file="$ARP" \
		-v generation_seed='unused-clock-candidate' \
		-v fixed_now=1787950920 \
		<"$LOG"

	ss_spec_assert_file_contains "$JSON" '"generation_id":"generation-clock"'
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":7,"blocked":1}'
	! grep -F '"totals":{"queries":1,"blocked":0}' "$JSON" >/dev/null
)

ss_case_statistics_journal_sequence_freshness() (
	set -eu
	TMP="$(ss_spec_tmpdir)"
	trap 'rm -rf "$TMP"' EXIT HUP INT TERM
	STATE="$TMP/state.tsv"
	JSON="$TMP/statistics.json"
	PERSISTENT="$TMP/statistics-state.tsv"
	JOURNAL="$TMP/statistics-journal.tsv"
	SEQUENCE="$TMP/statistics-sequence.tsv"
	LEASES="$TMP/dhcp.leases"
	ARP="$TMP/arp"
	LOG="$TMP/poll.tsv"
	: >"$LEASES"
	printf '%s\n' 'IP address       HW type     Flags       HW address            Mask     Device' >"$ARP"
	: >"$LOG"

	# The base state has a later wall-clock timestamp, while the committed journal
	# transaction has the newer sequence. This models a backward NTP correction.
	cat >"$PERSISTENT" <<'STATE'
meta	1787950800	1787958000	1	0	0	1787958000	5	1787958000	1	0	0	1787958000	1787954400	generation-journal-clock	9	64
bucket	1787950800	1	0
STATE
	cat >"$JOURNAL" <<'JOURNAL'
begin	txn-10	3	1787951000	1787950800	0	1787951000	1787950800	1	0	0	generation-journal-clock	10	64
bucket	1787950800	7	1
commit	txn-10
JOURNAL
	printf 'reserve\tgeneration-journal-clock\t64\n' >"$SEQUENCE"

	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v persistent_state_file="$PERSISTENT" \
		-v persistent_journal_file="$JOURNAL" \
		-v sequence_file="$SEQUENCE" \
		-v snapshot_seq_reservation_size=64 \
		-v persistent_interval=3600 \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v lease_file="$LEASES" \
		-v arp_file="$ARP" \
		-v generation_seed='unused-journal-clock-candidate' \
		-v fixed_now=1787951100 \
		<"$LOG"

	ss_spec_assert_file_contains "$JSON" '"generation_id":"generation-journal-clock"'
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":7,"blocked":1}'
)

ss_case_statistics_generation_sequence_scope() (
	set -eu
	TMP="$(ss_spec_tmpdir)"
	trap 'rm -rf "$TMP"' EXIT HUP INT TERM
	STATE="$TMP/state.tsv"
	JSON="$TMP/statistics.json"
	PERSISTENT="$TMP/statistics-state.tsv"
	SEQUENCE="$TMP/statistics-sequence.tsv"
	LEASES="$TMP/dhcp.leases"
	ARP="$TMP/arp"
	LOG="$TMP/poll.tsv"
	: >"$LEASES"
	printf '%s\n' 'IP address       HW type     Flags       HW address            Mask     Device' >"$ARP"
	: >"$LOG"

	# Sequence values cannot be compared across generations. A current tmpfs
	# generation wins over an older flash generation even if the latter happened
	# to reserve/consume a numerically much larger sequence.
	cat >"$STATE" <<'STATE'
meta	1787950800	1787950900	7	1	0	0	5	1787950900	1	0	0	0	0	generation-current	2	64
bucket	1787950800	7	1
STATE
	cat >"$PERSISTENT" <<'STATE'
meta	1787940000	1787958000	1	0	0	1787958000	5	1787958000	1	0	0	1787958000	1787954400	generation-old	4000	4096
bucket	1787940000	1	0
STATE
	printf 'reserve\tgeneration-old\t4096\n' >"$SEQUENCE"

	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v persistent_state_file="$PERSISTENT" \
		-v persistent_journal_file="$PERSISTENT.journal" \
		-v sequence_file="$SEQUENCE" \
		-v snapshot_seq_reservation_size=64 \
		-v persistent_interval=3600 \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v lease_file="$LEASES" \
		-v arp_file="$ARP" \
		-v generation_seed='unused-generation-candidate' \
		-v fixed_now=1787951000 \
		<"$LOG"

	ss_spec_assert_file_contains "$JSON" '"generation_id":"generation-current"'
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":7,"blocked":1}'
	ss_spec_assert_file_line "$SEQUENCE" "$(printf 'reserve\tgeneration-current\t66')"
	ss_spec_assert_file_not_contains "$PERSISTENT" 'generation-old'

	# A committed transaction from another generation must never overwrite the
	# current bucket, even if it carries a larger sequence than the live dataset.
	cat >>"$PERSISTENT.journal" <<'JOURNAL'
begin	valid-txn	4	1787951005	1787950800	0	1787951005	1787947200	1	0	0	generation-current	5	66
bucket	1787950800	9	2
commit	valid-txn
begin	old-txn	4	1787951010	1787940000	0	1787951010	1787947200	1	0	0	generation-old	4100	8192
bucket	1787950800	99	8
commit	old-txn
JOURNAL
	rm -f "$STATE" "$JSON"
	ss_statistics_awk -v state_file="$STATE" -v json_file="$JSON" \
		-v persistent_state_file="$PERSISTENT" -v persistent_journal_file="$PERSISTENT.journal" \
		-v sequence_file="$SEQUENCE" -v snapshot_seq_reservation_size=64 \
		-v generation_seed='' -v fixed_now=1787951060 <"$LOG"
	ss_spec_assert_file_contains "$JSON" '"generation_id":"generation-current"'
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":9,"blocked":2}'
	[ "$(awk -F '\t' '$1=="meta" {print $16}' "$STATE")" -gt 66 ]

	# A newer committed journal plus its durable reservation can also outlive
	# an unrelated base. Replay only that generation, never the intervening one.
	cat >"$PERSISTENT.journal" <<'JOURNAL'
begin	mixed	4	1787951100	1787940000	0	1787951100	1787947200	1	0	0	generation-old	4500	8192
bucket	1787947200	55	5
commit	mixed
begin	new	4	1787951120	1787950800	0	1787951120	1787947200	1	0	0	generation-new	3	64
bucket	1787950800	8	2
commit	new
JOURNAL
	printf 'reserve\tgeneration-new\t64\n' >"$SEQUENCE"
	rm -f "$STATE" "$JSON"
	ss_statistics_awk -v state_file="$STATE" -v json_file="$JSON" \
		-v persistent_state_file="$PERSISTENT" -v persistent_journal_file="$PERSISTENT.journal" \
		-v sequence_file="$SEQUENCE" -v snapshot_seq_reservation_size=64 \
		-v generation_seed='' -v fixed_now=1787951120 <"$LOG"
	ss_spec_assert_file_contains "$JSON" '"generation_id":"generation-new"'
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":8,"blocked":2}'
	# A failed atomic base replacement must not truncate the old journal.
	cp "$PERSISTENT" "$TMP/base.before"
	cp "$PERSISTENT.journal" "$TMP/journal.before"
	sed 's/generation-new/generation-live/g' "$STATE" >"$TMP/live.tsv"
	mkdir "$TMP/bin"
	REAL_MV="$(command -v mv)"
	cat >"$TMP/bin/mv" <<EOF_MV
#!/bin/sh
case "\${*}" in
	*statistics-state.tsv.tmp*) exit 1 ;;
esac
exec "$REAL_MV" "\${@}"
EOF_MV
	chmod +x "$TMP/bin/mv"
	PATH="$TMP/bin:$PATH" ss_statistics_awk -v state_file="$TMP/live.tsv" -v json_file="$JSON" \
		-v persistent_state_file="$PERSISTENT" -v persistent_journal_file="$PERSISTENT.journal" \
		-v sequence_file="$SEQUENCE" -v fixed_now=1787951180 <"$LOG"
	ss_spec_assert_file_contains "$JSON" '"persistence_healthy":false'
	cmp "$TMP/base.before" "$PERSISTENT"
	cmp "$TMP/journal.before" "$PERSISTENT.journal"
)

ss_case_statistics_ipv6_identity() (
	set -eu
	TMP="$(ss_spec_tmpdir)"
	trap 'rm -rf "$TMP"' EXIT HUP INT TERM
	STATE="$TMP/state.tsv"
	JSON="$TMP/statistics.json"
	LEASES="$TMP/dhcp.leases"
	ARP="$TMP/arp"
	LOG="$TMP/poll.tsv"
	: >"$LEASES"
	printf '%s\n' 'IP address       HW type     Flags       HW address            Mask     Device' >"$ARP"
	cat >"$LOG" <<'DATA'
snapshot	fixture	udp	128	0	0	0	0	0
commit
snapshot	fixture	udp	128	2	0	0	2	0
client	2001:db8::100	1	0
client	2001:db8::200	1	0
commit
DATA

	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v lease_file="$LEASES" \
		-v arp_file="$ARP" \
		-v generation_seed='generation-ipv6' \
		-v fixed_now=1787950800 \
		<"$LOG"

	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":2,"blocked":0}'
	ss_spec_assert_file_contains "$JSON" '"id":"unknown","mac":"","ip":"","hostname":"Unknown devices","identified":false,"queries":2,"blocked":0'
	! grep -F '"id":"ip:' "$JSON" >/dev/null
)

ss_case_statistics_ipv6_neighbor_identity() (
	set -eu
	TMP="$(ss_spec_tmpdir)"
	trap 'rm -rf "$TMP"' EXIT HUP INT TERM
	STATE="$TMP/state.tsv"
	JSON="$TMP/statistics.json"
	LEASES="$TMP/dhcp.leases"
	ARP="$TMP/arp"
	NEIGH="$TMP/ipv6-neigh"
	FIRST_LOG="$TMP/first.log"
	SECOND_LOG="$TMP/second.log"
	: >"$LEASES"
	printf '%s\n' 'IP address       HW type     Flags       HW address            Mask     Device' >"$ARP"
	: >"$NEIGH"
	cat >"$FIRST_LOG" <<'DATA'
snapshot	fixture	udp	128	0	0	0	0	0
commit
snapshot	fixture	udp	128	1	0	0	1	0
client	2001:db8::100	1	0
commit
DATA

	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v lease_file="$LEASES" \
		-v arp_file="$ARP" \
		-v ipv6_neigh_file="$NEIGH" \
		-v generation_seed='generation-ipv6-neigh' \
		-v fixed_now=1787950800 \
		<"$FIRST_LOG"

	ss_spec_assert_file_contains "$JSON" '"id":"unknown","mac":"","ip":"","hostname":"Unknown devices","identified":false,"queries":1,"blocked":0'

	cat >"$NEIGH" <<'NEIGHBORS'
2001:db8::100 dev br-lan lladdr aa:bb:cc:dd:ee:ff STALE
2001:db8::200 dev br-lan lladdr aa:bb:cc:dd:ee:ff REACHABLE
2001:db8::300 dev br-lan FAILED
NEIGHBORS
	cat >"$SECOND_LOG" <<'DATA'
snapshot	fixture	udp	128	0	0	0	0	0
commit
snapshot	fixture	udp	128	2	0	0	2	0
client	2001:db8::200	1	0
client	2001:db8::300	1	0
commit
DATA

	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v lease_file="$LEASES" \
		-v arp_file="$ARP" \
		-v ipv6_neigh_command="cat $NEIGH" \
		-v generation_seed='unused-new-generation' \
		-v fixed_now=1787950861 \
		<"$SECOND_LOG"

	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":3,"blocked":0}'
	ss_spec_assert_file_contains "$JSON" '"id":"aa:bb:cc:dd:ee:ff","mac":"aa:bb:cc:dd:ee:ff","ip":"2001:db8::200","hostname":"","identified":true,"queries":2,"blocked":0'
	ss_spec_assert_file_contains "$JSON" '"id":"unknown","mac":"","ip":"","hostname":"Unknown devices","identified":false,"queries":1,"blocked":0'
	! grep -F '"id":"ip:2001:db8::100"' "$JSON" >/dev/null
	! grep -F '"id":"ip:2001:db8::200"' "$JSON" >/dev/null
	! grep -F "$(printf 'device_bucket\tip:2001:db8::100\t')" "$STATE" >/dev/null
)

ss_case_statistics_dhcp_client_id_identity() (
	set -eu
	TMP="$(ss_spec_tmpdir)"
	trap 'rm -rf "$TMP"' EXIT HUP INT TERM
	STATE="$TMP/state.tsv"
	JSON="$TMP/statistics.json"
	LEASES="$TMP/dhcp.leases"
	ARP="$TMP/arp"
	LOG="$TMP/poll.tsv"
	printf '%s\n' 'IP address       HW type     Flags       HW address            Mask     Device' >"$ARP"

	printf '%s\n' '1788000000 aa:bb:cc:dd:ee:01 192.168.1.20 jeongsug-ui-S22 stable-client-1' >"$LEASES"
	cat >"$LOG" <<'DATA'
snapshot	fixture	udp	128	0	0	0	0	0
commit
snapshot	fixture	udp	128	1	0	0	1	0
client	192.168.1.20	1	0
commit
DATA
	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v lease_file="$LEASES" \
		-v arp_file="$ARP" \
		-v generation_seed='generation-client-id' \
		-v fixed_now=1787950800 \
		<"$LOG"
	ss_spec_assert_file_contains "$STATE" "$(printf 'device\taa:bb:cc:dd:ee:01\taa:bb:cc:dd:ee:01\t192.168.1.20\tjeongsug-ui-S22\t1\t0\tstable-client-1\t*')"

	printf '%s\n' '1788000000 aa:bb:cc:dd:ee:02 192.168.1.20 jeongsug-ui-S22 stable-client-1' >"$LEASES"
	cat >"$LOG" <<'DATA'
snapshot	fixture	udp	128	0	0	0	0	0
commit
snapshot	fixture	udp	128	1	0	0	1	0
client	192.168.1.20	1	0
commit
DATA
	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v lease_file="$LEASES" \
		-v arp_file="$ARP" \
		-v generation_seed='unused-generation' \
		-v fixed_now=1787950861 \
		<"$LOG"

	ss_spec_assert_file_contains "$JSON" '"id":"aa:bb:cc:dd:ee:02","mac":"aa:bb:cc:dd:ee:02","ip":"192.168.1.20","hostname":"jeongsug-ui-S22","identified":true,"queries":2,"blocked":0'
	ss_spec_assert_file_contains "$JSON" '"identities":[{"type":"dhcp_client_id","value":"stable-client-1"},{"type":"mac","value":"aa:bb:cc:dd:ee:02"}]'
	! grep -F '"id":"aa:bb:cc:dd:ee:01"' "$JSON" >/dev/null
	! grep -F "$(printf 'device_bucket\taa:bb:cc:dd:ee:01\t')" "$STATE" >/dev/null
	ss_spec_assert_eq "$(awk -F '\t' '$1 == "meta" { print $8 }' "$STATE")" '6'
)

ss_case_statistics_ipv6_duid_identity() (
	set -eu
	TMP="$(ss_spec_tmpdir)"
	trap 'rm -rf "$TMP"' EXIT HUP INT TERM
	STATE="$TMP/state.tsv"
	JSON="$TMP/statistics.json"
	LEASES="$TMP/dhcp.leases"
	ARP="$TMP/arp"
	NEIGH="$TMP/ipv6-neigh"
	IDENTITIES="$TMP/ipv6-identities"
	LOG="$TMP/poll.tsv"
	: >"$LEASES"
	printf '%s\n' 'IP address       HW type     Flags       HW address            Mask     Device' >"$ARP"

	printf '%s\t%s\t%s\n' '2001:db8::1' '0004ABCDEF' 'pixel-8' >"$IDENTITIES"
	printf '%s\n' '2001:db8::1 dev br-lan lladdr aa:bb:cc:dd:ee:11 REACHABLE' >"$NEIGH"
	cat >"$LOG" <<'DATA'
snapshot	fixture	udp	128	0	0	0	0	0
commit
snapshot	fixture	udp	128	1	0	0	1	0
client	2001:db8::1	1	0
commit
DATA
	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v lease_file="$LEASES" \
		-v arp_file="$ARP" \
		-v ipv6_identity_file="$IDENTITIES" \
		-v ipv6_neigh_file="$NEIGH" \
		-v generation_seed='generation-duid' \
		-v fixed_now=1787950800 \
		<"$LOG"

	printf '%s\t%s\t%s\n' '2001:db8::2' '0004abcdef' 'pixel-8' >"$IDENTITIES"
	printf '%s\n' '2001:db8::2 dev br-lan lladdr aa:bb:cc:dd:ee:12 REACHABLE' >"$NEIGH"
	cat >"$LOG" <<'DATA'
snapshot	fixture	udp	128	0	0	0	0	0
commit
snapshot	fixture	udp	128	1	0	0	1	0
client	2001:db8::2	1	0
commit
DATA
	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v lease_file="$LEASES" \
		-v arp_file="$ARP" \
		-v ipv6_identity_file="$IDENTITIES" \
		-v ipv6_neigh_file="$NEIGH" \
		-v generation_seed='unused-generation' \
		-v fixed_now=1787950861 \
		<"$LOG"

	ss_spec_assert_file_contains "$JSON" '"id":"aa:bb:cc:dd:ee:12","mac":"aa:bb:cc:dd:ee:12","ip":"2001:db8::2","hostname":"pixel-8","identified":true,"queries":2,"blocked":0'
	ss_spec_assert_file_contains "$JSON" '"identities":[{"type":"dhcpv6_duid","value":"0004abcdef"},{"type":"mac","value":"aa:bb:cc:dd:ee:12"}]'
	! grep -F '"id":"aa:bb:cc:dd:ee:11"' "$JSON" >/dev/null
	ss_spec_assert_file_contains "$STATE" "$(printf 'device\taa:bb:cc:dd:ee:12\taa:bb:cc:dd:ee:12\t2001:db8::2\tpixel-8\t2\t0\t*\t0004abcdef')"
)

ss_case_statistics_hostname_identity() (
	set -eu
	TMP="$(ss_spec_tmpdir)"
	trap 'rm -rf "$TMP"' EXIT HUP INT TERM
	STATE="$TMP/state.tsv"
	JSON="$TMP/statistics.json"
	LEASES="$TMP/dhcp.leases"
	ARP="$TMP/arp"
	LOG="$TMP/poll.tsv"
	printf '%s\n' 'IP address       HW type     Flags       HW address            Mask     Device' >"$ARP"

	printf '%s\n' '1788000000 aa:bb:cc:dd:ee:21 192.168.1.20 jeongsug-ui-S22 *' >"$LEASES"
	cat >"$LOG" <<'DATA'
snapshot	fixture	udp	128	0	0	0	0	0
commit
snapshot	fixture	udp	128	1	0	0	1	0
client	192.168.1.20	1	0
commit
DATA
	ss_statistics_awk -v state_file="$STATE" -v json_file="$JSON" -v lease_file="$LEASES" -v arp_file="$ARP" -v generation_seed='generation-hostname' -v fixed_now=1787950800 <"$LOG"

	printf '%s\n' '1788000000 aa:bb:cc:dd:ee:22 192.168.1.20 jeongsug-ui-S22 *' >"$LEASES"
	cat >"$LOG" <<'DATA'
snapshot	fixture	udp	128	0	0	0	0	0
commit
snapshot	fixture	udp	128	1	0	0	1	0
client	192.168.1.20	1	0
commit
DATA
	ss_statistics_awk -v state_file="$STATE" -v json_file="$JSON" -v lease_file="$LEASES" -v arp_file="$ARP" -v generation_seed='unused-generation' -v fixed_now=1787950861 <"$LOG"
	ss_spec_assert_file_contains "$JSON" '"id":"aa:bb:cc:dd:ee:22","mac":"aa:bb:cc:dd:ee:22","ip":"192.168.1.20","hostname":"jeongsug-ui-S22","identified":true,"queries":2,"blocked":0'
	! grep -F '"id":"aa:bb:cc:dd:ee:21"' "$JSON" >/dev/null

	# Generic hostnames are deliberately not merged because multiple unrelated
	# devices commonly advertise the same factory/default name.
	STATE="$TMP/generic-state.tsv"
	JSON="$TMP/generic-statistics.json"
	printf '%s\n' '1788000000 aa:bb:cc:dd:ee:31 192.168.1.30 iPhone *' >"$LEASES"
	cat >"$LOG" <<'DATA'
snapshot	fixture	udp	128	0	0	0	0	0
commit
snapshot	fixture	udp	128	1	0	0	1	0
client	192.168.1.30	1	0
commit
DATA
	ss_statistics_awk -v state_file="$STATE" -v json_file="$JSON" -v lease_file="$LEASES" -v arp_file="$ARP" -v generation_seed='generation-generic' -v fixed_now=1787950800 <"$LOG"
	printf '%s\n' '1788000000 aa:bb:cc:dd:ee:32 192.168.1.30 iPhone *' >"$LEASES"
	cat >"$LOG" <<'DATA'
snapshot	fixture	udp	128	0	0	0	0	0
commit
snapshot	fixture	udp	128	1	0	0	1	0
client	192.168.1.30	1	0
commit
DATA
	ss_statistics_awk -v state_file="$STATE" -v json_file="$JSON" -v lease_file="$LEASES" -v arp_file="$ARP" -v generation_seed='unused-generation' -v fixed_now=1787950861 <"$LOG"
	ss_spec_assert_file_contains "$JSON" '"id":"aa:bb:cc:dd:ee:31"'
	ss_spec_assert_file_contains "$JSON" '"id":"aa:bb:cc:dd:ee:32"'
)

ss_case_statistics_modules() (
	set -eu
	STATISTICS_DIR="$SS_SPEC_ROOT/files/usr/lib/safeshield/statistics"
	STATSD="$SS_SPEC_ROOT/files/usr/libexec/safeshield-statsd"
	POLL_HELPER="$SS_SPEC_ROOT/files/usr/libexec/safeshield-stats-poll"
	IDENTITY_HELPER="$SS_SPEC_ROOT/files/usr/libexec/safeshield-stats-identities"
	for module in \
		00-common.awk \
		10-recovery.awk \
		20-identity.awk \
		30-aggregate.awk \
		40-persistence.awk \
		50-output.awk \
		90-main.awk; do
		[ -s "$STATISTICS_DIR/$module" ]
		ss_spec_assert_file_contains "$STATSD" "-f \"\$SS_STATSD_AWK_DIR/$module\""
	done
	[ ! -e "$SS_SPEC_ROOT/files/usr/lib/safeshield/statistics.awk" ]
	[ -x "$POLL_HELPER" ]
	[ -x "$IDENTITY_HELPER" ]
	ss_spec_assert_file_contains "$POLL_HELPER" "ubus.call('dnsmasq', 'safeshield_stats', {})"
	ss_spec_assert_file_contains "$POLL_HELPER" 'uint_or_null(data.schema) != 1'
	ss_spec_assert_file_contains "$POLL_HELPER" "type(data.totals) != 'object'"
	ss_spec_assert_file_contains "$POLL_HELPER" "type(data.clients) != 'array'"
	ss_spec_assert_file_contains "$POLL_HELPER" 'untracked_blocked'
	ss_spec_assert_file_not_contains "$POLL_HELPER" 'smartsafehub_stats'
	ss_spec_assert_file_contains "$STATSD" 'SS_STATSD_POLL_COMMAND'
	ss_spec_assert_file_contains "$STATSD" 'SS_STATSD_IDENTITY_COMMAND'
	ss_spec_assert_file_contains "$IDENTITY_HELPER" "conn.call('dhcp', 'ipv6leases', {})"
	ss_spec_assert_file_contains "$SS_SPEC_ROOT/Makefile" '$(INSTALL_BIN) ./files/usr/libexec/safeshield-stats-poll $(1)/usr/libexec/safeshield-stats-poll'
	ss_spec_assert_file_contains "$SS_SPEC_ROOT/Makefile" '$(INSTALL_BIN) ./files/usr/libexec/safeshield-stats-identities $(1)/usr/libexec/safeshield-stats-identities'
	ss_spec_assert_file_contains "$SS_SPEC_ROOT/Makefile" '$(INSTALL_DATA) ./files/usr/lib/safeshield/statistics/*.awk $(1)/usr/lib/safeshield/statistics/'
)

ss_case_statistics_upload_projection() (
	set -eu
	TMP="$(ss_spec_tmpdir)"
	trap 'rm -rf "$TMP"' EXIT HUP INT TERM
	STATE="$TMP/state.tsv"
	JSON="$TMP/statistics.json"
	UPLOAD="$TMP/upload.json"
	LEASES="$TMP/dhcp.leases"
	INPUT="$TMP/source.tsv"
	printf '%s\n' '1789000000 aa:bb:cc:dd:ee:ff 192.168.1.20 iphone *' >"$LEASES"

	cat >"$INPUT" <<'DATA'
snapshot	epoch-upload	udp+tcp	128	1	0	0	0	0
client	192.168.1.20	0	0
commit
DATA
	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v upload_json_file="$UPLOAD" \
		-v upload_window_hours=2 \
		-v generation_seed='generation-upload' \
		-v lease_file="$LEASES" \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v fixed_now=1787950800 \
		<"$INPUT"

	cat >"$INPUT" <<'DATA'
snapshot	epoch-upload	udp+tcp	128	1	0	0	5	1
client	192.168.1.20	5	1
commit
DATA
	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v upload_json_file="$UPLOAD" \
		-v upload_window_hours=2 \
		-v generation_seed='generation-upload' \
		-v lease_file="$LEASES" \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v fixed_now=1787950860 \
		<"$INPUT"

	cat >"$INPUT" <<'DATA'
snapshot	epoch-upload	udp+tcp	128	1	0	0	12	2
client	192.168.1.20	12	2
commit
DATA
	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v upload_json_file="$UPLOAD" \
		-v upload_window_hours=2 \
		-v generation_seed='generation-upload' \
		-v lease_file="$LEASES" \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v fixed_now=1787954460 \
		<"$INPUT"

	cat >"$INPUT" <<'DATA'
snapshot	epoch-upload	udp+tcp	128	1	0	0	20	3
client	192.168.1.20	20	3
commit
DATA
	ss_statistics_awk \
		-v state_file="$STATE" \
		-v json_file="$JSON" \
		-v upload_json_file="$UPLOAD" \
		-v upload_window_hours=2 \
		-v generation_seed='generation-upload' \
		-v lease_file="$LEASES" \
		-v snapshot_interval=60 \
		-v retention_hours=168 \
		-v fixed_now=1787958060 \
		<"$INPUT"

	ss_spec_assert_file_contains "$JSON" '"schema":{"name":"safeshield.statistics","version":3}'
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":20,"blocked":3}'
	ss_spec_assert_file_contains "$UPLOAD" '"schema":{"name":"safeshield.statistics","version":3}'
	ss_spec_assert_file_contains "$UPLOAD" '"generation_id":"generation-upload"'
	ss_spec_assert_file_contains "$UPLOAD" '"totals":{"queries":15,"blocked":2}'
	ss_spec_assert_file_contains "$UPLOAD" '"id":"aa:bb:cc:dd:ee:ff","mac":"aa:bb:cc:dd:ee:ff","ip":"192.168.1.20","hostname":"iphone","identified":true,"queries":15,"blocked":2'
	ss_spec_assert_file_contains "$UPLOAD" '"identities":[{"type":"mac","value":"aa:bb:cc:dd:ee:ff"}]'
	ss_spec_assert_file_contains "$UPLOAD" '"bucket_start":1787954400,"queries":7,"blocked":1'
	ss_spec_assert_file_contains "$UPLOAD" '"bucket_start":1787958000,"queries":8,"blocked":1'
	! grep -F '"bucket_start":1787950800' "$UPLOAD" >/dev/null
	ss_spec_assert_eq "$(sed -n 's/.*"snapshot_seq":\([0-9][0-9]*\).*/\1/p' "$UPLOAD")" "$(sed -n 's/.*"snapshot_seq":\([0-9][0-9]*\).*/\1/p' "$JSON")"
)

# Verifies that caching the retention sweep never leaves expired history in
# the local JSON, the persisted state, or the short cloud upload projection.
ss_case_statistics_retention_cache() (
	set -eu
	TMP="$(ss_spec_tmpdir)"
	trap 'rm -rf "$TMP"' EXIT HUP INT TERM
	STATE="$TMP/state.tsv"
	JSON="$TMP/statistics.json"
	UPLOAD="$TMP/upload.json"
	INPUT="$TMP/input.tsv"
	LEASES="$TMP/dhcp.leases"
	: >"$LEASES"
	cat >"$INPUT" <<'DATA'
snapshot	fixture	udp	128	0	0	0	0	0
commit
snapshot	fixture	udp	128	1	0	0	1	0
client	192.168.1.1	1	0
commit
snapshot	fixture	udp	128	1	0	0	2	0
client	192.168.1.1	2	0
commit
snapshot	fixture	udp	128	1	0	0	3	0
client	192.168.1.1	3	0
commit
DATA
	ss_statistics_awk \
		-v state_file="$STATE" -v json_file="$JSON" \
		-v upload_json_file="$UPLOAD" -v lease_file="$LEASES" \
		-v snapshot_interval=1 -v retention_hours=2 \
		-v upload_window_hours=1 -v provisional_retention_hours=2 \
		-v generation_seed='retention-test' \
		-v fixed_now=1787947200 -v fixed_step=3600 <"$INPUT"

	# The final event is in the third hour. The two-hour retention window
	# contains exactly the second and third events.
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":2,"blocked":0}'
	ss_spec_assert_file_contains "$JSON" '"retention_hours":2'
	ss_spec_assert_file_contains "$UPLOAD" '"totals":{"queries":1,"blocked":0}'
	! grep -F 'bucket' "$STATE" | grep -F '1787950800' >/dev/null
	ss_spec_assert_file_contains "$STATE" "$(printf 'bucket\t1787958000\t1\t0')"
)

# A corrupt historical client bucket must never hold newer valid router data
# hostage during a full cloud upload. The raw state stays available to debug.
ss_case_statistics_historical_inconsistency_recovery() (
	set -eu
	TMP="$(ss_spec_tmpdir)"
	trap 'rm -rf "$TMP"' EXIT HUP INT TERM
	STATE="$TMP/state.tsv"
	JSON="$TMP/statistics.json"
	UPLOAD="$TMP/upload.json"
	LEASES="$TMP/leases"
	: >"$LEASES"
	cat >"$STATE" <<'STATE'
meta	1794034800	1794389700	10	2	0	0	6	1794389700	1	0	0	0	0	generation-recovery	135290	135290
bucket	1794034800	0	0
bucket	1794387600	10	2
device	aa:bb:cc:dd:ee:ff	aa:bb:cc:dd:ee:ff	192.168.1.20	phone	10	3	*	*
device_bucket	aa:bb:cc:dd:ee:ff	1794034800	6	2
device_bucket	aa:bb:cc:dd:ee:ff	1794387600	4	1
device	ip:192.168.1.30	*	192.168.1.30	*	3	1	*	*
device_bucket	ip:192.168.1.30	1794387600	3	1
STATE
	ss_statistics_awk -v state_file="$STATE" -v json_file="$JSON" \
		-v upload_json_file="$UPLOAD" -v lease_file="$LEASES" \
		-v snapshot_interval=60 -v retention_hours=168 \
		-v upload_window_hours=2 -v fixed_now=1794389810 </dev/null

	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":10,"blocked":2}'
	ss_spec_assert_file_contains "$JSON" '"sanitized_hours":1'
	ss_spec_assert_file_contains "$UPLOAD" '"sanitized_hours":0'
	ss_spec_assert_file_contains "$JSON" '"bucket_start":1794034800,"queries":0,"blocked":0'
	ss_spec_assert_file_contains "$JSON" '"id":"aa:bb:cc:dd:ee:ff","mac":"aa:bb:cc:dd:ee:ff","ip":"192.168.1.20","hostname":"phone","identified":true,"queries":4,"blocked":1'
	ss_spec_assert_file_contains "$JSON" '"id":"unknown","mac":"","ip":"","hostname":"Unknown devices","identified":false,"queries":3,"blocked":1'
	ss_spec_assert_file_contains "$UPLOAD" '"totals":{"queries":10,"blocked":2}'
	ss_spec_assert_file_contains "$STATE" "$(printf 'device_bucket\taa:bb:cc:dd:ee:ff\t1794034800\t6\t2')"
	! grep -F '"bucket_start":1794034800,"queries":6' "$JSON" >/dev/null
	# Restarting while the same bad flash-backed hour remains still produces
	# a valid full snapshot. No manual reset or 7-day wait is necessary.
	ss_statistics_awk -v state_file="$STATE" -v json_file="$JSON" \
		-v upload_json_file="$UPLOAD" -v lease_file="$LEASES" \
		-v snapshot_interval=60 -v retention_hours=168 \
		-v upload_window_hours=2 -v fixed_now=1794389870 </dev/null
	ss_spec_assert_file_contains "$JSON" '"sanitized_hours":1'
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":10,"blocked":2}'
)

# A source client can return with an older counter baseline than the global
# dnsmasq epoch. Skip that poll's attribution and resume on the next good poll.
ss_case_statistics_source_delta_overrun_guard() (
	set -eu
	TMP="$(ss_spec_tmpdir)"
	trap 'rm -rf "$TMP"' EXIT HUP INT TERM
	STATE="$TMP/state.tsv"
	JSON="$TMP/statistics.json"
	UPLOAD="$TMP/upload.json"
	LEASES="$TMP/leases"
	INPUT="$TMP/poll.tsv"
	printf '%s\n' '1789000000 aa:bb:cc:dd:ee:ff 192.168.1.20 phone *' >"$LEASES"
	cat >"$INPUT" <<'DATA'
snapshot	one-epoch	udp	128	1	0	0	10	2
client	192.168.1.20	4	1
commit
DATA
	ss_statistics_awk -v state_file="$STATE" -v json_file="$JSON" \
		-v upload_json_file="$UPLOAD" -v lease_file="$LEASES" \
		-v fixed_now=1787950800 <"$INPUT"
	cat >"$INPUT" <<'DATA'
snapshot	one-epoch	udp	128	1	0	0	20	5
client	192.168.1.20	22	7
commit
DATA
	ss_statistics_awk -v state_file="$STATE" -v json_file="$JSON" \
		-v upload_json_file="$UPLOAD" -v lease_file="$LEASES" \
		-v fixed_now=1787950860 <"$INPUT"
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":10,"blocked":3}'
	ss_spec_assert_file_contains "$JSON" '"sanitized_hours":0'
	! grep -F '"queries":18,"blocked":6' "$STATE" >/dev/null
	cat >"$INPUT" <<'DATA'
snapshot	one-epoch	udp	128	1	0	0	27	7
client	192.168.1.20	26	8
commit
DATA
	ss_statistics_awk -v state_file="$STATE" -v json_file="$JSON" \
		-v upload_json_file="$UPLOAD" -v lease_file="$LEASES" \
		-v fixed_now=1787950920 <"$INPUT"
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":17,"blocked":5}'
	ss_spec_assert_file_contains "$JSON" '"id":"aa:bb:cc:dd:ee:ff","mac":"aa:bb:cc:dd:ee:ff","ip":"192.168.1.20","hostname":"phone","identified":true,"queries":4,"blocked":1'
	ss_spec_assert_file_contains "$JSON" '"sanitized_hours":0'
)

# Two individually valid clients can jointly exceed the router count, and an
# invalid blocked total must not break the JSON schema or poison other hours.
ss_case_statistics_aggregate_hour_guard() (
	set -eu
	TMP="$(ss_spec_tmpdir)"
	trap 'rm -rf "$TMP"' EXIT HUP INT TERM
	STATE="$TMP/state.tsv"
	JSON="$TMP/statistics.json"
	LEASES="$TMP/leases"
	: >"$LEASES"
	cat >"$STATE" <<'STATE'
meta	1787950800	1787954400	7	9	0	0	6	1787954400
bucket	1787950800	2	5
bucket	1787954400	5	4
device	aa:bb:cc:dd:ee:ff	aa:bb:cc:dd:ee:ff	192.168.1.20	phone	4	2	*	*
device_bucket	aa:bb:cc:dd:ee:ff	1787950800	2	1
device_bucket	aa:bb:cc:dd:ee:ff	1787954400	2	1
device	11:22:33:44:55:66	11:22:33:44:55:66	192.168.1.30	laptop	5	2	*	*
device_bucket	11:22:33:44:55:66	1787950800	1	1
device_bucket	11:22:33:44:55:66	1787954400	4	1
STATE
	ss_statistics_awk -v state_file="$STATE" -v json_file="$JSON" \
		-v lease_file="$LEASES" -v fixed_now=1787954400 </dev/null
	ss_spec_assert_file_contains "$JSON" '"totals":{"queries":7,"blocked":6}'
	ss_spec_assert_file_contains "$JSON" '"bucket_start":1787950800,"queries":2,"blocked":2'
	ss_spec_assert_file_contains "$JSON" '"sanitized_hours":2'
	# The second hour has six client queries but only five router queries.
	# Both affected hours must be isolated without changing router counters.
	! grep -F '"bucket_start":1787950800,"queries":2,"blocked":1' "$JSON" >/dev/null
)

# Capacity overflow is an anonymous aggregate, not an invalid non-MAC client.
ss_case_statistics_overflow_identity_projection() (
	set -eu
	TMP="$(ss_spec_tmpdir)"
	trap 'rm -rf "$TMP"' EXIT HUP INT TERM
	STATE="$TMP/state.tsv"
	JSON="$TMP/statistics.json"
	LEASES="$TMP/leases"
	: >"$LEASES"
	cat >"$STATE" <<'STATE'
meta	1787950800	1787950800	10	3	0	0	6	1787950800
device	other	*	*	Other devices	4	1	*	*
device_bucket	other	1787950800	4	1
bucket	1787950800	10	3
source	epoch	udp	128	1	0	10	3	1	0	0	5
STATE
	ss_statistics_awk -v state_file="$STATE" -v json_file="$JSON" \
		-v lease_file="$LEASES" -v fixed_now=1787950800 </dev/null
	ss_spec_assert_file_contains "$JSON" '"id":"unknown","mac":"","ip":"","hostname":"Unknown devices","identified":false,"queries":4,"blocked":1'
	ss_spec_assert_file_not_contains "$JSON" '"id":"other"'
	ss_spec_assert_file_contains "$JSON" '"sanitized_hours":0'
	ss_spec_assert_file_contains "$JSON" '"untracked_queries":0,"untracked_blocked":0'
	ss_spec_assert_file_contains "$STATE" "$(printf 'source\tepoch\tudp\t128\t1\t0\t10\t3\t1\t0\t0\t5')"
)
