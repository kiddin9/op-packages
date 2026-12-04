#!/bin/sh

. /usr/share/passwall/utils.sh
APP_FILE=${APP_PATH}/app.sh

check_process() {
	while busybox pgrep -af "${CONFIG}/" | grep -E 'app\.sh.*(start|stop)|nftables\.sh|iptables\.sh|subscribe\.lua' >/dev/null; do
		sleep 6s 8>&- 9>&-
	done
}

test_url() {
	local url="$1"
	local try="${2:-1}"
	local timeout="${3:-2}"
	local extra_params="$4"
	local repeat="$5"

	if [ -z "$curl_retry_all_errors" ]; then
		if /usr/bin/curl --help all | grep -q "\-\-retry-all-errors"; then
			curl_retry_all_errors=1
		fi
	fi
	[ "$curl_retry_all_errors" = "1" ] && extra_params="--retry-all-errors ${extra_params}"

	local max_time=$((timeout + 3))
	local retry_max_time=$((max_time * (try + 1) + try))
	curl_test() {
		/usr/bin/curl -skIL -A 'Mozilla/5.0' -o /dev/null ${extra_params} --max-time ${max_time} --connect-timeout ${timeout} --retry ${try} --retry-delay 1 --retry-max-time ${retry_max_time} -w "%{http_code}" "$url" 8>&- 9>&-
	}

	local status
	status=$(curl_test) || status=000
	[ "$status" = "204" ] && status=200
	if [ "$status" = "200" ] && [ "$repeat" = "1" ]; then
		sleep 3s 8>&- 9>&-
		status=$(curl_test) || status=000
		[ "$status" = "204" ] && status=200
	fi
	printf '%s' "$status"
}

test_proxy() {
	local result=0
	local status=$(test_url "${probe_url}" ${retry_num} ${connect_timeout} "-x socks5h://127.0.0.1:${socks_port}")
	if [ "$status" = "200" ]; then
		result=0
	else
		local status2=$(test_url "https://www.baidu.com" ${retry_num} ${connect_timeout})
		if [ "$status2" = "200" ]; then
			result=1
		else
			result=2
			ping -c 3 -W 1 223.5.5.5 > /dev/null 2>&1 8>&- 9>&-
			[ $? -eq 0 ] && {
				result=1
			}
		fi
	fi
	echo $result
}

test_node() {
	local node_id=$1
	local test_flag="test_node_${id}_${node_id}"
	local _type _tmp_port curlx _proxy_status pid_file
	(
		exec 9>&-
		exec 8>"${LOCK_PATH}/${CONFIG}_socks_auto_switch_test.lock"
		flock -x 8 || exit 1
		_type=$(echo $(config_n_get ${node_id} type) | tr 'A-Z' 'a-z')
		[ -n "${_type}" ] && {
			check_process
			_tmp_port=$(get_new_port 48800 tcp,udp) || exit 1
			NO_REC_PROCESS=1 "$APP_FILE" run_socks flag="$test_flag" node="$node_id" bind=127.0.0.1 socks_port="$_tmp_port" config_file="${test_flag}.json" 8>&- 9>&-
			local _use_tables=$(get_cache_var "USE_TABLES")
			[ -n "$_use_tables" ] && [ -s "$TMP_PATH/direct_node_list" ] && "${APP_PATH}/${_use_tables}.sh" filter_direct_node_list >/dev/null 2>&1 8>&- 9>&-
			sleep 2s 8>&- 9>&-
			curlx="socks5h://127.0.0.1:${_tmp_port}"
			_proxy_status=$(test_url "${probe_url}" ${retry_num} ${connect_timeout} "-x $curlx" 1)
			# 结束 SS 插件进程
			pid_file="${TMP_PATH}/${test_flag}_plugin.pid"
			[ -s "$pid_file" ] && kill -9 "$(head -n 1 "$pid_file")" >/dev/null 2>&1
			busybox pgrep -af "${TMP_PATH}/${test_flag}[._]" | awk '! /socks_auto_switch\.sh/{print $1}' | xargs -r kill -9 >/dev/null 2>&1
			rm -f "$TMP_PATH/${test_flag}"*.*
			if [ "${_proxy_status}" -eq 200 ]; then
				exit 0
			fi
		}
		exit 1
	)
}

try_switch_backup() {
	local b_nodes="$1"
	local now_node="$2"
	local total tried
	local new_node msg
	local first_node found node

	# 只有一个后备节点时，与主节点轮询
	if [ "$backup_node_num" -eq 1 ]; then
		b_nodes="$b_nodes $main_node"
	fi

	total=$(printf "%s\n" "$b_nodes" | wc -w)
	tried=0

	while [ "$tried" -lt "$total" ]; do
		new_node=""
		first_node=""
		found=""
		for node in $b_nodes; do
			[ -z "$first_node" ] && first_node="$node"         # 记录第一个节点
			[ "$found" = "1" ] && { new_node="$node"; break; } # 找到当前节点后取下一个
			[ "$node" = "$now_node" ] && found=1               # 标记找到当前节点
		done
		# 如果没找到当前节点，或者当前节点是最后一个，就取第一个节点
		[ -z "$new_node" ] && new_node="$first_node"

		local node_role node_type node_remarks
		if [ "$new_node" = "$main_node" ]; then
			node_role="主节点"
		else
			node_role="后备节点"
		fi
		node_type=$(config_n_get $new_node type)
		node_remarks=$(config_n_get $new_node remarks)
		echolog "${log_prefix} 尝试${node_role}【${node_type}：[$node_remarks]】"

		if test_node ${new_node}; then
			check_process
			echolog "${log_prefix}【${node_type}：[$node_remarks]】正常，切换到此节点！"
			if NO_REC_PROCESS=1 "$APP_FILE" socks_node_switch flag="$id" new_node="$new_node" 9>&-; then
				echolog "${log_prefix} 节点切换完毕！"
				return 0
			fi
			echolog "${log_prefix} 节点切换失败，继续尝试其他节点！"
		else
			echolog "${log_prefix}【${node_type}：[$node_remarks]】异常。"
		fi
		now_node="$new_node"
		tried=$((tried + 1))
	done

	echolog "${log_prefix} 所有节点均不可用或切换失败！"
	return 1
}

