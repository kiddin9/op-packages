// SPDX-License-Identifier: GPL-3.0-or-later
import type { JarbisSensorState } from '../types/jarbis';
const STALE_AFTER_SECONDS = 3 * 60 * 60;

/** Avoid displaying stale, impossible, or unverified values as live readings. */
export function sensorReading(value: number | null | undefined, unit: '°C' | '%', min: number, max: number): string {
  if (typeof value !== 'number' || !Number.isFinite(value) || value < min || value > max) return '—';
  return `${unit === '°C' ? value.toFixed(1) : Math.round(value)} ${unit}`;
}

export function sensorReportLabel(lastSeen: number | null | undefined, nowSeconds: number): { label: string; stale: boolean } {
  if (typeof lastSeen !== 'number' || !Number.isSafeInteger(lastSeen) || lastSeen <= 0 || lastSeen > nowSeconds + 60) {
    return { label: '측정 시각 미확인', stale: true };
  }
  const date = new Date(lastSeen * 1000);
  if (Number.isNaN(date.getTime())) return { label: '측정 시각 미확인', stale: true };
  return { label: `마지막 측정 ${date.toLocaleString('ko-KR')}`, stale: nowSeconds - lastSeen > STALE_AFTER_SECONDS };
}

/** Only a recent, validated MQTT report proves that Jarbis is receiving data.
 * An older backup or HTTP-only reading must not be treated as MQTT pairing.
 */
export function hasRecentSensorMqttReading(
  state: JarbisSensorState | null | undefined, id: string, nowSeconds: number,
): boolean {
  if (!state || state.id !== id || !state.observed || state.restored || state.source !== 'mqtt' ||
    sensorReportLabel(state.lastSeen, nowSeconds).stale) return false;
  if (state.lastSeen == null || state.lastSeen > nowSeconds) return false;
  return [state.temperatureC, state.humidityPercent, state.batteryPercent].some(value =>
    typeof value === 'number' && Number.isFinite(value));
}

export function sensorMqttLabel(state: JarbisSensorState | undefined, id: string, now: number, ready: boolean) {
  if (!ready) return 'MQTT 서버 확인 필요';
  if (!state || state.id !== id || !state.observed) return 'MQTT 수신 대기';
  if (state.restored) return '저장된 값 · MQTT 수신 대기';
  if (hasRecentSensorMqttReading(state, id, now)) return 'MQTT 수신 확인';
  if (state.source === 'mqtt' && state.lastSeen && now - state.lastSeen > STALE_AFTER_SECONDS)
    return 'MQTT 3시간 이상 미수신';
  if (state.source === 'http') return '직접 조회 · MQTT 수신 대기';
  return 'MQTT 수신 미확인';
}

export function sensorPower(state: JarbisSensorState | undefined) {
  if (state?.externalPower === true) return { label: '전원', value: '외부 전원', low: false };
  const low = isLowSensorBattery(state?.batteryPercent);
  return { label: low ? '배터리 부족' : '배터리', value: sensorReading(state?.batteryPercent, '%', 0, 100), low };
}

export function sensorRetryHint(error: unknown): string | null {
  if (!error || typeof error !== 'object' || !('code' in error)) return null;
  switch (error.code) {
    case 'SENSOR_TIMEOUT': return '응답 시간이 초과됐습니다. 센서 화면에 SET이 표시될 때 다시 시도해 주세요.';
    case 'SENSOR_UNREACHABLE': return '센서에 연결할 수 없습니다. Wi-Fi와 IP 주소를 확인하고 기기를 다시 검색해 주세요.';
    case 'WAKE_REQUIRED': return '센서 응답이 없습니다. Wi-Fi를 확인하고 센서 화면에 SET이 표시될 때 다시 시도해 주세요.';
    default: return null;
  }
}

export function sensorConnectionHint(
  device: { enabled: boolean; supported: boolean; quickPair: boolean; observed: boolean },
  wakeNotice: string | null,
): string | null {
  if (!device.enabled || !device.supported || !device.quickPair) return null;
  if (wakeNotice) return wakeNotice;
  return device.observed ? null : 'SET이 보이지 않으면 센서 버튼을 짧게 한 번 누른 뒤 연결해 주세요.';
}

export function isLowSensorBattery(value: number | null | undefined): boolean {
  return typeof value === 'number' && value >= 0 && value <= 20;
}
