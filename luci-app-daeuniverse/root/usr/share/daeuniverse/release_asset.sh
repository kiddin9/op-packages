# GitHub may list rc.9 before rc.10. Compare SemVer identifiers without
# relying on GNU sort -V (not always available on OpenWrt).
doona_order_tags() {
    LC_ALL=C awk -v mode="${1:-}" '
        function newer(a, b,    x, y, nx, ny, i, xn, yn) {
            if (b == "") return 1
            nx = split(a, x, /[.]/)
            ny = split(b, y, /[.]/)
            for (i = 1; i <= nx && i <= ny; i++) {
                if ("x" x[i] == "x" y[i]) continue
                xn = (x[i] ~ /^[0-9]+$/)
                yn = (y[i] ~ /^[0-9]+$/)
                if (xn != yn) return yn
                if (xn && length(x[i]) != length(y[i])) return length(x[i]) > length(y[i])
                return ("x" x[i] > "x" y[i])
            }
            # A final release outranks its prereleases; otherwise longer wins.
            if (nx == 3 || ny == 3) return nx < ny
            return nx > ny
        }
        /^v?[0-9]+[.][0-9]+[.][0-9]+(-[0-9A-Za-z-]+([.][0-9A-Za-z-]+)*)?([+][0-9A-Za-z-]+([.][0-9A-Za-z-]+)*)?$/ {
            tag = $0
            sub(/^v/, "")
            sub(/[+].*$/, "")
            # Accept both rc.10 and rc10 without rewriting the download tag.
            if (/^[0-9.]+-alpha[0-9]+([.]|$)/) sub(/-alpha/, "-alpha.")
            if (/^[0-9.]+-beta[0-9]+([.]|$)/) sub(/-beta/, "-beta.")
            if (/^[0-9.]+-rc[0-9]+([.]|$)/) sub(/-rc/, "-rc.")
            sub(/-/, ".")
            if (/(^|[.])0[0-9]+([.]|$)/) next
            if (mode == "canonical") { print $0; next }
            if (seen[tag]++) next
            for (i = ++n; i > 1 && newer($0, versions[i-1]); i--) {
                versions[i] = versions[i-1]; tags[i] = tags[i-1]
            }
            versions[i] = $0; tags[i] = tag
        }
        END { for (i = 1; i <= n; i++) print tags[i] }
    '
}

doona_version_key() {
    printf '%s\n' "$1" | doona_order_tags canonical
}

doona_latest_tag() {
    doona_order_tags | sed -n '1p'
}

