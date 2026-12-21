#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
set -eu
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
python3 - "$ROOT" <<'PY'
from pathlib import Path
import re
import sys
root = Path(sys.argv[1])
ui = (root/'frontend/src/pages/AppsPage.tsx').read_text()
types = (root/'frontend/src/types/apps.ts').read_text()
route = (root/'frontend/src/utils/appsWebUi.ts').read_text()
catalog = (root/'root/usr/share/rpcd/ucode/smartsafehub/apps.uc').read_text()
manager = (root/'root/usr/libexec/smartsafehub-apps-manager').read_text()
status = (root/'root/usr/share/rpcd/ucode/smartsafehub/apps-manager.uc').read_text()
assert "target={app.id === 'jarbis' ? '_self' : '_blank'}" in ui and 'rel="noopener noreferrer"' in ui
assert "app.id === 'jarbis' ? '스마트홈 열기'" in ui
assert 'approvedAppPath(app.id, app.webUi)' in ui and 'state?.webUiReady' in ui
assert '웹 UI 미설치' in ui and '설치 마무리' in ui
assert 'onClick={() => dismissJob(jobKey)}' in ui
assert 'useState<string | null>(readDismissedAppsJob)' in ui
assert 'window.setTimeout(() => dismissJob(jobKey), 7000)' in ui
assert 'webUiReady?: boolean' in types and 'webUi?:' in types
assert 'operationId: string' in types
assert 'updateAvailable?: boolean' in types
assert "updateAvailable: fields[5] == '1'" in status
assert 'length(fields) < 7 || length(fields) > 9' in status
# Only the current worker's nonce-bearing operation IDs identify a notice.
assert r'^[0-9]{1,12}-[0-9]{1,12}-[0-9a-f]{16}$' in status
assert 'od -An' not in manager
assert "if (webUi.type !== 'luci')" in route
assert "webUi.type === 'smartsafehub'" in route and "webUi.path === '#smarthome'" in route
assert "'/cgi-bin/luci/admin/services/nlbw/display'" in catalog
assert 'luci_web_ui_path(item.web_ui.path)' in catalog
assert 'luci-app-nlbwmon' in manager
# Hub-approved Wake-on-LAN must route only to its matching LuCI app, never
# another administrator view or to the backend etherwake executable.
assert "id == 'wake-on-lan'" in catalog
assert "item?.web_ui?.package == 'luci-app-wol'" in catalog
assert "item?.web_ui?.path == '/cgi-bin/luci/admin/services/wol'" in catalog
assert '[ "$id" = wake-on-lan ]' in manager
assert 'web_ui.package")" = luci-app-wol' in manager
assert 'web_ui.path")" = /cgi-bin/luci/admin/services/wol' in manager
assert 'rm -f "$LUCI_INDEX_CACHE"' in manager
assert 'approved_primary_package' in manager
assert 'reported="$(field "$CATALOG" "@.apps[$idx].web_ui.package")"' in manager
assert 'rm -f "$LUCI_INDEX_CACHE"' in manager
category = (root/'frontend/src/components/AppsCategoryIcon.tsx').read_text()
page = (root/'frontend/src/pages/AppsPage.tsx').read_text()
assert "case 'utilities': return 'utilities'" in category
assert "case 'utilities': return <WrenchIcon" in category
assert "{ id: 'utilities', label: '도구' }" in page
assert "case 'other': return <CircleEllipsisIcon" in category
assert "default: return <CircleEllipsisIcon" in category
assert "{ id: 'other', label: '기타' }" in page

assert "id == 'retro-arcade'" in catalog and "item?.web_ui?.path == '/retro-arcade/'" in catalog
assert "id == 'arcdrop'" in catalog and "item?.web_ui?.path == '/arcdrop/'" in catalog
assert "smartsafehub-app-arcdrop" in manager and '/arcdrop/index.html' in manager
assert "webUi.type === 'static'" in route and "webUi.path === `/${id}/`" in route
assert "id == 'jarbis'" in catalog and "path = '#smarthome'" in catalog
assert "static_app_id(id)" in catalog and "static_app_ready" in manager
assert 'smartsafehub-app-retro-arcade' in manager
assert 'SMARTSAFEHUB_APPS_WEB_ROOT' in manager
assert "{ id: 'entertainment', label: '엔터테인먼트' }" in ui
assert 'web_ui_package "$id" "$idx"' in manager
assert "webUiReady: fields[4] == '1'" in status
allowed = re.compile(r'^/cgi-bin/luci/admin/[a-z0-9_-]+(?:/[a-z0-9_-]+)*$')
assert allowed.fullmatch('/cgi-bin/luci/admin/services/nlbw/display')
for bad in ('https://evil.example/', '//evil.example/', '/cgi-bin/luci/admin/../logout',
            '/cgi-bin/luci/admin/%2e%2e', '/cgi-bin/luci/admin/services/x?url=http',
            '/cgi-bin/luci/admin/services/x#fragment', '/cgi-bin/luci/admin//services/x'):
    assert not allowed.fullmatch(bad), bad
