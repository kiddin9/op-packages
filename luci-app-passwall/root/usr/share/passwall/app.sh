#!/bin/sh
# Copyright (C) 2018-2020 L-WRT Team
# Copyright (C) 2021-2025 xiaorouji
# Copyright (C) 2026 Openwrt-Passwall Organization

. /lib/functions.sh
. /lib/functions/service.sh
. /usr/share/libubox/jshn.sh

. /usr/share/passwall/utils.sh
GLOBAL_ACL_PATH=${TMP_ACL_PATH}/default
LUA_UTIL_PATH=/usr/lib/lua/luci/passwall
UTIL_SINGBOX=$LUA_UTIL_PATH/util_sing-box.lua
UTIL_SS=$LUA_UTIL_PATH/util_shadowsocks.lua
UTIL_XRAY=$LUA_UTIL_PATH/util_xray.lua
UTIL_NAIVE=$LUA_UTIL_PATH/util_naiveproxy.lua
UTIL_HYSTERIA2=$LUA_UTIL_PATH/util_hysteria2.lua
SINGBOX_MIN_VER="1.14.0"
SINGBOX_BIN=$(first_type $(config_n_get @global_app[0] sing_box_file) sing-box)
XRAY_BIN=$(first_type $(config_n_get @global_app[0] xray_file) xray)
SINGBOX_VER=""
SINGBOX_VER_OK=0
if [ -n "$SINGBOX_BIN" ]; then
	_sb_chk=$(lua -e "local api = require 'luci.passwall.api'; local ok, v = api.check_singbox_version(); print((ok and '1|' or '0|') .. tostring(v or ''))" 2>/dev/null)
	[ "${_sb_chk%%|*}" = "1" ] && SINGBOX_VER_OK=1
	SINGBOX_VER="${_sb_chk#*|}"
	unset _sb_chk
fi

check_run_environment() {
	if [ -n "$SINGBOX_BIN" ] && [ "$SINGBOX_VER_OK" != "1" ]; then
		echolog "错误：检测到当前 Sing-Box 版本 (${SINGBOX_VER:-未知}) 低于最低支持基线 ${SINGBOX_MIN_VER}+，所有 Sing-Box 相关功能将报错并拒绝启动！请升级 Sing-Box 核心。"
	fi
	local dnsmasq_info=$(dnsmasq -v 2>/dev/null)
	local dnsmasq_ver=$(echo "$dnsmasq_info" | sed -n '1s/.*version \([0-9.]*\).*/\1/p')
	local has_ipt=0; { command -v iptables-legacy || command -v iptables; } >/dev/null && has_ipt=1
	local has_ipset=$(command -v ipset >/dev/null && echo 1 || echo 0)
	local has_fw4=$(command -v fw4 >/dev/null && echo 1 || echo 0)
	local has_nft=$(command -v nft >/dev/null && echo 1 || echo 0)
	if [ "$has_fw4" -eq 1 ] && [ "$has_nft" -eq 1 ]; then
		USE_TABLES="nftables"
	elif [ "$has_ipset" -eq 1 ] && [ "$has_ipt" -eq 1 ]; then
		USE_TABLES="iptables"
	fi

	if [ -n "$USE_TABLES" ]; then
		local dep_list
		local file_path="/usr/lib/opkg/info"
		local file_ext=".control"
		[ -d "/lib/apk/packages" ] && { file_path="/lib/apk/packages"; file_ext=".list"; }

		if [ "$USE_TABLES" = "iptables" ]; then
			dep_list="iptables-mod-tproxy iptables-mod-socket iptables-mod-iprange iptables-mod-conntrack-extra iptables-mod-extra kmod-ipt-nat"
		else
			dep_list="kmod-nft-socket kmod-nft-tproxy kmod-nft-nat kmod-nf-reject kmod-nf-reject6"
			nftflag=1
			local v_num=$(echo "$dnsmasq_ver" | tr -cd '0-9')
			if [ "${v_num:-0}" -lt 292 ]; then
				echolog "提示：Dnsmasq ($dnsmasq_ver) 低于 2.92，建议升级以增强稳定性。"
			fi
		fi
		local pkg
		for pkg in $dep_list; do
			if [ ! -s "${file_path}/${pkg}${file_ext}" ]; then
				echolog "警告：${USE_TABLES} 透明代理缺失基础依赖 ${pkg}！"
			fi
		done
	else
		echolog "警告：不满足任何透明代理系统环境。(has_fw4:$has_fw4/has_nft:$has_nft/has_ipt:$has_ipt/has_ipset:$has_ipset)"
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
	elif [ -n "${XRAY_BIN}" ]; then
		_bin="${XRAY_BIN}"
		_util="${UTIL_XRAY}"
		_name="xray"
	elif [ -n "${SINGBOX_BIN}" ]; then
		echolog "  - 错误：当前 Sing-Box 版本 (${SINGBOX_VER:-未知}) 低于最低支持基线 ${SINGBOX_MIN_VER}+，无法启动透明代理桥接 (${flag})！"
		return 1
	else
		echolog "  - 缺少 Sing-Box 或 Xray 核心，无法启动透明代理桥接 (${flag})！"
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
	ln_run "${_bin}" "${_name}_r2s_${flag}" "${log_file}" run -c "${_cfg}"
}

sanitize_doh_val() {
	printf '%s' "$1" | tr -d ' \t\r\n;\047"`$\\&|<>()'
}

resolve_effective_doh() {
	local raw=$(sanitize_doh_val "$1")
	local is_rh="${2:-0}"
	local proto="${3:-doh}"
	if [ "$is_rh" = "1" ]; then
		case "$raw" in
			""|*1.1.1.*|*1.0.0.*|*cloudflare*|*8.8.*|*dns.google*|*9.9.9.9*|*149.112.*|*quad9*|*208.67.*|*146.112.*|*opendns*|*adguard*|*controld*|*libredns*|*mullvad*)
				raw="https://223.5.5.5/dns-query"
			;;
		esac
		if [ "$proto" = "http3" ]; then
			case "$raw" in
				*1.12.12.12*|*120.53.53.53*|*doh.pub*|*dot.pub*|*360.cn*|*101.226.*)
					raw="https://223.5.5.5/dns-query"
				;;
			esac
		fi
	else
		case "$raw" in
			""|*223.5.5.5*|*223.6.6.6*|*alidns*|*1.12.12.12*|*120.53.53.53*|*doh.pub*|*dot.pub*|*360.cn*|*101.226.*)
				raw="https://1.1.1.1/dns-query"
			;;
		esac
		if [ "$proto" = "http3" ]; then
			case "$raw" in
				*9.9.9.9*|*149.112.*|*quad9*|*208.67.*|*146.112.*|*opendns*|*libredns*)
					raw="https://1.1.1.1/dns-query"
				;;
			esac
		fi
	fi
	printf '%s' "$raw"
}

resolve_effective_dot_doq() {
	local raw=$(sanitize_dns_endpoint "$1")
	local is_rh="${2:-0}"
	local proto="${3:-tls}"
	local low=$(printf '%s' "$raw" | tr 'A-Z' 'a-z')
	local host="${low%%,*}"
	host="${host%%[:#]*}"
	if [ "$is_rh" = "1" ]; then
		case "$host" in
			""|1.1.1.*|1.0.0.*|*cloudflare*|one.one.one.one|8.8.*|*dns.google*|9.9.9.9|149.112.*|*quad9*|208.67.*|146.112.*|*opendns*|94.140.*|*adguard*|76.76.*|*controld*|*libredns*|*mullvad*|119.29.*|119.28.*|114.114.*|180.184.*)
				raw="dns.alidns.com,223.5.5.5"
			;;
		esac
		if [ "$proto" = "quic" ]; then
			host=$(printf '%s' "${raw%%,*}" | tr 'A-Z' 'a-z')
			host="${host%%[:#]*}"
			case "$host" in
				1.12.12.12|120.53.53.53|dot.pub|doh.pub|dot.360.cn|doh.360.cn|101.226.*)
					raw="dns.alidns.com,223.5.5.5"
				;;
				223.5.5.5) raw="dns.alidns.com,223.5.5.5" ;;
				223.6.6.6) raw="dns.alidns.com,223.6.6.6" ;;
			esac
		fi
	else
		case "$host" in
			""|223.5.5.5|223.6.6.6|*alidns*|1.12.12.12|120.53.53.53|dot.pub|doh.pub|119.29.*|119.28.*|114.114.*|180.184.*|*360.cn*|101.226.*)
				if [ "$proto" = "quic" ]; then
					raw="dns.adguard-dns.com,94.140.14.14"
				else
					raw="1.1.1.1"
				fi
			;;
		esac
		if [ "$proto" = "quic" ]; then
			host=$(printf '%s' "${raw%%,*}" | tr 'A-Z' 'a-z')
			host="${host%%[:#]*}"
			case "$host" in
				1.1.1.*|1.0.0.*|*cloudflare*|one.one.one.one|8.8.*|*dns.google*|9.9.9.9|149.112.*|*quad9*|208.67.*|146.112.*|*opendns*|*libredns*)
					raw="dns.adguard-dns.com,94.140.14.14"
				;;
				94.140.14.14) raw="dns.adguard-dns.com,94.140.14.14" ;;
				94.140.14.140) raw="unfiltered.adguard-dns.com,94.140.14.140" ;;
				76.76.2.11) raw="p0.freedns.controld.com,76.76.2.11" ;;
			esac
		else
			host=$(printf '%s' "${raw%%,*}" | tr 'A-Z' 'a-z')
			host="${host%%[:#]*}"
			case "$host" in
				208.67.222.222|208.67.220.220) raw="dns.opendns.com,${host}" ;;
				94.140.14.14) raw="dns.adguard-dns.com,94.140.14.14" ;;
				94.140.14.140) raw="unfiltered.adguard-dns.com,94.140.14.140" ;;
			esac
		fi
	fi
	printf '%s' "$raw"
}

run_singbox() {
	local flag type node redir_port tcp_proxy_way socks_address socks_port socks_username socks_password http_address http_port http_username http_password
	local dns_listen_port direct_dns_listen_port direct_dns_query_strategy direct_dns_port direct_dns_udp_server direct_dns_tcp_server direct_dns_doh direct_dns_http3 bootstrap_dns_server remote_dns_protocol remote_dns_udp_server remote_dns_tcp_server remote_dns_doh remote_dns_client_ip remote_fakedns remote_dns_query_strategy remote_rewrite_ttl dns_cache dns_socks_address dns_socks_port
	local loglevel log_file config_file server_host server_port no_run use_proxy_list use_gfw_list chn_list tcp_proxy_drop_ports udp_proxy_drop_ports run_in_global tun_mode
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
	[ -n "$tcp_proxy_drop_ports" ] && json_add_string "tcp_proxy_drop_ports" "$tcp_proxy_drop_ports"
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

	local test_log_file=$log_file
	local status=0
	[ "$test_log_file" = "/dev/null" ] && test_log_file="${TMP_PATH}/${config_file##*/}_test.log"
	[ -n "$run_in_global" ] && {
		$SINGBOX_BIN check -c "$config_file" > $test_log_file 2>&1; status=$?
	}
	if [ "${status}" = 0 ]; then
		ln_run "$SINGBOX_BIN" "sing-box" "${log_file}" run -c "$config_file"
	else
		echolog "Sing-Box 配置文件 $config_file 校验有误，进程启动失败，错误信息："
		cat ${test_log_file} >> ${LOG_FILE}
		[ "$test_log_file" != "$log_file" ] && rm -f "${test_log_file}"
		return 1
	fi
	[ "$test_log_file" != "$log_file" ] && rm -f "${test_log_file}"
}

