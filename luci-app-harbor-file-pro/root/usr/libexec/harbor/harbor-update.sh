#!/bin/sh
# Harbor File Pro update script (vnt2-style minimal)

CACHE_DIR="/tmp/harbor_update"
CACHE_TTL=21600
MIRROR_TIMEOUT=3
DOWNLOAD_TIMEOUT=30
mkdir -p "$CACHE_DIR"

PM="" EXT=""
command -v apk  >/dev/null 2>&1 && { PM=apk  EXT=apk; }
command -v opkg >/dev/null 2>&1 && { PM=opkg EXT=ipk; }

cache_full()    { echo "$CACHE_DIR/$1.full.json"; }
cache_slim()    { echo "$CACHE_DIR/$1.slim.json"; }
status_file()   { echo "$CACHE_DIR/$1.status";    }
log_file()      { echo "$CACHE_DIR/$1.log";       }
event_file()    { echo "$CACHE_DIR/$1.events";    }

log() {
    local f="$(log_file "$1")"; shift
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >> "$f"
}

event() {
    local f="$(event_file "$1")"; shift
    printf '[%s] EVENT %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$f"
}

set_status() {
    local f="$(status_file "$1")"
    echo "$2" > "${f}.tmp" && mv "${f}.tmp" "$f"
}

format_size() {
    local b="$1"
    [ "$b" -gt 1048576 ] 2>/dev/null && awk "BEGIN{printf \"%.1f MB\",$b/1048576}" && return
    [ "$b" -gt 1024 ] 2>/dev/null && awk "BEGIN{printf \"%.1f KB\",$b/1024}" && return
    echo "$b B"
}

wait_for_network() {
    local i=0
    while [ $i -lt 30 ]; do
        ip route show default 2>/dev/null | grep -q . && return 0
        sleep 1
        i=$((i+1))
    done
    return 1
}

cfg_name() {
    local ptr
    ptr="$(uci -q get harbor_file_pro.main.config_file 2>/dev/null)"
    case "$ptr" in
        /etc/config/*) basename "$ptr" ;;
        *) echo "harbor_file_pro" ;;
    esac
}

CFG="$(cfg_name)"
nuci_get() {
    uci -q get "$CFG.main.$1" 2>/dev/null
}

load_uci() {
    MIRROR="$(nuci_get update_mirror)"; [ -n "$MIRROR" ] || MIRROR="$(nuci_get mirror)"
    [ -n "$MIRROR" ] || MIRROR="auto"
    case "$MIRROR" in github|gitlab|gitee|cloudflare|auto) ;; *) MIRROR="auto" ;; esac
    CORE_MIRROR="$MIRROR"
    _arch="$(nuci_get arch)"
    case "$_arch" in
        ""|auto) _arch="$(detect_arch)" ;;
    esac
    ARCH1="$(echo "$_arch" | cut -d' ' -f1)"
    ARCH2="$(echo "$_arch" | cut -d' ' -f2)"
    [ "$ARCH2" = "$ARCH1" ] && ARCH2=""
    if [ -n "$ARCH1" ] && [ -z "$ARCH2" ]; then
        _detected="$(detect_arch)"
        _det1="$(echo "$_detected" | cut -d' ' -f1)"
        _det2="$(echo "$_detected" | cut -d' ' -f2)"
        [ "$_det1" = "$ARCH1" ] && [ "$_det2" != "$_det1" ] && ARCH2="$_det2"
    fi
    BIN_DIR="$(nuci_get bin_dir)";      [ -n "$BIN_DIR" ] || BIN_DIR="/usr/sbin"
    STATE_DIR="$(nuci_get state_dir)";  [ -n "$STATE_DIR" ] || STATE_DIR="/etc/harbor"
    PORT="$(nuci_get port)";            [ -n "$PORT" ] || PORT="9700"
    AUTO_LUCI="$(nuci_get auto_update_luci)";    [ -n "$AUTO_LUCI" ] || AUTO_LUCI="0"
}

valid_project() {
    case "$1" in harbor-core|luci-app-harbor-file-pro) return 0 ;; *) return 1 ;; esac
}

api_url() {
    local mirror="$1" proj="$2"
    case "$mirror" in
        github)     echo "https://api.github.com/repos/whzhni1/${proj}/releases/latest" ;;
        gitlab)     echo "https://gitlab.com/api/v4/projects/whzhni%2F${proj}/releases" ;;
        gitee)      echo "https://gitee.com/api/v5/repos/whzhni/${proj}/releases" ;;
        cloudflare) echo "https://pub-8a57d35d70d5423aac22a3316867e7ce.r2.dev/${proj}/releases" ;;
        *)          echo "https://api.github.com/repos/whzhni1/${proj}/releases/latest" ;;
    esac
}

mirror_order() {
    local first="$1" m before="" after="" seen=0
    for m in github gitlab gitee cloudflare; do
        if [ "$m" = "$first" ]; then
            seen=1
            continue
        fi
        if [ "$seen" = 1 ]; then after="$after $m"; else before="$before $m"; fi
    done
    printf '%s%s%s' "$first" "$after" "$before"
}

url_mirror() {
    case "$1" in
        https://github.com/*)   echo github ;;
        https://gitlab.com/*)   echo gitlab ;;
        https://gitee.com/*)    echo gitee ;;
        https://pub-*.r2.dev/*) echo cloudflare ;;
    esac
}

pick_mirror() {
    case "$1" in github|gitlab|gitee|cloudflare) echo "$1"; return ;; esac
    case "$MIRROR" in github|gitlab|gitee|cloudflare) echo "$MIRROR" ;; *) echo github ;; esac
}

file_url() {
    local esc
    esc="$(printf '%s' "$2" | sed 's/[][\\.*^$/]/\\&/g')"
    grep -o "https://[^\"']*/${esc}" "$(cache_full "$1")" 2>/dev/null | head -1
}

