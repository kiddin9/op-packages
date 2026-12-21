import assert from 'node:assert/strict';
import { test } from 'node:test';
import { needsStatisticsConsent, statisticsPrivacyDraft, supportsStatisticsPrivacy, STATISTICS_DISCLOSURE_VERSION, canEditStatisticsClients, statisticsClientScopeKey, toggleStatisticsClient, MAX_STATISTICS_CLIENTS, statisticsUploadTiming } from '../../frontend/src/utils/statisticsPrivacy.ts';

const version = STATISTICS_DISCLOSURE_VERSION;
const client = '00:11:22:33:44:55';
const state = (overrides = {}) => ({
  enabled: false, privacyPolicyVersion: version, consentVersion: 0,
  cloudSyncStatus: 'off', cloudEnabled: false, cloudNamesEnabled: false, cloudClients: [],
  ...overrides,
});
const off = { local: false, cloud: false, names: false, clients: [] };

test('initial consent is optional and all settings start unchecked', () => {
  assert.equal(needsStatisticsConsent(state()), true);
  assert.deepEqual(statisticsPrivacyDraft(state()), off);
});

test('explicit refusal does not trigger an automatic prompt on later visits', () => {
  const refused = state({ consentVersion: version });
  assert.equal(needsStatisticsConsent(refused), false);
  assert.deepEqual(statisticsPrivacyDraft(refused), off);
  assert.equal(supportsStatisticsPrivacy(refused), true);
});

test('editing existing consent preserves choices without sharing the client array', () => {
  const current = state({ consentVersion: version, enabled: true, cloudEnabled: true, cloudNamesEnabled: true, cloudClients: [client], cloudSyncStatus: 'synced' });
  assert.equal(needsStatisticsConsent(current), false);
  const draft = statisticsPrivacyDraft(current);
  assert.deepEqual(draft, { local: true, cloud: true, names: true, clients: [client] });
  draft.clients.pop();
  assert.deepEqual(current.cloudClients, [client]);
});

test('server reconsent clears cloud choices without removing valid local consent', () => {
  const revoked = state({ consentVersion: version, enabled: true, cloudEnabled: true, cloudNamesEnabled: true, cloudClients: [client], cloudSyncStatus: 'reconsent' });
  assert.equal(needsStatisticsConsent(revoked), true);
  assert.deepEqual(statisticsPrivacyDraft(revoked), { ...off, local: true });
});

test('outdated consent cannot preselect settings under the current disclosure', () => {
  const stale = state({ consentVersion: version - 1, enabled: true, cloudEnabled: true, cloudNamesEnabled: true, cloudClients: [client] });
  assert.equal(needsStatisticsConsent(stale), true);
  assert.deepEqual(statisticsPrivacyDraft(stale), off);
});

test('unsupported future policy is detected and never accepted using older copy', () => {
  const future = state({ privacyPolicyVersion: version + 1, consentVersion: version, enabled: true });
  assert.equal(needsStatisticsConsent(future), true);
  assert.equal(supportsStatisticsPrivacy(future), false);
  assert.deepEqual(statisticsPrivacyDraft(future), off);
  assert.equal(supportsStatisticsPrivacy(state({ privacyPolicyVersion: 0 })), false);
});

test('disabled local or cloud scope cannot preselect dependent options', () => {
  const inconsistent = state({ consentVersion: version, cloudEnabled: true, cloudNamesEnabled: true, cloudClients: [client] });
  assert.deepEqual(statisticsPrivacyDraft(inconsistent), off);
  assert.deepEqual(statisticsPrivacyDraft({ ...inconsistent, enabled: true, cloudEnabled: false }), { ...off, local: true });
});

test('pending server synchronization does not demand repeated consent', () => {
  const pending = state({ consentVersion: version, enabled: true, cloudEnabled: true, cloudSyncStatus: 'pending' });
  assert.equal(needsStatisticsConsent(pending), false);
  assert.equal(statisticsPrivacyDraft(pending).cloud, true);
});