run_xray() {
	local flag type node redir_port tcp_proxy_way socks_address socks_port socks_username socks_password http_address http_port http_username http_password
	local dns_listen_port direct_dns_listen_port direct_dns_query_strategy direct_dns_port direct_dns_udp_server direct_dns_tcp_server direct_dns_doh bootstrap_dns_server remote_dns_protocol remote_dns_udp_server remote_dns_tcp_server remote_dns_doh remote_dns_client_ip remote_fakedns remote_dns_query_strategy dns_cache dns_socks_address dns_socks_port
	local loglevel log_file config_file server_host server_port no_run use_proxy_list use_gfw_list chn_list tcp_proxy_drop_ports udp_proxy_drop_ports run_in_global
	eval_set_val "$@"
	[ -z "$type" ] && {
		type=$(echo $(config_n_get $node type) | tr 'A-Z' 'a-z')
		[ "$type" != "xray" ] && [ -n "$XRAY_BIN" ] && type="xray"
	}
	[ -z "$type" ] && return 1
	json_init
	[ -n "$log_file" ] || log_file="/dev/null"
	[ -z "$loglevel" ] && loglevel=$(config_n_get @global[0] loglevel "warning")
	[ -n "$flag" ] && json_add_string "flag" "$flag"
	[ -n "$node" ] && json_add_string "node" "$node"
	[ -n "$use_proxy_list" ] && json_add_string "use_proxy_list" "$use_proxy_list"
	[ -n "$use_gfw_list" ] && json_add_string "use_gfw_list" "$use_gfw_list"
	[ -n "$chn_list" ] && json_add_string "chn_list" "$chn_list"
	[ -n "$tcp_proxy_drop_ports" ] && json_add_string "tcp_proxy_drop_ports" "$tcp_proxy_drop_ports"
	[ -n "$udp_proxy_drop_ports" ] && json_add_string "udp_proxy_drop_ports" "$udp_proxy_drop_ports"
	[ -n "$server_host" ] && json_add_string "server_host" "$server_host"
	[ -n "$server_port" ] && json_add_string "server_port" "$server_port"
	[ -n "$redir_port" ] && json_add_string "redir_port" "$redir_port"
	[ -n "$tcp_proxy_way" ] && json_add_string "tcp_proxy_way" "$tcp_proxy_way"
	[ -z "$socks_username" ] && [ -n "$PW_IN_USER" ] && socks_username="$PW_IN_USER"
	[ -z "$socks_password" ] && [ -n "$PW_IN_PASS" ] && socks_password="$PW_IN_PASS"
	[ -z "$http_username" ] && [ -n "$socks_username" ] && http_username="$socks_username"
	[ -z "$http_password" ] && [ -n "$socks_password" ] && http_password="$socks_password"
	[ -n "$socks_address" ] && json_add_string "local_socks_address" "$socks_address"
	[ -n "$socks_port" ] && json_add_string "local_socks_port" "$socks_port"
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

	if [ -n "$direct_dns_doh" ]; then
		json_add_string "direct_dns_doh" "$direct_dns_doh"
		[ -n "$bootstrap_dns_server" ] && json_add_string "bootstrap_dns_server" "$bootstrap_dns_server"
		if [ -z "$no_run" ] && ! is_returnhome_mode; then
			local _xr_decs=$(get_cache_var "ACTIVE_DIRECT_ECS24")
			[ -z "$_xr_decs" ] && _xr_decs=$(get_public_wan_ecs24)
			[ -n "$_xr_decs" ] && {
				set_cache_var "ACTIVE_DIRECT_ECS24" "$_xr_decs"
				json_add_string "direct_dns_client_ip" "$_xr_decs"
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
	[ -n "$remote_dns_client_ip" ] && json_add_string "remote_dns_client_ip" "${remote_dns_client_ip}"
	[ "$remote_fakedns" = "1" ] && json_add_string "remote_dns_fake" "1"
	[ -n "$dns_cache" ] && json_add_string "dns_cache" "${dns_cache}"

	case "$remote_dns_protocol" in
		udp)
			local _dns_address=$(echo "$remote_dns_udp_server" | awk -F '#' '{print $1}')
			local _dns_port=$(echo "$remote_dns_udp_server" | awk -F '#' '{print ($2 ? $2 : 53)}')
			json_add_string "remote_dns_udp_server" "$_dns_address"
			json_add_string "remote_dns_udp_port" "$_dns_port"
		;;
		tcp)
			local _dns_address=$(echo "$remote_dns_tcp_server" | awk -F '#' '{print $1}')
			local _dns_port=$(echo "$remote_dns_tcp_server" | awk -F '#' '{print ($2 ? $2 : 53)}')
			json_add_string "remote_dns_tcp_server" "$_dns_address"
			json_add_string "remote_dns_tcp_port" "$_dns_port"
		;;
		doh)
			json_add_string "remote_dns_doh" "${remote_dns_doh}"
		;;
	esac

	json_add_string "loglevel" "$loglevel"
	[ -n "$no_run" ] && json_add_string "no_run" "1"
	[ -n "$run_in_global" ] && json_add_string "run_in_global" "1"
	local _json_arg="$(json_dump)"
	lua $UTIL_XRAY gen_config "${_json_arg}" > "$config_file"
	local _gen_rc=$?
	if [ "$_gen_rc" != "0" ] || [ ! -s "$config_file" ]; then
		rm -f "$config_file"
		[ -z "$no_run" ] && echolog "错误：Xray 配置文件 $config_file 生成失败，进程已终止启动！"
		return 1
	fi
	[ -n "$no_run" ] && return 0

	local test_log_file=$log_file
	local status=0
	[ "$test_log_file" = "/dev/null" ] && test_log_file="${TMP_PATH}/${config_file##*/}_test.log"
	[ -n "$run_in_global" ] && {
		$XRAY_BIN run -test -c "$config_file" > $test_log_file 2>&1; status=$?
	}
	if [ "${status}" = 0 ]; then
		ln_run "$XRAY_BIN" "xray" "${log_file}" run -c "$config_file"
	else
		echolog "Xray 配置文件 $config_file 校验有误，进程启动失败，错误信息："
		cat ${test_log_file} >> ${LOG_FILE}
		[ "$test_log_file" != "$log_file" ] && rm -f "${test_log_file}"
		return 1
	fi
	[ "$test_log_file" != "$log_file" ] && rm -f "${test_log_file}"
}

run_chinadns_ng() {
	local _flag _listen_port _dns_local _dns_trust _no_ipv6_trust _use_direct_list _use_proxy_list _use_block_list _gfwlist _chnlist _default_mode _default_tag _no_logic_log _node _filter_https _log _returnhome
	local _extra_param=""
	eval_set_val "$@"

	local _CONF_FILE=$TMP_ACL_PATH/$_flag/chinadns_ng.conf
	local _LOG_FILE="/dev/null"
	[ "${_log}" = "1" ] && _LOG_FILE=$TMP_ACL_PATH/$_flag/chinadns_ng.log

	_extra_param="-FLAG ${_flag} -NODE ${_node} -LISTEN_PORT ${_listen_port} -DNS_LOCAL ${_dns_local} -DNS_TRUST ${_dns_trust}"
	_extra_param="${_extra_param} -USE_DIRECT_LIST ${_use_direct_list} -USE_PROXY_LIST ${_use_proxy_list} -USE_BLOCK_LIST ${_use_block_list}"
	_extra_param="${_extra_param} -GFWLIST ${_gfwlist} -CHNLIST ${_chnlist} -NO_IPV6_TRUST ${_no_ipv6_trust} -DEFAULT_MODE ${_default_mode}"
	_extra_param="${_extra_param} -DEFAULT_TAG ${_default_tag} -NFTFLAG ${nftflag} -NO_LOGIC_LOG ${_no_logic_log}"
	_extra_param="${_extra_param} -FILTER_HTTPS ${_filter_https} -LOG_FILE ${_LOG_FILE}"
	[ -n "${_returnhome}" ] && _extra_param="${_extra_param} -RETURNHOME ${_returnhome}"

	lua $APP_PATH/helper_chinadns_add.lua ${_extra_param} > ${_CONF_FILE}
	ln_run "$(first_type chinadns-ng)" chinadns-ng "${_LOG_FILE}" -C ${_CONF_FILE}
}

