// SPDX-License-Identifier: GPL-3.0-or-later
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const source = (path) => readFileSync(new URL(`../../frontend/src/${path}`, import.meta.url), 'utf8');

test('관리 소프트웨어 제목은 버튼과 같은 줄에서 폭을 나누지 않는다', () => {
  const card = source('components/SoftwareUpdatesCard.tsx');
  const start = card.indexOf('data-layout="software-update-header"');
  const end = card.indexOf('{(actionError || message) && (', start);
  assert.ok(start > -1 && end > start);
  const header = card.slice(card.lastIndexOf('<div', start), end);
  assert.match(header, /^<div class="flex flex-col gap-5" data-layout/);
  assert.doesNotMatch(header, /(?:md|lg|xl):flex-row/);
  assert.match(header, /sm:flex-row sm:flex-wrap/);
  assert.ok(header.indexOf('관리 소프트웨어 업데이트') < header.indexOf('업데이트 확인'));
  assert.match(header, /onClick=\{onCheck\}/);
  assert.match(header, /onClick=\{\(\) => setConfirmingInstall\(true\)\}/);
});

test('예약 재부팅 시각은 주기·요일과 폭을 나누지 않고 한 줄을 모두 사용한다', () => {
  const settings = source('pages/SettingsPage.tsx');
  const start = settings.indexOf('for="scheduled-reboot-frequency"');
  const grid = settings.slice(settings.lastIndexOf('<div class="mt-4 grid', start), settings.indexOf('id="scheduled-reboot-time"', start));
  assert.match(grid, /^<div class="mt-4 grid min-w-0 grid-cols-1 gap-4 md:grid-cols-2">/);
  assert.match(grid, /<div class="md:col-span-2">\s*<label[^>]*for="scheduled-reboot-time-hour"/);
});