test('client grants can only be edited with current cloud consent', () => {
  const active = state({ consentVersion: version, enabled: true, cloudEnabled: true, cloudSyncStatus: 'synced' });
  assert.equal(canEditStatisticsClients(active), true);
  assert.equal(canEditStatisticsClients({ ...active, cloudSyncStatus: 'pending' }), true);
  assert.equal(canEditStatisticsClients({ ...active, cloudSyncStatus: 'reconsent' }), false);
  assert.equal(canEditStatisticsClients({ ...active, cloudEnabled: false }), false);
  assert.equal(canEditStatisticsClients({ ...active, consentVersion: version - 1 }), false);
  assert.equal(canEditStatisticsClients({ ...active, privacyPolicyVersion: version + 1 }), false);
});

test('inventory selection preserves existing grants including absent clients', () => {
  const original = [client];
  const next = toggleStatisticsClient(original, 'AA:BB:CC:DD:EE:FF', true);
  assert.deepEqual(next, [client, 'aa:bb:cc:dd:ee:ff']);
  assert.deepEqual(original, [client]);
  assert.deepEqual(toggleStatisticsClient(next, client, false), ['aa:bb:cc:dd:ee:ff']);
  assert.deepEqual(toggleStatisticsClient(next, 'AA:BB:CC:DD:EE:FF', true), next);
  assert.deepEqual(toggleStatisticsClient(next, '192.168.1.1', true), next);
});

test('grant capacity prevents additions without preventing withdrawals', () => {
  const full = Array.from({ length: MAX_STATISTICS_CLIENTS }, (_, i) => `02:00:00:00:00:${i.toString(16).padStart(2, '0')}`);
  assert.deepEqual(toggleStatisticsClient(full, client, true), full);
  assert.equal(toggleStatisticsClient(full, full[0], false).length, MAX_STATISTICS_CLIENTS - 1);
});

test('scope comparison ignores order and polling transitions but detects consent or grant changes', () => {
  const other = 'aa:bb:cc:dd:ee:ff';
  const active = state({ consentVersion: version, enabled: true, cloudEnabled: true, cloudClients: [client, other], cloudSyncStatus: 'synced' });
  const key = statisticsClientScopeKey(active);
  assert.equal(statisticsClientScopeKey({ ...active, cloudClients: [other, client], cloudSyncStatus: 'pending' }), key);
  for (const change of [{ cloudClients: [client] }, { cloudNamesEnabled: true }, { cloudEnabled: false }, { cloudSyncStatus: 'reconsent' }, { privacyPolicyVersion: version + 1 }]) {
    assert.notEqual(statisticsClientScopeKey({ ...active, ...change }), key);
  }
});


test('upload timing distinguishes consent wait, first eligible hour, normal cadence and overdue estimates', () => {
  const active = state({ consentVersion: version, enabled: true, cloudEnabled: true, cloudSyncStatus: 'synced' });
  assert.equal(statisticsUploadTiming(state(), 1000), '');
  assert.match(statisticsUploadTiming({ ...active, cloudSyncStatus: 'pending' }, 1000), /서버 동의 확인/);
  assert.match(statisticsUploadTiming({ ...active, cloudFirstBucketAt: 3600 }, 1000), /이후 수집분/);
  assert.match(statisticsUploadTiming({ ...active, cloudFirstBucketAt: 3600 }, 3601), /전송 대기/);
  assert.match(statisticsUploadTiming({ ...active, cloudLastUploadAt: 3600, cloudNextUploadAt: 5400 }, 4000), /다음 전송 예상/);
  assert.match(statisticsUploadTiming({ ...active, cloudLastUploadAt: 3600, cloudNextUploadAt: 5400 }, 5500), /전송 대기/);
  assert.match(statisticsUploadTiming(active, 1000), /약 30분/);
});
