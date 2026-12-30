#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Shared by the normal root command and the ROM preinit hook. No request is sourced.
sshrec_path=/.smartsafehub-recovery.request
sshrec_host=/etc/dropbear/dropbear_ed25519_host_key
sshrec_runtime=/tmp/smartsafehub
sshrec_ram="$sshrec_runtime/recovery-pilot"
sshrec_mount="$sshrec_runtime/recovery-overlay"
sshrec_lock="$sshrec_runtime/recovery-control.lock"
sshrec_marker=/usr/share/smartsafehub/recovery-pilot-v1
sshrec_helper=/usr/lib/smartsafehub/recovery-pilot.sh
sshrec_control=/usr/libexec/smartsafehub-recovery
sshrec_hook=/lib/preinit/35_smartsafehub_recovery
# AX3000Q uses a one-time token for stock failsafe instead of the pilot server.
# AX3000SE has the same board and volumes, so it shares this path and marker.
sshrec_q_marker=/usr/share/smartsafehub/ax3000q-recovery-v1
sshrec_q_path=/.smartsafehub-failsafe.request
sshrec_q_session="$sshrec_runtime/failsafe-session"

# Preinit runs before the usual init scripts create the shared runtime directory.
# Refuse a symlink, non-root owner or a group/world-writable parent; private
# recovery files and locks must not be redirectable through the shared path.
sshrec_runtime_ready() {
	if [ ! -d "$sshrec_runtime" ]; then
		[ ! -e "$sshrec_runtime" ] && [ ! -L "$sshrec_runtime" ] || return 1
		mkdir -m 755 "$sshrec_runtime" || return 1
	fi
	[ -d "$sshrec_runtime" ] && [ ! -L "$sshrec_runtime" ] || return 1
	LC_ALL=C ls -ldn "$sshrec_runtime" | awk 'NR==1 && $1 ~ /^drwx[r-]-[x-][r-]-[x-]$/ && $3==0 {ok=1} END {exit !ok}'
}

sshrec_session_valid() {
	[ "${#1}" = 32 ] || return 1
	case "$1" in *[!0123456789abcdef]*) return 1 ;; esac
}

sshrec_key_valid() {
	[ "${#1}" = 68 ] || return 1
	case "$1" in AAAAC3NzaC1lZDI1NTE5AAAAI*) ;; *) return 1 ;; esac
	case "$1" in *[!A-Za-z0-9+/]*) return 1 ;; esac
}

sshrec_regular() {
	[ -f "$1" ] && [ ! -L "$1" ] || return 1
	# OpenWrt stock BusyBox does not enable stat. Numeric ls is sufficient
	# for the fixed, root-controlled paths: regular 0600, one link, uid 0.
	LC_ALL=C ls -ldn "$1" | awk 'NR==1 && $1=="-rw-------" && $2==1 && $3==0 {ok=1} END {exit !ok}' || return 1
	local size
	size="$(wc -c < "$1")" || return 1
	[ "$size" -gt 0 ] && [ "$size" -le "$2" ]
}

sshrec_host_public() {
	local key
	sshrec_regular "$1" 1024 || return 1
	key="$(/usr/bin/dropbearkey -y -f "$1" 2>/dev/null | awk '$1=="ssh-ed25519" {print $2}')" || return 1
	sshrec_key_valid "$key" || return 1
	printf '%s\n' "$key"
}

# Canonical five-line request. Comparing the reconstructed bytes also rejects
# trailing data, missing final newline, CR, NUL and shell metacharacters.
sshrec_read_request() {
	local file="$1"
	sshrec_regular "$file" 256 || return 1
	{
		IFS= read -r sshrec_schema && IFS= read -r sshrec_model &&
		IFS= read -r sshrec_session && IFS= read -r sshrec_client &&
		IFS= read -r sshrec_pin
	} < "$file" || return 1
	case "$sshrec_schema" in 1) ;; 2) sshrec_restore_gate '' || return 1 ;; *) return 1 ;; esac
	[ "$sshrec_model" = iptime,ax3000sm ] &&
		sshrec_session_valid "$sshrec_session" && sshrec_key_valid "$sshrec_client" &&
		sshrec_key_valid "$sshrec_pin" || return 1
	printf '%s\niptime,ax3000sm\n%s\n%s\n%s\n' "$sshrec_schema" "$sshrec_session" "$sshrec_client" "$sshrec_pin" | cmp -s "$file" -
}

