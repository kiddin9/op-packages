# Sourced by the init script. Keep DNS capture separate from core management.
RESOLV_FILE="/tmp/resolv.conf.daeuniverse"

get_wan_dns() {
    local WANS status dns_list=
    # Called via command substitution. Bound both ubus queries even at boot.
    ubus() { command ubus -t 1 "$@"; }
    . /lib/functions/network.sh
    unset -v __NETWORK_CACHE
    __network_ifstatus WANS "" "[@.route[@.target='0.0.0.0' && !@.table]].interface" 2>/dev/null
    set -- $WANS
    if [ $# -eq 1 ]; then
        if status=$(ubus call "network.interface.$1" status 2>/dev/null); then
            dns_list=$(printf '%s\n' "$status" | jsonfilter -e '@["dns-server"][*]' 2>/dev/null) || dns_list=
        fi
    fi
    if [ -z "$dns_list" ] && [ -f /tmp/resolv.conf.d/resolv.conf.auto ]; then
        dns_list=$(awk '/^nameserver[ \t]/{print $2}' /tmp/resolv.conf.d/resolv.conf.auto) || dns_list=
    fi
    printf '%s\n' "$dns_list"
}

# A retained snapshot in /tmp must be a regular, single-link file owned by
# root. OpenWrt does not enable the BusyBox stat applet by default.
prepare_resolv_snapshot() {
    [ -f "$RESOLV_FILE" ] && [ ! -L "$RESOLV_FILE" ] || return 1
    ls -nd "$RESOLV_FILE" | awk '$2 == 1 && $3 == 0 { ok=1 } END { exit !ok }' || return 1
    chmod 644 "$RESOLV_FILE"
}

# ujail may still bind this inode after the host undoes its own mount.
# Never unlink it or rename over it. Verify writes and roll back on error.
update_resolv_snapshot() {
    local src="$1" backup
    [ -s "$src" ] || return 1
    cmp -s "$src" "$RESOLV_FILE" && return 0
    backup=$(mktemp "${RESOLV_FILE}.XXXXXX") || return 1
    if ! cp "$RESOLV_FILE" "$backup" || ! cmp -s "$RESOLV_FILE" "$backup"; then
        rm -f "$backup"
        return 1
    fi
    if ! cat "$src" > "$RESOLV_FILE" || ! cmp -s "$src" "$RESOLV_FILE"; then
        if cat "$backup" > "$RESOLV_FILE" && cmp -s "$backup" "$RESOLV_FILE"; then
            rm -f "$backup"
        else
            logger -t daeuniverse "DNS snapshot restore failed; last good copy retained at $backup"
        fi
        return 1
    fi
    rm -f "$backup"
}

# Only the short, checked write shares the service lock with start/stop.
apply_wan_dns() {
    flock -n 9 || return 1
    [ "$(cat "$RESOLV_FILE.retry")" = "$1" ] || return 0
    [ /tmp/resolv.conf -ef "$RESOLV_FILE" ] || return 0
    [ "$(cat "$RESOLV_FILE")" = "$2" ] || return 0
    write_resolv_snapshot "$3"
}

dns_uptime() {
    local now rest
    read -r now rest < /proc/uptime || return 1
    echo "${now%%.*}"
}

retry_wan_dns() {
    local generation="$1" started="$2" fallback="$3" offset now delay dns_list
    # The deadline limits when we start a bounded query, not when it returns.
    for offset in 5 15 35 60; do
        now=$(dns_uptime) || return 0
        delay=$((started + offset - now))
        [ "$delay" -le 0 ] || sleep "$delay" || return 0
        [ "$(cat "$RESOLV_FILE.retry")" = "$generation" ] || return 0
        now=$(dns_uptime) || return 0
        [ "$now" -le "$((started + 60))" ] || return 0
        dns_list=$(get_wan_dns) || continue
        [ -n "$dns_list" ] || continue
        apply_wan_dns "$generation" "$fallback" "$dns_list" \
            9>"${IPKG_INSTROOT:-}/var/lock/procd_${CONF}.lock" && return 0
    done
    return 0
}

schedule_dns_retry() {
    local generation now fallback fd
    now=$(dns_uptime) || return 1
    fallback=$(cat "$RESOLV_FILE") || return 1
    # The source inode persists and mount IDs can be reused on restart.
    generation=$(mktemp "${RESOLV_FILE}.XXXXXX") || return 1
    if ! printf '%s\n' "$generation" > "$generation" || ! mv -f "$generation" "$RESOLV_FILE.retry"; then
        rm -f "$generation"
        return 1
    fi
    (
        # rc.common holds the service lock on fd 1000; do not inherit it.
        if [ -e /proc/self/fd/1000 ]; then exec 1000>&-; fi
        # rcS can pass the original pipe in addition to stdout/stderr.
        # Close inherited pipes in this child so readers see EOF immediately.
        for fd in /proc/self/fd/*; do
            [ -p "$fd" ] || continue
            fd=${fd##*/}
            case "$fd" in 0|1|2|''|*[!0-9]*) continue ;; esac
            eval "exec $fd>&-"
        done
        retry_wan_dns "$generation" "$now" "$fallback"
    ) </dev/null >/dev/null 2>&1 &
}

