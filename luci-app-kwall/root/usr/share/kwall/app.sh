#!/bin/sh
# Copyright (C) 2018-2020 L-WRT Team
# Copyright (C) 2021-2025 xiaorouji
# Copyright (C) 2026 Openwrt-Passwall Organization
# Copyright (C) 2026 kiddin9

. /lib/functions.sh
. /lib/functions/service.sh
. /usr/share/libubox/jshn.sh

. /usr/share/kwall/utils.sh
GLOBAL_ACL_PATH=${TMP_ACL_PATH}/default
LUA_UTIL_PATH=/usr/lib/lua/luci/kwall
UTIL_SINGBOX=$LUA_UTIL_PATH/util_sing-box.lua
SINGBOX_MIN_VER="1.14.0"
SINGBOX_BIN=$(first_type /usr/bin/sing-box sing-box)
SINGBOX_VER=""
SINGBOX_VER_OK=0
if [ -n "$SINGBOX_BIN" ]; then
	_sb_chk=$(lua -e "local api = require 'luci.kwall.api'; local ok, v = api.check_singbox_version(); print((ok and '1|' or '0|') .. tostring(v or ''))" 2>/dev/null)
	[ "${_sb_chk%%|*}" = "1" ] && SINGBOX_VER_OK=1
	SINGBOX_VER="${_sb_chk#*|}"
	unset _sb_chk
fi

check_run_environment() {
	if [ -n "$SINGBOX_BIN" ] && [ "$SINGBOX_VER_OK" != "1" ]; then
		echolog "错误：检测到当前 Sing-Box 版本 (${SINGBOX_VER:-未知}) 低于最低支持基线 ${SINGBOX_MIN_VER}+，所有 Sing-Box 相关功能将报错并拒绝启动！请升级 Sing-Box 核心。"
	fi
	local dnsmasq_info=$(dnsmasq -v 2>/dev/null)
	local dnsmasq_ver=$(echo "$dnsmasq_info" | sed -n '1s/.*version \([0-9][0-9]*\.[0-9][0-9.]*\).*/\1/p')
	dnsmasq_ver="${dnsmasq_ver%.}"
	local has_fw4=$(command -v fw4 >/dev/null && echo 1 || echo 0)
	local has_nft=$(command -v nft >/dev/null && echo 1 || echo 0)
	if [ "$has_fw4" -eq 1 ] && [ "$has_nft" -eq 1 ]; then
		NFT_READY=1
		local dep_list="kmod-nft-socket kmod-nft-tproxy kmod-nft-nat kmod-nf-reject kmod-nf-reject6"
		local file_path="/usr/lib/opkg/info"
		local file_ext=".control"
		[ -d "/lib/apk/packages" ] && { file_path="/lib/apk/packages"; file_ext=".list"; }
		if [ -n "$dnsmasq_ver" ] && [ "$(check_ver "$dnsmasq_ver" "2.87")" = "1" ]; then
			echolog "警告：Dnsmasq ($dnsmasq_ver) 低于 2.87，不支持原生 nftset 分流，请升级 dnsmasq-full！"
		fi
		local pkg
		for pkg in $dep_list; do
			if [ ! -s "${file_path}/${pkg}${file_ext}" ]; then
				echolog "警告：fw4 (nftables) 透明代理缺失基础依赖 ${pkg}！"
			fi
		done
	else
		echolog "错误：KWall 仅支持 fw4 (nftables) 防火墙环境！(has_fw4:$has_fw4/has_nft:$has_nft)"
	fi
}

run_redir2socks() {
	local flag tcp_tproxy local_port socks_address socks_port socks_username socks_password config_file log_file param
	for param in "$@"; do
		case "$param" in
			flag=*) flag="${param#*=}" ;;
			tcp_tproxy=*) tcp_tproxy="${param#*=}" ;;
			local_port=*) local_port="${param#*=}" ;;
			socks_address=*) socks_address="${param#*=}" ;;
			socks_port=*) socks_port="${param#*=}" ;;
			socks_username=*) socks_username="${param#*=}" ;;
			socks_password=*) socks_password="${param#*=}" ;;
			config_file=*) config_file="${param#*=}" ;;
			log_file=*) log_file="${param#*=}" ;;
		esac
	done
	[ -n "$log_file" ] || log_file="/dev/null"
	socks_address="${socks_address#[}"
	socks_address="${socks_address%]}"
	if ! printf '%s' "$socks_address" | grep -Eq "^(${IPv4_REGEX})$" && ! printf '%s' "$socks_address" | grep -Eq "^(${IPv6_REGEX})$"; then
		local _resolved=$(get_host_ip "ipv4" "$socks_address")
		[ -z "$_resolved" ] && _resolved=$(get_host_ip "ipv6" "$socks_address")
		[ -n "$_resolved" ] && socks_address="$_resolved"
	fi
	local _way="redirect"
	[ -n "$tcp_tproxy" ] && _way="tproxy"
	local _bin="" _util="" _name=""
	if [ -n "${SINGBOX_BIN}" ] && [ "${SINGBOX_VER_OK}" = "1" ]; then
		_bin="${SINGBOX_BIN}"
		_util="${UTIL_SINGBOX}"
		_name="sing-box"
	elif [ -n "${SINGBOX_BIN}" ]; then
		echolog "  - 错误：当前 Sing-Box 版本 (${SINGBOX_VER:-未知}) 低于最低支持基线 ${SINGBOX_MIN_VER}+，无法启动透明代理桥接 (${flag})！"
		return 1
	else
		echolog "  - 缺少 Sing-Box 核心，无法启动透明代理桥接 (${flag})！"
		return 1
	fi
	local _cfg="${config_file}"
	if [ -z "$_cfg" ]; then
		if [ "$flag" = "default" ]; then
			_cfg="${GLOBAL_ACL_PATH}/global_redir2socks_${local_port}.json"
		else
			_cfg="${TMP_ACL_PATH}/redir2socks_${flag}_${local_port}.json"
		fi
	fi
	json_init
	json_add_string "local_redir_port" "${local_port}"
	json_add_string "tcp_proxy_way" "${_way}"
	json_add_string "server_proto" "socks"
	json_add_string "server_address" "${socks_address}"
	json_add_string "server_port" "${socks_port}"
	json_add_string "server_username" "${socks_username}"
	json_add_string "server_password" "${socks_password}"
	json_add_string "log_file" "${log_file}"
	lua ${_util} gen_proto_config "$(json_dump)" > "${_cfg}"
	if [ "$?" != "0" ] || [ ! -s "${_cfg}" ]; then
		rm -f "${_cfg}"
		echolog "  - 错误：透明代理桥接配置 (${_cfg}) 生成失败！"
		return 1
	fi
	ln_run "${_bin}" "${_name}_r2s_${flag}" "${log_file}" run --disable-color -c "${_cfg}"
}

sanitize_doh_val() {
	printf '%s' "$1" | tr -d ' \t\r\n;\047"`$\\&|<>()'
}

resolve_effective_doh() {
	local raw=$(sanitize_doh_val "$1")
	local is_rh="${2:-0}"
	local proto="${3:-doh}"
	case "$raw" in
		sdns://*|SDNS://*)
			printf '%s' "$raw"
			return 0
		;;
		"")
			if [ "$is_rh" = "1" ]; then
				raw="https://223.5.5.5/dns-query"
			else
				raw="https://1.1.1.1/dns-query"
			fi
		;;
	esac
	if [ "$proto" = "http3" ]; then
		local low=$(printf '%s' "$raw" | tr 'A-Z' 'a-z')
		case "$low" in
			*9.9.9.9*|*149.112.*|*quad9*|*208.67.*|*146.112.*|*opendns*|*libredns*|*1.12.12.12*|*120.53.53.53*|*doh.pub*|*dot.pub*|*360.cn*|*101.226.*)
				echolog "DNS 协议提示：当前 HTTP/3 (DoH3) 上游 ${raw} 可能未开启 QUIC H3 监听，已按原样保留；若解析超时请切换为标准 DoH。" >/dev/null 2>&1 || true
			;;
		esac
	fi
	printf '%s' "$raw"
}

resolve_effective_dot_doq() {
	local raw=$(sanitize_dns_endpoint "$1")
	local is_rh="${2:-0}"
	local proto="${3:-tls}"
	if [ -z "$raw" ]; then
		if [ "$is_rh" = "1" ]; then
			raw="dns.alidns.com,223.5.5.5"
		elif [ "$proto" = "quic" ]; then
			raw="dns.adguard-dns.com,94.140.14.14"
		else
			raw="1.1.1.1"
		fi
		printf '%s' "$raw"
		return 0
	fi
	local low=$(printf '%s' "$raw" | tr 'A-Z' 'a-z')
	local host="${low%%,*}"
	host="${host%%[:#]*}"
	# Complete same-provider TLS SNI hostname when user supplied a bare IP whose certificate lacks IP SAN
	case "$raw" in
		*,*) ;;
		*)
			case "$host" in
				223.5.5.5|223.6.6.6) raw="dns.alidns.com,${host}" ;;
				1.12.12.12|120.53.53.53) raw="dot.pub,${host}" ;;
				101.226.4.6) raw="dot.360.cn,101.226.4.6" ;;
				94.140.14.14) raw="dns.adguard-dns.com,94.140.14.14" ;;
				94.140.14.140) raw="unfiltered.adguard-dns.com,94.140.14.140" ;;
				208.67.222.222|208.67.220.220) raw="dns.opendns.com,${host}" ;;
				76.76.2.11) raw="p0.freedns.controld.com,76.76.2.11" ;;
			esac
		;;
	esac
	if [ "$proto" = "quic" ]; then
		host=$(printf '%s' "${raw%%,*}" | tr 'A-Z' 'a-z')
		host="${host%%[:#]*}"
		case "$host" in
			1.1.1.*|1.0.0.*|*cloudflare*|one.one.one.one|8.8.*|*dns.google*|9.9.9.9|149.112.*|*quad9*|208.67.*|146.112.*|*opendns*|*libredns*|1.12.12.12|120.53.53.53|dot.pub|doh.pub|*360.cn*|101.226.*|119.29.*|119.28.*|114.114.*|180.184.*)
				echolog "DNS 协议提示：当前 DoQ (UDP/853) 上游 ${raw} 可能未开放 RFC 9250 DoQ 服务，已按原样保留；若解析失败请改用 AdGuard/AliDNS DoQ 或切换为 DoH/DoT。" >/dev/null 2>&1 || true
			;;
		esac
	fi
	printf '%s' "$raw"
}

run_singbox() {
	local flag type node redir_port tcp_proxy_way socks_address socks_port socks_username socks_password http_address http_port http_username http_password
	local dns_listen_port direct_dns_listen_port realip_dns_listen_port direct_dns_query_strategy direct_dns_port direct_dns_udp_server direct_dns_tcp_server direct_dns_doh direct_dns_http3 bootstrap_dns_server remote_dns_protocol remote_dns_udp_server remote_dns_tcp_server remote_dns_doh remote_dns_client_ip remote_fakedns remote_dns_query_strategy remote_rewrite_ttl dns_cache dns_socks_address dns_socks_port
	local loglevel log_file config_file server_host server_port no_run use_direct_list use_proxy_list use_block_list use_gfw_list chn_list udp_proxy_drop_ports run_in_global tun_mode
	eval_set_val "$@"
	if [ -z "$SINGBOX_BIN" ]; then
		[ -z "$no_run" ] && echolog "错误：未找到 Sing-Box 核心程序，无法启动 (${flag:-sing-box})！"
		return 1
	fi
	if [ "$SINGBOX_VER_OK" != "1" ]; then
		[ -z "$no_run" ] && echolog "错误：当前 Sing-Box 版本 (${SINGBOX_VER:-未知}) 低于最低支持基线 ${SINGBOX_MIN_VER}+，已拒绝启动 (${flag:-sing-box})！请升级 Sing-Box 核心。"
		return 1
	fi
	[ -z "$type" ] && {
		type=$(echo $(config_n_get $node type) | tr 'A-Z' 'a-z')
		[ "$type" != "sing-box" ] && [ -n "$SINGBOX_BIN" ] && type="sing-box"
	}
	[ -z "$type" ] && return 1
	[ -n "$log_file" ] || log_file="/dev/null"
	json_init
	if [ "$log_file" = "/dev/null" ]; then
		json_add_string "log" "0"
	else
		json_add_string "log" "1"
		json_add_string "logfile" "${log_file}"
	fi
	[ -z "$loglevel" ] && loglevel=$(config_n_get @global[0] loglevel "warn")
	json_add_string "loglevel" "$loglevel"

	[ -n "$flag" ] && json_add_string "flag" "$flag"
	[ -n "$node" ] && json_add_string "node" "$node"
	[ -n "$udp_proxy_drop_ports" ] && json_add_string "udp_proxy_drop_ports" "$udp_proxy_drop_ports"
	[ -n "$server_host" ] && json_add_string "server_host" "$server_host"
	[ -n "$server_port" ] && json_add_string "server_port" "$server_port"
	[ -n "$redir_port" ] && json_add_string "redir_port" "$redir_port"
	[ -n "$tcp_proxy_way" ] && json_add_string "tcp_proxy_way" "$tcp_proxy_way"
	[ -n "$tun_mode" ] && json_add_string "tun_mode" "$tun_mode"
	[ -z "$socks_username" ] && [ -n "$PW_IN_USER" ] && socks_username="$PW_IN_USER"
	[ -z "$socks_password" ] && [ -n "$PW_IN_PASS" ] && socks_password="$PW_IN_PASS"
	[ -z "$http_username" ] && [ -n "$socks_username" ] && http_username="$socks_username"
	[ -z "$http_password" ] && [ -n "$socks_password" ] && http_password="$socks_password"
	[ -n "$socks_address" ] && json_add_string "local_socks_address" "$socks_address"
	[ -n "$socks_port" ] && json_add_string "local_socks_port" "$socks_port"
	[ -n "$PW_IN_MIXED" ] && json_add_string "local_socks_mixed" "$PW_IN_MIXED"
	[ -n "$socks_username" ] && [ -n "$socks_password" ] && {
		json_add_string "local_socks_username" "$socks_username"
		json_add_string "local_socks_password" "$socks_password"
	}
	[ -n "$http_address" ] && json_add_string "local_http_address" "$http_address"
	[ -n "$http_port" ] && json_add_string "local_http_port" "$http_port"
	[ -n "$http_username" ] && [ -n "$http_password" ] && {
		json_add_string "local_http_username" "$http_username"
		json_add_string "local_http_password" "$http_password"
	}
	[ -n "$dns_socks_address" ] && [ -n "$dns_socks_port" ] && {
		json_add_string "dns_socks_address" "${dns_socks_address}"
		json_add_string "dns_socks_port" "${dns_socks_port}"
	}
	[ -n "$dns_listen_port" ] && json_add_string "dns_listen_port" "${dns_listen_port}"
	[ -n "$direct_dns_listen_port" ] && json_add_string "direct_dns_listen_port" "${direct_dns_listen_port}"
	[ -n "$realip_dns_listen_port" ] && json_add_string "realip_dns_listen_port" "${realip_dns_listen_port}"
	[ -n "$dns_cache" ] && json_add_string "dns_cache" "${dns_cache}"

	if [ -n "$direct_dns_doh" ]; then
		json_add_string "direct_dns_doh" "$direct_dns_doh"
		[ "$direct_dns_http3" = "1" ] && json_add_string "direct_dns_http3" "1"
		[ -n "$bootstrap_dns_server" ] && json_add_string "bootstrap_dns_server" "$bootstrap_dns_server"
		if [ -z "$no_run" ] && ! is_returnhome_mode; then
			local _sb_decs=$(get_cache_var "ACTIVE_DIRECT_ECS24")
			[ -z "$_sb_decs" ] && _sb_decs=$(get_public_wan_ecs24)
			[ -n "$_sb_decs" ] && {
				set_cache_var "ACTIVE_DIRECT_ECS24" "$_sb_decs"
				json_add_string "direct_dns_client_ip" "$_sb_decs"
			}
		fi
	elif [ -n "$direct_dns_udp_server" ]; then
		direct_dns_port=$(echo ${direct_dns_udp_server} | awk -F '#' '{print $2}')
		json_add_string "direct_dns_udp_server" "$(echo ${direct_dns_udp_server} | awk -F '#' '{print $1}')"
	elif [ -n "$direct_dns_tcp_server" ]; then
		direct_dns_port=$(echo ${direct_dns_tcp_server} | awk -F '#' '{print $2}')
		json_add_string "direct_dns_tcp_server" "$(echo ${direct_dns_tcp_server} | awk -F '#' '{print $1}')"
	else
		json_add_string "direct_dns_udp_server" "$(echo ${LOCAL_DNS} | awk -F '#' '{print $1}')"
		direct_dns_port=$(echo ${LOCAL_DNS} | awk -F '#' '{print $2}')
	fi
	json_add_string "direct_dns_port" "${direct_dns_port:-53}"
	direct_dns_query_strategy=${direct_dns_query_strategy:-UseIP}
	json_add_string "direct_dns_query_strategy" "${direct_dns_query_strategy}"

	[ -n "$remote_dns_query_strategy" ] && json_add_string "remote_dns_query_strategy" "${remote_dns_query_strategy}"
	case "$remote_dns_protocol" in
		udp)
			local _dns_address=$(echo "$remote_dns_udp_server" | awk -F '#' '{print $1}')
			local _dns_port=$(echo "$remote_dns_udp_server" | awk -F '#' '{print ($2 ? $2 : 53)}')
			json_add_string "remote_dns_udp_server" "$_dns_address"
			json_add_string "remote_dns_udp_port" "$_dns_port"
		;;
		quic)
			json_add_string "remote_dns_quic" "1"
			json_add_string "remote_dns_udp_server" "$remote_dns_udp_server"
			json_add_string "remote_dns_udp_port" "853"
		;;
		tcp)
			local _dns_address=$(echo "$remote_dns_tcp_server" | awk -F '#' '{print $1}')
			local _dns_port=$(echo "$remote_dns_tcp_server" | awk -F '#' '{print ($2 ? $2 : 53)}')
			json_add_string "remote_dns_tcp_server" "$_dns_address"
			json_add_string "remote_dns_tcp_port" "$_dns_port"
		;;
		tls)
			json_add_string "remote_dns_tls" "1"
			json_add_string "remote_dns_tcp_server" "$remote_dns_tcp_server"
			json_add_string "remote_dns_tcp_port" "853"
		;;
		doh|http3)
			json_add_string "remote_dns_doh" "$remote_dns_doh"
			[ "$remote_dns_protocol" = "http3" ] && json_add_string "remote_dns_http3" "1"
		;;
	esac

	[ -n "$remote_dns_client_ip" ] && json_add_string "remote_dns_client_ip" "${remote_dns_client_ip}"
	[ "$remote_fakedns" = "1" ] && json_add_string "remote_dns_fake" "1"
	[ -n "$remote_rewrite_ttl" ] && json_add_string "remote_rewrite_ttl" "${remote_rewrite_ttl}"
	[ -n "$chn_list" ] && json_add_string "chn_list" "$chn_list"
	[ -n "$use_direct_list" ] && json_add_string "use_direct_list" "$use_direct_list"
	[ -n "$use_proxy_list" ] && json_add_string "use_proxy_list" "$use_proxy_list"
	[ -n "$use_block_list" ] && json_add_string "use_block_list" "$use_block_list"
	[ -n "$use_gfw_list" ] && json_add_string "use_gfw_list" "$use_gfw_list"
	[ -n "$no_run" ] && json_add_string "no_run" "1"
	[ -n "$run_in_global" ] && json_add_string "run_in_global" "1"
	local _json_arg="$(json_dump)"
	lua $UTIL_SINGBOX gen_config "${_json_arg}" > "$config_file"
	local _gen_rc=$?
	if [ "$_gen_rc" != "0" ] || [ ! -s "$config_file" ]; then
		rm -f "$config_file"
		[ -z "$no_run" ] && echolog "错误：Sing-Box 配置文件 $config_file 生成失败，进程已终止启动！"
		return 1
	fi
	[ -n "$no_run" ] && return 0

	local test_log_file="${TMP_PATH}/${config_file##*/}_test.log"
	local status=0
	local _ov_bypassed=0
	if [ -n "$run_in_global" ] || [ "$flag" = "socks_failover" ]; then
		"$SINGBOX_BIN" check --disable-color -c "$config_file" > "$test_log_file" 2>&1
		status=$?
		if [ "${status}" != 0 ] && [ -n "$run_in_global" ] && [ "$(config_n_get @global_singbox[0] custom_override_enable 0)" = "1" ]; then
			local _ov_err="$(head -n 2 "$test_log_file" 2>/dev/null | tr '\r\n' ' ')"
			if KWALL_SKIP_JSON_OVERRIDE=1 lua $UTIL_SINGBOX gen_config "${_json_arg}" > "$config_file" 2>/dev/null \
				&& [ -s "$config_file" ] && "$SINGBOX_BIN" check --disable-color -c "$config_file" > "$test_log_file" 2>&1; then
				status=0
				_ov_bypassed=1
				printf '%s\n' "${_ov_err:-invalid override}" > "${TMP_PATH}/json_override_bypassed"
				echolog "  ! 自定义 JSON 覆写熔断保护：Sing-Box 自定义 JSON 覆写未通过语法校验（${_ov_err}），已自动跳过覆写层并以安全基线正常启动（零断网）！"
				KW_OV_ERR="$_ov_err" lua -e "local api = require 'luci.kwall.api'; pcall(api.record_logbook_event, 'config.override_bypassed', 'warn', 'sing-box', 'Sing-Box 自定义 JSON 覆写校验未通过，已自动熔断跳过以保障网络零中断：' .. (os.getenv('KW_OV_ERR') or ''), false)" >/dev/null 2>&1
			fi
		fi
	fi
	if [ "${status}" = 0 ]; then
		rm -f "${test_log_file}"
		if [ -n "$run_in_global" ] && [ -z "$no_run" ]; then
			[ "$_ov_bypassed" = "0" ] && rm -f "${TMP_PATH}/json_override_bypassed" 2>/dev/null
			rm -f "${TMP_PATH}/config_check_rejected" 2>/dev/null
			printf '%s\n' "${_json_arg}" > "${GLOBAL_ACL_PATH}/global_gen_args.json"
		fi
		ln_run "$SINGBOX_BIN" "sing-box" "${log_file}" run --disable-color -c "$config_file" || return 1
	else
		echolog "Sing-Box 配置文件 $config_file 校验有误，进程启动失败，错误信息："
		cat "${test_log_file}" >> "${LOG_FILE}"
		rm -f "${test_log_file}"
		return 1
	fi
	return 0
}

