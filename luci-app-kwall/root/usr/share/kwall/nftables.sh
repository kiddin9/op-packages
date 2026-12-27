#!/bin/sh

DIR="$(cd "$(dirname "$0")" && pwd)"
MY_PATH=$DIR/nftables.sh
UTILS_PATH=$DIR/utils.sh
[ -z "$(command -v config_n_get)" ] && [ -f "$UTILS_PATH" ] && . "$UTILS_PATH"
NFTABLE_NAME="inet kwall"
NFTSET_LOCAL="kwl_local"
NFTSET_WAN="kwl_wan"
NFTSET_LAN="kwl_lan"
NFTSET_LAN_PROXY="kwl_lan_proxy"
NFTSET_VPS="kwl_vps"
NFTSET_SHUNT="kwl_shunt"
NFTSET_GFW="kwl_gfw"
NFTSET_CHN="kwl_chn"
NFTSET_BLACK="kwl_black"
NFTSET_WHITE="kwl_white"
NFTSET_BLOCK="kwl_block"

NFTSET_LOCAL6="kwl_local6"
NFTSET_WAN6="kwl_wan6"
NFTSET_LAN6="kwl_lan6"
NFTSET_LAN_PROXY6="kwl_lan_proxy6"
NFTSET_VPS6="kwl_vps6"
NFTSET_SHUNT6="kwl_shunt6"
NFTSET_GFW6="kwl_gfw6"
NFTSET_CHN6="kwl_chn6"
NFTSET_BLACK6="kwl_black6"
NFTSET_WHITE6="kwl_white6"
NFTSET_BLOCK6="kwl_block6"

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

NFTSET_BYPASS_MAC="kwl_bypass_mac"
NFTSET_BYPASS_IP="kwl_bypass_ip"
NFTSET_BYPASS_IP6="kwl_bypass_ip6"
NFTSET_WL_MAC="kwl_wl_mac"
NFTSET_WL_IP="kwl_wl_ip"
NFTSET_WL_IP6="kwl_wl_ip6"
NFTSET_NOFAKE_MAC="kwl_nofake_mac"
NFTSET_NOFAKE_IP="kwl_nofake_ip"
NFTSET_NOFAKE_IP6="kwl_nofake_ip6"

# ASCII code for KWL1.Use whatever,just not the same.
# Keep the 0x00ff0000 field clear to avoid Tailscale connmark restoration.
FWMARK="0x4b005731"
TUN_FWMARK="0x4b005732"
CAPTURE_DIRECT_TS_FILE="/var/run/${CONFIG}_capture_direct.ts"
CAPTURE_DIRECT_PID_FILE="/var/run/${CONFIG}_capture_direct.pid"
CAPTURE_DIRECT_LEASE_SEC=60

FWI=$(uci -q get firewall.kwall.path 2>/dev/null)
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

gen_mac_nftset() {
	local nftset_name="${1}"
	if ! nft list set $NFTABLE_NAME $nftset_name >/dev/null 2>&1; then
		nft "add set $NFTABLE_NAME $nftset_name { type ether_addr; }"
	else
		nft "flush set $NFTABLE_NAME $nftset_name" 2>/dev/null
	fi
}

setup_lan_acl_chains() {
	gen_mac_nftset $NFTSET_BYPASS_MAC
	gen_nftset $NFTSET_BYPASS_IP ipv4_addr 0
	nft "flush set $NFTABLE_NAME $NFTSET_BYPASS_IP" 2>/dev/null
	gen_nftset $NFTSET_BYPASS_IP6 ipv6_addr 0
	nft "flush set $NFTABLE_NAME $NFTSET_BYPASS_IP6" 2>/dev/null

	gen_mac_nftset $NFTSET_WL_MAC
	gen_nftset $NFTSET_WL_IP ipv4_addr 0
	nft "flush set $NFTABLE_NAME $NFTSET_WL_IP" 2>/dev/null
	gen_nftset $NFTSET_WL_IP6 ipv6_addr 0
	nft "flush set $NFTABLE_NAME $NFTSET_WL_IP6" 2>/dev/null

	gen_mac_nftset $NFTSET_NOFAKE_MAC
	gen_nftset $NFTSET_NOFAKE_IP ipv4_addr 0
	nft "flush set $NFTABLE_NAME $NFTSET_NOFAKE_IP" 2>/dev/null
	gen_nftset $NFTSET_NOFAKE_IP6 ipv6_addr 0
	nft "flush set $NFTABLE_NAME $NFTSET_NOFAKE_IP6" 2>/dev/null

	nft "add chain $NFTABLE_NAME KWL_LAN_ACL_NAT"
	nft "flush chain $NFTABLE_NAME KWL_LAN_ACL_NAT"
	nft "add chain $NFTABLE_NAME KWL_LAN_ACL_MANGLE"
	nft "flush chain $NFTABLE_NAME KWL_LAN_ACL_MANGLE"

	# Preserve established TProxy sockets and WAN reply traffic before any LAN ACL evaluation
	nft "add rule $NFTABLE_NAME KWL_LAN_ACL_MANGLE meta l4proto tcp socket transparent 1 counter return"
	nft "add rule $NFTABLE_NAME KWL_LAN_ACL_MANGLE ct direction reply counter return"
	nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT ct direction reply counter return"

	local lan_mode=$(config_n_get @global[0] lan_access_mode "default")
	local bypass_macs="" bypass_ip4s="" bypass_ip6s=""
	local wl_macs="" wl_ip4s="" wl_ip6s=""
	local nf_macs="" nf_ip4s="" nf_ip6s=""
	local has_b_mac=0 has_b_ip4=0 has_b_ip6=0
	local has_w_mac=0 has_w_ip4=0 has_w_ip6=0
	local has_nf_mac=0 has_nf_ip4=0 has_nf_ip6=0
	local port_exempt_sids=""

	local sid src pol en nf
	for sid in $(uci -q show "${CONFIG}" | sed -n 's/^'"${CONFIG}"'\.\([^.=]*\)=lan_acl$/\1/p'); do
		en=$(config_n_get "$sid" enabled "1")
		[ "$en" = "1" ] || continue
		src=$(config_n_get "$sid" source "")
		pol=$(config_n_get "$sid" policy "bypass")
		nf=$(config_n_get "$sid" no_fakeip "0")
		[ -n "$src" ] || continue
		local stype=""
		if echo "$src" | grep -qE '^([A-Fa-f0-9]{2}:){5}[A-Fa-f0-9]{2}$'; then
			stype="mac"
			src=$(echo "$src" | tr 'A-F' 'a-f')
		elif echo "$src" | grep -q ':'; then
			stype="ip6"
		else
			stype="ip4"
		fi

		if [ "$pol" = "bypass" ]; then
			if [ "$stype" = "mac" ]; then bypass_macs="$bypass_macs $src"; has_b_mac=1
			elif [ "$stype" = "ip4" ]; then bypass_ip4s="$bypass_ip4s $src"; has_b_ip4=1
			else bypass_ip6s="$bypass_ip6s $src"; has_b_ip6=1; fi
		elif [ "$pol" = "whitelist" ]; then
			if [ "$stype" = "mac" ]; then wl_macs="$wl_macs $src"; has_w_mac=1
			elif [ "$stype" = "ip4" ]; then wl_ip4s="$wl_ip4s $src"; has_w_ip4=1
			else wl_ip6s="$wl_ip6s $src"; has_w_ip6=1; fi
		elif [ "$pol" = "port_exempt" ]; then
			port_exempt_sids="$port_exempt_sids $sid"
			if [ "$stype" = "mac" ]; then wl_macs="$wl_macs $src"; has_w_mac=1
			elif [ "$stype" = "ip4" ]; then wl_ip4s="$wl_ip4s $src"; has_w_ip4=1
			else wl_ip6s="$wl_ip6s $src"; has_w_ip6=1; fi
		fi
		if [ "$nf" = "1" ] && [ "$pol" != "bypass" ]; then
			if [ "$stype" = "mac" ]; then nf_macs="$nf_macs $src"; has_nf_mac=1
			elif [ "$stype" = "ip4" ]; then nf_ip4s="$nf_ip4s $src"; has_nf_ip4=1
			else nf_ip6s="$nf_ip6s $src"; has_nf_ip6=1; fi
		fi
	done

	[ "$has_b_mac" = "1" ] && printf '%s\n' $bypass_macs | insert_nftset $NFTSET_BYPASS_MAC
	[ "$has_b_ip4" = "1" ] && printf '%s\n' $bypass_ip4s | insert_nftset $NFTSET_BYPASS_IP
	[ "$has_b_ip6" = "1" ] && printf '%s\n' $bypass_ip6s | insert_nftset $NFTSET_BYPASS_IP6

	[ "$has_w_mac" = "1" ] && printf '%s\n' $wl_macs | insert_nftset $NFTSET_WL_MAC
	[ "$has_w_ip4" = "1" ] && printf '%s\n' $wl_ip4s | insert_nftset $NFTSET_WL_IP
	[ "$has_w_ip6" = "1" ] && printf '%s\n' $wl_ip6s | insert_nftset $NFTSET_WL_IP6

	[ "$has_nf_mac" = "1" ] && printf '%s\n' $nf_macs | insert_nftset $NFTSET_NOFAKE_MAC
	[ "$has_nf_ip4" = "1" ] && printf '%s\n' $nf_ip4s | insert_nftset $NFTSET_NOFAKE_IP
	[ "$has_nf_ip6" = "1" ] && printf '%s\n' $nf_ip6s | insert_nftset $NFTSET_NOFAKE_IP6

	# 1. Explicit kernel direct bypass sets always win first
	if [ "$has_b_mac" = "1" ]; then
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT ether saddr @$NFTSET_BYPASS_MAC counter accept"
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_MANGLE ether saddr @$NFTSET_BYPASS_MAC counter accept"
	fi
	if [ "$has_b_ip4" = "1" ]; then
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT meta nfproto ipv4 ip saddr @$NFTSET_BYPASS_IP counter accept"
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_MANGLE meta nfproto ipv4 ip saddr @$NFTSET_BYPASS_IP counter accept"
	fi
	if [ "$has_b_ip6" = "1" ]; then
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT meta nfproto ipv6 ip6 saddr @$NFTSET_BYPASS_IP6 counter accept"
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_MANGLE meta nfproto ipv6 ip6 saddr @$NFTSET_BYPASS_IP6 counter accept"
	fi

	# 2. Whitelist proxy mode: non-whitelisted LAN clients exit inet kwall immediately (O(1) De Morgan rule)
	if [ "$lan_mode" = "whitelist" ]; then
		local v4_cond="meta nfproto ipv4 ip saddr @$NFTSET_LAN"
		[ "$has_w_mac" = "1" ] && v4_cond="$v4_cond ether saddr != @$NFTSET_WL_MAC"
		[ "$has_w_ip4" = "1" ] && v4_cond="$v4_cond ip saddr != @$NFTSET_WL_IP"
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT $v4_cond counter accept"
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_MANGLE $v4_cond counter accept"

		local v6_cond="meta nfproto ipv6 ip6 saddr @$NFTSET_LAN6"
		[ "$has_w_mac" = "1" ] && v6_cond="$v6_cond ether saddr != @$NFTSET_WL_MAC"
		[ "$has_w_ip6" = "1" ] && v6_cond="$v6_cond ip6 saddr != @$NFTSET_WL_IP6"
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT $v6_cond counter accept"
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_MANGLE $v6_cond counter accept"
		echolog "  - 设备访问控制：白名单代理模式已启用（未加白设备内核零穿透直通）"
	elif [ "$has_b_mac" = "1" ] || [ "$has_b_ip4" = "1" ] || [ "$has_b_ip6" = "1" ]; then
		echolog "  - 设备访问控制：已加载内核零穿透直通绕过集合"
	fi

	# 2b. Per-device FakeIP Exemption (redirect DNS 53 directly to Sing-Box realip-dns-in, bypassing FakeIP & dnsmasq FakeIP cache)
	local realip_dns_port=$(get_cache_var "REALIP_DNS_PORT")
	if [ -n "$realip_dns_port" ] && { [ "$has_nf_mac" = "1" ] || [ "$has_nf_ip4" = "1" ] || [ "$has_nf_ip6" = "1" ]; }; then
		[ "$has_nf_mac" = "1" ] && nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT ether saddr @$NFTSET_NOFAKE_MAC meta l4proto { tcp, udp } th dport 53 counter redirect to :${realip_dns_port}"
		[ "$has_nf_ip4" = "1" ] && nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT meta nfproto ipv4 ip saddr @$NFTSET_NOFAKE_IP meta l4proto { tcp, udp } th dport 53 counter redirect to :${realip_dns_port}"
		[ "$has_nf_ip6" = "1" ] && nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT meta nfproto ipv6 ip6 saddr @$NFTSET_NOFAKE_IP6 meta l4proto { tcp, udp } th dport 53 counter redirect to :${realip_dns_port}"
	fi

	# 3. Per-device Gaming / P2P High-Port Exemption (keep DNS 53 & FakeIP in KWall; bypass non-proxied ports)
	if [ -n "$port_exempt_sids" ]; then
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT meta l4proto { tcp, udp } th dport 53 counter return"
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_MANGLE meta l4proto { tcp, udp } th dport 53 counter return"
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT meta nfproto ipv4 ip daddr $FAKE_IP counter return"
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_MANGLE meta nfproto ipv4 ip daddr $FAKE_IP counter return"
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_MANGLE meta nfproto ipv6 ip6 daddr $FAKE_IP_6 counter return"

		local psid psrc rmk tp up match_expr tp_set up_set
		for psid in $port_exempt_sids; do
			psrc=$(config_n_get "$psid" source "")
			rmk=$(config_n_get "$psid" remarks "$psrc" | tr -d '"\\;\r\n')
			tp=$(config_n_get "$psid" tcp_ports "80,443")
			up=$(config_n_get "$psid" udp_ports "disable")
			if echo "$psrc" | grep -qE '^([A-Fa-f0-9]{2}:){5}[A-Fa-f0-9]{2}$'; then
				match_expr="ether saddr $(echo "$psrc" | tr 'A-F' 'a-f')"
			elif echo "$psrc" | grep -q ':'; then
				match_expr="meta nfproto ipv6 ip6 saddr $psrc"
			else
				match_expr="meta nfproto ipv4 ip saddr $psrc"
			fi
			if [ "$tp" = "disable" ] || [ -z "$tp" ]; then
				nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT ${match_expr} meta l4proto tcp counter accept comment \"$rmk\""
				nft "add rule $NFTABLE_NAME KWL_LAN_ACL_MANGLE ${match_expr} meta l4proto tcp counter accept comment \"$rmk\""
			elif ! has_1_65535 "$tp"; then
				tp_set=$(factor "$tp" "tcp dport !=")
				if [ -n "$tp_set" ]; then
					nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT ${match_expr} ${tp_set} counter accept comment \"$rmk\""
					nft "add rule $NFTABLE_NAME KWL_LAN_ACL_MANGLE ${match_expr} ${tp_set} counter accept comment \"$rmk\""
				fi
			fi
			if [ "$up" = "disable" ] || [ -z "$up" ]; then
				nft "add rule $NFTABLE_NAME KWL_LAN_ACL_MANGLE ${match_expr} meta l4proto udp counter accept comment \"$rmk\""
			elif ! has_1_65535 "$up"; then
				up_set=$(factor "$up" "udp dport !=")
				[ -n "$up_set" ] && nft "add rule $NFTABLE_NAME KWL_LAN_ACL_MANGLE ${match_expr} ${up_set} counter accept comment \"$rmk\""
			fi
			echolog "  - 设备端口直通豁免：[${rmk}] (代理 TCP:${tp:-disable} / UDP:${up:-disable}，其余高端口内核直通)"
		done
	fi
}

