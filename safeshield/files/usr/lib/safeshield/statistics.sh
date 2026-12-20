# shellcheck shell=ash

# Paths are defined by core.sh before these helpers are called.
# shellcheck disable=SC2154

SS_STATISTICS_POLL_COMMAND="${SS_STATISTICS_POLL_COMMAND:-/usr/libexec/safeshield-stats-poll}"
SS_STATISTICS_REBASELINE_FILE="${SS_STATISTICS_REBASELINE_FILE:-${SS_STATISTICS_DIR:-/tmp/safeshield/statistics}/rebaseline}"

ss_statistics_profile_code() {
	local board=""
	local profile=""

	if command -v ss_identity_board_name >/dev/null 2>&1 && command -v ss_identity_profile_code >/dev/null 2>&1; then
		board="$(ss_identity_board_name 2>/dev/null || true)"
		if [ -n "$board" ]; then
			profile="$(ss_identity_profile_code "$board" 2>/dev/null || true)"
		fi
	fi

	case "$profile" in
		'' | unknown)
			[ -n "${SS_IDENTITY_PROFILE:-}" ] && profile="${SS_IDENTITY_PROFILE}"
			;;
	esac
	[ -n "$profile" ] || profile="unknown"
	printf '%s\n' "$profile"
}

ss_statistics_effective_snapshot_interval() {
	local configured="${1:-60}"

	if [ "$configured" = "60" ] && [ "$(ss_statistics_profile_code)" = "gl_mt300n_v2" ]; then
		printf '%s\n' '300'
		return 0
	fi
	printf '%s\n' "$configured"
}

ss_statistics_persistence_enabled() {
	case "$(ss_statistics_profile_code)" in
		gl_mt300n_v2)
			return 1
			;;
		*)
			return 0
			;;
	esac
}

ss_statistics_source_available() {
	[ -x "$SS_STATISTICS_POLL_COMMAND" ] || return 1
	"$SS_STATISTICS_POLL_COMMAND" >/dev/null 2>&1
}

ss_statistics_request_rebaseline() {
	mkdir -p "${SS_STATISTICS_REBASELINE_FILE%/*}" || return 1
	: >"${SS_STATISTICS_REBASELINE_FILE}" || return 1
}

ss_statistics_disable_if_dnsmasq_unpatched() {
	[ "${ss_enabled}" = "1" ] || return 0
	[ "${ss_statistics_enabled}" = "1" ] || return 0
	ss_dnsmasq_safeshield_block_supported && return 0

	log_warn 'Disabling SafeShield statistics at runtime because dnsmasq does not provide the SafeShield extension'
	ss_status_set health_dnsmasq_features '0'
	ss_status_add_warning 'statistics_disabled_dnsmasq_safeshield_patch_unavailable'

	# Keep the configured preference intact. A later firmware upgrade that adds
	# the dnsmasq extension can therefore restore statistics automatically.
	ss_statistics_enabled='0'
	return 0
}

ss_statistics_add_procd_instance() {
	procd_open_instance statistics
	procd_set_param command /usr/libexec/safeshield-statsd
	procd_set_param respawn 3600 5 5
	procd_set_param stdout 1
	procd_set_param stderr 1
	procd_set_param file /etc/config/safeshield
	procd_set_param data service safeshield-statistics
	procd_close_instance
}

# Read live committed UCI on every attempt, not a cached config_load result.
ss_statistics_cloud_epoch() {
	local epoch
	[ "$(uci -q get safeshield.config.statistics_consent_version)" = 2 ] || return 1
	[ "$(uci -q get safeshield.config.enabled)" = 1 ] || return 1
	[ "$(uci -q get safeshield.config.statistics_enabled)" = 1 ] || return 1
	[ "$(uci -q get safeshield.config.cloud_statistics_enabled)" = 1 ] || return 1
	epoch="$(uci -q get safeshield.config.statistics_consent_epoch)" || return 1
	is_valid_integer "$epoch" && [ "$epoch" -ge 1700000000 ] 2>/dev/null || return 1
	[ "$(uci -q get safeshield.config.cloud_statistics_consent_at)" -ge 1700000000 ] 2>/dev/null || return 1
	printf '%s\n' "$epoch"
}

