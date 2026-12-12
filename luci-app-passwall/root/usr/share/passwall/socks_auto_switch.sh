#!/bin/sh

. /usr/share/passwall/utils.sh
APP_FILE=${APP_PATH}/app.sh

check_process() {
	while busybox pgrep -af "${CONFIG}/" | grep -E 'app\.sh.*(start|stop)|nftables\.sh|iptables\.sh|subscribe\.lua' >/dev/null; do
		sleep 4s 8>&- 9>&-
	done
}

now_epoch() {
	date +%s 2>/dev/null || echo 0
}

sleep_quarter_sec() {
	sleep 0.25 2>/dev/null 8>&- 9>&- || sleep 1 8>&- 9>&-
}

detect_curl_retry_flag() {
	if [ -z "$curl_retry_all_errors" ]; then
		if /usr/bin/curl --help all 2>/dev/null | grep -q "\-\-retry-all-errors"; then
			curl_retry_all_errors=1
		else
			curl_retry_all_errors=0
		fi
	fi
}

# Returns "<status>:<rtt_ms>", where HTTP 204 is normalized to 200.
test_url_rtt() {
	local url="$1"
	local try="${2:-1}"
	local timeout="${3:-3}"
	local extra_params="$4"

	detect_curl_retry_flag
	[ "$curl_retry_all_errors" = "1" ] && extra_params="--retry-all-errors ${extra_params}"

	local max_time=$((timeout + 3))
	local retry_max_time=$((max_time * (try + 1) + try))
	local raw
	raw=$(/usr/bin/curl -skIL -A 'Mozilla/5.0' -o /dev/null ${extra_params} \
		--connect-timeout "${timeout}" --max-time "${max_time}" \
		--retry "${try}" --retry-delay 1 --retry-max-time "${retry_max_time}" \
		-w "%{http_code}:%{time_starttransfer}" "$url" 2>/dev/null 8>&- 9>&-) || raw="000:0"

	printf '%s' "$raw" | awk -F: '{
		code = $1
		if (code == "204") code = "200"
		if (code == "" || length(code) < 3) code = "000"
		ms = int(($2 + 0) * 1000 + 0.5)
		if (code == "200" && ms < 1) ms = 1
		if (code != "200") ms = 0
		printf "%s:%d", code, ms
	}'
}

update_rtt_record() {
	local node_id="$1"
	local rtt_ms="$2"
	local stage="$3"
	[ -z "$node_id" ] && return
	local rtt_file="${TMP_PATH}/socks_auto_switch_${id}.rtt"
	local ts_str now_ts tmp_f
	ts_str=$(date '+%H:%M:%S')
	now_ts=$(now_epoch)
	tmp_f="${rtt_file}.tmp.$$"
	{
		if [ -f "$rtt_file" ]; then
			awk -F'|' -v nid="$node_id" '$1 != "" && $1 != nid { print $0 }' "$rtt_file" 2>/dev/null
		fi
		printf '%s|%s|%s|%s|%s\n' "$node_id" "${rtt_ms:-0}" "${stage:-http}" "$ts_str" "$now_ts"
	} > "$tmp_f" 2>/dev/null && mv -f "$tmp_f" "$rtt_file" 2>/dev/null
}

update_cooldown_record() {
	local node_id="$1"
	local is_ok="$2"
	[ -z "$node_id" ] && return
	local cd_file="${TMP_PATH}/socks_auto_switch_${id}.cd"
	local now_ts tmp_f prev_fails new_fails cd_until
	now_ts=$(now_epoch)
	tmp_f="${cd_file}.tmp.$$"
	if [ "$is_ok" = "1" ]; then
		if [ -f "$cd_file" ]; then
			awk -F'|' -v nid="$node_id" -v now="$now_ts" '$1 != "" && $1 != nid && ($3 + 0) > (now + 0) { print $0 }' "$cd_file" > "$tmp_f" 2>/dev/null
			mv -f "$tmp_f" "$cd_file" 2>/dev/null
		fi
		return
	fi
	prev_fails=0
	if [ -f "$cd_file" ]; then
		prev_fails=$(awk -F'|' -v nid="$node_id" '$1 == nid { print ($2 + 0); exit }' "$cd_file" 2>/dev/null)
		[ -z "$prev_fails" ] && prev_fails=0
	fi
	new_fails=$((prev_fails + 1))
	if [ "$new_fails" -ge 2 ]; then
		cd_until=$((now_ts + 900))
	else
		cd_until=0
	fi
	{
		if [ -f "$cd_file" ]; then
			awk -F'|' -v nid="$node_id" '$1 != "" && $1 != nid { print $0 }' "$cd_file" 2>/dev/null
		fi
		printf '%s|%d|%d\n' "$node_id" "$new_fails" "$cd_until"
	} > "$tmp_f" 2>/dev/null && mv -f "$tmp_f" "$cd_file" 2>/dev/null
}

