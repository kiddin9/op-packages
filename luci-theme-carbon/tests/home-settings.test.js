'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const getChildren = node => Object.entries(node?.children || {})
	.filter(([, child]) => child.satisfied !== false)
	.map(([name, child]) => ({ ...child, name }))
	.sort((a, b) => (a.order ?? 9999) - (b.order ?? 9999));
const homeFile = 'htdocs/luci-static/resources/carbon/home.js';
const home = vm.runInNewContext('(function(){' + fs.readFileSync(homeFile, 'utf8') + '})()', {
	baseclass: { extend: value => value }, ui: { menu: { getChildren } }
});
function menu(extra = {}) {
	return { children: { admin: { action: { type: 'firstchild' }, children: {
		status: { title: 'Status', order: 10, action: { type: 'firstchild' }, children: {
			overview: { title: 'Overview', order: 1, action: { type: 'template', path: 'admin_status/index' } }
		} }, ...extra
	} } } };
}
const custom = { title: 'Firmware home', order: 1, action: { type: 'view', path: 'custom/home' } };

test('homepage detection follows the accessible firmware default, regardless of plugin names', () => {
	assert.deepEqual(JSON.parse(JSON.stringify(home.inspect(menu()))), { path: 'admin/status/overview', hasOverview: true });
	for (const name of ['dashboard', 'quickstart', 'vendor-home'])
		assert.equal(home.inspect(menu({ [name]: custom })).path, 'admin/' + name);
	assert.equal(home.inspect(menu({ dashboard: { ...custom, order: 99 } })).path, 'admin/status/overview');
	assert.equal(home.inspect(menu({ dashboard: { ...custom, satisfied: false } })).path, 'admin/status/overview');
	assert.equal(home.inspect(menu({ dashboard: { ...custom, firstchild_ineligible: true } })).path, 'admin/status/overview');
});

test('aliases to overview do not count as custom homepages and loops fail closed', () => {
	assert.equal(home.inspect(menu({ home: { ...custom, action: { type: 'alias', path: ['admin', 'status', 'overview'] } } })).path, 'admin/status/overview');
	assert.equal(home.inspect(menu({ home: { ...custom, action: { type: 'alias', path: ['admin', 'home'] } } })).path, null);
	const tree = menu({ dashboard: custom });
	tree.children.admin.children.status.children.overview.satisfied = false;
	assert.equal(home.inspect(tree).hasOverview, false);
});

function settings({ tree = menu({ dashboard: custom }), enabled = false, writable = true, failure } = {}) {
	const nodes = [], writes = [];
	const E = (tag, attrs = {}, children) => {
		const node = { tag, attrs, children, textContent: '', disabled: false, checked: false };
		nodes.push(node); return node;
	};
	const source = fs.readFileSync('htdocs/luci-static/resources/view/system/carbon-update.js', 'utf8');
	const subject = new Function('view', 'rpc', 'poll', 'ui', 'markdown', 'home', 'document', 'E', 'L', 'window', '_', source)(
		{ extend: value => value }, { declare: spec => async (...args) => {
			if (spec.method === 'status') return { default_home: enabled };
			writes.push([spec.method, ...args]);
			if (failure instanceof Error) throw failure;
			if (failure) return { error: failure };
			return { default_home: args[0] === '1' };
		} }, { add() {} }, { menu: { load: async () => tree } }, { render: s => s }, home,
		{ querySelectorAll: () => [] }, E, { hasViewPermission: () => writable }, {}, s => s
	);
	return { subject, nodes, writes };
}

test('settings omits the device traffic source control', async () => {
	const f = settings(); f.subject.render(await f.subject.load());
	assert.equal(f.nodes.some(n => n.attrs.id === 'carbon-traffic-source'), false);
});

test('settings shows an off-by-default switch only for a custom firmware homepage with overview access', async () => {
	for (const [tree, shown] of [[menu(), false], [menu({ dashboard: custom }), true], [menu({ status: { satisfied: false }, dashboard: custom }), false]]) {
		const f = settings({ tree }); f.subject.render(await f.subject.load());
		const input = f.nodes.find(n => n.attrs.id === 'carbon-default-home');
		assert.equal(!!input, shown);
		if (input) assert.equal(input.checked, false);
	}
});

test('settings saves both states, reflects read-only access and restores the checkbox after a failed save', async () => {
	const f = settings(); f.subject.render(await f.subject.load());
	const input = f.nodes.find(n => n.attrs.id === 'carbon-default-home');
	assert.ok(input);
	input.checked = true; await input.attrs.change();
	assert.deepEqual(f.writes[0], ['set_default_home', '1']);
	assert.equal(input.checked, true);
	input.checked = false; await input.attrs.change();
	assert.deepEqual(f.writes[1], ['set_default_home', '0']);
	for (const failure of ['state', new Error('Access denied')]) {
		const failed = settings({ failure }); failed.subject.render(await failed.subject.load());
		const toggle = failed.nodes.find(n => n.attrs.id === 'carbon-default-home');
		toggle.checked = true; await toggle.attrs.change();
		assert.equal(toggle.checked, false);
		assert.equal(toggle.disabled, false);
	}
	const ro = settings({ writable: false }); ro.subject.render(await ro.subject.load());
	assert.equal(ro.nodes.find(n => n.attrs.id === 'carbon-default-home').disabled, true);
});
