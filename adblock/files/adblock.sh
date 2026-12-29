#!/bin/sh
# dns based ad/abuse domain blocking
# Copyright (c) 2015-2026 Dirk Brenken (dev@brenken.org)
# This is free software, licensed under the GNU General Public License v3.

# (s)hellcheck exceptions
# shellcheck disable=all

# set initial defaults
#
export LC_ALL=C
export PATH="/usr/sbin:/usr/bin:/sbin:/bin"
export GAWK_GNU_MATCHERS=1

adb_enabled="0"
adb_debug="0"
adb_nftforce="0"
adb_nftdevforce=""
adb_nftportforce=""
adb_nftallow="0"
adb_nftmacallow=""
adb_nftdevallow=""
adb_nftblock="0"
adb_nftmacblock=""
adb_nftdevblock=""
adb_nftremote="0"
adb_nftremotetimeout="15"
adb_nftmacremote=""
adb_nftbridge="0"
adb_allowdnsv4="223.5.5.5"
adb_allowdnsv6="2400:3200::1"
adb_remotednsv4="223.5.5.5"
adb_remotednsv6="2400:3200::1"
adb_blockdnsv4="114.114.115.115"
adb_blockdnsv6="2a10:50c0::ad1:ff"
adb_bridgednsv4="223.5.5.5"
adb_bridgednsv6="2400:3200::1"
adb_dnsshift="0"
adb_dnsflush="0"
adb_dnstimeout="30"
adb_safesearch="0"
adb_report=""
adb_trigger=""
adb_triggerdelay="5"
adb_mail="0"
adb_jail="0"
adb_map="0"
adb_tld="1"
adb_dns=""
adb_dnspid=""
adb_locallist="allowlist blocklist"
adb_basedir="/tmp"
adb_finaldir=""
adb_backupdir="/etc/adblock/backup"
adb_reportdir="/tmp/adblock-report"
adb_rundir="/var/run/adblock"
adb_pidfile="${adb_rundir}/adblock.pid"
adb_rtfile="${adb_rundir}/adblock.runtime.json"
adb_etaglock="${adb_rundir}/adblock.etag.lock"
adb_allowlist="/etc/adblock/adblock.allowlist"
adb_blocklist="/etc/adblock/adblock.blocklist"
adb_iplist="/etc/adblock/adblock.iplist"
adb_block_cnshort="0"
adb_cron_mode="1"
adb_time_update="6"
adb_mailservice="/etc/adblock/adblock.mail"
adb_dnsfile="adb_list.overall"
adb_errorlog="/dev/null"
adb_fetchcmd=""
adb_fetchinsecure=""
adb_fetchretry="5"
adb_fetchparm=""
adb_etagparm=""
adb_geoparm=""
adb_geourl="http://ip-api.com/json"
adb_repiface=""
adb_repport="53"
adb_repfilter=""
adb_repchunkcnt="5"
adb_repchunksize="1"
adb_represolve="0"
adb_lookupdomain="localhost"
adb_srtmem="8"
adb_minmem="32"
adb_action="${1}"
adb_packages=""
adb_cnt=""

# helper function to find a command in the system and check if it's executable,
# if not try alternative command or log an error if not found
#
f_cmd() {
	local cmd pri_cmd="${1}" sec_cmd="${2}"

	cmd="$(command -v "${pri_cmd}" 2>/dev/null)"
	if [ -z "${cmd}" ]; then
		if [ -n "${sec_cmd}" ]; then
			[ "${sec_cmd}" = "optional" ] && return
			cmd="$(command -v "${sec_cmd}" 2>/dev/null)"
		fi
		if [ -n "${cmd}" ]; then
			printf '%s' "${cmd}"
		else
			f_log "emerg" "command '${pri_cmd:-"-"}'/'${sec_cmd:-"-"}' not found"
		fi
	else
		printf '%s' "${cmd}"
	fi
}

# determine available system memory (MemAvailable) in MB
# mode "float" returns MiB with two decimals, default is integer MiB
#
f_mem() {
	local mem mode="${1}"

	if [ "${mode}" = "float" ]; then
		mem="$("${adb_awkcmd}" '/^MemAvailable/{printf "%.2f", $2/1024}' "/proc/meminfo" 2>>"${adb_errorlog}")"
	else
		mem="$("${adb_awkcmd}" '/^MemAvailable/{printf "%s", int($2/1024)}' "/proc/meminfo" 2>>"${adb_errorlog}")"
	fi
	printf '%s' "${mem:-"0"}"
}

# load adblock environment
#
f_load() {
	local free_mem mem_cores

	# load adblock config and set debug log file
	#
	f_conf
	if [ -z "${adb_report}" ]; then
		if [ -x "${adb_dumpcmd}" ]; then
			adb_report="1"
			uci_set adblock global adb_report "1"
			f_uci "adblock"
		else
			adb_report="0"
		fi
	fi
	if [ "${adb_debug}" = "1" ] && [ -d "${adb_basedir}" ]; then
		adb_errorlog="${adb_basedir}/adb_error.log"
	else
		adb_errorlog="/dev/null"
	fi

	# fetch installed packages and system information
	#
	adb_packages="$("${adb_ubuscmd}" -S call rpc-sys packagelist '{ "all": true }' 2>>"${adb_errorlog}")"
	adb_bver="$(printf '%s' "${adb_packages}" | "${adb_jsoncmd}" -ql1 -e '@.packages.adblock')"
	adb_fver="$(printf '%s' "${adb_packages}" | "${adb_jsoncmd}" -ql1 -e '@.packages["luci-app-adblock"]')"
	if [ -z "${adb_bver}" ] && [ -r "/lib/apk/db/installed" ]; then
		adb_bver="$("${adb_awkcmd}" '/^P:adblock$/{f=1;next} f&&/^V:/{print substr($0,3);exit} f&&/^$/{exit}' /lib/apk/db/installed 2>/dev/null)"
	fi
	if [ -z "${adb_bver}" ] && [ -r "/usr/lib/opkg/status" ]; then
		adb_bver="$("${adb_awkcmd}" '/^Package: adblock$/{f=1;next} f&&/^Version: /{print substr($0,10);exit} f&&/^$/{exit}' /usr/lib/opkg/status 2>/dev/null)"
	fi
	adb_bver="${adb_bver:-"4.5.10"}"
	if [ -z "${adb_fver}" ] && [ -r "/lib/apk/db/installed" ]; then
		adb_fver="$("${adb_awkcmd}" '/^P:luci-app-adblock$/{f=1;next} f&&/^V:/{print substr($0,3);exit} f&&/^$/{exit}' /lib/apk/db/installed 2>/dev/null)"
	fi
	if [ -z "${adb_fver}" ] && [ -r "/usr/lib/opkg/status" ]; then
		adb_fver="$("${adb_awkcmd}" '/^Package: luci-app-adblock$/{f=1;next} f&&/^Version: /{print substr($0,10);exit} f&&/^$/{exit}' /usr/lib/opkg/status 2>/dev/null)"
	fi
	adb_sysver="$("${adb_ubuscmd}" -S call system board 2>>"${adb_errorlog}" |
		"${adb_jsoncmd}" -ql1 -e '@.model' -e '@.release.target' -e '@.release.distribution' -e '@.release.version' -e '@.release.revision' |
		"${adb_awkcmd}" 'BEGIN{RS="";FS="\n"}{printf "%s, %s, %s %s (%s)",$1,$2,$3,$4,$5}')"

	# detect cpu cores and available memory for memory-aware parallel processing
	#
	free_mem="$(f_mem)"
	if [ -z "${adb_cores}" ]; then
		adb_cores="$("${adb_grepcmd}" -cm16 '^processor' /proc/cpuinfo 2>>"${adb_errorlog}")"
		mem_cores="$((${free_mem} / 48))"
		[ "${mem_cores}" -lt "1" ] && mem_cores="1"
	fi
	case "${adb_cores}" in "" | 0 | *[!0-9]*) adb_cores="1" ;; esac
	[ -n "${mem_cores}" ] && [ "${mem_cores}" -lt "${adb_cores}" ] && adb_cores="${mem_cores}"

	adb_srtmem="$((${free_mem} / 2 / ${adb_cores}))"
	[ "${adb_srtmem}" -lt "8" ] && adb_srtmem="8"
	case "${adb_minmem}" in
	"" | *[!0-9]*)
		adb_minmem="32"
		;;
	esac

	# sync cron schedule on service lifecycle actions
	#
	case "${adb_action}" in
	"boot" | "start" | "reload" | "restart" | "stop")
		f_cron
		;;
	esac

	# load dns backend and fetch utility
	#
	case "${adb_action}" in
	"report" | "mail" | "dump" | "nftreload") ;;
	"search" | "stop")
		f_dns
		;;
	*)
		f_dns
		[ "${adb_enabled}" = "1" ] && f_fetch
		;;
	esac

	# check if reporting is enabled and tcpdump is available,
	# the capture itself runs as separate procd instance 'report'
	#
	if [ "${adb_report}" = "1" ] && [ ! -x "${adb_dumpcmd}" ]; then
		f_log "info" "please install the package 'tcpdump' or 'tcpdump-mini' to use the reporting feature"
	elif [ "${adb_report}" = "0" ] || [ "${adb_action}" = "stop" ]; then
		"${adb_rmcmd}" -f "${adb_reportdir}"/adb_report.pcap* "${adb_reportdir}/adb_report.cfg"
	fi
}

# detect if installed tcpdump is the minimal build without Linux SLL/SLL2 ('-i any') decoder
#
f_is_tcpdump_mini() {
	case "${adb_packages}" in *"\"tcpdump-mini\""*) return 0 ;; esac
	if [ -r "/lib/apk/db/installed" ] && "${adb_grepcmd}" -q "^P:tcpdump-mini$" /lib/apk/db/installed 2>/dev/null; then
		return 0
	fi
	if [ -r "/usr/lib/opkg/status" ] && "${adb_awkcmd}" '/^Package: tcpdump-mini$/{f=1;next} f&&/^Status:.*installed/{ok=1;exit} f&&/^$/{f=0} END{exit !ok}' /usr/lib/opkg/status 2>/dev/null; then
		return 0
	fi
	return 1
}

# run the tcpdump capture for reporting
#
f_dump() {
	local port filter cfg imm_flag="" netdev

	[ "${adb_report}" != "1" ] || [ ! -x "${adb_dumpcmd}" ] && return 0

	mkdir -p "${adb_reportdir}" 2>/dev/null
	if [ -z "${adb_repiface}" ] || { [ "${adb_repiface}" = "any" ] && f_is_tcpdump_mini; }; then
		adb_repiface=""
		network_get_device adb_repiface "lan"
		[ -z "${adb_repiface}" ] && network_get_physdev adb_repiface "lan"
		[ -z "${adb_repiface}" ] && adb_repiface="$(uci -q get network.lan.device)"
		[ -z "${adb_repiface}" ] && [ -d "/sys/class/net/br-lan" ] && adb_repiface="br-lan"
		if [ -z "${adb_repiface}" ]; then
			for netdev in /sys/class/net/*; do
				netdev="${netdev##*/}"
				case "${netdev}" in
				lo | tun* | tap* | wg* | sit* | ip6* | gre* | veth* | docker* | ifb* | teql* | erspan*) continue ;;
				esac
				if [ -d "/sys/class/net/${netdev}" ]; then
					adb_repiface="${netdev}"
					break
				fi
			done
		fi
		adb_repiface="${adb_repiface:-"any"}"
		uci_set adblock global adb_repiface "${adb_repiface}"
		f_uci "adblock"
	fi
	for port in ${adb_repport}; do
		[ -n "${filter}" ] && filter="${filter} or "
		filter="${filter}(udp port ${port}) or (tcp port ${port})"
	done
	[ -n "${adb_repfilter}" ] && filter="(${filter}) and (${adb_repfilter})"

	if "${adb_dumpcmd}" --help 2>&1 | "${adb_grepcmd}" -q -- "--immediate-mode"; then
		imm_flag="--immediate-mode"
	fi

	if [ -d "${adb_reportdir}" ]; then
		cfg="${adb_repiface}|${adb_repport}|${adb_repfilter}|${adb_repchunksize}|${adb_repchunkcnt}"
		if [ "$("${adb_catcmd}" "${adb_reportdir}/adb_report.cfg" 2>/dev/null)" != "${cfg}" ]; then
			"${adb_rmcmd}" -f "${adb_reportdir}"/adb_report.pcap* "${adb_reportdir}/adb_report.jsn"
			printf '%s\n' "${cfg}" >"${adb_reportdir}/adb_report.cfg"
		fi
		f_log "info" "tcpdump capture starting for interface: ${adb_repiface}, port: ${adb_repport}, filter: ${adb_repfilter:-"-"}, dir: ${adb_reportdir}"
		exec "${adb_dumpcmd}" ${imm_flag} -U -nn -p -s0 -i "${adb_repiface}" "${filter}" \
			-C "${adb_repchunksize}" -W "${adb_repchunkcnt}" \
			-w "${adb_reportdir}/adb_report.pcap"
	else
		f_log "info" "the reporting directory '${adb_reportdir}' does not exist/is not mounted yet, please set 'adb_reportdir' accordingly"
	fi
}

# escape html special characters, the output ends with a newline
#
f_html() {
	printf '%s\n' "${1}" | "${adb_sedcmd}" 's/&/\&amp;/g;s/</\&lt;/g;s/>/\&gt;/g'
}

# check & set environment
#
f_env() {
	: >"${adb_errorlog}"
	read -r adb_starttime _ <"/proc/uptime"
	adb_starttime="${adb_starttime%.*}"
	f_log "info" "adblock instance started ::: action: ${adb_action}, priority: ${adb_nicelimit:-"0"}, pid: ${$}"
	f_jsnup "processing"
	f_extconf
	f_temp
	f_nftadd
}

# load adblock config (global options + UCI feed sections)
#
f_conf() {
	config_cb() {
		if [ "${1}" = "adblock" ] && [ "${2}" = "global" ]; then
			option_cb() {
				local option="${1}" value="${2}"
				case "${option}" in
				*[!a-zA-Z0-9_]*) ;;
				*) [ -n "${value}" ] && eval "${option}=\"\${value}\"" ;;
				esac
			}
			list_cb() {
				local append option="${1}" value="${2}"
				case "${option}" in
				*[!a-zA-Z0-9_]*) ;;
				*)
					eval "append=\"\${${option}}\""
					if [ -n "${append}" ]; then
						eval "${option}=\"\${append} \${value}\""
					else
						eval "${option}=\"\${value}\""
					fi
					;;
				esac
			}
		else
			option_cb() { return 0; }
			list_cb() { return 0; }
		fi
	}
	config_load adblock
}

# domain validation (single-column local / allow / google lists)
#
f_chkdom() {
	local type="${1}"

	"${adb_awkcmd}" -v type="${type}" -v chk="${adb_lookupdomain}" '
	{
		domain = $1
		gsub(/\r|^[[:space:]]+|[[:space:]]+$/, "", domain)
		if (type == "google" && domain ~ /^\.+/) { sub(/^\.+/, "", domain); domain = "www." domain }
		if (domain == "" || substr(domain, 1, 1) == "#") next
		len = length(domain)
		if (len > 253) next
		domain = tolower(domain)
		if (domain ~ /^(localhost|loopback|broadcasthost|ip6-localhost|ip6-loopback)(\.|$)/) next
		if (type != "allow" && (domain == chk || domain ~ /(^|\.)(local|lan|home\.arpa|in-addr\.arpa|ip6\.arpa|invalid)$/)) next
		if (domain !~ /^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]([a-z0-9-]*[a-z0-9])?$/) next
		if (len > 63) {
			n = split(domain, L, ".")
			for (i = 1; i <= n; i++) if (length(L[i]) > 63) next
		}
		print domain
	}'
}

# synchronize automatic rule update cron entry
#
f_cron() {
	local cron_file="/etc/crontabs/root" cron_tmp hr="${adb_time_update:-6}"

	[ -d "/etc/crontabs" ] || mkdir -p "/etc/crontabs"
	[ -f "${cron_file}" ] || : >"${cron_file}"
	case "${hr}" in '' | *[!0-9]*) hr="6" ;; esac
	[ "${hr}" -gt "23" ] && hr="6"

	cron_tmp="${adb_rundir}/adblock.cron.$$"
	"${adb_awkcmd}" '!/# adblock_auto_update$/ && !/\/etc\/init\.d\/adblock[[:space:]]+reload$/' "${cron_file}" >"${cron_tmp}" 2>/dev/null
	if [ "${adb_enabled}" = "1" ] && [ "${adb_cron_mode}" = "1" ] && [ "${adb_action}" != "stop" ]; then
		printf '0 %d * * * /etc/init.d/adblock reload # adblock_auto_update\n' "${hr}" >>"${cron_tmp}"
	fi
	if ! cmp -s "${cron_tmp}" "${cron_file}" 2>/dev/null; then
		"${adb_mvcmd}" -f "${cron_tmp}" "${cron_file}"
		[ -x "/etc/init.d/cron" ] && { /etc/init.d/cron reload >/dev/null 2>&1 || /etc/init.d/cron restart >/dev/null 2>&1; }
	else
		"${adb_rmcmd}" -f "${cron_tmp}"
	fi
}