# Returns "<result>:<rtt_ms>" (result: 0=ok, 1=proxy_fail, 2=wan_down)
test_proxy_rtt() {
	if [ "$(check_port_exists "$socks_port" tcp)" = "0" ]; then
		local wan_chk
		wan_chk=$(test_url_rtt "https://www.baidu.com" 1 2)
		if [ "${wan_chk%%:*}" = "200" ] || ping -c 2 -W 1 223.5.5.5 >/dev/null 2>&1 8>&- 9>&-; then
			printf '1:0'
		else
			printf '2:0'
		fi
		return
	fi

	local res status ms
	res=$(test_url_rtt "${probe_url}" "${retry_num}" "${connect_timeout}" "-x socks5h://127.0.0.1:${socks_port}")
	status="${res%%:*}"
	ms="${res#*:}"
	if [ "$status" = "200" ]; then
		printf '0:%s' "${ms:-1}"
		return
	fi

	local res2
	res2=$(test_url_rtt "https://www.baidu.com" "${retry_num}" "${connect_timeout}")
	if [ "${res2%%:*}" = "200" ]; then
		printf '1:0'
	else
		if ping -c 2 -W 1 223.5.5.5 >/dev/null 2>&1 8>&- 9>&-; then
			printf '1:0'
		else
			printf '2:0'
		fi
	fi
}

