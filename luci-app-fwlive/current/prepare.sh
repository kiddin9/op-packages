#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
set -eu
root=$1
src="$root/usr/libexec/rpcd/fwlive"
mkdir -p "$root/usr/libexec/fwlive-poll"
install -m 0600 ./current/admission.sh "$root/usr/libexec/fwlive-poll/admission.sh"
for mode in stock guarded; do
	case "$mode" in
		stock) companion=fwlive-stock.sh; expected_reads=0 ;;
		guarded) companion=fwlive.sh; expected_reads=1 ;;
	esac
	awk -v mode="$mode" -v expected_reads="$expected_reads" '
	 /^LIBEXEC_DIR=/ { print "LIBEXEC_DIR=/usr/libexec"; path++; next }
	 /^\tLC_ALL=C exec ucode -S "\$status_dir\/fwlive-logging-status-worker\.uc"$/ {
	  print "\tLC_ALL=C exec ucode -S /usr/libexec/fwlive-logging-status-worker.uc"; status++; next
	 }
	 mode == "guarded" && $0 == "\t\tubus -t 5 call log read \"{\\\"lines\\\":$3,\\\"stream\\\":false}\"" {
	  print "\t\texec /usr/libexec/fwlive-poll-runtime/guard collector \"$$\" \"$3\""; read++; next
	 }
	 $0 == "\tfetch_firewall_logs \"$_poll_args\"" {
	  print "\t. /usr/libexec/fwlive-poll/admission.sh"
	  print "\tpoll_admitted_fetch " mode " \"$_poll_args\""
	  admission++; next
	 }
	 { print }
	 END { if (path != 1 || status != 1 || read != expected_reads || admission != 1) exit 1 }
	' "$src" >"$root/usr/libexec/fwlive-poll/$companion"
	chmod 0700 "$root/usr/libexec/fwlive-poll/$companion"
	sh -n "$root/usr/libexec/fwlive-poll/$companion"
done
install -m 0700 ./current/fwlive-entry "$src"
