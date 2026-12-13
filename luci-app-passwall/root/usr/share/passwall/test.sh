#!/bin/sh

. /usr/share/passwall/utils.sh

test_url() {
	local url=$1
	local try=1
	[ -n "$2" ] && try=$2
	local timeout=2
	[ -n "$3" ] && timeout=$3
	local extra_params=$4
	local status
	local max_time=$((timeout + 3))
	local retry_max_time=$((max_time * (try + 1) + try))
	curl --help all | grep "\-\-retry-all-errors" > /dev/null
	[ $? -eq 0 ] && extra_params="--retry-all-errors ${extra_params}"
	status=$(/usr/bin/curl -I -o /dev/null -skL $extra_params --connect-timeout ${timeout} --max-time ${max_time} --retry ${try} --retry-delay 1 --retry-max-time ${retry_max_time} -w %{http_code} "$url") || status=000
	case "$status" in
		204|\
		200)
			status=200
		;;
	esac
	printf '%s' "$status"
}

test_proxy() {
	result=0
	status=$(test_url "https://www.gstatic.com/generate_204" ${retry_num} ${connect_timeout})
	if [ "$status" = "200" ]; then
		result=0
	else
		status2=$(test_url "https://www.baidu.com" ${retry_num} ${connect_timeout})
		if [ "$status2" = "200" ]; then
			result=1
		else
			result=2
			ping -c 3 -W 1 223.5.5.5 > /dev/null 2>&1
			[ $? -eq 0 ] && {
				result=1
			}
		fi
	fi
	echo $result
}

