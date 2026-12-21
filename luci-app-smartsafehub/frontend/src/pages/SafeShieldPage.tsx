import { SectionHeading } from '../components/SectionHeading';
import type { ComponentChildren } from 'preact';
import { useEffect, useState } from 'preact/hooks';

import {
  AlertIcon,
  CalendarIcon,
  CheckCircleIcon,
  DatabaseIcon,
  DownloadIcon,
  PowerIcon,
  ShieldIcon,
} from '../components/Icons';
import { SafeShieldStatisticsPanel } from '../components/SafeShieldStatisticsPanel';
import { RelativeTimestamp } from '../components/RelativeTimestamp';
import { ErrorPanel, LoadingPanel } from '../components/StatePanels';
import type { SafeShieldAction } from '../hooks/useSafeShieldActions';
import type { SafeShieldStatistics, SafeShieldStatus } from '../types/safeshield';
import {
  getSafeShieldRefreshErrorMessage,
  getSafeShieldRefreshStep,
  isSafeShieldRefreshTransition,
} from '../utils/safeshieldRefresh';
import {
  formatBytes,
  formatInterval,
  formatNumber,
  formatTimestamp,
  parseArtifactVersionTimestamp,
} from '../app/format';

const SMARTSAFEHUB_PRICING_URL = 'https://www.smartsafehub.com/pricing/';

interface SafeShieldPageProps {
  deviceRecoveryRequired?: boolean;
  action: SafeShieldAction | null;
  actionError: string | null;
  actionMessage: string | null;
  data: SafeShieldStatus | null;
  error: string | null;
  loading: boolean;
  statistics: SafeShieldStatistics | null;
  statisticsError: string | null;
  statisticsLoading: boolean;
  statisticsRefreshing: boolean;
  onDismissFeedback: () => void;
  onRefreshBlocklist: () => void;
  onRetry: () => void;
  onRetryStatistics: () => void;
  onSetEnabled: (enabled: boolean) => void;
  onOpenStatisticsPrivacy: () => void;
  statisticsPrivacySummary?: ComponentChildren;
  statisticsPrivacyEditor?: ComponentChildren;
}

function BooleanState({
  value,
  trueLabel = '정상',
  falseLabel = '확인 필요',
}: {
  value: boolean;
  trueLabel?: string;
  falseLabel?: string;
}) {
  return (
    <span
      class={`inline-flex items-center gap-2 text-sm font-extrabold ${
        value ? 'text-emerald-700' : 'text-slate-500'
      }`}
    >
      <span class={`size-2 rounded-full ${value ? 'bg-emerald-500' : 'bg-slate-300'}`} />
      {value ? trueLabel : falseLabel}
    </span>
  );
}

type ProductProtectionState =
  | 'disabled'
  | 'refreshing'
  | 'protecting'
  | 'paused'
  | 'error'
  | 'attention';

function getProductProtectionState(data: SafeShieldStatus): ProductProtectionState {
  if (!data.enabled || data.status === 'disabled') {
    return 'disabled';
  }

  if (data.status === 'running') {
    return 'refreshing';
  }

  if (
    data.status === 'error' ||
    data.health.overall === 'error' ||
    data.issueCounts.errors > 0
  ) {
    return 'error';
  }

  if (data.status === 'paused') {
    return 'paused';
  }

  if (data.active && data.runtime.dnsmasqRunning && data.runtime.dnsRuntimeOk) {
    return 'protecting';
  }

  return 'attention';
}

function getProtectionSummaryLabel(data: SafeShieldStatus): string {
  if (!data.enabled || data.status === 'disabled') {
    return '비활성화';
  }

  if (data.active && data.runtime.dnsmasqRunning && data.runtime.dnsRuntimeOk) {
    return '보호 중';
  }

  if (data.status === 'paused') {
    return '일시 중지';
  }

  return '확인 필요';
}

