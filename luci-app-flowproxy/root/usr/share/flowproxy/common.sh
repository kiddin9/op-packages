#!/bin/sh
# FlowProxy shared runtime helpers

UCI_CONFIG="flowproxy"
LOG_FILE="/var/log/flowproxy.log"
NFT_CONF="/tmp/flowproxy/nft.conf"
GENERATE_SCRIPT="/usr/share/flowproxy/generate_nft.sh"
UPDATE_CHNROUTE_SCRIPT="/usr/share/flowproxy/update_chnroute.sh"
STATE_FILE="/var/run/flowproxy.running"
DEGRADED_FILE="/var/run/flowproxy.degraded"
GEN_FILE="/var/run/flowproxy.gen"
MARK_FILE="/var/run/flowproxy.mark"
TARGET_FILE="/var/run/flowproxy.target"
WD_CFG_FILE="/var/run/flowproxy.wd_cfg"
WD_PID_FILE="/var/run/flowproxy.wd_pid"
SYSCTL_FILE="/var/run/flowproxy.sysctl"
LOCK_FILE="/var/lock/flowproxy.lock"
CRON_FILE="/etc/crontabs/root"
CRON_TAG="# flowproxy-chnroute"

get_level_weight() {
	case "$1" in
		debug) echo 0 ;;
		info)  echo 1 ;;
		warn)  echo 2 ;;
		error) echo 3 ;;
		*)     echo 1 ;;
	esac
}

log_msg() {
	local level="$1"; shift
	local msg="$*"
	local timestamp=$(date '+%Y-%m-%d %H:%M:%S')

	# 等级过滤
	local conf_level=$(uci -q get "$UCI_CONFIG.global.log_level")
	conf_level="${conf_level:-info}"
	local conf_weight=$(get_level_weight "$conf_level")
	local msg_weight=$(get_level_weight "$level")
	[ "$msg_weight" -lt "$conf_weight" ] && return

	# 日志截断，防止无限增长（默认 1024KB）
	local max_size=$(uci -q get "$UCI_CONFIG.global.log_size")
	case "$max_size" in
		''|*[!0-9]*) max_size=1024 ;;
	esac
	local current_size=$(du -k "$LOG_FILE" 2>/dev/null | cut -f1)
	if [ "${current_size:-0}" -gt "$max_size" ]; then
		mv "$LOG_FILE" "$LOG_FILE.old"
		touch "$LOG_FILE"
	fi

	echo "[$timestamp] [$level] $msg" >> "$LOG_FILE"
}

acquire_lock() {
	local max_wait="${1:-30}"
	[ "${FLOWPROXY_LOCKED:-0}" = "1" ] && return 0
	mkdir -p "$(dirname "$LOCK_FILE")"
	if command -v flock >/dev/null 2>&1; then
		exec 9>"$LOCK_FILE"
		local wait_cnt=0
		while ! flock -x -n 9 2>/dev/null; do
			if [ "$wait_cnt" -ge "$max_wait" ]; then
				exec 9>&- 2>/dev/null
				log_msg error "Timed out waiting for lock $LOCK_FILE"
				return 1
			fi
			wait_cnt=$((wait_cnt + 1))
			sleep 1
		done
		FLOWPROXY_LOCK_METHOD="flock"
		FLOWPROXY_LOCKED=1
		return 0
	else
		local wait_cnt=0
		while ! mkdir "${LOCK_FILE}.d" 2>/dev/null; do
			local lock_pid=$(cat "${LOCK_FILE}.d/pid" 2>/dev/null)
			if [ -n "$lock_pid" ] && [ "$lock_pid" != "$$" ] && ! kill -0 "$lock_pid" 2>/dev/null; then
				log_msg warn "Removing stale lock held by dead PID $lock_pid"
				rm -rf "${LOCK_FILE}.d"
				continue
			fi
			if [ "$wait_cnt" -ge "$max_wait" ]; then
				log_msg error "Timed out waiting for lock ${LOCK_FILE}.d"
				return 1
			fi
			wait_cnt=$((wait_cnt + 1))
			sleep 1
		done
		echo "$$" > "${LOCK_FILE}.d/pid"
		FLOWPROXY_LOCK_METHOD="mkdir"
		FLOWPROXY_LOCKED=1
		return 0
	fi
}

release_lock() {
	[ "${FLOWPROXY_LOCKED:-0}" != "1" ] && return 0
	if [ "${FLOWPROXY_LOCK_METHOD:-}" = "flock" ]; then
		flock -u 9 2>/dev/null
		exec 9>&- 2>/dev/null
	elif [ "${FLOWPROXY_LOCK_METHOD:-}" = "mkdir" ]; then
		rm -f "${LOCK_FILE}.d/pid" 2>/dev/null
		rmdir "${LOCK_FILE}.d" 2>/dev/null
	fi
	FLOWPROXY_LOCK_METHOD=""
	FLOWPROXY_LOCKED=0
	return 0
}

check_env() {
	if ! command -v nft >/dev/null 2>&1; then
		log_msg error "nftables binary not found"
		return 1
	fi
	return 0
}

