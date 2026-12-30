#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
set -eu

ROOT_DIR="$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)"
MAKEFILE="$ROOT_DIR/Makefile"
ACL="$ROOT_DIR/root/usr/share/rpcd/acl.d/luci-app-smartsafehub.json"
API="$ROOT_DIR/frontend/src/api/safeshield.ts"
HOOK="$ROOT_DIR/frontend/src/hooks/useSafeShieldStatistics.ts"
APP="$ROOT_DIR/frontend/src/app/App.tsx"
PANEL="$ROOT_DIR/frontend/src/components/SafeShieldStatisticsPanel.tsx"
CHART="$ROOT_DIR/frontend/src/components/SafeShieldBlockedBarChart.tsx"
DEVICE_LIST="$ROOT_DIR/frontend/src/components/SafeShieldDeviceStatisticsList.tsx"
PACKAGE_JSON="$ROOT_DIR/frontend/package.json"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

jq -e \
  '.["luci-app-smartsafehub"].read.ubus.safeshield | index("statistics") != null' \
  "$ACL" >/dev/null || fail 'statistics must be allowed by the SafeShield read ACL'

grep -Fq 'LUCI_EXTRA_DEPENDS:=safeshield (>=0.3.29)' "$MAKEFILE" || \
  fail 'SmartSafeHub must require safeshield 0.3.29 or later'
grep -Fq "callSafeShield<RawSafeShieldStatistics>('statistics')" "$API" || \
  fail 'frontend API must call the safeshield statistics RPC'
grep -Fq 'const STATISTICS_REFRESH_INTERVAL_MS = 60_000;' "$HOOK" || \
  fail 'statistics polling interval must remain 60 seconds'
grep -Fq "useSafeShieldStatistics(route === 'home' || route === 'safeshield' || route === 'devices', route === 'safeshield' || route === 'devices')" "$APP" || \
  fail 'statistics resource must be shared between home and SafeShield with polling only on SafeShield'
grep -Fq 'const DISPLAY_HOURS = 24;' "$PANEL" || \
  fail 'statistics chart must display the latest 24 hourly buckets'
grep -Fq '개별 DNS 질의 도메인은 저장하지 않고 요청·차단 건수와 기기별 통계를 공유기 내부에 집계합니다.' "$PANEL" || \
  fail 'statistics UI must explain local aggregate-only behavior'
grep -Fq '<SafeShieldBlockedBarChart buckets={buckets} />' "$PANEL" || \
  fail 'statistics panel must render the Chart.js bar chart component'
grep -Fq 'deviceLimit: numberValue(source.device_limit)' "$API" || \
  fail 'statistics API must normalize the per-device tracking limit'
grep -Fq 'devicesTruncated: boolValue(source.devices_truncated)' "$API" || \
  fail 'statistics API must normalize the device truncation flag'
grep -Fq 'devices,' "$API" || \
  fail 'statistics API must expose normalized per-device statistics'
grep -Fq '<SafeShieldDeviceStatisticsList' "$PANEL" || \
  fail 'statistics panel must render the per-device statistics list'
grep -Fq 'class="mt-6 border-t border-slate-200 pt-5"' "$DEVICE_LIST" || fail 'device statistics must use a flat section'
grep -Fq 'class="mt-4 divide-y divide-slate-200"' "$DEVICE_LIST" || fail 'device statistics must use row dividers'
grep -Fq 'class="grid min-w-0 gap-3 py-4' "$DEVICE_LIST" || fail 'device statistics rows must remain flat and shrinkable'
grep -Fq 'device.queries' "$DEVICE_LIST" || fail 'device statistics must retain DNS request counts'
grep -Fq 'blockRate(device.queries, device.blocked)' "$DEVICE_LIST" || fail 'device statistics must retain block rates'
grep -Fq '기기별 통계' "$DEVICE_LIST" || \
  fail 'device statistics list must label the per-device section'
grep -Fq 'DHCP 식별' "$DEVICE_LIST" || \
  fail 'device statistics list must show DHCP identification state'
grep -Fq 'IP 임시 식별' "$DEVICE_LIST" || \
  fail 'device statistics list must show temporary IP identification state'
grep -Fq 'device.blocked' "$DEVICE_LIST" || \
  fail 'device statistics list must render blocked request counts'
grep -Fq 'const DEVICE_PREVIEW_COUNT = 3;' "$DEVICE_LIST" || \
  fail 'device statistics list must preview three devices by default'
grep -Fq 'const [expanded, setExpanded] = useState(false);' "$DEVICE_LIST" || \
  fail 'device statistics list must start in compact preview mode'