function getSummaryLabel(data: SafeShieldStatus): string {
  const protectionState = getProductProtectionState(data);

  if (
    protectionState === 'error' &&
    getProtectionSummaryLabel(data) === '보호 중' &&
    data.runtime.lastErrorCode
  ) {
    return '갱신 실패';
  }

  const labels: Record<ProductProtectionState, string> = {
    disabled: '비활성화',
    refreshing: '갱신 중',
    protecting: '보호 중',
    paused: '일시 중지',
    error: '오류',
    attention: '확인 필요',
  };

  return labels[protectionState];
}

function getArtifactOptimizationLabel(tier: string | null): string {
  if (!tier) {
    return '확인되지 않음';
  }

  return '자동 최적화';
}

function formatArtifactUpdatedAt(version: string | null): ComponentChildren {
  const timestamp = parseArtifactVersionTimestamp(version);
  return timestamp === null
    ? '확인되지 않음'
    : <RelativeTimestamp timestamp={timestamp} />;
}

function getSummaryMessage(data: SafeShieldStatus, needsAuth: boolean): string {
  const protectionState = getProductProtectionState(data);

  if (needsAuth) {
    return '기기 인증이 필요합니다. SmartSafeHub 계정 메뉴에서 연결 코드를 발급해 주세요.';
  }

  if (protectionState === 'protecting') {
    if (data.blocklist.validLineCount > 0) {
      return `${formatNumber(data.blocklist.validLineCount)}개 도메인 차단 규칙으로 DNS를 보호하고 있습니다.`;
    }

    if (data.blocklist.installed) {
      return '차단 목록이 설치되어 있으며 DNS 보호가 정상적으로 동작하고 있습니다.';
    }

    return 'SafeShield 서비스와 DNS 런타임이 정상적으로 동작하고 있습니다.';
  }

  if (protectionState === 'refreshing') {
    return '차단 목록을 최신 상태로 갱신하고 있습니다.';
  }

  if (protectionState === 'disabled') {
    return 'SafeShield DNS 보호가 비활성화되어 있습니다.';
  }

  if (protectionState === 'paused') {
    return 'SafeShield 작업이 일시 중지되어 있습니다.';
  }

  if (protectionState === 'error') {
    if (!data.blocklist.installed || data.blocklist.validLineCount === 0) {
      return '보호 목록이 아직 설치되지 않았습니다. 아래 오류 내용을 확인해 주세요.';
    }
    if (getProtectionSummaryLabel(data) === '보호 중') {
      return '기존 DNS 보호는 유지되고 있지만 최근 차단 목록 갱신을 완료하지 못했습니다.';
    }

    return 'SafeShield 보호 상태에 문제가 발생했습니다. 아래 오류 내용을 확인해 주세요.';
  }

  if (!data.active) {
    return 'SafeShield가 활성화되어 있지만 서비스가 실행 중이 아닙니다.';
  }

  if (!data.runtime.dnsmasqRunning) {
    return 'dnsmasq가 실행 중이 아니어서 DNS 보호 상태를 확인해야 합니다.';
  }

  if (!data.runtime.dnsRuntimeOk) {
    return 'SafeShield DNS 런타임 상태를 확인해야 합니다.';
  }

  return data.summary.message;
}

function getHealthLabel(value: string): string {
  const labels: Record<string, string> = {
    ok: '정상',
    warning: '경고',
    error: '오류',
    unavailable: '사용 불가',
  };

  return labels[value] ?? value;
}

function SummaryBadge({ data, needsAuth }: { data: SafeShieldStatus; needsAuth: boolean }) {
  const protectionState = getProductProtectionState(data);
  const stateClass = needsAuth
    ? 'bg-amber-50 text-amber-800 ring-amber-200'
    : protectionState === 'error'
      ? 'bg-red-50 text-red-700 ring-red-200'
      : protectionState === 'disabled'
        ? 'bg-slate-100 text-slate-700 ring-slate-200'
        : protectionState === 'refreshing'
          ? 'bg-blue-50 text-blue-700 ring-blue-200'
          : protectionState === 'paused' || protectionState === 'attention'
            ? 'bg-amber-50 text-amber-800 ring-amber-200'
            : 'bg-emerald-50 text-emerald-700 ring-emerald-200';

  return (
    <span
      class={`inline-flex items-center rounded-full px-3 py-1.5 text-xs font-extrabold ring-1 ring-inset ${stateClass}`}
    >
      {needsAuth ? '인증 필요' : getSummaryLabel(data)}
    </span>
  );
}