# auto-recognize and extract domains from Domain, Wildcard, Hosts, AdGuard/ABP, Dnsmasq, SmartDNS & Clash rules
#
f_autochkdom() {
	"${adb_awkcmd}" -v chk="${adb_lookupdomain}" '
	function emit_dom(d,    len, m, i, L) {
		gsub(/^[[:space:]"'"'"']+|["'"'"'[:space:]]+$/, "", d)
		sub(/^(\*\.|\+\.|\.+)/, "", d)
		sub(/\.+$/, "", d)
		if (d == "") return
		len = length(d)
		if (len > 253) return
		d = tolower(d)
		if (d == chk || d ~ /^(localhost|loopback|broadcasthost|ip6-localhost|ip6-loopback)(\.|$)/) return
		if (d ~ /(^|\.)(local|lan|home\.arpa|in-addr\.arpa|ip6\.arpa|invalid)$/) return
		if (d !~ /^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]([a-z0-9-]*[a-z0-9])?$/) return
		if (len > 63) {
			m = split(d, L, ".")
			for (i = 1; i <= m; i++) if (length(L[i]) > 63) return
		}
		print d
	}
	NR == 1 { sub(/^\357\273\277/, "") }
	{
		gsub(/\r/, "")
		sub(/^[[:space:]]+/, "")
		sub(/[[:space:]]+$/, "")
		if ($0 == "" || $0 ~ /^(#|!|\[|@@|payload:|rules:)/) next
		if (!seen_body) {
			seen_body = 1
			if (tolower($0) ~ /^(<!doctype|<html|<head|<body|<script|<\?xml|\{)/) { bad_doc = 1; exit 1 }
		}
		if ($0 ~ /##|#@#|#\?#|#\$#|#%#|\$\$|[<>\{\}\(\);]/) next
	}
	END { if (bad_doc) exit 1 }
	{

		# 1. Dnsmasq: address=/d1/[d2/][#|0.0.0.0|127.0.0.1|::] or local=/d1/[d2/] or server=/d1/[d2/]
		if ($0 ~ /^(address|local|server)=\//) {
			line = $0
			sub(/[[:space:]]+#.*$/, "", line)
			n = split(line, p, "/")
			tail = p[n]
			if (line ~ /^address=\// && tail ~ /^(#|0\.0\.0\.0|127\.0\.0\.1|::|::0|::1)?$/) {
				for (i = 2; i < n; i++) emit_dom(p[i])
			} else if (line ~ /^(local|server)=\// && tail == "") {
				for (i = 2; i < n; i++) emit_dom(p[i])
			}
			next
		}

		# 2. SmartDNS: address /domain/[#|#4|#6|0.0.0.0|::]
		if ($0 ~ /^address[[:space:]]+\/[^\/]+\/(#|#4|#6|0\.0\.0\.0|127\.0\.0\.1|::)$/) {
			n = split($0, p, "/")
			if (n >= 3) emit_dom(p[2])
			next
		}

		# 3. AdGuard / Adblock Plus DNS syntax: ||domain^[safe-dns-modifiers]
		if (substr($0, 1, 2) == "||") {
			line = substr($0, 3)
			sub(/[[:space:]]+(!|#).*$/, "", line)
			pos = index(line, "^")
			if (pos > 1) {
				dom = substr(line, 1, pos - 1)
				rest = substr(line, pos + 1)
				if (rest == "") {
					emit_dom(dom)
				} else if (substr(rest, 1, 1) == "$") {
					mods = substr(rest, 2)
					k = split(mods, ma, ",")
					ok = (k > 0)
					for (i = 1; i <= k; i++) {
						if (ma[i] !~ /^(important|all|~?third-party|~?3p|doc|document|dnsrewrite=(0\.0\.0\.0|::|NXDOMAIN|REFUSED|NOERROR;A+;0\.0\.0\.0))$/) {
							ok = 0
							break
						}
					}
					if (ok) emit_dom(dom)
				}
			}
			next
		}

		# Strip inline comments for remaining line formats
		line = $0
		sub(/[[:space:]]*(#|!).*$/, "", line)
		sub(/[[:space:]]+$/, "", line)
		if (line == "") next

		# Strip Clash YAML list bullet prefix "- "
		if (line ~ /^-[[:space:]]+/) {
			sub(/^-[[:space:]]+/, "", line)
			gsub(/^["'"'"']|["'"'"']$/, "", line)
		}

		# 4. Clash / Surge / QuantumultX ruleset: DOMAIN,x or DOMAIN-SUFFIX,x[,REJECT]
		if (tolower(line) ~ /^(domain|domain-suffix|host|host-suffix),/) {
			n = split(line, c, ",")
			if (n == 2 || (n >= 3 && tolower(c[3]) ~ /^(reject|reject-drop|reject-tinygif|adblock)$/)) {
				emit_dom(c[2])
			}
			next
		}

		# 5. v2ray / xray geosite text syntax: domain:x or full:x
		if (tolower(line) ~ /^(domain|full):/) {
			line = tolower(line)
			sub(/^(domain|full):/, "", line)
			emit_dom(line)
			next
		}

		# 6. Hosts format (IPv4/IPv6 sinkhole IPs with 1 or more domains) or Plain / Wildcard domain
		n = split(line, f, /[[:space:]]+/)
		if (n >= 2 && f[1] ~ /^(0\.0\.0\.0|127\.0\.0\.1|::|::0|::1|0:0:0:0:0:0:0:0|0:0:0:0:0:0:0:1)$/) {
			for (i = 2; i <= n; i++) emit_dom(f[i])
		} else if (n == 1) {
			emit_dom(f[1])
		}
	}'
}

# load dns backend config
#
f_dns() {
	local dns dns_list dns_section dns_info free_mem dir

	free_mem="$(f_mem)"
	if [ "${adb_action}" = "boot" ] && [ -z "${adb_trigger}" ]; then
		sleep ${adb_triggerdelay:-"5"}
	fi

	if [ -z "${adb_dns}" ]; then
		dns_list="knot-resolver bind-server unbound-daemon smartdns dnsmasq-full dnsmasq-dhcpv6 dnsmasq"
		for dns in ${dns_list}; do
			if printf '%s' "${adb_packages}" | "${adb_jsoncmd}" -ql1 -e "@.packages[\"${dns}\"]" >/dev/null 2>&1; then
				case "${dns}" in
				"knot-resolver")
					dns="kresd"
					;;
				"bind-server")
					dns="named"
					;;
				"unbound-daemon")
					dns="unbound"
					;;
				"dnsmasq-full" | "dnsmasq-dhcpv6")
					dns="dnsmasq"
					;;
				esac

				if command -v "${dns}" >/dev/null 2>&1; then
					adb_dns="${dns}"
					uci_set adblock global adb_dns "${dns}"
					f_uci "adblock"
					break
				fi
			fi
		done
		if [ -z "${adb_dns}" ]; then
			for dns in dnsmasq smartdns unbound named kresd; do
				if command -v "${dns}" >/dev/null 2>&1; then
					adb_dns="${dns}"
					uci_set adblock global adb_dns "${dns}"
					f_uci "adblock"
					break
				fi
			done
		fi
	fi

	if [ "${adb_dns}" != "raw" ] && { [ -z "${adb_dns}" ] || ! command -v "${adb_dns}" >/dev/null 2>&1; }; then
		if [ "${adb_enabled}" = "0" ] || [ "${adb_action}" = "stop" ]; then
			f_temp
			f_nftremove
			f_rmtemp
			[ "${adb_action}" = "stop" ] && f_jsnup "stopped" || f_jsnup "disabled"
			exit 0
		fi
		f_log "err" "dns backend not found, please set 'adb_dns' manually"
	fi

	case "${adb_dns}" in
	"dnsmasq")
		adb_dnscachecmd=""
		adb_dnsinstance="${adb_dnsinstance:-"0"}"
		adb_dnsuser="dnsmasq"
		adb_dnsdir="${adb_dnsdir:-""}"
		if [ -z "${adb_dnsdir}" ]; then
			dns_section="$("${adb_ubuscmd}" -S call uci get "{\"config\":\"dhcp\", \"section\":\"@dnsmasq[${adb_dnsinstance}]\", \"type\":\"dnsmasq\"}" 2>>"${adb_errorlog}")"
			dns_info="$(printf '%s' "${dns_section}" | "${adb_jsoncmd}" -l1 -e '@.values["confdir"]')"
			if [ -n "${dns_info}" ]; then
				adb_dnsdir="${dns_info}"
			else
				dns_info="$(printf '%s' "${dns_section}" | "${adb_jsoncmd}" -l1 -e '@.values[".name"]')"
				if [ -n "${dns_info}" ] && [ -r "/var/etc/dnsmasq.conf.${dns_info}" ]; then
					adb_dnsdir="$("${adb_awkcmd}" -F '=' '/^conf-dir=/{sub(/,.*/, "", $2); print $2; exit}' "/var/etc/dnsmasq.conf.${dns_info}" 2>/dev/null)"
				fi
				[ -z "${adb_dnsdir}" ] && [ -n "${dns_info}" ] && adb_dnsdir="/tmp/dnsmasq.${dns_info}.d"
			fi
		fi
		adb_dnsdir="${adb_dnsdir%/}"
		adb_dnsheader=""
		adb_dnsdeny="1"
		adb_dnsallow="1"
		adb_dnssafesearch="1"
		adb_dnsstop="address=/#/\nlocal=/#/"
		f_dnsdeny() {
			"${adb_awkcmd}" '
				{
					if (len > 0 && len + length($0) + 1 > 500) {
						print line
						len = 0
					}
					if (len == 0) {
						line = "local=/" $0 "/"
						len = length(line)
					} else {
						line = line $0 "/"
						len += length($0) + 1
					}
				}
				END { if (len > 0) print line }
			' "${@}"
		}
		f_dnsallow() {
			"${adb_awkcmd}" '{print "local=/"$0"/#"}' "${@}"
		}
		f_dnssafesearch() {
			local item="${1}"

			shift
			"${adb_awkcmd}" -v item="${item}" '{print "address=/"$0"/"item"";print "local=/"$0"/"}' "${@}"
		}
		;;
	"unbound")
		adb_dnscachecmd="$(f_cmd unbound-control optional)"
		adb_dnsinstance=""
		adb_dnsuser="unbound"
		adb_dnsdir="${adb_dnsdir:-"/var/lib/unbound"}"
		adb_dnsheader=""
		adb_dnsdeny="1"
		adb_dnsallow="1"
		adb_dnssafesearch="1"
		adb_dnsstop="local-zone: \".\" always_nxdomain"
		f_dnsdeny() {
			"${adb_awkcmd}" '{print "local-zone: \042"$0"\042 always_nxdomain"}' "${@}"
		}
		f_dnsallow() {
			"${adb_awkcmd}" '{print "local-zone: \042"$0"\042 always_transparent"}' "${@}"
		}
		f_dnssafesearch() {
			local item="${1}"

			shift
			"${adb_awkcmd}" -v item="${item}" \
				'{type="AAAA";if(match(item,/^([0-9]{1,3}\.){3}[0-9]{1,3}$/)){type="A"}}{print "local-data: \042"$0" "type" "item"\042"}' "${@}"
		}
		;;
	"named")
		adb_dnscachecmd="$(f_cmd rndc optional)"
		adb_dnsinstance=""
		adb_dnsuser="bind"
		adb_dnsdir="${adb_dnsdir:-"/var/lib/bind"}"
		adb_dnsheader="\$TTL 2h\n@ IN SOA localhost. root.localhost. (1 6h 1h 1w 2h)\n  IN NS  localhost.\n"
		adb_dnsdeny="1"
		adb_dnsallow="1"
		adb_dnssafesearch="1"
		adb_dnsstop="* CNAME ."
		f_dnsdeny() {
			"${adb_awkcmd}" '{print ""$0" CNAME .\n*."$0" CNAME ."}' "${@}"
		}
		f_dnsallow() {
			"${adb_awkcmd}" '{print ""$0" CNAME rpz-passthru.\n*."$0" CNAME rpz-passthru."}' "${@}"
		}
		f_dnssafesearch() {
			local item="${1}"

			shift
			"${adb_awkcmd}" -v item="${item}" '{print ""$0" CNAME "item".\n*."$0" CNAME "item"."}' "${@}"
		}
		;;
	"kresd")
		adb_dnscachecmd=""
		adb_dnsinstance=""
		adb_dnsuser="root"
		adb_dnsdir="${adb_dnsdir:-"/tmp/kresd"}"
		adb_dnsheader="\$TTL 2h\n@ IN SOA localhost. root.localhost. (1 6h 1h 1w 2h)\n"
		adb_dnsdeny="1"
		adb_dnsallow="1"
		adb_dnssafesearch="1"
		adb_dnsstop="* CNAME ."
		f_dnsdeny() {
			"${adb_awkcmd}" '{print ""$0" CNAME .\n*."$0" CNAME ."}' "${@}"
		}
		f_dnsallow() {
			"${adb_awkcmd}" '{print ""$0" CNAME rpz-passthru.\n*."$0" CNAME rpz-passthru."}' "${@}"
		}
		f_dnssafesearch() {
			local item="${1}"

			shift
			"${adb_awkcmd}" -v item="${item}" '{print ""$0" CNAME "item".\n*."$0" CNAME "item"."}' "${@}"
		}
		;;
	"smartdns")
		adb_dnscachecmd=""
		adb_dnsinstance="${adb_dnsinstance:-"0"}"
		adb_dnsuser="root"
		adb_dnsdir="${adb_dnsdir:-"/tmp/smartdns"}"
		adb_dnsheader=""
		adb_dnsdeny="1"
		adb_dnsallow="1"
		adb_dnssafesearch="1"
		adb_dnsstop="address #"
		f_dnsdeny() {
			"${adb_awkcmd}" '{print "address /"$0"/#"}' "${@}"
		}
		f_dnsallow() {
			"${adb_awkcmd}" '{print "address /"$0"/-"}' "${@}"
		}
		f_dnssafesearch() {
			local item="${1}"

			shift
			"${adb_awkcmd}" -v item="${item}" '{print "cname /"$0"/"item""}' "${@}"
		}
		;;
	"raw")
		adb_dnscachecmd=""
		adb_dnsinstance=""
		adb_dnsuser="root"
		adb_dnsdir="${adb_dnsdir:-"/tmp"}"
		adb_dnsheader=""
		adb_dnsdeny=""
		adb_dnsallow=""
		adb_dnssafesearch=""
		adb_dnsstop=""
		;;
	esac

	# determine final dns file directory based on dns shifting
	#
	if [ "${adb_dnsshift}" = "0" ] || [ -z "${adb_backupdir}" ]; then
		adb_finaldir="${adb_dnsdir}"
		[ -L "${adb_dnsdir}/${adb_dnsfile}" ] && "${adb_rmcmd}" -f "${adb_dnsdir}/${adb_dnsfile}"
	else
		adb_finaldir="${adb_backupdir}"
	fi

	# create dns file with header if it doesn't exist or dns flushing is enabled, also create backup and final directories if they don't exist
	#
	if [ "${adb_action}" != "stop" ]; then
		for dir in "${adb_dnsdir:-"/tmp"}" "${adb_backupdir:-"/tmp"}"; do
			[ ! -d "${dir}" ] && mkdir -p "${dir}"
		done
		if [ "${adb_action}" != "search" ] && [ "${adb_action}" != "report" ] &&
			[ "${adb_action}" != "suspend" ] && [ "${adb_action}" != "resume" ]; then
			if [ "${adb_dnsflush}" = "1" ] || [ "${free_mem:-"0"}" -lt "64" ] || [ "${free_mem:-"0"}" -lt "$((${adb_minmem:-32} + 16))" ]; then
				printf '%b' "${adb_dnsheader}" >"${adb_finaldir}/${adb_dnsfile}"
				f_dnsup
			elif [ ! -f "${adb_finaldir}/${adb_dnsfile}" ]; then
				printf '%b' "${adb_dnsheader}" >"${adb_finaldir}/${adb_dnsfile}"
			fi
		fi
	fi

	# check if adblock is enabled
	#
	if [ "${adb_enabled}" = "0" ]; then
		f_extconf
		f_temp
		f_nftremove
		f_rmdns
		f_jsnup "disabled"
		f_log "info" "adblock is currently disabled, please set the config option 'adb_enabled' to '1' to use this service"
		exit 0
	fi

	f_log "debug" "f_dns    ::: dns: ${adb_dns}, dns_instance: ${adb_dnsinstance:-"-"}, dns_user: ${adb_dnsuser}, dns_dir: ${adb_dnsdir}, backup_dir: ${adb_backupdir}, final_dir: ${adb_finaldir}"
}

# load fetch utility
#
f_fetch() {
	local fetch fetch_list insecure update="0"

	# check if the configured fetch utility is available and has SSL support,
	# if not try to find an alternative with SSL support or log an error if not found
	#
	adb_fetchcmd="$(command -v "${adb_fetchcmd}" 2>/dev/null)"
	if [ -z "${adb_fetchcmd}" ]; then
		fetch_list="curl wget-ssl libustream-openssl libustream-wolfssl libustream-mbedtls"
		for fetch in ${fetch_list}; do
			case "${adb_packages}" in *"\"${fetch}\""*)
				case "${fetch}" in
				"wget-ssl")
					fetch="wget"
					;;
				"libustream-openssl" | "libustream-wolfssl" | "libustream-mbedtls")
					fetch="uclient-fetch"
					;;
				esac
				adb_fetchcmd="$(command -v "${fetch}" 2>/dev/null)"
				if [ -n "${adb_fetchcmd}" ]; then
					update="1"
					uci_set adblock global adb_fetchcmd "${fetch}"
					f_uci "adblock"
					break
				fi
				;;
			esac
		done
		if [ -z "${adb_fetchcmd}" ]; then
			if command -v curl >/dev/null 2>&1; then
				adb_fetchcmd="$(command -v curl)"
				update="1"
				uci_set adblock global adb_fetchcmd "curl"
				f_uci "adblock"
			elif command -v wget >/dev/null 2>&1 && { [ -x "/usr/libexec/wget-ssl" ] || wget --version 2>&1 | "${adb_grepcmd}" -qiE "https|\+ssl|openssl|gnutls|mbedtls|wolfssl"; }; then
				adb_fetchcmd="$(command -v wget)"
				update="1"
				uci_set adblock global adb_fetchcmd "wget"
				f_uci "adblock"
			elif command -v uclient-fetch >/dev/null 2>&1 && { [ -e "/lib/libustream-ssl.so" ] || [ -e "/usr/lib/libustream-ssl.so" ]; }; then
				adb_fetchcmd="$(command -v uclient-fetch)"
				update="1"
				uci_set adblock global adb_fetchcmd "uclient-fetch"
				f_uci "adblock"
			fi
		fi
	fi
	[ -z "${adb_fetchcmd}" ] && f_log "err" "download utility with SSL support not found, please set 'adb_fetchcmd' manually"

	# check the fetch retry value
	#
	case "${adb_fetchretry}" in
	0* | *[!0-9]*)
		adb_fetchretry="5"
		;;
	esac

	# set fetch parameters based on the fetch utility and check if insecure fetching is enabled
	#
	case "${adb_fetchcmd##*/}" in
	"curl")
		[ "${adb_fetchinsecure}" = "1" ] && insecure="--insecure"
		adb_fetchparm="${adb_fetchparm:-"${insecure} --connect-timeout 20 --speed-time 20 --retry-delay 10 --retry $((adb_fetchretry - 1)) --retry-all-errors --fail --silent --globoff --show-error --location -o"}"
		adb_etagparm="${insecure} --connect-timeout 5 --max-time 10 --fail --silent --globoff --location --head"
		adb_geoparm="${insecure} --connect-timeout 5 --max-time 10 --fail --silent --globoff --show-error --location"
		;;
	"wget")
		[ "${adb_fetchinsecure}" = "1" ] && insecure="--no-check-certificate"
		adb_fetchparm="${adb_fetchparm:-"${insecure} --no-cache --no-cookies --timeout=20 --waitretry=10 --tries=${adb_fetchretry} --retry-connrefused -O"}"
		adb_etagparm="${insecure} --tries=1 --timeout=5 --spider --server-response"
		adb_geoparm="${insecure} --tries=1 --timeout=5 --quiet -O-"
		;;
	"uclient-fetch")
		[ "${adb_fetchinsecure}" = "1" ] && insecure="--no-check-certificate"
		adb_fetchparm="${adb_fetchparm:-"${insecure} --timeout=20 -O"}"
		adb_geoparm="${insecure} --timeout=5 --quiet -O-"
		;;
	esac

	f_log "debug" "f_fetch  ::: update: ${update}, cmd: ${adb_fetchcmd:-"-"}, parm: ${adb_fetchparm:-"-"}, etag_parm: ${adb_etagparm:-"-"}, geo_parm: ${adb_geoparm:-"-"}"
}

# check if kernel has an active IPv4 or IPv6 default route (works across PPPoE, DHCP, side-router & IPv6)
#
f_has_defroute() {
	if [ -r "/proc/net/route" ] &&
		"${adb_awkcmd}" 'NR > 1 && $2 == "00000000" && int("0x" $4) % 2 == 1 { ok = 1; exit } END { exit !ok }' "/proc/net/route" 2>/dev/null; then
		return 0
	fi
	if [ -r "/proc/net/ipv6_route" ] &&
		"${adb_awkcmd}" '$1 == "00000000000000000000000000000000" && $2 == "00" && $10 != "lo" { ok = 1; exit } END { exit !ok }' "/proc/net/ipv6_route" 2>/dev/null; then
		return 0
	fi
	return 1
}

