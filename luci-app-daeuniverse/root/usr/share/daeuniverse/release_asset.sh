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
    curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 \
        --connect-timeout 10 --max-time 30 -o "$workdir/release.html" \
        "${prefix}https://github.com/Zakkaus/doona/releases" || return 1
    tag=$(sed -n 's|.*src="https://github.com/Zakkaus/doona/releases/expanded_assets/\([^" ]*\)".*|\1|p' "$workdir/release.html" | head -n 1)
    case "$tag" in ''|*[!A-Za-z0-9._+-]*) echo 'Release tag missing or invalid' >&2; return 1 ;; esac
    curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 \
        --connect-timeout 10 --max-time 30 -o "$workdir/assets.html" \
        "${prefix}https://github.com/Zakkaus/doona/releases/expanded_assets/$tag" || return 1
    sed -n 's|.*href="\(/Zakkaus/doona/releases/download/[^" ]*\)".*|\1|p' "$workdir/assets.html" |
        sort -u | grep -E "/${asset_pattern}v?[0-9][A-Za-z0-9.+_-]*\.tar\.gz$" |
        grep -Ev 'fonts|precompressed' > "$workdir/assets" || true
    [ "$(wc -l < "$workdir/assets")" -eq 1 ] || { echo 'Expected one matching release asset' >&2; return 1; }
    printf '%shttps://github.com%s\n' "$prefix" "$(cat "$workdir/assets")"
)
