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
NFTSET_GAME_MAC="kwl_game_mac"
NFTSET_GAME_IP="kwl_game_ip"
NFTSET_GAME_IP6="kwl_game_ip6"

# Orthogonal Dual-End Bitmask FWMark (mask 0xff0000ff: high byte 0x4b 'K' + low byte 0x31/0x32).
# Leaves bits 8..15 (0x0000ff00, mwan3 default 0x3f00) and bits 16..23 (0x00ff0000, Tailscale) 100% untouched.
FWMARK="0x4b000031"
TUN_FWMARK="0x4b000032"
FWMARK_MASK="0xff0000ff"
FWMARK_PRESERVE="0x00ffff00"
CAPTURE_DIRECT_TS_FILE="/var/run/${CONFIG}_capture_direct.ts"
CAPTURE_DIRECT_PID_FILE="/var/run/${CONFIG}_capture_direct.pid"
CAPTURE_DIRECT_LEASE_SEC=60
NFTGUARD_TABLE="inet kwall_guard"
RELOAD_GUARD_NFT_FILE="/var/run/${CONFIG}_reload_guard.nft"
RELOAD_GUARD_STATE_FILE="/var/run/${CONFIG}_reload_guard.state"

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
		if [ "$_tun_m" = "tun_full" ] || { [ "$_tun_m" = "tun_hybrid" ] && [ "$3" = "UDP" ]; }; then
			echo "counter meta mark and ${FWMARK_MASK} == ${FWMARK} meta mark set meta mark and ${FWMARK_PRESERVE} or ${TUN_FWMARK} accept"
			return
		fi
	fi
	local s="counter redirect"
	[ -n "$1" ] && {
		local s="$s to :$1"
		[ "$2" = "TPROXY" ] && {
			s="counter meta mark and ${FWMARK_MASK} == ${FWMARK} tproxy to :$1"
		}
		[ "$2" = "TPROXY4" ] && {
			s="counter meta mark and ${FWMARK_MASK} == ${FWMARK} tproxy ip to :$1"
		}
		[ "$2" = "TPROXY6" ] && {
			s="counter meta mark and ${FWMARK_MASK} == ${FWMARK} tproxy ip6 to :$1"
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
		chain input {
			type filter hook input priority filter - 1; policy accept;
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
		echo "meta mark and ${FWMARK_MASK} != ${FWMARK} counter return"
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

	gen_mac_nftset $NFTSET_GAME_MAC
	gen_nftset $NFTSET_GAME_IP ipv4_addr 0
	nft "flush set $NFTABLE_NAME $NFTSET_GAME_IP" 2>/dev/null
	gen_nftset $NFTSET_GAME_IP6 ipv6_addr 0
	nft "flush set $NFTABLE_NAME $NFTSET_GAME_IP6" 2>/dev/null

	nft "add chain $NFTABLE_NAME KWL_LAN_ACL_NAT"
	nft "flush chain $NFTABLE_NAME KWL_LAN_ACL_NAT"
	nft "add chain $NFTABLE_NAME KWL_LAN_ACL_MANGLE"
	nft "flush chain $NFTABLE_NAME KWL_LAN_ACL_MANGLE"

	# Preserve established TProxy sockets and WAN reply traffic before any LAN ACL evaluation
	nft "add rule $NFTABLE_NAME KWL_LAN_ACL_MANGLE meta l4proto tcp socket transparent 1 counter return"
	nft "add rule $NFTABLE_NAME KWL_LAN_ACL_MANGLE ct direction reply counter return"
	nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT ct direction reply counter return"

	# 0. Optional LAN Ingress Interface Whitelist (e.g., br-lan only; isolates Guest Wi-Fi / IPTV / IoT VLANs in kernel)
	local raw_lan_ifaces=$(config_n_get @global[0] lan_ifaces "")
	if [ -n "$raw_lan_ifaces" ]; then
		local iface_tok iface_nft_set="" iface_log_list=""
		for iface_tok in $(printf '%s' "$raw_lan_ifaces" | tr ',;' '  '); do
			case "$iface_tok" in
				""|*[!A-Za-z0-9_.:@-]*) continue ;;
			esac
			if [ -z "$iface_nft_set" ]; then
				iface_nft_set="\"${iface_tok}\""
				iface_log_list="${iface_tok}"
			else
				iface_nft_set="${iface_nft_set}, \"${iface_tok}\""
				iface_log_list="${iface_log_list}, ${iface_tok}"
			fi
		done
		if [ -n "$iface_nft_set" ]; then
			nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT iifname != \"lo\" iifname != { ${iface_nft_set} } counter accept comment \"LAN_IFACE_SCOPE\""
			nft "add rule $NFTABLE_NAME KWL_LAN_ACL_MANGLE iifname != \"lo\" iifname != { ${iface_nft_set} } counter accept comment \"LAN_IFACE_SCOPE\""
			echolog "  - 设备访问控制：仅接管指定局域网接口 [${iface_log_list}]（其余网桥/访客/IPTV 接口内核直通）"
		fi
	fi

	local lan_mode=$(config_n_get @global[0] lan_access_mode "default")
	local bypass_macs="" bypass_ip4s="" bypass_ip6s=""
	local wl_macs="" wl_ip4s="" wl_ip6s=""
	local nf_macs="" nf_ip4s="" nf_ip6s=""
	local game_macs="" game_ip4s="" game_ip6s=""
	local port_exempt_sids=""
	local has_b_mac=0 has_b_ip4=0 has_b_ip6=0
	local has_w_mac=0 has_w_ip4=0 has_w_ip6=0
	local has_nf_mac=0 has_nf_ip4=0 has_nf_ip6=0
	local has_g_mac=0 has_g_ip4=0 has_g_ip6=0

	local sid src pol en nf gm
	for sid in $(uci -q show "${CONFIG}" | sed -n 's/^'"${CONFIG}"'\.\([^.=]*\)=lan_acl$/\1/p'); do
		en=$(config_n_get "$sid" enabled "1")
		[ "$en" = "1" ] || continue
		src=$(config_n_get "$sid" source "")
		pol=$(config_n_get "$sid" policy "bypass")
		gm=$(config_n_get "$sid" game_mode "0")
		[ "$pol" = "game_mode" ] && gm="1"
		if [ "$gm" = "1" ] || [ "$pol" = "port_exempt" ]; then
			nf=$(config_n_get "$sid" no_fakeip "1")
		else
			nf=$(config_n_get "$sid" no_fakeip "0")
		fi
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
		elif [ "$pol" = "game_mode" ] || [ "$gm" = "1" ]; then
			if [ "$stype" = "mac" ]; then
				game_macs="$game_macs $src"; has_g_mac=1
				wl_macs="$wl_macs $src"; has_w_mac=1
			elif [ "$stype" = "ip4" ]; then
				game_ip4s="$game_ip4s $src"; has_g_ip4=1
				wl_ip4s="$wl_ip4s $src"; has_w_ip4=1
			else
				game_ip6s="$game_ip6s $src"; has_g_ip6=1
				wl_ip6s="$wl_ip6s $src"; has_w_ip6=1
			fi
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

	[ "$has_g_mac" = "1" ] && printf '%s\n' $game_macs | insert_nftset $NFTSET_GAME_MAC
	[ "$has_g_ip4" = "1" ] && printf '%s\n' $game_ip4s | insert_nftset $NFTSET_GAME_IP
	[ "$has_g_ip6" = "1" ] && printf '%s\n' $game_ip6s | insert_nftset $NFTSET_GAME_IP6
	if [ "$has_g_mac" = "1" ] || [ "$has_g_ip4" = "1" ] || [ "$has_g_ip6" = "1" ]; then
		echolog "  - 设备访问控制：游戏主机满端口加速集合已加载（非大陆 1:65535 全端口透明转发）"
	fi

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
		[ "$has_w_mac" = "1" ] && v4_cond="$v4_cond meta iiftype ether ether saddr != @$NFTSET_WL_MAC"
		[ "$has_w_ip4" = "1" ] && v4_cond="$v4_cond ip saddr != @$NFTSET_WL_IP"
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT $v4_cond counter accept"
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_MANGLE $v4_cond counter accept"

		local v6_cond="meta nfproto ipv6 ip6 saddr @$NFTSET_LAN6"
		[ "$has_w_mac" = "1" ] && v6_cond="$v6_cond meta iiftype ether ether saddr != @$NFTSET_WL_MAC"
		[ "$has_w_ip6" = "1" ] && v6_cond="$v6_cond ip6 saddr != @$NFTSET_WL_IP6"
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT $v6_cond counter accept"
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_MANGLE $v6_cond counter accept"
		echolog "  - 设备访问控制：白名单代理模式已启用（未加白设备内核零穿透直通）"
	elif [ "$has_b_mac" = "1" ] || [ "$has_b_ip4" = "1" ] || [ "$has_b_ip6" = "1" ]; then
		echolog "  - 设备访问控制：已加载内核零穿透直通绕过集合"
	fi

	# 2b. Per-device FakeIP Exemption (redirect DNS 53 directly to Sing-Box realip-dns-in, bypassing FakeIP & dnsmasq FakeIP cache)
	local realip_dns_port=$(get_cache_var "REALIP_DNS_PORT")
	local _lan_coop="${DNS_COOP_ENABLE:-$(get_cache_var "DNS_COOP_ENABLE")}"
	local _lan_dredir="$(config_n_get @global[0] dns_redirect "1")"
	if [ -n "$realip_dns_port" ] && [ "${_lan_coop:-0}" != "1" ] && [ "$_lan_dredir" = "1" ] && { [ "$has_nf_mac" = "1" ] || [ "$has_nf_ip4" = "1" ] || [ "$has_nf_ip6" = "1" ]; }; then
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT meta nfproto ipv4 ip daddr 100.100.100.100 meta l4proto { tcp, udp } th dport 53 counter return"
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT meta nfproto ipv6 ip6 daddr fd7a:115c:a1e0::53 meta l4proto { tcp, udp } th dport 53 counter return"
		[ "$has_nf_mac" = "1" ] && nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT ether saddr @$NFTSET_NOFAKE_MAC meta l4proto { tcp, udp } th dport 53 counter redirect to :${realip_dns_port}"
		[ "$has_nf_ip4" = "1" ] && nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT meta nfproto ipv4 ip saddr @$NFTSET_NOFAKE_IP meta l4proto { tcp, udp } th dport 53 counter redirect to :${realip_dns_port}"
		[ "$has_nf_ip6" = "1" ] && nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT meta nfproto ipv6 ip6 saddr @$NFTSET_NOFAKE_IP6 meta l4proto { tcp, udp } th dport 53 counter redirect to :${realip_dns_port}"
	fi

	# 3. Per-device Gaming / P2P High-Port Exemption (keep DNS 53 & FakeIP in KWall; bypass non-proxied ports)
	if [ -n "$port_exempt_sids" ]; then
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT meta l4proto { tcp, udp } th dport 53 counter return"
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_MANGLE meta l4proto { tcp, udp } th dport 53 counter return"
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT meta nfproto ipv4 ip daddr $FAKE_IP counter return"
		nft "add rule $NFTABLE_NAME KWL_LAN_ACL_NAT meta nfproto ipv6 ip6 daddr $FAKE_IP_6 counter return"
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

DEFAULT_LOCAL_BYPASS_SVCS="tailscale zerotier netbird qbittorrent aria2 transmission"

setup_local_bypass_chain() {
	nft "add chain $NFTABLE_NAME KWL_LOCAL_BYPASS" 2>/dev/null || return 0
	nft "flush chain $NFTABLE_NAME KWL_LOCAL_BYPASS" 2>/dev/null || true

	local raw_svcs="$(config_n_get @global[0] local_bypass_svcs "")"
	local eff_svcs=""
	if [ -z "$raw_svcs" ]; then
		eff_svcs="$DEFAULT_LOCAL_BYPASS_SVCS"
	elif [ "$raw_svcs" != "none" ]; then
		eff_svcs="$raw_svcs"
	fi

	# 1. Core OpenWrt system infrastructure UIDs/GIDs (prevents DNS/NTP/ubus self-proxy deadlocks)
	local cand_users="dnsmasq ntp ubus logd"
	local cand_groups="dnsmasq ntp ubus logd"
	local svc
	for svc in $eff_svcs; do
		case "$svc" in
			aria2|transmission|qbittorrent|adguardhome|mosdns|smartdns|alist|openlist|syncthing|frpc|cloudflared)
				cand_users="$cand_users $svc"
				cand_groups="$cand_groups $svc"
				;;
			dockerd)
				cand_groups="$cand_groups docker"
				;;
		esac
	done

	local valid_uids="" valid_gids="" u g
	if [ -r /etc/passwd ]; then
		for u in $cand_users; do
			if grep -q "^${u}:" /etc/passwd 2>/dev/null; then
				case " $valid_uids " in *" $u "*) ;; *) valid_uids="${valid_uids}${valid_uids:+, }\"${u}\"" ;; esac
			fi
		done
	fi
	if [ -r /etc/group ]; then
		for g in $cand_groups; do
			if grep -q "^${g}:" /etc/group 2>/dev/null; then
				case " $valid_gids " in *" $g "*) ;; *) valid_gids="${valid_gids}${valid_gids:+, }\"${g}\"" ;; esac
			fi
		done
	fi

	[ -n "$valid_uids" ] && nft "add rule $NFTABLE_NAME KWL_LOCAL_BYPASS meta skuid { ${valid_uids} } counter accept comment \"LOCAL_BYPASS_UID\"" 2>/dev/null || true
	[ -n "$valid_gids" ] && nft "add rule $NFTABLE_NAME KWL_LOCAL_BYPASS meta skgid { ${valid_gids} } counter accept comment \"LOCAL_BYPASS_GID\"" 2>/dev/null || true

	# 2. Procd cgroupv2 service socket matching (pre-validated via live directory & nft -c dry-run so missing kernel support never errors)
	local cg_root="/sys/fs/cgroup"
	if [ -d "${cg_root}/services" ] && [ -f "${cg_root}/cgroup.controllers" ]; then
		local cg_matched=""
		for svc in sysntpd dnsmasq $eff_svcs; do
			echo "$svc" | grep -qE '^[A-Za-z0-9_.-]+$' || continue
			case " $cg_matched " in *" $svc "*) continue ;; esac
			if [ -d "${cg_root}/services/${svc}" ]; then
				if nft -c "add rule $NFTABLE_NAME KWL_LOCAL_BYPASS socket cgroupv2 level 2 \"services/${svc}\" counter accept" >/dev/null 2>&1; then
					nft "add rule $NFTABLE_NAME KWL_LOCAL_BYPASS socket cgroupv2 level 2 \"services/${svc}\" counter accept comment \"LOCAL_CG_${svc}\"" 2>/dev/null && cg_matched="$cg_matched $svc"
				fi
			fi
		done
		[ -n "$cg_matched" ] && echolog "  - 本机进程免劫持 (cgroupv2)：已自动直连旁路 [${cg_matched# }]"
	fi
	return 0
}