run_socks() {
	local flag node bind socks_port config_file http_port http_config_file relay_port log_file no_run loglevel
	eval_set_val "$@"
	[ -n "$config_file" ] && [ -z "$(echo ${config_file} | grep $TMP_PATH)" ] && config_file=$TMP_PATH/$config_file
	[ -n "$http_port" ] || http_port=0
	[ -n "$http_config_file" ] && [ -z "$(echo ${http_config_file} | grep $TMP_PATH)" ] && http_config_file=$TMP_PATH/$http_config_file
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
		if [ "$_ed_acl" = "1" ] && { [ -n "${SINGBOX_BIN}" ] || [ -n "${XRAY_BIN}" ]; }; then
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

	if [ "$type" = "sing-box" ] || [ "$type" = "xray" ]; then
		local protocol=$(config_n_get $node protocol)
		if [ "$protocol" = "_balancing" ] || [ "$protocol" = "_shunt" ] || [ "$protocol" = "_iface" ] || [ "$protocol" = "_urltest" ]; then
			unset error_msg
		fi
	fi

	if [ -n "${error_msg}" ] && { [ -n "$(config_n_get $node hysteria_hop)" ] || [ -n "$(config_n_get $node hysteria2_hop)" ] || [ "$(config_n_get $node hysteria2_realms)" = "1" ]; }; then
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
		elif [ -n "${XRAY_BIN}" ]; then
			type="xray"
			local bin="${XRAY_BIN}"
			local util="${UTIL_XRAY}"
		elif [ -n "${SINGBOX_BIN}" ]; then
			[ -z "$no_run" ] && echolog "错误：当前 Sing-Box 版本 (${SINGBOX_VER:-未知}) 低于最低支持基线 ${SINGBOX_MIN_VER}+，无法启动 Socks 桥接 (${flag})！"
			return 1
		fi
		[ -n "${bin}" ] && [ -n "${util}" ] && {
			lua ${util} gen_proto_config "$(json_dump)" > $config_file
			[ -n "$no_run" ] || ln_run "$bin" $type $log_file run -c "$config_file"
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
		PW_IN_MIXED="$_in_mixed" PW_IN_USER="$_in_user" PW_IN_PASS="$_in_pass" 			run_singbox flag=$flag node=$node socks_address=$bind socks_port=$socks_port config_file=$config_file log_file=$log_file loglevel=$loglevel ${_args}
	;;
	xray)
		local _args=""
		[ "$http_port" != "0" ] && {
			http_flag=1
			config_file="${config_file%%.*}+http${config_file#${config_file%%.*}}"
			_args="http_address=$bind http_port=$http_port"
		}
		[ -n "$relay_port" ] && _args="${_args} server_host=$server_host server_port=$server_port"
		[ -n "$no_run" ] && _args="${_args} no_run=1"
		PW_IN_USER="$_in_user" PW_IN_PASS="$_in_pass" 			run_xray flag=$flag node=$node socks_address=$bind socks_port=$socks_port config_file=$config_file log_file=$log_file loglevel=$loglevel ${_args}
	;;
	naiveproxy)
		json_add_string "run_type" "socks"
		json_add_string "local_addr" "$bind"
		json_add_string "local_port" "$socks_port"
		lua $UTIL_NAIVE gen_config "$(json_dump)" > $config_file
		[ -n "$no_run" ] || ln_run "$(first_type naive)" naive $log_file "$config_file"
	;;
	ssr)
		json_add_string "local_addr" "$bind"
		json_add_string "local_port" "$socks_port"
		lua $UTIL_SS gen_config "$(json_dump)" > $config_file
		[ -n "$no_run" ] || ln_run "$(first_type ssr-local)" "ssr-local" $log_file -c "$config_file" -v -u
	;;
	hysteria2)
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
		json_add_string "local_socks_address" "$bind"
		json_add_string "local_socks_port" "$socks_port"
		[ -n "$_in_user" ] && [ -n "$_in_pass" ] && {
			json_add_string "local_socks_username" "$_in_user"
			json_add_string "local_socks_password" "$_in_pass"
		}
		lua $UTIL_HYSTERIA2 gen_config "$(json_dump)" > $config_file
		[ -n "$no_run" ] || {
			HYSTERIA_LOG_LEVEL="$loglevel" \
			ln_run "$(first_type "$(config_n_get @global_app[0] hysteria_file)")" "hysteria" $log_file -c "$config_file" client
		}
	;;
	esac

	# http to socks
	[ -z "$http_flag" ] && [ "$http_port" != "0" ] && [ -n "$http_config_file" ] && [ "$type" != "sing-box" ] && [ "$type" != "xray" ] && [ "$type" != "socks" ] && {
		local http_type
		json_init
		json_add_string "local_http_address" "$bind"
		json_add_string "local_http_port" "$http_port"
		[ -n "$_in_user" ] && [ -n "$_in_pass" ] && {
			json_add_string "local_http_username" "$_in_user"
			json_add_string "local_http_password" "$_in_pass"
		}
		json_add_string "server_proto" "socks"
		json_add_string "server_address" "127.0.0.1"
		json_add_string "server_port" "$socks_port"
		if [ -n "${SINGBOX_BIN}" ] && [ "${SINGBOX_VER_OK}" = "1" ]; then
			http_type="sing-box"
			local bin="${SINGBOX_BIN}"
			local util="${UTIL_SINGBOX}"
		elif [ -n "${XRAY_BIN}" ]; then
			http_type="xray"
			local bin="${XRAY_BIN}"
			local util="${UTIL_XRAY}"
		elif [ -n "${SINGBOX_BIN}" ]; then
			[ -z "$no_run" ] && echolog "错误：当前 Sing-Box 版本 (${SINGBOX_VER:-未知}) 低于最低支持基线 ${SINGBOX_MIN_VER}+，无法启动 HTTP 桥接 (${flag})！"
			return 1
		fi
		[ -n "${bin}" ] && [ -n "${util}" ] && {
			lua ${util} gen_proto_config "$(json_dump)" > $http_config_file
			[ -n "$no_run" ] || ln_run "$bin" "$http_type" /dev/null run -c "$http_config_file"
		}
		unset bin util
	}
	unset http_flag

	[ -z "$no_run" ] && [ "${server_host}" != "127.0.0.1" ] && [ "$type" != "sing-box" ] && [ "$type" != "xray" ] && echo "${node}" >> $TMP_PATH/direct_node_list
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
		if [ "${DNS_MODE}" = "xray" ]; then
			type="xray"
		elif [ "${DNS_MODE}" = "sing-box" ]; then
			type="sing-box"
		elif [ -n "${SINGBOX_BIN}" ] && [ "${SINGBOX_VER_OK}" = "1" ]; then
			type="sing-box"
		elif [ -n "${XRAY_BIN}" ]; then
			type="xray"
		elif [ -n "${SINGBOX_BIN}" ]; then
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
	[ "$enable_log" != "1" ] && log_file="/dev/null"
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
	GLOBAL_SOCKS_port=$(get_new_port 1070 tcp,udp)
	if [ -z "$GLOBAL_SOCKS_port" ]; then
		echolog "全局节点：内部回环端口分配失败，无法启动！"
		return 1
	fi
	set_cache_var "reserved_socks_port_${GLOBAL_SOCKS_port}" "1"
	if [ $PROXY_IPV6 = "1" ]; then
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

		[ "$protocol" = "_shunt" ] && [ "$(config_n_get $NODE fakedns)" = "1" ] && {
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
					local _ddoh_is_rh=0
					is_returnhome_mode || _ddoh_is_rh=1
					local _direct_doh=$(resolve_effective_doh "$(config_n_get @global[0] direct_dns_doh "${DEF_DIRECT_DOH}")" "${_ddoh_is_rh}" "${_sb_direct_mode}")
					_args="${_args} direct_dns_doh=${_direct_doh} bootstrap_dns_server=${LOCAL_DNS}"
					[ "$_sb_direct_mode" = "http3" ] && _args="${_args} direct_dns_http3=1"
					if [ "$ENABLED_ACLS" = "1" ] || [ "$SIMPLE_DNS_PASSTHROUGH" != "1" ]; then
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
			_args="${_args} remote_rewrite_ttl=$(config_n_get @global[0] remote_rewrite_ttl)"
		}
		_args="${_args} use_proxy_list=$USE_PROXY_LIST use_gfw_list=$USE_GFW_LIST chn_list=$CHN_LIST"
		if [ "$SIMPLE_DNS_PASSTHROUGH" = "1" ]; then
			[ "$TCP_PROXY_MODE" != "disable" ] && [ "$TCP_REDIR_PORTS" != "disable" ] && [ "$TCP_PROXY_DROP_PORTS" != "disable" ] && {
				_args="${_args} tcp_proxy_drop_ports=$TCP_PROXY_DROP_PORTS"
				echolog "  - 简洁分流核心接管：仅屏蔽代理流量 TCP 端口[${TCP_PROXY_DROP_PORTS}]（直连保留）"
			}
			[ "$UDP_PROXY_MODE" != "disable" ] && [ "$UDP_REDIR_PORTS" != "disable" ] && [ "$UDP_PROXY_DROP_PORTS" != "disable" ] && {
				_args="${_args} udp_proxy_drop_ports=$UDP_PROXY_DROP_PORTS"
				echolog "  - 简洁分流核心接管：仅屏蔽代理流量 UDP 端口[${UDP_PROXY_DROP_PORTS}]（直连保留 QUIC/HTTP3）"
			}
			GLOBAL_CORE_DROP_PORTS=1
			set_cache_var "GLOBAL_CORE_DROP_PORTS" "1"
		fi
		if [ -z "$(get_cache_var "CLASH_API_PORT")" ]; then
			local _has_capi=$(lua -e "local api = require 'luci.passwall.api'; print(api.singbox_has_clash_api() and '1' or '0')" 2>/dev/null)
			if [ "$_has_capi" = "1" ]; then
				local _capi_port=$(get_new_port 19090 tcp)
				if [ -n "$_capi_port" ]; then
					set_cache_var "reserved_socks_port_${_capi_port}" "1"
					local _capi_sec=$(head -c 24 /dev/urandom 2>/dev/null | md5sum 2>/dev/null | awk '{print substr($1,1,16)}')
					[ -z "$_capi_sec" ] && _capi_sec="psw$(date +%s)$$"
					printf '%s' "$_capi_sec" > "${TMP_PATH}/clash_api.secret"
					chmod 600 "${TMP_PATH}/clash_api.secret" 2>/dev/null
					set_cache_var "CLASH_API_PORT" "$_capi_port"
				fi
			fi
		fi
		if [ "$PROXY_ENGINE" = "tun_hybrid" ] || [ "$PROXY_ENGINE" = "tun_full" ]; then
			if [ -c /dev/net/tun ]; then
				_args="${_args} tun_mode=${PROXY_ENGINE}"
				set_cache_var "ACTIVE_TUN_MODE" "${PROXY_ENGINE}"
				if [ "$PROXY_ENGINE" = "tun_full" ]; then
					echolog "  - 透明代理引擎：已启用 Sing-Box 全量虚拟网卡模式 (psw-tun: TCP/UDP/ICMP)"
				else
					echolog "  - 透明代理引擎：已启用游戏联机混合模式 (TCP Redirect + psw-tun: UDP/ICMP)"
				fi
			else
				PROXY_ENGINE="standard"
				set_cache_var "PROXY_ENGINE" "standard"
				echolog "  * 透明代理引擎：未检测到 /dev/net/tun (kmod-tun)，已自动回退至标准 Redirect/TProxy 模式"
			fi
		fi
		run_singbox flag=$_flag node=$NODE redir_port=$REDIR_PORT tcp_proxy_way=$TCP_PROXY_WAY config_file=$config_file log_file=$log_file ${_args} || return 1
	;;
	xray)
		local _flag="global"
		local _args="run_in_global=1"
		[ "$on_node_socks" = "1" ] && {
			node_socks_flag=1
			_args="${_args} socks_address=${node_socks_bind} socks_port=${GLOBAL_SOCKS_port}"
		}

		local protocol=$(config_n_get $NODE protocol)
		local v2ray_dns_mode=$(config_n_get @global[0] v2ray_dns_mode doh)
		[ "${DNS_MODE}" != "xray" ] && [ "$protocol" = "_shunt" ] && {
			DNS_MODE="xray"
			case "$v2ray_dns_mode" in
				http3) v2ray_dns_mode="doh" ;;
				tls|quic)
					v2ray_dns_mode="tcp"
				;;
			esac
		}

		[ "$protocol" = "_shunt" ] && {
			local geoip_path="${GEO_DIR%/}/geoip.dat"
			local geosite_path="${GEO_DIR%/}/geosite.dat"
			if [ ! -s "$geoip_path" ] || [ ! -s "$geosite_path" ]; then
				echolog "* 缺少Geo规则文件，TCP Xray分流节点无法正常使用！"
			fi
			[ "$(config_n_get $NODE fakedns)" = "1" ] && {
				USE_FAKEDNS=1
				GLOBAL_SHUNT_NODE_FAKEDNS=1
			}
		}

		[ "${DNS_MODE}" = "xray" ] && {
			case "$v2ray_dns_mode" in
				http3) v2ray_dns_mode="doh" ;;
				tls|quic) v2ray_dns_mode="tcp" ;;
			esac
			NO_PLUGIN_DNS=1
			_args="${_args} remote_dns_query_strategy=${REMOTE_DNS_QUERY_STRATEGY}"
			local _remote_dns_client_ip=$(config_n_get @global[0] remote_dns_client_ip)
			[ -n "${_remote_dns_client_ip}" ] && _args="${_args} remote_dns_client_ip=${_remote_dns_client_ip}"
			[ "${DNS_CACHE}" = "0" ] && _args="${_args} dns_cache=0"
			resolve_dns_port=$(get_new_port "$NEXT_DNS_LISTEN_PORT" tcp,udp)
			[ -n "$resolve_dns_port" ] || return 1
			_args="${_args} dns_listen_port=${resolve_dns_port}"

			case "$(get_direct_dns_mode)" in
				udp)
					_args="${_args} direct_dns_udp_server=$(normalize_dns "$(config_n_get @global[0] direct_dns "${DEF_DIRECT_DNS_IP}:53")")"
				;;
				tcp)
					_args="${_args} direct_dns_tcp_server=$(normalize_dns "$(config_n_get @global[0] direct_dns "${DEF_DIRECT_DNS_IP}:53")")"
				;;
				doh|http3)
					local _xr_ddoh_is_rh=0
					is_returnhome_mode || _xr_ddoh_is_rh=1
					local _direct_doh=$(resolve_effective_doh "$(config_n_get @global[0] direct_dns_doh "${DEF_DIRECT_DOH}")" "${_xr_ddoh_is_rh}" "doh")
					_args="${_args} direct_dns_doh=${_direct_doh} bootstrap_dns_server=${LOCAL_DNS}"
				;;
				*)
					_args="${_args} direct_dns_udp_server=$(normalize_dns "${LOCAL_DNS}")"
				;;
			esac

			_args="${_args} remote_dns_protocol=${v2ray_dns_mode}"
			case "$v2ray_dns_mode" in
				udp|tcp)
					local _proto="$v2ray_dns_mode"
					_args="${_args} remote_dns_${_proto}_server=${REMOTE_DNS}"
					resolve_dns_log="Xray DNS(127.0.0.1#${resolve_dns_port}) -> ${_proto}://${REMOTE_DNS}"
				;;
				doh)
					local remote_dns_doh="${EFFECTIVE_REMOTE_DOH}"
					_args="${_args} remote_dns_doh=${remote_dns_doh}"
					resolve_dns_log="Xray DNS(127.0.0.1#${resolve_dns_port}) -> ${remote_dns_doh}"
				;;
			esac
			local remote_fakedns=$(config_n_get @global[0] remote_fakedns 0)
			[ "${remote_fakedns}" = "1" ] && {
				REMOTE_FAKEDNS=1
				_args="${_args} remote_fakedns=1"
				resolve_dns_log="${resolve_dns_log} + FakeDNS"
				USE_FAKEDNS=1
			}
			NEXT_DNS_LISTEN_PORT=$(expr $resolve_dns_port + 1)
		}
		_args="${_args} use_proxy_list=$USE_PROXY_LIST use_gfw_list=$USE_GFW_LIST chn_list=$CHN_LIST"
		if [ "$SIMPLE_DNS_PASSTHROUGH" = "1" ]; then
			[ "$TCP_PROXY_MODE" != "disable" ] && [ "$TCP_REDIR_PORTS" != "disable" ] && [ "$TCP_PROXY_DROP_PORTS" != "disable" ] && {
				_args="${_args} tcp_proxy_drop_ports=$TCP_PROXY_DROP_PORTS"
				echolog "  - 简洁分流核心接管：仅屏蔽代理流量 TCP 端口[${TCP_PROXY_DROP_PORTS}]（直连保留）"
			}
			[ "$UDP_PROXY_MODE" != "disable" ] && [ "$UDP_REDIR_PORTS" != "disable" ] && [ "$UDP_PROXY_DROP_PORTS" != "disable" ] && {
				_args="${_args} udp_proxy_drop_ports=$UDP_PROXY_DROP_PORTS"
				echolog "  - 简洁分流核心接管：仅屏蔽代理流量 UDP 端口[${UDP_PROXY_DROP_PORTS}]（直连保留 QUIC/HTTP3）"
			}
			GLOBAL_CORE_DROP_PORTS=1
			set_cache_var "GLOBAL_CORE_DROP_PORTS" "1"
		fi
		run_xray flag=$_flag node=$NODE redir_port=$REDIR_PORT tcp_proxy_way=$TCP_PROXY_WAY config_file=$config_file log_file=$log_file ${_args} || return 1
	;;
	naiveproxy)
		json_add_string "run_type" "redir"
		json_add_string "local_addr" "0.0.0.0"
		json_add_string "local_port" "$REDIR_PORT"
		lua $UTIL_NAIVE gen_config "$(json_dump)" > $config_file
		ln_run "$(first_type naive)" naive $log_file "$config_file"
		echolog "注意：Naiveproxy 不支持 UDP 转发！"
	;;
	ssr)
		[ "${TCP_PROXY_WAY}" = "tproxy" ] && json_add_string "tcp_tproxy" "true"
		local _extra_param="-u"
		json_add_string "local_addr" "0.0.0.0"
		json_add_string "local_port" "$REDIR_PORT"
		lua $UTIL_SS gen_config "$(json_dump)" > $config_file
		ln_run "$(first_type ssr-redir)" "ssr-redir" $log_file -c "$config_file" -v ${_extra_param}
	;;
	hysteria2)
		json_add_string "local_redir_port" "$REDIR_PORT"
		[ "$on_node_socks" = "1" ] && {
			node_socks_flag=1
			json_add_string "local_socks_address" "${node_socks_bind}"
			json_add_string "local_socks_port" "${GLOBAL_SOCKS_port}"
		}
		json_add_string "tcp_proxy_way" "${TCP_PROXY_WAY}"
		lua $UTIL_HYSTERIA2 gen_config "$(json_dump)" > $config_file
		local loglevel=$(config_n_get @global[0] loglevel "warn")
		HYSTERIA_LOG_LEVEL="$loglevel" \
		ln_run "$(first_type "$(config_n_get @global_app[0] hysteria_file)")" "hysteria" $log_file -c "$config_file" client
	;;
	esac
	if [ -n "${_socks_flag}" ]; then
		local _socks_tproxy=""
		[ "${TCP_PROXY_WAY}" = "tproxy" ] && _socks_tproxy="1"
		run_redir2socks flag=default tcp_tproxy="${_socks_tproxy}" local_port="${REDIR_PORT}" socks_address="${_socks_address}" socks_port="${_socks_port}" socks_username="${_socks_username}" socks_password="${_socks_password}" log_file="${log_file}"
	fi

	[ -z "$node_socks_flag" ] && {
		[ "$on_node_socks" = "1" ] && {
			local config_file=${GLOBAL_ACL_PATH}/global_socks.json
			local log_file=${GLOBAL_ACL_PATH}/global_socks.log
			run_socks flag=TCP node=$NODE bind=$node_socks_bind socks_port=$GLOBAL_SOCKS_port config_file=$config_file
		}
	}

	[ "$on_node_socks" = "1" ] && {
		GLOBAL_SOCKS_server="127.0.0.1:$GLOBAL_SOCKS_port"
		set_cache_var "GLOBAL_SOCKS_server" "${GLOBAL_SOCKS_server}"
	}
	[ "$type" != "sing-box" ] && [ "$type" != "xray" ] && echo "${NODE}" >> $TMP_PATH/direct_node_list
	set_cache_var "ACL_GLOBAL_node" "$NODE"
	set_cache_var "ACL_GLOBAL_redir_port" "$REDIR_PORT"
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
				local http_config_file="${id}_http.json"
				local enable_autoswitch=$(config_n_get $id enable_autoswitch 0)
				local no_rec=0
				[ "$enable_autoswitch" = "1" ] && no_rec=1
				NO_REC_PROCESS=$no_rec $APP_PATH/app.sh run_socks flag=$id node=$node bind=$bind socks_port=$port config_file=$config_file http_port=$http_port http_config_file=$http_config_file log_file=$log_file
				set_cache_var "${id}" "$node"
				#自动切换逻辑
				[ "$enable_autoswitch" = "1" ] && { $APP_PATH/socks_auto_switch.sh ${id} > /dev/null 2>&1 & }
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
		local http_config_file="${id}_http.json"
		if $APP_PATH/app.sh run_socks flag=$id node=default bind=$bind socks_port=$port config_file=$config_file http_port=$http_port http_config_file=$http_config_file log_file=$log_file; then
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
			def_node=$(lua -e "local api = require 'luci.passwall.api'; local s = require 'luci.passwall.util_simple_shunt'; print(s.get_effective_default_node(api.uci_get_c('$NODE')) or '')")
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

	local fo_port=$(get_new_port 1078 tcp,udp)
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
	[ "$(config_n_get @global[0] log_node 0)" = "0" ] && log_file=""
	local strat_txt="主备容灾"
	[ "$fo_strategy" = "optimal" ] && strat_txt="延迟优选 + 故障自愈"

	if [ "$use_clash_api" = "1" ]; then
		local api_port=$(get_new_port 19090 tcp)
		if [ -n "$api_port" ]; then
			set_cache_var "reserved_socks_port_${api_port}" "1"
			local api_secret=$(head -c 24 /dev/urandom 2>/dev/null | md5sum | awk '{print $1}')
			[ -z "$api_secret" ] && api_secret="psw$(date +%s)$$"
			printf '%s' "$api_secret" > "${TMP_PATH}/clash_api.secret"
			chmod 600 "${TMP_PATH}/clash_api.secret" 2>/dev/null
			set_cache_var "FAILOVER_BACKEND" "clash_api"
			set_cache_var "CLASH_API_PORT" "$api_port"
			set_cache_var "socks_failover" "$main_node"
			if [ "$target_mode" = "global" ]; then
				NODE="$main_node"
			fi
			local init_native=$(lua -e "local api = require 'luci.passwall.api'; print(api.is_singbox_native_node(api.uci_get_c('$main_node')) and '1' or '0')" 2>/dev/null)
			if [ "$init_native" != "1" ]; then
				NO_REC_PROCESS=1 $APP_PATH/app.sh run_socks flag=socks_failover node=$main_node bind=127.0.0.1 socks_port=$fo_port config_file=socks_failover.json log_file=$log_file
			fi
			echolog "启动智能优选守护（${strat_txt} · 单核零断流热切）：初始节点 [$(config_n_get "$main_node" remarks)]"
			$APP_PATH/socks_auto_switch.sh socks_failover > /dev/null 2>&1 &
			echo "$!" > "${TMP_PATH}/socks_auto_switch_socks_failover.pid"
			return
		fi
	fi

	set_cache_var "FAILOVER_BACKEND" "socks"
	if [ "$target_mode" != "shunt" ]; then
		NODE="socks_failover"
	fi
	echolog "启动智能优选守护（${strat_txt}）：初始节点 [$(config_n_get "$main_node" remarks)]，本地托管端口：$fo_port"
	NO_REC_PROCESS=1 $APP_PATH/app.sh run_socks flag=socks_failover node=$main_node bind=127.0.0.1 socks_port=$fo_port config_file=socks_failover.json log_file=$log_file
	set_cache_var "socks_failover" "$main_node"
	$APP_PATH/socks_auto_switch.sh socks_failover > /dev/null 2>&1 &
	echo "$!" > "${TMP_PATH}/socks_auto_switch_socks_failover.pid"
}