# extract validated non-loopback answer IPs from nslookup output (ignoring Server/Address header lines)
#
f_nslookup_ips() {
	local host="${1}"

	[ -z "${host}" ] && return 1
	"${adb_lookupcmd}" "${host}" 2>/dev/null | "${adb_awkcmd}" '
		function valid_v4(ip,    n, a, i) {
			if (ip !~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) return 0
			if (ip ~ /^(0\.|127\.)/) return 0
			n = split(ip, a, ".")
			for (i = 1; i <= 4; i++) if (length(a[i]) > 3 || a[i] + 0 > 255) return 0
			return 1
		}
		function valid_v6(ip) {
			if (index(ip, ":") == 0 || ip ~ /[^0-9a-fA-F:]/ || ip ~ /^::1?$/) return 0
			return 1
		}
		tolower($0) ~ /^name[ \t]*:/ { ans = 1; next }
		ans && tolower($0) ~ /^address[ \t0-9]*:[ \t]*/ {
			ip = $NF
			sub(/%.*/, "", ip)
			if (valid_v4(ip) || valid_v6(ip)) {
				out = out ? out " " ip : ip
			}
		}
		END {
			if (out != "") { printf "%s", out; exit 0 }
			exit 1
		}
	'
}

# lightweight boot-time upstream connectivity wait (max 60s, exits immediately once online)
#
f_netwait() {
	local probe="${1}" step="0" max_steps="20"

	while [ "${step}" -lt "${max_steps}" ]; do
		if f_has_defroute; then
			if { [ -n "${probe}" ] && f_nslookup_ips "${probe}" >/dev/null; } ||
				f_nslookup_ips "www.baidu.com" >/dev/null ||
				f_nslookup_ips "www.qq.com" >/dev/null; then
				[ "${step}" -gt "0" ] && f_log "info" "upstream network ready after $((step * 3))s boot wait"
				return 0
			fi
		fi
		step="$((step + 1))"
		sleep "${adb_netwait_sleep:-3}"
	done
	f_log "info" "upstream network not ready after $((max_steps * ${adb_netwait_sleep:-3}))s boot wait, proceeding with local/cached lists"
	return 1
}

# unified download wrapper with retry fallback (adds retries for uclient-fetch and boot transients)
#
f_download() {
	local out_file="${1}" url="${2}" rc="4" attempt="1" max_tries="1" delay="${adb_retry_sleep:-5}"

	case "${adb_fetchcmd##*/}" in
	"uclient-fetch")
		max_tries="${adb_fetchretry:-5}"
		;;
	*)
		[ "${adb_action}" = "boot" ] && max_tries="2" || max_tries="1"
		;;
	esac

	while [ "${attempt}" -le "${max_tries}" ]; do
		"${adb_rmcmd}" -f "${out_file}"
		if "${adb_fetchcmd}" ${adb_fetchparm} "${out_file}" "${url}" 2>>"${adb_errorlog}"; then
			rc="0"
		else
			rc="${?}"
		fi
		if [ "${rc}" = "0" ] && [ -s "${out_file}" ]; then
			return 0
		fi
		if [ "${attempt}" -lt "${max_tries}" ]; then
			sleep "${delay}"
		fi
		attempt="$((attempt + 1))"
	done
	"${adb_rmcmd}" -f "${out_file}"
	return "${rc:-4}"
}

# create temporary files, directories and set dependent options
#
f_temp() {
	if [ -d "${adb_basedir}" ]; then
		adb_tmpdir="$(mktemp -p "${adb_basedir}" -d)"
		adb_tmpload="$(mktemp -p "${adb_tmpdir}" -tu)"
		adb_tmpfile="$(mktemp -p "${adb_tmpdir}" -tu)"
		adb_srtopts="--temporary-directory=${adb_tmpdir} --compress-program=gzip --parallel=${adb_cores} --buffer-size=${adb_srtmem:-"8"}M"
	else
		f_log "err" "the base directory '${adb_basedir}' does not exist/is not mounted yet, please create the directory or raise the 'adb_triggerdelay' to defer the adblock start"
	fi
	[ ! -s "${adb_pidfile}" ] && printf '%s' "${$}" >"${adb_pidfile}"
}

# remove temporary files and directories
#
f_rmtemp() {
	[ -f "${adb_errorlog}" ] && [ ! -s "${adb_errorlog}" ] && "${adb_rmcmd}" -f "${adb_errorlog}"
	[ -d "${adb_tmpdir}" ] && "${adb_rmcmd}" -rf "${adb_tmpdir}"
	: >"${adb_pidfile}"
}

# remove dns related files
#
f_rmdns() {
	if [ -n "${adb_dnsdir}" ] && [ -L "${adb_dnsdir}/${adb_dnsfile}" ]; then
		"${adb_rmcmd}" -f "${adb_dnsdir}/${adb_dnsfile}"
	fi
	if [ -n "${adb_finaldir}" ]; then
		[ -d "${adb_finaldir}" ] && printf '%b' "${adb_dnsheader}" >"${adb_finaldir}/${adb_dnsfile}"
		if [ -n "${adb_dnsdir}" ] && [ "${adb_finaldir}" != "${adb_dnsdir}" ] && [ -d "${adb_dnsdir}" ]; then
			printf '%b' "${adb_dnsheader}" >"${adb_dnsdir}/${adb_dnsfile}"
		fi
		f_dnsup
	fi
	f_rmtemp
	if [ -d "${adb_backupdir}" ] && { [ "${adb_action}" = "stop" ] || [ "${adb_enabled}" = "0" ]; }; then
		"${adb_findcmd}" "${adb_backupdir}" -maxdepth 1 -type f -name '*.gz' -exec "${adb_rmcmd}" -f {} +
	fi
}

# commit uci changes
#
f_uci() {
	local config="${1}"

	if [ -n "$(uci -q changes "${config}")" ]; then
		uci_commit "${config}"
		if [ "${config}" = "resolver" ]; then
			printf '%b' "${adb_dnsheader}" >"${adb_finaldir}/${adb_dnsfile}"
			adb_cnt="0"
			f_jsnup "processing"
			"/etc/init.d/${adb_dns}" reload >/dev/null 2>&1
		fi
	fi
}

# get list counter
#
f_count() {
	local files mode="${1}" file="${2}" var="${3}"

	adb_cnt="0"
	if [ -s "${file}" ]; then
		if [ -n "${var}" ] || [ "${mode}" != "final" ]; then
			adb_cnt="$("${adb_awkcmd}" 'END{print NR}' "${file}")"
			[ -n "${var}" ] && printf '%s' "${adb_cnt}"
		else
			# build argument list: main file first, then all subtraction files
			#
			files="${file}"
			[ -s "${adb_tmpdir}/tmp.add.allowlist" ] && files="${files} ${adb_tmpdir}/tmp.add.allowlist"
			for file in "${adb_tmpdir}/tmp.safesearch".*; do
				[ -s "${file}" ] && files="${files} ${file}"
			done
			adb_cnt="$("${adb_awkcmd}" -v hdr="${adb_dnsheader}" -v dns="${adb_dns}" '
				NR == FNR { main += (dns == "dnsmasq" ? split($0, seg, "/") - 2 : 1); next }
				{ sub_cnt++ }
				END {
					cnt = main - sub_cnt
					if (hdr != "") {
						hlines = gsub(/\n/, "", hdr)
						cnt = int((cnt - hlines) / 2)
					}
					if (cnt < 0) cnt = 0
					res = ""
					pos = 0
					s = sprintf("%d", cnt)
					for (i = length(s); i > 0; i--) {
						res = substr(s, i, 1) res
						if (++pos == 3 && i > 1) { res = " " res; pos = 0 }
					}
					print res
				}
			' ${files})"
		fi
	fi
}

# set external config options
#
f_extconf() {
	local config

	case "${adb_dns}" in
	"dnsmasq")
		config="dhcp"
		if [ "${adb_dnsshift}" = "1" ] &&
			! uci_get ${config} @dnsmasq[${adb_dnsinstance}] addnmount | "${adb_grepcmd}" -q "${adb_backupdir}"; then
			uci -q add_list ${config}.@dnsmasq[${adb_dnsinstance}].addnmount="${adb_backupdir}"
		elif [ "${adb_dnsshift}" = "0" ] &&
			uci_get ${config} @dnsmasq[${adb_dnsinstance}] addnmount | "${adb_grepcmd}" -q "${adb_backupdir}"; then
			uci -q del_list ${config}.@dnsmasq[${adb_dnsinstance}].addnmount="${adb_backupdir}"
		fi
		;;
	"kresd")
		config="resolver"
		if [ "${adb_enabled}" = "1" ] &&
			! uci_get ${config} kresd rpz_file | "${adb_grepcmd}" -q "${adb_dnsdir}/${adb_dnsfile}"; then
			uci -q add_list ${config}.kresd.rpz_file="${adb_dnsdir}/${adb_dnsfile}"
		elif [ "${adb_enabled}" = "0" ] &&
			uci_get ${config} kresd rpz_file | "${adb_grepcmd}" -q "${adb_dnsdir}/${adb_dnsfile}"; then
			uci -q del_list ${config}.kresd.rpz_file="${adb_dnsdir}/${adb_dnsfile}"
		fi
		;;
	"smartdns")
		config="smartdns"
		if [ "${adb_enabled}" = "1" ] &&
			! uci_get ${config} @${config}[${adb_dnsinstance}] conf_files | "${adb_grepcmd}" -q "${adb_dnsdir}/${adb_dnsfile}"; then
			uci -q add_list ${config}.@${config}[${adb_dnsinstance}].conf_files="${adb_dnsdir}/${adb_dnsfile}"
		elif [ "${adb_enabled}" = "0" ] &&
			uci_get ${config} @${config}[${adb_dnsinstance}] conf_files | "${adb_grepcmd}" -q "${adb_dnsdir}/${adb_dnsfile}"; then
			uci -q del_list ${config}.@${config}[${adb_dnsinstance}].conf_files="${adb_dnsdir}/${adb_dnsfile}"
		fi
		;;
	esac
	f_uci "${config}"
}

# hot-reload KWall dedicated DNS instances on blocklist updates
#
f_kwall_sync() {
	local kw_dir="/tmp/etc/kwall"

	[ "${adb_dns}" = "dnsmasq" ] && [ -d "${kw_dir}/acl" ] && [ -n "${adb_dnsdir}" ] && [ -d "${adb_dnsdir}" ] || return 0
	mkdir -p "/var/lock" 2>/dev/null
	(
		exec 8>"/var/lock/kwall_dnsmasq_sync.lock"
		[ -n "${adb_flockcmd}" ] && "${adb_flockcmd}" -x 8
		local kw_conf pid_file state_file sf line1 sf_pid pf_pid pid cmd stime sig p i
		for kw_conf in "${kw_dir}"/acl/*/dnsmasq.conf; do
			[ -f "${kw_conf}" ] || continue
			pid_file="${kw_conf%.conf}.pid"
			state_file="${kw_conf%/*}/.overall_state"
			if ! "${adb_grepcmd}" -qFx "conf-dir=${adb_dnsdir},*.overall" "${kw_conf}" 2>/dev/null; then
				"${adb_sedcmd}" -i '/,\*\.overall$/d' "${kw_conf}" 2>/dev/null
				printf 'conf-dir=%s,*.overall\n' "${adb_dnsdir}" >>"${kw_conf}"
			fi
			sf=""; for i in "${kw_dir}"/script_func/*; do [ -f "${i}" ] && "${adb_grepcmd}" -qF "${kw_conf}" "${i}" 2>/dev/null && { sf="${i}"; break; }; done
			line1=""; sf_pid=""
			if [ -n "${sf}" ] && read -r line1 <"${sf}" 2>/dev/null; then
				case "${line1}" in [0-9]*) sf_pid="${line1}" ;; esac
			fi
			pf_pid=""; [ -s "${pid_file}" ] && read -r pf_pid <"${pid_file}" 2>/dev/null
			for p in ${sf_pid} ${pf_pid}; do
				[ -n "${p}" ] && [ -r "/proc/${p}/cmdline" ] || continue
				tr '\0' ' ' <"/proc/${p}/cmdline" 2>/dev/null | "${adb_grepcmd}" -qF "${kw_conf}" || continue
				if kill "${p}" 2>/dev/null; then
					for i in 1 2 3 4 5; do kill -0 "${p}" 2>/dev/null && ! "${adb_grepcmd}" -q "^State:.*Z" "/proc/${p}/status" 2>/dev/null || break; sleep 0.1 2>/dev/null || sleep 1; done
					kill -0 "${p}" 2>/dev/null && kill -9 "${p}" 2>/dev/null
				fi
			done
			"${adb_rmcmd}" -f "${pid_file}" 2>/dev/null
			pid=""
			if [ -n "${sf}" ]; then
				case "${line1}" in
				[0-9]*)
					cmd="$("${adb_sedcmd}" '1,2d' "${sf}" 2>/dev/null)"
					if [ -n "${cmd}" ]; then
						pid="$(sh -c "${cmd} </dev/null >/dev/null 2>&1 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- & echo \$!" 8>&- 9>&- 2>/dev/null)"
						if [ -n "${pid}" ]; then
							sleep 0.05 2>/dev/null || true
							stime="$("${adb_sedcmd}" 's/.*) //' "/proc/${pid}/stat" 2>/dev/null | "${adb_awkcmd}" '{print $20}')"
							printf '%s\n%s\n%s\n' "${pid}" "${stime}" "${cmd}" >"${sf}.tmp.$$" && "${adb_mvcmd}" -f "${sf}.tmp.$$" "${sf}"
							"${adb_rmcmd}" -f "${kw_dir}/script_rstats/${sf##*/}.count" 2>/dev/null
						fi
					fi
					;;
				*)
					cmd="$("${adb_catcmd}" "${sf}" 2>/dev/null)"
					[ -n "${cmd}" ] && sh -c "${cmd} </dev/null >/dev/null 2>&1 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- &" 8>&- 9>&- 2>/dev/null
					;;
				esac
			elif [ -n "${pf_pid}" ]; then
				dnsmasq -C "${kw_conf}" -x "${pid_file}" 8>&- 2>/dev/null
				[ -s "${pid_file}" ] && read -r pid <"${pid_file}" 2>/dev/null
			fi
			if [ -r "/usr/share/kwall/helper_dnsmasq.lua" ] && command -v lua >/dev/null 2>&1; then
				sig="$(lua /usr/share/kwall/helper_dnsmasq.lua overall_sig -DNSMASQ_CONF_FILE "${kw_conf}" 2>/dev/null)"
				printf '%s|%s\n' "${pid}" "${sig}" >"${state_file}.tmp.$$" && "${adb_mvcmd}" -f "${state_file}.tmp.$$" "${state_file}"
			else
				"${adb_rmcmd}" -f "${state_file}" 2>/dev/null
			fi
			f_log "debug" "f_kwall_sync ::: synced dnsmasq instance '${kw_conf}'"
		done
	)
}

# restart system DNS backend safely (preserving KWall shared-dnsmasq server isolation when dns_redirect='0')
#
f_dnsrestart() {
	local rc=""
	if [ "${adb_dns}" = "dnsmasq" ] && [ -n "${adb_dnsdir}" ] && [ -f "${adb_dnsdir}/dnsmasq-kwall.conf" ] &&
		[ -r "/usr/share/kwall/helper_dnsmasq.lua" ] && command -v lua >/dev/null 2>&1; then
		lua /usr/share/kwall/helper_dnsmasq.lua logic_restart -LOG 0 >/dev/null 2>&1
		rc="${?}"
	fi
	if [ -z "${rc}" ] || [ "${rc}" != "0" ]; then
		"/etc/init.d/${adb_dns}" restart >/dev/null 2>&1
		rc="${?}"
	fi
	return "${rc}"
}