# Stage 2 real end-to-end HTTP 204 test for a single node.
# Prints measured integer RTT ms (>0) and exits 0 on success; prints 0 and exits 1 on failure.
test_node_rtt() {
	local node_id="$1"
	local reuse_now_node="$2"
	local reuse_now_rtt="$3"

	[ -z "$node_id" ] && { printf '0'; return 1; }
	[ "$(config_get_type "$node_id")" != "nodes" ] && { printf '0'; return 1; }

	# If candidate is already the healthy active node on socks_port, measure warm RTT directly without spawning a temp process
	if [ -n "$reuse_now_node" ] && [ "$node_id" = "$reuse_now_node" ] && [ "$(check_port_exists "$socks_port" tcp)" -gt 0 ]; then
		local live_res live_code live_ms
		live_res=$(test_url_rtt "${probe_url}" 1 "${connect_timeout}" "-x socks5h://127.0.0.1:${socks_port}")
		live_code="${live_res%%:*}"
		live_ms="${live_res#*:}"
		if [ "$live_code" = "200" ] && [ "${live_ms:-0}" -gt 0 ]; then
			update_rtt_record "$node_id" "$live_ms" "http"
			update_cooldown_record "$node_id" "1"
			printf '%s' "$live_ms"
			return 0
		elif [ "${reuse_now_rtt:-0}" -gt 0 ]; then
			printf '%s' "$reuse_now_rtt"
			return 0
		fi
	fi

	local test_flag="test_node_${id}_${node_id}"
	local out_ms
	out_ms=$(
		exec 9>&-
		local _type _address _port _username _password _tmp_port curlx res code ms waited _use_tables
		_type=$(echo $(config_n_get "${node_id}" type) | tr 'A-Z' 'a-z')
		[ -z "${_type}" ] && { printf '0'; exit 1; }

		if [ "${_type}" = "socks" ]; then
			_address=$(config_n_get "${node_id}" address)
			_port=$(config_n_get "${node_id}" port)
			[ -n "$_address" ] && [ -n "$_port" ] || { printf '0'; exit 1; }
			case "$_address" in
				\[*\]) ;;
				*:*) _address="[$_address]" ;;
			esac
			curlx="socks5h://${_address}:${_port}"
			_username=$(config_n_get "${node_id}" username)
			_password=$(config_n_get "${node_id}" password)
			set --
			[ -n "${_username}" ] && [ -n "${_password}" ] && set -- --proxy-user "${_username}:${_password}"
			/usr/bin/curl -skI -A 'Mozilla/5.0' -o /dev/null --connect-timeout 2 --max-time 4 "$@" -x "$curlx" "${probe_url}" >/dev/null 2>&1
			res=$(/usr/bin/curl -skIL -A 'Mozilla/5.0' -o /dev/null --connect-timeout "${connect_timeout}" --max-time $((connect_timeout + 3)) "$@" -x "$curlx" -w "%{http_code}:%{time_starttransfer}" "${probe_url}" 2>/dev/null) || res="000:0"
		else
			exec 8>"${LOCK_PATH}/${CONFIG}_socks_auto_switch_test.lock"
			flock -x 8 || { printf '0'; exit 1; }
			check_process
			_tmp_port=$(get_new_port 48800 tcp,udp) || { printf '0'; exit 1; }
			trap 'busybox pgrep -af "${TMP_PATH}/${test_flag}[._]" | awk "! /socks_auto_switch\\.sh/{print \$1}" | xargs -r kill -9 >/dev/null 2>&1; rm -f "$TMP_PATH/${test_flag}"*.*' EXIT INT TERM
			NO_REC_PROCESS=1 "$APP_FILE" run_socks flag="$test_flag" node="$node_id" bind=127.0.0.1 socks_port="$_tmp_port" config_file="${test_flag}.json" 8>&- >/dev/null 2>&1
			_use_tables=$(get_cache_var "USE_TABLES")
			[ -n "$_use_tables" ] && [ -s "$TMP_PATH/direct_node_list" ] && "${APP_PATH}/${_use_tables}.sh" filter_direct_node_list >/dev/null 2>&1 8>&-
			waited=0
			while [ "$waited" -lt 10 ]; do
				[ "$(check_port_exists "$_tmp_port" tcp)" -gt 0 ] && break
				sleep_quarter_sec
				waited=$((waited + 1))
			done
			if [ "$(check_port_exists "$_tmp_port" tcp)" -gt 0 ]; then
				flock -u 8 2>/dev/null
				exec 8>&-
			fi
			curlx="socks5h://127.0.0.1:${_tmp_port}"
			# Warm up proxy tunnel handshake once before timing HTTP 204 RTT
			/usr/bin/curl -skI -A 'Mozilla/5.0' -o /dev/null --connect-timeout "${connect_timeout}" --max-time $((connect_timeout + 2)) -x "$curlx" "${probe_url}" >/dev/null 2>&1 8>&-
			res=$(/usr/bin/curl -skIL -A 'Mozilla/5.0' -o /dev/null --connect-timeout "${connect_timeout}" --max-time $((connect_timeout + 3)) -x "$curlx" -w "%{http_code}:%{time_starttransfer}" "${probe_url}" 2>/dev/null 8>&-) || res="000:0"
			busybox pgrep -af "${TMP_PATH}/${test_flag}[._]" | awk '! /socks_auto_switch\.sh/{print $1}' | xargs -r kill -9 >/dev/null 2>&1
			rm -f "$TMP_PATH/${test_flag}"*.*
			trap - EXIT INT TERM
		fi

		printf '%s' "$res" | awk -F: '{
			code = $1
			if (code == "204") code = "200"
			ms = int(($2 + 0) * 1000 + 0.5)
			if (code == "200") {
				if (ms < 1) ms = 1
				printf "%d", ms
			} else {
				printf "0"
			}
		}'
	)
	if [ -n "$out_ms" ] && [ "$out_ms" -gt 0 ] 2>/dev/null; then
		update_rtt_record "$node_id" "$out_ms" "http"
		update_cooldown_record "$node_id" "1"
		printf '%s' "$out_ms"
		return 0
	fi
	update_rtt_record "$node_id" "0" "fail"
	update_cooldown_record "$node_id" "0"
	printf '0'
	return 1
}

