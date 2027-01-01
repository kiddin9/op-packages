#!/bin/sh
umask 077
LOCKED=0
if [ "${1:-}" = "--locked" ]; then
    LOCKED=1
    shift
fi
TARGET_DIR="${1:-}"
DOWNLOAD_URL="${2:-}"
TARGET_TYPE="${3:-}"
TASK_ID="${4:-}"
RUN_DIR="/var/run/daeuniverse-dashboard"
ROOT_DIR="/etc/daeuniverse"
LOG_FILE="$RUN_DIR/download.log"
STATUS_FILE="$RUN_DIR/download.status"
if [ -n "$TASK_ID" ]; then
    case "$TASK_ID" in *[!A-Fa-f0-9-]*) exit 1 ;; esac
    LOG_FILE="$RUN_DIR/download.log.$TASK_ID"
    STATUS_FILE="$RUN_DIR/download.status.$TASK_ID"
fi
TMP_DIR=""
STAGE_DIR=""
COMMITTED=0
MAX_DOWNLOAD=$((16 * 1024 * 1024))
MAX_EXPANDED=$((64 * 1024 * 1024))

prepare_run_dir() {
    [ ! -L "$RUN_DIR" ] || return 1
    [ -d "$RUN_DIR" ] || mkdir -m 700 "$RUN_DIR" || return 1
    [ "$(ucode -e 'import { stat } from "fs"; let dir = stat(ARGV[0]); if (!dir) exit(1); print(dir.uid);' -- "$RUN_DIR")" = "$(id -u)" ] || return 1
    chmod 700 "$RUN_DIR"
}

if [ "${1:-}" = "--prepare" ]; then
    prepare_run_dir
    exit $?
fi

prepare_run_dir || exit 1
for state in download.log download.status download.lock; do
    [ ! -L "$RUN_DIR/$state" ] || exit 1
done
# The worker inherits the same lock, so it stays held if the parent is killed.
if [ "$LOCKED" = 0 ]; then
    # shellcheck disable=SC2016 # The child shell expands its own positional parameters.
    exec ucode -e '
        import { open, writefile } from "fs";
        let lock = open(ARGV[0], "a", 0600);
        if (!lock) exit(1);
        if (!lock.lock("xn")) {
            if (ARGV[6]) writefile(ARGV[5] + "/download.status." + ARGV[6], "BUSY");
            exit(1);
        }
        let rc = system(["/bin/sh", ARGV[1], "--locked", ARGV[2], ARGV[3], ARGV[4], ARGV[6]]);
        // Repair abrupt worker exits before releasing the parent lock.
        if (rc != 0)
            system(["/bin/sh", "-c", "tmp=$(mktemp \"$1/status.XXXXXX\") && printf \"FAILED\\n\" > \"$tmp\" && mv -f \"$tmp\" \"$1/download.status$2\"", "sh", ARGV[5], ARGV[6] ? "." + ARGV[6] : ""]);
        exit(rc);
    ' -- "$RUN_DIR/download.lock" "$0" "$TARGET_DIR" "$DOWNLOAD_URL" "$TARGET_TYPE" "$RUN_DIR" "$TASK_ID"
fi
# The exclusive lock means no active task record can be removed here.
find "$RUN_DIR" -maxdepth 1 -type f -mtime +1 \
    \( -name 'download.status.*' -o -name 'download.log.*' \) \
    -exec rm -f {} \; 2>/dev/null || true