cache_fresh() {
    local proj="$1" cache mtime now
    cache="$(cache_full "$proj")"
    [ -s "$cache" ] && [ -s "$(cache_slim "$proj")" ] || return 1
    mtime="$(stat -c %Y "$cache" 2>/dev/null || date -r "$cache" +%s 2>/dev/null)"
    case "$mtime" in ''|*[!0-9]*) return 1 ;; esac
    now="$(date +%s)"
    [ "$now" -ge "$mtime" ] && [ $((now - mtime)) -lt "$CACHE_TTL" ]
}

slim_tag() {
    grep -o '"tag":"[^"]*"' "$(cache_slim "$1")" 2>/dev/null | head -1 | cut -d'"' -f4
}

slim_files() {
    grep -o '"filenames":\[[^]]*\]' "$(cache_slim "$1")" 2>/dev/null | head -1 \
        | grep -oE '"[^"]+\.[^"]+"' | tr -d '"'
}

detect_arch() {
    local machine; machine="$(uname -m)"
    case "$machine" in
        x86_64)        echo "x86_64" ;;
        i686)          echo "i686" ;;
        i[3-5]86)      echo "i586" ;;
        aarch64|arm64) echo "aarch64" ;;
        riscv64)       echo "riscv64" ;;
        armv7*)
            grep -q "vfp" /proc/cpuinfo 2>/dev/null \
                && echo "armv7 musleabihf" || echo "armv7 musleabi" ;;
        armv6*|arm1176*)
            grep -q "vfp" /proc/cpuinfo 2>/dev/null \
                && echo "arm musleabihf" || echo "arm musleabi" ;;
        armv5*)        echo "armv5te musleabi" ;;
        mipsel*)       echo "mipsel" ;;
        mips*)         echo "mips" ;;
        *)             echo "$machine" ;;
    esac
}

core_triple() {
    case "$ARCH1 $ARCH2" in
        "x86_64 ")            echo "x86_64-unknown-linux-musl" ;;
        "i686 ")              echo "i686-unknown-linux-musl" ;;
        "i586 ")              echo "i586-unknown-linux-musl" ;;
        "aarch64 ")           echo "aarch64-unknown-linux-musl" ;;
        "riscv64 ")           echo "riscv64gc-unknown-linux-musl" ;;
        "armv7 musleabihf")   echo "armv7-unknown-linux-musleabihf" ;;
        "armv7 musleabi")     echo "armv7-unknown-linux-musleabi" ;;
        "arm musleabihf")     echo "arm-unknown-linux-musleabihf" ;;
        "arm musleabi")       echo "arm-unknown-linux-musleabi" ;;
        "armv5te musleabi")   echo "armv5te-unknown-linux-musleabi" ;;
        "mips ")             echo "mips-unknown-linux-musl" ;;
        "mipsel ")           echo "mipsel-unknown-linux-musl" ;;
        *)                    echo "" ;;
    esac
}

extract_version() {
    sed -n 's/.*\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\).*/\1/p' | head -1
}

installed_version() {
    local proj="$1" raw_ver=""
    load_uci
    case "$proj" in
        harbor-core)
            [ -x "$BIN_DIR/harbor-core" ] || { echo ""; return; }
            "$BIN_DIR/harbor-core" --version 2>/dev/null | extract_version
            ;;
        luci-app-harbor-file-pro)
            case "$PM" in
                apk)  raw_ver="$(apk info luci-app-harbor-file-pro 2>/dev/null | head -1)" ;;
                opkg) raw_ver="$(opkg info luci-app-harbor-file-pro 2>/dev/null | grep '^Version:')" ;;
            esac
            echo "$raw_ver" | extract_version
            ;;
    esac
}

version_newer() {
    local a="$1" b="$2"
    local a1 a2 a3 b1 b2 b3
    a1="${a%%.*}"; a="${a#*.}"
    a2="${a%%.*}"; a="${a#*.}"
    a3="$a"
    b1="${b%%.*}"; b="${b#*.}"
    b2="${b%%.*}"; b="${b#*.}"
    b3="$b"
    [ "$a1" -gt "$b1" ] && return 0
    [ "$a1" -lt "$b1" ] && return 1
    [ "$a2" -gt "$b2" ] && return 0
    [ "$a2" -lt "$b2" ] && return 1
    [ "$a3" -gt "$b3" ] && return 0
    return 1
}