check_config() {
	local proxy_server_ip_addr=$(uci -q get "$UCI_CONFIG.global.proxy_server_ip_addr")
	[ -z "$proxy_server_ip_addr" ] && { log_msg error "proxy_server_ip_addr not configured"; return 1; }
	local tcp_enabled=$(uci -q get "$UCI_CONFIG.global.tcp_enabled"); tcp_enabled="${tcp_enabled:-1}"
	local udp_enabled=$(uci -q get "$UCI_CONFIG.global.udp_enabled"); udp_enabled="${udp_enabled:-1}"
	if [ "$tcp_enabled" != "1" ] && [ "$udp_enabled" != "1" ]; then
		log_msg error "Both TCP and UDP diversion are disabled"
		return 1
	fi
	return 0
}

generate_nft_cache() {
	log_msg info "Generating nftables configuration..."
	local conf_level=$(uci -q get "$UCI_CONFIG.global.log_level" || echo "info")
	local tmp_conf="${NFT_CONF}.tmp.$$"

	mkdir -p "$(dirname "$NFT_CONF")"
	if [ -x "$GENERATE_SCRIPT" ]; then
		local err_file="/tmp/flowproxy/gen_err_$$.tmp"
		FLOWPROXY_LOG_LEVEL="$conf_level" FLOWPROXY_OUTPUT_FILE="$tmp_conf" "$GENERATE_SCRIPT" >/dev/null 2> "$err_file"
		local ret=$?

		if [ -s "$err_file" ]; then
			while read -r line; do
				case "$line" in
					ERROR:*) log_msg error "Generator: ${line#ERROR: }" ;;
					WARN:*)  log_msg warn "Generator: ${line#WARN: }" ;;
					*)       log_msg debug "Script: $line" ;;
				esac
			done < "$err_file"
		fi
		rm -f "$err_file"

		if [ $ret -eq 0 ] && [ -s "$tmp_conf" ]; then
			mv -f "$tmp_conf" "$NFT_CONF"
			return 0
		else
			rm -f "$tmp_conf"
			log_msg error "Failed to generate nftables config"
			return 1
		fi
	else
		log_msg error "Generator script $GENERATE_SCRIPT not found or not executable"
		return 1
	fi
}

apply_nft_rules() {
	generate_nft_cache || return 1
	log_msg info "Applying nftables rules atomically from $NFT_CONF"
	# NFT_CONF 头部自带 table inet flowproxy + flush table，单事务原子替换，失败保留原表
	local nft_err
	if nft_err=$(nft -f "$NFT_CONF" 2>&1); then
		return 0
	else
		log_msg error "nftables rules application failed: ${nft_err:-syntax error}"
		return 1
	fi
}

restore_nft_rules() {
	if [ -s "$NFT_CONF" ]; then
		log_msg info "Restoring nftables rules atomically from cached $NFT_CONF"
		if nft -f "$NFT_CONF"; then
			return 0
		fi
		log_msg warn "Cached nftables config failed, regenerating..."
	fi
	apply_nft_rules
}

resolve_master_iface() {
	local iface="$1"
	if [ -L "/sys/class/net/$iface/master" ]; then
		local master_path=$(readlink "/sys/class/net/$iface/master" 2>/dev/null)
		local master_name=$(basename "$master_path" 2>/dev/null)
		[ -n "$master_name" ] && { echo "$master_name"; return; }
	fi
	echo "$iface"
}

detect_iface_by_ip() {
	local target_ip="$1"
	[ -z "$target_ip" ] && return 1

	local matched_dev
	matched_dev=$(ip -o -4 addr show 2>/dev/null | awk -v tip="$target_ip" '
		function ip2int(ip,   a, n) {
			n = split(ip, a, ".")
			if (n != 4) return -1
			return ((a[1] * 256 + a[2]) * 256 + a[3]) * 256 + a[4]
		}
		BEGIN {
			t = ip2int(tip)
			best_plen = -1
			best_dev = ""
		}
		t >= 0 {
			dev = $2
			sub(/@.*/, "", dev)
			if (dev == "lo") next
			for (i = 3; i <= NF; i++) {
				if ($i == "inet" && (i + 1) <= NF) {
					split($(i + 1), cidr, "/")
					addr = ip2int(cidr[1])
					plen = (cidr[2] != "") ? int(cidr[2]) : 32
					if (addr < 0 || plen < 0 || plen > 32) continue
					if (plen == 0) {
						if (plen > best_plen) {
							best_plen = plen
							best_dev = dev
						}
					} else {
						factor = 2 ^ (32 - plen)
						if (int(t / factor) == int(addr / factor)) {
							if (plen > best_plen) {
								best_plen = plen
								best_dev = dev
							}
						}
					}
				}
			}
		}
		END {
			if (best_dev != "") print best_dev
		}
	')
	if [ -n "$matched_dev" ]; then
		echo "$matched_dev"
		return 0
	fi

	local route_line route_dev
	route_line=$(ip -4 route get "$target_ip" 2>/dev/null | head -n 1)
	case "$route_line" in
		*" via "*) ;;
		*)
			route_dev=$(echo "$route_line" | awk '{for(i=1;i<=NF;i++) if($i=="dev") {print $(i+1); exit}}')
			if [ -n "$route_dev" ] && [ "$route_dev" != "lo" ]; then
				echo "$route_dev"
				return 0
			fi
			;;
	esac
	return 1
}