socks_node_switch() {
	local flag new_node manual outage
	eval_set_val "$@"
	[ -n "$flag" ] && [ -n "$new_node" ] && {
		(
			exec 7>"${LOCK_PATH}/${CONFIG}_socks_switch_${flag}.lock"
			flock -x -w 20 7 || exit 1

			if [ "$flag" = "socks_failover" ] && [ "$(get_cache_var "FAILOVER_BACKEND")" = "clash_api" ]; then
				local api_port=$(get_cache_var "CLASH_API_PORT")
				local api_secret=""
				[ -r "${TMP_PATH}/clash_api.secret" ] && api_secret=$(cat "${TMP_PATH}/clash_api.secret" 2>/dev/null)
				local prev_node=$(get_cache_var "socks_failover")
				if [ -n "$api_port" ] && [ "$(check_port_exists "$api_port" tcp)" != "0" ]; then
					local _use_tables=$(get_cache_var "USE_TABLES")
					if [ -n "$_use_tables" ]; then
						local _nhost=$(config_n_get "$new_node" address)
						local _ndhost=$(config_n_get "$new_node" download_address)
						[ -n "$_nhost$_ndhost" ] && "$APP_PATH/${_use_tables}.sh" filter_vps_addr $_nhost $_ndhost >/dev/null 2>&1 7>&- &
					fi
					local is_in_api=0
					[ -f "${TMP_PATH}/clash_api_nodes.list" ] && grep -Fxq "$new_node" "${TMP_PATH}/clash_api_nodes.list" 2>/dev/null && is_in_api=1

					local target_sel_tag="psw-smart-ext"
					if [ "$is_in_api" = "1" ]; then
						target_sel_tag="psw-fo-${new_node}"
						busybox pgrep -af "$TMP_BIN_PATH" | awk -v P1="socks_failover" 'BEGIN{IGNORECASE=1}$0~P1 && !/acl\/|acl_/{print $1}' | xargs -r kill -9 >/dev/null 2>&1
						rm -rf "$TMP_PATH/socks_failover"*.json "$TMP_PATH/socks_failover"*.log 2>/dev/null
					else
						local fo_port=$(get_cache_var "FAILOVER_PORT")
						busybox pgrep -af "$TMP_BIN_PATH" | awk -v P1="socks_failover" 'BEGIN{IGNORECASE=1}$0~P1 && !/acl\/|acl_/{print $1}' | xargs -r kill -9 >/dev/null 2>&1
						rm -rf "$TMP_PATH/socks_failover"*.json "$TMP_PATH/socks_failover"*.log 2>/dev/null
						local fo_log="socks_failover.log"
						[ "$(config_n_get @global[0] log_node 0)" = "0" ] && fo_log=""
						LOG_FILE="/dev/null" run_socks flag=socks_failover node=$new_node bind=127.0.0.1 socks_port=$fo_port config_file=socks_failover.json log_file=$fo_log 7>&-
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
							-d "{\"name\":\"${target_sel_tag}\"}" "http://127.0.0.1:${api_port}/proxies/psw-smart" 2>/dev/null 7>&-)
					else
						put_code=$(/usr/bin/curl -s -o /dev/null -w "%{http_code}" --connect-timeout 2 --max-time 4 -X PUT \
							-H "Content-Type: application/json" \
							-d "{\"name\":\"${target_sel_tag}\"}" "http://127.0.0.1:${api_port}/proxies/psw-smart" 2>/dev/null 7>&-)
					fi

					if [ "$put_code" = "204" ] || [ "$put_code" = "200" ]; then
						if [ "$outage" = "1" ] && [ -n "$prev_node" ] && [ "$prev_node" != "$new_node" ]; then
							lua -e "
								local jsonc = require 'luci.jsonc'
								local port, sec, pnode = '$api_port', '$api_secret', 'psw-fo-$prev_node'
								local hdr = (sec ~= '') and ('-H \"Authorization: Bearer ' .. sec .. '\" ') or ''
								local raw = io.popen('/usr/bin/curl -fsS --max-time 2 ' .. hdr .. 'http://127.0.0.1:' .. port .. '/connections 2>/dev/null'):read('*a')
								local data = raw and jsonc.parse(raw)
								if data and type(data.connections) == 'table' then
									for _, c in ipairs(data.connections) do
										if c.id and type(c.chains) == 'table' then
											for _, ch in ipairs(c.chains) do
												if ch == pnode or ch == 'psw-smart-ext' then
													os.execute('/usr/bin/curl -fsS --max-time 1 -X DELETE ' .. hdr .. 'http://127.0.0.1:' .. port .. '/connections/' .. tostring(c.id) .. ' >/dev/null 2>&1')
													break
												end
											end
										end
									end
								end
							" >/dev/null 2>&1 7>&- &
						fi
						set_cache_var "socks_failover" "$new_node"
						[ "$manual" = "1" ] && date +%s > "${TMP_PATH}/socks_auto_switch_${flag}.manual_ts" 2>/dev/null
						exit 0
					fi
				fi
			fi
			local suffix filename waited=0
			busybox pgrep -af "$TMP_BIN_PATH" | awk -v P1="${flag}" 'BEGIN{IGNORECASE=1}$0~P1 && !/acl\/|acl_/{print $1}' | xargs -r kill -9 >/dev/null 2>&1
			for suffix in "" "+http" "_http"; do
				rm -rf "$TMP_PATH/${flag}${suffix}"*
			done

			for filename in $(ls ${TMP_SCRIPT_FUNC_PATH} 2>/dev/null); do
				grep -q "${flag}" "${TMP_SCRIPT_FUNC_PATH}/${filename}" 2>/dev/null && \
					rm -f "${TMP_SCRIPT_FUNC_PATH}/${filename}" "${TMP_PATH}/script_rstats/${filename}.count"
			done
			local bind_local=$(config_n_get $flag bind_local 0)
			local bind="0.0.0.0"
			[ "$bind_local" = "1" ] && bind="127.0.0.1"
			local port=$(config_n_get $flag port)
			local config_file="${flag}.json"
			local log_file="${flag}.log"
			local log=$(config_n_get $flag log 1)
			[ "$log" = "0" ] && log_file=""
			local http_port=$(config_n_get $flag http_port 0)
			local http_config_file="${flag}_http.json"
			LOG_FILE="/dev/null"
			run_socks flag=$flag node=$new_node bind=$bind socks_port=$port config_file=$config_file http_port=$http_port http_config_file=$http_config_file log_file=$log_file 7>&-
			if [ -s "$TMP_PATH/direct_node_list" ]; then
				awk '!seen[$0]++' "$TMP_PATH/direct_node_list" > "$TMP_PATH/direct_node_list.tmp" 2>/dev/null && mv -f "$TMP_PATH/direct_node_list.tmp" "$TMP_PATH/direct_node_list"
				local _use_tables=$(get_cache_var "USE_TABLES")
				[ -n "$_use_tables" ] && $APP_PATH/${_use_tables}.sh filter_direct_node_list >/dev/null 2>&1 7>&- &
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

clean_crontab() {
	touch /etc/crontabs/root
	#sed -i "/${CONFIG}/d" /etc/crontabs/root >/dev/null 2>&1
	sed -i "/$(echo "/etc/init.d/${CONFIG}" | sed 's#\/#\\\/#g')/d" /etc/crontabs/root >/dev/null 2>&1
	sed -i "/$(echo "lua ${APP_PATH}/rule_update.lua log" | sed 's#\/#\\\/#g')/d" /etc/crontabs/root >/dev/null 2>&1
	sed -i "/$(echo "lua ${APP_PATH}/subscribe.lua start" | sed 's#\/#\\\/#g')/d" /etc/crontabs/root >/dev/null 2>&1
}

collect_overdue_boot_subscriptions() {
	local now="$1"
	[ -z "$now" ] && now=$(date +%s 2>/dev/null || echo 0)
	[ "$now" -lt 1700000000 ] 2>/dev/null && return 1
	local cfgids="" item wm iv max_age last_up last_st
	for item in $(uci -q show "${CONFIG}" | sed -n 's/^'"${CONFIG}"'\.\([^.=]*\)=subscribe_list$/\1/p'); do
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
	local now=$(date +%s 2>/dev/null || echo 0)
	if [ "$now" -lt 1700000000 ] 2>/dev/null; then
		sleep 30
		now=$(date +%s 2>/dev/null || echo 0)
	fi
	local cfgids
	cfgids=$(collect_overdue_boot_subscriptions "$now") || return 0
	echolog "开机漏更检测：发现定时订阅已逾更新周期，启动后台静默补更..."
	lua $APP_PATH/subscribe.lua start "$cfgids" cron >/dev/null 2>&1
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

start_crontab() {
	local setsid_cmd=""
	command -v setsid >/dev/null 2>&1 && setsid_cmd="setsid "

	if [ "$ENABLED_DEFAULT_ACL" = "1" ] || [ "$ENABLED_ACLS" = "1" ] || [ "$SOCKS_ENABLED" = "1" ]; then
		local start_daemon=$(config_n_get @global_delay[0] start_daemon 0)
		[ "$start_daemon" = "1" ] && { $APP_PATH/monitor.sh > /dev/null 2>&1 & }
	fi

	if [ "$1" = "cron" ]; then
		echolog "当前为计划任务自动运行，不重新配置定时任务。"
		return
	fi

	clean_crontab

	if [ "$ENABLED" != "1" ] && [ "$SOCKS_ENABLED" != "1" ] && [ "$ENABLED_ACLS" != "1" ]; then
		[ -x /etc/init.d/cron ] && /etc/init.d/cron restart >/dev/null 2>&1
		return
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

	# ===== restart (native crond for daily, weekly, and fixed 6h/12h/24h intervals) =====
	local restart_week_mode=$(config_n_get @global_delay[0] restart_week_mode)
	local restart_time_mode=$(config_n_get @global_delay[0] restart_time_mode "04:00")
	if [ "$restart_week_mode" = "8" ]; then
		local restart_iv=$(config_n_get @global_delay[0] restart_interval_mode "12")
		case "$restart_iv" in
			6|12|24) ;;
			*) restart_iv=12 ;;
		esac
		if [ "$restart_iv" = "24" ]; then
			echo "0 4 * * * ${setsid_cmd}/etc/init.d/$CONFIG restart cron > /dev/null 2>&1 &" >>/etc/crontabs/root
		else
			echo "0 */${restart_iv} * * * ${setsid_cmd}/etc/init.d/$CONFIG restart cron > /dev/null 2>&1 &" >>/etc/crontabs/root
		fi
		echolog "配置定时任务：自动重启服务。"
	else
		case "$restart_week_mode" in
			1|2|3|4|5|6|7)
				local svr_t=$(build_time "$restart_week_mode" "${restart_time_mode:-04:00}")
				echo "$svr_t ${setsid_cmd}/etc/init.d/$CONFIG restart cron > /dev/null 2>&1 &" >>/etc/crontabs/root
				echolog "配置定时任务：自动重启服务。"
			;;
		esac
	fi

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
		echo "${jitter_m} */${rules_iv} * * * ${setsid_cmd}lua $APP_PATH/rule_update.lua log all cron > /dev/null 2>&1 &" >>/etc/crontabs/root
		echolog "配置定时任务：自动更新规则。"
	else
		case "$rules_update_week_mode" in
			1|2|3|4|5|6|7)
				local rule_t=$(build_time "$rules_update_week_mode" "${rules_update_time_mode:-06:30}")
				echo "$rule_t ${setsid_cmd}lua $APP_PATH/rule_update.lua log all cron > /dev/null 2>&1 &" >>/etc/crontabs/root
				echolog "配置定时任务：自动更新规则。"
			;;
		esac
	fi

	# ===== subscribe (native crond for daily, weekly, and fixed 3h/6h/12h intervals) =====
	local TMP_SUB_PATH=$TMP_PATH/sub_crontabs
	mkdir -p "$TMP_SUB_PATH"
	local item remark sub_update_week_mode sub_update_time_mode sub_iv
	for item in $(uci show ${CONFIG} | grep "=subscribe_list" | cut -d '.' -sf 2 | cut -d '=' -sf 1); do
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
			cfgids=$(tr '\n' ',' < "$TMP_SUB_PATH/$name" | sed 's/,$//')
			[ -n "$cfgids" ] || continue
			if [ "$sub_update_week_mode" = "8" ]; then
				sub_iv=${name#*_}
				echo "${sub_jitter_m} */${sub_iv} * * * ${setsid_cmd}lua $APP_PATH/subscribe.lua start $cfgids cron > /dev/null 2>&1 &" >>/etc/crontabs/root
			else
				sub_update_time_mode=$(printf '%s' "${name#*_}" | tr '-' ':')
				local sub_t=$(build_time "$sub_update_week_mode" "$sub_update_time_mode")
				echo "$sub_t ${setsid_cmd}lua $APP_PATH/subscribe.lua start $cfgids cron > /dev/null 2>&1 &" >>/etc/crontabs/root
			fi
		done
		rm -rf "$TMP_SUB_PATH"
	fi

	if [ "$ENABLED_DEFAULT_ACL" != "1" ] && [ "$ENABLED_ACLS" != "1" ] && [ "$SOCKS_ENABLED" != "1" ]; then
		echolog "运行于非代理模式，仅允许定时维护任务。"
	fi

	[ -x /etc/init.d/cron ] && /etc/init.d/cron restart >/dev/null 2>&1
}

