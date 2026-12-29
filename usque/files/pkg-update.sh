#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
#
# pkg-update.sh start|log
# 从本机已配置的软件源升级本插件。只认包管理器里的版本，不去 GitHub 拉东西。
set -eu
PATH=/usr/sbin:/usr/bin:/sbin:/bin

LOG=/tmp/luci-app-usque-update.log
STATE=/tmp/luci-app-usque-update.state
LOCK=/tmp/luci-app-usque-update.lock
PM_LOCK=/tmp/luci-app-usque-pm.lock
IDX_STAMP=/tmp/luci-app-usque-idx.stamp
IDX_STATE=/tmp/luci-app-usque-idx.state
PACKAGES="usque luci-app-usque"

manager=unknown
if command -v apk > /dev/null 2>&1; then
	manager=apk
elif command -v opkg > /dev/null 2>&1; then
	manager=opkg
fi

read_state() {
	cat "$STATE" 2> /dev/null || echo idle
}

job_running() {
	command -v pgrep > /dev/null 2>&1 || return 1
	pgrep -f '\.usque-update-[0-9]+' > /dev/null 2>&1
}

installed_of() {
	case "$manager" in
	apk)
		apk list -I "$1" 2> /dev/null | awk -v p="$1" '$1 ~ "^" p "-[0-9]" {
			v = $1; sub("^" p "-", "", v); print v; exit
		}'
		;;
	opkg)
		opkg status "$1" 2> /dev/null | awk '
			/^Version: / { v = $2 }
			/^Status: .* installed$/ { i = 1 }
			END { if (i) print v }
		'
		;;
	esac
}

