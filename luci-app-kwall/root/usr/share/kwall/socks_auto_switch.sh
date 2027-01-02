#!/bin/sh

. /usr/share/kwall/utils.sh
APP_FILE=${APP_PATH}/app.sh

is_switch_daemon_enabled() {
	if [ "$id" = "socks_failover" ]; then
		[ "$(config_n_get @global[0] enabled 0)" = "1" ] &&
		[ "$(config_n_get @global[0] failover_enable 0)" = "1" ] &&
		[ "$(get_cache_var "ENABLED_DEFAULT_ACL")" = "1" ]
	else
		[ "$(config_n_get @global[0] socks_enabled 0)" = "1" ] &&
		[ "$(config_n_get "$id" enabled 0)" = "1" ]
	fi
}

cleanup_switch_daemon_and_exit() {
	busybox pgrep -af "${TMP_PATH}/test_node_${id}_" 2>/dev/null | awk '! /socks_auto_switch\.sh/{print $1}' | xargs -r kill -9 >/dev/null 2>&1 || true
	rm -f "${TMP_PATH}/test_node_${id}_"*.* "${TMP_PATH2}/singbox_test_node_${id}_"*.db "${TMP_PATH}/socks_auto_switch_${id}.pid" 2>/dev/null || true
	exit 0
}

check_process() {
	while busybox pgrep -af "${CONFIG}/" | grep -E 'app\.sh.*(start|stop)|nftables\.sh|subscribe\.lua' >/dev/null; do
		sleep 4 8>&- 9>&-
	done
	is_switch_daemon_enabled || cleanup_switch_daemon_and_exit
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

# Detect active heavy router traffic (> 512 KB/s on any non-loopback interface over 1s)
is_heavy_traffic_active() {
	[ ! -r /proc/net/dev ] && return 1
	local snap1 snap2 max_delta
	snap1=$(awk -F'[: ]+' 'NR>2 && $2 != "lo" && $2 != "" { printf "%s:%s ", $2, ($3 + $11) }' /proc/net/dev 2>/dev/null)
	[ -z "$snap1" ] && return 1
	sleep 1 8>&- 9>&-
	snap2=$(awk -F'[: ]+' 'NR>2 && $2 != "lo" && $2 != "" { printf "%s:%s ", $2, ($3 + $11) }' /proc/net/dev 2>/dev/null)
	max_delta=$(awk -v s1="$snap1" -v s2="$snap2" 'BEGIN {
		n1 = split(s1, a1, " ")
		for (i = 1; i <= n1; i++) {
			if (split(a1[i], kv, ":") == 2) m1[kv[1]] = kv[2] + 0
		}
		maxd = 0
		n2 = split(s2, a2, " ")
		for (i = 1; i <= n2; i++) {
			if (split(a2[i], kv, ":") == 2 && (kv[1] in m1)) {
				d = (kv[2] + 0) - m1[kv[1]]
				if (d > maxd) maxd = d
			}
		}
		printf "%.0f", maxd
	}')
	[ -n "$max_delta" ] && [ "$max_delta" -gt 524288 ] 2>/dev/null && return 0
	return 1
}

# Returns "<status>:<rtt_ms>", where HTTP 204 is normalized to 200.
# Uses (time_starttransfer - time_pretransfer) * 1000 to match KWall homepage & node-list URLTest latency.
test_url_rtt() {
	local url="$1"
	local try="${2:-1}"
	local timeout="${3:-3}"
	local extra_params="$4"
	local proxy_auth="$5"

	detect_curl_retry_flag
	[ "$curl_retry_all_errors" = "1" ] && extra_params="--retry-all-errors ${extra_params}"

	local max_time=$((timeout + 3))
	local retry_max_time=$((max_time * (try + 1) + try))
	local raw
	set --
	[ -n "$proxy_auth" ] && set -- --proxy-user "$proxy_auth"
	raw=$(/usr/bin/curl -skIL -A 'Mozilla/5.0' -o /dev/null ${extra_params} "$@" \
		--connect-timeout "${timeout}" --max-time "${max_time}" \
		--retry "${try}" --retry-delay 1 --retry-max-time "${retry_max_time}" \
		-w "%{http_code}:%{time_pretransfer}:%{time_starttransfer}" "$url" 2>/dev/null 8>&- 9>&-) || raw="000:0:0"

	printf '%s' "$raw" | awk -F: '{
		code = $1
		if (code == "204") code = "200"
		if (code == "" || length(code) < 3) code = "000"
		pre = $2 + 0
		st = $3 + 0
		diff = (st >= pre && pre >= 0) ? (st - pre) : st
		ms = int(diff * 1000 + 0.5)
		if (code == "200" && ms < 1) ms = 1
		if (code != "200") ms = 0
		printf "%s:%d", code, ms
	}'
}

# Zero-traffic passive Sing-Box error log attribution (64KB / 400-line incremental cursor, 15m half-life, 3-strike cap)
scan_core_biz_errors() {
	[ "$id" = "socks_failover" ] || return 0
	local biz_file="${TMP_PATH}/socks_auto_switch_${id}.biz"
	local pos_file="${TMP_PATH}/socks_auto_switch_${id}.logpos"
	local now_ts=$(now_epoch)
	local log_f=""
	for cand_f in "${TMP_PATH}/acl/default/global.log" "${TMP_PATH}/socks_failover.log"; do
		if [ -s "$cand_f" ]; then
			log_f="$cand_f"
			break
		fi
	done
	[ -n "$log_f" ] || return 0

	local cur_sz prev_f prev_pos=0 read_bytes=0
	cur_sz=$(wc -c < "$log_f" 2>/dev/null | tr -d ' ')
	case "$cur_sz" in ''|*[!0-9]*) cur_sz=0 ;; esac
	[ "$cur_sz" -gt 0 ] || return 0

	if [ -f "$pos_file" ]; then
		{
			IFS='|' read -r prev_f prev_pos
		} < "$pos_file" 2>/dev/null || true
		case "$prev_pos" in ''|*[!0-9]*) prev_pos=0 ;; esac
		[ "$prev_f" = "$log_f" ] || prev_pos=0
		[ "$cur_sz" -lt "$prev_pos" ] && prev_pos=0
	fi
	printf '%s|%s\n' "$log_f" "$cur_sz" > "${pos_file}.tmp.$$" 2>/dev/null \
		&& mv -f "${pos_file}.tmp.$$" "$pos_file" 2>/dev/null || rm -f "${pos_file}.tmp.$$" 2>/dev/null

	[ "$cur_sz" -gt "$prev_pos" ] || return 0
	read_bytes=$((cur_sz - prev_pos))
	[ "$read_bytes" -gt 65536 ] && read_bytes=65536

	local tmp_biz="${biz_file}.tmp.$$"
	local existing_biz=""
	[ -f "$biz_file" ] && existing_biz="$biz_file"
	tail -c "$read_bytes" "$log_f" 2>/dev/null | tail -n 400 | awk -v biz_f="$existing_biz" -v now="$now_ts" '
	BEGIN {
		if (biz_f != "") {
			while ((getline line < biz_f) > 0) {
				if (split(line, f, "|") >= 3 && f[1] != "") {
					dt = now - (f[3] + 0)
					if (dt < 0) dt = 0
					if (dt < 3600) {
						dec = (f[2] + 0) * exp(-0.693147 * dt / 900.0)
						if (dec >= 0.15) {
							cnt[f[1]] = dec
							ts[f[1]] = f[3] + 0
						}
					}
				}
			}
			close(biz_f)
		}
	}
	/(WARN|ERROR|warn|error)/ && /outbound/ {
		s = $0
		nid = ""
		if (match(s, /(kwl-fo-|kwl-live-|spl-)[A-Za-z0-9_]+/)) {
			tok = substr(s, RSTART, RLENGTH)
			sub(/^(kwl-fo-|kwl-live-|spl-)/, "", tok)
			if (tok != "ai" && tok != "def" && tok != "smart") nid = tok
		} else if (match(s, /outbound\/[^ \[\]]+\[[A-Za-z0-9_]+\]/)) {
			tok = substr(s, RSTART, RLENGTH)
			sub(/^.*\[/, "", tok); sub(/\].*$/, "", tok)
			if (tok != "direct" && tok != "block" && tok != "dns-out") nid = tok
		}
		if (nid != "") {
			c = ((nid in cnt) ? cnt[nid] : 0) + 1.0
			if (c > 4.0) c = 4.0
			cnt[nid] = c
			ts[nid] = now
		}
	}
	END {
		for (k in cnt) {
			if (cnt[k] >= 0.15) {
				printf "%s|%.2f|%d\n", k, cnt[k], ts[k]
			}
		}
	}' > "$tmp_biz" 2>/dev/null && mv -f "$tmp_biz" "$biz_file" 2>/dev/null || rm -f "$tmp_biz" 2>/dev/null
}

