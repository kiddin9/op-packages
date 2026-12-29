#!/bin/sh

# DHCP leases and static hosts to hosts

. /lib/functions.sh
. /usr/share/kwall/utils.sh
LOCK_FILE=${LOCK_PATH}/${CONFIG}_lease2hosts.lock
DNSMASQ_LEASE_FILE=$(uci -q get 'dhcp.@dnsmasq[0].leasefile')
DNSMASQ_LEASE_FILE=${DNSMASQ_LEASE_FILE:-/tmp/dhcp.leases}
ODHCPD_LEASE_FILE=$(uci -q get dhcp.odhcpd.leasefile)
ODHCPD_LEASE_FILE=${ODHCPD_LEASE_FILE:-/tmp/odhcpd.leases}
HOSTS_FILE="$TMP_PATH2/dhcp-hosts"
TMP_FILE="${HOSTS_FILE}.tmp.$$"

exec 9>"$LOCK_FILE"
flock -n 9 || exit 0

read_static_host() {
	local name ip
	config_get name "$1" name
	config_get ip "$1" ip
	[ -n "$name" ] && [ "$name" != "*" ] && [ -n "$ip" ] && [ "$ip" != "ignore" ] || return
	printf '%s %s\n' "$ip" "$name"
}

# Static DHCP configuration only needs to be read once at startup.
STATIC_HOSTS=$(
	config_load dhcp
	config_foreach read_static_host host
)