setup_input_guard_chain() {
	nft "add chain $NFTABLE_NAME input { type filter hook input priority filter - 1; policy accept; }" 2>/dev/null
	nft "add chain $NFTABLE_NAME KWL_INPUT_GUARD" 2>/dev/null
	nft "flush chain $NFTABLE_NAME KWL_INPUT_GUARD" 2>/dev/null

	local intranet_only=$(config_n_get @global[0] intranet_allowed 1)
	[ "$intranet_only" = "1" ] || return 0

	local p_list=""
	local cand p
	local _ig_redir="${REDIR_PORT:-$(get_cache_var "REDIR_PORT")}"
	for cand in "$_ig_redir" "$DNS_REDIRECT_PORT" "$(get_cache_var "REALIP_DNS_PORT")" "$(get_cache_var "ACL_default_dns_port")" "$(get_cache_var "CLASH_API_PORT")" "$(get_cache_var "FAILOVER_PORT")"; do
		case "$cand" in
			''|*[!0-9]*|0|53) ;;
			*)
				if [ "$cand" -ge 1 ] && [ "$cand" -le 65535 ]; then
					case ", ${p_list}," in *", ${cand},"*) ;; *) p_list="${p_list}${p_list:+, }${cand}" ;; esac
				fi
				;;
		esac
	done

	if [ "$(config_n_get @global[0] socks_enabled 0)" = "1" ]; then
		local sk_ids=$(uci -q show "${CONFIG}" 2>/dev/null | sed -n "s/^${CONFIG}\.\([^.=]*\)=socks$/\1/p")
		local sid sp hp
		for sid in $sk_ids; do
			[ "$(config_n_get "$sid" enabled 0)" = "1" ] || continue
			for p in "$(config_n_get "$sid" port "")" "$(config_n_get "$sid" http_port "")"; do
				case "$p" in
					''|*[!0-9]*|0|53) ;;
					*)
						if [ "$p" -ge 1 ] && [ "$p" -le 65535 ]; then
							case ", ${p_list}," in *", ${p},"*) ;; *) p_list="${p_list}${p_list:+, }${p}" ;; esac
						fi
						;;
				esac
			done
		done
	fi

	[ -n "$p_list" ] || return 0

	nft "add rule $NFTABLE_NAME KWL_INPUT_GUARD iif \"lo\" counter return"
	nft "add rule $NFTABLE_NAME KWL_INPUT_GUARD iifname \"kwl-tun\" counter return"
	nft "add rule $NFTABLE_NAME KWL_INPUT_GUARD ct state { established, related } counter return"
	nft "add rule $NFTABLE_NAME KWL_INPUT_GUARD meta nfproto ipv4 ip saddr @$NFTSET_LOCAL counter return"
	nft "add rule $NFTABLE_NAME KWL_INPUT_GUARD meta nfproto ipv4 ip saddr @$NFTSET_LAN counter return"
	nft "add rule $NFTABLE_NAME KWL_INPUT_GUARD meta nfproto ipv4 ip saddr { 127.0.0.0/8, 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 100.64.0.0/10, 169.254.0.0/16 } counter return"
	nft "add rule $NFTABLE_NAME KWL_INPUT_GUARD meta nfproto ipv6 ip6 saddr @$NFTSET_LOCAL6 counter return" 2>/dev/null || true
	nft "add rule $NFTABLE_NAME KWL_INPUT_GUARD meta nfproto ipv6 ip6 saddr @$NFTSET_LAN6 counter return" 2>/dev/null || true
	nft "add rule $NFTABLE_NAME KWL_INPUT_GUARD meta nfproto ipv6 ip6 saddr { ::1/128, fe80::/10, fc00::/7 } counter return"
	nft "add rule $NFTABLE_NAME KWL_INPUT_GUARD meta l4proto { tcp, udp } th dport { ${p_list} } counter reject comment \"KWL_INPUT_GUARD\""
	echolog "  - 入站安全护盾：客户端本地代理与控制端口 [${p_list}] 已限制仅允许内网/本机访问"
}

is_auto_side_router_topology() {
	local lan_dev=$(uci -q get network.lan.device || uci -q get network.lan.device)
	[ -z "$lan_dev" ] && lan_dev="br-lan"
	local def_dev=$(ip -4 route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
	if [ -n "$def_dev" ] && [ "$def_dev" = "$lan_dev" ]; then
		return 0
	fi
	local lan_gw=$(uci -q get network.lan.gateway)
	local lan_proto=$(uci -q get network.lan.proto)
	local has_wan=0
	local sec proto dis
	for sec in wan wan6 wwan; do
		proto=$(uci -q get network.${sec}.proto)
		dis=$(uci -q get network.${sec}.disabled)
		if [ -n "$proto" ] && [ "$proto" != "none" ] && [ "$dis" != "1" ]; then
			has_wan=1
			break
		fi
	done
	if [ "$has_wan" = "0" ] && { [ -n "$lan_gw" ] || [ "$lan_proto" = "dhcp" ]; }; then
		return 0
	fi
	return 1
}

setup_bypass_gateway_chain() {
	if ! is_auto_side_router_topology; then
		nft "flush chain $NFTABLE_NAME KWL_SRCNAT" 2>/dev/null || true
		nft "flush chain $NFTABLE_NAME srcnat" 2>/dev/null || true
		return 0
	fi

	nft "add chain $NFTABLE_NAME srcnat { type nat hook postrouting priority srcnat - 1; policy accept; }" 2>/dev/null
	nft "flush chain $NFTABLE_NAME srcnat" 2>/dev/null
	nft "add chain $NFTABLE_NAME KWL_SRCNAT" 2>/dev/null
	nft "flush chain $NFTABLE_NAME KWL_SRCNAT" 2>/dev/null

	nft "add rule $NFTABLE_NAME KWL_SRCNAT oif \"lo\" counter return"
	nft "add rule $NFTABLE_NAME KWL_SRCNAT oifname \"kwl-tun\" counter return"
	nft "add rule $NFTABLE_NAME KWL_SRCNAT meta skgid $DIRECT_GID counter return"
	nft "add rule $NFTABLE_NAME KWL_SRCNAT meta mark and ${FWMARK_MASK} == ${FWMARK} counter return"
	nft "add rule $NFTABLE_NAME KWL_SRCNAT meta mark and ${FWMARK_MASK} == ${TUN_FWMARK} counter return"
	nft "add rule $NFTABLE_NAME KWL_SRCNAT ct direction reply counter return"
	nft "add rule $NFTABLE_NAME KWL_SRCNAT meta nfproto ipv4 ip daddr @$NFTSET_LOCAL counter return"
	nft "add rule $NFTABLE_NAME KWL_SRCNAT meta nfproto ipv6 ip6 daddr @$NFTSET_LOCAL6 counter return" 2>/dev/null || true
	nft "add rule $NFTABLE_NAME KWL_SRCNAT meta nfproto ipv4 fib saddr type != local counter masquerade comment \"KWL_BYPASS_GW\""
	if [ "$(config_n_get @global_forwarding[0] ipv6_tproxy 0)" = "1" ] || [ "$PROXY_IPV6" = "1" ]; then
		nft "add rule $NFTABLE_NAME KWL_SRCNAT meta nfproto ipv6 fib saddr type != local counter masquerade comment \"KWL_BYPASS_GW6\"" 2>/dev/null || true
	fi
	nft "add rule $NFTABLE_NAME srcnat counter jump KWL_SRCNAT comment \"KWL_SRCNAT\""
	echolog "  - 单臂旁路由拓扑已自动识别：已启用直连转发回程源地址伪装 (KWL_SRCNAT)"
}

reload_local_bypass() {
	nft list table "$NFTABLE_NAME" >/dev/null 2>&1 || return 0
	setup_local_bypass_chain
	[ -d "$TMP_PATH" ] && gen_include 2>/dev/null || true
}

normalize_dscp_set() {
	local raw="$1" tok num out="" seen=" "
	[ -n "$raw" ] && [ "$raw" != "disable" ] || { echo ""; return 0; }
	for tok in $(printf '%s' "$raw" | tr ',;|' '   '); do
		num=""
		case "$(printf '%s' "$tok" | tr 'a-z' 'A-Z')" in
			CS0|BE|DF) num=0 ;;
			LE) num=1 ;;
			CS1) num=8 ;;
			AF11) num=10 ;; AF12) num=12 ;; AF13) num=14 ;;
			CS2) num=16 ;; AF21) num=18 ;; AF22) num=20 ;; AF23) num=22 ;;
			CS3) num=24 ;; AF31) num=26 ;; AF32) num=28 ;; AF33) num=30 ;;
			CS4) num=32 ;; AF41) num=34 ;; AF42) num=36 ;; AF43) num=38 ;;
			CS5) num=40 ;; EF) num=46 ;; CS6) num=48 ;; CS7) num=56 ;;
			[0-9]|[0-9][0-9])
				if [ "$tok" -ge 0 ] && [ "$tok" -le 63 ] 2>/dev/null; then
					num="$tok"
				fi
				;;
		esac
		if [ -n "$num" ]; then
			case "$seen" in
				*" $num "*) ;;
				*)
					seen="${seen}${num} "
					out="${out}${out:+, }${num}"
					;;
			esac
		fi
	done
	echo "$out"
}

emit_dscp_fwmark_bypass() {
	local chain="$1" af="$2" fip_guard="$3"
	local dscp_set="$(normalize_dscp_set "$BYPASS_DSCP")"
	if [ -n "$dscp_set" ]; then
		if [ "$af" = "ip6" ]; then
			if [ "$fip_guard" = "1" ]; then
				nft "add rule $NFTABLE_NAME $chain ip6 daddr != $FAKE_IP_6 ip6 dscp { ${dscp_set} } counter return comment \"BYPASS_DSCP\""
			else
				nft "add rule $NFTABLE_NAME $chain ip6 dscp { ${dscp_set} } counter return comment \"BYPASS_DSCP\""
			fi
		else
			if [ "$fip_guard" = "1" ]; then
				nft "add rule $NFTABLE_NAME $chain ip daddr != $FAKE_IP ip dscp { ${dscp_set} } counter return comment \"BYPASS_DSCP\""
			else
				nft "add rule $NFTABLE_NAME $chain ip dscp { ${dscp_set} } counter return comment \"BYPASS_DSCP\""
			fi
		fi
	fi
	if [ -n "$BYPASS_FWMARK" ] && [ "$BYPASS_FWMARK" != "disable" ]; then
		local tok m_val m_mask
		for tok in $(printf '%s' "$BYPASS_FWMARK" | tr ',;' '  '); do
			m_val="${tok%%/*}"
			if [ "$m_val" != "$tok" ]; then
				m_mask="${tok#*/}"
			else
				m_mask="0xffffffff"
			fi
			if echo "$m_val" | grep -qE '^(0x[0-9A-Fa-f]+|[0-9]+)$' && echo "$m_mask" | grep -qE '^(0x[0-9A-Fa-f]+|[0-9]+)$'; then
				nft "add rule $NFTABLE_NAME $chain meta mark and ${m_mask} == ${m_val} counter return comment \"BYPASS_FWMARK\""
			fi
		done
	fi
}


