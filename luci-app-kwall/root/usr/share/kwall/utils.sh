#!/bin/sh
# Copyright (C) 2022-2025 xiaorouji
# Copyright (C) 2026 Openwrt-Passwall Organization
# Copyright (C) 2026 kiddin9

CONFIG=kwall
DIRECT_GID=9922
APP_PATH=/usr/share/${CONFIG}
TMP_PATH=/tmp/etc/${CONFIG}
TMP_PATH2=${TMP_PATH}_tmp
LOCK_PATH=/var/lock
LOG_FILE=/tmp/log/${CONFIG}.log
TMP_ACL_PATH=${TMP_PATH}/acl
TMP_BIN_PATH=${TMP_PATH}/bin
TMP_IFACE_PATH=${TMP_PATH}/iface
TMP_SCRIPT_FUNC_PATH=${TMP_PATH}/script_func
RULES_PATH=/usr/share/${CONFIG}/rules
USER_RULES_PATH=/etc/${CONFIG}/rules

IPv6_REGEX="([0-9a-fA-F]{1,4}:){7,7}[0-9a-fA-F]{1,4}|"
IPv6_REGEX="${IPv6_REGEX}([0-9a-fA-F]{1,4}:){1,7}:|"
IPv6_REGEX="${IPv6_REGEX}([0-9a-fA-F]{1,4}:){1,6}:[0-9a-fA-F]{1,4}|"
IPv6_REGEX="${IPv6_REGEX}([0-9a-fA-F]{1,4}:){1,5}(:[0-9a-fA-F]{1,4}){1,2}|"
IPv6_REGEX="${IPv6_REGEX}([0-9a-fA-F]{1,4}:){1,4}(:[0-9a-fA-F]{1,4}){1,3}|"
IPv6_REGEX="${IPv6_REGEX}([0-9a-fA-F]{1,4}:){1,3}(:[0-9a-fA-F]{1,4}){1,4}|"
IPv6_REGEX="${IPv6_REGEX}([0-9a-fA-F]{1,4}:){1,2}(:[0-9a-fA-F]{1,4}){1,5}|"
IPv6_REGEX="${IPv6_REGEX}[0-9a-fA-F]{1,4}:((:[0-9a-fA-F]{1,4}){1,6})|"
IPv6_REGEX="${IPv6_REGEX}:((:[0-9a-fA-F]{1,4}){1,7}|:)|"
IPv6_REGEX="${IPv6_REGEX}fe80:(:[0-9a-fA-F]{0,4}){0,4}%[0-9a-zA-Z]{1,}|"
IPv6_REGEX="${IPv6_REGEX}::(ffff(:0{1,4}){0,1}:){0,1}((25[0-5]|(2[0-4]|1{0,1}[0-9]){0,1}[0-9])\.){3,3}(25[0-5]|(2[0-4]|1{0,1}[0-9]){0,1}[0-9])|"
IPv6_REGEX="${IPv6_REGEX}([0-9a-fA-F]{1,4}:){1,4}:((25[0-5]|(2[0-4]|1{0,1}[0-9]){0,1}[0-9])\.){3,3}(25[0-5]|(2[0-4]|1{0,1}[0-9]){0,1}[0-9])"
IPv4_REGEX="((25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)\.){3}(25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)"

. /lib/functions/network.sh

echolog() {
	local d="$(date "+%Y-%m-%d %H:%M:%S")"
	local msg="$*"
	local state_f="${TMP_PATH}/.echolog_last"
	mkdir -p "${LOG_FILE%/*}" 2>/dev/null
	if [ -d "${TMP_PATH}" ] && [ -n "$msg" ]; then
		local now_s="$(date +%s 2>/dev/null || echo 0)"
		[ -s "$LOG_FILE" ] || rm -f "$state_f" 2>/dev/null
		if [ -f "$state_f" ]; then
			local prev_cnt prev_ts prev_msg
			{
				IFS='|' read -r prev_cnt prev_ts prev_msg
			} < "$state_f" 2>/dev/null || true
			case "$prev_cnt" in ''|*[!0-9]*) prev_cnt=0 ;; esac
			case "$prev_ts" in ''|*[!0-9]*) prev_ts=0 ;; esac
			if [ "$msg" = "$prev_msg" ] && [ $((now_s - prev_ts)) -ge 0 ] && [ $((now_s - prev_ts)) -lt 120 ] 2>/dev/null; then
				prev_cnt=$((prev_cnt + 1))
				printf '%s|%s|%s\n' "$prev_cnt" "$prev_ts" "$msg" > "${state_f}.tmp.$$" 2>/dev/null \
					&& mv -f "${state_f}.tmp.$$" "$state_f" 2>/dev/null || rm -f "${state_f}.tmp.$$" 2>/dev/null
				return 0
			elif [ "$prev_cnt" -gt 1 ] 2>/dev/null; then
				printf '%s:   ↳ (上一条相同日志连续合并了 %s 次)\n' "$d" "$((prev_cnt - 1))" >>"$LOG_FILE" 2>/dev/null
			fi
		fi
		printf '1|%s|%s\n' "$now_s" "$msg" > "${state_f}.tmp.$$" 2>/dev/null \
			&& mv -f "${state_f}.tmp.$$" "$state_f" 2>/dev/null || rm -f "${state_f}.tmp.$$" 2>/dev/null
	fi
	printf '%s: %b\n' "$d" "$msg" >>"$LOG_FILE" 2>/dev/null
}

# --- Go Core Timezone (54-byte TZif v1 synthesis for stripped firmware without tzdata) & Config Guard ---
kwl_tz_is_tzif() {
	[ -f "$1" ] || return 1
	[ "$(head -c 4 "$1" 2>/dev/null)" = "TZif" ]
}

kwl_tz_local_offset() {
	local z sign digits hh mm
	z="$(date +%z 2>/dev/null)" || return 1
	case "$z" in
		[+-][0-9][0-9]:[0-9][0-9]) z="${z%:*}${z#*:}" ;;
	esac
	case "$z" in
		[+-][0-9][0-9][0-9][0-9]) ;;
		*) return 1 ;;
	esac
	sign=1
	case "$z" in -*) sign=-1 ;; esac
	digits="${z#?}"
	hh="${digits%??}"
	mm="${digits#??}"
	hh="${hh#0}"; mm="${mm#0}"
	[ -n "$hh" ] || hh=0
	[ -n "$mm" ] || mm=0
	printf '%s' $(( sign * (hh * 3600 + mm * 60) ))
}

kwl_tz_be32() {
	printf '\\%03o\\%03o\\%03o\\%03o' \
		$(( ($1 >> 24) & 255 )) $(( ($1 >> 16) & 255 )) \
		$(( ($1 >> 8) & 255 )) $(( $1 & 255 ))
}

kwl_tz_write_fixed() {
	local out="$1" off="$2" u fmt i=0
	[ -n "$out" ] && [ -n "$off" ] || return 1
	mkdir -p "${out%/*}" 2>/dev/null
	u=$(( off & 4294967295 ))
	fmt='TZif\000'
	while [ "$i" -lt 15 ]; do
		fmt="${fmt}\\000"
		i=$((i + 1))
	done
	fmt="${fmt}$(kwl_tz_be32 0)$(kwl_tz_be32 0)$(kwl_tz_be32 0)$(kwl_tz_be32 0)$(kwl_tz_be32 1)$(kwl_tz_be32 4)"
	fmt="${fmt}$(kwl_tz_be32 "$u")\\000\\000LOC\\000"
	printf "$fmt" > "$out" 2>/dev/null || return 1
	[ "$(wc -c < "$out" 2>/dev/null | tr -d ' ')" = "54" ] || { rm -f "$out" 2>/dev/null; return 1; }
	kwl_tz_is_tzif "$out" || { rm -f "$out" 2>/dev/null; return 1; }
	return 0
}

