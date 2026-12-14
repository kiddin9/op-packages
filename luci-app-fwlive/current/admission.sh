#!/bin/sh
# shellcheck shell=dash
# SPDX-License-Identifier: Apache-2.0
# Sourced after Poll authorization. The pool lasts until reboot.

poll_pool_entries() {
	ucode -S -e '
		import { lstat } from "fs";
		for (let path in slice(ARGV, 2)) {
			const entry = lstat(path);
			if (entry?.type != ARGV[0] || entry.uid != 0 || entry.gid != 0 || entry.mode != int(ARGV[1]))
				exit(1);
		}
	' "$@"
}

poll_prepare_pool() {
	local slot
	if [ ! -e "$1" ] && [ ! -L "$1" ]; then
		mkdir -m 0700 "$1" 2>/dev/null || :
	fi
	poll_pool_entries directory 448 "$1" || return 1
	for slot in "$1/slot-one" "$1/slot-two"; do
		if [ ! -e "$slot" ] && [ ! -L "$slot" ]; then
			( umask 077; set -C; : >"$slot" ) 2>/dev/null || :
		fi
	done
	poll_pool_entries file 384 "$1/slot-one" "$1/slot-two"
}

poll_admitted_fetch() {
	local pool=/var/run/fwlive-poll-admission slot
	if ! command -v flock >/dev/null 2>&1; then
		# A stock-only platform without flock has no native pool to share.
		if [ "$1" = stock ] && [ ! -e "$pool" ] && [ ! -L "$pool" ]; then
			shift
			fetch_firewall_logs "$@"
			return $?
		fi
	elif poll_prepare_pool "$pool"; then
		shift
		for slot in "$pool/slot-one" "$pool/slot-two"; do
			if ! command exec 6<"$slot"; then
				printf '%s\n' '{"log":[],"error":"poll_admission_unavailable"}'
				return 0
			fi
			if flock -n -x 6; then
				# The owner and direct workers retain the descriptor until exit.
				fetch_firewall_logs "$@"
				return $?
			fi
		done
		exec 6<&-
		printf '%s\n' '{"log":[],"error":"poll_busy"}'
		return 0
	fi
	printf '%s\n' '{"log":[],"error":"poll_admission_unavailable"}'
}
