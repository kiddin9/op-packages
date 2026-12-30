#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
set -eu
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
python3 - "$ROOT" <<'PY'
from pathlib import Path
import sys

root = Path(sys.argv[1])
page = (root / 'frontend/src/pages/AppsPage.tsx').read_text()
styles = (root / 'frontend/src/styles/app.css').read_text()
package = (root / 'Makefile').read_text()


def check(ok, message):
    if not ok:
        raise AssertionError(message)


# Version/revision validity is covered by test-package-contract.sh.
check('border-teal-300 text-teal-800 hover:bg-teal-50' in page, 'install should stay teal')
check('border-red-300 text-red-700 hover:bg-red-50' in page, 'removal must be red outline')
check('hover\\:bg-red-50:hover' in styles, 'red hover needs an explicit dark-mode style')
check('rgb(239 68 68 / 0.16)' in styles, 'dark-mode removal hover should be subtle')
check('ssh-apps-installed-badge' in page and 'ssh-apps-update-badge' in page and
      'ssh-apps-update-button' in page,
      'installed, update notice and update action need distinct styles')
check('.ssh-apps-update-button' in styles and ".ssh-app[data-theme='dark'] .ssh-apps-update-button" in styles,
      'update action must have a distinct dark-mode style')
check('const updateAvailable = Boolean(state?.updateAvailable);' in page and
      'managed && state?.partial && !installed && !updateAvailable' in page,
      '새 승인 의존성이 추가된 기존 앱은 설치 마무리 대신 업데이트를 제공해야 합니다')


check('const removable = managed &&' in page and 'adoptionNotice' in page and
      '업데이트가 완료되면 SmartSafeHub Apps에서 이 앱을 관리하고 제거할 수 있습니다.' in page,
      'external app update must explain adoption without enabling removal before success')
check('state?.updateBlocked' in page and '설치된 패키지의 상태가 승인된 업데이트 조건과 맞지 않습니다.' in page,
      'blocked approved update should explain the local validation failure')

# App installation storage must refer to the writable APK filesystem.
backend = (root / 'root/usr/share/rpcd/ucode/smartsafehub/apps-manager.uc').read_text()
check('updateBlocked: length(fields) == 9' in backend and "fields[8] == 'review_required'" in backend,
      'RPC must support the optional bounded blocked reason without breaking legacy status rows')
card = (root / 'frontend/src/components/AppsStorageCard.tsx').read_text()
utils = (root / 'frontend/src/utils/appsStorage.ts').read_text()
check("safe_call('system', 'info', {})" in backend and
      "from_system_root(info?.root)" in backend,
      'Apps disk data must prefer procd system.info root stats')
check("from_statvfs(stats, mount)" in backend and "[ '/overlay', '/' ]" in backend,
      'statvfs fallback must support overlay and ext4 rootfs')
storage_module = (root / 'root/usr/share/rpcd/ucode/smartsafehub/apps-storage.uc').read_text()
check("type(value) == 'int'" in storage_module and "type(value) == 'double'" in storage_module,
      'ucode type() emits int/double and must never require integer')
check("root.total * 1024" in storage_module and "root.avail * 1024" in storage_module,
      'procd system.info root counters are KiB, not raw bytes')
check("MAX_BYTES / frsize" in storage_module,
      'unexpected statvfs counters must not overflow safe byte values')
check('stats.bavail' in storage_module and 'stats.frsize' in storage_module and 'storage: storage' in backend,
      'optional Apps metrics must report actual APK-available bytes without spawning df')
check('read_apps_metrics(request)' in backend and 'restore: restore_status(), installed: installed' in backend,
      'critical Apps status must be separate from optional storage metrics')
check("ensure_job('sizes')" in backend and "ensure_job('status')" in backend,
      'APK scan must execute asynchronously and independently from RPC status')
check('apps_metrics:' in (root / 'root/usr/share/rpcd/ucode/smartsafehub.uc').read_text(),
      'metrics RPC must be independently accessible')
import json
acl = json.loads((root / 'root/usr/share/rpcd/acl.d/luci-app-smartsafehub.json').read_text())
check('apps_metrics' in acl['luci-app-smartsafehub']['read']['ubus']['smartsafehub'],
      'critical regression: Apps metrics RPC is missing from LuCI read ACL')