ensure_go_core_tz() {
	local zn off zfile="${TMP_PATH}/core.zone"
	zn="$(uci -q get system.@system[0].zonename 2>/dev/null)"
	if [ -n "$zn" ] && kwl_tz_is_tzif "/usr/share/zoneinfo/$zn"; then
		printf ':%s' "/usr/share/zoneinfo/$zn"
		return 0
	fi
	if kwl_tz_is_tzif "/etc/localtime"; then
		local real_lt="$(readlink -f /etc/localtime 2>/dev/null || echo /etc/localtime)"
		if kwl_tz_is_tzif "$real_lt"; then
			printf ':%s' "$real_lt"
			return 0
		fi
	fi
	if kwl_tz_is_tzif "$zfile"; then
		printf ':%s' "$zfile"
		return 0
	fi
	off="$(kwl_tz_local_offset)" || off=""
	if [ -n "$off" ] && kwl_tz_write_fixed "$zfile" "$off"; then
		printf ':%s' "$zfile"
		return 0
	fi
	return 1
}

kwall_has_user_nodes_or_subs() {
	local f="$1"
	[ -s "$f" ] || return 1
	awk '
		/^config[ \t]+subscribe_list([ \t]|$)/ { found=1; exit }
		/^config[ \t]+nodes([ \t]|$)/ { in_node=1; next }
		/^config[ \t]+/ { in_node=0 }
		in_node && /^[ \t]*option[ \t]+address[ \t]+/ { found=1; exit }
		END { exit(found ? 0 : 1) }
	' "$f" 2>/dev/null
}

kwall_config_guard_backup() {
	local cfg="${KWALL_CFG_FILE:-/etc/config/${CONFIG}}"
	local bak="${KWALL_CFG_BAK:-/etc/${CONFIG}/config.uci.bak}"
	kwall_has_user_nodes_or_subs "$cfg" || return 0
	mkdir -p "${bak%/*}" 2>/dev/null
	cp -f "$cfg" "${bak}.tmp.$$" 2>/dev/null || { rm -f "${bak}.tmp.$$" 2>/dev/null; return 0; }
	chmod 600 "${bak}.tmp.$$" 2>/dev/null
	mv -f "${bak}.tmp.$$" "$bak" 2>/dev/null || rm -f "${bak}.tmp.$$" 2>/dev/null
	return 0
}

kwall_config_guard_restore() {
	local cfg="${KWALL_CFG_FILE:-/etc/config/${CONFIG}}"
	local bak="${KWALL_CFG_BAK:-/etc/${CONFIG}/config.uci.bak}"
	kwall_has_user_nodes_or_subs "$bak" || return 0
	kwall_has_user_nodes_or_subs "$cfg" && return 0
	if [ -f "$cfg" ]; then
		cp -f "$cfg" "${cfg}.pkg-new" 2>/dev/null || true
	fi
	mkdir -p "${cfg%/*}" 2>/dev/null
	cp -f "$bak" "${cfg}.tmp.$$" 2>/dev/null || { rm -f "${cfg}.tmp.$$" 2>/dev/null; return 1; }
	chmod 600 "${cfg}.tmp.$$" 2>/dev/null
	mv -f "${cfg}.tmp.$$" "$cfg" 2>/dev/null || { rm -f "${cfg}.tmp.$$" 2>/dev/null; return 1; }
	logger -t "${CONFIG}" "Config guard: detected empty-node ${cfg} after package install/upgrade; restored from ${bak}." 2>/dev/null || true
	mkdir -p "${LOG_FILE%/*}" 2>/dev/null
	printf '%s: [配置守护] 检测到装包后 %s 节点段被默认模板覆盖，已自动从 %s 无损恢复。\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$cfg" "$bak" >>"$LOG_FILE" 2>/dev/null || true
	return 0
}

clean_log() {
	[ -f "$LOG_FILE" ] || return 0
	[ "$(wc -l < "$LOG_FILE")" -ge 1000 ] || return 0
	local tmp
	tmp=$(mktemp "${LOG_FILE}.XXXXXX") || return 1
	tail -n 500 "$LOG_FILE" > "$tmp" && mv -f "$tmp" "$LOG_FILE" && return 0
	rm -f "$tmp"
	return 1
}

config_get_type() {
	[ "$1" = "socks_failover" ] && { printf 'socks'; return; }
	local ret=$(uci -q get "${CONFIG}.${1}" 2>/dev/null)
	printf '%s' "${ret:=$2}"
}

config_n_get() {
	if [ "$1" = "socks_failover" ]; then
		local ret=""
		local custom=$(uci -q get "${CONFIG}.@global[0].failover_custom_probe" 2>/dev/null)
		case "$2" in
			enabled|bind_local|enable_autoswitch) ret="1" ;;
			http_port|mixed|enable_auth) ret="0" ;;
			port) ret=$(get_cache_var "FAILOVER_PORT") ;;
			node) ret=$(get_cache_var "FAILOVER_MAIN_NODE") ;;
			log) ret=$(uci -q get "${CONFIG}.@global[0].log_node" 2>/dev/null); ret=${ret:-1} ;;
			autoswitch_strategy) ret=$(uci -q get "${CONFIG}.@global[0].failover_strategy" 2>/dev/null); ret=${ret:-optimal} ;;
			autoswitch_opt_interval) ret=$(uci -q get "${CONFIG}.@global[0].failover_opt_interval" 2>/dev/null); ret=${ret:-600} ;;
			autoswitch_comfort_rtt) ret=$(uci -q get "${CONFIG}.@global[0].failover_comfort_rtt" 2>/dev/null); ret=${ret:-130} ;;
			autoswitch_min_diff) ret=$(uci -q get "${CONFIG}.@global[0].failover_min_diff" 2>/dev/null); ret=${ret:-60} ;;
			autoswitch_pool_mode) ret=$(uci -q get "${CONFIG}.@global[0].failover_mode" 2>/dev/null); ret=${ret:-auto} ;;
			autoswitch_restore_switch) ret=$(uci -q get "${CONFIG}.@global[0].failover_restore" 2>/dev/null); ret=${ret:-1} ;;
			autoswitch_testing_time)
				[ "$custom" = "1" ] && ret=$(uci -q get "${CONFIG}.@global[0].failover_testing_time" 2>/dev/null)
				ret=${ret:-30}
				;;
			autoswitch_connect_timeout)
				[ "$custom" = "1" ] && ret=$(uci -q get "${CONFIG}.@global[0].failover_connect_timeout" 2>/dev/null)
				ret=${ret:-3}
				;;
			autoswitch_retry_num)
				[ "$custom" = "1" ] && ret=$(uci -q get "${CONFIG}.@global[0].failover_retry_num" 2>/dev/null)
				ret=${ret:-1}
				;;
			autoswitch_probe_url)
				ret=$(get_probe_url)
				;;
		esac
		printf '%s' "${ret:=$3}"
		return
	fi
	local ret=$(uci -q get "${CONFIG}.${1}.${2}" 2>/dev/null)
	printf '%s' "${ret:=$3}"
}