sshrec_model_ok() {
	local compatible board model="${1:-iptime,ax3000sm}"
	board="$(cat /tmp/sysinfo/board_name 2>/dev/null)" || return 1
	[ "$board" = "$model" ] || return 1
	compatible="$(tr '\000' '\n' 2>/dev/null < /proc/device-tree/compatible)" || return 1
	printf '%s\n' "$compatible" | grep -Fx "$model" >/dev/null
}

# Only a complete, released ROM set may differ after an APK update.
# Prints its generation so that files from different releases are never mixed.
sshrec_known_rom() {
	local hash
	hash="$(sha256sum "$1" 2>/dev/null)" || return 1
	case "${1##*/}:${hash%% *}" in
		recovery-pilot.sh:eb2f77e4ba0f77fef66b6ab52840ed491295867fd1a358135b16552d4be3e0ab) echo 1 ;;
		smartsafehub-recovery:989af1a1596da62291454b24d93c85ab724ea09f612941a324a4ce4e86f8b9fe) echo 1 ;;
		35_smartsafehub_recovery:0c23ed847193a6c6912f5c300f132cc7956e8c064091e5477b5f1dbf52158a52) echo 1 ;;
		# 1.0.0-r8 and 1.1.0-r1: the first shared AX3000SM and AX3000Q set.
		recovery-pilot.sh:d45276beb04f2c0aac0dfd1eb8f9d4b4fb1daaaf9ba8acbf097f22bce3c2847d) echo 2 ;;
		smartsafehub-recovery:afc5070b4373edd7a450d0fce89aa9c6b58cf5d5b401ff7d6b4be956af5b34e6) echo 2 ;;
		35_smartsafehub_recovery:3f9db948195bcba5cfd320c9ea45f836958d677162c059190a0ffc268db05eb0) echo 2 ;;
		# 1.1.0-r2 to 1.1.1-r2: before AX3000SE support. The control file did not
		# change, so this complete set reads 323.
		recovery-pilot.sh:b2e4a0349e42336f945174e76c9d0225d2f3c45199ec604d36c72a768dbaa192) echo 3 ;;
		35_smartsafehub_recovery:cc3a8db6a28ed198806a9ec361096dbbbb9c856564a35e590eb4af0b51f770d1) echo 3 ;;
		*) return 1 ;;
	esac
}

sshrec_gate() { sshrec_rom_gate "$1" iptime,ax3000sm "$sshrec_marker" pilot-v1; }
# Prints the board that uses the AX3000Q path, or fails on any other board.
sshrec_q_model() {
	local model
	for model in iptime,ax3000q iptime,ax3000se; do
		sshrec_model_ok "$model" || continue
		printf '%s\n' "$model"
		return 0
	done
	return 1
}
sshrec_q_gate() {
	local model
	model="$(sshrec_q_model)" || return 1
	sshrec_rom_gate "$1" "$model" "$sshrec_q_marker" ax3000q-recovery-v1
}

sshrec_rom_gate() {
	local prefix="$1" marker="$3" file tool mismatch=0 known=''
	sshrec_model_ok "$2" || return 1
	[ -f "$prefix$marker" ] && [ ! -L "$prefix$marker" ] &&
		[ "$(cat "$prefix$marker" 2>/dev/null)" = "$4" ] || return 1
	for file in "$sshrec_helper" "$sshrec_control" "$sshrec_hook"; do
		[ -f "$prefix$file" ] && [ ! -L "$prefix$file" ] || return 1
		[ -z "$prefix" ] || cmp -s "$prefix$file" "$file" || mismatch=1
	done
	if [ "$mismatch" = 1 ]; then
		for file in "$sshrec_helper" "$sshrec_control" "$sshrec_hook"; do
			known="$known$(sshrec_known_rom "$prefix$file")" || return 1
		done
		# No AX3000SE ROM with the marker was released before this set.
		case "$2:$known" in
			iptime,ax3000sm:111|iptime,ax3000sm:222|iptime,ax3000sm:323) ;;
			iptime,ax3000q:222|iptime,ax3000q:323) ;;
			*) return 1 ;;
		esac
	fi
	for tool in /usr/sbin/dropbear /usr/bin/dropbearkey; do
		[ -x "$prefix$tool" ] || return 1
		[ -z "$prefix" ] || cmp -s "$prefix$tool" "$tool" || return 1
	done
}