# Passive 48h Hourly Delay & Loss Ring in TMP_PATH2 (/tmp RAM, zero Flash wear, survives service reload)
# Format: nid|hour_idx|total|ok|spikes|min_ms|sum_ms|max_ms|last_ms|last_ts
update_delay_history_ring() {
	local node_id="$1"
	local rtt_ms="${2:-0}"
	local stage="${3:-http}"
	[ -z "$node_id" ] || [ -z "$TMP_PATH2" ] && return 0
	[ "$stage" = "tcp" ] && return 0
	local now_ts=$(now_epoch)
	# Skip pre-NTP boot timestamps (< 2023-11-14) so bucket keys never corrupt
	[ "${now_ts:-0}" -ge 1700000000 ] 2>/dev/null || return 0
	mkdir -p "$TMP_PATH2" 2>/dev/null
	local ring_f="${TMP_PATH2}/delay_history.tsv"
	[ -f "$ring_f" ] || : > "$ring_f" 2>/dev/null
	local tmp_f="${ring_f}.tmp.$$"
	awk -F'|' -v nid="$node_id" -v ms="$rtt_ms" -v stg="$stage" -v now="$now_ts" '
	BEGIN {
		cur_h = int(now / 3600)
		min_h = cur_h - 47
		ms_n = ms + 0
		is_ok = (stg != "fail" && ms_n > 0) ? 1 : 0
		updated = 0
		skip_dup = 0
	}
	NF >= 10 && $1 != "" {
		h = $2 + 0
		if (h < min_h || h > cur_h + 1) next
		if ($1 == nid && h == cur_h) {
			updated = 1
			tot = $3 + 0
			ok = $4 + 0
			spk = $5 + 0
			mn = $6 + 0
			sm = $7 + 0
			mx = $8 + 0
			lm = $9 + 0
			lts = $10 + 0
			prev_ok = (lm > 0) ? 1 : 0
			if ((now - lts) >= 0 && (now - lts) < 15 && prev_ok == is_ok && (!is_ok || (ms_n - lm < 25 && lm - ms_n < 25))) {
				print $0
				next
			}
			tot = tot + 1
			if (is_ok) {
				avg = (ok > 0) ? (sm / ok) : ms_n
				spk_lim = (avg * 1.8 > 220) ? (avg * 1.8) : 220
				if (ok >= 1 && ms_n > spk_lim && (ms_n - avg) >= 75) spk = spk + 1
				ok = ok + 1
				if (mn <= 0 || ms_n < mn) mn = ms_n
				sm = sm + ms_n
				if (ms_n > mx) mx = ms_n
				lm = ms_n
			} else {
				lm = 0
			}
			printf "%s|%d|%d|%d|%d|%d|%d|%d|%d|%d\n", nid, cur_h, tot, ok, spk, mn, sm, mx, lm, now
		} else {
			print $0
		}
	}
	END {
		if (!updated) {
			if (is_ok) {
				printf "%s|%d|1|1|0|%d|%d|%d|%d|%d\n", nid, cur_h, ms_n, ms_n, ms_n, ms_n, now
			} else {
				printf "%s|%d|1|0|0|0|0|0|0|%d\n", nid, cur_h, now
			}
		}
	}' "$ring_f" 2>/dev/null > "$tmp_f" && mv -f "$tmp_f" "$ring_f" 2>/dev/null || rm -f "$tmp_f" 2>/dev/null
}

# Multi-dimensional Smart Score (0-100): Paily smooth log-latency + rolling loss + spike-clamped EMA degradation + passive biz-error penalty
update_smart_score_record() {
	local node_id="$1"
	local rtt_ms="${2:-0}"
	local stage="${3:-http}"
	[ -z "$node_id" ] && return 0
	local score_file="${TMP_PATH}/socks_auto_switch_${id}.score"
	local biz_file="${TMP_PATH}/socks_auto_switch_${id}.biz"
	local existing_biz=""
	[ -f "$biz_file" ] && existing_biz="$biz_file"
	mkdir -p "${score_file%/*}" 2>/dev/null
	[ -f "$score_file" ] || : > "$score_file" 2>/dev/null
	local now_ts=$(now_epoch)
	local tmp_f="${score_file}.tmp.$$"

	awk -F'|' -v nid="$node_id" -v ms="$rtt_ms" -v stg="$stage" -v now="$now_ts" -v biz_f="$existing_biz" '
	function calc_score(eff_ms, ok_c, fail_c, deg, biz_c, is_fail,   lat_s, tot, loss_p, deg_p, biz_p, sc) {
		if (is_fail || eff_ms <= 0) return 0
		lat_s = 100.0 / (1.0 + 0.32 * log(1.0 + (eff_ms / 95.0)))
		tot = ok_c + fail_c
		loss_p = (tot >= 2.0) ? ((fail_c / tot) * 32.0) : 0.0
		deg_p = (deg > 0) ? 10.0 : 0.0
		if (biz_c > 3.0) biz_c = 3.0
		biz_p = biz_c * 6.0
		sc = int(lat_s - loss_p - deg_p - biz_p + 0.5)
		if (sc < 1) sc = 1
		if (sc > 99) sc = 99
		return sc
	}
	BEGIN {
		if (biz_f != "") {
			while ((getline bl < biz_f) > 0) {
				if (split(bl, bf, "|") >= 3 && bf[1] != "") {
					dt = now - (bf[3] + 0)
					if (dt < 0) dt = 0
					dec = (bf[2] + 0) * exp(-0.693147 * dt / 900.0)
					if (dec >= 0.15) biz[bf[1]] = dec
				}
			}
			close(biz_f)
		}
		found = 0
		ms_n = ms + 0
		is_f = (stg == "fail" || ms_n <= 0) ? 1 : 0
	}
	NF >= 7 && $1 != "" {
		k = $1
		if (k == nid) {
			found = 1
			ema = $3 + 0
			ok_c = ($4 + 0) * 0.85
			fail_c = ($5 + 0) * 0.85
			deg = $6 + 0
			if (is_f) {
				fail_c = fail_c + 1.0
				deg = 1
				last_m = 0
			} else {
				ok_c = ok_c + 1.0
				last_m = ms_n
				if (ema <= 0) {
					ema = ms_n
				} else {
					cap = ema * 2.5 + 50
					eff = (ms_n > cap) ? cap : ms_n
					ema = int(ema * 0.75 + eff * 0.25 + 0.5)
				}
				if (ms_n > ema * 1.55 && ms_n > ema + 80) {
					deg = 1
				} else if (ms_n <= ema * 1.25 + 20) {
					deg = 0
				}
			}
			bc = (k in biz) ? biz[k] : 0.0
			sc = calc_score(last_m, ok_c, fail_c, deg, bc, is_f)
			printf "%s|%d|%d|%.2f|%.2f|%d|%d|%.2f|%d\n", k, last_m, ema, ok_c, fail_c, deg, sc, bc, now
		} else if ((now - ($NF + 0)) < 7200) {
			bc = (k in biz) ? biz[k] : 0.0
			last_m = $2 + 0
			ema = $3 + 0
			ok_c = $4 + 0
			fail_c = $5 + 0
			deg = $6 + 0
			sc = calc_score(last_m, ok_c, fail_c, deg, bc, (last_m <= 0 ? 1 : 0))
			printf "%s|%d|%d|%.2f|%.2f|%d|%d|%.2f|%d\n", k, last_m, ema, ok_c, fail_c, deg, sc, bc, ($NF + 0)
		}
	}
	END {
		if (!found) {
			ok_c = is_f ? 0.0 : 1.0
			fail_c = is_f ? 1.0 : 0.0
			ema = is_f ? 0 : ms_n
			deg = is_f ? 1 : 0
			bc = (nid in biz) ? biz[nid] : 0.0
			sc = calc_score(ms_n, ok_c, fail_c, deg, bc, is_f)
			printf "%s|%d|%d|%.2f|%.2f|%d|%d|%.2f|%d\n", nid, (is_f ? 0 : ms_n), ema, ok_c, fail_c, deg, sc, bc, now
		}
	}' "$score_file" 2>/dev/null > "$tmp_f" && mv -f "$tmp_f" "$score_file" 2>/dev/null || rm -f "$tmp_f" 2>/dev/null
}