ss_statistics_cloud_synced() {
	local epoch binding response='/tmp/safeshield/privacy-sync/binding.json'
	epoch="$(ss_statistics_cloud_epoch)" || return 1
	binding="$(uci -q get safeshield.config.statistics_consent_binding)" || return 1
	[ -n "$binding" ] && [ -s "$response" ] || return 1
	[ "$(ss_json_get_file "$response" '@.binding_id')" = "$binding" ] &&
		[ "$(ss_json_get_file "$response" '@.minimum_epoch')" = "$epoch" ] &&
		[ "$(cat /tmp/safeshield/privacy-sync/accepted 2>/dev/null)" = "$epoch" ]
}

ss_statistics_cloud_allowed() {
	ss_statistics_cloud_epoch >/dev/null
}

# A new cloud grant must start from a fresh DNS counter baseline. Without
# this handshake, a poll crossing the consent boundary could count old traffic.
ss_statistics_cloud_ready() {
	local epoch
	epoch="$(ss_statistics_cloud_epoch)" || return 1
	[ "$(cat "${SS_STATISTICS_DIR}/cloud.baseline" 2>/dev/null)" = "$epoch" ] &&
		[ ! -e "$SS_STATISTICS_REBASELINE_FILE" ]
}

ss_statistics_prepare_cloud_baseline() {
	local epoch
	epoch="$(ss_statistics_cloud_epoch)" || return 0
	[ "$(cat "${SS_STATISTICS_DIR}/cloud.baseline" 2>/dev/null)" = "$epoch" ] && return 0
	ss_statistics_request_rebaseline || return 1
	printf '%s\n' "$epoch" >"${SS_STATISTICS_DIR}/cloud.baseline"
}

ss_statistics_clear_cloud_runtime() {
	ss_statistics_clear_upload_credentials
	rm -f "$(ss_statistics_upload_entitlement_path)" \
		"${SS_STATISTICS_UPLOAD_PENDING_FILE}" "${SS_STATISTICS_UPLOAD_PENDING_META_FILE}" \
		"${SS_STATISTICS_UPLOAD_STATE_FILE}" "${SS_STATISTICS_DIR}/upload.response.json" \
		"${SS_STATISTICS_DIR}/cloud.baseline" "${SS_STATISTICS_DIR}/upload.received" \
		"${SS_STATISTICS_DIR}"/upload.pending.json.tmp.* "${SS_STATISTICS_DIR}"/upload.pending.meta.tmp.* \
		"${SS_STATISTICS_DIR}"/upload.received.tmp.* "${SS_STATISTICS_DIR}"/upload.state.tmp.* "${SS_STATISTICS_DIR}"/upload.credentials.tmp.*
}

# The collector flushes on TERM. Wait for its lock before removing its data.
ss_statistics_purge_local() {
	local lock="${SS_STATISTICS_DIR}/collector.lock" rc=0
	ss_lock_wait "$lock" 15 || return 1
	rm -f "${SS_STATISTICS_STATE_FILE}" "${SS_STATISTICS_JSON_FILE}" \
		"${SS_STATISTICS_UPLOAD_JSON_FILE}" \
		"${SS_STATISTICS_DIR}/state.tsv.tmp" "${SS_STATISTICS_DIR}/statistics.json.tmp" \
		"${SS_STATISTICS_DIR}/upload.json.tmp" "${SS_STATISTICS_DIR}/state.tsv.journal.tmp" \
		"${SS_STATSD_PERSISTENT_STATE_FILE:-/etc/safeshield/statistics-state.tsv}" \
		"${SS_STATSD_PERSISTENT_JOURNAL_FILE:-/etc/safeshield/statistics-journal.tsv}" \
		"${SS_STATSD_SEQUENCE_FILE:-/etc/safeshield/statistics-sequence.tsv}" \
		"${SS_STATSD_PERSISTENT_STATE_FILE:-/etc/safeshield/statistics-state.tsv}.tmp" \
		"${SS_STATSD_PERSISTENT_JOURNAL_FILE:-/etc/safeshield/statistics-journal.tsv}.tmp" \
		"${SS_STATSD_SEQUENCE_FILE:-/etc/safeshield/statistics-sequence.tsv}.tmp" || rc=1
	ss_statistics_request_rebaseline || rc=1
	ss_lock_release "$lock" || rc=1
	return "$rc"
}