# enforce dynamic available-memory budget cap on merged domain list (prevents multi-instance DNS OOM)
#
f_memcap() {
	local src="${1}" tmp_cap="${1}.cap" raw_blk="${adb_tmpdir}/tmp.raw.blocklist" rem_allow="${adb_tmpdir}/tmp.rem.allowlist"
	local free_mem usable_mb dns_mult="1" bpd dom_per_mb max_dom total_dom kept_dom kw_c

	[ ! -s "${src}" ] || [ "${adb_dns}" = "raw" ] || [ "${adb_minmem:-0}" -le "0" ] && return 0

	free_mem="$(f_mem)"
	if [ "${adb_dns}" = "dnsmasq" ]; then
		for kw_c in /tmp/etc/kwall/acl/*/dnsmasq.conf; do
			[ -f "${kw_c}" ] && dns_mult="$((dns_mult + 1))"
		done
	fi

	bpd="$((dns_mult * 110))"
	[ "${adb_dnsshift}" = "0" ] && bpd="$((bpd + 30))"
	dom_per_mb="$((1048576 / bpd))"
	usable_mb="$((free_mem - adb_minmem))"
	if [ "${usable_mb}" -le "0" ]; then
		max_dom="0"
	else
		max_dom="$((usable_mb * dom_per_mb))"
	fi

	total_dom="$("${adb_awkcmd}" 'END { print NR + 0 }' "${src}" 2>>"${adb_errorlog}")"
	[ "${total_dom:-0}" -le "${max_dom}" ] && return 0

	if [ "${max_dom}" -le "0" ]; then
		if [ -s "${raw_blk}" ]; then
			"${adb_awkcmd}" -v has_blk="1" '
				FILENAME == ARGV[1] { prio[$1] = 1; next }
				($0 in prio) { print }
			' "${raw_blk}" "${src}" >"${tmp_cap}" 2>>"${adb_errorlog}"
		else
			: >"${tmp_cap}"
		fi
	else
		"${adb_awkcmd}" -v cap="${max_dom}" -v blk="${raw_blk}" '
			BEGIN {
				FS = "."
				if (blk != "") {
					while ((getline line < blk) > 0) {
						if (line != "") prio[line] = 1
					}
					close(blk)
				}
			}
			NR == FNR {
				if ($0 in prio) n1++
				else if (NF == 2) n2++
				else n3++
				next
			}
			FNR == 1 {
				q1 = (n1 <= cap) ? n1 : cap
				rem = cap - q1
				q2 = (n2 <= rem) ? n2 : rem
				q3 = rem - q2
				acc2 = 0; acc3 = 0; k1 = 0
			}
			{
				if ($0 in prio) {
					if (k1 < q1) { print; k1++ }
				} else if (NF == 2) {
					if (q2 > 0) {
						acc2 += q2
						if (acc2 >= n2) { print; acc2 -= n2 }
					}
				} else if (q3 > 0) {
					acc3 += q3
					if (acc3 >= n3) { print; acc3 -= n3 }
				}
			}
		' "${src}" "${src}" >"${tmp_cap}" 2>>"${adb_errorlog}"
	fi

	[ -f "${tmp_cap}" ] && "${adb_mvcmd}" -f "${tmp_cap}" "${src}" || : >"${src}"
	kept_dom="$("${adb_awkcmd}" 'END { print NR + 0 }' "${src}" 2>>"${adb_errorlog}")"
	f_log "info" "low memory protection capped blocklist from ${total_dom} to ${kept_dom} domains (${free_mem} MB free, ${dns_mult} DNS instance(s), threshold ${adb_minmem} MB)"
	return 0
}

# sanitize and pre-validate generated DNS blocklist file before applying to live DNS backend
#
f_dnsvalidate() {
	local cand="${1}" clean="${1}.clean" dropped="0"

	[ ! -f "${cand}" ] && return 1

	if [ "${adb_dns}" = "dnsmasq" ]; then
		dropped="$("${adb_awkcmd}" -v out="${clean}" '
			function ok_dom(d,    len, m, i, L) {
				len = length(d)
				if (len < 3 || len > 253) return 0
				if (d !~ /^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]([a-z0-9-]*[a-z0-9])?$/) return 0
				if (len > 63) {
					m = split(d, L, ".")
					for (i = 1; i <= m; i++) if (length(L[i]) > 63) return 0
				}
				return 1
			}
			function ok_ip(ip,    n, a, i) {
				if (ip ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) {
					n = split(ip, a, ".")
					for (i = 1; i <= 4; i++) if (length(a[i]) > 3 || a[i] + 0 > 255) return 0
					return 1
				}
				if (index(ip, ":") > 0 && ip ~ /^[0-9a-fA-F:]+$/ && ip !~ /:::/) return 1
				return 0
			}
			BEGIN { bad = 0 }
			{
				gsub(/\r/, "")
				if ($0 == "" || substr($0, 1, 1) == "#") { print > out; next }
				if (length($0) > 950 || $0 ~ /[^\040-\176]/) { bad++; next }
				if ($0 == "address=/#/" || $0 == "local=/#/") { print > out; next }
				if ($0 ~ /^local=\//) {
					n = split($0, p, "/")
					if (n >= 3 && (p[n] == "" || p[n] == "#")) {
						valid = 1
						for (i = 2; i < n; i++) {
							if (!ok_dom(p[i])) { valid = 0; break }
						}
						if (valid) { print > out; next }
					}
					bad++; next
				}
				if ($0 ~ /^address=\//) {
					n = split($0, p, "/")
					if (n == 3 && ok_dom(p[2]) && ok_ip(p[3])) { print > out; next }
					bad++; next
				}
				bad++
			}
			END { close(out); printf "%d", bad }
		' "${cand}" 2>>"${adb_errorlog}")"
		[ -f "${clean}" ] && "${adb_mvcmd}" -f "${clean}" "${cand}" || : >"${cand}"
		if [ "${dropped:-0}" -gt "0" ]; then
			f_log "info" "stripped ${dropped} malformed rule line(s) before loading into dnsmasq"
		fi
		if command -v dnsmasq >/dev/null 2>&1; then
			if ! dnsmasq -C "${cand}" --test >/dev/null 2>>"${adb_errorlog}"; then
				f_log "info" "candidate blocklist failed 'dnsmasq --test' syntax validation, rejecting broken ruleset"
				return 1
			fi
		fi
	elif [ "${adb_dns}" = "smartdns" ]; then
		dropped="$("${adb_awkcmd}" -v out="${clean}" '
			BEGIN { bad = 0 }
			{
				gsub(/\r/, "")
				if ($0 == "" || substr($0, 1, 1) == "#" || $0 == "address #") { print > out; next }
				if (length($0) > 512 || $0 ~ /[^\040-\176]/) { bad++; next }
				if ($0 ~ /^address \/[a-z0-9.-]+\/[#-]$/) { print > out; next }
				if ($0 ~ /^cname \/[a-z0-9.-]+\/[a-z0-9.-]+$/) { print > out; next }
				bad++
			}
			END { close(out); printf "%d", bad }
		' "${cand}" 2>>"${adb_errorlog}")"
		[ -f "${clean}" ] && "${adb_mvcmd}" -f "${clean}" "${cand}" || : >"${cand}"
		[ "${dropped:-0}" -gt "0" ] && f_log "info" "stripped ${dropped} malformed rule line(s) before loading into smartdns"
	elif [ "${adb_dns}" = "unbound" ] && command -v unbound-checkconf >/dev/null 2>&1; then
		if ! unbound-checkconf "${cand}" >/dev/null 2>>"${adb_errorlog}"; then
			f_log "info" "candidate blocklist failed 'unbound-checkconf' validation, rejecting broken ruleset"
			return 1
		fi
	fi
	return 0
}

# emergency rollback to an empty safe blocklist so DNS service never stays down
#
f_dnsrollback() {
	f_log "info" "DNS backend failed with active blocklist, rolling back to empty ruleset to preserve network connectivity"
	if [ -n "${adb_dnsdir}" ] && [ -L "${adb_dnsdir}/${adb_dnsfile}" ]; then
		"${adb_rmcmd}" -f "${adb_dnsdir}/${adb_dnsfile}"
	fi
	if [ -n "${adb_finaldir}" ] && [ -d "${adb_finaldir}" ]; then
		printf '%b' "${adb_dnsheader}" >"${adb_finaldir}/${adb_dnsfile}"
	fi
	if [ -n "${adb_dnsdir}" ] && [ -d "${adb_dnsdir}" ]; then
		printf '%b' "${adb_dnsheader}" >"${adb_dnsdir}/${adb_dnsfile}"
	fi
	if [ "${adb_dns}" != "raw" ] && [ -n "${adb_dns}" ]; then
		[ -x "/etc/init.d/${adb_dns}" ] && f_dnsrestart || true
		f_kwall_sync
	fi
	f_jsnup "error"
}

# restart dns backend
#
f_dnsup() {
	local restart_rc nft_rc cnt="0" out_rc="4"

	if [ "${adb_dns}" = "raw" ] || [ -z "${adb_dns}" ]; then
		out_rc="0"
	else
		# guard against dangling symlink in dnsmasq conf-dir (e.g. unmounted shift target)
		#
		if [ -n "${adb_dnsdir}" ] && [ -L "${adb_dnsdir}/${adb_dnsfile}" ] && [ ! -e "${adb_dnsdir}/${adb_dnsfile}" ]; then
			"${adb_rmcmd}" -f "${adb_dnsdir}/${adb_dnsfile}"
			printf '%b' "${adb_dnsheader}" >"${adb_dnsdir}/${adb_dnsfile}"
		fi

		# load external dns bridge
		#
		if { [ -n "${adb_bridgednsv4}" ] || [ -n "${adb_bridgednsv6}" ]; } && [ "${adb_nftbridge}" = "1" ]; then
			if "${adb_nftcmd}" list chain inet adblock dns-bridge >/dev/null 2>&1; then
				if [ -n "${adb_bridgednsv4}" ]; then
					"${adb_nftcmd}" add rule inet adblock dns-bridge meta nfproto ipv4 meta l4proto { udp, tcp } th dport 53 counter dnat to ${adb_bridgednsv4}:53 2>>"${adb_errorlog}"
					nft_rc="${?}"
				fi
				if [ -n "${adb_bridgednsv6}" ]; then
					"${adb_nftcmd}" add rule inet adblock dns-bridge meta nfproto ipv6 meta l4proto { udp, tcp } th dport 53 counter dnat to [${adb_bridgednsv6}]:53 2>>"${adb_errorlog}"
					nft_rc="$((nft_rc + $?))"
				fi
				if [ "${nft_rc}" = "0" ]; then
					f_log "debug" "external DNS bridge loaded: ${adb_bridgednsv4:-"-"} / ${adb_bridgednsv6:-"-"}"
				else
					f_log "info" "failed to load external DNS bridge: ${adb_bridgednsv4:-"-"} / ${adb_bridgednsv6:-"-"}"
				fi
			fi
		fi

		# restart dns backend
		#
		if [ "${adb_dnsflush}" = "0" ]; then
			case "${adb_dns}" in
			"unbound")
				if [ -x "${adb_dnscachecmd}" ] && [ -d "${adb_tmpdir}" ] && [ -f "${adb_dnsdir}/unbound.conf" ]; then
					"${adb_dnscachecmd}" -c "${adb_dnsdir}/unbound.conf" dump_cache >"${adb_tmpdir}/adb_cache.dump" 2>>"${adb_errorlog}"
				fi
				"/etc/init.d/${adb_dns}" restart >/dev/null 2>&1
				restart_rc="${?}"
				;;
			"named")
				if [ -x "${adb_dnscachecmd}" ] && [ -f "/etc/bind/rndc.conf" ]; then
					"${adb_dnscachecmd}" -c "/etc/bind/rndc.conf" reload >/dev/null 2>&1
					restart_rc="${?}"
				fi
				if [ -z "${restart_rc}" ] || { [ -n "${restart_rc}" ] && [ "${restart_rc}" != "0" ]; }; then
					"/etc/init.d/${adb_dns}" restart >/dev/null 2>&1
					restart_rc="${?}"
				fi
				;;
			*)
				f_dnsrestart
				restart_rc="${?}"
				;;
			esac
		fi
		if [ -z "${restart_rc}" ]; then
			f_dnsrestart
			restart_rc="${?}"
		fi
	fi

	# check if dns backend is responsive, restore dns cache for unbound and get dns backend pid
	#
	if [ "${restart_rc}" = "0" ]; then
		f_kwall_sync
		while [ "${cnt}" -le "${adb_dnstimeout}" ]; do
			if "${adb_lookupcmd}" "${adb_lookupdomain}." >/dev/null 2>&1 ||
				{ [ "${adb_lookupdomain}" != "localhost" ] && "${adb_lookupcmd}" "localhost." 127.0.0.1 >/dev/null 2>&1; }; then
				out_rc="0"
				break
			fi
			cnt="$((cnt + 1))"
			sleep "${adb_dnsup_sleep:-1}"
		done
		if [ "${out_rc}" = "0" ] && [ "${adb_dns}" = "unbound" ]; then
			if [ -x "${adb_dnscachecmd}" ] && [ -d "${adb_tmpdir}" ] && [ -s "${adb_tmpdir}/adb_cache.dump" ]; then
				"${adb_dnscachecmd}" -c "${adb_dnsdir}/unbound.conf" load_cache <"${adb_tmpdir}/adb_cache.dump" >/dev/null 2>&1
				restart_rc="${?}"
			fi
		fi
	fi

	# remove external dns bridge
	#
	if [ "${adb_nftbridge}" = "1" ] && "${adb_nftcmd}" list chain inet adblock dns-bridge >/dev/null 2>&1; then
		"${adb_nftcmd}" flush chain inet adblock dns-bridge 2>>"${adb_errorlog}"
		nft_rc="${?}"
		if [ "${nft_rc}" = "0" ]; then
			f_log "debug" "external DNS bridge removed"
		else
			f_log "info" "failed to remove external DNS bridge"
		fi
	fi

	f_log "debug" "f_dnsup  ::: dns: ${adb_dns}, cache_cmd: ${adb_dnscachecmd:-"-"}, lookup_domain: ${adb_lookupdomain:-"-"}, restart_rc: ${restart_rc:-"-"}, dns_flush: ${adb_dnsflush}, dns_timeout: ${adb_dnstimeout}, dns_cnt: ${cnt}, nft_rc: ${nft_rc:-"-"}, rc: ${out_rc}"
	return "${out_rc}"
}

# handle etag http header (keyed by feed + url so URL edits invalidate stale cache)
#
f_etag() {
	local http_head http_code etag_id out_rc="4" feed="${1}" feed_url="${2}" mode="${3:-check}"

	if [ -n "${adb_etagparm}" ]; then
		[ ! -f "${adb_backupdir}/adblock.etag" ] && : >"${adb_backupdir}/adblock.etag"

		if [ "${mode}" = "check" ]; then
			http_head="$("${adb_fetchcmd}" ${adb_etagparm} "${feed_url}" 2>&1)"
			http_code="$(printf '%s' "${http_head}" | "${adb_awkcmd}" 'tolower($0)~/^[[:space:]]*http\/[0123\.]+ /{code=$2} END{printf "%s",code}')"
			etag_id="$(printf '%s' "${http_head}" | "${adb_awkcmd}" 'tolower($0)~/^[[:space:]]*etag: /{gsub(/[\r"]/,"");id=$2} END{printf "%s",id}')"
			if [ -z "${etag_id}" ]; then
				etag_id="$(printf '%s' "${http_head}" | "${adb_awkcmd}" 'tolower($0)~/^[[:space:]]*last-modified: /{gsub(/[Ll]ast-[Mm]odified:|[[:space:]]|,|:/,"");lm=$1} END{printf "%s",lm}')"
			fi
			if [ -z "${etag_id}" ]; then
				etag_id="$(printf '%s' "${http_head}" | "${adb_awkcmd}" 'tolower($0)~/^[[:space:]]*content-length: /{gsub(/\r/,"");cl=$2} END{if(cl+0>0)printf "%s",cl}')"
			fi
		fi

		exec 9>"${adb_etaglock}"
		"${adb_flockcmd}" -x 9

		case "${mode}" in
		"sweep")
			"${adb_awkcmd}" -v feeds=" ${feed} " 'index(feeds, " " $1 " ")' \
				"${adb_backupdir}/adblock.etag" >"${adb_backupdir}/adblock.etag.new" 2>>"${adb_errorlog}" &&
				"${adb_mvcmd}" -f "${adb_backupdir}/adblock.etag.new" "${adb_backupdir}/adblock.etag"
			out_rc="${?}"
			;;
		"drop")
			"${adb_awkcmd}" -v f="${feed}" '$1 != f' \
				"${adb_backupdir}/adblock.etag" >"${adb_backupdir}/adblock.etag.new" &&
				"${adb_mvcmd}" -f "${adb_backupdir}/adblock.etag.new" "${adb_backupdir}/adblock.etag"
			out_rc="2"
			;;
		"check")
			if [ "${http_code}" = "200" ] && [ -n "${etag_id}" ] &&
				"${adb_awkcmd}" -v f="${feed}" -v u="${feed_url}" -v e="${etag_id}" 'BEGIN{m=0} $1==f && $2==u && $3==e {m=1} END{exit !m}' "${adb_backupdir}/adblock.etag"; then
				out_rc="0"
			elif [ -n "${etag_id}" ]; then
				"${adb_awkcmd}" -v f="${feed}" '$1 != f' \
					"${adb_backupdir}/adblock.etag" >"${adb_backupdir}/adblock.etag.new" &&
					"${adb_mvcmd}" -f "${adb_backupdir}/adblock.etag.new" "${adb_backupdir}/adblock.etag"
				printf '%s\t%s\t%s\n' "${feed}" "${feed_url}" "${etag_id}" >>"${adb_backupdir}/adblock.etag"
				out_rc="2"
			fi
			;;
		esac

		exec 9>&-
	fi

	f_log "debug" "f_etag   ::: feed: ${feed}, mode: ${mode}, http_code: ${http_code:-"-"}, rc: ${out_rc}"
	return "${out_rc}"
}

# add adblock-related nft rules
#
f_nftadd() {
	local devices="" filter_devs="" device port has_force_53="0" has_force_reject="0" has_filter_pre="0" file="${adb_tmpdir}/adb_nft.add"

	local ip_v4="" ip_v6=""
	if [ -s "${adb_iplist}" ]; then
		ip_v4="$("${adb_awkcmd}" '
			{
				sub(/#.*/, ""); gsub(/\r|^[[:space:]]+|[[:space:]]+$/, "")
				if ($0 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(\/[0-9]+)?$/) {
					n = split($0, p, "/")
					if (n == 2 && (length(p[2]) > 2 || p[2] + 0 > 32)) next
					split(p[1], o, ".")
					if (length(o[1]) <= 3 && length(o[2]) <= 3 && length(o[3]) <= 3 && length(o[4]) <= 3 &&
					    o[1]+0 <= 255 && o[2]+0 <= 255 && o[3]+0 <= 255 && o[4]+0 <= 255)
						out = out ? out ", " $0 : $0
				}
			}
			END { print out }
		' "${adb_iplist}" 2>/dev/null)"
		ip_v6="$("${adb_awkcmd}" '
			{
				sub(/#.*/, ""); gsub(/\r|^[[:space:]]+|[[:space:]]+$/, "")
				if (index($0, ":") > 0 && $0 !~ /:::/ && $0 ~ /^[0-9a-fA-F:]+(\/[0-9]+)?$/) {
					n = split($0, p, "/")
					if (n == 2 && (length(p[2]) > 3 || p[2] + 0 > 128)) next
					out = out ? out ", " $0 : $0
				}
			}
			END { print out }
		' "${adb_iplist}" 2>/dev/null)"
	fi

	# only proceed if at least one feature or IP blocklist is enabled
	#
	if [ "${adb_nftallow}" = "0" ] && [ "${adb_nftblock}" = "0" ] &&
		[ "${adb_nftremote}" = "0" ] && [ "${adb_nftforce}" = "0" ] &&
		[ "${adb_nftbridge}" = "0" ] && [ -z "${ip_v4}" ] && [ -z "${ip_v6}" ]; then
		[ "${adb_action}" = "reload" ] || [ "${adb_action}" = "nftreload" ] && f_nftremove
		return
	fi

	# remove existing adblock-related nft rules on restart / reload / nftreload
	#
	case "${adb_action}" in
	"restart" | "reload" | "nftreload")
		f_nftremove
		;;
	esac

	# do not proceed if adblock-related nft rules already exists
	#
	if "${adb_nftcmd}" -t list table inet adblock >/dev/null 2>&1; then
		return
	fi

	# do not proceed if action is stop/suspend/resume
	#
	if [ "${adb_action}" = "stop" ] || [ "${adb_action}" = "suspend" ] || [ "${adb_action}" = "resume" ]; then
		return
	fi

	if [ "${adb_nftforce}" = "1" ] && [ -n "${adb_nftdevforce}" ] && [ -n "${adb_nftportforce}" ]; then
		for port in ${adb_nftportforce}; do
			if [ "${port}" = "53" ]; then
				has_force_53="1"
			else
				has_force_reject="1"
			fi
		done
	fi
	if [ -n "${ip_v4}" ] || [ -n "${ip_v6}" ] || [ "${has_force_reject}" = "1" ]; then
		has_filter_pre="1"
	fi

	# prepare nftables rules for adblock features
	#
	{
		# nft header (tables, sets, base and regular chains)
		#
		printf '%s\n\n' "#!${adb_nftcmd} -f"
		printf '%s\n' "add table inet adblock"

		# allow Set
		#
		if [ "${adb_nftallow}" = "1" ] && [ -n "${adb_nftmacallow}" ]; then
			printf '%s\n' "add set inet adblock mac_allow { type ether_addr; flags interval; auto-merge; elements = { ${adb_nftmacallow// /, } }; }"
		fi

		# remote allow Set with timeout, for MACs that should be temporary allowed to bypass dns blocking
		#
		if [ "${adb_nftremote}" = "1" ] && [ -n "${adb_nftmacremote}" ]; then
			printf '%s\n' "add set inet adblock mac_remote { type ether_addr; flags timeout; timeout ${adb_nftremotetimeout}m; }"
		fi

		# adblock pre-routing chain for allow/block rules
		#
		if [ "${adb_nftblock}" = "1" ] && [ -n "${adb_nftmacblock}" ]; then
			printf '%s\n' "add set inet adblock mac_block { type ether_addr; flags interval; auto-merge; elements = { ${adb_nftmacblock// /, } }; }"
		fi
		printf '%s\n' "add chain inet adblock pre-routing { type nat hook prerouting priority -150; policy accept; }"
		printf '%s\n' "add chain inet adblock _reject"

		# dns-bridge base chain
		#
		printf '%s\n' "add chain inet adblock dns-bridge { type nat hook prerouting priority -160; policy accept; }"

		# reject chain rules
		#
		printf '%s\n' "add rule inet adblock _reject meta l4proto tcp counter reject with tcp reset"
		printf '%s\n' "add rule inet adblock _reject counter reject with icmpx host-unreachable"

		# external allow rules
		#
		if [ "${adb_nftallow}" = "1" ]; then
			if [ -n "${adb_nftmacallow}" ]; then
				[ -n "${adb_allowdnsv4}" ] && printf '%s\n' "add rule inet adblock pre-routing meta nfproto ipv4 ether saddr @mac_allow meta l4proto { udp, tcp } th dport 53 counter dnat to ${adb_allowdnsv4}:53"
				[ -n "${adb_allowdnsv6}" ] && printf '%s\n' "add rule inet adblock pre-routing meta nfproto ipv6 ether saddr @mac_allow meta l4proto { udp, tcp } th dport 53 counter dnat to [${adb_allowdnsv6}]:53"
			fi
			for device in ${adb_nftdevallow}; do
				[ -n "${adb_allowdnsv4}" ] && printf '%s\n' "add rule inet adblock pre-routing iifname \"${device}\" meta nfproto ipv4 meta l4proto { udp, tcp } th dport 53 counter dnat to ${adb_allowdnsv4}:53"
				[ -n "${adb_allowdnsv6}" ] && printf '%s\n' "add rule inet adblock pre-routing iifname \"${device}\" meta nfproto ipv6 meta l4proto { udp, tcp } th dport 53 counter dnat to [${adb_allowdnsv6}]:53"
			done
			f_log "debug" "adblock-related nft allow rules prepared for external DNS ${adb_allowdnsv4:-"-"} / ${adb_allowdnsv6:-"-"}"
		fi

		# external remote allow rules
		#
		if [ "${adb_nftremote}" = "1" ] && [ -n "${adb_nftmacremote}" ]; then
			[ -n "${adb_remotednsv4}" ] && printf '%s\n' "add rule inet adblock pre-routing meta nfproto ipv4 ether saddr @mac_remote meta l4proto { udp, tcp } th dport 53 counter dnat to ${adb_remotednsv4}:53"
			[ -n "${adb_remotednsv6}" ] && printf '%s\n' "add rule inet adblock pre-routing meta nfproto ipv6 ether saddr @mac_remote meta l4proto { udp, tcp } th dport 53 counter dnat to [${adb_remotednsv6}]:53"
			f_log "debug" "adblock-related nft remote allow rules prepared for external DNS ${adb_remotednsv4:-"-"} / ${adb_remotednsv6:-"-"} with timeout of ${adb_nftremotetimeout} minutes"
		fi

		# external block rules
		#
		if [ "${adb_nftblock}" = "1" ]; then
			if [ -n "${adb_nftmacblock}" ]; then
				[ -n "${adb_blockdnsv4}" ] && printf '%s\n' "add rule inet adblock pre-routing meta nfproto ipv4 ether saddr @mac_block meta l4proto { udp, tcp } th dport 53 counter dnat to ${adb_blockdnsv4}:53"
				[ -n "${adb_blockdnsv6}" ] && printf '%s\n' "add rule inet adblock pre-routing meta nfproto ipv6 ether saddr @mac_block meta l4proto { udp, tcp } th dport 53 counter dnat to [${adb_blockdnsv6}]:53"
			fi
			for device in ${adb_nftdevblock}; do
				[ -n "${adb_blockdnsv4}" ] && printf '%s\n' "add rule inet adblock pre-routing iifname \"${device}\" meta nfproto ipv4 meta l4proto { udp, tcp } th dport 53 counter dnat to ${adb_blockdnsv4}:53"
				[ -n "${adb_blockdnsv6}" ] && printf '%s\n' "add rule inet adblock pre-routing iifname \"${device}\" meta nfproto ipv6 meta l4proto { udp, tcp } th dport 53 counter dnat to [${adb_blockdnsv6}]:53"
			done
			f_log "debug" "adblock-related nft block rules prepared for external DNS ${adb_blockdnsv4:-"-"} / ${adb_blockdnsv6:-"-"}"
		fi

		# local IP / CIDR blocklist sets & filter-prerouting chain (runs before transparent proxy redirect/tproxy)
		#
		[ -n "${ip_v4}" ] && printf '%s\n' "add set inet adblock ip_block_v4 { type ipv4_addr; flags interval; auto-merge; elements = { ${ip_v4} }; }"
		[ -n "${ip_v6}" ] && printf '%s\n' "add set inet adblock ip_block_v6 { type ipv6_addr; flags interval; auto-merge; elements = { ${ip_v6} }; }"
		if [ "${has_filter_pre}" = "1" ]; then
			printf '%s\n' "add chain inet adblock ip-prerouting { type filter hook prerouting priority mangle - 5; policy accept; }"
			[ -n "${ip_v4}" ] && printf '%s\n' "add rule inet adblock ip-prerouting iif != \"lo\" ct direction original ip daddr @ip_block_v4 fib daddr type != local counter goto _reject"
			[ -n "${ip_v6}" ] && printf '%s\n' "add rule inet adblock ip-prerouting iif != \"lo\" ct direction original ip6 daddr @ip_block_v6 fib daddr type != local counter goto _reject"
		fi

		# local dns enforcement (port 53 NAT after KWall dstnat; non-53 rejects in type-filter ip-prerouting)
		#
		if [ "${adb_nftforce}" = "1" ] && [ -n "${adb_nftdevforce}" ] && [ -n "${adb_nftportforce}" ]; then
			if [ "${has_force_53}" = "1" ]; then
				printf '%s\n' "add chain inet adblock force-dns { type nat hook prerouting priority dstnat + 5; policy accept; }"
				for device in ${adb_nftdevallow} ${adb_nftdevblock}; do
					case " ${devices} " in
					*" ${device} "*) ;;
					*)
						[ -n "${devices}" ] && devices="${devices} ${device}" || devices="${device}"
						printf '%s\n' "add rule inet adblock force-dns iifname \"${device}\" return"
						;;
					esac
				done
				for device in ${adb_nftdevforce}; do
					if [ "${adb_nftallow}" = "1" ] && [ -n "${adb_nftmacallow}" ]; then
						printf '%s\n' "add rule inet adblock force-dns iifname \"${device}\" ether saddr @mac_allow return"
					fi
					if [ "${adb_nftremote}" = "1" ] && [ -n "${adb_nftmacremote}" ]; then
						printf '%s\n' "add rule inet adblock force-dns iifname \"${device}\" ether saddr @mac_remote return"
					fi
					if [ "${adb_nftblock}" = "1" ] && [ -n "${adb_nftmacblock}" ]; then
						printf '%s\n' "add rule inet adblock force-dns iifname \"${device}\" ether saddr @mac_block return"
					fi
					printf '%s\n' "add rule inet adblock force-dns iifname \"${device}\" meta nfproto { ipv4, ipv6 } meta l4proto { udp, tcp } th dport 53 counter redirect to :53"
				done
			fi

			if [ "${has_force_reject}" = "1" ]; then
				for device in ${adb_nftdevallow} ${adb_nftdevblock}; do
					case " ${filter_devs} " in
					*" ${device} "*) ;;
					*)
						[ -n "${filter_devs}" ] && filter_devs="${filter_devs} ${device}" || filter_devs="${device}"
						printf '%s\n' "add rule inet adblock ip-prerouting iifname \"${device}\" return"
						;;
					esac
				done
				for device in ${adb_nftdevforce}; do
					if [ "${adb_nftallow}" = "1" ] && [ -n "${adb_nftmacallow}" ]; then
						printf '%s\n' "add rule inet adblock ip-prerouting iifname \"${device}\" ether saddr @mac_allow return"
					fi
					if [ "${adb_nftremote}" = "1" ] && [ -n "${adb_nftmacremote}" ]; then
						printf '%s\n' "add rule inet adblock ip-prerouting iifname \"${device}\" ether saddr @mac_remote return"
					fi
					if [ "${adb_nftblock}" = "1" ] && [ -n "${adb_nftmacblock}" ]; then
						printf '%s\n' "add rule inet adblock ip-prerouting iifname \"${device}\" ether saddr @mac_block return"
					fi
					for port in ${adb_nftportforce}; do
						[ "${port}" = "53" ] && continue
						printf '%s\n' "add rule inet adblock ip-prerouting iifname \"${device}\" meta nfproto { ipv4, ipv6 } meta l4proto { udp, tcp } th dport ${port} counter goto _reject"
					done
				done
			fi
			f_log "debug" "adblock-related nft local DNS enforcement rules prepared for devices: ${adb_nftdevforce// /, } and ports: ${adb_nftportforce// /, }"
		fi

		# local IP / CIDR blocklist rules for forward & router-local output
		#
		if [ -n "${ip_v4}" ] || [ -n "${ip_v6}" ]; then
			printf '%s\n' "add chain inet adblock ip-forward { type filter hook forward priority filter - 5; policy accept; }"
			printf '%s\n' "add chain inet adblock ip-output { type filter hook output priority filter - 5; policy accept; }"
			[ -n "${ip_v4}" ] && printf '%s\n' "add rule inet adblock ip-forward ip daddr @ip_block_v4 counter goto _reject"
			[ -n "${ip_v6}" ] && printf '%s\n' "add rule inet adblock ip-forward ip6 daddr @ip_block_v6 counter goto _reject"
			[ -n "${ip_v4}" ] && printf '%s\n' "add rule inet adblock ip-output ip daddr @ip_block_v4 counter goto _reject"
			[ -n "${ip_v6}" ] && printf '%s\n' "add rule inet adblock ip-output ip6 daddr @ip_block_v6 counter goto _reject"
		fi
	} >"${file}"
	if "${adb_nftcmd}" -c -f "${file}" 2>>"${adb_errorlog}" && "${adb_nftcmd}" -f "${file}" 2>>"${adb_errorlog}"; then
		f_log "info" "adblock-related nft rules loaded"
	else
		f_log "info" "failed to validate/load adblock-related nft rules, skipping firewall rules without interrupting DNS"
	fi
}