populate_direct_bypass_chains() {
	nft list table "$NFTABLE_NAME" >/dev/null 2>&1 || return 0
	if [ "$(get_cache_var "CAPTURE_HAS_WHITE4")" = "1" ]; then
		nft "add chain $NFTABLE_NAME KWL_BYPASS_WHITE" 2>/dev/null
		nft "flush chain $NFTABLE_NAME KWL_BYPASS_WHITE" 2>/dev/null
		nft "add rule $NFTABLE_NAME KWL_BYPASS_WHITE iif != \"lo\" meta mark and ${FWMARK_MASK} != ${FWMARK} ip daddr @${NFTSET_WHITE} counter accept"
		nft "add rule $NFTABLE_NAME KWL_BYPASS_WHITE iif != \"lo\" meta mark and ${FWMARK_MASK} != ${FWMARK} ip daddr @${NFTSET_WHITE_STATIC} counter accept"
	fi
	if [ "$(get_cache_var "CAPTURE_HAS_CHN4")" = "1" ]; then
		nft "add chain $NFTABLE_NAME KWL_BYPASS_CHN" 2>/dev/null
		nft "flush chain $NFTABLE_NAME KWL_BYPASS_CHN" 2>/dev/null
		nft "add rule $NFTABLE_NAME KWL_BYPASS_CHN iif != \"lo\" meta mark and ${FWMARK_MASK} != ${FWMARK} ip daddr @${NFTSET_CHN} counter accept"
		nft "add rule $NFTABLE_NAME KWL_BYPASS_CHN iif != \"lo\" meta mark and ${FWMARK_MASK} != ${FWMARK} ip daddr @${NFTSET_CHN_STATIC} counter accept"
	fi
	if [ "$(get_cache_var "CAPTURE_HAS_WHITE6")" = "1" ]; then
		nft "add chain $NFTABLE_NAME KWL_BYPASS_WHITE6" 2>/dev/null
		nft "flush chain $NFTABLE_NAME KWL_BYPASS_WHITE6" 2>/dev/null
		nft "add rule $NFTABLE_NAME KWL_BYPASS_WHITE6 iif != \"lo\" meta mark and ${FWMARK_MASK} != ${FWMARK} ip6 daddr @${NFTSET_WHITE6} counter accept"
		nft "add rule $NFTABLE_NAME KWL_BYPASS_WHITE6 iif != \"lo\" meta mark and ${FWMARK_MASK} != ${FWMARK} ip6 daddr @${NFTSET_WHITE6_STATIC} counter accept"
	fi
	if [ "$(get_cache_var "CAPTURE_HAS_CHN6")" = "1" ]; then
		nft "add chain $NFTABLE_NAME KWL_BYPASS_CHN6" 2>/dev/null
		nft "flush chain $NFTABLE_NAME KWL_BYPASS_CHN6" 2>/dev/null
		nft "add rule $NFTABLE_NAME KWL_BYPASS_CHN6 iif != \"lo\" meta mark and ${FWMARK_MASK} != ${FWMARK} ip6 daddr @${NFTSET_CHN6} counter accept"
		nft "add rule $NFTABLE_NAME KWL_BYPASS_CHN6 iif != \"lo\" meta mark and ${FWMARK_MASK} != ${FWMARK} ip6 daddr @${NFTSET_CHN6_STATIC} counter accept"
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
		local _global_udp_only_game=0
		[ "$TCP_REDIR_PORTS" = "disable" ] && _cl_tcp_no_redir="1:65535"
		[ "$UDP_REDIR_PORTS" = "disable" ] && _cl_udp_no_redir="1:65535"

		[ "$_cl_tcp_no_redir" != "disable" ] && {
			if ! has_1_65535 "$_cl_tcp_no_redir"; then
				nft "add rule $NFTABLE_NAME $nft_prerouting_chain ip protocol tcp meta iiftype != ether ip saddr != @$NFTSET_GAME_IP $(factor $_cl_tcp_no_redir "tcp dport") counter return comment \"默认\""
				nft "add rule $NFTABLE_NAME $nft_prerouting_chain ip protocol tcp ether saddr != @$NFTSET_GAME_MAC ip saddr != @$NFTSET_GAME_IP $(factor $_cl_tcp_no_redir "tcp dport") counter return comment \"默认\""
				[ -z "${is_tproxy}" ] && {
					nft "add rule $NFTABLE_NAME KWL_TCP_FILTER ip protocol tcp meta iiftype != ether ip saddr != @$NFTSET_GAME_IP $(factor $_cl_tcp_no_redir "tcp dport") counter return comment \"默认\""
					nft "add rule $NFTABLE_NAME KWL_TCP_FILTER ip protocol tcp ether saddr != @$NFTSET_GAME_MAC ip saddr != @$NFTSET_GAME_IP $(factor $_cl_tcp_no_redir "tcp dport") counter return comment \"默认\""
				}
				nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto tcp meta iiftype != ether ip6 saddr != @$NFTSET_GAME_IP6 $(factor $_cl_tcp_no_redir "tcp dport") counter return comment \"默认\""
				nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto tcp ether saddr != @$NFTSET_GAME_MAC ip6 saddr != @$NFTSET_GAME_IP6 $(factor $_cl_tcp_no_redir "tcp dport") counter return comment \"默认\""
				echolog "     - ${msg}不代理 TCP 端口[${_cl_tcp_no_redir}]（游戏主机加速集合自动豁免）"
			else
				nft "add rule $NFTABLE_NAME $nft_prerouting_chain ip protocol tcp $(factor $_cl_tcp_no_redir "tcp dport") counter return comment \"默认\""
				[ -z "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME KWL_TCP_FILTER ip protocol tcp $(factor $_cl_tcp_no_redir "tcp dport") counter return comment \"默认\""
				nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto tcp $(factor $_cl_tcp_no_redir "tcp dport") counter return comment \"默认\""
				unset TCP_PROXY_MODE
				echolog "     - ${msg}不代理所有 TCP 端口"
			fi
		}

		[ "$_cl_udp_no_redir" != "disable" ] && {
			if ! has_1_65535 "$_cl_udp_no_redir"; then
				nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp meta iiftype != ether ip saddr != @$NFTSET_GAME_IP $(factor $_cl_udp_no_redir "udp dport") counter return comment \"默认\""
				nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp ether saddr != @$NFTSET_GAME_MAC ip saddr != @$NFTSET_GAME_IP $(factor $_cl_udp_no_redir "udp dport") counter return comment \"默认\""
				nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp meta iiftype != ether ip6 saddr != @$NFTSET_GAME_IP6 $(factor $_cl_udp_no_redir "udp dport") counter return comment \"默认\""
				nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp ether saddr != @$NFTSET_GAME_MAC ip6 saddr != @$NFTSET_GAME_IP6 $(factor $_cl_udp_no_redir "udp dport") counter return comment \"默认\""
				echolog "     - ${msg}不代理 UDP 端口[${_cl_udp_no_redir}]（游戏主机加速集合自动豁免）"
			elif [ -n "${UDP_PROXY_MODE}" ] && [ "${UDP_PROXY_MODE}" != "disable" ]; then
				nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp meta iiftype != ether ip saddr != @$NFTSET_GAME_IP counter return comment \"默认\""
				nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp ether saddr != @$NFTSET_GAME_MAC ip saddr != @$NFTSET_GAME_IP counter return comment \"默认\""
				nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp meta iiftype != ether ip6 saddr != @$NFTSET_GAME_IP6 counter return comment \"默认\""
				nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp ether saddr != @$NFTSET_GAME_MAC ip6 saddr != @$NFTSET_GAME_IP6 counter return comment \"默认\""
				_global_udp_only_game=1
				echolog "     - ${msg}全局常规设备不代理 UDP（仅游戏主机加速设备启用 1:65535 UDP）"
			else
				nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp $(factor $_cl_udp_no_redir "udp dport") counter return comment \"默认\""
				nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp $(factor $_cl_udp_no_redir "udp dport") counter return comment \"默认\""
				unset UDP_PROXY_MODE
				echolog "     - ${msg}不代理所有 UDP 端口"
			fi
		}

		local DNS_REDIRECT
		if [ "${DNS_COOP_ENABLE:-0}" != "1" ]; then
			[ "$(config_n_get @global[0] dns_redirect "1")" = "1" ] && DNS_REDIRECT=53
			if [ -n "$NODE" ] && { [ -n "${TCP_PROXY_MODE}" ] || [ -n "${UDP_PROXY_MODE}" ]; }; then
				[ -n "${DNS_REDIRECT_PORT}" ] && DNS_REDIRECT=${DNS_REDIRECT_PORT}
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
			nft "add rule $NFTABLE_NAME KWL_DNS ip daddr 100.100.100.100 meta l4proto { tcp, udp } th dport 53 counter return comment \"Tailscale MagicDNS\""
			nft "add rule $NFTABLE_NAME KWL_DNS ip6 daddr fd7a:115c:a1e0::53 meta l4proto { tcp, udp } th dport 53 counter return comment \"Tailscale MagicDNS6\""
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

			[ -n "${UDP_PROXY_MODE}" ] && [ "$UDP_REDIR_PORTS" != "disable" ] && [ "$GLOBAL_CORE_DROP_PORTS" != "1" ] && [ "$UDP_PROXY_DROP_PORTS" != "disable" ] && {
				[ "$PROXY_IPV6" = "1" ] && {
					nft "add chain $NFTABLE_NAME KWL_DROP_UDP_PORTS6"
					nft "flush chain $NFTABLE_NAME KWL_DROP_UDP_PORTS6"
					[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_DROP_UDP_PORTS6 ip6 daddr $FAKE_IP_6 counter reject comment \"默认\""
					[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "KWL_DROP_UDP_PORTS6" "ip6 daddr" "$NFTSET_BLACK6" "counter reject comment \"默认\""
					[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_DROP_UDP_PORTS6 ip6 daddr @$NFTSET_GFW6 counter reject comment \"默认\""
					[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "KWL_DROP_UDP_PORTS6" "ip6 daddr" "$NFTSET_SHUNT6" "counter reject comment \"默认\""
					[ "${CHN_LIST}" != "0" ] && nft_rule_dual "KWL_DROP_UDP_PORTS6" "ip6 daddr" "$NFTSET_CHN6" "$(get_jump_nft ${CHN_LIST} "counter reject") comment \"默认\""
					[ "${UDP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME KWL_DROP_UDP_PORTS6 counter reject comment \"默认\""
					nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp $(factor $UDP_REDIR_PORTS "udp dport") $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter jump KWL_DROP_UDP_PORTS6 comment \"默认\""
				}
				nft "add chain $NFTABLE_NAME KWL_DROP_UDP_PORTS"
				nft "flush chain $NFTABLE_NAME KWL_DROP_UDP_PORTS"
				[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_DROP_UDP_PORTS ip daddr $FAKE_IP counter reject comment \"默认\""
				[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "KWL_DROP_UDP_PORTS" "ip daddr" "$NFTSET_BLACK" "counter reject comment \"默认\""
				[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_DROP_UDP_PORTS ip daddr @$NFTSET_GFW counter reject comment \"默认\""
				[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "KWL_DROP_UDP_PORTS" "ip daddr" "$NFTSET_SHUNT" "counter reject comment \"默认\""
				[ "${CHN_LIST}" != "0" ] && nft_rule_dual "KWL_DROP_UDP_PORTS" "ip daddr" "$NFTSET_CHN" "$(get_jump_nft ${CHN_LIST} "counter reject") comment \"默认\""
				[ "${UDP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME KWL_DROP_UDP_PORTS counter reject comment \"默认\""
				nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp $(factor $UDP_REDIR_PORTS "udp dport") $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter jump KWL_DROP_UDP_PORTS comment \"默认\""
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
				if [ "${TCP_PROXY_MODE}" != "disable" ]; then
					nft "add chain $NFTABLE_NAME KWL_GAME_TCP" 2>/dev/null
					nft "flush chain $NFTABLE_NAME KWL_GAME_TCP" 2>/dev/null
					nft "add rule $NFTABLE_NAME KWL_GAME_TCP ip protocol tcp tcp dport 53 counter return"
					if [ "${SIMPLE_KERNEL_BYPASS}" != "1" ]; then
						[ "${USE_DIRECT_LIST}" = "1" ] && nft_rule_dual "KWL_GAME_TCP" "ip protocol tcp ip daddr" "$NFTSET_WHITE" "counter return"
						if [ "${CHN_LIST}" = "direct" ]; then
							if [ "$_cap_sup" = "1" ]; then
								set_cache_var "CAPTURE_HAS_CHN4" "1"
								nft "add chain $NFTABLE_NAME KWL_BYPASS_CHN" 2>/dev/null
								nft "add rule $NFTABLE_NAME KWL_GAME_TCP ip protocol tcp counter jump KWL_BYPASS_CHN"
							else
								nft_rule_dual "KWL_GAME_TCP" "ip protocol tcp ip daddr" "$NFTSET_CHN" "$(get_jump_nft direct "${nft_j}")"
							fi
						fi
					fi
					nft "add rule $NFTABLE_NAME KWL_GAME_TCP ip protocol tcp ${nft_j} comment \"游戏主机满端口\""
					nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp ether saddr @$NFTSET_GAME_MAC counter jump KWL_GAME_TCP comment \"游戏主机满端口\""
					nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp ip saddr @$NFTSET_GAME_IP counter jump KWL_GAME_TCP comment \"游戏主机满端口\""
				fi
				[ "${TCP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp $(factor $_def_all_ports "tcp dport") ${nft_j} comment \"默认\""
				[ -n "${is_tproxy}" ] && nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp $(REDIRECT $REDIR_PORT TPROXY4) comment \"默认\""
				nft "add rule $NFTABLE_NAME $nft_chain ip protocol tcp counter return comment \"默认\""

				[ "$PROXY_IPV6" = "1" ] && {
					if [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
						if [ "$_cap_sup" = "1" ]; then
							set_cache_var "CAPTURE_HAS_WHITE6" "1"
							nft "add chain $NFTABLE_NAME KWL_BYPASS_WHITE6" 2>/dev/null
							nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto tcp counter jump KWL_BYPASS_WHITE6 comment \"默认\""
						else
							nft_rule_dual "KWL_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_WHITE6" "counter return comment \"默认\""
						fi
						nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto tcp ip6 daddr $FAKE_IP_6 counter jump KWL_RULE comment \"默认\""
						nft_rule_dual "KWL_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_BLACK6" "counter jump KWL_RULE comment \"默认\""
						nft_rule_dual "KWL_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_SHUNT6" "counter jump KWL_RULE comment \"默认\""
						if [ "$_cap_sup" = "1" ]; then
							set_cache_var "CAPTURE_HAS_CHN6" "1"
							nft "add chain $NFTABLE_NAME KWL_BYPASS_CHN6" 2>/dev/null
							nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto tcp counter jump KWL_BYPASS_CHN6 comment \"默认\""
						else
							nft_rule_dual "KWL_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_CHN6" "$(get_jump_nft direct "counter jump KWL_RULE") comment \"默认\""
						fi
					else
						[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto tcp ip6 daddr $FAKE_IP_6 counter jump KWL_RULE comment \"默认\""
						[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "KWL_MANGLE_V6" "meta l4proto tcp $(factor $_def_set_ports "tcp dport") ip6 daddr" "$NFTSET_BLACK6" "counter jump KWL_RULE comment \"默认\""
						[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto tcp $(factor $_def_set_ports "tcp dport") ip6 daddr @$NFTSET_GFW6 counter jump KWL_RULE comment \"默认\""
						[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "KWL_MANGLE_V6" "meta l4proto tcp $(factor $_def_set_ports "tcp dport") ip6 daddr" "$NFTSET_SHUNT6" "counter jump KWL_RULE comment \"默认\""
						if [ "${CHN_LIST}" = "direct" ] && [ "$_cap_sup" = "1" ]; then
							set_cache_var "CAPTURE_HAS_CHN6" "1"
							nft "add chain $NFTABLE_NAME KWL_BYPASS_CHN6" 2>/dev/null
							nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto tcp $(factor $_def_set_ports "tcp dport") counter jump KWL_BYPASS_CHN6 comment \"默认\""
						elif [ "${CHN_LIST}" != "0" ]; then
							nft_rule_dual "KWL_MANGLE_V6" "meta l4proto tcp $(factor $_def_set_ports "tcp dport") ip6 daddr" "$NFTSET_CHN6" "$(get_jump_nft ${CHN_LIST} "counter jump KWL_RULE") comment \"默认\""
						fi
					fi
					if [ "${TCP_PROXY_MODE}" != "disable" ]; then
						nft "add chain $NFTABLE_NAME KWL_GAME_TCP6" 2>/dev/null
						nft "flush chain $NFTABLE_NAME KWL_GAME_TCP6" 2>/dev/null
						nft "add rule $NFTABLE_NAME KWL_GAME_TCP6 meta l4proto tcp tcp dport 53 counter return"
						if [ "${SIMPLE_KERNEL_BYPASS}" != "1" ] && [ "${CHN_LIST}" = "direct" ]; then
							if [ "$_cap_sup" = "1" ]; then
								set_cache_var "CAPTURE_HAS_CHN6" "1"
								nft "add chain $NFTABLE_NAME KWL_BYPASS_CHN6" 2>/dev/null
								nft "add rule $NFTABLE_NAME KWL_GAME_TCP6 meta l4proto tcp counter jump KWL_BYPASS_CHN6"
							else
								nft_rule_dual "KWL_GAME_TCP6" "meta l4proto tcp ip6 daddr" "$NFTSET_CHN6" "$(get_jump_nft direct "counter jump KWL_RULE")"
							fi
						fi
						nft "add rule $NFTABLE_NAME KWL_GAME_TCP6 meta l4proto tcp counter jump KWL_RULE comment \"游戏主机满端口\""
						nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto tcp ether saddr @$NFTSET_GAME_MAC counter jump KWL_GAME_TCP6 comment \"游戏主机满端口\""
						nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto tcp ip6 saddr @$NFTSET_GAME_IP6 counter jump KWL_GAME_TCP6 comment \"游戏主机满端口\""
					fi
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
				[ "$webrtc_guard_active" = "1" ] && [ "${UDP_PROXY_MODE}" = "disable" ] && \
					nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp udp dport { 3478, 5349, 19302-19309 } counter reject comment \"默认\""
				if [ "${UDP_PROXY_MODE}" != "disable" ]; then
					nft "add chain $NFTABLE_NAME KWL_GAME_UDP" 2>/dev/null
					nft "flush chain $NFTABLE_NAME KWL_GAME_UDP" 2>/dev/null
					nft "add rule $NFTABLE_NAME KWL_GAME_UDP ip protocol udp udp dport { 53, 123 } counter return"
					if [ "${SIMPLE_KERNEL_BYPASS}" != "1" ] && [ "${CHN_LIST}" = "direct" ]; then
						if [ "$_cap_sup" = "1" ]; then
							set_cache_var "CAPTURE_HAS_CHN4" "1"
							nft "add chain $NFTABLE_NAME KWL_BYPASS_CHN" 2>/dev/null
							nft "add rule $NFTABLE_NAME KWL_GAME_UDP ip protocol udp counter jump KWL_BYPASS_CHN"
						else
							nft_rule_dual "KWL_GAME_UDP" "ip protocol udp ip daddr" "$NFTSET_CHN" "$(get_jump_nft direct "counter jump KWL_RULE")"
						fi
					fi
					nft "add rule $NFTABLE_NAME KWL_GAME_UDP ip protocol udp counter jump KWL_RULE comment \"游戏主机满端口\""
					nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp ether saddr @$NFTSET_GAME_MAC counter jump KWL_GAME_UDP comment \"游戏主机满端口\""
					nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp ip saddr @$NFTSET_GAME_IP counter jump KWL_GAME_UDP comment \"游戏主机满端口\""
				fi
				[ "${UDP_PROXY_MODE}" != "disable" ] && [ "$_global_udp_only_game" != "1" ] && nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp $(factor $UDP_REDIR_PORTS "udp dport") counter jump KWL_RULE comment \"默认\""
				nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp $(REDIRECT $REDIR_PORT TPROXY4 UDP) comment \"默认\""
				nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp counter return comment \"默认\""

				[ "$PROXY_IPV6" = "1" ] && {
					if [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
						if [ "$_cap_sup" = "1" ]; then
							set_cache_var "CAPTURE_HAS_WHITE6" "1"
							nft "add chain $NFTABLE_NAME KWL_BYPASS_WHITE6" 2>/dev/null
							nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp counter jump KWL_BYPASS_WHITE6 comment \"默认\""
						else
							nft_rule_dual "KWL_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_WHITE6" "counter return comment \"默认\""
						fi
						nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp ip6 daddr $FAKE_IP_6 counter jump KWL_RULE comment \"默认\""
						nft_rule_dual "KWL_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_BLACK6" "counter jump KWL_RULE comment \"默认\""
						nft_rule_dual "KWL_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_SHUNT6" "counter jump KWL_RULE comment \"默认\""
						if [ "$_cap_sup" = "1" ]; then
							set_cache_var "CAPTURE_HAS_CHN6" "1"
							nft "add chain $NFTABLE_NAME KWL_BYPASS_CHN6" 2>/dev/null
							nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp counter jump KWL_BYPASS_CHN6 comment \"默认\""
						else
							nft_rule_dual "KWL_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_CHN6" "$(get_jump_nft direct "counter jump KWL_RULE") comment \"默认\""
						fi
					else
						[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp ip6 daddr $FAKE_IP_6 counter jump KWL_RULE comment \"默认\""
						[ "${USE_PROXY_LIST}" = "1" ] && [ "$_global_udp_only_game" != "1" ] && nft_rule_dual "KWL_MANGLE_V6" "meta l4proto udp $(factor $UDP_REDIR_PORTS "udp dport") ip6 daddr" "$NFTSET_BLACK6" "counter jump KWL_RULE comment \"默认\""
						[ "${USE_GFW_LIST}" = "1" ] && [ "$_global_udp_only_game" != "1" ] && nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp $(factor $UDP_REDIR_PORTS "udp dport") ip6 daddr @$NFTSET_GFW6 counter jump KWL_RULE comment \"默认\""
						[ "${USE_SHUNT_NODE}" = "1" ] && [ "$_global_udp_only_game" != "1" ] && nft_rule_dual "KWL_MANGLE_V6" "meta l4proto udp $(factor $UDP_REDIR_PORTS "udp dport") ip6 daddr" "$NFTSET_SHUNT6" "counter jump KWL_RULE comment \"默认\""
						if [ "$_global_udp_only_game" != "1" ]; then
							if [ "${CHN_LIST}" = "direct" ] && [ "$_cap_sup" = "1" ]; then
								set_cache_var "CAPTURE_HAS_CHN6" "1"
								nft "add chain $NFTABLE_NAME KWL_BYPASS_CHN6" 2>/dev/null
								nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp $(factor $UDP_REDIR_PORTS "udp dport") counter jump KWL_BYPASS_CHN6 comment \"默认\""
							elif [ "${CHN_LIST}" != "0" ]; then
								nft_rule_dual "KWL_MANGLE_V6" "meta l4proto udp $(factor $UDP_REDIR_PORTS "udp dport") ip6 daddr" "$NFTSET_CHN6" "$(get_jump_nft ${CHN_LIST} "counter jump KWL_RULE") comment \"默认\""
							fi
						fi
					fi
					if [ "${UDP_PROXY_MODE}" != "disable" ]; then
						nft "add chain $NFTABLE_NAME KWL_GAME_UDP6" 2>/dev/null
						nft "flush chain $NFTABLE_NAME KWL_GAME_UDP6" 2>/dev/null
						nft "add rule $NFTABLE_NAME KWL_GAME_UDP6 meta l4proto udp udp dport { 53, 123 } counter return"
						if [ "${SIMPLE_KERNEL_BYPASS}" != "1" ] && [ "${CHN_LIST}" = "direct" ]; then
							if [ "$_cap_sup" = "1" ]; then
								set_cache_var "CAPTURE_HAS_CHN6" "1"
								nft "add chain $NFTABLE_NAME KWL_BYPASS_CHN6" 2>/dev/null
								nft "add rule $NFTABLE_NAME KWL_GAME_UDP6 meta l4proto udp counter jump KWL_BYPASS_CHN6"
							else
								nft_rule_dual "KWL_GAME_UDP6" "meta l4proto udp ip6 daddr" "$NFTSET_CHN6" "$(get_jump_nft direct "counter jump KWL_RULE")"
							fi
						fi
						nft "add rule $NFTABLE_NAME KWL_GAME_UDP6 meta l4proto udp counter jump KWL_RULE comment \"游戏主机满端口\""
						nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp ether saddr @$NFTSET_GAME_MAC counter jump KWL_GAME_UDP6 comment \"游戏主机满端口\""
						nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp ip6 saddr @$NFTSET_GAME_IP6 counter jump KWL_GAME_UDP6 comment \"游戏主机满端口\""
					fi
					[ "${UDP_PROXY_MODE}" != "disable" ] && [ "$_global_udp_only_game" != "1" ] && nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp $(factor $UDP_REDIR_PORTS "udp dport") counter jump KWL_RULE comment \"默认\""
					nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp $(REDIRECT $REDIR_PORT TPROXY6 UDP) comment \"默认\""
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
	local vps_addrs=$(uci -q show $CONFIG 2>/dev/null | grep -E "(\.address=|\.download_address=|\.override_address=)" | cut -d "'" -f 2 | sed 's/^\[//; s/\]$//' | grep -Ev "$EXCLUDE_VPSIP")
	local ipv4_addrs=$(echo "$vps_addrs" | grep -E "^(${IPv4_REGEX})$")
	[ -n "$ipv4_addrs" ] && {
		echo "$ipv4_addrs" | insert_nftset $NFTSET_VPS
		echolog "  - [$?]加入所有IPv4节点服务器IP到nftset[$NFTSET_VPS]直连完成"
	}
	local ipv6_addrs=$(echo "$vps_addrs" | grep -E "^(${IPv6_REGEX})$")
	[ -n "$ipv6_addrs" ] && {
		echo "$ipv6_addrs" | insert_nftset $NFTSET_VPS6
		echolog "  - [$?]加入所有IPv6节点服务器IP到nftset[$NFTSET_VPS6]直连完成"
	}
}

filter_server_port() {
	local address="${1#[}"
	address="${address%]}"
	local port=$(echo "$2" | tr ':' '-' | tr -d ' ')
	local stream=$(echo "$3" | tr 'A-Z' 'a-z')
	local _is_tproxy="$4"
	local _ip_type _port_expr _ver _resolved _target_chain
	local _base_chain="KWL_OUTPUT_NAT"
	[ "$stream" = "udp" ] && _is_tproxy="TPROXY"
	[ -n "$_is_tproxy" ] && _base_chain="KWL_OUTPUT_MANGLE"
	case "$port" in
		*,*) _port_expr="{ $port }" ;;
		*)   _port_expr="$port" ;;
	esac
	for _ver in 4 6; do
		if [ "$_ver" = "4" ]; then
			case "$address" in *:*) continue ;; esac
			if echo "$address" | grep -Eq "^(${IPv4_REGEX})$"; then
				_resolved="$address"
			else
				_resolved=$(get_host_ip "ipv4" "$address")
			fi
			[ -n "$_resolved" ] || continue
			_ip_type="ip"
			_target_chain="$_base_chain"
		else
			echo "$address" | grep -Eq "^(${IPv4_REGEX})$" && continue
			if echo "$address" | grep -Eq "^(${IPv6_REGEX})$"; then
				_resolved="$address"
			else
				_resolved=$(get_host_ip "ipv6" "$address")
			fi
			[ -n "$_resolved" ] || continue
			_ip_type="ip6"
			_target_chain="KWL_OUTPUT_MANGLE_V6"
		fi
		nft list chain "$NFTABLE_NAME" "$_target_chain" 2>/dev/null | grep -qF "comment \"${_resolved}:${port}:${stream}\"" || \
		nft "insert rule $NFTABLE_NAME $_target_chain meta l4proto $stream $_ip_type daddr $_resolved $stream dport $_port_expr counter return comment \"${_resolved}:${port}:${stream}\"" 2>/dev/null
		if [ "$_target_chain" = "KWL_OUTPUT_NAT" ] && nft list chain "$NFTABLE_NAME" "KWL_OUTPUT_TCP_FILTER" >/dev/null 2>&1; then
			nft list chain "$NFTABLE_NAME" "KWL_OUTPUT_TCP_FILTER" 2>/dev/null | grep -qF "comment \"${_resolved}:${port}:${stream}\"" || \
			nft "insert rule $NFTABLE_NAME KWL_OUTPUT_TCP_FILTER meta l4proto $stream $_ip_type daddr $_resolved $stream dport $_port_expr counter return comment \"${_resolved}:${port}:${stream}\"" 2>/dev/null
		fi
	done
}

filter_node() {
	local node="$1" stream="$2" _is_tproxy="$3"
	[ -z "$node" ] && return 1
	local address=$(config_n_get "$node" address)
	local port=$(config_n_get "$node" port)
	local hop=$(config_n_get "$node" hysteria2_hop)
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

clean_legacy_init_mwan3() {
	if [ -s "/etc/init.d/mwan3" ] && grep -q "${CONFIG}" /etc/init.d/mwan3 2>/dev/null; then
		sed -i "/${CONFIG}/d" /etc/init.d/mwan3 >/dev/null 2>&1
	fi
}

del_script_mwan3() {
	clean_legacy_init_mwan3
	mwan3_stop
}

add_script_mwan3() {
	clean_legacy_init_mwan3
	if [ -f "/etc/mwan3.user" ] || [ -s "/etc/init.d/mwan3" ] || [ -f "/etc/config/mwan3" ]; then
		local _mw_hook="[ -d \"/tmp/etc/${CONFIG}\" ] && /usr/share/${CONFIG}/nftables.sh mwan3_start >/dev/null 2>&1"
		if [ ! -f "/etc/mwan3.user" ]; then
			printf '#!/bin/sh\n%s\n' "$_mw_hook" > /etc/mwan3.user 2>/dev/null
		elif ! grep -q "/usr/share/${CONFIG}/nftables.sh" /etc/mwan3.user 2>/dev/null; then
			printf '\n%s\n' "$_mw_hook" >> /etc/mwan3.user 2>/dev/null
		fi
	fi
}

mwan3_stop() {
	nft list chain ip mangle mwan3_hook >/dev/null 2>&1 || return 0
	local handles=$(nft -a list chain ip mangle mwan3_hook 2>/dev/null | grep -E "${FWMARK}|${TUN_FWMARK}|0x4b005731|0x4b005732" | awk -F '# handle ' '{print$2}')
	for handle in $handles; do
		nft delete rule ip mangle mwan3_hook handle ${handle} 2>/dev/null
	done
}

mwan3_start() {
	nft list table "$NFTABLE_NAME" >/dev/null 2>&1 || return 0
	nft list chain ip mangle mwan3_hook >/dev/null 2>&1 || return 0
	mwan3_stop
	nft insert rule ip mangle mwan3_hook ct mark and ${FWMARK_MASK} == ${TUN_FWMARK} counter return >/dev/null 2>&1
	nft insert rule ip mangle mwan3_hook ct mark and ${FWMARK_MASK} == ${FWMARK} counter return >/dev/null 2>&1 || \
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
		insert_rule_before "inet fw4" "forward" "flow add" "meta mark and ${FWMARK_MASK} == ${FWMARK} counter accept comment \"KWL_FLOW_BYPASS\"" 2>/dev/null
		insert_rule_before "inet fw4" "forward" "flow add" "ct mark and ${FWMARK_MASK} == ${FWMARK} counter accept comment \"KWL_FLOW_BYPASS\"" 2>/dev/null
		if [ -n "$(get_cache_var "ACTIVE_TUN_MODE")" ]; then
			insert_rule_before "inet fw4" "forward" "flow add" "meta mark and ${FWMARK_MASK} == ${TUN_FWMARK} counter accept comment \"KWL_FLOW_BYPASS\"" 2>/dev/null
			insert_rule_before "inet fw4" "forward" "flow add" "ct mark and ${FWMARK_MASK} == ${TUN_FWMARK} counter accept comment \"KWL_FLOW_BYPASS\"" 2>/dev/null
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
			local _ecs24=$(get_public_wan_ecs24)
			[ -n "$_ecs24" ] && set_cache_var "ACTIVE_DIRECT_ECS24" "$_ecs24"
		}
		local _old_ip4
		for _old_ip4 in $(sync_wan_ip_cache_and_conntrack ip4 "$WAN_IP"); do
			nft delete element $NFTABLE_NAME $NFTSET_WAN "{ $_old_ip4 }" 2>/dev/null
		done

		local WAN6_IP=$(get_wan_ips ip6)
		[ -n "${WAN6_IP}" ] && {
			echo "$WAN6_IP" | insert_nftset $NFTSET_WAN6
			[ "$log" = "log" ] && {
				local wan6_ip
				for wan6_ip in $WAN6_IP; do
					echolog "  - [$?]加入WAN IPv6到nftset[$NFTSET_WAN6]：${wan6_ip}"
				done
			}
		}
		local _old_ip6
		for _old_ip6 in $(sync_wan_ip_cache_and_conntrack ip6 "$WAN6_IP"); do
			nft delete element $NFTABLE_NAME $NFTSET_WAN6 "{ $_old_ip6 }" 2>/dev/null
		done
	) 9>"${LOCK_PATH}/${CONFIG}_update_wan_sets.lock"
}

update_lan_sets() {
	[ -z "$(command -v get_lan_devices)" ] && . "$UTILS_PATH"
	nft list set $NFTABLE_NAME "$NFTSET_LAN" >/dev/null 2>&1 || return 0

	(
		flock -x 9 || exit 1

		nft "flush set $NFTABLE_NAME $NFTSET_LOCAL" 2>/dev/null || true
		nft "flush set $NFTABLE_NAME $NFTSET_LOCAL6" 2>/dev/null || true
		get_local_ips ip4 | insert_nftset "$NFTSET_LOCAL"
		get_local_ips ip6 | insert_nftset "$NFTSET_LOCAL6"

		local devices=$(get_lan_devices)
		nft "flush set $NFTABLE_NAME $NFTSET_LAN" 2>/dev/null || true
		{ gen_lanlist; [ -n "$devices" ] && get_lan_cidrs 4 $devices; } | insert_nftset "$NFTSET_LAN"
		nft "flush set $NFTABLE_NAME $NFTSET_LAN6" 2>/dev/null || true
		{ gen_lanlist_6; [ -n "$devices" ] && get_lan_cidrs 6 $devices; } | insert_nftset "$NFTSET_LAN6"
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
	local _nft_rh=0
	is_returnhome_mode && _nft_rh=1
	local v6_guard_active=0
	[ "$PROXY_IPV6" != "1" ] && [ "${IPV6_LEAK_GUARD:-1}" = "1" ] && [ "$_nft_rh" != "1" ] && v6_guard_active=1
	local webrtc_guard_active=0
	[ "${WEBRTC_LEAK_GUARD:-1}" = "1" ] && [ "$_nft_rh" != "1" ] && webrtc_guard_active=1

	gen_nftset $NFTSET_CHN ipv4_addr "2d"
	if [ -f $RULES_PATH/chnroute.nft ] && [ -s $RULES_PATH/chnroute.nft ] && [ $(awk 'END{print NR}' $RULES_PATH/chnroute.nft) -ge 8 ] && nft -f $RULES_PATH/chnroute.nft 2>/dev/null; then
		:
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
	gen_nftset $NFTSET_CHN6_STATIC ipv6_addr 0
	if [ "$PROXY_IPV6" = "1" ] || [ "$v6_guard_active" = "1" ]; then
		if [ -f $RULES_PATH/chnroute6.nft ] && [ -s $RULES_PATH/chnroute6.nft ] && [ $(awk 'END{print NR}' $RULES_PATH/chnroute6.nft) -ge 8 ] && nft -f $RULES_PATH/chnroute6.nft 2>/dev/null; then
			:
		else
			cat $RULES_PATH/chnroute6 | tr -s '\n' | sed 's/#.*//' | insert_nftset $NFTSET_CHN6_STATIC
		fi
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
		filter_stock_user_ip_rules block_ip "$_nft_rh" | grep -E "$IPv4_REGEX" | insert_nftset $NFTSET_BLOCK_STATIC
		filter_stock_user_ip_rules block_ip "$_nft_rh" | grep -E "$IPv6_REGEX" | insert_nftset $NFTSET_BLOCK6_STATIC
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
		local isp_dns_status=$?
		for ispip in $ISP_DNS; do
			echolog "    - [$isp_dns_status]追加ISP IPv4 DNS到nftset[$NFTSET_VPS]：${ispip}"
		done
	}

	[ -n "$ISP_DNS6" ] && {
		#echolog "处理 ISP IPv6 DNS 例外..."
		echo "$ISP_DNS6" | insert_nftset $NFTSET_VPS6
		local isp_dns_status=$?
		for ispip6 in $ISP_DNS6; do
			echolog "    - [$isp_dns_status]追加ISP IPv6 DNS到nftset[$NFTSET_VPS6]：${ispip6}"
		done
	}

	# 同步写入所有字面量节点IP（纯内存正则无DNS阻塞），防止首包与快照竞争
	[ "$bypass_node" != "0" ] && filter_vpsip >/dev/null 2>&1

	if [ "${TCP_PROXY_WAY}" = "redirect" ]; then
		unset is_tproxy
		nft_prerouting_chain="KWL_NAT"
		nft_output_chain="KWL_OUTPUT_NAT"
	elif [ "${TCP_PROXY_WAY}" = "tproxy" ]; then
		is_tproxy="TPROXY"
		nft_prerouting_chain="KWL_MANGLE"
		nft_output_chain="KWL_OUTPUT_MANGLE"
	fi

	local BYPASS_DSCP="$(config_n_get @global_forwarding[0] bypass_dscp "")"
	local BYPASS_FWMARK="$(config_n_get @global_forwarding[0] bypass_fwmark "")"
	local _fip_active=0
	local _nft_eff_fakedns="$(config_n_get @global[0] remote_fakedns "")"
	[ -z "$_nft_eff_fakedns" ] && [ -n "$NODE" ] && _nft_eff_fakedns="$(config_n_get $NODE fakedns 0)"
	if [ "${USE_FAKEDNS}" = "1" ]; then
		_fip_active=1
	elif [ "${SIMPLE_KERNEL_BYPASS}" = "1" ] && [ "$_nft_eff_fakedns" = "1" ]; then
		_fip_active=1
	fi

	nft "add chain $NFTABLE_NAME KWL_DIVERT"
	nft "flush chain $NFTABLE_NAME KWL_DIVERT"
	# Only TCP, UDP Invalid.
	nft "add rule $NFTABLE_NAME KWL_DIVERT meta l4proto tcp socket transparent 1 meta mark set meta mark and ${FWMARK_PRESERVE} or ${FWMARK} counter accept"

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
	elif [ "$(config_n_get @global[0] dns_redirect "1")" = "0" ]; then
		#Only hijack when dest address is local IP
		nft "insert rule $NFTABLE_NAME dstnat ip saddr @${NFTSET_LAN} ip daddr @${NFTSET_LOCAL} jump KWL_DNS"
		nft "insert rule $NFTABLE_NAME dstnat ip6 saddr @${NFTSET_LAN6} ip6 daddr @${NFTSET_LOCAL6} jump KWL_DNS"
	else
		nft "insert rule $NFTABLE_NAME dstnat ip saddr @${NFTSET_LAN} jump KWL_DNS"
		nft "insert rule $NFTABLE_NAME dstnat ip6 saddr @${NFTSET_LAN6} jump KWL_DNS"
	fi

	# for ipv4 ipv6 tproxy mark (bitmask-orthogonal to mwan3 0x0000ff00 & Tailscale 0x00ff0000)
	nft "add chain $NFTABLE_NAME KWL_RULE"
	nft "flush chain $NFTABLE_NAME KWL_RULE"
	nft "add rule $NFTABLE_NAME KWL_RULE ct mark and ${FWMARK_MASK} == ${FWMARK} counter meta mark set meta mark and ${FWMARK_PRESERVE} or ${FWMARK} return"
	nft "add rule $NFTABLE_NAME KWL_RULE meta mark and ${FWMARK_MASK} == ${FWMARK} counter return"
	nft "add rule $NFTABLE_NAME KWL_RULE tcp flags & (fin|syn|rst|ack) == syn counter meta mark set meta mark and ${FWMARK_PRESERVE} or ${FWMARK}"
	nft "add rule $NFTABLE_NAME KWL_RULE meta l4proto udp ct state { new, related } counter meta mark set meta mark and ${FWMARK_PRESERVE} or ${FWMARK}"
	nft "add rule $NFTABLE_NAME KWL_RULE meta mark and ${FWMARK_MASK} == ${FWMARK} counter ct mark set ct mark and ${FWMARK_PRESERVE} or ${FWMARK}"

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
	emit_dscp_fwmark_bypass "KWL_MANGLE" "ip" "$_fip_active"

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
	emit_dscp_fwmark_bypass "KWL_OUTPUT_MANGLE" "ip" "$_fip_active"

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
		emit_dscp_fwmark_bypass "KWL_TCP_FILTER" "ip" "$_fip_active"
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
		emit_dscp_fwmark_bypass "KWL_NAT" "ip" "$_fip_active"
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
		emit_dscp_fwmark_bypass "KWL_OUTPUT_TCP_FILTER" "ip" "$_fip_active"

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
		emit_dscp_fwmark_bypass "KWL_OUTPUT_NAT" "ip" "$_fip_active"
	}

	#ipv4 wan_ip
	[ -z "${is_tproxy}" ] && {
		nft "add rule $NFTABLE_NAME KWL_TCP_FILTER ip daddr @$NFTSET_WAN counter return comment \"WAN_IP_RETURN\""
		nft "add rule $NFTABLE_NAME KWL_NAT ip daddr @$NFTSET_WAN counter return comment \"WAN_IP_RETURN\""
	}
	nft "add rule $NFTABLE_NAME KWL_MANGLE ip daddr @$NFTSET_WAN counter return comment \"WAN_IP_RETURN\""

	ip rule del fwmark ${FWMARK}/${FWMARK_MASK} table 998 2>/dev/null || true
	ip rule add fwmark ${FWMARK}/${FWMARK_MASK} table 998 priority 998
	ip route replace local 0.0.0.0/0 dev lo table 998 2>/dev/null || ip route add local 0.0.0.0/0 dev lo table 998 2>/dev/null || true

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
	emit_dscp_fwmark_bypass "KWL_MANGLE_V6" "ip6" "$_fip_active"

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
	emit_dscp_fwmark_bypass "KWL_OUTPUT_MANGLE_V6" "ip6" "$_fip_active"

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

		ip -6 rule del fwmark ${FWMARK}/${FWMARK_MASK} table 998 2>/dev/null || true
		ip -6 rule add fwmark ${FWMARK}/${FWMARK_MASK} table 998 priority 998
		ip -6 route replace local ::/0 dev lo table 998 2>/dev/null || ip -6 route add local ::/0 dev lo table 998 2>/dev/null || true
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
				nft "add rule $NFTABLE_NAME KWL_OUTPUT_DNS ip daddr 100.100.100.100 meta l4proto { tcp, udp } th dport 53 counter return comment \"Tailscale MagicDNS\""
				nft "add rule $NFTABLE_NAME KWL_OUTPUT_DNS ip6 daddr fd7a:115c:a1e0::53 meta l4proto { tcp, udp } th dport 53 counter return comment \"Tailscale MagicDNS6\""
				nft "add rule $NFTABLE_NAME KWL_OUTPUT_DNS meta l4proto udp udp dport 53 counter redirect to :$DNS_REDIRECT_PORT"
				nft "add rule $NFTABLE_NAME KWL_OUTPUT_DNS meta l4proto tcp tcp dport 53 counter redirect to :$DNS_REDIRECT_PORT"
				nft "add rule $NFTABLE_NAME nat_output meta l4proto { tcp, udp } th dport 53 jump KWL_OUTPUT_DNS comment \"KWL_DNS\""
			}
		fi

		[ -n "${LOCALHOST_UDP_PROXY_MODE}" ] && [ "$UDP_REDIR_PORTS" != "disable" ] && [ "$GLOBAL_CORE_DROP_PORTS" != "1" ] && [ "$UDP_PROXY_DROP_PORTS" != "disable" ] && {
			[ "$PROXY_IPV6" = "1" ] && {
				[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto udp ip6 daddr $FAKE_IP_6 $(factor $UDP_REDIR_PORTS "udp dport") $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject"
				[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_BLACK6" "$(factor $UDP_REDIR_PORTS "udp dport") $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject"
				[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto udp ip6 daddr @$NFTSET_GFW6 $(factor $UDP_REDIR_PORTS "udp dport") $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject"
				[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_SHUNT6" "$(factor $UDP_REDIR_PORTS "udp dport") $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject"
				[ "${CHN_LIST}" != "0" ] && nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_CHN6" "$(factor $UDP_REDIR_PORTS "udp dport") $(factor $UDP_PROXY_DROP_PORTS "udp dport") $(get_jump_nft ${CHN_LIST} "counter reject")"
				[ "${LOCALHOST_UDP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto udp $(factor $UDP_REDIR_PORTS "udp dport") $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject"
			}
			[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE ip protocol udp ip daddr $FAKE_IP $(factor $UDP_REDIR_PORTS "udp dport") $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject"
			[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "KWL_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_BLACK" "$(factor $UDP_REDIR_PORTS "udp dport") $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject"
			[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE ip protocol udp ip daddr @$NFTSET_GFW $(factor $UDP_REDIR_PORTS "udp dport") $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject"
			[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "KWL_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_SHUNT" "$(factor $UDP_REDIR_PORTS "udp dport") $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject"
			[ "${CHN_LIST}" != "0" ] && nft_rule_dual "KWL_OUTPUT_MANGLE" "ip protocol udp ip daddr" "$NFTSET_CHN" "$(factor $UDP_REDIR_PORTS "udp dport") $(factor $UDP_PROXY_DROP_PORTS "udp dport") $(get_jump_nft ${CHN_LIST} "counter reject")"
			[ "${LOCALHOST_UDP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE ip protocol udp $(factor $UDP_REDIR_PORTS "udp dport") $(factor $UDP_PROXY_DROP_PORTS "udp dport") counter reject"
			echolog "  - ${msg}屏蔽代理 UDP 端口[${UDP_PROXY_DROP_PORTS}]"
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
					if [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
						nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_BLOCK6" "counter reject"
						nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_WHITE6" "counter return"
						nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto tcp ip6 daddr $FAKE_IP_6 counter jump KWL_RULE"
						nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_BLACK6" "counter jump KWL_RULE"
						nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_SHUNT6" "counter jump KWL_RULE"
						nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_CHN6" "$(get_jump_nft direct "counter jump KWL_RULE")"
					else
						[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto tcp ip6 daddr $FAKE_IP_6 counter jump KWL_RULE"
						[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_BLACK6" "$(factor $_lo_set_ports "tcp dport") counter jump KWL_RULE"
						[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto tcp ip6 daddr @$NFTSET_GFW6 $(factor $_lo_set_ports "tcp dport") counter jump KWL_RULE"
						[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_SHUNT6" "$(factor $_lo_set_ports "tcp dport") counter jump KWL_RULE"
						[ "${CHN_LIST}" != "0" ] && nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto tcp ip6 daddr" "$NFTSET_CHN6" "$(factor $_lo_set_ports "tcp dport") $(get_jump_nft ${CHN_LIST} "counter jump KWL_RULE")"
					fi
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
					nft "insert rule $NFTABLE_NAME KWL_MANGLE ip protocol udp iif lo ip daddr ${2} $(REDIRECT $REDIR_PORT TPROXY4 UDP) comment \"本机\""
					echolog "  - [$?]将上游 DNS 服务器 ${2}:${3} 加入到路由器自身代理的 UDP 转发链"
				else
					nft "get element $NFTABLE_NAME $NFTSET_LAN6 {${2}}" >/dev/null 2>&1
					[ $? = 0 ] && {
						echolog "  - 上游 DNS 服务器 ${2} 已在直接访问的列表中，不强制向 UDP 代理转发对该服务器 UDP/${3} 端口的访问"
						return 0
					}
					nft "insert rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto udp ip6 daddr ${2} udp dport ${3} counter jump KWL_RULE"
					nft "insert rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp iif lo ip6 daddr ${2} $(REDIRECT $REDIR_PORT TPROXY6 UDP) comment \"本机\""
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
				nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp iif lo $(REDIRECT $REDIR_PORT TPROXY4 UDP) comment \"本机\""
			}
			nft "add rule $NFTABLE_NAME KWL_MANGLE ip protocol udp iif lo counter return comment \"本机\""
			nft "add rule $NFTABLE_NAME mangle_output ip protocol udp counter jump KWL_OUTPUT_MANGLE comment \"KWL_OUTPUT_MANGLE\""

			[ "$PROXY_IPV6" = "1" ] && {
				[ -n "${LOCALHOST_UDP_PROXY_MODE}" ] && {
					if [ "${SIMPLE_KERNEL_BYPASS}" = "1" ]; then
						nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_BLOCK6" "counter reject"
						nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_WHITE6" "counter return"
						nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto udp ip6 daddr $FAKE_IP_6 counter jump KWL_RULE"
						nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_BLACK6" "counter jump KWL_RULE"
						nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_SHUNT6" "counter jump KWL_RULE"
						nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_CHN6" "$(get_jump_nft direct "counter jump KWL_RULE")"
					else
						[ "${USE_FAKEDNS}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto udp ip6 daddr $FAKE_IP_6 counter jump KWL_RULE"
						[ "${USE_PROXY_LIST}" = "1" ] && nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_BLACK6" "$(factor $UDP_REDIR_PORTS "udp dport") counter jump KWL_RULE"
						[ "${USE_GFW_LIST}" = "1" ] && nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto udp ip6 daddr @$NFTSET_GFW6 $(factor $UDP_REDIR_PORTS "udp dport") counter jump KWL_RULE"
						[ "${USE_SHUNT_NODE}" = "1" ] && nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_SHUNT6" "$(factor $UDP_REDIR_PORTS "udp dport") counter jump KWL_RULE"
						[ "${CHN_LIST}" != "0" ] && nft_rule_dual "KWL_OUTPUT_MANGLE_V6" "meta l4proto udp ip6 daddr" "$NFTSET_CHN6" "$(factor $UDP_REDIR_PORTS "udp dport") $(get_jump_nft ${CHN_LIST} "counter jump KWL_RULE")"
					fi
					[ "${LOCALHOST_UDP_PROXY_MODE}" != "disable" ] && nft "add rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 meta l4proto udp $(factor $UDP_REDIR_PORTS "udp dport") counter jump KWL_RULE"
					nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp iif lo $(REDIRECT $REDIR_PORT TPROXY6 UDP) comment \"本机\""
				}
				nft "add rule $NFTABLE_NAME KWL_MANGLE_V6 meta l4proto udp iif lo counter return comment \"本机\""
			}
		fi

		nft "add rule $NFTABLE_NAME mangle_output oif lo counter return comment \"KWL_OUTPUT_MANGLE\""
		local _lo_tun_mode=$(get_cache_var "ACTIVE_TUN_MODE")
		if [ -n "$_lo_tun_mode" ]; then
			nft "add rule $NFTABLE_NAME mangle_output oifname \"kwl-tun\" counter return comment \"KWL_OUTPUT_MANGLE\""
			nft "add rule $NFTABLE_NAME mangle_output meta mark and ${FWMARK_MASK} == ${FWMARK} meta l4proto udp counter meta mark set meta mark and ${FWMARK_PRESERVE} or ${TUN_FWMARK} return comment \"KWL_OUTPUT_MANGLE\""
			[ "$_lo_tun_mode" = "tun_full" ] && nft "add rule $NFTABLE_NAME mangle_output meta mark and ${FWMARK_MASK} == ${FWMARK} meta l4proto tcp counter meta mark set meta mark and ${FWMARK_PRESERVE} or ${TUN_FWMARK} return comment \"KWL_OUTPUT_MANGLE\""
			nft "add rule $NFTABLE_NAME mangle_output meta mark and ${FWMARK_MASK} == ${TUN_FWMARK} counter return comment \"KWL_OUTPUT_MANGLE\""
		fi
		nft "add rule $NFTABLE_NAME mangle_output meta mark and ${FWMARK_MASK} == ${FWMARK} counter return comment \"KWL_OUTPUT_MANGLE\""
	}

	# 加载内核局域网设备访问控制与默认透明代理规则
	setup_lan_acl_chains
	nft "insert rule $NFTABLE_NAME dstnat iif != \"lo\" iifname != \"kwl-tun\" counter jump KWL_LAN_ACL_NAT comment \"KWL_LAN_ACL\""
	nft "insert rule $NFTABLE_NAME mangle_prerouting iif != \"lo\" iifname != \"kwl-tun\" counter jump KWL_LAN_ACL_MANGLE comment \"KWL_LAN_ACL\""
	load_acl

	[ -d "${TMP_IFACE_PATH}" ] && {
		local _if_entry iface
		for _if_entry in "${TMP_IFACE_PATH}"/*; do
			[ -e "$_if_entry" ] || continue
			iface="${_if_entry##*/}"
			case "$iface" in
				""|"."|".."|*[!A-Za-z0-9_.:@-]*) continue ;;
			esac
			[ "${#iface}" -le 15 ] || continue
			[ -z "${is_tproxy}" ] && {
				nft "insert rule $NFTABLE_NAME KWL_OUTPUT_TCP_FILTER oifname \"$iface\" counter return"
				nft "insert rule $NFTABLE_NAME KWL_OUTPUT_NAT oifname \"$iface\" counter return"
			}
			nft "insert rule $NFTABLE_NAME KWL_OUTPUT_MANGLE oifname \"$iface\" counter return"
			nft "insert rule $NFTABLE_NAME KWL_OUTPUT_MANGLE_V6 oifname \"$iface\" counter return"
		done
	}

	if [ "$bypass_node" != "0" ]; then
		(
			filter_vps_addr $(config_n_get $NODE address) $(config_n_get $NODE download_address) $(config_n_get $NODE override_address)
			filter_direct_node_list
			[ -d "$TMP_PATH" ] && gen_include 2>/dev/null || true
		) </dev/null >/dev/null 2>&1 &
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
			nft "add rule $NFTABLE_NAME KWL_ICMP ip protocol icmp icmp type echo-request counter meta mark set meta mark and ${FWMARK_PRESERVE} or ${TUN_FWMARK} accept"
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
			ip route replace blackhole default table 106 metric 65535 2>/dev/null
			ip route replace default dev kwl-tun table 106 2>/dev/null
			ip rule del fwmark ${TUN_FWMARK}/${FWMARK_MASK} table 106 2>/dev/null
			ip rule del fwmark 0x4b005732 table 106 2>/dev/null
			ip rule add fwmark ${TUN_FWMARK}/${FWMARK_MASK} table 106 pref 106 2>/dev/null
			if [ "$PROXY_IPV6" = "1" ]; then
				sysctl -w net.ipv6.conf.kwl-tun.disable_ipv6=0 >/dev/null 2>&1
				ip -6 route replace blackhole default table 106 metric 65535 2>/dev/null
				ip -6 route replace default dev kwl-tun table 106 2>/dev/null
				ip -6 rule del fwmark ${TUN_FWMARK}/${FWMARK_MASK} table 106 2>/dev/null
				ip -6 rule del fwmark 0x4b005732 table 106 2>/dev/null
				ip -6 rule add fwmark ${TUN_FWMARK}/${FWMARK_MASK} table 106 pref 106 2>/dev/null
			fi
		fi
	elif [ "$_fip_active" = "1" ]; then
		# Non-TUN (Redirect / TPROXY) Fake-IP ICMP echo reply hijack so `ping <fake-ip-domain>` responds cleanly
		if [ "$CLIENT_PROXY" = "1" ]; then
			nft "add rule $NFTABLE_NAME dstnat ip protocol icmp icmp type echo-request ip daddr $FAKE_IP counter redirect comment \"KWL_FAKEIP_PING\""
			[ "$PROXY_IPV6" = "1" ] && nft "add rule $NFTABLE_NAME dstnat meta l4proto ipv6-icmp icmpv6 type echo-request ip6 daddr $FAKE_IP_6 counter redirect comment \"KWL_FAKEIP_PING\""
		fi
		if [ "$ENABLED_DEFAULT_ACL" = "1" ] && [ "$(config_n_get @global[0] localhost_proxy 1)" = "1" ]; then
			nft "add rule $NFTABLE_NAME nat_output ip protocol icmp icmp type echo-request ip daddr $FAKE_IP counter redirect comment \"KWL_FAKEIP_PING\""
			[ "$PROXY_IPV6" = "1" ] && nft "add rule $NFTABLE_NAME nat_output meta l4proto ipv6-icmp icmpv6 type echo-request ip6 daddr $FAKE_IP_6 counter redirect comment \"KWL_FAKEIP_PING\""
		fi
	fi
	add_fw4_flow_offload_bypass

	setup_local_bypass_chain
	nft "insert rule $NFTABLE_NAME mangle_output counter jump KWL_LOCAL_BYPASS comment \"KWL_LOCAL_BYPASS\""
	nft "insert rule $NFTABLE_NAME nat_output counter jump KWL_LOCAL_BYPASS comment \"KWL_LOCAL_BYPASS\""
	nft "insert rule $NFTABLE_NAME mangle_output meta skgid $DIRECT_GID counter return comment \"KWL_DIRECT\""
	nft "insert rule $NFTABLE_NAME nat_output meta skgid $DIRECT_GID counter return comment \"KWL_DIRECT\""

	setup_input_guard_chain
	nft "insert rule $NFTABLE_NAME input counter jump KWL_INPUT_GUARD comment \"KWL_INPUT_GUARD\""
	setup_bypass_gateway_chain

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
	sets="$sets $NFTSET_NOFAKE_MAC $NFTSET_NOFAKE_IP $NFTSET_NOFAKE_IP6 $NFTSET_GAME_MAC $NFTSET_GAME_IP $NFTSET_GAME_IP6"

	local drop_base=0
	[ "${KWALL_RESTART:-0}" != "1" ] && drop_base=1

	batch=$(printf '%s\n' "$rules" | awk -v table="$NFTABLE_NAME" -v sets="$sets" -v flush_sets="$flush_sets" -v drop_base="$drop_base" '
		BEGIN {
			count = split(sets, names, /[[:space:]]+/)
			for (i = 1; i <= count; i++)
				delete_set[names[i]] = 1
		}
		$1 == "chain" && $3 == "{" {
			chain = $2
			if (chain ~ /^KWL_[[:alnum:]_]+$/)
				chains[++chain_count] = chain
			else if (drop_base == 1 && chain ~ /^(dstnat|srcnat|input|nat_output|mangle_prerouting|mangle_output)$/)
				base_chains[++base_count] = chain
			next
		}
		$1 == "}" { chain = "" }
		chain ~ /^(dstnat|srcnat|input|nat_output|mangle_prerouting|mangle_output)$/ && /# handle [0-9]+$/ {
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
			for (i = 1; i <= base_count; i++) {
				print "flush chain", table, base_chains[i]
				print "delete chain", table, base_chains[i]
			}
			for (i = 1; i <= set_count; i++)
				print "delete set", table, sets_to_delete[i]
		}
	') || return 1
	[ -z "$batch" ] || printf '%s\n' "$batch" | nft -f -
	if [ "$flush_sets" = "1" ] && [ "${KWALL_RESTART:-0}" != "1" ]; then
		nft "delete table $NFTABLE_NAME" 2>/dev/null || true
	fi
}

del_firewall_rule() {
	local status=0
	# 防火墙可能在读取规则后重载，失败时重新读取并重试。
	if ! delete_nftables_batch "$1" 2>/dev/null && ! delete_nftables_batch "$1" 2>/dev/null; then
		status=1
	fi

	ip rule del fwmark ${FWMARK}/${FWMARK_MASK} 2>/dev/null
	ip rule del fwmark 0x4b005731 2>/dev/null
	ip route del local 0.0.0.0/0 dev lo table 998 2>/dev/null
	ip rule del fwmark ${TUN_FWMARK}/${FWMARK_MASK} table 106 2>/dev/null
	ip rule del fwmark 0x4b005732 table 106 2>/dev/null
	ip route flush table 106 2>/dev/null

	ip -6 rule del fwmark ${FWMARK}/${FWMARK_MASK} 2>/dev/null
	ip -6 rule del fwmark 0x4b005731 2>/dev/null
	ip -6 route del local ::/0 dev lo table 998 2>/dev/null
	ip -6 rule del fwmark ${TUN_FWMARK}/${FWMARK_MASK} table 106 2>/dev/null
	ip -6 rule del fwmark 0x4b005732 table 106 2>/dev/null
	ip -6 route flush table 106 2>/dev/null

	del_fw4_flow_offload_bypass
	del_script_mwan3

	[ "$status" = "0" ] && echolog "删除 nftables 规则完成。"
	return "$status"
}

flush_include() {
	[ -n "$FWI" ] || return 0
	local _fwi_tmp="${FWI}.tmp.$$"
	mkdir -p "${FWI%/*}" 2>/dev/null
	printf '#!/bin/sh\n' > "$_fwi_tmp" 2>/dev/null && mv -f "$_fwi_tmp" "$FWI" 2>/dev/null || rm -f "$_fwi_tmp" 2>/dev/null
}

gen_include() {
	[ -n "$FWI" ] || return 0
	local nft_chain_file=$TMP_PATH/KWL_RULE.nft
	local tmp_file="${nft_chain_file}.$$"
	if nft list table $NFTABLE_NAME > "$tmp_file" 2>/dev/null && [ -s "$tmp_file" ] && mv -f "$tmp_file" "$nft_chain_file"; then
		:
	else
		rm -f "$tmp_file"
		return 1
	fi

	local _fwi_tmp="${FWI}.tmp.$$"
	mkdir -p "${FWI%/*}" 2>/dev/null
	cat <<-EOF > "$_fwi_tmp"
	#!/bin/sh

	if [ -s "${nft_chain_file}" ] && ! nft list chain $NFTABLE_NAME mangle_prerouting 2>/dev/null | grep -q KWL_DIVERT; then
		nft delete table $NFTABLE_NAME 2>/dev/null
		nft -f "${nft_chain_file}" || return 1
	fi

	${MY_PATH} update_lan_sets
	${MY_PATH} update_wan_sets
	${MY_PATH} fw4_flow_bypass
	${MY_PATH} sync_capture_direct

	return 0
	EOF
	mv -f "$_fwi_tmp" "$FWI" 2>/dev/null || { rm -f "$_fwi_tmp" 2>/dev/null; return 1; }
	return 0
}


harvest_live_nftset_elems() {
	local set_name="$1"
	local family="${2:-ipv4}"
	[ -n "$set_name" ] || return 0
	nft -nn list set $NFTABLE_NAME "$set_name" 2>/dev/null | awk -v fam="$family" '
		/elements[[:space:]]*=[[:space:]]*\{/ {
			in_el = 1
			sub(/^.*elements[[:space:]]*=[[:space:]]*\{/, "")
		}
		in_el {
			done_here = 0
			if (/\}/) {
				sub(/\}.*$/, "")
				done_here = 1
			}
			n = split($0, parts, ",")
			for (i = 1; i <= n; i++) {
				s = parts[i]
				gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
				if (s == "") continue
				m = split(s, tok, /[[:space:]]+/)
				cand = ""
				if (m >= 3 && tok[2] == "-") {
					cand = tok[1] "-" tok[3]
				} else if (m >= 1) {
					cand = tok[1]
				}
				if (cand == "") continue
				if (fam == "ipv4") {
					if (cand !~ /^[0-9][0-9.\/-]*$/ || cand !~ /\./) continue
				} else if (fam == "ipv6") {
					if (cand !~ /^[0-9a-fA-F:][0-9a-fA-F:.\/-]*$/ || cand !~ /:/) continue
				} else if (fam == "mac") {
					cand = tolower(cand)
					if (cand !~ /^[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]$/) continue
				}
				if (!seen[cand]++) print cand
			}
			if (done_here) exit
		}
	'
}

merge_disjoint_v4_cidrs() {
	awk '
		function parse_one(s, out,    dash, slash, a, b, plen, sz, st) {
			sub(/#.*/, "", s)
			gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
			if (s == "") return 0
			dash = index(s, "-")
			if (dash > 0) {
				a = substr(s, 1, dash - 1)
				b = substr(s, dash + 1)
				if (!ip_to_u32(a, tmpa) || !ip_to_u32(b, tmpb)) return 0
				if (tmpb[1] < tmpa[1]) return 0
				out[1] = tmpa[1]
				out[2] = tmpb[1]
				return 1
			}
			slash = index(s, "/")
			if (slash > 0) {
				a = substr(s, 1, slash - 1)
				plen = substr(s, slash + 1)
				if (plen !~ /^[0-9]+$/) return 0
				plen = plen + 0
				if (plen < 0 || plen > 32) return 0
			} else {
				a = s
				plen = 32
			}
			if (!ip_to_u32(a, tmpa)) return 0
			if (plen == 0) {
				out[1] = 0
				out[2] = 4294967295
				return 1
			}
			sz = pow2[32 - plen]
			st = int(tmpa[1] / sz) * sz
			out[1] = st
			out[2] = st + sz - 1
			return 1
		}
		function ip_to_u32(ip, box,    n, o, i, num) {
			n = split(ip, o, ".")
			if (n != 4) return 0
			num = 0
			for (i = 1; i <= 4; i++) {
				if (o[i] !~ /^[0-9]+$/) return 0
				o[i] = o[i] + 0
				if (o[i] < 0 || o[i] > 255) return 0
				num = num * 256 + o[i]
			}
			box[1] = num
			return 1
		}
		BEGIN {
			pow2[0] = 1
			for (i = 1; i <= 32; i++) pow2[i] = pow2[i - 1] * 2
		}
		{
			if (parse_one($0, rng)) {
				printf "%.0f %.0f\n", rng[1], rng[2]
			}
		}
	' | sort -n -k1,1 -k2,2 | awk '
		function emit_range(st, en,    cur, rem, p, step, sz, ip_s) {
			cur = st
			while (cur <= en) {
				rem = en - cur + 1
				p = 32
				while (p > 0) {
					step = pow2[33 - p]
					if (step <= rem && (cur - int(cur / step) * step) == 0) {
						p = p - 1
					} else {
						break
					}
				}
				sz = pow2[32 - p]
				ip_s = sprintf("%d.%d.%d.%d",
					int(cur / 16777216) % 256,
					int(cur / 65536) % 256,
					int(cur / 256) % 256,
					cur % 256)
				print (p == 32) ? ip_s : (ip_s "/" p)
				cur = cur + sz
			}
		}
		BEGIN {
			pow2[0] = 1
			for (i = 1; i <= 32; i++) pow2[i] = pow2[i - 1] * 2
			has = 0
		}
		NF >= 2 {
			s = $1 + 0
			e = $2 + 0
			if (!has) {
				cur_s = s
				cur_e = e
				has = 1
			} else if (s <= cur_e + 1) {
				if (e > cur_e) cur_e = e
			} else {
				emit_range(cur_s, cur_e)
				cur_s = s
				cur_e = e
			}
		}
		END {
			if (has) emit_range(cur_s, cur_e)
		}
	'
}

merge_disjoint_v6_cidrs() {
	lua -e '
		local POW2 = {}
		for i = 0, 32 do POW2[i] = 2 ^ i end

		local function parse_v6(s)
			s = s:gsub("^%s+", ""):gsub("%s+$", "")
			if s == "" then return nil end
			local head, v4 = s:match("^(.*:)((%d+)%.(%d+)%.(%d+)%.(%d+))$")
			if head and v4 then
				local o1, o2, o3, o4 = v4:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
				o1, o2, o3, o4 = tonumber(o1), tonumber(o2), tonumber(o3), tonumber(o4)
				if not o1 or o1 > 255 or o2 > 255 or o3 > 255 or o4 > 255 then return nil end
				s = string.format("%s%x:%x", head, o1 * 256 + o2, o3 * 256 + o4)
			end
			local dc_s, dc_e = s:find("::", 1, true)
			local left, right = {}, {}
			if dc_s then
				local lstr, rstr = s:sub(1, dc_s - 1), s:sub(dc_e + 1)
				if rstr:find("::", 1, true) then return nil end
				if lstr ~= "" then
					for tok in lstr:gmatch("[^:]+") do
						if not tok:match("^[0-9a-fA-F]+$") or #tok > 4 then return nil end
						left[#left + 1] = tonumber(tok, 16)
					end
				end
				if rstr ~= "" then
					for tok in rstr:gmatch("[^:]+") do
						if not tok:match("^[0-9a-fA-F]+$") or #tok > 4 then return nil end
						right[#right + 1] = tonumber(tok, 16)
					end
				end
				if #left + #right > 8 then return nil end
			else
				for tok in s:gmatch("[^:]+") do
					if not tok:match("^[0-9a-fA-F]+$") or #tok > 4 then return nil end
					left[#left + 1] = tonumber(tok, 16)
				end
				if #left ~= 8 then return nil end
			end
			local w = { 0, 0, 0, 0, 0, 0, 0, 0 }
			for i = 1, #left do w[i] = left[i] end
			local r_off = 8 - #right
			for i = 1, #right do w[r_off + i] = right[i] end
			return {
				w[1] * 65536 + w[2],
				w[3] * 65536 + w[4],
				w[5] * 65536 + w[6],
				w[7] * 65536 + w[8],
			}
		end

		local function mask_128(u, plen)
			local st, en = { u[1], u[2], u[3], u[4] }, { u[1], u[2], u[3], u[4] }
			local rem = plen
			for i = 1, 4 do
				if rem >= 32 then
					rem = rem - 32
				elseif rem <= 0 then
					st[i] = 0
					en[i] = 4294967295
				else
					local sz = POW2[32 - rem]
					local base = math.floor(u[i] / sz) * sz
					st[i] = base
					en[i] = base + sz - 1
					rem = 0
				end
			end
			return st, en
		end

		local function cmp128(a, b)
			for i = 1, 4 do
				if a[i] ~= b[i] then return (a[i] < b[i]) and -1 or 1 end
			end
			return 0
		end

		local function inc128(u)
			local r = { u[1], u[2], u[3], u[4] }
			local carry = 1
			for j = 4, 1, -1 do
				local s = r[j] + carry
				if s >= 4294967296 then
					r[j] = 0
					carry = 1
				else
					r[j] = s
					carry = 0
					break
				end
			end
			return (carry == 0) and r or nil
		end

		local function add_pow2_m1(u, k)
			if k == 128 then
				if u[1] == 0 and u[2] == 0 and u[3] == 0 and u[4] == 0 then
					return { 4294967295, 4294967295, 4294967295, 4294967295 }, nil
				end
				return nil, nil
			end
			local end_u = { u[1], u[2], u[3], u[4] }
			local widx = 4 - math.floor(k / 32)
			local step = POW2[k % 32]
			end_u[widx] = end_u[widx] + (step - 1)
			for j = widx + 1, 4 do end_u[j] = 4294967295 end
			local nxt = { u[1], u[2], u[3], u[4] }
			local carry = step
			for j = widx, 1, -1 do
				local s = nxt[j] + carry
				if s >= 4294967296 then
					nxt[j] = s - 4294967296
					carry = 1
				else
					nxt[j] = s
					carry = 0
					break
				end
			end
			if carry > 0 then nxt = nil end
			return end_u, nxt
		end

		local function tz128(u)
			local z = 0
			for j = 4, 1, -1 do
				local v = u[j]
				if v == 0 then
					z = z + 32
				else
					while (v % 2) == 0 do v = v / 2; z = z + 1 end
					break
				end
			end
			return z
		end

		local function fmt_v6(u, plen)
			local w = {
				math.floor(u[1] / 65536), u[1] % 65536,
				math.floor(u[2] / 65536), u[2] % 65536,
				math.floor(u[3] / 65536), u[3] % 65536,
				math.floor(u[4] / 65536), u[4] % 65536,
			}
			local best_s, best_len, cur_s, cur_len = 0, 0, 0, 0
			for i = 1, 8 do
				if w[i] == 0 then
					if cur_len == 0 then cur_s = i end
					cur_len = cur_len + 1
					if cur_len > best_len and cur_len >= 2 then
						best_len = cur_len
						best_s = cur_s
					end
				else
					cur_len = 0
				end
			end
			local parts = {}
			local i = 1
			while i <= 8 do
				if best_len >= 2 and i == best_s then
					if i == 1 then parts[#parts + 1] = "" end
					parts[#parts + 1] = ""
					i = i + best_len
					if i > 8 then parts[#parts + 1] = "" end
				else
					parts[#parts + 1] = string.format("%x", w[i])
					i = i + 1
				end
			end
			local addr = table.concat(parts, ":")
			return (plen == 128) and addr or (addr .. "/" .. tostring(plen))
		end

		local items = {}
		for line in io.lines() do
			line = line:gsub("#.*$", ""):gsub("^%s+", ""):gsub("%s+$", "")
			if line ~= "" then
				local a, b = line:match("^([^%-]+)%-(.+)$")
				if a and b then
					local ua, ub = parse_v6(a), parse_v6(b)
					if ua and ub and cmp128(ua, ub) <= 0 then
						items[#items + 1] = { st = ua, en = ub }
					end
				else
					local ip_s, p_s = line:match("^([^/]+)/(%d+)$")
					if ip_s then
						local u, pl = parse_v6(ip_s), tonumber(p_s)
						if u and pl and pl >= 0 and pl <= 128 then
							local st, en = mask_128(u, pl)
							items[#items + 1] = { st = st, en = en }
						end
					else
						local u = parse_v6(line)
						if u then items[#items + 1] = { st = u, en = { u[1], u[2], u[3], u[4] } } end
					end
				end
			end
		end
		if #items == 0 then os.exit(0) end
		table.sort(items, function(x, y)
			local c = cmp128(x.st, y.st)
			if c ~= 0 then return c < 0 end
			return cmp128(x.en, y.en) < 0
		end)
		local merged = {}
		for _, it in ipairs(items) do
			if #merged == 0 then
				merged[1] = { st = it.st, en = it.en }
			else
				local top = merged[#merged]
				local top_next = inc128(top.en)
				if (not top_next) or cmp128(it.st, top_next) <= 0 then
					if cmp128(it.en, top.en) > 0 then top.en = it.en end
				else
					merged[#merged + 1] = { st = it.st, en = it.en }
				end
			end
		end
		local out = {}
		for _, m in ipairs(merged) do
			local cur = m.st
			while cur and cmp128(cur, m.en) <= 0 do
				local max_k = tz128(cur)
				local best_k, best_nxt = 0, inc128(cur)
				for k = max_k, 1, -1 do
					local cand_end, cand_nxt = add_pow2_m1(cur, k)
					if cand_end and cmp128(cand_end, m.en) <= 0 then
						best_k, best_nxt = k, cand_nxt
						break
					end
				end
				out[#out + 1] = fmt_v6(cur, 128 - best_k)
				cur = best_nxt
			end
		end
		if #out > 0 then io.write(table.concat(out, "\n"), "\n") end
	' 2>/dev/null
}

format_nft_elem_block() {
	awk '
		NF > 0 {
			if (!cnt) {
				printf "\t\telements = {\n\t\t\t%s", $1
			} else {
				printf ",\n\t\t\t%s", $1
			}
			cnt++
		}
		END {
			if (cnt > 0) printf "\n\t\t}\n"
		}
	'
}

emit_guard_set_from_file() {
	local set_name="$1"
	local nft_type="$2"
	local is_interval="$3"
	local src_file="$4"
	[ -s "$src_file" ] || return 1
	printf '\tset %s {\n\t\ttype %s;\n' "$set_name" "$nft_type"
	[ "$is_interval" = "1" ] && printf '\t\tflags interval;\n\t\tauto-merge;\n'
	format_nft_elem_block < "$src_file"
	printf '\t}\n'
	return 0
}

nft_clear_reload_guard() {
	local log_mode="${1:-}"
	local shielded_pkts=""
	if [ "$log_mode" = "log" ] && [ -f "$RELOAD_GUARD_STATE_FILE" ] && command -v nft >/dev/null 2>&1; then
		shielded_pkts=$(nft list chain $NFTGUARD_TABLE guard_verdict 2>/dev/null | awk '
			{
				for (i = 1; i <= NF; i++) {
					if ($i == "packets" && $(i + 1) ~ /^[0-9]+$/) sum += ($(i + 1) + 0)
				}
			}
			END { printf "%.0f", sum + 0 }
		')
	fi
	if command -v nft >/dev/null 2>&1; then
		nft "delete table $NFTGUARD_TABLE" 2>/dev/null || true
	fi
	local had_state=0
	[ -f "$RELOAD_GUARD_STATE_FILE" ] && had_state=1
	rm -f "$RELOAD_GUARD_NFT_FILE" "$RELOAD_GUARD_STATE_FILE" 2>/dev/null
	if [ "$log_mode" = "log" ] && [ "$had_state" = "1" ]; then
		[ -z "$(command -v echolog)" ] && [ -f "$UTILS_PATH" ] && . "$UTILS_PATH"
		echolog "🛡 重载零泄漏护盾：新核心与防火墙已无缝接管，原子撤防完成（窗口期拦截直连外泄包 ${shielded_pkts:-0} 个）。"
	fi
	return 0
}

nft_enter_reload_guard() {
	[ -z "$(command -v config_n_get)" ] && [ -f "$UTILS_PATH" ] && . "$UTILS_PATH"
	command -v nft >/dev/null 2>&1 || return 0
	[ "$(config_n_get @global_forwarding[0] reload_leak_guard 1)" = "1" ] || {
		nft_clear_reload_guard
		return 0
	}
	[ "$(config_n_get @global[0] enabled 0)" = "1" ] || {
		nft_clear_reload_guard
		return 0
	}

	local g_node="$(config_n_get @global[0] node)"
	[ -n "$g_node" ] && [ "$g_node" != "nil" ] || {
		nft_clear_reload_guard
		return 0
	}
	local g_ntype="$(config_get_type "$g_node")"
	if [ "$g_ntype" != "nodes" ] && ! { [ "$g_ntype" = "socks" ] && [ "$(config_n_get "$g_node" node)" != "default" ]; }; then
		nft_clear_reload_guard
		return 0
	fi

	# Activate only when transparent proxy was already active prior to this reload
	local was_active=0
	[ "${ENABLED_DEFAULT_ACL:-$(get_cache_var "ENABLED_DEFAULT_ACL")}" = "1" ] && was_active=1
	if [ "$was_active" != "1" ] && nft list chain $NFTABLE_NAME mangle_prerouting 2>/dev/null | grep -q "KWL_"; then
		was_active=1
	fi
	[ "$was_active" = "1" ] || return 0

	local g_client="$(config_n_get @global[0] client_proxy 1)"
	local g_local="$(config_n_get @global[0] localhost_proxy 1)"
	if [ "$g_client" != "1" ] && [ "$g_local" != "1" ]; then
		nft_clear_reload_guard
		return 0
	fi

	local g_rh=0
	is_returnhome_mode && g_rh=1
	local g_chn="$(config_n_get @global[0] chn_list direct)"
	local g_gfw="$(config_n_get @global[0] use_gfw_list 0)"
	local g_tpm="$(config_n_get @global[0] tcp_proxy_mode proxy)"
	local g_upm="$(config_n_get @global[0] udp_proxy_mode proxy)"
	[ "$g_tpm" != "disable" ] && g_tpm="proxy"
	[ "$g_upm" != "disable" ] && g_upm="proxy"
	if [ "$g_chn" = "direct" ] && [ "$g_tpm" != "disable" ]; then
		g_gfw="0"
		g_upm="proxy"
	fi
	local g_simple=0
	if [ "$(config_n_get "$g_node" protocol)" = "_shunt" ] && [ "$(config_n_get "$g_node" simple_takeover 1)" = "1" ]; then
		g_simple=1
		g_tpm="proxy"
		g_upm="proxy"
	elif [ "$g_rh" = "1" ]; then
		g_gfw="0"
		if [ "$g_chn" = "0" ] && [ "$g_tpm" = "proxy" ]; then
			g_chn="0"
		else
			g_chn="proxy"
			g_tpm="disable"
			g_upm="disable"
		fi
	fi

	local guard_mode="bypass_cn"
	if [ "$g_rh" = "1" ]; then
		if [ "$g_simple" = "1" ] || [ "$g_chn" = "proxy" ]; then
			guard_mode="rh_cn_only"
		else
			guard_mode="global"
		fi
	elif [ "$g_simple" = "1" ] || [ "$g_chn" = "direct" ]; then
		guard_mode="bypass_cn"
	elif [ "$g_gfw" = "1" ] && [ "$g_tpm" = "disable" ]; then
		guard_mode="gfw_only"
	elif [ "$g_tpm" != "disable" ] || [ "$g_upm" != "disable" ]; then
		guard_mode="global"
	else
		guard_mode="gfw_only"
	fi

	local g_v6_tproxy="$(config_n_get @global_forwarding[0] ipv6_tproxy 0)"
	local g_v6_leak="$(config_n_get @global_forwarding[0] ipv6_leak_guard 1)"
	[ "$g_v6_tproxy" = "1" ] && g_v6_leak="0"
	[ "$g_rh" = "1" ] && g_v6_leak="0"
	local g_guard_v6=0
	{ [ "$g_v6_tproxy" = "1" ] || [ "$g_v6_leak" = "1" ]; } && g_guard_v6=1

	local g_dredir="$(config_n_get @global[0] dns_redirect 1)"
	local g_dcoop="$(config_n_get @global[0] dns_coop_enable 0)"
	local g_guard_dns=0
	[ "$g_dredir" = "1" ] && [ "$g_dcoop" != "1" ] && g_guard_dns=1

	local g_tcp_redir="$(config_n_get @global_forwarding[0] tcp_redir_ports '22,25,53,80,143,443,853,873,5222,8080,8443,9418')"
	local g_udp_redir="$(config_n_get @global_forwarding[0] udp_redir_ports '1:65535')"
	local g_tcp_no_redir="$(config_n_get @global_forwarding[0] tcp_no_redir_ports 'disable')"
	local g_udp_no_redir="$(config_n_get @global_forwarding[0] udp_no_redir_ports 'disable')"
	[ "$g_tcp_redir" = "disable" ] && g_tcp_no_redir="1:65535"
	[ "$g_udp_redir" = "disable" ] && g_udp_no_redir="1:65535"

	local g_use_shunt=0
	[ "$(config_n_get "$g_node" protocol)" = "_shunt" ] && [ "$g_simple" != "1" ] && g_use_shunt=1
	local g_catch_tcp="$g_tcp_redir"
	if [ "$g_simple" = "1" ]; then
		g_catch_tcp="1:65535"
	else
		g_catch_tcp="$(resolve_catchall_tcp_ports "$g_tcp_redir" "$g_chn" "$g_gfw" "$g_tpm" "$g_use_shunt")"
	fi

	local wdir="/var/run/.kwl_rguard_$$"
	mkdir -p "/var/run" "$wdir" 2>/dev/null || return 0

	# 1) Direct/Infrastructure IPv4 exemptions (merged into strictly disjoint CIDRs)
	{
		gen_lanlist
		harvest_live_nftset_elems "$NFTSET_LAN" ipv4
		harvest_live_nftset_elems "$NFTSET_LOCAL" ipv4
		harvest_live_nftset_elems "$NFTSET_WAN" ipv4
		harvest_live_nftset_elems "$NFTSET_VPS" ipv4
		harvest_live_nftset_elems "kwl_isp_dns" ipv4
		harvest_live_nftset_elems "$NFTSET_WHITE_STATIC" ipv4
		harvest_live_nftset_elems "$NFTSET_WHITE" ipv4
		echo "100.100.100.100"
		[ -n "${ISP_DNS:-}" ] && printf '%s\n' $ISP_DNS
		local _ldns_ip="${LOCAL_DNS%%[#:]*}"
		printf '%s' "$_ldns_ip" | grep -Eq "^(${IPv4_REGEX})$" && echo "$_ldns_ip"
		local _cand_h
		for _cand_h in "$(config_n_get "$g_node" address)" "$(config_n_get "$g_node" download_address)" "$(config_n_get "$g_node" override_address)"; do
			_cand_h="${_cand_h#[}"; _cand_h="${_cand_h%]}"
			printf '%s' "$_cand_h" | grep -Eq "^(${IPv4_REGEX})$" && echo "$_cand_h"
		done
	} 2>/dev/null | merge_disjoint_v4_cidrs > "$wdir/direct4.txt"

	harvest_live_nftset_elems "$NFTSET_LAN_PROXY" ipv4 | merge_disjoint_v4_cidrs > "$wdir/lan_proxy4.txt"

	# 2) Direct/Infrastructure IPv6 exemptions (merged into strictly disjoint 128-bit CIDRs)
	{
		gen_lanlist_6
		echo "::1"
		echo "fd7a:115c:a1e0::53"
		harvest_live_nftset_elems "$NFTSET_LAN6" ipv6
		harvest_live_nftset_elems "$NFTSET_LOCAL6" ipv6
		harvest_live_nftset_elems "$NFTSET_WAN6" ipv6
		harvest_live_nftset_elems "$NFTSET_VPS6" ipv6
		harvest_live_nftset_elems "kwl_isp_dns6" ipv6
		harvest_live_nftset_elems "$NFTSET_WHITE6_STATIC" ipv6
		harvest_live_nftset_elems "$NFTSET_WHITE6" ipv6
		[ -n "${ISP_DNS6:-}" ] && printf '%s\n' $ISP_DNS6
		local _cand_h6
		for _cand_h6 in "$(config_n_get "$g_node" address)" "$(config_n_get "$g_node" download_address)" "$(config_n_get "$g_node" override_address)"; do
			_cand_h6="${_cand_h6#[}"; _cand_h6="${_cand_h6%]}"
			printf '%s' "$_cand_h6" | grep -Eq "^(${IPv6_REGEX})$" && echo "$_cand_h6"
		done
	} 2>/dev/null | merge_disjoint_v6_cidrs > "$wdir/direct6.txt"
	harvest_live_nftset_elems "$NFTSET_LAN_PROXY6" ipv6 | merge_disjoint_v6_cidrs > "$wdir/lan_proxy6.txt"

	# 3) Mainland China sets (needed in bypass_cn and rh_cn_only)
	if [ "$guard_mode" = "bypass_cn" ] || [ "$guard_mode" = "rh_cn_only" ]; then
		harvest_live_nftset_elems "$NFTSET_CHN_STATIC" ipv4 > "$wdir/live_chn4.txt"
		{
			if [ -s "$wdir/live_chn4.txt" ]; then
				cat "$wdir/live_chn4.txt"
			elif [ -s "$RULES_PATH/chnroute" ]; then
				sed 's/#.*//' "$RULES_PATH/chnroute"
			fi
			harvest_live_nftset_elems "$NFTSET_CHN" ipv4
		} 2>/dev/null | merge_disjoint_v4_cidrs > "$wdir/chn4.txt"
		if [ "$g_guard_v6" = "1" ] || [ "$guard_mode" = "rh_cn_only" ]; then
			harvest_live_nftset_elems "$NFTSET_CHN6_STATIC" ipv6 > "$wdir/live_chn6.txt"
			{
				if [ -s "$wdir/live_chn6.txt" ]; then
					cat "$wdir/live_chn6.txt"
				elif [ -s "$RULES_PATH/chnroute6" ]; then
					sed 's/#.*//' "$RULES_PATH/chnroute6"
				fi
				harvest_live_nftset_elems "$NFTSET_CHN6" ipv6
			} 2>/dev/null | merge_disjoint_v6_cidrs > "$wdir/chn6.txt"
		fi
	fi

	# 4) Explicit proxy-target sets (GFWList / Blacklist / Shunt IP targets)
	if [ "$guard_mode" = "gfw_only" ] || [ "$guard_mode" = "rh_cn_only" ] || [ "$guard_mode" = "bypass_cn" ]; then
		{
			[ "$guard_mode" = "gfw_only" ] && harvest_live_nftset_elems "$NFTSET_GFW" ipv4
			harvest_live_nftset_elems "$NFTSET_BLACK_STATIC" ipv4
			harvest_live_nftset_elems "$NFTSET_BLACK" ipv4
			harvest_live_nftset_elems "$NFTSET_SHUNT_STATIC" ipv4
			harvest_live_nftset_elems "$NFTSET_SHUNT" ipv4
			filter_stock_user_ip_rules proxy_ip "$g_rh" 2>/dev/null | grep -E "$IPv4_REGEX"
		} 2>/dev/null | merge_disjoint_v4_cidrs > "$wdir/proxy4.txt"
		if [ "$g_guard_v6" = "1" ]; then
			{
				[ "$guard_mode" = "gfw_only" ] && harvest_live_nftset_elems "$NFTSET_GFW6" ipv6
				harvest_live_nftset_elems "$NFTSET_BLACK6_STATIC" ipv6
				harvest_live_nftset_elems "$NFTSET_BLACK6" ipv6
				harvest_live_nftset_elems "$NFTSET_SHUNT6_STATIC" ipv6
				harvest_live_nftset_elems "$NFTSET_SHUNT6" ipv6
			} 2>/dev/null | merge_disjoint_v6_cidrs > "$wdir/proxy6.txt"
		fi
	fi

	# 5) LAN ACL device exemptions (bypass & whitelist)
	local lan_mode="$(config_n_get @global[0] lan_access_mode "default")"
	harvest_live_nftset_elems "$NFTSET_BYPASS_MAC" mac > "$wdir/b_mac.txt"
	harvest_live_nftset_elems "$NFTSET_BYPASS_IP" ipv4 | merge_disjoint_v4_cidrs > "$wdir/b_ip4.txt"
	harvest_live_nftset_elems "$NFTSET_BYPASS_IP6" ipv6 | merge_disjoint_v6_cidrs > "$wdir/b_ip6.txt"
	if [ "$lan_mode" = "whitelist" ]; then
		harvest_live_nftset_elems "$NFTSET_WL_MAC" mac > "$wdir/w_mac.txt"
		harvest_live_nftset_elems "$NFTSET_WL_IP" ipv4 | merge_disjoint_v4_cidrs > "$wdir/w_ip4.txt"
		harvest_live_nftset_elems "$NFTSET_WL_IP6" ipv6 | merge_disjoint_v6_cidrs > "$wdir/w_ip6.txt"
	fi

	# 6) Router local system daemon UID/GID exemptions
	local valid_uids="" valid_gids=""
	if [ "$g_local" = "1" ]; then
		local raw_svcs="$(config_n_get @global[0] local_bypass_svcs "")"
		local eff_svcs="$DEFAULT_LOCAL_BYPASS_SVCS"
		[ -n "$raw_svcs" ] && [ "$raw_svcs" != "none" ] && eff_svcs="$raw_svcs"
		[ "$raw_svcs" = "none" ] && eff_svcs=""
		local cand_u="dnsmasq ntp ubus logd" cand_g="dnsmasq ntp ubus logd" svc u g
		for svc in $eff_svcs; do
			case "$svc" in
				aria2|transmission|qbittorrent|adguardhome|mosdns|smartdns|alist|openlist|syncthing|frpc|cloudflared)
					cand_u="$cand_u $svc"; cand_g="$cand_g $svc" ;;
				dockerd) cand_g="$cand_g docker" ;;
			esac
		done
		if [ -r /etc/passwd ]; then
			for u in $cand_u; do
				grep -q "^${u}:" /etc/passwd 2>/dev/null && case " $valid_uids " in *" $u "*) ;; *) valid_uids="${valid_uids}${valid_uids:+, }\"${u}\"" ;; esac
			done
		fi
		if [ -r /etc/group ]; then
			for g in $cand_g; do
				grep -q "^${g}:" /etc/group 2>/dev/null && case " $valid_gids " in *" $g "*) ;; *) valid_gids="${valid_gids}${valid_gids:+, }\"${g}\"" ;; esac
			done
		fi
	fi

	# 7) Optional LAN ingress interface scope
	local raw_lan_ifaces="$(config_n_get @global[0] lan_ifaces "")"
	local iface_nft_set="" iface_tok
	if [ -n "$raw_lan_ifaces" ]; then
		for iface_tok in $(printf '%s' "$raw_lan_ifaces" | tr ',;' '  '); do
			case "$iface_tok" in ""|*[!A-Za-z0-9_.:@-]*) continue ;; esac
			iface_nft_set="${iface_nft_set}${iface_nft_set:+, }\"${iface_tok}\""
		done
	fi

	local has_direct4=0 has_lan_proxy4=0 has_direct6=0 has_lan_proxy6=0
	local has_chn4=0 has_chn6=0 has_proxy4=0 has_proxy6=0
	local has_b_mac=0 has_b_ip4=0 has_b_ip6=0 has_w_mac=0 has_w_ip4=0 has_w_ip6=0

	local tmp_nft="${RELOAD_GUARD_NFT_FILE}.tmp.$$"
	{
		printf 'table %s\n' "$NFTGUARD_TABLE"
		printf 'delete table %s\n' "$NFTGUARD_TABLE"
		printf 'table %s {\n' "$NFTGUARD_TABLE"

		emit_guard_set_from_file "guard_direct4" "ipv4_addr" "1" "$wdir/direct4.txt" && has_direct4=1
		emit_guard_set_from_file "guard_lan_proxy4" "ipv4_addr" "1" "$wdir/lan_proxy4.txt" && has_lan_proxy4=1
		emit_guard_set_from_file "guard_direct6" "ipv6_addr" "1" "$wdir/direct6.txt" && has_direct6=1
		emit_guard_set_from_file "guard_lan_proxy6" "ipv6_addr" "1" "$wdir/lan_proxy6.txt" && has_lan_proxy6=1
		emit_guard_set_from_file "guard_chn4" "ipv4_addr" "1" "$wdir/chn4.txt" && has_chn4=1
		emit_guard_set_from_file "guard_chn6" "ipv6_addr" "1" "$wdir/chn6.txt" && has_chn6=1
		emit_guard_set_from_file "guard_proxy4" "ipv4_addr" "1" "$wdir/proxy4.txt" && has_proxy4=1
		emit_guard_set_from_file "guard_proxy6" "ipv6_addr" "1" "$wdir/proxy6.txt" && has_proxy6=1

		emit_guard_set_from_file "guard_bypass_mac" "ether_addr" "0" "$wdir/b_mac.txt" && has_b_mac=1
		emit_guard_set_from_file "guard_bypass_ip4" "ipv4_addr" "1" "$wdir/b_ip4.txt" && has_b_ip4=1
		emit_guard_set_from_file "guard_bypass_ip6" "ipv6_addr" "1" "$wdir/b_ip6.txt" && has_b_ip6=1
		emit_guard_set_from_file "guard_wl_mac" "ether_addr" "0" "$wdir/w_mac.txt" && has_w_mac=1
		emit_guard_set_from_file "guard_wl_ip4" "ipv4_addr" "1" "$wdir/w_ip4.txt" && has_w_ip4=1
		emit_guard_set_from_file "guard_wl_ip6" "ipv6_addr" "1" "$wdir/w_ip6.txt" && has_w_ip6=1

		printf '\tchain guard_verdict {\n'
		printf '\t\tmeta l4proto udp udp dport { 443, 853 } counter reject\n'
		printf '\t\tcounter drop\n'
		printf '\t}\n'

		emit_mode_guard_rules() {
			local hook_kind="$1"
			printf '\t\tct mark and %s == %s jump guard_verdict\n' "$FWMARK_MASK" "$FWMARK"
			printf '\t\tct mark and %s == %s jump guard_verdict\n' "$FWMARK_MASK" "$TUN_FWMARK"
			printf '\t\tmeta nfproto ipv4 ip daddr %s jump guard_verdict\n' "$FAKE_IP"
			printf '\t\tmeta nfproto ipv6 ip6 daddr %s jump guard_verdict\n' "$FAKE_IP_6"

			[ "$has_lan_proxy4" = "1" ] && printf '\t\tmeta nfproto ipv4 ip daddr @guard_lan_proxy4 jump guard_verdict\n'
			[ "$has_lan_proxy6" = "1" ] && printf '\t\tmeta nfproto ipv6 ip6 daddr @guard_lan_proxy6 jump guard_verdict\n'

			printf '\t\tct direction reply counter return\n'
			[ "$has_direct4" = "1" ] && printf '\t\tmeta nfproto ipv4 ip daddr @guard_direct4 counter return\n'
			[ "$has_direct6" = "1" ] && printf '\t\tmeta nfproto ipv6 ip6 daddr @guard_direct6 counter return\n'

			if [ "$hook_kind" = "prerouting" ] && [ "$g_guard_dns" = "1" ]; then
				printf '\t\tmeta l4proto { tcp, udp } th dport { 53, 853 } jump guard_verdict\n'
			fi

			if [ "$g_tcp_no_redir" != "disable" ] && ! has_1_65535 "$g_tcp_no_redir"; then
				local _no_tp_expr="$(factor "$g_tcp_no_redir" "tcp dport")"
				[ -n "$_no_tp_expr" ] && printf '\t\tmeta l4proto tcp %s counter return\n' "$_no_tp_expr"
			fi
			if [ "$g_udp_no_redir" != "disable" ] && ! has_1_65535 "$g_udp_no_redir"; then
				local _no_up_expr="$(factor "$g_udp_no_redir" "udp dport")"
				[ -n "$_no_up_expr" ] && printf '\t\tmeta l4proto udp %s counter return\n' "$_no_up_expr"
			fi

			[ "$has_proxy4" = "1" ] && printf '\t\tmeta nfproto ipv4 ip daddr @guard_proxy4 jump guard_verdict\n'
			[ "$g_guard_v6" = "1" ] && [ "$has_proxy6" = "1" ] && printf '\t\tmeta nfproto ipv6 ip6 daddr @guard_proxy6 jump guard_verdict\n'

			case "$guard_mode" in
				bypass_cn)
					[ "$has_chn4" = "1" ] && printf '\t\tmeta nfproto ipv4 ip daddr @guard_chn4 counter return\n'
					if [ "$g_guard_v6" = "1" ]; then
						[ "$has_chn6" = "1" ] && printf '\t\tmeta nfproto ipv6 ip6 daddr @guard_chn6 counter return\n'
						if [ "$g_v6_leak" = "1" ] && [ "$hook_kind" = "prerouting" ]; then
							printf '\t\tmeta nfproto ipv6 counter reject\n'
						fi
					fi
					if [ "$g_tpm" != "disable" ] && [ "$g_catch_tcp" != "disable" ] && ! has_1_65535 "$g_tcp_no_redir"; then
						local _tp_expr="$(factor "$g_catch_tcp" "tcp dport")"
						printf '\t\tmeta nfproto ipv4 meta l4proto tcp %s jump guard_verdict\n' "$_tp_expr"
						[ "$g_v6_tproxy" = "1" ] && printf '\t\tmeta nfproto ipv6 meta l4proto tcp %s jump guard_verdict\n' "$_tp_expr"
					fi
					if [ "$g_upm" != "disable" ] && [ "$g_udp_redir" != "disable" ] && ! has_1_65535 "$g_udp_no_redir"; then
						local _up_expr="$(factor "$g_udp_redir" "udp dport")"
						printf '\t\tmeta nfproto ipv4 meta l4proto udp %s jump guard_verdict\n' "$_up_expr"
						[ "$g_v6_tproxy" = "1" ] && printf '\t\tmeta nfproto ipv6 meta l4proto udp %s jump guard_verdict\n' "$_up_expr"
					fi
					printf '\t\tmeta nfproto ipv4 ip protocol icmp icmp type echo-request jump guard_verdict\n'
					;;
				global)
					if [ "$g_v6_leak" = "1" ] && [ "$hook_kind" = "prerouting" ]; then
						printf '\t\tmeta nfproto ipv6 counter reject\n'
					fi
					if [ "$g_tpm" != "disable" ] && [ "$g_catch_tcp" != "disable" ] && ! has_1_65535 "$g_tcp_no_redir"; then
						local _tp_expr_g="$(factor "$g_catch_tcp" "tcp dport")"
						printf '\t\tmeta nfproto ipv4 meta l4proto tcp %s jump guard_verdict\n' "$_tp_expr_g"
						[ "$g_v6_tproxy" = "1" ] && printf '\t\tmeta nfproto ipv6 meta l4proto tcp %s jump guard_verdict\n' "$_tp_expr_g"
					fi
					if [ "$g_upm" != "disable" ] && [ "$g_udp_redir" != "disable" ] && ! has_1_65535 "$g_udp_no_redir"; then
						local _up_expr_g="$(factor "$g_udp_redir" "udp dport")"
						printf '\t\tmeta nfproto ipv4 meta l4proto udp %s jump guard_verdict\n' "$_up_expr_g"
						[ "$g_v6_tproxy" = "1" ] && printf '\t\tmeta nfproto ipv6 meta l4proto udp %s jump guard_verdict\n' "$_up_expr_g"
					fi
					printf '\t\tmeta nfproto ipv4 ip protocol icmp icmp type echo-request jump guard_verdict\n'
					;;
				rh_cn_only)
					[ "$has_chn4" = "1" ] && printf '\t\tmeta nfproto ipv4 ip daddr @guard_chn4 jump guard_verdict\n'
					[ "$has_chn6" = "1" ] && printf '\t\tmeta nfproto ipv6 ip6 daddr @guard_chn6 jump guard_verdict\n'
					;;
				gfw_only)
					:
					;;
			esac
		}

		if [ "$g_client" = "1" ]; then
			printf '\tchain prerouting {\n'
			printf '\t\ttype filter hook prerouting priority mangle - 2; policy accept;\n'
			printf '\t\tiif "lo" counter return\n'
			printf '\t\tiifname "kwl-tun" counter return\n'
			[ -n "$iface_nft_set" ] && printf '\t\tiifname != { %s } counter return\n' "$iface_nft_set"
			printf '\t\tmeta l4proto udp udp dport { 67, 68, 123, 546, 547 } counter return\n'
			printf '\t\tmeta l4proto ipv6-icmp icmpv6 type { 133, 134, 135, 136, 137 } counter return\n'
			[ "$has_b_mac" = "1" ] && printf '\t\tether saddr @guard_bypass_mac counter return\n'
			[ "$has_b_ip4" = "1" ] && printf '\t\tmeta nfproto ipv4 ip saddr @guard_bypass_ip4 counter return\n'
			[ "$has_b_ip6" = "1" ] && printf '\t\tmeta nfproto ipv6 ip6 saddr @guard_bypass_ip6 counter return\n'
			if [ "$lan_mode" = "whitelist" ]; then
				local _wl4="meta nfproto ipv4"
				[ "$has_w_mac" = "1" ] && _wl4="$_wl4 meta iiftype ether ether saddr != @guard_wl_mac"
				[ "$has_w_ip4" = "1" ] && _wl4="$_wl4 ip saddr != @guard_wl_ip4"
				printf '\t\t%s counter return\n' "$_wl4"
				local _wl6="meta nfproto ipv6"
				[ "$has_w_mac" = "1" ] && _wl6="$_wl6 meta iiftype ether ether saddr != @guard_wl_mac"
				[ "$has_w_ip6" = "1" ] && _wl6="$_wl6 ip6 saddr != @guard_wl_ip6"
				printf '\t\t%s counter return\n' "$_wl6"
			fi
			emit_mode_guard_rules "prerouting"
			printf '\t}\n'
		fi

		if [ "$g_local" = "1" ]; then
			printf '\tchain output {\n'
			printf '\t\ttype filter hook output priority mangle - 2; policy accept;\n'
			printf '\t\toif "lo" counter return\n'
			printf '\t\toifname "kwl-tun" counter return\n'
			printf '\t\tmeta skgid %s counter return\n' "${DIRECT_GID:-9922}"
			printf '\t\tmeta mark and 0xff == 0xff counter return\n'
			[ -n "$valid_uids" ] && printf '\t\tmeta skuid { %s } counter return\n' "$valid_uids"
			[ -n "$valid_gids" ] && printf '\t\tmeta skgid { %s } counter return\n' "$valid_gids"
			printf '\t\tmeta l4proto udp udp dport { 67, 68, 123, 546, 547 } counter return\n'
			printf '\t\tmeta l4proto ipv6-icmp icmpv6 type { 133, 134, 135, 136, 137 } counter return\n'
			printf '\t\tmeta l4proto tcp tcp sport { 22, 80, 443 } counter return\n'
			emit_mode_guard_rules "output"
			printf '\t}\n'
		fi

		printf '}\n'
	} > "$tmp_nft" 2>/dev/null

	rm -rf "$wdir" 2>/dev/null
	if [ -s "$tmp_nft" ] && mv -f "$tmp_nft" "$RELOAD_GUARD_NFT_FILE" 2>/dev/null && nft -f "$RELOAD_GUARD_NFT_FILE" 2>/dev/null; then
		printf 'mode=%s\nts=%s\n' "$guard_mode" "$(date +%s 2>/dev/null || echo 0)" > "$RELOAD_GUARD_STATE_FILE" 2>/dev/null
		echolog "🛡 重载零泄漏护盾：独立内核护盾表 ($NFTGUARD_TABLE · 模式:${guard_mode}) 已原子挂载，重载窗口期代理流量零外泄。"
		return 0
	fi

	rm -f "$tmp_nft" "$RELOAD_GUARD_NFT_FILE" "$RELOAD_GUARD_STATE_FILE" 2>/dev/null
	nft "delete table $NFTGUARD_TABLE" 2>/dev/null || true
	return 0
}

nft_start() {
	eval_cache_var
	if { [ -z "${NODE:-}" ] || [ -z "${TCP_PROXY_WAY:-}" ]; } && [ -s "${TMP_PATH}/nft_runtime.env" ]; then
		. "${TMP_PATH}/nft_runtime.env"
	fi
	[ -z "${NODE:-}" ] && NODE="$(get_cache_var "ACL_GLOBAL_node")"
	if [ "${ENABLED_DEFAULT_ACL:-0}" = "0" ]; then
		nft_clear_reload_guard
		return
	fi
	add_firewall_rule
	gen_include
	sync_capture_direct_state
	nft_clear_reload_guard "log"
}

nft_stop() {
	[ -z "$(command -v echolog)" ] && . "$UTILS_PATH"
	if [ "${KWALL_RESTART:-0}" != "1" ] || [ "${KWALL_FORCE_CLEAR_GUARD:-0}" = "1" ]; then
		nft_clear_reload_guard
	fi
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
reload_local_bypass)
	reload_local_bypass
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
reload_guard_on)
	nft_enter_reload_guard
	;;
reload_guard_off)
	nft_clear_reload_guard "$@"
	;;
stop)
	nft_stop
	;;
start)
	nft_start
	;;
restart)
	nft_stop
	nft_start
	;;
*) ;;
esac