check('fetchAppsMetrics' in (root / 'frontend/src/app/App.tsx').read_text() and
      '!data?.ready ? 3_000 : 60000' in (root / 'frontend/src/app/App.tsx').read_text(),
      'optional Apps metrics should run separately and less frequently')
check("'/bin/df'" not in backend and "'/bin/df'" not in storage_module, 'storage must not spawn a polling command')
check('lg:grid-cols-[minmax(0,1fr)_minmax(0,18.5rem)]' in page,
      'Apps storage should be a compact fixed-width column on desktop, stacked on mobile')
check('ssh-apps-storage-card' in card and 'size-24' in card and 'gap-3' in card and 'sm:p-5' not in card,
      'storage card must be compact without hiding the donut or capacity data')
check('summary.usedPercent' in card and 'summary.availablePercent' not in card and
      '>사용률</span>' in card and '>여유</span>' not in card,
      'Apps 저장 공간도 대시보드처럼 사용률로 표시해야 합니다')
check('(1 - summary.availableRatio) * RING_CIRCUMFERENCE' in card and 'summary.availableRatio < 1' in card,
      'Apps 도넛의 호는 사용률과 같은 비율이어야 하며 사용량이 없으면 그리지 않아야 합니다')
check('{summary.availableText} 남음' in card, 'Apps에 설치 가능한 남은 용량을 함께 표시해야 합니다')
check('<AppsStorageCard storage={metrics?.storage} />' in page,
      'Apps storage should be read from independent optional metrics')
check('stroke-dasharray=' in card and 'aria-label="앱 설치 저장 공간"' in card,
      'storage donut must be accessible and use SVG')
check('Math.PI * 39' in card and 'r="39"' in card and card.count('size-24') == 2,
      'storage donut needs a larger ring and enough room around the center label')
check('용량 정보를 확인할 수 없습니다.' in card and 'summarizeAppsStorage(storage)' in card,
      'storage errors and older RPC responses need a safe fallback')
check('storage.availableBytes > storage.totalBytes' in utils,
      'malformed storage reports must be rejected')
check('usedText: formatStorageBytes(storage.totalBytes - storage.availableBytes)' in utils,
      'used storage must be derived from validated total and APK-available counters')
check('사용 {summary.usedText} / 전체 {summary.totalText}' in card,
      'storage card must show used and total bytes without increasing its height')
check('파일시스템 예약 공간' in card and '앱 설치 가능 공간</p>' not in card,
      'capacity breakdown must explain reserved space and avoid redundant footer')
check(".ssh-app[data-theme='dark'] .ssh-apps-storage-track" in styles and
      "[data-level='critical']" in styles,
      'donut must support dark mode and dangerously low storage')

# Per-app size reflects the installed APK package metadata only (no du scan).
manager = (root / 'root/usr/libexec/smartsafehub-apps-manager').read_text()
check('installed_size_bytes() {' in manager and '"$APK" info -s "$name"' in manager,
      'Apps installed size should query each package independently')
check('du -' not in manager and 'find /' not in manager,
      'installed size must not recursively scan the router filesystem')
check('installedSizes[fields[0]]' in backend and 'length(fields) != 2' in backend and
      'installedBytes:' not in backend and 'installedVersion:' in backend,
      'package size data must be parsed separately from the six-column status')
check('sizes) mkdir -p "$RUNTIME"; sizes;;' in manager and 'installed_size_bytes "$name"' in manager,
      'optional sizes command must report app APK totals without modifying status')
check('apps-size-diag' not in manager and 'diagnostic=' not in manager,
      'optional size checks must not create the retired diagnostics TSV')
check('rm -f /tmp/smartsafehub/apps-size-diagnostics.tsv' not in package,
      'package upgrade must not repeatedly clean up the retired runtime diagnostic file')
check('app_bytes=' not in manager and 'set --' not in manager.split('sizes() {')[0].split('status() {')[1],
      'status must not invoke optional size processing')
check('sizeLabel !== null' in page and '설치 용량 약 {sizeLabel}' in page,
      'installed app card must show a real size only when known')
