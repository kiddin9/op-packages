#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Copyright 2025-2026 Lucas Albers <lucas.b.albers@gmail.com>
#
# Feed shell status and self-test. Source after fwlive-logging.sh.

weak_device_detected() {
	# Path overrides are test hooks; production defaults stay in procfs.
	_meminfo=${FWLIVE_MEMINFO_PATH:-/proc/meminfo}
	_cpuinfo=${FWLIVE_CPUINFO_PATH:-/proc/cpuinfo}
	_mem_total=
	if [ -r "$_meminfo" ]; then
		while IFS= read -r _line; do
			case "$_line" in
				MemTotal:*)
					_mem_total=${_line#MemTotal:}
					while :; do
						case "$_mem_total" in
							[[:space:]]*) _mem_total=${_mem_total#?} ;;
							*) break ;;
						esac
					done
					_mem_total=${_mem_total%%[[:space:]]*}
					break
					;;
			esac
		done <"$_meminfo" || :
	fi

	_cores=0
	_cpu_valid=0
	if [ -r "$_cpuinfo" ]; then
		while IFS= read -r _line; do
			case "$_line" in
				processor[[:space:]]*:*)
					_cores=$((_cores + 1))
					_cpu_valid=1
					;;
			esac
		done <"$_cpuinfo" || :
	fi

	case "$_mem_total" in
		''|*[!0-9]*) printf 'false\n'; return 0 ;;
	esac
	[ "$_cpu_valid" = 1 ] || { printf 'false\n'; return 0; }
	# MemTotal is reported in KiB; 256 MiB is 262144 KiB.
	if [ "$_mem_total" -lt 262144 ] || [ "$_cores" -le 1 ]; then
		printf 'true\n'
	else
		printf 'false\n'
	fi
}

logging_blockers_append() {
	blocker="$1"
	[ -n "$blocker" ] || return 0
	esc=$(printf '%s' "$blocker" | json_escape)
	if [ -n "$LOGGING_BLOCKERS" ]; then
		LOGGING_BLOCKERS="${LOGGING_BLOCKERS},"
	fi
	LOGGING_BLOCKERS="${LOGGING_BLOCKERS}\"${esc}\""
}

logging_warnings_append() {
	warning="$1"
	[ -n "$warning" ] || return 0
	esc=$(printf '%s' "$warning" | json_escape)
	if [ -n "$LOGGING_WARNINGS" ]; then
		LOGGING_WARNINGS="${LOGGING_WARNINGS},"
	fi
	LOGGING_WARNINGS="${LOGGING_WARNINGS}\"${esc}\""
}

# The status builder computes readiness once before collecting blockers.
collect_logging_blockers() {
	zone="$1"
	LOGGING_BLOCKERS=''

	[ -n "$zone" ] || logging_blockers_append "$WAN_ZONE_LOOKUP_ERROR"
	[ "$NF_LOG_IPV4_READY" = true ] || logging_blockers_append 'nf_log_ipv4_missing'
	[ "$NF_LOG_IPV6_READY" = true ] || logging_blockers_append 'nf_log_ipv6_missing'

	# Report via LOGGING_BLOCKERS, not exit status: return 1 would abort
	# build_logging_status_json under set -e.
	return 0
}

legacy_iptables_active() {
	for _path in \
		"${FWLIVE_IP_TABLES_NAMES_PATH:-/proc/net/ip_tables_names}" \
		"${FWLIVE_IP6_TABLES_NAMES_PATH:-/proc/net/ip6_tables_names}"; do
		if [ -r "$_path" ] && grep -q '[^[:space:]]' "$_path" 2>/dev/null; then
			return 0
		fi
	done
	return 1
}

collect_logging_warnings() {
	LOGGING_WARNINGS=''

	# Diagnostic only: supported releases use nftables, but a registered legacy
	# iptables table can still exist in the namespace visible to rpcd. LuCI
	# surfaces this warning in the backend label; it must not affect readiness
	# or the enable gate. A registered table can come from a loaded module even
	# when it has no rules, so this is inventory evidence, not proof of traffic.
	legacy_iptables_active && logging_warnings_append 'legacy_iptables_detected'

	# Report via LOGGING_WARNINGS, not exit status.
	return 0
}

build_logging_status_json() {
	find_wan_zone_section_state
	zone=$WAN_ZONE_FOUND
	candidates=$(wan_zone_diagnostic_json)
	compute_nf_log_state
	# Empty zone / unset log bit are valid; set -e cannot apply.
	log_val=$(wan_zone_log_value "$zone") || log_val=
	# Unset log_limit is a valid empty value; uci -q get exits 1.
	limit_val=
	if [ -n "$zone" ]; then
		limit_val=$(uci -q get "firewall.${zone}.log_limit" 2>/dev/null || true)
	fi
	wan_log=false
	if wan_filter_log_enabled "$log_val"; then
		wan_log=true
	fi

	nf4=$NF_LOG_IPV4_READY
	nf6=$NF_LOG_IPV6_READY

	collect_logging_blockers "$zone"
	blockers="[${LOGGING_BLOCKERS:-}]"
	collect_logging_warnings
	warnings="[${LOGGING_WARNINGS:-}]"

	ready=false
	if [ -n "$zone" ] && [ "$wan_log" = true ] && [ "$nf4" = true ] && [ "$nf6" = true ]; then
		ready=true
	fi
	weak_device=false
	[ "$(weak_device_detected)" = true ] && weak_device=true

	zone_json=$(json_null_or_string "$zone")
	limit_json=$(json_null_or_string "$limit_val")

	printf '{"wan_zone":%s,"wan_zone_candidates":%s,"wan_log":%s,"wan_log_limit":%s,"nf_log_ipv4":%s,"nf_log_ipv6":%s,"ready":%s,"weak_device":%s,"blockers":%s,"warnings":%s}' \
		"$zone_json" "$candidates" "$wan_log" "$limit_json" "$nf4" "$nf6" "$ready" "$weak_device" "$blockers" "$warnings"
}