function RefreshDonut({
  failed,
  step,
  total,
}: {
  failed: boolean;
  step: number;
  total: number;
}) {
  const loaderRadius = 17;
  const loaderTrackWidth = 2.5;
  const loaderArcWidth = 3.5;
  const loaderCircumference = 2 * Math.PI * loaderRadius;
  const loaderArcLength = loaderCircumference * 0.22;
  const loaderGapLength = loaderCircumference - loaderArcLength;

  return (
    <span
      aria-label={failed ? `갱신 실패 · ${step}/${total} 단계` : `갱신 ${step}/${total} 단계`}
      class="ssh-safeshield-refresh-donut"
      data-state={failed ? 'error' : 'active'}
      role="progressbar"
      aria-valuemin={0}
      aria-valuemax={total}
      aria-valuenow={step}
    >
      <svg
        aria-hidden="true"
        class={
          failed
            ? 'ssh-safeshield-refresh-loader-svg ssh-safeshield-refresh-loader-svg-error'
            : 'ssh-safeshield-refresh-loader-svg'
        }
        viewBox="0 0 48 48"
      >
        <circle
          class="ssh-safeshield-refresh-loader-track"
          cx="24"
          cy="24"
          fill="none"
          r={loaderRadius}
          stroke="currentColor"
          strokeWidth={loaderTrackWidth}
        />
        {!failed ? (
          <circle
            class="ssh-safeshield-refresh-loader-arc"
            cx="24"
            cy="24"
            fill="none"
            r={loaderRadius}
            stroke="currentColor"
            strokeDasharray={`${loaderArcLength} ${loaderGapLength}`}
            strokeLinecap="round"
            strokeWidth={loaderArcWidth}
          />
        ) : null}
      </svg>
      <span class="ssh-safeshield-refresh-donut-label">
        {failed ? '!' : `${step}/${total}`}
      </span>
    </span>
  );
}

function RefreshProgress({ data, needsAuth }: { data: SafeShieldStatus; needsAuth: boolean }) {
  const refreshing = isSafeShieldRefreshTransition(data.status, data.stage);
  const protectionState = getProductProtectionState(data);
  const failed = protectionState === 'error';

  if (!refreshing && !failed) {
    return null;
  }

  const step = getSafeShieldRefreshStep(data.stage);
  const errorMessage = failed
    ? needsAuth
      ? '기기 인증을 완료한 뒤 보호 목록을 갱신할 수 있습니다.'
      : getSafeShieldRefreshErrorMessage(data.runtime.lastErrorCode, data.stage)
    : null;

  return (
    <div
      aria-live={failed ? 'assertive' : 'polite'}
      class="ssh-safeshield-refresh"
      data-state={failed ? 'error' : 'active'}
      role={failed ? 'alert' : 'status'}
    >
      <RefreshDonut failed={failed} step={step.number} total={step.total} />
      <div class="ssh-safeshield-refresh-copy">
        <p class="ssh-safeshield-refresh-kicker">
          {failed
            ? `갱신 실패 · ${step.number}/${step.total}`
            : `갱신 ${step.number}/${step.total}`}
        </p>
        <p class="ssh-safeshield-refresh-title">
          {failed ? `${step.label} 단계에서 문제가 발생했습니다.` : step.label}
        </p>
        <p class="ssh-safeshield-refresh-description">
          {errorMessage ?? step.description}
        </p>
        {failed && data.runtime.lastErrorCode ? (
          <p class="ssh-safeshield-refresh-error-code">
            오류 코드: <code>{data.runtime.lastErrorCode}</code>
          </p>
        ) : null}
      </div>
    </div>
  );
}

function SummaryFact({ label, value }: { label: string; value: ComponentChildren }) {
  return (
    <div class="bg-white px-5 py-4 sm:px-6">
      <dt class="text-[0.68rem] font-black uppercase tracking-[0.14em] text-slate-400">
        {label}
      </dt>
      <dd class="mt-2 mb-0 ml-0 text-sm font-extrabold text-slate-950" title={typeof value === 'string' ? value : undefined}>
        {value}
      </dd>
    </div>
  );
}


