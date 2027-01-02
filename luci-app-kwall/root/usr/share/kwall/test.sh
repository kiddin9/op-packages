#!/bin/sh

. /usr/share/kwall/utils.sh

url_test_node() (
	local result=0
	local node_id=$1
	local test_flag="url_test_${node_id}_$$"
	local _address _port curlx _username _password _tmp_port probeUrl
	local _sec_type=$(config_get_type "$node_id")
	local _type=$(config_n_get "$node_id" type | tr 'A-Z' 'a-z')
	[ "$_sec_type" = "socks" ] && _type="socks"
	local _proto=$(config_n_get "$node_id" protocol)
	local _use_live_global=0
	local _spawned_ephemeral=0

	cleanup_url_ephemeral() {
		if [ "$_spawned_ephemeral" = "1" ]; then
			busybox pgrep -af "${TMP_PATH}/${test_flag}[._]" 2>/dev/null | awk '! /test\.sh/{print $1}' | xargs -r kill -9 >/dev/null 2>&1 || true
			if [ -s "${TMP_PATH2}/singbox_${test_flag}.db" ] && [ ! -s "${TMP_PATH2}/singbox_global.db" ]; then
				cp -f "${TMP_PATH2}/singbox_${test_flag}.db" "${TMP_PATH2}/singbox_urltest_seed.db" 2>/dev/null || true
			fi
			rm -f "$TMP_PATH/${test_flag}".* "$TMP_PATH/${test_flag}"_*.* "${TMP_PATH2}/singbox_${test_flag}.db" 2>/dev/null || true
		fi
	}
	trap cleanup_url_ephemeral EXIT INT TERM

	set --
	[ -n "${_type}" ] && {
		if [ "${_type}" = "socks" ]; then
			# 防止socks节点密码包含 #、% 等字符，将地址和认证信息分开传递
			if [ "$_sec_type" = "socks" ]; then
				_address="127.0.0.1"
				_port=$(config_n_get "$node_id" port)
				if [ "$(config_n_get "$node_id" enable_auth 0)" = "1" ]; then
					_username=$(config_n_get "$node_id" username)
					_password=$(config_n_get "$node_id" password)
				fi
			else
				_address=$(config_n_get "$node_id" address)
				_port=$(config_n_get "$node_id" port)
				_username=$(config_n_get "$node_id" username)
				_password=$(config_n_get "$node_id" password)
			fi
			[ -n "$_address" ] && [ -n "$_port" ] || { echo 0; return 1; }
			case "$_address" in
				\[*\]) ;;
				*:*) _address="[$_address]" ;;
			esac
			curlx="socks5h://${_address}:${_port}"
			[ -n "${_username}" ] && [ -n "${_password}" ] && set -- --proxy-user "${_username}:${_password}"
		elif [ "$_proto" = "_shunt" ] || [ "$_proto" = "_urltest" ] || [ "$_proto" = "_iface" ]; then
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
			mkdir -p "$TMP_BIN_PATH" || { echo 0; return 1; }
			_tmp_port=$(get_new_port $((48900 + $$ % 201)) tcp,udp) || { echo 0; return 1; }
			_spawned_ephemeral=1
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
				awk '!seen[$0]++' "$TMP_PATH/direct_node_list" > "$TMP_PATH/direct_node_list.tmp.$$" 2>/dev/null && mv -f "$TMP_PATH/direct_node_list.tmp.$$" "$TMP_PATH/direct_node_list" || rm -f "$TMP_PATH/direct_node_list.tmp.$$"
				[ "$(get_cache_var "NFT_READY")" = "1" ] && /usr/share/${CONFIG}/nftables.sh filter_direct_node_list >/dev/null 2>&1 8>&-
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
			else
				cleanup_url_ephemeral
				_spawned_ephemeral=0
				flock -u 8 2>/dev/null || true
				exec 8>&-
				printf '000:0:0:7'
				return 1
			fi
		fi
		probeUrl=$(get_probe_url)
		# 预热代理链路，减轻首次请求的冷启动影响，提高部分节点的测试成功率和延迟稳定性
		curl --connect-timeout 3 --max-time 5 -o /dev/null -I -sk -A 'Mozilla/5.0' "$@" -x "$curlx" "$probeUrl" >/dev/null 2>&1
		local _curl_rc=0
		result=$(curl --connect-timeout 3 --max-time 5 -o /dev/null -I -sk -A 'Mozilla/5.0' -w "%{http_code}:%{time_pretransfer}:%{time_starttransfer}" "$@" -x "$curlx" "${probeUrl}") || _curl_rc=$?
		if [ "$_curl_rc" != "0" ]; then
			result="000:0:0:${_curl_rc}"
		else
			result="${result}:0"
		fi
		cleanup_url_ephemeral
		_spawned_ephemeral=0
	}
	printf '%s' "$result"
)


