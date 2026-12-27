import assert from 'node:assert/strict';
import { test } from 'node:test';

import {
  formatBootTime,
  formatRecentTimestamp,
  formatTimestamp,
  parseArtifactVersionTimestamp,
} from '../../frontend/src/app/format.ts';

const NOW = 1_800_000_000;

test('시간 표시: 분·시간·일 경계와 방금 전을 구분한다', () => {
  assert.equal(formatRecentTimestamp(NOW, NOW), '방금 전');
  assert.equal(formatRecentTimestamp(NOW - 59, NOW), '방금 전');
  assert.equal(formatRecentTimestamp(NOW - 60, NOW), '1분 전');
  assert.equal(formatRecentTimestamp(NOW - 3599, NOW), '59분 전');
  assert.equal(formatRecentTimestamp(NOW - 3600, NOW), '1시간 전');
  assert.equal(formatRecentTimestamp(NOW - 86399, NOW), '23시간 전');
  assert.equal(formatRecentTimestamp(NOW - 86400, NOW), '1일 전');
  assert.equal(formatRecentTimestamp(NOW - 6 * 86400, NOW), '6일 전');
});

test('시간 표시: 7일 이상은 날짜로 바꾸고 잘못된 값은 무시한다', () => {
  assert.equal(formatRecentTimestamp(NOW - 7 * 86400, NOW), formatTimestamp(NOW - 7 * 86400));
  assert.equal(formatRecentTimestamp(NOW - 30 * 86400, NOW), formatTimestamp(NOW - 30 * 86400));
  assert.equal(formatRecentTimestamp(NOW + 300, NOW), '방금 전');
  assert.equal(formatRecentTimestamp(NOW + 301, NOW), formatTimestamp(NOW + 301));
  assert.equal(formatRecentTimestamp(NOW, NaN), formatTimestamp(NOW));
  for (const timestamp of [0, -1, NaN, Infinity, 8.64e12 + 1]) {
    assert.equal(formatRecentTimestamp(timestamp, NOW), '기록 없음');
  }
});

test('보호 데이터 버전: 정확한 UTC 시각을 변환한다', () => {
  assert.equal(parseArtifactVersionTimestamp('20261016T020000Z'), Date.UTC(2026, 9, 16, 2) / 1000);
  assert.equal(parseArtifactVersionTimestamp('20240229T235959Z'), Date.UTC(2024, 1, 29, 23, 59, 59) / 1000);
});

test('보호 데이터 버전: 누락·형식 오류·존재하지 않는 날짜를 거부한다', () => {
  for (const value of [null, '', '20261016T020000', '20261016T020000+0900', '20230229T120000Z', '20261316T120000Z', '20261016T250000Z', '20261016T026000Z', '20261016T020060Z']) {
    assert.equal(parseArtifactVersionTimestamp(value), null);
  }
});

test('부팅 시각: 공유기 현지 시각에 브라우저 시간대를 다시 더하지 않는다', () => {
  // ubus system.info reports local wall-clock seconds: 2026-12-27 00:04 KST.
  const localtime = Date.UTC(2026, 11, 27, 0, 4) / 1000;
  const expected = new Intl.DateTimeFormat('ko-KR', {
    dateStyle: 'medium', timeStyle: 'short', timeZone: 'UTC',
  }).format(Date.UTC(2026, 11, 26, 22, 53));
  const previous = process.env.TZ;
  try {
    for (const timezone of ['Asia/Seoul', 'UTC', 'America/New_York']) {
      process.env.TZ = timezone;
      assert.equal(formatBootTime(localtime, 71 * 60), expected, timezone);
    }
  } finally {
    if (previous === undefined) delete process.env.TZ;
    else process.env.TZ = previous;
  }
  assert.match(expected, /12\. 26\./);
});

test('부팅 시각: 잘못된 값과 실행 시간보다 작은 시계는 날짜로 표시하지 않는다', () => {
  for (const [localtime, uptime] of [[0, 10], [NaN, 10], [NOW, -1], [NOW, NaN], [100, 100], [100, 200]]) {
    assert.equal(formatBootTime(localtime, uptime), '확인 불가');
  }
});