HTTPDNS_PRIV_V4="203.107.1.0/24, 182.254.116.116, 119.29.29.98, 119.29.29.99, 180.76.76.200"

is_returnhome_mode() {
	[ "$(uci -q get "${CONFIG}.@global[0].network_mode" 2>/dev/null)" = "returnhome" ]
}

# Extract privacy-truncated /24 public unicast WAN IPv4 for Direct Encrypted DNS ECS (strictly rejects RFC1918 & ISP 100.64.0.0/10 CGNAT)
get_public_wan_ecs24() {
	is_returnhome_mode && return 0
	local raw_ips="" ip=""
	if command -v get_wan_ips >/dev/null 2>&1; then
		raw_ips=$(get_wan_ips ip4 2>/dev/null)
	fi
	for ip in $raw_ips; do
		ip="${ip%%/*}"
		echo "$ip" | grep -qE '^([0-9]{1,3}\.){3}[0-9]{1,3}$' || continue
		local o1 o2 o3 o4
		IFS='.' read -r o1 o2 o3 o4 <<EOF_IP
$ip
EOF_IP
		[ -n "$o1" ] && [ -n "$o2" ] && [ -n "$o3" ] && [ -n "$o4" ] || continue
		[ "$o1" -le 0 ] || [ "$o1" -ge 224 ] || [ "$o1" -eq 10 ] || [ "$o1" -eq 127 ] && continue
		[ "$o1" -eq 100 ] && [ "$o2" -ge 64 ] && [ "$o2" -le 127 ] && continue
		[ "$o1" -eq 169 ] && [ "$o2" -eq 254 ] && continue
		[ "$o1" -eq 172 ] && [ "$o2" -ge 16 ] && [ "$o2" -le 31 ] && continue
		[ "$o1" -eq 192 ] && [ "$o2" -eq 168 ] && continue
		[ "$o1" -eq 192 ] && [ "$o2" -eq 0 ] && { [ "$o3" -eq 0 ] || [ "$o3" -eq 2 ]; } && continue
		[ "$o1" -eq 198 ] && { [ "$o2" -eq 18 ] || [ "$o2" -eq 19 ] || { [ "$o2" -eq 51 ] && [ "$o3" -eq 100 ]; }; } && continue
		[ "$o1" -eq 203 ] && [ "$o2" -eq 0 ] && [ "$o3" -eq 113 ] && continue
		printf '%s.%s.%s.0/24' "$o1" "$o2" "$o3"
		return 0
	done
	return 0
}

get_probe_url() {
	if is_returnhome_mode; then
		printf '%s' "https://connect.rom.miui.com/generate_204"
	else
		printf '%s' "https://www.gstatic.com/generate_204"
	fi
}

# Scenario-aware & transparent-proxy-immune local WAN reachability check (uses DIRECT_GID=9922 + pure anycast IPs, zero DNS dependency)
check_wan_connectivity() {
	if [ -n "${KWALL_MOCK_WAN_STATUS:-}" ]; then
		[ "$KWALL_MOCK_WAN_STATUS" = "1" ] && return 0 || return 1
	fi
	local ip1="223.5.5.5" ip2="119.29.29.29"
	if is_returnhome_mode; then
		ip1="1.1.1.1"
		ip2="8.8.8.8"
	fi
	if lua -e "
		local ok, nixio = pcall(require, 'nixio')
		if ok and nixio and nixio.setgid then pcall(nixio.setgid, ${DIRECT_GID:-9922}) end
		local targets = { '$ip1', '$ip2' }
		if ok and nixio and nixio.socket and nixio.poll and nixio.poll_flags then
			local fds = {}
			for _, ip in ipairs(targets) do
				for _, pt in ipairs({ 443, 53 }) do
					local s = nixio.socket('inet', 'stream')
					if s then
						pcall(function() s:setblocking(false) end)
						local rc = s:connect(ip, pt)
						if rc == true then s:close(); os.exit(0) end
						fds[#fds + 1] = { fd = s, events = nixio.poll_flags('out', 'err', 'hup') }
					end
				end
			end
			if #fds > 0 then
				local pr = nixio.poll(fds, 1200)
				local alive = false
				if pr and pr > 0 then
					for _, it in ipairs(fds) do
						if it.revents and it.revents > 0 then
							local fl = nixio.poll_flags('err', 'hup')
							local err = it.fd:getopt('socket', 'error')
							if (not err or err == 0) and (nixio.bit.band(it.revents, fl) == 0) then
								alive = true
							end
						end
					end
				end
				for _, it in ipairs(fds) do pcall(function() it.fd:close() end) end
				if alive then os.exit(0) end
			end
		end
		for _, ip in ipairs(targets) do
			local h = io.popen('/usr/bin/curl --noproxy \"*\" -skI --connect-timeout 1 --max-time 2 -o /dev/null -w \"%{http_code}\" https://' .. ip .. '/ 2>/dev/null')
			local out = h and h:read('*a') or ''
			if h then h:close() end
			if (tonumber(out) or 0) > 0 then os.exit(0) end
			if os.execute('ping -c 1 -W 1 ' .. ip .. ' >/dev/null 2>&1') == 0 then
				os.exit(0)
			end
		end
		os.exit(1)
	" >/dev/null 2>&1 8>&- 9>&-; then
		return 0
	fi
	return 1
}


_assign_kv_pair() {
	local __kv="$1" __k __v
	case "$__kv" in
		*=*)
			__k="${__kv%%=*}"
			__v="${__kv#*=}"
			case "$__k" in
				""|[!a-zA-Z_]*|*[!a-zA-Z0-9_]*) return 0 ;;
			esac
			eval "${__k}=$(shell_quote "$__v")"
		;;
	esac
}

eval_set_val() {
	local __arg __tok
	if [ "$#" -eq 1 ]; then
		case "$1" in
			[a-zA-Z_]*=*\ [a-zA-Z_]*=*)
				for __tok in $1; do
					_assign_kv_pair "$__tok"
				done
				return 0
			;;
		esac
	fi
	for __arg in "$@"; do
		_assign_kv_pair "$__arg"
	done
}


lua_api() {
	local func=${1}
	[ -z "${func}" ] && {
		echo "nil"
		return
	}
	echo $(lua -e "local api = require 'luci.kwall.api' print(api.${func})")
}

# BusyBox-compatible bounded exclusive flock (BusyBox flock supports [-sxun] only, NOT -w).
kwl_flock_wait() {
	local _fd="$1"
	local _wait_s="${2:-10}"
	command -v flock >/dev/null 2>&1 || return 0
	flock -xn "$_fd" 2>/dev/null && return 0
	case "$_wait_s" in ''|*[!0-9]*) _wait_s=10 ;; esac
	local _max_ticks=$((_wait_s * 5))
	local _tick=0
	while [ "$_tick" -lt "$_max_ticks" ]; do
		if sleep 0.2 2>/dev/null; then
			_tick=$((_tick + 1))
		else
			sleep 1 2>/dev/null || break
			_tick=$((_tick + 5))
		fi
		flock -xn "$_fd" 2>/dev/null && return 0
	done
	return 1
}

eval_cache_var() {
	[ -s "$TMP_PATH/var" ] && . "$TMP_PATH/var"
}