resolve_proxy_iface() {
	local conf_iface="$1"
	local proxy_ip="$2"
	[ -z "$conf_iface" ] && conf_iface=$(uci -q get "$UCI_CONFIG.global.interface")
	[ -z "$proxy_ip" ] && proxy_ip=$(uci -q get "$UCI_CONFIG.global.proxy_server_ip_addr")
	conf_iface="${conf_iface:-auto}"

	local resolved=""
	if [ "$conf_iface" = "auto" ]; then
		resolved=$(detect_iface_by_ip "$proxy_ip")
		if [ -z "$resolved" ]; then
			log_msg warn "Unable to auto-detect interface for ${proxy_ip:-empty}, falling back to br-lan"
			resolved="br-lan"
		fi
	else
		resolved="$conf_iface"
	fi

	resolve_master_iface "$resolved"
}

iface_supports_arp() {
	local iface="$1"
	[ -d "/sys/class/net/$iface" ] || return 1
	local flags=$(cat "/sys/class/net/$iface/flags" 2>/dev/null)
	[ -z "$flags" ] && return 0
	# IFF_NOARP(0x80) | IFF_POINTOPOINT(0x10) | IFF_LOOPBACK(0x8) = 0x98
	if [ $((flags & 0x98)) -ne 0 ]; then
		return 1
	fi
	return 0
}