perform_switch() {
	local target_node="$1"
	local expected_prev="$2"
	local switch_reason="$3"
	local target_rtt="$4"

	[ -z "$target_node" ] && return 1
	check_process

	# Guard against clobbering a concurrent manual UI switch
	if [ -n "$expected_prev" ]; then
		local live_cur
		live_cur=$(get_cache_var "${id}")
		if [ -n "$live_cur" ] && [ "$live_cur" != "$expected_prev" ]; then
			return 1
		fi
	fi

	local n_type n_rmk rtt_tag=""
	n_type=$(config_n_get "$target_node" type)
	n_rmk=$(config_n_get "$target_node" remarks)
	[ -n "$target_rtt" ] && [ "$target_rtt" -gt 0 ] 2>/dev/null && rtt_tag=" (${target_rtt}ms)"

	echolog "${log_prefix} ${switch_reason}【${n_type}：[${n_rmk}]】${rtt_tag}"
	if NO_REC_PROCESS=1 "$APP_FILE" socks_node_switch flag="$id" new_node="$target_node" 9>&-; then
		last_switch_ts=$(now_epoch)
		streak_node=""
		streak_count=0
		write_state_file "0" "${target_rtt:-0}"
		return 0
	fi
	echolog "${log_prefix} 切换至【${n_type}：[${n_rmk}]】失败！"
	return 1
}

write_state_file() {
	local st="$1"
	local rtt="$2"
	printf '%s|%s|%s|%s\n' "$(date '+%H:%M:%S')" "$st" "${rtt:-0}" "${strategy:-failover}" > "${TMP_PATH}/socks_auto_switch_${id}.state"
}

# Ordered manual sequential failover (used when strategy=failover and pool_mode=manual, or non-global socks instances)
try_switch_sequential() {
	local b_nodes="$1"
	local now_node="$2"
	local total tried new_node first_node found node cand_rtt

	if [ "$backup_node_num" -eq 1 ] && [ -n "$main_node" ] && [ "$b_nodes" != "$main_node" ]; then
		b_nodes="$b_nodes $main_node"
	fi

	total=$(printf "%s\n" "$b_nodes" | wc -w)
	tried=0

	while [ "$tried" -lt "$total" ]; do
		new_node=""
		first_node=""
		found=""
		for node in $b_nodes; do
			[ -z "$first_node" ] && first_node="$node"
			[ "$found" = "1" ] && { new_node="$node"; break; }
			[ "$node" = "$now_node" ] && found=1
		done
		[ -z "$new_node" ] && new_node="$first_node"
		if [ "$new_node" = "$2" ] && [ "$total" -gt 1 ]; then
			now_node="$new_node"
			tried=$((tried + 1))
			continue
		fi

		cand_rtt=$(test_node_rtt "$new_node")
		if [ $? -eq 0 ] && [ "${cand_rtt:-0}" -gt 0 ]; then
			if perform_switch "$new_node" "$2" "当前节点异常，容灾切换至" "$cand_rtt"; then
				return 0
			fi
		fi
		now_node="$new_node"
		tried=$((tried + 1))
	done

	echolog "${log_prefix} 所有候选节点均不可用或切换失败！"
	return 1
}

# Funnel latency-optimal recovery when current node is down (Stage 1 TCP pre-screen -> Stage 2 HTTP 204 fastest live node)
try_switch_funnel_recovery() {
	local b_nodes="$1"
	local failed_node="$2"
	local shortlist best_node="" best_rtt=999999 cand cand_rtt tested_set=" "

	shortlist=$(lua -e "local api = require 'luci.passwall.api'; print(api.smart_prescreen_nodes('$id', 5, '$failed_node', '1') or '')" 2>/dev/null)
	for cand in $shortlist; do
		[ "$cand" = "$failed_node" ] && continue
		tested_set="${tested_set}${cand} "
		cand_rtt=$(test_node_rtt "$cand")
		if [ $? -eq 0 ] && [ "${cand_rtt:-0}" -gt 0 ]; then
			if [ "$cand_rtt" -lt "$best_rtt" ]; then
				best_rtt="$cand_rtt"
				best_node="$cand"
			fi
			# Fast path during outage: if we already found a <80ms healthy node, switch right away to minimize downtime
			if [ "$best_rtt" -le 80 ]; then
				break
			fi
		fi
	done

	if [ -n "$best_node" ]; then
		if perform_switch "$best_node" "$failed_node" "当前节点异常，优选接管至" "$best_rtt"; then
			return 0
		fi
	fi

	# Fallback sweep across any remaining untried candidates if shortlist all failed Stage 2
	for cand in $b_nodes; do
		[ "$cand" = "$failed_node" ] && continue
		case "$tested_set" in *" $cand "*) continue ;; esac
		cand_rtt=$(test_node_rtt "$cand")
		if [ $? -eq 0 ] && [ "${cand_rtt:-0}" -gt 0 ]; then
			if perform_switch "$cand" "$failed_node" "当前节点异常，容灾接管至" "$cand_rtt"; then
				return 0
			fi
		fi
	done

	echolog "${log_prefix} 所有候选节点均不可用或切换失败！"
	return 1
}