ss_statistics_add_upload_procd_instance() {
	local epoch
	ss_statistics_cloud_allowed || return 0
	epoch="$(ss_statistics_cloud_epoch)" || return 0
	procd_open_instance statistics-upload
	procd_set_param command /usr/libexec/safeshield-statistics-uploader
	procd_set_param respawn 3600 5 5
	procd_set_param stdout 1
	procd_set_param stderr 1
	procd_set_param file /etc/config/safeshield
	procd_set_param data service safeshield-statistics-upload consent_epoch "$epoch"
	procd_close_instance
}

ss_statistics_reconcile_runtime() {
	if ! ss_statistics_cloud_allowed; then
		procd_kill "${PKG_NAME}" statistics-upload >/dev/null 2>&1 || true
		ss_statistics_clear_cloud_runtime || return 1
	fi

	if [ "${ss_enabled}" = "1" ] && [ "${ss_statistics_enabled}" = "1" ]; then
		ss_require_supported_dnsmasq || {
			log_error "Failed dnsmasq compatibility check while enabling statistics"
			return 1
		}

		ss_statistics_disable_if_dnsmasq_unpatched || return 1
	fi

	if [ "${ss_enabled}" != "1" ] || [ "${ss_statistics_enabled}" != "1" ]; then
		procd_kill "${PKG_NAME}" statistics >/dev/null 2>&1 || true
		procd_kill "${PKG_NAME}" statistics-upload >/dev/null 2>&1 || true
		if [ "${ss_statistics_enabled}" != "1" ]; then
			ss_statistics_purge_local || return 1
		fi
		ss_statistics_request_rebaseline || {
			log_error "Failed to mark statistics for rebaseline while statistics are inactive"
			return 1
		}

		return 0
	fi

	ss_statistics_source_available || {
		log_error "dnsmasq SafeShield statistics UBus source is unavailable"
		return 1
	}

	# The collector owns the baseline marker. A new cloud opt-in must restart
	# it even if local collection is already running; do not clear local history.
	if ss_statistics_cloud_allowed && ! ss_statistics_cloud_ready; then
		procd_kill "${PKG_NAME}" statistics >/dev/null 2>&1 || true
		ss_lock_wait "${SS_STATISTICS_DIR}/collector.lock" 15 || return 1
		ss_lock_release "${SS_STATISTICS_DIR}/collector.lock" || return 1
	fi
	procd_open_service "${PKG_NAME}"
	ss_statistics_add_procd_instance
	ss_statistics_add_upload_procd_instance
	procd_close_service add
}

ss_statistics_upload_credentials_path() {
	printf '%s\n' "${SS_STATISTICS_UPLOAD_CREDENTIALS_FILE:-${SS_STATISTICS_DIR:-/tmp/safeshield/statistics}/upload.credentials}"
}

ss_statistics_upload_entitlement_path() {
	printf '%s\n' "${SS_STATISTICS_UPLOAD_ENTITLEMENT_FILE:-${SS_STATISTICS_DIR:-/tmp/safeshield/statistics}/upload.entitlement}"
}

ss_statistics_set_upload_entitlement() {
	local state="$1"
	local path tmp old_umask checked_at

	case "$state" in
		allowed | denied) ;;
		unknown)
			rm -f "$(ss_statistics_upload_entitlement_path)"
			return 0
			;;
		*) return 1 ;;
	esac

	checked_at="$(date +%s 2>/dev/null || printf '0')"
	is_valid_integer "$checked_at" || checked_at=0
	path="$(ss_statistics_upload_entitlement_path)"
	tmp="${path}.tmp.$$"
	mkdir -p "${path%/*}" || return 1
	old_umask="$(umask)"
	umask 077
	printf '%s\n%s\n' "$state" "$checked_at" >"$tmp" || {
		umask "$old_umask"
		rm -f "$tmp"
		return 1
	}
	mv -f "$tmp" "$path" || {
		umask "$old_umask"
		rm -f "$tmp"
		return 1
	}
	umask "$old_umask"
}

