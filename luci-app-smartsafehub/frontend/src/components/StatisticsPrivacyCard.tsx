import type { ComponentChildren } from 'preact';
import { useEffect, useState } from 'preact/hooks';
import { fetchSafeShieldStatistics, setSafeShieldStatisticsPrivacy } from '../api/safeshield';
import { fetchDeviceRegistrationStatus } from '../api/smartsafehub';
import type { SafeShieldStatistics } from '../types/safeshield';
import { errorCode } from '../utils/errors';
import { isStatisticsCloudNotReady, statisticsCloudNeedsAccount, statisticsPrivacyDraft, statisticsSaveFailure, supportsStatisticsPrivacy, needsStatisticsConsent, statisticsUploadTiming, type StatisticsSaveFailure } from '../utils/statisticsPrivacy';
import { DatabaseIcon, DevicesIcon, GlobeIcon, ShieldIcon, SettingsIcon } from './Icons';

const cardClass = 'mb-5 min-w-0 rounded-2xl border border-slate-200 bg-white p-5 shadow-sm sm:p-6';
const accountLinkClass = 'inline-flex min-h-11 items-center justify-center rounded-xl bg-teal-700 px-4 py-2 text-sm font-bold text-white no-underline';
const buttonClass = 'rounded-xl border border-slate-300 px-4 py-2 text-sm font-bold text-slate-700 disabled:opacity-50';

export function StatisticsPrivacySummary({ data, onOpen, disabled, compact = false }: {
  data: SafeShieldStatistics;
  onOpen: () => void;
  disabled: boolean;
  compact?: boolean;
}) {
  const draft = statisticsPrivacyDraft(data);
  const supported = supportsStatisticsPrivacy(data);
  const timing = statisticsUploadTiming(data);
  const cloudStatus = data.cloudSyncStatus === 'reconsent' ? '다시 동의 필요'
    : draft.cloud && data.cloudSyncStatus === 'pending' ? '서버 확인 중'
      : draft.cloud ? '사용 중' : '사용 안 함';
  return (
    <section aria-label="보호 통계 설정" class={compact ? 'mt-4 min-w-0 border-t border-slate-200 pt-4' : cardClass}>
      <div class="flex flex-wrap items-center justify-between gap-3">
        <div class="flex min-w-0 items-center gap-3">
          <span class="grid size-10 shrink-0 place-items-center rounded-xl bg-teal-50 text-teal-700"><SettingsIcon class="size-5" /></span>
          <div>{compact ? <h3 class="m-0 text-sm font-black text-slate-950">보호 통계 설정</h3> : <h2 class="m-0 text-base font-black text-slate-950">보호 통계 설정</h2>}
            <p class="mt-1 mb-0 text-xs text-slate-600">통계 수집 및 개인정보 보호</p></div>
        </div>
        <button type="button" class={buttonClass} disabled={disabled || !supported} onClick={onOpen}>설정 변경</button>
      </div>
      {!supported ? <p role="status" class="mt-3 mb-0 text-sm text-amber-700">개인정보 안내를 지원하는 최신 SmartSafeHub와 SafeShield로 업데이트해 주세요.</p> : <>
        <dl class={compact ? 'mt-3 mb-0 grid gap-1.5' : 'mt-4 mb-0 grid gap-2 sm:grid-cols-3'}>
          {[
            ['네트워크 보호 통계', draft.local ? '사용 중' : '사용 안 함'],
            ['클라우드 보호 통계', cloudStatus],
            ['클라우드 기기 이름', draft.names ? '사용 중' : '사용 안 함'],
          ].map(([label, value]) => <div key={label} class={compact ? 'flex flex-wrap items-center justify-between gap-x-3 gap-y-1 rounded-lg bg-slate-50 px-3 py-2' : 'rounded-xl bg-slate-50 px-3 py-2'}>
            <dt class="text-xs text-slate-600">{label}</dt><dd class={`${compact ? 'm-0 text-xs' : 'mt-1 ml-0 text-sm'} font-bold ${value === '사용 중' ? 'text-teal-700' : 'text-slate-700'}`}>{value}</dd>
          </div>)}
        </dl>
        {timing && <p class="mt-3 mb-0 text-xs leading-5 text-slate-600">{timing}</p>}
        <p class="mt-3 mb-0 text-xs text-slate-600">{needsStatisticsConsent(data) ? '개인정보 안내를 확인하고 원하는 기능을 선택해 주세요.' : `동의 문안 v${data.consentVersion} · 언제든지 설정을 변경하거나 철회할 수 있습니다.`}</p>
      </>}
    </section>
  );
}