# A separate opt-in ROM marker is required for destructive protocol v1.
sshrec_restore_gate() {
	local prefix="$1" file
	sshrec_gate "$prefix" || return 1
	file=/usr/share/smartsafehub/recovery-restore-v1
	[ -f "$prefix$file" ] && [ ! -L "$prefix$file" ] &&
		[ "$(cat "$prefix$file")" = restore-v1 ] || return 1
	for file in /usr/lib/smartsafehub/recovery-prepare.sh /usr/lib/smartsafehub/recovery-restore.sh; do
		[ -f "$prefix$file" ] && [ ! -L "$prefix$file" ] || return 1
		[ -z "$prefix" ] || cmp -s "$prefix$file" "$file" || return 1
	done
}

sshrec_geometry() {
	local b=/sys/class/ubi/ubi0 mtd
	mtd="$(cat "$b/mtd_num" 2>/dev/null)" || return 1
	case "$mtd" in ''|*[!0-9]*) return 1 ;; esac
	[ "$(cat /sys/class/mtd/mtd"$mtd"/name)" = ubi ] &&
		[ "$(cat /sys/class/mtd/mtd"$mtd"/size)" = 115343360 ] &&
		[ "$(cat /sys/class/mtd/mtd"$mtd"/erasesize)" = 131072 ] &&
		[ "$(cat "$b/eraseblock_size")" = 126976 ] &&
		[ "$(cat "$b/ro_mode")" = 0 ] &&
		[ "$(cat "${b}_2/name")" = rootfs_data ] &&
		[ "$(cat "${b}_2/type")" = dynamic ] &&
		[ "$(cat "${b}_2/corrupted")" = 0 ] &&
		[ "$(cat "${b}_2/upd_marker")" = 0 ]
}

# AX3000Q storage: <volume> <reserved LEBs>.
sshrec_q_volume() {
	local b="/sys/class/ubi/ubi0_$1"
	[ "$(cat "$b/name" 2>/dev/null)" = rootfs_data ] &&
		[ "$(cat "$b/reserved_ebs" 2>/dev/null)" = "$2" ] &&
		[ "$(cat "$b/corrupted" 2>/dev/null)" = 0 ] &&
		[ "$(cat "$b/upd_marker" 2>/dev/null)" = 0 ]
}

# The single writable overlay must have <reserved> LEBs with <available> free.
# Factory keeps the data volume at ID 3 or 0, Sysupgrade uses ID 2. First-boot
# expansion keeps the ID, so both sizes may have any of them.
sshrec_q_overlay() {
	local dev
	dev="$(awk '$2=="/overlay" { n++; if($3=="ubifs" && $4 ~ /^rw(,|$)/) dev=$1 }
		END { if(n==1) print dev }' /proc/mounts)" || return 1
	case "$dev:$1" in /dev/ubi0_[023]:767|/dev/ubi0_[023]:265) ;; *) return 1 ;; esac
	sshrec_q_volume "${dev#/dev/ubi0_}" "$1" &&
		[ "$(cat /sys/class/ubi/ubi0/avail_eraseblocks 2>/dev/null)" = "$2" ]
}

# One line, exactly the 32-digit session. Sets sshrec_session.
sshrec_q_read() {
	sshrec_regular "$1" 33 && IFS= read -r sshrec_session < "$1" &&
		sshrec_session_valid "$sshrec_session" &&
		printf '%s\n' "$sshrec_session" | cmp -s "$1" -
}

sshrec_mountinfo_safe() {
	local file
	for file in "$@"; do
		[ -r "$file" ] || return 1
		awk '
		{ for (i=7; i<=NF && $i!="-"; i++) {};
		  if (i+3>NF) { bad=1; next }
		  fs=$(i+1); src=$(i+2);
		  if ($5=="/overlay" || fs=="overlay" || fs=="ubifs" ||
		      src ~ /rootfs_data/ || src ~ /ubi(block)?0_2$/) bad=1;
		  if ($5=="/" && fs=="squashfs" && $6 ~ /(^|,)ro(,|$)/ &&
		      $(i+3) ~ /(^|,)ro(,|$)/) root_ro=1;
		  if ($5=="/tmp" && fs=="tmpfs") ram=1;
		} END { exit !(root_ro && ram && !bad) }' "$file" || return 1
	done
}

sshrec_mount_safe() {
	sshrec_mountinfo_safe /proc/self/mountinfo /proc/1/mountinfo
}

sshrec_local_peer() {
	case "$1" in '192.168.1.100 '*\ 192.168.1.1\ *) return 0 ;; *) return 1 ;; esac
}