run_socks() {
	local flag node bind socks_port config_file http_port relay_port log_file no_run loglevel
	eval_set_val "$@"
	if [ -n "$config_file" ]; then
		case "$config_file" in /*) ;; *) config_file="$TMP_PATH/$config_file" ;; esac
	fi
	[ -n "$http_port" ] || http_port=0
	if [ -z "$log_file" ] || [ "$log_file" = "/dev/null" ]; then
		log_file="/dev/null"
	elif [ "${log_file#"$TMP_PATH/"}" = "$log_file" ]; then
		log_file=$TMP_PATH/$log_file
	fi
	loglevel=${loglevel:-warn}

	local _is_follow_default=0 _bridged_default=0
	local type="" remarks="" server_host="" server_port=""
	if [ "$node" = "default" ]; then
		_is_follow_default=1
		local _ed_acl="${ENABLED_DEFAULT_ACL:-$(get_cache_var "ENABLED_DEFAULT_ACL")}"
		local _fo_act="$(get_cache_var "FAILOVER_ACTIVE")"
		local _fo_prt="$(get_cache_var "FAILOVER_PORT")"
		local _g_run="${ACL_GLOBAL_node:-$(get_cache_var "ACL_GLOBAL_node")}"
		local _gs="${GLOBAL_SOCKS_server:-$(get_cache_var "GLOBAL_SOCKS_server")}"
		if [ "$_ed_acl" = "1" ] && [ -n "${SINGBOX_BIN}" ]; then
			if [ "$_g_run" = "socks_failover" ] && [ "$_fo_act" = "1" ] && [ -n "$_fo_prt" ]; then
				type="socks"
				server_host="127.0.0.1"
				server_port="$_fo_prt"
				remarks="跟随当前主节点(智能优选 127.0.0.1:${_fo_prt})"
				_bridged_default=1
			elif [ -n "$_gs" ] && [ "${_gs#*:}" != "$_gs" ]; then
				type="socks"
				server_host="127.0.0.1"
				server_port="${_gs##*:}"
				remarks="跟随当前主节点(127.0.0.1:${server_port})"
				_bridged_default=1
			fi
		fi
		if [ "$_bridged_default" != "1" ]; then
			local _cfg_main=$(config_n_get @global[0] node)
			if [ "$_ed_acl" = "1" ] && [ "$_g_run" = "socks_failover" ]; then
				_cfg_main="$(get_cache_var "socks_failover")"
				[ -z "$_cfg_main" ] && _cfg_main="$(get_cache_var "FAILOVER_MAIN_NODE")"
			fi
			if [ -n "$_cfg_main" ] && [ "$_cfg_main" != "nil" ] && [ "$_cfg_main" != "$flag" ] && \
			   ! { [ "$(config_get_type "$_cfg_main")" = "socks" ] && [ "$(config_n_get "$_cfg_main" node)" = "default" ]; }; then
				node="$_cfg_main"
			else
				echolog "  - Socks节点：[跟随当前主节点]，当前未配置可用主出站节点，跳过启动 ${bind}:${socks_port}"
				return 1
			fi
		fi
	fi
	if [ "$_bridged_default" != "1" ]; then
		type=$(echo $(config_n_get $node type) | tr 'A-Z' 'a-z')
		remarks=$(config_n_get $node remarks)
		server_host=$(config_n_get $node address)
		server_port=$(config_n_get $node port)

		if [ "$(config_get_type $node)" = "socks" ]; then
			type="socks"
			server_host="127.0.0.1"
			remarks="Socks 配置($server_port 端口)"
		fi
	fi

	[ -n "$relay_port" ] && {
		server_host="127.0.0.1"
		server_port=$relay_port
	}
	local error_msg tmp

	if [ -n "$server_host" ] && [ -n "$server_port" ]; then
		check_host $server_host
		[ $? != 0 ] && {
			echolog "  - Socks节点：[$remarks]${server_host} 是非法的服务器地址，无法启动！"
			return 1
		}
		tmp="${server_host}:${server_port}"
	else
		error_msg="某种原因，此 Socks 服务的相关配置已失联，启动中止！"
	fi

	if [ "$type" = "sing-box" ]; then
		local protocol=$(config_n_get $node protocol)
		if [ "$protocol" = "_shunt" ] || [ "$protocol" = "_iface" ] || [ "$protocol" = "_urltest" ] || [ "$protocol" = "warp" ] || [ "$protocol" = "masque" ]; then
			unset error_msg
		fi
	fi

	if [ -n "${error_msg}" ] && [ -n "$(config_n_get $node hysteria2_hop)" ]; then
		unset error_msg
	fi

	[ -n "${error_msg}" ] && {
		[ "$bind" != "127.0.0.1" ] && echolog "  - Socks节点：[$remarks]${tmp}，启动中止 ${bind}:${socks_port} ${error_msg}"
		return 1
	}
	[ "$bind" != "127.0.0.1" ] && echolog "  - Socks节点：[$remarks]${tmp}，启动 ${bind}:${socks_port}"

	local _in_mixed="0" _in_user="" _in_pass=""
	if [ "$(config_get_type "$flag")" = "socks" ] && [ "$flag" != "socks_failover" ]; then
		_in_mixed=$(config_n_get "$flag" mixed 1)
		if [ "$(config_n_get "$flag" enable_auth 0)" = "1" ]; then
			_in_user=$(config_n_get "$flag" username)
			_in_pass=$(config_n_get "$flag" password)
			if [ -z "$_in_user" ] || [ -z "$_in_pass" ]; then
				_in_user=""
				_in_pass=""
			fi
		fi
	fi

	json_init
	json_add_string "node" "${node}"
	json_add_string "server_host" "${server_host}"
	json_add_string "server_port" "${server_port}"
	case "$type" in
	socks)
		local socks_username="" socks_password=""
		if [ "$_bridged_default" != "1" ] && { [ "$(config_get_type "$node")" != "socks" ] || [ "$(config_n_get "$node" enable_auth 0)" = "1" ]; }; then
			socks_username=$(config_n_get $node username)
			socks_password=$(config_n_get $node password)
		fi
		[ "$http_port" != "0" ] && {
			http_flag=1
			config_file="${config_file%%.*}+http${config_file#${config_file%%.*}}"
			json_add_string "local_http_address" "$bind"
			json_add_string "local_http_port" "$http_port"
			[ -n "$_in_user" ] && [ -n "$_in_pass" ] && {
				json_add_string "local_http_username" "$_in_user"
				json_add_string "local_http_password" "$_in_pass"
			}
		}
		json_add_null "server_host"
		json_add_null "server_port"
		json_add_string "local_socks_address" "$bind"
		json_add_string "local_socks_port" "$socks_port"
		json_add_string "local_socks_mixed" "$_in_mixed"
		[ -n "$_in_user" ] && [ -n "$_in_pass" ] && {
			json_add_string "local_socks_username" "$_in_user"
			json_add_string "local_socks_password" "$_in_pass"
		}
		json_add_string "server_proto" "socks"
		json_add_string "server_address" "${server_host}"
		json_add_string "server_port" "${server_port}"
		json_add_string "server_username" "${socks_username}"
		json_add_string "server_password" "${socks_password}"
		if [ -n "${SINGBOX_BIN}" ] && [ "${SINGBOX_VER_OK}" = "1" ]; then
			type="sing-box"
			local bin="${SINGBOX_BIN}"
			local util="${UTIL_SINGBOX}"
		elif [ -n "${SINGBOX_BIN}" ]; then
			[ -z "$no_run" ] && echolog "错误：当前 Sing-Box 版本 (${SINGBOX_VER:-未知}) 低于最低支持基线 ${SINGBOX_MIN_VER}+，无法启动 Socks 桥接 (${flag})！"
			return 1
		fi
		[ -n "${bin}" ] && [ -n "${util}" ] && {
			lua ${util} gen_proto_config "$(json_dump)" > "$config_file"
			if [ "$?" != "0" ] || [ ! -s "$config_file" ]; then
				rm -f "$config_file"
				[ -z "$no_run" ] && echolog "错误：Socks 桥接配置文件 $config_file 生成失败！"
				return 1
			fi
			[ -n "$no_run" ] || ln_run "$bin" "$type" "$log_file" run --disable-color -c "$config_file" || return 1
		}
		unset bin util
	;;
	sing-box)
		local _args=""
		[ "$http_port" != "0" ] && {
			http_flag=1
			config_file="${config_file%%.*}+http${config_file#${config_file%%.*}}"
			_args="http_address=$bind http_port=$http_port"
		}
		[ -n "$relay_port" ] && _args="${_args} server_host=$server_host server_port=$server_port"
		[ -n "$no_run" ] && _args="${_args} no_run=1"
		PW_IN_MIXED="$_in_mixed" PW_IN_USER="$_in_user" PW_IN_PASS="$_in_pass" \
			run_singbox flag=$flag node=$node socks_address=$bind socks_port=$socks_port config_file=$config_file log_file=$log_file loglevel=$loglevel ${_args} || return 1
	;;
	esac
	unset http_flag

	[ -z "$no_run" ] && [ "${server_host}" != "127.0.0.1" ] && [ "$type" != "sing-box" ] && echo "${node}" >> $TMP_PATH/direct_node_list
	return 0
}

ensure_clash_api_credentials() {
	local cur_port="$(get_cache_var "CLASH_API_PORT")"
	if [ -n "$cur_port" ]; then
		printf '%s' "$cur_port"
		return 0
	fi
	local _capi_port=$(get_new_port 29090 tcp)
	[ -n "$_capi_port" ] || return 1
	set_cache_var "reserved_socks_port_${_capi_port}" "1"
	local _capi_sec=$(head -c 24 /dev/urandom 2>/dev/null | md5sum 2>/dev/null | awk '{print substr($1,1,16)}')
	[ -z "$_capi_sec" ] && _capi_sec="kwl$(date +%s)$$"
	printf '%s' "$_capi_sec" > "${TMP_PATH}/clash_api.secret"
	chmod 600 "${TMP_PATH}/clash_api.secret" 2>/dev/null
	set_cache_var "CLASH_API_PORT" "$_capi_port"
	printf '%s' "$_capi_port"
	return 0
}

start_global() {
	[ -z "$NODE" ] && return 1
	local config_file=${GLOBAL_ACL_PATH}/global.json
	local log_file=${GLOBAL_ACL_PATH}/global.log

	local remarks=$(config_n_get $NODE remarks)
	local server_host=$(config_n_get $NODE address)
	local port=$(config_n_get $NODE port)
	local type=$(echo $(config_n_get $NODE type) | tr 'A-Z' 'a-z')

	local is_socks_cfg=0
	[ "$(config_get_type $NODE)" = "socks" ] && is_socks_cfg=1

	if [ "$type" = "socks" ] || [ "$is_socks_cfg" = "1" ] ; then
		if [ -n "${SINGBOX_BIN}" ]; then
			type="sing-box"
		else
			type="socks"
		fi
		if [ "$is_socks_cfg" = "1" ] ; then
			server_host="127.0.0.1"
			if [ "$NODE" = "socks_failover" ]; then
				local fo_main=$(get_cache_var "FAILOVER_MAIN_NODE")
				remarks="智能优选托管($(config_n_get "$fo_main" remarks) / 端口:$port)"
			else
				remarks="Socks 配置($port 端口)"
			fi
		fi
	fi

	local enable_log=$(config_n_get @global[0] log_node 1)
	[ "$enable_log" != "1" ] && [ ! -f "${TMP_PATH2}/trace_session.json" ] && [ ! -f "${TMP_PATH}/trace_session.json" ] && log_file="/dev/null"
	[ -n "$server_host" ] && [ -n "$port" ] && {
		check_host $server_host
		[ $? != 0 ] && {
			echolog "全局节点：[$remarks]${server_host} 是非法的服务器地址，无法启动！"
			return 1
		}
	}
	echolog "全局节点：[$remarks]，监听端口：$REDIR_PORT"
	local on_node_socks=1
	local node_socks_bind="127.0.0.1"
	GLOBAL_SOCKS_port=$(get_new_port 2070 tcp,udp)
	if [ -z "$GLOBAL_SOCKS_port" ]; then
		echolog "全局节点：内部回环端口分配失败，无法启动！"
		return 1
	fi
	set_cache_var "reserved_socks_port_${GLOBAL_SOCKS_port}" "1"
	if [ "$PROXY_IPV6" = "1" ]; then
		echolog "开启实验性IPv6透明代理(TProxy)，请确认您的节点及类型支持IPv6！"
	fi
	if [ "${TCP_PROXY_WAY}" = "redirect" ]; then
		can_ipt=$(echo "$REDIRECT_LIST" | grep "$type")
	elif [ "${TCP_PROXY_WAY}" = "tproxy" ]; then
		can_ipt=$(echo "$TPROXY_LIST" | grep "$type")
	fi
	[ -z "$can_ipt" ] && type="socks"

	json_init
	json_add_string "node" "$NODE"

	local _socks_flag node_socks_flag _socks_address _socks_port _socks_username _socks_password
	case "$type" in
	socks)
		_socks_flag=1
		_socks_address=$server_host
		_socks_port=$port
		if [ "$is_socks_cfg" != "1" ] || [ "$(config_n_get $NODE enable_auth 0)" = "1" ]; then
			_socks_username=$(config_n_get $NODE username)
			_socks_password=$(config_n_get $NODE password)
		fi
		[ -z "$can_ipt" ] && {
			local _config_file="global_${NODE}_socks.json"
			_socks_address="127.0.0.1"
			_socks_port=$GLOBAL_SOCKS_port
			run_socks flag="global" node=$NODE bind=${node_socks_bind} socks_port=${_socks_port} config_file=${_config_file}
			node_socks_flag=1
			unset _socks_username
			unset _socks_password
		}
	;;
	sing-box)
		local _flag="global"
		local _args="run_in_global=1"
		[ "$on_node_socks" = "1" ] && {
			node_socks_flag=1
			_args="${_args} socks_address=${node_socks_bind} socks_port=${GLOBAL_SOCKS_port}"
		}

		local protocol=$(config_n_get $NODE protocol)
		local v2ray_dns_mode=$(config_n_get @global[0] v2ray_dns_mode doh)
		[ "${DNS_MODE}" != "sing-box" ] && [ "$protocol" = "_shunt" ] && {
			DNS_MODE="sing-box"
		}

		local _shunt_eff_fakedns="$(config_n_get @global[0] remote_fakedns "")"
		[ -z "$_shunt_eff_fakedns" ] && [ "$protocol" = "_shunt" ] && _shunt_eff_fakedns="$(config_n_get $NODE fakedns 0)"
		[ "$protocol" = "_shunt" ] && [ "$_shunt_eff_fakedns" = "1" ] && {
			USE_FAKEDNS=1
			GLOBAL_SHUNT_NODE_FAKEDNS=1
		}

		[ "${DNS_MODE}" = "sing-box" ] && {
			NO_PLUGIN_DNS=1
			_args="${_args} remote_dns_query_strategy=${REMOTE_DNS_QUERY_STRATEGY}"
			local _remote_dns_client_ip=$(config_n_get @global[0] remote_dns_client_ip)
			[ -n "${_remote_dns_client_ip}" ] && _args="${_args} remote_dns_client_ip=${_remote_dns_client_ip}"
			[ "${DNS_CACHE}" = "0" ] && _args="${_args} dns_cache=0"
			resolve_dns_port=$(get_new_port "$NEXT_DNS_LISTEN_PORT" tcp,udp)
			[ -n "$resolve_dns_port" ] || return 1
			_args="${_args} dns_listen_port=${resolve_dns_port}"
			NEXT_DNS_LISTEN_PORT=$(expr $resolve_dns_port + 1)

			local _sb_direct_mode="$(get_direct_dns_mode)"
			case "$_sb_direct_mode" in
				udp)
					_args="${_args} direct_dns_udp_server=$(normalize_dns "$(config_n_get @global[0] direct_dns "${DEF_DIRECT_DNS_IP}:53")")"
				;;
				tcp)
					_args="${_args} direct_dns_tcp_server=$(normalize_dns "$(config_n_get @global[0] direct_dns "${DEF_DIRECT_DNS_IP}:53")")"
				;;
				doh|http3)
					# Direct DoH uses domestic endpoint in normal outbound mode (1) and overseas endpoint in return-home mode (0)
					local _ddoh_prefer_cn=0
					is_returnhome_mode || _ddoh_prefer_cn=1
					local _direct_doh=$(resolve_effective_doh "$(config_n_get @global[0] direct_dns_doh "${DEF_DIRECT_DOH}")" "${_ddoh_prefer_cn}" "${_sb_direct_mode}")
					_args="${_args} direct_dns_doh=${_direct_doh} bootstrap_dns_server=${LOCAL_DNS}"
					[ "$_sb_direct_mode" = "http3" ] && _args="${_args} direct_dns_http3=1"
					if [ "$SIMPLE_DNS_PASSTHROUGH" != "1" ]; then
						DIRECT_RESOLVE_DNS_PORT=$(get_new_port "$NEXT_DNS_LISTEN_PORT" tcp,udp)
						if [ -n "$DIRECT_RESOLVE_DNS_PORT" ]; then
							_args="${_args} direct_dns_listen_port=${DIRECT_RESOLVE_DNS_PORT}"
							NEXT_DNS_LISTEN_PORT=$(expr $DIRECT_RESOLVE_DNS_PORT + 1)
						fi
					fi
				;;
			esac

			_args="${_args} remote_dns_protocol=${v2ray_dns_mode}"
			case "$v2ray_dns_mode" in
				udp)
					_args="${_args} remote_dns_udp_server=${REMOTE_DNS}"
					resolve_dns_log="Sing-Box DNS(127.0.0.1#${resolve_dns_port}) -> udp://${REMOTE_DNS}"
				;;
				quic)
					_args="${_args} remote_dns_udp_server=${EFFECTIVE_REMOTE_DOT}"
					resolve_dns_log="Sing-Box DNS(127.0.0.1#${resolve_dns_port}) -> quic://${EFFECTIVE_REMOTE_DOT}"
				;;
				tcp)
					_args="${_args} remote_dns_tcp_server=${REMOTE_DNS}"
					resolve_dns_log="Sing-Box DNS(127.0.0.1#${resolve_dns_port}) -> tcp://${REMOTE_DNS}"
				;;
				tls)
					_args="${_args} remote_dns_tcp_server=${EFFECTIVE_REMOTE_DOT}"
					resolve_dns_log="Sing-Box DNS(127.0.0.1#${resolve_dns_port}) -> tls://${EFFECTIVE_REMOTE_DOT}"
				;;
				doh|http3)
					local remote_dns_doh="${EFFECTIVE_REMOTE_DOH}"
					_args="${_args} remote_dns_doh=${remote_dns_doh}"
					resolve_dns_log="Sing-Box DNS(127.0.0.1#${resolve_dns_port}) -> ${remote_dns_doh}"
				;;
			esac
			local remote_fakedns=$(config_n_get @global[0] remote_fakedns 0)
			[ "${remote_fakedns}" = "1" ] && {
				REMOTE_FAKEDNS=1
				_args="${_args} remote_fakedns=1"
				resolve_dns_log="${resolve_dns_log} + FakeDNS"
				USE_FAKEDNS=1
			}
			if [ "$USE_FAKEDNS" = "1" ]; then
				REALIP_DNS_PORT=$(get_new_port "$NEXT_DNS_LISTEN_PORT" tcp,udp)
				if [ -n "$REALIP_DNS_PORT" ]; then
					_args="${_args} realip_dns_listen_port=${REALIP_DNS_PORT}"
					set_cache_var "REALIP_DNS_PORT" "${REALIP_DNS_PORT}"
					NEXT_DNS_LISTEN_PORT=$(expr $REALIP_DNS_PORT + 1)
				fi
			fi
			_args="${_args} remote_rewrite_ttl=$(config_n_get @global[0] remote_rewrite_ttl 30)"
		}
		_args="${_args} use_direct_list=$USE_DIRECT_LIST use_proxy_list=$USE_PROXY_LIST use_block_list=$USE_BLOCK_LIST use_gfw_list=$USE_GFW_LIST chn_list=$CHN_LIST"
		if [ "${SIMPLE_TRAFFIC_TAKEOVER:-$SIMPLE_DNS_PASSTHROUGH}" = "1" ]; then
			[ "$UDP_PROXY_MODE" != "disable" ] && [ "$UDP_REDIR_PORTS" != "disable" ] && [ "$UDP_PROXY_DROP_PORTS" != "disable" ] && {
				_args="${_args} udp_proxy_drop_ports=$UDP_PROXY_DROP_PORTS"
				echolog "  - 简洁分流核心接管：仅屏蔽代理流量 UDP 端口[${UDP_PROXY_DROP_PORTS}]（直连保留 QUIC/HTTP3）"
			}
			GLOBAL_CORE_DROP_PORTS=1
			set_cache_var "GLOBAL_CORE_DROP_PORTS" "1"
		fi
		if [ -z "$(get_cache_var "CLASH_API_PORT")" ]; then
			local _has_capi=$(lua -e "local api = require 'luci.kwall.api'; print(api.singbox_has_clash_api() and '1' or '0')" 2>/dev/null)
			[ "$_has_capi" = "1" ] && ensure_clash_api_credentials >/dev/null
		fi
		if [ "$PROXY_ENGINE" = "tun_hybrid" ] || [ "$PROXY_ENGINE" = "tun_full" ]; then
			if [ -c /dev/net/tun ]; then
				_args="${_args} tun_mode=${PROXY_ENGINE}"
				set_cache_var "ACTIVE_TUN_MODE" "${PROXY_ENGINE}"
				if [ "$PROXY_ENGINE" = "tun_full" ]; then
					echolog "  - 透明代理引擎：已启用 Sing-Box 全量虚拟网卡模式 (kwl-tun: TCP/UDP/ICMP)"
				else
					echolog "  - 透明代理引擎：已启用游戏联机混合模式 (TCP Redirect + kwl-tun: UDP/ICMP)"
				fi
			else
				PROXY_ENGINE="standard"
				echolog "  * 透明代理引擎：未检测到 /dev/net/tun (kmod-tun)，已自动回退至标准 Redirect/TProxy 模式"
			fi
		fi
		run_singbox flag=$_flag node=$NODE redir_port=$REDIR_PORT tcp_proxy_way=$TCP_PROXY_WAY config_file=$config_file log_file=$log_file ${_args} || return 1
	;;
	esac
	if [ -n "${_socks_flag}" ]; then
		local _socks_tproxy=""
		[ "${TCP_PROXY_WAY}" = "tproxy" ] && _socks_tproxy="1"
		run_redir2socks flag=default tcp_tproxy="${_socks_tproxy}" local_port="${REDIR_PORT}" socks_address="${_socks_address}" socks_port="${_socks_port}" socks_username="${_socks_username}" socks_password="${_socks_password}" log_file="${log_file}" || return 1
	fi

	[ "$on_node_socks" = "1" ] && {
		GLOBAL_SOCKS_server="127.0.0.1:$GLOBAL_SOCKS_port"
		set_cache_var "GLOBAL_SOCKS_server" "${GLOBAL_SOCKS_server}"
	}
	[ "$type" != "sing-box" ] && echo "${NODE}" >> $TMP_PATH/direct_node_list
	set_cache_var "ACL_GLOBAL_node" "$NODE"
	return 0
}

start_socks() {
	[ "$SOCKS_ENABLED" = "1" ] && {
		local ids=$(uci show $CONFIG | grep "=socks" | awk -F '.' '{print $2}' | awk -F '=' '{print $1}')
		[ -n "$ids" ] && {
			echolog "分析 Socks 服务的节点配置..."
			for id in $ids; do
				local enabled=$(config_n_get $id enabled 0)
				[ "$enabled" = "0" ] && continue
				local node=$(config_n_get $id node)
				[ -z "$node" ] || [ "$node" = "default" ] && continue
				local bind_local=$(config_n_get $id bind_local 0)
				local bind="0.0.0.0"
				[ "$bind_local" = "1" ] && bind="127.0.0.1"
				local port=$(config_n_get $id port)
				local config_file="${id}.json"
				local log_file="${id}.log"
				local log=$(config_n_get $id log 0)
				[ "$log" = "0" ] && log_file=""
				local http_port=$(config_n_get $id http_port 0)
				$APP_PATH/app.sh run_socks flag=$id node=$node bind=$bind socks_port=$port config_file=$config_file http_port=$http_port log_file=$log_file
				set_cache_var "${id}" "$node"
			done
		}
	}
}

start_default_socks() {
	[ "$SOCKS_ENABLED" = "1" ] || return 0
	local ids=$(uci show $CONFIG | grep "=socks" | awk -F '.' '{print $2}' | awk -F '=' '{print $1}')
	[ -n "$ids" ] || return 0
	for id in $ids; do
		local enabled=$(config_n_get $id enabled 0)
		[ "$enabled" = "0" ] && continue
		local node=$(config_n_get $id node)
		[ "$node" = "default" ] || continue
		local bind_local=$(config_n_get $id bind_local 0)
		local bind="0.0.0.0"
		[ "$bind_local" = "1" ] && bind="127.0.0.1"
		local port=$(config_n_get $id port)
		local config_file="${id}.json"
		local log_file="${id}.log"
		local log=$(config_n_get $id log 0)
		[ "$log" = "0" ] && log_file=""
		local http_port=$(config_n_get $id http_port 0)
		if $APP_PATH/app.sh run_socks flag=$id node=default bind=$bind socks_port=$port config_file=$config_file http_port=$http_port log_file=$log_file; then
			local _target_ref="${NODE:-$(config_n_get @global[0] node)}"
			set_cache_var "${id}" "${_target_ref:-default}"
		fi
	done
}

start_failover() {
	[ "$ENABLED_DEFAULT_ACL" != "1" ] && return
	[ "$(config_n_get @global[0] failover_enable 0)" != "1" ] && return
	[ -z "$NODE" ] || [ "$NODE" = "nil" ] && return
	[ "$(config_get_type "$NODE")" != "nodes" ] && return

	local main_node="" target_mode=""
	local proto=$(config_n_get "$NODE" protocol)
	if [ "$proto" = "_shunt" ]; then
		local def_node=$(config_n_get "$NODE" default_node)
		if [ -z "$def_node" ]; then
			def_node=$(lua -e "local api = require 'luci.kwall.api'; local s = require 'luci.kwall.util_simple_shunt'; print(s.get_effective_default_node(api.uci_get_c('$NODE')) or '')")
		fi
		[ -z "$def_node" ] || [ "${def_node#_}" != "$def_node" ] && return
		[ "$(config_get_type "$def_node")" != "nodes" ] && return
		local def_proto=$(config_n_get "$def_node" protocol)
		[ -n "$def_proto" ] && [ "${def_proto#_}" != "$def_proto" ] && return
		main_node="$def_node"
		target_mode="shunt"
	elif [ -n "$proto" ] && [ "${proto#_}" != "$proto" ]; then
		return
	else
		main_node="$NODE"
		target_mode="global"
	fi

	local fo_strategy=$(config_n_get @global[0] failover_strategy optimal)
	local orig_main_node="$main_node"
	if [ "$fo_strategy" = "optimal" ]; then
		local seed_node=$(lua_api "resolve_smart_seed_node(\"${main_node}\")")
		[ -n "$seed_node" ] && [ "$seed_node" != "nil" ] && main_node="$seed_node"
	fi
	set_cache_var "FAILOVER_MAIN_NODE" "$main_node"
	local b_nodes=$(lua_api "get_socks_backup_nodes(\"socks_failover\")")
	local b_cnt=$(printf "%s\n" "$b_nodes" | wc -w)
	if [ -z "$b_nodes" ] || { [ "$fo_strategy" = "optimal" ] && [ "$b_cnt" -le 1 ] && [ "$b_nodes" = "$orig_main_node" ]; }; then
		del_cache_var "FAILOVER_MAIN_NODE"
		echolog "智能优选：候选节点池无可切换节点，跳过智能优选守护。"
		return
	fi

	local fo_port=$(get_new_port 2078 tcp,udp)
	[ -n "$fo_port" ] && set_cache_var "reserved_socks_port_${fo_port}" "1"

	local use_clash_api=0
	if [ -n "$SINGBOX_BIN" ] && [ "$SINGBOX_VER_OK" = "1" ]; then
		local g_type=$(echo $(config_n_get "$NODE" type) | tr 'A-Z' 'a-z')
		local can_sb_global=0
		if [ "$proto" = "_shunt" ] && [ "$g_type" = "sing-box" ]; then
			can_sb_global=1
		elif [ "$target_mode" = "global" ] && { [ "$g_type" = "sing-box" ] || { [ "$g_type" = "socks" ] && [ "$DNS_MODE" = "sing-box" ]; }; }; then
			can_sb_global=1
		fi
		if [ "$can_sb_global" = "1" ] && $SINGBOX_BIN version 2>/dev/null | grep -q "with_clash_api"; then
			use_clash_api=1
			set_cache_var "SINGBOX_CLASH_API" "1"
		fi
	fi

	set_cache_var "FAILOVER_ACTIVE" "1"
	set_cache_var "FAILOVER_PORT" "$fo_port"
	set_cache_var "FAILOVER_TARGET" "$target_mode"
	if [ "$target_mode" = "shunt" ]; then
		set_cache_var "FAILOVER_SHUNT_NODE" "$NODE"
	fi

	local log_file="socks_failover.log"
	[ "$(config_n_get @global[0] log_node 1)" = "0" ] && log_file=""
	local strat_txt="主备容灾"
	[ "$fo_strategy" = "optimal" ] && strat_txt="延迟优选 + 故障自愈"

	if [ "$use_clash_api" = "1" ]; then
		local api_port="$(ensure_clash_api_credentials)"
		if [ -n "$api_port" ]; then
			set_cache_var "FAILOVER_BACKEND" "clash_api"
			set_cache_var "socks_failover" "$main_node"
			if [ "$target_mode" = "global" ]; then
				NODE="$main_node"
			fi
			local init_native=$(lua -e "local api = require 'luci.kwall.api'; print(api.is_singbox_native_node(api.uci_get_c('$main_node')) and '1' or '0')" 2>/dev/null)
			if [ "$init_native" != "1" ]; then
				if ! NO_REC_PROCESS=1 $APP_PATH/app.sh run_socks flag=socks_failover node=$main_node bind=127.0.0.1 socks_port=$fo_port config_file=socks_failover.json log_file=$log_file; then
					local _fo_cand
					for _fo_cand in $b_nodes; do
						[ "$_fo_cand" = "$main_node" ] && continue
						local _cand_nat=$(lua -e "local api = require 'luci.kwall.api'; print(api.is_singbox_native_node(api.uci_get_c('$_fo_cand')) and '1' or '0')" 2>/dev/null)
						if [ "$_cand_nat" = "1" ] || NO_REC_PROCESS=1 $APP_PATH/app.sh run_socks flag=socks_failover node=$_fo_cand bind=127.0.0.1 socks_port=$fo_port config_file=socks_failover.json log_file=$log_file; then
							main_node="$_fo_cand"
							set_cache_var "FAILOVER_MAIN_NODE" "$main_node"
							set_cache_var "socks_failover" "$main_node"
							[ "$target_mode" = "global" ] && NODE="$main_node"
							echolog "  * 智能优选初始外置节点启动失败，已自动容灾切换至候选节点 [$(config_n_get "$main_node" remarks)]"
							break
						fi
					done
				fi
			fi
			echolog "启动智能优选守护（${strat_txt} · 单核零断流热切）：初始节点 [$(config_n_get "$main_node" remarks)]"
			if [ "${KWALL_PROCD_STAGE:-0}" = "1" ]; then register_procd_cmd "socks_failover" "socks_auto_switch" "/dev/null" "" "/bin/sh" "$APP_PATH/socks_auto_switch.sh" "socks_failover"; else $APP_PATH/socks_auto_switch.sh socks_failover </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&- 9>&- & fi
			return
		fi
	fi

	set_cache_var "FAILOVER_BACKEND" "socks"
	if [ "$target_mode" != "shunt" ]; then
		NODE="socks_failover"
	fi
	echolog "启动智能优选守护（${strat_txt}）：初始节点 [$(config_n_get "$main_node" remarks)]，本地托管端口：$fo_port"
	if ! NO_REC_PROCESS=1 $APP_PATH/app.sh run_socks flag=socks_failover node=$main_node bind=127.0.0.1 socks_port=$fo_port config_file=socks_failover.json log_file=$log_file; then
		local _fo_cand
		for _fo_cand in $b_nodes; do
			[ "$_fo_cand" = "$main_node" ] && continue
			if NO_REC_PROCESS=1 $APP_PATH/app.sh run_socks flag=socks_failover node=$_fo_cand bind=127.0.0.1 socks_port=$fo_port config_file=socks_failover.json log_file=$log_file; then
				main_node="$_fo_cand"
				set_cache_var "FAILOVER_MAIN_NODE" "$main_node"
				echolog "  * 智能优选初始节点校验失败，已自动容灾切换至候选节点 [$(config_n_get "$main_node" remarks)]"
				break
			fi
		done
	fi
	set_cache_var "socks_failover" "$main_node"
	if [ "${KWALL_PROCD_STAGE:-0}" = "1" ]; then register_procd_cmd "socks_failover" "socks_auto_switch" "/dev/null" "" "/bin/sh" "$APP_PATH/socks_auto_switch.sh" "socks_failover"; else $APP_PATH/socks_auto_switch.sh socks_failover </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&- 9>&- & fi
}

socks_node_switch() {
	local flag new_node manual outage prev_node
	eval_set_val "$@"
	[ -n "$flag" ] && [ -n "$new_node" ] && {
		if [ "$new_node" != "default" ] && [ "$(config_get_type "$new_node")" != "nodes" ] && [ "$(config_get_type "$new_node")" != "socks" ]; then
			return 1
		fi
		(
			exec 7>"${LOCK_PATH}/${CONFIG}_socks_switch_${flag}.lock"
			kwl_flock_wait 7 20 || {
				echolog "节点切换获取互斥锁超时 (${LOCK_PATH}/${CONFIG}_socks_switch_${flag}.lock)，跳过本次切换。"
				exit 1
			}

			if [ "$flag" = "socks_failover" ] && [ "$(get_cache_var "FAILOVER_BACKEND")" = "clash_api" ]; then
				local api_port=$(get_cache_var "CLASH_API_PORT")
				local api_secret=""
				[ -r "${TMP_PATH}/clash_api.secret" ] && api_secret=$(cat "${TMP_PATH}/clash_api.secret" 2>/dev/null)
				[ -z "$prev_node" ] && prev_node=$(get_cache_var "socks_failover")
				if [ -n "$api_port" ] && [ "$(check_port_exists "$api_port" tcp)" != "0" ]; then
					if [ "$(get_cache_var "NFT_READY")" = "1" ]; then
						local _nhost=$(config_n_get "$new_node" address)
						local _ndhost=$(config_n_get "$new_node" download_address)
						[ -n "$_nhost$_ndhost" ] && "$APP_PATH/nftables.sh" filter_vps_addr $_nhost $_ndhost </dev/null >/dev/null 2>&1 7>&- &
					fi
					local is_in_api=0
					[ -f "${TMP_PATH}/clash_api_nodes.list" ] && grep -Fxq "$new_node" "${TMP_PATH}/clash_api_nodes.list" 2>/dev/null && is_in_api=1

					local target_sel_tag="kwl-smart-ext"
					if [ "$is_in_api" = "1" ]; then
						target_sel_tag="kwl-fo-${new_node}"
						busybox pgrep -af "$TMP_BIN_PATH" | awk -v P1="socks_failover" 'BEGIN{IGNORECASE=1}$0~P1 && !/acl\/|acl_/{print $1}' | xargs -r kill -9 >/dev/null 2>&1
						rm -rf "$TMP_PATH/socks_failover"*.json "$TMP_PATH/socks_failover"*.log 2>/dev/null
					else
						local fo_port=$(get_cache_var "FAILOVER_PORT")
						busybox pgrep -af "$TMP_BIN_PATH" | awk -v P1="socks_failover" 'BEGIN{IGNORECASE=1}$0~P1 && !/acl\/|acl_/{print $1}' | xargs -r kill -9 >/dev/null 2>&1
						rm -rf "$TMP_PATH/socks_failover"*.json "$TMP_PATH/socks_failover"*.log 2>/dev/null
						local fo_log="socks_failover.log"
						[ "$(config_n_get @global[0] log_node 1)" = "0" ] && fo_log=""
						( LOG_FILE="/dev/null"; NO_REC_PROCESS=1 run_socks flag=socks_failover node=$new_node bind=127.0.0.1 socks_port=$fo_port config_file=socks_failover.json log_file=$fo_log ) 7>&-
						local w_ext=0
						while [ "$w_ext" -lt 10 ]; do
							[ "$(check_port_exists "$fo_port" tcp)" != "0" ] && break
							sleep 0.25 2>/dev/null || sleep 1
							w_ext=$((w_ext + 1))
						done
						[ "$(check_port_exists "$fo_port" tcp)" = "0" ] && exit 1
					fi

					local put_code
					if [ -n "$api_secret" ]; then
						put_code=$(/usr/bin/curl -s -o /dev/null -w "%{http_code}" --connect-timeout 2 --max-time 4 -X PUT \
							-H "Authorization: Bearer ${api_secret}" -H "Content-Type: application/json" \
							-d "{\"name\":\"${target_sel_tag}\"}" "http://127.0.0.1:${api_port}/proxies/kwl-smart" 2>/dev/null 7>&-)
					else
						put_code=$(/usr/bin/curl -s -o /dev/null -w "%{http_code}" --connect-timeout 2 --max-time 4 -X PUT \
							-H "Content-Type: application/json" \
							-d "{\"name\":\"${target_sel_tag}\"}" "http://127.0.0.1:${api_port}/proxies/kwl-smart" 2>/dev/null 7>&-)
					fi

					if [ "$put_code" = "204" ] || [ "$put_code" = "200" ]; then
						if { [ "$outage" = "1" ] || [ "$manual" = "1" ]; } && [ -n "$prev_node" ] && [ "$prev_node" != "$new_node" ]; then
							KWL_API_PORT="$api_port" KWL_API_SEC="$api_secret" KWL_PREV_NODE="kwl-fo-$prev_node" lua -e '
								local jsonc = require "luci.jsonc"
								local util = require "luci.util"
								local port = tostring(os.getenv("KWL_API_PORT") or ""):match("^%d+$")
								if not port then os.exit(0) end
								local sec = os.getenv("KWL_API_SEC") or ""
								local pnode = os.getenv("KWL_PREV_NODE") or ""
								local hdr = (sec ~= "") and ("-H " .. util.shellquote("Authorization: Bearer " .. sec) .. " ") or ""
								local h = io.popen("/usr/bin/curl -fsS --max-time 2 " .. hdr .. "http://127.0.0.1:" .. port .. "/connections 2>/dev/null")
								local raw = h and h:read("*a") or ""
								if h then h:close() end
								local data = (raw ~= "") and jsonc.parse(raw) or nil
								if data and type(data.connections) == "table" then
									for _, c in ipairs(data.connections) do
										local cid = tostring(c.id or "")
										if cid:match("^[%w%-_%.]+$") and type(c.chains) == "table" then
											for _, ch in ipairs(c.chains) do
												if ch == pnode or ch == "kwl-smart-ext" then
													os.execute("/usr/bin/curl -fsS --max-time 1 -X DELETE " .. hdr .. "http://127.0.0.1:" .. port .. "/connections/" .. cid .. " >/dev/null 2>&1")
													break
												end
											end
										end
									end
								end
							' </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&- 9>&- &
						fi
						set_cache_var "socks_failover" "$new_node"
						[ "$manual" = "1" ] && date +%s > "${TMP_PATH}/socks_auto_switch_${flag}.manual_ts" 2>/dev/null
						exit 0
					fi
				fi
			fi
			local suffix waited=0 _is_procd_socks=0
			if [ "$flag" != "socks_failover" ] && { [ -f "${PROCD_STAGE_DIR}/sing-box_${flag}.cmd" ] || [ -f "${PROCD_STAGE_DIR}/sing-box_${flag}_http.cmd" ]; } && command -v ubus >/dev/null 2>&1 && ubus list service >/dev/null 2>&1; then
				_is_procd_socks=1
			else
				busybox pgrep -af "$TMP_BIN_PATH" | awk -v P1="/${flag}(\.json|\+http\.json|_http\.json)" 'BEGIN{IGNORECASE=1}$0~P1 && !/acl\/|acl_/{print $1}' | xargs -r kill -9 >/dev/null 2>&1
				for suffix in "" "+http" "_http"; do
					rm -f "$TMP_PATH/${flag}${suffix}.json" "$TMP_PATH/${flag}${suffix}.log" "$TMP_PATH/${flag}${suffix}_test.log"
				done
			fi

			local bind_local=$(config_n_get $flag bind_local 0)
			local bind="0.0.0.0"
			[ "$bind_local" = "1" ] && bind="127.0.0.1"
			local port=$(config_n_get $flag port)
			local config_file="${flag}.json"
			local log_file="${flag}.log"
			local log=$(config_n_get $flag log 1)
			[ "$log" = "0" ] && log_file=""
			local http_port=$(config_n_get $flag http_port 0)
			LOG_FILE="/dev/null"
			if [ "$_is_procd_socks" = "1" ]; then
				rm -f "${PROCD_STAGE_DIR}/sing-box_${flag}.cmd" "${PROCD_STAGE_DIR}/sing-box_${flag}_http.cmd" 2>/dev/null
				KWALL_PROCD_STAGE=1 run_socks flag=$flag node=$new_node bind=$bind socks_port=$port config_file=$config_file http_port=$http_port log_file=$log_file 7>&-
				/etc/init.d/${CONFIG} procd_hot_sync 7>&- >/dev/null 2>&1 || true
			else
				NO_REC_PROCESS=1 run_socks flag=$flag node=$new_node bind=$bind socks_port=$port config_file=$config_file http_port=$http_port log_file=$log_file 7>&-
			fi
			if [ -s "$TMP_PATH/direct_node_list" ]; then
				awk '!seen[$0]++' "$TMP_PATH/direct_node_list" > "$TMP_PATH/direct_node_list.tmp.$$" 2>/dev/null && mv -f "$TMP_PATH/direct_node_list.tmp.$$" "$TMP_PATH/direct_node_list" || rm -f "$TMP_PATH/direct_node_list.tmp.$$"
				[ "$(get_cache_var "NFT_READY")" = "1" ] && "$APP_PATH/nftables.sh" filter_direct_node_list </dev/null >/dev/null 2>&1 7>&- &
			fi
			while [ "$waited" -lt 10 ]; do
				[ "$(check_port_exists "$port" tcp)" != "0" ] && break
				sleep 0.25 2>/dev/null || sleep 1
				waited=$((waited + 1))
			done
			[ "$(check_port_exists "$port" tcp)" = "0" ] && exit 1
			set_cache_var "${flag}" "$new_node"
			[ "$manual" = "1" ] && date +%s > "${TMP_PATH}/socks_auto_switch_${flag}.manual_ts" 2>/dev/null
			exit 0
		)
		return $?
	}
	return 1
}

stage_clean_crontab() {
	local _stage_out="$1"
	local _src_cron="${KWALL_CRONTAB_FILE:-/etc/crontabs/root}"
	if [ -f "$_src_cron" ]; then
		sed -E \
			-e "/\/etc\/init\.d\/${CONFIG}([[:space:]]|$)/d" \
			-e "/\/usr\/share\/${CONFIG}\/app\.sh([[:space:]]|$)/d" \
			-e "/$(echo "lua ${APP_PATH}/rule_update.lua log" | sed 's#\/#\\\/#g')/d" \
			-e "/$(echo "lua ${APP_PATH}/subscribe.lua start" | sed 's#\/#\\\/#g')/d" \
			"$_src_cron" > "$_stage_out" 2>/dev/null || : > "$_stage_out"
	else
		: > "$_stage_out"
	fi
}

commit_staged_crontab() {
	local _stage_in="$1"
	local _dst_cron="${KWALL_CRONTAB_FILE:-/etc/crontabs/root}"
	if [ ! -f "$_dst_cron" ] && [ ! -s "$_stage_in" ]; then
		rm -f "$_stage_in"
		return 1
	fi
	if [ -f "$_dst_cron" ] && cmp -s "$_stage_in" "$_dst_cron" 2>/dev/null; then
		rm -f "$_stage_in"
		return 1
	fi
	mkdir -p "${_dst_cron%/*}" 2>/dev/null
	cat "$_stage_in" > "$_dst_cron" 2>/dev/null
	rm -f "$_stage_in"
	return 0
}

collect_overdue_boot_subscriptions() {
	local now="$1"
	[ -z "$now" ] && now=$(date +%s 2>/dev/null || echo 0)
	[ "$now" -lt 1700000000 ] 2>/dev/null && return 1
	local cfgids="" item wm iv max_age last_up last_st
	for item in $( { uci -q -N show "${CONFIG}" 2>/dev/null || uci -q show "${CONFIG}"; } | sed -n 's/^'"${CONFIG}"'\.\([^.=]*\)=subscribe_list$/\1/p'); do
		wm=$(config_n_get "$item" update_week_mode "")
		[ -z "$wm" ] || [ "$wm" = "0" ] || [ "$wm" = "stop" ] && continue
		case "$wm" in
			1|2|3|4|5|6) max_age=604800 ;;
			7) max_age=86400 ;;
			8)
				iv=$(config_n_get "$item" update_interval_mode 12)
				case "$iv" in
					3|6|12) ;;
					*) iv=12 ;;
				esac
				max_age=$((iv * 3600))
			;;
			*) continue ;;
		esac
		last_up=$(config_n_get "$item" last_update 0)
		case "$last_up" in
			''|*[!0-9]*) last_up=0 ;;
		esac
		last_st=$(config_n_get "$item" last_status "")
		if [ "$last_up" -le 0 ] || [ "$last_st" = "fail" ] || [ $((now - last_up)) -ge "$max_age" ]; then
			cfgids="${cfgids:+$cfgids,}$item"
		fi
	done
	[ -n "$cfgids" ] || return 1
	printf '%s' "$cfgids"
	return 0
}

boot_catchup_subscriptions() {
	sleep "${PW_BOOT_CATCHUP_DELAY:-60}"
	[ "$(config_n_get @global[0] enabled 0)" = "1" ] || [ "$(config_n_get @global[0] socks_enabled 0)" = "1" ] || return 0
	local now=$(date +%s 2>/dev/null || echo 0)
	if [ "$now" -lt 1700000000 ] 2>/dev/null; then
		sleep "${PW_BOOT_NTP_RETRY_DELAY:-30}"
		now=$(date +%s 2>/dev/null || echo 0)
	fi
	local cfgids
	cfgids=$(collect_overdue_boot_subscriptions "$now") || return 0
	echolog "开机漏更检测：发现定时订阅已逾更新周期，启动后台静默补更..."
	lua $APP_PATH/subscribe.lua start "$cfgids" cron >/dev/null 2>&1
}

detect_boot_catchup_rules() {
	local now="$1"
	[ -z "$now" ] && now=$(date +%s 2>/dev/null || echo 0)
	local wm=$(config_n_get @global_rules[0] update_week_mode "")
	[ -z "$wm" ] || [ "$wm" = "0" ] || [ "$wm" = "stop" ] && return 1
	local max_age iv
	case "$wm" in
		1|2|3|4|5|6) max_age=604800 ;;
		7) max_age=86400 ;;
		8)
			iv=$(config_n_get @global_rules[0] update_interval_mode 12)
			case "$iv" in
				6|12) ;;
				*) iv=12 ;;
			esac
			max_age=$((iv * 3600))
		;;
		*) return 1 ;;
	esac
	local gfw_u=$(config_n_get @global_rules[0] gfwlist_update 1)
	local chn_u=$(config_n_get @global_rules[0] chnroute_update 1)
	local chn6_u=$(config_n_get @global_rules[0] chnroute6_update 1)
	local chnl_u=$(config_n_get @global_rules[0] chnlist_update 1)
	local geo_u=$(config_n_get @global_rules[0] geosite_update 0)
	if [ "$gfw_u" = "0" ] && [ "$chn_u" = "0" ] && [ "$chn6_u" = "0" ] && [ "$chnl_u" = "0" ] && [ "$geo_u" = "0" ]; then
		return 1
	fi
	local state_file="${PW_RULE_SYNC_STATE_FILE:-${APP_PATH}/rules/.last_update}"
	if [ ! -s "$state_file" ]; then
		printf '%s' "never"
		return 0
	fi
	local raw_state="" last_up=0 last_st=""
	IFS= read -r raw_state < "$state_file" 2>/dev/null || raw_state=""
	last_up="${raw_state%%|*}"
	last_st="${raw_state#*|}"
	[ "$last_st" = "$raw_state" ] && last_st=""
	case "$last_up" in
		''|*[!0-9]*) last_up=0 ;;
	esac
	if [ "$last_up" -le 0 ]; then
		printf '%s' "never"
		return 0
	fi
	if [ "$last_st" = "fail" ]; then
		printf '%s' "retry"
		return 0
	fi
	[ "$now" -lt 1700000000 ] 2>/dev/null && return 1
	if [ $((now - last_up)) -ge "$max_age" ]; then
		printf '%s' "overdue"
		return 0
	fi
	return 1
}

boot_catchup_rules() {
	sleep "${PW_BOOT_RULE_CATCHUP_DELAY:-30}"
	[ "$(config_n_get @global[0] enabled 0)" = "1" ] || [ "$(config_n_get @global[0] socks_enabled 0)" = "1" ] || return 0
	local now=$(date +%s 2>/dev/null || echo 0)
	if [ "$now" -lt 1700000000 ] 2>/dev/null; then
		sleep "${PW_BOOT_NTP_RETRY_DELAY:-30}"
		now=$(date +%s 2>/dev/null || echo 0)
	fi
	local reason
	reason=$(detect_boot_catchup_rules "$now") || return 0
	case "$reason" in
		never)
			echolog "开机规则检测：当前规则库尚未执行过在线同步，启动后台静默更新..."
		;;
		retry)
			echolog "开机规则检测：上次规则更新未成功，启动后台静默重试..."
		;;
		*)
			echolog "开机漏更检测：发现分流规则已逾更新周期，启动后台静默补更..."
		;;
	esac
	lua $APP_PATH/rule_update.lua log all cron >/dev/null 2>&1
}

boot_catchup_all() {
	if [ "${PW_SKIP_BOOT_ONCE:-0}" != "1" ]; then
		local once_dir="${PW_BOOT_ONCE_DIR:-/var/run}"
		local once_file="${once_dir}/${CONFIG}_boot_catchup.once"
		[ -f "$once_file" ] && return 0
		mkdir -p "$once_dir" 2>/dev/null
		echo "$$" > "$once_file" 2>/dev/null
	fi
	boot_catchup_subscriptions
	boot_catchup_rules
}

calc_cron_jitter() {
	local offset="${1:-0}"
	local hex=$(cat /etc/machine-id /proc/sys/kernel/hostname /sys/class/net/br-lan/address 2>/dev/null | md5sum 2>/dev/null | cut -c1-6)
	case "$hex" in
		[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F])
			echo $(( ((0x$hex + offset) % 50) + 5 ))
			;;
		*)
			[ "$offset" = "0" ] && echo 25 || echo 42
			;;
	esac
}

housekeep_ram_logs() {
	local _max_b=$((1024 * 1024))
	local _keep_l=600
	if [ -r /proc/meminfo ]; then
		local _mkb=$(awk '/^MemTotal:/ {print $2; exit}' /proc/meminfo 2>/dev/null)
		if [ -n "$_mkb" ] && [ "$_mkb" -gt 0 ] && [ "$_mkb" -lt 262144 ] 2>/dev/null; then
			_max_b=$((512 * 1024))
			_keep_l=400
		fi
	fi
	local _lf _sz _tmp
	for _lf in "/tmp/log/${CONFIG}.log" "${TMP_PATH}/acl/default/global.log" "${TMP_PATH}/acl/default/chinadns_ng.log" "${TMP_PATH}/socks_failover.log"; do
		[ -f "$_lf" ] || continue
		_sz=$(wc -c < "$_lf" 2>/dev/null | tr -d ' ')
		case "$_sz" in ''|*[!0-9]*) _sz=0 ;; esac
		if [ "$_sz" -gt "$_max_b" ]; then
			_tmp="${_lf}.trim.$$"
			if tail -n "$_keep_l" "$_lf" > "$_tmp" 2>/dev/null; then
				cat "$_tmp" > "$_lf" 2>/dev/null || true
				[ "$_lf" = "/tmp/log/${CONFIG}.log" ] && rm -f "${TMP_PATH}/.echolog_last" 2>/dev/null || true
			fi
			rm -f "$_tmp" 2>/dev/null || true
		fi
	done
	local _pcap_f="${TMP_PATH}/kwall_diag_capture.pcap"
	if [ -f "$_pcap_f" ]; then
		local _now_s=$(date +%s 2>/dev/null || echo 0)
		local _mt_s=$(date -r "$_pcap_f" +%s 2>/dev/null || echo 0)
		if [ "${_now_s:-0}" -gt 0 ] && [ "${_mt_s:-0}" -gt 0 ] && [ $((_now_s - _mt_s)) -gt 300 ] 2>/dev/null; then
			rm -f "$_pcap_f" "${TMP_PATH}/pcap_capture.json" 2>/dev/null || true
		fi
	fi
	local _tf="${TMP_PATH2}/trace_session.json"
	[ -f "$_tf" ] || _tf="${TMP_PATH}/trace_session.json"
	if [ -f "$_tf" ]; then
		local _until=$(sed -n 's/.*"until_ts"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$_tf" 2>/dev/null | head -n 1)
		local _now=$(date +%s 2>/dev/null)
		case "$_until:$_now" in
			[0-9]*:[0-9]*)
				if [ "$_now" -ge "$_until" ] 2>/dev/null; then
					local _prev_lv=$(sed -n 's/.*"prev_level"[[:space:]]*:[[:space:]]*"\([a-zA-Z]*\)".*/\1/p' "$_tf" 2>/dev/null | head -n 1)
					case "$_prev_lv" in trace|debug|info|warn|warning|error|fatal|panic) ;; *) _prev_lv="warn" ;; esac
					[ "$_prev_lv" = "warn" ] && _prev_lv="warning"
					rm -f "${TMP_PATH2}/trace_session.json" "${TMP_PATH}/trace_session.json" 2>/dev/null || true
					local _gjson="${TMP_PATH}/acl/default/global.json"
					if [ -r "$_gjson" ] && command -v curl >/dev/null 2>&1; then
						local _ec_addr=$(sed -n 's/.*"external_controller"[[:space:]]*:[[:space:]]*"\(127\.0\.0\.1:[0-9][0-9]*\)".*/\1/p' "$_gjson" 2>/dev/null | head -n 1)
						local _ec_sec=$(sed -n 's/.*"secret"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$_gjson" 2>/dev/null | head -n 1)
						if [ -n "$_ec_addr" ]; then
							if [ -n "$_ec_sec" ]; then
								curl -s -m 1 -X PATCH -H "Authorization: Bearer ${_ec_sec}" -H "Content-Type: application/json" -d "{\"log-level\":\"${_prev_lv}\"}" "http://${_ec_addr}/configs" >/dev/null 2>&1 || true
							else
								curl -s -m 1 -X PATCH -H "Content-Type: application/json" -d "{\"log-level\":\"${_prev_lv}\"}" "http://${_ec_addr}/configs" >/dev/null 2>&1 || true
							fi
						fi
					fi
					echolog "排障录制会话：10 分钟限时 Debug 录制已到期，已通过 Clash API 免重启恢复默认日志级别。"
				fi
				;;
		esac
	fi
	if [ -f "${TMP_PATH}/procd_sb_respawn.state" ] && is_global_core_alive; then
		local _rs_ts=0 _rs_cnt=0 _rs_win=0 _rs_now=$(date +%s 2>/dev/null || echo 0)
		read -r _rs_ts _rs_cnt _rs_win < "${TMP_PATH}/procd_sb_respawn.state" 2>/dev/null || true
		case "$_rs_ts:$_rs_now" in
			[0-9]*:[0-9]*)
				if [ "$_rs_now" -gt 0 ] && [ "$_rs_ts" -gt 0 ] && [ $((_rs_now - _rs_ts)) -gt 120 ] 2>/dev/null; then
					rm -f "${TMP_PATH}/procd_sb_respawn.state" 2>/dev/null || true
				fi
				;;
		esac
	fi
}