: > "$LOG_FILE" || exit 1
log() { printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$LOG_FILE"; }
set_status() {
    local status_tmp
    status_tmp=$(mktemp "$RUN_DIR/status.XXXXXX") || return 1
    printf '%s\n' "$1" > "$status_tmp" && mv -f "$status_tmp" "$STATUS_FILE"
}
fail() { log "Error: $1"; set_status FAILED; exit 1; }
cleanup() {
    if [ -n "$STAGE_DIR" ]; then
        if [ "$COMMITTED" = 0 ] && [ -d "$STAGE_DIR/old" ]; then
            if [ ! -e "$TARGET_DIR" ] && [ ! -L "$TARGET_DIR" ]; then
                mv "$STAGE_DIR/old" "$TARGET_DIR" || log "Rollback failed; old dashboard preserved at $STAGE_DIR/old"
            fi
        fi
        # Keep the backup when rollback fails.
        if [ "$COMMITTED" = 1 ] || [ ! -d "$STAGE_DIR/old" ]; then
            rm -rf "$STAGE_DIR"
        fi
    fi
    [ -z "$TMP_DIR" ] || rm -rf "$TMP_DIR"
}
trap cleanup EXIT
trap 'fail "Interrupted"' HUP INT TERM

[ -n "$TARGET_DIR" ] && [ -n "$DOWNLOAD_URL" ] || fail 'Usage: download_dashboard.sh <target-dir> <archive-url> [target-type]'
case "$TARGET_DIR" in "$ROOT_DIR"/*) ;; *) fail 'Invalid target directory' ;; esac
base=${TARGET_DIR#"$ROOT_DIR"/}
base=${base%/}
case "$base" in ''|.*|honk|dae|*[!A-Za-z0-9._-]*) fail 'Invalid or reserved dashboard directory' ;; esac
[ ! -L "$ROOT_DIR" ] || fail 'Configuration root is a symlink'
mkdir -p "$ROOT_DIR" || fail 'Cannot create configuration root'
TARGET_DIR="$ROOT_DIR/$base"
[ ! -L "$TARGET_DIR" ] || fail 'Dashboard target is a symlink'
[ ! -e "$TARGET_DIR" ] || [ -d "$TARGET_DIR" ] || fail 'Dashboard target is not a directory'
TMP_DIR=$(mktemp -d "$RUN_DIR/work.XXXXXX") || fail 'Cannot create private workspace'
set_status DOWNLOADING || exit 1

# Keep 1 MiB available for status, logs and filesystem metadata.
available_kib() {
    df -Pk "$1" | awk 'NR == 2 && $4 ~ /^[0-9]+$/ { printf "%.0f\n", ($4 > 1024 ? $4 - 1024 : 0) }'
}

download_file() {
    local url="$1" output="$2" free_kib limit="$MAX_DOWNLOAD"
    free_kib=$(available_kib "$TMP_DIR")
    [ -n "$free_kib" ] && [ "$free_kib" -gt 0 ] || return 1
    if [ "$free_kib" -lt $((limit / 1024)) ]; then limit=$((free_kib * 1024)); fi
    case "$url" in https://?*) ;; *) log 'HTTPS URL required'; return 1 ;; esac
    curl -sS -f -L --proto '=https' --proto-redir '=https' \
        --max-filesize "$limit" --connect-timeout 15 --max-time 180 -o "$output" "$url" >> "$LOG_FILE" 2>&1
}

AUTO_DOONA=0
case "$DOWNLOAD_URL" in
    https://github.com/Zakkaus/doona|https://github.com/Zakkaus/doona/|https://ghfast.top/https://github.com/Zakkaus/doona|https://ghproxy.net/https://github.com/Zakkaus/doona)
        AUTO_DOONA=1
        PREFIX="${DOWNLOAD_URL%%https://github.com/*}"
        . /usr/share/daeuniverse/release_asset.sh
        DOWNLOAD_URL=$(doona_release_url "${TARGET_TYPE:-doona}" "$PREFIX" "$TMP_DIR" 2>> "$LOG_FILE") || fail 'Cannot resolve release asset'
        ;;
esac

# URLs may have no extension or end with a query string.
ARCHIVE_FILE="$TMP_DIR/package"
download_file "$DOWNLOAD_URL" "$ARCHIVE_FILE" && [ -s "$ARCHIVE_FILE" ] || fail 'Download failed or empty archive'
set_status EXTRACTING || exit 1
EXTRACT_DIR="$TMP_DIR/extracted"
mkdir "$EXTRACT_DIR" || fail 'Cannot create extraction directory'
# Return the declared payload size before writing any archive members.
archive_bytes() {
    LC_ALL=C awk -v field="$1" -v max="$MAX_EXPANDED" '
        /^[-d]/ {
            if ($field !~ /^[0-9]+$/ || ++entries > 4096) exit 1
            total += $field
            if (total > max) exit 1
        }
        END { if (!entries) exit 1; print total + 0 }
    ' "$TMP_DIR/types"
}

check_space() {
    local free_kib
    free_kib=$(available_kib "$1")
    [ -n "$free_kib" ] && [ "$free_kib" -ge "$2" ]
}

magic=$(ucode -e 'import { readfile } from "fs"; let bytes = readfile(ARGV[0], 4); if (!bytes) exit(1); print(hexenc(bytes));' -- "$ARCHIVE_FILE") || fail 'Cannot inspect archive'
case "$magic" in
    1f8b08*)
        tar -tzf "$ARCHIVE_FILE" > "$TMP_DIR/names" 2>> "$LOG_FILE" &&
        tar -tvzf "$ARCHIVE_FILE" > "$TMP_DIR/types" 2>> "$LOG_FILE" || fail 'Invalid tar archive'
        # BusyBox displays hard links with regular-file mode and " -> target".
        awk '(substr($0,1,1) != "-" && substr($0,1,1) != "d") || / -> | link to / { exit 1 }' "$TMP_DIR/types" || fail 'Archive contains links or special files'
        size_field=3
        format=tar ;;
    504b0304|504b0506)
        /usr/bin/unzip -Z -1 "$ARCHIVE_FILE" > "$TMP_DIR/names" 2>> "$LOG_FILE" &&
        /usr/bin/unzip -Z -l "$ARCHIVE_FILE" > "$TMP_DIR/types" 2>> "$LOG_FILE" || fail 'Invalid zip archive (InfoZIP required)'
        # BusyBox ash may otherwise select its built-in unzip, which lacks -Z.
        awk '
            NR == FNR { expected++; next }
            # DOS attributes use seven characters; accept only regular files and directories.
            ($3 == "fat" || $3 == "ntf") && $1 ~ /^[-d]r[w-][x-][a-][h-][s-]$/ { count++; next }
            length($1) == 10 {
                if ($1 !~ /^[-d][rwxstST-]+$/) exit 1
                count++
            }
            END { if (!count || count != expected) exit 1 }
        ' "$TMP_DIR/names" "$TMP_DIR/types" || fail 'Zip contains links, special files or unknown modes'
        size_field=4
        format=zip ;;
    *) fail 'Unsupported archive format' ;;
esac
awk '
    $0 ~ /[[:cntrl:]]/ || substr($0,1,1) == "/" { exit 1 }
    { n=split($0, parts, "/"); for (i=1;i<=n;i++) if (parts[i] == "..") exit 1; count++ }
    END { if (!count) exit 1 }
' "$TMP_DIR/names" || fail 'Unsafe archive member path'
bytes=$(archive_bytes "$size_field") || fail 'Archive exceeds size or entry limit, or contains an invalid size'
required_kib=$(( (bytes + 1023) / 1024 ))
check_space "$EXTRACT_DIR" "$required_kib" || fail 'Insufficient space to extract dashboard'
if [ "$format" = tar ]; then
    tar -xzf "$ARCHIVE_FILE" -C "$EXTRACT_DIR" >> "$LOG_FILE" 2>&1 || fail 'Failed to extract tar archive'
else
    /usr/bin/unzip -oq "$ARCHIVE_FILE" -d "$EXTRACT_DIR" >> "$LOG_FILE" 2>&1 || fail 'Failed to extract zip archive'
fi
find "$EXTRACT_DIR" ! -type d ! -type f > "$TMP_DIR/unsafe" || fail 'Cannot inspect extracted archive'
[ ! -s "$TMP_DIR/unsafe" ] || fail 'Extracted archive contains links or special files'
DEPLOY_SRC="$EXTRACT_DIR"
if [ ! -f "$DEPLOY_SRC/index.html" ] && [ -f "$EXTRACT_DIR/dist/index.html" ]; then
    DEPLOY_SRC="$EXTRACT_DIR/dist"
elif [ ! -f "$DEPLOY_SRC/index.html" ]; then
    find "$EXTRACT_DIR" -maxdepth 3 -type f -name index.html > "$TMP_DIR/indexes" || fail 'Cannot inspect dashboard entries'
    [ "$(wc -l < "$TMP_DIR/indexes")" -eq 1 ] || fail 'Expected a single dashboard index.html'
    IFS= read -r index < "$TMP_DIR/indexes" || fail 'Cannot read dashboard entry'
    DEPLOY_SRC=${index%/*}
fi
# Keep staging on the target filesystem for rename.
# Recheck after extraction: /var/run and /etc can share a filesystem.
check_space "$ROOT_DIR" "$required_kib" || fail 'Insufficient space to stage dashboard'
STAGE_DIR=$(mktemp -d "$ROOT_DIR/.dashboard.XXXXXX") || fail 'Cannot create staging directory'
mkdir "$STAGE_DIR/new" || fail 'Cannot create staged dashboard'
cp -R "$DEPLOY_SRC/." "$STAGE_DIR/new/" || fail 'Failed to copy complete dashboard'
[ -f "$STAGE_DIR/new/index.html" ] && [ ! -L "$STAGE_DIR/new/index.html" ] || fail 'Staged index.html missing'
if [ "$AUTO_DOONA" = 1 ]; then
    doona_check_update "$DOWNLOAD_URL" "$TARGET_DIR" "$STAGE_DIR/new" 2>> "$LOG_FILE" ||
        fail 'Doona version check failed; keeping the installed dashboard'
fi
find "$STAGE_DIR/new" -type d -exec chmod 755 {} + &&
find "$STAGE_DIR/new" -type f -exec chmod 644 {} + || fail 'Cannot set dashboard permissions'
if [ -d "$TARGET_DIR" ]; then
    mv "$TARGET_DIR" "$STAGE_DIR/old" || fail 'Cannot preserve old dashboard'
fi
mv "$STAGE_DIR/new" "$TARGET_DIR" || fail 'Cannot install staged dashboard; restoring backup'
COMMITTED=1
log 'Installed successfully.'
set_status SUCCESS || exit 1
exit 0