# Periodic / manual Smart Optimal evaluation when current node is healthy
run_optimal_evaluation() {
	local now_node="$1"
	local cur_rtt="$2"
	local is_forced="$3"
	local now_ts shortlist cand cand_rtt best_node="" best_rtt=999999

	now_ts=$(now_epoch)
	last_opt_ts="$now_ts"

	# Respect manual UI switch cooldown window unless user explicitly clicked "Check Now"
	local manual_ts_file="${TMP_PATH}/socks_auto_switch_${id}.manual_ts"
	if [ -f "$manual_ts_file" ]; then
		local m_ts
		m_ts=$(cat "$manual_ts_file" 2>/dev/null)
		if [ -n "$m_ts" ] && [ "$m_ts" -gt "$last_switch_ts" ] 2>/dev/null; then
			last_switch_ts="$m_ts"
			streak_node=""
			streak_count=0
		fi
	fi

	local min_dwell="$opt_interval"
	[ "${min_dwell:-0}" -lt 180 ] && min_dwell=180
	if [ "$is_forced" != "1" ] && [ "$initial_opt_done" = "1" ] && [ "$last_switch_ts" -gt 0 ]; then
		if [ $((now_ts - last_switch_ts)) -lt "$min_dwell" ]; then
			return 0
		fi
	fi

	# Re-measure current active node warm RTT so comparison is strictly apples-to-apples
	local warm_cur
	warm_cur=$(test_node_rtt "$now_node" "$now_node" "$cur_rtt")
	if [ $? -eq 0 ] && [ "${warm_cur:-0}" -gt 0 ]; then
		cur_rtt="$warm_cur"
		write_state_file "0" "$cur_rtt"
	fi

	shortlist=$(lua -e "local api = require 'luci.passwall.api'; print(api.smart_prescreen_nodes('$id', 4, '', '$is_forced') or '')" 2>/dev/null)
	for cand in $shortlist; do
		if [ "$cand" = "$now_node" ]; then
			if [ "${cur_rtt:-0}" -gt 0 ] && [ "$cur_rtt" -lt "$best_rtt" ]; then
				best_rtt="$cur_rtt"
				best_node="$now_node"
			fi
			continue
		fi
		cand_rtt=$(test_node_rtt "$cand" "$now_node" "$cur_rtt")
		if [ $? -eq 0 ] && [ "${cand_rtt:-0}" -gt 0 ]; then
			if [ "$cand_rtt" -lt "$best_rtt" ]; then
				best_rtt="$cand_rtt"
				best_node="$cand"
			fi
		fi
	done

	if [ -z "$best_node" ] || [ "$best_node" = "$now_node" ] || [ "${cur_rtt:-0}" -le 0 ]; then
		streak_node=""
		streak_count=0
		if [ "$is_forced" = "1" ] || [ "$initial_opt_done" = "0" ]; then
			echolog "${log_prefix} 优选评估完成，当前节点【$(config_n_get "$now_node" type)：[$(config_n_get "$now_node" remarks)]】已是较优节点 (${cur_rtt}ms)"
		fi
		initial_opt_done=1
		return 0
	fi

	local diff_ms=$((cur_rtt - best_rtt))
	# Hysteresis threshold: new candidate must beat current node by >= min_diff ms AND >= 30%
	if [ "$diff_ms" -lt "$min_diff" ] || [ $((diff_ms * 100)) -lt $((cur_rtt * 30)) ]; then
		streak_node=""
		streak_count=0
		if [ "$is_forced" = "1" ]; then
			echolog "${log_prefix} 候选【$(config_n_get "$best_node" remarks)】(${best_rtt}ms) 与当前节点 (${cur_rtt}ms) 差距未达防抖阈值 (${min_diff}ms / 30%)，保持当前连接稳定"
		fi
		initial_opt_done=1
		return 0
	fi

	# Immediate switch on manual "Check Now", initial boot pass, or severely degraded current node (>= 600ms)
	if [ "$is_forced" = "1" ] || [ "$initial_opt_done" = "0" ] || [ "$cur_rtt" -ge 600 ]; then
		initial_opt_done=1
		perform_switch "$best_node" "$now_node" "发现更优节点（优于当前 ${cur_rtt}ms），平滑切换至" "$best_rtt"
		return $?
	fi

	# Routine periodic scan requires 2 consecutive wins against current node to eliminate transient jitter
	if [ "$streak_node" = "$best_node" ]; then
		streak_count=$((streak_count + 1))
	else
		streak_node="$best_node"
		streak_count=1
	fi

	if [ "$streak_count" -ge 2 ]; then
		perform_switch "$best_node" "$now_node" "连续 2 轮确认更优（优于当前 ${cur_rtt}ms），平滑切换至" "$best_rtt"
		return $?
	fi

	return 0
}

