// SPDX-License-Identifier: GPL-3.0-or-later
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { supportsLightControl } from '../../frontend/src/utils/lightControls.ts';

const page = readFileSync(new URL('../../frontend/src/pages/SmartHomePage.tsx', import.meta.url), 'utf8');
const all = { capabilities: ['power', 'brightness', 'color', 'color_temperature'] };
const reply = (color, colorTemperature, observed = true) =>
  ({ id: 'bulb', observed, power: 'ON', brightness: 50, color, colorTemperature });

test('기기 목록에 없는 색상·색온도 기능은 표시하지 않는다', () => {
  const white = { capabilities: ['power', 'brightness', 'color_temperature'] };
  assert.equal(supportsLightControl(white, undefined, 'color'), false);
  assert.equal(supportsLightControl(white, reply('#FFFFFF', 300), 'color'), false);
  assert.equal(supportsLightControl(white, undefined, 'color_temperature'), true);
});

test('Jarbis가 모든 전구에 같은 기능을 알려도 실제 응답에 없는 조절은 숨긴다', () => {
  assert.equal(supportsLightControl(all, reply(null, 300), 'color'), false);
  assert.equal(supportsLightControl(all, reply(null, 300), 'color_temperature'), true);
  assert.equal(supportsLightControl(all, reply('#FF8800', null), 'color'), true);
  assert.equal(supportsLightControl(all, reply('#FF8800', null), 'color_temperature'), false);
  assert.equal(supportsLightControl(all, reply('#FF8800', 300), 'color'), true);
});

test('응답이 없거나 기능 목록이 없는 이전 버전에서는 기존 조절을 유지한다', () => {
  for (const control of ['color', 'color_temperature']) {
    assert.equal(supportsLightControl(all, undefined, control), true);
    assert.equal(supportsLightControl(all, reply(null, null, false), control), true);
    assert.equal(supportsLightControl({ capabilities: [] }, undefined, control), true);
    assert.equal(supportsLightControl({}, undefined, control), true);
  }
});

test('전원과 밝기는 유지하고 색상과 색온도만 지원 여부에 따라 표시한다', () => {
  assert.match(page, /supportsLightControl\(device, observed, 'color'\) \? <div[^>]*>\s*<label[^>]*for=\{`color-/);
  assert.match(page, /supportsLightControl\(device, observed, 'color_temperature'\) \? <div[^>]*>\s*<div[^>]*>\s*<label[^>]*for=\{`kelvin-/);
  assert.equal((page.match(/supportsLightControl\(device/g) ?? []).length, 2);
});