grep -Fq '차단 TOP 3' "$DEVICE_LIST" || \
  fail 'compact device statistics mode must visibly label the top-three preview'
grep -Fq '전체 {formatNumber(orderedDevices.length)}개 기기 중 차단 수 기준 상위 {DEVICE_PREVIEW_COUNT}개를 표시하고 있습니다.' "$DEVICE_LIST" || \
  fail 'compact device statistics mode must explain that the preview is ranked by blocked requests'
grep -Fq ': orderedDevices.slice(0, DEVICE_PREVIEW_COUNT);' "$DEVICE_LIST" || \
  fail 'compact device statistics mode must render only the top three devices'
grep -Fq 'aria-expanded={expanded}' "$DEVICE_LIST" || \
  fail 'device statistics expand control must expose its expanded state'
grep -Fq 'aria-controls="safeshield-device-statistics-list"' "$DEVICE_LIST" || \
  fail 'device statistics expand control must identify the controlled list'
grep -Fq '전체 ${formatNumber(orderedDevices.length)}개 기기 보기 ↓' "$DEVICE_LIST" || \
  fail 'compact device statistics mode must provide an explicit full-list control'
grep -Fq "'간단히 보기 ↑'" "$DEVICE_LIST" || \
  fail 'expanded device statistics mode must provide a compact-view control'
grep -Fq 'const DEVICES_PER_PAGE = 10;' "$DEVICE_LIST" || \
  fail 'expanded device statistics list must paginate ten devices at a time'
grep -Fq 'orderedDevices.slice(pageStart, pageEnd)' "$DEVICE_LIST" || \
  fail 'expanded device statistics list must render only the current page slice'
grep -Fq '{expanded && orderedDevices.length > DEVICES_PER_PAGE ? (' "$DEVICE_LIST" || \
  fail 'device statistics pagination must only be visible in expanded mode'
grep -Fq 'aria-label="기기별 통계 페이지"' "$DEVICE_LIST" || \
  fail 'device statistics pagination must expose an accessible navigation label'
grep -Fq 'setPage((current) => Math.min(current, pageCount));' "$DEVICE_LIST" || \
  fail 'device statistics pagination must clamp the current page after refreshes'
grep -Fq '                setPage(1);' "$DEVICE_LIST" || \
  fail 'device statistics view toggle must reset pagination to the first page'
grep -Fq '              이전' "$DEVICE_LIST" || \
  fail 'device statistics pagination must provide a previous-page control'
grep -Fq '              다음' "$DEVICE_LIST" || \
  fail 'device statistics pagination must provide a next-page control'
jq -e '.dependencies["chart.js"] == "4.6.4"' "$PACKAGE_JSON" >/dev/null || \
  fail 'frontend must pin Chart.js 4.6.4'
grep -Fq "from 'chart.js';" "$CHART" || \
  fail 'statistics chart must import Chart.js modules directly'
grep -Fq 'BarController' "$CHART" || fail 'statistics chart must register BarController'
grep -Fq 'BarElement' "$CHART" || fail 'statistics chart must register BarElement'
grep -Fq 'CategoryScale' "$CHART" || fail 'statistics chart must register CategoryScale'
grep -Fq 'LinearScale' "$CHART" || fail 'statistics chart must register LinearScale'
grep -Fq 'Tooltip' "$CHART" || fail 'statistics chart must register Tooltip'
if grep -Fq "chart.js/auto" "$CHART"; then
  fail 'statistics chart must not use chart.js/auto'
fi
grep -Fq 'prefers-reduced-motion: reduce' "$CHART" || \
  fail 'statistics chart must respect reduced-motion preferences'

jq -e \
  '.["luci-app-smartsafehub"].write.ubus.safeshield | index("config_update") != null' \
  "$ACL" >/dev/null || fail 'statistics toggle requires config_update write ACL'
grep -Fq "'safeshield_statistics_update'" "$API" || \
  fail 'statistics toggle must use the SmartSafeHub managed SafeShield mutation adapter'
grep -Fq "'config_update'" "$API" || \
  fail 'statistics toggle must retain direct SafeShield config_update as an upgrade-session fallback'
grep -Fq 'statistics_enabled: enabled' "$API" || \
  fail 'statistics fallback must update the explicit local preference'
grep -Fq 'collectorRunning: boolValue(source.collector_running)' "$API" || \
  fail 'statistics API must expose collector runtime state'
grep -Fq 'onClick={onOpenPrivacy}' "$PANEL" || fail 'statistics panel must open the shared privacy editor'
if grep -Fq 'window.confirm' "$PANEL" || grep -Fq 'onSetEnabled(!data.enabled)' "$PANEL"; then
  fail 'statistics panel must not bypass the full consent disclosure'