test_auto_switch() {
	local b_nodes="$1"
	local is_forced="$2"
	local now_node

	now_node=$(get_cache_var "${id}")
	[ -z "$now_node" ] && return 1

	# If active node was deleted from UCI while running, switch immediately
	if [ "$(config_get_type "$now_node")" != "nodes" ]; then
		echolog "${log_prefix} 当前驻留节点已从节点列表中移除，立即重新选路！"
		if [ "$id" = "socks_failover" ] && { [ "$strategy" = "optimal" ] || [ "$pool_mode" != "manual" ]; }; then
			try_switch_funnel_recovery "$b_nodes" "$now_node"
		else
			try_switch_sequential "$b_nodes" "$now_node"
		fi
		return $?
	fi

	local proxy_res status cur_rtt
	proxy_res=$(test_proxy_rtt 9>&-)
	status="${proxy_res%%:*}"
	cur_rtt="${proxy_res#*:}"

	write_state_file "$status" "$cur_rtt"
	if [ "$status" = "0" ] && [ "${cur_rtt:-0}" -gt 0 ]; then
		update_rtt_record "$now_node" "$cur_rtt" "http"
		update_cooldown_record "$now_node" "1"
	fi

	if [ "$status" = "2" ]; then
		echolog "${log_title}：无法连接到外部网络，等待网络恢复..."
		return 2
	fi

	# Primary-Backup Failover strategy: auto-restore back to primary node when healthy
	if [ "$strategy" != "optimal" ] && [ "$restore_switch" = "1" ] && [ -n "$main_node" ] && [ "$now_node" != "$main_node" ] && [ "$(config_get_type "$main_node")" = "nodes" ]; then
		local main_rtt
		main_rtt=$(test_node_rtt "$main_node")
		if [ $? -eq 0 ] && [ "${main_rtt:-0}" -gt 0 ]; then
			if perform_switch "$main_node" "$now_node" "主节点恢复正常，自动切回" "$main_rtt"; then
				return 0
			fi
		fi
	fi

	if [ "$status" = "0" ]; then
		if [ "$id" = "socks_failover" ] && [ "$strategy" = "optimal" ]; then
			local now_ts
			now_ts=$(now_epoch)
			if [ "$is_forced" = "1" ] || [ "$initial_opt_done" = "0" ] || [ $((now_ts - last_opt_ts)) -ge "$opt_interval" ]; then
				run_optimal_evaluation "$now_node" "$cur_rtt" "$is_forced"
			fi
		fi
		return 0
	fi

	update_rtt_record "$now_node" "0" "fail"
	update_cooldown_record "$now_node" "0"
	echolog "${log_prefix}【$(config_n_get "$now_node" type)：[$(config_n_get "$now_node" remarks)]】连通性异常。"
	if [ "$id" = "socks_failover" ] && { [ "$strategy" = "optimal" ] || [ "$pool_mode" != "manual" ]; }; then
		try_switch_funnel_recovery "$b_nodes" "$now_node"
	else
		try_switch_sequential "$b_nodes" "$now_node"
	fi
	return $?
}