# remove adblock-related nft rules
#
f_nftremove() {
	local file="${adb_tmpdir}/adb_nft.remove"

	if "${adb_nftcmd}" -t list table inet adblock >/dev/null 2>&1; then
		{
			printf '%s\n' "#!${adb_nftcmd} -f"
			printf '%s\n' "delete table inet adblock"
		} >"${file}"

		if "${adb_nftcmd}" -f "${file}" 2>>"${adb_errorlog}"; then
			f_log "info" "adblock-related nft rules removed"
		else
			f_log "err" "failed to remove adblock-related nft rules"
		fi
	fi
}

# remove a single feed from the active feed list
#
f_feedrm() {
	adb_feed=" ${adb_feed} "
	adb_feed="${adb_feed// ${1} / }"
	adb_feed="${adb_feed# }"
	adb_feed="${adb_feed% }"
	uci -q del_list adblock.global.adb_feed="${1}"
	f_uci "adblock"
}

# extract and validate the host part of an url
#
f_urlhost() {
	local host="${1#*://}"

	host="${host%%[/?#]*}"
	host="${host##*@}"
	host="${host%:*}"
	printf '%s\n' "${host}" | f_chkdom local
}

# backup/restore/remove blocklists
#
f_list() {
	local file files item array safe_url safe_ips safe_cname safe_domains ip out_rc file_name name
	local mode="${1}" src_name="${2:-"${src_name}"}" in_rc="${src_rc:-0}" use_cname="0"

	case "${mode}" in
	"blocklist" | "allowlist")
		src_name="${mode}"
		case "${src_name}" in
		"blocklist")
			if [ -f "${adb_blocklist}" ] || [ "${adb_block_cnshort}" = "1" ]; then
				file_name="${adb_tmpfile}.${src_name}"
				{
					[ -f "${adb_blocklist}" ] && "${adb_catcmd}" "${adb_blocklist}"
					if [ "${adb_block_cnshort}" = "1" ]; then
						printf '%s\n' \
							douyin.com iesdouyin.com douyincdn.com douyinpic.com douyinvod.com idouyinvod.com douyinstatic.com douyinliving.com \
							amemv.com tiktokv.com snssdk.com pstatp.com huoshan.com huoshanzhibo.com huoshanstatic.com duoshan.com dig.bdurl.net \
							hongguoduanju.com fqnovel.com fqnovelpic.com fqnovelvod.com fqnovelim.com fanqienovel.com changdunovel.com novelfm.com \
							ixigua.com ixiguavideo.com bdxiguaimg.com bdxiguavod.com 365yg.com pipix.com pipixia.com \
							kuaishou.com gifshow.com kwai.com kwai.net kwaicdn.com kwimgs.com yximgs.com kspkg.com ksapisrv.com \
							kuaishoupay.com kuaishouzt.com kuaishouzt.cn kwaizt.cn inkuai.com hdns.ksyun.com kuaishou.httpdns.pro \
							channels.weixin.qq.com finder.video.qq.com findermp.video.qq.com weishi.qq.com weishi.com v.kandian.qq.com \
							dianzhong.com zqbkj.cn dzods.cn kuaikaw.cn hemajuchang.com \
							haokan.baidu.com quanmin.baidu.com baijiahao.baidu.com xiongzhang.baidu.com \
							izuiyou.com xiaochuankeji.cn ippzone.com meipai.com miaopai.com xiaokaxiu.com yixia.com \
							pearvideo.com qupai.me ergengtv.com live.xycdn.com danuoyi.alicdn.com
					fi
				} | f_chkdom local >"${adb_tmpdir}/tmp.raw.${src_name}"
				if [ "${adb_tld}" = "1" ]; then
					if [ -s "${adb_tmpdir}/tmp.rem.allowlist" ]; then
						"${adb_awkcmd}" '
									NR==FNR { member[$1]; next }
									!($1 in member) {
										n = split($1, seg, ".")
										for (f = n; f > 1; f--) printf "%s.", seg[f]
										print seg[1]
									}
								' "${adb_tmpdir}/tmp.rem.allowlist" "${adb_tmpdir}/tmp.raw.${src_name}"
					else
						"${adb_awkcmd}" 'BEGIN{FS="."}NF==2{print $2"."$1;next}NF==3{print $3"."$2"."$1;next}{for(f=NF;f>1;f--)printf "%s.",$f;print $1}' "${adb_tmpdir}/tmp.raw.${src_name}"
					fi | "${adb_sortcmd}" ${adb_srtopts} -u >"${file_name}"
					out_rc="${?}"
				else
					if [ -s "${adb_tmpdir}/tmp.rem.allowlist" ]; then
						"${adb_awkcmd}" 'NR==FNR{member[$1];next}!($1 in member)' "${adb_tmpdir}/tmp.rem.allowlist" "${adb_tmpdir}/tmp.raw.${src_name}" |
							"${adb_sortcmd}" ${adb_srtopts} -u >"${file_name}" 2>>"${adb_errorlog}"
					else
						"${adb_sortcmd}" ${adb_srtopts} -u "${adb_tmpdir}/tmp.raw.${src_name}" 2>>"${adb_errorlog}" >"${file_name}"
					fi
					out_rc="${?}"
				fi
			fi
			;;
		"allowlist")
			if [ -f "${adb_allowlist}" ] && [ "${adb_dnsallow}" = "1" ]; then
				file_name="${adb_tmpdir}/tmp.raw.${src_name}"
				[ "${adb_lookupdomain}" != "localhost" ] && { printf '%s\n' "${adb_lookupdomain}" | f_chkdom allow; } >"${file_name}"
				f_chkdom allow <"${adb_allowlist}" >>"${file_name}"
				"${adb_catcmd}" "${file_name}" >"${adb_tmpdir}/tmp.rem.${src_name}"
				f_dnsallow "${file_name}" >"${adb_tmpdir}/tmp.add.${src_name}"
				out_rc="${?}"
				if [ "${adb_jail}" = "1" ] && [ -n "${adb_dnsstop}" ]; then
					printf '%b' "${adb_dnsheader}" >"${adb_tmpdir}/${adb_dnsfile}"
					"${adb_catcmd}" "${adb_tmpdir}/tmp.add.${src_name}" >>"${adb_tmpdir}/${adb_dnsfile}"
					printf '%b\n' "${adb_dnsstop}" >>"${adb_tmpdir}/${adb_dnsfile}"
				fi
			fi
			;;
		esac
		;;
	"safesearch")
		file_name="${adb_tmpdir}/tmp.safesearch.${src_name}"
		case "${adb_dns}" in
		"named" | "kresd" | "smartdns")
			use_cname="1"
			;;
		esac
		case "${src_name}" in
		"google")
			safe_url="https://www.google.com/supported_domains"
			safe_cname="forcesafesearch.google.com"

			# refresh if cache is missing or older than 30 days
			#
			if [ -s "${adb_backupdir}/safesearch.${src_name}.gz" ] &&
				[ -z "$("${adb_findcmd}" "${adb_backupdir}/safesearch.${src_name}.gz" -mtime +30 2>>"${adb_errorlog}")" ]; then
				"${adb_zcatcmd}" "${adb_backupdir}/safesearch.${src_name}.gz" >"${adb_tmpdir}/tmp.load.safesearch.${src_name}"
			else
				f_download "${adb_tmpdir}/tmp.load.safesearch.${src_name}" "${safe_url}"
				if [ -s "${adb_tmpdir}/tmp.load.safesearch.${src_name}" ]; then
					"${adb_gzipcmd}" -cf "${adb_tmpdir}/tmp.load.safesearch.${src_name}" >"${adb_backupdir}/safesearch.${src_name}.gz"
				elif [ -s "${adb_backupdir}/safesearch.${src_name}.gz" ]; then
					"${adb_zcatcmd}" "${adb_backupdir}/safesearch.${src_name}.gz" >"${adb_tmpdir}/tmp.load.safesearch.${src_name}"
				fi
			fi
			[ -s "${adb_tmpdir}/tmp.load.safesearch.${src_name}" ] &&
				safe_domains="$(f_chkdom google <"${adb_tmpdir}/tmp.load.safesearch.${src_name}")"
			;;
		"bing")
			safe_cname="strict.bing.com"
			safe_domains="www.bing.com"
			;;
		"brave")
			safe_cname="forcesafe.search.brave.com"
			safe_domains="search.brave.com"
			;;
		"duckduckgo")
			safe_cname="safe.duckduckgo.com"
			safe_domains="duckduckgo.com"
			;;
		"pixabay")
			safe_cname="safesearch.pixabay.com"
			safe_domains="pixabay.com"
			;;
		"yandex")
			safe_cname="familysearch.yandex.ru"
			safe_domains="ya.ru yandex.ru yandex.com yandex.com.tr yandex.ua yandex.by yandex.ee yandex.lt yandex.lv yandex.md yandex.uz yandex.tm yandex.tj yandex.az yandex.kz"
			;;
		"youtube")
			safe_cname="restrict.youtube.com"
			safe_domains="www.youtube.com m.youtube.com youtubei.googleapis.com youtube.googleapis.com www.youtube-nocookie.com"
			;;
		esac
		if [ -n "${safe_domains}" ] && [ -n "${safe_cname}" ]; then
			if [ "${use_cname}" = "0" ]; then
				safe_ips="$(f_nslookup_ips "${safe_cname}")"
			fi
			if [ -n "${safe_ips}" ] || [ "${use_cname}" = "1" ]; then
				printf '%s\n' ${safe_domains} >"${adb_tmpdir}/tmp.raw.safesearch.${src_name}"
				[ "${use_cname}" = "1" ] && array="${safe_cname}" || array="${safe_ips}"
			fi
		fi
		if [ -s "${adb_tmpdir}/tmp.raw.safesearch.${src_name}" ]; then
			: >"${file_name}"
			for item in ${array}; do
				if ! f_dnssafesearch "${item}" "${adb_tmpdir}/tmp.raw.safesearch.${src_name}" >>"${file_name}"; then
					: >"${file_name}"
					break
				fi
			done
			: >"${adb_tmpdir}/tmp.raw.safesearch.${src_name}"
			out_rc="0"
		fi
		;;
	"prepare")
		file_name="${src_tmpfile}"
		if [ "${src_rc}" = "0" ] && [ -s "${src_tmpload}" ]; then
			if [ "${adb_tld}" = "1" ]; then
				f_autochkdom <"${src_tmpload}" |
					"${adb_awkcmd}" 'BEGIN{FS="."}NF==2{print $2"."$1;next}NF==3{print $3"."$2"."$1;next}{for(f=NF;f>1;f--)printf "%s.",$f;print $1}' |
					"${adb_sortcmd}" ${adb_srtopts} -u >"${src_tmpfile}" 2>>"${adb_errorlog}"
			else
				f_autochkdom <"${src_tmpload}" |
					"${adb_sortcmd}" ${adb_srtopts} -u >"${src_tmpfile}" 2>>"${adb_errorlog}"
			fi
			out_rc="${?}"
			"${adb_rmcmd}" -f "${src_tmpload}"
			if [ "${out_rc}" = "0" ] && [ -s "${src_tmpfile}" ]; then
				f_list backup
			elif [ "${adb_action}" != "boot" ] && [ "${adb_action}" != "start" ]; then
				f_log "info" "preparation of '${src_name}' failed, rc: ${out_rc}"
				[ "${adb_action}" = "reload" ] && f_etag "${src_name}" "" "drop"
				f_list restore
				out_rc="${?}"
				: >"${src_tmpfile}"
			fi
		else
			f_log "info" "download of '${src_name}' failed, url: ${src_url}, rc: ${src_rc}"
			if [ "${adb_action}" != "boot" ] && [ "${adb_action}" != "start" ]; then
				[ "${adb_action}" = "reload" ] && f_etag "${src_name}" "" "drop"
				f_list restore
				out_rc="${?}"
			fi
		fi
		"${adb_rmcmd}" -f "${src_tmpload}"
		;;
	"backup")
		file_name="${src_tmpfile}"
		"${adb_rmcmd}" -f "${src_tmprmfile}"
		"${adb_gzipcmd}" -cf "${src_tmpfile}" >"${adb_backupdir}/adb_list.${src_name}.gz"
		out_rc="${?}"
		;;
	"restore")
		file_name="${src_tmpfile}"
		if [ -n "${src_name}" ] && [ -s "${adb_backupdir}/adb_list.${src_name}.gz" ]; then
			"${adb_zcatcmd}" "${adb_backupdir}/adb_list.${src_name}.gz" >"${src_tmpfile}"
			out_rc="${?}"
		else
			out_rc="4"
		fi
		;;
	"remove")
		"${adb_rmcmd}" "${adb_backupdir}/adb_list.${src_name}.gz" 2>>"${adb_errorlog}"
		out_rc="${?}"
		f_feedrm "${src_name}"
		;;
	"merge")
		src_name=""
		file_name="${adb_tmpdir}/${adb_dnsfile}"

		# remove stale backup files
		#
		files=""
		for file in ${adb_feed}; do
			files="${files} ! -name adb_list.${file}.gz"
		done
		if [ "${adb_safesearch}" = "1" ] && [ "${adb_dnssafesearch}" = "1" ]; then
			files="${files} ! -name safesearch.google.gz"
		fi
		"${adb_findcmd}" "${adb_backupdir}" -maxdepth 1 -type f -name '*.gz' ${files} -print0 2>>"${adb_errorlog}" | "${adb_xargscmd}" -0r "${adb_rmcmd}" -f

		# merge files
		#
		for file in "${adb_tmpfile}".*; do break; done
		if [ -e "${file}" ]; then
			"${adb_sortcmd}" --temporary-directory="${adb_tmpdir}" --compress-program=gzip --batch-size=64 -mu "${adb_tmpfile}".* 2>>"${adb_errorlog}" >"${file_name}"
			out_rc="${?}"
		else
			: >"${file_name}"
			out_rc="4"
		fi
		"${adb_rmcmd}" -f "${adb_tmpfile}".*
		;;
	"final")
		src_name=""
		file_name="${adb_finaldir}/${adb_dnsfile}"
		local cand_file="${adb_tmpdir}/${adb_dnsfile}.cand"
		if [ -s "${adb_tmpdir}/tmp.add.allowlist" ]; then
			if [ "${adb_dns}" = "dnsmasq" ] && [ -s "${adb_tmpdir}/${adb_dnsfile}" ]; then
				"${adb_awkcmd}" '
					NR == FNR { blocked[$0] = 1; next }
					{
						n = split($0, p, "/")
						d = p[2]
						keep = 0
						while (d != "") {
							if (d in blocked) { keep = 1; break }
							dot = index(d, ".")
							if (dot == 0) break
							d = substr(d, dot + 1)
						}
						if (keep) print $0
					}
				' "${adb_tmpdir}/${adb_dnsfile}" "${adb_tmpdir}/tmp.add.allowlist" |
					"${adb_sortcmd}" ${adb_srtopts} -u >"${adb_tmpdir}/tmp.add.allowlist.flt"
				"${adb_mvcmd}" -f "${adb_tmpdir}/tmp.add.allowlist.flt" "${adb_tmpdir}/tmp.add.allowlist"
			elif [ "${adb_dns}" = "dnsmasq" ]; then
				: >"${adb_tmpdir}/tmp.add.allowlist"
			else
				"${adb_sortcmd}" ${adb_srtopts} -u "${adb_tmpdir}/tmp.add.allowlist" -o "${adb_tmpdir}/tmp.add.allowlist"
			fi
		fi
		{
			[ -n "${adb_dnsheader}" ] && printf '%b' "${adb_dnsheader}"
			[ -s "${adb_tmpdir}/tmp.add.allowlist" ] && "${adb_catcmd}" "${adb_tmpdir}/tmp.add.allowlist"
			[ "${adb_safesearch}" = "1" ] && "${adb_catcmd}" "${adb_tmpdir}/tmp.safesearch."* 2>>"${adb_errorlog}"
			if [ "${adb_dnsdeny}" = "1" ]; then
				f_dnsdeny "${adb_tmpdir}/${adb_dnsfile}"
			else
				"${adb_catcmd}" "${adb_tmpdir}/${adb_dnsfile}"
			fi
		} >"${cand_file}"
		"${adb_rmcmd}" -f "${adb_tmpdir}/${adb_dnsfile}"
		if f_dnsvalidate "${cand_file}"; then
			"${adb_mvcmd}" -f "${cand_file}" "${file_name}"
			if [ "${adb_dnsshift}" = "1" ]; then
				[ ! -L "${adb_dnsdir}/${adb_dnsfile}" ] && "${adb_lncmd}" -fs "${file_name}" "${adb_dnsdir}/${adb_dnsfile}"
			else
				[ -L "${adb_dnsdir}/${adb_dnsfile}" ] && "${adb_rmcmd}" -f "${adb_dnsdir}/${adb_dnsfile}"
				[ -s "${adb_backupdir}/${adb_dnsfile}" ] && "${adb_rmcmd}" -f "${adb_backupdir}/${adb_dnsfile}"
			fi
			out_rc="0"
		else
			"${adb_rmcmd}" -f "${cand_file}"
			[ ! -f "${file_name}" ] && printf '%b' "${adb_dnsheader}" >"${file_name}"
			adb_validate_failed="1"
			out_rc="4"
		fi
		;;
	esac
	{ [ "${mode}" = "final" ] || [ "${adb_debug}" = "1" ]; } && f_count "${mode}" "${file_name}"
	out_rc="${out_rc:-"${in_rc}"}"

	f_log "debug" "f_list   ::: name: ${src_name:-"-"}, mode: ${mode}, cnt: ${adb_cnt}, in_rc: ${in_rc}, out_rc: ${out_rc}"
	return "${out_rc}"
}

