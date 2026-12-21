import { SectionHeading } from './SectionHeading';
import { formatNumber, formatTimestamp } from '../app/format';
import type { SafeShieldAction } from '../hooks/useSafeShieldActions';
import type {
  SafeShieldStatistics,
  SafeShieldStatisticsBucket,
} from '../types/safeshield';
import { DatabaseIcon } from './Icons';
import { supportsStatisticsPrivacy } from '../utils/statisticsPrivacy';
import { SafeShieldBlockedBarChart } from './SafeShieldBlockedBarChart';
import { SafeShieldDeviceStatisticsList } from './SafeShieldDeviceStatisticsList';

interface SafeShieldStatisticsPanelProps {
  action: SafeShieldAction | null;
  data: SafeShieldStatistics | null;
  error: string | null;
  loading: boolean;
  onRetry: () => void;
  onOpenPrivacy: () => void;
  refreshing: boolean;
}

const HOUR_SECONDS = 3_600;
const DISPLAY_HOURS = 24;

function blockRate(queries: number, blocked: number): string {
  if (queries <= 0) {
    return '0.0%';
  }

  return `${((blocked / queries) * 100).toFixed(1)}%`;
}

function latestHour(data: SafeShieldStatistics): number {
  const lastBucket = data.hourly[data.hourly.length - 1];

  if (lastBucket?.bucketStart) {
    return lastBucket.bucketStart;
  }

  const timestamp =
    data.updatedAt > 0 ? data.updatedAt : Math.floor(Date.now() / 1_000);
  return Math.floor(timestamp / HOUR_SECONDS) * HOUR_SECONDS;
}

function recentBuckets(data: SafeShieldStatistics): SafeShieldStatisticsBucket[] {
  const byStart = new Map(data.hourly.map((bucket) => [bucket.bucketStart, bucket]));
  const end = latestHour(data);
  const start = end - (DISPLAY_HOURS - 1) * HOUR_SECONDS;

  return Array.from({ length: DISPLAY_HOURS }, (_, index) => {
    const bucketStart = start + index * HOUR_SECONDS;

    return (
      byStart.get(bucketStart) ?? {
        bucketStart,
        queries: 0,
        blocked: 0,
      }
    );
  });
}

function Metric({
  emphasized = false,
  label,
  value,
}: {
  emphasized?: boolean;
  label: string;
  value: string;
}) {
  return (
    <div class="rounded-xl bg-slate-50 p-4 sm:p-5">
      <dt class="text-[0.68rem] font-black uppercase tracking-[0.12em] text-slate-400">
        {label}
      </dt>
      <dd
        class={`mt-2 mb-0 ml-0 text-2xl font-black tracking-tight ${
          emphasized ? 'text-teal-700' : 'text-slate-950'
        }`}
      >
        {value}
      </dd>
    </div>
  );
}