pm_install() {
    local pkg="$1" out="$2"
    case "$PM" in
        apk) apk add --allow-untrusted "$pkg" >>"$out" 2>&1 ;;
        opkg) opkg install "$pkg" >>"$out" 2>&1 ;;
        *) echo "No package manager (apk/opkg) found" >>"$out"; return 1 ;;
    esac
}

install_package() {
    local proj="$1" file="$2" out reason
    out="$(mktemp "$CACHE_DIR/install.XXXXXX")" || out="/dev/null"
    if pm_install "$file" "$out"; then
        cat "$out" >> "$(log_file "$proj")" 2>/dev/null
        rm -f "$out"
        return 0
    fi
    reason="$(grep -v '^[[:space:]]*$' "$out" 2>/dev/null | tail -2 \
        | sed 's/^[[:space:]]*[*]\{0,1\}[[:space:]]*//' | tr '\n\r' '  ' | sed 's/[[:space:]]*$//' | cut -c1-160)"
    cat "$out" >> "$(log_file "$proj")" 2>/dev/null
    rm -f "$out"
    set_status "$proj" "error:Package install failed${reason:+ ($reason)}"
    return 1
}

core_fail() {
    log "$1" "Core install failed: $2"
    set_status "$1" "error:Core install failed ($2)"
}

core_running() {
    pidof harbor-core >/dev/null 2>&1
}

install_core() {
    local proj="$1" archive="$2" fname="$3"
    local staged="$BIN_DIR/harbor-core.new" target="$BIN_DIR/harbor-core" backup="$BIN_DIR/harbor-core.bak"
    local listing had_old=0 waited=0 ver

    rm -f "$staged" "$backup"
    listing="$(tar -tzf "$archive" 2>/dev/null | sed 's|^\./||')"
    if ! echo "$listing" | grep -qx 'harbor-core'; then
        core_fail "$proj" "the archive does not contain a harbor-core binary"
        return 1
    fi
    mkdir -p "$BIN_DIR"
    if ! tar -xOzf "$archive" harbor-core > "$staged" 2>/dev/null || [ ! -s "$staged" ]; then
        rm -f "$staged"
        core_fail "$proj" "cannot extract the archive"
        return 1
    fi
    chmod 755 "$staged"
    if ! "$staged" --version >/dev/null 2>&1; then
        rm -f "$staged"
        core_fail "$proj" "the downloaded binary does not run on this device"
        return 1
    fi

    if [ -f "$target" ] && ! cp -p "$target" "$backup"; then
        rm -f "$staged"
        core_fail "$proj" "cannot back up the current core"
        return 1
    fi
    [ -f "$backup" ] && had_old=1

    /etc/init.d/harbor-core stop >/dev/null 2>&1
    while core_running; do
        waited=$((waited + 1))
        if [ "$waited" -ge 30 ]; then
            rm -f "$staged" "$backup"
            core_fail "$proj" "cannot stop the running service"
            return 1
        fi
        sleep 1
    done

    if ! mv -f "$staged" "$target"; then
        rm -f "$staged"
        [ "$had_old" = 1 ] && mv -f "$backup" "$target"
        /etc/init.d/harbor-core start >/dev/null 2>&1
        core_fail "$proj" "cannot replace the core binary"
        return 1
    fi

    if [ "$(nuci_get enabled)" = "0" ]; then
        log "$proj" "Core installed, the service is disabled in the configuration"
    else
        /etc/init.d/harbor-core start >/dev/null 2>&1
        waited=0
        while ! core_running; do
            waited=$((waited + 1))
            if [ "$waited" -ge 15 ]; then
                /etc/init.d/harbor-core stop >/dev/null 2>&1
                if [ "$had_old" = 1 ]; then
                    mv -f "$backup" "$target"
                else
                    rm -f "$target"
                fi
                /etc/init.d/harbor-core start >/dev/null 2>&1
                core_fail "$proj" "the new core did not start, the previous version was restored"
                return 1
            fi
            sleep 1
        done
    fi

    ver="$(echo "$fname" | extract_version)"
    mkdir -p "$STATE_DIR"
    [ -n "$ver" ] && echo "$ver" > "$STATE_DIR/core-release"
    rm -f "$backup"
    return 0
}

install_asset() {
    local proj="$1" fname="$2" file="$3"
    case "$fname" in
        *.tar.gz|*.tgz) install_core "$proj" "$file" "$fname" ;;
        *)              install_package "$proj" "$file" ;;
    esac
}