# Prints "<score>:<degraded>:<biz_int>" for node_id
get_node_smart_meta() {
	local node_id="$1"
	local fallback_ms="${2:-0}"
	local score_file="${TMP_PATH}/socks_auto_switch_${id}.score"
	if [ -f "$score_file" ]; then
		local out
		out=$(awk -F'|' -v nid="$node_id" '$1 == nid { printf "%d:%d:%d", ($7+0), ($6+0), int(($8+0)+0.5); found=1; exit } END { if (!found) printf "" }' "$score_file" 2>/dev/null)
		if [ -n "$out" ]; then
			printf '%s' "$out"
			return 0
		fi
	fi
	if [ "${fallback_ms:-0}" -gt 0 ] 2>/dev/null; then
		awk -v m="$fallback_ms" 'BEGIN { sc = int(100.0 / (1.0 + 0.32 * log(1.0 + (m / 95.0))) + 0.5); if (sc<1) sc=1; if (sc>99) sc=99; printf "%d:0:0", sc }'
	else
		printf '0:0:0'
	fi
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
	update_smart_score_record "$node_id" "$rtt_ms" "$stage"
	[ "$id" = "socks_failover" ] && update_delay_history_ring "$node_id" "$rtt_ms" "$stage"
	if [ "$id" = "socks_failover" ] && [ -n "$TMP_PATH2" ]; then
		mkdir -p "$TMP_PATH2" 2>/dev/null
		cp -f "$rtt_file" "${TMP_PATH2}/smart_optimal.rtt" 2>/dev/null || true
		[ -f "${TMP_PATH}/socks_auto_switch_${id}.score" ] && cp -f "${TMP_PATH}/socks_auto_switch_${id}.score" "${TMP_PATH2}/smart_optimal.score" 2>/dev/null || true
	fi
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
		cd_until=$((now_ts + 1200))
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

is_clash_api_native() {
	local nid="$1"
	[ "$id" = "socks_failover" ] || return 1
	[ "$(get_cache_var "FAILOVER_BACKEND")" = "clash_api" ] || return 1
	[ -n "$nid" ] && [ -f "${TMP_PATH}/clash_api_nodes.list" ] || return 1
	grep -Fxq "$nid" "${TMP_PATH}/clash_api_nodes.list" 2>/dev/null
}

clash_api_test_delay() {
	local nid="$1"
	local t_sec="${2:-3}"
	local api_port=$(get_cache_var "CLASH_API_PORT")
	[ -n "$api_port" ] && [ "$(check_port_exists "$api_port" tcp)" -gt 0 ] || { printf '0'; return 1; }
	local api_secret=""
	[ -r "${TMP_PATH}/clash_api.secret" ] && api_secret=$(cat "${TMP_PATH}/clash_api.secret" 2>/dev/null)
	local t_ms=$((t_sec * 1000))
	local enc_url=$(printf '%s' "$probe_url" | sed -e 's/%/%25/g' -e 's/:/%3A/g' -e 's/\//%2F/g' -e 's/?/%3F/g' -e 's/&/%26/g' -e 's/=/%3D/g')
	local raw delay_ms
	if [ -n "$api_secret" ]; then
		raw=$(/usr/bin/curl -fsS --connect-timeout 2 --max-time $((t_sec + 2)) \
			-H "Authorization: Bearer ${api_secret}" \
			"http://127.0.0.1:${api_port}/proxies/kwl-fo-${nid}/delay?url=${enc_url}&timeout=${t_ms}" 2>/dev/null 8>&- 9>&-) || raw=""
	else
		raw=$(/usr/bin/curl -fsS --connect-timeout 2 --max-time $((t_sec + 2)) \
			"http://127.0.0.1:${api_port}/proxies/kwl-fo-${nid}/delay?url=${enc_url}&timeout=${t_ms}" 2>/dev/null 8>&- 9>&-) || raw=""
	fi
	delay_ms=$(printf '%s' "$raw" | sed -n 's/.*"delay"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -n 1)
	if [ -n "$delay_ms" ] && [ "$delay_ms" -gt 0 ] 2>/dev/null; then
		printf '%s' "$delay_ms"
		return 0
	fi
	printf '0'
	return 1
}

is_evening_qos_window() {
	is_returnhome_mode && return 1
	local hr=$(date +%H 2>/dev/null)
	hr=${hr#0}
	[ -n "$hr" ] && [ "$hr" -ge 20 ] && [ "$hr" -le 23 ] 2>/dev/null
}

# Verify real exit country code asynchronously once per 24h for AI Sticky anti-fake-region accuracy
refresh_active_node_loc_async() {
	local nid="$1"
	[ "$id" = "socks_failover" ] || return 0
	[ -n "$nid" ] || return 0
	is_returnhome_mode && return 0
	mkdir -p "${TMP_PATH2}" 2>/dev/null
	local cache_file="${TMP_PATH2}/node_loc.cache"
	local now_ts=$(now_epoch)
	if [ -f "$cache_file" ]; then
		local hit_ts=$(awk -F'|' -v n="$nid" '$1 == n { print ($3 + 0); exit }' "$cache_file" 2>/dev/null)
		if [ -n "$hit_ts" ] && [ $((now_ts - hit_ts)) -lt 86400 ] 2>/dev/null; then
			return 0
		fi
	fi
	local dial_socks=""
	if [ "$(get_cache_var "FAILOVER_BACKEND")" = "clash_api" ]; then
		dial_socks=$(get_cache_var "GLOBAL_SOCKS_server")
	elif [ "$(check_port_exists "$socks_port" tcp)" -gt 0 ]; then
		dial_socks="127.0.0.1:${socks_port}"
	fi
	[ -n "$dial_socks" ] || return 0
	(
		exec 8>&- 9>&-
		local trace loc tmp_f
		trace=$(/usr/bin/curl -fsSL --connect-timeout 3 --max-time 4 -A 'Mozilla/5.0' -x "socks5h://${dial_socks}" \
			"https://www.cloudflare.com/cdn-cgi/trace" 2>/dev/null) || exit 0
		loc=$(printf '%s\n' "$trace" | sed -n 's/^loc=\([A-Za-z][A-Za-z]\)$/\1/p' | head -n 1 | tr 'a-z' 'A-Z')
		[ -n "$loc" ] || exit 0
		tmp_f="${cache_file}.tmp.$$"
		{
			if [ -f "$cache_file" ]; then
				awk -F'|' -v n="$nid" '$1 != "" && $1 != n { print $0 }' "$cache_file" 2>/dev/null
			fi
			printf '%s|%s|%s\n' "$nid" "$loc" "$now_ts"
		} > "$tmp_f" 2>/dev/null && mv -f "$tmp_f" "$cache_file" 2>/dev/null
	) </dev/null >/dev/null 2>&1 &
}

# Evening ISP UDP QoS anti-stall check (64KB micro-burst) for QUIC/Hysteria2/TUIC nodes
apply_quic_qos_adjustment() {
	local nid="$1"
	local base_ms="$2"
	local proxy_endpoint="$3"
	[ -n "$base_ms" ] && [ "$base_ms" -gt 0 ] 2>/dev/null || { printf '0'; return 1; }
	is_evening_qos_window || { printf '%s' "$base_ms"; return 0; }
	local is_quic=$(lua -e "local api = require 'luci.kwall.api'; print(api.is_quic_udp_node_id('$nid') and '1' or '0')" 2>/dev/null)
	[ "$is_quic" = "1" ] || { printf '%s' "$base_ms"; return 0; }
	[ -n "$proxy_endpoint" ] || { printf '%s' "$base_ms"; return 0; }

	local speed_bps
	speed_bps=$(/usr/bin/curl -skL -A 'Mozilla/5.0' --range 0-65535 -o /dev/null \
		--connect-timeout 2 --max-time 3 -x "socks5h://${proxy_endpoint}" \
		-w "%{http_code}:%{speed_download}" "https://www.gstatic.com/webp/gallery/1.jpg" 2>/dev/null 8>&- 9>&-) || speed_bps="000:0"
	local adj_ms
	adj_ms=$(printf '%s' "$speed_bps" | awk -F: -v ms="$base_ms" '{
		code = $1; spd = $2 + 0
		if (code != "200" && code != "206") { printf "%d", ms + 500; exit }
		if (spd > 0 && spd < 32768) { printf "%d", ms + 600; exit }
		if (spd > 0 && spd < 131072) { printf "%d", ms + 320; exit }
		printf "%d", ms
	}')
	printf '%s' "${adj_ms:-$base_ms}"
}

# Returns "<result>:<rtt_ms>" (result: 0=ok, 1=proxy_fail, 2=wan_down)
# Uses 2-strike confirmation when the local proxy port is alive to filter transient 1-packet jitter.
test_proxy_rtt() {
	local cur_fo_node=$(get_cache_var "${id}")
	if is_clash_api_native "$cur_fo_node"; then
		local api_port=$(get_cache_var "CLASH_API_PORT")
		if [ -z "$api_port" ] || [ "$(check_port_exists "$api_port" tcp)" = "0" ]; then
			if check_wan_connectivity; then
				printf '1:0'
			else
				printf '2:0'
			fi
			return
		fi
		local cms
		cms=$(clash_api_test_delay "$cur_fo_node" "${connect_timeout}")
		if [ $? -eq 0 ] && [ "${cms:-0}" -gt 0 ]; then
			local g_socks=$(get_cache_var "GLOBAL_SOCKS_server")
			[ -n "$g_socks" ] && cms=$(apply_quic_qos_adjustment "$cur_fo_node" "$cms" "$g_socks")
			printf '0:%s' "${cms:-1}"
			return
		fi
		sleep 3 8>&- 9>&-
		cms=$(clash_api_test_delay "$cur_fo_node" "${connect_timeout}")
		if [ $? -eq 0 ] && [ "${cms:-0}" -gt 0 ]; then
			printf '0:%s' "${cms:-1}"
			return
		fi
		if check_wan_connectivity; then
			printf '1:0'
		else
			printf '2:0'
		fi
		return
	fi
	if [ "$(check_port_exists "$socks_port" tcp)" = "0" ]; then
		if check_wan_connectivity; then
			printf '1:0'
		else
			printf '2:0'
		fi
		return
	fi

	local res status ms
	res=$(test_url_rtt "${probe_url}" "${retry_num}" "${connect_timeout}" "-x socks5h://127.0.0.1:${socks_port}" "${socks_proxy_auth}")
	status="${res%%:*}"
	ms="${res#*:}"
	if [ "$status" = "200" ]; then
		printf '0:%s' "${ms:-1}"
		return
	fi

	# Second-chance confirmation after 3s pause before declaring outage on a live local port
	sleep 3 8>&- 9>&-
	res=$(test_url_rtt "${probe_url}" "${retry_num}" "${connect_timeout}" "-x socks5h://127.0.0.1:${socks_port}" "${socks_proxy_auth}")
	status="${res%%:*}"
	ms="${res#*:}"
	if [ "$status" = "200" ]; then
		printf '0:%s' "${ms:-1}"
		return
	fi

	if check_wan_connectivity; then
		printf '1:0'
	else
		printf '2:0'
	fi
}

parse_dual_rtt() {
	local r1="$1"
	local r2="$2"
	local dual="$3"
	awk -v a="$r1" -v b="$r2" -v mode="$dual" '
	function calc_ms(s,   p, c, pre, st, d, m) {
		split(s, p, ":")
		c = p[1]; if (c == "204") c = "200"
		if (c != "200") return 0
		pre = p[2] + 0
		st = p[3] + 0
		d = (st >= pre && pre >= 0) ? (st - pre) : st
		m = int(d * 1000 + 0.5)
		if (m < 1) m = 1
		return m
	}
	BEGIN {
		m1 = calc_ms(a)
		if (m1 <= 0) { printf "0"; exit }
		if (mode != "2") { printf "%d", m1; exit }
		m2 = calc_ms(b)
		if (m2 <= 0) { printf "0"; exit }
		printf "%d", int((m1 + m2 + 1) / 2)
	}'
}

# Stage 2 real end-to-end HTTP 204 test for a single node.
# $4 = "2" enables dual-sample confirmation (both samples must succeed; returns average ms).
WAN_OFFLINE_ABORT=0

snapshot_penalty_files() {
	local snap_tag="$1"
	for ext in rtt score cd; do
		local src_f="${TMP_PATH}/socks_auto_switch_${id}.${ext}"
		local bak_f="${TMP_PATH}/.wan_snap_${id}_${snap_tag}.${ext}"
		if [ -f "$src_f" ]; then
			cp -f "$src_f" "$bak_f" 2>/dev/null || true
		else
			rm -f "$bak_f" 2>/dev/null || true
		fi
	done
	if [ "$id" = "socks_failover" ] && [ -n "$TMP_PATH2" ] && [ -f "${TMP_PATH2}/delay_history.tsv" ]; then
		cp -f "${TMP_PATH2}/delay_history.tsv" "${TMP_PATH}/.wan_snap_${id}_${snap_tag}.dhist" 2>/dev/null || true
	fi
}

restore_penalty_files() {
	local snap_tag="$1"
	for ext in rtt score cd; do
		local dst_f="${TMP_PATH}/socks_auto_switch_${id}.${ext}"
		local bak_f="${TMP_PATH}/.wan_snap_${id}_${snap_tag}.${ext}"
		if [ -f "$bak_f" ]; then
			mv -f "$bak_f" "$dst_f" 2>/dev/null || true
		else
			rm -f "$dst_f" 2>/dev/null || true
		fi
	done
	if [ "$id" = "socks_failover" ] && [ -n "$TMP_PATH2" ] && [ -f "${TMP_PATH}/.wan_snap_${id}_${snap_tag}.dhist" ]; then
		mv -f "${TMP_PATH}/.wan_snap_${id}_${snap_tag}.dhist" "${TMP_PATH2}/delay_history.tsv" 2>/dev/null || true
	fi
}

clear_penalty_snapshots() {
	local snap_tag="$1"
	rm -f "${TMP_PATH}/.wan_snap_${id}_${snap_tag}."* 2>/dev/null || true
}

trip_wan_offline_circuit() {
	local snap_tag="$1"
	if ! check_wan_connectivity; then
		WAN_OFFLINE_ABORT=1
		[ -n "$snap_tag" ] && restore_penalty_files "$snap_tag"
		write_state_file "2" "0"
		echolog "${log_prefix} [WAN-OFFLINE] 检测到上游宽带/WAN 中断，已熔断冻结节点扣分、退避冷却与无效轮询切换，等待网络恢复..."
		return 0
	fi
	return 1
}

test_node_rtt() {
	local node_id="$1"
	local reuse_now_node="$2"
	local reuse_now_rtt="$3"
	local sample_cnt="${4:-1}"

	[ -z "$node_id" ] && { printf '0'; return 1; }
	[ "$(config_get_type "$node_id")" != "nodes" ] && { printf '0'; return 1; }

	if is_clash_api_native "$node_id"; then
		local c_ms1 c_ms2 c_avg
		c_ms1=$(clash_api_test_delay "$node_id" "${connect_timeout}")
		if [ $? -eq 0 ] && [ "${c_ms1:-0}" -gt 0 ]; then
			c_avg="$c_ms1"
			if [ "$sample_cnt" = "2" ]; then
				c_ms2=$(clash_api_test_delay "$node_id" "${connect_timeout}")
				if [ $? -eq 0 ] && [ "${c_ms2:-0}" -gt 0 ]; then
					c_avg=$(( (c_ms1 + c_ms2 + 1) / 2 ))
				else
					c_avg=0
				fi
			fi
			if [ "${c_avg:-0}" -gt 0 ]; then
				if [ -n "$reuse_now_node" ] && [ "$node_id" = "$reuse_now_node" ]; then
					local g_socks=$(get_cache_var "GLOBAL_SOCKS_server")
					[ -n "$g_socks" ] && c_avg=$(apply_quic_qos_adjustment "$node_id" "$c_avg" "$g_socks")
				fi
				update_rtt_record "$node_id" "$c_avg" "http"
				update_cooldown_record "$node_id" "1"
				printf '%s' "$c_avg"
				return 0
			fi
		fi
		if [ -n "$reuse_now_node" ] && [ "$node_id" = "$reuse_now_node" ] && [ "${reuse_now_rtt:-0}" -gt 0 ]; then
			printf '%s' "$reuse_now_rtt"
			return 0
		fi
		if [ "$WAN_OFFLINE_ABORT" != "1" ]; then
			update_rtt_record "$node_id" "0" "fail"
			update_cooldown_record "$node_id" "0"
		fi
		printf '0'
		return 1
	fi

	if [ -n "$reuse_now_node" ] && [ "$node_id" = "$reuse_now_node" ] && [ "$(check_port_exists "$socks_port" tcp)" -gt 0 ]; then
		local live_res live_code live_ms
		live_res=$(test_url_rtt "${probe_url}" 1 "${connect_timeout}" "-x socks5h://127.0.0.1:${socks_port}" "${socks_proxy_auth}")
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
		local _type _address _port _username _password _tmp_port curlx res1 res2="200:0:0.001" waited _use_tables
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
			res1=$(/usr/bin/curl -skIL -A 'Mozilla/5.0' -o /dev/null --connect-timeout "${connect_timeout}" --max-time $((connect_timeout + 3)) "$@" -x "$curlx" -w "%{http_code}:%{time_pretransfer}:%{time_starttransfer}" "${probe_url}" 2>/dev/null) || res1="000:0:0"
			if [ "$sample_cnt" = "2" ]; then
				res2=$(/usr/bin/curl -skIL -A 'Mozilla/5.0' -o /dev/null --connect-timeout "${connect_timeout}" --max-time $((connect_timeout + 3)) "$@" -x "$curlx" -w "%{http_code}:%{time_pretransfer}:%{time_starttransfer}" "${probe_url}" 2>/dev/null) || res2="000:0:0"
			fi
		else
			exec 8>"${LOCK_PATH}/${CONFIG}_socks_auto_switch_test.lock"
			flock -x 8 || { printf '0'; exit 1; }
			check_process
			_tmp_port=$(get_new_port 48800 tcp,udp) || { printf '0'; exit 1; }
			trap 'busybox pgrep -af "${TMP_PATH}/${test_flag}[._]" | awk "! /socks_auto_switch\\.sh/{print \$1}" | xargs -r kill -9 >/dev/null 2>&1; rm -f "$TMP_PATH/${test_flag}"*.* "${TMP_PATH2}/singbox_${test_flag}.db" 2>/dev/null' EXIT INT TERM
			NO_REC_PROCESS=1 "$APP_FILE" run_socks flag="$test_flag" node="$node_id" bind=127.0.0.1 socks_port="$_tmp_port" config_file="${test_flag}.json" 8>&- >/dev/null 2>&1
			[ "$(get_cache_var "NFT_READY")" = "1" ] && [ -s "$TMP_PATH/direct_node_list" ] && "${APP_PATH}/nftables.sh" filter_direct_node_list >/dev/null 2>&1 8>&-
			waited=0
			while [ "$waited" -lt 10 ]; do
				[ "$(check_port_exists "$_tmp_port" tcp)" -gt 0 ] && break
				sleep_quarter_sec
				waited=$((waited + 1))
			done
			if [ "$(check_port_exists "$_tmp_port" tcp)" -gt 0 ]; then
				flock -u 8 2>/dev/null
				exec 8>&-
			else
				busybox pgrep -af "${TMP_PATH}/${test_flag}[._]" | awk '! /socks_auto_switch\.sh/{print $1}' | xargs -r kill -9 >/dev/null 2>&1
				rm -f "$TMP_PATH/${test_flag}"*.* "${TMP_PATH2}/singbox_${test_flag}.db" 2>/dev/null
				trap - EXIT INT TERM
				flock -u 8 2>/dev/null || true
				exec 8>&-
				printf '0'
				exit 1
			fi
			curlx="socks5h://127.0.0.1:${_tmp_port}"
			/usr/bin/curl -skI -A 'Mozilla/5.0' -o /dev/null --connect-timeout "${connect_timeout}" --max-time $((connect_timeout + 2)) -x "$curlx" "${probe_url}" >/dev/null 2>&1 8>&-
			res1=$(/usr/bin/curl -skIL -A 'Mozilla/5.0' -o /dev/null --connect-timeout "${connect_timeout}" --max-time $((connect_timeout + 3)) -x "$curlx" -w "%{http_code}:%{time_pretransfer}:%{time_starttransfer}" "${probe_url}" 2>/dev/null 8>&-) || res1="000:0:0"
			if [ "$sample_cnt" = "2" ]; then
				res2=$(/usr/bin/curl -skIL -A 'Mozilla/5.0' -o /dev/null --connect-timeout "${connect_timeout}" --max-time $((connect_timeout + 3)) -x "$curlx" -w "%{http_code}:%{time_pretransfer}:%{time_starttransfer}" "${probe_url}" 2>/dev/null 8>&-) || res2="000:0:0"
			fi
			busybox pgrep -af "${TMP_PATH}/${test_flag}[._]" | awk '! /socks_auto_switch\.sh/{print $1}' | xargs -r kill -9 >/dev/null 2>&1
			rm -f "$TMP_PATH/${test_flag}"*.* "${TMP_PATH2}/singbox_${test_flag}.db" 2>/dev/null
			trap - EXIT INT TERM
		fi

		parse_dual_rtt "$res1" "$res2" "$sample_cnt"
	)
	if [ -n "$out_ms" ] && [ "$out_ms" -gt 0 ] 2>/dev/null; then
		update_rtt_record "$node_id" "$out_ms" "http"
		update_cooldown_record "$node_id" "1"
		printf '%s' "$out_ms"
		return 0
	fi
	if [ "$WAN_OFFLINE_ABORT" != "1" ]; then
		update_rtt_record "$node_id" "0" "fail"
		update_cooldown_record "$node_id" "0"
	fi
	printf '0'
	return 1
}

update_ewma_rtt() {
	local node_id="$1"
	local sample="$2"
	[ -z "$sample" ] || [ "$sample" -le 0 ] 2>/dev/null && return
	if [ "$ewma_node" != "$node_id" ] || [ "${ewma_rtt:-0}" -le 0 ]; then
		ewma_node="$node_id"
		ewma_rtt="$sample"
		return
	fi
	# Cap single momentary spike contribution to (2x baseline + 40ms) so transient bursts don't skew baseline
	local cap=$((ewma_rtt * 2 + 40))
	local eff="$sample"
	[ "$eff" -gt "$cap" ] && eff="$cap"
	ewma_rtt=$(( (ewma_rtt * 7 + eff * 3 + 5) / 10 ))
}

perform_switch() {
	local target_node="$1"
	local expected_prev="$2"
	local switch_reason="$3"
	local target_rtt="$4"
	local is_opt_switch="${5:-0}"

	[ -z "$target_node" ] && return 1
	check_process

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
	local outage_flag="1"
	[ "$is_opt_switch" = "1" ] && outage_flag="0"
	if NO_REC_PROCESS=1 "$APP_FILE" socks_node_switch flag="$id" new_node="$target_node" outage="$outage_flag" 9>&-; then
		local now_ts
		now_ts=$(now_epoch)
		last_switch_ts="$now_ts"
		if [ "$is_opt_switch" = "1" ] && [ -n "$expected_prev" ]; then
			prev_from_node="$expected_prev"
			prev_from_ts="$now_ts"
		fi
		ewma_node="$target_node"
		ewma_rtt="${target_rtt:-0}"
		streak_node=""
		streak_count=0
		restore_ok_streak=0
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

		[ "$tried" -eq 0 ] && snapshot_penalty_files "seq"
		cand_rtt=$(test_node_rtt "$new_node")
		if [ $? -eq 0 ] && [ "${cand_rtt:-0}" -gt 0 ]; then
			clear_penalty_snapshots "seq"
			if perform_switch "$new_node" "$2" "当前节点异常，容灾切换至" "$cand_rtt" "0"; then
				return 0
			fi
		else
			if trip_wan_offline_circuit "seq"; then
				return 2
			fi
		fi
		now_node="$new_node"
		tried=$((tried + 1))
	done
	clear_penalty_snapshots "seq"

	echolog "${log_prefix} 所有候选节点均不可用或切换失败！"
	return 1
}

try_switch_funnel_recovery() {
	local b_nodes="$1"
	local failed_node="$2"
	local shortlist best_node="" best_rtt=999999 best_is_fav="0" fav_first="0" cand cand_rtt tested_set=" " consec_fails=0
	if [ "$id" = "socks_failover" ] && [ "$(config_n_get @global[0] failover_fav_first 0)" = "1" ]; then
		fav_first="1"
	fi

	snapshot_penalty_files "fnl"
	shortlist=$(lua -e "local api = require 'luci.kwall.api'; print(api.smart_prescreen_nodes('$id', 5, '$failed_node', '1', '1') or '')" 2>/dev/null)
	for cand in $shortlist; do
		[ "$cand" = "$failed_node" ] && continue
		tested_set="${tested_set}${cand} "
		local cand_is_fav="0"
		[ "$fav_first" = "1" ] && [ "$(config_n_get "$cand" is_fav 0)" = "1" ] && cand_is_fav="1"
		cand_rtt=$(test_node_rtt "$cand")
		if [ $? -eq 0 ] && [ "${cand_rtt:-0}" -gt 0 ]; then
			consec_fails=0
			if { [ "$fav_first" = "1" ] && [ "$cand_is_fav" = "1" ] && [ "$best_is_fav" != "1" ]; } || \
			   { [ "$cand_is_fav" = "$best_is_fav" ] && [ "$cand_rtt" -lt "$best_rtt" ]; }; then
				best_rtt="$cand_rtt"
				best_node="$cand"
				best_is_fav="$cand_is_fav"
			fi
			if [ "$best_rtt" -le 80 ] && { [ "$fav_first" != "1" ] || [ "$best_is_fav" = "1" ]; }; then
				break
			fi
		else
			consec_fails=$((consec_fails + 1))
			if [ "$consec_fails" -ge 2 ] && trip_wan_offline_circuit "fnl"; then
				return 2
			fi
		fi
	done

	if [ -n "$best_node" ]; then
		clear_penalty_snapshots "fnl"
		if perform_switch "$best_node" "$failed_node" "当前节点异常，优选接管至" "$best_rtt" "0"; then
			return 0
		fi
	fi

	for cand in $b_nodes; do
		[ "$cand" = "$failed_node" ] && continue
		case "$tested_set" in *" $cand "*) continue ;; esac
		cand_rtt=$(test_node_rtt "$cand")
		if [ $? -eq 0 ] && [ "${cand_rtt:-0}" -gt 0 ]; then
			clear_penalty_snapshots "fnl"
			if perform_switch "$cand" "$failed_node" "当前节点异常，容灾接管至" "$cand_rtt" "0"; then
				return 0
			fi
		else
			consec_fails=$((consec_fails + 1))
			if [ "$consec_fails" -ge 2 ] && trip_wan_offline_circuit "fnl"; then
				return 2
			fi
		fi
	done

	if [ "$consec_fails" -ge 1 ] && trip_wan_offline_circuit "fnl"; then
		return 2
	fi
	clear_penalty_snapshots "fnl"
	echolog "${log_prefix} 所有候选节点均不可用或切换失败！"
	return 1
}

run_optimal_evaluation() {
	local now_node="$1"
	local cur_rtt="$2"
	local is_forced="$3"
	local is_qs_cal="${4:-0}"
	local now_ts shortlist cand cand_rtt best_node="" best_rtt=999999 eff_cur_rtt

	now_ts=$(now_epoch)

	# Sync manual UI switch timestamp into sticky dwell timer
	local manual_ts_file="${TMP_PATH}/socks_auto_switch_${id}.manual_ts"
	if [ -f "$manual_ts_file" ]; then
		local m_ts
		m_ts=$(cat "$manual_ts_file" 2>/dev/null)
		case "$m_ts" in ''|*[!0-9]*) m_ts=0 ;; esac
		if [ "$m_ts" -gt "$last_switch_ts" ] 2>/dev/null; then
			last_switch_ts="$m_ts"
			streak_node=""
			streak_count=0
		fi
	fi

	# 1. Long sticky dwell cooldown: at least max(2 * opt_interval, 900s) after any switch
	local min_dwell=$((opt_interval * 2))
	[ "${min_dwell:-0}" -lt 900 ] && min_dwell=900
	if [ "$is_forced" != "1" ] && [ "$initial_opt_done" = "1" ] && [ "$last_switch_ts" -gt 0 ]; then
		if [ $((now_ts - last_switch_ts)) -lt "$min_dwell" ]; then
			last_opt_ts="$now_ts"
			return 0
		fi
	fi

	# Compute effective baseline RTT = min(ewma_rtt, cur_rtt) so transient single-sample spikes never trigger unnecessary probes
	eff_cur_rtt="$cur_rtt"
	if [ "$ewma_node" = "$now_node" ] && [ "${ewma_rtt:-0}" -gt 0 ] && [ "$ewma_rtt" -lt "$eff_cur_rtt" ]; then
		eff_cur_rtt="$ewma_rtt"
	fi

	local cur_meta cur_score cur_deg cur_biz
	cur_meta=$(get_node_smart_meta "$now_node" "$eff_cur_rtt")
	cur_score="${cur_meta%%:*}"; local _cm_rest="${cur_meta#*:}"
	cur_deg="${_cm_rest%%:*}"; cur_biz="${_cm_rest#*:}"

	# 2. Good-Enough Comfort Floor: if current node is <= comfort_rtt AND not degraded / hitting passive core errors, stay silent & stable
	#    Exception: On initial boot calibration (when leaderboard has < 4 fresh HTTP-scored candidates), run one fast baseline scan to build leaderboard & verify optimal baseline node!
	local do_boot_cal=0
	if [ "$initial_opt_done" = "0" ] && [ "$id" = "socks_failover" ]; then
		local _fresh_sc=0
		local _sc_f="${TMP_PATH}/socks_auto_switch_${id}.score"
		if [ -f "$_sc_f" ]; then
			_fresh_sc=$(awk -F'|' -v now="$now_ts" 'NF>=7 && ($2+0)>0 && (now - ($NF+0)) <= 1800 { c++ } END { printf "%d", c+0 }' "$_sc_f" 2>/dev/null)
		fi
		[ "${_fresh_sc:-0}" -lt 4 ] 2>/dev/null && do_boot_cal=1
	fi

	local _need_fav_recover=0
	if [ "$id" = "socks_failover" ] && [ "$(config_n_get @global[0] failover_fav_first 0)" = "1" ] && [ "$(config_n_get "$now_node" is_fav 0)" != "1" ]; then
		_need_fav_recover=1
	fi
	if [ "$do_boot_cal" = "0" ] && [ "$_need_fav_recover" = "0" ] && [ "$is_forced" != "1" ] && [ "$is_qs_cal" != "1" ] && [ "${cur_deg:-0}" = "0" ] && [ "${cur_biz:-0}" -lt 2 ] && [ "${eff_cur_rtt:-0}" -gt 0 ] && [ "$eff_cur_rtt" -le "$comfort_rtt" ]; then
		last_opt_ts="$now_ts"
		streak_node=""
		streak_count=0
		initial_opt_done=1
		return 0
	fi
	if [ "$is_qs_cal" = "1" ] && [ "$do_boot_cal" = "0" ] && [ "${eff_cur_rtt:-0}" -gt 0 ] && [ "$eff_cur_rtt" -le 50 ]; then
		last_opt_ts="$now_ts"
		initial_opt_done=1
		return 0
	fi

	# 3. Active High-Throughput Traffic Guard (> 512 KB/s while healthy < 350ms): defer probe so active downloads/streams never stutter
	if [ "$is_forced" != "1" ] && [ "$do_boot_cal" = "0" ] && [ "${eff_cur_rtt:-0}" -gt 0 ] && [ "$eff_cur_rtt" -lt 350 ]; then
		if is_heavy_traffic_active; then
			return 0
		fi
	fi

	last_opt_ts="$now_ts"

	# Re-verify current active node warm RTT right now; if it already recovered into Comfort Floor (and initial leaderboard is built), skip candidate probing
	local warm_cur
	warm_cur=$(test_node_rtt "$now_node" "$now_node" "$cur_rtt" "1")
	if [ $? -eq 0 ] && [ "${warm_cur:-0}" -gt 0 ]; then
		cur_rtt="$warm_cur"
		update_ewma_rtt "$now_node" "$cur_rtt"
		write_state_file "0" "$cur_rtt"
		eff_cur_rtt="$cur_rtt"
		if [ "$ewma_node" = "$now_node" ] && [ "${ewma_rtt:-0}" -gt 0 ] && [ "$ewma_rtt" -lt "$eff_cur_rtt" ]; then
			eff_cur_rtt="$ewma_rtt"
		fi
		cur_meta=$(get_node_smart_meta "$now_node" "$eff_cur_rtt")
		cur_score="${cur_meta%%:*}"; _cm_rest="${cur_meta#*:}"
		cur_deg="${_cm_rest%%:*}"; cur_biz="${_cm_rest#*:}"
		if [ "$do_boot_cal" = "0" ] && [ "$_need_fav_recover" = "0" ] && [ "$is_forced" != "1" ] && [ "$is_qs_cal" != "1" ] && [ "${cur_deg:-0}" = "0" ] && [ "${cur_biz:-0}" -lt 2 ] && [ "$eff_cur_rtt" -le "$comfort_rtt" ]; then
			streak_node=""
			streak_count=0
			initial_opt_done=1
			return 0
		fi
		if [ "$is_qs_cal" = "1" ] && [ "$do_boot_cal" = "0" ] && [ "$eff_cur_rtt" -le 50 ]; then
			initial_opt_done=1
			return 0
		fi
	fi

	# Run Stage 1 TCP pre-screen + Stage 2 HTTP 204 check on Top candidates (8 on initial/manual/quickstart calibration, 4 routine)
	local sample_mode="2"
	local top_k="4"
	local ign_cd="$is_forced"
	if [ "$is_forced" = "1" ] || [ "$is_qs_cal" = "1" ] || [ "$do_boot_cal" = "1" ]; then
		sample_mode="1"
		ign_cd="1"
		top_k="8"
	fi
	local pref_hk="0"
	local lock_to_hk="0"
	if [ "$is_qs_cal" = "1" ]; then
		pref_hk="1"
		lock_to_hk=$(lua -e "local api = require 'luci.kwall.api'; print((not api.is_returnhome_mode() and api.is_hk_node(api.uci_get_c('$now_node', 'remarks'))) and '1' or '0')" 2>/dev/null)
	elif [ "$do_boot_cal" = "1" ]; then
		pref_hk=$(lua -e "local api = require 'luci.kwall.api'; print((not api.is_returnhome_mode()) and '1' or '0')" 2>/dev/null)
	fi
	local fav_first="0" cur_is_fav="0"
	if [ "$id" = "socks_failover" ] && [ "$(config_n_get @global[0] failover_fav_first 0)" = "1" ]; then
		fav_first="1"
		[ "$(config_n_get "$now_node" is_fav 0)" = "1" ] && cur_is_fav="1"
	fi
	local best_score="${cur_score:-0}"
	local best_is_fav="$cur_is_fav"
	best_node="$now_node"
	best_rtt="$eff_cur_rtt"
	local opt_consec_fails=0
	snapshot_penalty_files "opt"
	shortlist=$(lua -e "local api = require 'luci.kwall.api'; print(api.smart_prescreen_nodes('$id', $top_k, '', '$ign_cd', '$pref_hk') or '')" 2>/dev/null)

	# 4-way parallel Clash API pre-fetch for 1-sample initial/forced/quickstart scans (~1.5s for 8 nodes, zero race on score files)
	local use_par_prefetch=0
	if [ "$sample_mode" = "1" ] && [ "$(get_cache_var "FAILOVER_BACKEND")" = "clash_api" ]; then
		use_par_prefetch=1
		rm -f "${TMP_PATH}/.fo_par_${id}_"* 2>/dev/null
		local _pjobs=0
		for cand in $shortlist; do
			[ "$cand" = "$now_node" ] && continue
			if is_clash_api_native "$cand"; then
				(
					exec 8>&- 9>&-
					local _pms
					_pms=$(clash_api_test_delay "$cand" "${connect_timeout}")
					printf '%s' "${_pms:-0}" > "${TMP_PATH}/.fo_par_${id}_${cand}" 2>/dev/null
				) &
				_pjobs=$((_pjobs + 1))
				if [ "$_pjobs" -ge 4 ]; then
					wait
					_pjobs=0
				fi
			fi
		done
		[ "$_pjobs" -gt 0 ] && wait
	fi

	for cand in $shortlist; do
		[ "$cand" = "$now_node" ] && continue
		local cand_is_fav="0"
		if [ "$fav_first" = "1" ]; then
			[ "$(config_n_get "$cand" is_fav 0)" = "1" ] && cand_is_fav="1"
			if [ "$cur_is_fav" = "1" ] && [ "${eff_cur_rtt:-0}" -gt 0 ] && [ "$cand_is_fav" != "1" ]; then
				continue
			fi
		fi
		if [ "$lock_to_hk" = "1" ]; then
			local cand_is_hk
			cand_is_hk=$(lua -e "local api = require 'luci.kwall.api'; print(api.is_hk_node(api.uci_get_c('$cand', 'remarks')) and '1' or '0')" 2>/dev/null)
			[ "$cand_is_hk" != "1" ] && continue
		fi
		if [ "$use_par_prefetch" = "1" ] && [ -f "${TMP_PATH}/.fo_par_${id}_${cand}" ]; then
			cand_rtt=$(cat "${TMP_PATH}/.fo_par_${id}_${cand}" 2>/dev/null)
			rm -f "${TMP_PATH}/.fo_par_${id}_${cand}" 2>/dev/null
			if [ -n "$cand_rtt" ] && [ "$cand_rtt" -gt 0 ] 2>/dev/null; then
				update_rtt_record "$cand" "$cand_rtt" "http"
				update_cooldown_record "$cand" "1"
			else
				cand_rtt=0
				if [ "$WAN_OFFLINE_ABORT" != "1" ]; then
					update_rtt_record "$cand" "0" "fail"
					update_cooldown_record "$cand" "0"
				fi
			fi
		else
			cand_rtt=$(test_node_rtt "$cand" "$now_node" "$cur_rtt" "$sample_mode")
		fi
		if [ "${cand_rtt:-0}" -gt 0 ] 2>/dev/null; then
			opt_consec_fails=0
			local cand_meta cand_sc
			cand_meta=$(get_node_smart_meta "$cand" "$cand_rtt")
			cand_sc="${cand_meta%%:*}"
			if { [ "$fav_first" = "1" ] && [ "$cand_is_fav" = "1" ] && [ "$best_is_fav" != "1" ]; } || \
			   { [ "$cand_is_fav" = "$best_is_fav" ] && { [ "${cand_sc:-0}" -gt "$best_score" ] || { [ "${cand_sc:-0}" -eq "$best_score" ] && [ "$cand_rtt" -lt "$best_rtt" ]; }; }; }; then
				best_score="$cand_sc"
				best_rtt="$cand_rtt"
				best_node="$cand"
				best_is_fav="$cand_is_fav"
			fi
		else
			opt_consec_fails=$((opt_consec_fails + 1))
			if [ "$opt_consec_fails" -ge 2 ] && trip_wan_offline_circuit "opt"; then
				rm -f "${TMP_PATH}/.fo_par_${id}_"* 2>/dev/null
				return 2
			fi
		fi
	done
	rm -f "${TMP_PATH}/.fo_par_${id}_"* 2>/dev/null
	clear_penalty_snapshots "opt"
	[ "$id" = "socks_failover" ] && lua -e "local api = require 'luci.kwall.api'; pcall(api.sync_all_smart_http_to_delays_cache, '$id')" >/dev/null 2>&1

	if [ -z "$best_node" ] || [ "$best_node" = "$now_node" ] || [ "${eff_cur_rtt:-0}" -le 0 ]; then
		streak_node=""
		streak_count=0
		if [ "$is_forced" = "1" ]; then
			echolog "${log_prefix} [SCORE] [keep] 现任【$(config_n_get "$now_node" remarks)】综合评分 ${cur_score}分 (${cur_rtt}ms) 已是最优，保持稳定连接"
		elif [ "$do_boot_cal" = "1" ]; then
			echolog "${log_prefix} [SCORE] [init] 初始基准建榜完成，现任【$(config_n_get "$now_node" remarks)】综合评分 ${cur_score}分 (${cur_rtt}ms) 已是最优基准节点"
		fi
		initial_opt_done=1
		return 0
	fi

	# 4. Composite Score + Latency Hysteresis (>12% cost reduction / score gain OR passive biz-error escape)
	local req_diff="$min_diff"
	local req_pct=35
	local req_score_gain=6
	if [ "$is_qs_cal" = "1" ] || [ "$do_boot_cal" = "1" ]; then
		req_diff=20
		req_pct=18
		req_score_gain=4
	elif [ "$is_forced" != "1" ] && [ -n "$prev_from_node" ] && [ "$best_node" = "$prev_from_node" ] && [ $((now_ts - prev_from_ts)) -lt 1800 ]; then
		req_diff=$((min_diff + 30))
		req_pct=45
		req_score_gain=10
	fi

	local diff_ms=$((eff_cur_rtt - best_rtt))
	local score_gain=$((best_score - cur_score))
	local cur_cost=$((100 - cur_score))
	[ "$cur_cost" -lt 1 ] && cur_cost=1
	local lat_hyst_ok=0
	local score_hyst_ok=0
	if [ "$fav_first" = "1" ] && [ "$best_is_fav" = "1" ] && [ "$cur_is_fav" != "1" ]; then
		lat_hyst_ok=1
		score_hyst_ok=1
	elif [ "$diff_ms" -ge "$req_diff" ] && [ $((diff_ms * 100)) -ge $((eff_cur_rtt * req_pct)) ]; then
		lat_hyst_ok=1
	fi
	if [ "$score_gain" -ge "$req_score_gain" ] && [ $((score_gain * 100)) -ge $((cur_cost * 12)) ]; then
		score_hyst_ok=1
	fi
	# If current node has passive business errors/degradation and challenger is cleanly >= 8 pts higher, escape fake-alive node!
	if { [ "${cur_biz:-0}" -ge 2 ] || [ "${cur_deg:-0}" = "1" ]; } && [ "$score_gain" -ge 8 ]; then
		score_hyst_ok=1
	fi

	if [ "$lat_hyst_ok" != "1" ] && [ "$score_hyst_ok" != "1" ]; then
		streak_node=""
		streak_count=0
		echolog "${log_prefix} [SCORE] [hold] 挑战者【$(config_n_get "$best_node" remarks)】(${best_score}分/${best_rtt}ms) vs 现任【$(config_n_get "$now_node" remarks)】(${cur_score}分/${eff_cur_rtt}ms)：增益 +${score_gain}分 未达在位防抖阈值，保持当前连接"
		initial_opt_done=1
		return 0
	fi

	# One-shot Quickstart / Initial Boot E2E HTTP 204 calibration switches seamlessly once meaningful gain is verified
	if [ "$is_qs_cal" = "1" ] || [ "$do_boot_cal" = "1" ]; then
		initial_opt_done=1
		local _cal_tag="一键导入端到端校准"
		[ "$do_boot_cal" = "1" ] && _cal_tag="[SCORE] [init] 初始基准优选（${cur_score}分/${eff_cur_rtt}ms → ${best_score}分/${best_rtt}ms）"
		perform_switch "$best_node" "$now_node" "${_cal_tag}，无感切换至" "$best_rtt" "1"
		return $?
	fi

	# Manual "Optimize Now" switches immediately once threshold is met
	if [ "$is_forced" = "1" ]; then
		initial_opt_done=1
		perform_switch "$best_node" "$now_node" "[SCORE] [switch] 手动优选（${cur_score}分/${eff_cur_rtt}ms → ${best_score}分/${best_rtt}ms），无感切换至" "$best_rtt" "1"
		return $?
	fi

	# Initial boot pass only switches in 1 round if boot node is genuinely slow (> comfort_rtt + min_diff)
	if [ "$initial_opt_done" = "0" ]; then
		initial_opt_done=1
		if [ "$eff_cur_rtt" -gt $((comfort_rtt + min_diff)) ]; then
			perform_switch "$best_node" "$now_node" "初始节点延迟偏高 (${eff_cur_rtt}ms)，优选切换至" "$best_rtt" "1"
			return $?
		fi
		streak_node="$best_node"
		streak_count=1
		return 0
	fi

	# 5. Routine background scans strictly require 2 consecutive wins by the candidate to eliminate transient jitter
	if [ "$streak_node" = "$best_node" ]; then
		streak_count=$((streak_count + 1))
	else
		streak_node="$best_node"
		streak_count=1
	fi

	if [ "$streak_count" -ge 2 ]; then
		perform_switch "$best_node" "$now_node" "[SCORE] [switch] 连续 2 轮确认更优（${cur_score}分/${eff_cur_rtt}ms → ${best_score}分/${best_rtt}ms），无感切换至" "$best_rtt" "1"
		return $?
	fi

	return 0
}