type SafeShieldPlanTone = 'free' | 'pro' | 'ultimate' | 'paid';

function getSafeShieldPlanName(plan: string | null): string {
  return plan?.trim().toUpperCase() || 'FREE';
}

function getSafeShieldPlanTone(plan: string): SafeShieldPlanTone {
  if (plan === 'FREE') {
    return 'free';
  }

  if (plan === 'PRO') {
    return 'pro';
  }

  if (plan === 'ULTIMATE') {
    return 'ultimate';
  }

  return 'paid';
}

function PlanBadge({ compact = false, plan }: { compact?: boolean; plan: string }) {
  const tone = getSafeShieldPlanTone(plan);
  const paid = tone !== 'free';

  return (
    <span
      class="ssh-safeshield-plan-badge"
      data-compact={compact ? 'true' : 'false'}
      data-tier={tone}
      title={paid ? `${plan} 멤버십` : '무료 플랜'}
    >
      <span aria-hidden="true" class="ssh-safeshield-plan-badge-mark">
        {paid ? '✦' : '•'}
      </span>
      <span>{plan}</span>
    </span>
  );
}

function PlanSummary({ plan }: { plan: string }) {
  const free = getSafeShieldPlanTone(plan) === 'free';

  return (
    <div class="bg-white px-5 py-4 sm:px-6">
      <dt class="text-[0.68rem] font-black uppercase tracking-[0.14em] text-slate-400">
        Plan
      </dt>
      <dd class="mt-2 mb-0 ml-0 flex min-w-0 flex-wrap items-center gap-2">
        <PlanBadge plan={plan} />
        {free ? <span class="ssh-safeshield-plan-caption">기본 플랜</span> : null}
      </dd>
    </div>
  );
}

function FreePlanUpgrade() {
  return (
    <div class="ssh-safeshield-upgrade-card">
      <span aria-hidden="true" class="ssh-safeshield-upgrade-mark">
        ✦
      </span>
      <div class="ssh-safeshield-upgrade-copy">
        <div class="ssh-safeshield-upgrade-meta">
          <span>SmartSafeHub Membership</span>
          <span class="ssh-safeshield-upgrade-soon">Coming soon</span>
        </div>
        <strong>더 강력한 보호 기능을 준비하고 있습니다.</strong>
        <span>프리미엄 보호와 확장된 관리 기능을 미리 확인해 보세요.</span>
      </div>
      <a
        class="ssh-safeshield-upgrade-action"
        href={SMARTSAFEHUB_PRICING_URL}
        rel="noopener noreferrer"
        target="_blank"
      >
        요금제 보기
        <span aria-hidden="true">→</span>
      </a>
    </div>
  );
}

function DetailCard({
  children,
  eyebrow,
  icon,
  title,
}: {
  children: ComponentChildren;
  eyebrow: string;
  icon: ComponentChildren;
  title: string;
}) {
  return (
    <article class="min-w-0 rounded-2xl border border-slate-200 bg-white p-5 shadow-sm shadow-slate-900/5 sm:p-6 xl:p-4 2xl:p-5">
      <div class="flex min-w-0 items-start justify-between gap-4 xl:gap-2">
        <div>
          <p class="m-0 text-[0.68rem] font-black uppercase tracking-[0.16em] text-slate-400">
            {eyebrow}
          </p>
          <h3 class="mt-2 mb-0 text-lg font-black tracking-tight text-slate-950 xl:text-base 2xl:text-lg">{title}</h3>
        </div>
        <span class="grid size-10 shrink-0 place-items-center rounded-xl bg-slate-100 text-slate-500 xl:size-9 2xl:size-10">
          {icon}
        </span>
      </div>
      <dl class="mt-5 mb-0 grid gap-3">{children}</dl>
    </article>
  );
}