verify_download() {
    local proj="$1" tmp="$2"
    local actual
    actual="$(sha256sum "$tmp" 2>/dev/null | cut -d' ' -f1 | tr 'A-F' 'a-f')"
    [ -z "$actual" ] && { log "$proj" "sha256sum unavailable, verification skipped"; return 0; }
    if grep -qiF -- "$actual" "$(cache_full "$proj")" 2>/dev/null; then
        event "$proj" "checksum_passed"
        log "$proj" "Checksum OK (sha256 $(echo "$actual" | cut -c1-16)...)"
        return 0
    fi
    event "$proj" "checksum_failed"
    log "$proj" "Checksum mismatch, sha256 $actual is not in the release information"
    set_status "$proj" "error:Checksum verification failed"
    rm -f "$tmp"
    return 1
}

pick_latest() {
    local proj="$1" arch1="$2" arch2="$3"
    LATEST_TAG="$(slim_tag "$proj")"
    [ -z "$LATEST_TAG" ] && return 1
    LATEST_FILE=""
    local filenames pattern f
    filenames="$(slim_files "$proj")"
    if [ "$proj" = "luci-app-harbor-file-pro" ]; then
        pattern="\.${EXT}\$"
    elif [ -n "$arch2" ]; then
        pattern="${arch1}.*${arch2}[^h]"
    else
        pattern="${arch1}[^e]"
    fi
    f="$(echo "$filenames" | grep -E "$pattern" | grep -v 'i18n' | head -1)"
    [ -n "$f" ] && { LATEST_FILE="$f"; return 0; }
    [ "$proj" = "luci-app-harbor-file-pro" ] && return 1
    LATEST_FILE="$(echo "$filenames" | grep -v 'i18n' | head -1)"
    [ -n "$LATEST_FILE" ]
}

i18n_lang() {
    local lang
    lang="$(nuci_get i18n_lang)"
    [ -n "$lang" ] || lang="$(uci -q get harbor_file_pro.update.lang 2>/dev/null)"
    [ -n "$lang" ] || lang="$(uci -q get luci.main.lang 2>/dev/null | tr '_' '-')"
    case "$lang" in
        ''|*[!a-z0-9-]*) return 0 ;;
    esac
    printf '%s' "$lang"
}

installed_i18n_asset() {
    local proj="$1" filenames pkg slug lang
    filenames="$(slim_files "$proj")"
    case "$PM" in
        apk)  pkg="$(apk info 2>/dev/null | grep '^luci-i18n-harbor-file-pro-' | head -1)" ;;
        opkg) pkg="$(opkg list-installed 2>/dev/null | awk '/^luci-i18n-harbor-file-pro-/{print $1}' | head -1)" ;;
    esac
    if [ -n "$pkg" ]; then
        slug="${pkg##*luci-i18n-harbor-file-pro-}"
        [ -n "$slug" ] || return 0
        echo "$filenames" | grep 'i18n' | grep -F "$slug" | grep -E "\.${EXT}$" | head -1
        return 0
    fi
    lang="$(i18n_lang)"
    [ -n "$lang" ] || return 0
    echo "$filenames" | grep -E "luci-i18n-harbor-file-pro-${lang}[_-][0-9]" | grep -E "\.${EXT}$" | head -1
}

api_unreachable() {
    log "$1" "Cannot reach the release API, please try another mirror"
    set_status "$1" "error:Release API unreachable, please switch mirror"
}

fetch_release() {
    local proj="$1" mirror="$2" url work
    url="$(api_url "$mirror" "$proj")"
    work="$(mktemp "$CACHE_DIR/release-check.XXXXXX")" || return 1
    if curl -fsSL --max-time "$MIRROR_TIMEOUT" --tlsv1.2 "$url" -o "$work" 2>/dev/null \
        && grep -q '"tag_name"' "$work"; then
        cat "$work"
        rm -f "$work"
        return 0
    fi
    rm -f "$work"
    return 1
}

parse_release() {
    local raw="$1" u
    REL_TAG="$(echo "$raw" | grep -o '"tag_name": *"[^"]*"' | head -1 \
        | sed 's/.*"tag_name": *"//; s/"$//; s/^v//')"
    REL_URLS="$(echo "$raw" | grep -o 'https://[^" ]*' \
        | grep -E '\.(tar\.gz|tgz|ipk|apk)$' | grep -v '/archive/' | sort -u)"
    REL_NAMES=""
    for u in $REL_URLS; do
        REL_NAMES="${REL_NAMES:+$REL_NAMES }${u##*/}"
    done
}

fetch_info() {
    RAW="$(fetch_release "$1" "$2")"
    [ -n "$RAW" ] || return 1
    parse_release "$RAW"
    [ -n "$REL_TAG" ] && [ -n "$REL_NAMES" ]
}

release_has_file() {
    case " $REL_NAMES " in *" $1 "*) return 0 ;; esac
    return 1
}

store_release() {
    local proj="$1" raw="$2" n names_json=""
    echo "$raw" > "$(cache_full "$proj")"
    for n in $REL_NAMES; do
        names_json="${names_json:+$names_json, }\"$n\""
    done
    printf '{"releases":[{"tag":"%s","filenames":[%s]}]}' "$REL_TAG" "$names_json" > "$(cache_slim "$proj")"
}