is_global_core_alive() {
	local _gcfg="${TMP_PATH}/acl/default/global.json"
	if command -v busybox >/dev/null 2>&1; then
		busybox pgrep -f "$_gcfg" >/dev/null 2>&1 && return 0
	fi
	pgrep -f "$_gcfg" >/dev/null 2>&1 && return 0
	return 1
}

has_procd_respawn_exhausted() {
	local _rs_f="${TMP_PATH}/procd_sb_respawn.state"
	[ -r "$_rs_f" ] || return 1
	local _rs_ts=0 _rs_cnt=0 _rs_win=0 _now_s=$(date +%s 2>/dev/null || echo 0)
	read -r _rs_ts _rs_cnt _rs_win < "$_rs_f" 2>/dev/null || return 1
	case "$_rs_ts:$_rs_cnt:$_now_s" in
		[0-9]*:[0-9]*:[0-9]*) ;;
		*) return 1 ;;
	esac
	[ "$_rs_cnt" -ge 4 ] 2>/dev/null || return 1
	[ "$_now_s" -gt 0 ] && [ "$_rs_ts" -gt 0 ] && [ $((_now_s - _rs_ts)) -gt 180 ] 2>/dev/null && return 1
	return 0
}

check_emergency_fallback() {
	[ -d "$TMP_PATH" ] || return 0
	[ -f "${TMP_PATH}/core_emergency_fallback" ] && return 0
	has_procd_respawn_exhausted || return 0
	[ "$(get_cache_var "ENABLED_DEFAULT_ACL")" = "1" ] || return 0
	[ "$(get_cache_var "NFT_READY")" = "1" ] || return 0
	is_global_core_alive && return 0

	mkdir -p "$LOCK_PATH" 2>/dev/null || return 0
	(
		command exec 9>"${LOCK_PATH}/${CONFIG}.lock" || exit 0
		flock -xn 9 || exit 0

		[ -f "${TMP_PATH}/core_emergency_fallback" ] && exit 0
		has_procd_respawn_exhausted || exit 0
		[ "$(get_cache_var "ENABLED_DEFAULT_ACL")" = "1" ] || exit 0
		[ "$(get_cache_var "NFT_READY")" = "1" ] || exit 0
		is_global_core_alive && exit 0

		local _re_wait="${KWALL_EMERGENCY_RECHECK_WAIT:-3}"
		if [ "${_re_wait:-0}" -gt 0 ] 2>/dev/null; then
			sleep "$_re_wait"
		fi

		[ -f "${TMP_PATH}/core_emergency_fallback" ] && exit 0
		has_procd_respawn_exhausted || exit 0
		[ "$(get_cache_var "ENABLED_DEFAULT_ACL")" = "1" ] || exit 0
		[ "$(get_cache_var "NFT_READY")" = "1" ] || exit 0
		is_global_core_alive && exit 0

		eval_cache_var
		rm -f "${PROCD_STAGE_DIR}/sing-box_global.cmd" "${PROCD_STAGE_DIR}/chinadns_ng_global.cmd" \
			"${PROCD_STAGE_DIR}/dnsmasq_default.cmd" "${PROCD_STAGE_DIR}/lease2hosts.cmd" 2>/dev/null
		[ -x "/etc/init.d/${CONFIG}" ] && "/etc/init.d/${CONFIG}" procd_hot_sync 9>&- >/dev/null 2>&1 || true

		[ -f "$APP_PATH/nftables.sh" ] && ( . "$APP_PATH/nftables.sh"; nft_stop )
		delete_ip2route

		local _hp
		for _hp in $(busybox pgrep -f "${TMP_PATH}/acl/default/(chinadns_ng|dnsmasq)\.conf" 2>/dev/null || pgrep -f "${TMP_PATH}/acl/default/(chinadns_ng|dnsmasq)\.conf" 2>/dev/null); do
			kill -9 "$_hp" >/dev/null 2>&1 || true
		done
		for _hp in $(busybox pgrep -f "${CONFIG}/lease2hosts\.sh" 2>/dev/null || pgrep -f "${CONFIG}/lease2hosts\.sh" 2>/dev/null); do
			kill -9 "$_hp" >/dev/null 2>&1 || true
		done

		local _dconf
		for _dconf in $GLOBAL_DNSMASQ_CONF /tmp/dnsmasq.d/dnsmasq-${CONFIG}.conf /tmp/dnsmasq.*.d/dnsmasq-${CONFIG}.conf "${GLOBAL_ACL_PATH}/dnsmasq.conf"; do
			[ -n "$_dconf" ] && [ -e "$_dconf" ] && rm -rf "$_dconf" 2>/dev/null
		done
		[ -n "$GLOBAL_DNSMASQ_CONF_PATH" ] && rm -rf "$GLOBAL_DNSMASQ_CONF_PATH" 2>/dev/null
		rm -rf "${GLOBAL_ACL_PATH}/dnsmasq.d" 2>/dev/null

		local bak_dnsmasq_dns_redirect="$(config_n_get @global[0] dnsmasq_dns_redirect)"
		if [ -n "$bak_dnsmasq_dns_redirect" ]; then
			uci -q set dhcp.@dnsmasq[0].dns_redirect="$bak_dnsmasq_dns_redirect"
			uci -q commit dhcp
			uci -q delete ${CONFIG}.@global[0].dnsmasq_dns_redirect
			uci -q commit ${CONFIG}
		fi
		local _clean_dpath="${GLOBAL_DNSMASQ_CONF_PATH:-${GLOBAL_ACL_PATH}/dnsmasq.d}"
		if [ -n "$_clean_dpath" ] && uci -q get dhcp.@dnsmasq[0].addnmount 2>/dev/null | grep -qF "$_clean_dpath"; then
			uci -q del_list dhcp.@dnsmasq[0].addnmount="$_clean_dpath"
			uci -q commit dhcp
		fi
		[ -f "$APP_PATH/helper_dnsmasq.lua" ] && lua "$APP_PATH/helper_dnsmasq.lua" restart -LOG 0 >/dev/null 2>&1 || true

		local _br_bak_file="/var/run/${CONFIG}_bridge_nf.bak"
		if [ -f "$_br_bak_file" ]; then
			local _b_ipt="" _b_ip6t=""
			_b_ipt=$(sed -n 's/^bak_bridge_nf_ipt=//p' "$_br_bak_file" | head -n 1)
			_b_ip6t=$(sed -n 's/^bak_bridge_nf_ip6t=//p' "$_br_bak_file" | head -n 1)
			[ -n "$_b_ipt" ] && sysctl -w net.bridge.bridge-nf-call-iptables="${_b_ipt}" >/dev/null 2>&1
			[ -n "$_b_ip6t" ] && sysctl -w net.bridge.bridge-nf-call-ip6tables="${_b_ip6t}" >/dev/null 2>&1
			rm -f "$_br_bak_file"
		fi

		set_cache_var "NFT_READY" "0"
		date '+%Y-%m-%d %H:%M:%S' > "${TMP_PATH}/core_emergency_fallback" 2>/dev/null || : > "${TMP_PATH}/core_emergency_fallback"
		echolog "⚠ [KW-SAFE-001] 检测到 Sing-Box 核心连续崩溃达 procd 重拉上限并已停摆，已自动卸载 nftables 透明劫持与代理 DNS 转发，恢复全屋基础直连网络！"
		lua -e "local api = require 'luci.kwall.api'; pcall(api.record_logbook_event, 'engine.emergency_fallback', 'error', 'sing-box', '核心连续异常崩溃达 procd 守护重拉上限，已自动卸载 nftables 透明劫持并恢复系统直连 DNS（KW-SAFE-001），保障局域网基础联网不中断。')" >/dev/null 2>&1 || true
	)
	return 0
}

