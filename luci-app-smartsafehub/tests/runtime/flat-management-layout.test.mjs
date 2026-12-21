// SPDX-License-Identifier: GPL-3.0-or-later
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

const root = new URL('../../', import.meta.url);
const read = path => readFileSync(new URL(path, root), 'utf8');
const page = name => read(`frontend/src/pages/${name}Page.tsx`);
const css = read('frontend/src/styles/app.css');
function between(source, start, end) {
  const a = source.indexOf(start);
  const b = source.indexOf(end, a + start.length);
  assert.ok(a >= 0 && b > a, `missing section: ${start}`);
  return source.slice(a, b);
}
function flat(source) {
  assert.doesNotMatch(source, /class="[^"\n]*(?:rounded-xl|bg-slate-50|ring-1)[^"\n]*"/);
}

test('리소스 사용량은 실제 카드 너비에 따라 1, 2, 4열로 전환하고 수치 계산을 유지한다', () => {
  const home = page('Home');
  const resources = between(home, '<div class="ssh-resource-grid', '<DashboardHealthSummary');
  assert.equal((resources.match(/ssh-resource-metric flex/g) ?? []).length, 4);
  assert.match(home, /ssh-resource-card min-w-0/);
  assert.match(css, /\.ssh-resource-card\s*\{\s*container: ssh-resource \/ inline-size;/);
  assert.match(css, /\.ssh-resource-grid\s*\{\s*grid-template-columns: minmax\(0, 1fr\)/);
  assert.match(css, /@container ssh-resource \(min-width: 300px\)\s*\{\s*\.ssh-resource-grid\s*\{\s*grid-template-columns: repeat\(2, minmax\(0, 1fr\)\)/);
  assert.match(css, /@container ssh-resource \(min-width: 800px\)\s*\{\s*\.ssh-resource-grid\s*\{\s*grid-template-columns: repeat\(4, minmax\(0, 1fr\)\)/);
  flat(resources);
  assert.match(resources, /disk\.availablePercent/);
  assert.match(resources, /disk\.availableRatio > 0/);
  assert.match(resources, /memoryPercent >= 90/);
  assert.match(resources, /formatUptime\(data\.runtime\.uptime\)/);
});

test('장치 진단은 정상 요약을 평탄화하고 주의·이상 경고와 진단 조작을 유지한다', () => {
  const health = between(page('Settings'), 'title="장치 진단"', 'title="원격 상태 보고"');
  assert.match(health, /data\?\.overall === 'ok' \? 'min-w-0' : `rounded-xl border p-4 \$\{tone\.panel\}`/);
  assert.match(health, /grid-cols-3 gap-3 border-t border-slate-200/);
  assert.match(health, /divide-y divide-slate-200 border-t/);
  assert.match(health, /check\.status === 'ok'[^\n]+checkTone\.badge/);
  assert.match(health, /config_mismatch/);
  assert.match(health, /onClick=\{props\.onRun\}/);
  assert.match(health, /onClick=\{props\.onDownload\}/);
});

test('설정 백업과 복원은 한 카드 안에 배치하되 검증·재부팅 경고와 파일 입력을 유지한다', () => {
  const backup = between(page('Settings'), 'function ConfigurationBackupCard', 'function SystemToolsCard');
  assert.match(backup, /class="min-w-0">\s*<p[^>]+>현재 설정 백업/);
  assert.match(backup, /class="min-w-0 border-t border-slate-200 pt-5">\s*<p[^>]+>설정 복원/);
  assert.match(backup, /border-dashed border-slate-300/);
  assert.match(backup, /props\.validated\.filename/);
  assert.match(backup, /border-rose-200 bg-white p-4/);
  assert.match(backup, /자동으로 재부팅됩니다/);
  assert.match(backup, /onClick=\{\(\) => void props\.onRestore\(\)\}/);
  assert.match(backup, /disabled=\{busy \|\| props\.restoreAccepted\}/);
});

test('진단 개인정보 안내는 실제 카드 너비에 맞춰 구분하고 모든 기존 데이터 설명을 유지한다', () => {
  const privacy = between(page('Settings'), 'title="개인정보 보호"', '</ActionCard>');
  flat(privacy);
  assert.match(privacy, /ssh-diagnostic-private min-w-0 border-slate-200/);
  assert.match(css, /@container ssh-diagnostic \(min-width: 400px\)/);
  for (const value of ['메모리 · 부하 · 저장 공간', '진단 상태 · 이상 코드 · 보고 시각', '호스트명 · WAN IP · Wi-Fi SSID/MAC', 'DNS 요청 내용 · 시스템 로그 원문']) assert.ok(privacy.includes(value));
});

test('Cloud 상세 정보는 의미 있는 정의 목록과 기존 동기화·보관 설명을 유지한다', () => {
  const details = between(page('Activity'), '<details class="mt-3 border-t', '</details>');
  flat(details);
  assert.match(details, /<dl class="ssh-cloud-detail-list/);
  assert.equal((details.match(/<dt /g) ?? []).length, 4);
  assert.equal((details.match(/<dd /g) ?? []).length, 4);
  assert.match(details, /cloud\.pendingEvents/);
  assert.match(details, /retentionLabel\(cloud\)/);
  assert.match(details, /끄면 전송 대기 데이터와 임시 인증 정보를 삭제/);
});

test('IPTV 통신사 및 프로파일에만 평탄한 구분선을 적용하고 저장·재시작 경고를 유지한다', () => {
  const iptv = between(page('Iptv'), '<SectionHeading eyebrow="IPTV"', '<SectionHeading eyebrow="Runtime"');
  assert.match(iptv, /min-w-0 border-slate-200 border-t pt-5 lg:border-t-0 lg:border-l/);
  assert.match(iptv, /<CustomSelect/);
  assert.match(iptv, /WAN → IGMP Proxy → LAN/);
  assert.match(iptv, /네트워크 서비스가 잠시 다시 로드/);
  assert.match(iptv, /onSave\(\{ enabled, provider \}\)/);
  assert.match(iptv, /disabled=\{saving \|\| !data\.available \|\| \(!dirty && !enabled\)\}/);
});

test('Network Watch 모바일 목록은 평탄한 행이고 기준과 판단 보류 상태는 유지한다', () => {
  const watch = page('NetworkWatch');
  const mobile = between(watch, '<div class="ssh-netwatch-mobile', '</> : <p');
  assert.match(mobile, /divide-y divide-slate-200 lg:hidden/);
  assert.match(mobile, /<article key=\{device\.ip\} class="min-w-0 py-4"/);
  assert.match(mobile, /grid-cols-2 gap-3/);
  assert.match(mobile, /data\.limited \? null : \(device\.baselineConnections \?\? null\)/);
  assert.match(mobile, /state\.tone/);
  assert.match(watch, /hidden overflow-x-auto lg:block/);
  assert.match(css, /\.ssh-netwatch-mobile \[class~='whitespace-nowrap'\]\s*\{\s*white-space: normal;/);
});

test('스마트홈 자동 연결 입력·동의·암호화 경고를 보존하고 조작 버튼은 좁은 화면에서 확장한다', () => {
  const pair = between(page('SmartHome'), '{activePair ? <div aria-label="전구 자동 연결 설정"', '</article>');
  assert.match(pair, /border-t border-slate-200 pt-4/);
  assert.match(pair, /pairOptionsVisible \? <div class="min-w-0 space-y-3 border-t/);
  assert.match(pair, /type="password" autoComplete="off" value=\{adminPassword\}/);
  assert.match(pair, /checked=\{replaceExisting\}/);
  assert.match(pair, /암호화되지 않은 Tasmota HTTP/);
  assert.match(pair, /ssh-pair-action w-full sm:w-auto/);
  assert.match(pair, /onClick=\{\(\) => void retryPair\(\)\}/);
});

test('연결된 기기 상세 통계의 선택과 동의 조건, 저장·취소 동작을 보존한다', () => {
  const devices = page('ConnectedDevices');
  const privacy = between(devices, '{privacy && <section aria-label="클라우드 상세 통계 설정"', '<section class="mt-7"');
  assert.match(privacy, /missingClients\.length > 0 && <div class="mt-4 min-w-0 border-t/);
  assert.match(privacy, /min-h-11 min-w-0 items-center justify-between/);
  assert.match(privacy, /supportsStatisticsPrivacy\(privacyData\)/);
  assert.match(privacy, /적법한 처리 근거/);
  assert.match(privacy, /toggleClient\(mac, e\.currentTarget\.checked\)/);
  assert.match(devices, /sticky bottom-2 z-10 mt-4 flex min-w-0 flex-col/);
  assert.match(devices, /disabled=\{!ready \|\| !dirty \|\| conflict \|\| saving\} onClick=\{\(\) => void saveClients\(\)\}/);
});