url_test_node() (
	local result=0
	local node_id=$1
	local test_flag="url_test_${node_id}_$$"
	local _address _port curlx _username _password _tmp_port probeUrl
	local _type=$(config_n_get "$node_id" type | tr 'A-Z' 'a-z')
	local _proto=$(config_n_get "$node_id" protocol)
	local _use_live_global=0

	set --
	[ -n "${_type}" ] && {
		if [ "${_type}" = "socks" ]; then
			# 防止socks节点密码包含 #、% 等字符，将地址和认证信息分开传递
			_address=$(config_n_get "$node_id" address)
			_port=$(config_n_get "$node_id" port)
			[ -n "$_address" ] && [ -n "$_port" ] || { echo 0; return 1; }
			case "$_address" in
				\[*\]) ;;
				*:*) _address="[$_address]" ;;
			esac
			curlx="socks5h://${_address}:${_port}"
			_username=$(config_n_get "$node_id" username)
			_password=$(config_n_get "$node_id" password)
			[ -n "${_username}" ] && [ -n "${_password}" ] && set -- --proxy-user "${_username}:${_password}"
		elif [ "$_proto" = "_shunt" ] || [ "$_proto" = "_urltest" ] || [ "$_proto" = "_balancing" ] || [ "$_proto" = "_iface" ]; then
			# 若被测分流/策略组正是当前运行中的全局出站，直接复用已就绪的本地全局 Socks 端口，零重复进程且免去规则集冷启动等待
			if [ "$(get_cache_var "ENABLED_DEFAULT_ACL")" = "1" ] && [ "$(get_cache_var "ACL_GLOBAL_node")" = "$node_id" ]; then
				local _gs=$(get_cache_var "GLOBAL_SOCKS_server")
				local _gp="${_gs##*:}"
				if [ -n "$_gs" ] && [ -n "$_gp" ] && [ "$(check_port_exists "$_gp" tcp)" -gt 0 ]; then
					_use_live_global=1
					curlx="socks5h://127.0.0.1:${_gp}"
				fi
			fi
		fi

		if [ "${_type}" != "socks" ] && [ "$_use_live_global" != "1" ]; then
			# 与其他临时节点测试互斥分配端口和启动代理，避免端口尚未监听时被重复选中。
			exec 8>"${LOCK_PATH}/${CONFIG}_socks_auto_switch_test.lock"
			flock -x 8 || { echo 0; return 1; }
			_tmp_port=$(get_new_port $((48900 + $$ % 201)) tcp,udp) || { echo 0; return 1; }
			if [ "${_type}" = "sing-box" ] && [ "$_proto" = "_shunt" ]; then
				mkdir -p "$TMP_PATH2" 2>/dev/null
				if [ -s "${TMP_PATH2}/singbox_global.db" ]; then
					cp -f "${TMP_PATH2}/singbox_global.db" "${TMP_PATH2}/singbox_${test_flag}.db" 2>/dev/null
				elif [ -s "${TMP_PATH2}/singbox_urltest_seed.db" ]; then
					cp -f "${TMP_PATH2}/singbox_urltest_seed.db" "${TMP_PATH2}/singbox_${test_flag}.db" 2>/dev/null
				fi
			fi
			NO_REC_PROCESS=1 /usr/share/${CONFIG}/app.sh run_socks flag="$test_flag" node="$node_id" bind=127.0.0.1 socks_port="$_tmp_port" config_file="${test_flag}.json" 8>&-
			if [ -s "$TMP_PATH/direct_node_list" ]; then
				awk '!seen[$0]++' "$TMP_PATH/direct_node_list" > "$TMP_PATH/direct_node_list.tmp" 2>/dev/null && mv -f "$TMP_PATH/direct_node_list.tmp" "$TMP_PATH/direct_node_list"
				local _use_tables=$(get_cache_var "USE_TABLES")
				[ -n "$_use_tables" ] && /usr/share/${CONFIG}/${_use_tables}.sh filter_direct_node_list >/dev/null 2>&1 8>&-
			fi
			curlx="socks5h://127.0.0.1:${_tmp_port}"
			local _max_ticks=15 _tick=0
			[ "$_proto" = "_shunt" ] && _max_ticks=40
			while [ "$_tick" -lt "$_max_ticks" ]; do
				if [ "$(check_port_exists "$_tmp_port" tcp)" -gt 0 ]; then
					sleep 0.1 2>/dev/null || true
					break
				fi
				if sleep 0.2 2>/dev/null; then
					_tick=$((_tick + 1))
				else
					sleep 1
					_tick=$((_tick + 5))
				fi
			done
			# 监听就绪后释放启动锁，后续测试会通过端口占用检查避开当前端口。
			# 尚未监听或启动失败时，持锁到本次测试清理结束。
			if [ "$(check_port_exists "$_tmp_port" tcp)" -gt 0 ]; then
				flock -u 8
				exec 8>&-
			fi
		fi
		probeUrl=$(config_n_get @global_other[0] url_test_url https://www.gstatic.com/generate_204)
		if [ "$_proto" = "_shunt" ]; then
			case "$probeUrl" in
				*miui.com*|*hicloud.com*|*://*.cn/*|*://*.cn)
					probeUrl=$(config_n_get "$node_id" health_check_url https://www.gstatic.com/generate_204)
					case "$probeUrl" in
						*miui.com*|*hicloud.com*|*://*.cn/*|*://*.cn|"") probeUrl="https://www.gstatic.com/generate_204" ;;
					esac
					;;
			esac
		fi
		# 预热代理链路，减轻首次请求的冷启动影响，提高部分节点的测试成功率和延迟稳定性
		curl --connect-timeout 3 --max-time 5 -o /dev/null -I -sk -A 'Mozilla/5.0' "$@" -x "$curlx" "$probeUrl" >/dev/null 2>&1
		result=$(curl --connect-timeout 3 --max-time 5 -o /dev/null -I -sk -A 'Mozilla/5.0' -w "%{http_code}:%{time_pretransfer}:%{time_starttransfer}" "$@" -x "$curlx" "${probeUrl}") || result=0
		if [ "$_type" != "socks" ] && [ "$_use_live_global" != "1" ]; then
			busybox pgrep -af "${TMP_PATH}/${test_flag}[._]" | awk '! /test\.sh/{print $1}' | xargs -r kill -9 >/dev/null 2>&1
			if [ -s "${TMP_PATH2}/singbox_${test_flag}.db" ] && [ ! -s "${TMP_PATH2}/singbox_global.db" ]; then
				cp -f "${TMP_PATH2}/singbox_${test_flag}.db" "${TMP_PATH2}/singbox_urltest_seed.db" 2>/dev/null
			fi
			rm -f "$TMP_PATH/${test_flag}".* "$TMP_PATH/${test_flag}"_*.* "${TMP_PATH2}/singbox_${test_flag}.db"
		fi
	}
	printf '%s' "$result"
)

arg1=$1
shift
case $arg1 in
test_url)
	test_url "$@"
	;;
url_test_node)
	url_test_node "$@"
	;;
esac
