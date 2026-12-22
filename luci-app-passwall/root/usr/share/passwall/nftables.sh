#!/bin/sh

DIR="$(cd "$(dirname "$0")" && pwd)"
MY_PATH=$DIR/nftables.sh
UTILS_PATH=$DIR/utils.sh
[ -z "$(command -v config_n_get)" ] && [ -f "$UTILS_PATH" ] && . "$UTILS_PATH"
NFTABLE_NAME="inet passwall"
NFTSET_LOCAL="psw_local"
NFTSET_WAN="psw_wan"
NFTSET_LAN="psw_lan"
NFTSET_LAN_PROXY="psw_lan_proxy"
NFTSET_VPS="psw_vps"
NFTSET_SHUNT="psw_shunt"
NFTSET_GFW="psw_gfw"
NFTSET_CHN="psw_chn"
NFTSET_BLACK="psw_black"
NFTSET_WHITE="psw_white"
NFTSET_BLOCK="psw_block"

NFTSET_LOCAL6="psw_local6"
NFTSET_WAN6="psw_wan6"
NFTSET_LAN6="psw_lan6"
NFTSET_LAN_PROXY6="psw_lan_proxy6"
NFTSET_VPS6="psw_vps6"
NFTSET_SHUNT6="psw_shunt6"
NFTSET_GFW6="psw_gfw6"
NFTSET_CHN6="psw_chn6"
NFTSET_BLACK6="psw_black6"
NFTSET_WHITE6="psw_white6"
NFTSET_BLOCK6="psw_block6"

# IPv4 static sets
#Keep the variable names consistent with those in `nft_rule_dual`\rule_update.lua
NFTSET_CHN_STATIC="${NFTSET_CHN}_static"
NFTSET_BLACK_STATIC="${NFTSET_BLACK}_static"
NFTSET_WHITE_STATIC="${NFTSET_WHITE}_static"
NFTSET_BLOCK_STATIC="${NFTSET_BLOCK}_static"
NFTSET_SHUNT_STATIC="${NFTSET_SHUNT}_static"

# IPv6 static sets
#Keep the variable names consistent with those in `nft_rule_dual`\rule_update.lua
NFTSET_CHN6_STATIC="${NFTSET_CHN6}_static"
NFTSET_BLACK6_STATIC="${NFTSET_BLACK6}_static"
NFTSET_WHITE6_STATIC="${NFTSET_WHITE6}_static"
NFTSET_BLOCK6_STATIC="${NFTSET_BLOCK6}_static"
NFTSET_SHUNT6_STATIC="${NFTSET_SHUNT6}_static"

# ASCII code for PSW1.Use whatever,just not the same.
# Keep the 0x00ff0000 field clear to avoid Tailscale connmark restoration.
FWMARK="0x50005731"
TUN_FWMARK="0x50005732"

FWI=$(uci -q get firewall.passwall.path 2>/dev/null)
FAKE_IP="198.18.0.0/16"
FAKE_IP_6="2001:2::/48"

EXCLUDE_VPSIP="^(0\.0\.0\.0|127\.0\.0\.1|1\.1\.1\.1|1\.1\.1\.2|8\.8\.8\.8|8\.8\.4\.4|9\.9\.9\.9)$"

factor() {
	local ports="$1"
	if [ -z "$1" ] || [ -z "$2" ] || [ "$ports" = "1:65535" ] || [ "$ports" = "disable" ]; then
		echo ""
	# acl mac address
	elif echo "$1" | grep -qE '([A-Fa-f0-9]{2}:){5}[A-Fa-f0-9]{2}'; then
		echo "$2 {$1}"
	else
		ports=$(echo "$ports" | tr -d ' ' | sed 's/:/-/g' | tr ',' '\n' | awk '!a[$0]++' | grep -v '^$')
		[ -z "$ports" ] && { echo ""; return; }
		if echo "$ports" | grep -q '^1-65535$'; then
			echo ""
			return
		fi
		local port
		local port_list=""
		for port in $ports; do
			port_list="${port_list},$port"
		done
		port_list="${port_list#,}"
		echo "$2 {$port_list}"
	fi
}

insert_rule_before() {
	[ $# -ge 4 ] || {
		return 1
	}
	local table_name="${1}"; shift
	local chain_name="${1}"; shift
	local keyword="${1}"; shift
	local rule="${1}"; shift
	local default_index="${1}"; shift
	default_index=${default_index:-0}
	local _index=$(nft -a list chain $table_name $chain_name 2>/dev/null | grep "$keyword" | awk -F '# handle ' '{print$2}' | head -n 1 | awk '{print $1}')
	if [ -z "${_index}" ] && [ "${default_index}" = "0" ]; then
		nft "add rule $table_name $chain_name $rule"
	else
		if [ -z "${_index}" ]; then
			_index=${default_index}
		fi
		nft "insert rule $table_name $chain_name position $_index $rule"
	fi
}

insert_rule_after() {
	[ $# -ge 4 ] || {
		return 1
	}
	local table_name="${1}"; shift
	local chain_name="${1}"; shift
	local keyword="${1}"; shift
	local rule="${1}"; shift
	local default_index="${1}"; shift
	default_index=${default_index:-0}
	local _index=$(nft -a list chain $table_name $chain_name 2>/dev/null | grep "$keyword" | awk -F '# handle ' '{print$2}' | head -n 1 | awk '{print $1}')
	if [ -z "${_index}" ] && [ "${default_index}" = "0" ]; then
		nft "add rule $table_name $chain_name $rule"
	else
		if [ -z "${_index}" ]; then
			_index=${default_index}
		fi
		nft "add rule $table_name $chain_name position $_index $rule"
	fi
}

RULE_LAST_INDEX() {
	[ $# -ge 3 ] || {
		echolog "索引列举方式不正确（nftables），终止执行！"
		return 1
	}
	local table_name="${1}"; shift
	local chain_name="${1}"; shift
	local keyword="${1}"; shift
	local default="${1:-0}"; shift
	local _index=$(nft -a list chain $table_name $chain_name 2>/dev/null | grep "$keyword" | awk -F '# handle ' '{print$2}' | head -n 1 | awk '{print $1}')
	echo "${_index:-${default}}"
}

REDIRECT() {
	local _tun_m=$(get_cache_var "ACTIVE_TUN_MODE")
	if [ -n "$_tun_m" ] && [ -n "$REDIR_PORT" ] && [ "$1" = "$REDIR_PORT" ]; then
		if [ "$_tun_m" = "tun_full" ] || { [ "$_tun_m" = "tun_hybrid" ] && [ -n "$2" ]; }; then
			echo "counter meta mark ${FWMARK} meta mark set ${TUN_FWMARK} accept"
			return
		fi
	fi
	local s="counter redirect"
	[ -n "$1" ] && {
		local s="$s to :$1"
		[ "$2" = "TPROXY" ] && {
			s="counter meta mark ${FWMARK} tproxy to :$1"
		}
		[ "$2" = "TPROXY4" ] && {
			s="counter meta mark ${FWMARK} tproxy ip to :$1"
		}
		[ "$2" = "TPROXY6" ] && {
			s="counter meta mark ${FWMARK} tproxy ip6 to :$1"
		}
	}
	echo $s
}

gen_nft_tables() {
	if ! nft list table "$NFTABLE_NAME" >/dev/null 2>&1; then
		nft -f - <<-EOF
		table $NFTABLE_NAME {
			chain dstnat {
				type nat hook prerouting priority dstnat - 1; policy accept;
			}
			chain mangle_prerouting {
				type filter hook prerouting priority mangle - 1; policy accept;
			}
			chain mangle_output {
				type route hook output priority mangle - 1; policy accept;
			}
			chain nat_output {
				type nat hook output priority -1; policy accept;
			}
		}
		EOF
	fi
}

nft_rule_dual() {
	local chain_name="${1}"
	local match_condition="${2}"
	local target_set="${3}"
	local final_action="${4}"
	# 第5个参数是为 ACL 复用 NFTSET_BLACK_STATIC 准备的
	nft "add rule $NFTABLE_NAME $chain_name $match_condition @${target_set} ${final_action}"
	local static_set="${5:-${target_set}_static}"
	nft "add rule $NFTABLE_NAME $chain_name $match_condition @${static_set} ${final_action}"
}

# Avoid terminal stdin or open-ended pipes to prevent hanging.
insert_nftset() {
	local nftset_name="${1}"; shift
	[ -n "$nftset_name" ] || return 0

	awk -v n="$nftset_name" -v t="$NFTABLE_NAME" '
		BEGIN {
			RS = "[ \t\n\r]+"
			ORS = ""
		}
		$0 != "" {
			if (!first) {
				printf "add element %s %s { \n", t, n
				first = 1
			} else {
				print ",\n"
			}
			printf " %s", $0
		}
		END {
			if (first) {
				print "\n }\n"
			}
		}' | nft -f -
}

gen_nftset() {
	local nftset_name="${1}"; shift
	local ip_type="${1}"; shift
	#  0 - don't set default timeout
	local timeout_argument_set="${1}"; shift
	local gc_interval_time="1h"

	if ! nft list set $NFTABLE_NAME $nftset_name >/dev/null 2>&1; then
		if [ "$timeout_argument_set" = "0" ]; then
			nft "add set $NFTABLE_NAME $nftset_name { type $ip_type; flags interval; auto-merge; }"
		else
			nft "add set $NFTABLE_NAME $nftset_name { type $ip_type; flags interval, timeout; timeout $timeout_argument_set; gc-interval $gc_interval_time; }"
		fi
	fi
}

get_jump_nft() {
	case "$1" in
	direct)
		echo "mark != ${FWMARK} counter return"
		;;
	proxy)
		if [ -n "$2" ] && [ -n "$(echo $2 | grep "^counter")" ]; then
			echo "$2"
		else
			echo "$(REDIRECT $2 $3)"
		fi
		;;
	esac
}