stop_crontab() {
	[ "$1" = "cron" ] && return
	clean_crontab
	[ -x /etc/init.d/cron ] && /etc/init.d/cron restart >/dev/null 2>&1
	#echolog "清除定时执行命令。"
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
			local _st_ddoh_is_rh=0
			is_returnhome_mode || _st_ddoh_is_rh=1
			local _st_ddoh_proto="doh"
			[ "$direct_dns_mode" = "http3" ] && [ "$DNS_MODE" = "sing-box" ] && _st_ddoh_proto="http3"
			local _direct_doh=$(resolve_effective_doh "$(config_n_get @global[0] direct_dns_doh "${DEF_DIRECT_DOH:-https://223.5.5.5/dns-query}")" "${_st_ddoh_is_rh}" "${_st_ddoh_proto}")
			local _bootstrap_dns="${LOCAL_DNS}"
			IPT_APPEND_DNS=""
			local _doh_url _doh_host _doh_port _doh_boot
			parse_doh "$_direct_doh" _doh_url _doh_host _doh_port _doh_boot
			[ -n "$_doh_boot" ] && DIRECT_DNS="${_doh_boot}#${_doh_port:-443}"

			v2ray_local_dns="direct_dns_doh=${_direct_doh} bootstrap_dns_server=${_bootstrap_dns}"
			[ "$direct_dns_mode" = "http3" ] && [ "$DNS_MODE" = "sing-box" ] && v2ray_local_dns="${v2ray_local_dns} direct_dns_http3=1"

			local _need_local_doh_port=0
			if [ "$ENABLED_ACLS" = "1" ] || [ "$SIMPLE_DNS_PASSTHROUGH" != "1" ]; then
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
					elif [ -n "$XRAY_BIN" ]; then
						local _d_cfg="${GLOBAL_ACL_PATH}/DIRECT_DNS.json"
						run_xray type=xray config_file="${_d_cfg}" log_file=/dev/null direct_dns_listen_port="${DIRECT_RESOLVE_DNS_PORT}" direct_dns_doh="${_direct_doh}" bootstrap_dns_server="${_bootstrap_dns}" direct_dns_query_strategy="${DIRECT_DNS_QUERY_STRATEGY}"
						LOCAL_DNS="127.0.0.1#${DIRECT_RESOLVE_DNS_PORT}"
						set_cache_var "LOCAL_DNS" "$LOCAL_DNS"
						china_ng_local_dns="${LOCAL_DNS}"
						echolog "  - Xray 直连 DoH(${LOCAL_DNS}) -> ${_direct_doh}"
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
			_args="${_args} remote_rewrite_ttl=$(config_n_get @global[0] remote_rewrite_ttl)"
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
	xray)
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
			local _remote_dns_client_ip=$(config_n_get @global[0] remote_dns_client_ip)
			[ -n "${_remote_dns_client_ip}" ] && _args="${_args} remote_dns_client_ip=${_remote_dns_client_ip}"
			local v2ray_dns_mode=$(config_n_get @global[0] v2ray_dns_mode doh)
			case "$v2ray_dns_mode" in
				http3) v2ray_dns_mode="doh" ;;
				tls|quic) v2ray_dns_mode="tcp" ;;
			esac
			_args="${_args} dns_listen_port=${NEXT_DNS_LISTEN_PORT}"
			_args="${_args} remote_dns_protocol=${v2ray_dns_mode}"
			case "$v2ray_dns_mode" in
				udp|tcp)
					local _proto="$v2ray_dns_mode"
					_args="${_args} remote_dns_${_proto}_server=${REMOTE_DNS}"
					echolog "  - Xray DNS(${TUN_DNS}) -> ${_proto}://${REMOTE_DNS}"
				;;
				doh)
					local remote_dns_doh="${EFFECTIVE_REMOTE_DOH}"
					_args="${_args} remote_dns_doh=${remote_dns_doh}"
					echolog "  - Xray DNS(${TUN_DNS}) -> ${remote_dns_doh}"
				;;
			esac
			_args="${_args} dns_socks_address=127.0.0.1 dns_socks_port=${GLOBAL_SOCKS_port}"
			[ -n "${v2ray_local_dns}" ] && _args="${_args} ${v2ray_local_dns}"
			run_xray ${_args}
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

		china_ng_listen="${china_ng_listen},::1#${china_ng_listen_port}"

		local _global_rh=0
		is_returnhome_mode && _global_rh=1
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
			_chnlist=${CHN_LIST} \
			_default_mode=${TCP_PROXY_MODE} \
			_default_tag=$(config_n_get @global[0] chinadns_ng_default_tag smart) \
			_no_logic_log=0 \
			_node=${NODE} \
			_filter_https=$(config_n_get @global[0] force_https_soa 0) \
			_log=$(config_n_get @global[0] log_chinadns_ng 0) \
			_returnhome=${_global_rh}
	fi

	local DNSMASQ_TUN_DNS=$(normalize_dns $TUN_DNS 53)
	local RUN_NEW_DNSMASQ=${DNS_REDIRECT}
	if [ "${DNS_COOP_ENABLE}" = "1" ]; then
		local _coop_req="${DNS_COOP_PORT:-1153}"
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
		$APP_PATH/lease2hosts.sh > /dev/null 2>&1 &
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
		GLOBAL_DNSMASQ_PORT=$(get_new_port 11400)
		GLOBAL_DNSMASQ_CONF=${GLOBAL_ACL_PATH}/dnsmasq.conf
		GLOBAL_DNSMASQ_CONF_PATH=${GLOBAL_ACL_PATH}/dnsmasq.d
		lua $APP_PATH/helper_dnsmasq.lua add_rule -FLAG "default" -TMP_DNSMASQ_PATH "${GLOBAL_DNSMASQ_CONF_PATH}" -DNSMASQ_CONF_FILE "${GLOBAL_DNSMASQ_CONF}" \
			-LISTEN_PORT "${GLOBAL_DNSMASQ_PORT}" -DEFAULT_DNS "${DEFAULT_DNS}" -TUN_DNS "${DNSMASQ_TUN_DNS}" -CHINADNS_DNS "${china_ng_listen:-0}"
		ln_run "$(first_type dnsmasq)" "dnsmasq_default" "/dev/null" -C ${GLOBAL_DNSMASQ_CONF} -x ${GLOBAL_ACL_PATH}/dnsmasq.pid
		set_cache_var "ACL_default_dns_port" "${GLOBAL_DNSMASQ_PORT}"
		DNS_REDIRECT_PORT=${GLOBAL_DNSMASQ_PORT}
		$APP_PATH/lease2hosts.sh > /dev/null 2>&1 &
	fi
}

