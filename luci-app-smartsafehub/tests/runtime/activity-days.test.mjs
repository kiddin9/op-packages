// SPDX-License-Identifier: GPL-3.0-or-later
import assert from 'node:assert/strict';
import test from 'node:test';
import { activityDays } from '../../frontend/src/utils/activityDays.ts';

test('자정과 연도를 구분하고 더 보기 후에도 같은 날은 한 묶음으로 유지한다', () => {
  const events = [60, 0, -1, -60].map((offset, eventId) => ({
    eventId, occurredAt: new Date(2027, 0, 1).getTime() / 1000 + offset,
  }));
  assert.deepEqual(activityDays([]), []);
  const initial = activityDays(events.slice(0, 3));
  assert.deepEqual(initial.map(day => day.items.length), [2, 1]);
  const days = activityDays(events);
  assert.deepEqual(days.map(day => day.key), ['2027-1-1', '2026-12-31']);
  assert.deepEqual(days.map(day => day.items.length), [2, 2]);
  assert.deepEqual(days.flatMap(day => day.items), events);
});
