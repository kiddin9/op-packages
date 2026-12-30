// SPDX-License-Identifier: GPL-3.0-or-later
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { errorCode } from '../../frontend/src/utils/errors.ts';
import { isStatisticsCloudNotReady, statisticsCloudNeedsAccount, statisticsSaveFailure } from '../../frontend/src/utils/statisticsPrivacy.ts';

const NOT_READY = 'SAFESHIELD_STATISTICS_CLOUD_NOT_READY';
const account = (accountRegistered, lastErrorCode = null) => ({ accountRegistered, lastErrorCode });

test('계정이 연결되지 않아 저장하지 못하면 계정 연결로 안내한다', () => {
  const failure = statisticsSaveFailure(NOT_READY, account(false));
  assert.match(failure.title, /계정을 연결/);
  assert.match(failure.message, /네트워크 보호 통계만 켜면/);
  assert.deepEqual(failure.link, { href: '#account', label: '계정 연결하기' });
});

test('계정이 연결된 공유기에는 다시 연결하라고 하지 않고 기다리도록 안내한다', () => {
  const failure = statisticsSaveFailure(NOT_READY, account(true));
  assert.match(failure.title, /준비하고 있습니다/);
  assert.match(failure.message, /5분/);
  assert.equal(failure.link.href, '#account');
  assert.doesNotMatch(failure.link.label, /연결하기/);
});

test('계정 인증 복구가 필요하면 등록 여부보다 먼저 안내한다', () => {
  for (const registered of [true, false, null])
    assert.match(statisticsSaveFailure(NOT_READY, account(registered, 'DEVICE_AUTH_RECOVERY_REQUIRED')).title, /다시 연결/);
});

test('등록 상태를 모르면 미연결로 단정하지 않는다', () => {
  for (const unknown of [null, account(null)]) {
    const failure = statisticsSaveFailure(NOT_READY, unknown);
    assert.match(failure.title, /아직 연결되지/);
    assert.match(failure.message, /이미 연결했다면/);
    assert.equal(failure.link.href, '#account');
  }
  assert.equal(statisticsCloudNeedsAccount(null), false);
  assert.equal(statisticsCloudNeedsAccount(undefined), false);
  assert.equal(statisticsCloudNeedsAccount(true), false);
  assert.equal(statisticsCloudNeedsAccount(false), true);
});

test('다른 실패는 계정 문제로 안내하지 않는다', () => {
  assert.equal(statisticsSaveFailure('SAFESHIELD_STATISTICS_CLOCK_INVALID', account(false)).link.href, '#settings/time');
  for (const code of ['SAFESHIELD_STATISTICS_RECONCILE_FAILED', 'RPC_TIMEOUT', 'NETWORK_ERROR', 'RPC_PERMISSION_DENIED', 'SAFESHIELD_MUTATION_REJECTED', null]) {
    const failure = statisticsSaveFailure(code, account(false));
    assert.equal(failure.link, null, String(code));
    assert.ok(failure.title && failure.message, String(code));
    assert.equal(isStatisticsCloudNotReady(code), false);
  }
  assert.match(statisticsSaveFailure('RPC_TIMEOUT').message, /이미 저장되었을 수/);
  assert.equal(statisticsSaveFailure(null).title, '설정 적용을 확인하지 못했습니다.');
});

test('오류 코드가 없는 실패도 안전하게 처리한다', () => {
  assert.equal(errorCode(Object.assign(new Error('x'), { code: NOT_READY })), NOT_READY);
  for (const error of [new Error('x'), Object.assign(new Error('x'), { code: 7 }), { code: NOT_READY }, null, undefined, 'text'])
    assert.equal(errorCode(error), null);
});

test('공유기 API는 알려진 통계 실패 이유만 화면에 전달한다', () => {
  const source = readFileSync(new URL('../../root/usr/share/rpcd/ucode/smartsafehub/safeshield-management.uc', import.meta.url), 'utf8');
  const body = source.match(/function safeshield_error_code\(response\) \{[\s\S]*?\n\}/)?.[0];
  assert.ok(body, '실패 이유 변환 함수가 필요합니다');
  // The function uses only syntax shared by ucode and JavaScript.
  const type = (value) => value == null ? null : typeof value;
  const code = new Function('type', 'match', 'uc', `${body}; return safeshield_error_code;`)(
    type, (text, pattern) => text.match(pattern), (text) => text.toUpperCase());
  assert.equal(code({ error: { code: 'statistics_cloud_not_ready' } }), NOT_READY);
  assert.equal(code({ error: { code: 'statistics_clock_invalid' } }), 'SAFESHIELD_STATISTICS_CLOCK_INVALID');
  for (const other of ['invalid_domain', 'statistics_', 'statistics_a b', 'x_statistics_a', `statistics_${'a'.repeat(60)}`, 7, null, undefined])
    assert.equal(code({ error: { code: other } }), 'SAFESHIELD_MUTATION_REJECTED');
  assert.equal(code({ ok: false }), 'SAFESHIELD_MUTATION_REJECTED');
  assert.equal(code({ error: 'text' }), 'SAFESHIELD_MUTATION_REJECTED');
});