function PrivacyOption({ icon, title, benefit, notice, checked, disabled = false, onChange }: {
  icon: ComponentChildren; title: string; benefit: string; notice: string;
  checked: boolean; disabled?: boolean; onChange: (checked: boolean) => void;
}) {
  return <label class={`flex min-w-0 items-start gap-3 rounded-xl border p-3 sm:p-4 ${checked ? 'border-teal-300 bg-teal-50' : 'border-slate-200'} ${disabled ? 'opacity-70' : ''}`}>
    <span class="grid size-9 shrink-0 place-items-center rounded-lg bg-slate-100 text-teal-700">{icon}</span>
    <span class="min-w-0 flex-1">
      <strong class="block text-sm text-slate-950">{title} <small class="font-normal text-slate-500">(선택)</small></strong>
      <span class="mt-1 block text-sm leading-5 text-slate-700">{benefit}</span>
      <span class="mt-1.5 block text-xs leading-5 text-slate-600">{notice}</span>
    </span>
    <input class="mt-1 size-5 shrink-0 accent-teal-700" type="checkbox" checked={checked} disabled={disabled} onChange={e => onChange(e.currentTarget.checked)} />
  </label>;
}

function StatisticsExample() {
  return <div class="mt-4 rounded-xl bg-slate-50 p-3 sm:p-4" aria-label="보호 통계 예시 (실제 데이터 아님)">
    <div class="flex flex-wrap items-center justify-between gap-2 text-xs font-bold text-slate-500"><span>최근 24시간 보호 활동</span><span>통계 예시 · 실제 데이터 아님</span></div>
    <dl class="mt-3 mb-0 grid grid-cols-3 gap-2">
      {[
        ['DNS 요청', '11,456'], ['차단 건수', '2,841'], ['차단율', '24.8%'],
      ].map(([label, value]) => <div key={label} class="min-w-0"><dt class="text-xs text-slate-600">{label}</dt><dd class="mt-1 mb-0 ml-0 text-lg font-black text-teal-700 sm:text-2xl">{value}</dd></div>)}
    </dl>
    <svg class="mt-3 h-12 w-full text-teal-700" viewBox="0 0 240 40" preserveAspectRatio="none" aria-hidden="true">
      {[12,18,14,9,8,17,24,30,29,33,32,23,27,36,31,24,36,38,30,35,32,25,36,32].map((height, i) => <rect key={i} x={i * 10} y={40 - height} width="6" height={height} rx="1" fill="currentColor" opacity="0.65" />)}
    </svg>
  </div>;
}