latest_of() {
	case "$manager" in
	apk)
		apk list --available "$1" 2> /dev/null | awk -v p="$1" '$1 ~ "^" p "-[0-9]" {
			v = $1; sub("^" p "-", "", v); print v
		}' | sort -V | tail -n 1
		;;
	opkg)
		for list in /var/opkg-lists/*; do
			[ -f "$list" ] || continue
			case "$list" in *.sig) continue ;; esac
			(gzip -dc "$list" 2> /dev/null || cat "$list" 2> /dev/null) | awk -v p="$1" '
				$0 == "Package: " p { hit = 1; next }
				hit && /^Version: / { print $2; hit = 0 }
				/^$/ { hit = 0 }
			'
		done | sort -V | tail -n 1
		;;
	esac
}

is_older() {
	[ -n "$1" ] && [ -n "$2" ] && [ "$1" != "$2" ] || return 1
	case "$manager" in
	apk)
		[ "$(apk version -t "$1" "$2" 2> /dev/null)" = "<" ]
		;;
	opkg)
		opkg compare-versions "$1" "<" "$2" 2> /dev/null
		;;
	*)
		return 1
		;;
	esac
}

case "${1:-log}" in
log)
	state=$(read_state)
	running=false
	if [ "$state" = running ]; then
		if job_running; then
			running=true
		else
			# 后台任务没了却没落盘，按中断处理，别让页面一直转
			state=interrupted
			printf '%s\n' "$state" > "$STATE"
		fi
	fi
	printf '{"running":%s,"state":"%s","log":[' "$running" "$state"
	sep=
	if [ -f "$LOG" ]; then
		while IFS= read -r line; do
			line=$(printf '%s' "$line" | tr -d '\000-\010\013\014\016-\037')
			line=$(printf '%s' "$line" | sed 's/\\/\\\\/g; s/"/\\"/g; s/	/\\t/g')
			printf '%s"%s"' "$sep" "$line"
			sep=,
		done << EOF
$(tail -n 200 "$LOG")
EOF
	fi
	printf ']}\n'
	exit 0
	;;
start) : ;;
__run) : ;;
*)
	echo 'usque: pkg-update.sh start|log' >&2
	exit 1
	;;
esac

if [ "$1" = start ]; then
	command -v flock > /dev/null 2>&1 && {
		exec 9> "$LOCK"
		flock -n 9 || {
			echo busy
			exit 1
		}
	}
	service_was_running=false
	/etc/init.d/usque running > /dev/null 2>&1 && service_was_running=true
	# 升级会替换这个脚本本身，先复制到 /tmp 再执行
	self="/tmp/.usque-update-$$"
	cp "$0" "$self" 2> /dev/null || self=$0
	printf 'running\n' > "$STATE"
	sh "$self" __run "$service_was_running" > /dev/null 2>&1 &
	echo started
	exit 0
fi

# __run：后台真正执行升级
was_running=${2:-false}
set +e
: > "$LOG"
{
	echo 'usque: 先停止服务，避免替换正在运行的核心'
	mkdir -p /var/run/usque
	: > /var/run/usque/upgrading
	/etc/init.d/usque stop

	if command -v flock > /dev/null 2>&1; then
		exec 8> "$PM_LOCK"
		flock 8
	fi

	case "$manager" in
	apk)
		echo '$ apk update'
		if ! apk update; then
			echo 'usque: 部分软件源刷新失败，继续使用已更新索引'
		fi
		: > "$IDX_STAMP"
		printf 'done\n' > "$IDX_STATE"
		target_usque=$(latest_of usque || true)
		target_luci=$(latest_of luci-app-usque || true)
		printf '$ apk add --upgrade %s\n' "$PACKAGES"
		# shellcheck disable=SC2086
		apk add --upgrade $PACKAGES
		pm_rc=$?
		;;
	opkg)
		echo '$ opkg update'
		if ! opkg update; then
			echo 'usque: 部分软件源刷新失败，继续使用已更新索引'
		fi
		: > "$IDX_STAMP"
		printf 'done\n' > "$IDX_STATE"
		target_usque=$(latest_of usque || true)
		target_luci=$(latest_of luci-app-usque || true)
		printf '$ opkg install %s\n' "$PACKAGES"
		# shellcheck disable=SC2086
		opkg install $PACKAGES
		pm_rc=$?
		;;
	*)
		echo '找不到 apk 或 opkg，无法升级'
		target_usque=
		target_luci=
		pm_rc=1
		;;
	esac

	# 某个无关第三方源异常会让 apk/opkg 返回非 0，按实际已装版本做最终判定
	code=$pm_rc
	if [ "$manager" != unknown ] && [ "$pm_rc" -ne 0 ]; then
		echo "usque: 包管理器返回 ${pm_rc}，按实际已装版本核验结果"
		cur_usque=$(installed_of usque || true)
		cur_luci=$(installed_of luci-app-usque || true)
		verified=true
		[ -n "$cur_usque" ] && [ -n "$cur_luci" ] || verified=false
		[ -n "$target_usque" ] && is_older "$cur_usque" "$target_usque" && verified=false
		[ -n "$target_luci" ] && is_older "$cur_luci" "$target_luci" && verified=false
		if [ "$verified" = true ] && { [ -n "$target_usque" ] || [ -n "$target_luci" ]; }; then
			echo "usque: 已核验当前版本（usque ${cur_usque}，luci-app-usque ${cur_luci}）均为最新"
			code=0
		fi
	fi

	command -v flock > /dev/null 2>&1 && exec 8>&-

	if [ "$code" = 0 ]; then
		/etc/init.d/rpcd reload 2> /dev/null || true
	fi
} >> "$LOG" 2>&1
rm -f /var/run/usque/upgrading
if [ "$was_running" = true ]; then
	echo 'usque: 重新启动服务' >> "$LOG"
	/etc/init.d/usque start >> "$LOG" 2>&1
fi
if [ "$code" = 0 ]; then
	printf 'done\n' > "$STATE"
else
	printf 'failed:%s\n' "$code" > "$STATE"
fi
rm -f "$0"
exit 0
