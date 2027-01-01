'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const ROOT = path.resolve(__dirname, '..');

/* Verbatim port of LuCI's SuperFastHash (cbi.js sfh + trimws) so we verify our
   generated .lmo files against the exact hash algorithm LuCI uses at runtime. */
function trimws(s) {
	return String(s).trim().replace(/[ \t\n]+/g, ' ');
}
function s8(bytes, off) {
	const n = bytes[off];
	return (n > 0x7f) ? (n - 256) >>> 0 : n;
}
function u16(bytes, off) {
	return ((bytes[off + 1] << 8) + bytes[off]) >>> 0;
}
function sfh(s) {
	const norm = trimws(s);
	if (!norm.length) return 0;
	const bytes = [...Buffer.from(norm, 'utf8')];
	let hash = bytes.length >>> 0;
	let len = bytes.length >>> 2;
	let off = 0;
	while (len--) {
		hash = (hash + u16(bytes, off)) >>> 0;
		const tmp = ((u16(bytes, off + 2) << 11) ^ hash) >>> 0;
		hash = (((hash << 16) >>> 0) ^ tmp) >>> 0;
		hash = (hash + (hash >>> 11)) >>> 0;
		off += 4;
	}
	switch (bytes.length & 3) {
		case 3:
			hash = (hash + u16(bytes, off)) >>> 0;
			hash = (hash ^ (hash << 16)) >>> 0;
			hash = (hash ^ (s8(bytes, off + 2) << 18)) >>> 0;
			hash = (hash + (hash >>> 11)) >>> 0;
			break;
		case 2:
			hash = (hash + u16(bytes, off)) >>> 0;
			hash = (hash ^ (hash << 11)) >>> 0;
			hash = (hash + (hash >>> 17)) >>> 0;
			break;
		case 1:
			hash = (hash + s8(bytes, off)) >>> 0;
			hash = (hash ^ (hash << 10)) >>> 0;
			hash = (hash + (hash >>> 1)) >>> 0;
			break;
	}
	hash = (hash ^ (hash << 3)) >>> 0;
	hash = (hash + (hash >>> 5)) >>> 0;
	hash = (hash ^ (hash << 4)) >>> 0;
	hash = (hash + (hash >>> 17)) >>> 0;
	hash = (hash ^ (hash << 25)) >>> 0;
	hash = (hash + (hash >>> 6)) >>> 0;
	return hash >>> 0;
}

function parseLmo(buf) {
	assert.ok(buf.length >= 4, 'LMO file has trailer');
	const indexOffset = buf.readUInt32BE(buf.length - 4);
	assert.equal(indexOffset % 4, 0, 'index offset is 4-byte aligned');
	const tableBytes = buf.length - 4 - indexOffset;
	assert.ok(tableBytes >= 0 && tableBytes % 16 === 0, 'index table consists of 16-byte entries');
	const entries = new Map();
	let prevKey = -1;
	for (let pos = indexOffset; pos < buf.length - 4; pos += 16) {
		const keyId = buf.readUInt32BE(pos);
		const valId = buf.readUInt32BE(pos + 4);
		const offset = buf.readUInt32BE(pos + 8);
		const length = buf.readUInt32BE(pos + 12);
		assert.ok(keyId > prevKey, `index keys must be strictly ascending for binary search (${keyId} <= ${prevKey})`);
		assert.notEqual(keyId, valId, 'identical translations must not be emitted');
		assert.equal(offset % 4, 0, 'entry payload offset is 4-byte aligned');
		assert.ok(offset + length <= indexOffset, 'entry payload fits before index');
		prevKey = keyId;
		entries.set(keyId, buf.subarray(offset, offset + length).toString('utf8'));
	}
	return entries;
}

