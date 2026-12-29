#!/bin/sh

DIR="$(cd "$(dirname "$0")" && pwd)"
. $DIR/utils.sh
LOCK_FILE=${LOCK_PATH}/${CONFIG}_monitor.lock

MAX_RESTART_COUNT=10
FAST_FAIL_THRESHOLD=4
RESTART_STATS_DIR="${TMP_PATH}/script_rstats"
mkdir -p "$RESTART_STATS_DIR"

[ "$(get_cache_var "ENABLED_DEFAULT_ACL")" != 1 ] && [ "$(get_cache_var "SOCKS_ENABLED")" != 1 ] && exit 1
ENABLED=$(config_n_get @global_delay[0] start_daemon 0)
[ "$ENABLED" != 1 ] && exit 1
exec 9>"$LOCK_FILE"
flock -n 9 || exit 0
# Short initial settle delay (8s instead of 58s) so early boot crash loops heal in ~24s instead of ~10m
sleep 8 9>&-
LOG_MAX_BYTES=$((1024 * 1024))
LOG_KEEP_LINES=600
if [ -r /proc/meminfo ]; then
	_mon_mem_kb=$(awk '/^MemTotal:/ {print $2; exit}' /proc/meminfo 2>/dev/null)
	if [ -n "$_mon_mem_kb" ] && [ "$_mon_mem_kb" -gt 0 ] && [ "$_mon_mem_kb" -lt 262144 ] 2>/dev/null; then
		LOG_MAX_BYTES=$((512 * 1024))
		LOG_KEEP_LINES=400
	fi
fi

trim_oversized_ram_logs() {
	local _lf _sz _tmp
	for _lf in "/tmp/log/${CONFIG}.log" "${TMP_PATH}/acl/default/global.log" "${TMP_PATH}/acl/default/chinadns_ng.log" "${TMP_PATH}/socks_failover.log"; do
		[ -f "$_lf" ] || continue
		_sz=$(wc -c < "$_lf" 2>/dev/null | tr -d ' ')
		case "$_sz" in ''|*[!0-9]*) _sz=0 ;; esac
		if [ "$_sz" -gt "$LOG_MAX_BYTES" ]; then
			_tmp="${_lf}.trim.$$"
			if tail -n "$LOG_KEEP_LINES" "$_lf" > "$_tmp" 2>/dev/null; then
				# Overwrite inode in-place so O_APPEND daemon FDs keep writing without orphan tmpfs leaks or NUL holes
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
}

last_cleanup_date=$(date +%Y%m%d)
_in_fast_verify=0
check_expired_trace_session() {
	local _tf="${TMP_PATH}/trace_session.json"
	[ -f "$_tf" ] || return 0
	local _until _now
	_until=$(sed -n 's/.*"until_ts"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$_tf" 2>/dev/null | head -n 1)
	_now=$(date +%s 2>/dev/null)
	case "$_until:$_now" in
		[0-9]*:[0-9]*)
			if [ "$_now" -ge "$_until" ] 2>/dev/null; then
				rm -f "$_tf" 2>/dev/null || true
				echolog "排障录制会话：10 分钟限时 Debug 录制已到期，自动恢复默认日志级别 (Warn)。"
				(/etc/init.d/kwall restart) </dev/null >/dev/null 2>&1 &
			fi
			;;
	esac
}