reload_lan_acl() {
	nft list table "$NFTABLE_NAME" >/dev/null 2>&1 || return 0
	setup_lan_acl_chains
	[ "$(get_cache_var "CAPTURE_DIRECT_SUPPORTED")" = "1" ] && populate_direct_bypass_chains
	[ -d "$TMP_PATH" ] && gen_include 2>/dev/null || true
	sync_capture_direct_state
}

populate_direct_bypass_chains() {
	nft list table "$NFTABLE_NAME" >/dev/null 2>&1 || return 0
	if [ "$(get_cache_var "CAPTURE_HAS_WHITE4")" = "1" ]; then
		nft "add chain $NFTABLE_NAME KWL_BYPASS_WHITE" 2>/dev/null
		nft "flush chain $NFTABLE_NAME KWL_BYPASS_WHITE" 2>/dev/null
		nft "add rule $NFTABLE_NAME KWL_BYPASS_WHITE iif != \"lo\" mark != ${FWMARK} ip daddr @${NFTSET_WHITE} counter accept"
		nft "add rule $NFTABLE_NAME KWL_BYPASS_WHITE iif != \"lo\" mark != ${FWMARK} ip daddr @${NFTSET_WHITE_STATIC} counter accept"
	fi
	if [ "$(get_cache_var "CAPTURE_HAS_CHN4")" = "1" ]; then
		nft "add chain $NFTABLE_NAME KWL_BYPASS_CHN" 2>/dev/null
		nft "flush chain $NFTABLE_NAME KWL_BYPASS_CHN" 2>/dev/null
		nft "add rule $NFTABLE_NAME KWL_BYPASS_CHN iif != \"lo\" mark != ${FWMARK} ip daddr @${NFTSET_CHN} counter accept"
		nft "add rule $NFTABLE_NAME KWL_BYPASS_CHN iif != \"lo\" mark != ${FWMARK} ip daddr @${NFTSET_CHN_STATIC} counter accept"
	fi
	if [ "$(get_cache_var "CAPTURE_HAS_WHITE6")" = "1" ]; then
		nft "add chain $NFTABLE_NAME KWL_BYPASS_WHITE6" 2>/dev/null
		nft "flush chain $NFTABLE_NAME KWL_BYPASS_WHITE6" 2>/dev/null
		nft "add rule $NFTABLE_NAME KWL_BYPASS_WHITE6 iif != \"lo\" mark != ${FWMARK} ip6 daddr @${NFTSET_WHITE6} counter accept"
		nft "add rule $NFTABLE_NAME KWL_BYPASS_WHITE6 iif != \"lo\" mark != ${FWMARK} ip6 daddr @${NFTSET_WHITE6_STATIC} counter accept"
	fi
	if [ "$(get_cache_var "CAPTURE_HAS_CHN6")" = "1" ]; then
		nft "add chain $NFTABLE_NAME KWL_BYPASS_CHN6" 2>/dev/null
		nft "flush chain $NFTABLE_NAME KWL_BYPASS_CHN6" 2>/dev/null
		nft "add rule $NFTABLE_NAME KWL_BYPASS_CHN6 iif != \"lo\" mark != ${FWMARK} ip6 daddr @${NFTSET_CHN6} counter accept"
		nft "add rule $NFTABLE_NAME KWL_BYPASS_CHN6 iif != \"lo\" mark != ${FWMARK} ip6 daddr @${NFTSET_CHN6_STATIC} counter accept"
	fi
	if [ "$(get_cache_var "CAPTURE_HAS_V6_GUARD")" = "1" ]; then
		nft "add chain $NFTABLE_NAME KWL_BYPASS_V6_GUARD" 2>/dev/null
		nft "flush chain $NFTABLE_NAME KWL_BYPASS_V6_GUARD" 2>/dev/null
		nft "add rule $NFTABLE_NAME KWL_BYPASS_V6_GUARD ip6 daddr @${NFTSET_WHITE6} counter accept"
		nft "add rule $NFTABLE_NAME KWL_BYPASS_V6_GUARD ip6 daddr @${NFTSET_WHITE6_STATIC} counter accept"
		nft "add rule $NFTABLE_NAME KWL_BYPASS_V6_GUARD ip6 daddr @${NFTSET_CHN6} counter accept"
		nft "add rule $NFTABLE_NAME KWL_BYPASS_V6_GUARD ip6 daddr @${NFTSET_CHN6_STATIC} counter accept"
	fi
}

flush_direct_bypass_chains() {
	nft list table "$NFTABLE_NAME" >/dev/null 2>&1 || return 0
	local _c
	for _c in KWL_BYPASS_WHITE KWL_BYPASS_CHN KWL_BYPASS_WHITE6 KWL_BYPASS_CHN6 KWL_BYPASS_V6_GUARD; do
		nft "flush chain $NFTABLE_NAME $_c" 2>/dev/null || true
	done
}

ensure_capture_direct_watchdog() {
	if [ -f "$CAPTURE_DIRECT_PID_FILE" ]; then
		local _wpid=$(cat "$CAPTURE_DIRECT_PID_FILE" 2>/dev/null)
		if [ -n "$_wpid" ] && kill -0 "$_wpid" 2>/dev/null; then
			return 0
		fi
	fi
	(
		while [ -f "$CAPTURE_DIRECT_TS_FILE" ]; do
			sleep 10
			[ -f "$CAPTURE_DIRECT_TS_FILE" ] || exit 0
			local _now=$(date +%s 2>/dev/null || echo 0)
			local _ts=$(cat "$CAPTURE_DIRECT_TS_FILE" 2>/dev/null || echo 0)
			case "$_ts" in ''|*[!0-9]*) _ts=0 ;; esac
			if [ $((_now - _ts)) -ge "$CAPTURE_DIRECT_LEASE_SEC" ]; then
				rm -f "$CAPTURE_DIRECT_TS_FILE" "$CAPTURE_DIRECT_PID_FILE"
				"$MY_PATH" capture_direct_off
				exit 0
			fi
		done
		rm -f "$CAPTURE_DIRECT_PID_FILE"
	) </dev/null >/dev/null 2>&1 &
	echo "$!" > "$CAPTURE_DIRECT_PID_FILE" 2>/dev/null
}

capture_direct_on() {
	[ "$(get_cache_var "CAPTURE_DIRECT_SUPPORTED")" = "1" ] || return 1
	nft list table "$NFTABLE_NAME" >/dev/null 2>&1 || return 1
	date +%s > "$CAPTURE_DIRECT_TS_FILE" 2>/dev/null
	flush_direct_bypass_chains
	ensure_capture_direct_watchdog
	return 0
}

capture_direct_off() {
	rm -f "$CAPTURE_DIRECT_TS_FILE"
	if [ -f "$CAPTURE_DIRECT_PID_FILE" ]; then
		local _wpid=$(cat "$CAPTURE_DIRECT_PID_FILE" 2>/dev/null)
		rm -f "$CAPTURE_DIRECT_PID_FILE"
		if [ -n "$_wpid" ] && [ "$_wpid" != "$$" ]; then
			kill "$_wpid" >/dev/null 2>&1 || true
		fi
	fi
	populate_direct_bypass_chains
	return 0
}

sync_capture_direct_state() {
	if [ -f "$CAPTURE_DIRECT_TS_FILE" ]; then
		local _now=$(date +%s 2>/dev/null || echo 0)
		local _ts=$(cat "$CAPTURE_DIRECT_TS_FILE" 2>/dev/null || echo 0)
		case "$_ts" in ''|*[!0-9]*) _ts=0 ;; esac
		if [ "$(get_cache_var "CAPTURE_DIRECT_SUPPORTED")" = "1" ] && [ $((_now - _ts)) -lt "$CAPTURE_DIRECT_LEASE_SEC" ]; then
			flush_direct_bypass_chains
			ensure_capture_direct_watchdog
			return 0
		fi
		rm -f "$CAPTURE_DIRECT_TS_FILE" "$CAPTURE_DIRECT_PID_FILE"
	fi
	[ "$(get_cache_var "CAPTURE_DIRECT_SUPPORTED")" = "1" ] && populate_direct_bypass_chains
	return 0
}