cmd_check() {
    local proj="" mirror="" target="" cur_ver_input="" force=0
    local latest_ver cur_ver upd_avail asset_name asset_url msg f u m note got=0

    while [ "$#" -gt 0 ]; do
        case "$1" in
            --current-version) cur_ver_input="$2"; shift 2 ;;
            --target) target="$2"; shift 2 ;;
            --mirror) mirror="$2"; shift 2 ;;
            --force) force=1; shift ;;
            *)
                if [ -z "$proj" ]; then proj="$1"; else mirror="$1"; fi
                shift
                ;;
        esac
    done

    [ -z "$proj" ] && [ -n "$cur_ver_input$target" ] && proj="harbor-core"
    valid_project "$proj" || return 1
    load_uci
    mirror="$(pick_mirror "$mirror")"

    if [ "$force" = 0 ] && cache_fresh "$proj"; then
        set_status "$proj" "ready:1"
        log "$proj" "Using cached release information"
        parse_release "$(cat "$(cache_full "$proj")" 2>/dev/null)"
    else

    rm -f "$(log_file "$proj")" "$(event_file "$proj")" "$(status_file "$proj")"
    set_status "$proj" "checking"
    event "$proj" "checking_version project=$proj mirror=$mirror"

    set -- $(mirror_order "$mirror")
    while [ "$#" -gt 0 ]; do
        m="$1"
        shift
        note="no mirror left"
        [ "$#" -gt 0 ] && note="trying the next mirror"
        log "$proj" "Checking for updates (mirror: $m)"
        if fetch_info "$proj" "$m"; then
            got=1
            break
        fi
        event "$proj" "api_request_failed project=$proj mirror=$m"
        log "$proj" "No release information from $m within ${MIRROR_TIMEOUT}s, $note"
    done
    [ "$got" = 1 ] || { api_unreachable "$proj"; return 1; }
    store_release "$proj" "$RAW"
    set_status "$proj" "ready:1"
    fi

    latest_ver="$REL_TAG"
    asset_name=""
    asset_url=""
    for u in $REL_URLS; do
        f="${u##*/}"
        case "$f" in
            *"$target"*)
                [ -n "$asset_name" ] || { asset_name="$f"; asset_url="$u"; }
                ;;
        esac
    done
    if [ -n "$target" ] && [ -z "$asset_name" ]; then
        set_status "$proj" "error:No matching target asset"
        return 1
    fi

    cur_ver="$(echo "$cur_ver_input" | extract_version)"
    upd_avail="false"
    if [ -n "$cur_ver" ] && [ -n "$latest_ver" ]; then
        if version_newer "$latest_ver" "$cur_ver"; then
            upd_avail="true"
        fi
    fi

    msg="Already up to date"
    [ "$upd_avail" = "true" ] && msg="Update available"

    printf '{"ok":true,"current_version":"%s","latest_version":"%s","target":"%s","update_available":%s,"installable":true,"asset_version":"%s","asset_url":"%s","asset_name":"%s","message":"%s"}\n' \
        "$cur_ver" "$latest_ver" "$target" "$upd_avail" "$latest_ver" "$asset_url" "$asset_name" "$msg"
}

cmd_download() {
    local proj="$1" tag="$2" fnames="$3"
    valid_project "$proj" || return 1
    load_uci

    rm -f "$(log_file "$proj")"
    set_status "$proj" "downloading"
    event "$proj" "download_prepare tag=$tag"
    log "$proj" "Downloading $tag ($fnames)"

    [ -f "$(cache_full "$proj")" ] || {
        log "$proj" "Version cache missing, please check for updates first"
        set_status "$proj" "error:Please check upstream version first"
        return 1
    }

    local installed="" fname
    for fname in $fnames; do
        case "$fname" in
            *i18n*)
                if _download_and_install "$proj" "$fname"; then
                    installed="${installed:+${installed}, }${fname}"
                else
                    log "$proj" "i18n_skip $fname"
                    event "$proj" "i18n_skip file=$fname"
                fi
                ;;
            *)
                _download_and_install "$proj" "$fname" || return 1
                installed="${installed:+${installed}, }${fname}"
                ;;
        esac
    done
    event "$proj" "installation_complete installed=${installed:-$fnames}"
    set_status "$proj" "done:${installed:-$fnames}"
}

download_progress() {
    local proj="$1" f="$2" hdr="$3" i=0 got total pct
    while [ "$i" -lt $((DOWNLOAD_TIMEOUT + 10)) ]; do
        sleep 1
        i=$((i + 1))
        [ -f "$f" ] || continue
        got="$(wc -c < "$f" 2>/dev/null | tr -d ' ')"
        [ -n "$got" ] || continue
        total="$(grep -i '^content-length:' "$hdr" 2>/dev/null | tail -1 | tr -dc '0-9')"
        if [ -n "$total" ] && [ "$total" -gt 0 ] 2>/dev/null; then
            pct=$(( got * 100 / total ))
            [ "$pct" -gt 100 ] && pct=100
            set_status "$proj" "downloading:${pct}:${got}:${total}"
            [ "$pct" -ge 100 ] && break
        elif [ "$got" -gt 0 ] 2>/dev/null; then
            set_status "$proj" "downloading:-1:${got}:0"
        fi
    done
}