del_cache_var() {
	local key="${1}"
	case "$key" in
		""|[!a-zA-Z_]*|*[!a-zA-Z0-9_]*) return 0 ;;
	esac
	unset "${key}" 2>/dev/null || true
	[ -f "${TMP_PATH}/var" ] || return 0
	mkdir -p "$LOCK_PATH" 2>/dev/null
	(
		if command exec 6>"${LOCK_PATH}/${CONFIG}_var.lock" 2>/dev/null; then
			kwl_flock_wait 6 5 || exit 1
		fi
		if [ -f "${TMP_PATH}/var" ]; then
			awk -v pfx="${key}=" 'index($0, pfx) != 1 { print $0 }' "${TMP_PATH}/var" > "${TMP_PATH}/var.tmp.$$" 2>/dev/null && \
				mv -f "${TMP_PATH}/var.tmp.$$" "${TMP_PATH}/var" 2>/dev/null || rm -f "${TMP_PATH}/var.tmp.$$"
		fi
	)
}

set_cache_var() {
	local key="${1}"
	[ "$#" -gt 0 ] && shift 1
	case "$key" in
		""|[!a-zA-Z_]*|*[!a-zA-Z0-9_]*) return 0 ;;
	esac
	local val="$*"
	if [ -z "${val}" ]; then
		del_cache_var "${key}"
		return 0
	fi
	[ -d "$TMP_PATH" ] || mkdir -p "$TMP_PATH"
	mkdir -p "$LOCK_PATH" 2>/dev/null
	local qval
	qval="$(shell_quote "$val")"
	(
		if command exec 6>"${LOCK_PATH}/${CONFIG}_var.lock" 2>/dev/null; then
			kwl_flock_wait 6 5 || exit 1
		fi
		{
			if [ -f "${TMP_PATH}/var" ]; then
				awk -v pfx="${key}=" 'index($0, pfx) != 1 { print $0 }' "${TMP_PATH}/var" 2>/dev/null
			fi
			printf '%s=%s\n' "$key" "$qval"
		} > "${TMP_PATH}/var.tmp.$$" 2>/dev/null && \
			mv -f "${TMP_PATH}/var.tmp.$$" "${TMP_PATH}/var" 2>/dev/null || rm -f "${TMP_PATH}/var.tmp.$$"
	)
	eval "${key}=${qval}"
}

get_cache_var() {
	[ -n "$1" ] && [ -s "$TMP_PATH/var" ] || return 0
	(
		unset "$1" 2>/dev/null || true
		. "$TMP_PATH/var"
		eval "printf '%s' \"\${$1-}\""
	)
}

first_type() {
	[ "${1#/}" != "$1" ] && [ -x "$1" ] && echo "$1" && return
	for p in "/bin/$1" "/usr/bin/$1" "${TMP_BIN_PATH:-/tmp}/$1"; do
		[ -x "$p" ] && echo "$p" && return
	done
	command -v "$1" 2>/dev/null || command -v "$2" 2>/dev/null
}


get_host_ip() {
	local host=$2
	local count=$3
	[ -z "$count" ] && count=3
	local isip=""
	local ip=""
	if [ "$1" = "ipv6" ]; then
		host=${host#[}
		host=${host%]}
		isip=$(printf '%s' "$host" | grep -E "^($IPv6_REGEX)$")
		[ -n "$isip" ] && ip=$isip
	else
		isip=$(printf '%s' "$host" | grep -E "^($IPv4_REGEX)$")
		[ -n "$isip" ] && ip=$isip
	fi
	[ -z "$isip" ] && {
		local t=4
		[ "$1" = "ipv6" ] && t=6
		local vpsrip=$(resolveip -$t -t "$count" "$host" | awk 'NR==1{print}')
		ip=$vpsrip
	}
	[ -n "$ip" ] && echo "$ip"
}


get_ip_port_from() {
	local __host=${1}; shift 1
	local __ipv=${1}; shift 1
	local __portv=${1}; shift 1
	local __ucipriority=${1}; shift 1

	local val1="$__host" val2
	case "$__host" in
		*\#*) val1=${__host%#*}; val2=${__host##*#} ;;
		\[*\]:*) val1=${__host%\]:*}; val2=${__host##*:} ;;
		*:*:*) ;;
		*:*) val1=${__host%:*}; val2=${__host##*:} ;;
	esac
	if [ -n "${__ucipriority}" ]; then
		val2=$(config_n_get "$__host" port "$val2")
		val1=$(config_n_get "$__host" address "$val1")
	fi
	val1=${val1#[}
	val1=${val1%]}
	eval "${__ipv}=\$val1; ${__portv}=\$val2"
}