check('showOfferedVersion || sizeLabel !== null' in page and
      'showOfferedVersion && sizeLabel !== null' in page and
      'flex-wrap items-center gap-x-1.5' in page,
      'offered version and installed size must share a compact wrapping metadata row')
check(page.count('설치 용량 약 {sizeLabel}') == 1 and page.count('제공 v{app.version}') == 1,
      'Apps metadata must not duplicate version or installed size rows')
check('Number.isSafeInteger(bytes)' in page and 'installed && typeof bytes' in page and 'metrics?.installedSizes' in page,
      'missing or invalid sizes must not be guessed')
check('캐시는 포함되지 않습니다' in page,
      'metadata size must not be misrepresented as actual overlay consumption')
check('installedVersion?: string | null' in (root / 'frontend/src/types/apps.ts').read_text(),
      'installed APK version must have a typed field')
check('installed_release="$(installed_version "$primary_package" || :)"' in manager and
      '"$update_ready" "$installed_release"' in manager,
      'current APK version must originate from installed package metadata')
check("installedVersion: fields[1] == '1' &&" in backend and
      'match(fields[6]' in backend,
      'RPC parser must validate installed APK version')
check('설치 v${installedVersion}' in page and '제공 v{app.version}' in page,
      'installed and approved versions must have independent labels')
check('업데이트 가능</span>' in page and '설치 버전 확인 불가' in page,
      'updates must be distinguished from unknown installed versions')

# The catalog may contain approved raster artwork. Failed or missing images
# must still use the same local category icon as the filter tabs.
icon_source = (root / 'frontend/src/components/AppsCategoryIcon.tsx').read_text()
artwork = (root / 'frontend/src/components/AppsArtwork.tsx').read_text()
shared_icons = (root / 'frontend/src/components/Icons.tsx').read_text()
check('<AppsCategoryIcon category={tab.id} class="size-4 shrink-0" />' in page and
      '<AppsArtwork app={app}' in page and
      '<AppsCategoryIcon category={appsCategoryOf(app.category)} class="size-7" />' in artwork,
      'filters and cards must share category-specific icons on image fallback')

# Uploaded artwork must fill the frame without showing the fallback tile.
frame = 'grid size-14 shrink-0 place-items-center overflow-hidden rounded-xl'
check('if (url && !failed) {' in artwork, 'only valid, non-failed images use the full frame')
custom_artwork, fallback_artwork = artwork.split('if (url && !failed) {', 1)[1].split('\n  }', 1)
check(f'<span class="{frame}">' in custom_artwork and
      'class="size-full rounded-xl object-contain"' in custom_artwork and
      'bg-slate-100' not in custom_artwork,
      'uploaded artwork must fill the 56px frame without a fallback background or inset')
check('onError={() => setFailed(true)}' in custom_artwork and
      'referrerPolicy="no-referrer"' in custom_artwork,
      'image failure and referrer protection must remain intact')
check(f'<span class="{frame} bg-slate-100 text-slate-600">' in fallback_artwork and
      '<AppsCategoryIcon category={appsCategoryOf(app.category)} class="size-7" />' in fallback_artwork,
      'missing or failed artwork must keep the 28px category icon and original 56px themed tile')
check('size-12 rounded-lg object-contain' not in artwork,
      'uploaded artwork must not reintroduce the old 48px inset')
check('<AppsCategoryIcon category={tab.id} class="size-4 shrink-0" />' in page,
      'category filter icons must remain compact and not change touch targets')
check('appsCategoryOf(app.category) === category' in page,
      'icon categorization and filtering must use the same normalization')
tabs = page.split('aria-label="앱 카테고리"', 1)[1].split('</button>', 1)[0]
check("tab.id === 'all'" in tabs and '{apps.length}' in tabs and '{filtered.length}' not in tabs,
      'the All badge must show the total even when search or category filters are active')
check('aria-pressed={category === tab.id}' in tabs and '{tab.label}' in tabs and
      'inline-flex min-h-10 items-center gap-1.5' in page,
      'filter icons must retain text labels, touch targets and wrapping')
