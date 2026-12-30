import type { SafeShieldStatistics } from '../types/safeshield';

// This version identifies the actual disclosure rendered by this frontend.
// Never send an unknown backend version with older disclosure text.
export const STATISTICS_DISCLOSURE_VERSION = 2;

type PrivacyState = Pick<SafeShieldStatistics,
  'enabled' | 'privacyPolicyVersion' | 'consentVersion' | 'cloudSyncStatus' |
  'cloudEnabled' | 'cloudNamesEnabled' | 'cloudClients'>;

export function supportsStatisticsPrivacy(data: PrivacyState): boolean {
  return data.privacyPolicyVersion === STATISTICS_DISCLOSURE_VERSION;
}

export function needsStatisticsConsent(data: PrivacyState): boolean {
  return data.privacyPolicyVersion > 0 && (
    data.consentVersion !== data.privacyPolicyVersion || data.cloudSyncStatus === 'reconsent'
  );
}

export function statisticsPrivacyDraft(data: PrivacyState) {
  const current = supportsStatisticsPrivacy(data) && data.consentVersion === data.privacyPolicyVersion;
  const local = current && data.enabled;
  const cloud = local && data.cloudEnabled && data.cloudSyncStatus !== 'reconsent';
  return {
    local,
    cloud,
    names: cloud && data.cloudNamesEnabled,
    clients: cloud ? [...data.cloudClients] : [],
  };
}

export const MAX_STATISTICS_CLIENTS = 128;

export function statisticsClientMac(value: string): string | null {
  const mac = value.toLowerCase();
  return /^[0-9a-f]{2}(:[0-9a-f]{2}){5}$/.test(mac) ? mac : null;
}

export function statisticsClientScopeKey(data: PrivacyState): string {
  const draft = statisticsPrivacyDraft(data);
  return JSON.stringify([data.privacyPolicyVersion, data.consentVersion,
    draft.local, draft.cloud, draft.names, [...draft.clients].sort()]);
}

export function canEditStatisticsClients(data: PrivacyState): boolean {
  return !needsStatisticsConsent(data) && statisticsPrivacyDraft(data).cloud;
}

export function toggleStatisticsClient(clients: string[], value: string, allowed: boolean): string[] {
  const mac = statisticsClientMac(value);
  if (!mac) return clients;
  if (!allowed) return clients.filter(client => client !== mac);
  if (clients.includes(mac) || clients.length >= MAX_STATISTICS_CLIENTS) return clients;
  return [...clients, mac];
}

// Estimates only: an offline router or a failed upload can delay reception.
export function statisticsUploadTiming(data: PrivacyState & Pick<SafeShieldStatistics,
  'cloudFirstBucketAt' | 'cloudLastUploadAt' | 'cloudNextUploadAt'>, now = Date.now() / 1000): string {
  if (!statisticsPrivacyDraft(data).cloud) return '';
  if (data.cloudSyncStatus !== 'synced') return '서버 동의 확인 후 통계를 전송합니다.';
  const format = (timestamp: number) => new Date(timestamp * 1000).toLocaleString('ko-KR', {
    month: 'numeric', day: 'numeric', hour: 'numeric', minute: '2-digit',
  });
  const first = data.cloudFirstBucketAt ?? 0;
  const next = data.cloudNextUploadAt ?? 0;
  if (first > now) return `새 통계는 ${format(first)} 이후 수집분부터 전송합니다.`;
  if (next > now && (data.cloudLastUploadAt ?? 0) > 0) return `다음 전송 예상: ${format(next)}`;
  if (first > 0 || next > 0) return '클라우드 통계 전송 대기 중입니다. 연결 상태에 따라 늦어질 수 있습니다.';
  return '클라우드 통계는 약 30분마다 동기화됩니다.';
}

export interface StatisticsAccountState {
  /** null means the router has not confirmed the registration yet. */
  accountRegistered: boolean | null;
  lastErrorCode: string | null;
}

export interface StatisticsSaveFailure {
  title: string;
  message: string;
  link: { href: string; label: string } | null;
}