load_acl() {
	{ [ "$ENABLED_ACLS" = "1" ] || { [ "$ENABLED_DEFAULT_ACL" = "1" ] && [ "$CLIENT_PROXY" = "1" ]; }; } && echolog "  - 访问控制："
	[ "$ENABLED_ACLS" = 1 ] && {
		acl_app
		for sid in $(ls -F ${TMP_ACL_PATH} | grep '/$' | awk -F '/' '{print $1}' | grep -v 'default'); do
			eval "$(uci -q show "${CONFIG}.${sid}" | cut -d'.' -sf 3-)"

			use_global_config=${use_global_config:-0}
			mode=${mode:-0}
			tcp_no_redir_ports=${tcp_no_redir_ports:-default}
			udp_no_redir_ports=${udp_no_redir_ports:-default}
			tcp_proxy_drop_ports=${tcp_proxy_drop_ports:-default}
			udp_proxy_drop_ports=${udp_proxy_drop_ports:-default}
			tcp_redir_ports=${tcp_redir_ports:-default}
			udp_redir_ports=${udp_redir_ports:-default}
			use_direct_list=${use_direct_list:-1}
			use_proxy_list=${use_proxy_list:-1}
			use_block_list=${use_block_list:-1}
			use_gfw_list=${use_gfw_list:-1}
			chn_list=${chn_list:-direct}
			tcp_proxy_mode=${tcp_proxy_mode:-proxy}
			udp_proxy_mode=${udp_proxy_mode:-proxy}
			[ "$mode" = "0" ] && {
				tcp_no_redir_ports="1:65535"
				udp_no_redir_ports="1:65535"
			}
			[ "$tcp_no_redir_ports" = "default" ] && tcp_no_redir_ports=$TCP_NO_REDIR_PORTS
			[ "$udp_no_redir_ports" = "default" ] && udp_no_redir_ports=$UDP_NO_REDIR_PORTS
			[ "$tcp_proxy_drop_ports" = "default" ] && tcp_proxy_drop_ports=$TCP_PROXY_DROP_PORTS
			[ "$udp_proxy_drop_ports" = "default" ] && udp_proxy_drop_ports=$UDP_PROXY_DROP_PORTS
			[ "$tcp_redir_ports" = "default" ] && tcp_redir_ports=$TCP_REDIR_PORTS
			[ "$udp_redir_ports" = "default" ] && udp_redir_ports=$UDP_REDIR_PORTS
			[ "$tcp_redir_ports" = "disable" ] && tcp_no_redir_ports="1:65535"
			[ "$udp_redir_ports" = "disable" ] && udp_no_redir_ports="1:65535"

			[ -n "$(get_cache_var "ACL_${sid}_node")" ] && node=$(get_cache_var "ACL_${sid}_node")
			[ -n "$(get_cache_var "ACL_${sid}_redir_port")" ] && {
				tcp_port=$(get_cache_var "ACL_${sid}_redir_port")
				udp_port=$tcp_port
			}
			[ -n "$(get_cache_var "ACL_${sid}_dns_port")" ] && dns_redirect_port=$(get_cache_var "ACL_${sid}_dns_port")
			[ -n "$(get_cache_var "ACL_${sid}_fakedns")" ] && use_fakedns=$(get_cache_var "ACL_${sid}_fakedns")
			local acl_core_drop=$(get_cache_var "ACL_${sid}_core_drop_ports")

			if [ "$(get_cache_var "ACL_${sid}_default")" = "1" ] || [ "$node" = "default" ]; then
				use_global_config=1
				unset node
			fi

			[ -n "$node" ] && {
				if [ "$(config_get_type $node)" = "socks" ]; then
					node_remark="Socks 配置($(config_n_get $node port) 端口)"
				else
					node_remark=$(config_n_get $node remarks)
				fi
			}
			use_shunt_node=0
			local acl_kernel_bypass=0
			[ -n "$node" ] && [ "$(config_n_get $node protocol)" = "_shunt" ] && {
				use_shunt_node=1
				[ "${use_global_config}" = "0" ] && [ "$(config_n_get $node simple_takeover 1)" = "1" ] && {
					use_direct_list=0
					use_proxy_list=0
					use_block_list=0
					use_gfw_list=0
					chn_list=0
					tcp_proxy_mode="proxy"
					udp_proxy_mode="proxy"
					use_shunt_node=0
					local _akb=$(lua -e "local s = require 'luci.passwall.util_simple_shunt'; local ok = s.check_kernel_bypass_safety('$node'); print(ok and '1' or '0')" 2>/dev/null)
					[ "$_akb" = "1" ] && acl_kernel_bypass=1
				}
			}

			[ "${use_global_config}" = "1" ] && {
				if [ "$(config_get_type $NODE)" = "socks" ]; then
					node_remark="Socks 配置($(config_n_get $NODE port) 端口)"
				else
					node_remark=$(config_n_get $NODE remarks)
				fi
				use_direct_list=${USE_DIRECT_LIST}
				use_proxy_list=${USE_PROXY_LIST}
				use_block_list=${USE_BLOCK_LIST}
				use_gfw_list=${USE_GFW_LIST}
				chn_list=${CHN_LIST}
				tcp_proxy_mode=${TCP_PROXY_MODE}
				udp_proxy_mode=${UDP_PROXY_MODE}
				use_shunt_node=${USE_SHUNT_NODE}
				acl_kernel_bypass=${SIMPLE_KERNEL_BYPASS:-0}
				dns_redirect_port=${DNS_REDIRECT_PORT}
				black_set_name=${NFTSET_BLACK}
				black6_set_name=${NFTSET_BLACK6}
				gfw_set_name=${NFTSET_GFW}
				gfw6_set_name=${NFTSET_GFW6}
				shunt_set_name=${NFTSET_SHUNT}
				shunt_set_name_static=${NFTSET_SHUNT_STATIC}
				shunt6_set_name=${NFTSET_SHUNT6}
				shunt6_set_name_static=${NFTSET_SHUNT6_STATIC}
				use_fakedns=${USE_FAKEDNS}
			}

			_acl_list=${TMP_ACL_PATH}/${sid}/source_list

			for i in $(cat $_acl_list); do
				local _ipt_source _ipv4 _ipv6
				local msg
				if [ -n "${interface}" ]; then
					local gateway device
					network_get_gateway gateway "${interface}"
					network_get_device device "${interface}"
					# network_get_device returns empty for non-UP interfaces (e.g. auto='0').
					# Try ubus directly, then check if the name is a kernel device.
					[ -z "${device}" ] && device=$(ubus call "network.interface.${interface}" status 2>/dev/null | jsonfilter -e '@.device' 2>/dev/null)
					[ -z "${device}" ] && [ -d "/sys/class/net/${interface}" ] && device="${interface}"
					[ -z "${device}" ] && device="${interface}"
					_ipt_source="iifname ${device} "
					msg="源接口【${device}】，"
				else
					msg="源接口【所有】，"
				fi
				if [ -n "$(echo ${i} | grep '^iprange:')" ]; then
					_iprange=$(echo ${i} | sed 's#iprange:##g')
					_ipt_source=$(factor ${_iprange} "${_ipt_source}ip saddr")
					msg="${msg}IP range【${_iprange}】，"
					_ipv4="1"
					unset _iprange
				elif [ -n "$(echo ${i} | grep '^ipset:')" ]; then
					_ipset=$(echo ${i} | sed 's#ipset:##g')
					_ipt_source="${_ipt_source}ip saddr @${_ipset}"
					msg="${msg}NFTset【${_ipset}】，"
					unset _ipset
				elif [ -n "$(echo ${i} | grep '^ip:')" ]; then
					_ip=$(echo ${i} | sed 's#ip:##g')
					_ipt_source=$(factor ${_ip} "${_ipt_source}ip saddr")
					msg="${msg}IP【${_ip}】，"
					_ipv4="1"
					unset _ip
				elif [ -n "$(echo ${i} | grep '^ip6:')" ]; then
					_ip6=$(echo ${i} | sed 's#ip6:##g')
					_ipt_source=$(factor ${_ip6} "${_ipt_source}ip6 saddr")
					msg="${msg}IPv6【${_ip6}】，"
					_ipv6="1"
					unset _ip6
				elif [ -n "$(echo ${i} | grep '^mac:')" ]; then
					_mac=$(echo ${i} | sed 's#mac:##g')
					_ipt_source=$(factor ${_mac} "${_ipt_source}ether saddr")
					msg="${msg}MAC【${_mac}】，"
					unset _mac
				elif [ -n "$(echo ${i} | grep '^any')" ]; then
					msg="${msg}所有设备，"
				else
					continue
				fi
				msg="【$remarks】，${msg}"

				[ "$tcp_no_redir_ports" != "disable" ] && {
					if ! has_1_65535 "$tcp_no_redir_ports"; then
						[ "$_ipv6" != "1" ] && nft "add rule $NFTABLE_NAME $nft_prerouting_chain ${_ipt_source} ip protocol tcp $(factor $tcp_no_redir_ports "tcp dport") counter return comment \"$remarks\""
						[ "$_ipv4" != "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 ${_ipt_source} meta l4proto tcp $(factor $tcp_no_redir_ports "tcp dport") counter return comment \"$remarks\""
						echolog "     - ${msg}不代理 TCP 端口[${tcp_no_redir_ports}]"
					else
						#结束时会return，无需加多余的规则。
						unset tcp_port
						echolog "     - ${msg}不代理所有 TCP 端口"
					fi
				}

				[ "$udp_no_redir_ports" != "disable" ] && {
					if ! has_1_65535 "$udp_no_redir_ports"; then
						[ "$_ipv6" != "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp ${_ipt_source} $(factor $udp_no_redir_ports "udp dport") counter return comment \"$remarks\""
						[ "$_ipv4" != "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp ${_ipt_source} $(factor $udp_no_redir_ports "udp dport") counter return comment \"$remarks\"" 2>/dev/null
						echolog "     - ${msg}不代理 UDP 端口[${udp_no_redir_ports}]"
					else
						#结束时会return，无需加多余的规则。
						unset udp_port
						echolog "     - ${msg}不代理所有 UDP 端口"
					fi
				}

				local dns_redirect
				[ $(config_n_get @global[0] dns_redirect "1") = "1" ] && dns_redirect=53
				local _acl_is_rh=0
				local _glob_is_rh=0
				is_returnhome_mode && _glob_is_rh=1
				if [ "$chn_list" = "proxy" ]; then
					_acl_is_rh=1
				elif [ "$_glob_is_rh" = "1" ] && [ "$chn_list" = "0" ] && [ "${use_gfw_list:-0}" = "0" ] && [ "$tcp_proxy_mode" != "disable" ]; then
					_acl_is_rh=1
				fi
				local _acl_black_static="$NFTSET_BLACK_STATIC"
				local _acl_black6_static="$NFTSET_BLACK6_STATIC"
				if ([ -n "$tcp_port" ] && [ -n "${tcp_proxy_mode}" ]) || ([ -n "$udp_port" ] && [ -n "${udp_proxy_mode}" ]); then
					[ "${use_proxy_list}" = "1" ] && {
						[ "${use_global_config}" = "0" ] && {
							black_set_name="psw_${sid}_black"
							black6_set_name="psw_${sid}_black6"
							gen_nftset $black_set_name ipv4_addr "2d"
							gen_nftset $black6_set_name ipv6_addr "2d"
							if [ "$_acl_is_rh" != "$_glob_is_rh" ]; then
								_acl_black_static="psw_${sid}_black_static"
								_acl_black6_static="psw_${sid}_black6_static"
								gen_nftset $_acl_black_static ipv4_addr 0
								gen_nftset $_acl_black6_static ipv6_addr 0
								filter_stock_user_ip_rules proxy_ip "$_acl_is_rh" | grep -E "$IPv4_REGEX" | insert_nftset $_acl_black_static
								filter_stock_user_ip_rules proxy_ip "$_acl_is_rh" | grep -E "$IPv6_REGEX" | insert_nftset $_acl_black6_static
							fi
						}
					}
					[ "${use_gfw_list}" = "1" ] && {
						[ "${use_global_config}" = "0" ] && {
							gfw_set_name="psw_${sid}_gfw"
							gfw6_set_name="psw_${sid}_gfw6"
							gen_nftset $gfw_set_name ipv4_addr "2d"
							gen_nftset $gfw6_set_name ipv6_addr "2d"
						}
					}
					{ [ "${use_shunt_node}" = "1" ] || [ "${acl_kernel_bypass}" = "1" ]; } && {
						[ "${use_global_config}" = "0" ] && {
							shunt_set_name="psw_${sid}_shunt"
							shunt_set_name_static="psw_${sid}_shunt_static"
							shunt6_set_name="psw_${sid}_shunt6"
							shunt6_set_name_static="psw_${sid}_shunt6_static"
							gen_nftset $shunt_set_name ipv4_addr "2d"
							gen_nftset $shunt_set_name_static ipv4_addr 0
							gen_nftset $shunt6_set_name ipv6_addr "2d"
							gen_nftset $shunt6_set_name_static ipv6_addr 0
							# 预加载分流规则 ip 到 nftset
							local shunt_id r_target r_inb
							local eff_def=$(lua -e "local api = require 'luci.passwall.api'; local s = require 'luci.passwall.util_simple_shunt'; print(s.get_effective_default_node(api.uci_get_c('$node')) or '_direct')" 2>/dev/null)
							local spl_ids=$(uci show $CONFIG | grep "=simple_shunt_rule" | awk -F '.' '{print $2}' | awk -F '=' '{print $1}')
							for shunt_id in $spl_ids; do
								[ "$(config_n_get ${shunt_id} enabled 1)" = "0" ] && continue
								[ "$(config_n_get ${shunt_id} invert 0)" = "1" ] && continue
								[ -n "$(uci -q get $CONFIG.$shunt_id.sources)" ] && continue
								[ -n "$(config_n_get ${shunt_id} port)" ] && continue
								[ -n "$(uci -q get $CONFIG.$shunt_id.protocol)" ] && continue
								r_inb="$(uci -q get $CONFIG.$shunt_id.inbound)"
								[ -n "$r_inb" ] && ! echo " $r_inb " | grep -q " tproxy " && continue
								r_target=$(config_n_get ${shunt_id} node)
								[ "$r_target" = "_default" ] && r_target="$eff_def"
								[ -z "$r_target" ] || [ "$r_target" = "_direct" ] && continue
								uci -q get $CONFIG.$shunt_id.ip_cidrs | tr ' ,;\t' '\n' | sed 's/#.*//' | grep -E "$IPv4_REGEX" | insert_nftset $shunt_set_name_static
								uci -q get $CONFIG.$shunt_id.ip_cidrs | tr ' ,;\t' '\n' | sed 's/#.*//' | grep -E "$IPv6_REGEX" | insert_nftset $shunt6_set_name_static
							done
						}
					}
					[ -n "${dns_redirect_port}" ] && dns_redirect=${dns_redirect_port}
				else
					[ -n "${DIRECT_DNSMASQ_PORT}" ] && dns_redirect=${DIRECT_DNSMASQ_PORT}
				fi

				if [ -n "$dns_redirect" ]; then
					if { [ -n "$tcp_port" ] && [ -n "${tcp_proxy_mode}" ]; } || { [ -n "$udp_port" ] && [ -n "${udp_proxy_mode}" ]; }; then
						if [ "$(config_n_get @global[0] dns_redirect "1")" = "1" ]; then
							[ "$_ipv6" != "1" ] && {
								nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp ${_ipt_source} udp dport 853 counter reject comment \"$remarks\""
								nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol tcp ${_ipt_source} tcp dport 853 counter reject comment \"$remarks\""
								[ -z "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME PSW_NAT ip protocol tcp ${_ipt_source} tcp dport 853 counter reject comment \"$remarks\""
							}
							[ "$_ipv4" != "1" ] && nft "add rule $NFTABLE_NAME PSW_DNS_BLOCK6 ${_ipt_source} meta l4proto { tcp, udp } th dport 853 counter reject comment \"$remarks\""
						fi
					fi
					[ "$_ipv6" != "1" ] && {
						nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp ${_ipt_source} udp dport 123 counter return comment \"$remarks\""
						nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp ${_ipt_source} udp dport 53 counter return comment \"$remarks\""
						nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol tcp ${_ipt_source} tcp dport 53 counter return comment \"$remarks\""
					}
					[ "$_ipv4" != "1" ] && {
						nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp ${_ipt_source} udp dport 123 counter return comment \"$remarks\""
						nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp ${_ipt_source} udp dport 53 counter return comment \"$remarks\""
						nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto tcp ${_ipt_source} tcp dport 53 counter return comment \"$remarks\""
					}
					nft "add rule $NFTABLE_NAME PSW_DNS meta l4proto udp ${_ipt_source} udp dport 53 counter redirect to :$dns_redirect comment \"$remarks\""
					nft "add rule $NFTABLE_NAME PSW_DNS meta l4proto tcp ${_ipt_source} tcp dport 53 counter redirect to :$dns_redirect comment \"$remarks\""
					[ -z "$(get_cache_var "ACL_${sid}_default")" ] && echolog "     - ${msg}节点不同于全局配置，DNS 重定向到专用服务器[${dns_redirect}]"
				fi
				[ "$_ipv4" != "1" ] && nft "add rule $NFTABLE_NAME PSW_DNS_BLOCK6 ${_ipt_source} counter return comment \"$remarks\""
				if [ "$v6_guard_active" = "1" ] && [ "$_ipv4" != "1" ]; then
					if { [ -n "$tcp_port" ] && [ -n "${tcp_proxy_mode}" ] && [ "${tcp_proxy_mode}" != "disable" ]; } || { [ -n "$udp_port" ] && [ -n "${udp_proxy_mode}" ] && [ "${udp_proxy_mode}" != "disable" ]; }; then
						if [ "$_acl_is_rh" != "1" ]; then
							nft "add rule $NFTABLE_NAME PSW_V6_GUARD ${_ipt_source} ip6 daddr 2000::/3 meta l4proto tcp counter reject with tcp reset comment \"$remarks\"" 2>/dev/null
							nft "add rule $NFTABLE_NAME PSW_V6_GUARD ${_ipt_source} ip6 daddr 2000::/3 counter reject with icmpv6 type no-route comment \"$remarks\"" 2>/dev/null
						fi
					fi
					nft "add rule $NFTABLE_NAME PSW_V6_GUARD ${_ipt_source} counter return comment \"$remarks\"" 2>/dev/null
				fi

				[ -n "$tcp_port" ] || [ -n "$udp_port" ] && {
					[ "$_ipv6" != "1" ] && {
						[ "${use_block_list}" = "1" ] && nft_rule_dual "PSW_MANGLE" "${_ipt_source} ip daddr" "$NFTSET_BLOCK" "counter reject comment \"$remarks\""
						[ "${use_block_list}" = "1" ] && [ -z "${is_tproxy}" ] && nft_rule_dual "PSW_NAT" "${_ipt_source} ip daddr" "$NFTSET_BLOCK" "counter reject comment \"$remarks\""
						[ "${use_direct_list}" = "1" ] && nft_rule_dual "PSW_MANGLE" "${_ipt_source} ip daddr" "$NFTSET_WHITE" "counter return comment \"$remarks\""
						[ "${use_direct_list}" = "1" ] && [ -z "${is_tproxy}" ] && nft_rule_dual "PSW_NAT" "${_ipt_source} ip daddr" "$NFTSET_WHITE" "counter return comment \"$remarks\""
						if [ -n "$dns_redirect" ] && [ "$(config_n_get @global[0] dns_redirect "1")" = "1" ] && [ "$_acl_is_rh" != "1" ]; then
							nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol tcp ${_ipt_source} ip daddr { ${HTTPDNS_PRIV_V4} } tcp dport { 80, 443 } counter reject with tcp reset comment \"$remarks\""
							nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp ${_ipt_source} ip daddr { ${HTTPDNS_PRIV_V4} } udp dport { 80, 443 } counter reject comment \"$remarks\""
							[ -z "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME PSW_NAT ip protocol tcp ${_ipt_source} ip daddr { ${HTTPDNS_PRIV_V4} } tcp dport { 80, 443 } counter reject with tcp reset comment \"$remarks\""
						fi
					}
					[ "$PROXY_IPV6" = "1" ] && [ "$_ipv4" != "1" ] && {
						[ "${use_block_list}" = "1" ] && nft_rule_dual "PSW_MANGLE_V6" "${_ipt_source} ip6 daddr" "$NFTSET_BLOCK6" "counter reject comment \"$remarks\""
						[ "${use_direct_list}" = "1" ] && nft_rule_dual "PSW_MANGLE_V6" "${_ipt_source} ip6 daddr" "$NFTSET_WHITE6" "counter return comment \"$remarks\""
					}

					[ -n "$tcp_port" ] && [ "$acl_core_drop" != "1" ] && [ "$tcp_proxy_drop_ports" != "disable" ] && {
						[ "$PROXY_IPV6" = "1" ] && [ "$_ipv4" != "1" ] && {
							[ "${use_fakedns}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto tcp ${_ipt_source} $(factor $tcp_proxy_drop_ports "tcp dport") ip6 daddr $FAKE_IP_6 counter reject comment \"$remarks\"" 2>/dev/null
							[ "${use_proxy_list}" = "1" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto tcp ${_ipt_source} $(factor $tcp_proxy_drop_ports "tcp dport") ip6 daddr" "$black6_set_name" "counter reject comment \"$remarks\"" "$_acl_black6_static" 2>/dev/null
							[ "${use_gfw_list}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto tcp ${_ipt_source} $(factor $tcp_proxy_drop_ports "tcp dport") ip6 daddr @$gfw6_set_name counter reject comment \"$remarks\"" 2>/dev/null
							[ "${chn_list}" != "0" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto tcp ${_ipt_source} $(factor $tcp_proxy_drop_ports "tcp dport") ip6 daddr" "$NFTSET_CHN6" "$(get_jump_nft ${chn_list} "counter reject") comment \"$remarks\"" 2>/dev/null
							[ "${use_shunt_node}" = "1" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto tcp ${_ipt_source} $(factor $tcp_proxy_drop_ports "tcp dport") ip6 daddr" "$shunt6_set_name" "counter reject comment \"$remarks\"" 2>/dev/null
							[ "${tcp_proxy_mode}" != "disable" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto tcp ${_ipt_source} $(factor $tcp_proxy_drop_ports "tcp dport") counter reject comment \"$remarks\"" 2>/dev/null
						}
						[ "$_ipv6" != "1" ] && {
							[ "${use_fakedns}" = "1" ] && nft "add rule $NFTABLE_NAME $nft_prerouting_chain ip protocol tcp ${_ipt_source} $(factor $tcp_proxy_drop_ports "tcp dport") ip daddr $FAKE_IP counter reject comment \"$remarks\""
							[ "${use_proxy_list}" = "1" ] && nft_rule_dual "$nft_prerouting_chain" "ip protocol tcp ${_ipt_source} $(factor $tcp_proxy_drop_ports "tcp dport") ip daddr" "$black_set_name" "counter reject comment \"$remarks\"" "$_acl_black_static"
							[ "${use_gfw_list}" = "1" ] && nft "add rule $NFTABLE_NAME $nft_prerouting_chain ip protocol tcp ${_ipt_source} $(factor $tcp_proxy_drop_ports "tcp dport") ip daddr @$gfw_set_name counter reject comment \"$remarks\""
							[ "${chn_list}" != "0" ] && nft_rule_dual "$nft_prerouting_chain" "ip protocol tcp ${_ipt_source} $(factor $tcp_proxy_drop_ports "tcp dport") ip daddr" "$NFTSET_CHN" "$(get_jump_nft ${chn_list} "counter reject") comment \"$remarks\""
							[ "${use_shunt_node}" = "1" ] && nft_rule_dual "$nft_prerouting_chain" "ip protocol tcp ${_ipt_source} $(factor $tcp_proxy_drop_ports "tcp dport") ip daddr" "$shunt_set_name" "counter reject comment \"$remarks\""
							[ "${tcp_proxy_mode}" != "disable" ] && nft "add rule $NFTABLE_NAME $nft_prerouting_chain ip protocol tcp ${_ipt_source} $(factor $tcp_proxy_drop_ports "tcp dport") counter reject comment \"$remarks\""
						}
						echolog "     - ${msg}屏蔽代理 TCP 端口[${tcp_proxy_drop_ports}]"
					}

					[ -n "$udp_port" ] && [ "$acl_core_drop" != "1" ] && [ "$udp_proxy_drop_ports" != "disable" ] && {
						[ "$PROXY_IPV6" = "1" ] && [ "$_ipv4" != "1" ] && {
							[ "${use_fakedns}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp ${_ipt_source} $(factor $udp_proxy_drop_ports "udp dport") ip6 daddr $FAKE_IP_6 counter reject comment \"$remarks\"" 2>/dev/null
							[ "${use_proxy_list}" = "1" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto udp ${_ipt_source} $(factor $udp_proxy_drop_ports "udp dport") ip6 daddr" "$black6_set_name" "counter reject comment \"$remarks\"" "$_acl_black6_static" 2>/dev/null
							[ "${use_gfw_list}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp ${_ipt_source} $(factor $udp_proxy_drop_ports "udp dport") ip6 daddr @$gfw6_set_name counter reject comment \"$remarks\"" 2>/dev/null
							[ "${chn_list}" != "0" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto udp ${_ipt_source} $(factor $udp_proxy_drop_ports "udp dport") ip6 daddr" "$NFTSET_CHN6" "$(get_jump_nft ${chn_list} "counter reject") comment \"$remarks\"" 2>/dev/null
							[ "${use_shunt_node}" = "1" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto udp ${_ipt_source} $(factor $udp_proxy_drop_ports "udp dport") ip6 daddr" "$shunt6_set_name" "counter reject comment \"$remarks\"" 2>/dev/null
							[ "${udp_proxy_mode}" != "disable" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp ${_ipt_source} $(factor $udp_proxy_drop_ports "udp dport") counter reject comment \"$remarks\"" 2>/dev/null
						}
						[ "$_ipv6" != "1" ] && {
							[ "${use_fakedns}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp ${_ipt_source} $(factor $udp_proxy_drop_ports "udp dport") ip daddr $FAKE_IP counter reject comment \"$remarks\"" 2>/dev/null
							[ "${use_proxy_list}" = "1" ] && nft_rule_dual "PSW_MANGLE" "ip protocol udp ${_ipt_source} $(factor $udp_proxy_drop_ports "udp dport") ip daddr" "$black_set_name" "counter reject comment \"$remarks\"" "$_acl_black_static" 2>/dev/null
							[ "${use_gfw_list}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp ${_ipt_source} $(factor $udp_proxy_drop_ports "udp dport") ip daddr @$gfw_set_name counter reject comment \"$remarks\"" 2>/dev/null
							[ "${chn_list}" != "0" ] && nft_rule_dual "PSW_MANGLE" "ip protocol udp ${_ipt_source} $(factor $udp_proxy_drop_ports "udp dport") ip daddr" "$NFTSET_CHN" "$(get_jump_nft ${chn_list} "counter reject") comment \"$remarks\"" 2>/dev/null
							[ "${use_shunt_node}" = "1" ] && nft_rule_dual "PSW_MANGLE" "ip protocol udp ${_ipt_source} $(factor $udp_proxy_drop_ports "udp dport") ip daddr" "$shunt_set_name" "counter reject comment \"$remarks\"" 2>/dev/null
							[ "${udp_proxy_mode}" != "disable" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp ${_ipt_source} $(factor $udp_proxy_drop_ports "udp dport") counter reject comment \"$remarks\"" 2>/dev/null
						}
						echolog "     - ${msg}屏蔽代理 UDP 端口[${udp_proxy_drop_ports}]"
					}
				}

				[ -n "$tcp_port" ] && {
					if [ -n "${tcp_proxy_mode}" ]; then
						msg2="${msg}代理 TCP 使用节点[$node_remark]"
						if [ -n "${is_tproxy}" ]; then
							msg2="${msg2}(TPROXY:${tcp_port})"
							nft_chain="PSW_MANGLE"
							nft_j="counter jump PSW_RULE"
						else
							msg2="${msg2}(REDIRECT:${tcp_port})"
							nft_chain="PSW_NAT"
							nft_j="$(REDIRECT $tcp_port)"
						fi

						local _acl_set_ports=$(resolve_set_tcp_ports "$tcp_redir_ports")
						local _acl_all_ports=$(resolve_catchall_tcp_ports "$tcp_redir_ports" "$chn_list" "$use_gfw_list" "$tcp_proxy_mode" "$use_shunt_node")
						[ "$_ipv6" != "1" ] && {
							if [ "${acl_kernel_bypass}" = "1" ]; then
								nft_rule_dual "PSW_MANGLE" "${_ipt_source} ip daddr" "$NFTSET_BLOCK" "counter reject comment \"$remarks\""
								[ -z "${is_tproxy}" ] && nft_rule_dual "PSW_NAT" "${_ipt_source} ip daddr" "$NFTSET_BLOCK" "counter reject comment \"$remarks\""
								nft_rule_dual "$nft_chain" "ip protocol tcp ${_ipt_source} ip daddr" "$NFTSET_WHITE" "counter return comment \"$remarks\""
								nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp ${_ipt_source} ip daddr $FAKE_IP ${nft_j} comment \"$remarks\""
								nft_rule_dual "$nft_chain" "ip protocol tcp ${_ipt_source} ip daddr" "$NFTSET_BLACK" "${nft_j} comment \"$remarks\"" "$_acl_black_static"
								nft_rule_dual "$nft_chain" "ip protocol tcp ${_ipt_source} ip daddr" "${shunt_set_name:-$NFTSET_SHUNT}" "${nft_j} comment \"$remarks\""
								nft_rule_dual "$nft_chain" "ip protocol tcp ${_ipt_source} ip daddr" "$NFTSET_CHN" "$(get_jump_nft direct "${nft_j}") comment \"$remarks\""
							else
								[ "${use_fakedns}" = "1" ] && nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp ${_ipt_source} ip daddr $FAKE_IP ${nft_j} comment \"$remarks\""
								[ "${use_proxy_list}" = "1" ] && nft_rule_dual "$nft_chain" "ip protocol tcp ${_ipt_source} $(factor $_acl_set_ports "tcp dport") ip daddr" "$black_set_name" "${nft_j} comment \"$remarks\"" "$_acl_black_static"
								[ "${use_gfw_list}" = "1" ] && nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp ${_ipt_source} $(factor $_acl_set_ports "tcp dport") ip daddr @$gfw_set_name ${nft_j} comment \"$remarks\""
								[ "${use_shunt_node}" = "1" ] && nft_rule_dual "$nft_chain" "ip protocol tcp ${_ipt_source} $(factor $_acl_set_ports "tcp dport") ip daddr" "$shunt_set_name" "${nft_j} comment \"$remarks\""
								[ "${chn_list}" != "0" ] && nft_rule_dual "$nft_chain" "ip protocol tcp ${_ipt_source} $(factor $_acl_set_ports "tcp dport") ip daddr" "$NFTSET_CHN" "$(get_jump_nft ${chn_list} "${nft_j}") comment \"$remarks\""
							fi
							[ "${tcp_proxy_mode}" != "disable" ] && nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp ${_ipt_source} $(factor $_acl_all_ports "tcp dport") ${nft_j} comment \"$remarks\""
							[ -n "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp ${_ipt_source} $(REDIRECT $tcp_port TPROXY4) comment \"$remarks\""
						}

						[ "$PROXY_IPV6" = "1" ] && [ "$_ipv4" != "1" ] && {
							[ "${use_fakedns}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto tcp ${_ipt_source} ip6 daddr $FAKE_IP_6 counter jump PSW_RULE comment \"$remarks\""
							[ "${use_proxy_list}" = "1" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto tcp ${_ipt_source} $(factor $_acl_set_ports "tcp dport") ip6 daddr" "$black6_set_name" "counter jump PSW_RULE comment \"$remarks\"" "$_acl_black6_static" 2>/dev/null
							[ "${use_gfw_list}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto tcp ${_ipt_source} $(factor $_acl_set_ports "tcp dport") ip6 daddr @$gfw6_set_name counter jump PSW_RULE comment \"$remarks\"" 2>/dev/null
							[ "${chn_list}" != "0" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto tcp ${_ipt_source} $(factor $_acl_set_ports "tcp dport") ip6 daddr" "$NFTSET_CHN6" "$(get_jump_nft ${chn_list} "counter jump PSW_RULE") comment \"$remarks\"" 2>/dev/null
							[ "${use_shunt_node}" = "1" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto tcp ${_ipt_source} $(factor $_acl_set_ports "tcp dport") ip6 daddr" "$shunt6_set_name" "counter jump PSW_RULE comment \"$remarks\"" 2>/dev/null
							[ "${tcp_proxy_mode}" != "disable" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto tcp ${_ipt_source} $(factor $_acl_all_ports "tcp dport") counter jump PSW_RULE comment \"$remarks\"" 2>/dev/null
							nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto tcp ${_ipt_source} $(REDIRECT $tcp_port TPROXY6) comment \"$remarks\"" 2>/dev/null
						}
					else
						msg2="${msg}不代理 TCP"
					fi
					echolog "     - ${msg2}"
				}

				[ "$_ipv6" != "1" ] && nft "add rule $NFTABLE_NAME $nft_prerouting_chain ip protocol tcp ${_ipt_source} counter return comment \"$remarks\""
				[ "$_ipv4" != "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto tcp ${_ipt_source} counter return comment \"$remarks\"" 2>/dev/null

				[ -n "$udp_port" ] && {
					if [ -n "${udp_proxy_mode}" ]; then
						msg2="${msg}代理 UDP 使用节点[$node_remark]"
						msg2="${msg2}(TPROXY:${udp_port})"

						[ "$_ipv6" != "1" ] && {
							if [ "${acl_kernel_bypass}" = "1" ]; then
								nft_rule_dual "PSW_MANGLE" "ip protocol udp ${_ipt_source} ip daddr" "$NFTSET_WHITE" "counter return comment \"$remarks\""
								nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp ${_ipt_source} ip daddr $FAKE_IP counter jump PSW_RULE comment \"$remarks\""
								nft_rule_dual "PSW_MANGLE" "ip protocol udp ${_ipt_source} ip daddr" "$NFTSET_BLACK" "counter jump PSW_RULE comment \"$remarks\"" "$_acl_black_static"
								nft_rule_dual "PSW_MANGLE" "ip protocol udp ${_ipt_source} ip daddr" "${shunt_set_name:-$NFTSET_SHUNT}" "counter jump PSW_RULE comment \"$remarks\""
								[ "$webrtc_guard_active" = "1" ] && [ "$_acl_is_rh" != "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp ${_ipt_source} udp dport { 3478, 5349 } counter jump PSW_RULE comment \"$remarks\""
								nft_rule_dual "PSW_MANGLE" "ip protocol udp ${_ipt_source} ip daddr" "$NFTSET_CHN" "$(get_jump_nft direct "counter jump PSW_RULE") comment \"$remarks\""
							else
								[ "${use_fakedns}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp ${_ipt_source} ip daddr $FAKE_IP counter jump PSW_RULE comment \"$remarks\""
								[ "${use_proxy_list}" = "1" ] && nft_rule_dual "PSW_MANGLE" "ip protocol udp ${_ipt_source} $(factor $udp_redir_ports "udp dport") ip daddr" "$black_set_name" "counter jump PSW_RULE comment \"$remarks\"" "$_acl_black_static"
								[ "${use_gfw_list}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp ${_ipt_source} $(factor $udp_redir_ports "udp dport") ip daddr @$gfw_set_name counter jump PSW_RULE comment \"$remarks\""
								[ "${use_shunt_node}" = "1" ] && nft_rule_dual "PSW_MANGLE" "ip protocol udp ${_ipt_source} $(factor $udp_redir_ports "udp dport") ip daddr" "$shunt_set_name" "counter jump PSW_RULE comment \"$remarks\""
								[ "$webrtc_guard_active" = "1" ] && [ "$_acl_is_rh" != "1" ] && [ "${udp_proxy_mode}" != "disable" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp ${_ipt_source} udp dport { 3478, 5349 } counter jump PSW_RULE comment \"$remarks\""
								[ "${chn_list}" != "0" ] && nft_rule_dual "PSW_MANGLE" "ip protocol udp ${_ipt_source} $(factor $udp_redir_ports "udp dport") ip daddr" "$NFTSET_CHN" "$(get_jump_nft ${chn_list} "counter jump PSW_RULE") comment \"$remarks\""
								[ "$webrtc_guard_active" = "1" ] && [ "$_acl_is_rh" != "1" ] && [ "${udp_proxy_mode}" = "disable" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp ${_ipt_source} udp dport { 3478, 5349, 19302-19309 } counter reject comment \"$remarks\""
							fi
							[ "${udp_proxy_mode}" != "disable" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp ${_ipt_source} $(factor $udp_redir_ports "udp dport") counter jump PSW_RULE comment \"$remarks\""
							nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp ${_ipt_source} $(REDIRECT $udp_port TPROXY4) comment \"$remarks\""
						}

						[ "$PROXY_IPV6" = "1" ] && [ "$_ipv4" != "1" ] && {
							[ "${use_fakedns}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp ${_ipt_source} ip6 daddr $FAKE_IP_6 counter jump PSW_RULE comment \"$remarks\""
							[ "${use_proxy_list}" = "1" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto udp ${_ipt_source} $(factor $udp_redir_ports "udp dport") ip6 daddr" "$black6_set_name" "counter jump PSW_RULE comment \"$remarks\"" "$_acl_black6_static" 2>/dev/null
							[ "${use_gfw_list}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp ${_ipt_source} $(factor $udp_redir_ports "udp dport") ip6 daddr @$gfw6_set_name counter jump PSW_RULE comment \"$remarks\"" 2>/dev/null
							[ "${chn_list}" != "0" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto udp ${_ipt_source} $(factor $udp_redir_ports "udp dport") ip6 daddr" "$NFTSET_CHN6" "$(get_jump_nft ${chn_list} "counter jump PSW_RULE") comment \"$remarks\"" 2>/dev/null
							[ "${use_shunt_node}" = "1" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto udp ${_ipt_source} $(factor $udp_redir_ports "udp dport") ip6 daddr" "$shunt6_set_name" "counter jump PSW_RULE comment \"$remarks\"" 2>/dev/null
							[ "${udp_proxy_mode}" != "disable" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp ${_ipt_source} $(factor $udp_redir_ports "udp dport") counter jump PSW_RULE comment \"$remarks\"" 2>/dev/null
							nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp ${_ipt_source} $(REDIRECT $udp_port TPROXY6) comment \"$remarks\"" 2>/dev/null
						}
					else
						msg2="${msg}不代理 UDP"
					fi
					echolog "     - ${msg2}"
				}
				[ "$webrtc_guard_active" = "1" ] && [ "$_acl_is_rh" != "1" ] && [ -z "$udp_port" ] && [ -n "$tcp_port" ] && [ "$_ipv6" != "1" ] && \
					nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp ${_ipt_source} udp dport { 3478, 5349, 19302-19309 } counter reject comment \"$remarks\""
				[ "$_ipv6" != "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp ${_ipt_source} counter return comment \"$remarks\""
				[ "$_ipv4" != "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp ${_ipt_source} counter return comment \"$remarks\"" 2>/dev/null
				unset nft_chain nft_j _ipt_source msg msg2 _ipv4 _ipv6
			done
			unset enabled sid mode remarks sources use_global_config use_direct_list use_proxy_list use_block_list use_gfw_list chn_list tcp_proxy_mode udp_proxy_mode dns_redirect_port tcp_no_redir_ports udp_no_redir_ports tcp_proxy_drop_ports udp_proxy_drop_ports tcp_redir_ports udp_redir_ports node interface
			unset tcp_port udp_port node_remark _acl_list use_shunt_node dns_redirect use_fakedns acl_core_drop
		done
	}

	[ "$ENABLED_DEFAULT_ACL" = 1 ] && [ "$CLIENT_PROXY" = 1 ] && {
		msg="【默认】，"
		local _cl_tcp_no_redir="$TCP_NO_REDIR_PORTS"
		local _cl_udp_no_redir="$UDP_NO_REDIR_PORTS"
		[ "$TCP_REDIR_PORTS" = "disable" ] && _cl_tcp_no_redir="1:65535"
		[ "$UDP_REDIR_PORTS" = "disable" ] && _cl_udp_no_redir="1:65535"

		[ "$_cl_tcp_no_redir" != "disable" ] && {
			nft "add rule $NFTABLE_NAME $nft_prerouting_chain ip protocol tcp $(factor $_cl_tcp_no_redir "tcp dport") counter return comment \"默认\""
			nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto tcp $(factor $_cl_tcp_no_redir "tcp dport") counter return comment \"默认\""
			if ! has_1_65535 "$_cl_tcp_no_redir"; then
				echolog "     - ${msg}不代理 TCP 端口[${_cl_tcp_no_redir}]"
			else
				unset TCP_PROXY_MODE
				echolog "     - ${msg}不代理所有 TCP 端口"
			fi
		}

		[ "$_cl_udp_no_redir" != "disable" ] && {
			nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp $(factor $_cl_udp_no_redir "udp dport") counter return comment \"默认\""
			nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp $(factor $_cl_udp_no_redir "udp dport") counter return comment \"默认\""
			if ! has_1_65535 "$_cl_udp_no_redir"; then
				echolog "     - ${msg}不代理 UDP 端口[${_cl_udp_no_redir}]"
			else
				unset UDP_PROXY_MODE
				echolog "     - ${msg}不代理所有 UDP 端口"
			fi
		}

		local DNS_REDIRECT
		if [ "${DNS_COOP_ENABLE:-0}" != "1" ]; then
			[ $(config_n_get @global[0] dns_redirect "1") = "1" ] && DNS_REDIRECT=53
			if [ -n "$NODE" ] && ([ -n "${TCP_PROXY_MODE}" ] || [ -n "${UDP_PROXY_MODE}" ]); then
				[ -n "${DNS_REDIRECT_PORT}" ] && DNS_REDIRECT=${DNS_REDIRECT_PORT}
			else
				[ -n "${DIRECT_DNSMASQ_PORT}" ] && DNS_REDIRECT=${DIRECT_DNSMASQ_PORT}
			fi
		fi

		if [ -n "$DNS_REDIRECT" ]; then
			if [ -n "$NODE" ] && { [ -n "${TCP_PROXY_MODE}" ] || [ -n "${UDP_PROXY_MODE}" ]; } && [ "$(config_n_get @global[0] dns_redirect "1")" = "1" ]; then
				nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp udp dport 853 counter reject comment \"默认\""
				nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol tcp tcp dport 853 counter reject comment \"默认\""
				[ -z "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME PSW_NAT ip protocol tcp tcp dport 853 counter reject comment \"默认\""
				nft "add rule $NFTABLE_NAME PSW_DNS_BLOCK6 meta l4proto { tcp, udp } th dport 853 counter reject comment \"默认\""
			fi
			nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp udp dport 123 counter return comment \"默认\""
			nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp udp dport 53 counter return comment \"默认\""
			nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol tcp tcp dport 53 counter return comment \"默认\""
			nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp udp dport 123 counter return comment \"默认\""
			nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp udp dport 53 counter return comment \"默认\""
			nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto tcp tcp dport 53 counter return comment \"默认\""
			nft "add rule $NFTABLE_NAME PSW_DNS meta l4proto udp udp dport 53 counter redirect to :${DNS_REDIRECT} comment \"默认\""
			nft "add rule $NFTABLE_NAME PSW_DNS meta l4proto tcp tcp dport 53 counter redirect to :${DNS_REDIRECT} comment \"默认\""
			[ "$DNS_REDIRECT" = "53" ] || {
				echolog "     - ${msg}DNS 重定向到专用服务器[${DNS_REDIRECT}]"
			}
		fi

		[ -n "${TCP_PROXY_MODE}" ] || [ -n "${UDP_PROXY_MODE}" ] && {
			[ "${USE_BLOCK_LIST}" = "1" ] && nft_rule_dual "PSW_MANGLE" "ip daddr" "$NFTSET_BLOCK" "counter reject comment \"默认\""
			[ "${USE_BLOCK_LIST}" = "1" ] && [ -z "${is_tproxy}" ] && nft_rule_dual "PSW_NAT" "ip daddr" "$NFTSET_BLOCK" "counter reject comment \"默认\""
			[ "${USE_DIRECT_LIST}" = "1" ] && nft_rule_dual "PSW_MANGLE" "ip daddr" "$NFTSET_WHITE" "counter return comment \"默认\""
			[ "${USE_DIRECT_LIST}" = "1" ] && [ -z "${is_tproxy}" ] && nft_rule_dual "PSW_NAT" "ip daddr" "$NFTSET_WHITE" "counter return comment \"默认\""
			if [ -n "$DNS_REDIRECT" ] && [ "$(config_n_get @global[0] dns_redirect "1")" = "1" ] && ! is_returnhome_mode; then
				nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol tcp ip daddr { ${HTTPDNS_PRIV_V4} } tcp dport { 80, 443 } counter reject with tcp reset comment \"PSW_HTTPDNS\""
				nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp ip daddr { ${HTTPDNS_PRIV_V4} } udp dport { 80, 443 } counter reject comment \"PSW_HTTPDNS\""
				[ -z "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME PSW_NAT ip protocol tcp ip daddr { ${HTTPDNS_PRIV_V4} } tcp dport { 80, 443 } counter reject with tcp reset comment \"PSW_HTTPDNS\""
			fi
			[ "$PROXY_IPV6" = "1" ] && {
				[ "${USE_BLOCK_LIST}" = "1" ] && nft_rule_dual "PSW_MANGLE_V6" "ip6 daddr" "$NFTSET_BLOCK6" "counter reject comment \"默认\""
				[ "${USE_DIRECT_LIST}" = "1" ] && nft_rule_dual "PSW_MANGLE_V6" "ip6 daddr" "$NFTSET_WHITE6" "counter return comment \"默认\""
			}

			[ -n "${TCP_PROXY_MODE}" ] && [ "$GLOBAL_CORE_DROP_PORTS" != "1" ] && [ "$TCP_PROXY_DROP_PORTS" != "disable" ] && {
				[ "$PROXY_IPV6" = "1" ] && {
					[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto tcp $(factor $TCP_PROXY_DROP_PORTS "tcp dport") ip6 daddr $FAKE_IP_6 counter reject comment \"默认\""
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto tcp $(factor $TCP_PROXY_DROP_PORTS "tcp dport") ip6 daddr" "$NFTSET_BLACK6" "counter reject comment \"默认\""
					[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto tcp $(factor $TCP_PROXY_DROP_PORTS "tcp dport") ip6 daddr @$NFTSET_GFW6 counter reject comment \"默认\""
					[ "${CHN_LIST}" != "0" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto tcp $(factor $TCP_PROXY_DROP_PORTS "tcp dport") ip6 daddr" "$NFTSET_CHN6" "$(get_jump_nft ${CHN_LIST} "counter reject") comment \"默认\""
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto tcp $(factor $TCP_PROXY_DROP_PORTS "tcp dport") ip6 daddr" "$NFTSET_SHUNT6" "counter reject comment \"默认\""
					[ "${TCP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto tcp $(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter reject comment \"默认\""
				}

				[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME $nft_prerouting_chain ip protocol tcp $(factor $TCP_PROXY_DROP_PORTS "tcp dport") ip daddr $FAKE_IP counter reject comment \"默认\""
				[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "$nft_prerouting_chain" "ip protocol tcp $(factor $TCP_PROXY_DROP_PORTS "tcp dport") ip daddr" "$NFTSET_BLACK" "counter reject comment \"默认\""
				[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME $nft_prerouting_chain ip protocol tcp $(factor $TCP_PROXY_DROP_PORTS "tcp dport") ip daddr @$NFTSET_GFW counter reject comment \"默认\""
				[ "${CHN_LIST}" != "0" ] && nft_rule_dual "$nft_prerouting_chain" "ip protocol tcp $(factor $TCP_PROXY_DROP_PORTS "tcp dport") ip daddr" "$NFTSET_CHN" "$(get_jump_nft ${CHN_LIST} "counter reject") comment \"默认\""
				[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "$nft_prerouting_chain" "ip protocol tcp $(factor $TCP_PROXY_DROP_PORTS "tcp dport") ip daddr" "$NFTSET_SHUNT" "counter reject comment \"默认\""
				[ "${TCP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME $nft_prerouting_chain ip protocol tcp $(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter reject comment \"默认\""
				echolog "     - ${msg}屏蔽代理 TCP 端口[${TCP_PROXY_DROP_PORTS}]"
			}

			[ -n "${UDP_PROXY_MODE}" ] && [ "$GLOBAL_CORE_DROP_PORTS" != "1" ] && [ "$UDP_PROXY_DROP_PORTS" != "disable" ] && {
				[ "$PROXY_IPV6" = "1" ] && {
					[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp $(factor $UDP_PROXY_DROP_PORTS "udp dport") ip6 daddr $FAKE_IP_6 counter reject comment \"默认\""
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto udp $(factor $UDP_PROXY_DROP_PORTS "udp dport") ip6 daddr" "$NFTSET_BLACK6" "counter reject comment \"默认\""
					[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp $(factor $UDP_PROXY_DROP_PORTS "udp dport") ip6 daddr @$NFTSET_GFW6 counter reject comment \"默认\""
					[ "${CHN_LIST}" != "0" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto udp $(factor $UDP_PROXY_DROP_PORTS "udp dport") ip6 daddr" "$NFTSET_CHN6" "$(get_jump_nft ${CHN_LIST} "counter reject") comment \"默认\""
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto udp $(factor $UDP_PROXY_DROP_PORTS "udp dport") ip6 daddr" "$NFTSET_SHUNT6" "counter reject comment \"默认\""
					[ "${UDP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject comment \"默认\""
				}
				[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp $(factor $UDP_PROXY_DROP_PORTS "udp dport") ip daddr $FAKE_IP counter reject comment \"默认\""
				[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "PSW_MANGLE" "ip protocol udp $(factor $UDP_PROXY_DROP_PORTS "udp dport") ip daddr" "$NFTSET_BLACK" "counter reject comment \"默认\""
				[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp $(factor $UDP_PROXY_DROP_PORTS "udp dport") ip daddr @$NFTSET_GFW counter reject comment \"默认\""
				[ "${CHN_LIST}" != "0" ] && nft_rule_dual "PSW_MANGLE" "ip protocol udp $(factor $UDP_PROXY_DROP_PORTS "udp dport") ip daddr" "$NFTSET_CHN" "$(get_jump_nft ${CHN_LIST} "counter reject") comment \"默认\""
				[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "PSW_MANGLE" "ip protocol udp $(factor $UDP_PROXY_DROP_PORTS "udp dport") ip daddr" "$NFTSET_SHUNT" "counter reject comment \"默认\""
				[ "${UDP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject comment \"默认\""
				echolog "     - ${msg}屏蔽代理 UDP 端口[${UDP_PROXY_DROP_PORTS}]"
			}
		}

		#  加载TCP默认代理模式
		if [ -n "${TCP_PROXY_MODE}" ]; then
			[ -n "$NODE" ] && {
				if [ "$(config_get_type $NODE)" = "socks" ]; then
					msg2="${msg}代理 TCP 使用节点[Socks 配置($(config_n_get $NODE port) 端口)]"
				else
					msg2="${msg}代理 TCP 使用节点[$(config_n_get $NODE remarks)]"
				fi
				if [ -n "${is_tproxy}" ]; then
					msg2="${msg2}(TPROXY:${REDIR_PORT})"
					nft_chain="PSW_MANGLE"
					nft_j="counter jump PSW_RULE"
				else
					msg2="${msg2}(REDIRECT:${REDIR_PORT})"
					nft_chain="PSW_NAT"
					nft_j="$(REDIRECT $REDIR_PORT)"
				fi

				local _def_set_ports=$(resolve_set_tcp_ports "$TCP_REDIR_PORTS")
				local _def_all_ports=$(resolve_catchall_tcp_ports "$TCP_REDIR_PORTS" "$CHN_LIST" "$USE_GFW_LIST" "$TCP_PROXY_MODE" "$USE_SHUNT_NODE")
				if [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
					nft_rule_dual "PSW_MANGLE" "ip daddr" "$NFTSET_BLOCK" "counter reject comment \"默认\""
					[ -z "${is_tproxy}" ] && nft_rule_dual "PSW_NAT" "ip daddr" "$NFTSET_BLOCK" "counter reject comment \"默认\""
					nft_rule_dual "$nft_chain" "ip protocol tcp ip daddr" "$NFTSET_WHITE" "counter return comment \"默认\""
					nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp ip daddr $FAKE_IP ${nft_j} comment \"默认\""
					nft_rule_dual "$nft_chain" "ip protocol tcp ip daddr" "$NFTSET_BLACK" "${nft_j} comment \"默认\""
					nft_rule_dual "$nft_chain" "ip protocol tcp ip daddr" "$NFTSET_SHUNT" "${nft_j} comment \"默认\""
					nft_rule_dual "$nft_chain" "ip protocol tcp ip daddr" "$NFTSET_CHN" "$(get_jump_nft direct "${nft_j}") comment \"默认\""
				else
					[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp ip daddr $FAKE_IP ${nft_j} comment \"默认\""
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "$nft_chain" "ip protocol tcp $(factor $_def_set_ports "tcp dport") ip daddr" "$NFTSET_BLACK" "${nft_j} comment \"默认\""
					[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp $(factor $_def_set_ports "tcp dport") ip daddr @$NFTSET_GFW ${nft_j} comment \"默认\""
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "$nft_chain" "ip protocol tcp $(factor $_def_set_ports "tcp dport") ip daddr" "$NFTSET_SHUNT" "${nft_j} comment \"默认\""
					[ "${CHN_LIST}" != "0" ] && nft_rule_dual "$nft_chain" "ip protocol tcp $(factor $_def_set_ports "tcp dport") ip daddr" "$NFTSET_CHN" "$(get_jump_nft ${CHN_LIST} "${nft_j}") comment \"默认\""
				fi
				[ "${TCP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp $(factor $_def_all_ports "tcp dport") ${nft_j} comment \"默认\""
				[ -n "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp $(REDIRECT $REDIR_PORT TPROXY4) comment \"默认\""
				nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp counter return comment \"默认\""

				[ "$PROXY_IPV6" = "1" ] && {
					[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto tcp ip6 daddr $FAKE_IP_6 counter jump PSW_RULE comment \"默认\""
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto tcp $(factor $_def_set_ports "tcp dport") ip6 daddr" "$NFTSET_BLACK6" "counter jump PSW_RULE comment \"默认\""
					[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto tcp $(factor $_def_set_ports "tcp dport") ip6 daddr @$NFTSET_GFW6 counter jump PSW_RULE comment \"默认\""
					[ "${CHN_LIST}" != "0" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto tcp $(factor $_def_set_ports "tcp dport") ip6 daddr" "$NFTSET_CHN6" "$(get_jump_nft ${CHN_LIST} "counter jump PSW_RULE") comment \"默认\""
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto tcp $(factor $_def_set_ports "tcp dport") ip6 daddr" "$NFTSET_SHUNT6" "counter jump PSW_RULE comment \"默认\""
					[ "${TCP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto tcp $(factor $_def_all_ports "tcp dport") counter jump PSW_RULE comment \"默认\""
					nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto tcp $(REDIRECT $REDIR_PORT TPROXY6) comment \"默认\""
					nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto tcp counter return comment \"默认\""
				}

				echolog "     - ${msg2}"
			}
		fi

		#  加载UDP默认代理模式
		if [ -n "${UDP_PROXY_MODE}" ]; then
			[ -n "$NODE" ] && {
				if [ "$(config_get_type $NODE)" = "socks" ]; then
					msg2="${msg}代理 UDP 使用节点[Socks 配置($(config_n_get $NODE port) 端口)](TPROXY:${REDIR_PORT})"
				else
					msg2="${msg}代理 UDP 使用节点[$(config_n_get $NODE remarks)](TPROXY:${REDIR_PORT})"
				fi

				if [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
					nft_rule_dual "PSW_MANGLE" "ip protocol udp ip daddr" "$NFTSET_WHITE" "counter return comment \"默认\""
					nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp ip daddr $FAKE_IP counter jump PSW_RULE comment \"默认\""
					nft_rule_dual "PSW_MANGLE" "ip protocol udp ip daddr" "$NFTSET_BLACK" "counter jump PSW_RULE comment \"默认\""
					nft_rule_dual "PSW_MANGLE" "ip protocol udp ip daddr" "$NFTSET_SHUNT" "counter jump PSW_RULE comment \"默认\""
					[ "$webrtc_guard_active" = "1" ] && [ "${UDP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp udp dport { 3478, 5349 } counter jump PSW_RULE comment \"默认\""
					nft_rule_dual "PSW_MANGLE" "ip protocol udp ip daddr" "$NFTSET_CHN" "$(get_jump_nft direct "counter jump PSW_RULE") comment \"默认\""
				else
					[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp ip daddr $FAKE_IP counter jump PSW_RULE comment \"默认\""
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "PSW_MANGLE" "ip protocol udp $(factor $UDP_REDIR_PORTS "udp dport") ip daddr" "$NFTSET_BLACK" "counter jump PSW_RULE comment \"默认\""
					[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp $(factor $UDP_REDIR_PORTS "udp dport") ip daddr @$NFTSET_GFW counter jump PSW_RULE comment \"默认\""
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "PSW_MANGLE" "ip protocol udp $(factor $UDP_REDIR_PORTS "udp dport") ip daddr" "$NFTSET_SHUNT" "counter jump PSW_RULE comment \"默认\""
					[ "$webrtc_guard_active" = "1" ] && [ "${UDP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp udp dport { 3478, 5349 } counter jump PSW_RULE comment \"默认\""
					[ "${CHN_LIST}" != "0" ] && nft_rule_dual "PSW_MANGLE" "ip protocol udp $(factor $UDP_REDIR_PORTS "udp dport") ip daddr" "$NFTSET_CHN" "$(get_jump_nft ${CHN_LIST} "counter jump PSW_RULE") comment \"默认\""
				fi
				[ "$webrtc_guard_active" = "1" ] && { [ "${UDP_PROXY_MODE}" = "disable" ] || [ "$(echo $(config_n_get $NODE type) | tr 'A-Z' 'a-z')" = "naiveproxy" ]; } && \
					nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp udp dport { 3478, 5349, 19302-19309 } counter reject comment \"默认\""
				[ "${UDP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp $(factor $UDP_REDIR_PORTS "udp dport") counter jump PSW_RULE comment \"默认\""
				nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp $(REDIRECT $REDIR_PORT TPROXY4) comment \"默认\""
				nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp counter return comment \"默认\""

				[ "$PROXY_IPV6" = "1" ] && {
					[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp ip6 daddr $FAKE_IP_6 counter jump PSW_RULE comment \"默认\""
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto udp $(factor $UDP_REDIR_PORTS "udp dport") ip6 daddr" "$NFTSET_BLACK6" "counter jump PSW_RULE comment \"默认\""
					[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp $(factor $UDP_REDIR_PORTS "udp dport") ip6 daddr @$NFTSET_GFW6 counter jump PSW_RULE comment \"默认\""
					[ "${CHN_LIST}" != "0" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto udp $(factor $UDP_REDIR_PORTS "udp dport") ip6 daddr" "$NFTSET_CHN6" "$(get_jump_nft ${CHN_LIST} "counter jump PSW_RULE") comment \"默认\""
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "PSW_MANGLE_V6" "meta l4proto udp $(factor $UDP_REDIR_PORTS "udp dport") ip6 daddr" "$NFTSET_SHUNT6" "counter jump PSW_RULE comment \"默认\""
					[ "${UDP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp $(factor $UDP_REDIR_PORTS "udp dport") counter jump PSW_RULE comment \"默认\""
					nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp $(REDIRECT $REDIR_PORT TPROXY6) comment \"默认\""
					nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp counter return comment \"默认\""
				}

				echolog "     - ${msg2}"
			}
		fi
		if [ "$v6_guard_active" = "1" ] && [ -n "$NODE" ] && { [ -n "${TCP_PROXY_MODE}" ] || [ -n "${UDP_PROXY_MODE}" ]; }; then
			nft "add rule $NFTABLE_NAME PSW_V6_GUARD ip6 daddr 2000::/3 meta l4proto tcp counter reject with tcp reset comment \"默认\"" 2>/dev/null
			nft "add rule $NFTABLE_NAME PSW_V6_GUARD ip6 daddr 2000::/3 counter reject with icmpv6 type no-route comment \"默认\"" 2>/dev/null
		fi
		if [ "$webrtc_guard_active" = "1" ] && [ -z "${UDP_PROXY_MODE}" ] && [ -n "${TCP_PROXY_MODE}" ] && [ -n "$NODE" ]; then
			nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp udp dport { 3478, 5349, 19302-19309 } counter reject comment \"默认\""
		fi
	}
}

filter_vps_addr() {
	for server_host in "$@"; do
		get_host_ip "ipv4" "${server_host}"
	done | grep -Ev "$EXCLUDE_VPSIP" | insert_nftset $NFTSET_VPS

	for server_host in "$@"; do
		get_host_ip "ipv6" "${server_host}"
	done | insert_nftset $NFTSET_VPS6
}

filter_vpsip() {
	local vps_addrs=$(uci show $CONFIG | grep -E "(\.address=|\.download_address=)" | cut -d "'" -f 2 | grep -Ev "$EXCLUDE_VPSIP")
	local ipv4_addrs=$(echo "$vps_addrs" | grep -Eo "$IPv4_REGEX")
	[ -n "$ipv4_addrs" ] && {
		echo "$ipv4_addrs" | insert_nftset $NFTSET_VPS
		echolog "  - [$?]加入所有IPv4节点服务器IP到nftset[$NFTSET_VPS]直连完成"
	}
	local ipv6_addrs=$(echo "$vps_addrs" | grep -Eo "$IPv6_REGEX")
	[ -n "$ipv6_addrs" ] && {
		echo "$ipv6_addrs" | insert_nftset $NFTSET_VPS6
		echolog "  - [$?]加入所有IPv6节点服务器IP到nftset[$NFTSET_VPS6]直连完成"
	}
}

filter_server_port() {
	local address="$1"
	local port=$(echo "$2" | tr ':' '-' | tr -d ' ')
	local stream=$(echo "$3" | tr 'A-Z' 'a-z')
	local _is_tproxy="$4"
	local _ip_type _port_expr _ver
	local _nft_output_chain="PSW_OUTPUT_NAT"
	[ "$stream" = "udp" ] && _is_tproxy="TPROXY"
	[ -n "$_is_tproxy" ] && _nft_output_chain="PSW_OUTPUT_MANGLE"
	case "$port" in
		*,*) _port_expr="{ $port }" ;;
		*)   _port_expr="$port" ;;
	esac
	for _ver in 4 6; do
		if [ "$_ver" = "4" ]; then
			case "$address" in *:*) continue ;; esac
			_ip_type="ip"
		else
			echo "$address" | grep -Eq "$IPv4_REGEX" && continue
			_ip_type="ip6"
			_nft_output_chain="PSW_OUTPUT_MANGLE_V6"
		fi
		nft list chain "$NFTABLE_NAME" "$_nft_output_chain" 2>/dev/null | grep -qF "comment \"${address}:${port}:${stream}\"" || \
		nft "insert rule $NFTABLE_NAME $_nft_output_chain meta l4proto $stream $_ip_type daddr $address $stream dport $_port_expr counter return comment \"${address}:${port}:${stream}\"" 2>/dev/null
	done
}

filter_node() {
	local node="$1" stream="$2" _is_tproxy="$3"
	[ -z "$node" ] && return 1
	local address=$(config_n_get "$node" address)
	local port=$(config_n_get "$node" port)
	local hop=$(config_n_get "$node" hysteria2_hop)
	[ -z "$hop" ] && hop=$(config_n_get "$node" hysteria_hop)
	[ -n "$hop" ] && port="${port:+$port,}$hop"
	[ -z "$address" ] && return 1
	echo "$address" | grep -Eq "$EXCLUDE_VPSIP" && return 1
	[ -z "$port" ] && return 1
	filter_server_port "$address" "$port" "$stream" "$_is_tproxy"
}

filter_direct_node_list() {
	[ ! -s "$TMP_PATH/direct_node_list" ] && return
	local _is_tproxy
	[ "${TCP_PROXY_WAY:-$([ "$(config_n_get @global_forwarding[0] ipv6_tproxy 0)" = "1" ] && echo tproxy || echo redirect)}" = "tproxy" ] && _is_tproxy="TPROXY"
	awk '!seen[$0]++' "$TMP_PATH/direct_node_list" | while read -r _node_id; do
		filter_node "$_node_id" TCP "$_is_tproxy"
		filter_node "$_node_id" UDP
		unset _node_id
	done
}

del_script_mwan3() {
	[ -s "/etc/init.d/mwan3" ] && sed -i "/${CONFIG}/d" /etc/init.d/mwan3 >/dev/null 2>&1
}

add_script_mwan3() {
	del_script_mwan3
	[ -s "/etc/init.d/mwan3" ] && {
		sed -i '/start_service()/,/}/ s/^}/    \/usr\/share\/passwall\/nftables.sh mwan3_start\n}/' /etc/init.d/mwan3
		sed -i '/stop_service().*{/a \    \/usr\/share\/passwall\/nftables.sh mwan3_stop' /etc/init.d/mwan3
	}
}

MWAN3_RULE_ARGS="-m connmark --mark ${FWMARK}/0xffffffff -j RETURN"

mwan3_stop() {
	nft list chain ip mangle mwan3_hook >/dev/null 2>&1 || return 0
	local handles=$(nft -a list chain ip mangle mwan3_hook 2>/dev/null | grep "${FWMARK}" | awk -F '# handle ' '{print$2}')
	for handle in $handles; do
		nft delete rule ip mangle mwan3_hook handle ${handle} 2>/dev/null
	done
	while iptables -w 5 -t mangle -D mwan3_hook ${MWAN3_RULE_ARGS} >/dev/null 2>&1; do :; done
}

mwan3_start() {
	nft list chain ip mangle mwan3_hook >/dev/null 2>&1 || return 0
	mwan3_stop
	iptables -w 5 -t mangle -I mwan3_hook 1 ${MWAN3_RULE_ARGS} >/dev/null 2>&1 || \
		logger -t passwall "mwan3: failed to add ${FWMARK} exemption rule to mangle/mwan3_hook"
}

del_fw4_flow_offload_bypass() {
	local h
	for h in $(nft -a list chain inet fw4 forward 2>/dev/null | awk '/PSW_FLOW_BYPASS|PSW_TUN/ {for(i=1;i<=NF;i++) if($i=="handle") print $(i+1)}'); do
		nft delete rule inet fw4 forward handle "$h" 2>/dev/null
	done
}

add_fw4_flow_offload_bypass() {
	del_fw4_flow_offload_bypass
	nft list chain inet fw4 forward >/dev/null 2>&1 || return 0
	if [ -n "$(get_cache_var "ACTIVE_TUN_MODE")" ]; then
		nft "insert rule inet fw4 forward oifname \"psw-tun\" counter accept comment \"PSW_TUN\"" 2>/dev/null
		nft "insert rule inet fw4 forward iifname \"psw-tun\" counter accept comment \"PSW_TUN\"" 2>/dev/null
	fi
	if nft list chain inet fw4 forward 2>/dev/null | grep -q "flow add"; then
		insert_rule_before "inet fw4" "forward" "flow add" "meta mark ${FWMARK} counter accept comment \"PSW_FLOW_BYPASS\"" 2>/dev/null
		insert_rule_before "inet fw4" "forward" "flow add" "ct mark ${FWMARK} counter accept comment \"PSW_FLOW_BYPASS\"" 2>/dev/null
		if [ -n "$(get_cache_var "ACTIVE_TUN_MODE")" ]; then
			insert_rule_before "inet fw4" "forward" "flow add" "meta mark ${TUN_FWMARK} counter accept comment \"PSW_FLOW_BYPASS\"" 2>/dev/null
			insert_rule_before "inet fw4" "forward" "flow add" "ct mark ${TUN_FWMARK} counter accept comment \"PSW_FLOW_BYPASS\"" 2>/dev/null
		fi
	fi
}

update_wan_sets() {
	local log=$1

	[ -z "$(command -v get_wan_ips)" ] && . "$UTILS_PATH"

	(
		flock -x 9 || exit 1

		local WAN_IP=$(get_wan_ips ip4)
		[ -n "$WAN_IP" ] && {
			echo "$WAN_IP" | insert_nftset $NFTSET_WAN
			[ "$log" = "log" ] && {
				local wan_ip
				for wan_ip in $WAN_IP; do
					echolog "  - [$?]加入WAN IPv4到nftset[$NFTSET_WAN]：${wan_ip}"
				done
			}
			local _old_ip4
			for _old_ip4 in $(sync_wan_ip_cache_and_conntrack ip4 "$WAN_IP"); do
				nft delete element $NFTABLE_NAME $NFTSET_WAN "{ $_old_ip4 }" 2>/dev/null
			done
			local _ecs24=$(get_public_wan_ecs24)
			[ -n "$_ecs24" ] && set_cache_var "ACTIVE_DIRECT_ECS24" "$_ecs24"
		}

		local WAN6_IP=$(get_wan_ips ip6)
		[ -n "${WAN6_IP}" ] && {
			echo "$WAN6_IP" | insert_nftset $NFTSET_WAN6
			[ "$log" = "log" ] && {
				local wan6_ip
				for wan6_ip in $WAN6_IP; do
					echolog "  - [$?]加入WAN IPv6到nftset[$NFTSET_WAN6]：${wan6_ip}"
				done
			}
			local _old_ip6
			for _old_ip6 in $(sync_wan_ip_cache_and_conntrack ip6 "$WAN6_IP"); do
				nft delete element $NFTABLE_NAME $NFTSET_WAN6 "{ $_old_ip6 }" 2>/dev/null
			done
		}
	) 9>"${LOCK_PATH}/${CONFIG}_update_wan_sets.lock"
}

update_lan_sets() {
	[ -z "$(command -v get_lan_devices)" ] && . "$UTILS_PATH"
	nft list set $NFTABLE_NAME "$NFTSET_LAN" >/dev/null 2>&1 || return 0

	(
		flock -x 9 || exit 1

		get_local_ips ip4 | insert_nftset "$NFTSET_LOCAL"
		get_local_ips ip6 | insert_nftset "$NFTSET_LOCAL6"

		local devices=$(get_lan_devices)
		[ -n "$devices" ] || exit 0
		get_lan_cidrs 4 $devices | insert_nftset "$NFTSET_LAN"
		get_lan_cidrs 6 $devices | insert_nftset "$NFTSET_LAN6"
	) 9>"${LOCK_PATH}/${CONFIG}_update_lan_sets.lock"
}

set_tproxy_sysctl() {
	# Disable IPv4 rp_filter for TPROXY compatibility.
	sysctl -w net.ipv4.conf.all.rp_filter=0 >/dev/null 2>&1
	sysctl -w net.ipv4.conf.default.rp_filter=0 >/dev/null 2>&1
	# Tailscale may enable mark-based source validation, which conflicts with TPROXY routing.
	sysctl -w net.ipv4.conf.all.src_valid_mark=0 >/dev/null 2>&1
	sysctl -w net.ipv4.conf.default.src_valid_mark=0 >/dev/null 2>&1
	local f
	for f in /proc/sys/net/ipv4/conf/*/rp_filter /proc/sys/net/ipv4/conf/*/src_valid_mark; do
		echo 0 > "$f" 2>/dev/null
	done
}

add_firewall_rule() {
	echolog "开始加载 nftables 防火墙规则..."
	gen_nft_tables
	add_script_mwan3
	mwan3_start
	set_tproxy_sysctl
	gen_nftset $NFTSET_WAN ipv4_addr 0
	gen_nftset $NFTSET_VPS ipv4_addr 0
	gen_nftset $NFTSET_GFW ipv4_addr "2d"
	gen_nftset $NFTSET_LOCAL ipv4_addr 0
	gen_nftset $NFTSET_LAN ipv4_addr 0
	gen_lanlist | insert_nftset $NFTSET_LAN
	gen_nftset $NFTSET_CHN ipv4_addr "2d"
	if [ -f $RULES_PATH/chnroute.nft ] && [ -s $RULES_PATH/chnroute.nft ] && [ $(awk 'END{print NR}' $RULES_PATH/chnroute.nft) -ge 8 ]; then
		nft -f $RULES_PATH/chnroute.nft
	else
		gen_nftset $NFTSET_CHN_STATIC ipv4_addr 0
		cat $RULES_PATH/chnroute | tr -s '\n' | sed 's/#.*//' | insert_nftset $NFTSET_CHN_STATIC
	fi
	gen_nftset $NFTSET_BLACK ipv4_addr "2d"
	gen_nftset $NFTSET_BLACK_STATIC ipv4_addr 0
	gen_nftset $NFTSET_WHITE ipv4_addr "2d"
	gen_nftset $NFTSET_WHITE_STATIC ipv4_addr 0
	gen_nftset $NFTSET_BLOCK ipv4_addr "2d"
	gen_nftset $NFTSET_BLOCK_STATIC ipv4_addr 0
	gen_nftset $NFTSET_SHUNT ipv4_addr "2d"
	gen_nftset $NFTSET_SHUNT_STATIC ipv4_addr 0

	gen_nftset $NFTSET_WAN6 ipv6_addr 0
	gen_nftset $NFTSET_VPS6 ipv6_addr 0
	gen_nftset $NFTSET_GFW6 ipv6_addr "2d"
	gen_nftset $NFTSET_LOCAL6 ipv6_addr 0
	gen_nftset $NFTSET_LAN6 ipv6_addr 0
	gen_lanlist_6 | insert_nftset $NFTSET_LAN6
	gen_nftset $NFTSET_CHN6 ipv6_addr "2d"
	if [ -f $RULES_PATH/chnroute6.nft ] && [ -s $RULES_PATH/chnroute6.nft ] && [ $(awk 'END{print NR}' $RULES_PATH/chnroute6.nft) -ge 8 ]; then
		#echolog "使用缓存加载chnroute6..."
		nft -f $RULES_PATH/chnroute6.nft
	else
		gen_nftset $NFTSET_CHN6_STATIC ipv6_addr 0
		cat $RULES_PATH/chnroute6 | tr -s '\n' | sed 's/#.*//' | insert_nftset $NFTSET_CHN6_STATIC
	fi
	gen_nftset $NFTSET_BLACK6 ipv6_addr "2d"
	gen_nftset $NFTSET_BLACK6_STATIC ipv6_addr 0
	gen_nftset $NFTSET_WHITE6 ipv6_addr "2d"
	gen_nftset $NFTSET_WHITE6_STATIC ipv6_addr 0
	gen_nftset $NFTSET_BLOCK6 ipv6_addr "2d"
	gen_nftset $NFTSET_BLOCK6_STATIC ipv6_addr 0
	gen_nftset $NFTSET_SHUNT6 ipv6_addr "2d"
	gen_nftset $NFTSET_SHUNT6_STATIC ipv6_addr 0

	#导入规则列表、分流规则中的IP列表
	local USE_PROXY_LIST_ALL=${USE_PROXY_LIST}
	local USE_DIRECT_LIST_ALL=${USE_DIRECT_LIST}
	local USE_BLOCK_LIST_ALL=${USE_BLOCK_LIST}
	USE_SHUNT_NODE=0

	[ -n "$NODE" ] && [ "$(config_n_get $NODE protocol)" = "_shunt" ] && [ "$(config_n_get $NODE simple_takeover 1)" != "1" ] && USE_SHUNT_NODE=1

	for acl_section in $(uci show ${CONFIG} | grep "=acl_rule" | cut -d '.' -sf 2 | cut -d '=' -sf 1); do
		[ "$(config_n_get $acl_section enabled)" != "1" ] && continue
		[ "$(config_n_get $acl_section use_global_config 0)" != "1" ] && {
			[ "$(config_n_get $acl_section use_direct_list 1)" = "1" ] && USE_DIRECT_LIST_ALL=1
			[ "$(config_n_get $acl_section use_proxy_list 1)" = "1" ] && USE_PROXY_LIST_ALL=1
			[ "$(config_n_get $acl_section use_block_list 1)" = "1" ] && USE_BLOCK_LIST_ALL=1
		}
	done

	local _nft_rh=0
	is_returnhome_mode && _nft_rh=1
	local v6_guard_active=0
	[ "$PROXY_IPV6" != "1" ] && [ "${IPV6_LEAK_GUARD:-1}" = "1" ] && [ "$_nft_rh" != "1" ] && v6_guard_active=1
	local webrtc_guard_active=0
	[ "${WEBRTC_LEAK_GUARD:-1}" = "1" ] && [ "$_nft_rh" != "1" ] && webrtc_guard_active=1

	#直连列表
	if [ "$USE_DIRECT_LIST_ALL" = "1" ] || [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
		filter_stock_user_ip_rules direct_ip "$_nft_rh" | grep -E "$IPv4_REGEX" | insert_nftset $NFTSET_WHITE_STATIC
		filter_stock_user_ip_rules direct_ip "$_nft_rh" | grep -E "$IPv6_REGEX" | insert_nftset $NFTSET_WHITE6_STATIC
	elif [ "$v6_guard_active" = "1" ]; then
		filter_stock_user_ip_rules direct_ip "$_nft_rh" | grep -E "$IPv6_REGEX" | insert_nftset $NFTSET_WHITE6_STATIC
	fi

	#代理列表
	if [ "$USE_PROXY_LIST_ALL" = "1" ] || [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
		filter_stock_user_ip_rules proxy_ip "$_nft_rh" | grep -E "$IPv4_REGEX" | insert_nftset $NFTSET_BLACK_STATIC
		filter_stock_user_ip_rules proxy_ip "$_nft_rh" | grep -E "$IPv6_REGEX" | insert_nftset $NFTSET_BLACK6_STATIC
	fi

	#屏蔽列表
	if [ "$USE_BLOCK_LIST_ALL" = "1" ] || [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
		cat $USER_RULES_PATH/block_ip | sed 's/#.*//' | grep -E "$IPv4_REGEX" | insert_nftset $NFTSET_BLOCK_STATIC
		cat $USER_RULES_PATH/block_ip | sed 's/#.*//' | grep -E "$IPv6_REGEX" | insert_nftset $NFTSET_BLOCK6_STATIC
	fi

	#分流列表（含大陆网段加速模式下的显式 IP 规则保护）
	if [ "$USE_SHUNT_NODE" = "1" ] || [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
		local shunt_id r_target r_inb
		if [ "$(config_n_get $NODE simple_takeover 1)" != "1" ] || [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
			local eff_def=$(lua -e "local api = require 'luci.passwall.api'; local s = require 'luci.passwall.util_simple_shunt'; print(s.get_effective_default_node(api.uci_get_c('$NODE')) or '_direct')" 2>/dev/null)
			local spl_ids=$(uci show $CONFIG | grep "=simple_shunt_rule" | awk -F '.' '{print $2}' | awk -F '=' '{print $1}')
			for shunt_id in $spl_ids; do
				[ "$(config_n_get ${shunt_id} enabled 1)" = "0" ] && continue
				[ "$(config_n_get ${shunt_id} invert 0)" = "1" ] && continue
				[ -n "$(uci -q get $CONFIG.$shunt_id.sources)" ] && continue
				[ -n "$(config_n_get ${shunt_id} port)" ] && continue
				[ -n "$(uci -q get $CONFIG.$shunt_id.protocol)" ] && continue
				r_inb="$(uci -q get $CONFIG.$shunt_id.inbound)"
				[ -n "$r_inb" ] && ! echo " $r_inb " | grep -q " tproxy " && continue
				r_target=$(config_n_get ${shunt_id} node)
				[ "$r_target" = "_default" ] && r_target="$eff_def"
				[ -z "$r_target" ] && continue
				if [ "$r_target" = "_direct" ]; then
					if [ "${SIMPLE_KERNEL_BYPASS}" = "1" ] || [ "$v6_guard_active" = "1" ]; then
						uci -q get $CONFIG.$shunt_id.ip_cidrs | tr ' ,;\t' '\n' | sed 's/#.*//' | grep -E "$IPv4_REGEX" | insert_nftset $NFTSET_WHITE_STATIC
						uci -q get $CONFIG.$shunt_id.ip_cidrs | tr ' ,;\t' '\n' | sed 's/#.*//' | grep -E "$IPv6_REGEX" | insert_nftset $NFTSET_WHITE6_STATIC
					fi
					continue
				elif [ "$r_target" = "_blackhole" ]; then
					if [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
						uci -q get $CONFIG.$shunt_id.ip_cidrs | tr ' ,;\t' '\n' | sed 's/#.*//' | grep -E "$IPv4_REGEX" | insert_nftset $NFTSET_BLOCK_STATIC
						uci -q get $CONFIG.$shunt_id.ip_cidrs | tr ' ,;\t' '\n' | sed 's/#.*//' | grep -E "$IPv6_REGEX" | insert_nftset $NFTSET_BLOCK6_STATIC
					fi
					continue
				fi
				uci -q get $CONFIG.$shunt_id.ip_cidrs | tr ' ,;\t' '\n' | sed 's/#.*//' | grep -E "$IPv4_REGEX" | insert_nftset $NFTSET_SHUNT_STATIC
				uci -q get $CONFIG.$shunt_id.ip_cidrs | tr ' ,;\t' '\n' | sed 's/#.*//' | grep -E "$IPv6_REGEX" | insert_nftset $NFTSET_SHUNT6_STATIC
			done
		fi
	fi

	local lan_devices lan_ip lan_ip6
	lan_devices=$(get_lan_devices)
	[ -n "$lan_devices" ] && {
		lan_ip=$(get_lan_cidrs 4 $lan_devices | tr '\n' ' ')
		lan_ip6=$(get_lan_cidrs 6 $lan_devices | tr '\n' ' ')
	}
	update_lan_sets

	local _lan_proxy_v4=$(collect_explicit_private_proxy_cidrs ipv4 "$lan_ip" "$_nft_rh" "$USE_PROXY_LIST_ALL")
	local _lan_proxy_v6=$(collect_explicit_private_proxy_cidrs ipv6 "$lan_ip6" "$_nft_rh" "$USE_PROXY_LIST_ALL")
	local _has_lan_proxy_v4=0 _has_lan_proxy_v6=0
	[ -n "$_lan_proxy_v4" ] && {
		gen_nftset $NFTSET_LAN_PROXY ipv4_addr 0
		nft "flush set $NFTABLE_NAME $NFTSET_LAN_PROXY" 2>/dev/null
		printf '%s\n' "$_lan_proxy_v4" | insert_nftset $NFTSET_LAN_PROXY
		_has_lan_proxy_v4=1
		echolog "  - 检测到显式代理私有 IPv4 网段，已自动开启内网穿透放行：$(echo $_lan_proxy_v4)"
	}
	[ -n "$_lan_proxy_v6" ] && {
		gen_nftset $NFTSET_LAN_PROXY6 ipv6_addr 0
		nft "flush set $NFTABLE_NAME $NFTSET_LAN_PROXY6" 2>/dev/null
		printf '%s\n' "$_lan_proxy_v6" | insert_nftset $NFTSET_LAN_PROXY6
		_has_lan_proxy_v6=1
		echolog "  - 检测到显式代理私有 IPv6 网段，已自动开启内网穿透放行：$(echo $_lan_proxy_v6)"
	}

	update_wan_sets "log"
	add_fw4_flow_offload_bypass

	[ -n "$ISP_DNS" ] && {
		#echolog "处理 ISP DNS 例外..."
		echo "$ISP_DNS" | insert_nftset $NFTSET_VPS
		for ispip in $ISP_DNS; do
			echolog "  - [$?]追加ISP IPv4 DNS到nftset[$NFTSET_VPS]：${ispip}"
		done
	}

	[ -n "$ISP_DNS6" ] && {
		#echolog "处理 ISP IPv6 DNS 例外..."
		echo "$ISP_DNS6" | insert_nftset $NFTSET_VPS6
		for ispip6 in $ISP_DNS6; do
			echolog "  - [$?]追加ISP IPv6 DNS到nftset[$NFTSET_VPS6]：${ispip6}"
		done
	}

	#  过滤所有节点IP
	filter_vpsip > /dev/null 2>&1 &
	# Prevent some conditions
	filter_vps_addr $(config_n_get $NODE address) $(config_n_get $NODE download_address) > /dev/null 2>&1 &

	if [ "${TCP_PROXY_WAY}" = "redirect" ]; then
		unset is_tproxy
		nft_prerouting_chain="PSW_NAT"
		nft_output_chain="PSW_OUTPUT_NAT"
	elif [ "${TCP_PROXY_WAY}" = "tproxy" ]; then
		is_tproxy="TPROXY"
		nft_prerouting_chain="PSW_MANGLE"
		nft_output_chain="PSW_OUTPUT_MANGLE"
	fi

	nft "add chain $NFTABLE_NAME PSW_DIVERT"
	nft "flush chain $NFTABLE_NAME PSW_DIVERT"
	# Only TCP, UDP Invalid.
	nft "add rule $NFTABLE_NAME PSW_DIVERT meta l4proto tcp socket transparent 1 mark set ${FWMARK} counter accept"

	nft "add chain $NFTABLE_NAME PSW_DNS"
	nft "flush chain $NFTABLE_NAME PSW_DNS"
	nft "add chain $NFTABLE_NAME PSW_DNS_BLOCK6"
	nft "flush chain $NFTABLE_NAME PSW_DNS_BLOCK6"
	if [ "${DNS_COOP_ENABLE:-0}" != "1" ] && [ "$(config_n_get @global[0] dns_redirect "1")" = "1" ]; then
		nft "add rule $NFTABLE_NAME mangle_prerouting ip6 saddr @${NFTSET_LAN6} meta l4proto { tcp, udp } th dport 853 jump PSW_DNS_BLOCK6 comment \"PSW_DNS\""
	fi
	if [ "$v6_guard_active" = "1" ]; then
		nft "add chain $NFTABLE_NAME PSW_V6_GUARD"
		nft "flush chain $NFTABLE_NAME PSW_V6_GUARD"
		nft "add rule $NFTABLE_NAME PSW_V6_GUARD meta l4proto ipv6-icmp counter return"
		nft "add rule $NFTABLE_NAME PSW_V6_GUARD ct direction reply counter return"
		nft "add rule $NFTABLE_NAME PSW_V6_GUARD ip6 daddr @$NFTSET_LOCAL6 counter return"
		if [ "$_has_lan_proxy_v6" = "1" ]; then
			nft "add rule $NFTABLE_NAME PSW_V6_GUARD ip6 daddr @$NFTSET_LAN6 ip6 daddr != @$NFTSET_LAN_PROXY6 counter return"
		else
			nft "add rule $NFTABLE_NAME PSW_V6_GUARD ip6 daddr @$NFTSET_LAN6 counter return"
		fi
		nft "add rule $NFTABLE_NAME PSW_V6_GUARD ip6 daddr @$NFTSET_WAN6 counter return"
		nft "add rule $NFTABLE_NAME PSW_V6_GUARD ip6 daddr @$NFTSET_VPS6 counter return"
		nft_rule_dual "PSW_V6_GUARD" "ip6 daddr" "$NFTSET_WHITE6" "counter return"
		nft_rule_dual "PSW_V6_GUARD" "ip6 daddr" "$NFTSET_CHN6" "counter return"
		nft "add rule $NFTABLE_NAME mangle_prerouting ip6 saddr @${NFTSET_LAN6} jump PSW_V6_GUARD comment \"PSW_V6_GUARD\""
		echolog "  - 双栈防漏护盾：已启用（国内 IPv6 满速直连保留，海外 IPv6 快速回落代理 IPv4）"
	fi
	[ "$webrtc_guard_active" = "1" ] && echolog "  - WebRTC 防漏保护：已启用（阻断公共 STUN 旁路探测真实宽带 IP）"
	if [ "${DNS_COOP_ENABLE:-0}" = "1" ]; then
		if [ "$ENABLED_ACLS" = "1" ]; then
			nft "insert rule $NFTABLE_NAME dstnat ip saddr @${NFTSET_LAN} jump PSW_DNS"
			nft "insert rule $NFTABLE_NAME dstnat ip6 saddr @${NFTSET_LAN6} jump PSW_DNS"
		fi
	elif [ $(config_n_get @global[0] dns_redirect "1") = "0" ]; then
		#Only hijack when dest address is local IP
		nft "insert rule $NFTABLE_NAME dstnat ip saddr @${NFTSET_LAN} ip daddr @${NFTSET_LOCAL} jump PSW_DNS"
		nft "insert rule $NFTABLE_NAME dstnat ip6 saddr @${NFTSET_LAN6} ip6 daddr @${NFTSET_LOCAL6} jump PSW_DNS"
	else
		nft "insert rule $NFTABLE_NAME dstnat ip saddr @${NFTSET_LAN} jump PSW_DNS"
		nft "insert rule $NFTABLE_NAME dstnat ip6 saddr @${NFTSET_LAN6} jump PSW_DNS"
	fi

	# for ipv4 ipv6 tproxy mark
	nft "add chain $NFTABLE_NAME PSW_RULE"
	nft "flush chain $NFTABLE_NAME PSW_RULE"
	nft "add rule $NFTABLE_NAME PSW_RULE counter meta mark set ct mark"
	nft "add rule $NFTABLE_NAME PSW_RULE meta mark ${FWMARK} counter return"
	nft "add rule $NFTABLE_NAME PSW_RULE tcp flags & (fin|syn|rst|ack) == syn counter meta mark set ${FWMARK}"
	nft "add rule $NFTABLE_NAME PSW_RULE meta l4proto udp ct state { new, related } counter meta mark set ${FWMARK}"
	nft "add rule $NFTABLE_NAME PSW_RULE counter ct mark set mark"

	#ipv4 tproxy mode and udp
	nft "add chain $NFTABLE_NAME PSW_MANGLE"
	nft "flush chain $NFTABLE_NAME PSW_MANGLE"
	if [ "$_has_lan_proxy_v4" = "1" ]; then
		nft "add rule $NFTABLE_NAME PSW_MANGLE ip daddr @$NFTSET_LOCAL counter return"
		nft "add rule $NFTABLE_NAME PSW_MANGLE ip daddr @$NFTSET_LAN ip daddr != @$NFTSET_LAN_PROXY counter return"
	else
		nft "add rule $NFTABLE_NAME PSW_MANGLE ip daddr @$NFTSET_LAN counter return"
	fi
	nft "add rule $NFTABLE_NAME PSW_MANGLE ip daddr @$NFTSET_VPS counter return"
	nft "add rule $NFTABLE_NAME PSW_MANGLE ct direction reply counter return"

	nft "add chain $NFTABLE_NAME PSW_OUTPUT_MANGLE"
	nft "flush chain $NFTABLE_NAME PSW_OUTPUT_MANGLE"
	if [ "$_has_lan_proxy_v4" = "1" ]; then
		nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE ip daddr @$NFTSET_LOCAL counter return"
		nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE ip daddr @$NFTSET_LAN ip daddr != @$NFTSET_LAN_PROXY counter return"
	else
		nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE ip daddr @$NFTSET_LAN counter return"
	fi
	nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE ip daddr @$NFTSET_VPS counter return"
	[ "${USE_BLOCK_LIST}" = "1" ] && nft_rule_dual "PSW_OUTPUT_MANGLE" "ip daddr" "$NFTSET_BLOCK" "counter reject"
	[ "${USE_DIRECT_LIST}" = "1" ] && nft_rule_dual "PSW_OUTPUT_MANGLE" "ip daddr" "$NFTSET_WHITE" "counter return"
	nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE ct direction reply counter return"
	nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE meta mark and 0xff == 0xff counter return"

	# jump chains
	nft "add rule $NFTABLE_NAME mangle_prerouting counter jump PSW_DIVERT"
	nft "add rule $NFTABLE_NAME mangle_prerouting ip protocol udp counter jump PSW_MANGLE"
	[ -n "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME mangle_prerouting ip protocol tcp counter jump PSW_MANGLE"

	#ipv4 tcp redirect mode
	[ -z "${is_tproxy}" ] && {
		nft "add chain $NFTABLE_NAME PSW_NAT"
		nft "flush chain $NFTABLE_NAME PSW_NAT"
		if [ "$_has_lan_proxy_v4" = "1" ]; then
		nft "add rule $NFTABLE_NAME PSW_NAT ip daddr @$NFTSET_LOCAL counter return"
		nft "add rule $NFTABLE_NAME PSW_NAT ip daddr @$NFTSET_LAN ip daddr != @$NFTSET_LAN_PROXY counter return"
	else
		nft "add rule $NFTABLE_NAME PSW_NAT ip daddr @$NFTSET_LAN counter return"
	fi
		nft "add rule $NFTABLE_NAME PSW_NAT ip daddr @$NFTSET_VPS counter return"
		nft "add rule $NFTABLE_NAME dstnat ip protocol tcp counter jump PSW_NAT"

		nft "add chain $NFTABLE_NAME PSW_OUTPUT_NAT"
		nft "flush chain $NFTABLE_NAME PSW_OUTPUT_NAT"
		if [ "$_has_lan_proxy_v4" = "1" ]; then
		nft "add rule $NFTABLE_NAME PSW_OUTPUT_NAT ip daddr @$NFTSET_LOCAL counter return"
		nft "add rule $NFTABLE_NAME PSW_OUTPUT_NAT ip daddr @$NFTSET_LAN ip daddr != @$NFTSET_LAN_PROXY counter return"
	else
		nft "add rule $NFTABLE_NAME PSW_OUTPUT_NAT ip daddr @$NFTSET_LAN counter return"
	fi
		nft "add rule $NFTABLE_NAME PSW_OUTPUT_NAT ip daddr @$NFTSET_VPS counter return"
		[ "${USE_BLOCK_LIST}" = "1" ] && nft_rule_dual "PSW_OUTPUT_NAT" "ip daddr" "$NFTSET_BLOCK" "counter reject"
		[ "${USE_DIRECT_LIST}" = "1" ] && nft_rule_dual "PSW_OUTPUT_NAT" "ip daddr" "$NFTSET_WHITE" "counter return"
		nft "add rule $NFTABLE_NAME PSW_OUTPUT_NAT meta mark and 0xff == 0xff counter return"
	}

	#ipv4 wan_ip
	[ -z "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME PSW_NAT ip daddr @$NFTSET_WAN counter return comment \"WAN_IP_RETURN\""
	nft "add rule $NFTABLE_NAME PSW_MANGLE ip daddr @$NFTSET_WAN counter return comment \"WAN_IP_RETURN\""

	ip rule add fwmark ${FWMARK} table 999 priority 999
	ip route add local 0.0.0.0/0 dev lo table 999

	#ipv6 tproxy mode and udp
	nft "add chain $NFTABLE_NAME PSW_MANGLE_V6"
	nft "flush chain $NFTABLE_NAME PSW_MANGLE_V6"
	if [ "$_has_lan_proxy_v6" = "1" ]; then
		nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 ip6 daddr @$NFTSET_LOCAL6 counter return"
		nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 ip6 daddr @$NFTSET_LAN6 ip6 daddr != @$NFTSET_LAN_PROXY6 counter return"
	else
		nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 ip6 daddr @$NFTSET_LAN6 counter return"
	fi
	nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 ip6 daddr @$NFTSET_VPS6 counter return"
	nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 ct direction reply counter return"

	nft "add chain $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6"
	nft "flush chain $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6"
	if [ "$_has_lan_proxy_v6" = "1" ]; then
		nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 ip6 daddr @$NFTSET_LOCAL6 counter return"
		nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 ip6 daddr @$NFTSET_LAN6 ip6 daddr != @$NFTSET_LAN_PROXY6 counter return"
	else
		nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 ip6 daddr @$NFTSET_LAN6 counter return"
	fi
	nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 ip6 daddr @$NFTSET_VPS6 counter return"
	[ "${USE_BLOCK_LIST}" = "1" ] && nft_rule_dual "PSW_OUTPUT_MANGLE_V6" "ip6 daddr" "$NFTSET_BLOCK6" "counter reject"
	[ "${USE_DIRECT_LIST}" = "1" ] && nft_rule_dual "PSW_OUTPUT_MANGLE_V6" "ip6 daddr" "$NFTSET_WHITE6" "counter return"
	nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 ct direction reply counter return"
	nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 meta mark and 0xff == 0xff counter return"

	[ -n "$IPT_APPEND_DNS" ] && {
		local local_dns dns_address dns_port
		for local_dns in $(echo $IPT_APPEND_DNS | tr ',' ' '); do
			dns_address=$(echo "$local_dns" | sed -E 's/(@|\[)?([0-9a-fA-F:.]+)(@|#|$).*/\2/')
			dns_port=$(echo "$local_dns" | sed -nE 's/.*#([0-9]+)$/\1/p')
			if echo "$dns_address" | grep -q -v ':'; then
				nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE ip protocol udp ip daddr ${dns_address} $(factor ${dns_port:-53} "udp dport") counter return"
				nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE ip protocol tcp ip daddr ${dns_address} $(factor ${dns_port:-53} "tcp dport") counter return"
				[ -z "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME PSW_OUTPUT_NAT ip protocol tcp ip daddr ${dns_address} $(factor ${dns_port:-53} "tcp dport") counter return"
				echolog "  - [$?]追加直连DNS到nftables：${dns_address}:${dns_port:-53}"
			else
				nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 meta l4proto udp ip6 daddr ${dns_address} $(factor ${dns_port:-53} "udp dport") counter return"
				nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 meta l4proto tcp ip6 daddr ${dns_address} $(factor ${dns_port:-53} "tcp dport") counter return"
				echolog "  - [$?]追加直连DNS到nftables：[${dns_address}]:${dns_port:-53}"
			fi
		done
	}

	# jump chains
	[ "$PROXY_IPV6" = "1" ] && {
		nft "add rule $NFTABLE_NAME mangle_prerouting meta nfproto {ipv6} counter jump PSW_MANGLE_V6"
		nft "add rule $NFTABLE_NAME mangle_output meta nfproto {ipv6} counter jump PSW_OUTPUT_MANGLE_V6 comment \"PSW_OUTPUT_MANGLE\""

		nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 ip6 daddr @$NFTSET_WAN6 counter return comment \"WAN6_IP_RETURN\""

		ip -6 rule add fwmark ${FWMARK} table 999 priority 999
		ip -6 route add local ::/0 dev lo table 999
	}

	[ "$ENABLED_DEFAULT_ACL" = 1 ] && {
		msg="【路由器本机】，"
		local _lo_tcp_no_redir="$TCP_NO_REDIR_PORTS"
		local _lo_udp_no_redir="$UDP_NO_REDIR_PORTS"
		[ "$TCP_REDIR_PORTS" = "disable" ] && _lo_tcp_no_redir="1:65535"
		[ "$UDP_REDIR_PORTS" = "disable" ] && _lo_udp_no_redir="1:65535"

		[ "$_lo_tcp_no_redir" != "disable" ] && {
			nft "add rule $NFTABLE_NAME $nft_output_chain ip protocol tcp $(factor $_lo_tcp_no_redir "tcp dport") counter return"
			nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 meta l4proto tcp $(factor $_lo_tcp_no_redir "tcp dport") counter return"
			if ! has_1_65535 "$_lo_tcp_no_redir"; then
				echolog "  - ${msg}不代理 TCP 端口[${_lo_tcp_no_redir}]"
			else
				unset LOCALHOST_TCP_PROXY_MODE
				echolog "  - ${msg}不代理所有 TCP 端口"
			fi
		}

		[ "$_lo_udp_no_redir" != "disable" ] && {
			nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE ip protocol udp $(factor $_lo_udp_no_redir "udp dport") counter return"
			nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 meta l4proto udp $(factor $_lo_udp_no_redir "udp dport") counter return"
			if ! has_1_65535 "$_lo_udp_no_redir"; then
				echolog "  - ${msg}不代理 UDP 端口[${_lo_udp_no_redir}]"
			else
				unset LOCALHOST_UDP_PROXY_MODE
				echolog "  - ${msg}不代理所有 UDP 端口"
			fi
		}

		if [ -n "$NODE" ] && ([ -n "${LOCALHOST_TCP_PROXY_MODE}" ] || [ -n "${LOCALHOST_UDP_PROXY_MODE}" ]); then
			[ -n "$DNS_REDIRECT_PORT" ] && {
				nft "add chain $NFTABLE_NAME PSW_OUTPUT_DNS"
				nft "flush chain $NFTABLE_NAME PSW_OUTPUT_DNS"
				nft "add rule $NFTABLE_NAME PSW_OUTPUT_DNS meta mark and 0xff == 0xff counter return"
				if [ -n "$IPT_APPEND_DNS" ]; then
					local _odns _oaddr _oport
					for _odns in $(echo "$IPT_APPEND_DNS" | tr ',' ' '); do
						_oaddr=$(echo "$_odns" | sed -E 's/(@|\[)?([0-9a-fA-F:.]+)(@|#|$).*/\2/')
						_oport=$(echo "$_odns" | sed -nE 's/.*#([0-9]+)$/\1/p')
						[ "${_oport:-53}" = "53" ] || continue
						if echo "$_oaddr" | grep -q -v ':'; then
							nft "add rule $NFTABLE_NAME PSW_OUTPUT_DNS ip daddr ${_oaddr} meta l4proto { tcp, udp } th dport 53 counter return"
						else
							nft "add rule $NFTABLE_NAME PSW_OUTPUT_DNS ip6 daddr ${_oaddr} meta l4proto { tcp, udp } th dport 53 counter return"
						fi
					done
				fi
				nft "add rule $NFTABLE_NAME PSW_OUTPUT_DNS meta l4proto udp udp dport 53 counter redirect to :$DNS_REDIRECT_PORT"
				nft "add rule $NFTABLE_NAME PSW_OUTPUT_DNS meta l4proto tcp tcp dport 53 counter redirect to :$DNS_REDIRECT_PORT"
				nft "add rule $NFTABLE_NAME nat_output meta l4proto { tcp, udp } th dport 53 jump PSW_OUTPUT_DNS comment \"PSW_DNS\""
			}
		fi

		[ -n "${LOCALHOST_TCP_PROXY_MODE}" ] || [ -n "${LOCALHOST_UDP_PROXY_MODE}" ] && {
			[ -n "${LOCALHOST_TCP_PROXY_MODE}" ] && [ "$GLOBAL_CORE_DROP_PORTS" != "1" ] && [ "$TCP_PROXY_DROP_PORTS" != "disable" ] && {
				[ "$PROXY_IPV6" = "1" ] && {
					[ "${USE_FAKEDNS}" = "1" ] && nft add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 meta l4proto tcp ip6 daddr $FAKE_IP_6 $(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter reject
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "PSW_OUTPUT_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_BLACK6" "$(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter reject"
					[ "${USE_GFW_LIST}" = "1" ] && nft add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 meta l4proto tcp ip6 daddr @$NFTSET_GFW6 $(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter reject
					[ "${CHN_LIST}" != "0" ] && nft_rule_dual "PSW_OUTPUT_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_CHN6" "$(factor $TCP_PROXY_DROP_PORTS "tcp dport") $(get_jump_nft ${CHN_LIST} "counter reject")"
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "PSW_OUTPUT_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_SHUNT6" "$(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter reject"
					[ "${LOCALHOST_TCP_PROXY_MODE}" != "disable" ] && nft add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 meta l4proto tcp $(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter reject
				}
				[ "${USE_FAKEDNS}" = "1" ] && nft add rule $NFTABLE_NAME $nft_output_chain ip protocol tcp ip daddr $FAKE_IP $(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter reject
				[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "$nft_output_chain" "ip protocol tcp ip daddr" "$NFTSET_BLACK" "$(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter reject"
				[ "${USE_GFW_LIST}" = "1" ] && nft add rule $NFTABLE_NAME $nft_output_chain ip protocol tcp ip daddr @$NFTSET_GFW $(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter reject
				[ "${CHN_LIST}" != "0" ] && nft_rule_dual "$nft_output_chain" "ip protocol tcp ip daddr" "$NFTSET_CHN" "$(factor $TCP_PROXY_DROP_PORTS "tcp dport") $(get_jump_nft ${CHN_LIST} "counter reject")"
				[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "$nft_output_chain" "ip protocol tcp ip daddr" "$NFTSET_SHUNT" "$(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter reject"
				[ "${LOCALHOST_TCP_PROXY_MODE}" != "disable" ] && nft add rule $NFTABLE_NAME $nft_output_chain ip protocol tcp $(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter reject
				echolog "  - ${msg}屏蔽代理 TCP 端口[${TCP_PROXY_DROP_PORTS}]"
			}

			[ -n "${LOCALHOST_UDP_PROXY_MODE}" ] && [ "$GLOBAL_CORE_DROP_PORTS" != "1" ] && [ "$UDP_PROXY_DROP_PORTS" != "disable" ] && {
				[ "$PROXY_IPV6" = "1" ] && {
					[ "${USE_FAKEDNS}" = "1" ] && nft add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 meta l4proto udp ip6 daddr $FAKE_IP_6 $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "PSW_OUTPUT_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_BLACK6" "$(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject"
					[ "${USE_GFW_LIST}" = "1" ] && nft add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 meta l4proto udp ip6 daddr @$NFTSET_GFW6 $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject
					[ "${CHN_LIST}" != "0" ] && nft_rule_dual "PSW_OUTPUT_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_CHN6" "$(factor $UDP_PROXY_DROP_PORTS "udp dport") $(get_jump_nft ${CHN_LIST} "counter reject")"
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "PSW_OUTPUT_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_SHUNT6" "$(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject"
					[ "${LOCALHOST_UDP_PROXY_MODE}" != "disable" ] && nft add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 meta l4proto udp $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject
				}
				[ "${USE_FAKEDNS}" = "1" ] && nft add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE ip protocol udp ip daddr $FAKE_IP $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject
				[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "PSW_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_BLACK" "$(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject"
				[ "${USE_GFW_LIST}" = "1" ] && nft add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE ip protocol udp ip daddr @$NFTSET_GFW $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject
				[ "${CHN_LIST}" != "0" ] && nft_rule_dual "PSW_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_CHN" "$(factor $UDP_PROXY_DROP_PORTS "udp dport") $(get_jump_nft ${CHN_LIST} "counter reject")"
				[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "PSW_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_SHUNT" "$(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject"
				[ "${LOCALHOST_UDP_PROXY_MODE}" != "disable" ] && nft add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE ip protocol udp $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject
				echolog "  - ${msg}屏蔽代理 UDP 端口[${UDP_PROXY_DROP_PORTS}]"
			}
		}

		# 加载路由器自身代理 TCP
		if [ -n "$NODE" ]; then
			_proxy_tcp_access() {
				[ -n "${2}" ] || return 0
				if echo "${2}" | grep -q -v ':'; then
					nft "get element $NFTABLE_NAME $NFTSET_LAN {${2}}" >/dev/null 2>&1
					[ $? -eq 0 ] && {
						echolog "  - 上游 DNS 服务器 ${2} 已在直接访问的列表中，不强制向 TCP 代理转发对该服务器 TCP/${3} 端口的访问"
						return 0
					}
					if [ -z "${is_tproxy}" ]; then
						nft insert rule $NFTABLE_NAME PSW_OUTPUT_NAT ip protocol tcp ip daddr ${2} tcp dport ${3} $(REDIRECT $REDIR_PORT)
					else
						nft insert rule $NFTABLE_NAME PSW_OUTPUT_MANGLE ip protocol tcp ip daddr ${2} tcp dport ${3} counter jump PSW_RULE
						nft insert rule $NFTABLE_NAME PSW_MANGLE ip protocol tcp iif lo tcp dport ${3} ip daddr ${2} $(REDIRECT $REDIR_PORT TPROXY4) comment \"本机\"
					fi
					echolog "  - [$?]将上游 DNS 服务器 ${2}:${3} 加入到路由器自身代理的 TCP 转发链"
				else
					nft "get element $NFTABLE_NAME $NFTSET_LAN6 {${2}}" >/dev/null 2>&1
					[ $? -eq 0 ] && {
						echolog "  - 上游 DNS 服务器 ${2} 已在直接访问的列表中，不强制向 TCP 代理转发对该服务器 TCP/${3} 端口的访问"
						return 0
					}
					nft "insert rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 meta l4proto tcp ip6 daddr ${2} tcp dport ${3} counter jump PSW_RULE"
					nft "insert rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto tcp iif lo tcp dport ${3} ip6 daddr ${2} $(REDIRECT $REDIR_PORT TPROXY6) comment \"本机\""
					echolog "  - [$?]将上游 DNS 服务器 [${2}]:${3} 加入到路由器自身代理的 TCP 转发链，请确保您的节点支持IPv6，并开启IPv6透明代理！"
				fi
			}
			[ "$TCP_PROXY_DNS" = 1 ] && hosts_foreach REMOTE_DNS _proxy_tcp_access 53

			if [ -n "${is_tproxy}" ]; then
				nft_chain="PSW_OUTPUT_MANGLE"
				nft_j="counter jump PSW_RULE"
			else
				nft_chain="PSW_OUTPUT_NAT"
				nft_j="$(REDIRECT $REDIR_PORT)"
			fi

			local _lo_set_ports=$(resolve_set_tcp_ports "$TCP_REDIR_PORTS")
			local _lo_all_ports=$(resolve_catchall_tcp_ports "$TCP_REDIR_PORTS" "$CHN_LIST" "$USE_GFW_LIST" "$LOCALHOST_TCP_PROXY_MODE" "$USE_SHUNT_NODE")
			[ -n "${LOCALHOST_TCP_PROXY_MODE}" ] && {
				if [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
					nft_rule_dual "$nft_chain" "ip protocol tcp ip daddr" "$NFTSET_BLOCK" "counter reject"
					nft_rule_dual "$nft_chain" "ip protocol tcp ip daddr" "$NFTSET_WHITE" "counter return"
					nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp ip daddr $FAKE_IP ${nft_j}"
					nft_rule_dual "$nft_chain" "ip protocol tcp ip daddr" "$NFTSET_BLACK" "${nft_j}"
					nft_rule_dual "$nft_chain" "ip protocol tcp ip daddr" "$NFTSET_SHUNT" "${nft_j}"
					nft_rule_dual "$nft_chain" "ip protocol tcp ip daddr" "$NFTSET_CHN" "$(get_jump_nft direct "${nft_j}")"
				else
					[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp ip daddr $FAKE_IP ${nft_j}"
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "$nft_chain" "ip protocol tcp ip daddr" "$NFTSET_BLACK" "$(factor $_lo_set_ports "tcp dport") ${nft_j}"
					[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp ip daddr @$NFTSET_GFW $(factor $_lo_set_ports "tcp dport") ${nft_j}"
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "$nft_chain" "ip protocol tcp ip daddr" "$NFTSET_SHUNT" "$(factor $_lo_set_ports "tcp dport") ${nft_j}"
					[ "${CHN_LIST}" != "0" ] && nft_rule_dual "$nft_chain" "ip protocol tcp ip daddr" "$NFTSET_CHN" "$(factor $_lo_set_ports "tcp dport") $(get_jump_nft ${CHN_LIST} "${nft_j}")"
				fi
				[ "${LOCALHOST_TCP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp $(factor $_lo_all_ports "tcp dport") ${nft_j}"
				[ -n "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol tcp iif lo $(REDIRECT $REDIR_PORT TPROXY4) comment \"本机\""
			}
			[ -n "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol tcp iif lo counter return comment \"本机\""
			[ -n "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME mangle_output ip protocol tcp counter jump PSW_OUTPUT_MANGLE comment \"PSW_OUTPUT_MANGLE\""
			[ -z "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME nat_output ip protocol tcp counter jump PSW_OUTPUT_NAT"

			[ "$PROXY_IPV6" = "1" ] && {
				[ -n "${LOCALHOST_TCP_PROXY_MODE}" ] && {
					[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 meta l4proto tcp ip6 daddr $FAKE_IP_6 counter jump PSW_RULE"
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "PSW_OUTPUT_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_BLACK6" "$(factor $_lo_set_ports "tcp dport") counter jump PSW_RULE"
					[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 meta l4proto tcp ip6 daddr @$NFTSET_GFW6 $(factor $_lo_set_ports "tcp dport") counter jump PSW_RULE"
					[ "${CHN_LIST}" != "0" ] && nft_rule_dual "PSW_OUTPUT_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_CHN6" "$(factor $_lo_set_ports "tcp dport") $(get_jump_nft ${CHN_LIST} "counter jump PSW_RULE")"
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "PSW_OUTPUT_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_SHUNT6" "$(factor $_lo_set_ports "tcp dport") counter jump PSW_RULE"
					[ "${LOCALHOST_TCP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 meta l4proto tcp $(factor $_lo_all_ports "tcp dport") counter jump PSW_RULE"
					nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto tcp iif lo $(REDIRECT $REDIR_PORT TPROXY6) comment \"本机\""
				}
				nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto tcp iif lo counter return comment \"本机\""
			}
		fi

		# 加载路由器自身代理 UDP
		if [ -n "$NODE" ]; then
			_proxy_udp_access() {
				[ -n "${2}" ] || return 0
				if echo "${2}" | grep -q -v ':'; then
					nft "get element $NFTABLE_NAME $NFTSET_LAN {${2}}" >/dev/null 2>&1
					[ $? = 0 ] && {
						echolog "  - 上游 DNS 服务器 ${2} 已在直接访问的列表中，不强制向 UDP 代理转发对该服务器 UDP/${3} 端口的访问"
						return 0
					}
					nft "insert rule $NFTABLE_NAME PSW_OUTPUT_MANGLE ip protocol udp ip daddr ${2} udp dport ${3} counter jump PSW_RULE"
					nft "insert rule $NFTABLE_NAME PSW_MANGLE ip protocol udp iif lo ip daddr ${2} $(REDIRECT $REDIR_PORT TPROXY4) comment \"本机\""
					echolog "  - [$?]将上游 DNS 服务器 ${2}:${3} 加入到路由器自身代理的 UDP 转发链"
				else
					nft "get element $NFTABLE_NAME $NFTSET_LAN6 {${2}}" >/dev/null 2>&1
					[ $? = 0 ] && {
						echolog "  - 上游 DNS 服务器 ${2} 已在直接访问的列表中，不强制向 UDP 代理转发对该服务器 UDP/${3} 端口的访问"
						return 0
					}
					nft "insert rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 meta l4proto udp ip6 daddr ${2} udp dport ${3} counter jump PSW_RULE"
					nft "insert rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp iif lo ip6 daddr ${2} $(REDIRECT $REDIR_PORT TPROXY6) comment \"本机\""
					echolog "  - [$?]将上游 DNS 服务器 [${2}]:${3} 加入到路由器自身代理的 UDP 转发链，请确保您的节点支持IPv6，并开启IPv6透明代理！"
				fi
			}
			[ -n "${UDP_PROXY_DNS}" ] && hosts_foreach REMOTE_DNS _proxy_udp_access 53
			[ -n "${LOCALHOST_UDP_PROXY_MODE}" ] && {
				if [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
					nft_rule_dual "PSW_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_BLOCK" "counter reject"
					nft_rule_dual "PSW_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_WHITE" "counter return"
					nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE ip protocol udp ip daddr $FAKE_IP counter jump PSW_RULE"
					nft_rule_dual "PSW_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_BLACK" "counter jump PSW_RULE"
					nft_rule_dual "PSW_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_SHUNT" "counter jump PSW_RULE"
					nft_rule_dual "PSW_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_CHN" "$(get_jump_nft direct "counter jump PSW_RULE")"
				else
					[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE ip protocol udp ip daddr $FAKE_IP counter jump PSW_RULE"
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "PSW_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_BLACK" "$(factor $UDP_REDIR_PORTS "udp dport") counter jump PSW_RULE"
					[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE ip protocol udp ip daddr @$NFTSET_GFW $(factor $UDP_REDIR_PORTS "udp dport") counter jump PSW_RULE"
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "PSW_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_SHUNT" "$(factor $UDP_REDIR_PORTS "udp dport") counter jump PSW_RULE"
					[ "${CHN_LIST}" != "0" ] && nft_rule_dual "PSW_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_CHN" "$(factor $UDP_REDIR_PORTS "udp dport") $(get_jump_nft ${CHN_LIST} "counter jump PSW_RULE")"
				fi
				[ "${LOCALHOST_UDP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE ip protocol udp $(factor $UDP_REDIR_PORTS "udp dport") counter jump PSW_RULE"
				nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp iif lo $(REDIRECT $REDIR_PORT TPROXY4) comment \"本机\""
			}
			nft "add rule $NFTABLE_NAME PSW_MANGLE ip protocol udp iif lo counter return comment \"本机\""
			nft "add rule $NFTABLE_NAME mangle_output ip protocol udp counter jump PSW_OUTPUT_MANGLE comment \"PSW_OUTPUT_MANGLE\""

			[ "$PROXY_IPV6" = "1" ] && {
				[ -n "${LOCALHOST_UDP_PROXY_MODE}" ] && {
					[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 meta l4proto udp ip6 daddr $FAKE_IP_6 counter jump PSW_RULE"
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "PSW_OUTPUT_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_BLACK6" "$(factor $UDP_REDIR_PORTS "udp dport") counter jump PSW_RULE"
					[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 meta l4proto udp ip6 daddr @$NFTSET_GFW6 $(factor $UDP_REDIR_PORTS "udp dport") counter jump PSW_RULE"
					[ "${CHN_LIST}" != "0" ] && nft_rule_dual "PSW_OUTPUT_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_CHN6" "$(factor $UDP_REDIR_PORTS "udp dport") $(get_jump_nft ${CHN_LIST} "counter jump PSW_RULE")"
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "PSW_OUTPUT_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_SHUNT6" "$(factor $UDP_REDIR_PORTS "udp dport") counter jump PSW_RULE"
					[ "${LOCALHOST_UDP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 meta l4proto udp $(factor $UDP_REDIR_PORTS "udp dport") counter jump PSW_RULE"
					nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp iif lo $(REDIRECT $REDIR_PORT TPROXY6) comment \"本机\""
				}
				nft "add rule $NFTABLE_NAME PSW_MANGLE_V6 meta l4proto udp iif lo counter return comment \"本机\""
			}
		fi

		nft "add rule $NFTABLE_NAME mangle_output oif lo counter return comment \"PSW_OUTPUT_MANGLE\""
		local _lo_tun_mode=$(get_cache_var "ACTIVE_TUN_MODE")
		if [ -n "$_lo_tun_mode" ]; then
			nft "add rule $NFTABLE_NAME mangle_output oifname \"psw-tun\" counter return comment \"PSW_OUTPUT_MANGLE\""
			nft "add rule $NFTABLE_NAME mangle_output meta mark ${FWMARK} meta l4proto udp counter meta mark set ${TUN_FWMARK} return comment \"PSW_OUTPUT_MANGLE\""
			[ "$_lo_tun_mode" = "tun_full" ] && nft "add rule $NFTABLE_NAME mangle_output meta mark ${FWMARK} meta l4proto tcp counter meta mark set ${TUN_FWMARK} return comment \"PSW_OUTPUT_MANGLE\""
			nft "add rule $NFTABLE_NAME mangle_output meta mark ${TUN_FWMARK} counter return comment \"PSW_OUTPUT_MANGLE\""
		fi
		nft "add rule $NFTABLE_NAME mangle_output meta mark ${FWMARK} counter return comment \"PSW_OUTPUT_MANGLE\""
	}

	#  加载ACLS
	load_acl

	[ -d "${TMP_IFACE_PATH}" ] && {
		for iface in $(ls ${TMP_IFACE_PATH}); do
			[ -z "${is_tproxy}" ] && nft "insert rule $NFTABLE_NAME PSW_OUTPUT_NAT oifname \"$iface\" counter return"
			nft "insert rule $NFTABLE_NAME PSW_OUTPUT_MANGLE oifname \"$iface\" counter return"
			nft "insert rule $NFTABLE_NAME PSW_OUTPUT_MANGLE_V6 oifname \"$iface\" counter return"
		done
	}

	filter_direct_node_list > /dev/null 2>&1 &

	local _active_tun=$(get_cache_var "ACTIVE_TUN_MODE")
	if [ -n "$_active_tun" ]; then
		nft "insert rule $NFTABLE_NAME mangle_prerouting iifname \"psw-tun\" counter return comment \"PSW_TUN\""
		nft "insert rule $NFTABLE_NAME dstnat iifname \"psw-tun\" counter return comment \"PSW_TUN\""
		if [ "$_nft_rh" != "1" ]; then
			nft "add chain $NFTABLE_NAME PSW_ICMP"
			nft "flush chain $NFTABLE_NAME PSW_ICMP"
			nft "add rule $NFTABLE_NAME PSW_ICMP ip daddr @$NFTSET_LOCAL counter return"
			nft "add rule $NFTABLE_NAME PSW_ICMP ip daddr @$NFTSET_LAN counter return"
			nft "add rule $NFTABLE_NAME PSW_ICMP ip daddr @$NFTSET_VPS counter return"
			nft_rule_dual "PSW_ICMP" "ip daddr" "$NFTSET_WHITE" "counter return"
			nft_rule_dual "PSW_ICMP" "ip daddr" "$NFTSET_CHN" "counter return"
			nft "add rule $NFTABLE_NAME PSW_ICMP ip protocol icmp icmp type echo-request counter meta mark set ${TUN_FWMARK} accept"
			nft "add rule $NFTABLE_NAME mangle_prerouting ip saddr @${NFTSET_LAN} ip protocol icmp jump PSW_ICMP comment \"PSW_TUN\""
		fi
		local _tw=0
		while [ "$_tw" -lt 12 ] && ! ip link show psw-tun >/dev/null 2>&1; do
			sleep 0.25 2>/dev/null || sleep 1
			_tw=$((_tw + 1))
		done
		if ip link show psw-tun >/dev/null 2>&1; then
			ip link set psw-tun up 2>/dev/null
			sysctl -w net.ipv4.conf.psw-tun.rp_filter=0 >/dev/null 2>&1
			ip route replace default dev psw-tun table 105 2>/dev/null
			ip rule del fwmark ${TUN_FWMARK} table 105 2>/dev/null
			ip rule add fwmark ${TUN_FWMARK} table 105 pref 105 2>/dev/null
			if [ "$PROXY_IPV6" = "1" ]; then
				ip -6 route replace default dev psw-tun table 105 2>/dev/null
				ip -6 rule del fwmark ${TUN_FWMARK} table 105 2>/dev/null
				ip -6 rule add fwmark ${TUN_FWMARK} table 105 pref 105 2>/dev/null
			fi
		fi
	fi
	add_fw4_flow_offload_bypass

	nft "insert rule $NFTABLE_NAME mangle_output meta skgid $DIRECT_GID counter return comment \"PSW_DIRECT\""
	nft "insert rule $NFTABLE_NAME nat_output meta skgid $DIRECT_GID counter return comment \"PSW_DIRECT\""

	echolog "防火墙规则加载完成！"
}

delete_nftables_batch() {
	local flush_sets="$1"
	local rules tables batch
	if ! rules=$(nft -t -a list table $NFTABLE_NAME 2>&1); then
		if tables=$(nft list tables) && ! printf '%s\n' "$tables" | grep -Fxq "table $NFTABLE_NAME"; then
			return 0
		fi
		printf '%s\n' "$rules" >&2
		return 1
	fi

	local sets="$NFTSET_LOCAL $NFTSET_LOCAL6"
	sets="$sets $NFTSET_WAN $NFTSET_WAN6"
	sets="$sets $NFTSET_LAN $NFTSET_LAN6 $NFTSET_LAN_PROXY $NFTSET_LAN_PROXY6"
	sets="$sets $NFTSET_VPS $NFTSET_VPS6"
	#sets="$sets $NFTSET_SHUNT $NFTSET_SHUNT6"
	sets="$sets $NFTSET_SHUNT_STATIC $NFTSET_SHUNT6_STATIC"
	#sets="$sets $NFTSET_GFW $NFTSET_GFW6"
	#sets="$sets $NFTSET_CHN $NFTSET_CHN6"
	sets="$sets $NFTSET_CHN_STATIC $NFTSET_CHN6_STATIC"
	#sets="$sets $NFTSET_BLACK $NFTSET_BLACK6"
	sets="$sets $NFTSET_BLACK_STATIC $NFTSET_BLACK6_STATIC"
	sets="$sets $NFTSET_BLOCK $NFTSET_BLOCK6"
	sets="$sets $NFTSET_BLOCK_STATIC $NFTSET_BLOCK6_STATIC"
	sets="$sets $NFTSET_WHITE $NFTSET_WHITE6"
	sets="$sets $NFTSET_WHITE_STATIC $NFTSET_WHITE6_STATIC"

	batch=$(printf '%s\n' "$rules" | awk -v table="$NFTABLE_NAME" -v sets="$sets" -v flush_sets="$flush_sets" '
		BEGIN {
			count = split(sets, names, /[[:space:]]+/)
			for (i = 1; i <= count; i++)
				delete_set[names[i]] = 1
		}
		$1 == "chain" && $3 == "{" {
			chain = $2
			if (chain ~ /^PSW_[[:alnum:]_]+$/)
				chains[++chain_count] = chain
			next
		}
		$1 == "}" { chain = "" }
		chain ~ /^(dstnat|srcnat|nat_output|mangle_prerouting|mangle_output)$/ && /# handle [0-9]+$/ {
			if (/[[:space:]](jump|goto) PSW_[[:alnum:]_]+( comment ".*")?[[:space:]]+# handle / ||
			    /[[:space:]]comment "PSW_[[:alnum:]_]+"[[:space:]]+# handle /)
				print "delete rule", table, chain, "handle", $NF
		}
		$1 == "set" && $3 == "{" && $2 ~ /^psw_[[:alnum:]_]+$/ {
			if (flush_sets == 1 || $2 in delete_set || $2 ~ /^psw_.+_shunt6?_static$/)
				sets_to_delete[++set_count] = $2
		}
		END {
			# 先清空所有 PassWall 链以解除相互引用，再删除这些链。
			for (i = 1; i <= chain_count; i++)
				print "flush chain", table, chains[i]
			for (i = 1; i <= chain_count; i++)
				print "delete chain", table, chains[i]
			for (i = 1; i <= set_count; i++)
				print "delete set", table, sets_to_delete[i]
		}
	') || return 1
	[ -z "$batch" ] || printf '%s\n' "$batch" | nft -f -
}

del_firewall_rule() {
	local status=0
	# 防火墙可能在读取规则后重载，失败时重新读取并重试。
	if ! delete_nftables_batch "$1" 2>/dev/null && ! delete_nftables_batch "$1" 2>/dev/null; then
		status=1
	fi

	ip rule del fwmark ${FWMARK} 2>/dev/null
	ip route del local 0.0.0.0/0 dev lo table 999 2>/dev/null
	ip rule del fwmark ${TUN_FWMARK} table 105 2>/dev/null
	ip route flush table 105 2>/dev/null

	ip -6 rule del fwmark ${FWMARK} 2>/dev/null
	ip -6 route del local ::/0 dev lo table 999 2>/dev/null
	ip -6 rule del fwmark ${TUN_FWMARK} table 105 2>/dev/null
	ip -6 route flush table 105 2>/dev/null

	del_fw4_flow_offload_bypass
	del_script_mwan3

	[ "$status" = "0" ] && echolog "删除 nftables 规则完成。"
	return "$status"
}

flush_include() {
	echo '#!/bin/sh' >$FWI
}

gen_include() {
	flush_include
	local nft_chain_file=$TMP_PATH/PSW_RULE.nft
	echo '#!/bin/sh' > $nft_chain_file
	nft list table $NFTABLE_NAME >> $nft_chain_file

	local __nft=" "
	__nft=$(cat <<- EOF

		[ -z "\$(nft list chain $NFTABLE_NAME mangle_prerouting | grep PSW_DIVERT)" ] && nft -f ${nft_chain_file}

		${MY_PATH} update_lan_sets
		${MY_PATH} update_wan_sets
		${MY_PATH} fw4_flow_bypass
	EOF
	)

	cat <<-EOF >> $FWI
	${__nft}

	return 0
	EOF
	return 0
}

start() {
	[ "$ENABLED_DEFAULT_ACL" = 0 ] && [ "$ENABLED_ACLS" = 0 ] && return
	add_firewall_rule
	gen_include
}

stop() {
	[ -z "$(command -v echolog)" ] && . "$UTILS_PATH"
	local flush_sets=0
	if [ "$(config_n_get @global[0] flush_set_on_reboot 0)" = "1" ] || [ "$(config_n_get @global[0] flush_set 0)" = "1" ]; then
		flush_sets=1
	fi
	if del_firewall_rule "$flush_sets" && [ "$flush_sets" = "1" ]; then
		echolog "清空 NFTSet。"
		uci -q delete ${CONFIG}.@global[0].flush_set
		uci -q commit ${CONFIG}
		rm -rf $TMP_PATH2/singbox*
		rm -rf $TMP_PATH2/dnsmasq*
		rm -rf $TMP_PATH2/geo_output
		rm -rf $TMP_PATH2/geodata
		rm -rf $TMP_PATH2/user_rules
	fi
	flush_include 2>/dev/null || :
}

arg1=$1
[ $# -gt 0 ] && shift
case $arg1 in
filter_vps_addr)
	filter_vps_addr "$@"
	;;
filter_direct_node_list)
	filter_direct_node_list
	;;
mwan3_start)
	mwan3_start
	;;
mwan3_stop)
	mwan3_stop
	;;
fw4_flow_bypass)
	add_fw4_flow_offload_bypass
	;;
update_wan_sets)
	update_wan_sets "$@"
	;;
update_lan_sets)
	update_lan_sets
	;;
stop)
	stop
	;;
start)
	start
	;;
*) ;;
esac