_download_and_install() {
    local proj="$1" fname="$2"
    local cur m url host f hdr rc=0 reason note size progress_pid ok=0
    f="$CACHE_DIR/$fname"
    hdr="$CACHE_DIR/$fname.hdr"
    cur="$(url_mirror "$(file_url "$proj" "$fname")")"

    set -- $(mirror_order "${cur:-$(pick_mirror "")}")
    while [ "$#" -gt 0 ]; do
        m="$1"
        shift
        note="no mirror left"
        [ "$#" -gt 0 ] && note="trying the next mirror"

        if [ "$m" != "$cur" ]; then
            log "$proj" "Refreshing release information (mirror: $m)"
            if ! fetch_info "$proj" "$m"; then
                event "$proj" "api_request_failed project=$proj mirror=$m"
                log "$proj" "No release information from $m within ${MIRROR_TIMEOUT}s, $note"
                continue
            fi
            if ! release_has_file "$fname"; then
                log "$proj" "$m does not list $fname, $note"
                continue
            fi
            store_release "$proj" "$RAW"
            cur="$m"
        fi

        url="$(file_url "$proj" "$fname")"
        host="${url#*://}"
        host="${host%%/*}"
        rm -f "$f" "$hdr"
        log "$proj" "Downloading $fname from $host"
        set_status "$proj" "downloading"

        download_progress "$proj" "$f" "$hdr" &
        progress_pid=$!
        curl -fsSL --connect-timeout 10 --max-time "$DOWNLOAD_TIMEOUT" \
            -D "$hdr" -o "$f" "$url"
        rc=$?
        kill "$progress_pid" 2>/dev/null
        wait "$progress_pid" 2>/dev/null

        if [ "$rc" -eq 0 ] && [ -s "$f" ]; then
            ok=1
            break
        fi
        reason="curl exit $rc"
        [ "$rc" -eq 28 ] && reason="not finished within ${DOWNLOAD_TIMEOUT}s"
        event "$proj" "download_mirror_failed file=$fname mirror=$host return_code=$rc"
        log "$proj" "Download from $host failed ($reason), $note"
    done
    rm -f "$hdr"

    if [ "$ok" != 1 ]; then
        event "$proj" "download_failed file=$fname return_code=$rc"
        log "$proj" "Download failed on every mirror: $fname"
        set_status "$proj" "error:Download failed"
        rm -f "$f"
        return 1
    fi

    size="$(wc -c < "$f" | tr -d ' ')"
    set_status "$proj" "downloading:100:${size}:${size}"
    log "$proj" "Download complete: $fname ($(format_size "$size"))"
    event "$proj" "download_complete file=$fname"

    verify_download "$proj" "$f" || return 1

    event "$proj" "installation_started"
    set_status "$proj" "installing"

    local need_kb avail_kb
    need_kb=$(( size * 3 / 1024 + 512 ))
    avail_kb="$(df -k / 2>/dev/null | awk 'NR==2{print $4}')"
    if [ -n "$avail_kb" ] && [ "$need_kb" -gt "$avail_kb" ]; then
        log "$proj" "Not enough space to install package"
        event "$proj" "insufficient_space"
        set_status "$proj" "error:Not enough storage space"
        rm -f "$f"
        return 1
    fi

    if install_asset "$proj" "$fname" "$f"; then
        log "$proj" "Installed $fname"
        rm -f "$f"
        return 0
    fi
    log "$proj" "Install failed: $fname"
    rm -f "$f"
    return 1
}

auto_update_one() {
    local proj="$1"
    log "$proj" "=== Auto update: $proj ==="
    cmd_check "$proj" "$MIRROR" --force || return 1
    pick_latest "$proj" "$ARCH1" "$ARCH2" || {
        log "$proj" "No release file matching this architecture"
        set_status "$proj" "error:No file for this architecture"
        return 1
    }
    local latest_ver cur_ver
    latest_ver="$(echo "$LATEST_TAG" | extract_version)"
    cur_ver="$(installed_version "$proj")"
    log "$proj" "Installed ${cur_ver:-none}, latest ${latest_ver:-unknown}"
    if [ -n "$cur_ver" ] && [ -n "$latest_ver" ] && [ "$(printf '%s\n' "$cur_ver" "$latest_ver" | sort -V | tail -1)" = "$cur_ver" ]; then
        log "$proj" "Already up to date ($cur_ver)"
        set_status "$proj" "done:Already up to date($cur_ver)"
        return 0
    fi
    log "$proj" "Updating to $LATEST_TAG ($LATEST_FILE)"
    local fnames="$LATEST_FILE" lang_file
    if [ "$proj" = "luci-app-harbor-file-pro" ]; then
        lang_file="$(installed_i18n_asset "$proj")"
        [ -n "$lang_file" ] && fnames="$fnames $lang_file" && log "$proj" "Including language pack $lang_file"
    fi
    cmd_download "$proj" "$LATEST_TAG" "$fnames"
}