run_logging_selftest() {
	if wan_filter_log_enabled ''; then
		echo 'wan_filter_log_enabled empty: expected false' >&2
		return 1
	fi
	if ! wan_filter_log_enabled '1'; then
		echo 'wan_filter_log_enabled 1: expected true' >&2
		return 1
	fi
	if ! wan_filter_log_enabled '3'; then
		echo 'wan_filter_log_enabled 3: expected true' >&2
		return 1
	fi
	if wan_filter_log_enabled '2'; then
		echo 'wan_filter_log_enabled 2: expected false' >&2
		return 1
	fi
	for leading_value in 011 010 08 0; do
		if ! wan_filter_log_decimal "$leading_value" >/dev/null; then
			echo "wan_filter_log_decimal $leading_value: expected decimal digits" >&2
			return 1
		fi
	done
	if wan_filter_log_enabled '08' || wan_filter_log_enabled '010'; then
		echo 'leading-zero even values: expected false' >&2
		return 1
	fi
	if ! wan_filter_log_enabled '011'; then
		echo 'leading-zero odd value: expected true' >&2
		return 1
	fi

	got=$(wan_filter_log_target_value '')
	if [ "$got" != '1' ]; then
		echo "wan_filter_log_target_value empty: expected 1 got $got" >&2
		return 1
	fi

	got=$(wan_filter_log_target_value '2')
	if [ "$got" != '3' ]; then
		echo "wan_filter_log_target_value 2: expected 3 got $got" >&2
		return 1
	fi

	got=$(wan_filter_log_target_value '1')
	if [ "$got" != '1' ]; then
		echo "wan_filter_log_target_value 1: expected 1 got $got" >&2
		return 1
	fi
	got=$(wan_filter_log_target_value '08')
	if [ "$got" != '9' ]; then
		echo "wan_filter_log_target_value 08: expected 9 got $got" >&2
		return 1
	fi
	got=$(wan_filter_log_target_value '011')
	if [ "$got" != '11' ]; then
		echo "wan_filter_log_target_value 011: expected 11 got $got" >&2
		return 1
	fi

	# Disable clears bit 0 only: log=3 -> 2; log=1 -> delete (empty).
	got=$(wan_filter_log_clear_value '3')
	if [ "$got" != '2' ]; then
		echo "wan_filter_log_clear_value 3: expected 2 got $got" >&2
		return 1
	fi

	got=$(wan_filter_log_clear_value '1')
	if [ -n "$got" ]; then
		echo "wan_filter_log_clear_value 1: expected empty got $got" >&2
		return 1
	fi

	got=$(wan_filter_log_clear_value '2')
	if [ "$got" != '2' ]; then
		echo "wan_filter_log_clear_value 2: expected 2 got $got" >&2
		return 1
	fi

	got=$(wan_filter_log_clear_value '010')
	if [ "$got" != '10' ]; then
		echo "wan_filter_log_clear_value 010: expected 10 got $got" >&2
		return 1
	fi
	got=$(wan_filter_log_clear_value '0')
	if [ -n "$got" ]; then
		echo "wan_filter_log_clear_value 0: expected empty got $got" >&2
		return 1
	fi

	# Oversized/malformed digit runs reject before arithmetic.
	# Do not assert a host-specific wrap integer.
	if wan_filter_log_decimal '12345678901234567890' >/dev/null; then
		echo 'wan_filter_log_decimal 20-digit: expected reject' >&2
		return 1
	fi
	if wan_filter_log_decimal '12a3' >/dev/null; then
		echo 'wan_filter_log_decimal malformed: expected reject' >&2
		return 1
	fi
	got=$(wan_filter_log_target_value '12345678901234567890')
	if [ "$got" != '1' ]; then
		echo "enable oversized log: expected 1 got $got" >&2
		return 1
	fi
	got=$(wan_filter_log_clear_value '12345678901234567890')
	if [ -n "$got" ]; then
		echo "disable oversized log: expected empty got $got" >&2
		return 1
	fi

	# Enable/disable parity around multi-bit values.
	got=$(wan_filter_log_target_value '2')
	if [ "$got" != '3' ]; then
		echo "enable from 2: expected 3 got $got" >&2
		return 1
	fi
	got=$(wan_filter_log_clear_value '3')
	if [ "$got" != '2' ]; then
		echo "disable from 3: expected 2 got $got" >&2
		return 1
	fi

	return 0
}