start_crontab() {
	local setsid_cmd=""
	command -v setsid >/dev/null 2>&1 && setsid_cmd="setsid "

	housekeep_ram_logs

	if [ "$1" = "cron" ]; then
		echolog "当前为计划任务自动运行，不重新配置定时任务。"
		return
	fi

	mkdir -p "$LOCK_PATH" 2>/dev/null
	(
		if command exec 6>"${LOCK_PATH}/${CONFIG}_cron.lock" 2>/dev/null; then
			kwl_flock_wait 6 10 || exit 1
		fi

		local _cron_stage="/tmp/.kwl_cron_stage.$$"
		stage_clean_crontab "$_cron_stage"

		if [ "$ENABLED" != "1" ] && [ "$SOCKS_ENABLED" != "1" ]; then
			if commit_staged_crontab "$_cron_stage"; then
				[ -x /etc/init.d/cron ] && /etc/init.d/cron restart 6>&- >/dev/null 2>&1
			fi
			exit 0
		fi

		build_time() {
			local w="$1"
			local t="$2"
			local h m
			if echo "$t" | grep -q ':'; then
				h="${t%%:*}"
				m="${t##*:}"
			else
				h="$t"
				m=0
			fi
			h=$(printf '%s' "$h" | sed 's/^0*//')
			m=$(printf '%s' "$m" | sed 's/^0*//')
			h=$(printf '%d' "${h:-0}")
			m=$(printf '%d' "${m:-0}")
			local expr="$m $h * * $w"
			[ "$w" = "7" ] && expr="$m $h * * *"
			echo "$expr"
		}

		echo "*/15 * * * * /usr/share/${CONFIG}/app.sh housekeep > /dev/null 2>&1" >>"$_cron_stage"

		# ===== rule update (native crond for daily, weekly, and fixed 6h/12h intervals) =====
		local rules_update_week_mode=$(config_n_get @global_rules[0] update_week_mode)
		local rules_update_time_mode=$(config_n_get @global_rules[0] update_time_mode "06:30")
		if [ "$rules_update_week_mode" = "8" ]; then
			local rules_iv=$(config_n_get @global_rules[0] update_interval_mode "12")
			case "$rules_iv" in
				6|12) ;;
				*) rules_iv=12 ;;
			esac
			local jitter_m=$(calc_cron_jitter 0)
			echo "${jitter_m} */${rules_iv} * * * ${setsid_cmd}lua $APP_PATH/rule_update.lua log all cron > /dev/null 2>&1 &" >>"$_cron_stage"
			echolog "配置定时任务：自动更新规则。"
		else
			case "$rules_update_week_mode" in
				1|2|3|4|5|6|7)
					local rule_t=$(build_time "$rules_update_week_mode" "${rules_update_time_mode:-06:30}")
					echo "$rule_t ${setsid_cmd}lua $APP_PATH/rule_update.lua log all cron > /dev/null 2>&1 &" >>"$_cron_stage"
					echolog "配置定时任务：自动更新规则。"
				;;
			esac
		fi

		# ===== subscribe (native crond for daily, weekly, and fixed 3h/6h/12h intervals) =====
		local TMP_SUB_PATH=$TMP_PATH/sub_crontabs
		mkdir -p "$TMP_SUB_PATH"
		local item remark sub_update_week_mode sub_update_time_mode sub_iv
		for item in $( { uci -q -N show ${CONFIG} 2>/dev/null || uci -q show ${CONFIG}; } | grep "=subscribe_list" | cut -d '.' -sf 2 | cut -d '=' -sf 1); do
			sub_update_week_mode=$(config_n_get $item update_week_mode)
			remark=$(config_n_get "$item" remark)
			if [ "$sub_update_week_mode" = "8" ]; then
				sub_iv=$(config_n_get "$item" update_interval_mode "12")
				case "$sub_iv" in
					3|6|12) ;;
					*) sub_iv=12 ;;
				esac
				echo "$item" >> "$TMP_SUB_PATH/8_${sub_iv}"
				echolog "配置定时任务：自动更新【$remark】订阅。"
			else
				case "$sub_update_week_mode" in
					1|2|3|4|5|6|7)
						sub_update_time_mode=$(config_n_get "$item" update_time_mode "04:30")
						[ -z "$sub_update_time_mode" ] && sub_update_time_mode="04:30"
						echo "$item" >> "$TMP_SUB_PATH/${sub_update_week_mode}_$(printf '%s' "$sub_update_time_mode" | tr ':' '-')"
						echolog "配置定时任务：自动更新【$remark】订阅。"
					;;
				esac
			fi
		done
		if [ -d "$TMP_SUB_PATH" ]; then
			local name cfgids sub_jitter_m
			sub_jitter_m=$(calc_cron_jitter 17)
			for name in $(ls "$TMP_SUB_PATH"); do
				sub_update_week_mode=${name%_*}
				cfgids=$(tr '\n' ',' < "$TMP_SUB_PATH/$name" | sed 's/,$//; s/[^A-Za-z0-9_,@\[\]-]//g')
				[ -n "$cfgids" ] || continue
				if [ "$sub_update_week_mode" = "8" ]; then
					sub_iv=${name#*_}
					echo "${sub_jitter_m} */${sub_iv} * * * ${setsid_cmd}lua $APP_PATH/subscribe.lua start '$cfgids' cron > /dev/null 2>&1 &" >>"$_cron_stage"
				else
					sub_update_time_mode=$(printf '%s' "${name#*_}" | tr '-' ':')
					local sub_t=$(build_time "$sub_update_week_mode" "$sub_update_time_mode")
					echo "$sub_t ${setsid_cmd}lua $APP_PATH/subscribe.lua start '$cfgids' cron > /dev/null 2>&1 &" >>"$_cron_stage"
				fi
			done
			rm -rf "$TMP_SUB_PATH"
		fi

		if [ "$ENABLED_DEFAULT_ACL" != "1" ] && [ "$SOCKS_ENABLED" != "1" ]; then
			echolog "运行于非代理模式，仅允许定时维护任务。"
		fi

		if commit_staged_crontab "$_cron_stage"; then
			[ -x /etc/init.d/cron ] && /etc/init.d/cron restart 6>&- >/dev/null 2>&1
		fi
	)
}

