// SPDX-License-Identifier: GPL-3.0-or-later
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const source = path => readFileSync(new URL(`../../${path}`, import.meta.url), 'utf8');
const page = source('frontend/src/pages/SmartHomePage.tsx');
const sensor = source('frontend/src/components/SmartHomeSensorCard.tsx');
const css = source('frontend/src/styles/app.css');

test('스마트홈은 기기 영역을 2열로 정리하고 검색/고급 설정은 전체 폭에 배치한다', () => {
  assert.match(page, /ssh-smart-home space-y-5/);
  assert.match(page, /ssh-home-device-grid grid gap-5 xl:grid-cols-2/);
  const deviceGrid = page.indexOf('ssh-home-device-grid grid gap-5');
  const gridEnd = page.indexOf('</section>', deviceGrid);
  assert.ok(deviceGrid > 0 && gridEnd > deviceGrid);
  assert.match(page.slice(deviceGrid, gridEnd), /visible\.map[\s\S]*SmartHomeSensorCard/);
  const discovery = page.slice(page.indexOf('<section ref={discoverySection}')).split('</section>')[0];
  assert.match(discovery, /기기 검색[\s\S]*온습도 센서 연결 안내[\s\S]*고급 설정 · 연결 진단/);
  assert.ok(page.indexOf('ref={discoverySection}', deviceGrid) > gridEnd);
  assert.doesNotMatch(page, /2xl:grid-cols-\[minmax\(0,1\.55fr\)_360px\]/);
  assert.doesNotMatch(page, /0개 대기/);
});

test('센서의 세 측정값은 0폭 축소 가능한 균등 그리드와 읽기 쉬운 텍스트를 사용한다', () => {
  assert.match(sensor, /ssh-home-sensor-metrics/);
  for (const type of ['temperature', 'humidity', 'battery']) {
    assert.match(sensor, new RegExp(`data-kind="${type}"`));
  }
  assert.match(css, /grid-template-columns: repeat\(3, minmax\(0, 1fr\)\)/);
  assert.match(css, /\.ssh-home-metric-number \{[\s\S]*?white-space: nowrap;/);
  assert.match(css, /@media \(max-width: 520px\)/);
  assert.match(css, /@media \(max-width: 380px\)/);
  assert.match(css, /\.ssh-home-sensor-metric\[data-kind='battery'\] \{[\s\S]*?grid-column: 1 \/ -1;/);
  for (const bad of ['bg-sky-50/80', 'bg-teal-50/80', 'bg-slate-50/90']) {
    assert.ok(!sensor.includes(bad), `unsupported theme utility leaked: ${bad}`);
  }
});

test('단일 기기는 최대 720px이고 측정값 세 개에 동일한 통계 배경을 사용한다', () => {
  assert.match(css, /\.ssh-home-device-card:only-child \{ width: 100%; max-width: 720px;/);
  assert.equal(sensor.match(/ssh-home-sensor-metric rounded-xl bg-slate-50/g)?.length, 3);
  assert.doesNotMatch(css, /--home-temperature|--home-humidity|--home-battery|ssh-home-add/);
  for (const token of ['--home-foreground', '--home-muted', '--home-hero']) {
    assert.ok((css.match(new RegExp(token + ':', 'g')) ?? []).length >= 2);
  }
});