fi

grep -Fq '.ssh-app button.ssh-switch-control {' "$ROOT_DIR/frontend/src/styles/app.css" || \
  fail 'switch geometry must override the mobile button touch-target rule'
grep -Fq '.ssh-switch-thumb {' "$ROOT_DIR/frontend/src/styles/app.css" || \
  fail 'shared switch thumb style must be defined in app styles'
grep -Fq 'max-height: 1.75rem;' "$ROOT_DIR/frontend/src/styles/app.css" || \
  fail 'switch track height must stay fixed on narrow screens'
grep -Fq 'max-width: 1.25rem;' "$ROOT_DIR/frontend/src/styles/app.css" || \
  fail 'switch thumb width must stay circular on narrow screens'
grep -Fq 'max-height: 1.25rem;' "$ROOT_DIR/frontend/src/styles/app.css" || \
  fail 'switch thumb height must stay circular on narrow screens'
grep -Fq 'background-color: #fff;' "$ROOT_DIR/frontend/src/styles/app.css" || \
  fail 'shared switch thumb must stay white under the dark-theme utility remap'
PRIVACY="$ROOT_DIR/frontend/src/components/StatisticsPrivacyCard.tsx"
POLICY="$ROOT_DIR/frontend/src/utils/statisticsPrivacy.ts"
DASHBOARD="$ROOT_DIR/frontend/src/components/DashboardSafeShieldActivity.tsx"
grep -Fq 'data.consentVersion !== data.privacyPolicyVersion' "$POLICY" || fail 'compare accepted and required consent versions'
grep -Fq 'data.privacyPolicyVersion === STATISTICS_DISCLOSURE_VERSION' "$POLICY" || fail 'unknown versions must not reuse older disclosure text'
grep -Fq "route === 'home' && privacyData !== null && needsStatisticsConsent(privacyData)" "$APP" || fail 'only undecided or reconsent dashboard sessions open automatically'
grep -Fq 'StatisticsPrivacySummary data={privacyData}' "$APP" || fail 'SafeShield must show compact privacy settings'
grep -Fq 'data && supportsStatisticsPrivacy(data) && !data.enabled' "$DASHBOARD" || fail 'disabled statistics must expose settings even without a snapshot'
grep -Fq 'onClick={onOpenPrivacy}' "$DASHBOARD" || fail 'dashboard must reopen privacy settings'
grep -Fq 'save(false, false)' "$PRIVACY" || fail 'refusal must be explicit and available'
grep -Fq 'disabled={!local || (needsAccount && !cloud)}' "$PRIVACY" || fail 'cloud requires local consent and a connected account, but withdrawal must stay possible'
grep -Fq 'accountRegistered={dashboardAccountRegistered}' "$APP" || fail 'privacy editor must know the account registration'
grep -Fq 'setFailure(statisticsSaveFailure(code, account));' "$PRIVACY" || fail 'a rejected save must explain its reason'
grep -Fq 'href={failure.link.href}' "$PRIVACY" || fail 'a rejected save must offer the next step'
SAFE_ADAPTER="$ROOT_DIR/root/usr/share/rpcd/ucode/smartsafehub/safeshield-management.uc"
grep -Fq 'safeshield_error_code(response),' "$SAFE_ADAPTER" || fail 'router API must pass the statistics rejection reason to the UI'
grep -Fq 'disabled={!local || !cloud}' "$PRIVACY" || fail 'device names require cloud consent'
grep -Fq 'consent_version: STATISTICS_DISCLOSURE_VERSION' "$API" || fail 'RPC must pass the rendered disclosure version'
grep -Fq 'cloud_statistics_enabled: local && cloud' "$API" || fail 'cloud scope must not be inferred from local collection'
grep -Fq 'cloud_names_enabled: local && cloud && names' "$API" || fail 'device name disclosure must be separate'
grep -Fq 'cloud_clients: local && cloud ? clients : []' "$API" || fail 'client scope must be explicit'
grep -Fq 'https://www.smartsafehub.com/privacy' "$PRIVACY" || fail 'privacy link must use public path'
grep -Fq 'https://www.smartsafehub.com/terms' "$PRIVACY" || fail 'terms link must use public path'
grep -Fq '통계 예시 · 실제 데이터 아님' "$PRIVACY" || fail 'illustrative statistics must not appear as live protection results'
grep -Fq 'const saved = await fetchSafeShieldStatistics();' "$PRIVACY" || fail 'must confirm saved consent before dismissing the editor'
grep -Fq 'safeshieldStatistics.replaceData(saved)' "$APP" || fail 'verified save must supersede older polling responses'
grep -Fq 'onClose &&' "$PRIVACY" || fail 'manual editing can be cancelled without withdrawing consent'
grep -Fq 'onOpenStatisticsPrivacy={readonlyNotice}' "$ROOT_DIR/frontend/src/demo/main.tsx" || fail 'demo must not call real consent API'
DEVICES_PAGE="$ROOT_DIR/frontend/src/pages/ConnectedDevicesPage.tsx"
if grep -Fq 'macs.map' "$PRIVACY" || grep -Fq 'data.devices.filter' "$PRIVACY"; then
  fail 'initial consent must not require an already collected statistics inventory'
