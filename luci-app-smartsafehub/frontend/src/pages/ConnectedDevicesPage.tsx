import { SectionHeading } from '../components/SectionHeading';
import type { ComponentChildren, TargetedEvent } from 'preact';
import { useMemo, useRef, useState } from 'preact/hooks';

import {
  CableIcon,
  ClockIcon,
  DevicesIcon,
  GlobeIcon,
  SearchIcon,
  WifiIcon,
} from '../components/Icons';
import { ErrorPanel, LoadingPanel } from '../components/StatePanels';
import type {
  ConnectedDevice,
  ConnectedDevicesSummary,
  DeviceConnection,
} from '../types/devices';

import type { SafeShieldStatistics } from '../types/safeshield';
import { errorCode } from '../utils/errors';
import { canEditStatisticsClients, isStatisticsCloudNotReady, MAX_STATISTICS_CLIENTS, statisticsClientMac,
  statisticsClientScopeKey, supportsStatisticsPrivacy, toggleStatisticsClient } from '../utils/statisticsPrivacy';

interface DeviceStatisticsPrivacy {
  data: SafeShieldStatistics | null;
  error: string | null;
  loading: boolean;
  onSave: (base: string, clients: string[]) => Promise<void>;
  onRetry: () => void;
}

interface ConnectedDevicesPageProps {
  data: ConnectedDevicesSummary | null;
  error: string | null;
  loading: boolean;
  onRetry: () => void;
  privacy?: DeviceStatisticsPrivacy;
}

type DeviceFilter = 'all' | 'online' | 'wifi' | 'ethernet' | 'offline';

const FILTERS: Array<{ value: DeviceFilter; label: string }> = [
  { value: 'all', label: '전체' },
  { value: 'online', label: '현재 연결' },
  { value: 'wifi', label: 'Wi-Fi' },
  { value: 'ethernet', label: '유선/기타' },
  { value: 'offline', label: '최근 기기' },
];

const DEVICE_NAME_COLLATOR = new Intl.Collator('ko');
const LEASE_DATE_FORMATTER = new Intl.DateTimeFormat('ko-KR', {
  month: 'numeric',
  day: 'numeric',
  hour: '2-digit',
  minute: '2-digit',
});

function connectionLabel(connection: DeviceConnection): string {
  switch (connection) {
    case 'wifi':
      return 'Wi-Fi';
    case 'ethernet':
      return '유선/기타';
    default:
      return '연결 방식 미확인';
  }
}

function deviceName(device: ConnectedDevice): string {
  return device.hostname ?? device.ipv4Address ?? '이름 없는 기기';
}

function signalLabel(signal: number | null): string | null {
  if (signal === null) {
    return null;
  }
  if (signal >= -50) {
    return '매우 좋음';
  }
  if (signal >= -60) {
    return '좋음';
  }
  if (signal >= -70) {
    return '보통';
  }
  return '약함';
}

function formatDuration(seconds: number | null): string | null {
  if (seconds === null || seconds < 0) {
    return null;
  }

  const days = Math.floor(seconds / 86_400);
  const hours = Math.floor((seconds % 86_400) / 3_600);
  const minutes = Math.floor((seconds % 3_600) / 60);

  if (days > 0) {
    return `${days}일 ${hours}시간`;
  }
  if (hours > 0) {
    return `${hours}시간 ${minutes}분`;
  }
  return `${Math.max(minutes, 1)}분`;
}

function leaseLabel(device: ConnectedDevice): string | null {
  if (!device.leaseActive) {
    return null;
  }
  if (device.leaseExpiresAt === null) {
    return 'DHCP 임대 활성';
  }

  return `DHCP ${LEASE_DATE_FORMATTER.format(
    new Date(device.leaseExpiresAt * 1000),
  )}까지`;
}

function matchesFilter(device: ConnectedDevice, filter: DeviceFilter): boolean {
  switch (filter) {
    case 'online':
      return device.online;
    case 'wifi':
      return device.online && device.connection === 'wifi';
    case 'ethernet':
      return device.online && device.connection === 'ethernet';
    case 'offline':
      return !device.online;
    default:
      return true;
  }
}