PY
# Check TypeScript helper without producing frontend build files.
if command -v tsc >/dev/null 2>&1; then
 tsc --noEmit --skipLibCheck --target es2020 "$ROOT/frontend/src/utils/appsWebUi.ts"
fi
echo 'PASS: Apps secure new-tab launch and notification contracts'

# Exercise production shell functions, including ownership evidence, without
# invoking APK install or requiring a real router filesystem.
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT HUP INT TERM
MANAGER="$ROOT/root/usr/libexec/smartsafehub-apps-manager"
for function in valid_id valid_package valid_version static_app_id static_app_ready web_ui_package status; do
 awk "/^${function}\\(\\)/,/^}/" "$MANAGER" >> "$TMP/functions.sh"
done
(
 . "$TMP/functions.sh"
 export SMARTSAFEHUB_APPS_WEB_ROOT="$TMP/www"
 export SMARTSAFEHUB_APPS_PACKAGE_LIST_DIR="$TMP/lists"
 mkdir -p "$TMP/www/future-game" "$TMP/lists"
 CATALOG="$TMP/catalog.json"
 field() {
  case "$2" in
   *.web_ui.type) printf '%s\n' "$kind";;
   *.web_ui.path) printf '%s\n' "$path";;
   *.web_ui.package) printf '%s\n' "$pkg";;
   *.packages\[0\].name) printf '%s\n' "$pin";;
  esac
 }
 kind=static; path=/future-game/; pkg=future-game; pin=future-game
 [ "$(web_ui_package future-game 0)" = future-game ]
 ! static_app_ready future-game future-game || exit 1
 printf '<html>Game</html>\n' > "$TMP/www/future-game/index.html"
 ! static_app_ready future-game future-game || exit 1
 printf '/www/future-game/index.html\n' > "$TMP/lists/future-game.list"
 static_app_ready future-game future-game || exit 1
 for path in //evil.example/ /arcdrop/ /future-game/../ /future-game/%2e%2e/ '/future-game/?x=1'; do
  ! web_ui_package future-game 0 || exit 1
 done
 path=/future-game/; pin=other
 ! web_ui_package future-game 0 || exit 1
 pin=other; pkg=other
 ! web_ui_package future-game 0 || exit 1
 for slug in cgi-bin luci-static luci ubus smartsafehub; do
  path="/$slug/"; pkg="$slug"; pin="$slug"
  ! web_ui_package "$slug" 0 || exit 1
 done
 path=/future-game/; pkg=future-game; pin=future-game
 printf '/www/other/index.html\n' > "$TMP/lists/future-game.list"
 ! static_app_ready future-game future-game || exit 1
 printf '/www/future-game/index.html\n' > "$TMP/lists/future-game.list"
 mv "$TMP/www/future-game/index.html" "$TMP/other.html"
 ln -s "$TMP/other.html" "$TMP/www/future-game/index.html"
 ! static_app_ready future-game future-game || exit 1
 rm "$TMP/www/future-game/index.html"
 mv "$TMP/other.html" "$TMP/www/future-game/index.html"
 mv "$TMP/www/future-game" "$TMP/other-dir"
 ln -s "$TMP/other-dir" "$TMP/www/future-game"
 ! static_app_ready future-game future-game || exit 1
 # Use the actual status() path that drives webUiReady in RPC, rather
 # than just the individual validators. Mock only unrelated APK operations.
 rm "$TMP/www/future-game"
 mv "$TMP/other-dir" "$TMP/www/future-game"
 RUNTIME="$TMP/runtime"; OWNED="$TMP/owned"
 mkdir -p "$RUNTIME" "$OWNED"
 : > "$CATALOG"
 catalog_ids() { printf '%s\n' future-game; }
 owned_manifest() { printf '%s/%s\n' "$OWNED" "$1"; }
 installed() { [ "$1" = future-game ] && [ "$package_installed" = 1 ]; }
 installed_version() { printf '%s\n' 1.0.0-r1; }
 extract_pins() { return 1; }
 version_is_newer() { return 1; }
 check_status() {
  status
  [ "$(awk -F '\t' '{print $2 ":" $5}' "$RUNTIME/apps-status.tsv")" = "$1" ]
 }
 package_installed=0
 check_status 0:0 || exit 1
 package_installed=1
 check_status 1:1 || exit 1
 rm "$TMP/lists/future-game.list"
 check_status 1:0 || exit 1
 printf '/www/future-game/index.html\n' > "$TMP/lists/future-game.list"
 path=/other/
 check_status 1:0 || exit 1
 path=/future-game/
 check_status 1:1 || exit 1
 kind=none; path=''; pkg=''; pin=luci-app-nlbwmon
 ! web_ui_package network-usage-monitor 0 || exit 1
 kind=''
 [ "$(web_ui_package network-usage-monitor 0)" = luci-app-nlbwmon ]
)
printf '%s\n' 'PASS: generic static launch package and file ownership validation'