while [ "$ENABLED" -eq 1 ]; do
	if [ "$(get_cache_var "ENABLED_DEFAULT_ACL")" != "1" ] && [ "$(get_cache_var "SOCKS_ENABLED")" != "1" ]; then
		break
	fi
	if [ "$(config_n_get @global_delay[0] start_daemon 0)" != "1" ]; then
		break
	fi
	if [ "$_in_fast_verify" -eq 0 ]; then
		trim_oversized_ram_logs
		check_expired_trace_session
	fi
	_any_restarted=0
	for file in "$TMP_SCRIPT_FUNC_PATH"/*; do
		[ -f "$file" ] || continue
		_restarted=0
		(
			exec 8>"${LOCK_PATH}/${CONFIG}_dnsmasq_sync.lock"
			flock -x 8
			[ -f "$file" ] || exit 0
			{
				IFS= read -r pid
				IFS= read -r start_time
			} < "$file"
			cmd=$(sed '1,2d' "$file")
			[ -z "$cmd" ] && exit 0

			filename=$(basename "$file")
			stats_file="${RESTART_STATS_DIR}/${filename}.count"
			rapid_file="${RESTART_STATS_DIR}/${filename}.rapid"
			if [ -s "$stats_file" ]; then
				read restart_count < "$stats_file"
				case "$restart_count" in ''|*[!0-9]*) restart_count=0 ;; esac
			else
				restart_count=0
			fi
			if [ -s "$rapid_file" ]; then
				read rapid_count < "$rapid_file"
				case "$rapid_count" in ''|*[!0-9]*) rapid_count=0 ;; esac
			else
				rapid_count=0
			fi

			current_start_time=$(get_process_start_time "$pid")
			if [ -n "$current_start_time" ] && [ "$current_start_time" = "$start_time" ]; then
				# Reset rapid crash streak once the daemon has survived a full steady-state cycle
				if [ "$_in_fast_verify" -eq 0 ] && [ "$rapid_count" -gt 0 ]; then
					rm -f "$rapid_file" 2>/dev/null || true
				fi
				exit 0
			fi

			# Process died: trigger fast emergency bypass if rapid consecutive crashes >= FAST_FAIL_THRESHOLD (or daily >= MAX_RESTART_COUNT)
			if [ "$rapid_count" -ge "$FAST_FAIL_THRESHOLD" ] || [ "$restart_count" -ge "$MAX_RESTART_COUNT" ]; then
				if [ ! -f "${TMP_PATH}/core_emergency_fallback" ]; then
					case "$cmd" in
						*"/acl/default/global.json"*|*"dnsmasq_default"*|*"/acl/default/chinadns_ng.conf"*)
							exec 7>"${LOCK_PATH}/${CONFIG}.lock" 2>/dev/null
							if flock -n 7 2>/dev/null; then
								printf '%s|%s\n' "$(date +%s 2>/dev/null || echo 1)" "$filename" > "${TMP_PATH}/core_emergency_fallback"
								[ -f "/usr/share/${CONFIG}/nftables.sh" ] && sh "/usr/share/${CONFIG}/nftables.sh" stop 7>&- >/dev/null 2>&1
								nft delete table inet kwall >/dev/null 2>&1 || true
								for _dconf in /tmp/dnsmasq.d/dnsmasq-${CONFIG}.conf /tmp/dnsmasq.*.d/dnsmasq-${CONFIG}.conf "${TMP_PATH}/acl/default/dnsmasq.conf"; do
									[ -e "$_dconf" ] && rm -rf "$_dconf" 2>/dev/null
								done
								_g_dpath="${TMP_PATH}/acl/default/dnsmasq.d"
								if uci -q get dhcp.@dnsmasq[0].addnmount 2>/dev/null | grep -qF "$_g_dpath"; then
									uci -q del_list dhcp.@dnsmasq[0].addnmount="$_g_dpath"
									uci -q commit dhcp
								fi
								rm -rf "$_g_dpath" 2>/dev/null
								/etc/init.d/dnsmasq reload 7>&- >/dev/null 2>&1 || killall -HUP dnsmasq 2>/dev/null || true
								echolog "故障自愈保护：核心进程 [${filename}] 连续崩溃(${rapid_count}次快速崩溃/累计${restart_count}次)，已秒级熔断旁路 DNS 与透明转发劫持，保障局域网基础直连不断网！"
								KW_FN="$filename" KW_RC="$rapid_count" KW_TC="$restart_count" lua -e "local api = require 'luci.kwall.api'; pcall(api.record_logbook_event, 'engine.emergency_bypass', 'error', os.getenv('KW_FN') or 'core', string.format('触发 KW-SAFE-001 故障熔断：进程 [%s] 连续异常退出（快速 %s 次 / 累计 %s 次），已自动卸载防火墙透明劫持恢复直连。', os.getenv('KW_FN') or 'core', os.getenv('KW_RC') or '0', os.getenv('KW_TC') or '0'), true)" >/dev/null 2>&1
								flock -u 7 2>/dev/null || true
							fi
							exec 7>&- 2>/dev/null || true
							;;
					esac
				fi
				exit 0
			fi

			restart_count=$((restart_count + 1))
			rapid_count=$((rapid_count + 1))
			echo "$restart_count" > "$stats_file"
			echo "$rapid_count" > "$rapid_file"
			echolog "进程守护：检测到进程 [${filename}] 异常退出，正在执行第 ${restart_count}/${MAX_RESTART_COUNT} 次自动拉起 (连续快速恢复 ${rapid_count}/${FAST_FAIL_THRESHOLD})..."
			KW_FN="$filename" KW_TC="$restart_count" lua -e "local api = require 'luci.kwall.api'; pcall(api.record_logbook_event, 'daemon.crash_recover', 'warn', os.getenv('KW_FN') or 'daemon', string.format('守护进程检测到 [%s] 意外退出并完成自动拉起恢复（当日第 %s 次）。', os.getenv('KW_FN') or 'daemon', os.getenv('KW_TC') or '1'), false)" >/dev/null 2>&1
			if command -v nohup >/dev/null 2>&1; then
				pid=$(sh -c "nohup ${cmd} </dev/null 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- & echo \$!" 8>&- 9>&-)
			elif command -v setsid >/dev/null 2>&1; then
				pid=$(sh -c "setsid ${cmd} </dev/null 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- & echo \$!" 8>&- 9>&-)
			else
				pid=$(sh -c "${cmd} </dev/null 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- & echo \$!" 8>&- 9>&-)
			fi
			sleep 0.05 2>/dev/null || true
			{
				printf '%s\n' "$pid" "$(get_process_start_time "$pid")"
				printf '%s\n' "$cmd"
			} > "${file}.tmp.$$" && mv -f "${file}.tmp.$$" "$file"
			exit 2
		) || _restarted=$?
		if [ "$_restarted" -eq 2 ]; then
			_any_restarted=1
			sleep 1 9>&-
		fi
	done

	# 每天清理一次统计文件（跨天后执行一次；若已进入熔断降级态则保持现场直到用户重启修复）
	current_date=$(date +%Y%m%d)
	if [ "$current_date" != "$last_cleanup_date" ]; then
		[ ! -f "${TMP_PATH}/core_emergency_fallback" ] && rm -f "${RESTART_STATS_DIR:?}"/* 2>/dev/null
		last_cleanup_date="$current_date"
	fi

	if [ "$_any_restarted" -eq 1 ]; then
		# Fast 4s verification cadence right after a crash so crash loops trip emergency fallback in ~24s
		_in_fast_verify=1
		sleep 4 9>&-
	else
		_in_fast_verify=0
		sleep 55 9>&-
	fi
done