write_resolv_snapshot() {
    local dns_list="$1" next dns
    next=$(mktemp "${RESOLV_FILE}.XXXXXX") || return 1
    [ -f /tmp/resolv.conf ] || (umask 022; touch /tmp/resolv.conf) || { rm -f "$next"; return 1; }
    # awk returns success for an empty search/domain set, but fails on read errors.
    if ! awk '/^(search|domain)[ \t]/' /tmp/resolv.conf > "$next"; then
        rm -f "$next"
        return 1
    fi
    for dns in $dns_list; do
        printf 'nameserver %s\n' "$dns" >> "$next" || { rm -f "$next"; return 1; }
    done

    if [ -e "$RESOLV_FILE" ] || [ -L "$RESOLV_FILE" ]; then
        if ! prepare_resolv_snapshot || ! update_resolv_snapshot "$next"; then
            rm -f "$next"
            return 1
        fi
        rm -f "$next"
    else
        mv -f "$next" "$RESOLV_FILE" || { rm -f "$next"; return 1; }
    fi
}

hijack_resolv_conf() {
    local dns_list mounted=0 fallback=0
    if grep -q ' /tmp/resolv\.conf ' /proc/mounts; then
        [ /tmp/resolv.conf -ef "$RESOLV_FILE" ] || return 1
        mounted=1
    fi

    dns_list=$(get_wan_dns) || dns_list=

    # A failed/empty WAN read must not replace the last working snapshot.
    if [ -z "$dns_list" ]; then
        if [ "$mounted" -eq 1 ]; then
            prepare_resolv_snapshot && [ -s "$RESOLV_FILE" ] && return 0
            return 1
        fi
        dns_list="119.29.29.29 223.5.5.5"
        fallback=1
    fi

    write_resolv_snapshot "$dns_list" || return 1
    [ "$mounted" -eq 0 ] || return 0

    # Set the final bind source mode explicitly, even under umask 0077.
    chmod 644 "$RESOLV_FILE" || return 1
    if ! mount --bind "$RESOLV_FILE" /tmp/resolv.conf; then
        update_resolv_snapshot /tmp/resolv.conf || logger -t daeuniverse "DNS snapshot restore failed after bind failure"
        return 1
    fi
    if ! mount -o remount,ro,bind /tmp/resolv.conf; then
        restore_resolv_conf
        return 1
    fi
    if [ "$fallback" -eq 1 ] && [ "${1:-}" = startup ]; then
        schedule_dns_retry || logger -p daemon.warn -t daeuniverse "cannot schedule startup DNS retry"
    fi
}

restore_resolv_conf() {
    local unmounted=0
    rm -f "$RESOLV_FILE.retry"
    while grep -q ' /tmp/resolv\.conf ' /proc/mounts; do
        [ /tmp/resolv.conf -ef "$RESOLV_FILE" ] || return 0
        umount /tmp/resolv.conf || return 1
        unmounted=1
    done
    [ "$unmounted" -eq 1 ] || return 0
    # Leave the inode alive for jailed readers and give them the host DNS.
    prepare_resolv_snapshot && update_resolv_snapshot /tmp/resolv.conf
}