fi
grep -Fq 'local && cloud ? clients : []' "$PRIVACY" || fail 'overall withdrawal must clear grants while other edits preserve them'
grep -Fq '연결된 기기 메뉴에서 선택' "$PRIVACY" || fail 'consent must explain where to select clients later'
grep -Fq 'statisticsClientMac(device.mac)' "$DEVICES_PAGE" || fail 'grant selection must use connected device inventory'
grep -Fq 'isStatisticsCloudNotReady(errorCode(error))' "$DEVICES_PAGE" || fail 'client grants must explain a missing server connection'
grep -Fq 'missingClients.map' "$DEVICES_PAGE" || fail 'absent grants must remain revocable'
grep -Fq 'privacy.onSave(edit.base, edit.clients)' "$DEVICES_PAGE" || fail 'client grant changes must require an explicit save'
grep -Fq 'statisticsClientScopeKey(latest) !== base' "$APP" || fail 'stale settings must not silently overwrite current consent'
grep -Fq 'setSafeShieldStatisticsPrivacy(draft.local, draft.cloud, draft.names, clients)' "$APP" || fail 'client scope updates must preserve the current consent flags'
# The overview keeps the compact summary below protection data and the full
# editor outside the two-column grid. The dashboard retains its first-run UI.
SAFE_PAGE="$ROOT_DIR/frontend/src/pages/SafeShieldPage.tsx"
grep -Fq 'compact={embeddedPrivacy}' "$APP" || fail 'embedded summary must use the narrow layout'
grep -Fq 'statisticsPrivacySummary={embeddedPrivacy ? privacySummary : null}' "$APP" || fail 'SafeShield must receive the compact summary'
grep -Fq 'statisticsPrivacyEditor={embeddedPrivacy ? privacyEditor : null}' "$APP" || fail 'SafeShield must receive the full editor separately'
grep -Fq '{!embeddedPrivacy && (privacyEditor || privacySummary)}' "$APP" || fail 'embedded editor must not also appear at the top of the app'
grep -Fq 'safeshield.data?.available === true && !safeshield.loading && !safeshield.error' "$APP" || fail 'keep privacy controls reachable when protection status is unavailable'
grep -Fq '}, [manualPrivacy, showPrivacy, embeddedPrivacy]);' "$APP" || fail 'focus the editor after opening or moving it'
awk '
  /aria-label="보호 데이터 세부 정보"/ { details = NR }
  /\{statisticsPrivacySummary\}/ { summary = NR; summaries++ }
  /\{statisticsPrivacyEditor\}/ { editor = NR; editors++; if (previous !~ /^[[:space:]]*$/ || beforePrevious !~ /^      <\/section>$/) exit 1 }
  /<SafeShieldStatisticsPanel/ { activity = NR }
  { beforePrevious = previous; previous = $0 }
  END { if (!(details && details < summary && summary < editor && editor < activity && summaries == 1 && editors == 1)) exit 1 }
' "$SAFE_PAGE" || fail 'summary must follow protection data and editor must be full-width above activity'
grep -Fq "compact ? 'mt-4 min-w-0 border-t border-slate-200 pt-4'" "$PRIVACY" || fail 'embedded summary must use a compact separated section'
grep -Fq 'flex flex-wrap items-center justify-between gap-x-3 gap-y-1' "$PRIVACY" || fail 'compact status rows must wrap at narrow widths'
grep -Fq 'flex flex-col items-center gap-4 rounded-2xl' "$PANEL" || fail 'empty activity icon, copy and button must have separate vertical spacing'
grep -Fq 'flex max-w-lg flex-col gap-2' "$PANEL" || fail 'empty activity title and description must have explicit spacing'
grep -Fq 'm-0 text-sm leading-6 text-slate-600' "$PANEL" || fail 'empty activity description must have readable line height'
grep -Fq 'inline-flex min-h-11 items-center justify-center rounded-xl' "$PANEL" || fail 'empty activity CTA must retain a comfortable touch target'

echo 'PASS: SafeShield statistics API, ACL, toggle, polling and Chart.js 24-hour UI contracts are consistent'