const ACCOUNT_HREF = '#account';

/** True only when the router knows that no account is connected. */
export function statisticsCloudNeedsAccount(accountRegistered: boolean | null | undefined): boolean {
  return accountRegistered === false;
}

export function isStatisticsCloudNotReady(code: string | null): boolean {
  return code === 'SAFESHIELD_STATISTICS_CLOUD_NOT_READY';
}

/** Explain why a save failed and what the user can do. Unknown reasons keep the generic text. */
export function statisticsSaveFailure(code: string | null, account: StatisticsAccountState | null = null): StatisticsSaveFailure {
  if (isStatisticsCloudNotReady(code)) {
    if (account?.lastErrorCode === 'DEVICE_AUTH_RECOVERY_REQUIRED') return {
      title: 'SmartSafeHub 계정을 다시 연결해 주세요.',
      message: '계정 연결이 끊어져 클라우드 통계를 켤 수 없습니다. 계정을 다시 연결한 뒤 저장해 주세요.',
      link: { href: ACCOUNT_HREF, label: '계정 다시 연결하기' },
    };
    if (statisticsCloudNeedsAccount(account?.accountRegistered)) return {
      title: '먼저 SmartSafeHub 계정을 연결해 주세요.',
      message: '클라우드 통계는 공유기를 계정에 연결해야 켤 수 있습니다. 연결한 뒤 다시 저장해 주세요. 네트워크 보호 통계만 켜면 지금 바로 저장할 수 있습니다.',
      link: { href: ACCOUNT_HREF, label: '계정 연결하기' },
    };
    if (account?.accountRegistered === true) return {
      title: 'SmartSafeHub 서버 연결을 준비하고 있습니다.',
      message: '계정은 연결되어 있습니다. 공유기를 켰거나 계정을 연결한 직후에는 5분 정도 걸릴 수 있으니 잠시 후 다시 저장해 주세요. 계속되면 인터넷 연결과 계정 상태를 확인해 주세요.',
      link: { href: ACCOUNT_HREF, label: '계정 상태 확인하기' },
    };
    return {
      title: 'SmartSafeHub 서버와 아직 연결되지 않았습니다.',
      message: '클라우드 통계를 켜려면 계정 연결이 필요합니다. SmartSafeHub 계정 메뉴에서 연결 상태를 확인하고, 이미 연결했다면 5분 정도 뒤에 다시 저장해 주세요.',
      link: { href: ACCOUNT_HREF, label: '계정 연결 확인하기' },
    };
  }
  if (code === 'SAFESHIELD_STATISTICS_CLOCK_INVALID') return {
    title: '공유기 시간이 아직 맞지 않습니다.',
    message: '통계를 켜려면 정확한 시간이 필요합니다. 인터넷 연결과 시간 설정을 확인한 뒤 다시 저장해 주세요.',
    link: { href: '#settings/time', label: '시간 설정 확인하기' },
  };
  if (code === 'SAFESHIELD_STATISTICS_RECONCILE_FAILED') return {
    title: '통계 기능을 적용하지 못했습니다.',
    message: 'SafeShield가 다른 작업을 처리하는 중일 수 있습니다. 1분 정도 뒤에 다시 저장해 주세요.',
    link: null,
  };
  if (code === 'RPC_TIMEOUT' || code === 'NETWORK_ERROR') return {
    title: '공유기 응답을 받지 못했습니다.',
    message: '설정이 이미 저장되었을 수 있습니다. 현재 설정을 확인하고, 바뀌지 않았다면 다시 저장해 주세요.',
    link: null,
  };
  if (code === 'RPC_PERMISSION_DENIED') return {
    title: '다시 로그인해 주세요.',
    message: '현재 로그인에는 이 설정을 바꿀 권한이 없습니다. 로그아웃한 뒤 다시 로그인해 주세요.',
    link: null,
  };
  return {
    title: '설정 적용을 확인하지 못했습니다.',
    message: '현재 설정을 확인하고 다시 시도해 주세요.',
    link: null,
  };
}
