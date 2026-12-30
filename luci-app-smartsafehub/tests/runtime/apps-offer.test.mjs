// SPDX-License-Identifier: GPL-3.0-or-later
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { appsInstallLabel, appsOffer } from '../../frontend/src/utils/appsOffer.ts';

const file = path => readFileSync(new URL(`../../${path}`, import.meta.url), 'utf8');

test('Apps 가격: 무료, 구매함, 가격을 모르는 앱을 구분한다', () => {
  assert.equal(appsOffer({ pricing: 'free', purchased: false }), 'free');
  assert.equal(appsOffer({ pricing: 'free' }), 'free');
  assert.equal(appsOffer({ pricing: 'free', purchased: true }), 'owned');
  assert.equal(appsOffer({ pricing: 'paid', purchased: true }), 'owned');
  for (const app of [{}, { pricing: '' }, { pricing: 'paid' }, { pricing: 'FREE' }, { purchased: 'yes' }]) {
    assert.equal(appsOffer(app), 'plain', JSON.stringify(app));
  }
  assert.equal(appsInstallLabel('free'), '구매 후 설치');
  assert.equal(appsInstallLabel('owned'), '설치');
  assert.equal(appsInstallLabel('plain'), '설치');
});

test('Apps 가격: RPC는 확인된 가격과 구매 여부만 전달한다', () => {
  const rpc = file('root/usr/share/rpcd/ucode/smartsafehub/apps.uc');
  assert.match(rpc, /pricing: item\?\.pricing == 'free' \|\| item\?\.pricing == 'paid' \? item\.pricing : ''/);
  assert.match(rpc, /purchased: purchased\[id\] == true/);

  // Run the parser itself with minimal ucode built-ins.
  const source = rpc.match(/function purchased_apps\(\) \{[\s\S]*?\n\}/)[0];
  const parse = raw => new Function('fs', 'type', 'length', 'split', 'match', 'PURCHASED_FILE',
    `${source.replace('for (let id in split', 'for (let id of split')}; return purchased_apps();`)(
    { readfile: () => raw }, value => value === null ? null : typeof value,
    value => value.length, (value, by) => value.split(by), (value, re) => value.match(re), 'x');
  assert.deepEqual(parse('arcdrop\nwake-on-lan\n'), { arcdrop: true, 'wake-on-lan': true });
  assert.deepEqual(parse('../etc\n<b>\nArcDrop\n\n'), {});
  assert.deepEqual(parse(null), {});
  assert.deepEqual(parse('a\n'.repeat(9000)), {});
});

test('Apps 가격: 체험 화면의 모든 앱에 가격이 있고 설치가 끝나면 구매 여부를 다시 읽는다', () => {
  const catalog = file('frontend/src/demo/data.ts').split('export const demoApps:')[1].split('export const demoAppsStatus')[0];
  assert.equal(catalog.match(/pricing: 'free'/g).length, catalog.match(/^ {6}id: '/gm).length);
  const effect = file('frontend/src/app/App.tsx').split('const previousAppsRefreshKey')[1].split('}, [route,')[0];
  assert.match(effect, /void apps\.refresh\(\);/);
});