acl_app() {
	local items=$(uci show ${CONFIG} | grep "=acl_rule" | cut -d '.' -sf 2 | cut -d '=' -sf 1)
	if [ -z "$items" ]; then
		ENABLED_ACLS=0
		set_cache_var ENABLED_ACLS $ENABLED_ACLS
		return
	else
		local has_enabled
		local sid
		local socks_port redir_port dns_port dnsmasq_port chinadns_port
		local msg msg2
		socks_port=11100
		redir_port=11200
		dns_port=11300
		dnsmasq_port=${GLOBAL_DNSMASQ_PORT:-11400}
		chinadns_port=11500
		for sid in $items; do
			[ "$(config_n_get $sid enabled)" = "1" ] || continue
			if [ -z "$has_enabled" ] && [ "$ENABLED_DEFAULT_ACL" != "1" ] && [ -z "$DIRECT_RESOLVE_DNS_PORT" ]; then
				local _acl_ddm=$(config_n_get @global[0] direct_dns_mode "auto")
				if [ "$_acl_ddm" = "doh" ] || [ "$_acl_ddm" = "http3" ]; then
					local _acl_ddoh_is_rh=0
					is_returnhome_mode || _acl_ddoh_is_rh=1
					local _acl_ddoh_proto="doh"
					[ "$_acl_ddm" = "http3" ] && [ -n "$SINGBOX_BIN" ] && [ "$SINGBOX_VER_OK" = "1" ] && _acl_ddoh_proto="http3"
					local _acl_ddoh=$(resolve_effective_doh "$(config_n_get @global[0] direct_dns_doh "${DEF_DIRECT_DOH:-https://223.5.5.5/dns-query}")" "${_acl_ddoh_is_rh}" "${_acl_ddoh_proto}")
					local _acl_boot="${LOCAL_DNS}"
					v2ray_local_dns="direct_dns_doh=${_acl_ddoh} bootstrap_dns_server=${_acl_boot}"
					[ "$_acl_ddm" = "http3" ] && [ -n "$SINGBOX_BIN" ] && [ "$SINGBOX_VER_OK" = "1" ] && v2ray_local_dns="${v2ray_local_dns} direct_dns_http3=1"
					DIRECT_RESOLVE_DNS_PORT=$(get_new_port "$NEXT_DNS_LISTEN_PORT" tcp,udp)
					if [ -n "$DIRECT_RESOLVE_DNS_PORT" ]; then
						NEXT_DNS_LISTEN_PORT=$(get_new_port "$(expr $DIRECT_RESOLVE_DNS_PORT + 1)" tcp,udp)
						if [ -n "$SINGBOX_BIN" ] && [ "$SINGBOX_VER_OK" = "1" ]; then
							local _acl_d_args="type=sing-box config_file=${TMP_ACL_PATH}/DIRECT_DNS.json log_file=/dev/null direct_dns_listen_port=${DIRECT_RESOLVE_DNS_PORT} direct_dns_doh=${_acl_ddoh} bootstrap_dns_server=${_acl_boot} direct_dns_query_strategy=${DIRECT_DNS_QUERY_STRATEGY}"
							[ "$_acl_ddm" = "http3" ] && _acl_d_args="${_acl_d_args} direct_dns_http3=1"
							run_singbox ${_acl_d_args}
							LOCAL_DNS="127.0.0.1#${DIRECT_RESOLVE_DNS_PORT}"
							set_cache_var "LOCAL_DNS" "$LOCAL_DNS"
						elif [ -n "$XRAY_BIN" ]; then
							run_xray type=xray config_file="${TMP_ACL_PATH}/DIRECT_DNS.json" log_file=/dev/null direct_dns_listen_port="${DIRECT_RESOLVE_DNS_PORT}" direct_dns_doh="${_acl_ddoh}" bootstrap_dns_server="${_acl_boot}" direct_dns_query_strategy="${DIRECT_DNS_QUERY_STRATEGY}"
							LOCAL_DNS="127.0.0.1#${DIRECT_RESOLVE_DNS_PORT}"
							set_cache_var "LOCAL_DNS" "$LOCAL_DNS"
						fi
					fi
				fi
			fi
			has_enabled=1
			eval $(uci -q show "${CONFIG}.${sid}" | cut -d'.' -sf 3-)

			log=${log:-0}
			loglevel=${loglevel:-warn}
			log_chinadns_ng=${log_chinadns_ng:-0}

			if [ -n "${sources}" ]; then
				for s in $sources; do
					local s2
					is_iprange=$(lua_api "iprange(\"${s}\")")
					if [ "${is_iprange}" = "true" ]; then
						s2="iprange:${s}"
					elif [ -n "$(echo ${s} | grep '^ipset:')" ]; then
						s2="ipset:${s}"
					else
						_ip_or_mac=$(lua_api "ip_or_mac(\"${s}\")")
						if [ "${_ip_or_mac}" = "ip" ]; then
							s2="ip:${s}"
						elif [ "${_ip_or_mac}" = "ip6" ]; then
							s2="ip6:${s}"
						elif [ "${_ip_or_mac}" = "mac" ]; then
							s2="mac:${s}"
						fi
					fi
					[ -n "${s2}" ] && source_list="${source_list}\n${s2}"
					unset s2
				done
			else
				source_list="any"
			fi

			local acl_path=${TMP_ACL_PATH}/$sid
			mkdir -p ${acl_path}
			[ -n "${source_list}" ] && printf "%b\n" "${source_list}" | sed '/^$/d' > ${acl_path}/source_list

			use_global_config=${use_global_config:-0}
			mode=${mode:-0}
			[ "${use_global_config}" = "1" ] && {
				node="default"
			}
			[ "$mode" = "0" ] && {
				tcp_no_redir_ports="1:65535"
				udp_no_redir_ports="1:65535"
			}
			tcp_no_redir_ports=${tcp_no_redir_ports:-${TCP_NO_REDIR_PORTS}}
			udp_no_redir_ports=${udp_no_redir_ports:-${UDP_NO_REDIR_PORTS}}
			local _acl_tcp_drop="${tcp_proxy_drop_ports:-default}"
			local _acl_udp_drop="${udp_proxy_drop_ports:-default}"
			[ "$_acl_tcp_drop" = "default" ] && _acl_tcp_drop="$TCP_PROXY_DROP_PORTS"
			[ "$_acl_udp_drop" = "default" ] && _acl_udp_drop="$UDP_PROXY_DROP_PORTS"
			if has_1_65535 "$tcp_no_redir_ports" && has_1_65535 "$udp_no_redir_ports"; then
				unset use_global_config
				unset node
			else
				use_direct_list=1
				use_proxy_list=1
				use_block_list=1
				chn_list=${chn_list:-direct}
				tcp_proxy_mode=${tcp_proxy_mode:-proxy}
				udp_proxy_mode=${udp_proxy_mode:-proxy}
				if [ "$chn_list" = "direct" ] && [ "$tcp_proxy_mode" != "disable" ]; then
					use_gfw_list=0
				else
					use_gfw_list=${use_gfw_list:-0}
				fi
				if [ -z "$filter_proxy_ipv6" ]; then
					filter_proxy_ipv6=${FILTER_PROXY_IPV6:-1}
				fi
				simple_dns_passthrough=0
				_auto_acl_dns=0
				if [ -z "$dns_mode" ]; then
					_auto_acl_dns=1
					if [ -n "$SINGBOX_BIN" ] && [ "$SINGBOX_VER_OK" = "1" ]; then
						dns_mode="sing-box"
					elif [ -n "$XRAY_BIN" ]; then
						dns_mode="xray"
					elif [ -n "$SINGBOX_BIN" ]; then
						dns_mode="sing-box"
					else
						dns_mode="tcp"
					fi
				fi
				v2ray_dns_mode=${v2ray_dns_mode:-$(config_n_get @global[0] v2ray_dns_mode 'doh')}
				_acl_is_rh=0
				if [ "$chn_list" = "proxy" ]; then
					_acl_is_rh=1
				elif is_returnhome_mode && [ "$chn_list" = "0" ] && [ "$use_gfw_list" = "0" ] && [ "$tcp_proxy_mode" != "disable" ]; then
					_acl_is_rh=1
				fi
				if [ "$_acl_is_rh" = "1" ]; then
					local _acl_raw_rdns=$(normalize_plain_dns "${remote_dns:-$(config_n_get @global[0] remote_dns '223.5.5.5')}" "223.5.5.5")
					case "${_acl_raw_rdns%%[:#]*}" in
						""|1.1.1.*|1.0.0.*|8.8.*|9.9.9.9|149.112.*|208.67.*|146.112.*|94.140.*|76.76.*)
							_acl_raw_rdns="223.5.5.5"
						;;
					esac
					remote_dns=$(normalize_dns "$_acl_raw_rdns")
					local _acl_raw_rdot="${remote_dns_dot:-$(config_n_get @global[0] remote_dns_dot "${remote_dns}")}"
					remote_dns_dot=$(resolve_effective_dot_doq "$_acl_raw_rdot" "1" "$v2ray_dns_mode")
					remote_dns_doh=$(resolve_effective_doh "${remote_dns_doh:-$(config_n_get @global[0] remote_dns_doh 'https://223.5.5.5/dns-query')}" "1" "$v2ray_dns_mode")
				else
					local _acl_raw_rdns=$(normalize_plain_dns "${remote_dns:-$(config_n_get @global[0] remote_dns '1.1.1.1')}" "1.1.1.1")
					case "${_acl_raw_rdns%%[:#]*}" in
						""|223.5.5.5|223.6.6.6|119.29.*|119.28.*|114.114.*|180.184.*|1.12.12.12|120.53.53.53|101.226.*)
							_acl_raw_rdns="1.1.1.1"
						;;
					esac
					remote_dns=$(normalize_dns "$_acl_raw_rdns")
					local _acl_raw_rdot="${remote_dns_dot:-$(config_n_get @global[0] remote_dns_dot "${remote_dns}")}"
					remote_dns_dot=$(resolve_effective_dot_doq "$_acl_raw_rdot" "0" "$v2ray_dns_mode")
					remote_dns_doh=$(resolve_effective_doh "${remote_dns_doh:-$(config_n_get @global[0] remote_dns_doh 'https://1.1.1.1/dns-query')}" "0" "$v2ray_dns_mode")
				fi
			fi

			[ -n "$node" ] && {
				local GLOBAL_NODE=$(get_cache_var "ACL_GLOBAL_node")
				local GLOBAL_redir_port=""
				local _glob_is_rh=0
				is_returnhome_mode && _glob_is_rh=1
				[ -n "${GLOBAL_NODE}" ] && {
					GLOBAL_redir_port=$(get_cache_var "ACL_GLOBAL_redir_port")
					if [ "$node" = "${GLOBAL_NODE}" ]; then
						if [ "$(config_n_get $node protocol)" = "_shunt" ] || { [ "${_acl_is_rh}" = "${_glob_is_rh}" ] && [ "${use_direct_list}" = "${USE_DIRECT_LIST}" ] && [ "${use_proxy_list}" = "${USE_PROXY_LIST}" ] && [ "${use_block_list}" = "${USE_BLOCK_LIST}" ] && [ "${use_gfw_list}" = "${USE_GFW_LIST}" ] && [ "${chn_list}" = "${CHN_LIST}" ] && [ "${tcp_proxy_mode}" = "${TCP_PROXY_MODE}" ] && [ "${udp_proxy_mode}" = "${UDP_PROXY_MODE}" ] && [ "${remote_fakedns:-0}" = "${REMOTE_FAKEDNS:-0}" ]; }; then
							node="default"
						fi
					fi
				}
				if [ "$node" = "default" ]; then
					if [ -n "${GLOBAL_NODE}" ]; then
						set_cache_var "ACL_${sid}_node" "${GLOBAL_NODE}"
						set_cache_var "ACL_${sid}_redir_port" "${GLOBAL_redir_port}"
						set_cache_var "ACL_${sid}_dns_port" "${DNS_REDIRECT_PORT:-${GLOBAL_DNSMASQ_PORT}}"
						set_cache_var "ACL_${sid}_default" "1"
						[ "$GLOBAL_CORE_DROP_PORTS" = "1" ] && [ "$_acl_tcp_drop" = "$TCP_PROXY_DROP_PORTS" ] && [ "$_acl_udp_drop" = "$UDP_PROXY_DROP_PORTS" ] && set_cache_var "ACL_${sid}_core_drop_ports" "1"
						[ "$GLOBAL_SHUNT_NODE_FAKEDNS" = "1" ] && use_fakedns=1
					else
						echolog "  - 全局节点未启用，跳过【${remarks}】"
					fi
				else
					([ "$(config_get_type $node)" = "nodes" ] || [ "$(config_get_type $node)" = "socks" ]) && {
						local type protocol
						if [ "$(config_get_type $node)" != "socks" ]; then
							type=$(echo $(config_n_get $node type) | tr 'A-Z' 'a-z')
							protocol=$(config_n_get $node protocol)
						fi
						if [ "$(config_get_type $node)" = "socks" ] || [ "$type" = "socks" ]; then
							if [ "${dns_mode}" = "xray" ] && [ -n "${XRAY_BIN}" ]; then
								type="xray"
							elif [ "${dns_mode}" = "sing-box" ] && [ -n "${SINGBOX_BIN}" ] && [ "${SINGBOX_VER_OK}" = "1" ]; then
								type="sing-box"
							elif [ -n "${SINGBOX_BIN}" ] && [ "${SINGBOX_VER_OK}" = "1" ]; then
								type="sing-box"
							elif [ -n "${XRAY_BIN}" ]; then
								type="xray"
							elif [ -n "${SINGBOX_BIN}" ]; then
								type="sing-box"
							fi
						fi
						[ "$protocol" = "_shunt" ] && [ "$(config_n_get $node simple_takeover 1)" = "1" ] && {
							use_direct_list=0
							use_proxy_list=0
							use_block_list=0
							use_gfw_list=0
							chn_list=0
							tcp_proxy_mode="proxy"
							udp_proxy_mode="proxy"
							simple_dns_passthrough=1
						}
						([ "$type" = "sing-box" ] || [ "$type" = "xray" ]) && { [ "$protocol" = "_shunt" ] || [ "$_auto_acl_dns" = "1" ]; } && [ "$type" != "$dns_mode" ] && {
							dns_mode=$type
							[ "$type" = "xray" ] && {
								case "$v2ray_dns_mode" in
									http3) v2ray_dns_mode="doh" ;;
									tls|quic)
										v2ray_dns_mode="tcp"
									;;
								esac
							}
						}

						local _acl_can_inline_fakedns=0
						if [ "$(config_get_type $node)" = "nodes" ]; then
							local _orig_ntype=$(echo $(config_n_get $node type) | tr 'A-Z' 'a-z')
							if ([ "$_orig_ntype" = "sing-box" ] || [ "$_orig_ntype" = "xray" ]) && [ "$_orig_ntype" = "$dns_mode" ]; then
								_acl_can_inline_fakedns=1
							fi
						fi
						if [ "$remote_fakedns" = "1" ] && [ "$_acl_can_inline_fakedns" != "1" ]; then
							remote_fakedns=0
							echolog "  * 访问控制【${remarks}】节点非单进程原生核心接管，已自动回退 FakeDNS 为真实远程 DNS 解析。"
						fi

						local dns_cache_str="${dns_mode}_${v2ray_dns_mode}_${remote_dns}_${remote_dns_dot}_${remote_dns_doh}_${remote_dns_client_ip}_${remote_fakedns}_${remote_rewrite_ttl}_${filter_proxy_ipv6}_${_acl_is_rh}"
						dns_cache_key="$(echo -n "${dns_cache_str}" | md5sum | cut -d " " -f1)"

						if [ "$remote_fakedns" = "1" ] || ([ "$protocol" = "_shunt" ] && [ "$(config_n_get $node fakedns)" = "1" ]); then
							use_fakedns=1
						fi

						run_dns() {
							local dns_fwd_port=$1
							local _acl_trust_dns=""
							local _china_ng_listen=""
							[ -z "$dns_fwd_port" ] && {
								if ([ "$dns_mode" = "sing-box" ] && [ -n "$SINGBOX_BIN" ]) || ([ "$dns_mode" = "xray" ] && [ -n "$XRAY_BIN" ]); then
									dns_port=$(get_new_port $(expr $dns_port + 1))
									dns_fwd_port=$dns_port
									config_file=$TMP_ACL_PATH/${node}_SOCKS_${socks_port}_DNS.json
									remote_dns_doh=$(sanitize_doh_val "${remote_dns_doh:-${EFFECTIVE_REMOTE_DOH}}")
									local type=${dns_mode}
									[ "${dns_mode}" = "sing-box" ] && type="singbox"
									remote_dns_query_strategy="UseIP"
									[ "$filter_proxy_ipv6" = "1" ] && remote_dns_query_strategy="UseIPv4"
									local _acl_udp_srv="${remote_dns}" _acl_tcp_srv="${remote_dns}"
									[ "${v2ray_dns_mode}" = "quic" ] && _acl_udp_srv="${remote_dns_dot:-${remote_dns}}"
									[ "${v2ray_dns_mode}" = "tls" ] && _acl_tcp_srv="${remote_dns_dot:-${remote_dns}}"
									run_${type} flag=acl_${sid} type=$dns_mode dns_socks_address=127.0.0.1 dns_socks_port=$socks_port dns_listen_port=$dns_fwd_port \
										remote_dns_protocol=${v2ray_dns_mode} remote_dns_udp_server=${_acl_udp_srv} remote_dns_tcp_server=${_acl_tcp_srv} remote_dns_doh="${remote_dns_doh}" \
										remote_dns_query_strategy=${remote_dns_query_strategy} remote_dns_client_ip=${remote_dns_client_ip} remote_rewrite_ttl=${remote_rewrite_ttl:-30} ${v2ray_local_dns} config_file=$config_file
									set_cache_var "node_${node}_${dns_cache_key}" "$dns_fwd_port"
								elif [ "$dns_mode" = "udp" ]; then
									_acl_trust_dns="udp://${remote_dns}"
								else
									_acl_trust_dns="tcp://${remote_dns}"
								fi
							}
							[ -n "$dns_fwd_port" ] && _acl_trust_dns="127.0.0.1#${dns_fwd_port}"

							if [ "$simple_dns_passthrough" != "1" ] && [ -n "$(first_type chinadns-ng)" ]; then
								chinadns_ng_min=2024.04.13
								chinadns_ng_now=$($(first_type chinadns-ng) -V | grep -i "ChinaDNS-NG " | awk '{print $2}')
								if [ $(check_ver "$chinadns_ng_now" "$chinadns_ng_min") = 1 ]; then
									echolog "  * 注意：当前 ChinaDNS-NG 版本为[ $chinadns_ng_now ]，请更新到[ $chinadns_ng_min ]或以上版本，否则 DNS 有可能无法正常工作！"
								fi

								chinadns_port=$(expr $chinadns_port + 1)
								_china_ng_listen="127.0.0.1#${chinadns_port},::1#${chinadns_port}"

								_chinadns_local_dns="${LOCAL_DNS}"
								_direct_dns_mode=$(get_direct_dns_mode)
								local _acl_def_ddns="223.5.5.5:53"
								[ "${_acl_is_rh}" = "1" ] && _acl_def_ddns="1.1.1.1:53"
								case "${_direct_dns_mode}" in
									udp)
										_chinadns_local_dns=$(normalize_dns "$(config_n_get @global[0] direct_dns "${_acl_def_ddns}")")
									;;
									tcp)
										_chinadns_local_dns="tcp://$(normalize_dns "$(config_n_get @global[0] direct_dns "${_acl_def_ddns}")")"
									;;
									*)
										if [ "${_acl_is_rh}" = "1" ] && ! is_returnhome_mode; then
											_chinadns_local_dns="1.1.1.1#53"
										elif [ "${_acl_is_rh}" != "1" ] && is_returnhome_mode; then
											_chinadns_local_dns="223.5.5.5#53"
										fi
									;;
								esac

								run_chinadns_ng \
									_flag="$sid" \
									_listen_port=${chinadns_port} \
									_dns_local=${_chinadns_local_dns} \
									_dns_trust=${_acl_trust_dns} \
									_no_ipv6_trust=${filter_proxy_ipv6} \
									_use_direct_list=${use_direct_list} \
									_use_proxy_list=${use_proxy_list} \
									_use_block_list=${use_block_list} \
									_gfwlist=${use_gfw_list} \
									_chnlist=${chn_list} \
									_default_mode=${tcp_proxy_mode} \
									_default_tag=${chinadns_ng_default_tag:-smart} \
									_no_logic_log=1 \
									_node=${node} \
									_filter_https=${force_https_soa:-0} \
									_log=${log_chinadns_ng} \
									_returnhome=${_acl_is_rh}
							fi

							dnsmasq_port=$(get_new_port $(expr $dnsmasq_port + 1))
							local dnsmasq_conf=${acl_path}/dnsmasq.conf
							local dnsmasq_conf_path=${acl_path}/dnsmasq.d
							local _acl_tun_dns="127.0.0.1#${dns_fwd_port:-53}"
							[ -z "$dns_fwd_port" ] && _acl_tun_dns="$(normalize_dns "$remote_dns" 53)"
							lua $APP_PATH/helper_dnsmasq.lua add_rule -FLAG "${sid}" -TMP_DNSMASQ_PATH "${dnsmasq_conf_path}" -DNSMASQ_CONF_FILE "${dnsmasq_conf}" \
								-LISTEN_PORT "${dnsmasq_port}" -DEFAULT_DNS "${DEFAULT_DNS}" \
								-TUN_DNS "${_acl_tun_dns}" -CHINADNS_DNS "${_china_ng_listen:-0}"
							ln_run "$(first_type dnsmasq)" "dnsmasq_${sid}" "/dev/null" -C ${dnsmasq_conf} -x ${acl_path}/dnsmasq.pid
							set_cache_var "ACL_${sid}_dns_port" "${dnsmasq_port}"
							$APP_PATH/lease2hosts.sh > /dev/null 2>&1 &
						}
						local _redir_port=$(get_cache_var "acl_node_${node}_redir_port")
						local _socks_port=$(get_cache_var "acl_node_${node}_socks_port")
						local _enable_log=$(get_cache_var "acl_node_${node}_enable_log")
						local _drop_sig=$(get_cache_var "acl_node_${node}_drop_sig")
						local _cur_drop_sig="${_acl_tcp_drop}_${_acl_udp_drop}"
						local _dns_port
						if [ -n "${_socks_port}" ] && [ -n "${_redir_port}" ] && [ "${_enable_log}" != "1" ] && [ "${log}" != "1" ] && [ "${_drop_sig}" = "${_cur_drop_sig}" ]; then
							socks_port=${_socks_port}
							node_port=${_redir_port}
							_dns_port=$(get_cache_var "node_${node}_${dns_cache_key}")
							[ "$simple_dns_passthrough" = "1" ] && ([ "${type}" = "sing-box" ] || [ "${type}" = "xray" ]) && set_cache_var "ACL_${sid}_core_drop_ports" "1"
							run_dns ${_dns_port}
						else
							socks_port=$(get_new_port $(expr $socks_port + 1))
							set_cache_var "acl_node_${node}_socks_port" "${socks_port}"
							redir_port=$(get_new_port $(expr $redir_port + 1))
							set_cache_var "acl_node_${node}_redir_port" "${redir_port}"
							set_cache_var "acl_node_${node}_drop_sig" "${_cur_drop_sig}"
							node_port=$redir_port
							local log_file="/dev/null"
							[ "${log}" = "1" ] && {
								log_file="${TMP_ACL_PATH}/${sid}/node.log"
								set_cache_var "acl_node_${node}_enable_log" "1"
							}

							if [ "${type}" = "sing-box" ] || [ "${type}" = "xray" ]; then
								config_file="acl/${node}_${redir_port}.json"
								_extra_param="socks_address=127.0.0.1 socks_port=$socks_port"
								[ "${type}" = "${dns_mode}" ] && {
									dns_port=$(get_new_port $(expr $dns_port + 1))
									_dns_port=$dns_port
									remote_dns_query_strategy="UseIP"
									[ "$filter_proxy_ipv6" = "1" ] && remote_dns_query_strategy="UseIPv4"
									remote_dns_doh=$(sanitize_doh_val "${remote_dns_doh:-${EFFECTIVE_REMOTE_DOH}}")
									local _acl_in_udp="${remote_dns}" _acl_in_tcp="${remote_dns}"
									[ "${v2ray_dns_mode}" = "quic" ] && _acl_in_udp="${remote_dns_dot:-${EFFECTIVE_REMOTE_DOT}}"
									[ "${v2ray_dns_mode}" = "tls" ] && _acl_in_tcp="${remote_dns_dot:-${EFFECTIVE_REMOTE_DOT}}"
									_extra_param="${_extra_param} dns_listen_port=${_dns_port} remote_dns_protocol=${v2ray_dns_mode} remote_dns_udp_server=${_acl_in_udp} remote_dns_tcp_server=${_acl_in_tcp}"
									_extra_param="${_extra_param} remote_dns_doh=${remote_dns_doh} remote_dns_query_strategy=${remote_dns_query_strategy} remote_fakedns=${remote_fakedns:-0} remote_dns_client_ip=${remote_dns_client_ip}"
									[ -n "${v2ray_local_dns}" ] && _extra_param="${_extra_param} ${v2ray_local_dns}"
								}
								_extra_param="${_extra_param} tcp_proxy_way=$TCP_PROXY_WAY"
								config_file="$TMP_PATH/$config_file"
								[ "${type}" = "sing-box" ] && {
									type="singbox"
									_extra_param="${_extra_param} remote_rewrite_ttl=${remote_rewrite_ttl:-30}"
								}
								_extra_param="${_extra_param} use_proxy_list=$use_proxy_list use_gfw_list=$use_gfw_list chn_list=$chn_list"
								if [ "$simple_dns_passthrough" = "1" ]; then
									local _acl_eff_tredir="${tcp_redir_ports:-$TCP_REDIR_PORTS}"
									local _acl_eff_uredir="${udp_redir_ports:-$UDP_REDIR_PORTS}"
									[ "$_acl_eff_tredir" = "default" ] && _acl_eff_tredir="$TCP_REDIR_PORTS"
									[ "$_acl_eff_uredir" = "default" ] && _acl_eff_uredir="$UDP_REDIR_PORTS"
									[ "$tcp_proxy_mode" != "disable" ] && [ "$_acl_eff_tredir" != "disable" ] && [ "$_acl_tcp_drop" != "disable" ] && _extra_param="${_extra_param} tcp_proxy_drop_ports=$_acl_tcp_drop"
									[ "$udp_proxy_mode" != "disable" ] && [ "$_acl_eff_uredir" != "disable" ] && [ "$_acl_udp_drop" != "disable" ] && _extra_param="${_extra_param} udp_proxy_drop_ports=$_acl_udp_drop"
									set_cache_var "ACL_${sid}_core_drop_ports" "1"
								fi
								run_${type} flag=$node node=$node redir_port=$redir_port ${_extra_param} config_file=$config_file log_file=$log_file loglevel=$loglevel
							elif [ "$type" = "ssr" ] && [ -z "$SINGBOX_BIN" ] && [ -z "$XRAY_BIN" ]; then
								config_file="$TMP_PATH/acl/${node}_${redir_port}.json"
								json_init
								json_add_string "node" "$node"
								json_add_string "local_addr" "0.0.0.0"
								json_add_string "local_port" "$redir_port"
								[ -n "${is_tproxy}" ] && json_add_string "tcp_tproxy" "true"
								lua $UTIL_SS gen_config "$(json_dump)" > $config_file
								ln_run "$(first_type ssr-redir)" "ssr-redir" $log_file -c "$config_file" -v -u
							else
								config_file="acl/${node}_SOCKS_${socks_port}.json"
								run_socks flag=$node node=$node bind=127.0.0.1 socks_port=$socks_port config_file=$config_file log_file=$log_file loglevel=$loglevel
								log_file="/dev/null"
								run_redir2socks flag=acl_${node} tcp_tproxy=${is_tproxy} local_port=$redir_port socks_address=127.0.0.1 socks_port=$socks_port log_file=$log_file
							fi
							run_dns ${_dns_port}
						fi
						set_cache_var "ACL_${sid}_node" "${node}"
						set_cache_var "ACL_${sid}_redir_port" "${node_port}"
					}
				fi
				[ "${use_fakedns}" = "1" ] && set_cache_var "ACL_${sid}_fakedns" "1"
			}
			unset enabled sid mode remarks sources interface tcp_no_redir_ports udp_no_redir_ports tcp_proxy_drop_ports udp_proxy_drop_ports use_global_config node use_direct_list use_proxy_list use_block_list use_gfw_list chn_list tcp_proxy_mode udp_proxy_mode filter_proxy_ipv6 dns_mode remote_dns v2ray_dns_mode remote_dns_doh remote_dns_client_ip
			unset _ip _mac _iprange _ipset _ip_or_mac source_list node_port config_file _extra_param dns_cache_key log loglevel log_chinadns_ng
			unset _china_ng_listen _chinadns_local_dns _direct_dns_mode chinadns_ng_default_tag remote_fakedns force_https_soa use_fakedns remote_rewrite_ttl simple_dns_passthrough _auto_acl_dns _acl_is_rh
		done
		unset socks_port redir_port dns_port dnsmasq_port chinadns_port
		[ -n "${has_enabled}" ] || {
			ENABLED_ACLS=0
			set_cache_var ENABLED_ACLS $ENABLED_ACLS
		}
	fi
}

