#!/bin/sh
# Foreground daemon launcher for OpenWrt procd (execs in-place so procd supervises the exact daemon PID)

INST_ID="$1"
LN_NAME="$2"
OUTPUT_LOG="$3"
shift 3

[ "$#" -gt 0 ] || exit 1
BIN_PATH="$1"
shift

CONFIG="kwall"
TMP_PATH="/tmp/etc/${CONFIG}"

case "$LN_NAME" in
	sing-box*|chinadns_ng*|dnsmasq*)
		if [ -w "/proc/$$/oom_score_adj" ]; then
			printf '%s' "-500" > "/proc/$$/oom_score_adj" 2>/dev/null || true
		fi
		;;
esac

# Self-heal TUN table-106 routing & guard against procd respawn exhaustion when sing-box_global crashes mid-run
if [ "$INST_ID" = "sing-box_global" ] && [ -r "${TMP_PATH}/var" ]; then
	_nft_rdy=$(sed -n 's/^NFT_READY=//p' "${TMP_PATH}/var" 2>/dev/null | tail -n 1 | tr -d '"'"'"'')
	_tun_mod=$(sed -n 's/^ACTIVE_TUN_MODE=//p' "${TMP_PATH}/var" 2>/dev/null | tail -n 1 | tr -d '"'"'"'')
	if [ "$_nft_rdy" = "1" ]; then
		_rs_file="${TMP_PATH}/procd_sb_respawn.state"
		_now_s=$(date +%s 2>/dev/null || echo 0)
		_prev_ts=0
		_prev_cnt=0
		_win_ts=0
		if [ -r "$_rs_file" ]; then
			read -r _prev_ts _prev_cnt _win_ts < "$_rs_file" 2>/dev/null || true
		fi
		case "$_prev_ts:$_prev_cnt" in
			[0-9]*:[0-9]*) ;;
			*) _prev_ts=0; _prev_cnt=0; _win_ts=0 ;;
		esac
		case "${_win_ts:-0}" in
			''|*[!0-9]*) _win_ts=0 ;;
		esac
		[ "${_win_ts:-0}" -gt 0 ] 2>/dev/null || _win_ts="$_prev_ts"
		if [ "${_now_s:-0}" -gt 0 ] && [ "${_win_ts:-0}" -gt 0 ] && [ $((_now_s - _win_ts)) -ge 0 ] && [ $((_now_s - _win_ts)) -lt 3600 ] 2>/dev/null; then
			_cur_cnt=$((_prev_cnt + 1))
		else
			_cur_cnt=1
			_win_ts="${_now_s:-0}"
		fi
		printf '%s %s %s\n' "${_now_s:-0}" "$_cur_cnt" "${_win_ts:-0}" > "$_rs_file" 2>/dev/null || true
		if [ "$_cur_cnt" -ge 4 ] 2>/dev/null; then
			_app_sh="/usr/share/${CONFIG}/app.sh"
			if [ ! -f "$_app_sh" ]; then
				_sdir="$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd)"
				[ -f "${_sdir}/app.sh" ] && _app_sh="${_sdir}/app.sh"
			fi
			if [ -f "$_app_sh" ]; then
				(
					_gw="${KWALL_RESPAWN_GUARD_WAIT:-5}"
					[ "${_gw:-0}" -gt 0 ] 2>/dev/null && sleep "$_gw"
					sh "$_app_sh" check_emergency_fallback
				) </dev/null >/dev/null 2>&1 &
			fi
		fi
	fi
	if [ "$_nft_rdy" = "1" ] && [ -n "$_tun_mod" ]; then
		(
			_tw=0
			while [ "$_tw" -lt 30 ] && ! ip link show kwl-tun >/dev/null 2>&1; do
				lua -e 'require("nixio").nanosleep(0, 80000000)' 2>/dev/null || sleep 1
				_tw=$((_tw + 1))
			done
			if ip link show kwl-tun >/dev/null 2>&1; then
				ip link set kwl-tun up 2>/dev/null
				sysctl -w net.ipv4.conf.kwl-tun.rp_filter=0 >/dev/null 2>&1
				ip route replace blackhole default table 106 metric 65535 2>/dev/null
				ip route replace default dev kwl-tun table 106 2>/dev/null
				ip rule del fwmark 0x4b000032/0xff0000ff table 106 2>/dev/null
				ip rule add fwmark 0x4b000032/0xff0000ff table 106 pref 106 2>/dev/null
				if [ "$(uci -q get ${CONFIG}.@global_forwarding[0].ipv6_tproxy || echo 0)" = "1" ]; then
					sysctl -w net.ipv6.conf.kwl-tun.disable_ipv6=0 >/dev/null 2>&1
					ip -6 route replace blackhole default table 106 metric 65535 2>/dev/null
					ip -6 route replace default dev kwl-tun table 106 2>/dev/null
					ip -6 rule del fwmark 0x4b000032/0xff0000ff table 106 2>/dev/null
					ip -6 rule add fwmark 0x4b000032/0xff0000ff table 106 pref 106 2>/dev/null
				fi
			fi
		) </dev/null >/dev/null 2>&1 &
	fi
fi

if [ -n "$OUTPUT_LOG" ] && [ "$OUTPUT_LOG" != "/dev/null" ]; then
	mkdir -p "$(dirname "$OUTPUT_LOG")" >/dev/null 2>&1 || true
	[ ! -f "$OUTPUT_LOG" ] && { : > "$OUTPUT_LOG" 2>/dev/null || true; }
	exec </dev/null >>"$OUTPUT_LOG" 2>&1
else
	exec </dev/null >/dev/null 2>&1
fi

case "$LN_NAME" in
	sing-box*)
		if [ -z "${GOMEMLIMIT:-}" ] && [ -r /proc/meminfo ]; then
			_mem_kb=$(awk '/^MemTotal:/ {print $2; exit}' /proc/meminfo 2>/dev/null)
			if [ -n "$_mem_kb" ] && [ "$_mem_kb" -gt 0 ] && [ "$_mem_kb" -le 560000 ] 2>/dev/null; then
				_mem_mib=$(( (_mem_kb * 45) / 102400 ))
				[ "$_mem_mib" -lt 96 ] && _mem_mib=96
				[ "$_mem_mib" -gt 240 ] && _mem_mib=240
				GOMEMLIMIT="${_mem_mib}MiB"
				export GOMEMLIMIT
			fi
		fi
		if [ -z "${TZ:-}" ] && [ -r /usr/share/kwall/utils.sh ]; then
			_go_tz=$(. /usr/share/kwall/utils.sh >/dev/null 2>&1; ensure_go_core_tz 2>/dev/null || true)
			if [ -n "$_go_tz" ]; then
				TZ="$_go_tz"
				export TZ
			fi
		fi
		_dgid="${DIRECT_GID:-9922}"
		if [ -r "${TMP_PATH}/var" ]; then
			_cg=$(sed -n 's/^DIRECT_GID=//p' "${TMP_PATH}/var" 2>/dev/null | tail -n 1 | tr -d '"'"'"'')
			[ -n "$_cg" ] && _dgid="$_cg"
		fi
		_setgid_lua="/usr/share/${CONFIG}/setgid_exec.lua"
		if [ ! -f "$_setgid_lua" ]; then
			_self_dir="$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd)"
			[ -f "${_self_dir}/setgid_exec.lua" ] && _setgid_lua="${_self_dir}/setgid_exec.lua"
		fi
		exec lua "$_setgid_lua" "$_dgid" "$BIN_PATH" "$@"
		;;
	*)
		exec "$BIN_PATH" "$@"
		;;
esac
