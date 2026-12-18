#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Locks live outside the data directories: reset must never delete a lock
# held by a sampler, checkpoint or RPC request.
PROFILETIME_ENGINE_LOCK=${PROFILETIME_LOCK_DIR:-/var/lock}/profiletime-engine.lock
PROFILETIME_ACTION_LOCK=${PROFILETIME_LOCK_DIR:-/var/lock}/profiletime-action.lock

profiletime_lock() {
	local attempt=0
	mkdir -p "${PROFILETIME_LOCK_DIR:-/var/lock}" || return 1
	while ! mkdir "$1" 2>/dev/null; do
		attempt=$((attempt + 1))
		[ "$attempt" -lt "${2:-10}" ] || {
			echo 'ProfileTime is busy; try again after the current operation finishes.' >&2
			return 1
		}
		sleep 1
	done
}