for catalog_key, category_key in [('network', 'network'), ('security', 'security'),
                                  ('entertainment', 'entertainment'), ('smart_home', 'smart_home'),
                                  ('iot', 'smart_home')]:
    check(f"case '{catalog_key}':" in icon_source,
          f'category {catalog_key} must be explicitly mapped to {category_key}')
for tab_key, icon_name in [('all', 'AppsIcon'), ('network', 'NetworkNodesIcon'),
                           ('security', 'ShieldIcon'), ('smart_home', 'HomeIcon'),
                           ('entertainment', 'GamepadIcon')]:
    check(f"case '{tab_key}': return <{icon_name}" in icon_source,
          f'{tab_key} category has the wrong icon')
check("default: return 'other';" in icon_source and
      'default: return <CircleEllipsisIcon' in icon_source and
      "{ id: 'other', label: '기타' }" in page,
      'unknown categories must use the other filter and its ellipsis icon')
check("case 'utilities': return <WrenchIcon" in icon_source and
      "case 'other': return <CircleEllipsisIcon" in icon_source and
      "case 'other': return 'other'" in icon_source and
      "{ id: 'utilities', label: '도구' }" in page,
      'tools and other must have their own explicit category and distinct icons')
check('PowerIcon' not in icon_source and 'PuzzleIcon' not in icon_source,
      'category icons must not revert to power or puzzle symbols')
for name in ['NetworkNodesIcon', 'GamepadIcon', 'WrenchIcon', 'CircleEllipsisIcon']:
    check(f'export function {name}(props: IconProps)' in shared_icons,
          f'{name} should use the local SVG IconBase and remain in the UI bundle')
check('<circle cx="12" cy="12" r="10" />' in shared_icons and
      'M8 12h.01M12 12h.01M16 12h.01' in shared_icons and
      '3.106-3.105' in shared_icons,
      'tools use a wrench, other uses a circle ellipsis, not network-like nodes')
check('aria-hidden={title ? undefined : true}' in shared_icons and
      'fill="none"' in shared_icons and 'stroke="currentColor"' in shared_icons,
      'icons must be decorative line SVGs that inherit light/dark text color')
check('https://' not in icon_source and '<img' not in icon_source,
      'category icons must not load unverified remote artwork')

# A transient catalog failure must not erase a previous successful result or
# turn asynchronously fetched installation status into false retired warnings.
check('const currentData = data;' in page, 'cached catalog must remain visible after a refresh failure')
check('error && !currentData' in page and 'error && currentData' in page,
      'catalog errors should be prominent only when no previous catalog exists')
check('role="status">이전 목록</span>' in page, 'cached catalog should have a compact non-blocking stale marker')
check('state.retired === true && state.managed' in page and '!error && !loading && !refreshing' in page,
      'retirement must require explicit backend proof and a complete catalog')
status_rpc = (root / 'root/usr/share/rpcd/ucode/smartsafehub/apps-manager.uc').read_text()
check("retired: length(fields) == 8 && fields[7] == '1'" in status_rpc,
      'retired status must originate only from a signed-off local owner manifest record')
check('retired?: boolean;' in (root / 'frontend/src/types/apps.ts').read_text(),
      'retired proof must be optional for older router responses')

# Removal never calls onRemove from a card or from the orphan-list button.
check("onClick={(event) => removable ? openRemoveDialog(app, event.currentTarget)" in page,
      'catalog removal must open confirmation')
check("onClick={(event) => openRemoveDialog({ id, name: id" in page,
      'orphaned apps must open the same confirmation')
check("onClick={() => void requestOperation(removeTarget, 'remove')}" in page,
      'dialog approval must be the only removal confirmation action')
check(page.count('onRemove(app.id)') == 1, 'only the accepted operation may call the remove RPC callback')
check('aria-modal="true"' in page and 'aria-labelledby="apps-remove-title"' in page,
      'remove confirmation must be accessible')
check('취소</button>' in page and '앱 제거</button>' in page, 'dialog must offer both choices')
check("if (event.key === 'Escape')" in page and "event.key !== 'Tab'" in page,
      'dialog must support escape and focus containment')
check("if (action === 'remove') closeRemoveDialog()" in page,
      'confirmed operation should close the modal before starting')