node_needs_local_geodata() {
	local nid="$1"
	[ -z "$nid" ] || [ "$nid" = "nil" ] || [ "$nid" = "default" ] && return 1
	if [ "$(config_get_type "$nid")" = "socks" ]; then
		nid=$(config_n_get "$nid" node)
		[ -z "$nid" ] && return 1
	fi
	[ "$(config_get_type "$nid")" = "nodes" ] || return 1
	[ "$(config_n_get "$nid" protocol)" = "_shunt" ] || return 1

	local ntype=$(echo "$(config_n_get "$nid" type)" | tr 'A-Z' 'a-z')
	if [ "$ntype" = "xray" ]; then
		return 0
	elif [ "$ntype" = "sing-box" ] && [ -z "$SINGBOX_BIN" ] && [ -n "$XRAY_BIN" ]; then
		return 0
	fi
	return 1
}

ensure_local_geodata() {
	local geoip_path="${GEO_DIR%/}/geoip.dat"
	local geosite_path="${GEO_DIR%/}/geosite.dat"
	[ -s "$geoip_path" ] && [ -s "$geosite_path" ] && return 0

	local need_geo=0
	local prefer_shunt=""

	if [ "$ENABLED_DEFAULT_ACL" = "1" ] && node_needs_local_geodata "$NODE"; then
		need_geo=1
		prefer_shunt="$NODE"
	fi

	if [ "$need_geo" = "0" ] && [ "$SOCKS_ENABLED" = "1" ]; then
		local sid snode
		for sid in $(uci -q show "$CONFIG" | grep "=socks$" | cut -d '.' -sf 2 | cut -d '=' -sf 1); do
			[ "$(config_n_get "$sid" enabled 0)" = "1" ] || continue
			snode=$(config_n_get "$sid" node)
			if node_needs_local_geodata "$snode"; then
				need_geo=1
				prefer_shunt="$snode"
				break
			fi
		done
	fi

	if [ "$need_geo" = "0" ] && [ "$ENABLED_ACLS" = "1" ]; then
		local aid anode
		for aid in $(uci -q show "$CONFIG" | grep "=acl_rule$" | cut -d '.' -sf 2 | cut -d '=' -sf 1); do
			[ "$(config_n_get "$aid" enabled 0)" = "1" ] || continue
			[ "$(config_n_get "$aid" use_global_config 0)" = "1" ] && continue
			anode=$(config_n_get "$aid" node)
			if node_needs_local_geodata "$anode"; then
				need_geo=1
				prefer_shunt="$anode"
				break
			fi
		done
	fi

	[ "$need_geo" = "1" ] || return 0

	local missing_geo=""
	[ ! -s "$geoip_path" ] && missing_geo="geoip"
	[ ! -s "$geosite_path" ] && missing_geo="${missing_geo:+$missing_geo,}geosite"
	[ -z "$missing_geo" ] && return 0

	echolog "检测到当前配置依赖本地 Geo 规则库且缺失 [${missing_geo}]，正在自动拉取到本地..."
	mkdir -p "${GEO_DIR%/}" 2>/dev/null

	local boot_socks="" boot_port="" boot_node=""
	if ! is_returnhome_mode; then
		boot_node=$(PASSWALL_PREFER_SHUNT="$prefer_shunt" lua -e "local s = require 'luci.passwall.util_simple_shunt'; print(s.get_bootstrap_proxy_node_id(os.getenv('PASSWALL_PREFER_SHUNT')) or '')" 2>/dev/null)
	fi
	if [ -n "$boot_node" ]; then
		boot_port=$(get_new_port 1090 tcp)
		if [ -n "$boot_port" ]; then
			NO_REC_PROCESS=1 run_socks flag=geo_boot node="$boot_node" bind=127.0.0.1 socks_port="$boot_port" config_file=geo_boot.json log_file=/dev/null
			local _w
			for _w in 1 2 3; do
				if [ "$(check_port_exists "$boot_port" tcp)" != "0" ]; then
					boot_socks="127.0.0.1:${boot_port}"
					break
				fi
				sleep 1
			done
		fi
	fi

	PASSWALL_BOOT_SOCKS="$boot_socks" lua "$APP_PATH/rule_update.lua" log "$missing_geo" auto_sync

	if [ -n "$boot_port" ]; then
		busybox pgrep -af "$TMP_BIN_PATH" | awk '/geo_boot\.json/{print $1}' | xargs -r kill -9 >/dev/null 2>&1
		rm -rf "$TMP_PATH/geo_boot"* "$TMP_PATH/direct_node_list"
	fi
}