unlock_test_node() (
	local node_id="$1"
	local out_dir="$2"
	local ua="${3:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36}"
	local only_svc="$4"
	[ -n "$node_id" ] && [ -n "$out_dir" ] || { echo "ERR:ARGS"; return 1; }
	mkdir -p "$out_dir" || { echo "ERR:MKDIR"; return 1; }

	local test_flag="ul_test_${node_id}_$$"
	local _address _port curlx _username _password _tmp_port
	local _sec_type=$(config_get_type "$node_id")
	local _type=$(config_n_get "$node_id" type | tr 'A-Z' 'a-z')
	[ "$_sec_type" = "socks" ] && _type="socks"
	local _proto=$(config_n_get "$node_id" protocol)
	local _use_live_global=0
	local _spawned_ephemeral=0

	cleanup_ul_ephemeral() {
		if [ "$_spawned_ephemeral" = "1" ]; then
			busybox pgrep -af "${TMP_PATH}/${test_flag}[._]" 2>/dev/null | awk '! /test\.sh/{print $1}' | xargs -r kill -9 >/dev/null 2>&1 || true
			rm -f "$TMP_PATH/${test_flag}".* "$TMP_PATH/${test_flag}"_*.* "${TMP_PATH2}/singbox_${test_flag}.db" 2>/dev/null || true
		fi
	}
	trap cleanup_ul_ephemeral EXIT INT TERM

	set --
	[ -n "${_type}" ] || { echo "ERR:NOTYPE"; return 1; }

	if [ "${_type}" = "socks" ]; then
		if [ "$_sec_type" = "socks" ]; then
			_address="127.0.0.1"
			_port=$(config_n_get "$node_id" port)
			if [ "$(config_n_get "$node_id" enable_auth 0)" = "1" ]; then
				_username=$(config_n_get "$node_id" username)
				_password=$(config_n_get "$node_id" password)
			fi
		else
			_address=$(config_n_get "$node_id" address)
			_port=$(config_n_get "$node_id" port)
			_username=$(config_n_get "$node_id" username)
			_password=$(config_n_get "$node_id" password)
		fi
		[ -n "$_address" ] && [ -n "$_port" ] || { echo "ERR:ENDPOINT"; return 1; }
		case "$_address" in
			\[*\]) ;;
			*:*) _address="[$_address]" ;;
		esac
		curlx="socks5h://${_address}:${_port}"
		[ -n "${_username}" ] && [ -n "${_password}" ] && set -- --proxy-user "${_username}:${_password}"
	elif [ "$(get_cache_var "ENABLED_DEFAULT_ACL")" = "1" ] && [ "$(get_cache_var "ACL_GLOBAL_node")" = "$node_id" ]; then
		local _gs=$(get_cache_var "GLOBAL_SOCKS_server")
		local _gp="${_gs##*:}"
		if [ -n "$_gs" ] && [ -n "$_gp" ] && [ "$(check_port_exists "$_gp" tcp)" -gt 0 ]; then
			_use_live_global=1
			curlx="socks5h://127.0.0.1:${_gp}"
		fi
	fi

	if [ "${_type}" != "socks" ] && [ "$_use_live_global" != "1" ]; then
		exec 8>"${LOCK_PATH}/${CONFIG}_socks_auto_switch_test.lock"
		flock -x 8 || { echo "ERR:LOCK"; return 1; }
		mkdir -p "$TMP_BIN_PATH" || { echo "ERR:TMP"; return 1; }
		_tmp_port=$(get_new_port $((49200 + $$ % 201)) tcp,udp) || { echo "ERR:PORT"; return 1; }
		_spawned_ephemeral=1
		NO_REC_PROCESS=1 /usr/share/${CONFIG}/app.sh run_socks flag="$test_flag" node="$node_id" bind=127.0.0.1 socks_port="$_tmp_port" config_file="${test_flag}.json" 8>&-
		if [ -s "$TMP_PATH/direct_node_list" ]; then
			awk '!seen[$0]++' "$TMP_PATH/direct_node_list" > "$TMP_PATH/direct_node_list.tmp.$$" 2>/dev/null && mv -f "$TMP_PATH/direct_node_list.tmp.$$" "$TMP_PATH/direct_node_list" || rm -f "$TMP_PATH/direct_node_list.tmp.$$"
			[ "$(get_cache_var "NFT_READY")" = "1" ] && /usr/share/${CONFIG}/nftables.sh filter_direct_node_list >/dev/null 2>&1 8>&-
		fi
		curlx="socks5h://127.0.0.1:${_tmp_port}"
		local _max_ticks=18 _tick=0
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
		if [ "$(check_port_exists "$_tmp_port" tcp)" -gt 0 ]; then
			flock -u 8
			exec 8>&-
		else
			cleanup_ul_ephemeral
			_spawned_ephemeral=0
			flock -u 8 2>/dev/null || true
			exec 8>&-
			echo "ERR:BOOT"
			return 1
		fi
	fi

	local C=""
	curl -V 2>/dev/null | grep -qw libz && C="--compressed"
	local D="$out_dir"
	local U="$ua"
	local ONLY="$only_svc"
	if [ -z "$ONLY" ] || [ "$ONLY" = "netflix" ]; then
		(curl -s -r 0-0 -o /dev/null "$@" -x "$curlx" -A "$U" --connect-timeout 4 --max-time 6 -w "%{http_code}:%{time_pretransfer}:%{time_starttransfer}" "https://www.netflix.com/robots.txt" 2>/dev/null > "$D/nf_rtt"; curl $C -sL "$@" -x "$curlx" -A "$U" --connect-timeout 4 --max-time 9 -w "\n__PW_META__:%{http_code}:%{time_pretransfer}:%{time_starttransfer}:%{time_redirect}:%{url_effective}\n" "https://www.netflix.com/title/81280792" 2>/dev/null | grep -oE 'Not Available|og:video|"id":"[A-Z]{2}"|"country":"[A-Z]{2}"|__PW_META__:[0-9]+:[^[:space:]]+' > "$D/nf_full") &
		(curl $C -sL "$@" -x "$curlx" -A "$U" --connect-timeout 4 --max-time 9 -w "\n__PW_META__:%{http_code}:%{time_pretransfer}:%{time_starttransfer}:%{time_redirect}:%{url_effective}\n" "https://www.netflix.com/title/80018499" 2>/dev/null | grep -oE 'Not Available|og:video|"id":"[A-Z]{2}"|"country":"[A-Z]{2}"|__PW_META__:[0-9]+:[^[:space:]]+' > "$D/nf_orig") &
	fi
	if [ -z "$ONLY" ] || [ "$ONLY" = "disney" ]; then
		(curl -s -r 0-0 -o /dev/null "$@" -x "$curlx" -A "$U" --connect-timeout 4 --max-time 6 -w "%{http_code}:%{time_pretransfer}:%{time_starttransfer}" "https://www.disneyplus.com/robots.txt" 2>/dev/null > "$D/ds_rtt"; curl $C -sL -r 0-2047 -D "$D/disney_hdr" -o /dev/null "$@" -x "$curlx" -A "$U" -H "Accept: text/html,application/xhtml+xml,*/*;q=0.8" -H "Accept-Language: en-US,en;q=0.9" --connect-timeout 4 --max-time 9 -w "__PW_META__:%{http_code}:%{time_pretransfer}:%{time_starttransfer}:%{time_redirect}:%{url_effective}\n" "https://www.disneyplus.com/" 2>/dev/null > "$D/disney") &
	fi
	if [ -z "$ONLY" ] || [ "$ONLY" = "youtube" ]; then
		(curl $C -sL "$@" -x "$curlx" -A "$U" -H "Accept-Language: en-US,en;q=0.9" --connect-timeout 4 --max-time 9 -w "\n__PW_META__:%{http_code}:%{time_pretransfer}:%{time_starttransfer}:%{time_redirect}:%{url_effective}\n" "https://www.youtube.com/premium" 2>/dev/null | grep -oE '"countryCode":"[A-Z]{2}"|"INNERTUBE_CONTEXT_GL":"[A-Z]{2}"|Premium is not available|www\.google\.cn|__PW_META__:[0-9]+:[^[:space:]]+' > "$D/ytb") &
	fi
	if [ -z "$ONLY" ] || [ "$ONLY" = "chatgpt" ]; then
		(curl -s "$@" -x "$curlx" -A "$U" --connect-timeout 4 --max-time 7 -w "\n__PW_META__:%{http_code}:%{time_pretransfer}:%{time_starttransfer}\n" "https://chatgpt.com/cdn-cgi/trace" 2>/dev/null > "$D/gpt_tr"; curl -s -o /dev/null -w "%{http_code}:%{time_pretransfer}:%{time_starttransfer}" "$@" -x "$curlx" -A "$U" --connect-timeout 4 --max-time 7 "https://ios.chat.openai.com/public-api/mobile/server_status/v1" 2>/dev/null > "$D/gpt_st") &
	fi
	if [ -z "$ONLY" ] || [ "$ONLY" = "claude" ]; then
		(curl -s "$@" -x "$curlx" -A "$U" --connect-timeout 4 --max-time 7 -w "\n__PW_META__:%{http_code}:%{time_pretransfer}:%{time_starttransfer}\n" "https://claude.ai/cdn-cgi/trace" 2>/dev/null > "$D/cld_tr"; curl -s -o /dev/null -w "%{http_code}:%{time_pretransfer}:%{time_starttransfer}" "$@" -x "$curlx" -A "$U" --connect-timeout 4 --max-time 7 "https://api.anthropic.com/v1/models" 2>/dev/null > "$D/cld_st") &
	fi
	if [ -z "$ONLY" ] || [ "$ONLY" = "gemini" ]; then
		(curl $C -sL "$@" -x "$curlx" -A "$U" -H "Accept-Language: en-US,en;q=0.9" --connect-timeout 4 --max-time 9 -w "\n__PW_META__:%{http_code}:%{time_pretransfer}:%{time_starttransfer}:%{time_redirect}:%{url_effective}\n" "https://gemini.google.com/app" 2>/dev/null | grep -oE ',2,1,200,"[A-Z]{3}"|WIZ_global_data|unsupported_country|not available in your country|__PW_META__:[0-9]+:[^[:space:]]+' > "$D/gemini") &
	fi
	if [ -z "$ONLY" ] || [ "$ONLY" = "tiktok" ]; then
		(curl -s "$@" -x "$curlx" -A "$U" --connect-timeout 4 --max-time 7 -X POST -w "\n__PW_META__:%{http_code}:%{time_pretransfer}:%{time_starttransfer}\n" "https://www.tiktok.com/passport/web/store_region/" 2>/dev/null > "$D/tk_api"; curl -sL -r 0-1023 -o /dev/null "$@" -x "$curlx" -A "$U" --connect-timeout 4 --max-time 7 -w "__PW_META__:%{http_code}:%{time_pretransfer}:%{time_starttransfer}:%{time_redirect}:%{url_effective}\n" "https://www.tiktok.com/" 2>/dev/null > "$D/tk_web") &
	fi
	if [ -z "$ONLY" ] || [ "$ONLY" = "google_search" ]; then
		(curl -s -o /dev/null -D "$D/gs_hdr" "$@" -x "$curlx" -A "$U" -H "Cookie: SOCS=CAI" --connect-timeout 4 --max-time 6 -w "__PW_META__:%{http_code}:%{time_pretransfer}:%{time_starttransfer}\n" "https://www.google.com/search?q=weather&hl=en" 2>/dev/null > "$D/gs_meta") &
	fi
	wait
	printf 'OK'
)

arg1=$1
shift
case $arg1 in
url_test_node)
	url_test_node "$@"
	;;
unlock_test_node)
	unlock_test_node "$@"
	;;
esac
