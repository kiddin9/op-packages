import assert from 'node:assert/strict';
import { test } from 'node:test';

import { countAppUpdates, readAppsUpdateCount } from '../../frontend/src/utils/appsUpdates.ts';

const app = (id) => ({ id, name: id, version: '1.0' });
const state = (extra = {}) => ({ installed: true, partial: false, managed: true, updateAvailable: false, ...extra });
const catalog = (extra = {}) => ({ apps: [app('jarbis'), app('arcdrop'), app('travelmate')], ready: true, refreshing: false, ...extra });
const status = (installed, extra = {}) => ({ installed, ready: true, refreshing: false, job: { phase: 'idle' }, ...extra });
const update = state({ updateAvailable: true });

/** Replays router answers in order; the last answer repeats. */
function readers(catalogs, statuses) {
  const calls = { catalog: 0, status: 0, wait: 0 };
  const next = (list, name) => async () => {
    const value = list[Math.min(calls[name]++, list.length - 1)];
    if (value instanceof Error) throw value;
    return value;
  };
  return { calls, fetchCatalog: next(catalogs, 'catalog'), fetchStatus: next(statuses, 'status'), wait: async () => { calls.wait += 1; } };
}

test('Apps 배지: Apps 화면에 업데이트 버튼이 나오는 앱만 센다', () => {
  assert.equal(countAppUpdates(catalog(), status({
    jarbis: update,
    arcdrop: state({ updateAvailable: true, managed: false }),
    travelmate: state({ updateBlocked: true }),
    'removed-app': update,
  })), 2);
  assert.equal(countAppUpdates(catalog(), status({ jarbis: state() })), 0);
});

test('Apps 배지: 아직 확인하지 못한 상태를 0개로 처리하지 않는다', () => {
  assert.equal(countAppUpdates(null, status({})), null);
  assert.equal(countAppUpdates(catalog({ ready: false }), status({})), null);
  assert.equal(countAppUpdates(catalog(), null), null);
  assert.equal(countAppUpdates(catalog(), status({}, { ready: false })), null);
});

test('Apps 배지: 갱신이 끝난 앱 목록과 설치 상태로 개수를 정한다', async () => {
  const io = readers(
    [catalog({ apps: [], ready: false, refreshing: true }), catalog()],
    [status({}, { refreshing: true }), status({ jarbis: update })],
  );
  assert.equal(await readAppsUpdateCount(io), 1);
  assert.deepEqual(io.calls, { catalog: 2, status: 2, wait: 2 });
});

test('Apps 배지: 재부팅 직후 설치 상태가 없으면 기다렸다가 복구한다', async () => {
  const io = readers([catalog()], [new Error('APPS_STATUS_INVALID'), status({ jarbis: update })]);
  assert.equal(await readAppsUpdateCount(io), 1);
});

test('Apps 배지: 앱 작업 중에는 이전 개수를 유지하도록 결과를 정하지 않는다', async () => {
  for (const extra of [{ job: { phase: 'running' } }, { restore: { phase: 'starting' } }]) {
    assert.equal(await readAppsUpdateCount(readers([catalog()], [status({ jarbis: update }, extra)])), null);
  }
});

test('Apps 배지: 실패가 이어져도 조회 횟수를 제한한다', async () => {
  const noCatalog = readers([catalog({ ready: false, refreshing: true })], [status({})]);
  assert.equal(await readAppsUpdateCount(noCatalog), null);
  assert.deepEqual(noCatalog.calls, { catalog: 7, status: 0, wait: 6 });

  const noStatus = readers([catalog()], [new Error('offline')]);
  assert.equal(await readAppsUpdateCount(noStatus), null);
  assert.equal(noStatus.calls.status, 7);

  await assert.rejects(readAppsUpdateCount(readers([new Error('offline')], [status({})])), /offline/);
});
