#!/bin/sh
# Download, validate and atomically update FlowProxy chnroute list

. /usr/share/flowproxy/common.sh

URL=""
TARGET_PATH=""
NO_RELOAD=0

while [ $# -gt 0 ]; do
	case "$1" in
		--url)
			URL="$2"
			shift 2
			;;
		--path)
			TARGET_PATH="$2"
			shift 2
			;;
		--no-reload)
			NO_RELOAD=1
			shift
			;;
		*)
			shift
			;;
	esac
done

[ -z "$URL" ] && URL=$(uci -q get "$UCI_CONFIG.chnroute_dst_ip_v4.download_url")
[ -z "$TARGET_PATH" ] && TARGET_PATH=$(uci -q get "$UCI_CONFIG.chnroute_dst_ip_v4.file_path")
[ -z "$TARGET_PATH" ] && TARGET_PATH="/usr/share/flowproxy/chnroute.txt"

# 路径白名单校验
case "$TARGET_PATH" in
	*".."*|*[!a-zA-Z0-9._/-]*)
		echo "Invalid target path" >&2
		exit 1
		;;
	/usr/share/flowproxy/*|/tmp/flowproxy/*)
		;;
	*)
		echo "Invalid target path (must be under /usr/share/flowproxy/ or /tmp/flowproxy/)" >&2
		exit 1
		;;
esac

# URL 合法性校验
case "$URL" in
	http://*|https://*)
		case "$URL" in
			*[[:space:]\'\"\<\>]*)
				echo "Invalid download URL" >&2
				exit 1
				;;
		esac
		;;
	*)
		echo "Invalid download URL" >&2
		exit 1
		;;
esac

mkdir -p /tmp/flowproxy "$(dirname "$TARGET_PATH")"
RAW_TMP="/tmp/flowproxy/chnroute_raw_$$.tmp"
CLEAN_TMP="${TARGET_PATH}.tmp.$$"

cleanup_tmp() {
	rm -f "$RAW_TMP" "$CLEAN_TMP"
}
trap cleanup_tmp EXIT

wget -q -O "$RAW_TMP" --timeout=15 --no-check-certificate "$URL"
RC=$?
if [ "$RC" -ne 0 ] || [ ! -s "$RAW_TMP" ]; then
	log_msg error "Failed to download chnroute from $URL (wget rc=$RC)"
	echo "Download failed (wget exit code: $RC)" >&2
	exit 1
fi

# 清洗并校验 IPv4 / CIDR，排除 HTML 错误页或非法字符
VALID_COUNT=$(awk '
	{
		gsub(/\r/, "")
		gsub(/^[ \t]+|[ \t]+$/, "")
		if ($0 == "" || substr($0, 1, 1) == "#") next
		n = split($0, parts, "/")
		if (n > 2) next
		if (split(parts[1], oct, ".") != 4) next
		ok = 1
		for (i = 1; i <= 4; i++) {
			if (oct[i] !~ /^[0-9]+$/ || oct[i] + 0 < 0 || oct[i] + 0 > 255) {
				ok = 0
				break
			}
		}
		if (!ok) next
		if (n == 2) {
			if (parts[2] !~ /^[0-9]+$/ || parts[2] + 0 < 0 || parts[2] + 0 > 32) next
		}
		print $0 > out
		cnt++
	}
	END { print cnt + 0 }
' out="$CLEAN_TMP" "$RAW_TMP")

if [ "${VALID_COUNT:-0}" -lt 10 ]; then
	log_msg error "Downloaded chnroute failed validation (valid lines: ${VALID_COUNT:-0})"
	echo "Downloaded content is not a valid IPv4 CIDR list" >&2
	exit 1
fi

if ! mv -f "$CLEAN_TMP" "$TARGET_PATH"; then
	log_msg error "Failed to atomically replace $TARGET_PATH"
	echo "Failed to write target file" >&2
	exit 1
fi

log_msg info "Updated chnroute file $TARGET_PATH ($VALID_COUNT entries)"

RELOADED=0
if [ "$NO_RELOAD" != "1" ] && [ -f "$STATE_FILE" ] && [ ! -f "$DEGRADED_FILE" ]; then
	if acquire_lock 15; then
		if [ -f "$STATE_FILE" ] && [ ! -f "$DEGRADED_FILE" ]; then
			if apply_nft_rules; then
				RELOADED=1
				log_msg info "Reloaded nftables rules with updated chnroute"
			else
				log_msg error "Failed to reload nftables rules after chnroute update"
			fi
		fi
		release_lock
	else
		log_msg warn "Skipped live reload after chnroute update: lock busy"
	fi
fi

echo "OK lines=$VALID_COUNT reloaded=$RELOADED"
exit 0