parse_doh() {
	local __doh=$1 __url_var=$2 __host_var=$3 __port_var=$4 __bootstrap_var=$5
	__doh=$(printf '%s' "$__doh" | tr -d ' \t\r\n')
	local __url=${__doh%%,*}
	local __bootstrap=${__doh#*,}
	[ "$__bootstrap" = "$__doh" ] && __bootstrap=""
	local __host_port=$(KWALL_DOH_URL="$__url" lua -e "local api = require 'luci.kwall.api'; print(api.get_domain_from_url(os.getenv('KWALL_DOH_URL') or '') or '')" 2>/dev/null)
	local __host __port
	if printf '%s' "${__host_port}" | grep -Eq '^\[.*\]:[0-9]+$'; then
		__host=${__host_port%%]:*}]
		__port=${__host_port##*:}
	elif printf '%s' "${__host_port}" | grep -Eq ':[0-9]+$'; then
		__host=${__host_port%:*}
		__port=${__host_port##*:}
	else
		__host=${__host_port}
		__port=443
	fi
	__host=${__host#[}
	__host=${__host%]}
	local __is_ip=$(KWALL_DOH_HOST="$__host" lua -e "local api = require 'luci.kwall.api'; print(api.is_ip(os.getenv('KWALL_DOH_HOST') or '') and 'true' or 'false')" 2>/dev/null)
	if [ "$__is_ip" = "true" ]; then
		__bootstrap=${__host}
	elif [ -z "${__bootstrap}" ] && [ -n "${__host}" ]; then
		__bootstrap=$(KWALL_DOH_HOST="$__host" lua -e "local api = require 'luci.kwall.api'; print(api.resolve_known_dns_static_ip(os.getenv('KWALL_DOH_HOST') or '') or '')" 2>/dev/null)
	fi
	__bootstrap=${__bootstrap#[}
	__bootstrap=${__bootstrap%]}
	eval "${__url_var}=$(shell_quote "$__url") ${__host_var}=$(shell_quote "$__host") ${__port_var}=$(shell_quote "$__port") ${__bootstrap_var}=$(shell_quote "$__bootstrap")"
}


hosts_foreach() {
	local __hosts
	eval "__hosts=\$${1}"; shift 1
	local __func=${1}; shift 1
	local __default_port=${1}; shift 1
	local __ret=1

	[ -z "${__hosts}" ] && return 0
	local __ip __port __host
	for __host in $(printf '%s' "$__hosts" | tr ' ,' '\n\n'); do
		[ -n "$__host" ] || continue
		get_ip_port_from "$__host" "__ip" "__port"
		"$__func" "$__host" "$__ip" "${__port:-$__default_port}" "$@"
		__ret=$?
		[ ${__ret} -ge ${ERROR_NO_CATCH:-1} ] && return ${__ret}
	done
	return 0
}

check_host() {
	local f="${1}"
	case "$f" in
		""|*/*) return 1 ;;
	esac
	local tmp="$(printf '%s' "$f" | LC_ALL=C tr -d '!-~')"
	[ -n "$tmp" ] && return 1
	return 0
}

sanitize_dns_endpoint() {
	printf '%s' "$1" | tr -d ' \t\r\n;\047"`$\\&|<>()' | sed -e 's#^[tT][lL][sS]://##' -e 's#^[qQ][uU][iI][cC]://##'
}

normalize_plain_dns() {
	local raw=$(sanitize_dns_endpoint "$1")
	local def_ip="${2:-1.1.1.1}"
	local host_part="${raw%%,*}"
	local ip_part=""
	case "$raw" in
		*,*) ip_part="${raw#*,}" ;;
	esac
	local cand="${ip_part:-$host_part}"
	local base="${cand%%[:#]*}"
	case "$base" in
		""|dot.pub|doh.pub|1.12.12.12|120.53.53.53)
			if [ -z "$base" ]; then
				cand="$def_ip"
			else
				cand="119.29.29.29"
			fi
		;;
		dns.alidns.com) cand="223.5.5.5" ;;
		dot.360.cn|doh.360.cn) cand="101.226.4.6" ;;
		dns.adguard-dns.com|dns.adguard.com) cand="94.140.14.14" ;;
		unfiltered.adguard-dns.com) cand="94.140.14.140" ;;
		*controld.com) cand="76.76.2.11" ;;
		*opendns.com|146.112.41.*) cand="208.67.222.222" ;;
		*quad9.net) cand="9.9.9.9" ;;
		dns.google) cand="8.8.8.8" ;;
		*cloudflare*|one.one.one.one) cand="1.1.1.1" ;;
	esac
	# Strip DoT/DoQ :853 or #853 when falling back to plain port-53 DNS
	case "$cand" in
		*:853|*#853) cand="${cand%[:#]853}" ;;
	esac
	normalize_dns "$cand" "$3"
}

normalize_dns() {
	local s="$1"
	local addr port="${2-}"
	case "$s" in
		\[*\]:*)
			# [ip6]:port
			addr="${s%\]:*}"
			addr="${addr#\[}"
			port="${s##*:}"
		;;
		*\#*)
			# ip4#port or ip6#port
			addr="${s%\#*}"
			port="${s##*\#}"
		;;
		*.*:*)
			# ip4:port
			addr="${s%:*}"
			port="${s##*:}"
		;;
		\[*\])
			# [ip6]
			addr="${s#\[}"
			addr="${addr%\]}"
		;;
		*)
			addr="$s"
		;;
	esac
	[ -n "$port" ] && echo "${addr}#${port}" || echo "$addr"
}


check_port_exists() {
	local port=$1
	local protocol=$2
	[ -n "$protocol" ] || protocol="tcp,udp"
	local result=0
	if command -v netstat >/dev/null 2>&1; then
		if [ "$protocol" = "tcp" ]; then
			result=$(netstat -tln 2>/dev/null | grep -Ec ":${port}[[:space:]]" || true)
		elif [ "$protocol" = "udp" ]; then
			result=$(netstat -uln 2>/dev/null | grep -Ec ":${port}[[:space:]]" || true)
		elif [ "$protocol" = "tcp,udp" ]; then
			result=$(netstat -tuln 2>/dev/null | grep -Ec ":${port}[[:space:]]" || true)
		fi
	elif command -v ss >/dev/null 2>&1; then
		if [ "$protocol" = "tcp" ]; then
			result=$(ss -tlnH 2>/dev/null | grep -Ec ":${port}[[:space:]]" || true)
		elif [ "$protocol" = "udp" ]; then
			result=$(ss -ulnH 2>/dev/null | grep -Ec ":${port}[[:space:]]" || true)
		elif [ "$protocol" = "tcp,udp" ]; then
			result=$(ss -tulnH 2>/dev/null | grep -Ec ":${port}[[:space:]]" || true)
		fi
	fi
	echo "${result:-0}"
}

get_new_port() {
	local default_start_port=2001
	local min_port=1025
	local max_port=49151
	local port="$1" # Required parameter; please pass "auto" if you want it to be automatic.
	local protocol=$(echo "$2" | tr 'A-Z' 'a-z')
	local is_auto
	if [ "$port" = "auto" ]; then
		is_auto=1
		local last_get_new_port_auto=$(get_cache_var "last_get_new_port_auto")
		case "$last_get_new_port_auto" in
			''|*[!0-9]*) port=$default_start_port ;;
			*) port=$((last_get_new_port_auto + 1)) ;;
		esac
	fi
	case "$port" in
		''|*[!0-9]*) port=$default_start_port ;;
	esac
	if [ "$port" -lt "$min_port" ] || [ "$port" -gt "$max_port" ]; then
		port=$default_start_port
	fi
	local start_port=$port
	while :; do
		local result=$(check_port_exists "$port" "$protocol")
		if [ -n "$(get_cache_var "reserved_socks_port_${port}")" ]; then
			result=1
		fi
		if [ "$is_auto" = "1" ] && [ -n "$(get_cache_var "get_port_${port}")" ]; then
			# The port has already been allocated, continue to the next port.
			result=1
		fi
		[ "$result" = "0" ] && break
		if [ "$port" -lt "$max_port" ]; then
			port=$((port + 1))
		else
			port=$min_port
		fi
		[ "$port" -eq "$start_port" ] && return 1
	done
	if [ "$is_auto" = "1" ]; then
		# Set cache to prevent the port from being allocated again.
		set_cache_var "get_port_${port}" "1"
		set_cache_var "last_get_new_port_auto" "$port"
	fi
	echo "$port"
}

check_ver() {
	local version1="$1"
	local version2="$2"
	local i v1 v1_1 v1_2 v1_3 v2 v2_1 v2_2 v2_3
	local old_ifs="$IFS"
	IFS='.'
	set -- $version1; v1_1=${1:-0}; v1_2=${2:-0}; v1_3=${3:-0}
	set -- $version2; v2_1=${1:-0}; v2_2=${2:-0}; v2_3=${3:-0}
	IFS="$old_ifs"
	for i in 1 2 3; do
		eval v1=\$v1_$i
		eval v2=\$v2_$i
		if [ "$v1" -gt "$v2" ]; then
			# $1 大于 $2
			echo 0
			return
		elif [ "$v1" -lt "$v2" ]; then
			# $1 小于 $2
			echo 1
			return
		fi
	done
	# $1 等于 $2
	echo 255
}

has_1_65535() {
	case ",$1," in
		*,1-65535,*|*,1:65535,*) return 0 ;;
		*) return 1 ;;
	esac
}


delete_ip2route() {
	while ip rule del fwmark 0x4b000032/0xff0000ff table 106 2>/dev/null; do :; done
	while ip rule del fwmark 0x4b005732 table 106 2>/dev/null; do :; done
	ip route flush table 106 2>/dev/null
	while ip -6 rule del fwmark 0x4b000032/0xff0000ff table 106 2>/dev/null; do :; done
	while ip -6 rule del fwmark 0x4b005732 table 106 2>/dev/null; do :; done
	ip -6 route flush table 106 2>/dev/null
}

shell_quote() {
	printf "'"
	printf '%s' "$1" | sed "s/'/'\\\\''/g"
	printf "'"
}

PROCD_STAGE_DIR="/var/run/${CONFIG}_procd"

register_procd_cmd() {
	local inst_id="$1"
	local ln_name="$2"
	local output="$3"
	local watch_file="$4"
	shift 4
	mkdir -p "$PROCD_STAGE_DIR" 2>/dev/null || return 1
	local cmd_file="${PROCD_STAGE_DIR}/${inst_id}.cmd"
	local _a
	{
		printf '%s
' "$inst_id" "$ln_name" "${output:-/dev/null}" "$watch_file"
		for _a in "$@"; do
			printf '%s
' "$_a"
		done
	} > "${cmd_file}.tmp.$$" && mv -f "${cmd_file}.tmp.$$" "$cmd_file"
}

ln_run() {
	local file_func=${1}
	local ln_name=${2}
	local output=${3}

	shift 3
	case "$ln_name" in
		dnsmasq*) set -- -k "$@" ;;
	esac
	if [ "${file_func%%/*}" != "${file_func}" ]; then
		[ ! -L "${file_func}" ] && {
			mkdir -p "${TMP_BIN_PATH}" >/dev/null 2>&1
			ln -sf "${file_func}" "${TMP_BIN_PATH}/${ln_name}" >/dev/null 2>&1
			file_func="${TMP_BIN_PATH}/${ln_name}"
		}
		[ -x "${file_func}" ] || echolog "  - $(readlink ${file_func}) 没有执行权限，无法启动：${file_func} $*"
	fi
	[ -n "${file_func}" ] || {
		echolog "  - 找不到 ${ln_name}，无法启动..."
		return 1
	}

	local inst_id="" watch_file="" _arg
	for _arg in "$@"; do
		case "$_arg" in
			*/acl/default/global.json)
				inst_id="sing-box_global"
				watch_file="$_arg"
				;;
			*/acl/default/chinadns_ng.conf)
				inst_id="chinadns_ng_global"
				watch_file="$_arg"
				;;
			*/acl/default/dnsmasq.conf)
				inst_id="dnsmasq_default"
				watch_file="$_arg"
				;;
			*.json|*.conf)
				watch_file="$_arg"
				local _b="$(basename "$_arg")"
				_b="${_b%.*}"
				_b="$(printf '%s' "$_b" | tr -c 'A-Za-z0-9_-' '_')"
				inst_id="${ln_name}_${_b}"
				;;
		esac
	done
	if [ -z "$inst_id" ]; then
		inst_id="$(printf '%s' "$ln_name" | tr -c 'A-Za-z0-9_-' '_')"
	fi

	if [ "$NO_REC_PROCESS" != "1" ] && [ "${KWALL_PROCD_STAGE:-0}" = "1" ]; then
		if [ -n "$output" ] && [ "$output" != "/dev/null" ]; then
			mkdir -p "$(dirname "$output")" >/dev/null 2>&1 || true
			: > "$output" 2>/dev/null || true
		fi
		register_procd_cmd "$inst_id" "$ln_name" "$output" "$watch_file" "$file_func" "$@"
		return 0
	fi

	if [ -n "$output" ] && [ "$output" != "/dev/null" ]; then
		mkdir -p "$(dirname "$output")" >/dev/null 2>&1 || true
		: > "$output" 2>/dev/null || true
	fi
	DIRECT_GID="${DIRECT_GID:-9922}" /usr/share/${CONFIG}/procd_exec.sh "$inst_id" "$ln_name" "${output:-/dev/null}" "$file_func" "$@" </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&- 9>&- &
	return 0
}


