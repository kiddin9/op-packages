#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
#
# 只查本机包管理器里有的版本：源里没有就报空，不去 GitHub 猜。
# 传 refresh 参数时先刷新软件源索引再输出。
set -eu
PATH=/usr/sbin:/usr/bin:/sbin:/bin

manager=unknown
if command -v apk > /dev/null 2>&1; then
	manager=apk
elif command -v opkg > /dev/null 2>&1; then
	manager=opkg
fi

refresh_failed=false
if [ "${1:-}" = refresh ]; then
	tmp_feed=$(mktemp /tmp/.usque-feed.XXXXXX 2> /dev/null || true)
	case "$manager" in
	apk)
		# 只刷新 kenzok8/dllkids 源，避免无关第三方源超时拖死 LuCI 20s RPC
		if [ -n "$tmp_feed" ]; then
			grep -hE 'kenzok8|dllkids' /etc/apk/repositories /etc/apk/repositories.d/*.list 2> /dev/null \
				| grep -v '^[[:space:]]*#' > "$tmp_feed" || true
		fi
		if [ -n "$tmp_feed" ] && [ -s "$tmp_feed" ]; then
			timeout 15 apk update --repositories-file "$tmp_feed" > /dev/null 2>&1 || refresh_failed=true
		else
			timeout 15 apk update > /dev/null 2>&1 || refresh_failed=true
		fi
		;;
	opkg)
		if [ -n "$tmp_feed" ] && [ -f /etc/opkg.conf ]; then
			cat /etc/opkg.conf > "$tmp_feed"
			grep -hE 'kenzok8|dllkids' /etc/opkg/customfeeds.conf 2> /dev/null \
				| grep -v '^[[:space:]]*#' >> "$tmp_feed" || true
		fi
		if [ -n "$tmp_feed" ] && grep -qE 'kenzok8|dllkids' "$tmp_feed" 2> /dev/null; then
			timeout 15 opkg -f "$tmp_feed" update > /dev/null 2>&1 || refresh_failed=true
		else
			timeout 15 opkg update > /dev/null 2>&1 || refresh_failed=true
		fi
		;;
	*)
		refresh_failed=true
		;;
	esac
	[ -n "$tmp_feed" ] && rm -f "$tmp_feed"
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

feed=0
for f in /etc/apk/repositories /etc/apk/repositories.d/*.list /etc/opkg/customfeeds.conf; do
	[ -f "$f" ] || continue
	grep -q 'kenzok8\|dllkids' "$f" 2> /dev/null && feed=1
done

printf '{"manager":"%s","feed":%s,"refresh_failed":%s,"packages":[' \
	"$manager" "$([ "$feed" = 1 ] && echo true || echo false)" "$refresh_failed"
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