stop_crontab() {
	[ "$1" = "cron" ] && return
	mkdir -p "$LOCK_PATH" 2>/dev/null
	(
		if command exec 6>"${LOCK_PATH}/${CONFIG}_cron.lock" 2>/dev/null; then
			kwl_flock_wait 6 10 || exit 1
		fi
		local _cron_stage="/tmp/.kwl_cron_stop.$$"
		stage_clean_crontab "$_cron_stage"
		if commit_staged_crontab "$_cron_stage"; then
			[ -x /etc/init.d/cron ] && /etc/init.d/cron restart 6>&- >/dev/null 2>&1
		fi
	)
}

get_direct_dns_mode() {
	config_n_get @global[0] direct_dns_mode "auto"
}

start_dns() {
	echolog "DNS域名解析："

	local china_ng_local_dns="${LOCAL_DNS}"
	local v2ray_local_dns
	local direct_dns_mode=$(get_direct_dns_mode)

	case "$direct_dns_mode" in
		udp)
			LOCAL_DNS=$(normalize_dns "$(config_n_get @global[0] direct_dns "${DEF_DIRECT_DNS_IP:-223.5.5.5}:53")")
			set_cache_var "LOCAL_DNS" "$LOCAL_DNS"
			china_ng_local_dns=${LOCAL_DNS}
			v2ray_local_dns="direct_dns_udp_server=${LOCAL_DNS}"
		;;
		tcp)
			local DIRECT_DNS=$(normalize_dns "$(config_n_get @global[0] direct_dns "${DEF_DIRECT_DNS_IP:-223.5.5.5}:53")")
			china_ng_local_dns="tcp://${DIRECT_DNS}"
			v2ray_local_dns="direct_dns_tcp_server=${DIRECT_DNS}"
		;;
		doh|http3)
			local _st_ddoh_prefer_cn=0
			is_returnhome_mode || _st_ddoh_prefer_cn=1
			local _st_ddoh_proto="doh"
			[ "$direct_dns_mode" = "http3" ] && [ "$DNS_MODE" = "sing-box" ] && _st_ddoh_proto="http3"
			local _direct_doh=$(resolve_effective_doh "$(config_n_get @global[0] direct_dns_doh "${DEF_DIRECT_DOH:-https://223.5.5.5/dns-query}")" "${_st_ddoh_prefer_cn}" "${_st_ddoh_proto}")
			local _bootstrap_dns="${LOCAL_DNS}"
			IPT_APPEND_DNS=""
			local _doh_url _doh_host _doh_port _doh_boot
			parse_doh "$_direct_doh" _doh_url _doh_host _doh_port _doh_boot
			[ -n "$_doh_boot" ] && DIRECT_DNS="${_doh_boot}#${_doh_port:-443}"

			v2ray_local_dns="direct_dns_doh=${_direct_doh} bootstrap_dns_server=${_bootstrap_dns}"
			[ "$direct_dns_mode" = "http3" ] && [ "$DNS_MODE" = "sing-box" ] && v2ray_local_dns="${v2ray_local_dns} direct_dns_http3=1"

			local _need_local_doh_port=0
			if [ "$SIMPLE_DNS_PASSTHROUGH" != "1" ]; then
				_need_local_doh_port=1
			fi

			if [ -n "${DIRECT_RESOLVE_DNS_PORT}" ]; then
				LOCAL_DNS="127.0.0.1#${DIRECT_RESOLVE_DNS_PORT}"
				set_cache_var "LOCAL_DNS" "$LOCAL_DNS"
				china_ng_local_dns="${LOCAL_DNS}"
				echolog "  - Sing-Box 直连 DoH(${LOCAL_DNS}) -> ${_direct_doh}"
			elif [ "$_need_local_doh_port" = "1" ]; then
				DIRECT_RESOLVE_DNS_PORT=$(get_new_port "$NEXT_DNS_LISTEN_PORT" tcp,udp)
				if [ -n "$DIRECT_RESOLVE_DNS_PORT" ]; then
					NEXT_DNS_LISTEN_PORT=$(get_new_port "$(expr $DIRECT_RESOLVE_DNS_PORT + 1)" tcp,udp)
					if [ -z "${NO_PLUGIN_DNS}" ] && [ "$DNS_MODE" = "sing-box" ]; then
						SINGBOX_DIRECT_PORT_ARG="direct_dns_listen_port=${DIRECT_RESOLVE_DNS_PORT}"
						LOCAL_DNS="127.0.0.1#${DIRECT_RESOLVE_DNS_PORT}"
						set_cache_var "LOCAL_DNS" "$LOCAL_DNS"
						china_ng_local_dns="${LOCAL_DNS}"
						echolog "  - Sing-Box 直连 DoH(${LOCAL_DNS}) -> ${_direct_doh}"
					elif [ -n "$SINGBOX_BIN" ] && [ "$SINGBOX_VER_OK" = "1" ]; then
						local _d_cfg="${GLOBAL_ACL_PATH}/DIRECT_DNS.json"
						local _d_args="type=sing-box config_file=${_d_cfg} log_file=/dev/null direct_dns_listen_port=${DIRECT_RESOLVE_DNS_PORT} direct_dns_doh=${_direct_doh} bootstrap_dns_server=${_bootstrap_dns} direct_dns_query_strategy=${DIRECT_DNS_QUERY_STRATEGY}"
						[ "$direct_dns_mode" = "http3" ] && _d_args="${_d_args} direct_dns_http3=1"
						run_singbox ${_d_args}
						LOCAL_DNS="127.0.0.1#${DIRECT_RESOLVE_DNS_PORT}"
						set_cache_var "LOCAL_DNS" "$LOCAL_DNS"
						china_ng_local_dns="${LOCAL_DNS}"
						echolog "  - Sing-Box 直连 DoH(${LOCAL_DNS}) -> ${_direct_doh}"
					fi
				fi
			else
				echolog "  - 直连 DNS DoH -> ${_direct_doh}"
			fi
		;;
		auto)
			#Automatic logic is already done by default
			:
		;;
	esac

	# 追加直连DNS到iptables/nftables
	add_default_port() {
		[ -z "$1" ] && echo "" || echo "$1" | awk -F',' '{for(i=1;i<=NF;i++){if($i !~ /#/) $i=$i"#53";} print $0;}' OFS=','
	}
	LOCAL_DNS=$(add_default_port "$LOCAL_DNS")
	set_cache_var "LOCAL_DNS" "$LOCAL_DNS"
	IPT_APPEND_DNS=$(add_default_port "${IPT_APPEND_DNS:-$LOCAL_DNS}")
	echo "$IPT_APPEND_DNS" | grep -q -E "(^|,)$LOCAL_DNS(,|$)" || IPT_APPEND_DNS="${IPT_APPEND_DNS:+$IPT_APPEND_DNS,}$LOCAL_DNS"
	[ -n "$DIRECT_DNS" ] && {
		DIRECT_DNS=$(add_default_port "$DIRECT_DNS")
		echo "$IPT_APPEND_DNS" | grep -q -E "(^|,)$DIRECT_DNS(,|$)" || IPT_APPEND_DNS="${IPT_APPEND_DNS:+$IPT_APPEND_DNS,}$DIRECT_DNS"
	}
	# 排除127.0.0.1的条目
	IPT_APPEND_DNS=$(echo "$IPT_APPEND_DNS" | awk -F',' '{for(i=1;i<=NF;i++) if($i !~ /^127\.0\.0\.1/) printf (i>1?",":"") $i; print ""}' | sed 's/^,\|,$//g')

	TUN_DNS="127.0.0.1#${NEXT_DNS_LISTEN_PORT}"
	[ -n "${NO_PLUGIN_DNS}" ] && TUN_DNS="127.0.0.1#${resolve_dns_port}"

	case "$DNS_MODE" in
	sing-box)
		[ -z "${NO_PLUGIN_DNS}" ] && {
			local config_file=${GLOBAL_ACL_PATH}/DNS.json
			# local log_file=${GLOBAL_ACL_PATH}/DNS.log
			local log_file=/dev/null
			local _args="type=$DNS_MODE config_file=$config_file log_file=$log_file"
			[ "${DNS_CACHE}" = "0" ] && _args="${_args} dns_cache=0"
			_args="${_args} direct_dns_query_strategy=${DIRECT_DNS_QUERY_STRATEGY}"
			_args="${_args} remote_dns_query_strategy=${REMOTE_DNS_QUERY_STRATEGY}"
			local remote_fakedns=$(config_n_get @global[0] remote_fakedns 0)
			[ "${remote_fakedns}" = "1" ] && {
				REMOTE_FAKEDNS=0
				USE_FAKEDNS=0
				echolog "  * 当前处于智能优选或跨进程透明代理模式，独立 DNS 进程不共享 FakeIP 映射表，已自动回退为真实远程 DNS 解析。"
			}
			_args="${_args} remote_rewrite_ttl=$(config_n_get @global[0] remote_rewrite_ttl 30)"
			local _remote_dns_client_ip=$(config_n_get @global[0] remote_dns_client_ip)
			[ -n "${_remote_dns_client_ip}" ] && _args="${_args} remote_dns_client_ip=${_remote_dns_client_ip}"
			local v2ray_dns_mode=$(config_n_get @global[0] v2ray_dns_mode doh)
			_args="${_args} dns_listen_port=${NEXT_DNS_LISTEN_PORT}"
			_args="${_args} remote_dns_protocol=${v2ray_dns_mode}"
			case "$v2ray_dns_mode" in
				udp)
					_args="${_args} remote_dns_udp_server=${REMOTE_DNS}"
					echolog "  - Sing-Box DNS(${TUN_DNS}) -> udp://${REMOTE_DNS}"
				;;
				quic)
					_args="${_args} remote_dns_udp_server=${EFFECTIVE_REMOTE_DOT}"
					echolog "  - Sing-Box DNS(${TUN_DNS}) -> quic://${EFFECTIVE_REMOTE_DOT}"
				;;
				tcp)
					_args="${_args} remote_dns_tcp_server=${REMOTE_DNS}"
					echolog "  - Sing-Box DNS(${TUN_DNS}) -> tcp://${REMOTE_DNS}"
				;;
				tls)
					_args="${_args} remote_dns_tcp_server=${EFFECTIVE_REMOTE_DOT}"
					echolog "  - Sing-Box DNS(${TUN_DNS}) -> tls://${EFFECTIVE_REMOTE_DOT}"
				;;
				doh|http3)
					local remote_dns_doh="${EFFECTIVE_REMOTE_DOH}"
					_args="${_args} remote_dns_doh=${remote_dns_doh}"
					echolog "  - Sing-Box DNS(${TUN_DNS}) -> ${remote_dns_doh}"
				;;
			esac
			_args="${_args} dns_socks_address=127.0.0.1 dns_socks_port=${GLOBAL_SOCKS_port}"
			[ -n "${v2ray_local_dns}" ] && _args="${_args} ${v2ray_local_dns}"
			[ -n "${SINGBOX_DIRECT_PORT_ARG}" ] && _args="${_args} ${SINGBOX_DIRECT_PORT_ARG}"
			run_singbox ${_args} || return 1
		}
	;;
	udp)
		UDP_PROXY_DNS=1
		local china_ng_listen_port=${NEXT_DNS_LISTEN_PORT}
		local china_ng_trust_dns="udp://${REMOTE_DNS}"
		TUN_DNS=${REMOTE_DNS}
		echolog "  - udp://${TUN_DNS}"
	;;
	tcp)
		TCP_PROXY_DNS=1
		local china_ng_listen_port=${NEXT_DNS_LISTEN_PORT}
		local china_ng_trust_dns="tcp://${REMOTE_DNS}"
		if [ "$SIMPLE_DNS_PASSTHROUGH" = "1" ] || [ -z "$(first_type chinadns-ng)" ]; then
			TUN_DNS=${REMOTE_DNS}
		fi
	;;
	esac

	[ -n "${resolve_dns_log}" ] && echolog "  - ${resolve_dns_log}"

	[ -n "${TCP_PROXY_DNS}" ] && echolog "  * 请确认上游 DNS 支持 TCP 查询，如非直连地址，确保 TCP 代理打开，并且已经正确转发！"
	[ -n "${UDP_PROXY_DNS}" ] && echolog "  * 请确认上游 DNS 支持 UDP 查询并已使用 UDP 节点，如上游 DNS 非直连地址，确保 UDP 代理打开，并且已经正确转发！"

	run_chinadns_ng() {
		local _flag _listen_port _dns_local _dns_trust _no_ipv6_trust _use_direct_list _use_proxy_list _use_block_list _gfwlist _chnlist _default_mode _default_tag _no_logic_log _node _filter_https _log _returnhome
		eval_set_val "$@"
		local _cng_bin
		_cng_bin="$(first_type chinadns-ng)"
		[ -n "$_cng_bin" ] && [ -n "$_flag" ] && [ -n "$_listen_port" ] || return 1
		mkdir -p "${TMP_ACL_PATH}/${_flag}"
		local _config_file="${TMP_ACL_PATH}/${_flag}/chinadns_ng.conf"
		local _log_file="/dev/null"
		[ "$_log" = "1" ] && _log_file="${TMP_ACL_PATH}/${_flag}/chinadns_ng.log"
		lua "${APP_PATH}/helper_chinadns_add.lua" \
			-FLAG "${_flag}" \
			-LISTEN_PORT "${_listen_port}" \
			-DNS_LOCAL "${_dns_local}" \
			-DNS_TRUST "${_dns_trust}" \
			-NO_IPV6_TRUST "${_no_ipv6_trust}" \
			-USE_DIRECT_LIST "${_use_direct_list}" \
			-USE_PROXY_LIST "${_use_proxy_list}" \
			-USE_BLOCK_LIST "${_use_block_list}" \
			-GFWLIST "${_gfwlist}" \
			-CHNLIST "${_chnlist}" \
			-DEFAULT_MODE "${_default_mode}" \
			-DEFAULT_TAG "${_default_tag}" \
			-NO_LOGIC_LOG "${_no_logic_log:-0}" \
			-NODE "${_node}" \
			-FILTER_HTTPS "${_filter_https:-0}" \
			-LOG_FILE "${_log_file}" \
			-RETURNHOME "${_returnhome:-0}" > "${_config_file}"
		if [ "$?" != "0" ] || [ ! -s "${_config_file}" ]; then
			rm -f "${_config_file}"
			echolog "  * 警告：ChinaDNS-NG 配置文件生成失败，自动回退至核心 DNS 上游。"
			return 1
		fi
		if [ "$_flag" = "default" ]; then
			(
				json_init
				json_add_string "flag" "${_flag}"
				json_add_string "listen_port" "${_listen_port}"
				json_add_string "dns_local" "${_dns_local}"
				json_add_string "dns_trust" "${_dns_trust}"
				json_add_string "no_ipv6_trust" "${_no_ipv6_trust}"
				json_add_string "use_direct_list" "${_use_direct_list}"
				json_add_string "use_proxy_list" "${_use_proxy_list}"
				json_add_string "use_block_list" "${_use_block_list}"
				json_add_string "gfwlist" "${_gfwlist}"
				json_add_string "chnlist" "${_chnlist}"
				json_add_string "default_mode" "${_default_mode}"
				json_add_string "default_tag" "${_default_tag}"
				json_add_string "no_logic_log" "${_no_logic_log:-0}"
				json_add_string "node" "${_node}"
				json_add_string "filter_https" "${_filter_https:-0}"
				json_add_string "log_file" "${_log_file}"
				json_add_string "returnhome" "${_returnhome:-0}"
				json_dump > "${GLOBAL_ACL_PATH}/chinadns_gen_args.json"
			) 2>/dev/null
		fi
		ln_run "${_cng_bin}" "chinadns_ng" "${_log_file}" -C "${_config_file}" || return 1
		return 0
	}

	local china_ng_listen=0

	if [ "$SIMPLE_DNS_PASSTHROUGH" != "1" ] && [ -n "$(first_type chinadns-ng)" ]; then
		chinadns_ng_min=2024.04.13
		chinadns_ng_now=$($(first_type chinadns-ng) -V | grep -i "ChinaDNS-NG " | awk '{print $2}')
		if [ $(check_ver "$chinadns_ng_now" "$chinadns_ng_min") = 1 ]; then
			echolog "  * 注意：当前 ChinaDNS-NG 版本为[ $chinadns_ng_now ]，请更新到[ $chinadns_ng_min ]或以上版本，否则 DNS 有可能无法正常工作！"
		fi

		[ -z "${china_ng_listen_port}" ] && local china_ng_listen_port=$(expr $NEXT_DNS_LISTEN_PORT + 1)
		china_ng_listen="127.0.0.1#${china_ng_listen_port}"
		[ -z "${china_ng_trust_dns}" ] && local china_ng_trust_dns=${TUN_DNS}

		echolog "  - ChinaDNS-NG(${china_ng_listen})：直连DNS：${china_ng_local_dns}，可信DNS：${china_ng_trust_dns}"

		local _global_rh=0
		is_returnhome_mode && _global_rh=1
		local _cng_chnlist="${CHN_LIST}"
		run_chinadns_ng \
			_flag="default" \
			_listen_port=${china_ng_listen_port} \
			_dns_local=${china_ng_local_dns} \
			_dns_trust=${china_ng_trust_dns} \
			_no_ipv6_trust=${FILTER_PROXY_IPV6} \
			_use_direct_list=${USE_DIRECT_LIST} \
			_use_proxy_list=${USE_PROXY_LIST} \
			_use_block_list=${USE_BLOCK_LIST} \
			_gfwlist=${USE_GFW_LIST} \
			_chnlist=${_cng_chnlist} \
			_default_mode=${TCP_PROXY_MODE} \
			_default_tag=$(config_n_get @global[0] chinadns_ng_default_tag none) \
			_no_logic_log=0 \
			_node=${NODE} \
			_filter_https=0 \
			_log=$(config_n_get @global[0] log_chinadns_ng 0) \
			_returnhome=${_global_rh} || {
			china_ng_listen=0
			set_cache_var "GLOBAL_DNS_BACKEND" "passthrough"
		}
	fi

	local DNSMASQ_TUN_DNS=$(normalize_dns $TUN_DNS 53)
	local RUN_NEW_DNSMASQ=${DNS_REDIRECT}
	if [ "${DNS_COOP_ENABLE}" = "1" ]; then
		local _coop_req="${DNS_COOP_PORT:-1253}"
		if [ "$(check_port_exists "$_coop_req" tcp,udp)" = "0" ]; then
			GLOBAL_DNSMASQ_PORT="$_coop_req"
		else
			GLOBAL_DNSMASQ_PORT=$(get_new_port "$_coop_req" tcp,udp)
			echolog "  * 外置 DNS 协同：指定端口 [${_coop_req}] 已被占用，已自动顺延至空闲端口 [127.0.0.1:${GLOBAL_DNSMASQ_PORT}]"
		fi
		GLOBAL_DNSMASQ_CONF=${GLOBAL_ACL_PATH}/dnsmasq.conf
		GLOBAL_DNSMASQ_CONF_PATH=${GLOBAL_ACL_PATH}/dnsmasq.d
		lua $APP_PATH/helper_dnsmasq.lua add_rule -FLAG "default" -TMP_DNSMASQ_PATH "${GLOBAL_DNSMASQ_CONF_PATH}" -DNSMASQ_CONF_FILE "${GLOBAL_DNSMASQ_CONF}" \
			-LISTEN_PORT "${GLOBAL_DNSMASQ_PORT}" -DEFAULT_DNS "${DEFAULT_DNS}" -TUN_DNS "${DNSMASQ_TUN_DNS}" -CHINADNS_DNS "${china_ng_listen:-0}"
		ln_run "$(first_type dnsmasq)" "dnsmasq_default" "/dev/null" -C ${GLOBAL_DNSMASQ_CONF} -x ${GLOBAL_ACL_PATH}/dnsmasq.pid
		set_cache_var "ACL_default_dns_port" "${GLOBAL_DNSMASQ_PORT}"
		set_cache_var "DNS_COOP_ACTIVE_PORT" "${GLOBAL_DNSMASQ_PORT}"
		DNS_REDIRECT_PORT=${GLOBAL_DNSMASQ_PORT}
		echolog "  - 外置 DNS 协同模式已就绪：已跳过 53 端口劫持与系统 Dnsmasq 重启，固定分流上游监听于 [127.0.0.1:${GLOBAL_DNSMASQ_PORT}]"
		if [ "${KWALL_PROCD_STAGE:-0}" = "1" ]; then register_procd_cmd "lease2hosts" "lease2hosts" "/dev/null" "" "/bin/sh" "$APP_PATH/lease2hosts.sh"; else $APP_PATH/lease2hosts.sh </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&- 9>&- & fi
	elif [ "${RUN_NEW_DNSMASQ}" = "0" ]; then
		lua $APP_PATH/helper_dnsmasq.lua stretch
		lua $APP_PATH/helper_dnsmasq.lua add_rule -FLAG "default" -TMP_DNSMASQ_PATH "${GLOBAL_DNSMASQ_CONF_PATH}" -DNSMASQ_CONF_FILE "${GLOBAL_DNSMASQ_CONF}" \
			-DEFAULT_DNS "${DEFAULT_DNS}" -TUN_DNS "${DNSMASQ_TUN_DNS}" -CHINADNS_DNS "${china_ng_listen:-0}"
		local _dhcp_dirty=0
		if [ -n "$(uci -q get dhcp.@dnsmasq[0].min_cache_ttl)" ]; then
			uci -q delete dhcp.@dnsmasq[0].min_cache_ttl
			_dhcp_dirty=1
		fi
		if uci -q get dhcp.@dnsmasq[0].addnmount 2>/dev/null | grep -qF "${GLOBAL_DNSMASQ_CONF_PATH}"; then
			uci -q del_list dhcp.@dnsmasq[0].addnmount="${GLOBAL_DNSMASQ_CONF_PATH}"
			_dhcp_dirty=1
		fi
		[ "$_dhcp_dirty" = "1" ] && uci -q commit dhcp
		lua $APP_PATH/helper_dnsmasq.lua logic_restart -LOG 1
	else
		GLOBAL_DNSMASQ_PORT=$(get_new_port 21400)
		GLOBAL_DNSMASQ_CONF=${GLOBAL_ACL_PATH}/dnsmasq.conf
		GLOBAL_DNSMASQ_CONF_PATH=${GLOBAL_ACL_PATH}/dnsmasq.d
		lua $APP_PATH/helper_dnsmasq.lua add_rule -FLAG "default" -TMP_DNSMASQ_PATH "${GLOBAL_DNSMASQ_CONF_PATH}" -DNSMASQ_CONF_FILE "${GLOBAL_DNSMASQ_CONF}" \
			-LISTEN_PORT "${GLOBAL_DNSMASQ_PORT}" -DEFAULT_DNS "${DEFAULT_DNS}" -TUN_DNS "${DNSMASQ_TUN_DNS}" -CHINADNS_DNS "${china_ng_listen:-0}"
		ln_run "$(first_type dnsmasq)" "dnsmasq_default" "/dev/null" -C ${GLOBAL_DNSMASQ_CONF} -x ${GLOBAL_ACL_PATH}/dnsmasq.pid
		set_cache_var "ACL_default_dns_port" "${GLOBAL_DNSMASQ_PORT}"
		DNS_REDIRECT_PORT=${GLOBAL_DNSMASQ_PORT}
		if [ "${KWALL_PROCD_STAGE:-0}" = "1" ]; then register_procd_cmd "lease2hosts" "lease2hosts" "/dev/null" "" "/bin/sh" "$APP_PATH/lease2hosts.sh"; else $APP_PATH/lease2hosts.sh </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&- 9>&- & fi
	fi
	return 0
}


