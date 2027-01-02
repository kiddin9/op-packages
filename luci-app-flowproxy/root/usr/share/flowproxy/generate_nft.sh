#!/bin/sh
# Generate nftables configuration for flowproxy

. /lib/functions.sh
[ -f /lib/functions/network.sh ] && . /lib/functions/network.sh

[ -n "$UCI_CONFIG_DIR" ] && export UCI_CONFIG_DIR

CONFIG="flowproxy"
NFT_TABLE="flowproxy"
UPDATE_CHNROUTE_SCRIPT="/usr/share/flowproxy/update_chnroute.sh"

if [ -n "$FLOWPROXY_OUTPUT_FILE" ]; then
	OUTPUT_FILE="$FLOWPROXY_OUTPUT_FILE"
elif [ "$FLOWPROXY_PREVIEW" = "1" ]; then
	OUTPUT_FILE="/tmp/flowproxy/nft.preview.conf"
else
	OUTPUT_FILE="/tmp/flowproxy/nft.conf"
fi

mkdir -p "$(dirname "$OUTPUT_FILE")"

ENABLED_SETS=" "

log_debug() {
	[ "$FLOWPROXY_LOG_LEVEL" = "debug" ] && echo "DEBUG: $*" >&2
}

log_warn() {
	echo "WARN: $*" >&2
}

is_valid_ifname() {
	case "$1" in
		''|*[!a-zA-Z0-9._:-]*) return 1 ;;
		*) return 0 ;;
	esac
}

is_valid_ipv4_cidr() {
	echo "$1" | awk '
		/^([0-9]{1,3}\.){3}[0-9]{1,3}(\/[0-9]{1,2})?$/ {
			n = split($0, p, "/")
			split(p[1], o, ".")
			for (i = 1; i <= 4; i++) {
				if (o[i] + 0 < 0 || o[i] + 0 > 255) exit 1
			}
			if (n == 2 && (p[2] + 0 < 0 || p[2] + 0 > 32)) exit 1
			exit 0
		}
		{ exit 1 }
	'
}

# 构建入站接口过滤条件：
# - 若配置了 proxy_interfaces（逻辑接口多选白名单），仅允许选中接口入站流量进入分流链
# - 若未配置（默认），自动排除 lo 与所有 WAN 物理/L3 接口，避免公网入站与回包误打标
build_iif_guard() {
	local proxy_ifaces
	proxy_ifaces=$(uci -q get "$CONFIG.global.proxy_interfaces")

	if [ -n "$proxy_ifaces" ]; then
		local incl="" net l3_dev uci_dev dev item formatted="" count=0
		for net in $proxy_ifaces; do
			[ "$net" = "loopback" ] && continue
			l3_dev=""
			uci_dev=""
			if type network_get_device >/dev/null 2>&1; then
				network_get_device l3_dev "$net" 2>/dev/null
			fi
			if [ -z "$l3_dev" ]; then
				uci_dev=$(uci -q get "network.$net.device")
				[ -z "$uci_dev" ] && uci_dev=$(uci -q get "network.$net.device")
			fi
			dev="${l3_dev:-$uci_dev}"
			[ -z "$dev" ] && dev="$net"
			for item in $dev; do
				[ "$item" = "lo" ] && continue
				is_valid_ifname "$item" || continue
				case " $incl " in
					*" $item "*) continue ;;
				esac
				incl="${incl:+$incl }$item"
			done
		done

		for item in $incl; do
			formatted="${formatted:+$formatted, }\"$item\""
			count=$((count + 1))
		done
		if [ "$count" -eq 0 ]; then
			log_warn "proxy_interfaces configured but resolved to empty device list, bypassing all traffic"
			echo "return"
		elif [ "$count" -eq 1 ]; then
			echo "iifname != \"$incl\" return"
		else
			echo "iifname != { $formatted } return"
		fi
		return
	fi

	local excl="lo"
	local wan_nets="" net phys_dev l3_dev item dev count=0

	# 从 firewall 的 wan* 外网区域收集网络名
	local zidx=0 zname znet
	while uci -q get "firewall.@zone[$zidx]" >/dev/null 2>&1; do
		zname=$(uci -q get "firewall.@zone[$zidx].name")
		case "$zname" in
			wan|wan*)
				znet=$(uci -q get "firewall.@zone[$zidx].network")
				wan_nets="${wan_nets:+$wan_nets }$znet"
				;;
		esac
		zidx=$((zidx + 1))
	done
	[ -z "$wan_nets" ] && wan_nets="wan wan6"

	for net in $wan_nets; do
		l3_dev=""
		phys_dev=""
		if type network_get_device >/dev/null 2>&1; then
			network_get_device l3_dev "$net" 2>/dev/null
			network_get_physdev phys_dev "$net" 2>/dev/null
		fi
		for dev in "$l3_dev" "$phys_dev"; do
			is_valid_ifname "$dev" || continue
			case " $excl " in
				*" $dev "*) continue ;;
			esac
			excl="$excl $dev"
		done
	done

	local formatted=""
	for item in $excl; do
		formatted="${formatted:+$formatted, }\"$item\""
		count=$((count + 1))
	done
	if [ "$count" -eq 1 ]; then
		echo "iifname \"$excl\" return"
	else
		echo "iifname { $formatted } return"
	fi
}