# top level domain compression
#
f_tld() {
	local cnt_tld source="${1}" temp_tld="${1}.tld" allow="${adb_tmpdir}/tmp.rem.allowlist"

	# single pass over the reversed, sorted input:
	# drop subdomains of already kept domains, unreverse the rest and drop allowlisted (sub-) domains
	# a stack of kept parents is needed, as siblings like 'com.foo-bar' sort between 'com.foo' and 'com.foo.sub'
	#
	if "${adb_awkcmd}" -v allow="${allow}" '
		BEGIN { FS = "."; while ((getline line <allow) > 0) del[line] }
		NF < 2 { next }
		{
			while (sp > 0 && index($0, stk[sp]) != 1) sp--
			if (sp > 0 && index($0, stk[sp] ".") == 1) next
			stk[++sp] = $0
			dom = $1
			if (dom in del) next
			for (i = 2; i <= NF; i++) {
				dom = $i "." dom
				if (dom in del) next
			}
			print dom
		}
	' "${source}" >"${temp_tld}"; then
		"${adb_mvcmd}" -f "${temp_tld}" "${source}"
		[ "${adb_debug}" = "1" ] && cnt_tld="$(f_count tld "${source}" "var")"
	else
		"${adb_rmcmd}" -f "${temp_tld}"
	fi

	f_log "debug" "f_tld    ::: name: -, cnt: ${adb_cnt:-"-"}, cnt_tld: ${cnt_tld:-"-"}"
}

# suspend/resume adblock processing
#
f_switch() {
	local status switch rc="0" mode="${1}"

	json_init
	json_load_file "${adb_rtfile}" >/dev/null 2>&1
	json_get_var status "adblock_status"
	f_env

	# suspend adblock processing
	#
	if [ "${status}" = "enabled" ] && [ "${mode}" = "suspend" ]; then

		# suspend via external DNS bridge
		#
		if { [ -n "${adb_bridgednsv4}" ] || [ -n "${adb_bridgednsv6}" ]; } && [ "${adb_nftbridge}" = "1" ]; then
			if "${adb_nftcmd}" list chain inet adblock dns-bridge >/dev/null 2>&1; then
				if [ -n "${adb_bridgednsv4}" ]; then
					"${adb_nftcmd}" add rule inet adblock dns-bridge meta nfproto ipv4 meta l4proto { udp, tcp } th dport 53 counter dnat to ${adb_bridgednsv4}:53 2>>"${adb_errorlog}"
					rc="${?}"
				fi
				if [ -n "${adb_bridgednsv6}" ]; then
					"${adb_nftcmd}" add rule inet adblock dns-bridge meta nfproto ipv6 meta l4proto { udp, tcp } th dport 53 counter dnat to [${adb_bridgednsv6}]:53 2>>"${adb_errorlog}"
					rc="$((rc + $?))"
				fi
				[ "${rc}" = "0" ] && switch="nft"
			fi

		# suspend via local DNS
		#
		else
			if [ "${adb_dnsshift}" = "0" ] && [ -f "${adb_finaldir}/${adb_dnsfile}" ]; then
				"${adb_mvcmd}" -f "${adb_finaldir}/${adb_dnsfile}" "${adb_backupdir}/${adb_dnsfile}"
				printf '%b' "${adb_dnsheader}" >"${adb_finaldir}/${adb_dnsfile}"
				switch="dns"
			elif [ "${adb_dnsshift}" = "1" ] && [ -L "${adb_dnsdir}/${adb_dnsfile}" ]; then
				"${adb_rmcmd}" -f "${adb_dnsdir}/${adb_dnsfile}"
				printf '%b' "${adb_dnsheader}" >"${adb_dnsdir}/${adb_dnsfile}"
				switch="dns"
			fi
		fi

	# resume adblock processing
	#
	elif [ "${status}" = "paused" ] && [ "${mode}" = "resume" ]; then
		if [ "${adb_dns}" != "raw" ] && [ "${adb_minmem:-0}" -gt "0" ]; then
			local cur_mem="$(f_mem)"
			if [ "${cur_mem:-0}" -lt "${adb_minmem}" ]; then
				f_log "info" "available memory (${cur_mem} MB) below protection threshold (${adb_minmem} MB), skipping blocklist load to prevent OOM"
				f_jsnup "paused"
				f_rmtemp
				return 0
			fi
		fi

		# resume via external DNS bridge
		#
		if [ "${adb_nftbridge}" = "1" ] && "${adb_nftcmd}" list chain inet adblock dns-bridge >/dev/null 2>&1; then
			if "${adb_nftcmd}" flush chain inet adblock dns-bridge 2>>"${adb_errorlog}"; then
				switch="nft"
			fi

		# resume via local DNS
		#
		else
			if [ "${adb_dnsshift}" = "0" ] && [ -f "${adb_backupdir}/${adb_dnsfile}" ]; then
				"${adb_mvcmd}" -f "${adb_backupdir}/${adb_dnsfile}" "${adb_finaldir}/${adb_dnsfile}"
				switch="dns"
			elif [ "${adb_dnsshift}" = "1" ] && [ ! -L "${adb_dnsdir}/${adb_dnsfile}" ]; then
				"${adb_lncmd}" -fs "${adb_finaldir}/${adb_dnsfile}" "${adb_dnsdir}/${adb_dnsfile}"
				switch="dns"
			fi
		fi
	fi

	# update runtime information and log action
	#
	if [ "${switch}" = "nft" ]; then
		f_jsnup "${mode}"
		f_log "info" "${mode} adblock service via external DNS bridge"
	elif [ "${switch}" = "dns" ]; then
		f_dnsup
		f_jsnup "${mode}"
		f_log "info" "${mode} adblock service via local DNS"
	else
		f_jsnup "${status}"
	fi
	f_rmtemp
}

# search blocklist for certain (sub-)domains
#
f_search() {
	local rc cnt res search result result_tmp result_flag result_tc backup_tmp prefix suffix field search_start search_end search_timeout="90" domain="${1}" tld query

	# prepare result files
	#
	result="${adb_rundir}/adblock.search"
	result_tmp="${adb_rundir}/adblock.search.tmp"
	result_flag="${adb_rundir}/adblock.search.flag"

	# input validation
	#
	case "${domain}" in
	"" | *[!a-zA-Z0-9.-]* | -* | *- | *..* | *.)
		printf '%s\n' "::: invalid input, please submit a single (sub-)domain :::"
		printf '%s\n' "::: invalid input, please submit a single (sub-)domain :::" >"${result}"
		return
		;;
	esac

	# length validation for domain part, max. 253 characters according to RFC 1035
	#
	case "${#domain}" in
	[0-9] | [1-9][0-9] | 1[0-9][0-9] | 2[0-4][0-9] | 25[0-3]) ;;

	*)
		printf '%s\n' "::: invalid input, domain exceeds 253 characters :::"
		printf '%s\n' "::: invalid input, domain exceeds 253 characters :::" >"${result}"
		return
		;;
	esac

	# the blocklists and backups are lowercase
	#
	domain="$(printf '%s' "${domain}" | "${adb_awkcmd}" '{print tolower($0)}')"
	query="${domain}"
	tld="${domain#*.}"

	# search blocklist
	#
	case "${adb_dns}" in
	"unbound")
		prefix='local-zone: .*["\.]'
		suffix='" always_nxdomain'
		field="3"
		;;
	"named")
		prefix=""
		suffix=' CNAME \.'
		field="1"
		;;
	"kresd")
		prefix=""
		suffix=' CNAME \.'
		field="1"
		;;
	"smartdns")
		prefix='address .*.*[\/\.]'
		suffix='\/#'
		field="3"
		;;
	"raw")
		prefix=""
		suffix=""
		field="1"
		;;
	esac

	# initialize result_tmp and start search
	#
	: >"${result_tmp}"
	read -r search_start _ <"/proc/uptime"
	search_start="${search_start%.*}"

	# search recursively for max. 3 domain and its parent domains until tld is reached
	#
	while :; do
		search="${domain//./\\.}"
		if [ "${adb_dns}" = "dnsmasq" ]; then
			res="$("${adb_awkcmd}" -F '/' -v s="${domain}" '
				$1 == "local=" && $NF == "" && index($0, s "/") {
					for (f = 2; f < NF; f++) {
						if ($f == s || (length($f) > length(s) && substr($f, length($f) - length(s)) == "." s)) {
							i++
							if (i <= 3) {
								printf "  + %s\n", $f
							} else {
								printf "  + %s\n", "[...]"
								exit
							}
						}
					}
				}
			' "${adb_finaldir}/${adb_dnsfile}")"
		else
			res="$("${adb_awkcmd}" -F '/|\"|\t| ' "/^(${prefix}${search}${suffix})$/{i++;if(i<=3){printf \"  + %s\n\",\$${field}}else if(i==4){printf \"  + %s\n\",\"[...]\";exit}}" "${adb_finaldir}/${adb_dnsfile}")"
		fi
		printf '%s\n%s\n%s\n' ":::" "::: domain '${domain}' in active blocklist" ":::" >>"${result_tmp}"
		printf '%s\n\n' "${res:-"  - no match"}" >>"${result_tmp}"
		[ "${domain}" = "${tld}" ] && break
		domain="${tld}"
		tld="${domain#*.}"
	done

	# search exactly for the given domain in backup files and local block-/allowlist
	#
	if [ -d "${adb_backupdir}" ]; then
		search="${query//./\\.}"
		printf '%s\n%s\n%s\n' ":::" "::: domain '${query}' in backups and in local block-/allowlist" ":::" >>"${result_tmp}"
		"${adb_rmcmd}" -f "${result_flag}" "${adb_rundir}"/adblock.search.frag.*
		result_tc=""
		cnt="1"
		for file in "${adb_backupdir}/adb_list".*.gz "${adb_blocklist}" "${adb_allowlist}"; do
			read -r search_end _ </proc/uptime
			if [ "$((${search_end%.*} - search_start))" -gt "${search_timeout}" ]; then
				result_tc="1"
				break
			fi

			# parallel search in backup files and local block-/allowlist,
			# exit as soon as a match is found or after 3 matches per file, if more matches are found print truncated result and stop searching further files
			(
				backup_tmp="${adb_rundir}/adblock.search.frag.$$.${cnt}"
				suffix="${file##*.}"
				if [ "${suffix}" = "gz" ]; then
					if [ "${adb_tld}" = "1" ]; then
						"${adb_zcatcmd}" "${file}" 2>>"${adb_errorlog}" |
							"${adb_awkcmd}" 'BEGIN{FS="."}NF==2{print $2"."$1;next}NF==3{print $3"."$2"."$1;next}{for(f=NF;f>1;f--)printf "%s.",$f;print $1}' |
							"${adb_awkcmd}" -v f="${file##*/}" "BEGIN{rc=1};/^($search|.*\\.${search})\$/{i++;if(i<=3){printf \"  + %-30s%s\n\",f,\$1;rc=0}else if(i==4){printf \"  + %-30s%s\n\",f,\"[...]\"}};END{exit rc}" >"${backup_tmp}"
					else
						"${adb_zcatcmd}" "${file}" 2>>"${adb_errorlog}" |
							"${adb_awkcmd}" -v f="${file##*/}" "BEGIN{rc=1};/^($search|.*\\.${search})\$/{i++;if(i<=3){printf \"  + %-30s%s\n\",f,\$1;rc=0}else if(i==4){printf \"  + %-30s%s\n\",f,\"[...]\"}};END{exit rc}" >"${backup_tmp}"
					fi
					rc="${?}"
				else
					"${adb_awkcmd}" -v f="${file##*/}" "BEGIN{rc=1};/^($search|.*\\.${search})\$/{i++;if(i<=3){printf \"  + %-30s%s\n\",f,\$1;rc=0}else if(i==4){printf \"  + %-30s%s\n\",f,\"[...]\"}};END{exit rc}" "${file}" >"${backup_tmp}"
					rc="${?}"
				fi
				if [ "${rc}" = "0" ]; then
					: >"${result_flag}"
					"${adb_catcmd}" "${backup_tmp}" >>"${result_tmp}"
				fi
				"${adb_rmcmd}" -f "${backup_tmp}"
			) &
			[ "${cnt}" -ge "${adb_cores}" ] && wait -n
			cnt="$((cnt + 1))"
		done
		wait

		# if result_tc is set, it means that the search was stopped due to timeout and the result is truncated
		#
		if [ -n "${result_tc}" ]; then
			printf '%s\n\n' "  - [...]" >>"${result_tmp}"
		elif [ ! -f "${result_flag}" ]; then
			printf '%s\n\n' "  - no match" >>"${result_tmp}"
		fi
	fi
	"${adb_mvcmd}" -f "${result_tmp}" "${result}"
	"${adb_catcmd}" "${result}" 2>>"${adb_errorlog}"
}