ss_statistics_upload_entitlement() {
	local state

	state="$(sed -n '1p' "$(ss_statistics_upload_entitlement_path)" 2>/dev/null)"
	case "$state" in
		allowed | denied) printf '%s\n' "$state" ;;
		*) printf '%s\n' 'unknown' ;;
	esac
}

ss_statistics_upload_denied() {
	[ "$(ss_statistics_upload_entitlement)" = 'denied' ]
}

ss_statistics_upload_denied_recheck_due() {
	local interval_s="${1:-43200}"
	local checked_at now elapsed

	ss_statistics_upload_denied || return 1
	is_valid_integer "$interval_s" || interval_s=43200
	[ "$interval_s" -ge 60 ] 2>/dev/null || interval_s=43200

	checked_at="$(sed -n '2p' "$(ss_statistics_upload_entitlement_path)" 2>/dev/null)"
	is_valid_integer "$checked_at" || return 0
	[ "$checked_at" -gt 0 ] 2>/dev/null || return 0

	now="$(date +%s 2>/dev/null || printf '0')"
	is_valid_integer "$now" || return 0
	[ "$now" -gt 0 ] 2>/dev/null || return 0

	# A backward wall-clock correction must not postpone entitlement recovery.
	[ "$now" -lt "$checked_at" ] 2>/dev/null && return 0
	elapsed=$((now - checked_at))
	[ "$elapsed" -ge "$interval_s" ]
}

ss_statistics_clear_upload_credentials() {
	rm -f "$(ss_statistics_upload_credentials_path)"
	SS_STATISTICS_UPLOAD_URL=''
	SS_STATISTICS_UPLOAD_TOKEN=''
	SS_STATISTICS_UPLOAD_TOKEN_EXPIRES_IN_S='0'
}

ss_statistics_disable_cloud_upload() {
	ss_statistics_clear_upload_credentials
	rm -f \
		"${SS_STATISTICS_UPLOAD_PENDING_FILE:-${SS_STATISTICS_DIR:-/tmp/safeshield/statistics}/upload.pending.json}" \
		"${SS_STATISTICS_UPLOAD_PENDING_META_FILE:-${SS_STATISTICS_DIR:-/tmp/safeshield/statistics}/upload.pending.meta}" \
		"${SS_STATISTICS_UPLOAD_STATE_FILE:-${SS_STATISTICS_DIR:-/tmp/safeshield/statistics}/upload.state}" \
		"${SS_STATISTICS_DIR:-/tmp/safeshield/statistics}/upload.received"
	ss_statistics_set_upload_entitlement denied
}

ss_statistics_store_upload_credentials() {
	local response="$1"
	local path tmp url token expires_in old_umask

	ss_statistics_cloud_allowed || return 2

	[ -s "$response" ] || return 1
	url="$(ss_json_get_file "$response" '@.statistics.upload_url')"
	token="$(ss_json_get_file "$response" '@.statistics.token')"
	expires_in="$(ss_json_get_file "$response" '@.statistics.token_expires_in_s')"

	case "$url" in
		https://www.smartsafehub.com/api/v1/statistics | https://www.smartsafehub.com/api/v1/statistics/) ;;
		*)
			return 1
			;;
	esac
	[ -n "$token" ] || return 1
	[ "${#token}" -le 4096 ] 2>/dev/null || return 1
	if printf '%s' "$token" | grep -q '[[:space:]]'; then
		return 1
	fi
	is_valid_integer "$expires_in" || expires_in='0'

	path="$(ss_statistics_upload_credentials_path)"
	tmp="${path}.tmp.$$"
	mkdir -p "${path%/*}" || return 1
	old_umask="$(umask)"
	umask 077
	printf '%s\n%s\n%s\n' "$url" "$token" "$expires_in" >"$tmp" || {
		umask "$old_umask"
		rm -f "$tmp"
		return 1
	}
	chmod 600 "$tmp" 2>/dev/null || true
	mv -f "$tmp" "$path" || {
		umask "$old_umask"
		rm -f "$tmp"
		return 1
	}
	umask "$old_umask"
	if ! ss_statistics_cloud_allowed; then
		ss_statistics_clear_upload_credentials
		return 2
	fi
	ss_statistics_set_upload_entitlement allowed || true
	return 0
}