read_odhcpd_leases() {
	[ -f "$ODHCPD_LEASE_FILE" ] || return
	awk -v now="$(date +%s)" '
		function valid_name(name) {
			return name ~ /^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$/
		}
		# State records: # interface DUID IAID hostname expiry assigned length address/prefix ...
		$1 == "#" {
			if (NF < 9 || !valid_name($5) || ($6 != -1 && $6 <= now))
				next
			# Only host addresses, never delegated IPv6 prefixes.
			if (!(($4 == "ipv4" && $8 == 32) || ($4 != "ipv4" && $8 == 128)))
				next
			for (i = 9; i <= NF; i++) {
				split($i, addr, "/")
				print addr[1] " " $5
			}
			next
		}
		# Older odhcpd versions also include hosts-format lines, with optional aliases.
		NF >= 2 && $1 ~ /^[0-9a-fA-F:.]+$/ {
			for (i = 2; i <= NF && $i !~ /^#/; i++)
				if (valid_name($i))
					print $1 " " $i
		}
	' "$ODHCPD_LEASE_FILE"
}

reload_dnsmasq_pids() {
	local pidfile pid
	find "$TMP_PATH/acl" -type f -name 'dnsmasq.pid' 2>/dev/null | while IFS= read -r pidfile; do
		if [ -s "$pidfile" ]; then
			IFS= read -r pid < "$pidfile"
			if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
				kill -HUP "$pid"
			fi
		fi
	done
}

ensure_overall_conf_dirs() {
	local conf_file="$1" dir changed=0
	[ -f "$conf_file" ] || return 1
	for dir in $(uci -q get adblock.global.adb_dnsdir) /tmp/dnsmasq.d /tmp/dnsmasq.*.d; do
		dir="${dir%/}"
		[ -n "$dir" ] && [ -d "$dir" ] || continue
		set -- "$dir"/*.overall
		[ -f "$1" ] || continue
		if ! grep -qFx "conf-dir=${dir},*.overall" "$conf_file" 2>/dev/null; then
			printf 'conf-dir=%s,*.overall\n' "$dir" >> "$conf_file"
			changed=1
		fi
	done
	[ "$changed" = "1" ] && return 0 || return 1
}

has_any_overall_file() {
	local conf_file="$1" dir
	for dir in $(awk -F '=' '/^conf-dir=.*,\*\.overall$/ {sub(/,.*/, "", $2); print $2}' "$conf_file" 2>/dev/null) \
	           $(uci -q get adblock.global.adb_dnsdir) /tmp/dnsmasq.d /tmp/dnsmasq.*.d; do
		dir="${dir%/}"
		[ -n "$dir" ] && [ -d "$dir" ] || continue
		set -- "$dir"/*.overall
		[ -f "$1" ] && return 0
	done
	return 1
}

kill_verified_dnsmasq() {
	local p="$1" conf_file="$2" _w
	[ -n "$p" ] && [ -r "/proc/$p/cmdline" ] || return 0
	tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -qF "$conf_file" || return 0
	if kill "$p" 2>/dev/null; then
		for _w in 1 2 3 4 5; do
			kill -0 "$p" 2>/dev/null && ! grep -q "^State:.*Z" "/proc/$p/status" 2>/dev/null || break
			sleep 0.1 2>/dev/null || sleep 1
		done
		kill -0 "$p" 2>/dev/null && kill -9 "$p" 2>/dev/null
	fi
}

sync_overall_dnsmasq() {
	local _adb_pid=""
	if [ -s "/var/run/adblock/adblock.pid" ]; then
		read -r _adb_pid < "/var/run/adblock/adblock.pid" 2>/dev/null
		[ -n "$_adb_pid" ] && kill -0 "$_adb_pid" 2>/dev/null && return 0
	fi
	(
		exec 8>"${LOCK_PATH}/${CONFIG}_dnsmasq_sync.lock"
		flock -x 8
		local conf_file pid_file state_file sf i line1 sf_pid pf_pid cur_pid last_state last_pid last_sig cur_sig conf_added cmd new_pid stime
		for conf_file in "$TMP_PATH"/acl/*/dnsmasq.conf; do
			[ -f "$conf_file" ] || continue
			pid_file="${conf_file%.conf}.pid"
			state_file="${conf_file%/*}/.overall_state"
			sf=""
			for i in "$TMP_SCRIPT_FUNC_PATH"/*; do
				[ -f "$i" ] && grep -qF "$conf_file" "$i" 2>/dev/null && { sf="$i"; break; }
			done
			sf_pid=""
			if [ -n "$sf" ]; then
				read -r line1 < "$sf" 2>/dev/null
				case "$line1" in [0-9]*) sf_pid="$line1" ;; esac
			fi
			pf_pid=""
			[ -s "$pid_file" ] && read -r pf_pid < "$pid_file" 2>/dev/null
			cur_pid="${sf_pid:-$pf_pid}"
			conf_added=0
			ensure_overall_conf_dirs "$conf_file" && conf_added=1
			cur_sig=""
			if has_any_overall_file "$conf_file"; then
				cur_sig="$(lua "$APP_PATH/helper_dnsmasq.lua" overall_sig -DNSMASQ_CONF_FILE "$conf_file" 2>/dev/null)"
			fi
			if [ ! -f "$state_file" ] && [ "$conf_added" = "0" ]; then
				printf '%s|%s\n' "$cur_pid" "$cur_sig" > "${state_file}.tmp.$$" && mv -f "${state_file}.tmp.$$" "$state_file"
				continue
			fi
			last_pid=""
			last_sig=""
			if [ -f "$state_file" ]; then
				read -r last_state < "$state_file" 2>/dev/null
				last_pid="${last_state%%|*}"
				last_sig="${last_state#*|}"
			fi
			if [ "$conf_added" = "0" ] && [ "$cur_sig" = "$last_sig" ]; then
				if [ -n "$cur_pid" ] && [ "$cur_pid" != "$last_pid" ]; then
					printf '%s|%s\n' "$cur_pid" "$cur_sig" > "${state_file}.tmp.$$" && mv -f "${state_file}.tmp.$$" "$state_file"
				fi
				continue
			fi
			kill_verified_dnsmasq "$sf_pid" "$conf_file"
			[ -n "$pf_pid" ] && [ "$pf_pid" != "$sf_pid" ] && kill_verified_dnsmasq "$pf_pid" "$conf_file"
			rm -f "$pid_file" 2>/dev/null
			if [ -n "$sf" ]; then
				cmd=$(sed '1,2d' "$sf" 2>/dev/null)
				if [ -n "$cmd" ]; then
					new_pid=$(sh -c "${cmd} </dev/null 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- & echo \$!" 8>&- 9>&- 2>/dev/null)
					if [ -n "$new_pid" ]; then
						sleep 0.05 2>/dev/null || true
						stime=$(get_process_start_time "$new_pid")
						printf '%s\n%s\n%s\n' "$new_pid" "$stime" "$cmd" > "${sf}.tmp.$$" && mv -f "${sf}.tmp.$$" "$sf"
						rm -f "${TMP_PATH}/script_rstats/$(basename "$sf").count" 2>/dev/null
						cur_pid="$new_pid"
					fi
				fi
			elif [ -n "$cur_pid" ]; then
				dnsmasq -C "$conf_file" -x "$pid_file" 8>&- 9>&- >/dev/null 2>&1
				[ -s "$pid_file" ] && read -r cur_pid < "$pid_file" 2>/dev/null
			fi
			printf '%s|%s\n' "$cur_pid" "$cur_sig" > "${state_file}.tmp.$$" && mv -f "${state_file}.tmp.$$" "$state_file"
		done
	)
}

_tick=0
while true; do
	[ -d "$TMP_PATH" ] && [ "$(get_cache_var "ENABLED_DEFAULT_ACL")" = "1" ] || exit 0
	sync_overall_dnsmasq

	if [ "$((_tick % 4))" -eq 0 ]; then
		{
			[ -n "$STATIC_HOSTS" ] && printf '%s\n' "$STATIC_HOSTS"
			if [ -f "$DNSMASQ_LEASE_FILE" ]; then
				awk 'NF >= 4 && $4 != "*" {print $3" "$4}' "$DNSMASQ_LEASE_FILE"
			fi
			read_odhcpd_leases
		} | sort -u > "$TMP_FILE"
		if [ -s "$TMP_FILE" ]; then
			if [ ! -f "$HOSTS_FILE" ] || ! cmp -s "$TMP_FILE" "$HOSTS_FILE"; then
				mv "$TMP_FILE" "$HOSTS_FILE"
				reload_dnsmasq_pids
			else
				rm -f "$TMP_FILE"
			fi
		else
			if [ -s "$HOSTS_FILE" ]; then
				: > "$HOSTS_FILE"
				reload_dnsmasq_pids
			fi
			rm -f "$TMP_FILE"
		fi
	fi

	_tick=$(( (_tick + 1) % 4 ))
	sleep 15 9>&-

done 2>/dev/null