restore_sysctl_tuning() {
	[ ! -f "$SYSCTL_FILE" ] && return 0
	local line key val proc_path param
	while IFS=':' read -r key val; do
		[ -z "$key" ] || [ -z "$val" ] && continue
		case "$key" in
			rp_filter/*)
				param="${key#rp_filter/}"
				proc_path="/proc/sys/net/ipv4/conf/${param}/rp_filter"
				;;
			*)
				proc_path="/proc/sys/net/ipv4/conf/${key}/send_redirects"
				;;
		esac
		if [ -w "$proc_path" ]; then
			echo "$val" > "$proc_path" 2>/dev/null
		fi
	done < "$SYSCTL_FILE"
	rm -f "$SYSCTL_FILE"
	log_msg debug "Restored sysctl tuning settings"
	return 0
}

_is_wan_iface() {
	local dev="$1"
	[ -z "$dev" ] && return 1
	[ -f /lib/functions/network.sh ] && . /lib/functions/network.sh
	local zidx=0 zname znet wan_nets="" net l3_dev phys_dev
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
		[ "$dev" = "$l3_dev" ] || [ "$dev" = "$phys_dev" ] && return 0
	done
	return 1
}

apply_sysctl_tuning() {
	local proxy_ip=$(uci -q get "$UCI_CONFIG.global.proxy_server_ip_addr")
	local iface=$(resolve_proxy_iface "" "$proxy_ip")

	if _is_wan_iface "$iface"; then
		# 代理位于 WAN 侧：无需关闭 send_redirects；若启用了严格 rp_filter(1)，放宽为宽松模式(2)防止多 WAN 非对称回包丢弃
		if [ -f "$SYSCTL_FILE" ] && ! grep -q "^rp_filter/${iface}:" "$SYSCTL_FILE" 2>/dev/null; then
			restore_sysctl_tuning
		fi
		local rp_proc="/proc/sys/net/ipv4/conf/${iface}/rp_filter"
		if [ -w "$rp_proc" ]; then
			local cur_rp=$(cat "$rp_proc" 2>/dev/null)
			if [ "$cur_rp" = "1" ]; then
				[ ! -f "$SYSCTL_FILE" ] && echo "rp_filter/${iface}:${cur_rp}" > "$SYSCTL_FILE"
				echo 2 > "$rp_proc" 2>/dev/null
				log_msg info "Relaxed rp_filter from 1 to 2 on WAN proxy interface $iface"
			fi
		fi
		return 0
	fi

	# 仅对 LAN 同网段二层接口关闭 send_redirects
	if ! iface_supports_arp "$iface"; then
		restore_sysctl_tuning
		return 0
	fi

	local dev_proc="/proc/sys/net/ipv4/conf/${iface}/send_redirects"
	local all_proc="/proc/sys/net/ipv4/conf/all/send_redirects"
	[ -w "$dev_proc" ] || return 0

	# 若接口发生变更先恢复旧接口原值
	if [ -f "$SYSCTL_FILE" ] && ! grep -q "^${iface}:" "$SYSCTL_FILE" 2>/dev/null; then
		restore_sysctl_tuning
	fi

	if [ ! -f "$SYSCTL_FILE" ]; then
		local old_all=$(cat "$all_proc" 2>/dev/null)
		local old_dev=$(cat "$dev_proc" 2>/dev/null)
		: > "$SYSCTL_FILE"
		[ -n "$old_all" ] && echo "all:${old_all}" >> "$SYSCTL_FILE"
		[ -n "$old_dev" ] && echo "${iface}:${old_dev}" >> "$SYSCTL_FILE"
	fi

	# Linux 内核判定 send_redirects 为 all || dev 逻辑，须两者同时置 0
	[ -w "$all_proc" ] && echo 0 > "$all_proc" 2>/dev/null
	echo 0 > "$dev_proc" 2>/dev/null
	log_msg debug "Disabled ICMP send_redirects on all and $iface"
	return 0
}

_run_probe_cmd() {
	if [ -n "${MY_GEN:-}" ]; then
		[ "${STOP_REQUESTED:-0}" -eq 1 ] && return 1
		"$@" >/dev/null 2>&1 &
		SLEEP_PID=$!
		wait "$SLEEP_PID" 2>/dev/null
		local ret=$?
		SLEEP_PID=""
		[ "${STOP_REQUESTED:-0}" -eq 1 ] && return 1
		return $ret
	else
		"$@" >/dev/null 2>&1
		return $?
	fi
}

check_proxy_dns() {
	local ip="$1"
	local port="$2"
	case "$port" in
		''|*[!0-9]*) port=53 ;;
	esac
	[ "$port" -lt 1 ] || [ "$port" -gt 65535 ] && port=53
	command -v nslookup >/dev/null 2>&1 || return 0

	# 使用 OpenWrt nslookup -port 探测旁路由指定 DNS 端口的 UDP 可用性
	mkdir -p /tmp/flowproxy
	local out_file="/tmp/flowproxy/dns_probe_$$.tmp"
	[ "${STOP_REQUESTED:-0}" -eq 1 ] && return 1

	nslookup -port="$port" localhost "$ip" >"$out_file" 2>&1 &
	local cmd_pid=$!
	(
		trap 'kill "$spid" 2>/dev/null; exit' TERM INT
		sleep 2 &
		spid=$!
		wait "$spid" 2>/dev/null
		kill -TERM "$cmd_pid" 2>/dev/null
		sleep 1 &
		spid=$!
		wait "$spid" 2>/dev/null
		kill -KILL "$cmd_pid" 2>/dev/null
	) &
	local timer_pid=$!
	[ -n "${MY_GEN:-}" ] && SLEEP_PID="$cmd_pid"
	wait "$cmd_pid" 2>/dev/null
	[ -n "${MY_GEN:-}" ] && SLEEP_PID=""
	kill -TERM "$timer_pid" 2>/dev/null
	wait "$timer_pid" 2>/dev/null

	local alive=1
	if [ -s "$out_file" ] && grep -q "Server:" "$out_file" && ! grep -qiE "timed out|refused|no servers could be reached" "$out_file"; then
		alive=0
	fi
	rm -f "$out_file"
	[ "${STOP_REQUESTED:-0}" -eq 1 ] && return 1
	return $alive
}

check_proxy_alive() {
	local ip="$1"
	local iface="$2"

	# 1. 网络层/二层可达性探测
	if iface_supports_arp "$iface"; then
		if command -v arping >/dev/null 2>&1; then
			if ! _run_probe_cmd arping -f -q -c 2 -w 2 -I "$iface" "$ip"; then
				return 1
			fi
		else
			if ! _run_probe_cmd ping -c 1 -W 1 -I "$iface" "$ip"; then
				ip neigh flush to "$ip" dev "$iface" >/dev/null 2>&1
				_run_probe_cmd ping -c 1 -W 1 -I "$iface" "$ip"
				if ! ip neigh show to "$ip" dev "$iface" 2>/dev/null | grep -qE "REACHABLE|DELAY|PROBE"; then
					return 1
				fi
			fi
		fi
	else
		if ! _run_probe_cmd ping -c 1 -W 1 -I "$iface" "$ip"; then
			return 1
		fi
	fi

	# 2. 可选旁路由 UDP DNS 服务探测（仅在启用 DNS 转发时生效，用于识别代理进程异常退出）
	local dns_proxy_enabled=$(uci -q get "$UCI_CONFIG.global.dns_proxy_enabled")
	local dns_check=$(uci -q get "$UCI_CONFIG.global.monitor_dns_check")
	if [ "${dns_proxy_enabled:-0}" = "1" ] && [ "${dns_check:-0}" = "1" ]; then
		local dns_port=$(uci -q get "$UCI_CONFIG.global.proxy_server_dns_port"); dns_port="${dns_port:-53}"
		if ! check_proxy_dns "$ip" "$dns_port"; then
			log_msg debug "Watchdog: UDP DNS port $dns_port probe failed on $ip"
			return 1
		fi
	fi

	return 0
}

_normalize_hex_mark() {
	local raw="$1"
	case "$raw" in
		0x*|0X*) printf '0x%x' "$raw" 2>/dev/null || echo "$raw" ;;
		*[!0-9]*|'') echo "$raw" ;;
		*) printf '0x%x' "$raw" 2>/dev/null || echo "$raw" ;;
	esac
}

is_route_active() {
	local proxy_ip=$(uci -q get "$UCI_CONFIG.global.proxy_server_ip_addr")
	local traffic_mark=$(uci -q get "$UCI_CONFIG.global.traffic_mark"); traffic_mark="${traffic_mark:-0x666}"
	local routing_table=$(uci -q get "$UCI_CONFIG.global.routing_table"); routing_table="${routing_table:-888}"
	[ -z "$proxy_ip" ] && return 1

	ip route show table "$routing_table" 2>/dev/null | grep -q "^default via ${proxy_ip} " || return 1

	local mark_hex=$(_normalize_hex_mark "$traffic_mark")
	ip rule show 2>/dev/null | grep -qiE "fwmark (${mark_hex}|${traffic_mark})([^0-9a-f]|$).*lookup ${routing_table}([^0-9]|$)" || return 1
	return 0
}

add_route() {
	local proxy_server_ip_addr=$(uci -q get "$UCI_CONFIG.global.proxy_server_ip_addr")
	local interface=$(resolve_proxy_iface "" "$proxy_server_ip_addr")
	local traffic_mark=$(uci -q get "$UCI_CONFIG.global.traffic_mark"); traffic_mark="${traffic_mark:-0x666}"
	local routing_table=$(uci -q get "$UCI_CONFIG.global.routing_table"); routing_table="${routing_table:-888}"
	local rule_priority=$(uci -q get "$UCI_CONFIG.global.rule_priority"); rule_priority="${rule_priority:-10000}"

	delete_route "quiet"

	log_msg info "Setting up routing table $routing_table and rule for mark $traffic_mark with priority $rule_priority..."

	while ip rule del fwmark "$traffic_mark" lookup "$routing_table" 2>/dev/null; do :; done
	ip route flush table "$routing_table" 2>/dev/null

	local err
	if ! err=$(ip route add default via "$proxy_server_ip_addr" dev "$interface" table "$routing_table" 2>&1); then
		rm -f "$MARK_FILE"
		log_msg error "Failed to add default route: $err"
		return 1
	fi
	echo "$traffic_mark:$routing_table:$rule_priority" > "$MARK_FILE"
	err=$(ip rule add fwmark "$traffic_mark" lookup "$routing_table" priority "$rule_priority" 2>&1)
	if [ $? -eq 0 ]; then
		log_msg info "Route added: via $proxy_server_ip_addr dev $interface table $routing_table for mark $traffic_mark with priority $rule_priority"
		return 0
	else
		log_msg error "Failed to add ip rule: $err"
		delete_route
		return 1
	fi
}

delete_route() {
	local quiet="$1"

	local old_mark="" old_table="" old_prio=""
	if [ -f "$MARK_FILE" ]; then
		local saved_val=$(cat "$MARK_FILE")
		old_mark=$(echo "$saved_val" | cut -d':' -f1)
		old_table=$(echo "$saved_val" | cut -d':' -f2)
		old_prio=$(echo "$saved_val" | cut -d':' -f3)
		[ "$quiet" != "quiet" ] && rm -f "$MARK_FILE"
	fi

	local curr_mark=$(uci -q get "$UCI_CONFIG.global.traffic_mark"); curr_mark="${curr_mark:-0x666}"
	local curr_table=$(uci -q get "$UCI_CONFIG.global.routing_table"); curr_table="${curr_table:-888}"
	local curr_prio=$(uci -q get "$UCI_CONFIG.global.rule_priority"); curr_prio="${curr_prio:-10000}"

	[ "$quiet" != "quiet" ] && log_msg info "Cleaning up FlowProxy routes..."

	safe_del_rule() {
		local m="$1" t="$2" p="$3"
		[ -z "$m" ] || [ -z "$t" ] && return
		log_msg debug "Attempting cleanup: mark=$m, table=$t, priority=${p:-any}"
		[ -n "$p" ] && while ip rule del fwmark "$m" lookup "$t" priority "$p" 2>/dev/null; do
			log_msg debug "Removed stale ip rule: mark $m lookup $t priority $p"
		done
		while ip rule del fwmark "$m" lookup "$t" 2>/dev/null; do
			log_msg debug "Removed stale ip rule (fuzzy): mark $m lookup $t"
		done
		ip route flush table "$t" 2>/dev/null
		log_msg debug "Flushed routing table $t"
	}

	safe_del_rule "$old_mark" "$old_table" "$old_prio"
	[ "$old_mark" != "$curr_mark" ] || [ "$old_table" != "$curr_table" ] || [ "$old_prio" != "$curr_prio" ] && \
		safe_del_rule "$curr_mark" "$curr_table" "$curr_prio"
}

delete_nft() {
	nft delete table inet flowproxy 2>/dev/null
	log_msg info "Removed nftables table 'flowproxy'"
}

_norm_server_list() {
	local raw="$1"
	local out="" s
	for s in $(echo "$raw" | tr ',' ' '); do
		[ -n "$s" ] && out="${out:+$out }$s"
	done
	echo "$out"
}

_restart_dnsmasq_unlocked() {
	if [ "${FLOWPROXY_LOCK_METHOD:-}" = "flock" ]; then
		/etc/init.d/dnsmasq restart 9>&-
	else
		/etc/init.d/dnsmasq restart
	fi
}

_backup_dns_if_needed() {
	if ! uci -q get "$UCI_CONFIG.dns_backup" >/dev/null; then
		local old_noresolv=$(uci -q get dhcp.@dnsmasq[0].noresolv)
		local old_dns_redirect=$(uci -q get dhcp.@dnsmasq[0].dns_redirect)
		local old_filter_aaaa=$(uci -q get dhcp.@dnsmasq[0].filter_aaaa)
		local old_cachesize=$(uci -q get dhcp.@dnsmasq[0].cachesize)
		local old_servers=$(uci -q get dhcp.@dnsmasq[0].server | tr '\n ' ',,' | sed 's/,,*/,/g; s/^,//; s/,$//')

		log_msg debug "Backing up DNS: noresolv=${old_noresolv:-empty}, redirect=${old_dns_redirect:-empty}, filter_aaaa=${old_filter_aaaa:-empty}, cachesize=${old_cachesize:-empty}, servers=${old_servers:-empty}"

		uci set "$UCI_CONFIG.dns_backup=dns_backup"
		[ -n "$old_noresolv" ] && uci set "$UCI_CONFIG.dns_backup.noresolv=$old_noresolv"
		[ -n "$old_dns_redirect" ] && uci set "$UCI_CONFIG.dns_backup.dns_redirect=$old_dns_redirect"
		[ -n "$old_filter_aaaa" ] && uci set "$UCI_CONFIG.dns_backup.filter_aaaa=$old_filter_aaaa"
		uci set "$UCI_CONFIG.dns_backup.filter_aaaa_saved=1"
		[ -n "$old_cachesize" ] && uci set "$UCI_CONFIG.dns_backup.cachesize=$old_cachesize"
		uci set "$UCI_CONFIG.dns_backup.cachesize_saved=1"
		[ -n "$old_servers" ] && uci set "$UCI_CONFIG.dns_backup.servers=$old_servers"
		uci commit "$UCI_CONFIG" || return 1
	else
		local need_commit=0
		if [ "$(uci -q get "$UCI_CONFIG.dns_backup.filter_aaaa_saved")" != "1" ]; then
			# 兼容旧版本已存在的 dns_backup，补充备份 filter_aaaa
			local cur_fa=$(uci -q get dhcp.@dnsmasq[0].filter_aaaa)
			[ -n "$cur_fa" ] && uci set "$UCI_CONFIG.dns_backup.filter_aaaa=$cur_fa"
			uci set "$UCI_CONFIG.dns_backup.filter_aaaa_saved=1"
			need_commit=1
		fi
		if [ "$(uci -q get "$UCI_CONFIG.dns_backup.cachesize_saved")" != "1" ]; then
			# 兼容旧版本已存在的 dns_backup，补充备份 cachesize
			local cur_cs=$(uci -q get dhcp.@dnsmasq[0].cachesize)
			[ -n "$cur_cs" ] && uci set "$UCI_CONFIG.dns_backup.cachesize=$cur_cs"
			uci set "$UCI_CONFIG.dns_backup.cachesize_saved=1"
			need_commit=1
		fi
		[ "$need_commit" = "1" ] && { uci commit "$UCI_CONFIG" || return 1; }
	fi
	return 0
}

