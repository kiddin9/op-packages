#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
#
# TUN 模式下的 LAN DNS 配套。
#
# 本机 dnsmasq 会把 LAN 的 UDP/TCP 53 抓回自己（nft 表 inet dnsmasq 的
# DNSMASQ HIJACK），再拿运营商解析器出结果。这里给选定 LAN 设备单开一条路：
# 先把目的端口改写掉，那条只认 dport 53 的劫持规则就不再命中，因而不必改别人的
# 表和规则；新端口上是自己起的 dnsmasq，只往隧道解析器转发，不写系统 dhcp 配置。
set -eu
PATH=/usr/sbin:/usr/bin:/sbin:/bin
. /usr/share/usque/lib.sh

cmd=${1:-}
token=${2:-}
lan=${3:-}

case "$cmd" in on | off) : ;; *)
	echo 'usque: dns.sh on <token> <lan> | off <token>' >&2
	exit 1
	;;
esac

fail() {
	echo "$1" >&2
	exit 1
}

# 旧版在 dhcp 配置里加过一段，升级或恢复备份后要清掉
drop_legacy_section() {
	rm -f /etc/usque/dns-owner
	[ "$(uci -q get dhcp.usque_dns.instance)" = usque_dns ] || return 0
	uci -q delete dhcp.usque_dns
	uci commit dhcp
	/etc/init.d/dnsmasq reload > /dev/null 2>&1
}

port_listening() {
	netstat -lnu 2> /dev/null | grep -q ":$USQUE_DNS_PORT "
}

resolver_start() {
	dns_alive && return 0
	port_listening && return 1
	# fd 9 是路由锁，不能让常驻进程继承
	dnsmasq --conf-file=/dev/null --pid-file="$USQUE_DNS_PID" --port="$USQUE_DNS_PORT" \
		--interface="$lan" --except-interface=lo --bind-dynamic \
		--no-resolv --no-hosts --cache-size=0 --all-servers \
		--server="$USQUE_DNS_UPSTREAM" --server="$USQUE_DNS_UPSTREAM2" 9>&- || return 1
	# BusyBox 的 sleep 不吃小数，按秒重试
	i=0
	while [ "$i" -lt 5 ]; do
		port_listening && return 0
		sleep 1
		i=$((i + 1))
	done
	return 1
}

resolver_stop() {
	if dns_alive; then kill "$(cat "$USQUE_DNS_PID")" 2> /dev/null || true; fi
	i=0
	while dns_alive && [ "$i" -lt 5 ]; do
		sleep 1
		i=$((i + 1))
	done
	rm -f "$USQUE_DNS_PID"
}

nft_dns_off() {
	nft delete chain inet usque dnsnat > /dev/null 2>&1 || true
	nft delete chain inet usque dnsout > /dev/null 2>&1 || true
}

# 隧道解析器自己出网也要打标，否则会走原默认路由，等于没做
nft_dns_on() {
	nft_dns_off
	nft -f - << EOF
table inet usque {
	chain dnsnat {
		type nat hook prerouting priority dstnat - 10; policy accept;
		iifname "$lan" meta nfproto ipv4 udp dport 53 redirect to :$USQUE_DNS_PORT
		iifname "$lan" meta nfproto ipv4 tcp dport 53 redirect to :$USQUE_DNS_PORT
	}
	chain dnsout {
		type route hook output priority mangle; policy accept;
		ip daddr { $USQUE_DNS_UPSTREAM, $USQUE_DNS_UPSTREAM2 } udp dport 53 meta mark set $USQUE_MARK
		ip daddr { $USQUE_DNS_UPSTREAM, $USQUE_DNS_UPSTREAM2 } tcp dport 53 meta mark set $USQUE_MARK
	}
}
EOF
}

mkdir -p /var/run/usque
acquire_lock

if [ -f "$USQUE_ROUTE_STATE" ]; then
	read_route_state || fail dns_owner_state_invalid
	if [ -n "$token" ] && [ "$state_token" != "$token" ]; then
		[ "$cmd" = off ] && exit 0
		fail dns_instance_changed
	fi
elif [ "$cmd" = on ]; then
	fail dns_route_not_ready
fi

case "$cmd" in
on)
	valid_ifname "$lan" || fail dns_invalid_lan
	resolver_start || {
		resolver_stop
		fail dns_resolver_failed
	}
	nft_dns_on || {
		resolver_stop
		fail dns_firewall_failed
	}
	;;
off)
	nft_dns_off
	resolver_stop
	drop_legacy_section
	;;
esac