gen_lanlist() {
	cat "${RULES_PATH}/lanlist_ipv4" | tr -s '\n' | grep -v "^#"
}

gen_lanlist_6() {
	cat "${RULES_PATH}/lanlist_ipv6" | tr -s '\n' | grep -v "^#"
}

collect_raw_proxy_ip_candidates() {
	local is_rh="${1:-0}" use_proxy_all="${2:-1}"
	local has_active_shunt=0
	[ -n "$NODE" ] && [ "$(config_n_get "$NODE" protocol)" = "_shunt" ] && has_active_shunt=1
	if [ "$use_proxy_all" = "1" ] || [ "$has_active_shunt" = "1" ]; then
		filter_stock_user_ip_rules proxy_ip "$is_rh"
	fi

	if [ "$has_active_shunt" = "1" ]; then
		local _sdef=$(config_n_get "simpleshunt" default_node)
		local _sid _rtgt
		for _sid in $(uci show "${CONFIG}" 2>/dev/null | grep "=simple_shunt_rule" | cut -d '.' -sf 2 | cut -d '=' -sf 1); do
			[ "$(config_n_get "$_sid" enabled 1)" = "0" ] && continue
			[ "$(config_n_get "$_sid" invert 0)" = "1" ] && continue
			_rtgt=$(config_n_get "$_sid" node)
			[ "$_rtgt" = "_default" ] && _rtgt="$_sdef"
			[ "$_rtgt" = "_direct" ] || [ "$_rtgt" = "_blackhole" ] && continue
			uci -q get "${CONFIG}.${_sid}.ip_cidrs" | tr ' ,;\t' '\n' | sed 's/#.*//'
		done
	fi
}