function DeviceStatusBadge({ device }: { device: ConnectedDevice }) {
  return (
    <span
      class={`inline-flex items-center gap-2 rounded-full px-3 py-1.5 text-xs font-extrabold ring-1 ring-inset ${
        device.online
          ? 'bg-emerald-50 text-emerald-700 ring-emerald-200'
          : 'bg-slate-100 text-slate-600 ring-slate-200'
      }`}
    >
      <span
        class={`size-2 rounded-full ${device.online ? 'bg-emerald-500' : 'bg-slate-400'}`}
      />
      {device.online ? '현재 연결' : '최근 임대'}
    </span>
  );
}

function DeviceCard({ device, privacyControl }: { device: ConnectedDevice; privacyControl?: ComponentChildren }) {
  const signal = signalLabel(device.signalDbm);
  const connected = formatDuration(device.connectedSeconds);
  const lease = leaseLabel(device);

  return (
    <article class="rounded-2xl border border-slate-200 bg-white p-4 shadow-sm shadow-slate-900/5 sm:p-5">
      <div class="flex min-w-0 flex-col items-start gap-4 sm:flex-row sm:justify-between">
        <div class="flex min-w-0 items-start gap-3">
          <span
            class={`grid size-11 shrink-0 place-items-center rounded-xl ${
              device.connection === 'wifi'
                ? 'bg-teal-50 text-teal-700'
                : device.connection === 'ethernet'
                  ? 'bg-blue-50 text-blue-700'
                  : 'bg-slate-100 text-slate-600'
            }`}
          >
            {device.connection === 'wifi' ? (
              <WifiIcon class="size-6" />
            ) : device.connection === 'ethernet' ? (
              <CableIcon class="size-6" />
            ) : (
              <DevicesIcon class="size-6" />
            )}
          </span>
          <div class="min-w-0">
            <h3 class="m-0 break-words text-base font-extrabold text-slate-950">
              {deviceName(device)}
            </h3>
            <p class="mt-1 mb-0 break-all font-mono text-xs leading-5 text-slate-500">
              {device.mac}
            </p>
          </div>
        </div>
        <span class="shrink-0 self-start"><DeviceStatusBadge device={device} /></span>
      </div>

      <dl class="mt-5 grid gap-3 text-sm sm:grid-cols-2">
        <div class="rounded-xl bg-slate-50 p-3.5">
          <dt class="text-xs font-bold text-slate-500">IP 주소</dt>
          <dd class="mt-1.5 mb-0 ml-0 font-extrabold text-slate-900">
            {device.ipv4Address ?? '확인되지 않음'}
          </dd>
        </div>
        <div class="rounded-xl bg-slate-50 p-3.5">
          <dt class="text-xs font-bold text-slate-500">연결 방식</dt>
          <dd class="mt-1.5 mb-0 ml-0 font-extrabold text-slate-900">
            {connectionLabel(device.connection)}
          </dd>
        </div>
      </dl>

      <div class="mt-4 flex flex-wrap gap-2 text-xs font-bold text-slate-600">
        {device.ssid ? (
          <span class="rounded-full bg-teal-50 px-3 py-1.5 text-teal-800">
            {device.ssid}{device.bandLabel ? ` · ${device.bandLabel}` : ''}
          </span>
        ) : null}
        {signal ? (
          <span class="rounded-full bg-slate-100 px-3 py-1.5">
            신호 {signal} · {device.signalDbm} dBm
          </span>
        ) : null}
        {connected ? (
          <span class="rounded-full bg-slate-100 px-3 py-1.5">
            연결 {connected}
          </span>
        ) : null}
        {lease ? (
          <span class="rounded-full bg-slate-100 px-3 py-1.5">{lease}</span>
        ) : null}
        {device.interface ? (
          <span class="rounded-full bg-slate-100 px-3 py-1.5">
            {device.interface}
          </span>
        ) : null}
      </div>
      {privacyControl}
    </article>
  );
}