gen_set_definition() {
	local section="$1"
	local type enabled auto_gen file_path download_url elems is_interval has_automerge

	enabled=$(uci -q get "$CONFIG.$section.enabled")
	[ "$enabled" = "0" ] && { log_debug "Set $section is disabled, skipping"; return; }

	log_debug "Generating set: $section"
	ENABLED_SETS="${ENABLED_SETS}@${section} "
	type=$(uci -q get "$CONFIG.$section.type")
	[ -z "$type" ] && type="ipv4_addr"

	elems=""
	local skip_uci_elems=0
	if [ "$section" = "private_dst_ip_v4" ]; then
		auto_gen=$(uci -q get "$CONFIG.$section.auto_generate")
		if [ "$auto_gen" = "1" ] || [ -z "$auto_gen" ]; then
			# 包含 RFC1918、RFC6598(CGNAT/Tailscale/运营商内网)、环回、链路本地、组播及保留段
			elems="0.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16, 224.0.0.0/4, 240.0.0.0/4"
			skip_uci_elems=1
		fi
	fi

	if [ "$skip_uci_elems" = "0" ]; then
		local uci_elems="" e
		for e in $(uci -q get "$CONFIG.$section.elements"); do
			[ -n "$uci_elems" ] && uci_elems="${uci_elems}, "
			uci_elems="${uci_elems}${e}"
		done
		[ -n "$uci_elems" ] && { [ -n "$elems" ] && elems="${elems}, "; elems="${elems}${uci_elems}"; }
	fi

	file_path=$(uci -q get "$CONFIG.$section.file_path")
	download_url=$(uci -q get "$CONFIG.$section.download_url")
	if [ -n "$download_url" ] && [ -n "$file_path" ] && [ ! -f "$file_path" ] && [ "$FLOWPROXY_PREVIEW" != "1" ]; then
		if [ -x "$UPDATE_CHNROUTE_SCRIPT" ]; then
			echo "Downloading $section data from $download_url to $file_path..." >&2
			"$UPDATE_CHNROUTE_SCRIPT" --url "$download_url" --path "$file_path" --no-reload >/dev/null 2>&1 || \
				echo "Failed to download or validate $section data" >&2
		fi
	fi

	if [ -n "$file_path" ] && [ -f "$file_path" ]; then
		local file_elems=$(get_file_elements "$file_path")
		if [ -n "$file_elems" ]; then
			[ -n "$elems" ] && elems="${elems}, "
			elems="${elems}${file_elems}"
		fi
	fi

	has_automerge=0
	case "$type" in
		ipv4_addr|inet_service)
			is_interval=1
			has_automerge=1
			;;
		ether_addr)
			is_interval=1
			;;
		*)
			is_interval=0
			;;
	esac
	[ "$is_interval" = "0" ] && { case "$elems" in */*|*-*) is_interval=1 ;; esac; }

	printf "\tset %s {\n" "$section"
	printf "\t\ttype %s\n" "$type"
	[ "$is_interval" = "1" ] && printf "\t\tflags interval\n"
	[ "$has_automerge" = "1" ] && printf "\t\tauto-merge\n"
	[ -n "$elems" ] && printf "\t\telements = { %s }\n" "$elems"
	printf "\t}\n\n"
}

get_file_elements() {
	local file_path="$1"
	[ ! -f "$file_path" ] && return

	if [ "$FLOWPROXY_PREVIEW" = "1" ]; then
		awk 'BEGIN { count=0; total=0 }
			{
				gsub(/\r/, "")
				gsub(/^[ \t]+|[ \t]+$/, "")
				if ($0 == "" || substr($0, 1, 1) == "#") next
				if ($0 !~ /^([0-9]{1,3}\.){3}[0-9]{1,3}(\/[0-9]{1,2})?$/) next
				total++
				if (count < 100) {
					if (count > 0) {
						printf ", "
						if (count % 2 == 0) printf "\n\t\t\t     "
					}
					printf "%s", $0
					count++
				}
			}
			END {
				if (total > 100) printf ", ... (%d more items omitted for preview)", total - 100
			}' "$file_path"
		return
	fi

	awk 'BEGIN { count=0 }
		{
			gsub(/\r/, "")
			gsub(/^[ \t]+|[ \t]+$/, "")
			if ($0 == "" || substr($0, 1, 1) == "#") next
			if ($0 !~ /^([0-9]{1,3}\.){3}[0-9]{1,3}(\/[0-9]{1,2})?$/) next
			if (count > 0) {
				printf ", "
				if (count % 2 == 0) printf "\n\t\t\t     "
			}
			printf "%s", $0
			count++
		}
		END { if (count > 0) print "" }' "$file_path"
}

process_rule() {
	local section="$1"
	local proto="$2"
	local enabled match_type match_value action counter

	enabled=$(uci -q get "$CONFIG.$section.enabled")
	[ "$enabled" = "0" ] && { log_debug "Rule $section is disabled, skipping"; return; }
	match_type=$(uci -q get "$CONFIG.$section.match_type")
	[ -z "$match_type" ] && match_type="dst_ip"
	match_value=$(uci -q get "$CONFIG.$section.match_value")

	log_debug "Processing $proto rule: $section ($match_type=$match_value)"
	action=$(uci -q get "$CONFIG.$section.action")
	[ -z "$action" ] && action="return"
	counter=$(uci -q get "$CONFIG.$section.counter")
	[ -z "$match_value" ] && return

	case "$match_value" in
		@*)
			local set_ref=$(echo "$match_value" | cut -d' ' -f1)
			if ! echo "$ENABLED_SETS" | grep -q " ${set_ref} "; then
				log_debug "Skipping rule $section: set ${set_ref} is not defined or disabled"
				return
			fi
			;;
	esac

	match_value=$(echo "$match_value" | sed -E 's/ (return|accept|drop|proxy)$//g')
	local segment=""
	case "$match_type" in
		src_mac)  segment="ether saddr $match_value ip protocol $proto" ;;
		src_ip)   segment="ip saddr $match_value ip protocol $proto" ;;
		dst_ip)   segment="ip daddr $match_value ip protocol $proto" ;;
		src_port) segment="ip protocol $proto $proto sport $match_value" ;;
		dst_port) segment="ip protocol $proto $proto dport $match_value" ;;
		*)        segment="$match_value ip protocol $proto" ;;
	esac

	local action_stmt="$action"
	if [ "$action" = "proxy" ]; then
		action_stmt="meta mark set $TRAFFIC_MARK accept"
	fi

	local line="$segment"
	[ "$counter" = "1" ] && line="$line counter"
	line="$line $action_stmt"
	[ -n "$line" ] && echo "        $line"
}

SECTIONS_SET=$(uci -q show "$CONFIG" | grep "=nftset" | cut -d'.' -f2 | cut -d'=' -f1)
SECTIONS_TCP=$(uci -q show "$CONFIG" | grep "=tcp_rule" | cut -d'.' -f2 | cut -d'=' -f1)
SECTIONS_UDP=$(uci -q show "$CONFIG" | grep "=udp_rule" | cut -d'.' -f2 | cut -d'=' -f1)

if [ "$1" = "runtime" ]; then
	TRAFFIC_MARK=$(uci -q get "$CONFIG.global.traffic_mark" || echo "0x666")
	ROUTING_TABLE=$(uci -q get "$CONFIG.global.routing_table" || echo "888")
	echo "--- [ nftables live rules ] ---"
	nft list table inet "$CONFIG" 2>/dev/null | awk 'BEGIN { count=0; skip=0 }
		/elements = \{/ { print $0; skip=1; next }
		skip == 1 && /\}/ { printf "\t\t\t     ... (items truncated for preview)\n"; print $0; skip=0; next }
		skip == 1 { count++; if (count < 20) print $0; next }
		{ print $0 }' || echo "(table not found)"
	echo ""
	echo "--- [ ip rule list ] ---"
	ip rule show 2>/dev/null
	echo ""
	echo "--- [ ip route table $ROUTING_TABLE ] ---"
	ip route show table "$ROUTING_TABLE" 2>/dev/null || echo "(table empty)"
	exit 0
fi

cat > "$OUTPUT_FILE" << EOF
#!/usr/sbin/nft -f
table inet $NFT_TABLE
flush table inet $NFT_TABLE

table inet $NFT_TABLE {
EOF

for s in $SECTIONS_SET; do
	gen_set_definition "$s" >> "$OUTPUT_FILE"
done

TCP_ENABLED=$(uci -q get "$CONFIG.global.tcp_enabled"); TCP_ENABLED="${TCP_ENABLED:-1}"
UDP_ENABLED=$(uci -q get "$CONFIG.global.udp_enabled"); UDP_ENABLED="${UDP_ENABLED:-1}"
TRAFFIC_MARK=$(uci -q get "$CONFIG.global.traffic_mark"); TRAFFIC_MARK="${TRAFFIC_MARK:-0x666}"
PROXY_SERVER_IP_ADDR=$(uci -q get "$CONFIG.global.proxy_server_ip_addr")
DNS_PROXY_ENABLED=$(uci -q get "$CONFIG.global.dns_proxy_enabled"); DNS_PROXY_ENABLED="${DNS_PROXY_ENABLED:-0}"
DNS_HIJACK=$(uci -q get "$CONFIG.global.dns_hijack"); DNS_HIJACK="${DNS_HIJACK:-0}"
IPV6_MODE=$(uci -q get "$CONFIG.global.ipv6_mode"); IPV6_MODE="${IPV6_MODE:-ignore}"
FAKEIP_ENABLED=$(uci -q get "$CONFIG.global.fakeip_enabled"); FAKEIP_ENABLED="${FAKEIP_ENABLED:-0}"
FAKEIP_RANGE=$(uci -q get "$CONFIG.global.fakeip_range"); FAKEIP_RANGE="${FAKEIP_RANGE:-198.18.0.0/15}"
if [ "$FAKEIP_ENABLED" = "1" ] && ! is_valid_ipv4_cidr "$FAKEIP_RANGE"; then
	log_warn "Invalid fakeip_range '$FAKEIP_RANGE', falling back to 198.18.0.0/15"
	FAKEIP_RANGE="198.18.0.0/15"
fi
DNSMASQ_PORT=$(uci -q get "dhcp.@dnsmasq[0].port"); DNSMASQ_PORT="${DNSMASQ_PORT:-53}"

IIF_GUARD=$(build_iif_guard)

if [ "$TCP_ENABLED" = "1" ]; then
	cat >> "$OUTPUT_FILE" << EOF
    chain LAN_MARKFLOW_TCP {
        type filter hook prerouting priority mangle; policy accept;
        $IIF_GUARD
        fib daddr type { unspec, local, anycast, multicast } counter return
EOF
	if [ -n "$PROXY_SERVER_IP_ADDR" ]; then
		echo "        ip saddr $PROXY_SERVER_IP_ADDR ip protocol tcp counter return" >> "$OUTPUT_FILE"
		echo "        ip daddr $PROXY_SERVER_IP_ADDR ip protocol tcp counter return" >> "$OUTPUT_FILE"
	fi
	if [ "$DNS_PROXY_ENABLED" = "1" ] && [ "$DNS_HIJACK" = "1" ] && [ "$DNSMASQ_PORT" != "0" ]; then
		echo "        ip protocol tcp tcp dport 53 return" >> "$OUTPUT_FILE"
	fi
	if [ "$FAKEIP_ENABLED" = "1" ]; then
		echo "        ip daddr $FAKEIP_RANGE ip protocol tcp counter meta mark set $TRAFFIC_MARK accept" >> "$OUTPUT_FILE"
	fi
	for s in $SECTIONS_TCP; do process_rule "$s" "tcp" >> "$OUTPUT_FILE"; done
	echo "        ip protocol tcp counter meta mark set $TRAFFIC_MARK" >> "$OUTPUT_FILE"
	echo "    }" >> "$OUTPUT_FILE"
fi

if [ "$UDP_ENABLED" = "1" ]; then
	cat >> "$OUTPUT_FILE" << EOF
    chain LAN_MARKFLOW_UDP {
        type filter hook prerouting priority mangle; policy accept;
        $IIF_GUARD
        fib daddr type { unspec, local, anycast, multicast } counter return
EOF
	if [ -n "$PROXY_SERVER_IP_ADDR" ]; then
		echo "        ip saddr $PROXY_SERVER_IP_ADDR ip protocol udp counter return" >> "$OUTPUT_FILE"
		echo "        ip daddr $PROXY_SERVER_IP_ADDR ip protocol udp counter return" >> "$OUTPUT_FILE"
	fi
	if [ "$DNS_PROXY_ENABLED" = "1" ] && [ "$DNS_HIJACK" = "1" ] && [ "$DNSMASQ_PORT" != "0" ]; then
		echo "        ip protocol udp udp dport 53 return" >> "$OUTPUT_FILE"
	fi
	if [ "$FAKEIP_ENABLED" = "1" ]; then
		echo "        ip daddr $FAKEIP_RANGE ip protocol udp counter meta mark set $TRAFFIC_MARK accept" >> "$OUTPUT_FILE"
	fi
	for s in $SECTIONS_UDP; do process_rule "$s" "udp" >> "$OUTPUT_FILE"; done
	echo "        ip protocol udp counter meta mark set $TRAFFIC_MARK" >> "$OUTPUT_FILE"
	echo "    }" >> "$OUTPUT_FILE"
fi

# 局域网 IPv4 53 端口劫持到本机 dnsmasq（排除旁路由 IP，杜绝 DNS 环路）
if [ "$DNS_PROXY_ENABLED" = "1" ] && [ "$DNS_HIJACK" = "1" ] && [ -n "$PROXY_SERVER_IP_ADDR" ] && [ "$DNSMASQ_PORT" != "0" ]; then
	cat >> "$OUTPUT_FILE" << EOF
    chain LAN_DNS_HIJACK {
        type nat hook prerouting priority dstnat - 5; policy accept;
        $IIF_GUARD
        ip saddr $PROXY_SERVER_IP_ADDR return
        meta nfproto ipv4 meta l4proto { tcp, udp } th dport 53 counter redirect to :$DNSMASQ_PORT
    }
EOF
fi

# IPv6 协同：拒绝局域网主动发起的公网 IPv6 转发，快速回退至 IPv4 代理分流，保留内网 IPv6 与公网入站回包
if [ "$IPV6_MODE" = "reject_wan" ]; then
	cat >> "$OUTPUT_FILE" << EOF
    chain LAN_IPV6_BLOCK {
        type filter hook forward priority filter - 1; policy accept;
        ct state established,related accept
        $IIF_GUARD
        ip6 daddr 2000::/3 meta l4proto { tcp, udp } counter reject with icmpv6 type admin-prohibited
    }
EOF
fi

echo "}" >> "$OUTPUT_FILE"
cat "$OUTPUT_FILE"