wait_ntp_sync_on_boot() {
	[ "$1" = "boot" ] || return 0
	[ "$ENABLED_DEFAULT_ACL" = "1" ] || return 0
	local _vmode=$(config_n_get @global[0] v2ray_dns_mode doh)
	local _dmode=$(config_n_get @global[0] direct_dns_mode auto)
	case "${_vmode}_${_dmode}" in
		*doh*|*http3*) ;;
		*) return 0 ;;
	esac
	[ -f /var/run/ntpd.synced ] && return 0
	echolog "冷启动检测到启用 DoH 且 NTP 尚未同步，最多等待 12 秒同步系统时间..."
	local _i
	for _i in $(seq 1 12); do
		if [ -f /var/run/ntpd.synced ]; then
			echolog "  - 系统时间已完成 NTP 同步。"
			return 0
		fi
		sleep 1
	done
	echolog "  - NTP 暂未同步完成，已为系统 NTP 服务器保留明文 UDP 直连引导并继续启动。"
}

kwl_mono_ms() {
	awk '{printf "%.0f", $1 * 1000}' /proc/uptime 2>/dev/null || echo 0
}

kwl_proc_port_listening() {
	local port="$1"
	local proto="${2:-tcp}"
	case "$port" in ''|*[!0-9]*) return 1 ;; esac
	local hex_p
	hex_p="$(printf '%04X' "$port" 2>/dev/null)" || return 1
	if [ "$proto" = "udp" ]; then
		[ -r /proc/net/udp ] || [ -r /proc/net/udp6 ] || return 1
		awk -v hp=":${hex_p}$" '
			FNR > 1 && toupper($4) == "07" && toupper($2) ~ hp { found = 1; exit }
			END { exit(found ? 0 : 1) }
		' /proc/net/udp /proc/net/udp6 2>/dev/null
	else
		[ -r /proc/net/tcp ] || [ -r /proc/net/tcp6 ] || return 1
		awk -v hp=":${hex_p}$" '
			FNR > 1 && toupper($4) == "0A" && toupper($2) ~ hp { found = 1; exit }
			END { exit(found ? 0 : 1) }
		' /proc/net/tcp /proc/net/tcp6 2>/dev/null
	fi
}

kwl_is_single_proto_ready() {
	local port="$1"
	local single_proto="$2"
	if [ "$(check_port_exists "$port" "$single_proto")" != "0" ]; then
		return 0
	fi
	kwl_proc_port_listening "$port" "$single_proto"
}

kwl_is_port_ready() {
	local port="$1"
	local proto="${2:-tcp,udp}"
	case "$port" in ''|*[!0-9]*|0) return 0 ;; esac
	if [ "$proto" = "tcp,udp" ]; then
		kwl_is_single_proto_ready "$port" "tcp" && kwl_is_single_proto_ready "$port" "udp"
		return $?
	fi
	kwl_is_single_proto_ready "$port" "$proto"
}

wait_core_ready() {
	[ "$ENABLED_DEFAULT_ACL" = "1" ] || return 0
	local max_ticks="${KWALL_CORE_READY_MAX_TICKS:-200}"
	case "$max_ticks" in ''|*[!0-9]*) max_ticks=200 ;; esac
	local act_tun="$(get_cache_var "ACTIVE_TUN_MODE")"
	local need_redir=0 redir_protos="tcp,udp"
	if [ "$act_tun" != "tun_full" ] && [ -n "${REDIR_PORT:-}" ]; then
		need_redir=1
		if [ "$act_tun" = "tun_hybrid" ] || [ "${UDP_PROXY_MODE:-proxy}" = "disable" ]; then
			redir_protos="tcp"
		elif [ "${TCP_PROXY_MODE:-proxy}" = "disable" ]; then
			redir_protos="udp"
		fi
	fi
	local dns_p="$(get_cache_var "ACL_default_dns_port")"
	local tick=0
	while [ "$tick" -lt "$max_ticks" ]; do
		local ok_data=1 ok_dns=1
		if [ -n "$act_tun" ] && ! ip link show kwl-tun >/dev/null 2>&1; then
			ok_data=0
		fi
		if [ "$need_redir" = "1" ] && ! kwl_is_port_ready "$REDIR_PORT" "$redir_protos"; then
			ok_data=0
		fi
		if [ -n "$dns_p" ] && ! kwl_is_port_ready "$dns_p" "tcp,udp"; then
			ok_dns=0
		fi
		if [ "$ok_data" = "1" ] && [ "$ok_dns" = "1" ]; then
			return 0
		fi
		if [ "$tick" -ge 6 ] && [ -z "${KWALL_SKIP_PROC_ALIVE_CHECK:-}" ]; then
			if ! busybox pgrep -f "${TMP_PATH}/bin" >/dev/null 2>&1 && ! busybox pgrep -f "${GLOBAL_ACL_PATH}/global.json" >/dev/null 2>&1; then
				return 1
			fi
		fi
		if ! lua -e 'require("nixio").nanosleep(0, 25000000)' 2>/dev/null; then
			sleep 1 2>/dev/null || break
			tick=$((tick + 40))
		else
			tick=$((tick + 1))
		fi
	done
	return 1
}


save_nft_runtime_env() {
	[ -d "$TMP_PATH" ] || mkdir -p "$TMP_PATH" 2>/dev/null || return 0
	local STAGE_BOOT_ARG="${1:-}"
	local STAGE_TL_T0="${2:-0}"
	local STAGE_TL_ENV="${3:-0}"
	local _env_f="${TMP_PATH}/nft_runtime.env"
	local _tmp_f="${_env_f}.tmp.$$"
	local _k _v
	{
		for _k in \
			STAGE_BOOT_ARG STAGE_TL_T0 STAGE_TL_ENV \
			ENABLED SOCKS_ENABLED ENABLED_DEFAULT_ACL NFT_READY \
			NODE REDIR_PORT TCP_PROXY_WAY PROXY_ENGINE \
			PROXY_IPV6 IPV6_LEAK_GUARD WEBRTC_LEAK_GUARD \
			CLIENT_PROXY LOCALHOST_PROXY \
			TCP_PROXY_MODE UDP_PROXY_MODE \
			LOCALHOST_TCP_PROXY_MODE LOCALHOST_UDP_PROXY_MODE \
			TCP_REDIR_PORTS UDP_REDIR_PORTS \
			TCP_NO_REDIR_PORTS UDP_NO_REDIR_PORTS \
			UDP_PROXY_DROP_PORTS GLOBAL_CORE_DROP_PORTS \
			USE_DIRECT_LIST USE_PROXY_LIST USE_BLOCK_LIST USE_GFW_LIST CHN_LIST \
			SIMPLE_TRAFFIC_TAKEOVER SIMPLE_DNS_PASSTHROUGH SIMPLE_KERNEL_BYPASS \
			USE_FAKEDNS REMOTE_FAKEDNS GLOBAL_SHUNT_NODE_FAKEDNS REALIP_DNS_PORT \
			DNS_MODE DNS_REDIRECT DNS_REDIRECT_PORT \
			DNS_COOP_ENABLE DNS_COOP_PORT \
			TCP_PROXY_DNS UDP_PROXY_DNS \
			REMOTE_DNS LOCAL_DNS DIRECT_DNS DEFAULT_DNS IPT_APPEND_DNS \
			ISP_DNS ISP_DNS6 \
			GLOBAL_DNSMASQ_PORT GLOBAL_DNSMASQ_CONF GLOBAL_DNSMASQ_CONF_PATH \
			MODE_OVERRIDE_ACTIVE FILTER_PROXY_IPV6
		do
			eval "_v=\"\${${_k}-}\""
			printf '%s=%s\n' "$_k" "$(shell_quote "$_v")"
		done
	} > "$_tmp_f" 2>/dev/null && mv -f "$_tmp_f" "$_env_f" 2>/dev/null || rm -f "$_tmp_f" 2>/dev/null
}

start() {
	local _tl_t0="$(kwl_mono_ms)" _tl_env=0 _tl_core=0 _tl_nft=0
	rm -f "${TMP_PATH}/core_emergency_fallback" "${TMP_PATH}/procd_sb_respawn.state" 2>/dev/null
	[ "${KWALL_PROCD_STAGE:-0}" = "1" ] && rm -rf "$PROCD_STAGE_DIR" 2>/dev/null && mkdir -p "$PROCD_STAGE_DIR" 2>/dev/null
	busybox pgrep -f ${TMP_PATH}/bin > /dev/null 2>&1 && {
		logger -t KWL-RESTART "Upgrade or overload residue is detected, and the subprocess is being called to perform complete cleaning..."
		(stop "$1")
		sleep 2
	}
	mkdir -p /tmp/etc /tmp/log $TMP_PATH $TMP_BIN_PATH $TMP_ACL_PATH $TMP_PATH2
	set_cache_var "LOCAL_DNS" "$LOCAL_DNS"
	set_cache_var "DIRECT_GID" "${DIRECT_GID:-9922}"
	local _auto_dns_fb="223.5.5.5"
	is_returnhome_mode && _auto_dns_fb="1.1.1.1"
	set_cache_var "AUTO_LOCAL_DNS" "${DEFAULT_DNS:-$_auto_dns_fb}"
	get_config
	wait_ntp_sync_on_boot "$1"
	ulimit -n 65535
	start_socks
	start_failover
	NFT_READY=0
	check_run_environment
	_tl_env="$(kwl_mono_ms)"
	if [ "$ENABLED_DEFAULT_ACL" = 1 ]; then
		[ "$(uci -q get dhcp.@dnsmasq[0].dns_redirect)" = "1" ] && {
			uci -q set ${CONFIG}.@global[0].dnsmasq_dns_redirect='1'
			uci -q commit ${CONFIG}
			uci -q set dhcp.@dnsmasq[0].dns_redirect='0'
			uci -q commit dhcp
			lua $APP_PATH/helper_dnsmasq.lua restart -LOG 0
		}
	fi
	[ "$ENABLED_DEFAULT_ACL" = 1 ] && {
		mkdir -p ${GLOBAL_ACL_PATH}
		if ! start_global; then
			local _g_recovered=0
			if [ "$(get_cache_var "FAILOVER_ACTIVE")" = "1" ] && [ "$(get_cache_var "FAILOVER_TARGET")" = "global" ] && [ "$(get_cache_var "FAILOVER_BACKEND")" = "clash_api" ]; then
				local _g_cand
				for _g_cand in $(lua_api 'get_socks_backup_nodes("socks_failover")'); do
					[ "$_g_cand" = "$NODE" ] && continue
					NODE="$_g_cand"
					set_cache_var "FAILOVER_MAIN_NODE" "$_g_cand"
					set_cache_var "socks_failover" "$_g_cand"
					echolog "全局初始节点校验异常，智能优选自动容灾尝试候选节点 [$(config_n_get "$_g_cand" remarks)]..."
					if start_global; then
						_g_recovered=1
						break
					fi
				done
			fi
			if [ "$_g_recovered" != "1" ]; then
				echolog "全局节点启动失败，停止服务。"
				KWALL_RESTART="" KWALL_FORCE_CLEAR_GUARD=1 stop
				return 1
			fi
		fi
		start_dns || {
			echolog "DNS 启动失败，停止服务。"
			KWALL_RESTART="" KWALL_FORCE_CLEAR_GUARD=1 stop
			return 1
		}
	}
	start_default_socks
	save_nft_runtime_env "$1" "$_tl_t0" "$_tl_env"
	if [ "${KWALL_PROCD_STAGE:-0}" = "1" ]; then
		return 0
	fi
	finalize_start "$1"
	return $?
}

finalize_start() {
	eval_cache_var
	[ -s "${TMP_PATH}/nft_runtime.env" ] && . "${TMP_PATH}/nft_runtime.env"
	ENABLED="${ENABLED:-$(config_n_get @global[0] enabled 0)}"
	SOCKS_ENABLED="${SOCKS_ENABLED:-$(config_n_get @global[0] socks_enabled 0)}"
	local _boot_arg="${1:-${STAGE_BOOT_ARG:-}}"
	local _tl_t0="${STAGE_TL_T0:-0}"
	local _tl_env="${STAGE_TL_ENV:-0}"
	local _tl_core=0 _tl_nft=0

	if [ "$ENABLED_DEFAULT_ACL" = "1" ]; then
		if ! wait_core_ready; then
			echolog "核心监听端口或虚拟网卡就绪探测超时/异常退出，已自动解除重载防漏护盾并执行安全回滚。"
			lua -e "local api = require 'luci.kwall.api'; pcall(api.record_logbook_event, 'engine.core_ready_timeout', 'error', 'sing-box', '核心监听端口或 TUN 网卡未能在预期时间内就绪，已自动解除重载防漏护盾并回滚清理，避免设备断网。')" >/dev/null 2>&1
			KWALL_RESTART="" KWALL_FORCE_CLEAR_GUARD=1 stop
			return 1
		fi
	fi
	_tl_core="$(kwl_mono_ms)"
	if [ "$NFT_READY" = "1" ]; then
		( . "$APP_PATH/nftables.sh"; nft_start )
	fi
	if [ -f "/var/run/${CONFIG}_reload_guard.state" ] && [ -f "$APP_PATH/nftables.sh" ]; then
		( . "$APP_PATH/nftables.sh"; nft_clear_reload_guard )
	fi
	_tl_nft="$(kwl_mono_ms)"
	set_cache_var "NFT_READY" "$NFT_READY"
	has_explicit_sysctl_one() {
		local key="$1"
		grep -Eh "^[[:space:]]*${key}[[:space:]]*=[[:space:]]*1([[:space:]]*(#.*)?)?$" /etc/sysctl.conf /etc/sysctl.d/*.conf 2>/dev/null | grep -q .
	}
	if [ "$ENABLED_DEFAULT_ACL" = "1" ]; then
		local _br_bak_file="/var/run/${CONFIG}_bridge_nf.bak"
		if [ ! -f "$_br_bak_file" ]; then
			local bridge_nf_ipt=$(sysctl -e -n net.bridge.bridge-nf-call-iptables 2>/dev/null)
			local bridge_nf_ip6t=$(sysctl -e -n net.bridge.bridge-nf-call-ip6tables 2>/dev/null)
			{
				[ -n "$bridge_nf_ipt" ] && echo "bak_bridge_nf_ipt=${bridge_nf_ipt}"
				[ -n "$bridge_nf_ip6t" ] && echo "bak_bridge_nf_ip6t=${bridge_nf_ip6t}"
			} > "$_br_bak_file" 2>/dev/null
		fi
		if ! has_explicit_sysctl_one "net.bridge.bridge-nf-call-iptables"; then
			sysctl -w net.bridge.bridge-nf-call-iptables=0 >/dev/null 2>&1
		fi
		if { [ "$PROXY_IPV6" = "1" ] || [ "${IPV6_LEAK_GUARD:-0}" = "1" ]; } && ! has_explicit_sysctl_one "net.bridge.bridge-nf-call-ip6tables"; then
			sysctl -w net.bridge.bridge-nf-call-ip6tables=0 >/dev/null 2>&1
		fi
	fi

	start_crontab "$_boot_arg"
	kwall_config_guard_backup
	local _tl_end="$(kwl_mono_ms)"
	if [ "${_tl_t0:-0}" -gt 0 ] 2>/dev/null && [ "${_tl_end:-0}" -ge "${_tl_t0:-0}" ] 2>/dev/null; then
		echolog "⏱ [启动时间线] 总耗时 $((_tl_end - _tl_t0))ms (环境预检 $((_tl_env - _tl_t0))ms · 核心与DNS $((_tl_core - _tl_env))ms · 防火墙规则 $((_tl_nft - _tl_core))ms · 收尾守护 $((_tl_end - _tl_nft))ms)"
	fi
	lua -e "local api = require 'luci.kwall.api'; pcall(api.save_hot_reload_snapshot, 'full_reload')" >/dev/null 2>&1
	echolog "运行完成！\n"

	if [ "$_boot_arg" = "boot" ] && { [ "$ENABLED" = "1" ] || [ "$SOCKS_ENABLED" = "1" ]; }; then
		boot_catchup_all </dev/null >/dev/null 2>&1 6>&- 7>&- 8>&- 9>&- &
	fi
	return 0
}

record_config_check_rejected() {
	local _err_src="$1"
	local _fallback_msg="$2"
	mkdir -p "${TMP_PATH}" 2>/dev/null
	local _reason=""
	if [ -n "$_err_src" ] && [ -f "$_err_src" ]; then
		_reason=$(sed -E 's/\x1b\[[0-9;]*m//g; s/^.*FATAL\[[^]]*\][[:space:]]*//' "$_err_src" 2>/dev/null | awk 'NF { line=$0 } END { print line }' | cut -c 1-200)
	fi
	[ -z "$_reason" ] && _reason="${_fallback_msg:-Sing-Box check failed}"
	_reason=$(KWALL_RAW_ERR="$_reason" lua -e "local api = require 'luci.kwall.api'; local r = os.getenv('KWALL_RAW_ERR') or ''; local ok, ex = pcall(api.explain_core_startup_error, r); io.write((ok and ex and ex ~= '') and ex or r)" 2>/dev/null || printf '%s' "$_reason")
	printf '%s|%s\n' "$(date +%s)" "$_reason" > "${TMP_PATH}/config_check_rejected"
	KWALL_REJ_MSG="$_reason" lua -e "local api = require 'luci.kwall.api'; pcall(api.record_logbook_event, 'config.rejected', 'error', 'sing-box', '新配置预校验未通过，已拦截切换并保留原运行核心：' .. (os.getenv('KWALL_REJ_MSG') or ''))" >/dev/null 2>&1
}

stop() {
	if [ -z "$KWALL_RESTART" ]; then
		rm -f "${TMP_PATH2}/mode_override.json" "${TMP_PATH2}/trace_session.json" 2>/dev/null
	fi
	rm -f "${TMP_PATH}/core_emergency_fallback" "${TMP_PATH}/procd_sb_respawn.state" "${TMP_PATH}/config_check_rejected" 2>/dev/null
	clean_log
	eval_cache_var
	if [ "${KWALL_RESTART:-0}" = "1" ] && [ "${KWALL_FORCE_CLEAR_GUARD:-0}" != "1" ] && [ -f "$APP_PATH/nftables.sh" ]; then
		( . "$APP_PATH/nftables.sh"; nft_enter_reload_guard )
	fi
	[ -f "$APP_PATH/nftables.sh" ] && ( . "$APP_PATH/nftables.sh"; nft_stop )
	delete_ip2route
	rm -rf "$PROCD_STAGE_DIR" 2>/dev/null
	for _mp in $(busybox pgrep -f "${CONFIG}/(socks_auto_switch|lease2hosts)\.sh" 2>/dev/null); do
		busybox pgrep -P "$_mp" 2>/dev/null | xargs -r kill -9 >/dev/null 2>&1
		kill -9 "$_mp" >/dev/null 2>&1
	done
	busybox pgrep -af "${CONFIG}/app\.sh[[:space:]]+run_socks" 2>/dev/null | awk -v self="$$" '$1 != self {print $1}' | xargs -r kill -9 >/dev/null 2>&1
	busybox pgrep -af "${CONFIG}/" | awk '! /app\.sh|subscribe\.lua|rule_update\.lua|server_app\.lua|ujail/{print $1}' | xargs -r kill -9 >/dev/null 2>&1
	busybox pgrep -af "${TMP_PATH}/(test_node_|url_test_|ul_test_|bin/)" 2>/dev/null | awk -v self="$$" '$1 != self {print $1}' | xargs -r kill -9 >/dev/null 2>&1
	[ -z "$KWALL_RESTART" ] && stop_crontab "$1"
	for _dconf in $GLOBAL_DNSMASQ_CONF /tmp/dnsmasq.d/dnsmasq-${CONFIG}.conf /tmp/dnsmasq.*.d/dnsmasq-${CONFIG}.conf "${GLOBAL_ACL_PATH}/dnsmasq.conf"; do
		[ -n "$_dconf" ] && [ -e "$_dconf" ] && rm -rf "$_dconf" 2>/dev/null
	done
	[ -n "$GLOBAL_DNSMASQ_CONF_PATH" ] && rm -rf "$GLOBAL_DNSMASQ_CONF_PATH" 2>/dev/null
	rm -rf "${GLOBAL_ACL_PATH}/dnsmasq.d" 2>/dev/null
	bak_dnsmasq_dns_redirect=$(config_n_get @global[0] dnsmasq_dns_redirect)
	[ -n "${bak_dnsmasq_dns_redirect}" ] && {
		uci -q set dhcp.@dnsmasq[0].dns_redirect="${bak_dnsmasq_dns_redirect}"
		uci -q commit dhcp
		uci -q delete ${CONFIG}.@global[0].dnsmasq_dns_redirect
		uci -q commit ${CONFIG}
	}
	if [ -z "${ACL_default_dns_port}" ] || [ -n "${bak_dnsmasq_dns_redirect}" ]; then
		local _clean_dpath="${GLOBAL_DNSMASQ_CONF_PATH:-${GLOBAL_ACL_PATH}/dnsmasq.d}"
		if [ -n "$_clean_dpath" ] && uci -q get dhcp.@dnsmasq[0].addnmount 2>/dev/null | grep -qF "$_clean_dpath"; then
			uci -q del_list dhcp.@dnsmasq[0].addnmount="$_clean_dpath"
			uci -q commit dhcp
		fi
		# 重启前后都由全局代理使用系统 dnsmasq 时，交给 start_dns() 加载新配置。
		# 单独停服、禁用全局代理、切换模式或启动失败时，由 stop() 恢复系统 DNS。
		local restart_dnsmasq=1
		if [ "${KWALL_RESTART:-0}" = "1" ] && [ "$ENABLED_DEFAULT_ACL" = "1" ] && [ -z "$ACL_default_dns_port" ] &&
		   [ "$(config_n_get @global[0] enabled 0)" = "1" ] && [ "$(config_n_get @global[0] dns_redirect 1)" = "0" ]; then
			local next_node=$(config_n_get @global[0] node)
			if [ -n "$next_node" ]; then
				case "$(config_get_type "$next_node")" in
					nodes|socks) restart_dnsmasq=0 ;;
				esac
			fi
		fi
		[ "$restart_dnsmasq" = "1" ] && lua $APP_PATH/helper_dnsmasq.lua restart -LOG 0
	fi
	local _br_bak_file="/var/run/${CONFIG}_bridge_nf.bak"
	if [ -f "$_br_bak_file" ]; then
		local _b_ipt="" _b_ip6t=""
		_b_ipt=$(sed -n 's/^bak_bridge_nf_ipt=//p' "$_br_bak_file" | head -n 1)
		_b_ip6t=$(sed -n 's/^bak_bridge_nf_ip6t=//p' "$_br_bak_file" | head -n 1)
		[ -n "$_b_ipt" ] && sysctl -w net.bridge.bridge-nf-call-iptables="${_b_ipt}" >/dev/null 2>&1
		[ -n "$_b_ip6t" ] && sysctl -w net.bridge.bridge-nf-call-ip6tables="${_b_ip6t}" >/dev/null 2>&1
		rm -f "$_br_bak_file"
	fi
	if [ "${KWALL_RESTART:-0}" != "1" ]; then
		if [ -f "/var/run/${CONFIG}_capture_direct.pid" ]; then
			local _cap_pid=$(cat "/var/run/${CONFIG}_capture_direct.pid" 2>/dev/null)
			[ -n "$_cap_pid" ] && kill -9 "$_cap_pid" >/dev/null 2>&1
		fi
		rm -f "/var/run/${CONFIG}_capture_direct.ts" "/var/run/${CONFIG}_capture_direct.pid"
	fi
	rm -rf $TMP_PATH
	echolog "清空并关闭相关程序和缓存完成。"
	return 0
}

