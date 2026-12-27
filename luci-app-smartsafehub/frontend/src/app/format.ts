import type { RuntimeMemory } from '../types/status';

const NUMBER_FORMATTER = new Intl.NumberFormat('ko-KR');
const TIMESTAMP_FORMATTER = new Intl.DateTimeFormat('ko-KR', {
  dateStyle: 'medium',
  timeStyle: 'short',
});
const ROUTER_WALL_CLOCK_FORMATTER = new Intl.DateTimeFormat('ko-KR', {
  dateStyle: 'medium',
  timeStyle: 'short',
  timeZone: 'UTC',
});

export function formatUptime(totalSeconds: number): string {
  if (!Number.isFinite(totalSeconds) || totalSeconds < 0) {
    return '확인 불가';
  }

  const days = Math.floor(totalSeconds / 86_400);
  const hours = Math.floor((totalSeconds % 86_400) / 3_600);
  const minutes = Math.floor((totalSeconds % 3_600) / 60);

  if (days > 0) {
    return `${days}일 ${hours}시간`;
  }

  if (hours > 0) {
    return `${hours}시간 ${minutes}분`;
  }

  return `${Math.max(minutes, 1)}분`;
}

export function formatBytes(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes < 0) {
    return '확인 불가';
  }

  const units = ['B', 'KB', 'MB', 'GB'];
  let value = bytes;
  let unitIndex = 0;

  while (value >= 1024 && unitIndex < units.length - 1) {
    value /= 1024;
    unitIndex += 1;
  }

  return `${value.toFixed(unitIndex === 0 ? 0 : 1)} ${units[unitIndex] ?? 'B'}`;
}

export function formatLoadAverage(value: number): string {
  return Number.isFinite(value) ? (value / 65_536).toFixed(2) : '-';
}

export function formatNumber(value: number): string {
  return Number.isFinite(value) ? NUMBER_FORMATTER.format(value) : '-';
}

/** ubus system.info localtime already includes the router's UTC offset. */
export function formatBootTime(localtime: number, uptime: number): string {
  if (
    !Number.isFinite(localtime) ||
    localtime <= 0 ||
    !Number.isFinite(uptime) ||
    uptime < 0
  ) {
    return '확인 불가';
  }

  const bootTime = localtime - uptime;
  // Formatting in the browser timezone would add the offset a second time.
  return bootTime > 0
    ? ROUTER_WALL_CLOCK_FORMATTER.format(new Date(bootTime * 1000))
    : '확인 불가';
}

export function formatTimestamp(timestamp: number): string {
  if (!Number.isFinite(timestamp) || timestamp <= 0) {
    return '기록 없음';
  }

  return TIMESTAMP_FORMATTER.format(new Date(timestamp * 1000));
}

export function formatRelativeTime(timestamp: number, nowTimestamp = Date.now() / 1000): string {
  if (!Number.isFinite(timestamp) || timestamp <= 0) {
    return '기록 없음';
  }

  const elapsedSeconds = Math.max(0, Math.floor(nowTimestamp - timestamp));

  if (elapsedSeconds < 60) {
    return '방금 전';
  }

  if (elapsedSeconds < 3_600) {
    return `${Math.floor(elapsedSeconds / 60)}분 전`;
  }

  if (elapsedSeconds < 86_400) {
    return `${Math.floor(elapsedSeconds / 3_600)}시간 전`;
  }

  return `${Math.floor(elapsedSeconds / 86_400)}일 전`;
}

/** Recent event timestamps use a readable elapsed time; older events retain their date. */
export function formatRecentTimestamp(timestamp: number, nowTimestamp = Date.now() / 1000): string {
  if (!Number.isFinite(timestamp) || timestamp <= 0 || timestamp > 8.64e12) {
    return '기록 없음';
  }

  if (!Number.isFinite(nowTimestamp)) {
    return formatTimestamp(timestamp);
  }

  // Large future offsets can happen with a router clock mismatch; do not call them "just now".
  if (timestamp > nowTimestamp + 300 || nowTimestamp - timestamp >= 7 * 86_400) {
    return formatTimestamp(timestamp);
  }

  return formatRelativeTime(timestamp, nowTimestamp);
}

/** Artifact versions contain a UTC timestamp, e.g. 20261016T020000Z. */
export function parseArtifactVersionTimestamp(version: string | null): number | null {
  const match = /^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})Z$/.exec(version ?? '');
  if (!match) {
    return null;
  }

  const [, year, month, day, hour, minute, second] = match;
  const timestamp = Date.UTC(Number(year), Number(month) - 1, Number(day), Number(hour), Number(minute), Number(second));
  const date = new Date(timestamp);
  if (
    date.getUTCFullYear() !== Number(year) ||
    date.getUTCMonth() + 1 !== Number(month) ||
    date.getUTCDate() !== Number(day) ||
    date.getUTCHours() !== Number(hour) ||
    date.getUTCMinutes() !== Number(minute) ||
    date.getUTCSeconds() !== Number(second) ||
    timestamp <= 0
  ) {
    return null;
  }
  return timestamp / 1000;
}

export function formatTimestampInTimezone(
  timestamp: number,
  zonename: string,
): string {
  if (!Number.isFinite(timestamp) || timestamp <= 0) {
    return '확인 불가';
  }

  const normalizedZonename = zonename.replaceAll(' ', '_');

  try {
    return new Intl.DateTimeFormat('ko-KR', {
      dateStyle: 'medium',
      timeStyle: 'medium',
      timeZone: normalizedZonename,
    }).format(new Date(timestamp * 1000));
  } catch {
    return TIMESTAMP_FORMATTER.format(new Date(timestamp * 1000));
  }
}

export function formatInterval(totalSeconds: number): string {
  if (!Number.isFinite(totalSeconds) || totalSeconds <= 0) {
    return '확인 불가';
  }

  const hours = Math.floor(totalSeconds / 3_600);
  const minutes = Math.floor((totalSeconds % 3_600) / 60);

  if (hours > 0) {
    return minutes > 0 ? `${hours}시간 ${minutes}분` : `${hours}시간`;
  }

  return `${minutes}분`;
}

export function getMemoryUsage(memory: RuntimeMemory): {
  used: number;
  percent: number;
} {
  const total = Math.max(0, memory.total);
  const fallbackAvailable = memory.free + memory.buffered + memory.cached;
  const available = Math.min(
    total,
    Math.max(0, memory.available > 0 ? memory.available : fallbackAvailable),
  );
  const used = Math.max(0, total - available);
  const percent = total > 0 ? (used / total) * 100 : 0;

  return { used, percent };
}