# update runtime information
#
f_jsnup() {
	local s_shift s_cnshort s_cron s_unfiltered s_filtered s_remote s_bridge s_force s_flush s_tld s_search s_report s_mail
	local s_jail s_debug pid pids object feeds end_time runtime backup_cnt dns dns_ver free_mem status="${1:-"enabled"}"
	local vm_mem dns_mem="0" duration jail="0" nft_unfiltered="0" nft_filtered="0" nft_remote="0" nft_bridge="0" nft_force="0"

	# get DNS memory usage and version
	#
	if adb_dnspid="$("${adb_ubuscmd}" -S call service list 2>>"${adb_errorlog}" |
		"${adb_jsoncmd}" -l1 -e "@[\"${adb_dns}\"].instances.*.pid")" && [ -n "${adb_dnspid}" ]; then
		pids="$("${adb_pgrepcmd}" -P "${adb_dnspid}" 2>>"${adb_errorlog}")"
		for pid in ${adb_dnspid} ${pids}; do
			vm_mem="$("${adb_awkcmd}" '/^VmRSS/{printf "%d", $2}' "/proc/${pid}/status" 2>>"${adb_errorlog}")"
			dns_mem="$((dns_mem + ${vm_mem:-0}))"
		done
		case "${adb_dns}" in
		"kresd")
			dns="knot-resolver"
			;;
		"named")
			dns="bind-server"
			;;
		"unbound")
			dns="unbound-daemon"
			;;
		"dnsmasq")
			dns='dnsmasq", "dnsmasq-full", "dnsmasq-dhcpv6'
			;;
		esac
		dns_ver="$(printf '%s' "${adb_packages}" | "${adb_jsoncmd}" -ql1 -e "@.packages[\"${dns:-"${adb_dns}"}\"]")"
		if [ -z "${dns_ver}" ] && command -v "${adb_dns}" >/dev/null 2>&1; then
			dns_ver="$("${adb_dns}" -v 2>/dev/null | "${adb_awkcmd}" 'NR==1{for(i=1;i<=NF;i++)if($i~/^[0-9]+\.[0-9]+/){print $i;exit}}')"
		fi
		dns_mem="$("${adb_awkcmd}" -v mem="${dns_mem}" 'BEGIN{printf "%.2f", mem/1024}' 2>>"${adb_errorlog}")"
	fi
	free_mem="$(f_mem float)"

	# check for custom feed and nft rules
	#
	if [ "${adb_nftforce}" = "1" ] && [ -n "${adb_nftdevforce}" ] && [ -n "${adb_nftportforce}" ]; then
		nft_force="1"
	fi
	if [ "${adb_nftallow}" = "1" ] &&
		{ [ -n "${adb_nftmacallow}" ] || [ -n "${adb_nftdevallow}" ]; } &&
		{ [ -n "${adb_allowdnsv4}" ] || [ -n "${adb_allowdnsv6}" ]; }; then
		nft_unfiltered="1"
	fi
	if [ "${adb_nftblock}" = "1" ] &&
		{ [ -n "${adb_nftmacblock}" ] || [ -n "${adb_nftdevblock}" ]; } &&
		{ [ -n "${adb_blockdnsv4}" ] || [ -n "${adb_blockdnsv6}" ]; }; then
		nft_filtered="1"
	fi
	if [ "${adb_nftremote}" = "1" ] && [ -n "${adb_nftmacremote}" ] &&
		{ [ -n "${adb_remotednsv4}" ] || [ -n "${adb_remotednsv6}" ]; }; then
		nft_remote="1"
	fi
	if [ "${adb_nftbridge}" = "1" ] &&
		{ [ -n "${adb_bridgednsv4}" ] || [ -n "${adb_bridgednsv6}" ]; }; then
		nft_bridge="1"
	fi

	# update runtime information based on status
	#
	case "${status}" in
	"enabled")
		if [ -n "${adb_starttime}" ]; then
			read -r end_time _ <"/proc/uptime"
			end_time="${end_time%.*}"
			duration="$(((end_time - adb_starttime) / 60))m $(((end_time - adb_starttime) % 60))s"
		fi
		runtime="mode: ${adb_action}, date / time: $(date "+%Y-%m-%d %H:%M:%S"), duration: ${duration:-"-"}, memory: ${free_mem:-0} MB available"
		;;
	"resume")
		status="enabled"
		;;
	"suspend")
		adb_cnt="0"
		status="paused"
		;;
	*)
		adb_cnt="0"
		;;
	esac

	# update runtime file and send mail if enabled
	#
	json_init
	if json_load_file "${adb_rtfile}" >/dev/null 2>&1; then
		json_get_var backup_cnt "backup_cnt"
		[ "${1}" = "resume" ] && adb_cnt="${backup_cnt:-"0"}"
		[ -z "${adb_cnt}" ] && json_get_var adb_cnt "blocked_domains"
		[ "${status}" = "enabled" ] && backup_cnt="${adb_cnt}"
		[ -z "${runtime}" ] && json_get_var runtime "last_run"
		if [ "${status}" = "enabled" ]; then
			if [ "${adb_jail}" = "1" ] && [ -n "${adb_dnsstop}" ]; then
				jail="1"
				adb_cnt="0"
				feeds="restrictive jail (allowlist-only)"
			else
				feeds="$(printf '%s\n' ${adb_feed} | "${adb_sortcmd}" -u | "${adb_xargscmd}")"
			fi
		fi
	fi

	# map flag values to status characters
	#
	case "${adb_dnsshift}" in "1") s_shift="✔" ;; *) s_shift="✘" ;; esac
	case "${adb_block_cnshort}" in "1") s_cnshort="✔" ;; *) s_cnshort="✘" ;; esac
	case "${adb_cron_mode}" in "1") s_cron="✔" ;; *) s_cron="✘" ;; esac
	case "${nft_unfiltered}" in "1") s_unfiltered="✔" ;; *) s_unfiltered="✘" ;; esac
	case "${nft_filtered}" in "1") s_filtered="✔" ;; *) s_filtered="✘" ;; esac
	case "${nft_remote}" in "1") s_remote="✔" ;; *) s_remote="✘" ;; esac
	case "${nft_bridge}" in "1") s_bridge="✔" ;; *) s_bridge="✘" ;; esac
	case "${nft_force}" in "1") s_force="✔" ;; *) s_force="✘" ;; esac
	case "${adb_dnsflush}" in "1") s_flush="✔" ;; *) s_flush="✘" ;; esac
	case "${adb_tld}" in "1") s_tld="✔" ;; *) s_tld="✘" ;; esac
	case "${adb_safesearch}" in "1") s_search="✔" ;; *) s_search="✘" ;; esac
	case "${adb_report}" in "1") s_report="✔" ;; *) s_report="✘" ;; esac
	case "${adb_mail}" in "1") s_mail="✔" ;; *) s_mail="✘" ;; esac
	case "${jail}" in "1") s_jail="✔" ;; *) s_jail="✘" ;; esac
	case "${adb_debug}" in "1") s_debug="✔" ;; *) s_debug="✘" ;; esac

	# update runtime file
	#
	printf '%s\n' "{}" >"${adb_rtfile}"
	json_init
	json_load_file "${adb_rtfile}" >/dev/null 2>&1
	json_add_string "adblock_status" "${status}"
	json_add_string "frontend_ver" "${adb_fver}"
	json_add_string "backend_ver" "${adb_bver}"
	json_add_string "blocked_domains" "${adb_cnt:-"0"}"
	json_add_string "backup_cnt" "${backup_cnt:-"0"}"
	json_add_array "active_feeds"
	for object in ${feeds:-"-"}; do
		json_add_string "${object}" "${object}"
	done
	json_close_array
	json_add_string "dns_backend" "${adb_dns:-"-"} (${dns_ver:-"-"}), ${adb_finaldir:-"-"}, ${dns_mem:-"0"} MB"
	json_add_string "run_ifaces" "trigger: ${adb_trigger:-"-"}, report: ${adb_repiface:-"-"}"
	json_add_string "run_information" "base: ${adb_basedir}, dns: ${adb_dnsdir}, backup: ${adb_backupdir}, report: ${adb_reportdir}, error: ${adb_errorlog}"
	json_add_string "run_flags" "shift: ${s_shift}, cnshort: ${s_cnshort}, cron: ${s_cron}, ext. DNS (std/prot/remote/bridge): ${s_unfiltered}/${s_filtered}/${s_remote}/${s_bridge}, force: ${s_force}, flush: ${s_flush}, tld: ${s_tld}, search: ${s_search}, report: ${s_report}, mail: ${s_mail}, jail: ${s_jail}, debug: ${s_debug}"
	json_add_string "last_run" "${runtime:-"-"}"
	json_add_string "system_info" "cores: ${adb_cores}, fetch: ${adb_fetchcmd##*/}, ${adb_sysver}"
	json_dump >"${adb_rtfile}"

	if [ "${adb_mail}" = "1" ] && [ -x "${adb_mailservice}" ] && [ "${status}" = "enabled" ] && [ "${adb_action}" != "resume" ]; then
		"${adb_mailservice}" >/dev/null 2>&1
	fi
}

# write to syslog
#
f_log() {
	local class="${1}" log_msg="${2}"

	if [ -n "${log_msg}" ] && { [ "${class}" != "debug" ] || [ "${adb_debug}" = "1" ]; }; then
		if [ -x "${adb_loggercmd}" ]; then
			"${adb_loggercmd}" -p "${class}" -t "adblock-${adb_bver:-"n/a"}[${$}]" "${log_msg::512}"
		else
			printf '%s %s %s\n' "${class}" "adblock-${adb_bver:-"n/a"}[${$}]" "${log_msg::512}" >&2
		fi
		if [ "${class}" = "err" ] || [ "${class}" = "emerg" ]; then
			[ "${adb_action}" != "mail" ] && f_rmdns
			[ -s "${adb_rtfile}" ] && f_jsnup "error"
			exit 1
		fi
	fi
}

# main function for blocklist processing
#
f_main() {
	local src_name src_domain src_url src_rc entry cnt
	local src_tmpload src_tmprmfile src_tmpfile rm_file seen_domains feed_restore map_domain
	local need_net="0" probe_host="" boot_expected="0" boot_missing="0" jail_cand=""
	adb_validate_failed="0"

	# low-memory circuit breaker before downloading or merging blocklists
	#
	if [ "${adb_dns}" != "raw" ] && [ "${adb_minmem:-0}" -gt "0" ]; then
		local cur_mem="$(f_mem)"
		if [ "${cur_mem:-0}" -lt "${adb_minmem}" ]; then
			printf '%b' "${adb_dnsheader}" >"${adb_finaldir}/${adb_dnsfile}"
			f_dnsup >/dev/null 2>&1 || true
			adb_cnt="0"
			f_jsnup "error"
			f_log "info" "available memory (${cur_mem} MB) below protection threshold (${adb_minmem} MB), skipping blocklist load to prevent OOM"
			f_rmtemp
			return 0
		fi
	fi

	# allow- and blocklist preparation
	#
	for entry in ${adb_locallist}; do
		f_list "${entry}" "${entry}"
	done

	# jail mode preparation
	#
	if [ "${adb_jail}" = "1" ] && [ -n "${adb_dnsstop}" ]; then
		jail_cand="${adb_tmpdir}/${adb_dnsfile}.cand"
		if [ -s "${adb_tmpdir}/${adb_dnsfile}" ]; then
			"${adb_mvcmd}" -f "${adb_tmpdir}/${adb_dnsfile}" "${jail_cand}"
		else
			f_log "info" "jail mode active without allowlist, blocking all queries"
			{
				printf '%b' "${adb_dnsheader}"
				printf '%b\n' "${adb_dnsstop}"
			} >"${jail_cand}"
		fi
		if f_dnsvalidate "${jail_cand}"; then
			"${adb_mvcmd}" -f "${jail_cand}" "${adb_finaldir}/${adb_dnsfile}"
		else
			"${adb_rmcmd}" -f "${jail_cand}"
			printf '%b' "${adb_dnsheader}" >"${adb_finaldir}/${adb_dnsfile}"
		fi
		chown "${adb_dnsuser}" "${adb_finaldir}/${adb_dnsfile}" 2>>"${adb_errorlog}"
		if [ "${adb_dnsshift}" = "1" ] && [ ! -L "${adb_dnsdir}/${adb_dnsfile}" ]; then
			"${adb_lncmd}" -fs "${adb_finaldir}/${adb_dnsfile}" "${adb_dnsdir}/${adb_dnsfile}"
		elif [ "${adb_dnsshift}" = "0" ] && [ -s "${adb_backupdir}/${adb_dnsfile}" ]; then
			"${adb_rmcmd}" -f "${adb_backupdir}/${adb_dnsfile}"
		fi
		if f_dnsup; then
			if [ "${adb_action}" != "resume" ]; then
				f_jsnup "enabled"
			fi
			f_log "info" "restrictive jail mode enabled successfully (${adb_sysver})"
		else
			f_dnsrollback
		fi
		f_rmtemp
		return
	fi

	# during boot, wait lightly for upstream network if any active remote feed / safesearch lacks cached backup
	#
	if [ "${adb_action}" = "boot" ]; then
		for src_name in ${adb_feed}; do
			src_url=""
			config_get src_url "${src_name}" "url"
			case "${src_url}" in
			http://* | https://*)
				if [ ! -s "${adb_backupdir}/adb_list.${src_name}.gz" ]; then
					need_net="1"
					[ -z "${probe_host}" ] && probe_host="$(f_urlhost "${src_url}")"
				fi
				;;
			esac
		done
		if [ "${adb_safesearch}" = "1" ] && [ "${adb_dnssafesearch}" = "1" ] && [ ! -s "${adb_backupdir}/safesearch.google.gz" ]; then
			need_net="1"
			[ -z "${probe_host}" ] && probe_host="www.google.com"
		fi
		[ "${need_net}" = "1" ] && f_netwait "${probe_host}"
	fi

	# safe search preparation
	#
	if [ "${adb_safesearch}" = "1" ] && [ "${adb_dnssafesearch}" = "1" ]; then
		[ -z "${adb_safesearchlist}" ] && adb_safesearchlist="google bing brave duckduckgo pixabay yandex youtube"
		cnt="1"
		for entry in ${adb_safesearchlist}; do
			(
				f_list safesearch "${entry}"
			) &
			[ "${cnt}" -ge "${adb_cores}" ] && wait -n
			cnt="$((cnt + 1))"
		done
		wait
	fi

	# add map service domain to allowlist if map is enabled
	#
	if [ "${adb_map}" = "1" ] && [ "${adb_dnsallow}" = "1" ] && [ -n "${adb_geourl}" ]; then
		map_domain="$(f_urlhost "${adb_geourl}")"
		if [ -n "${map_domain}" ]; then
			printf '%s\n' "${map_domain}" | f_dnsallow >>"${adb_tmpdir}/tmp.add.allowlist"
			printf '%s\n' "${map_domain}" >>"${adb_tmpdir}/tmp.rem.allowlist"
		fi
	fi

	# main loop
	#
	cnt="1"
	seen_domains="${map_domain}"

	# determine if feed restore should be attempted based on action
	#
	case "${adb_action}" in
	"boot" | "start" | "restart" | "resume")
		feed_restore="1"
		;;
	*)
		feed_restore="0"
		;;
	esac

	# loop through selected UCI feed sections and process them with automatic rule format recognition
	#
	for src_name in ${adb_feed}; do
		src_url=""
		config_get src_url "${src_name}" "url"
		if [ -z "${src_url}" ]; then
			f_feedrm "${src_name}"
			continue
		fi
		src_tmpload="${adb_tmpload}.${src_name}.load"
		src_tmprmfile="${adb_tmpload}.${src_name}.remove"
		src_tmpfile="${adb_tmpfile}.${src_name}"
		src_rc=4

		case "${src_url}" in
		http://* | https://*) ;;
		*)
			f_list remove
			continue
			;;
		esac

		# add domains of active feed URLs to the allowlist
		#
		src_domain="$(f_urlhost "${src_url}")"
		if [ -n "${src_domain}" ] && [ "${adb_dnsallow}" = "1" ]; then
			case " ${seen_domains} " in
			*" ${src_domain} "*) ;;
			*)
				seen_domains="${seen_domains} ${src_domain}"
				printf '%s\n' "${src_domain}" | f_dnsallow >>"${adb_tmpdir}/tmp.add.allowlist"
				printf '%s\n' "${src_domain}" >>"${adb_tmpdir}/tmp.rem.allowlist"
				;;
			esac
		fi

		boot_expected="1"
		(
			if [ "${feed_restore}" = "1" ]; then
				if f_list restore && [ -s "${src_tmpfile}" ]; then
					exit 0
				fi
			fi
			if [ -n "${adb_etagparm}" ] && [ "${adb_action}" = "reload" ]; then
				if f_etag "${src_name}" "${src_url}"; then
					if f_list restore && [ -s "${src_tmpfile}" ]; then
						exit 0
					fi
				fi
			fi
			f_download "${src_tmpload}" "${src_url}"
			src_rc="${?}"
			f_list prepare
		) &
		[ "${cnt}" -ge "${adb_cores}" ] && wait -n
		cnt="$((cnt + 1))"
	done
	wait

	# check if any active remote feed failed during boot (e.g. slow optical modem cold-boot)
	#
	if [ "${adb_action}" = "boot" ] && [ "${boot_expected}" = "1" ]; then
		for src_name in ${adb_feed}; do
			src_url=""
			config_get src_url "${src_name}" "url"
			case "${src_url}" in
			http://* | https://*)
				if [ ! -s "${adb_tmpfile}.${src_name}" ] && [ ! -s "${adb_backupdir}/adb_list.${src_name}.gz" ]; then
					boot_missing="1"
					break
				fi
				;;
			esac
		done
	fi

	# prune feeds that failed restore inside the background subshells
	#
	for rm_file in "${adb_tmpload}".*.remove; do
		[ -f "${rm_file}" ] || continue
		while read -r entry; do
			f_feedrm "${entry}"
		done <"${rm_file}"
	done

	# drop orphaned etag entries for feeds no longer in the active feed list
	#
	[ "${adb_action}" = "reload" ] && f_etag "${adb_feed}" "" "sweep"

	# tld compression and dns restart
	#
	if f_list merge && [ -s "${adb_tmpdir}/${adb_dnsfile}" ]; then
		[ "${adb_tld}" = "1" ] && f_tld "${adb_tmpdir}/${adb_dnsfile}"
		f_memcap "${adb_tmpdir}/${adb_dnsfile}"
		f_list final
	else
		printf '%b' "${adb_dnsheader}" >"${adb_finaldir}/${adb_dnsfile}"
		f_log "info" "no merge input, only header written to ${adb_finaldir}/${adb_dnsfile}"
	fi
	chown "${adb_dnsuser}" "${adb_finaldir}/${adb_dnsfile}" 2>>"${adb_errorlog}"
	if f_dnsup; then
		if [ "${adb_validate_failed}" = "1" ]; then
			f_jsnup "error"
		else
			f_log "info" "blocklist with overall ${adb_cnt} blocked domains loaded successfully (${adb_sysver})"
			[ "${adb_action}" != "resume" ] && f_jsnup "enabled"
		fi
	else
		f_dnsrollback
	fi
	f_rmtemp

	# schedule a single delayed background reload if boot feeds were unreachable (e.g. optical modem PON sync)
	#
	if [ "${adb_action}" = "boot" ] && [ "${boot_missing}" = "1" ] && [ ! -f "${adb_rundir}/adblock.boot_retry" ]; then
		: >"${adb_rundir}/adblock.boot_retry"
		f_log "info" "some remote feeds were unreachable during boot, scheduling one delayed retry in 60s"
		( sleep "${adb_boot_retry_delay:-60}"; /etc/init.d/adblock reload >/dev/null 2>&1 ) &
	fi
}