prepare_backup_list() {
	backup_node=$(lua_api "get_socks_backup_nodes(\"${id}\")")
	[ -z "$backup_node" ] && return 1
	backup_node_num=$(printf "%s\n" "$backup_node" | wc -w)
	if [ "$strategy" = "optimal" ]; then
		if [ "$backup_node_num" -le 1 ] && [ "$backup_node" = "$main_node" ]; then
			return 1
		fi
		return 0
	fi
	if [ "$backup_node_num" -eq 1 ]; then
		[ "$main_node" = "$backup_node" ] && return 1
	elif [ "$backup_node_num" -gt 1 ]; then
		[ "$restore_switch" != "1" ] && [ -n "$main_node" ] && {
			case " $backup_node " in
				*" $main_node "*) ;;
				*) backup_node="${backup_node} ${main_node}" ;;
			esac
		}
	fi
	return 0
}

reload_runtime_params() {
	main_node=$(config_n_get "$id" node)
	socks_port=$(config_n_get "$id" port 0)
	delay=$(config_n_get "$id" autoswitch_testing_time 30)
	connect_timeout=$(config_n_get "$id" autoswitch_connect_timeout 3)
	retry_num=$(config_n_get "$id" autoswitch_retry_num 1)
	restore_switch=$(config_n_get "$id" autoswitch_restore_switch 1)
	probe_url=$(config_n_get "$id" autoswitch_probe_url "https://www.gstatic.com/generate_204")
	if [ "$id" = "socks_failover" ]; then
		strategy=$(config_n_get "$id" autoswitch_strategy "optimal")
		opt_interval=$(config_n_get "$id" autoswitch_opt_interval 300)
		min_diff=$(config_n_get "$id" autoswitch_min_diff 40)
		pool_mode=$(config_n_get "$id" autoswitch_pool_mode "auto")
	else
		strategy="failover"
		opt_interval=300
		min_diff=40
		pool_mode="manual"
	fi
	[ "${delay:-0}" -lt 10 ] 2>/dev/null && delay=10
	[ "${opt_interval:-0}" -lt 60 ] 2>/dev/null && opt_interval=60
	[ "${min_diff:-0}" -lt 15 ] 2>/dev/null && min_diff=15
}

start() {
	id=$1
	LOCK_FILE=${LOCK_PATH}/${CONFIG}_socks_auto_switch_${id}.lock
	exec 9>"$LOCK_FILE"
	flock -n 9 || return 0
	echo "$$" > "${TMP_PATH}/socks_auto_switch_${id}.pid"
	sleep_pid=""
	trap '[ -n "$sleep_pid" ] && kill "$sleep_pid" 2>/dev/null' USR1

	last_opt_ts=0
	last_switch_ts=0
	initial_opt_done=0
	streak_node=""
	streak_count=0

	reload_runtime_params
	if [ "$id" = "socks_failover" ]; then
		log_title="智能优选检测"
		log_prefix="智能优选检测："
	else
		log_title="Socks切换检测"
		log_prefix="Socks切换检测：端口[${socks_port}]"
	fi

	if prepare_backup_list; then
		echolog "  - ${log_prefix} 候选节点池数量：${backup_node_num}（策略：$([ "$strategy" = "optimal" ] && echo "延迟优选 + 故障自愈" || echo "主备容灾")）"
	else
		echolog "  - ${log_prefix} 可切换候选节点不足，守护待机。"
		rm -f "${TMP_PATH}/socks_auto_switch_${id}.pid"
		return
	fi

	local force_file="${TMP_PATH}/socks_auto_switch_${id}.force"
	local force_now=0

	while [ -n "$backup_node" ]; do
		[ "$id" = "socks_failover" ] && {
			local prev_strategy="$strategy"
			reload_runtime_params
			[ "$prev_strategy" != "$strategy" ] && {
				initial_opt_done=0
				streak_node=""
				streak_count=0
			}
			prepare_backup_list || break
		}
		force_now=0
		if [ -f "$force_file" ]; then
			rm -f "$force_file"
			force_now=1
		fi
		check_process
		test_auto_switch "$backup_node" "$force_now"
		sleep "${delay}" 8>&- 9>&- &
		sleep_pid=$!
		wait "$sleep_pid" 2>/dev/null
		sleep_pid=""
	done
	rm -f "${TMP_PATH}/socks_auto_switch_${id}.pid"
}

start "$@"