get_config() {
	if grep -qE "Hysteria2|Naiveproxy|enable_autoswitch|chinadns_ng_default_tag.*smart" "/etc/config/$CONFIG" 2>/dev/null; then
		lua -e "local ok, a = pcall(require, 'luci.kwall.api'); if ok and a and a.migrate_legacy_configs then pcall(a.migrate_legacy_configs) end" >/dev/null 2>&1 || true
	fi
	ENABLED_DEFAULT_ACL=0
	ENABLED=$(config_n_get @global[0] enabled 0)
	SOCKS_ENABLED=$(config_n_get @global[0] socks_enabled 0)
	if [ "$SOCKS_ENABLED" = "1" ]; then
		local _sk_id _sk_p _sk_hp
		for _sk_id in $(uci show $CONFIG 2>/dev/null | grep "=socks" | awk -F '.' '{print $2}' | awk -F '=' '{print $1}'); do
			[ "$(config_n_get "$_sk_id" enabled 0)" = "1" ] || continue
			_sk_p=$(config_n_get "$_sk_id" port)
			[ -n "$_sk_p" ] && set_cache_var "reserved_socks_port_${_sk_p}" "1"
			_sk_hp=$(config_n_get "$_sk_id" http_port 0)
			[ -n "$_sk_hp" ] && [ "$_sk_hp" != "0" ] && set_cache_var "reserved_socks_port_${_sk_hp}" "1"
		done
	fi
	REDIR_PORT=$(echo $(get_new_port 2041 tcp,udp))
	if [ -n "$REDIR_PORT" ]; then
		set_cache_var "reserved_socks_port_${REDIR_PORT}" "1"
		set_cache_var "REDIR_PORT" "$REDIR_PORT"
	fi
	NODE=$(config_n_get @global[0] node)
	MODE_OVERRIDE_ACTIVE=""
	MODE_OVERRIDE_LEAF=""
	local _mo_file="${TMP_PATH2}/mode_override.json"
	[ -s "$_mo_file" ] || _mo_file="${TMP_PATH}/mode_override.json"
	if [ -s "$_mo_file" ] && command -v jsonfilter >/dev/null 2>&1; then
		MODE_OVERRIDE_ACTIVE=$(jsonfilter -i "$_mo_file" -e '@.mode' 2>/dev/null)
		MODE_OVERRIDE_LEAF=$(jsonfilter -i "$_mo_file" -e '@.leaf_node' 2>/dev/null)
		if [ -n "$MODE_OVERRIDE_ACTIVE" ] && [ "$MODE_OVERRIDE_ACTIVE" != "direct" ] && [ "$(config_n_get $NODE protocol)" = "_shunt" ] && [ -n "$MODE_OVERRIDE_LEAF" ] && [ "$(config_get_type $MODE_OVERRIDE_LEAF)" = "nodes" ]; then
			NODE="$MODE_OVERRIDE_LEAF"
		fi
	fi
	set_cache_var "MODE_OVERRIDE_ACTIVE" "$MODE_OVERRIDE_ACTIVE"

	[ "$ENABLED" = 1 ] && [ "$MODE_OVERRIDE_ACTIVE" != "direct" ] && {
		if [ -n "$NODE" ] && { [ "$(config_get_type $NODE)" = "nodes" ] || { [ "$(config_get_type $NODE)" = "socks" ] && [ "$(config_n_get $NODE node)" != "default" ]; }; }; then
			ENABLED_DEFAULT_ACL=1
		fi
	}
	set_cache_var ENABLED_DEFAULT_ACL $ENABLED_DEFAULT_ACL
	set_cache_var SOCKS_ENABLED $SOCKS_ENABLED

	PROXY_IPV6=$(config_n_get @global_forwarding[0] ipv6_tproxy 0)
	IPV6_LEAK_GUARD=$(config_n_get @global_forwarding[0] ipv6_leak_guard 1)
	WEBRTC_LEAK_GUARD=$(config_n_get @global_forwarding[0] webrtc_leak_guard 1)
	SIMPLE_KERNEL_BYPASS=0
	if [ "$PROXY_IPV6" = "1" ]; then
		TCP_PROXY_WAY="tproxy"
		IPV6_LEAK_GUARD=0
	else
		TCP_PROXY_WAY="redirect"
	fi
	if is_returnhome_mode; then
		IPV6_LEAK_GUARD=0
		WEBRTC_LEAK_GUARD=0
	fi
	set_cache_var "IPV6_LEAK_GUARD" "$IPV6_LEAK_GUARD"
	set_cache_var "WEBRTC_LEAK_GUARD" "$WEBRTC_LEAK_GUARD"
	TCP_REDIR_PORTS=$(config_n_get @global_forwarding[0] tcp_redir_ports '22,25,53,80,143,443,853,873,5222,8080,8443,9418')
	UDP_REDIR_PORTS=$(config_n_get @global_forwarding[0] udp_redir_ports '1:65535')
	TCP_NO_REDIR_PORTS=$(config_n_get @global_forwarding[0] tcp_no_redir_ports 'disable')
	UDP_NO_REDIR_PORTS=$(config_n_get @global_forwarding[0] udp_no_redir_ports 'disable')
	UDP_PROXY_DROP_PORTS=$(config_n_get @global_forwarding[0] udp_proxy_drop_ports '443')
	GLOBAL_CORE_DROP_PORTS=0
	USE_DIRECT_LIST=1
	USE_PROXY_LIST=1
	USE_BLOCK_LIST=1
	USE_GFW_LIST=$(config_n_get @global[0] use_gfw_list 0)
	CHN_LIST=$(config_n_get @global[0] chn_list direct)
	TCP_PROXY_MODE=$(config_n_get @global[0] tcp_proxy_mode proxy)
	UDP_PROXY_MODE=$(config_n_get @global[0] udp_proxy_mode proxy)
	[ "${TCP_PROXY_MODE}" != "disable" ] && TCP_PROXY_MODE="proxy"
	[ "${UDP_PROXY_MODE}" != "disable" ] && UDP_PROXY_MODE="proxy"
	if [ "$CHN_LIST" = "direct" ] && [ "$TCP_PROXY_MODE" != "disable" ]; then
		USE_GFW_LIST=0
		UDP_PROXY_MODE="proxy"
	fi
	LOCALHOST_PROXY=$(config_n_get @global[0] localhost_proxy 1)
	[ "${LOCALHOST_PROXY}" = 1 ] && {
		LOCALHOST_TCP_PROXY_MODE=$TCP_PROXY_MODE
		LOCALHOST_UDP_PROXY_MODE=$UDP_PROXY_MODE
	}
	CLIENT_PROXY=$(config_n_get @global[0] client_proxy 1)
	SIMPLE_TRAFFIC_TAKEOVER=0
	SIMPLE_DNS_PASSTHROUGH=0
	if [ -n "$SINGBOX_BIN" ]; then
		DNS_MODE="sing-box"
	else
		DNS_MODE="tcp"
	fi
	local _init_v2_proto=$(config_n_get @global[0] v2ray_dns_mode doh)
	if is_returnhome_mode; then
		DEF_DIRECT_DNS_IP="1.1.1.1"
		DEF_DIRECT_DOH="https://1.1.1.1/dns-query"
		local _raw_rdns=$(normalize_plain_dns "$(config_n_get @global[0] remote_dns 223.5.5.5)" "223.5.5.5")
		case "${_raw_rdns%%[:#]*}" in
			""|1.1.1.*|1.0.0.*|8.8.*|9.9.9.9|149.112.*|208.67.*|146.112.*|94.140.*|76.76.*)
				_raw_rdns="223.5.5.5"
			;;
		esac
		REMOTE_DNS=$(normalize_dns "$_raw_rdns")
		local _raw_rdot
		if [ "$_init_v2_proto" = "quic" ]; then
			_raw_rdot=$(config_n_get @global[0] remote_dns_doq "")
			if [ -z "$_raw_rdot" ]; then
				local _leg_doq=$(config_n_get @global[0] remote_dns_dot "")
				local _leg_h=$(printf '%s' "${_leg_doq%%,*}" | tr 'A-Z' 'a-z')
				_leg_h="${_leg_h%%[:#]*}"
				case "$_leg_h" in
					""|1.1.1.*|1.0.0.*|one.one.one.one|*cloudflare*|8.8.*|*dns.google*|9.9.9.9|149.112.*|*quad9*|208.67.*|146.112.*|*opendns*|1.12.12.12|120.53.53.53|dot.pub|doh.pub|119.29.*|119.28.*|114.114.*|180.184.*) ;;
					*) _raw_rdot="$_leg_doq" ;;
				esac
			fi
		else
			_raw_rdot=$(config_n_get @global[0] remote_dns_dot "${REMOTE_DNS}")
		fi
		EFFECTIVE_REMOTE_DOT=$(resolve_effective_dot_doq "$_raw_rdot" "1" "$_init_v2_proto")
		EFFECTIVE_REMOTE_DOH=$(resolve_effective_doh "$(config_n_get @global[0] remote_dns_doh "https://223.5.5.5/dns-query")" "1" "$_init_v2_proto")
		if [ "$(config_n_get $NODE protocol)" != "_shunt" ]; then
			USE_GFW_LIST=0
			if [ "$CHN_LIST" = "0" ] && [ "$TCP_PROXY_MODE" = "proxy" ]; then
				CHN_LIST="0"
				TCP_PROXY_MODE="proxy"
				UDP_PROXY_MODE="proxy"
			else
				CHN_LIST="proxy"
				TCP_PROXY_MODE="disable"
				UDP_PROXY_MODE="disable"
			fi
			[ "${LOCALHOST_PROXY}" = 1 ] && {
				LOCALHOST_TCP_PROXY_MODE=$TCP_PROXY_MODE
				LOCALHOST_UDP_PROXY_MODE=$UDP_PROXY_MODE
			}
		fi
	else
		DEF_DIRECT_DNS_IP="223.5.5.5"
		DEF_DIRECT_DOH="https://223.5.5.5/dns-query"
		local _raw_rdns=$(normalize_plain_dns "$(config_n_get @global[0] remote_dns 1.1.1.1)" "1.1.1.1")
		case "${_raw_rdns%%[:#]*}" in
			""|223.5.5.5|223.6.6.6|119.29.*|119.28.*|114.114.*|180.184.*|1.12.12.12|120.53.53.53|101.226.*)
				_raw_rdns="1.1.1.1"
			;;
		esac
		REMOTE_DNS=$(normalize_dns "$_raw_rdns")
		local _raw_rdot
		if [ "$_init_v2_proto" = "quic" ]; then
			_raw_rdot=$(config_n_get @global[0] remote_dns_doq "")
			if [ -z "$_raw_rdot" ]; then
				local _leg_doq=$(config_n_get @global[0] remote_dns_dot "")
				local _leg_h=$(printf '%s' "${_leg_doq%%,*}" | tr 'A-Z' 'a-z')
				_leg_h="${_leg_h%%[:#]*}"
				case "$_leg_h" in
					""|1.1.1.*|1.0.0.*|one.one.one.one|*cloudflare*|8.8.*|*dns.google*|9.9.9.9|149.112.*|*quad9*|208.67.*|146.112.*|*opendns*|1.12.12.12|120.53.53.53|dot.pub|doh.pub|119.29.*|119.28.*|114.114.*|180.184.*) ;;
					*) _raw_rdot="$_leg_doq" ;;
				esac
			fi
		else
			_raw_rdot=$(config_n_get @global[0] remote_dns_dot "${REMOTE_DNS}")
		fi
		EFFECTIVE_REMOTE_DOT=$(resolve_effective_dot_doq "$_raw_rdot" "0" "$_init_v2_proto")
		EFFECTIVE_REMOTE_DOH=$(resolve_effective_doh "$(config_n_get @global[0] remote_dns_doh "https://cloudflare-dns.com/dns-query,1.1.1.1")" "0" "$_init_v2_proto")
	fi
	if [ -n "$MODE_OVERRIDE_ACTIVE" ]; then
		case "$MODE_OVERRIDE_ACTIVE" in
			global)
				CHN_LIST="0"
				USE_GFW_LIST="0"
				TCP_PROXY_MODE="proxy"
				UDP_PROXY_MODE="proxy"
				echolog "  - 仪表盘临时路由模式覆写生效：[全局代理]（/tmp 内存态，未改动原配置，可随时一键还原）"
			;;
			chnroute)
				CHN_LIST="direct"
				USE_GFW_LIST="0"
				TCP_PROXY_MODE="proxy"
				UDP_PROXY_MODE="proxy"
				echolog "  - 仪表盘临时路由模式覆写生效：[绕过中国大陆]（/tmp 内存态，未改动原配置，可随时一键还原）"
			;;
			gfwlist)
				CHN_LIST="0"
				USE_GFW_LIST="1"
				TCP_PROXY_MODE="disable"
				UDP_PROXY_MODE="disable"
				echolog "  - 仪表盘临时路由模式覆写生效：[仅 GFW 列表]（/tmp 内存态，未改动原配置，可随时一键还原）"
			;;
			direct)
				SIMPLE_TRAFFIC_TAKEOVER=0
				USE_DIRECT_LIST=0
				USE_PROXY_LIST=0
				USE_GFW_LIST="0"
				CHN_LIST="0"
				TCP_PROXY_MODE="disable"
				UDP_PROXY_MODE="disable"
				echolog "  - 仪表盘临时路由模式覆写生效：[临时全局直连]（/tmp 内存态，所有透明转发暂走物理直连，可随时一键还原）"
			;;
		esac
		[ "${LOCALHOST_PROXY}" = 1 ] && {
			LOCALHOST_TCP_PROXY_MODE=$TCP_PROXY_MODE
			LOCALHOST_UDP_PROXY_MODE=$UDP_PROXY_MODE
		}
	fi
	if [ "$MODE_OVERRIDE_ACTIVE" != "direct" ] && [ "$ENABLED_DEFAULT_ACL" = "1" ] && [ "$(config_n_get $NODE protocol)" = "_shunt" ]; then
		SIMPLE_TRAFFIC_TAKEOVER=1
		USE_DIRECT_LIST=0
		USE_PROXY_LIST=0
		USE_BLOCK_LIST=0
		USE_GFW_LIST=0
		CHN_LIST=0
		TCP_PROXY_MODE="proxy"
		UDP_PROXY_MODE="proxy"
		[ "${LOCALHOST_PROXY}" = 1 ] && {
			LOCALHOST_TCP_PROXY_MODE="proxy"
			LOCALHOST_UDP_PROXY_MODE="proxy"
		}
		SIMPLE_DNS_PASSTHROUGH=1
		local _kb_res=$(lua -e "local s = require 'luci.kwall.util_simple_shunt'; local ok, r = s.check_kernel_bypass_safety('$NODE'); print((ok and '1|' or '0|') .. tostring(r or ''))" 2>/dev/null)
		local _kb_ok="${_kb_res%%|*}"
		local _kb_reason="${_kb_res#*|}"
		if [ "$_kb_ok" = "1" ]; then
			SIMPLE_KERNEL_BYPASS=1
			echolog "  - 大陆网段加速：已启用国内网段防火墙内核直通（免进代理核心，释放内核转发与软/硬卸载性能）"
		else
			case "$_kb_reason" in
				l7_rule:*)
					echolog "  - 大陆网段加速：检测到 L7 协议嗅探规则 [${_kb_reason#l7_rule:}]，已自动交由核心全量检测以保障规则生效"
				;;
				source_rule:*)
					echolog "  - 大陆网段加速：检测到按源设备代理规则 [${_kb_reason#source_rule:}] 未开启 FakeDNS，已自动交由核心全量分流"
				;;
			esac
		fi
	fi
	set_cache_var "SIMPLE_KERNEL_BYPASS" "$SIMPLE_KERNEL_BYPASS"
	if [ "$SIMPLE_DNS_PASSTHROUGH" = "1" ]; then
		set_cache_var "GLOBAL_DNS_BACKEND" "passthrough"
	else
		set_cache_var "GLOBAL_DNS_BACKEND" "chinadns-ng"
	fi
	FILTER_PROXY_IPV6=$(config_n_get @global[0] filter_proxy_ipv6 1)
	DNS_REDIRECT=$(config_n_get @global[0] dns_redirect 1)
	DNS_COOP_ENABLE=$(config_n_get @global[0] dns_coop_enable 0)
	DNS_COOP_PORT=$(config_n_get @global[0] dns_coop_port 1253)
	PROXY_ENGINE=$(config_n_get @global_forwarding[0] proxy_engine standard)
	local _tun_degraded=""
	if [ "$PROXY_ENGINE" = "tun_hybrid" ] || [ "$PROXY_ENGINE" = "tun_full" ]; then
		local _g_ntype=$(echo $(config_n_get "$NODE" type) | tr 'A-Z' 'a-z')
		local _g_can_sb=0
		if [ "$_g_ntype" = "sing-box" ] || { { [ "$_g_ntype" = "socks" ] || [ "$(config_get_type "$NODE")" = "socks" ]; } && [ "$DNS_MODE" = "sing-box" ]; }; then
			_g_can_sb=1
		fi
		if [ ! -c /dev/net/tun ] || [ -z "$SINGBOX_BIN" ] || [ "$SINGBOX_VER_OK" != "1" ] || { [ -n "$NODE" ] && [ "$_g_can_sb" != "1" ]; }; then
			if [ -n "$NODE" ] && [ "$ENABLED_DEFAULT_ACL" = "1" ]; then
				echolog "  * 透明代理引擎：当前主节点核心非 Sing-Box 或缺少 /dev/net/tun，自动回退至标准模式"
				if [ ! -c /dev/net/tun ]; then
					_tun_degraded="${PROXY_ENGINE}|missing_tun"
				else
					_tun_degraded="${PROXY_ENGINE}|non_singbox"
				fi
			fi
			PROXY_ENGINE="standard"
		elif [ "$PROXY_ENGINE" = "tun_full" ]; then
			TCP_PROXY_WAY="tproxy"
		fi
	fi
	set_cache_var "TUN_DEGRADED" "$_tun_degraded"
	set_cache_var "EFFECTIVE_PROXY_ENGINE" "$PROXY_ENGINE"
	set_cache_var "DNS_COOP_ENABLE" "$DNS_COOP_ENABLE"

	REDIRECT_LIST="socks sing-box"
	TPROXY_LIST="socks sing-box"

	NEXT_DNS_LISTEN_PORT=$(get_new_port 25353 tcp,udp)
	TUN_DNS="127.0.0.1#${NEXT_DNS_LISTEN_PORT}"
	DNS_CACHE=0
	DIRECT_DNS_QUERY_STRATEGY="UseIP"
	REMOTE_DNS_QUERY_STRATEGY="UseIP"
	[ "$FILTER_PROXY_IPV6" = "1" ] && REMOTE_DNS_QUERY_STRATEGY="UseIPv4"

	IPT_APPEND_DNS=${LOCAL_DNS}

	DNSMASQ_CONF_DIR=/tmp/dnsmasq.d
	DEFAULT_DNSMASQ_CFGID="$(uci -q show "dhcp.@dnsmasq[0]" | awk 'NR==1 {split($0, conf, /[.=]/); print conf[2]}')"
	if [ -f "/var/etc/dnsmasq.conf.$DEFAULT_DNSMASQ_CFGID" ]; then
		DNSMASQ_CONF_DIR="$(awk -F '=' '/^conf-dir=/ {sub(/,.*/, "", $2); print $2; exit}' "/var/etc/dnsmasq.conf.$DEFAULT_DNSMASQ_CFGID")"
		if [ -n "$DNSMASQ_CONF_DIR" ]; then
			DNSMASQ_CONF_DIR=${DNSMASQ_CONF_DIR%*/}
		else
			DNSMASQ_CONF_DIR="/tmp/dnsmasq.d"
		fi
	fi
	set_cache_var GLOBAL_DNSMASQ_CONF ${DNSMASQ_CONF_DIR}/dnsmasq-${CONFIG}.conf
	set_cache_var GLOBAL_DNSMASQ_CONF_PATH ${GLOBAL_ACL_PATH}/dnsmasq.d
}

