#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
#
# 只查本机包管理器里有的版本：源里没有就报空，不去 GitHub 猜。
# 参数：
#   (空)        读取本地索引与已装版本并输出 JSON
#   refresh     同步刷新 kenzok8/dllkids 源索引后输出 JSON
#   refresh-bg  带 90 秒节流的后台刷新，立即返回不阻塞页面
set -eu
PATH=/usr/sbin:/usr/bin:/sbin:/bin

PM_LOCK=/tmp/luci-app-usque-pm.lock
IDX_STAMP=/tmp/luci-app-usque-idx.stamp
IDX_STATE=/tmp/luci-app-usque-idx.state

manager=unknown
if command -v apk > /dev/null 2>&1; then
	manager=apk
elif command -v opkg > /dev/null 2>&1; then
	manager=opkg
fi

do_refresh() {
	limit=${1:-15}
	tmp_feed=$(mktemp /tmp/.usque-feed.XXXXXX 2> /dev/null || true)
	rc=0
	case "$manager" in
	apk)
		# 只刷新 kenzok8/dllkids 源，避免无关第三方源超时拖死刷新
		if [ -n "$tmp_feed" ]; then
			grep -hE 'kenzok8|dllkids' /etc/apk/repositories /etc/apk/repositories.d/*.list 2> /dev/null \
				| grep -v '^[[:space:]]*#' > "$tmp_feed" || true
		fi
		if [ -n "$tmp_feed" ] && [ -s "$tmp_feed" ]; then
			timeout "$limit" apk update --repositories-file "$tmp_feed" > /dev/null 2>&1 || rc=$?
		else
			timeout "$limit" apk update > /dev/null 2>&1 || rc=$?
		fi
		;;
	opkg)
		if [ -n "$tmp_feed" ] && [ -f /etc/opkg.conf ]; then
			cat /etc/opkg.conf > "$tmp_feed"
			grep -hE 'kenzok8|dllkids' /etc/opkg/customfeeds.conf 2> /dev/null \
				| grep -v '^[[:space:]]*#' >> "$tmp_feed" || true
		fi
		if [ -n "$tmp_feed" ] && grep -qE 'kenzok8|dllkids' "$tmp_feed" 2> /dev/null; then
			timeout "$limit" opkg -f "$tmp_feed" update > /dev/null 2>&1 || rc=$?
		else
			timeout "$limit" opkg update > /dev/null 2>&1 || rc=$?
		fi
		;;
	*)
		rc=1
		;;
	esac
	[ -n "$tmp_feed" ] && rm -f "$tmp_feed"
	return "$rc"
}

write_idx_state() {
	printf '%s\n' "$1" > "${IDX_STATE}.$$" && mv "${IDX_STATE}.$$" "$IDX_STATE"
}

if [ "${1:-}" = refresh-bg ]; then
	if [ -f "$IDX_STAMP" ] && [ -f "$IDX_STATE" ]; then
		mtime=$(date -r "$IDX_STAMP" +%s 2> /dev/null || echo 0)
		now=$(date +%s 2> /dev/null || echo 0)
		if [ "$now" -gt 0 ] && [ "$((now - mtime))" -lt 90 ]; then
			printf '{"started":false,"state":"fresh"}\n'
			exit 0
		fi
	fi
	(
		if command -v flock > /dev/null 2>&1; then
			exec 8> "$PM_LOCK"
			flock -n 8 || exit 0
		fi
		: > "$IDX_STAMP"
		write_idx_state running
		if do_refresh 45; then
			write_idx_state done
		else
			write_idx_state failed
		fi
		: > "$IDX_STAMP"
	) < /dev/null > /dev/null 2>&1 &
	printf '{"started":true,"state":"running"}\n'
	exit 0
fi

refresh_failed=false
if [ "${1:-}" = refresh ]; then
	if command -v flock > /dev/null 2>&1; then
		exec 8> "$PM_LOCK"
		flock 8 || true
	fi
	if do_refresh 15; then
		write_idx_state done
	else
		refresh_failed=true
		write_idx_state failed
	fi
	: > "$IDX_STAMP"
	command -v flock > /dev/null 2>&1 && exec 8>&-
fi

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
		# --available 只查软件源索引，排除仅本地安装但源里不存在的包
		apk list --available "$1" 2> /dev/null | awk -v p="$1" '$1 ~ "^" p "-[0-9]" {
			v = $1; sub("^" p "-", "", v); print v
		}' | sort -V | tail -n 1
		;;
	opkg)
		# opkg list 会混入仅本地安装的包，直接读软件源索引列表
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

index_state=$(cat "$IDX_STATE" 2> /dev/null || echo idle)
if [ "$index_state" = running ] && command -v flock > /dev/null 2>&1; then
	# 后台刷新意外退出时避免状态长期卡在 running
	if (exec 8> "$PM_LOCK" && flock -n 8) 2> /dev/null; then
		index_state=idle
		write_idx_state idle
	fi
fi

feed=0
for f in /etc/apk/repositories /etc/apk/repositories.d/*.list /etc/opkg/customfeeds.conf; do
	[ -f "$f" ] || continue
	grep -q 'kenzok8\|dllkids' "$f" 2> /dev/null && feed=1
done

printf '{"manager":"%s","feed":%s,"refresh_failed":%s,"index_state":"%s","packages":[' \
	"$manager" "$([ "$feed" = 1 ] && echo true || echo false)" "$refresh_failed" "$index_state"
sep=
for pkg in usque luci-app-usque; do
	installed=$(installed_of "$pkg" || true)
	latest=$(latest_of "$pkg" || true)
	upgradable=false
	is_older "$installed" "$latest" && upgradable=true
	printf '%s{"name":"%s","installed":"%s","latest":"%s","upgradable":%s}' \
		"$sep" "$pkg" "$installed" "$latest" "$upgradable"
	sep=,
done
printf ']}\n'