test_auto_switch() {
	local b_nodes="$1"
	local is_forced="$2"
	local is_qs_cal="${3:-0}"
	local now_node
	WAN_OFFLINE_ABORT=0

	now_node=$(get_cache_var "${id}")
	[ -z "$now_node" ] && return 1
	scan_core_biz_errors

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
		update_ewma_rtt "$now_node" "$cur_rtt"
		update_rtt_record "$now_node" "$cur_rtt" "http"
		update_cooldown_record "$now_node" "1"
		refresh_active_node_loc_async "$now_node"
	fi

	if [ "$status" = "2" ]; then
		echolog "${log_title}：无法连接到外部网络，等待网络恢复..."
		return 2
	fi

	# Primary-Backup Failover strategy: require 2 consecutive healthy checks before restoring back to primary node
	if [ "$strategy" != "optimal" ] && [ "$restore_switch" = "1" ] && [ -n "$main_node" ] && [ "$now_node" != "$main_node" ] && [ "$(config_get_type "$main_node")" = "nodes" ]; then
		local main_rtt
		main_rtt=$(test_node_rtt "$main_node")
		if [ $? -eq 0 ] && [ "${main_rtt:-0}" -gt 0 ]; then
			restore_ok_streak=$((restore_ok_streak + 1))
			if [ "$is_forced" = "1" ] || [ "$restore_ok_streak" -ge 2 ]; then
				if perform_switch "$main_node" "$now_node" "主节点已连续稳定恢复，自动切回" "$main_rtt" "0"; then
					return 0
				fi
			fi
		else
			restore_ok_streak=0
		fi
	else
		restore_ok_streak=0
	fi

	if [ "$status" = "0" ]; then
		if [ "$id" = "socks_failover" ] && { [ "$strategy" = "optimal" ] || [ "$is_qs_cal" = "1" ]; }; then
			local now_ts
			now_ts=$(now_epoch)
			if [ "$is_forced" = "1" ] || [ "$is_qs_cal" = "1" ] || [ "$initial_opt_done" = "0" ] || [ $((now_ts - last_opt_ts)) -ge "$opt_interval" ]; then
				run_optimal_evaluation "$now_node" "$cur_rtt" "$is_forced" "$is_qs_cal"
			fi
		fi
		return 0
	fi

	if ! check_wan_connectivity; then
		write_state_file "2" "0"
		echolog "${log_prefix} [WAN-OFFLINE] 检测到上游宽带/WAN 中断，已冻结当前节点扣分与切换，等待网络恢复..."
		return 2
	fi
	update_rtt_record "$now_node" "0" "fail"
	update_cooldown_record "$now_node" "0"
	echolog "${log_prefix}【$(config_n_get "$now_node" type)：[$(config_n_get "$now_node" remarks)]】经二次复核确认连通性异常。"
	if [ "$strategy" = "optimal" ] || [ "$pool_mode" != "manual" ]; then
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
	socks_proxy_auth=""
	if [ "$id" != "socks_failover" ] && [ "$(config_n_get "$id" enable_auth 0)" = "1" ]; then
		local _su=$(config_n_get "$id" username)
		local _sp=$(config_n_get "$id" password)
		[ -n "$_su" ] && [ -n "$_sp" ] && socks_proxy_auth="${_su}:${_sp}"
	fi
	delay=$(config_n_get "$id" autoswitch_testing_time 30)
	connect_timeout=$(config_n_get "$id" autoswitch_connect_timeout 3)
	retry_num=$(config_n_get "$id" autoswitch_retry_num 1)
	restore_switch=$(config_n_get "$id" autoswitch_restore_switch 1)
	probe_url=$(get_probe_url)
	if [ "$id" = "socks_failover" ]; then
		strategy=$(config_n_get "$id" autoswitch_strategy "optimal")
		opt_interval=$(config_n_get "$id" autoswitch_opt_interval 600)
		comfort_rtt=$(config_n_get "$id" autoswitch_comfort_rtt 130)
		min_diff=$(config_n_get "$id" autoswitch_min_diff 60)
		pool_mode=$(config_n_get "$id" autoswitch_pool_mode "auto")
	else
		strategy="failover"
		opt_interval=600
		comfort_rtt=130
		min_diff=60
		pool_mode=$(config_n_get "$id" backup_node_add_mode)
		if [ -z "$pool_mode" ]; then
			[ -n "$(uci -q get ${CONFIG}.${id}.autoswitch_backup_node)" ] && pool_mode="manual" || pool_mode="auto"
		fi
	fi
	case "$delay" in ''|*[!0-9]*) delay=30 ;; esac
	case "$connect_timeout" in ''|*[!0-9]*) connect_timeout=3 ;; esac
	case "$retry_num" in ''|*[!0-9]*) retry_num=1 ;; esac
	case "$opt_interval" in ''|*[!0-9]*) opt_interval=600 ;; esac
	case "$comfort_rtt" in ''|*[!0-9]*) comfort_rtt=130 ;; esac
	case "$min_diff" in ''|*[!0-9]*) min_diff=60 ;; esac
	[ "$delay" -lt 10 ] && delay=10
	[ "$connect_timeout" -lt 1 ] && connect_timeout=1
	[ "$opt_interval" -lt 60 ] && opt_interval=60
	[ "$comfort_rtt" -lt 40 ] && comfort_rtt=40
	[ "$min_diff" -lt 20 ] && min_diff=20
}

