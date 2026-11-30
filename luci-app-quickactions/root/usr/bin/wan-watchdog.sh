#!/bin/sh
# quickactions WAN failover watchdog.
# Runs from cron. Reads config from /etc/config/quickactions section 'failover'.

. /lib/functions.sh

config_load quickactions

cfg() {
	local v
	config_get v failover "$1" "$2"
	echo "$v"
}

ENABLED="$(cfg enabled 0)"
[ "$ENABLED" = "1" ] || exit 0

PRIMARY="$(cfg primary "")"
[ -z "$PRIMARY" ] && exit 0

CHECK_IPS="$(cfg check_ips "1.1.1.1 8.8.8.8")"
PING_TIMEOUT="$(cfg ping_timeout 5)"
FAIL_AT="$(cfg fail_threshold 2)"
REC_AT="$(cfg recover_threshold 1)"
TAILSCALE_RESTART="$(cfg tailscale_restart 0)"
FIREWALL_RESET="$(cfg firewall_reset 1)"
LOG_HEALTHY="$(cfg log_healthy 0)"

case "$PING_TIMEOUT" in ''|*[!0-9]*) PING_TIMEOUT=5 ;; esac
case "$FAIL_AT" in ''|*[!0-9]*) FAIL_AT=2 ;; esac
case "$REC_AT" in ''|*[!0-9]*) REC_AT=1 ;; esac
[ "$FAIL_AT" -lt 1 ] && FAIL_AT=1
[ "$REC_AT" -lt 1 ] && REC_AT=1

LOCK_FILE="/tmp/quickactions_wan_down.lock"
FAIL_FILE="/tmp/quickactions_wan_fails.count"
OK_FILE="/tmp/quickactions_wan_oks.count"

# Logical interface name -> kernel device name
phys_iface() {
	local log="$1" dev
	if [ -e "/sys/class/net/pppoe-$log" ]; then
		echo "pppoe-$log"
		return
	fi
	case "$log" in
		*pppoe*) [ -e "/sys/class/net/$log" ] && { echo "$log"; return; } ;;
	esac
	dev="$(uci -q get "network.$log.device")"
	[ -n "$dev" ] && [ -e "/sys/class/net/$dev" ] && { echo "$dev"; return; }
	echo "$log"
}

ping_ok() {
	local iface="$1" ip
	for ip in $CHECK_IPS; do
		ping -I "$iface" -c 1 -W "$PING_TIMEOUT" "$ip" >/dev/null 2>&1 && return 0
	done
	return 1
}

flush_ct() {
	if [ -e /proc/net/nf_conntrack ]; then
		echo f > /proc/net/nf_conntrack 2>/dev/null
	elif [ -e /proc/net/ip_conntrack ]; then
		echo f > /proc/net/ip_conntrack 2>/dev/null
	fi
}

PRIMARY_DEV="$(phys_iface "$PRIMARY")"

# Recovery mode: primary was marked down; verify consecutive healthy checks
if [ -f "$LOCK_FILE" ]; then
	ok_cnt=0
	[ -f "$OK_FILE" ] && ok_cnt="$(cat "$OK_FILE" 2>/dev/null)"
	case "$ok_cnt" in ''|*[!0-9]*) ok_cnt=0 ;; esac

	if ping_ok "$PRIMARY_DEV"; then
		ok_cnt=$((ok_cnt + 1))
		if [ "$ok_cnt" -ge "$REC_AT" ]; then
			rm -f "$LOCK_FILE" "$FAIL_FILE" "$OK_FILE"
			flush_ct
			logger -t quickactions-failover "PRIMARY $PRIMARY recovered; conntrack flushed"
			if [ "$TAILSCALE_RESTART" = "1" ] && [ -x /etc/init.d/tailscale ]; then
				(/etc/init.d/tailscale restart >/dev/null 2>&1) </dev/null >/dev/null 2>&1 &
			fi
		else
			echo "$ok_cnt" > "$OK_FILE"
		fi
	else
		echo 0 > "$OK_FILE"
	fi
	exit 0
fi

# Normal mode: check if primary is healthy
if ping_ok "$PRIMARY_DEV"; then
	rm -f "$FAIL_FILE"
	[ "$LOG_HEALTHY" = "1" ] && logger -t quickactions-failover "PRIMARY $PRIMARY HEALTHY"
	exit 0
fi

# Primary failed once
fail_cnt=0
[ -f "$FAIL_FILE" ] && fail_cnt="$(cat "$FAIL_FILE" 2>/dev/null)"
case "$fail_cnt" in ''|*[!0-9]*) fail_cnt=0 ;; esac
fail_cnt=$((fail_cnt + 1))
echo "$fail_cnt" > "$FAIL_FILE"

if [ "$fail_cnt" -ge "$FAIL_AT" ]; then
	touch "$LOCK_FILE"
	rm -f "$FAIL_FILE"
	flush_ct
	logger -t quickactions-failover "PRIMARY $PRIMARY DOWN after $FAIL_AT failures; failover engaged"
	if [ "$FIREWALL_RESET" = "1" ] && [ -x /etc/init.d/firewall ]; then
		/etc/init.d/firewall reload >/dev/null 2>&1 || /etc/init.d/firewall restart >/dev/null 2>&1
	fi
	if [ "$TAILSCALE_RESTART" = "1" ] && [ -x /etc/init.d/tailscale ]; then
		(sleep 15; /etc/init.d/tailscale restart >/dev/null 2>&1) </dev/null >/dev/null 2>&1 &
	fi
fi

exit 0