get_local_dns() {
	RESOLVFILE=/tmp/resolv.conf.d/resolv.conf.auto
	[ -f "${RESOLVFILE}" ] && [ -s "${RESOLVFILE}" ] || RESOLVFILE=/tmp/resolv.conf.auto

	ISP_DNS=$(grep -Eo "$IPv4_REGEX" "$RESOLVFILE" 2>/dev/null | grep -Ev '^(0\.0\.0\.0|127\.0\.0\.1)$' | awk '!seen[$0]++')
	ISP_DNS6=$(grep -Eo "$IPv6_REGEX" "$RESOLVFILE" 2>/dev/null | awk -F% '{print $1}' | grep -Ev '^::1$|^::$' | awk '!seen[$0]++')

	DEFAULT_DNS=$(uci -q show dhcp.@dnsmasq[0] 2>/dev/null | grep "\.server=" | awk -F '=' '{print $2}' | sed "s/'//g" | tr ' ' '\n' | grep -v "\/" | awk 'NF { out = (out ? out "," $0 : $0) } END { printf "%s", out }')
	[ -z "${DEFAULT_DNS}" ] && [ -n "$ISP_DNS" ] && DEFAULT_DNS=$(printf '%s\n' "$ISP_DNS" | tr ' ' '\n' | awk 'NF { out = (out ? out "," $0 : $0) } END { printf "%s", out }')
	if is_returnhome_mode; then
		LOCAL_DNS="${DEFAULT_DNS:-1.1.1.1}"
	else
		LOCAL_DNS="${DEFAULT_DNS:-223.5.5.5}"
	fi
	LOCAL_DNS="${LOCAL_DNS%%,*}"
}

get_local_dns

arg1=$1
shift
fast_core_reload() {
	local _force_fr="${1:-0}"
	local _fr_t0="$(kwl_mono_ms)" _fr_t_gen=0 _fr_t_swap=0
	eval_cache_var
	[ "$(config_n_get @global[0] enabled 0)" = "1" ] || return 1
	[ "$ENABLED_DEFAULT_ACL" = "1" ] || return 1
	[ -n "$SINGBOX_BIN" ] && [ "$SINGBOX_VER_OK" = "1" ] || return 1
	busybox pgrep -af "${TMP_PATH}/bin/" 2>/dev/null | grep 'default' | grep -q 'global' || return 1

	local _need_cng=0 _cng_bin=""
	if [ "$GLOBAL_DNS_BACKEND" = "chinadns-ng" ]; then
		_need_cng=1
		_cng_bin="$(first_type chinadns-ng)"
		[ -n "$_cng_bin" ] || return 1
	fi

	KW_FR_FORCE="$_force_fr" lua -e "local api = require 'luci.kwall.api'; os.exit(api.prepare_fast_core_reload_files(nil, { force = (os.getenv('KW_FR_FORCE') == '1') }) and 0 or 1)" >/dev/null 2>&1 || return 1

	local _next_cfg="${GLOBAL_ACL_PATH}/global.json.next"
	local _test_log="${TMP_PATH}/fast_reload_test.log"
	local _fast_ov_bypassed=0
	if ! "$SINGBOX_BIN" check --disable-color -c "$_next_cfg" > "$_test_log" 2>&1; then
		if [ "$(config_n_get @global_singbox[0] custom_override_enable 0)" = "1" ]; then
			local _fov_err="$(head -n 2 "$_test_log" 2>/dev/null | tr '\r\n' ' ')"
			if KWALL_SKIP_JSON_OVERRIDE=1 KW_FR_FORCE="$_force_fr" lua -e "local api = require 'luci.kwall.api'; os.exit(api.prepare_fast_core_reload_files(nil, { force = (os.getenv('KW_FR_FORCE') == '1') }) and 0 or 1)" >/dev/null 2>&1 \
				&& "$SINGBOX_BIN" check --disable-color -c "$_next_cfg" > "$_test_log" 2>&1; then
				_fast_ov_bypassed=1
				printf '%s\n' "${_fov_err:-invalid override}" > "${TMP_PATH}/json_override_bypassed"
				echolog "  ! 自定义 JSON 覆写熔断保护：热重载检测到自定义 JSON 覆写校验失败（${_fov_err}），已自动跳过覆写层完成平滑热重载！"
				KW_OV_ERR="$_fov_err" lua -e "local api = require 'luci.kwall.api'; pcall(api.record_logbook_event, 'config.override_bypassed', 'warn', 'sing-box', 'Sing-Box 自定义 JSON 覆写校验未通过，已自动熔断跳过以保障网络零中断：' .. (os.getenv('KW_OV_ERR') or ''), false)" >/dev/null 2>&1
			fi
		fi
		if [ "$_fast_ov_bypassed" != "1" ]; then
			record_config_check_rejected "$_test_log" "Sing-Box check rejected new configuration"
			echolog "  ! 配置预检保护：新配置未通过 Sing-Box 语法校验，已拦截本次重载并继续保持当前正常运行的代理核心不断网！"
			cat "$_test_log" >> "${LOG_FILE}" 2>/dev/null
			rm -f "$_test_log" "$_next_cfg" "${GLOBAL_ACL_PATH}/global_gen_args.json.next" \
				"${GLOBAL_ACL_PATH}/chinadns_ng.conf.next" "${GLOBAL_ACL_PATH}/chinadns_gen_args.json.next"
			return 0
		fi
	fi
	[ "$_fast_ov_bypassed" = "0" ] && rm -f "${TMP_PATH}/json_override_bypassed" 2>/dev/null
	rm -f "$_test_log" "${TMP_PATH}/config_check_rejected" 2>/dev/null
	_fr_t_gen="$(kwl_mono_ms)"

	if [ "$NFT_READY" = "1" ] && [ "$(config_n_get @global_other[0] bypass_node 1)" != "0" ] && [ -x "$APP_PATH/nftables.sh" ]; then
		"$APP_PATH/nftables.sh" filter_direct_node_list >/dev/null 2>&1
		local _new_gn="$(config_n_get @global[0] node)"
		if [ -n "$_new_gn" ]; then
			local _nh="$(config_n_get "$_new_gn" address)"
			local _ndh="$(config_n_get "$_new_gn" download_address)"
			if [ -n "$_nh" ] || [ -n "$_ndh" ]; then
				"$APP_PATH/nftables.sh" filter_vps_addr $_nh $_ndh >/dev/null 2>&1
			fi
		fi
	fi

	local _sb_log="/dev/null" _cng_log="/dev/null"
	{ [ "$(config_n_get @global[0] log_node 1)" = "1" ] || [ -f "${TMP_PATH2}/trace_session.json" ] || [ -f "${TMP_PATH}/trace_session.json" ]; } && _sb_log="${GLOBAL_ACL_PATH}/global.log"
	[ "$(config_n_get @global[0] log_chinadns_ng 0)" = "1" ] && _cng_log="${GLOBAL_ACL_PATH}/chinadns_ng.log"

	mkdir -p "$LOCK_PATH" 2>/dev/null
	local _use_procd_hot=0
	if [ -f "${PROCD_STAGE_DIR}/sing-box_global.cmd" ] && command -v ubus >/dev/null 2>&1 && ubus list service >/dev/null 2>&1; then
		_use_procd_hot=1
	fi
	if ! (
		command exec 8>"${LOCK_PATH}/${CONFIG}_dnsmasq_sync.lock" || exit 1
		flock -x 8 || exit 1

		mv -f "$_next_cfg" "${GLOBAL_ACL_PATH}/global.json" || exit 1
		[ -f "${GLOBAL_ACL_PATH}/global_gen_args.json.next" ] && mv -f "${GLOBAL_ACL_PATH}/global_gen_args.json.next" "${GLOBAL_ACL_PATH}/global_gen_args.json"
		if [ "$_need_cng" = "1" ]; then
			mv -f "${GLOBAL_ACL_PATH}/chinadns_ng.conf.next" "${GLOBAL_ACL_PATH}/chinadns_ng.conf" || exit 1
			[ -f "${GLOBAL_ACL_PATH}/chinadns_gen_args.json.next" ] && mv -f "${GLOBAL_ACL_PATH}/chinadns_gen_args.json.next" "${GLOBAL_ACL_PATH}/chinadns_gen_args.json"
		fi

		rm -f "${TMP_PATH}/procd_sb_respawn.state" 2>/dev/null
		if [ "$_use_procd_hot" = "1" ]; then
			KWALL_PROCD_STAGE=1 ln_run "$SINGBOX_BIN" "sing-box" "${_sb_log}" run --disable-color -c "${GLOBAL_ACL_PATH}/global.json" || exit 1
			if [ "$_need_cng" = "1" ]; then
				KWALL_PROCD_STAGE=1 ln_run "$_cng_bin" "chinadns_ng" "${_cng_log}" -C "${GLOBAL_ACL_PATH}/chinadns_ng.conf" || exit 1
			fi
			/etc/init.d/${CONFIG} procd_hot_sync 8>&- >/dev/null 2>&1 || exit 1
			exit 0
		fi

		_old_pids=""
		for _ep in $(busybox pgrep -f "${GLOBAL_ACL_PATH}/global\.json" 2>/dev/null); do
			case " ${_old_pids} " in *" ${_ep} "*) ;; *) _old_pids="${_old_pids} ${_ep}" ;; esac
		done
		if [ "$_need_cng" = "1" ]; then
			for _ep in $(busybox pgrep -f "${GLOBAL_ACL_PATH}/chinadns_ng\.conf" 2>/dev/null); do
				case " ${_old_pids} " in *" ${_ep} "*) ;; *) _old_pids="${_old_pids} ${_ep}" ;; esac
			done
		fi
		for _op in $_old_pids; do
			kill -TERM "$_op" 2>/dev/null
		done
		_kw=0
		while [ "$_kw" -lt 12 ]; do
			_alive=0
			for _op in $_old_pids; do
				if kill -0 "$_op" 2>/dev/null; then
					_alive=1
					break
				fi
			done
			[ "$_alive" = "0" ] && break
			lua -e 'require("nixio").nanosleep(0, 35000000)' 2>/dev/null || sleep 1
			_kw=$((_kw + 1))
		done
		for _op in $_old_pids; do
			kill -0 "$_op" 2>/dev/null && kill -9 "$_op" 2>/dev/null
		done

		ln_run "$SINGBOX_BIN" "sing-box" "${_sb_log}" run --disable-color -c "${GLOBAL_ACL_PATH}/global.json" || exit 1
		if [ "$_need_cng" = "1" ]; then
			ln_run "$_cng_bin" "chinadns_ng" "${_cng_log}" -C "${GLOBAL_ACL_PATH}/chinadns_ng.conf" || exit 1
		fi
		exit 0
	); then
		rm -f "${GLOBAL_ACL_PATH}/global.json.next" "${GLOBAL_ACL_PATH}/global_gen_args.json.next" \
			"${GLOBAL_ACL_PATH}/chinadns_ng.conf.next" "${GLOBAL_ACL_PATH}/chinadns_gen_args.json.next"
		return 1
	fi

	local _act_tun="$(get_cache_var "ACTIVE_TUN_MODE")"
	if [ -n "$_act_tun" ]; then
		local _tw=0
		while [ "$_tw" -lt 25 ] && ! ip link show kwl-tun >/dev/null 2>&1; do
			lua -e 'require("nixio").nanosleep(0, 45000000)' 2>/dev/null || sleep 1
			_tw=$((_tw + 1))
		done
		if ! ip link show kwl-tun >/dev/null 2>&1; then
			echolog "极速热重载：等待 kwl-tun 虚拟网卡就绪超时，自动回退至完整重启..."
			return 1
		fi
		ip link set kwl-tun up 2>/dev/null
		sysctl -w net.ipv4.conf.kwl-tun.rp_filter=0 >/dev/null 2>&1
		ip route replace blackhole default table 106 metric 65535 2>/dev/null
		ip route replace default dev kwl-tun table 106 2>/dev/null
		ip rule del fwmark 0x4b000032/0xff0000ff table 106 2>/dev/null
		ip rule del fwmark 0x4b005732 table 106 2>/dev/null
		ip rule add fwmark 0x4b000032/0xff0000ff table 106 pref 106 2>/dev/null
		if [ "$(config_n_get @global_forwarding[0] ipv6_tproxy 0)" = "1" ]; then
			sysctl -w net.ipv6.conf.kwl-tun.disable_ipv6=0 >/dev/null 2>&1
			ip -6 route replace blackhole default table 106 metric 65535 2>/dev/null
			ip -6 route replace default dev kwl-tun table 106 2>/dev/null
			ip -6 rule del fwmark 0x4b000032/0xff0000ff table 106 2>/dev/null
			ip -6 rule del fwmark 0x4b005732 table 106 2>/dev/null
			ip -6 rule add fwmark 0x4b000032/0xff0000ff table 106 pref 106 2>/dev/null
		fi
	fi

	local _rw=0 _cport="$(get_cache_var "CLASH_API_PORT")"
	while [ "$_rw" -lt 8 ]; do
		if busybox pgrep -af "${TMP_PATH}/bin/" 2>/dev/null | grep 'default' | grep -q 'global'; then
			if [ -z "$_cport" ] || [ "$(check_port_exists "$_cport" tcp)" != "0" ]; then
				break
			fi
		fi
		lua -e 'require("nixio").nanosleep(0, 35000000)' 2>/dev/null || break
		_rw=$((_rw + 1))
	done

	if [ "$NFT_READY" = "1" ]; then
		local _dset
		for _dset in kwl_shunt kwl_gfw kwl_chn kwl_black kwl_white kwl_block \
			kwl_shunt6 kwl_gfw6 kwl_chn6 kwl_black6 kwl_white6 kwl_block6; do
			nft "flush set inet kwall ${_dset}" 2>/dev/null
		done
	fi
	killall -HUP dnsmasq 2>/dev/null

	if ! { [ "$(get_cache_var "FAILOVER_ACTIVE")" = "1" ] && [ "$(get_cache_var "FAILOVER_TARGET")" = "global" ] && [ "$(get_cache_var "ACL_GLOBAL_node")" = "socks_failover" ]; }; then
		local _live_gn="$(config_n_get @global[0] node)"
		if [ -n "$_live_gn" ]; then
			set_cache_var "ACL_GLOBAL_node" "$_live_gn"
			if [ -s "${TMP_PATH}/nft_runtime.env" ]; then
				awk -v qn="NODE=$(shell_quote "$_live_gn")" 'index($0, "NODE=") == 1 { print qn; next } { print $0 }' "${TMP_PATH}/nft_runtime.env" > "${TMP_PATH}/nft_runtime.env.tmp.$$" 2>/dev/null \
					&& mv -f "${TMP_PATH}/nft_runtime.env.tmp.$$" "${TMP_PATH}/nft_runtime.env" 2>/dev/null || rm -f "${TMP_PATH}/nft_runtime.env.tmp.$$" 2>/dev/null
			fi
		fi
	fi
	rm -f "${TMP_PATH}/unlock_cache.json" "${TMP_PATH}/core_emergency_fallback" "${TMP_PATH}/procd_sb_respawn.state" 2>/dev/null
	_fr_t_swap="$(kwl_mono_ms)"
	lua -e "local api = require 'luci.kwall.api'; pcall(api.save_hot_reload_snapshot, 'fast_core')" >/dev/null 2>&1
	if [ "$_fr_t0" -gt 0 ] 2>/dev/null && [ "$_fr_t_swap" -ge "$_fr_t0" ] 2>/dev/null; then
		echolog "⚡ 核心极速热重载完成（总计 $((_fr_t_swap - _fr_t0))ms：配置预检 $((_fr_t_gen - _fr_t0))ms · 进程热切与缓存刷新 $((_fr_t_swap - _fr_t_gen))ms）：防火墙与本地网络零中断。"
	else
		echolog "⚡ 核心极速热重载完成：防火墙与本地网络零中断，新分流规则与 DNS/FakeIP 缓存已即时刷新生效。"
	fi
	return 0
}

preflight_check_global() {
	eval_cache_var
	[ "$(config_n_get @global[0] enabled 0)" = "1" ] || return 0
	busybox pgrep -af "${TMP_PATH}/bin/" 2>/dev/null | grep 'default' | grep -q 'global' || return 0
	local _pf_cfg="${TMP_PATH}/preflight_global_$$.json"
	local _pf_log="${TMP_PATH}/preflight_global_$$.log"
	KWALL_PF_OUT="$_pf_cfg" lua -e '
		local api = require "luci.kwall.api"
		os.exit(api.prepare_preflight_check_file(os.getenv("KWALL_PF_OUT") or "") or 0)
	' >"$_pf_log" 2>&1
	local _pf_rc=$?
	if [ "$_pf_rc" = "0" ]; then
		rm -f "$_pf_cfg" "$_pf_log" 2>/dev/null
		return 0
	fi
	if [ "$_pf_rc" = "2" ]; then
		record_config_check_rejected "$_pf_log" "Selected global outbound node is missing or empty"
		echolog "  ! 配置预检保护：新配置未选择有效主节点，已拦截本次重启并继续保持当前正常运行的代理核心不断网！"
		rm -f "$_pf_cfg" "$_pf_log" 2>/dev/null
		return 1
	fi
	if [ "$_pf_rc" = "3" ]; then
		record_config_check_rejected "$_pf_log" "Failed to generate Sing-Box configuration"
		echolog "  ! 配置预检保护：新 Sing-Box 配置生成失败，已拦截本次重启并继续保持当前正常运行的代理核心不断网！"
		rm -f "$_pf_cfg" "$_pf_log" 2>/dev/null
		return 1
	fi
	if [ "$_pf_rc" = "1" ] && [ -n "$SINGBOX_BIN" ] && [ -x "$SINGBOX_BIN" ]; then
		if ! "$SINGBOX_BIN" check --disable-color -c "$_pf_cfg" > "$_pf_log" 2>&1; then
			local _pf_bypass_ok=0
			if [ "$(config_n_get @global_singbox[0] custom_override_enable 0)" = "1" ]; then
				KWALL_SKIP_JSON_OVERRIDE=1 KWALL_PF_OUT="$_pf_cfg" lua -e '
					local api = require "luci.kwall.api"
					os.exit(api.prepare_preflight_check_file(os.getenv("KWALL_PF_OUT") or "") or 0)
				' >/dev/null 2>&1
				if [ "$?" = "1" ] && "$SINGBOX_BIN" check --disable-color -c "$_pf_cfg" >/dev/null 2>&1; then
					_pf_bypass_ok=1
				fi
			fi
			if [ "$_pf_bypass_ok" != "1" ]; then
				record_config_check_rejected "$_pf_log" "Sing-Box check rejected new configuration"
				echolog "  ! 配置预检保护：新配置未通过 Sing-Box 语法校验，已拦截本次重启并继续保持当前正常运行的代理核心不断网！"
				cat "$_pf_log" >> "${LOG_FILE}" 2>/dev/null
				rm -f "$_pf_cfg" "$_pf_log" 2>/dev/null
				return 1
			fi
		fi
	fi
	rm -f "$_pf_cfg" "$_pf_log" 2>/dev/null
	return 0
}

try_hot_reload() {
	if lua -e "local api = require 'luci.kwall.api'; os.exit(api.try_clash_api_hot_reload() and 0 or 1)" >/dev/null 2>&1; then
		return 0
	fi
	fast_core_reload
}

case $arg1 in
run_socks)
	run_socks "$@"
	;;
fast_core_reload)
	fast_core_reload "$@"
	exit $?
	;;
try_hot_reload)
	try_hot_reload
	exit $?
	;;
preflight_check_global)
	preflight_check_global
	exit $?
	;;
socks_node_switch)
	socks_node_switch "$@"
	;;
start_crontab)
	ENABLED=$(config_n_get @global[0] enabled 0)
	SOCKS_ENABLED=$(config_n_get @global[0] socks_enabled 0)
	ENABLED_DEFAULT_ACL=$(get_cache_var "ENABLED_DEFAULT_ACL")
	start_crontab "$@"
	;;
prepare_daemons)
	KWALL_PROCD_STAGE=1 start "$@"
	exit $?
	;;
finalize_start)
	finalize_start "$@"
	exit $?
	;;
check_emergency_fallback)
	check_emergency_fallback
	exit 0
	;;
housekeep)
	housekeep_ram_logs
	exit 0
	;;
start)
	start "$@"
	;;
stop)
	stop "$@"
	;;
esac