_apply_dnsmasq_config() {
	local target_noresolv="$1"
	local target_redirect="$2"
	local target_servers_norm="$3"
	local delete_redirect_if_empty="$4"
	local target_filter_aaaa="$5"
	local delete_fa_if_empty="$6"
	local target_cachesize="$7"
	local delete_cs_if_empty="$8"

	local cur_noresolv=$(uci -q get dhcp.@dnsmasq[0].noresolv)
	local cur_redirect=$(uci -q get dhcp.@dnsmasq[0].dns_redirect)
	local cur_filter_aaaa=$(uci -q get dhcp.@dnsmasq[0].filter_aaaa)
	local cur_cachesize=$(uci -q get dhcp.@dnsmasq[0].cachesize)
	local cur_servers=$(_norm_server_list "$(uci -q get dhcp.@dnsmasq[0].server)")

	local redirect_match=0
	if [ "$delete_redirect_if_empty" = "1" ] && [ -z "$target_redirect" ]; then
		[ -z "$cur_redirect" ] && redirect_match=1
	else
		[ "$cur_redirect" = "$target_redirect" ] && redirect_match=1
	fi

	local fa_match=0
	if [ "$delete_fa_if_empty" = "1" ] && [ -z "$target_filter_aaaa" ]; then
		[ -z "$cur_filter_aaaa" ] && fa_match=1
	else
		[ "$cur_filter_aaaa" = "$target_filter_aaaa" ] && fa_match=1
	fi

	local cs_match=0
	if [ "$delete_cs_if_empty" = "1" ] && [ -z "$target_cachesize" ]; then
		[ -z "$cur_cachesize" ] && cs_match=1
	else
		[ "$cur_cachesize" = "$target_cachesize" ] && cs_match=1
	fi

	if [ "$cur_noresolv" = "$target_noresolv" ] && [ "$redirect_match" = "1" ] && [ "$fa_match" = "1" ] && [ "$cs_match" = "1" ] && [ "$cur_servers" = "$target_servers_norm" ]; then
		log_msg debug "DNS configuration already matches target, skipping commit and dnsmasq restart"
		return 0
	fi

	if [ -n "$target_noresolv" ]; then
		uci set dhcp.@dnsmasq[0].noresolv="$target_noresolv"
	else
		uci -q delete dhcp.@dnsmasq[0].noresolv
	fi

	if [ -n "$target_redirect" ]; then
		uci set dhcp.@dnsmasq[0].dns_redirect="$target_redirect"
	elif [ "$delete_redirect_if_empty" = "1" ]; then
		uci -q delete dhcp.@dnsmasq[0].dns_redirect
	fi

	if [ -n "$target_filter_aaaa" ]; then
		uci set dhcp.@dnsmasq[0].filter_aaaa="$target_filter_aaaa"
	elif [ "$delete_fa_if_empty" = "1" ]; then
		uci -q delete dhcp.@dnsmasq[0].filter_aaaa
	fi

	if [ -n "$target_cachesize" ]; then
		uci set dhcp.@dnsmasq[0].cachesize="$target_cachesize"
	elif [ "$delete_cs_if_empty" = "1" ]; then
		uci -q delete dhcp.@dnsmasq[0].cachesize
	fi

	uci -q delete dhcp.@dnsmasq[0].server
	if [ -n "$target_servers_norm" ]; then
		local s
		for s in $target_servers_norm; do
			[ -n "$s" ] && uci add_list dhcp.@dnsmasq[0].server="$s"
		done
	fi

	uci commit dhcp || return 1
	_restart_dnsmasq_unlocked
}