export function ConnectedDevicesPage({
  data,
  error,
  loading,
  onRetry,
  privacy,
}: ConnectedDevicesPageProps) {
  const [query, setQuery] = useState('');
  const [filter, setFilter] = useState<DeviceFilter>('all');
  const [edit, setEdit] = useState<{ base: string; clients: string[] } | null>(null);
  const [saving, setSaving] = useState(false);
  const savingRef = useRef(false);
  const [feedback, setFeedback] = useState('');
  const privacyData = privacy?.data;
  const ready = !!privacyData && canEditStatisticsClients(privacyData) && !privacy?.error && !privacy?.loading;
  const base = privacyData ? statisticsClientScopeKey(privacyData) : '';
  const conflict = edit !== null && edit.base !== base;
  const savedClients = privacyData?.cloudClients ?? [];
  const clients = edit?.clients ?? savedClients;
  const dirty = edit !== null && JSON.stringify([...clients].sort()) !== JSON.stringify([...savedClients].sort());
  const knownMacs = new Set(data?.devices.map(device => statisticsClientMac(device.mac)) ?? []);
  const missingClients = [...new Set([...savedClients, ...clients])].filter(mac => !knownMacs.has(mac));

  function toggleClient(mac: string, allowed: boolean) {
    if (!ready || conflict || savingRef.current) return;
    setFeedback('');
    setEdit(old => ({ base: old?.base ?? base, clients: toggleStatisticsClient(old?.clients ?? savedClients, mac, allowed) }));
  }

  async function saveClients() {
    if (!privacy || !ready || !edit || conflict || !dirty || savingRef.current) return;
    savingRef.current = true;
    setSaving(true);
    setFeedback('');
    try {
      await privacy.onSave(edit.base, edit.clients);
      setEdit(null);
      setFeedback('전송 대상 설정을 저장했습니다. 서버에는 동의 변경이 확인된 후 반영됩니다.');
    } catch (error) {
      setEdit(null);
      setFeedback(isStatisticsCloudNotReady(errorCode(error))
        ? 'SmartSafeHub 서버 연결이 준비되지 않아 저장하지 못했습니다. 공유기를 켠 직후라면 5분 정도 뒤에 다시 선택해 주세요. 계속되면 SmartSafeHub 계정 메뉴에서 연결 상태를 확인해 주세요.'
        : '설정 적용을 확인하지 못했습니다. 최신 설정을 확인하고 다시 선택해 주세요.');
    } finally {
      savingRef.current = false;
      setSaving(false);
    }
  }


  const devices = useMemo(() => {
    if (!data) {
      return [];
    }

    const normalized = query.trim().toLocaleLowerCase();
    return [...data.devices]
      .filter((device) => matchesFilter(device, filter))
      .filter((device) => {
        if (!normalized) {
          return true;
        }

        return [device.hostname, device.ipv4Address, device.mac, device.ssid]
          .filter((value): value is string => Boolean(value))
          .some((value) => value.toLocaleLowerCase().includes(normalized));
      })
      .sort((left, right) => {
        if (left.online !== right.online) {
          return left.online ? -1 : 1;
        }
        if (left.connection !== right.connection) {
          return left.connection === 'wifi' ? -1 : 1;
        }
        return DEVICE_NAME_COLLATOR.compare(deviceName(left), deviceName(right));
      });
  }, [data, filter, query]);

  if (loading) {
    return <LoadingPanel />;
  }
  if (error) {
    return <ErrorPanel message={error} onRetry={onRetry} />;
  }
  if (!data) {
    return null;
  }

  return (
    <>
      <SectionHeading eyebrow="Overview" title="연결 기기 현황" description="네트워크에 연결되었거나 최근 확인된 기기를 요약합니다." />
      <section aria-label="연결 기기 요약" class="grid gap-4 sm:grid-cols-2 xl:grid-cols-4">
        <SummaryCard
          description={`${data.totals.offline}대는 최근 DHCP 임대에서 확인`}
          icon={<DevicesIcon class="size-6" />}
          label="확인된 기기"
          value={data.totals.known}
        />
        <SummaryCard
          description="Wi-Fi 또는 ARP에서 현재 확인됨"
          icon={<ClockIcon class="size-6" />}
          label="현재 연결"
          value={data.totals.online}
        />
        <SummaryCard
          description="무선 AP에 연결된 기기"
          icon={<WifiIcon class="size-6" />}
          label="Wi-Fi"
          value={data.totals.wireless}
        />
        <SummaryCard
          description="LAN ARP에서 확인된 비무선 기기"
          icon={<CableIcon class="size-6" />}
          label="유선/기타"
          value={data.totals.ethernet}
        />
      </section>

      {privacy && <section aria-label="클라우드 상세 통계 설정" class="mt-5 rounded-2xl border border-slate-200 bg-white p-4 sm:p-5" aria-busy={saving}>
        <div class="flex flex-wrap items-center justify-between gap-3">
          <div class="flex min-w-0 items-center gap-3">
            <span class="grid size-10 shrink-0 place-items-center rounded-xl bg-teal-50 text-teal-700"><GlobeIcon class="size-5" /></span>
            <div><h2 class="m-0 text-base font-black text-slate-950">클라우드 상세 통계</h2>
              {ready && <p class="mt-1 mb-0 text-xs text-slate-600">{clients.length}대 선택 · {privacyData?.cloudNamesEnabled ? '기기 이름 표시 사용 중' : '기기 이름 표시 사용 안 함'}{privacyData?.cloudSyncStatus === 'pending' ? ' · 서버 확인 중' : ''}</p>}</div>
          </div>
          <a href="#safeshield" class="inline-flex min-h-11 items-center text-sm font-bold text-teal-700 underline">보호 통계 설정</a>
        </div>
        {privacy.error ? <p class="mb-0 text-sm text-slate-600">통계 설정을 확인하지 못했습니다. <button type="button" class="font-bold text-teal-700 underline" onClick={privacy.onRetry}>다시 확인</button></p>
          : privacy.loading || !privacyData ? <p class="mb-0 text-sm text-slate-600">통계 설정 확인 중…</p>
          : !supportsStatisticsPrivacy(privacyData) ? <p class="mb-0 text-sm text-slate-600">최신 SmartSafeHub와 SafeShield로 업데이트해 주세요.</p>
          : !ready ? <p class="mb-0 text-sm text-slate-600">SafeShield에서 클라우드 보호 통계에 먼저 동의하면 기기별 전송을 설정할 수 있습니다.</p>
          : <>
            <p class="mt-3 mb-0 text-sm leading-6 text-slate-700">클라우드 콘솔에서 확인할 기기를 아래 목록에서 선택하세요. 본인의 기기 또는 해당 이용자의 동의 등 적법한 처리 근거가 확보된 기기만 선택할 수 있습니다. 신규·방문자 기기는 자동으로 허용되지 않으며, 선택하지 않은 기기는 전체 집계에만 포함됩니다.</p>
            <p class="mt-2 mb-0 text-xs leading-5 text-slate-600">선택한 기기의 임의 ID와 시간대별 DNS 요청·차단 집계{privacyData?.cloudNamesEnabled ? ', 자동 확인된 기기 이름' : ''}를 약 30분마다 전송합니다. Free 7일 / Pro 30일 보관. 원본 MAC·IP 주소 및 DHCP 식별정보는 전송하지 않습니다. 허용을 해제하면 서버 반영 후 해당 기기의 상세 기록이 삭제됩니다.{privacyData?.cloudNamesEnabled ? ' 기기 이름에는 개인정보가 포함될 수 있습니다.' : ''}</p>
            {missingClients.length > 0 && <div class="mt-4 min-w-0 border-t border-slate-200 pt-4">
              <h3 class="m-0 text-sm font-bold text-slate-950">현재 목록에 없는 허용 기기</h3>
              <p class="mt-1 mb-2 text-xs text-slate-600">연결되지 않은 기기도 여기에서 전송 허용을 해제할 수 있습니다.</p>
              {missingClients.map(mac => <label key={mac} class="flex min-h-11 min-w-0 items-center justify-between gap-2 border-b border-slate-200 py-2 text-sm last:border-b-0"><span class="break-all font-mono">{mac}</span><input type="checkbox" aria-label={`${mac} 클라우드 상세 통계 전송 허용`} class="size-5 shrink-0 accent-teal-700" checked={clients.includes(mac)} disabled={saving || conflict || (!clients.includes(mac) && clients.length >= MAX_STATISTICS_CLIENTS)} onChange={e => toggleClient(mac, e.currentTarget.checked)} /></label>)}
            </div>}
            {clients.length >= MAX_STATISTICS_CLIENTS && <p class="text-xs text-slate-600">최대 {MAX_STATISTICS_CLIENTS}대까지 선택할 수 있습니다.</p>}
          </>}
        {conflict && <p role="status" class="mb-0 text-sm text-amber-700">다른 곳에서 통계 설정이 변경되었습니다. 변경을 취소한 후 다시 선택해 주세요.</p>}
        {feedback && <p role="status" class="mb-0 text-sm text-slate-700">{feedback}</p>}

      </section>}

      <section class="mt-7" aria-label="기기 목록 및 필터">
        <SectionHeading eyebrow="Device inventory" title="기기 목록" description="연결된 기기를 검색하고 무선·유선 상태별로 확인합니다."
          action={privacy ? null : <a href="#safeshield" class="inline-flex rounded-xl border border-slate-300 px-3 py-2 text-sm font-bold text-teal-700 no-underline">클라우드 보호 통계 설정 →</a>} />
        <div class="rounded-2xl border border-slate-200 bg-white p-4 shadow-sm shadow-slate-900/5 sm:p-5">
          <div class="flex min-w-0 flex-col gap-3 lg:flex-row lg:items-center lg:justify-between">
            <div class="ssh-touch-scroll flex min-w-0 gap-2 overflow-x-auto pb-1 lg:flex-1" role="group" aria-label="기기 필터">
              {FILTERS.map((item) => (
                <button
                  aria-pressed={filter === item.value}
                  class={`min-h-10 shrink-0 rounded-xl border px-4 py-2 text-sm font-extrabold transition ${
                    filter === item.value
                      ? 'border-teal-700 bg-teal-700 text-white'
                      : 'border-slate-200 bg-white text-slate-600 hover:bg-slate-50 hover:text-slate-950'
                  }`}
                  key={item.value}
                  onClick={() => setFilter(item.value)}
                  type="button"
                >
                  {item.label}
                </button>
              ))}
            </div>
            <label class="relative block w-full lg:w-72 lg:shrink-0 xl:w-80">
              <span class="sr-only">기기 검색</span>
              <span class="pointer-events-none absolute inset-y-0 left-0 flex w-11 items-center justify-center text-slate-400">
                <SearchIcon class="size-5" />
              </span>
              <input
                class="min-h-11 w-full rounded-xl border-2 border-slate-300 bg-slate-50 py-2.5 pr-4 pl-11 text-sm font-semibold text-slate-950 shadow-inner outline-none transition placeholder:text-slate-400 focus:border-teal-500 focus:bg-white focus:ring-4 focus:ring-teal-100"
                onInput={(event: TargetedEvent<HTMLInputElement>) => setQuery(event.currentTarget.value)}
                placeholder="이름, IP, MAC 또는 SSID 검색"
                type="search"
                value={query}
              />
            </label>
          </div>
        </div>
      </section>

      {devices.length ? (
        <section aria-live="polite" class="mt-5 grid gap-4 lg:grid-cols-2">
          {devices.map((device) => (
            <DeviceCard device={device} key={device.id} privacyControl={ready && statisticsClientMac(device.mac) ? (
              <label class="mt-4 flex min-h-11 min-w-0 items-center gap-3 border-t border-slate-200 pt-3">
                <GlobeIcon class="size-5 shrink-0 text-teal-700" />
                <span class="min-w-0 flex-1"><strong class="block text-sm text-slate-950">클라우드 상세 통계</strong>
                  <span class="text-xs text-slate-600">{clients.includes(device.mac.toLowerCase()) !== savedClients.includes(device.mac.toLowerCase())
                    ? (clients.includes(device.mac.toLowerCase()) ? '저장 후 전송 허용' : '저장 후 전송 중지')
                    : (clients.includes(device.mac.toLowerCase()) ? '전송 허용' : '전송 안 함')}</span></span>
                <input type="checkbox" aria-label={`${deviceName(device)} 클라우드 상세 통계 전송 허용`} class="size-5 shrink-0 accent-teal-700" checked={clients.includes(device.mac.toLowerCase())}
                  disabled={saving || conflict || (!clients.includes(device.mac.toLowerCase()) && clients.length >= MAX_STATISTICS_CLIENTS)} onChange={e => toggleClient(device.mac, e.currentTarget.checked)} />
              </label>
            ) : null} />
          ))}
        </section>
      ) : (
        <section class="mt-5 rounded-2xl border border-dashed border-slate-300 bg-white p-5 text-center sm:p-8">
          <DevicesIcon class="mx-auto size-10 text-slate-400" />
          <h2 class="mt-4 mb-0 text-lg font-extrabold text-slate-950">
            조건에 맞는 기기가 없습니다
          </h2>
          <p class="mt-2 mb-0 text-sm text-slate-600">
            검색어 또는 필터를 변경해 주세요.
          </p>
        </section>
      )}

        {edit && <div class="sticky bottom-2 z-10 mt-4 flex min-w-0 flex-col gap-2 rounded-xl border border-slate-200 bg-white p-3 shadow-lg sm:flex-row sm:flex-wrap sm:items-center">
          <span class="mr-auto text-xs font-bold text-slate-600">{clients.length}대 선택 · {dirty ? '저장되지 않음' : '변경 없음'}</span>
          <button type="button" class="min-h-11 w-full rounded-xl border border-slate-300 px-3 py-2 text-sm font-bold text-slate-700 sm:w-auto" disabled={saving} onClick={() => { setEdit(null); setFeedback(''); }}>변경 취소</button>
          <button type="button" class="min-h-11 w-full rounded-xl bg-teal-700 px-3 py-2 text-sm font-bold text-white disabled:opacity-50 sm:w-auto" disabled={!ready || !dirty || conflict || saving} onClick={() => void saveClients()}>{saving ? '저장 중…' : '전송 대상 저장'}</button>
        </div>}

      <p class="mt-5 mb-0 rounded-xl bg-slate-100 px-4 py-3 text-xs leading-5 text-slate-600">
        유선/기타 상태는 ARP 테이블을 기준으로 하며, 최근 DHCP 임대는 기기가 연결 해제된 뒤에도 일정 시간 남을 수 있습니다.
      </p>
    </>
  );
}

function SummaryCard({
  description,
  icon,
  label,
  value,
}: {
  description: string;
  icon: ComponentChildren;
  label: string;
  value: number;
}) {
  return (
    <article class="rounded-2xl border border-slate-200 bg-white p-4 shadow-sm shadow-slate-900/5 sm:p-5">
      <div class="flex items-start justify-between gap-4">
        <div>
          <p class="m-0 text-xs font-bold uppercase tracking-[0.14em] text-slate-500">
            {label}
          </p>
          <p class="mt-3 mb-0 text-3xl font-black tracking-tight text-slate-950">
            {value}
          </p>
        </div>
        <span class="grid size-11 shrink-0 place-items-center rounded-xl bg-teal-50 text-teal-700">
          {icon}
        </span>
      </div>
      <p class="mt-3 mb-0 text-xs leading-5 text-slate-500">{description}</p>
    </article>
  );
}