check("if (!installStatus || statusError || pending !== null || running || restoring) return;" in page,
      'operation must preserve status and concurrency guards')

# Purchase failures must tell the user what to do, and an unlinked router must
# explain that linking an account brings its apps back.
for code, words in [('E61', '계정에 연결'), ('E62', '구매가 필요한 앱'), ('E63', '인터넷 연결')]:
    line = next((row for row in page.splitlines() if row.strip().startswith(f'{code}:')), '')
    check(words in line, f'{code} must explain the purchase failure')
check('accountRequired && !restoring' in page and '앱을 복원하려면 계정을 연결해 주세요.' in page and
      'href="#account">계정 연결하기</a>' in page,
      'unlinked router must be told how to restore its apps')
check('accountRequired={dashboardAccountRegistered === false || deviceRecoveryRequired}' in
      (root / 'frontend/src/app/App.tsx').read_text(),
      'account notice must cover both unlinked and reset routers')

# A new install must show the price and be confirmed in the dialog; the card
# button alone never calls the install RPC.
dialog = (root / 'frontend/src/components/AppsInstallDialog.tsx').read_text()
check(": managed ? void requestOperation(app, 'repair') : openInstallDialog(app, event.currentTarget)}" in page,
      'a new install must open the purchase dialog')
check(page.count("requestOperation(installTarget, 'install')") == 1 and
      page.count("requestOperation(app, 'install')") == 0 and page.count('onInstall(app.id)') == 1,
      'dialog approval must be the only way to install')
check('disabled={!installStatus || Boolean(statusError) || pending !== null || running || restoring}\n          onCancel' in page,
      'dialog approval must respect status and concurrency guards')
check('leading-none text-teal-700">무료</strong>' in page and '>구매함</span>' in page,
      'cards must show whether an app is free or already purchased')
check("installed && app.pricing === 'free'" in page, 'installed free apps must stay marked as free')
check('요금이 청구되지 않으며 결제 수단도 필요 없습니다.' in dialog and '무료로 구매하고 설치' in dialog and
      '이미 구매한 앱이라 새로 구매하지 않습니다.' in dialog,
      'dialog must explain a free purchase and an app the user already has')
check("accountRequired ? '이 공유기' : '연결된 SmartSafeHub 계정'" in dialog and
      '나중에 계정을 연결하면 계정으로 옮겨집니다.' in dialog,
      'dialog must say where the purchase is kept')
check('aria-modal="true"' in dialog and "event.key === 'Escape'" in dialog and "event.key === 'Tab'" in dialog and
      'cancelRef.current?.focus()' in dialog,
      'install dialog must be accessible by keyboard')
check('앱을 무료로 구매하고 설치했습니다.' in page and 'boughtApp ?' in page,
      'a finished free purchase must be confirmed to the user')
check("<OperationIndicator action={activeAction} purchasing={purchasing} />" in page and
      "<OperationIndicator action={activeAction} />" in page, 'loading must show on app and orphan entries')
check("{removing ? '제거 중…' : action === 'update' ? '업데이트 중…' : action === 'repair' ? '복원 중…' : purchasing ? '구매 확인 및 설치 중…' : '설치 중…'}" in page,
      'install, repair, update and remove must show distinct spinner states')
check("job.action === 'remove' ? '앱 제거 중' : job.action === 'update' ? '앱 업데이트 중' : '앱 설치 중'" in page,
      'running job status must use the action name')
check("job.phase === 'failed' ? 'border-rose-200 bg-rose-50 text-rose-800'" in page,
      'errors must keep a red alert')
check('useState<string | null>(readDismissedAppsJob)' in page,
      'dismissal must be restored after refreshing Apps')
check('saveDismissedAppsJob(key)' in page and 'onClick={() => dismissJob(jobKey)}' in page,
      'dismissing a job should persist the dismissed operation ID')
check("onClick={() => void requestOperation(app, 'update')}" in page, 'approved update action must be shown')
check('setDismissedJob(null)' not in page,
      'starting a new operation must not resurrect the previous failure')
PY
echo 'PASS: Apps removal confirmation, theme and operation states'