# geoip lookup for the map, only a valid json object with a successful lookup is passed through
#
f_geo() {
	local geo feed="${1}" query="${2}"

	geo="$("${adb_fetchcmd}" ${adb_geoparm} "${adb_geourl}/${query}" 2>>"${adb_errorlog}")"
	if [ "$(printf '%s' "${geo}" | "${adb_jsoncmd}" -ql1 -e '@.status' 2>>"${adb_errorlog}")" = "success" ]; then
		printf ',{"%s": %s}\n' "${feed}" "${geo}"
	fi
}

# trace dns queries via tcpdump and prepare a report
#
f_report() {
	local report_raw report_txt content status total start end start_date start_time end_date end_time blocked percent top_list top array item index value key key_list
	local domain rc map_seen ip request requests iface_v4 iface_v6 ip_v4 ip_v6 map_jsn cnt report_srt report_jsn top_tmpclients top_tmpdomains top_tmpblocked
	local file jsn eflag imm_flag="" need_build="0" fsize resolve="-nn" action="${1}" top_count="${2:-"10"}" res_count="${3:-"50"}" search="${4:-"+"}"

	mkdir -p "${adb_reportdir}" 2>/dev/null
	report_raw="${adb_reportdir}/adb_report.raw"
	report_srt="${adb_reportdir}/adb_report.srt"
	report_jsn="${adb_reportdir}/adb_report.jsn"
	report_txt="${adb_reportdir}/adb_mailreport.txt"
	top_tmpclients="${adb_reportdir}/top_clients.tmp"
	top_tmpdomains="${adb_reportdir}/top_domains.tmp"
	top_tmpblocked="${adb_reportdir}/top_blocked.tmp"
	map_jsn="${adb_reportdir}/adb_map.jsn"

	if [ "${action}" != "json" ]; then
		need_build="1"
	else
		for file in "${adb_reportdir}/adb_report.pcap"*; do
			[ -f "${file}" ] || continue
			fsize="$(wc -c <"${file}" 2>/dev/null)"
			if [ "${fsize:-0}" -gt 24 ] && { [ ! -s "${report_jsn}" ] || [ "${file}" -nt "${report_jsn}" ]; }; then
				need_build="1"
				break
			fi
		done
	fi

	# build report from captured pcap chunks
	#
	if [ "${need_build}" = "1" ] && [ -x "${adb_dumpcmd}" ]; then
		: >"${report_srt}" >"${report_txt}" >"${report_jsn}"
		[ "${action}" != "json" ] && : >"${map_jsn}"
		: >"${top_tmpclients}" >"${top_tmpdomains}" >"${top_tmpblocked}"
		[ "${adb_represolve}" = "1" ] && resolve=""
		[ "${adb_repiface}" != "any" ] && eflag="-e"
		if "${adb_dumpcmd}" --help 2>&1 | "${adb_grepcmd}" -q -- "--immediate-mode"; then
			imm_flag="--immediate-mode"
		fi
		[ "${action}" = "gen" ] && printf '%s\n' "0" >"${adb_rundir}/adblock.report"
		cnt="1"
		for file in "${adb_reportdir}/adb_report.pcap"*; do
			[ -s "${file}" ] || continue
			fsize="$(wc -c <"${file}" 2>/dev/null)"
			[ "${fsize:-0}" -le 24 ] && continue
			(
				"${adb_dumpcmd}" ${resolve} ${eflag} ${imm_flag} -tttt -T domain -r "${file}" 2>/dev/null |
					"${adb_awkcmd}" -v repiface="${adb_repiface}" '
					/\.in-addr\.arpa/ || /\.ip6\.arpa/ { next }
					{
						sep = 0
						vlan = ""
						for (i = 3; i < NF; i++) {
							if ($i == "vlan") {
								vlan = $(i+1)
								sub(/,$/, "", vlan)
							}
							if ($i == ">" && $(i+1) ~ /:$/) sep = i
						}
						if (sep == 0 || (sep + 2) > NF) next

						src_ep = $(sep - 1)
						dst_ep = $(sep + 1)
						sub(/:$/, "", dst_ep)
						tx_tok = $(sep + 2)
						txid = tx_tok
						gsub(/[^0-9]/, "", txid)
						if (txid == "") next

						if (index(tx_tok, "+") > 0 && $0 ~ /[[:space:]](A|AAAA|HTTPS)\?[[:space:]]/) {
							domain = $(NF - 1)
							sub(/[,\.]+$/, "", domain)
							if (domain == "" || domain ~ /\.lan$/ || domain !~ /\./ || domain ~ /[\/:]/) next
							qtype = $(NF - 2)
							sub(/\?$/, "", qtype)
							client = src_ep
							sub(/\.[0-9]+$/, "", client)
							if (repiface == "any") {
								iface = ($3 ~ /^IP6?$/) ? "any" : $3
								sub(/,$/, "", iface)
							} else {
								iface = (vlan != "") ? repiface "." vlan : repiface
							}
							split($2, t, ":")
							qkey = src_ep "#" txid
							q_date[qkey] = $1
							q_time[qkey] = t[1] ":" t[2] ":" substr(t[3], 1, 2)
							q_client[qkey] = client
							q_iface[qkey] = iface
							q_type[qkey] = qtype
							q_dom[qkey] = domain
							next
						}

						rkey = dst_ep "#" txid
						if (!(rkey in q_dom)) next
						ans = ""
						if ($0 ~ /[[:space:]](NXDomain|Refused)/ || $0 ~ /[[:space:]](A[[:space:]]+0\.0\.0\.0|AAAA[[:space:]]+::)([,[:space:]]|$)/) {
							ans = "NX"
						} else if ($0 ~ /[[:space:]]ServFail/) {
							ans = "SF"
						} else if ($0 ~ /[[:space:]](A|AAAA|CNAME|HTTPS)[[:space:]]/ || $0 ~ /[[:space:]][0-9]+\/[0-9]+\/[0-9]+[[:space:]]/) {
							ans = "OK"
						}
						if (ans != "") {
							printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\n",
								q_date[rkey], q_time[rkey], q_client[rkey], q_iface[rkey], q_type[rkey], q_dom[rkey], ans
							delete q_date[rkey]; delete q_time[rkey]; delete q_client[rkey]
							delete q_iface[rkey]; delete q_type[rkey]; delete q_dom[rkey]
						}
					}' >"${report_raw}.${cnt}"
			) &
			[ "${cnt}" -ge "${adb_cores}" ] && wait -n
			cnt="$((cnt + 1))"
		done
		wait
		for file in "${report_raw}".*; do
			[ -s "${file}" ] || continue
			"${adb_sortcmd}" ${adb_srtopts} -ru "${report_raw}".* >"${report_srt}"
			"${adb_rmcmd}" -f "${report_raw}".*
			break
		done
		"${adb_rmcmd}" -f "${report_raw}".*

		if [ -s "${report_srt}" ]; then
			start="$("${adb_awkcmd}" 'END{printf "%s_%s",$1,$2}' "${report_srt}")"
			end="$("${adb_awkcmd}" 'NR==1{printf "%s_%s",$1,$2}' "${report_srt}")"
			total="$(f_count tld "${report_srt}" "var")"
			blocked="$("${adb_awkcmd}" '{if($7=="NX")cnt++}END{printf "%s",cnt+0}' "${report_srt}")"
			percent="$("${adb_awkcmd}" -v t="${total}" -v b="${blocked}" 'BEGIN{ if(t>0) printf "%.2f%s",b/t*100,"%"; else printf "0.00%%"}')"
			{
				printf '%s\n' "{ "
				printf '\t%s\n' "\"start_date\": \"${start%_*}\", "
				printf '\t%s\n' "\"start_time\": \"${start#*_}\", "
				printf '\t%s\n' "\"end_date\": \"${end%_*}\", "
				printf '\t%s\n' "\"end_time\": \"${end#*_}\", "
				printf '\t%s\n' "\"total\": \"${total}\", "
				printf '\t%s\n' "\"blocked\": \"${blocked}\", "
				printf '\t%s\n' "\"percent\": \"${percent}\", "
			} >"${report_jsn}"

			"${adb_awkcmd}" '
				{
					if (NF < 7) next
					client = $3
					domain = $6
					rc = $7
					if (domain == "" || domain == "-") next
					sub(/[\.]+$/, "", domain)
					domain = tolower(domain)
					clients[client]++
					if (rc == "OK") ok_domain[domain]++
					else if (rc == "NX") nx_domain[domain]++
					all_domain[domain]++
				}
			END {
				for (c in clients) printf "%d %s\n", clients[c], c > "'"${top_tmpclients}"'"
				for (d in all_domain) {
					if (d in ok_domain) printf "%d %s\n", ok_domain[d], d > "'"${top_tmpdomains}"'"
					if (d in nx_domain) printf "%d %s\n", nx_domain[d], d > "'"${top_tmpblocked}"'"
				}
			}' "${report_srt}"

			top_list="top_clients top_domains top_blocked"
			for top in ${top_list}; do
				printf '\t"%s": [ ' "${top}" >>"${report_jsn}"
				case "${top}" in
				top_clients) file="${top_tmpclients}" ;;
				top_domains) file="${top_tmpdomains}" ;;
				top_blocked) file="${top_tmpblocked}" ;;
				esac
				if [ -s "${file}" ]; then
					"${adb_sortcmd}" ${adb_srtopts} -nr "${file}" |
						"${adb_awkcmd}" -v top_count="${top_count}" '
							function jclean(s){gsub(/[[:cntrl:]"\\]/,"",s);return s}
							BEGIN { ORS=""; OFS="" }
							NR==1 { printf "\n\t\t{\n\t\t\t\"count\": \"%s\",\n\t\t\t\"address\": \"%s\"\n\t\t}", $1, jclean($2) }
							NR>1 && NR<=top_count { printf ",\n\t\t{\n\t\t\t\"count\": \"%s\",\n\t\t\t\"address\": \"%s\"\n\t\t}", $1, jclean($2) }
						' >>"${report_jsn}"
				fi
				printf '\n\t],\n' >>"${report_jsn}"
			done
			"${adb_rmcmd}" -f "${top_tmpclients}" "${top_tmpdomains}" "${top_tmpblocked}"

			search="${search//[!a-zA-Z0-9._:-]/}"
			case "${res_count}" in '' | *[!0-9]*) res_count="50" ;; esac
			"${adb_awkcmd}" -v search="${search}" -v res_count="${res_count}" '
				BEGIN { i = 0; printf "\t\"requests\": [\n" }
				function jclean(s){gsub(/[[:cntrl:]"\\]/,"",s);return s}
				((search == "" || index($0, search)) && NF == 7) {
					i++
					if (res_count > 0 && i > res_count) next
					if (i > 1) printf ",\n"
					printf "\n\t\t{\n\t\t\t\"date\": \"%s\",\n\t\t\t\"time\": \"%s\",\n\t\t\t\"client\": \"%s\",\n\t\t\t\"iface\": \"%s\",\n\t\t\t\"type\": \"%s\",\n\t\t\t\"domain\": \"%s\",\n\t\t\t\"rc\": \"%s\"\n\t\t}", $1, $2, jclean($3), jclean($4), $5, jclean($6), $7
				}
				END { printf "\n\t]\n}\n" }
			' "${report_srt}" >>"${report_jsn}"
			"${adb_rmcmd}" -f "${report_srt}"
		fi

		if [ "${action}" != "json" ] && [ "${adb_map}" = "1" ] && [ -s "${report_jsn}" ]; then
			cnt="1"
			network_find_wan iface_v4 && network_get_ipaddr ip_v4 "${iface_v4}"
			network_find_wan6 iface_v6 && network_get_ipaddr6 ip_v6 "${iface_v6}"
			f_fetch
			printf '%s' ",[{}" >"${map_jsn}"
			for ip in ${ip_v4} ${ip_v6}; do
				( f_geo "homeIP" "${ip}" >"${map_jsn}.${cnt}" ) &
				[ "${cnt}" -ge "${adb_cores}" ] && wait -n
				cnt="$((cnt + 1))"
			done
			wait
			if [ "${cnt}" -lt "45" ]; then
				map_seen=""
				json_init
				if json_load_file "${report_jsn}" >/dev/null 2>&1; then
					json_select "requests" >/dev/null 2>&1
					json_get_keys requests >/dev/null 2>&1
					for request in ${requests}; do
						json_select "${request}" >/dev/null 2>&1
						json_get_var rc "rc" >/dev/null 2>&1
						json_get_var domain "domain" >/dev/null 2>&1
						if [ "${rc}" = "NX" ]; then
							case " ${map_seen} " in
							*" ${domain} "*) ;;
							*)
								map_seen="${map_seen} ${domain} "
								( f_geo "${domain}" "${domain}" >"${map_jsn}.${cnt}" ) &
								[ "${cnt}" -ge "${adb_cores}" ] && wait -n
								cnt="$((cnt + 1))"
								[ "${cnt}" -ge "45" ] && break
								;;
							esac
						fi
						json_select ".."
					done
					wait
				fi
			fi
			for file in "${map_jsn}".*; do
				[ -s "${file}" ] || continue
				"${adb_catcmd}" "${map_jsn}".* >>"${map_jsn}" 2>/dev/null
				"${adb_rmcmd}" -f "${map_jsn}".*
				break
			done
		fi
	fi

	if [ -s "${report_jsn}" ] && { [ "${action}" = "cli" ] || [ "${action}" = "mail" ]; }; then
		printf '%s\n%s\n%s\n' ":::" "::: Adblock DNS Report" ":::" >>"${report_txt}"
		json_init
		json_load_file "${report_jsn}"
		json_get_keys key_list
		for key in ${key_list}; do
			json_get_var value "${key}"
			case "${key}" in
			"start_date") start_date="${value}" ;;
			"start_time") start_time="${value}" ;;
			"end_date") end_date="${value}" ;;
			"end_time") end_time="${value}" ;;
			"total") total="${value}" ;;
			"blocked") blocked="${value}" ;;
			"percent") percent="${value}" ;;
			esac
		done
		printf '  + %s\n  + %s\n' "Start    ::: ${start_date}, ${start_time}" "End      ::: ${end_date}, ${end_time}" >>"${report_txt}"
		printf '  + %s\n  + %s %s\n' "Total    ::: ${total}" "Blocked  ::: ${blocked}" "(${percent})" >>"${report_txt}"
		top_list="top_clients top_domains top_blocked requests"
		for top in ${top_list}; do
			case "${top}" in
			"top_clients") item="::: Top Clients" ;;
			"top_domains") item="::: Top Domains" ;;
			"top_blocked") item="::: Top Blocked Domains" ;;
			esac
			if json_get_type status "${top}" && [ "${top}" != "requests" ] && [ "${status}" = "array" ]; then
				printf '%s\n%s\n%s\n' ":::" "${item}" ":::" >>"${report_txt}"
				json_select "${top}"
				index="1"
				while json_get_type status "${index}" && [ "${status}" = "object" ]; do
					json_get_values item "${index}"
					printf '  + %-9s::: %s\n' ${item} >>"${report_txt}"
					index="$((index + 1))"
				done
			elif json_get_type status "${top}" && [ "${top}" = "requests" ] && [ "${status}" = "array" ]; then
				printf '%s\n%s\n%s\n' ":::" "::: Latest DNS Queries" ":::" >>"${report_txt}"
				printf '%-11s%-9s%-40s%-15s%-5s%-70s%s\n' "Date" "Time" "Client" "Interface" "Type" "Domain" "Answer" >>"${report_txt}"
				json_select "${top}"
				index="1"
				while json_get_type status "${index}" && [ "${status}" = "object" ]; do
					json_get_values item "${index}"
					printf '%-11s%-9s%-40s%-15s%-5s%-70s%s\n' ${item} >>"${report_txt}"
					index="$((index + 1))"
				done
			fi
			json_select ".."
		done
		content="$("${adb_catcmd}" "${report_txt}" 2>>"${adb_errorlog}")"
		"${adb_rmcmd}" -f "${report_txt}"
	fi

	case "${action}" in
	"cli")
		printf '%s\n' "${content}"
		;;
	"json")
		if [ "${adb_map}" = "1" ] && [ -s "${map_jsn}" ] && [ -s "${report_jsn}" ]; then
			jsn="$("${adb_catcmd}" "${report_jsn}" "${map_jsn}" 2>>"${adb_errorlog}")"
			[ -n "${jsn}" ] && printf '[%s]]\n' "${jsn}"
		elif [ -s "${report_jsn}" ]; then
			jsn="$("${adb_catcmd}" "${report_jsn}" 2>>"${adb_errorlog}")"
			[ -n "${jsn}" ] && printf '[%s]\n' "${jsn}"
		fi
		;;
	"mail")
		[ "${adb_mail}" = "1" ] && [ -x "${adb_mailservice}" ] && "${adb_mailservice}" "${content}" >/dev/null 2>&1
		"${adb_rmcmd}" -f "${report_txt}"
		;;
	"gen")
		printf '%s\n' "1" >"${adb_rundir}/adblock.report"
		;;
	esac
}

# create runtime directory if it doesn't exist
#
[ ! -d "${adb_rundir}" ] && mkdir -p "${adb_rundir}"

# reference required system utilities
#
adb_mvcmd="$(f_cmd mv)"
adb_lncmd="$(f_cmd ln)"
adb_rmcmd="$(f_cmd rm)"
adb_catcmd="$(f_cmd cat)"
adb_zcatcmd="$(f_cmd zcat)"
adb_awkcmd="$(f_cmd gawk awk)"
adb_sortcmd="$(f_cmd sort)"
adb_grepcmd="$(f_cmd grep)"
adb_gzipcmd="$(f_cmd gzip)"
adb_pgrepcmd="$(f_cmd pgrep)"
adb_sedcmd="$(f_cmd sed)"
adb_findcmd="$(f_cmd find)"
adb_jsoncmd="$(f_cmd jsonfilter)"
adb_ubuscmd="$(f_cmd ubus)"
adb_loggercmd="$(f_cmd logger)"
adb_lookupcmd="$(f_cmd nslookup)"
adb_xargscmd="$(f_cmd xargs)"
adb_flockcmd="$(f_cmd flock)"
adb_dumpcmd="$(f_cmd tcpdump optional)"
adb_mailcmd="$(f_cmd msmtp optional)"
adb_logreadcmd="$(f_cmd logread optional)"
adb_nftcmd="$(f_cmd nft)"

# source required system libraries
#
if [ -r "/lib/functions.sh" ] && [ -r "/lib/functions/network.sh" ] && [ -r "/usr/share/libubox/jshn.sh" ]; then
	. "/lib/functions.sh"
	. "/lib/functions/network.sh"
	. "/usr/share/libubox/jshn.sh"
else
	f_log "err" "system libraries not found"
fi

# initial system load
#
[ -S "/var/run/ubus/ubus.sock" ] && f_load

# handle different adblock actions
#
case "${adb_action}" in
"stop")
	f_temp
	f_nftremove
	f_rmdns
	f_jsnup "stopped"
	;;
"suspend")
	[ "${adb_dns}" != "raw" ] && f_switch suspend
	;;
"resume")
	[ "${adb_dns}" != "raw" ] && f_switch resume
	;;
"report")
	f_report "${2}" "${3}" "${4}" "${5}"
	;;
"search")
	f_search "${2}"
	;;
"dump")
	f_dump
	;;
"nftreload")
	f_temp
	if [ "${adb_enabled}" = "1" ]; then
		f_nftadd
	else
		f_nftremove
	fi
	f_rmtemp
	;;
"boot" | "start" | "reload")
	f_env
	f_main
	;;
"restart")
	f_temp
	f_jsnup "processing"
	f_rmdns
	f_env
	f_main
	;;
esac