# In CI, execute the actual ucode parser, not a second implementation.
if command -v ucode >/dev/null 2>&1; then
 cp "$ROOT/root/usr/share/rpcd/ucode/smartsafehub/apps.uc" "$TMP/apps.uc"
 cat > "$TMP/fs.uc" <<'UC'
export function readfile(path) { return null; };
UC
 cat > "$TMP/core.uc" <<'UC'
export function success(value) { return value; };
export function failure(code, message) { return null; };
UC
 cat > "$TMP/rpc-jobs.uc" <<'UC'
export function ensure_job(name) { return null; };
export function job_state(name) { return {}; };
export function request_job(name) { return null; };
UC
 cat > "$TMP/test-launch.uc" <<'UC'
import { approved_web_ui } from './apps.uc';
function check(id, kind, path, pkg, pinned, expected) {
 const item = { web_ui: { type: kind, path: path, package: pkg }, packages: [{ name: pinned }] };
 const actual = approved_web_ui(item, id);
 if ((actual?.path ?? null) !== expected) {
  printf('FAIL: launch %s: %J expected %J\n', id, actual, expected);
  exit(1);
 }
}
check('merge-it', 'static', '/merge-it/', 'merge-it', 'merge-it', '/merge-it/');
check('future-game', 'static', '/future-game/', 'smartsafehub-app-future-game', 'smartsafehub-app-future-game', '/future-game/');
check('merge-it', 'static', '/retro-arcade/', 'merge-it', 'merge-it', null);
check('merge-it', 'static', '//example.org/', 'merge-it', 'merge-it', null);
check('merge-it', 'static', '/merge-it/%2e%2e/', 'merge-it', 'merge-it', null);
check('merge-it', 'static', '/merge-it/?x=1', 'merge-it', 'merge-it', null);
check('merge-it', 'static', '/merge-it/', 'merge-it', 'other', null);
check('merge-it', 'static', '/merge-it/', 'other', 'other', null);
check('cgi-bin', 'static', '/cgi-bin/', 'cgi-bin', 'cgi-bin', null);
check('jarbis', 'smartsafehub', '#smarthome', 'jarbis', 'jarbis', '#smarthome');
check('arcdrop', 'static', '/arcdrop/', 'smartsafehub-app-arcdrop', 'smartsafehub-app-arcdrop', '/arcdrop/');
check('arcdrop', 'static', '/arcdrop/', 'arcdrop', 'arcdrop', null);
check('network-usage-monitor', 'none', '', '', 'luci-app-nlbwmon', null);
if (approved_web_ui({ packages: [{name: 'luci-app-nlbwmon'}] }, 'network-usage-monitor')?.path != '/cgi-bin/luci/admin/services/nlbw/display')
 exit(1);
printf('PASS: actual ucode generic and legacy launch routes\n');
UC
 ucode -L "$TMP" "$TMP/test-launch.uc"
 # Exercise the actual state readers against the current worker's TSV formats.
 cat > "$TMP/test-status.uc" <<'UC'
const STATE = 'job';
const STATUS = 'status';
const RESTORE_STATE = 'restore';
let id = '1800000000-1234-0123456789abcdef';
const fs = { readfile: function(path) {
 if (path == STATE) return 'phase\tsuccess\noperation_id\t' + id + '\n';
 if (path == STATUS) return join('\n', [
  'old\t1\t0\t1\t1\t1',
  'ready\t1\t0\t1\t1\t1\t1.0-r1',
  'absent\t0\t0\t0\t0\t0\t',
  'removed\t0\t1\t1\t0\t0\t\t1',
  'blocked\t1\t0\t1\t1\t0\t2.0-r1\t0\treview_required'
 ]);
 return null;
} };
function ensure_job(name) {}
function request_job(name) {}
function job_state(name) { return {}; }
function success(data) { return data; }
function failure(code, message) { exit(1); }
UC
 sed -n '/^function job() {/,/^export function read_apps_status/ { /^export/!p; }
 /^export function read_apps_status/,/^};$/ { s/^export //; p; }' \
  "$ROOT/root/usr/share/rpcd/ucode/smartsafehub/apps-manager.uc" >> "$TMP/test-status.uc"
 cat >> "$TMP/test-status.uc" <<'UC'
const result = read_apps_status({});
const apps = result.installed;
if (result.job.operationId != id || apps.old != null || apps.absent?.installed !== false ||
    apps.ready?.installedVersion != '1.0-r1' || !apps.ready.webUiReady || !apps.ready.updateAvailable ||
    !apps.removed?.retired || !apps.blocked?.updateBlocked) exit(1);
id = '1800000000-1234';
if (job().operationId != '') exit(1);
UC
 ucode "$TMP/test-status.uc"
else
 [ "${SMARTSAFEHUB_REQUIRE_UCODE:-0}" != 1 ] || exit 1
 printf '%s\n' 'PASS: ucode runtime cases require the CI compiler'
fi