dns_override_needed() {
	local enabled=$(uci -q get "$UCI_CONFIG.global.enabled")
	local dns_proxy_enabled=$(uci -q get "$UCI_CONFIG.global.dns_proxy_enabled")
	local ipv6_mode=$(uci -q get "$UCI_CONFIG.global.ipv6_mode"); ipv6_mode="${ipv6_mode:-ignore}"
	[ "${enabled:-0}" = "1" ] || return 1
	[ "${dns_proxy_enabled:-0}" = "1" ] && return 0
	[ "$ipv6_mode" = "filter_aaaa" ] || [ "$ipv6_mode" = "reject_wan" ] && return 0
	return 1
}

setup_dns() {
	local enabled=$(uci -q get "$UCI_CONFIG.global.enabled")
	local dns_proxy_enabled=$(uci -q get "$UCI_CONFIG.global.dns_proxy_enabled"); dns_proxy_enabled="${dns_proxy_enabled:-0}"
	local fakeip_enabled=$(uci -q get "$UCI_CONFIG.global.fakeip_enabled"); fakeip_enabled="${fakeip_enabled:-0}"
	local ipv6_mode=$(uci -q get "$UCI_CONFIG.global.ipv6_mode"); ipv6_mode="${ipv6_mode:-ignore}"
	local proxy_server_dns_port=$(uci -q get "$UCI_CONFIG.global.proxy_server_dns_port"); proxy_server_dns_port="${proxy_server_dns_port:-53}"
	local proxy_server_ip_addr=$(uci -q get "$UCI_CONFIG.global.proxy_server_ip_addr")

	if ! dns_override_needed; then
		cleanup_dns
		return $?
	fi

	if [ "$dns_proxy_enabled" = "1" ] && [ -z "$proxy_server_ip_addr" ]; then
		log_msg error "proxy_server_ip_addr not configured, cannot setup DNS"
		return 1
	fi

	_backup_dns_if_needed || return 1

	local bk_noresolv=$(uci -q get "$UCI_CONFIG.dns_backup.noresolv")
	local bk_redirect=$(uci -q get "$UCI_CONFIG.dns_backup.dns_redirect")
	local bk_servers=$(_norm_server_list "$(uci -q get "$UCI_CONFIG.dns_backup.servers")")
	local bk_filter_aaaa=$(uci -q get "$UCI_CONFIG.dns_backup.filter_aaaa")
	local bk_cachesize=$(uci -q get "$UCI_CONFIG.dns_backup.cachesize")

	local tgt_noresolv tgt_redirect tgt_servers del_redir tgt_fa del_fa tgt_cs del_cs
	if [ "$dns_proxy_enabled" = "1" ]; then
		log_msg info "Setting up DNS redirection to $proxy_server_ip_addr#$proxy_server_dns_port (fakeip_nocache=$fakeip_enabled, ipv6_mode=$ipv6_mode)..."
		tgt_noresolv="1"
		tgt_redirect="0"
		tgt_servers="${proxy_server_ip_addr}#${proxy_server_dns_port}"
		del_redir="0"
	else
		tgt_noresolv="${bk_noresolv:-0}"
		tgt_redirect="$bk_redirect"
		tgt_servers="$bk_servers"
		del_redir="1"
	fi

	if [ "$ipv6_mode" = "filter_aaaa" ] || [ "$ipv6_mode" = "reject_wan" ]; then
		tgt_fa="1"
		del_fa="0"
	else
		tgt_fa="$bk_filter_aaaa"
		del_fa="1"
	fi

	if [ "$dns_proxy_enabled" = "1" ] && [ "$fakeip_enabled" = "1" ]; then
		tgt_cs="0"
		del_cs="0"
	else
		tgt_cs="$bk_cachesize"
		del_cs="1"
	fi

	log_msg debug "Applying DNS target: noresolv=$tgt_noresolv, redirect=${tgt_redirect:-empty}, filter_aaaa=${tgt_fa:-empty}, cachesize=${tgt_cs:-empty}, server=${tgt_servers:-empty}"
	_apply_dnsmasq_config "$tgt_noresolv" "$tgt_redirect" "$tgt_servers" "$del_redir" "$tgt_fa" "$del_fa" "$tgt_cs" "$del_cs"
}