export function SafeShieldStatisticsPanel({
  action,
  data,
  error,
  loading,
  onRetry,
  onOpenPrivacy,
  refreshing,
}: SafeShieldStatisticsPanelProps) {
  if (loading && data === null) {
    return (
      <>
        <SectionHeading eyebrow="Activity" title="최근 24시간 보호 활동" description="DNS 요청과 차단 현황을 확인합니다." />
      <section class="rounded-2xl border border-slate-200 bg-white p-5 shadow-sm shadow-slate-900/5 sm:p-6">
        <p class="m-0 text-sm font-bold text-slate-500">
          차단 통계를 불러오는 중입니다…
        </p>
      </section>
      </>
    );
  }

  if (error && data === null) {
    return (
      <>
        <SectionHeading eyebrow="Activity" title="최근 24시간 보호 활동" description="DNS 요청과 차단 현황을 확인합니다." />
      <section class="rounded-2xl border border-amber-200 bg-amber-50 p-5 sm:p-6">
        <p class="m-0 text-sm font-extrabold text-amber-950">
          차단 통계를 불러오지 못했습니다.
        </p>
        <p class="mt-2 mb-0 text-xs leading-5 text-amber-800">{error}</p>
        <button
          class="mt-4 inline-flex min-h-9 items-center justify-center rounded-xl border border-amber-300 bg-white px-3 py-2 text-xs font-extrabold text-amber-900 transition hover:bg-amber-100 focus:outline-none focus-visible:ring-4 focus-visible:ring-amber-100"
          onClick={onRetry}
          type="button"
        >
          다시 시도
        </button>
      </section>
      </>
    );
  }

  if (!data) {
    return (
      <>
        <SectionHeading eyebrow="Activity" title="최근 24시간 보호 활동" description="DNS 요청과 차단 현황을 확인합니다." />
        <section class="rounded-2xl border border-slate-200 bg-white p-5 shadow-sm shadow-slate-900/5 sm:p-6">
          <p class="m-0 text-sm leading-6 text-slate-600">
            현재 SafeShield에서 통계 데이터를 제공하지 않습니다. SafeShield 설치 및 통계 설정을 확인해 주세요.
          </p>
        </section>
      </>
    );
  }

  if (!data.enabled || !data.available) {
    return <>
      <SectionHeading eyebrow="Activity" title="최근 24시간 보호 활동" description="개별 DNS 질의 도메인은 저장하지 않고 요청·차단 건수와 기기별 통계를 공유기 내부에 집계합니다." />
      <section class="flex flex-col items-center gap-4 rounded-2xl border border-slate-200 bg-white px-5 py-8 text-center shadow-sm sm:px-6 sm:py-10">
        <span class="grid size-12 place-items-center rounded-full bg-teal-50 text-teal-700"><DatabaseIcon class="size-6" /></span>
        <div class="flex max-w-lg flex-col gap-2">
          <p class="m-0 text-base font-black text-slate-950">{data.enabled ? '보호 통계를 집계하고 있습니다.' : 'SafeShield의 보호 활동을 확인해 보세요.'}</p>
          <p class="m-0 text-sm leading-6 text-slate-600">{data.enabled ? '첫 통계가 수집되면 차단 현황을 확인할 수 있습니다.' : '통계를 사용하면 차단 건수, 차단율과 기기별 보호 현황을 확인할 수 있습니다.'}</p>
        </div>
        <button type="button" class="inline-flex min-h-11 items-center justify-center rounded-xl border border-slate-300 px-4 py-2.5 text-sm font-bold text-slate-700 disabled:opacity-50"
          disabled={action !== null || error !== null || !supportsStatisticsPrivacy(data)} onClick={onOpenPrivacy}>보호 통계 설정하기</button>
        {!supportsStatisticsPrivacy(data) && <p class="m-0 text-xs leading-5 text-amber-700">최신 SmartSafeHub와 SafeShield로 업데이트해 주세요.</p>}
      </section>
    </>;
  }

  const buckets = recentBuckets(data);
  const latest = buckets[buckets.length - 1];
  const recentTotals = buckets.reduce(
    (totals, bucket) => ({
      queries: totals.queries + bucket.queries,
      blocked: totals.blocked + bucket.blocked,
    }),
    { queries: 0, blocked: 0 },
  );
  const collectionStatus = data.enabled
    ? data.collectorRunning ? '활성화 · 수집 중' : '활성화 · 시작 중'
    : '비활성화';

  return (
    <>
      <SectionHeading
        action={
          <div class="flex items-center gap-3 rounded-xl border border-slate-100 bg-slate-50 px-3 py-2.5">
            <span class="grid size-10 shrink-0 place-items-center rounded-xl bg-slate-100 text-slate-500">
              <DatabaseIcon class="size-5" />
            </span>
            <div class="text-right">
              <p class="m-0 text-[0.68rem] font-bold text-slate-400">통계 수집</p>
              <p
                class={`mt-1 mb-0 text-xs font-extrabold ${
                  data.enabled
                    ? 'text-emerald-700'
                    : 'text-slate-500'
                }`}
                role="status"
              >
                {collectionStatus}
              </p>
            </div>
            <button type="button" class="rounded-lg border border-slate-300 px-3 py-2 text-xs font-bold text-slate-700 disabled:opacity-50"
              disabled={action !== null || error !== null || !supportsStatisticsPrivacy(data)} onClick={onOpenPrivacy}>
              설정 변경
            </button>
          </div>
        }
        eyebrow="Activity"
        title="최근 24시간 보호 활동"
        description="개별 DNS 질의 도메인은 저장하지 않고 요청·차단 건수와 기기별 통계를 공유기 내부에 집계합니다."
      />
    <section
      class="rounded-2xl border border-slate-200 bg-white p-5 shadow-sm shadow-slate-900/5 sm:p-6"
    >
      <dl class="mt-2 grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
        <Metric label="최근 24시간 DNS 요청" value={formatNumber(recentTotals.queries)} />
        <Metric
          emphasized
          label="최근 24시간 차단"
          value={formatNumber(recentTotals.blocked)}
        />
        <Metric
          label="최근 24시간 차단율"
          value={blockRate(recentTotals.queries, recentTotals.blocked)}
        />
        <Metric label="현재 시간 차단" value={formatNumber(latest?.blocked ?? 0)} />
      </dl>

      <div class="mt-5 rounded-xl bg-slate-50/70 p-4 sm:p-5">
        <div class="flex flex-wrap items-end justify-between gap-3">
          <div>
            <p class="m-0 text-xs font-bold text-slate-500">최근 24시간</p>
            <h3 class="mt-1 mb-0 text-base font-extrabold text-slate-950">
              시간대별 차단 요청
            </h3>
          </div>
          <span class="text-xs font-bold text-slate-500">
            {refreshing
              ? '갱신 중…'
              : `마지막 집계 ${formatTimestamp(data.updatedAt)}`}
          </span>
        </div>

        <SafeShieldBlockedBarChart buckets={buckets} />
      </div>

      <SafeShieldDeviceStatisticsList
        deviceLimit={data.deviceLimit}
        devices={data.devices}
        truncated={data.devicesTruncated}
      />

      <div class="mt-5 flex flex-wrap gap-x-5 gap-y-2 border-t border-slate-100 pt-4 text-xs leading-5 text-slate-500">
        <span>수집 누적 DNS 요청 {formatNumber(data.totals.queries)}</span>
        <span>수집 누적 차단 {formatNumber(data.totals.blocked)}</span>
        <span>수집 시작 {formatTimestamp(data.startedAt)}</span>
        <span>보존 {formatNumber(data.retentionHours)}시간</span>
        {data.volatile ? <span>재부팅 시 초기화되는 메모리 통계</span> : null}
      </div>

      {error ? (
        <p class="mt-3 mb-0 text-xs font-bold text-amber-700">
          최근 자동 갱신에 실패했습니다. 현재 표시된 마지막 정상 통계를 유지합니다.
        </p>
      ) : null}
    </section>
    </>
  );
}