test('menu LMO catalogues exist for all bundled languages and only translate menu titles (#45)', () => {
	assert.equal(sfh('Carbon Theme Settings'), 0x80109f66, 'SuperFastHash matches LuCI luci.core.hash');
	const lmoDir = path.join(ROOT, 'root/usr/lib/lua/luci/i18n');
	const expectedCodes = ['de', 'es', 'fr', 'it', 'ja', 'ko', 'pt-br', 'ru', 'tr', 'vi', 'zh-cn', 'zh-tw'];
	for (const code of expectedCodes) {
		const file = path.join(lmoDir, `carbon-menu.${code}.lmo`);
		assert.ok(fs.existsSync(file), `missing ${path.relative(ROOT, file)}`);
		const entries = parseLmo(fs.readFileSync(file));
		const i18nJs = fs.readFileSync(path.join(ROOT, `htdocs/luci-static/carbon/i18n/${code}.js`), 'utf8');
		const win = {};
		new Function('window', i18nJs)(win);
		const expected = win.Carbon.I18N['Carbon Theme Settings'];
		assert.ok(expected, `${code} catalogue has Carbon Theme Settings`);
		if (expected !== 'Carbon Theme Settings') {
			assert.equal(entries.get(sfh('Carbon Theme Settings')), expected, `${code} LMO translates menu title`);
			assert.equal(entries.size, 1, `${code} LMO only carries menu title to avoid overriding global LuCI base strings`);
		}
	}
});