restore_dnsmasq_from_backup() {
	if uci -q get "$UCI_CONFIG.dns_backup" >/dev/null; then
		log_msg info "Restoring original DNS configuration to dnsmasq..."

		local noresolv=$(uci -q get "$UCI_CONFIG.dns_backup.noresolv")
		local dns_redirect=$(uci -q get "$UCI_CONFIG.dns_backup.dns_redirect")
		local filter_aaaa=$(uci -q get "$UCI_CONFIG.dns_backup.filter_aaaa")
		local cachesize=$(uci -q get "$UCI_CONFIG.dns_backup.cachesize")
		local servers=$(uci -q get "$UCI_CONFIG.dns_backup.servers")
		local servers_norm=$(_norm_server_list "$servers")

		noresolv="${noresolv:-0}"
		log_msg debug "Restoring DNS values: noresolv=$noresolv, redirect=${dns_redirect:-empty}, filter_aaaa=${filter_aaaa:-empty}, cachesize=${cachesize:-empty}, servers=${servers_norm:-empty}"

		_apply_dnsmasq_config "$noresolv" "$dns_redirect" "$servers_norm" "1" "$filter_aaaa" "1" "$cachesize" "1" || return 1
	fi
	return 0
}

cleanup_dns() {
	if uci -q get "$UCI_CONFIG.dns_backup" >/dev/null; then
		restore_dnsmasq_from_backup || return 1
		uci delete "$UCI_CONFIG.dns_backup"
		uci commit "$UCI_CONFIG"
	fi
	return 0
}