wait_ntp_sync_on_boot() {
	[ "$1" = "boot" ] || return 0
	[ "$ENABLED_DEFAULT_ACL" = "1" ] || [ "$ENABLED_ACLS" = "1" ] || return 0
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

start() {
	busybox pgrep -f ${TMP_PATH}/bin > /dev/null 2>&1 && {
		logger -t PSW-RESTART "Upgrade or overload residue is detected, and the subprocess is being called to perform complete cleaning..."
		(stop "$1")
		sleep 2
	}
	mkdir -p /tmp/etc /tmp/log $TMP_PATH $TMP_BIN_PATH $TMP_SCRIPT_FUNC_PATH $TMP_ROUTE_PATH $TMP_ACL_PATH $TMP_PATH2
	set_cache_var "LOCAL_DNS" "$LOCAL_DNS"
	set_cache_var "AUTO_LOCAL_DNS" "${DEFAULT_DNS:-223.5.5.5}"
	get_config
	wait_ntp_sync_on_boot "$1"
	GEO_DIR=$(config_n_get @global_rules[0] v2ray_location_asset "/usr/share/v2ray/")
	ensure_local_geodata
	export XRAY_LOCATION_ASSET="$TMP_PATH2/geodata"
	mkdir -p "$XRAY_LOCATION_ASSET" 2>/dev/null
	local geo_file
	for geo_file in "${GEO_DIR%/}"/*.dat; do
		[ -f "$geo_file" ] || continue
		ln -sf "$geo_file" "$XRAY_LOCATION_ASSET/${geo_file##*/}" 2>/dev/null
	done
	export ENABLE_DEPRECATED_GEOSITE=true
	export ENABLE_DEPRECATED_GEOIP=true
	ulimit -n 65535
	start_socks
	start_failover
	nftflag=0
	USE_TABLES=""
	check_run_environment
	if [ "$ENABLED_DEFAULT_ACL" = 1 ] || [ "$ENABLED_ACLS" = 1 ]; then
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
		start_global || {
			echolog "全局节点启动失败，停止服务。"
			stop
			return 1
		}
		start_dns || {
			echolog "DNS 启动失败，停止服务。"
			stop
			return 1
		}
	}
	start_default_socks
	[ -n "$USE_TABLES" ] && source $APP_PATH/${USE_TABLES}.sh start
	set_cache_var "USE_TABLES" "$USE_TABLES"
	has_explicit_sysctl_one() {
		local key="$1"
		grep -Eh "^[[:space:]]*${key}[[:space:]]*=[[:space:]]*1([[:space:]]*(#.*)?)?$" /etc/sysctl.conf /etc/sysctl.d/*.conf 2>/dev/null | grep -q .
	}
	if [ "$ENABLED_DEFAULT_ACL" = 1 ] || [ "$ENABLED_ACLS" = 1 ]; then
		local _br_bak_file="/var/run/${CONFIG}_bridge_nf.bak"
		if [ ! -f "$_br_bak_file" ]; then
			bridge_nf_ipt=$(sysctl -e -n net.bridge.bridge-nf-call-iptables 2>/dev/null)
			bridge_nf_ip6t=$(sysctl -e -n net.bridge.bridge-nf-call-ip6tables 2>/dev/null)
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

	start_crontab "$1"
	lua -e "local api = require 'luci.passwall.api'; pcall(api.save_hot_reload_snapshot)" >/dev/null 2>&1
	echolog "运行完成！\n"

	if [ "$1" = "boot" ] && { [ "$ENABLED" = 1 ] || [ "$SOCKS_ENABLED" = "1" ] || [ "$ENABLED_ACLS" = 1 ]; }; then
		boot_catchup_subscriptions >/dev/null 2>&1 &
	fi
	return 0
}

stop() {
	clean_log
	eval_cache_var
	[ -n "$USE_TABLES" ] && source $APP_PATH/${USE_TABLES}.sh stop
	delete_ip2route
	busybox pgrep -af "${CONFIG}/monitor\.sh" | xargs -r kill -9 >/dev/null 2>&1
	busybox pgrep -f "sleep.*(6s|9s|58s)" | xargs -r kill -9 >/dev/null 2>&1
	busybox pgrep -af "${CONFIG}/" | awk '! /app\.sh|subscribe\.lua|rule_update\.lua|server_app\.lua|ujail/{print $1}' | xargs -r kill -9 >/dev/null 2>&1
	unset XRAY_LOCATION_ASSET
	stop_crontab "$1"
	rm -rf $GLOBAL_DNSMASQ_CONF
	rm -rf $GLOBAL_DNSMASQ_CONF_PATH
	[ "1" = "1" ] && {
		#restore logic
		bak_dnsmasq_dns_redirect=$(config_n_get @global[0] dnsmasq_dns_redirect)
		[ -n "${bak_dnsmasq_dns_redirect}" ] && {
			uci -q set dhcp.@dnsmasq[0].dns_redirect="${bak_dnsmasq_dns_redirect}"
			uci -q commit dhcp
			uci -q delete ${CONFIG}.@global[0].dnsmasq_dns_redirect
			uci -q commit ${CONFIG}
		}
		if [ -z "${ACL_default_dns_port}" ] || [ -n "${bak_dnsmasq_dns_redirect}" ]; then
			if uci -q get dhcp.@dnsmasq[0].addnmount 2>/dev/null | grep -qF "${GLOBAL_DNSMASQ_CONF_PATH}"; then
				uci -q del_list dhcp.@dnsmasq[0].addnmount="${GLOBAL_DNSMASQ_CONF_PATH}"
				uci -q commit dhcp
			fi
			# 重启前后都由全局代理使用系统 dnsmasq 时，交给 start_dns() 加载新配置。
			# 单独停服、禁用全局代理、切换模式或启动失败时，由 stop() 恢复系统 DNS。
			local restart_dnsmasq=1
			if [ "${PASSWALL_RESTART:-0}" = "1" ] && [ "$ENABLED_DEFAULT_ACL" = "1" ] && [ -z "$ACL_default_dns_port" ] &&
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
		else
			[ -n "${bak_bridge_nf_ipt}" ] && sysctl -w net.bridge.bridge-nf-call-iptables=${bak_bridge_nf_ipt} >/dev/null 2>&1
			[ -n "${bak_bridge_nf_ip6t}" ] && sysctl -w net.bridge.bridge-nf-call-ip6tables=${bak_bridge_nf_ip6t} >/dev/null 2>&1
		fi
	}
	rm -rf $TMP_PATH
	echolog "清空并关闭相关程序和缓存完成。"
	exit 0
}

get_config() {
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
	REDIR_PORT=$(echo $(get_new_port 1041 tcp,udp))
	[ -n "$REDIR_PORT" ] && set_cache_var "reserved_socks_port_${REDIR_PORT}" "1"
	NODE=$(config_n_get @global[0] node)

	[ "$ENABLED" = 1 ] && {
		if [ -n "$NODE" ] && { [ "$(config_get_type $NODE)" = "nodes" ] || { [ "$(config_get_type $NODE)" = "socks" ] && [ "$(config_n_get $NODE node)" != "default" ]; }; }; then
			ENABLED_DEFAULT_ACL=1
		fi
	}
	ENABLED_ACLS=$(config_n_get @global[0] acl_enable 0)
	set_cache_var ENABLED_DEFAULT_ACL $ENABLED_DEFAULT_ACL
	set_cache_var ENABLED_ACLS $ENABLED_ACLS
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
	TCP_REDIR_PORTS=$(config_n_get @global_forwarding[0] tcp_redir_ports '80,443')
	UDP_REDIR_PORTS=$(config_n_get @global_forwarding[0] udp_redir_ports '1:65535')
	TCP_NO_REDIR_PORTS=$(config_n_get @global_forwarding[0] tcp_no_redir_ports 'disable')
	UDP_NO_REDIR_PORTS=$(config_n_get @global_forwarding[0] udp_no_redir_ports 'disable')
	TCP_PROXY_DROP_PORTS="disable"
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
	SIMPLE_DNS_PASSTHROUGH=0
	DNS_MODE=$(config_n_get @global[0] dns_mode sing-box)
	DNS_MODE_AUTO=$(config_n_get @global[0] dns_mode_auto 1)
	if [ "$DNS_MODE_AUTO" != "0" ] && [ "$DNS_MODE" != "tcp" ] && [ "$DNS_MODE" != "udp" ]; then
		local _dns_ref_node="$NODE"
		[ "$(config_get_type "$_dns_ref_node")" = "socks" ] && _dns_ref_node=$(config_n_get "$_dns_ref_node" node)
		local _dns_ref_type=$(echo $(config_n_get "$_dns_ref_node" type) | tr 'A-Z' 'a-z')
		if [ "$_dns_ref_type" = "xray" ] && [ -n "$XRAY_BIN" ]; then
			DNS_MODE="xray"
		elif [ "$_dns_ref_type" = "sing-box" ] && [ -n "$SINGBOX_BIN" ]; then
			DNS_MODE="sing-box"
		elif [ -n "$SINGBOX_BIN" ] && [ "$SINGBOX_VER_OK" = "1" ]; then
			DNS_MODE="sing-box"
		elif [ -n "$XRAY_BIN" ]; then
			DNS_MODE="xray"
		elif [ -n "$SINGBOX_BIN" ]; then
			DNS_MODE="sing-box"
		else
			DNS_MODE="tcp"
		fi
	elif { [ "$DNS_MODE" = "sing-box" ] && [ -z "$SINGBOX_BIN" ]; } || { [ "$DNS_MODE" = "xray" ] && [ -z "$XRAY_BIN" ]; }; then
		if [ -n "$SINGBOX_BIN" ] && [ "$SINGBOX_VER_OK" = "1" ]; then
			DNS_MODE="sing-box"
		elif [ -n "$XRAY_BIN" ]; then
			DNS_MODE="xray"
		elif [ -n "$SINGBOX_BIN" ]; then
			DNS_MODE="sing-box"
		else
			DNS_MODE="tcp"
		fi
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
		local _raw_rdot=$(config_n_get @global[0] remote_dns_dot "${REMOTE_DNS}")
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
		local _raw_rdot=$(config_n_get @global[0] remote_dns_dot "${REMOTE_DNS}")
		EFFECTIVE_REMOTE_DOT=$(resolve_effective_dot_doq "$_raw_rdot" "0" "$_init_v2_proto")
		EFFECTIVE_REMOTE_DOH=$(resolve_effective_doh "$(config_n_get @global[0] remote_dns_doh "https://1.1.1.1/dns-query")" "0" "$_init_v2_proto")
	fi
	if [ "$ENABLED_DEFAULT_ACL" = "1" ] && [ "$(config_n_get $NODE protocol)" = "_shunt" ] && [ "$(config_n_get $NODE simple_takeover 1)" = "1" ]; then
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
		local _kb_res=$(lua -e "local s = require 'luci.passwall.util_simple_shunt'; local ok, r = s.check_kernel_bypass_safety('$NODE'); print((ok and '1|' or '0|') .. tostring(r or ''))" 2>/dev/null)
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
	set_cache_var "SIMPLE_KERNEL_BYPASS_REASON" "${_kb_reason:-off}"
	if [ "$SIMPLE_DNS_PASSTHROUGH" = "1" ]; then
		set_cache_var "GLOBAL_DNS_BACKEND" "passthrough"
	else
		set_cache_var "GLOBAL_DNS_BACKEND" "chinadns-ng"
	fi
	FILTER_PROXY_IPV6=$(config_n_get @global[0] filter_proxy_ipv6 1)
	DNS_REDIRECT=$(config_n_get @global[0] dns_redirect 1)
	DNS_COOP_ENABLE=$(config_n_get @global[0] dns_coop_enable 0)
	DNS_COOP_PORT=$(config_n_get @global[0] dns_coop_port 1153)
	PROXY_ENGINE=$(config_n_get @global_forwarding[0] proxy_engine standard)
	if [ "$PROXY_ENGINE" = "tun_hybrid" ] || [ "$PROXY_ENGINE" = "tun_full" ]; then
		local _g_ntype=$(echo $(config_n_get "$NODE" type) | tr 'A-Z' 'a-z')
		local _g_can_sb=0
		if [ "$_g_ntype" = "sing-box" ] || { { [ "$_g_ntype" = "socks" ] || [ "$(config_get_type "$NODE")" = "socks" ]; } && [ "$DNS_MODE" = "sing-box" ]; }; then
			_g_can_sb=1
		fi
		if [ ! -c /dev/net/tun ] || [ -z "$SINGBOX_BIN" ] || [ "$SINGBOX_VER_OK" != "1" ] || { [ -n "$NODE" ] && [ "$_g_can_sb" != "1" ]; }; then
			[ -n "$NODE" ] && [ "$ENABLED_DEFAULT_ACL" = "1" ] && echolog "  * 透明代理引擎：当前主节点核心非 Sing-Box 或缺少 /dev/net/tun，自动回退至标准模式"
			PROXY_ENGINE="standard"
		elif [ "$PROXY_ENGINE" = "tun_full" ]; then
			TCP_PROXY_WAY="tproxy"
		fi
	fi
	set_cache_var "DNS_COOP_ENABLE" "$DNS_COOP_ENABLE"
	set_cache_var "PROXY_ENGINE" "$PROXY_ENGINE"

	REDIRECT_LIST="socks ssr sing-box xray naiveproxy hysteria2"
	TPROXY_LIST="socks ssr sing-box xray hysteria2"

	NEXT_DNS_LISTEN_PORT=$(get_new_port 15353 tcp,udp)
	TUN_DNS="127.0.0.1#${NEXT_DNS_LISTEN_PORT}"
	DNS_CACHE=0
	DIRECT_DNS_QUERY_STRATEGY="UseIP"
	REMOTE_DNS_QUERY_STRATEGY="UseIP"
	[ "$FILTER_PROXY_IPV6" = "1" ] && REMOTE_DNS_QUERY_STRATEGY="UseIPv4"

	IPT_APPEND_DNS=${LOCAL_DNS}

	DNSMASQ_CONF_DIR=/tmp/dnsmasq.d
	DEFAULT_DNSMASQ_CFGID="$(uci -q show "dhcp.@dnsmasq[0]" | awk 'NR==1 {split($0, conf, /[.=]/); print conf[2]}')"
	if [ -f "/var/etc/dnsmasq.conf.$DEFAULT_DNSMASQ_CFGID" ]; then
		DNSMASQ_CONF_DIR="$(awk -F '=' '/^conf-dir=/ {print $2}' "/var/etc/dnsmasq.conf.$DEFAULT_DNSMASQ_CFGID")"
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

	DEFAULT_DNS=$(uci show dhcp.@dnsmasq[0] | grep "\.server=" | awk -F '=' '{print $2}' | sed "s/'//g" | tr ' ' '\n' | grep -v "\/" | sed ':label;N;s/\n/,/;b label')
	[ -z "${DEFAULT_DNS}" ] && [ "$(echo $ISP_DNS | tr ' ' '\n' | wc -l)" -ge 1 ] && DEFAULT_DNS=$(echo -n $ISP_DNS | tr ' ' '\n' | tr '\n' ',' | sed 's/,$//')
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
run_sidecar() {
	local core flag config_file
	eval_set_val "$@"
	[ -n "$config_file" ] && [ -f "$config_file" ] || return 1
	case "$core" in
		xray)
			local _xbin=$(first_type $(config_n_get @global_app[0] xray_file) xray)
			[ -n "$_xbin" ] || return 1
			ln_run "$_xbin" "xray_sidecar_${flag:-global}" "/dev/null" run -c "$config_file"
		;;
		sing-box)
			local _sbin=$(first_type $(config_n_get @global_app[0] sing_box_file) sing-box)
			[ -n "$_sbin" ] || return 1
			ln_run "$_sbin" "sing-box_sidecar_${flag:-global}" "/dev/null" run -c "$config_file"
		;;
	esac
}

try_hot_reload() {
	lua -e "local api = require 'luci.passwall.api'; os.exit(api.try_clash_api_hot_reload() and 0 or 1)" >/dev/null 2>&1
}

case $arg1 in
run_socks)
	run_socks "$@"
	;;
run_sidecar)
	run_sidecar "$@"
	;;
try_hot_reload)
	try_hot_reload
	exit $?
	;;
socks_node_switch)
	socks_node_switch "$@"
	;;
start_crontab)
	ENABLED=$(config_n_get @global[0] enabled 0)
	SOCKS_ENABLED=$(config_n_get @global[0] socks_enabled 0)
	ENABLED_ACLS=$(config_n_get @global[0] acl_enable 0)
	ENABLED_DEFAULT_ACL=$(get_cache_var "ENABLED_DEFAULT_ACL")
	start_crontab "$@"
	;;
start)
	start "$@"
	;;
stop)
	stop "$@"
	;;
esac