function DetailRow({ label, value }: { label: string; value: ComponentChildren }) {
  return (
    <div class="flex min-w-0 items-center justify-between gap-2 border-b border-slate-100 pb-3 last:border-b-0 last:pb-0">
      <dt class="text-sm font-semibold text-slate-500">{label}</dt>
      <dd class="m-0 min-w-0 break-words text-right text-sm font-extrabold text-slate-950">{value}</dd>
    </div>
  );
}

function ActionFeedback({
  error,
  message,
  onDismiss,
}: {
  error: string | null;
  message: string | null;
  onDismiss: () => void;
}) {
  if (!error && !message) {
    return null;
  }

  const failed = error !== null;

  return (
    <div
      aria-live={failed ? 'assertive' : 'polite'}
      class={`mt-4 flex flex-col items-start gap-3 rounded-2xl border px-4 py-3 text-sm sm:flex-row sm:justify-between ${
        failed
          ? 'border-red-200 bg-red-50 text-red-900'
          : 'border-emerald-200 bg-emerald-50 text-emerald-900'
      }`}
      role={failed ? 'alert' : 'status'}
    >
      <div class="flex min-w-0 items-start gap-3">
        {failed ? (
          <AlertIcon class="mt-0.5 size-5 shrink-0" />
        ) : (
          <CheckCircleIcon class="mt-0.5 size-5 shrink-0" />
        )}
        <p class="m-0 font-semibold leading-6">{error ?? message}</p>
      </div>
      <button
        aria-label="알림 닫기"
        class="shrink-0 rounded-lg border-0 bg-transparent px-2 py-1 font-black text-current opacity-60 transition hover:opacity-100 focus:outline-none focus-visible:ring-2 focus-visible:ring-current"
        onClick={onDismiss}
        type="button"
      >
        ×
      </button>
    </div>
  );
}