# Both the API and the release page must describe an exact upstream package.
doona_asset_paths() {
    awk -F/ -v name="$1" '
        { sub(/^https:\/\/github[.]com\//, "/"); gsub(/%2[Bb]/, "+") }
        NF == 7 && /^\/Zakkaus\/doona\/releases\/download\// && $6 ~ /^[0-9A-Za-z.+-]+$/ {
            version = $6; sub(/^v/, "", version)
            if ($7 == name version ".tar.gz" || $7 == name "v" version ".tar.gz") print
        }
    ' | sort -u
}

# jsonfilter is provided by OpenWrt. Hosts without either parser use HTML.
doona_api_urls() {
    if command -v jsonfilter >/dev/null 2>&1; then
        jsonfilter -i "$1" -e '@[@.draft=false].assets[@.state="uploaded"].browser_download_url'
    elif command -v jq >/dev/null 2>&1; then
        jq -r '.[] | select(.draft == false) | .assets[] | select(.state == "uploaded") | .browser_download_url' "$1"
    else
        return 1
    fi
}

# These helpers run inside the resolver subshell, using its private workdir.
# Bound all metadata requests together, including HTML fallback.
doona_now() {
    local seconds rest
    if read -r seconds rest 2>/dev/null < /proc/uptime; then
        echo "${seconds%%.*}"
    else
        date +%s
    fi
}

doona_fetch() {
    local remaining
    remaining=$((deadline - $(doona_now)))
    [ "$remaining" -gt 0 ] || { echo "Doona release lookup timed out" >&2; return 1; }
    [ "$remaining" -le 25 ] || remaining=25
    curl -fsSL --proto '=https' --proto-redir '=https' \
        --connect-timeout 8 --max-time "$remaining" --max-filesize 4194304 \
        -D "$workdir/headers" -o "$workdir/page" "$prefix$1"
}

doona_select_asset() {
    awk -F/ -v tag="$1" '$6 == tag' "$workdir/assets" > "$workdir/selected" || return 1
    [ -s "$workdir/selected" ]
}

doona_from_api() {
    command -v jsonfilter >/dev/null 2>&1 || command -v jq >/dev/null 2>&1 || return 1
    : > "$workdir/urls" || return 1
    for page in 1 2 3; do
        doona_fetch "https://api.github.com/repos/Zakkaus/doona/releases?per_page=30&page=$page" || return 1
        doona_api_urls "$workdir/page" >> "$workdir/urls" || return 1
        grep -qi '^link:.*rel="next"' "$workdir/headers" || break
    done
    doona_asset_paths "$asset_pattern" < "$workdir/urls" > "$workdir/assets" || return 1
    tag=$(cut -d/ -f6 "$workdir/assets" | doona_latest_tag) || return 1
    [ -n "$tag" ] || return 1
    doona_select_asset "$tag"
}

doona_from_html() {
    : > "$workdir/tags" || return 1
    for suffix in "" "?page=2" "?page=3"; do
        doona_fetch "https://github.com/Zakkaus/doona/releases$suffix" || return 1
        grep -oE '/Zakkaus/doona/releases/expanded_assets/[0-9a-zA-Z.+-]+' "$workdir/page" |
            cut -d/ -f6 >> "$workdir/tags" || return 1
        grep -q 'rel="next"' "$workdir/page" || break
    done
    doona_order_tags < "$workdir/tags" > "$workdir/sorted" || return 1
    while IFS= read -r tag; do
        doona_fetch "https://github.com/Zakkaus/doona/releases/expanded_assets/$tag" || return 1
        { grep -oE '/Zakkaus/doona/releases/download/[^" <>]+' "$workdir/page" || :; } |
            doona_asset_paths "$asset_pattern" > "$workdir/assets" || return 1
        doona_select_asset "$tag" && return 0
    done < "$workdir/sorted"
    return 1
}

doona_release_url() (
    edition=$1
    prefix=$2
    workdir=$3
    case "$edition" in
        doona) asset_pattern='doona-' ;;
        doona_lite|doona-lite) asset_pattern='doona-lite-' ;;
        *) echo 'Invalid Doona edition' >&2; return 1 ;;
    esac
    case "$prefix" in ''|https://ghfast.top/|https://ghproxy.net/) ;; *) echo 'Invalid release mirror' >&2; return 1 ;; esac
    deadline=$(($(doona_now) + 75))
    if ! doona_from_api && ! doona_from_html; then
        echo "No matching Doona release for $edition" >&2
        return 1
    fi
    [ "$(wc -l < "$workdir/selected")" -eq 1 ] || { echo 'Ambiguous Doona assets' >&2; return 1; }
    printf '%shttps://github.com%s\n' "$prefix" "$(cat "$workdir/selected")"
)

# Older dashboards have no local receipt. Read their bundled UI version.
doona_installed_tag() {
    [ ! -L "$1/.doona-version" ] || return 1
    if [ -f "$1/.doona-version" ]; then
        head -n 1 "$1/.doona-version" | doona_latest_tag
        return
    fi
    { grep -hoE '(versionText|doona):"v?[0-9][0-9a-zA-Z.+-]*"' "$1"/assets/index-*.js 2>/dev/null || :; } |
        cut -d'"' -f2 | doona_latest_tag
}

# Only automatic updates use this check. Do not replace the live directory
# until the selected tag and the extracted dashboard have been checked.
doona_check_update() (
    tag_url=${1%/*}
    candidate=${tag_url##*/}
    installed=$(doona_installed_tag "$2") || return 1
    incoming=$(doona_installed_tag "$3") || return 1
    if [ -n "$incoming" ] && [ "$(doona_version_key "$incoming")" != "$(doona_version_key "$candidate")" ]; then
        echo "Doona archive version $incoming does not match $candidate" >&2
        return 1
    fi
    # Equal versions retain their input order; a reinstall is not a downgrade.
    best=$(printf '%s\n' "$candidate" "$installed" | doona_latest_tag) || return 1
    if [ "$best" != "$candidate" ]; then
        echo "Refusing Doona downgrade from $installed to $candidate" >&2
        return 1
    fi
    # Preserve a version for future comparisons if the UI build format changes.
    if [ -z "$incoming" ]; then
        [ ! -e "$3/.doona-version" ] || return 1
        printf '%s\n' "$candidate" > "$3/.doona-version" || return 1
    fi
)
