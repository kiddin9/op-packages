#!/bin/sh

DIR="$(cd "$(dirname "$0")" && pwd)"
. $DIR/utils.sh
LOCK_FILE=${LOCK_PATH}/${CONFIG}_monitor.lock

MAX_RESTART_COUNT=10
RESTART_STATS_DIR="${TMP_PATH}/script_rstats"
mkdir -p "$RESTART_STATS_DIR"

[ "$(get_cache_var "ENABLED_DEFAULT_ACL")" != 1 ] && [ "$(get_cache_var "SOCKS_ENABLED")" != 1 ] && exit 1
ENABLED=$(config_n_get @global_delay[0] start_daemon 0)
[ "$ENABLED" != 1 ] && exit 1
exec 9>"$LOCK_FILE"
flock -n 9 || exit 0
sleep 58s 9>&-
last_cleanup_date=$(date +%Y%m%d)
while [ "$ENABLED" -eq 1 ]; do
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
			if [ -s "$stats_file" ]; then
				read restart_count < "$stats_file"
				[ -z "$restart_count" ] && restart_count=0
			else
				restart_count=0
			fi
			# 检查是否超过最大重启次数；若主全局核心彻底无法拉起，自动旁路 DNS 与透明劫持以保障家庭基础直连不断网
			if [ "$restart_count" -ge "$MAX_RESTART_COUNT" ]; then
				current_start_time=$(get_process_start_time "$pid")
				if { [ -z "$current_start_time" ] || [ "$current_start_time" != "$start_time" ]; } && [ ! -f "${TMP_PATH}/core_emergency_fallback" ]; then
					case "$cmd" in
						*"/acl/default/global.json"*|*"dnsmasq_default"*|*"/acl/default/chinadns_ng.conf"*)
							if ( exec 7>"${LOCK_PATH}/${CONFIG}.lock" && flock -n 7 ) 2>/dev/null; then
								printf '%s|%s\n' "$(date +%s 2>/dev/null || echo 1)" "$filename" > "${TMP_PATH}/core_emergency_fallback"
								[ -f "/usr/share/${CONFIG}/nftables.sh" ] && sh "/usr/share/${CONFIG}/nftables.sh" stop >/dev/null 2>&1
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
								/etc/init.d/dnsmasq reload >/dev/null 2>&1 || killall -HUP dnsmasq 2>/dev/null || true
								echolog "故障自愈保护：核心进程连续异常退出已达上限(${MAX_RESTART_COUNT}次)，已自动旁路 DNS 与透明转发劫持，保障局域网基础直连不断网！"
							fi
							;;
					esac
				fi
				exit 0
			fi

			current_start_time=$(get_process_start_time "$pid")
			if [ -z "$current_start_time" ] || [ "$current_start_time" != "$start_time" ]; then
				restart_count=$((restart_count + 1))
				echo "$restart_count" > "$stats_file"
				echolog "进程守护：检测到进程 [${filename}] 异常退出，正在执行第 ${restart_count}/${MAX_RESTART_COUNT} 次自动拉起..."
				if command -v nohup >/dev/null 2>&1; then
					pid=$(sh -c "nohup ${cmd} </dev/null >/dev/null 2>&1 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- & echo \$!" 8>&- 9>&-)
				elif command -v setsid >/dev/null 2>&1; then
					pid=$(sh -c "setsid ${cmd} </dev/null >/dev/null 2>&1 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- & echo \$!" 8>&- 9>&-)
				else
					pid=$(sh -c "${cmd} </dev/null >/dev/null 2>&1 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- & echo \$!" 8>&- 9>&-)
				fi
				sleep 0.05 2>/dev/null || true
				{
					printf '%s\n' "$pid" "$(get_process_start_time "$pid")"
					printf '%s\n' "$cmd"
				} > "${file}.tmp.$$" && mv -f "${file}.tmp.$$" "$file"
				exit 2
			fi
			exit 0
		) || _restarted=$?
		[ "$_restarted" -eq 2 ] && sleep 1 9>&-
	done

	# 每天清理一次统计文件（跨天后执行一次）
	current_date=$(date +%Y%m%d)
	if [ "$current_date" != "$last_cleanup_date" ]; then
		rm -f "${RESTART_STATS_DIR:?}"/* 2>/dev/null
		last_cleanup_date="$current_date"
	fi

	sleep 58s 9>&-
done