ss_statistics_sync_upload_entitlement() {
	local response="$1"
	local url token

	ss_statistics_cloud_allowed || return 0

	[ -s "$response" ] || return 1
	url="$(ss_json_get_file "$response" '@.statistics.upload_url')"
	token="$(ss_json_get_file "$response" '@.statistics.token')"

	if [ -z "$url" ] && [ -z "$token" ]; then
		ss_statistics_disable_cloud_upload || return 1
		return 2
	fi

	if [ -z "$url" ] || [ -z "$token" ]; then
		ss_statistics_clear_upload_credentials
		ss_statistics_set_upload_entitlement unknown || true
		return 1
	fi

	ss_statistics_store_upload_credentials "$response"
}

ss_statistics_load_upload_credentials() {
	local path

	ss_statistics_cloud_allowed || return 1

	path="$(ss_statistics_upload_credentials_path)"
	SS_STATISTICS_UPLOAD_URL=''
	SS_STATISTICS_UPLOAD_TOKEN=''
	SS_STATISTICS_UPLOAD_TOKEN_EXPIRES_IN_S='0'
	ss_statistics_upload_denied && {
		ss_statistics_clear_upload_credentials
		return 1
	}
	[ -s "$path" ] || return 1

	SS_STATISTICS_UPLOAD_URL="$(sed -n '1p' "$path" 2>/dev/null)"
	SS_STATISTICS_UPLOAD_TOKEN="$(sed -n '2p' "$path" 2>/dev/null)"
	SS_STATISTICS_UPLOAD_TOKEN_EXPIRES_IN_S="$(sed -n '3p' "$path" 2>/dev/null)"

	case "$SS_STATISTICS_UPLOAD_URL" in
		https://www.smartsafehub.com/api/v1/statistics | https://www.smartsafehub.com/api/v1/statistics/) ;;
		*)
			ss_statistics_clear_upload_credentials
			return 1
			;;
	esac
	[ -n "$SS_STATISTICS_UPLOAD_TOKEN" ] || {
		ss_statistics_clear_upload_credentials
		return 1
	}
	is_valid_integer "$SS_STATISTICS_UPLOAD_TOKEN_EXPIRES_IN_S" || SS_STATISTICS_UPLOAD_TOKEN_EXPIRES_IN_S='0'
	return 0
}

ss_statistics_refresh_upload_credentials() {
	local request response sync_url retries rc=1 device_credential

	sync_url='https://www.smartsafehub.com/api/v1/devices/sync'
	request="${SS_STATISTICS_DIR:-/tmp/safeshield/statistics}/upload-sync-request.json"
	response="${SS_STATISTICS_DIR:-/tmp/safeshield/statistics}/upload-sync-response.json"

	ss_load_config || return 1
	ss_statistics_cloud_allowed || return 2
	device_credential="$(ss_device_credential_token 2>/dev/null || true)"
	[ -n "$device_credential" ] || return 1
	mkdir -p "${request%/*}" || return 1
	ss_refresh_lock_open_wait "${ss_download_timeout:-30}" || return $?

	printf '{}\n' >"$request" || {
		ss_refresh_lock_close
		return 1
	}

	retries=1
	while [ "$retries" -le "${ss_download_retry:-3}" ]; do
		ss_should_stop && {
			rc=130
			break
		}
		if ! ss_statistics_cloud_allowed; then
			rc=2
			break
		fi
		if ss_http_post_json "$sync_url" "$request" "$response" "Device ${device_credential}" && [ -s "$response" ]; then
			rc=0
			ss_statistics_sync_upload_entitlement "$response" || rc=$?
			break
		fi
		if [ "${SS_HTTP_STATUS:-}" = '426' ]; then
			log_error 'Hub requires a newer SafeShield version before statistics can be uploaded'
			break
		fi
		retries=$((retries + 1))
		[ "$retries" -le "${ss_download_retry:-3}" ] && sleep 1
	done

	rm -f "$request" "$response" "${response}.uclient.txt"
	ss_refresh_lock_close
	return "$rc"
}