filter_routable_private_cidrs() {
	local family="${1:-ipv4}" local_lans="${2:-}"
	if [ "$family" = "ipv4" ]; then
		awk -v lans="$local_lans" '
			function parse_v4(s, out,    slash, ip, plen, n, o, i, num, sz, st) {
				gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
				if (s == "") return 0
				slash = index(s, "/")
				if (slash > 0) {
					ip = substr(s, 1, slash - 1)
					plen = substr(s, slash + 1)
					if (plen !~ /^[0-9]+$/) return 0
					plen = plen + 0
					if (plen < 8 || plen > 32) return 0
				} else {
					ip = s
					plen = 32
				}
				n = split(ip, o, ".")
				if (n != 4) return 0
				num = 0
				for (i = 1; i <= 4; i++) {
					if (o[i] !~ /^[0-9]+$/) return 0
					o[i] = o[i] + 0
					if (o[i] < 0 || o[i] > 255) return 0
					num = num * 256 + o[i]
				}
				sz = pow2[32 - plen]
				st = int(num / sz) * sz
				out["start"] = st
				out["end"] = st + sz - 1
				out["plen"] = plen
				out["norm"] = sprintf("%d.%d.%d.%d%s",
					int(st / 16777216) % 256,
					int(st / 65536) % 256,
					int(st / 256) % 256,
					st % 256,
					(plen == 32 ? "" : "/" plen))
				return 1
			}
			BEGIN {
				pow2[0] = 1
				for (i = 1; i <= 32; i++) pow2[i] = pow2[i - 1] * 2
				# Routable RFC 1918 & RFC 6598 blocks: 10/8, 172.16/12, 192.168/16, 100.64/10
				r_st[1] = 167772160;  r_en[1] = 184549375
				r_st[2] = 2886729728; r_en[2] = 2887778303
				r_st[3] = 3232235520; r_en[3] = 3232301055
				r_st[4] = 1681915904; r_en[4] = 1686110207

				ln = split(lans, larr, /[[:space:]]+/)
				lcnt = 0
				for (i = 1; i <= ln; i++) {
					if (parse_v4(larr[i], tmp)) {
						lcnt++
						l_st[lcnt] = tmp["start"]
						l_en[lcnt] = tmp["end"]
					}
				}
			}
			{
				sub(/#.*/, "")
				if (!parse_v4($0, cur)) next
				in_priv = 0
				for (i = 1; i <= 4; i++) {
					if (cur["start"] >= r_st[i] && cur["end"] <= r_en[i]) {
						in_priv = 1
						break
					}
				}
				if (!in_priv) next
				# Never hijack subnets overlapping the router directly attached LAN subnet
				overlap = 0
				for (i = 1; i <= lcnt; i++) {
					if (!(cur["end"] < l_st[i] || cur["start"] > l_en[i])) {
						overlap = 1
						break
					}
				}
				if (overlap) next
				if (!seen[cur["norm"]]++) print cur["norm"]
			}
		'
	else
		awk -v lans="$local_lans" '
			BEGIN {
				ln = split(lans, larr, /[[:space:]]+/)
				for (i = 1; i <= ln; i++) {
					s = tolower(larr[i])
					gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
					if (s != "") local_map[s] = 1
				}
			}
			{
				sub(/#.*/, "")
				s = tolower($0)
				gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
				if (s == "") next
				# Match IPv6 ULA fc00::/7 only (never ::1, fe80::, ff00::)
				if (s !~ /^f[cd][0-9a-f]?[0-9a-f]?:[0-9a-f:]*(\/[0-9]+)?$/) next
				slash = index(s, "/")
				if (slash > 0) {
					plen = substr(s, slash + 1) + 0
					if (plen < 7 || plen > 128) next
				}
				if (s in local_map) next
				if (!seen[s]++) print s
			}
		'
	fi
}

collect_explicit_private_proxy_cidrs() {
	local family="${1:-ipv4}" local_lans="${2:-}" is_rh="${3:-0}" use_proxy_all="${4:-1}"
	collect_raw_proxy_ip_candidates "$is_rh" "$use_proxy_all" | filter_routable_private_cidrs "$family" "$local_lans"
}

get_wan_ips() {
	local family="$1"
	local NET_ADDR
	local iface addr addrs lan_nets="" zone
	for zone in $(uci -q show firewall | awk -F '[.=]' '$3=="zone"{z[$2]=1} $3=="name" && $4=="\047lan\047" && z[$2]{print $2}'); do
		lan_nets="$lan_nets $(uci -q get "firewall.$zone.network")"
	done
	[ -n "$(echo $lan_nets)" ] || lan_nets="lan"

	local INTERFACES=$(ubus call network.interface dump | jsonfilter -e \
			'@.interface[@.route[0]].interface')
	for iface in $INTERFACES; do
		case " $lan_nets " in
			*" $iface "*) continue ;;
		esac
		case "$iface" in
			loopback|lan|lan[0-9_-]*) continue ;;
		esac
		if [ "$family" = "ip6" ]; then
			network_get_ipaddrs6 addrs "$iface"
		else
			network_get_ipaddrs addrs "$iface"
		fi
		for addr in $addrs; do
			case "$addr" in
				""|0.0.0.0|::|fe80:*) continue ;;
			esac
			case " $NET_ADDR " in
				*" $addr "*) ;;
				*) NET_ADDR="${NET_ADDR:+$NET_ADDR }$addr" ;;
			esac
		done
	done
	echo "$NET_ADDR"
}

get_lan_devices() {
	local zone zones networks="" zone_devs="" network device
	type network_flush_cache >/dev/null 2>&1 && network_flush_cache
	zones=$(uci -q show firewall | awk -F '[.=]' '
		$3 == "zone" { zones[$2] = 1 }
		$3 == "name" && $4 == "\047lan\047" && zones[$2] { print $2 }
	')
	for zone in $zones; do
		networks="$networks $(uci -q get "firewall.$zone.network")"
		zone_devs="$zone_devs $(uci -q get "firewall.$zone.device")"
	done
	[ -n "$(echo $networks $zone_devs)" ] || networks=lan

	{
		for network in $networks; do
			device=""
			network_get_device device "$network"
			[ -z "$device" ] && device=$(uci -q -p /tmp/state get "network.${network}.device" 2>/dev/null)
			[ -n "$device" ] && printf '%s\n' "$device"
		done
		for device in $zone_devs; do
			[ -n "$device" ] && printf '%s\n' "$device"
		done
	} | sort -u
}

get_lan_cidrs() {
	local family="$1" device
	shift
	for device in "$@"; do
		ip -o "-$family" addr show dev "$device" 2>/dev/null
	done | awk 'NF >= 4 && !seen[$4]++ { print $4 }'
}

get_local_ips() {
	local family="$1"
	local ALL_IPS WAN_IPS ip NET_ADDR
	if [ "$family" = "ip6" ]; then
		ALL_IPS=$(ip -o -6 addr show scope global | awk '{print $4}' | cut -d/ -f1)
		WAN_IPS=$(get_wan_ips ip6)
	else
		ALL_IPS=$(ip -o -4 addr show scope global | awk '{print $4}' | cut -d/ -f1)
		WAN_IPS=$(get_wan_ips ip4)
	fi
	# 补充回环（scope global 不包含）
	[ "$family" = "ip6" ] && ALL_IPS="$ALL_IPS ::1"
	[ "$family" != "ip6" ] && ALL_IPS="$ALL_IPS 127.0.0.1"
	for ip in $ALL_IPS; do
		case "$ip" in
			""|0.0.0.0|::) continue ;;
		esac
		case " $WAN_IPS " in
			*" $ip "*) continue ;;
		esac
		case " $NET_ADDR " in
			*" $ip "*) ;;
			*) NET_ADDR="${NET_ADDR:+$NET_ADDR }$ip" ;;
		esac
	done
	for ip in $NET_ADDR; do
		echo "$ip"
	done
}

sync_wan_ip_cache_and_conntrack() {
	local family="$1"
	local new_ips="$2"
	[ -d "$TMP_PATH" ] || mkdir -p "$TMP_PATH" 2>/dev/null
	local cache_file="${TMP_PATH}/wan_${family}.cache"
	local old_ips=""
	[ -f "$cache_file" ] && old_ips=$(cat "$cache_file" 2>/dev/null)
	printf '%s\n' "$new_ips" > "$cache_file"
	[ -n "$old_ips" ] || return 0

	local has_ct=0
	command -v conntrack >/dev/null 2>&1 && has_ct=1
	local old_ip
	for old_ip in $old_ips; do
		case " $new_ips " in
			*" $old_ip "*) ;;
			*)
				echo "$old_ip"
				if [ "$has_ct" = "1" ]; then
					if [ "$family" = "ip6" ]; then
						conntrack -D -f ipv6 -p udp --reply-dst "$old_ip" >/dev/null 2>&1
						conntrack -D -f ipv6 -p udp --orig-src "$old_ip" >/dev/null 2>&1
					else
						conntrack -D -p udp --reply-dst "$old_ip" >/dev/null 2>&1
					fi
				fi
			;;
		esac
	done
	return 0
}

COMMON_TCP_REDIR_PORTS="22,25,53,80,143,443,853,873,5222,8080,8443,9418"

resolve_set_tcp_ports() {
	local p="$1"
	if [ -z "$p" ] || [ "$p" = "$COMMON_TCP_REDIR_PORTS" ]; then
		printf '1:65535'
	else
		printf '%s' "$p"
	fi
}

resolve_catchall_tcp_ports() {
	local p="$1" chn="$2" gfw="$3" tpm="$4" shunt="$5"
	if [ "$tpm" != "disable" ] && [ "${chn:-0}" = "0" ] && [ "${gfw:-0}" = "0" ] && [ "${shunt:-0}" != "1" ]; then
		if [ -z "$p" ] || [ "$p" = "$COMMON_TCP_REDIR_PORTS" ]; then
			printf '1:65535'
			return
		fi
	fi
	printf '%s' "$p"
}