export function SafeShieldPage({
  deviceRecoveryRequired = false,
  action,
  actionError,
  actionMessage,
  data,
  error,
  loading,
  statistics,
  statisticsError,
  statisticsLoading,
  statisticsRefreshing,
  onDismissFeedback,
  onRefreshBlocklist,
  onRetry,
  onRetryStatistics,
  onSetEnabled,
  onOpenStatisticsPrivacy,
  statisticsPrivacySummary,
  statisticsPrivacyEditor,
}: SafeShieldPageProps) {
  const [lastKnownBlocklistCount, setLastKnownBlocklistCount] = useState<number | null>(null);

  useEffect(() => {
    if (
      data?.available &&
      data.blocklist.validLineCount > 0 &&
      !isSafeShieldRefreshTransition(data.status, data.stage)
    ) {
      setLastKnownBlocklistCount(data.blocklist.validLineCount);
    }
  }, [data?.available, data?.blocklist.validLineCount, data?.stage, data?.status]);



  if (loading) {
    return <LoadingPanel />;
  }

  if (error) {
    return <ErrorPanel message={error} onRetry={onRetry} />;
  }

  if (!data) {
    return <LoadingPanel />;
  }

  if (!data.available) {
    return (
      <section class="rounded-2xl border border-amber-200 bg-amber-50 p-5 sm:p-6">
        <span class="grid size-11 place-items-center rounded-xl bg-amber-100 text-amber-800">
          <AlertIcon class="size-6" />
        </span>
        <h2 class="mt-5 mb-0 text-xl font-extrabold text-amber-950">
          SafeShield 상태 API를 찾을 수 없습니다
        </h2>
        <p class="mt-2 mb-0 text-sm leading-6 text-amber-900">
          safeshield 패키지와 rpcd ucode 플러그인이 설치되어 있는지 확인해 주세요.
        </p>
      </section>
    );
  }

  const enabled = data.enabled;
  const planName = getSafeShieldPlanName(data.entitlement.plan);
  // A failed refresh keeps its last stage for diagnostics. Only an actively
  // running refresh should disable protection and retry controls.
  const refreshing = data.status === 'running';
  // SafeShield r1 does not expose an HTTP status. Use the account helper's
  // confirmed credential conflict, not a generic refresh or network failure.
  const needsAuth = enabled && data.status !== 'disabled' && !refreshing && deviceRecoveryRequired;
  const actionBusy = action !== null;
  const preserveBlocklistCount =
    isSafeShieldRefreshTransition(data.status, data.stage) ||
    getProductProtectionState(data) === 'error';
  const displayedBlocklistCount =
    preserveBlocklistCount &&
    data.blocklist.validLineCount === 0 &&
    lastKnownBlocklistCount !== null
      ? lastKnownBlocklistCount
      : data.blocklist.validLineCount;
  const toggleLabel = enabled
    ? action === 'disable'
      ? '끄는 중…'
      : '보호 끄기'
    : action === 'enable'
      ? '켜는 중…'
      : '보호 켜기';

  function handleToggle(): void {
    if (enabled) {
      const confirmed = window.confirm(
        '보호를 끄면, 현재 차단 목록이 제거되어 위험에 노출될 수 있습니다. 그래도 계속하시겠습니까?',
      );

      if (!confirmed) {
        return;
      }
    }

    onSetEnabled(!enabled);
  }

  return (
    <>
      <SectionHeading
        eyebrow="Protection"
        title="SafeShield 보호 상태"
        description="DNS 보호 상태와 적용 중인 차단 목록을 확인합니다."
      />
      <section class="mb-8 grid min-w-0 gap-4 xl:grid-cols-[minmax(0,1.08fr)_minmax(0,0.92fr)] xl:items-stretch">
        <article aria-label="보호 상태 요약" class="min-w-0 rounded-2xl border border-slate-200 bg-white p-5 shadow-sm shadow-slate-900/5 sm:p-6 xl:h-full">
          <div class="flex flex-col gap-4 lg:flex-row lg:items-start lg:justify-between xl:flex-col 2xl:flex-row">
            <div class="flex min-w-0 items-start gap-3">
              <span class="grid size-10 shrink-0 place-items-center rounded-xl bg-teal-50 text-teal-700">
                <ShieldIcon class="size-5" />
              </span>
              <div class="min-w-0">
                <div class="flex flex-wrap items-center gap-2">
                  <h3 class="m-0 text-base font-black text-slate-950">현재 보호 상태</h3>
                  <SummaryBadge data={data} needsAuth={needsAuth} />
                </div>
                <p class="mt-2 mb-0 text-sm leading-6 text-slate-600">{getSummaryMessage(data, needsAuth)}</p>
              </div>
            </div>
            <div class="flex w-full flex-col gap-2 sm:w-auto sm:flex-row sm:flex-wrap xl:justify-end">
              <button
                class={`inline-flex min-h-11 items-center justify-center gap-2 rounded-xl border px-4 py-2.5 text-sm font-extrabold transition focus:outline-none focus-visible:ring-4 disabled:cursor-not-allowed disabled:opacity-50 ${
                  data.enabled
                    ? 'border-red-200 bg-white text-red-700 hover:border-red-300 hover:bg-red-50 focus-visible:ring-red-100'
                    : 'border-teal-700 bg-teal-700 text-white hover:border-teal-800 hover:bg-teal-800 focus-visible:ring-teal-100'
                }`}
                disabled={actionBusy || refreshing}
                onClick={handleToggle}
                type="button"
              >
                <PowerIcon
                  class={`size-4 ${action === 'enable' || action === 'disable' ? 'animate-pulse' : ''}`}
                />
                {toggleLabel}
              </button>
              <button
                class="inline-flex min-h-11 items-center justify-center gap-2 rounded-xl border border-slate-200 bg-white px-4 py-2.5 text-sm font-extrabold text-slate-700 transition hover:border-teal-300 hover:bg-teal-50 hover:text-teal-800 focus:outline-none focus-visible:ring-4 focus-visible:ring-teal-100 disabled:cursor-not-allowed disabled:opacity-50"
                disabled={!data.enabled || actionBusy || refreshing}
                onClick={onRefreshBlocklist}
                type="button"
              >
                <DownloadIcon
                  class={`size-4 ${action === 'refresh' || refreshing ? 'animate-bounce' : ''}`}
                />
                {action === 'refresh'
                  ? '시작 중…'
                  : refreshing
                    ? '갱신 중…'
                    : data.status === 'error'
                      ? '다시 갱신'
                      : '지금 갱신'}
              </button>
            </div>
          </div>
          {needsAuth ? (
            <a href="#account" class="mt-4 inline-flex min-h-11 items-center rounded-xl border border-teal-700 px-4 text-sm font-bold text-teal-700 no-underline">
              SmartSafeHub 계정으로 이동 →
            </a>
          ) : null}
          <RefreshProgress data={data} needsAuth={needsAuth} />
          <dl class="mt-5 mb-0 grid min-w-0 grid-cols-2 overflow-hidden rounded-xl border border-slate-200 bg-slate-200">
            <SummaryFact label="SafeShield" value={data.version ?? '확인되지 않음'} />
            <SummaryFact label="Blocklist" value={`${formatNumber(displayedBlocklistCount)}개 도메인`} />
            <SummaryFact label="Last refresh" value={<RelativeTimestamp timestamp={data.timestamps.lastSuccess} />} />
            <PlanSummary plan={planName} />
          </dl>
          {planName === 'FREE' ? <FreePlanUpgrade /> : null}
        </article>
        <section
          aria-label="보호 데이터 요약"
          class="min-w-0 rounded-2xl border border-slate-200 bg-white p-5 shadow-sm shadow-slate-900/5 sm:p-6 xl:h-full"
        >
            <div class="flex flex-wrap items-center justify-between gap-3">
              <div class="flex min-w-0 items-center gap-3">
                <span class="grid size-10 shrink-0 place-items-center rounded-xl bg-slate-100 text-slate-500">
                  <DatabaseIcon class="size-5" />
                </span>
                <div>
                  <p class="m-0 text-[0.65rem] font-black uppercase tracking-[0.16em] text-slate-400">
                    Protection data
                  </p>
                  <h3 class="mt-1 mb-0 text-sm font-black text-slate-950">보호 데이터</h3>
                </div>
              </div>
              <span
                aria-label={`보호 데이터 상태: ${
                  data.artifact.resolved && data.blocklist.installed && data.blocklist.verificationOk
                    ? '최신'
                    : '확인 필요'
                }`}
                class={`inline-flex items-center gap-1.5 rounded-full px-2.5 py-1 text-xs font-extrabold ${
                  data.artifact.resolved && data.blocklist.installed && data.blocklist.verificationOk
                    ? 'bg-emerald-50 text-emerald-700'
                    : 'bg-amber-50 text-amber-700'
                }`}
              >
                {data.artifact.resolved && data.blocklist.installed && data.blocklist.verificationOk ? (
                  <CheckCircleIcon class="size-3.5 shrink-0" />
                ) : (
                  <AlertIcon class="size-3.5 shrink-0" />
                )}
                {data.artifact.resolved && data.blocklist.installed && data.blocklist.verificationOk
                  ? '최신'
                  : '확인 필요'}
              </span>
            </div>
            <p class="mt-2 mb-0 text-xs leading-5 text-slate-500">
              SafeShield가 기기 성능에 맞춰 사용하는 보호 목록의 구성과 최신 상태를 확인합니다.
            </p>
            <dl class="mt-3 mb-0 grid grid-cols-1 gap-2 sm:grid-cols-2">
              <div class="min-w-0 rounded-lg border border-slate-200 bg-white px-3 py-2.5">
                <dt class="text-xs font-bold text-slate-500">기기 최적화</dt>
                <dd class="mt-1 mb-0 text-sm font-extrabold text-slate-950">
                  {getArtifactOptimizationLabel(data.artifact.tier)}
                </dd>
              </div>
              <div class="min-w-0 rounded-lg border border-slate-200 bg-white px-3 py-2.5">
                <dt class="text-xs font-bold text-slate-500">마지막 업데이트</dt>
                <dd class="mt-1 mb-0 text-sm font-extrabold leading-5 text-slate-950">
                  {formatArtifactUpdatedAt(data.artifact.version)}
                </dd>
              </div>
            </dl>
            <section aria-label="보호 데이터 세부 정보" class="mt-3 border-t border-slate-200 pt-3">
              <h4 class="m-0 text-xs font-extrabold text-slate-600">세부 정보</h4>
              <dl class="mt-3 mb-0 grid gap-2">
                <DetailRow label="데이터 프로필" value={data.artifact.tier || '확인되지 않음'} />
                <DetailRow label="데이터 버전" value={data.artifact.version || '확인되지 않음'} />
              </dl>
            </section>
            {statisticsPrivacySummary}
        </section>
      </section>

      {statisticsPrivacyEditor}

      <ActionFeedback
        error={actionError}
        message={actionMessage}
        onDismiss={onDismissFeedback}
      />

      <SafeShieldStatisticsPanel
        action={action}
        data={statistics}
        error={statisticsError}
        loading={statisticsLoading}
        onRetry={onRetryStatistics}
        onOpenPrivacy={onOpenStatisticsPrivacy}
        refreshing={statisticsRefreshing}
      />

      <section class="mt-7">
        <SectionHeading
          description="DNS 보호 런타임, 차단 목록, 갱신 일정과 상태 점검 결과를 한곳에서 확인합니다."
          eyebrow="Protection details"
          title="보호 구성"
        />

        <div class="grid min-w-0 grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
          <DetailCard
            eyebrow="Runtime"
            icon={<CheckCircleIcon class="size-5" />}
            title="DNS 보호 런타임"
          >
            <DetailRow
              label="SafeShield 서비스"
              value={<BooleanState falseLabel="중지됨" trueLabel="동작 중" value={data.active} />}
            />
            <DetailRow
              label="DNS 서비스"
              value={<BooleanState falseLabel="중지됨" value={data.runtime.dnsmasqRunning} />}
            />
            <DetailRow label="SafeShield DNS 연동" value={<BooleanState value={data.runtime.dnsRuntimeOk} />} />
            <DetailRow
              label="차단 목록 갱신"
              value={<BooleanState falseLabel="중지됨" value={data.runtime.refreshdRunning} />}
            />
          </DetailCard>

          <DetailCard
            eyebrow="Blocklist"
            icon={<DatabaseIcon class="size-5" />}
            title="차단 목록"
          >
            <DetailRow
              label="적용 규칙"
              value={`${formatNumber(data.blocklist.validLineCount)}개 도메인`}
            />
            <DetailRow label="파일 크기" value={formatBytes(data.blocklist.fileSizeKb * 1024)} />
            <DetailRow
              label="설치 상태"
              value={<BooleanState falseLabel="미설치" trueLabel="설치됨" value={data.blocklist.installed} />}
            />
            <DetailRow
              label="검증 상태"
              value={<BooleanState falseLabel="확인 필요" value={data.blocklist.verificationOk} />}
            />
          </DetailCard>

          <DetailCard
            eyebrow="Refresh schedule"
            icon={<CalendarIcon class="size-5" />}
            title="차단 목록 갱신"
          >
            <DetailRow label="마지막 성공" value={<RelativeTimestamp timestamp={data.timestamps.lastSuccess} />} />
            <DetailRow label="다음 갱신" value={formatTimestamp(data.timestamps.nextRefreshAt)} />
            <DetailRow label="갱신 주기" value={formatInterval(data.timestamps.refreshIntervalS)} />
            <DetailRow
              label="최근 결과"
              value={data.runtime.lastResult || (refreshing ? '갱신 중' : '확인되지 않음')}
            />
          </DetailCard>

          <DetailCard eyebrow="Health" icon={<ShieldIcon class="size-5" />} title="상태 점검">
            <DetailRow label="전체 상태" value={getHealthLabel(data.health.overall)} />
            <DetailRow
              label="경고"
              value={<span class="text-amber-700">{formatNumber(data.issueCounts.warnings)}</span>}
            />
            <DetailRow
              label="오류"
              value={<span class="text-red-700">{formatNumber(data.issueCounts.errors)}</span>}
            />
            <DetailRow label="최근 오류 코드" value={data.runtime.lastErrorCode || '없음'} />
          </DetailCard>
        </div>
      </section>


    </>
  );
}
