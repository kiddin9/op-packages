// SPDX-License-Identifier: GPL-3.0-or-later
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { sensorRetryHint, sensorMqttLabel, sensorPower, sensorConnectionHint, isLowSensorBattery, hasRecentSensorMqttReading } from '../../frontend/src/utils/shellySensor.ts';

const page = readFileSync(new URL('../../frontend/src/pages/SmartHomePage.tsx', import.meta.url), 'utf8');
const id = 'shelly_shellyhtg3_083af2d1329c';
const now = 1795406000;
const state = { id, observed: true, source: 'mqtt', temperatureC: 24.3, humidityPercent: 54,
  batteryPercent: 100, lastSeen: now - 420 };

test('MQTT 측정값이 있는 절전 센서는 실패로 표시하지 않는다', () => {
  assert.equal(hasRecentSensorMqttReading(state, id, now), true);
  assert.ok(sensorRetryHint({ code: 'WAKE_REQUIRED' }));
  assert.match(page, /getJarbisSensorState\(id, 'normal'\)/);
  assert.match(page, /setMessage\('센서의 온습도 측정값이 정상적으로 수신되고 있습니다/);
  assert.match(page, /setSensorNotice\(old => old\?\.id === id \? null : old\)/);
});

test('오래된 값·HTTP 값·다른 기기·잘못된 값은 MQTT 연결 증거가 아니다', () => {
  assert.equal(hasRecentSensorMqttReading({ ...state, source: 'http' }, id, now), false);
  assert.equal(hasRecentSensorMqttReading({ ...state, lastSeen: now - 10801 }, id, now), false);
  assert.equal(hasRecentSensorMqttReading({ ...state, lastSeen: now + 120 }, id, now), false);
  assert.equal(hasRecentSensorMqttReading({ ...state, id: 'other' }, id, now), false);
  assert.equal(hasRecentSensorMqttReading({ ...state, observed: false }, id, now), false);
  assert.equal(hasRecentSensorMqttReading({ ...state, temperatureC: null, humidityPercent: null, batteryPercent: null }, id, now), false);
});

test('다른 연결 오류와 절전 안내는 구분하며 절전 중인 경우 빨간 오류를 표시하지 않는다', () => {
  assert.equal(sensorRetryHint({ code: 'BROKER_CONFLICT', message: 'another server' }), null);
  assert.equal(sensorRetryHint({ code: 'HTTP_CONFIG_FAILED', message: 'failed' }), null);
  assert.equal(sensorRetryHint(new Error('센서가 절전 중입니다.')), null);
  assert.equal(sensorRetryHint(null), null);
  assert.match(page, /wakeNotice=\{sensorNotice\?\.id === device.id \? sensorNotice.text : null\}/);
  assert.match(page, /setError\(explanation\)/);
});

test('절전 안내가 첫 연결 안내를 대체하고 정상 수신 시 사라진다', () => {
  const device = { enabled: true, supported: true, quickPair: true, observed: false };
  assert.ok(sensorConnectionHint(device, null));
  assert.equal(sensorConnectionHint(device, 'wake'), 'wake');
  assert.equal(sensorConnectionHint({ ...device, observed: true }, 'wake'), 'wake');
  assert.equal(sensorConnectionHint({ ...device, observed: true }, null), null);
  for (const key of ['enabled', 'supported', 'quickPair']) {
    assert.equal(sensorConnectionHint({ ...device, [key]: false }, 'wake'), null);
  }
});

test('배터리 잔량은 유효한 0~20%에서만 주의 표시한다', () => {
  for (const n of [0, 10, 20]) assert.equal(isLowSensorBattery(n), true);
  for (const n of [-1, 21, 100, NaN, null, undefined]) assert.equal(isLowSensorBattery(n), false);
});

test('외부 전원과 실제 배터리 방전을 구분한다', () => {
  const empty = { ...state, batteryPercent: 0 };
  assert.deepEqual(sensorPower({ ...empty, externalPower: true }), { label: '전원', value: '외부 전원', low: false });
  assert.equal(sensorPower({ ...empty, externalPower: false }).low, true);
  assert.equal(sensorPower(undefined).value, '—');
});

test('서버 준비 상태, 직접 조회, 복원 값, MQTT 수신을 구분한다', () => {
  const label = s => sensorMqttLabel(s, id, now, true);
  assert.equal(label(state), 'MQTT 수신 확인');
  assert.equal(label({ ...state, lastSeen: now - 10801 }), 'MQTT 3시간 이상 미수신');
  assert.equal(label({ ...state, source: 'http' }), '직접 조회 · MQTT 수신 대기');
  assert.equal(label({ ...state, restored: true }), '저장된 값 · MQTT 수신 대기');
  assert.equal(label(undefined), 'MQTT 수신 대기');
  assert.equal(sensorMqttLabel(state, id, now, false), 'MQTT 서버 확인 필요');
  assert.equal(hasRecentSensorMqttReading({ ...state, restored: true }, id, now), false);
  assert.notEqual(sensorRetryHint({ code: 'SENSOR_TIMEOUT' }), sensorRetryHint({ code: 'SENSOR_UNREACHABLE' }));
  assert.equal(sensorRetryHint({ code: 'WEB_AUTH_REQUIRED' }), null);
});
