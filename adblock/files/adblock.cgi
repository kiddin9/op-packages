#!/bin/sh
# adblock cgi remote allow portal
# Copyright (c) 2026 Dirk Brenken (GPL-3.0-or-later)
# shellcheck disable=all

nft_remote="$(uci -q get adblock.global.adb_nftremote)"
nft_macremote="$(uci -q get adblock.global.adb_nftmacremote)"
nft_remotetimeout="$(uci -q get adblock.global.adb_nftremotetimeout)"
nft_remotetimeout="${nft_remotetimeout:-15}"

query_str="${QUERY_STRING}"
query_mode="${query_str#*mode=}"
query_mode="${query_mode%%&*}"
[ "${query_mode}" = "renew" ] || query_mode=""

tolower() {
	printf '%s' "${1}" | tr 'A-F' 'a-f'
}

query_ip="${REMOTE_ADDR}"
query_mac="$(ip neigh show 2>/dev/null | awk -v ip="${query_ip}" '$1==ip {print tolower($5); exit}' 2>/dev/null)"
case "${query_mac}" in
[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]) ;;
*) query_mac="" ;;
esac

render_page() {
	local cls="${1}" body="${2}" extra="${3}"
	printf 'Content-Type: text/html; charset=utf-8

'
	cat <<-EOF
	<!DOCTYPE html>
	<html lang="zh-CN">
	<head>
	<meta charset="utf-8">
	<meta name="viewport" content="width=device-width, initial-scale=1">
	<title>Adblock 临时放行</title>
	<style>
	body{margin:0;padding:1rem;background:#16181d;color:#e6e8ec;font-family:system-ui,-apple-system,sans-serif;text-align:center}
	.card{max-width:480px;margin:2.5rem auto;padding:1.5rem;background:#22262e;border:1px solid #323844;border-radius:12px;box-shadow:0 6px 24px rgba(0,0,0,.35)}
	h1{font-size:1.35rem;margin:0 0 1rem;color:#66b2ff}
	.msg{padding:.9rem 1rem;border-radius:8px;font-size:1.02rem;line-height:1.6}
	.ok{background:rgba(47,111,176,.2);color:#9ccaff}
	.err{background:rgba(192,57,43,.2);color:#ff9c9c}
	.btn{display:inline-block;margin-top:.9rem;padding:.65rem 1.3rem;background:#3b82f6;color:#fff;border-radius:8px;text-decoration:none;font-weight:600}
	.btn:hover{background:#2563eb}
	</style>
	</head>
	<body>
	<div class="card">
		<h1>Adblock 临时放行</h1>
		<div class="msg ${cls}">${body}</div>
	</div>
	${extra}
	</body>
	</html>
EOF
	exit 0
}

if [ "${nft_remote}" != "1" ] || [ -z "${nft_macremote}" ]; then
	render_page "err" "当前未启用远程临时放行策略或未配置允许的设备 MAC。"
fi
[ -z "${query_mac}" ] && render_page "err" "无法识别当前请求设备的 MAC 地址。"

case " $(tolower "${nft_macremote}") " in
*" ${query_mac} "*) ;;
*) render_page "err" "当前设备 (${query_mac}) 未在允许列表中注册。" ;;
esac

remaining="$(nft list set inet adblock mac_remote 2>/dev/null | awk -v mac="${query_mac}" '
	$0 ~ mac {
		for (i = 1; i <= NF; i++) {
			if ($i == "expires") {
				val = $(i+1); gsub(/[,}]/, "", val); sub(/s.*/, "s", val); print val; exit
			}
		}
	}')"

if [ -z "${query_mode}" ] && [ -z "${remaining}" ]; then
	render_page "ok" "当前设备正在受广告屏蔽保护<br><a class="btn" href="?mode=renew">开启临时放行 (${nft_remotetimeout} 分钟)</a>"
fi

if [ -z "${remaining}" ] && [ "${query_mode}" = "renew" ]; then
	nft add element inet adblock mac_remote "{ ${query_mac} }" >/dev/null 2>&1
	render_page "ok" "正在激活临时放行..." "<script>window.location.replace('?');</script>"
fi

render_page "ok" "当前设备已临时绕过广告屏蔽<br>剩余有效时间：<b>${remaining:-${nft_remotetimeout}m}</b>" "<script>setTimeout(function(){window.location.reload();},5000);</script>"