export function StatisticsPrivacyCard({ data, accountRegistered, refresh, onSaved, onClose, disabled }: {
  data: SafeShieldStatistics;
  accountRegistered: boolean | null;
  refresh: () => Promise<unknown>;
  onSaved: (data: SafeShieldStatistics) => void;
  onClose?: () => void;
  disabled: boolean;
}) {
  const [draft, setDraft] = useState(() => statisticsPrivacyDraft(data));
  const { local, cloud, names, clients } = draft;
  const [busy, setBusy] = useState(false);
  const [failure, setFailure] = useState<StatisticsSaveFailure | null>(null);
  const needsAccount = statisticsCloudNeedsAccount(accountRegistered);
  const reconsent = data.cloudSyncStatus === 'reconsent';
  useEffect(() => {
    setDraft(statisticsPrivacyDraft(data));
  }, [data.enabled, data.cloudEnabled, data.cloudNamesEnabled, data.cloudClients.join(','), data.consentVersion, data.privacyPolicyVersion, reconsent]);

  async function save(nextLocal: boolean, nextCloud: boolean, nextNames = false, nextClients: string[] = []) {
    if (busy || disabled || !supportsStatisticsPrivacy(data)) return;
    setBusy(true);
    setFailure(null);
    try {
      await setSafeShieldStatisticsPrivacy(nextLocal, nextCloud, nextNames, nextClients);
      // Read after the mutation, not an already in-flight polling response.
      const saved = await fetchSafeShieldStatistics();
      if (saved.consentVersion !== data.privacyPolicyVersion || saved.privacyPolicyVersion !== data.privacyPolicyVersion ||
          saved.enabled !== nextLocal || saved.cloudEnabled !== nextCloud || saved.cloudNamesEnabled !== nextNames ||
          [...saved.cloudClients].sort().join(',') !== [...nextClients].sort().join(',') ||
          (nextCloud && saved.cloudSyncStatus === 'reconsent')) {
        throw new Error('Statistics privacy state was not confirmed');
      }
      onSaved(saved);
    } catch (error) {
      const code = errorCode(error);
      // Read the current registration: the shared one can be a minute old.
      const [account] = await Promise.all([
        isStatisticsCloudNotReady(code) ? fetchDeviceRegistrationStatus().catch(() => null) : null,
        refresh().catch(() => undefined),
      ]);
      setFailure(statisticsSaveFailure(code, account));
    } finally {
      setBusy(false);
    }
  }

  if (!supportsStatisticsPrivacy(data)) return <StatisticsPrivacySummary data={data} onOpen={() => undefined} disabled />;

  return (
    <section aria-label="네트워크 보호 통계 개인정보 설정" class={cardClass} aria-busy={busy}>
      <div class="flex items-start gap-3">
        <span class="grid size-11 shrink-0 place-items-center rounded-xl bg-teal-50 text-teal-700"><ShieldIcon class="size-6" /></span>
        <div class="min-w-0 flex-1"><h2 class="m-0 text-lg font-black text-slate-950">우리 집 네트워크, 얼마나 안전할까요?</h2>
          <p class="mt-1 mb-0 text-sm leading-6 text-slate-600">SafeShield의 광고 및 유해 도메인 차단 활동을 한눈에 확인하세요.</p></div>
      </div>
      {needsStatisticsConsent(data) && data.consentVersion > 0 && <p role="status" class="mt-3 rounded-lg bg-amber-50 p-3 text-sm text-amber-900">개인정보 안내 또는 서버 동의 상태가 변경되었습니다. 원하는 기능을 다시 선택해 주세요.</p>}
      {reconsent && data.consentVersion === 0 && <p role="status" class="mt-3 text-sm text-amber-700">클라우드 통계를 사용하려면 다시 동의해 주세요.</p>}
      {data.cloudSyncStatus === 'pending' && <p role="status" class="mt-3 text-sm text-slate-600">클라우드 동의를 서버에 전달 중입니다. 확인 전에는 통계가 전송되지 않습니다.</p>}
      <StatisticsExample />
      <p class="mt-4 mb-3 text-sm leading-6 text-slate-700">모든 항목은 선택 사항입니다. 선택하지 않아도 인터넷 연결과 DNS 차단은 정상적으로 이용할 수 있습니다.</p>
      <fieldset disabled={busy || disabled} class="m-0 grid gap-3 border-0 p-0">
        <PrivacyOption icon={<DatabaseIcon class="size-5" />} title="네트워크 보호 통계"
          benefit="어떤 기기에서 얼마나 많은 DNS 요청이 차단되었는지 확인하세요."
          notice="DNS 요청·차단 건수, 기기 이름, MAC·IP 주소 및 DHCP 식별정보를 약 60초마다 수집해 공유기 내부에 최대 7일 보관합니다. 끄면 로컬 통계가 삭제됩니다."
          checked={local} onChange={value => setDraft(old => value ? { ...old, local: true } : { ...old, local: false, cloud: false, names: false })} />
        <PrivacyOption icon={<GlobeIcon class="size-5" />} title="어디서나 보호 현황 확인"
          benefit="외출 중에도 클라우드 콘솔에서 우리 집의 보호 현황을 확인하세요."
          notice="공유기 전체의 시간대별 DNS 요청·차단 건수와 생성 시각, 선택 기기의 임의 ID와 시간대별 집계를 약 30분마다 서버로 전송합니다. 계정·등록 공유기와 연결되며 서버는 접속 IP도 처리합니다. Free 7일 / Pro 30일 보관. 최초 동의 시 등록 및 서버 연결이 필요합니다."
          checked={cloud} disabled={!local || (needsAccount && !cloud)} onChange={value => setDraft(old => value ? { ...old, cloud: true } : { ...old, cloud: false, names: false })} />
        {needsAccount && <div class="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-amber-200 bg-amber-50 p-3 text-sm leading-6 text-amber-900">
          <p class="m-0 min-w-0 flex-1 basis-60">클라우드 통계를 켜려면 먼저 공유기를 SmartSafeHub 계정에 연결해 주세요.</p>
          <a class={accountLinkClass} href="#account">계정 연결하기</a>
        </div>}
        <PrivacyOption icon={<DevicesIcon class="size-5" />} title="클라우드에 기기 이름 표시"
          benefit="iPhone, MacBook 등 자동으로 확인된 이름으로 기기를 쉽게 구분하세요."
          notice="선택 기기의 실제 호스트명을 클라우드 통계와 함께 전송하며, 설정 변경 시 이미 통계가 있는 기기의 현재 이름을 먼저 동기화할 수 있습니다. 같은 보관기간을 적용합니다. 이름에 개인정보가 포함될 수 있으며 IP·MAC 주소 형태의 이름은 전송하지 않습니다. 이름 표시를 끄면 서버 반영 후 기존 이름이 정리됩니다."
          checked={names} disabled={!local || !cloud} onChange={value => setDraft(old => ({ ...old, names: value }))} />
        {local && cloud && <p class="m-0 text-xs leading-5 text-slate-600">클라우드에서 확인할 기기는 설정 저장 후 연결된 기기 메뉴에서 선택할 수 있습니다. 선택하지 않은 기기는 전체 집계에만 포함됩니다.{clients.length > 0 ? ` 기존 허용 기기 ${clients.length}대는 유지됩니다.` : ''}</p>}
      </fieldset>
      <div class="mt-4 rounded-xl bg-teal-50 p-3 text-sm leading-6 text-slate-700">
        <p class="m-0 font-bold text-teal-700">필요한 정보만 전송합니다.</p>
        <p class="mt-1 mb-0">개별 DNS 질의 도메인과 연결 기기의 원본 MAC·IP 주소 및 DHCP 식별정보는 클라우드 통계로 전송하지 않습니다.</p>
      </div>
      <p class="mt-3 mb-0 text-xs leading-5 text-slate-600">SafeShield에서 언제든지 철회할 수 있습니다. 클라우드 전송을 끄면 서버 반영 후 기존 클라우드 통계가 삭제됩니다. 회사는 클라우드 동의 문안 버전, 동의·변경·철회 시각과 선택 범위 검증값을 기록하며 변경 이력은 수신 후 1년, 현재 상태는 연결 및 처리에 필요한 기간 보관합니다.</p>
      <details class="mt-3 rounded-lg border border-slate-200 p-3 text-xs leading-5 text-slate-600">
        <summary class="cursor-pointer font-bold text-slate-700">개인정보 수집 및 이용 상세 안내</summary>
        <p class="mt-2 mb-0">동의 이후 새로 시작된 시간대만 전송하므로 첫 전송은 늦어질 수 있습니다. 전송을 끄면 대기 중인 데이터가 삭제되지만 진행 중인 요청은 완료될 수 있습니다. 인터넷 연결이 없으면 동의 변경 이력을 공유기에 저장하고 재연결 시 전달합니다. 기기별 전송 대상을 제외하면 서버에 반영된 후 해당 기록을 정리합니다. 이미 전송된 정보는 개인정보 처리방침 페이지에서 직접 삭제하거나 고객지원에 요청할 수 있습니다. 공유기 이용자에게 통계 수집 사실을 알려 주세요. 동의 안내 버전 변경 시 다시 선택해야 합니다.</p>
      </details>
      <div class="mt-3 flex flex-wrap gap-x-4 gap-y-2"><a class="text-sm font-bold text-teal-700 underline" href="https://www.smartsafehub.com/privacy" target="_blank" rel="noopener noreferrer">개인정보 처리방침 · 서버 통계 삭제</a><a class="text-sm font-bold text-teal-700 underline" href="https://www.smartsafehub.com/terms" target="_blank" rel="noopener noreferrer">이용약관</a></div>
      <p class="mt-3 mb-0 text-xs text-slate-600">선택한 설정을 저장하면 선택한 항목의 개인정보 수집 및 이용에 동의합니다. 사용하지 않기를 선택하면 모든 통계 수집·전송이 중단됩니다.</p>
      <div class="mt-4 grid gap-2 sm:flex sm:flex-wrap">
        <button class={buttonClass} type="button" disabled={busy || disabled} onClick={() => void save(false, false)}>사용하지 않기</button>
        <button class="rounded-xl bg-teal-700 px-4 py-2 text-sm font-bold text-white disabled:opacity-50" type="button" disabled={busy || disabled} onClick={() => void save(local, cloud, names, local && cloud ? clients : [])}>{busy ? '저장하는 중…' : '선택한 설정 저장'}</button>
        {onClose && <button class={buttonClass} type="button" disabled={busy} onClick={onClose}>취소</button>}
      </div>
      <p class="mt-3 mb-0 text-xs text-slate-600">SafeShield에서 언제든지 설정을 변경할 수 있습니다. · 동의 문안 v{data.privacyPolicyVersion}</p>
      {failure && <div role="alert" class="mt-3 rounded-xl border border-amber-200 bg-amber-50 p-4 text-sm leading-6 text-amber-900">
        <p class="m-0 font-bold">{failure.title}</p>
        <p class="mt-1 mb-0">{failure.message}</p>
        {failure.link && <a class={`mt-3 ${accountLinkClass}`} href={failure.link.href}>{failure.link.label}</a>}
      </div>}
    </section>
  );
}