# Normal boot only. The peer must have a direct route, a resolved neighbor,
# and exactly one learned (non-local) bridge FDB entry on physical LAN1.
# Linux's legacy brforward records are 16 bytes (struct __fdb_entry).
# This is a port observation, not cryptographic identity or proof that no
# switch is present. Missing/offloaded/unreadable FDB data fails closed.
sshrec_lan1_peer() {
	[ "$1" = 192.168.1.100 ] || return 1
	[ -d /sys/class/net/br-lan/brif/lan1 ] &&
		[ "$(cat /sys/class/net/lan1/carrier 2>/dev/null)" = 1 ] || return 1
	local route neighbor mac port fdb
	route="$(ip -4 route get "$1" 2>/dev/null)" || return 1
	printf '%s\n' "$route" | awk '
		NR==1 { if ($1!="192.168.1.100") exit 1;
		 for(i=2;i<=NF;i++) { if($i=="via") exit 1;
		 if($i=="dev") { if($(i+1)!="br-lan") exit 1; d++ }
		 if($i=="src") { if($(i+1)!="192.168.1.1") exit 1; s++ } }
		 ok=(d==1 && s==1) } END { exit !ok }' || return 1
	neighbor="$(ip -4 neigh show dev br-lan 2>/dev/null)" || return 1
	mac="$(printf '%s\n' "$neighbor" | awk '
		$1=="192.168.1.100" { n++; for(i=2;i<NF;i++) if($i=="lladdr") { m=$(i+1); k++ }
		 if($NF !~ /^(REACHABLE|STALE|DELAY|PROBE)$/) bad=1 }
		END { if(n!=1 || k!=1 || bad) exit 1; print tolower(m) }')" || return 1
	case "$mac" in ??:??:??:??:??:??) ;; *) return 1 ;; esac
	case "$mac" in *[!0-9a-f:]*) return 1 ;; esac
	mac="$(printf '%s' "$mac" | tr -d ':')" || return 1
	[ "${#mac}" = 12 ] || return 1
	port="$(cat /sys/class/net/lan1/brport/port_no 2>/dev/null)" || return 1
	case "$port" in 0x*) port="${port#0x}" ;; *) return 1 ;; esac
	case "$port" in ''|*[!0-9a-fA-F]*) return 1 ;; esac
	[ "${#port}" -le 4 ] || return 1
	port="$(printf '%d' "0x$port")" || return 1
	[ "$port" -gt 0 ] || return 1
	# Read a bounded snapshot. Reject a full/truncated or ambiguous table.
	fdb="$(hexdump -v -n 16384 -e '16/1 "%02x " "\n"' /sys/class/net/br-lan/brforward 2>/dev/null)" || return 1
	printf '%s\n' "$fdb" | awk -v mac="$mac" -v port="$port" '
		function hex(s) { return 16*(index("0123456789abcdef",substr(s,1,1))-1)+index("0123456789abcdef",substr(s,2,1))-1 }
		NF!=16 { bad=1; next }
		$1 $2 $3 $4 $5 $6 == mac { n++; if($8=="00" && hex($7)+256*hex($13)==port) good++ }
		END { exit !(NR<1024 && !bad && n==1 && good==1) }'
}

sshrec_uptime() {
	local now rest
	read -r now rest < /proc/uptime || return 1
	now="${now%%.*}"
	case "$now" in ''|*[!0-9]*) return 1 ;; esac
	printf '%s\n' "$now"
}

sshrec_live() {
	local now end
	now="$(sshrec_uptime)" && end="$(cat "$sshrec_ram/deadline")" || return 1
	case "$end" in ''|*[!0-9]*) return 1 ;; esac
	[ "$now" -lt "$end" ] && [ ! -e "$sshrec_ram/cancel" ]
}

# Restricted SSH command grammar; never pass input to a shell.
sshrec_dispatch() {
	local session="$1"
	sshrec_session_valid "$session" || return 1
	case "$2" in
		"status $session") printf 'RECOVERY_PILOT_READY schema=1 model=iptime,ax3000sm session=%s root=ro-squashfs overlay=unmounted\n' "$session" ;;
		"cancel $session") [ ! -e "$sshrec_ram/destructive" ] || return 1; : > "$sshrec_ram/cancel" || return 1; printf 'RECOVERY_PILOT_CANCELLED\n' ;;
		*) return 1 ;;
	esac
}