_is_valid_cron_expr() {
	local expr="$1"
	local f1 f2 f3 f4 f5 extra
	read -r f1 f2 f3 f4 f5 extra << EOF
$expr
EOF
	[ -n "$f5" ] && [ -z "$extra" ] || return 1
	local f
	for f in "$f1" "$f2" "$f3" "$f4" "$f5"; do
		case "$f" in
			''|*[!0-9*,/-]*) return 1 ;;
		esac
	done
	return 0
}

remove_chnroute_cron() {
	[ ! -f "$CRON_FILE" ] && return 0
	grep -qF "$CRON_TAG" "$CRON_FILE" 2>/dev/null || return 0
	local tmp="${CRON_FILE}.flowproxy.$$"
	grep -vF "$CRON_TAG" "$CRON_FILE" > "$tmp" 2>/dev/null
	mv -f "$tmp" "$CRON_FILE"
	if [ -x /etc/init.d/cron ]; then
		if [ "${FLOWPROXY_LOCK_METHOD:-}" = "flock" ]; then
			/etc/init.d/cron reload 9>&- >/dev/null 2>&1 || true
		else
			/etc/init.d/cron reload >/dev/null 2>&1 || true
		fi
	fi
	log_msg info "Removed chnroute auto-update cron entry"
	return 0
}

sync_chnroute_cron() {
	local enabled=$(uci -q get "$UCI_CONFIG.global.enabled")
	local auto_update=$(uci -q get "$UCI_CONFIG.chnroute_dst_ip_v4.auto_update")
	local cron_expr=$(uci -q get "$UCI_CONFIG.chnroute_dst_ip_v4.update_cron")
	cron_expr="${cron_expr:-0 4 * * 1}"

	if [ "${enabled:-0}" != "1" ] || [ "${auto_update:-0}" != "1" ]; then
		remove_chnroute_cron
		return 0
	fi

	if ! _is_valid_cron_expr "$cron_expr"; then
		log_msg warn "Invalid chnroute update_cron expression '$cron_expr', skipping cron registration"
		remove_chnroute_cron
		return 0
	fi

	local desired="${cron_expr} ${UPDATE_CHNROUTE_SCRIPT} >/dev/null 2>&1 ${CRON_TAG}"
	mkdir -p "$(dirname "$CRON_FILE")"
	touch "$CRON_FILE"

	local current=$(grep -F "$CRON_TAG" "$CRON_FILE" 2>/dev/null | head -n 1)
	if [ "$current" = "$desired" ]; then
		return 0
	fi

	local tmp="${CRON_FILE}.flowproxy.$$"
	grep -vF "$CRON_TAG" "$CRON_FILE" > "$tmp" 2>/dev/null
	echo "$desired" >> "$tmp"
	mv -f "$tmp" "$CRON_FILE"

	if [ -x /etc/init.d/cron ]; then
		if [ "${FLOWPROXY_LOCK_METHOD:-}" = "flock" ]; then
			/etc/init.d/cron restart 9>&- >/dev/null 2>&1 || true
		else
			/etc/init.d/cron restart >/dev/null 2>&1 || true
		fi
	fi
	log_msg info "Scheduled chnroute auto-update: $cron_expr"
	return 0
}

do_degrade() {
	local proxy_ip=$(uci -q get "$UCI_CONFIG.global.proxy_server_ip_addr")
	log_msg warn "Proxy server ${proxy_ip:-unknown} unreachable, hot-degrading FlowProxy to direct mode..."
	# 先写入降级标记，避免 RPCD 状态自愈误删 STATE_FILE
	touch "$DEGRADED_FILE"
	delete_route
	delete_nft
	# 热降级：仅从 flowproxy.dns_backup 读取并还原 dnsmasq，保留 UCI 备份不改写 flowproxy
	restore_dnsmasq_from_backup
	log_msg warn "FlowProxy hot-degraded to direct mode (monitoring remains active)"
}

do_recover() {
	local proxy_ip=$(uci -q get "$UCI_CONFIG.global.proxy_server_ip_addr")
	log_msg info "Proxy server ${proxy_ip:-unknown} is online, hot-recovering FlowProxy..."
	apply_sysctl_tuning
	restore_nft_rules || return 1
	add_route || { delete_nft; return 1; }
	setup_dns || { restore_dnsmasq_from_backup; delete_route; delete_nft; return 1; }
	rm -f "$DEGRADED_FILE"
	log_msg info "FlowProxy hot-recovered to active proxy mode"
	return 0
}