cmd_auto_update() {
    load_uci
    wait_for_network || log "auto" "Network still unavailable after 30s, continuing anyway"
    log "auto" "Starting auto update (mirror: $MIRROR, arch: ${ARCH1}${ARCH2:+ $ARCH2})"
    local projects="$*"
    [ -n "$projects" ] || projects="harbor-core luci-app-harbor-file-pro"
    local proj
    for proj in $projects; do
        valid_project "$proj" || continue
        if [ "$proj" = "luci-app-harbor-file-pro" ] && [ "$AUTO_LUCI" != "1" ]; then
            log "$proj" "LuCI auto update disabled, skipping"
            continue
        fi
        auto_update_one "$proj" || true
        log "auto" "$proj -> $(cat "$(status_file "$proj")" 2>/dev/null)"
    done
    log "auto" "Done"
}

TASK_DIR="$CACHE_DIR/tasks"
LOCK_DIR="$CACHE_DIR/update.lock"

valid_task_id() {
    case "$1" in
        ''|*[!A-Za-z0-9_-]*) return 1 ;;
    esac
    [ "${#1}" -le 64 ]
}

json_escape() {
    printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g; s/	/\\t/g' | tr '\n\r' '  '
}

task_file() { echo "$TASK_DIR/$1.meta"; }
task_state_file() { echo "$TASK_DIR/$1.state"; }

lock_alive() {
    [ -d "$LOCK_DIR" ] || return 1
    local pid
    pid="$(cat "$LOCK_DIR/pid" 2>/dev/null)"
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}

claim_lock() {
    mkdir -p "$CACHE_DIR"
    if mkdir "$LOCK_DIR" 2>/dev/null; then
        echo "$$" > "$LOCK_DIR/pid"
        return 0
    fi
    if ! lock_alive; then
        rm -rf "$LOCK_DIR"
        if mkdir "$LOCK_DIR" 2>/dev/null; then
            echo "$$" > "$LOCK_DIR/pid"
            return 0
        fi
    fi
    return 1
}

release_lock() {
    rm -rf "$LOCK_DIR"
}

cmd_start() {
    local task_id="" cur_ver="" target="" mirror="auto"
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --task-id) task_id="$2"; shift 2 ;;
            --current-version) cur_ver="$2"; shift 2 ;;
            --target) target="$2"; shift 2 ;;
            --mirror) mirror="$2"; shift 2 ;;
            *) shift ;;
        esac
    done

    if ! valid_task_id "$task_id"; then
        printf '{"error":"Invalid task_id"}\n'
        return 1
    fi

    mkdir -p "$TASK_DIR"
    local tf sf sig
    tf="$(task_file "$task_id")"
    sf="$(task_state_file "$task_id")"
    sig="${cur_ver}|${target}|${mirror}"

    if [ -f "$tf" ]; then
        if [ "$(cat "$tf" 2>/dev/null)" = "$sig" ]; then
            local st
            st="$(cat "$sf" 2>/dev/null)"
            [ -n "$st" ] || st="queued"
            printf '{"task_id":"%s","state":"%s","message":"Update task accepted"}\n' "$task_id" "$st"
            return 0
        fi
        printf '{"error":"Task ID already exists with different parameters"}\n'
        return 1
    fi

    if ! claim_lock; then
        printf '{"error":"Another update task is already running"}\n'
        return 1
    fi

    printf '%s' "$sig" > "$tf"
    printf 'queued' > "$sf"

    "$0" core-worker "$task_id" </dev/null >/dev/null 2>&1 &
    printf '{"task_id":"%s","state":"queued","message":"Update task accepted"}\n' "$task_id"
    return 0
}