test('standalone update-page.css and logo.svg carry self-contained cross-theme rules and intrinsic dimensions (#45)', () => {
	const svg = fs.readFileSync(path.join(ROOT, 'htdocs/luci-static/carbon/logo.svg'), 'utf8');
	assert.match(svg, /^<svg\b[^>]*\bwidth="64"[^>]*\bheight="64"/, 'logo.svg defines intrinsic 64x64 dimensions');

	const cssPath = path.join(ROOT, 'htdocs/luci-static/carbon/update-page.css');
	assert.ok(fs.existsSync(cssPath), 'standalone update-page.css exists');
	const css = fs.readFileSync(cssPath, 'utf8');
	assert.doesNotMatch(css, /(?:^|\})\s*:root\s*\{/, 'standalone CSS must not mutate host :root variables or color-scheme');
	assert.match(css, /\.cb-update\s*\{[^}]*--cb-card:/, 'defines scoped light tokens on .cb-update');
	assert.match(css, /data-darkmode="true"[\s\S]*?\.cb-update[\s\S]*?--cb-card:/, 'defines scoped dark tokens');
	assert.match(css, /\.cb-update\[data-dark="true"\]/, 'supports dark host themes without data-darkmode');
	assert.match(css, /\.cb-update\s+\[hidden\]\s*\{\s*display:\s*none\s*!important/, 'enforces [hidden] over host theme display rules');
	assert.match(css, /\.cb-update\s+\.cb-logo-preview\s*\{[^}]*width:\s*44px/, 'constrains logo preview width');
	assert.match(css, /\.cb-update\s+\.cb-set-row\s*\{[^}]*box-shadow:\s*none/, 'neutralizes host .cbi-section card shadow on rows');
});

test('carbon-update view loads standalone CSS + i18n under non-Carbon themes without hijacking host favicons (#45)', async () => {
	const appended = [];
	const favicon = { href: '/luci-static/bootstrap/logo.svg', removeAttribute() { throw new Error('must not touch host favicon'); } };
	const rootAttrs = { lang: 'zh_CN' };
	const documentElement = {
		getAttribute: (k) => (k in rootAttrs ? rootAttrs[k] : null),
		hasAttribute: (k) => (k in rootAttrs),
		setAttribute: (k, v) => { rootAttrs[k] = String(v); },
		removeAttribute: (k) => { delete rootAttrs[k]; }
	};
	const win = {
		getComputedStyle: (el) => ({ backgroundColor: el === doc.body ? 'rgb(24, 26, 32)' : 'rgba(0, 0, 0, 0)' })
	};
	const head = {
		appendChild(node) {
			appended.push(node);
			if (node.tag === 'script' && node.attrs.src.includes('/i18n/zh-cn.js')) {
				const i18nJs = fs.readFileSync(path.join(ROOT, 'htdocs/luci-static/carbon/i18n/zh-cn.js'), 'utf8');
				new Function('window', i18nJs)(win);
			}
			if (typeof node.onload === 'function') node.onload();
			return node;
		}
	};
	const nodes = [];
	const E = (tag, attrs = {}, children = []) => {
		const node = {
			tag,
			attrs: Object.assign({}, attrs),
			children: Array.isArray(children) ? children : [children],
			textContent: '',
			disabled: false,
			hidden: !!attrs.hidden,
			setAttribute(k, v) { this.attrs[k] = String(v); },
			removeAttribute(k) { delete this.attrs[k]; },
			classList: { toggle() {}, contains: () => false }
		};
		nodes.push(node);
		return node;
	};
	const doc = {
		documentElement,
		body: { className: 'lang_zh-cn' },
		head,
		getElementById: (id) => appended.find((n) => n.attrs.id === id) || null,
		createElement: (tag) => ({
			tag,
			attrs: {},
			set id(v) { this.attrs.id = v; },
			get id() { return this.attrs.id; },
			set rel(v) { this.attrs.rel = v; },
			set href(v) { this.attrs.href = v; },
			set src(v) { this.attrs.src = v; },
			setAttribute(k, v) { this.attrs[k] = String(v); }
		}),
		querySelectorAll: (sel) => (sel.includes('link[rel="icon"]') ? [favicon] : []),
		addEventListener() {},
		removeEventListener() {}
	};
	const homeSrc = fs.readFileSync(path.join(ROOT, 'htdocs/luci-static/resources/carbon/home.js'), 'utf8');
	const home = new Function('baseclass', 'ui', homeSrc)({ extend: (v) => v }, { menu: { getChildren: () => [] } });
	const viewSrc = fs.readFileSync(path.join(ROOT, 'htdocs/luci-static/resources/view/system/carbon-update.js'), 'utf8');
	const subject = new Function('view', 'rpc', 'poll', 'ui', 'request', 'markdown', 'home', 'document', 'E', 'L', 'window', '_', viewSrc)(
		{ extend: (v) => v },
		{ declare: ({ method }) => async () => (method === 'status' ? { current: '1.2.6-r1', manager: 'apk' } : { devices: {} }), getSessionID: () => 's' },
		{ add() {} },
		{ menu: { load: async () => null, flushCache() {} } },
		{},
		{ render: (s) => s },
		home,
		doc,
		E,
		{ hasViewPermission: () => true, env: { cgi_base: '/cgi-bin/luci', lang: 'auto' }, url: () => '#' },
		win,
		(s) => s
	);

	const loaded = await subject.load();
	assert.ok(appended.some((n) => n.tag === 'link' && /\/luci-static\/carbon\/update-page\.css\?v=1\.2\.6-r1$/.test(n.attrs.href)), 'injects versioned standalone stylesheet');
	assert.ok(appended.some((n) => n.tag === 'script' && /\/luci-static\/carbon\/i18n\/zh-cn\.js\?v=1\.2\.6-r1$/.test(n.attrs.src)), 'injects matching language catalogue');

	const root = subject.render(loaded);
	assert.equal(root.attrs['data-dark'], 'true', 'detects dark host background when data-darkmode is absent');
	const h2 = nodes.find((n) => n.tag === 'h2');
	assert.deepEqual(h2.children, ['Carbon 主题'], 'translates page heading via loaded i18n catalogue');
	const preview = nodes.find((n) => n.tag === 'img' && n.attrs.class === 'cb-logo-preview');
	assert.equal(preview.attrs.width, '44');
	assert.equal(preview.attrs.height, '44');
	assert.equal(favicon.href, '/luci-static/bootstrap/logo.svg', 'preserves host theme favicon');
});