load_acl() {
	[ "$ENABLED_DEFAULT_ACL" = 1 ] && [ "$CLIENT_PROXY" = 1 ] && {
		echolog "  - 局域网透明代理规则："
		msg="【默认】，"
		local _cl_tcp_no_redir="$TCP_NO_REDIR_PORTS"
		local _cl_udp_no_redir="$UDP_NO_REDIR_PORTS"
		[ "$TCP_REDIR_PORTS" = "disable" ] && _cl_tcp_no_redir="1:65535"
		[ "$UDP_REDIR_PORTS" = "disable" ] && _cl_udp_no_redir="1:65535"

		[ "$_cl_tcp_no_redir" != "disable" ] && {
			nft "add rule $NFTABLE_NAME $nft_prerouting_chain ip protocol tcp $(factor $_cl_tcp_no_redir "tcp dport") counter return comment \"默认\""
			[ -z "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME KWL_TCP_FILTER ip protocol tcp $(factor $_cl_tcp_no_redir "tcp dport") counter return comment \"默认\""
			nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto tcp $(factor $_cl_tcp_no_redir "tcp dport") counter return comment \"默认\""
			if ! has_1_65535 "$_cl_tcp_no_redir"; then
				echolog "     - ${msg}不代理 TCP 端口[${_cl_tcp_no_redir}]"
			else
				unset TCP_PROXY_MODE
				echolog "     - ${msg}不代理所有 TCP 端口"
			fi
		}

		[ "$_cl_udp_no_redir" != "disable" ] && {
			nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp $(factor $_cl_udp_no_redir "udp dport") counter return comment \"默认\""
			nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp $(factor $_cl_udp_no_redir "udp dport") counter return comment \"默认\""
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
				nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp udp dport 853 counter reject comment \"默认\""
				nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol tcp tcp dport 853 counter reject comment \"默认\""
				[ -z "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME KWL_TCP_FILTER ip protocol tcp tcp dport 853 counter reject with tcp reset comment \"默认\""
				nft "add rule $NFTABLE_NAME KWL_DNS_BLOCK6 meta l4proto { tcp, udp } th dport 853 counter reject comment \"默认\""
			fi
			nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp udp dport 123 counter return comment \"默认\""
			nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp udp dport 53 counter return comment \"默认\""
			nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol tcp tcp dport 53 counter return comment \"默认\""
			nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp udp dport 123 counter return comment \"默认\""
			nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp udp dport 53 counter return comment \"默认\""
			nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto tcp tcp dport 53 counter return comment \"默认\""
			nft "add rule $NFTABLE_NAME KWL_DNS meta l4proto udp udp dport 53 counter redirect to :${DNS_REDIRECT} comment \"默认\""
			nft "add rule $NFTABLE_NAME KWL_DNS meta l4proto tcp tcp dport 53 counter redirect to :${DNS_REDIRECT} comment \"默认\""
			[ "$DNS_REDIRECT" = "53" ] || {
				echolog "     - ${msg}DNS 重定向到专用服务器[${DNS_REDIRECT}]"
			}
		fi

		local _cap_sup="$(get_cache_var "CAPTURE_DIRECT_SUPPORTED")"

		[ -n "${TCP_PROXY_MODE}" ] || [ -n "${UDP_PROXY_MODE}" ] && {
			if [ "${USE_BLOCK_LIST}" = "1" ] || [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
				nft_rule_dual "KWL_MANGLE" "ip daddr" "$NFTSET_BLOCK" "counter reject comment \"默认\""
				[ -z "${is_tproxy}" ] && nft_rule_dual "KWL_TCP_FILTER" "ip daddr" "$NFTSET_BLOCK" "counter reject with tcp reset comment \"默认\""
			fi
			if [ "${USE_DIRECT_LIST}" = "1" ] || [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
				if [ "$_cap_sup" = "1" ]; then
					set_cache_var "CAPTURE_HAS_WHITE4" "1"
					nft "add chain $NFTABLE_NAME KWL_BYPASS_WHITE" 2>/dev/null
					[ "${USE_DIRECT_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_MANGLE meta nfproto ipv4 counter jump KWL_BYPASS_WHITE comment \"默认\""
					[ -z "${is_tproxy}" ] && {
						nft "add rule $NFTABLE_NAME KWL_TCP_FILTER meta nfproto ipv4 counter jump KWL_BYPASS_WHITE comment \"默认\""
						[ "${USE_DIRECT_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_NAT meta nfproto ipv4 counter jump KWL_BYPASS_WHITE comment \"默认\""
					}
				else
					[ "${USE_DIRECT_LIST}" = "1" ] && nft_rule_dual "KWL_MANGLE" "ip daddr" "$NFTSET_WHITE" "counter return comment \"默认\""
					[ -z "${is_tproxy}" ] && {
						nft_rule_dual "KWL_TCP_FILTER" "ip daddr" "$NFTSET_WHITE" "counter return comment \"默认\""
						[ "${USE_DIRECT_LIST}" = "1" ] && nft_rule_dual "KWL_NAT" "ip daddr" "$NFTSET_WHITE" "counter return comment \"默认\""
					}
				fi
			fi
			if [ -n "$DNS_REDIRECT" ] && [ "$(config_n_get @global[0] dns_redirect "1")" = "1" ] && ! is_returnhome_mode; then
				nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol tcp ip daddr { ${HTTPDNS_PRIV_V4} } ip daddr != @$NFTSET_WHITE_STATIC tcp dport { 80, 443 } counter reject with tcp reset comment \"KWL_HTTPDNS\""
				nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp ip daddr { ${HTTPDNS_PRIV_V4} } ip daddr != @$NFTSET_WHITE_STATIC udp dport { 80, 443 } counter reject comment \"KWL_HTTPDNS\""
				[ -z "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME KWL_TCP_FILTER ip protocol tcp ip daddr { ${HTTPDNS_PRIV_V4} } ip daddr != @$NFTSET_WHITE_STATIC tcp dport { 80, 443 } counter reject with tcp reset comment \"KWL_HTTPDNS\""
			fi
			[ "$PROXY_IPV6" = "1" ] && {
				{ [ "${USE_BLOCK_LIST}" = "1" ] || [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; } && nft_rule_dual "KWL_MANGLE_V6" "ip6 daddr" "$NFTSET_BLOCK6" "counter reject comment \"默认\""
				if [ "${USE_DIRECT_LIST}" = "1" ] || [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
					if [ "$_cap_sup" = "1" ]; then
						set_cache_var "CAPTURE_HAS_WHITE6" "1"
						nft "add chain $NFTABLE_NAME KWL_BYPASS_WHITE6" 2>/dev/null
						nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 counter jump KWL_BYPASS_WHITE6 comment \"默认\""
					else
						nft_rule_dual "KWL_MANGLE_V6" "ip6 daddr" "$NFTSET_WHITE6" "counter return comment \"默认\""
					fi
				fi
			}

			[ -n "${TCP_PROXY_MODE}" ] && [ "$GLOBAL_CORE_DROP_PORTS" != "1" ] && [ "$TCP_PROXY_DROP_PORTS" != "disable" ] && {
				[ "$PROXY_IPV6" = "1" ] && {
					nft "add chain $NFTABLE_NAME KWL_DROP_TCP_PORTS6"
					nft "flush chain $NFTABLE_NAME KWL_DROP_TCP_PORTS6"
					[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_DROP_TCP_PORTS6 ip6 daddr $FAKE_IP_6 counter reject comment \"默认\""
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "KWL_DROP_TCP_PORTS6" "ip6 daddr" "$NFTSET_BLACK6" "counter reject comment \"默认\""
					[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_DROP_TCP_PORTS6 ip6 daddr @$NFTSET_GFW6 counter reject comment \"默认\""
					[ "${CHN_LIST}" != "0" ] && nft_rule_dual "KWL_DROP_TCP_PORTS6" "ip6 daddr" "$NFTSET_CHN6" "$(get_jump_nft ${CHN_LIST} "counter reject") comment \"默认\""
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "KWL_DROP_TCP_PORTS6" "ip6 daddr" "$NFTSET_SHUNT6" "counter reject comment \"默认\""
					[ "${TCP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME KWL_DROP_TCP_PORTS6 counter reject comment \"默认\""
					nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto tcp $(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter jump KWL_DROP_TCP_PORTS6 comment \"默认\""
				}

				nft "add chain $NFTABLE_NAME KWL_DROP_TCP_PORTS"
				nft "flush chain $NFTABLE_NAME KWL_DROP_TCP_PORTS"
				[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_DROP_TCP_PORTS ip daddr $FAKE_IP counter reject comment \"默认\""
				[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "KWL_DROP_TCP_PORTS" "ip daddr" "$NFTSET_BLACK" "counter reject comment \"默认\""
				[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_DROP_TCP_PORTS ip daddr @$NFTSET_GFW counter reject comment \"默认\""
				[ "${CHN_LIST}" != "0" ] && nft_rule_dual "KWL_DROP_TCP_PORTS" "ip daddr" "$NFTSET_CHN" "$(get_jump_nft ${CHN_LIST} "counter reject") comment \"默认\""
				[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "KWL_DROP_TCP_PORTS" "ip daddr" "$NFTSET_SHUNT" "counter reject comment \"默认\""
				[ "${TCP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME KWL_DROP_TCP_PORTS counter reject comment \"默认\""
				local _tcp_drop_chain="KWL_MANGLE"
				[ -z "${is_tproxy}" ] && _tcp_drop_chain="KWL_TCP_FILTER"
				nft "add rule $NFTABLE_NAME $_tcp_drop_chain ip protocol tcp $(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter jump KWL_DROP_TCP_PORTS comment \"默认\""
				echolog "     - ${msg}屏蔽代理 TCP 端口[${TCP_PROXY_DROP_PORTS}]"
			}

			[ -n "${UDP_PROXY_MODE}" ] && [ "$GLOBAL_CORE_DROP_PORTS" != "1" ] && [ "$UDP_PROXY_DROP_PORTS" != "disable" ] && {
				[ "$PROXY_IPV6" = "1" ] && {
					nft "add chain $NFTABLE_NAME KWL_DROP_UDP_PORTS6"
					nft "flush chain $NFTABLE_NAME KWL_DROP_UDP_PORTS6"
					[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_DROP_UDP_PORTS6 ip6 daddr $FAKE_IP_6 counter reject comment \"默认\""
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "KWL_DROP_UDP_PORTS6" "ip6 daddr" "$NFTSET_BLACK6" "counter reject comment \"默认\""
					[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_DROP_UDP_PORTS6 ip6 daddr @$NFTSET_GFW6 counter reject comment \"默认\""
					[ "${CHN_LIST}" != "0" ] && nft_rule_dual "KWL_DROP_UDP_PORTS6" "ip6 daddr" "$NFTSET_CHN6" "$(get_jump_nft ${CHN_LIST} "counter reject") comment \"默认\""
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "KWL_DROP_UDP_PORTS6" "ip6 daddr" "$NFTSET_SHUNT6" "counter reject comment \"默认\""
					[ "${UDP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME KWL_DROP_UDP_PORTS6 counter reject comment \"默认\""
					nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter jump KWL_DROP_UDP_PORTS6 comment \"默认\""
				}
				nft "add chain $NFTABLE_NAME KWL_DROP_UDP_PORTS"
				nft "flush chain $NFTABLE_NAME KWL_DROP_UDP_PORTS"
				[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_DROP_UDP_PORTS ip daddr $FAKE_IP counter reject comment \"默认\""
				[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "KWL_DROP_UDP_PORTS" "ip daddr" "$NFTSET_BLACK" "counter reject comment \"默认\""
				[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_DROP_UDP_PORTS ip daddr @$NFTSET_GFW counter reject comment \"默认\""
				[ "${CHN_LIST}" != "0" ] && nft_rule_dual "KWL_DROP_UDP_PORTS" "ip daddr" "$NFTSET_CHN" "$(get_jump_nft ${CHN_LIST} "counter reject") comment \"默认\""
				[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "KWL_DROP_UDP_PORTS" "ip daddr" "$NFTSET_SHUNT" "counter reject comment \"默认\""
				[ "${UDP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME KWL_DROP_UDP_PORTS counter reject comment \"默认\""
				nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter jump KWL_DROP_UDP_PORTS comment \"默认\""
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
					nft_chain="KWL_MANGLE"
					nft_j="counter jump KWL_RULE"
				else
					msg2="${msg2}(REDIRECT:${REDIR_PORT})"
					nft_chain="KWL_NAT"
					nft_j="$(REDIRECT $REDIR_PORT)"
				fi

				local _def_set_ports=$(resolve_set_tcp_ports "$TCP_REDIR_PORTS")
				local _def_all_ports=$(resolve_catchall_tcp_ports "$TCP_REDIR_PORTS" "$CHN_LIST" "$USE_GFW_LIST" "$TCP_PROXY_MODE" "$USE_SHUNT_NODE")
				if [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
					if [ "$_cap_sup" = "1" ]; then
						set_cache_var "CAPTURE_HAS_WHITE4" "1"
						nft "add chain $NFTABLE_NAME KWL_BYPASS_WHITE" 2>/dev/null
						nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp counter jump KWL_BYPASS_WHITE comment \"默认\""
					else
						nft_rule_dual "$nft_chain" "ip protocol tcp ip daddr" "$NFTSET_WHITE" "counter return comment \"默认\""
					fi
					nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp ip daddr $FAKE_IP ${nft_j} comment \"默认\""
					nft_rule_dual "$nft_chain" "ip protocol tcp ip daddr" "$NFTSET_BLACK" "${nft_j} comment \"默认\""
					nft_rule_dual "$nft_chain" "ip protocol tcp ip daddr" "$NFTSET_SHUNT" "${nft_j} comment \"默认\""
					if [ "$_cap_sup" = "1" ]; then
						set_cache_var "CAPTURE_HAS_CHN4" "1"
						nft "add chain $NFTABLE_NAME KWL_BYPASS_CHN" 2>/dev/null
						nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp counter jump KWL_BYPASS_CHN comment \"默认\""
					else
						nft_rule_dual "$nft_chain" "ip protocol tcp ip daddr" "$NFTSET_CHN" "$(get_jump_nft direct "${nft_j}") comment \"默认\""
					fi
				else
					[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp ip daddr $FAKE_IP ${nft_j} comment \"默认\""
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "$nft_chain" "ip protocol tcp $(factor $_def_set_ports "tcp dport") ip daddr" "$NFTSET_BLACK" "${nft_j} comment \"默认\""
					[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp $(factor $_def_set_ports "tcp dport") ip daddr @$NFTSET_GFW ${nft_j} comment \"默认\""
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "$nft_chain" "ip protocol tcp $(factor $_def_set_ports "tcp dport") ip daddr" "$NFTSET_SHUNT" "${nft_j} comment \"默认\""
					if [ "${CHN_LIST}" = "direct" ] && [ "$_cap_sup" = "1" ]; then
						set_cache_var "CAPTURE_HAS_CHN4" "1"
						nft "add chain $NFTABLE_NAME KWL_BYPASS_CHN" 2>/dev/null
						nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp $(factor $_def_set_ports "tcp dport") counter jump KWL_BYPASS_CHN comment \"默认\""
					elif [ "${CHN_LIST}" != "0" ]; then
						nft_rule_dual "$nft_chain" "ip protocol tcp $(factor $_def_set_ports "tcp dport") ip daddr" "$NFTSET_CHN" "$(get_jump_nft ${CHN_LIST} "${nft_j}") comment \"默认\""
					fi
				fi
				[ "${TCP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp $(factor $_def_all_ports "tcp dport") ${nft_j} comment \"默认\""
				[ -n "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp $(REDIRECT $REDIR_PORT TPROXY4) comment \"默认\""
				nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp counter return comment \"默认\""

				[ "$PROXY_IPV6" = "1" ] && {
					[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto tcp ip6 daddr $FAKE_IP_6 counter jump KWL_RULE comment \"默认\""
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "KWL_MANGLE_V6" "meta l4proto tcp $(factor $_def_set_ports "tcp dport") ip6 daddr" "$NFTSET_BLACK6" "counter jump KWL_RULE comment \"默认\""
					[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto tcp $(factor $_def_set_ports "tcp dport") ip6 daddr @$NFTSET_GFW6 counter jump KWL_RULE comment \"默认\""
					if [ "${CHN_LIST}" = "direct" ] && [ "$_cap_sup" = "1" ]; then
						set_cache_var "CAPTURE_HAS_CHN6" "1"
						nft "add chain $NFTABLE_NAME KWL_BYPASS_CHN6" 2>/dev/null
						nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto tcp $(factor $_def_set_ports "tcp dport") counter jump KWL_BYPASS_CHN6 comment \"默认\""
					elif [ "${CHN_LIST}" != "0" ]; then
						nft_rule_dual "KWL_MANGLE_V6" "meta l4proto tcp $(factor $_def_set_ports "tcp dport") ip6 daddr" "$NFTSET_CHN6" "$(get_jump_nft ${CHN_LIST} "counter jump KWL_RULE") comment \"默认\""
					fi
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "KWL_MANGLE_V6" "meta l4proto tcp $(factor $_def_set_ports "tcp dport") ip6 daddr" "$NFTSET_SHUNT6" "counter jump KWL_RULE comment \"默认\""
					[ "${TCP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto tcp $(factor $_def_all_ports "tcp dport") counter jump KWL_RULE comment \"默认\""
					nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto tcp $(REDIRECT $REDIR_PORT TPROXY6) comment \"默认\""
					nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto tcp counter return comment \"默认\""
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
					if [ "$_cap_sup" = "1" ]; then
						set_cache_var "CAPTURE_HAS_WHITE4" "1"
						nft "add chain $NFTABLE_NAME KWL_BYPASS_WHITE" 2>/dev/null
						nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp counter jump KWL_BYPASS_WHITE comment \"默认\""
					else
						nft_rule_dual "KWL_MANGLE" "ip protocol udp ip daddr" "$NFTSET_WHITE" "counter return comment \"默认\""
					fi
					nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp ip daddr $FAKE_IP counter jump KWL_RULE comment \"默认\""
					nft_rule_dual "KWL_MANGLE" "ip protocol udp ip daddr" "$NFTSET_BLACK" "counter jump KWL_RULE comment \"默认\""
					nft_rule_dual "KWL_MANGLE" "ip protocol udp ip daddr" "$NFTSET_SHUNT" "counter jump KWL_RULE comment \"默认\""
					[ "$webrtc_guard_active" = "1" ] && [ "${UDP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp udp dport { 3478, 5349 } counter jump KWL_RULE comment \"默认\""
					if [ "$_cap_sup" = "1" ]; then
						set_cache_var "CAPTURE_HAS_CHN4" "1"
						nft "add chain $NFTABLE_NAME KWL_BYPASS_CHN" 2>/dev/null
						nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp counter jump KWL_BYPASS_CHN comment \"默认\""
					else
						nft_rule_dual "KWL_MANGLE" "ip protocol udp ip daddr" "$NFTSET_CHN" "$(get_jump_nft direct "counter jump KWL_RULE") comment \"默认\""
					fi
				else
					[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp ip daddr $FAKE_IP counter jump KWL_RULE comment \"默认\""
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "KWL_MANGLE" "ip protocol udp $(factor $UDP_REDIR_PORTS "udp dport") ip daddr" "$NFTSET_BLACK" "counter jump KWL_RULE comment \"默认\""
					[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp $(factor $UDP_REDIR_PORTS "udp dport") ip daddr @$NFTSET_GFW counter jump KWL_RULE comment \"默认\""
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "KWL_MANGLE" "ip protocol udp $(factor $UDP_REDIR_PORTS "udp dport") ip daddr" "$NFTSET_SHUNT" "counter jump KWL_RULE comment \"默认\""
					[ "$webrtc_guard_active" = "1" ] && [ "${UDP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp udp dport { 3478, 5349 } counter jump KWL_RULE comment \"默认\""
					if [ "${CHN_LIST}" = "direct" ] && [ "$_cap_sup" = "1" ]; then
						set_cache_var "CAPTURE_HAS_CHN4" "1"
						nft "add chain $NFTABLE_NAME KWL_BYPASS_CHN" 2>/dev/null
						nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp $(factor $UDP_REDIR_PORTS "udp dport") counter jump KWL_BYPASS_CHN comment \"默认\""
					elif [ "${CHN_LIST}" != "0" ]; then
						nft_rule_dual "KWL_MANGLE" "ip protocol udp $(factor $UDP_REDIR_PORTS "udp dport") ip daddr" "$NFTSET_CHN" "$(get_jump_nft ${CHN_LIST} "counter jump KWL_RULE") comment \"默认\""
					fi
				fi
				[ "$webrtc_guard_active" = "1" ] && { [ "${UDP_PROXY_MODE}" = "disable" ] || [ "$(echo $(config_n_get $NODE type) | tr 'A-Z' 'a-z')" = "naiveproxy" ]; } && \
					nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp udp dport { 3478, 5349, 19302-19309 } counter reject comment \"默认\""
				[ "${UDP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp $(factor $UDP_REDIR_PORTS "udp dport") counter jump KWL_RULE comment \"默认\""
				nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp $(REDIRECT $REDIR_PORT TPROXY4) comment \"默认\""
				nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp counter return comment \"默认\""

				[ "$PROXY_IPV6" = "1" ] && {
					[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp ip6 daddr $FAKE_IP_6 counter jump KWL_RULE comment \"默认\""
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "KWL_MANGLE_V6" "meta l4proto udp $(factor $UDP_REDIR_PORTS "udp dport") ip6 daddr" "$NFTSET_BLACK6" "counter jump KWL_RULE comment \"默认\""
					[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp $(factor $UDP_REDIR_PORTS "udp dport") ip6 daddr @$NFTSET_GFW6 counter jump KWL_RULE comment \"默认\""
					if [ "${CHN_LIST}" = "direct" ] && [ "$_cap_sup" = "1" ]; then
						set_cache_var "CAPTURE_HAS_CHN6" "1"
						nft "add chain $NFTABLE_NAME KWL_BYPASS_CHN6" 2>/dev/null
						nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp $(factor $UDP_REDIR_PORTS "udp dport") counter jump KWL_BYPASS_CHN6 comment \"默认\""
					elif [ "${CHN_LIST}" != "0" ]; then
						nft_rule_dual "KWL_MANGLE_V6" "meta l4proto udp $(factor $UDP_REDIR_PORTS "udp dport") ip6 daddr" "$NFTSET_CHN6" "$(get_jump_nft ${CHN_LIST} "counter jump KWL_RULE") comment \"默认\""
					fi
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "KWL_MANGLE_V6" "meta l4proto udp $(factor $UDP_REDIR_PORTS "udp dport") ip6 daddr" "$NFTSET_SHUNT6" "counter jump KWL_RULE comment \"默认\""
					[ "${UDP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp $(factor $UDP_REDIR_PORTS "udp dport") counter jump KWL_RULE comment \"默认\""
					nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp $(REDIRECT $REDIR_PORT TPROXY6) comment \"默认\""
					nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp counter return comment \"默认\""
				}

				echolog "     - ${msg2}"
			}
		fi
		if [ "$v6_guard_active" = "1" ] && [ -n "$NODE" ] && { [ -n "${TCP_PROXY_MODE}" ] || [ -n "${UDP_PROXY_MODE}" ]; }; then
			nft "add rule $NFTABLE_NAME KWL_V6_GUARD ip6 daddr 2000::/3 meta l4proto tcp counter reject with tcp reset comment \"默认\"" 2>/dev/null
			nft "add rule $NFTABLE_NAME KWL_V6_GUARD ip6 daddr 2000::/3 counter reject with icmpv6 type no-route comment \"默认\"" 2>/dev/null
		fi
		if [ "$webrtc_guard_active" = "1" ] && [ -z "${UDP_PROXY_MODE}" ] && [ -n "${TCP_PROXY_MODE}" ] && [ -n "$NODE" ]; then
			nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp udp dport { 3478, 5349, 19302-19309 } counter reject comment \"默认\""
		fi
		[ "$_cap_sup" = "1" ] && populate_direct_bypass_chains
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
	local _nft_output_chain="KWL_OUTPUT_NAT"
	[ "$stream" = "udp" ] && _is_tproxy="TPROXY"
	[ -n "$_is_tproxy" ] && _nft_output_chain="KWL_OUTPUT_MANGLE"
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
			_nft_output_chain="KWL_OUTPUT_MANGLE_V6"
		fi
		nft list chain "$NFTABLE_NAME" "$_nft_output_chain" 2>/dev/null | grep -qF "comment \"${address}:${port}:${stream}\"" || \
		nft "insert rule $NFTABLE_NAME $_nft_output_chain meta l4proto $stream $_ip_type daddr $address $stream dport $_port_expr counter return comment \"${address}:${port}:${stream}\"" 2>/dev/null
		if [ "$_nft_output_chain" = "KWL_OUTPUT_NAT" ] && nft list chain "$NFTABLE_NAME" "KWL_OUTPUT_TCP_FILTER" >/dev/null 2>&1; then
			nft list chain "$NFTABLE_NAME" "KWL_OUTPUT_TCP_FILTER" 2>/dev/null | grep -qF "comment \"${address}:${port}:${stream}\"" || \
			nft "insert rule $NFTABLE_NAME KWL_OUTPUT_TCP_FILTER meta l4proto $stream $_ip_type daddr $address $stream dport $_port_expr counter return comment \"${address}:${port}:${stream}\"" 2>/dev/null
		fi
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
	mkdir -p "$LOCK_PATH" 2>/dev/null
	(
		command exec 6>"${LOCK_PATH}/${CONFIG}_direct_nodes.lock" 2>/dev/null && flock -xn 6 || exit 0
		local _is_tproxy _node_id
		[ "${TCP_PROXY_WAY:-$([ "$(config_n_get @global_forwarding[0] ipv6_tproxy 0)" = "1" ] && echo tproxy || echo redirect)}" = "tproxy" ] && _is_tproxy="TPROXY"
		awk '!seen[$0]++' "$TMP_PATH/direct_node_list" 2>/dev/null | while read -r _node_id; do
			filter_node "$_node_id" TCP "$_is_tproxy"
			filter_node "$_node_id" UDP
			unset _node_id
		done
	)
}

del_script_mwan3() {
	[ -s "/etc/init.d/mwan3" ] && sed -i "/${CONFIG}/d" /etc/init.d/mwan3 >/dev/null 2>&1
}

add_script_mwan3() {
	del_script_mwan3
	[ -s "/etc/init.d/mwan3" ] && {
		sed -i '/start_service()/,/}/ s/^}/    \/usr\/share\/kwall\/nftables.sh mwan3_start\n}/' /etc/init.d/mwan3
		sed -i '/stop_service().*{/a \    \/usr\/share\/kwall\/nftables.sh mwan3_stop' /etc/init.d/mwan3
	}
}

mwan3_stop() {
	nft list chain ip mangle mwan3_hook >/dev/null 2>&1 || return 0
	local handles=$(nft -a list chain ip mangle mwan3_hook 2>/dev/null | grep -E "${FWMARK}|${TUN_FWMARK}" | awk -F '# handle ' '{print$2}')
	for handle in $handles; do
		nft delete rule ip mangle mwan3_hook handle ${handle} 2>/dev/null
	done
}

mwan3_start() {
	nft list chain ip mangle mwan3_hook >/dev/null 2>&1 || return 0
	mwan3_stop
	nft insert rule ip mangle mwan3_hook ct mark ${TUN_FWMARK} counter return >/dev/null 2>&1
	nft insert rule ip mangle mwan3_hook ct mark ${FWMARK} counter return >/dev/null 2>&1 || \
		logger -t kwall "mwan3: failed to add ${FWMARK} exemption rule to mangle/mwan3_hook"
}

del_fw4_flow_offload_bypass() {
	local h
	for h in $(nft -a list chain inet fw4 forward 2>/dev/null | awk '/KWL_FLOW_BYPASS|KWL_TUN/ {for(i=1;i<=NF;i++) if($i=="handle") print $(i+1)}'); do
		nft delete rule inet fw4 forward handle "$h" 2>/dev/null
	done
}

add_fw4_flow_offload_bypass() {
	del_fw4_flow_offload_bypass
	nft list chain inet fw4 forward >/dev/null 2>&1 || return 0
	if [ -n "$(get_cache_var "ACTIVE_TUN_MODE")" ]; then
		nft "insert rule inet fw4 forward oifname \"kwl-tun\" counter accept comment \"KWL_TUN\"" 2>/dev/null
		nft "insert rule inet fw4 forward iifname \"kwl-tun\" counter accept comment \"KWL_TUN\"" 2>/dev/null
	fi
	if nft list chain inet fw4 forward 2>/dev/null | grep -q "flow add"; then
		insert_rule_before "inet fw4" "forward" "flow add" "meta mark ${FWMARK} counter accept comment \"KWL_FLOW_BYPASS\"" 2>/dev/null
		insert_rule_before "inet fw4" "forward" "flow add" "ct mark ${FWMARK} counter accept comment \"KWL_FLOW_BYPASS\"" 2>/dev/null
		if [ -n "$(get_cache_var "ACTIVE_TUN_MODE")" ]; then
			insert_rule_before "inet fw4" "forward" "flow add" "meta mark ${TUN_FWMARK} counter accept comment \"KWL_FLOW_BYPASS\"" 2>/dev/null
			insert_rule_before "inet fw4" "forward" "flow add" "ct mark ${TUN_FWMARK} counter accept comment \"KWL_FLOW_BYPASS\"" 2>/dev/null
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
	local bypass_node=$(config_n_get @global_other[0] bypass_node 1)
	# Keep ISP DNS exceptions separate from any cached node addresses.
	if [ "$bypass_node" = "0" ]; then
		local NFTSET_VPS=kwl_isp_dns NFTSET_VPS6=kwl_isp_dns6
	fi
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
	else
		[ "$(config_n_get @global[0] dns_redirect "1")" = "1" ] && [ "$_nft_rh" != "1" ] && filter_stock_user_ip_rules direct_ip "$_nft_rh" | grep -E "$IPv4_REGEX" | insert_nftset $NFTSET_WHITE_STATIC
		[ "$v6_guard_active" = "1" ] && filter_stock_user_ip_rules direct_ip "$_nft_rh" | grep -E "$IPv6_REGEX" | insert_nftset $NFTSET_WHITE6_STATIC
	fi

	#代理列表
	if [ "$USE_PROXY_LIST_ALL" = "1" ] || [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
		filter_stock_user_ip_rules proxy_ip "$_nft_rh" | grep -E "$IPv4_REGEX" | insert_nftset $NFTSET_BLACK_STATIC
		filter_stock_user_ip_rules proxy_ip "$_nft_rh" | grep -E "$IPv6_REGEX" | insert_nftset $NFTSET_BLACK6_STATIC
	fi

	#屏蔽列表
	if [ "$USE_BLOCK_LIST_ALL" = "1" ] || [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
		[ -s "$USER_RULES_PATH/block_ip" ] && sed 's/#.*//' "$USER_RULES_PATH/block_ip" | grep -E "$IPv4_REGEX" | insert_nftset $NFTSET_BLOCK_STATIC
		[ -s "$USER_RULES_PATH/block_ip" ] && sed 's/#.*//' "$USER_RULES_PATH/block_ip" | grep -E "$IPv6_REGEX" | insert_nftset $NFTSET_BLOCK6_STATIC
	fi

	#分流列表（含大陆网段加速模式下的显式 IP 规则保护）
	if [ "$USE_SHUNT_NODE" = "1" ] || [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
		local shunt_id r_target r_inb
		if [ "$(config_n_get $NODE simple_takeover 1)" != "1" ] || [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
			local eff_def=$(lua -e "local api = require 'luci.kwall.api'; local s = require 'luci.kwall.util_simple_shunt'; print(s.get_effective_default_node(api.uci_get_c('$NODE')) or '_direct')" 2>/dev/null)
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
	[ "$bypass_node" != "0" ] && {
		filter_vpsip > /dev/null 2>&1 &
		# Prevent some conditions
		filter_vps_addr $(config_n_get $NODE address) $(config_n_get $NODE download_address) > /dev/null 2>&1 &
	}

	if [ "${TCP_PROXY_WAY}" = "redirect" ]; then
		unset is_tproxy
		nft_prerouting_chain="KWL_NAT"
		nft_output_chain="KWL_OUTPUT_NAT"
	elif [ "${TCP_PROXY_WAY}" = "tproxy" ]; then
		is_tproxy="TPROXY"
		nft_prerouting_chain="KWL_MANGLE"
		nft_output_chain="KWL_OUTPUT_MANGLE"
	fi

	nft "add chain $NFTABLE_NAME KWL_DIVERT"
	nft "flush chain $NFTABLE_NAME KWL_DIVERT"
	# Only TCP, UDP Invalid.
	nft "add rule $NFTABLE_NAME KWL_DIVERT meta l4proto tcp socket transparent 1 mark set ${FWMARK} counter accept"

	nft "add chain $NFTABLE_NAME KWL_DNS"
	nft "flush chain $NFTABLE_NAME KWL_DNS"
	nft "add chain $NFTABLE_NAME KWL_DNS_BLOCK6"
	nft "flush chain $NFTABLE_NAME KWL_DNS_BLOCK6"
	if [ "${DNS_COOP_ENABLE:-0}" != "1" ] && [ "$(config_n_get @global[0] dns_redirect "1")" = "1" ]; then
		nft "add rule $NFTABLE_NAME mangle_prerouting ip6 saddr @${NFTSET_LAN6} meta l4proto { tcp, udp } th dport 853 jump KWL_DNS_BLOCK6 comment \"KWL_DNS\""
	fi
	local _eff_tcp_mode="$TCP_PROXY_MODE"
	if [ "$TCP_REDIR_PORTS" = "disable" ] || has_1_65535 "$TCP_NO_REDIR_PORTS"; then
		_eff_tcp_mode=""
	fi
	local _cap_sup=0
	if [ "$ENABLED_DEFAULT_ACL" = "1" ] && [ "$CLIENT_PROXY" = "1" ] && [ -n "$NODE" ] && [ -n "$(get_cache_var "CLASH_API_PORT")" ] && [ "$_nft_rh" != "1" ] && [ -n "$_eff_tcp_mode" ] && [ "$_eff_tcp_mode" != "disable" ]; then
		if [ "${SIMPLE_KERNEL_BYPASS}" = "1" ] || [ "${CHN_LIST}" = "direct" ]; then
			_cap_sup=1
		fi
	fi
	set_cache_var "CAPTURE_DIRECT_SUPPORTED" "$_cap_sup"
	local _already_core=0
	if [ "$ENABLED_DEFAULT_ACL" = "1" ] && [ "$CLIENT_PROXY" = "1" ] && [ -n "$NODE" ] && [ -n "$(get_cache_var "CLASH_API_PORT")" ] && [ "$_cap_sup" = "0" ] && [ -n "$_eff_tcp_mode" ] && [ "$_eff_tcp_mode" != "disable" ]; then
		if { [ "${SIMPLE_TRAFFIC_TAKEOVER:-0}" = "1" ] && [ "${SIMPLE_KERNEL_BYPASS}" != "1" ]; } || [ "${CHN_LIST}" = "0" ]; then
			_already_core=1
		fi
	fi
	set_cache_var "DIRECT_ALREADY_IN_CORE" "$_already_core"
	set_cache_var "CAPTURE_HAS_WHITE4" "0"
	set_cache_var "CAPTURE_HAS_CHN4" "0"
	set_cache_var "CAPTURE_HAS_WHITE6" "0"
	set_cache_var "CAPTURE_HAS_CHN6" "0"
	set_cache_var "CAPTURE_HAS_V6_GUARD" "0"
	if [ "$v6_guard_active" = "1" ]; then
		nft "add chain $NFTABLE_NAME KWL_V6_GUARD"
		nft "flush chain $NFTABLE_NAME KWL_V6_GUARD"
		nft "add rule $NFTABLE_NAME KWL_V6_GUARD meta l4proto ipv6-icmp counter return"
		nft "add rule $NFTABLE_NAME KWL_V6_GUARD ct direction reply counter return"
		nft "add rule $NFTABLE_NAME KWL_V6_GUARD ct state established,related counter return"
		nft "add rule $NFTABLE_NAME KWL_V6_GUARD ip6 daddr @$NFTSET_LOCAL6 counter return"
		if [ "$_has_lan_proxy_v6" = "1" ]; then
			nft "add rule $NFTABLE_NAME KWL_V6_GUARD ip6 daddr @$NFTSET_LAN6 ip6 daddr != @$NFTSET_LAN_PROXY6 counter return"
		else
			nft "add rule $NFTABLE_NAME KWL_V6_GUARD ip6 daddr @$NFTSET_LAN6 counter return"
		fi
		nft "add rule $NFTABLE_NAME KWL_V6_GUARD ip6 daddr @$NFTSET_WAN6 counter return"
		nft "add rule $NFTABLE_NAME KWL_V6_GUARD ip6 daddr @$NFTSET_VPS6 counter return"
		if [ "$_cap_sup" = "1" ]; then
			set_cache_var "CAPTURE_HAS_V6_GUARD" "1"
			nft "add chain $NFTABLE_NAME KWL_BYPASS_V6_GUARD" 2>/dev/null
			nft "add rule $NFTABLE_NAME KWL_V6_GUARD counter jump KWL_BYPASS_V6_GUARD"
		else
			nft_rule_dual "KWL_V6_GUARD" "ip6 daddr" "$NFTSET_WHITE6" "counter return"
			nft_rule_dual "KWL_V6_GUARD" "ip6 daddr" "$NFTSET_CHN6" "counter return"
		fi
		nft "add rule $NFTABLE_NAME mangle_prerouting ip6 saddr @${NFTSET_LAN6} jump KWL_V6_GUARD comment \"KWL_V6_GUARD\""
		echolog "  - 双栈防漏护盾：已启用（国内 IPv6 满速直连保留，海外 IPv6 快速回落代理 IPv4）"
	fi
	[ "$webrtc_guard_active" = "1" ] && echolog "  - WebRTC 防漏保护：已启用（阻断公共 STUN 旁路探测真实宽带 IP）"
	if [ "${DNS_COOP_ENABLE:-0}" = "1" ]; then
		:
	elif [ $(config_n_get @global[0] dns_redirect "1") = "0" ]; then
		#Only hijack when dest address is local IP
		nft "insert rule $NFTABLE_NAME dstnat ip saddr @${NFTSET_LAN} ip daddr @${NFTSET_LOCAL} jump KWL_DNS"
		nft "insert rule $NFTABLE_NAME dstnat ip6 saddr @${NFTSET_LAN6} ip6 daddr @${NFTSET_LOCAL6} jump KWL_DNS"
	else
		nft "insert rule $NFTABLE_NAME dstnat ip saddr @${NFTSET_LAN} jump KWL_DNS"
		nft "insert rule $NFTABLE_NAME dstnat ip6 saddr @${NFTSET_LAN6} jump KWL_DNS"
	fi

	# for ipv4 ipv6 tproxy mark
	nft "add chain $NFTABLE_NAME KWL_RULE"
	nft "flush chain $NFTABLE_NAME KWL_RULE"
	nft "add rule $NFTABLE_NAME KWL_RULE counter meta mark set ct mark"
	nft "add rule $NFTABLE_NAME KWL_RULE meta mark ${FWMARK} counter return"
	nft "add rule $NFTABLE_NAME KWL_RULE tcp flags & (fin|syn|rst|ack) == syn counter meta mark set ${FWMARK}"
	nft "add rule $NFTABLE_NAME KWL_RULE meta l4proto udp ct state { new, related } counter meta mark set ${FWMARK}"
	nft "add rule $NFTABLE_NAME KWL_RULE counter ct mark set mark"

	#ipv4 tproxy mode and udp
	nft "add chain $NFTABLE_NAME KWL_MANGLE"
	nft "flush chain $NFTABLE_NAME KWL_MANGLE"
	if [ "$_has_lan_proxy_v4" = "1" ]; then
		nft "add rule $NFTABLE_NAME KWL_MANGLE ip daddr @$NFTSET_LOCAL counter return"
		nft "add rule $NFTABLE_NAME KWL_MANGLE ip daddr @$NFTSET_LAN ip daddr != @$NFTSET_LAN_PROXY counter return"
	else
		nft "add rule $NFTABLE_NAME KWL_MANGLE ip daddr @$NFTSET_LAN counter return"
	fi
	nft "add rule $NFTABLE_NAME KWL_MANGLE ip daddr @$NFTSET_VPS counter return"
	nft "add rule $NFTABLE_NAME KWL_MANGLE ct direction reply counter return"

	nft "add chain $NFTABLE_NAME KWL_OUTPUT_MANGLE"
	nft "flush chain $NFTABLE_NAME KWL_OUTPUT_MANGLE"
	if [ "$_has_lan_proxy_v4" = "1" ]; then
		nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE ip daddr @$NFTSET_LOCAL counter return"
		nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE ip daddr @$NFTSET_LAN ip daddr != @$NFTSET_LAN_PROXY counter return"
	else
		nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE ip daddr @$NFTSET_LAN counter return"
	fi
	nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE ip daddr @$NFTSET_VPS counter return"
	{ [ "${USE_BLOCK_LIST}" = "1" ] || [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; } && nft_rule_dual "KWL_OUTPUT_MANGLE" "ip daddr" "$NFTSET_BLOCK" "counter reject"
	{ [ "${USE_DIRECT_LIST}" = "1" ] || [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; } && nft_rule_dual "KWL_OUTPUT_MANGLE" "ip daddr" "$NFTSET_WHITE" "counter return"
	nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE ct direction reply counter return"
	nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE meta mark and 0xff == 0xff counter return"

	# jump chains
	nft "add rule $NFTABLE_NAME mangle_prerouting counter jump KWL_DIVERT"
	nft "add rule $NFTABLE_NAME mangle_prerouting ip protocol udp counter jump KWL_MANGLE"
	[ -n "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME mangle_prerouting ip protocol tcp counter jump KWL_MANGLE"

	#ipv4 tcp redirect mode
	[ -z "${is_tproxy}" ] && {
		nft "add chain $NFTABLE_NAME KWL_TCP_FILTER"
		nft "flush chain $NFTABLE_NAME KWL_TCP_FILTER"
		if [ "$_has_lan_proxy_v4" = "1" ]; then
			nft "add rule $NFTABLE_NAME KWL_TCP_FILTER ip daddr @$NFTSET_LOCAL counter return"
			nft "add rule $NFTABLE_NAME KWL_TCP_FILTER ip daddr @$NFTSET_LAN ip daddr != @$NFTSET_LAN_PROXY counter return"
		else
			nft "add rule $NFTABLE_NAME KWL_TCP_FILTER ip daddr @$NFTSET_LAN counter return"
		fi
		nft "add rule $NFTABLE_NAME KWL_TCP_FILTER ip daddr @$NFTSET_VPS counter return"
		nft "add rule $NFTABLE_NAME mangle_prerouting ip protocol tcp ct state new counter jump KWL_TCP_FILTER"

		nft "add chain $NFTABLE_NAME KWL_NAT"
		nft "flush chain $NFTABLE_NAME KWL_NAT"
		if [ "$_has_lan_proxy_v4" = "1" ]; then
			nft "add rule $NFTABLE_NAME KWL_NAT ip daddr @$NFTSET_LOCAL counter return"
			nft "add rule $NFTABLE_NAME KWL_NAT ip daddr @$NFTSET_LAN ip daddr != @$NFTSET_LAN_PROXY counter return"
		else
			nft "add rule $NFTABLE_NAME KWL_NAT ip daddr @$NFTSET_LAN counter return"
		fi
		nft "add rule $NFTABLE_NAME KWL_NAT ip daddr @$NFTSET_VPS counter return"
		nft "add rule $NFTABLE_NAME dstnat ip protocol tcp counter jump KWL_NAT"

		nft "add chain $NFTABLE_NAME KWL_OUTPUT_TCP_FILTER"
		nft "flush chain $NFTABLE_NAME KWL_OUTPUT_TCP_FILTER"
		nft "add rule $NFTABLE_NAME KWL_OUTPUT_TCP_FILTER oif lo counter return"
		if [ "$_has_lan_proxy_v4" = "1" ]; then
			nft "add rule $NFTABLE_NAME KWL_OUTPUT_TCP_FILTER ip daddr @$NFTSET_LOCAL counter return"
			nft "add rule $NFTABLE_NAME KWL_OUTPUT_TCP_FILTER ip daddr @$NFTSET_LAN ip daddr != @$NFTSET_LAN_PROXY counter return"
		else
			nft "add rule $NFTABLE_NAME KWL_OUTPUT_TCP_FILTER ip daddr @$NFTSET_LAN counter return"
		fi
		nft "add rule $NFTABLE_NAME KWL_OUTPUT_TCP_FILTER ip daddr @$NFTSET_VPS counter return"
		{ [ "${USE_BLOCK_LIST}" = "1" ] || [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; } && nft_rule_dual "KWL_OUTPUT_TCP_FILTER" "ip daddr" "$NFTSET_BLOCK" "counter reject"
		{ [ "${USE_DIRECT_LIST}" = "1" ] || [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; } && nft_rule_dual "KWL_OUTPUT_TCP_FILTER" "ip daddr" "$NFTSET_WHITE" "counter return"
		nft "add rule $NFTABLE_NAME KWL_OUTPUT_TCP_FILTER meta mark and 0xff == 0xff counter return"

		nft "add chain $NFTABLE_NAME KWL_OUTPUT_NAT"
		nft "flush chain $NFTABLE_NAME KWL_OUTPUT_NAT"
		if [ "$_has_lan_proxy_v4" = "1" ]; then
			nft "add rule $NFTABLE_NAME KWL_OUTPUT_NAT ip daddr @$NFTSET_LOCAL counter return"
			nft "add rule $NFTABLE_NAME KWL_OUTPUT_NAT ip daddr @$NFTSET_LAN ip daddr != @$NFTSET_LAN_PROXY counter return"
		else
			nft "add rule $NFTABLE_NAME KWL_OUTPUT_NAT ip daddr @$NFTSET_LAN counter return"
		fi
		nft "add rule $NFTABLE_NAME KWL_OUTPUT_NAT ip daddr @$NFTSET_VPS counter return"
		{ [ "${USE_DIRECT_LIST}" = "1" ] || [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; } && nft_rule_dual "KWL_OUTPUT_NAT" "ip daddr" "$NFTSET_WHITE" "counter return"
		nft "add rule $NFTABLE_NAME KWL_OUTPUT_NAT meta mark and 0xff == 0xff counter return"
	}

	#ipv4 wan_ip
	[ -z "${is_tproxy}" ] && {
		nft "add rule $NFTABLE_NAME KWL_TCP_FILTER ip daddr @$NFTSET_WAN counter return comment \"WAN_IP_RETURN\""
		nft "add rule $NFTABLE_NAME KWL_NAT ip daddr @$NFTSET_WAN counter return comment \"WAN_IP_RETURN\""
	}
	nft "add rule $NFTABLE_NAME KWL_MANGLE ip daddr @$NFTSET_WAN counter return comment \"WAN_IP_RETURN\""

	ip rule add fwmark ${FWMARK} table 998 priority 998
	ip route add local 0.0.0.0/0 dev lo table 998

	#ipv6 tproxy mode and udp
	nft "add chain $NFTABLE_NAME KWL_MANGLE_V6"
	nft "flush chain $NFTABLE_NAME KWL_MANGLE_V6"
	if [ "$_has_lan_proxy_v6" = "1" ]; then
		nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 ip6 daddr @$NFTSET_LOCAL6 counter return"
		nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 ip6 daddr @$NFTSET_LAN6 ip6 daddr != @$NFTSET_LAN_PROXY6 counter return"
	else
		nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 ip6 daddr @$NFTSET_LAN6 counter return"
	fi
	nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 ip6 daddr @$NFTSET_VPS6 counter return"
	nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 ct direction reply counter return"

	nft "add chain $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6"
	nft "flush chain $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6"
	if [ "$_has_lan_proxy_v6" = "1" ]; then
		nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 ip6 daddr @$NFTSET_LOCAL6 counter return"
		nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 ip6 daddr @$NFTSET_LAN6 ip6 daddr != @$NFTSET_LAN_PROXY6 counter return"
	else
		nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 ip6 daddr @$NFTSET_LAN6 counter return"
	fi
	nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 ip6 daddr @$NFTSET_VPS6 counter return"
	{ [ "${USE_BLOCK_LIST}" = "1" ] || [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; } && nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "ip6 daddr" "$NFTSET_BLOCK6" "counter reject"
	{ [ "${USE_DIRECT_LIST}" = "1" ] || [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; } && nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "ip6 daddr" "$NFTSET_WHITE6" "counter return"
	nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 ct direction reply counter return"
	nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta mark and 0xff == 0xff counter return"

	[ -n "$IPT_APPEND_DNS" ] && {
		local local_dns dns_address dns_port
		for local_dns in $(echo $IPT_APPEND_DNS | tr ',' ' '); do
			dns_address=$(echo "$local_dns" | sed -E 's/(@|\[)?([0-9a-fA-F:.]+)(@|#|$).*/\2/')
			dns_port=$(echo "$local_dns" | sed -nE 's/.*#([0-9]+)$/\1/p')
			if echo "$dns_address" | grep -q -v ':'; then
				nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE ip protocol udp ip daddr ${dns_address} $(factor ${dns_port:-53} "udp dport") counter return"
				nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE ip protocol tcp ip daddr ${dns_address} $(factor ${dns_port:-53} "tcp dport") counter return"
				[ -z "${is_tproxy}" ] && {
					nft "add rule $NFTABLE_NAME KWL_OUTPUT_TCP_FILTER ip protocol tcp ip daddr ${dns_address} $(factor ${dns_port:-53} "tcp dport") counter return"
					nft "add rule $NFTABLE_NAME KWL_OUTPUT_NAT ip protocol tcp ip daddr ${dns_address} $(factor ${dns_port:-53} "tcp dport") counter return"
				}
				echolog "  - [$?]追加直连DNS到nftables：${dns_address}:${dns_port:-53}"
			else
				nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto udp ip6 daddr ${dns_address} $(factor ${dns_port:-53} "udp dport") counter return"
				nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto tcp ip6 daddr ${dns_address} $(factor ${dns_port:-53} "tcp dport") counter return"
				echolog "  - [$?]追加直连DNS到nftables：[${dns_address}]:${dns_port:-53}"
			fi
		done
	}

	# jump chains
	[ "$PROXY_IPV6" = "1" ] && {
		nft "add rule $NFTABLE_NAME mangle_prerouting meta nfproto {ipv6} counter jump KWL_MANGLE_V6"
		nft "add rule $NFTABLE_NAME mangle_output meta nfproto {ipv6} counter jump KWL_OUTPUT_MANGLE_V6 comment \"KWL_OUTPUT_MANGLE\""

		nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 ip6 daddr @$NFTSET_WAN6 counter return comment \"WAN6_IP_RETURN\""

		ip -6 rule add fwmark ${FWMARK} table 998 priority 998
		ip -6 route add local ::/0 dev lo table 998
	}

	[ "$ENABLED_DEFAULT_ACL" = 1 ] && {
		msg="【路由器本机】，"
		local _lo_tcp_no_redir="$TCP_NO_REDIR_PORTS"
		local _lo_udp_no_redir="$UDP_NO_REDIR_PORTS"
		[ "$TCP_REDIR_PORTS" = "disable" ] && _lo_tcp_no_redir="1:65535"
		[ "$UDP_REDIR_PORTS" = "disable" ] && _lo_udp_no_redir="1:65535"

		[ "$_lo_tcp_no_redir" != "disable" ] && {
			nft "add rule $NFTABLE_NAME $nft_output_chain ip protocol tcp $(factor $_lo_tcp_no_redir "tcp dport") counter return"
			[ -z "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME KWL_OUTPUT_TCP_FILTER ip protocol tcp $(factor $_lo_tcp_no_redir "tcp dport") counter return"
			nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto tcp $(factor $_lo_tcp_no_redir "tcp dport") counter return"
			if ! has_1_65535 "$_lo_tcp_no_redir"; then
				echolog "  - ${msg}不代理 TCP 端口[${_lo_tcp_no_redir}]"
			else
				unset LOCALHOST_TCP_PROXY_MODE
				echolog "  - ${msg}不代理所有 TCP 端口"
			fi
		}

		[ "$_lo_udp_no_redir" != "disable" ] && {
			nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE ip protocol udp $(factor $_lo_udp_no_redir "udp dport") counter return"
			nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto udp $(factor $_lo_udp_no_redir "udp dport") counter return"
			if ! has_1_65535 "$_lo_udp_no_redir"; then
				echolog "  - ${msg}不代理 UDP 端口[${_lo_udp_no_redir}]"
			else
				unset LOCALHOST_UDP_PROXY_MODE
				echolog "  - ${msg}不代理所有 UDP 端口"
			fi
		}

		if [ -n "$NODE" ] && ([ -n "${LOCALHOST_TCP_PROXY_MODE}" ] || [ -n "${LOCALHOST_UDP_PROXY_MODE}" ]); then
			[ -n "$DNS_REDIRECT_PORT" ] && {
				nft "add chain $NFTABLE_NAME KWL_OUTPUT_DNS"
				nft "flush chain $NFTABLE_NAME KWL_OUTPUT_DNS"
				nft "add rule $NFTABLE_NAME KWL_OUTPUT_DNS meta mark and 0xff == 0xff counter return"
				if [ -n "$IPT_APPEND_DNS" ]; then
					local _odns _oaddr _oport
					for _odns in $(echo "$IPT_APPEND_DNS" | tr ',' ' '); do
						_oaddr=$(echo "$_odns" | sed -E 's/(@|\[)?([0-9a-fA-F:.]+)(@|#|$).*/\2/')
						_oport=$(echo "$_odns" | sed -nE 's/.*#([0-9]+)$/\1/p')
						[ "${_oport:-53}" = "53" ] || continue
						if echo "$_oaddr" | grep -q -v ':'; then
							nft "add rule $NFTABLE_NAME KWL_OUTPUT_DNS ip daddr ${_oaddr} meta l4proto { tcp, udp } th dport 53 counter return"
						else
							nft "add rule $NFTABLE_NAME KWL_OUTPUT_DNS ip6 daddr ${_oaddr} meta l4proto { tcp, udp } th dport 53 counter return"
						fi
					done
				fi
				nft "add rule $NFTABLE_NAME KWL_OUTPUT_DNS meta l4proto udp udp dport 53 counter redirect to :$DNS_REDIRECT_PORT"
				nft "add rule $NFTABLE_NAME KWL_OUTPUT_DNS meta l4proto tcp tcp dport 53 counter redirect to :$DNS_REDIRECT_PORT"
				nft "add rule $NFTABLE_NAME nat_output meta l4proto { tcp, udp } th dport 53 jump KWL_OUTPUT_DNS comment \"KWL_DNS\""
			}
		fi

		[ -n "${LOCALHOST_TCP_PROXY_MODE}" ] || [ -n "${LOCALHOST_UDP_PROXY_MODE}" ] && {
			[ -n "${LOCALHOST_TCP_PROXY_MODE}" ] && [ "$GLOBAL_CORE_DROP_PORTS" != "1" ] && [ "$TCP_PROXY_DROP_PORTS" != "disable" ] && {
				[ "$PROXY_IPV6" = "1" ] && {
					[ "${USE_FAKEDNS}" = "1" ] && nft add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto tcp ip6 daddr $FAKE_IP_6 $(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter reject
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_BLACK6" "$(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter reject"
					[ "${USE_GFW_LIST}" = "1" ] && nft add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto tcp ip6 daddr @$NFTSET_GFW6 $(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter reject
					[ "${CHN_LIST}" != "0" ] && nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_CHN6" "$(factor $TCP_PROXY_DROP_PORTS "tcp dport") $(get_jump_nft ${CHN_LIST} "counter reject")"
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_SHUNT6" "$(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter reject"
					[ "${LOCALHOST_TCP_PROXY_MODE}" != "disable" ] && nft add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto tcp $(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter reject
				}
				local _lo_tcp_drop_chain="KWL_OUTPUT_MANGLE"
				[ -z "${is_tproxy}" ] && _lo_tcp_drop_chain="KWL_OUTPUT_TCP_FILTER"
				[ "${USE_FAKEDNS}" = "1" ] && nft add rule $NFTABLE_NAME $_lo_tcp_drop_chain ip protocol tcp ip daddr $FAKE_IP $(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter reject
				[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "$_lo_tcp_drop_chain" "ip protocol tcp ip daddr" "$NFTSET_BLACK" "$(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter reject"
				[ "${USE_GFW_LIST}" = "1" ] && nft add rule $NFTABLE_NAME $_lo_tcp_drop_chain ip protocol tcp ip daddr @$NFTSET_GFW $(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter reject
				[ "${CHN_LIST}" != "0" ] && nft_rule_dual "$_lo_tcp_drop_chain" "ip protocol tcp ip daddr" "$NFTSET_CHN" "$(factor $TCP_PROXY_DROP_PORTS "tcp dport") $(get_jump_nft ${CHN_LIST} "counter reject")"
				[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "$_lo_tcp_drop_chain" "ip protocol tcp ip daddr" "$NFTSET_SHUNT" "$(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter reject"
				[ "${LOCALHOST_TCP_PROXY_MODE}" != "disable" ] && nft add rule $NFTABLE_NAME $_lo_tcp_drop_chain ip protocol tcp $(factor $TCP_PROXY_DROP_PORTS "tcp dport") counter reject
				echolog "  - ${msg}屏蔽代理 TCP 端口[${TCP_PROXY_DROP_PORTS}]"
			}

			[ -n "${LOCALHOST_UDP_PROXY_MODE}" ] && [ "$GLOBAL_CORE_DROP_PORTS" != "1" ] && [ "$UDP_PROXY_DROP_PORTS" != "disable" ] && {
				[ "$PROXY_IPV6" = "1" ] && {
					[ "${USE_FAKEDNS}" = "1" ] && nft add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto udp ip6 daddr $FAKE_IP_6 $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_BLACK6" "$(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject"
					[ "${USE_GFW_LIST}" = "1" ] && nft add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto udp ip6 daddr @$NFTSET_GFW6 $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject
					[ "${CHN_LIST}" != "0" ] && nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_CHN6" "$(factor $UDP_PROXY_DROP_PORTS "udp dport") $(get_jump_nft ${CHN_LIST} "counter reject")"
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_SHUNT6" "$(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject"
					[ "${LOCALHOST_UDP_PROXY_MODE}" != "disable" ] && nft add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto udp $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject
				}
				[ "${USE_FAKEDNS}" = "1" ] && nft add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE ip protocol udp ip daddr $FAKE_IP $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject
				[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "KWL_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_BLACK" "$(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject"
				[ "${USE_GFW_LIST}" = "1" ] && nft add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE ip protocol udp ip daddr @$NFTSET_GFW $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject
				[ "${CHN_LIST}" != "0" ] && nft_rule_dual "KWL_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_CHN" "$(factor $UDP_PROXY_DROP_PORTS "udp dport") $(get_jump_nft ${CHN_LIST} "counter reject")"
				[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "KWL_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_SHUNT" "$(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject"
				[ "${LOCALHOST_UDP_PROXY_MODE}" != "disable" ] && nft add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE ip protocol udp $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject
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
						nft insert rule $NFTABLE_NAME KWL_OUTPUT_NAT ip protocol tcp ip daddr ${2} tcp dport ${3} $(REDIRECT $REDIR_PORT)
					else
						nft insert rule $NFTABLE_NAME KWL_OUTPUT_MANGLE ip protocol tcp ip daddr ${2} tcp dport ${3} counter jump KWL_RULE
						nft insert rule $NFTABLE_NAME KWL_MANGLE ip protocol tcp iif lo tcp dport ${3} ip daddr ${2} $(REDIRECT $REDIR_PORT TPROXY4) comment \"本机\"
					fi
					echolog "  - [$?]将上游 DNS 服务器 ${2}:${3} 加入到路由器自身代理的 TCP 转发链"
				else
					nft "get element $NFTABLE_NAME $NFTSET_LAN6 {${2}}" >/dev/null 2>&1
					[ $? -eq 0 ] && {
						echolog "  - 上游 DNS 服务器 ${2} 已在直接访问的列表中，不强制向 TCP 代理转发对该服务器 TCP/${3} 端口的访问"
						return 0
					}
					nft "insert rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto tcp ip6 daddr ${2} tcp dport ${3} counter jump KWL_RULE"
					nft "insert rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto tcp iif lo tcp dport ${3} ip6 daddr ${2} $(REDIRECT $REDIR_PORT TPROXY6) comment \"本机\""
					echolog "  - [$?]将上游 DNS 服务器 [${2}]:${3} 加入到路由器自身代理的 TCP 转发链，请确保您的节点支持IPv6，并开启IPv6透明代理！"
				fi
			}
			[ "$TCP_PROXY_DNS" = 1 ] && hosts_foreach REMOTE_DNS _proxy_tcp_access 53

			if [ -n "${is_tproxy}" ]; then
				nft_chain="KWL_OUTPUT_MANGLE"
				nft_j="counter jump KWL_RULE"
			else
				nft_chain="KWL_OUTPUT_NAT"
				nft_j="$(REDIRECT $REDIR_PORT)"
			fi

			local _lo_set_ports=$(resolve_set_tcp_ports "$TCP_REDIR_PORTS")
			local _lo_all_ports=$(resolve_catchall_tcp_ports "$TCP_REDIR_PORTS" "$CHN_LIST" "$USE_GFW_LIST" "$LOCALHOST_TCP_PROXY_MODE" "$USE_SHUNT_NODE")
			[ -n "${LOCALHOST_TCP_PROXY_MODE}" ] && {
				if [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
					local _lo_blk_chain="KWL_OUTPUT_MANGLE"
					[ -z "${is_tproxy}" ] && _lo_blk_chain="KWL_OUTPUT_TCP_FILTER"
					nft_rule_dual "$_lo_blk_chain" "ip protocol tcp ip daddr" "$NFTSET_BLOCK" "counter reject"
					[ -z "${is_tproxy}" ] && nft_rule_dual "KWL_OUTPUT_TCP_FILTER" "ip protocol tcp ip daddr" "$NFTSET_WHITE" "counter return"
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
				[ -n "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol tcp iif lo $(REDIRECT $REDIR_PORT TPROXY4) comment \"本机\""
			}
			[ -n "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol tcp iif lo counter return comment \"本机\""
			[ -n "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME mangle_output ip protocol tcp counter jump KWL_OUTPUT_MANGLE comment \"KWL_OUTPUT_MANGLE\""
			[ -z "${is_tproxy}" ] && {
				nft "add rule $NFTABLE_NAME mangle_output ip protocol tcp ct state new counter jump KWL_OUTPUT_TCP_FILTER comment \"KWL_OUTPUT_MANGLE\""
				nft "add rule $NFTABLE_NAME nat_output ip protocol tcp counter jump KWL_OUTPUT_NAT"
			}

			[ "$PROXY_IPV6" = "1" ] && {
				[ -n "${LOCALHOST_TCP_PROXY_MODE}" ] && {
					[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto tcp ip6 daddr $FAKE_IP_6 counter jump KWL_RULE"
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_BLACK6" "$(factor $_lo_set_ports "tcp dport") counter jump KWL_RULE"
					[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto tcp ip6 daddr @$NFTSET_GFW6 $(factor $_lo_set_ports "tcp dport") counter jump KWL_RULE"
					[ "${CHN_LIST}" != "0" ] && nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_CHN6" "$(factor $_lo_set_ports "tcp dport") $(get_jump_nft ${CHN_LIST} "counter jump KWL_RULE")"
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_SHUNT6" "$(factor $_lo_set_ports "tcp dport") counter jump KWL_RULE"
					[ "${LOCALHOST_TCP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto tcp $(factor $_lo_all_ports "tcp dport") counter jump KWL_RULE"
					nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto tcp iif lo $(REDIRECT $REDIR_PORT TPROXY6) comment \"本机\""
				}
				nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto tcp iif lo counter return comment \"本机\""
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
					nft "insert rule $NFTABLE_NAME KWL_OUTPUT_MANGLE ip protocol udp ip daddr ${2} udp dport ${3} counter jump KWL_RULE"
					nft "insert rule $NFTABLE_NAME KWL_MANGLE ip protocol udp iif lo ip daddr ${2} $(REDIRECT $REDIR_PORT TPROXY4) comment \"本机\""
					echolog "  - [$?]将上游 DNS 服务器 ${2}:${3} 加入到路由器自身代理的 UDP 转发链"
				else
					nft "get element $NFTABLE_NAME $NFTSET_LAN6 {${2}}" >/dev/null 2>&1
					[ $? = 0 ] && {
						echolog "  - 上游 DNS 服务器 ${2} 已在直接访问的列表中，不强制向 UDP 代理转发对该服务器 UDP/${3} 端口的访问"
						return 0
					}
					nft "insert rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto udp ip6 daddr ${2} udp dport ${3} counter jump KWL_RULE"
					nft "insert rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp iif lo ip6 daddr ${2} $(REDIRECT $REDIR_PORT TPROXY6) comment \"本机\""
					echolog "  - [$?]将上游 DNS 服务器 [${2}]:${3} 加入到路由器自身代理的 UDP 转发链，请确保您的节点支持IPv6，并开启IPv6透明代理！"
				fi
			}
			[ -n "${UDP_PROXY_DNS}" ] && hosts_foreach REMOTE_DNS _proxy_udp_access 53
			[ -n "${LOCALHOST_UDP_PROXY_MODE}" ] && {
				if [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
					nft_rule_dual "KWL_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_BLOCK" "counter reject"
					nft_rule_dual "KWL_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_WHITE" "counter return"
					nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE ip protocol udp ip daddr $FAKE_IP counter jump KWL_RULE"
					nft_rule_dual "KWL_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_BLACK" "counter jump KWL_RULE"
					nft_rule_dual "KWL_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_SHUNT" "counter jump KWL_RULE"
					nft_rule_dual "KWL_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_CHN" "$(get_jump_nft direct "counter jump KWL_RULE")"
				else
					[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE ip protocol udp ip daddr $FAKE_IP counter jump KWL_RULE"
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "KWL_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_BLACK" "$(factor $UDP_REDIR_PORTS "udp dport") counter jump KWL_RULE"
					[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE ip protocol udp ip daddr @$NFTSET_GFW $(factor $UDP_REDIR_PORTS "udp dport") counter jump KWL_RULE"
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "KWL_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_SHUNT" "$(factor $UDP_REDIR_PORTS "udp dport") counter jump KWL_RULE"
					[ "${CHN_LIST}" != "0" ] && nft_rule_dual "KWL_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_CHN" "$(factor $UDP_REDIR_PORTS "udp dport") $(get_jump_nft ${CHN_LIST} "counter jump KWL_RULE")"
				fi
				[ "${LOCALHOST_UDP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE ip protocol udp $(factor $UDP_REDIR_PORTS "udp dport") counter jump KWL_RULE"
				nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp iif lo $(REDIRECT $REDIR_PORT TPROXY4) comment \"本机\""
			}
			nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp iif lo counter return comment \"本机\""
			nft "add rule $NFTABLE_NAME mangle_output ip protocol udp counter jump KWL_OUTPUT_MANGLE comment \"KWL_OUTPUT_MANGLE\""

			[ "$PROXY_IPV6" = "1" ] && {
				[ -n "${LOCALHOST_UDP_PROXY_MODE}" ] && {
					[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto udp ip6 daddr $FAKE_IP_6 counter jump KWL_RULE"
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_BLACK6" "$(factor $UDP_REDIR_PORTS "udp dport") counter jump KWL_RULE"
					[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto udp ip6 daddr @$NFTSET_GFW6 $(factor $UDP_REDIR_PORTS "udp dport") counter jump KWL_RULE"
					[ "${CHN_LIST}" != "0" ] && nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_CHN6" "$(factor $UDP_REDIR_PORTS "udp dport") $(get_jump_nft ${CHN_LIST} "counter jump KWL_RULE")"
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_SHUNT6" "$(factor $UDP_REDIR_PORTS "udp dport") counter jump KWL_RULE"
					[ "${LOCALHOST_UDP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto udp $(factor $UDP_REDIR_PORTS "udp dport") counter jump KWL_RULE"
					nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp iif lo $(REDIRECT $REDIR_PORT TPROXY6) comment \"本机\""
				}
				nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp iif lo counter return comment \"本机\""
			}
		fi

		nft "add rule $NFTABLE_NAME mangle_output oif lo counter return comment \"KWL_OUTPUT_MANGLE\""
		local _lo_tun_mode=$(get_cache_var "ACTIVE_TUN_MODE")
		if [ -n "$_lo_tun_mode" ]; then
			nft "add rule $NFTABLE_NAME mangle_output oifname \"kwl-tun\" counter return comment \"KWL_OUTPUT_MANGLE\""
			nft "add rule $NFTABLE_NAME mangle_output meta mark ${FWMARK} meta l4proto udp counter meta mark set ${TUN_FWMARK} return comment \"KWL_OUTPUT_MANGLE\""
			[ "$_lo_tun_mode" = "tun_full" ] && nft "add rule $NFTABLE_NAME mangle_output meta mark ${FWMARK} meta l4proto tcp counter meta mark set ${TUN_FWMARK} return comment \"KWL_OUTPUT_MANGLE\""
			nft "add rule $NFTABLE_NAME mangle_output meta mark ${TUN_FWMARK} counter return comment \"KWL_OUTPUT_MANGLE\""
		fi
		nft "add rule $NFTABLE_NAME mangle_output meta mark ${FWMARK} counter return comment \"KWL_OUTPUT_MANGLE\""
	}

	# 加载内核局域网设备访问控制与默认透明代理规则
	setup_lan_acl_chains
	nft "insert rule $NFTABLE_NAME dstnat iif != \"lo\" iifname != \"kwl-tun\" counter jump KWL_LAN_ACL_NAT comment \"KWL_LAN_ACL\""
	nft "insert rule $NFTABLE_NAME mangle_prerouting iif != \"lo\" iifname != \"kwl-tun\" counter jump KWL_LAN_ACL_MANGLE comment \"KWL_LAN_ACL\""
	load_acl

	[ -d "${TMP_IFACE_PATH}" ] && {
		for iface in $(ls ${TMP_IFACE_PATH}); do
			[ -z "${is_tproxy}" ] && {
				nft "insert rule $NFTABLE_NAME KWL_OUTPUT_TCP_FILTER oifname \"$iface\" counter return"
				nft "insert rule $NFTABLE_NAME KWL_OUTPUT_NAT oifname \"$iface\" counter return"
			}
			nft "insert rule $NFTABLE_NAME KWL_OUTPUT_MANGLE oifname \"$iface\" counter return"
			nft "insert rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 oifname \"$iface\" counter return"
		done
	}

	if [ "$bypass_node" != "0" ]; then
		filter_direct_node_list > /dev/null 2>&1 &
	fi

	local _active_tun=$(get_cache_var "ACTIVE_TUN_MODE")
	if [ -n "$_active_tun" ]; then
		nft "insert rule $NFTABLE_NAME mangle_prerouting iifname \"kwl-tun\" counter return comment \"KWL_TUN\""
		nft "insert rule $NFTABLE_NAME dstnat iifname \"kwl-tun\" counter return comment \"KWL_TUN\""
		if [ "$_nft_rh" != "1" ]; then
			nft "add chain $NFTABLE_NAME KWL_ICMP"
			nft "flush chain $NFTABLE_NAME KWL_ICMP"
			nft "add rule $NFTABLE_NAME KWL_ICMP ip daddr @$NFTSET_LOCAL counter return"
			nft "add rule $NFTABLE_NAME KWL_ICMP ip daddr @$NFTSET_LAN counter return"
			nft "add rule $NFTABLE_NAME KWL_ICMP ip daddr @$NFTSET_WAN counter return"
			nft "add rule $NFTABLE_NAME KWL_ICMP ip daddr @$NFTSET_VPS counter return"
			nft_rule_dual "KWL_ICMP" "ip daddr" "$NFTSET_WHITE" "counter return"
			nft_rule_dual "KWL_ICMP" "ip daddr" "$NFTSET_CHN" "counter return"
			nft "add rule $NFTABLE_NAME KWL_ICMP ip protocol icmp icmp type echo-request counter meta mark set ${TUN_FWMARK} accept"
			nft "add rule $NFTABLE_NAME mangle_prerouting ip saddr @${NFTSET_LAN} ip protocol icmp jump KWL_ICMP comment \"KWL_TUN\""
		fi
		local _tw=0
		while [ "$_tw" -lt 12 ] && ! ip link show kwl-tun >/dev/null 2>&1; do
			sleep 0.25 2>/dev/null || sleep 1
			_tw=$((_tw + 1))
		done
		if ip link show kwl-tun >/dev/null 2>&1; then
			ip link set kwl-tun up 2>/dev/null
			sysctl -w net.ipv4.conf.kwl-tun.rp_filter=0 >/dev/null 2>&1
			ip route replace default dev kwl-tun table 106 2>/dev/null
			ip rule del fwmark ${TUN_FWMARK} table 106 2>/dev/null
			ip rule add fwmark ${TUN_FWMARK} table 106 pref 106 2>/dev/null
			if [ "$PROXY_IPV6" = "1" ]; then
				sysctl -w net.ipv6.conf.kwl-tun.disable_ipv6=0 >/dev/null 2>&1
				ip -6 route replace default dev kwl-tun table 106 2>/dev/null
				ip -6 rule del fwmark ${TUN_FWMARK} table 106 2>/dev/null
				ip -6 rule add fwmark ${TUN_FWMARK} table 106 pref 106 2>/dev/null
			fi
		fi
	fi
	add_fw4_flow_offload_bypass

	nft "insert rule $NFTABLE_NAME mangle_output meta skgid $DIRECT_GID counter return comment \"KWL_DIRECT\""
	nft "insert rule $NFTABLE_NAME nat_output meta skgid $DIRECT_GID counter return comment \"KWL_DIRECT\""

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
	sets="$sets $NFTSET_VPS $NFTSET_VPS6 kwl_isp_dns kwl_isp_dns6"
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
	sets="$sets $NFTSET_BYPASS_MAC $NFTSET_BYPASS_IP $NFTSET_BYPASS_IP6 $NFTSET_WL_MAC $NFTSET_WL_IP $NFTSET_WL_IP6"

	batch=$(printf '%s\n' "$rules" | awk -v table="$NFTABLE_NAME" -v sets="$sets" -v flush_sets="$flush_sets" '
		BEGIN {
			count = split(sets, names, /[[:space:]]+/)
			for (i = 1; i <= count; i++)
				delete_set[names[i]] = 1
		}
		$1 == "chain" && $3 == "{" {
			chain = $2
			if (chain ~ /^KWL_[[:alnum:]_]+$/)
				chains[++chain_count] = chain
			next
		}
		$1 == "}" { chain = "" }
		chain ~ /^(dstnat|srcnat|nat_output|mangle_prerouting|mangle_output)$/ && /# handle [0-9]+$/ {
			if (/[[:space:]](jump|goto) KWL_[[:alnum:]_]+( comment ".*")?[[:space:]]+# handle / ||
			    /[[:space:]]comment "KWL_[[:alnum:]_]+"[[:space:]]+# handle /)
				print "delete rule", table, chain, "handle", $NF
		}
		$1 == "set" && $3 == "{" && $2 ~ /^kwl_[[:alnum:]_]+$/ {
			if (flush_sets == 1 || $2 in delete_set || $2 ~ /^kwl_.+_shunt6?_static$/)
				sets_to_delete[++set_count] = $2
		}
		END {
			# 先清空所有 KWall 链以解除相互引用，再删除这些链。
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
	ip route del local 0.0.0.0/0 dev lo table 998 2>/dev/null
	ip rule del fwmark ${TUN_FWMARK} table 106 2>/dev/null
	ip route flush table 106 2>/dev/null

	ip -6 rule del fwmark ${FWMARK} 2>/dev/null
	ip -6 route del local ::/0 dev lo table 998 2>/dev/null
	ip -6 rule del fwmark ${TUN_FWMARK} table 106 2>/dev/null
	ip -6 route flush table 106 2>/dev/null

	del_fw4_flow_offload_bypass
	del_script_mwan3

	[ "$status" = "0" ] && echolog "删除 nftables 规则完成。"
	return "$status"
}

flush_include() {
	[ -n "$FWI" ] && echo '#!/bin/sh' > "$FWI"
}

gen_include() {
	[ -n "$FWI" ] || return 0
	flush_include
	local nft_chain_file=$TMP_PATH/KWL_RULE.nft
	echo '#!/usr/sbin/nft -f' > "$nft_chain_file"
	nft list table $NFTABLE_NAME >> "$nft_chain_file" 2>/dev/null

	local __nft=" "
	__nft=$(cat <<- EOF

		if [ -s "${nft_chain_file}" ] && [ -z "\$(nft list chain $NFTABLE_NAME mangle_prerouting 2>/dev/null | grep KWL_DIVERT)" ]; then
			nft delete table $NFTABLE_NAME 2>/dev/null
			nft -f "${nft_chain_file}" 2>/dev/null
		fi

		${MY_PATH} update_lan_sets
		${MY_PATH} update_wan_sets
		${MY_PATH} fw4_flow_bypass
		${MY_PATH} sync_capture_direct
	EOF
	)

	cat <<-EOF >> "$FWI"
	${__nft}

	return 0
	EOF
	return 0
}

start() {
	[ "$ENABLED_DEFAULT_ACL" = 0 ] && return
	add_firewall_rule
	gen_include
	sync_capture_direct_state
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
	rm -f "$TMP_PATH/KWL_RULE.nft" 2>/dev/null
	flush_include 2>/dev/null || :
}

arg1=$1
[ $# -gt 0 ] && shift
case $arg1 in
filter_vps_addr)
	[ -z "$(command -v config_n_get)" ] && . "$UTILS_PATH"
	[ "$(config_n_get @global_other[0] bypass_node 1)" = "0" ] || filter_vps_addr "$@"
	;;
filter_direct_node_list)
	[ -z "$(command -v config_n_get)" ] && . "$UTILS_PATH"
	[ "$(config_n_get @global_other[0] bypass_node 1)" = "0" ] || filter_direct_node_list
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
reload_lan_acl)
	reload_lan_acl
	;;
capture_direct_on)
	capture_direct_on
	;;
capture_direct_off)
	capture_direct_off
	;;
sync_capture_direct)
	sync_capture_direct_state
	;;
stop)
	stop
	;;
start)
	start
	;;
*) ;;
esac