emit_builtin_ip_rules() {
	case "$1" in
		direct_ip|proxy_ip)
			[ -f "${RULES_PATH}/$1" ] && sed 's/#.*//; /^[[:space:]]*$/d' "${RULES_PATH}/$1" 2>/dev/null
		;;
	esac
}

emit_uci_single_node_ip_rules() {
	local target_mode="$1"
	local _g_nid="${NODE:-$(config_n_get @global[0] node)}"
	if [ -n "$_g_nid" ] && [ "$(config_n_get "$_g_nid" protocol)" = "_shunt" ]; then
		return 0
	fi
	uci -q show "${CONFIG}" 2>/dev/null | awk -v target_mode="$target_mode" '
		function trim(s) {
			gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
			return s
		}
		function norm_ip_key(s,   k) {
			k = tolower(s)
			if (k !~ /:/ && k ~ /\/32$/) sub(/\/32$/, "", k)
			else if (k ~ /:/ && k ~ /\/128$/) sub(/\/128$/, "", k)
			return k
		}
		function is_valid_ip_cidr(s) {
			if (s ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(\/[0-9]+)?$/) return 1
			if (s ~ /:/ && s ~ /^[0-9a-fA-F:]+(\/[0-9]+)?$/) return 1
			return 0
		}
		/^[^.=]+\.[^.=]+=simple_shunt_rule$/ {
			line = $0
			sub(/^[^.=]+\./, "", line)
			sub(/=simple_shunt_rule$/, "", line)
			if (!(line in is_rule)) {
				is_rule[line] = 1
				order[++n] = line
				en[line] = "1"
				inv[line] = "0"
				node[line] = "_default"
			}
			next
		}
		/^[^.=]+\.[^.=]+\.[^.=]+=/ {
			eq = index($0, "=")
			lhs = substr($0, 1, eq - 1)
			val = substr($0, eq + 1)
			d1 = index(lhs, ".")
			rest = substr(lhs, d1 + 1)
			d2 = index(rest, ".")
			if (d2 <= 0) next
			sec = substr(rest, 1, d2 - 1)
			if (!(sec in is_rule)) next
			opt = substr(rest, d2 + 1)
			gsub(/\047/, " ", val)
			v = trim(val)
			if (opt == "enabled") en[sec] = v
			else if (opt == "invert") inv[sec] = v
			else if (opt == "node") node[sec] = v
			else if (opt == "sources" || opt == "port" || opt == "protocol") {
				if (v != "") constrained[sec] = 1
			} else if (opt == "inbound") {
				if (v != "") {
					has_inb[sec] = 1
					if ((" " v " ") ~ /[[:space:]]tproxy[[:space:]]/) inb_tp[sec] = 1
				}
			} else if (opt == "ip_cidrs") {
				ips[sec] = ips[sec] " " val
			}
		}
		END {
			for (i = 1; i <= n; i++) {
				s = order[i]
				if (en[s] == "0" || inv[s] == "1" || constrained[s]) continue
				if (has_inb[s] && !inb_tp[s]) continue
				if (node[s] == "") continue
				b = (node[s] == "_blackhole") ? "block_ip" : ((node[s] == "_direct") ? "direct_ip" : "proxy_ip")
				m = split(ips[s], arr, /[,;[:space:]]+/)
				for (j = 1; j <= m; j++) {
					t = arr[j]
					sub(/#.*/, "", t)
					t = trim(t)
					if (t == "" || tolower(t) ~ /^geoip[:\/]/) continue
					if (!is_valid_ip_cidr(t)) continue
					k = norm_ip_key(t)
					if (k in claimed) continue
					claimed[k] = b
					rec_n++
					rec_b[rec_n] = b
					rec_v[rec_n] = t
				}
			}
			if (target_mode == "block_ip") {
				for (i = 1; i <= rec_n; i++) {
					if (rec_b[i] == "block_ip") print "USR\t" rec_v[i]
				}
			} else {
				for (i = 1; i <= rec_n; i++) {
					if (rec_b[i] == "block_ip") print "BLK\t" rec_v[i]
					else if (rec_b[i] != target_mode) print "OVR\t" rec_v[i]
				}
				for (i = 1; i <= rec_n; i++) {
					if (rec_b[i] == target_mode) print "USR\t" rec_v[i]
				}
			}
		}
	'
}

filter_stock_user_ip_rules() {
	local fname="$1" is_rh="$2"
	local ufile="${USER_RULES_PATH}/${fname}"
	local bfile="${USER_RULES_PATH}/block_ip"
	local migrated_flag="${USER_RULES_PATH}/.builtin_migrated"
	local ofile=""
	if [ "$fname" = "direct_ip" ]; then
		ofile="${USER_RULES_PATH}/proxy_ip"
	elif [ "$fname" = "proxy_ip" ]; then
		ofile="${USER_RULES_PATH}/direct_ip"
	fi
	{
		if [ "$fname" != "block_ip" ] && [ -s "$bfile" ]; then
			sed 's/#.*//' "$bfile" 2>/dev/null | awk '{gsub(/^[ \t\r]+|[ \t\r]+$/, ""); if ($0 != "") print "BLK\t" $0}'
		fi
		if [ -n "$ofile" ] && [ -s "$ofile" ]; then
			if [ -f "$migrated_flag" ]; then
				sed 's/#.*//' "$ofile" 2>/dev/null | awk '{gsub(/^[ \t\r]+|[ \t\r]+$/, ""); if ($0 != "") print "OVR\t" $0}'
			fi
		fi
		if [ -s "$ufile" ]; then
			if [ "$fname" != "block_ip" ] && [ "$is_rh" = "1" ] && [ ! -f "$migrated_flag" ]; then
				emit_builtin_ip_rules "$fname" | awk '{gsub(/^[ \t\r]+|[ \t\r]+$/, ""); if ($0 != "") print "SKP\t" $0}'
			fi
			sed 's/#.*//' "$ufile" 2>/dev/null | awk '{gsub(/^[ \t\r]+|[ \t\r]+$/, ""); if ($0 != "") print "USR\t" $0}'
		fi
		emit_uci_single_node_ip_rules "$fname"
		if [ "$fname" != "block_ip" ] && [ "$is_rh" != "1" ]; then
			emit_builtin_ip_rules "$fname" | awk '{gsub(/^[ \t\r]+|[ \t\r]+$/, ""); if ($0 != "") print "STK\t" $0}'
		fi
	} | awk -F '\t' -v mode="$fname" '
		function norm_ip_key(s,   k) {
			k = tolower(s)
			if (k !~ /:/ && k ~ /\/32$/) sub(/\/32$/, "", k)
			else if (k ~ /:/ && k ~ /\/128$/) sub(/\/128$/, "", k)
			return k
		}
		$1 == "BLK" { blk[norm_ip_key($2)] = 1; next }
		$1 == "OVR" { ovr[norm_ip_key($2)] = 1; next }
		$1 == "SKP" { skp[norm_ip_key($2)] = 1; next }
		$1 == "USR" {
			k = norm_ip_key($2)
			if (k in blk || k in skp || k in seen) next
			if (mode == "proxy_ip" && (k in ovr)) next
			seen[k] = 1
			print $2
			next
		}
		$1 == "STK" {
			k = norm_ip_key($2)
			if (k in blk || k in ovr || k in seen) next
			seen[k] = 1
			print $2
		}
	'
}