test_auto_switch() {
	local b_nodes=$1
	local now_node=$2
	[ -z "$now_node" ] && {
		if [ -n "$(get_cache_var "${id}")" ]; then
			now_node=$(get_cache_var "${id}")
		else
			return 1
		fi
	}

	local status=$(test_proxy 9>&-)
	printf '%s|%s\n' "$(date '+%H:%M:%S')" "$status" > "${TMP_PATH}/socks_auto_switch_${id}.state"
	if [ "$status" = "2" ]; then
		echolog "${log_title}：无法连接到网络，请检查网络是否正常！"
		return 2
	fi

	#检测主节点是否能使用
	if [ "$restore_switch" = "1" ] && [ -n "$main_node" ] && [ "$now_node" != "$main_node" ]; then
		test_node ${main_node}
		[ $? -eq 0 ] && {
			check_process
			echolog "${log_prefix} 主节点【$(config_n_get $main_node type)：[$(config_n_get $main_node remarks)]】恢复正常，切回主节点！"
			if NO_REC_PROCESS=1 "$APP_FILE" socks_node_switch flag="$id" new_node="$main_node" 9>&-; then
				echolog "${log_prefix} 节点切换完毕！"
				return 0
			fi
			echolog "${log_prefix} 恢复主节点失败！"
			status=1
		}
	fi

	[ "$status" = "0" ] && {
		return 0
	}

	echolog "${log_prefix}【$(config_n_get $now_node type)：[$(config_n_get $now_node remarks)]】异常。"
	try_switch_backup "$b_nodes" "$now_node"
	return $?
}

prepare_backup_list() {
	backup_node=$(lua_api "get_socks_backup_nodes(\"${id}\")")
	[ -z "$backup_node" ] && return 1
	backup_node_num=$(printf "%s\n" "$backup_node" | wc -w)
	if [ "$backup_node_num" -eq 1 ]; then
		[ "$main_node" = "$backup_node" ] && return 1
	elif [ "$backup_node_num" -gt 1 ]; then
		[ "$restore_switch" != "1" ] && {
			case " $backup_node " in
				*" $main_node "*) ;;
				*) backup_node="${backup_node} ${main_node}" ;;
			esac
		}
	fi
	return 0
}

start() {
	id=$1
	LOCK_FILE=${LOCK_PATH}/${CONFIG}_socks_auto_switch_${id}.lock
	exec 9>"$LOCK_FILE"
	flock -n 9 || return 0
	echo "$$" > "${TMP_PATH}/socks_auto_switch_${id}.pid"
	sleep_pid=""
	trap '[ -n "$sleep_pid" ] && kill "$sleep_pid" 2>/dev/null' USR1
	main_node=$(config_n_get $id node)
	socks_port=$(config_n_get $id port 0)
	delay=$(config_n_get $id autoswitch_testing_time 30)
	connect_timeout=$(config_n_get $id autoswitch_connect_timeout 3)
	retry_num=$(config_n_get $id autoswitch_retry_num 1)
	restore_switch=$(config_n_get $id autoswitch_restore_switch 0)
	probe_url=$(config_n_get $id autoswitch_probe_url "https://www.google.com/generate_204")
	if [ "$id" = "socks_failover" ]; then
		log_title="故障转移检测"
		log_prefix="故障转移检测："
	else
		log_title="Socks切换检测"
		log_prefix="Socks切换检测：端口[${socks_port}]"
	fi
	if prepare_backup_list; then
		echolog "  - ${log_prefix} 后备节点数量：${backup_node_num}"
	else
		echolog "  - ${log_prefix} 后备节点数量：0"
		rm -f "${TMP_PATH}/socks_auto_switch_${id}.pid"
		return
	fi
	while [ -n "$backup_node" ]; do
		[ "$id" = "socks_failover" ] && {
			delay=$(config_n_get $id autoswitch_testing_time 30)
			connect_timeout=$(config_n_get $id autoswitch_connect_timeout 3)
			retry_num=$(config_n_get $id autoswitch_retry_num 1)
			restore_switch=$(config_n_get $id autoswitch_restore_switch 1)
			probe_url=$(config_n_get $id autoswitch_probe_url "https://www.gstatic.com/generate_204")
			prepare_backup_list || break
		}
		check_process
		test_auto_switch "$backup_node"
		sleep ${delay} 8>&- 9>&- &
		sleep_pid=$!
		wait "$sleep_pid" 2>/dev/null
		sleep_pid=""
	done
	rm -f "${TMP_PATH}/socks_auto_switch_${id}.pid"
}

start $@
