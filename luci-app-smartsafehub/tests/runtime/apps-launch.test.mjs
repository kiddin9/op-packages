// SPDX-License-Identifier: GPL-3.0-or-later
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { approvedAppPath } from '../../frontend/src/utils/appsWebUi.ts';

const staticUi = path => ({ type: 'static', path });

test('신규 정적 앱은 별도 하드코딩 없이 자신의 경로로 열린다', () => {
  for (const id of ['merge-it', 'sudoku', 'image-studio', 'new-app', 'a', 'a'.repeat(80), 'retro-arcade', 'arcdrop']) {
    assert.equal(approvedAppPath(id, staticUi(`/${id}/`)), `/${id}/`);
  }
  assert.equal(approvedAppPath('jarbis', { type: 'smartsafehub', path: '#smarthome' }), '#smarthome');
  assert.equal(approvedAppPath('travelmate', { type: 'luci', path: '/cgi-bin/luci/admin/services/travelmate' }), '/cgi-bin/luci/admin/services/travelmate');
});

test('정적 앱은 외부 URL과 관리 경로와 다른 앱을 열지 않는다', () => {
  for (const path of ['https://example.org/merge-it/', '//example.org/', '/retro-arcade/', '/merge-it/../',
    '/merge-it/%2e%2e/', '/merge-it/?a=1', '/merge-it/#x', '/merge-it', '/merge-it/\n', 'javascript:alert(1)', '/merge-it\\/']) {
    assert.equal(approvedAppPath('merge-it', staticUi(path)), null, path);
  }
  for (const id of ['cgi-bin', 'luci-static', 'luci', 'ubus', 'smartsafehub', '-app', 'app-', 'a'.repeat(81), 'app\n']) {
    assert.equal(approvedAppPath(id, staticUi(`/${id}/`)), null, id);
  }
  for (const webUi of [null, undefined, { type: 'none', path: '' }, { type: 'smartsafehub', path: '#smarthome' },
    { type: 'luci', path: '/cgi-bin/luci/admin/../logout' }]) {
    assert.equal(approvedAppPath('merge-it', webUi), null);
  }
});