start() {
	id=$1
	is_switch_daemon_enabled || return 0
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
	restore_ok_streak=0
	ewma_node=""
	ewma_rtt=0
	prev_from_node=""
	prev_from_ts=0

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
	local qs_cal_pending=0
	if [ "$id" = "socks_failover" ]; then
		local persist_rtt="${TMP_PATH2}/smart_optimal.rtt"
		local persist_sc="${TMP_PATH2}/smart_optimal.score"
		local seed_rtt="${TMP_PATH2}/quickstart_seed.rtt"
		local live_rtt="${TMP_PATH}/socks_auto_switch_${id}.rtt"
		local live_sc="${TMP_PATH}/socks_auto_switch_${id}.score"
		if [ ! -s "$live_rtt" ] && [ -s "$persist_rtt" ]; then
			cp -f "$persist_rtt" "$live_rtt" 2>/dev/null || true
		fi
		if [ ! -s "$live_sc" ] && [ -s "$persist_sc" ]; then
			cp -f "$persist_sc" "$live_sc" 2>/dev/null || true
		fi
		if [ -s "$seed_rtt" ]; then
			[ ! -s "$live_rtt" ] && cp -f "$seed_rtt" "$live_rtt" 2>/dev/null
			rm -f "$seed_rtt" 2>/dev/null
		fi
		local qs_flag="${TMP_PATH2}/quickstart_calibrate.flag"
		if [ -f "$qs_flag" ]; then
			local qs_raw qs_ts now_boot
			qs_raw=$(cat "$qs_flag" 2>/dev/null)
			rm -f "$qs_flag" 2>/dev/null
			qs_ts="${qs_raw%%|*}"
			case "$qs_ts" in ''|*[!0-9]*) qs_ts=0 ;; esac
			now_boot=$(now_epoch)
			if [ "$qs_ts" -gt 0 ] && [ $((now_boot - qs_ts)) -le 180 ] 2>/dev/null; then
				qs_cal_pending=1
			fi
		fi
	fi

	local _empty_pool_logged=0
	while [ -n "$backup_node" ]; do
		if [ "$id" = "socks_failover" ]; then
			is_switch_daemon_enabled || break
			local prev_strategy="$strategy"
			reload_runtime_params
			[ "$prev_strategy" != "$strategy" ] && {
				initial_opt_done=0
				streak_node=""
				streak_count=0
				restore_ok_streak=0
			}
			if ! prepare_backup_list; then
				if [ "$_empty_pool_logged" = "0" ]; then
					echolog "  - ${log_prefix} 候选节点池暂时为空（可能正在更新订阅），等待 ${delay}s 后自动恢复..."
					_empty_pool_logged=1
				fi
				sleep "${delay}" 8>&- 9>&- &
				sleep_pid=$!
				wait "$sleep_pid" 2>/dev/null
				sleep_pid=""
				backup_node="__waiting_pool__"
				continue
			fi
			_empty_pool_logged=0
		fi
		force_now=0
		if [ -f "$force_file" ]; then
			rm -f "$force_file"
			force_now=1
		fi
		check_process
		local run_qs_cal=0
		if [ "$qs_cal_pending" = "1" ]; then
			qs_cal_pending=0
			run_qs_cal=1
			sleep 2 8>&- 9>&-
		fi
		test_auto_switch "$backup_node" "$force_now" "$run_qs_cal"
		sleep "${delay}" 8>&- 9>&- &
		sleep_pid=$!
		wait "$sleep_pid" 2>/dev/null
		sleep_pid=""
	done
	rm -f "${TMP_PATH}/socks_auto_switch_${id}.pid"
}

start "$@"