cmd_core_worker() {
    local task_id="$1" tf sf sig cur_ver target mirror
    tf="$(task_file "$task_id")"
    sf="$(task_state_file "$task_id")"
    [ -f "$tf" ] || { release_lock; return 1; }

    echo "$$" > "$LOCK_DIR/pid" 2>/dev/null
    printf 'running' > "$sf"

    sig="$(cat "$tf")"
    cur_ver="${sig%%|*}"; sig="${sig#*|}"
    target="${sig%%|*}"; mirror="${sig#*|}"

    local check_json latest_ver asset_name upd_avail
    check_json="$(cmd_check harbor-core --current-version "$cur_ver" --target "$target" --mirror "$mirror" --force 2>/dev/null)"
    if [ -z "$check_json" ] || ! echo "$check_json" | grep -q '"ok":true'; then
        printf 'failed' > "$sf"
        release_lock
        return 1
    fi

    upd_avail="$(echo "$check_json" | sed -n 's/.*"update_available":\([a-z]*\).*/\1/p')"
    latest_ver="$(echo "$check_json" | sed -n 's/.*"latest_version":"\([^"]*\)".*/\1/p')"
    asset_name="$(echo "$check_json" | sed -n 's/.*"asset_name":"\([^"]*\)".*/\1/p')"

    if [ "$upd_avail" != "true" ]; then
        set_status harbor-core "done:Already up to date(${latest_ver:-$cur_ver})"
        printf 'succeeded' > "$sf"
        release_lock
        return 0
    fi

    if [ -z "$asset_name" ]; then
        set_status harbor-core "error:No matching target asset"
        printf 'failed' > "$sf"
        release_lock
        return 1
    fi

    if cmd_download harbor-core "v${latest_ver}" "$asset_name"; then
        printf 'succeeded' > "$sf"
        release_lock
        return 0
    fi

    printf 'failed' > "$sf"
    release_lock
    return 1
}

cmd_status() {
    local task_id=""
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --task-id) task_id="$2"; shift 2 ;;
            *) [ -z "$task_id" ] && task_id="$1"; shift ;;
        esac
    done

    if ! valid_task_id "$task_id" || [ ! -f "$(task_file "$task_id")" ]; then
        printf '{"error":"Unknown task_id"}\n'
        return 1
    fi

    local tstate raw_st phase="queued" state="queued" progress=0 downloaded=0 total=0 msg="Queued"
    tstate="$(cat "$(task_state_file "$task_id")" 2>/dev/null)"
    raw_st="$(cat "$(status_file harbor-core)" 2>/dev/null)"

    case "$tstate" in
        succeeded)
            phase="done"; state="succeeded"; progress=100
            case "$raw_st" in
                done:*) msg="${raw_st#done:}" ;;
                *) msg="Update complete" ;;
            esac
            ;;
        failed)
            phase="error"; state="failed"; progress=0
            case "$raw_st" in
                error:*) msg="${raw_st#error:}" ;;
                *) msg="Update failed" ;;
            esac
            ;;
        running)
            case "$raw_st" in
                checking)
                    phase="checking"; state="running"; progress=0; msg="Checking for updates" ;;
                ready:*)
                    phase="checking"; state="running"; progress=5; msg="Release information ready" ;;
                downloading)
                    phase="downloading"; state="running"; progress=0; msg="Downloading" ;;
                downloading:*)
                    phase="downloading"; state="running"
                    local rest="${raw_st#downloading:}"
                    progress="${rest%%:*}"; rest="${rest#*:}"
                    downloaded="${rest%%:*}"; total="${rest#*:}"
                    case "$progress" in ''|*[!0-9]*) progress=0 ;; esac
                    case "$downloaded" in ''|*[!0-9]*) downloaded=0 ;; esac
                    case "$total" in ''|*[!0-9]*) total=0 ;; esac
                    msg="Downloading"
                    ;;
                installing)
                    phase="installing"; state="running"; progress=100; msg="Installing" ;;
                done:*)
                    phase="done"; state="succeeded"; progress=100; msg="${raw_st#done:}" ;;
                error:*)
                    phase="error"; state="failed"; progress=0; msg="${raw_st#error:}" ;;
                *)
                    phase="checking"; state="running"; msg="Running" ;;
            esac
            if [ "$state" = "running" ] && ! lock_alive; then
                state="failed"; phase="error"; msg="Update worker interrupted"
            fi
            ;;
    esac

    local log_json="" line
    while IFS= read -r line; do
        [ -n "$line" ] && log_json="${log_json:+$log_json,}\"$(json_escape "$line")\""
    done <<EOF
$(tail -n 20 "$(log_file harbor-core)" 2>/dev/null)
EOF
    printf '{"task_id":"%s","state":"%s","phase":"%s","progress":%s,"downloaded":%s,"total":%s,"message":"%s","log":[%s]}\n' \
        "$task_id" "$state" "$phase" "$progress" "$downloaded" "$total" "$(json_escape "$msg")" "$log_json"
}

case "$1" in
    detect_arch)   detect_arch; exit 0 ;;
    detect_target) load_uci; core_triple; exit 0 ;;
    i18n_asset)    load_uci; installed_i18n_asset "$2"; exit 0 ;;
esac

case "$1" in
    check)                      shift; cmd_check "$@" ;;
    start)                      shift; cmd_start "$@" ;;
    core-worker)                shift; cmd_core_worker "$@" ;;
    status)                     shift; cmd_status "$@" ;;
    download)                   shift; cmd_download "$@" ;;
    core_update)                set_status harbor-core "error:Compatible core updater not yet available"; exit 1 ;;
    installed)                  installed_version "$2"; echo ;;
    auto)                       shift; cmd_auto_update "$@" ;;
    '')                         cmd_auto_update ;;
    *)                          exit 2 ;;
esac
