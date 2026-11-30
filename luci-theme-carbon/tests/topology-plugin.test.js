'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const ROOT = path.resolve(__dirname, '..');
const PLUGIN = path.join(ROOT, 'root/usr/share/rpcd/ucode/luci.carbon_topology');
const ACL = path.join(ROOT, 'root/usr/share/rpcd/acl.d/luci-theme-carbon.json');

function extractObjectKeys(src, declRegex) {
	const m = declRegex.exec(src);
	assert.ok(m, `missing declaration matching ${declRegex}`);
	let i = m.index + m[0].length;
	let braceDepth = 1;
	let parenDepth = 0;
	let bracketDepth = 0;
	const entries = [];
	let cur = '';

	while (i < src.length && braceDepth > 0) {
		const ch = src[i];
		const next = src[i + 1];

		if (ch === '/' && next === '/') {
			i += 2;
			while (i < src.length && src[i] !== '\n') i++;
			continue;
		}
		if (ch === '/' && next === '*') {
			i += 2;
			while (i < src.length && !(src[i] === '*' && src[i + 1] === '/')) i++;
			i += 2;
			continue;
		}
		if (ch === '\'' || ch === '"') {
			const quote = ch;
			let str = ch;
			i++;
			while (i < src.length) {
				const c = src[i];
				str += c;
				i++;
				if (c === '\\' && i < src.length) {
					str += src[i];
					i++;
				} else if (c === quote) {
					break;
				}
			}
			if (braceDepth === 1 && parenDepth === 0 && bracketDepth === 0)
				cur += str;
			continue;
		}

		if (ch === '{') {
			braceDepth++;
		} else if (ch === '}') {
			braceDepth--;
			if (braceDepth === 0) {
				if (cur.trim()) entries.push(cur.trim());
				break;
			}
		} else if (braceDepth === 1) {
			if (ch === '(') parenDepth++;
			else if (ch === ')' && parenDepth > 0) parenDepth--;
			else if (ch === '[') bracketDepth++;
			else if (ch === ']' && bracketDepth > 0) bracketDepth--;
			else if (ch === ',' && parenDepth === 0 && bracketDepth === 0) {
				if (cur.trim()) entries.push(cur.trim());
				cur = '';
				i++;
				continue;
			} else if (parenDepth === 0 && bracketDepth === 0) {
				cur += ch;
			}
		}
		i++;
	}

	assert.equal(braceDepth, 0, 'unclosed methods object literal');

	return entries.map((entry) => {
		const km = /^(?:([A-Za-z_$][A-Za-z0-9_$]*)|'([^']*)'|"([^"]*)")\s*(?::|$)/.exec(entry);
		assert.ok(km, `unexpected top-level entry in methods: ${entry}`);
		return km[1] ?? km[2] ?? km[3];
	});
}

test('luci.carbon_topology exists, imports rtnl before uci/fs, and is strictly read-only', () => {
	assert.equal(fs.existsSync(PLUGIN), true, 'plugin file must exist');
	const src = fs.readFileSync(PLUGIN, 'utf8');

	// OpenWrt 23.05 ucode VM safety: rtnl MUST be imported before uci and fs
	const iRtnl = src.indexOf("import * as rtnl from 'rtnl'");
	const iUci = src.indexOf("from 'uci'");
	const iFs = src.indexOf("from 'fs'");
	assert.ok(iRtnl >= 0, 'imports rtnl');
	assert.ok(iUci > iRtnl, 'uci must be imported after rtnl');
	assert.ok(iFs > iRtnl, 'fs must be imported after rtnl');

	// Strictly read-only: no shell execution, file writes/opens, UCI mutation, or mutating netlink requests
	assert.doesNotMatch(src, /\b(system|popen|writefile|unlink|rename|mkdir|rmdir|open|chmod|chown|symlink|mkstemp)\b/);
	assert.doesNotMatch(src, /\.(set|delete|add|commit|save|revert|reorder)\s*\(/);
	assert.doesNotMatch(src, /\bRTM_(NEW|DEL|SET)[A-Z0-9_]*\b/);

	// Input sanitization: netdev rejects '.' and '..', norm_mac rejects all-zero MAC
	const netdevMatch = src.match(/function\s+netdev\s*\([^)]*\)\s*\{[\s\S]*?\n\}/);
	assert.ok(netdevMatch, 'netdev helper must be defined');
	assert.match(netdevMatch[0], /v\s*!=\s*'\.'\s*&&\s*v\s*!=\s*'\.\.'/);

	const normMacMatch = src.match(/function\s+norm_mac\s*\([^)]*\)\s*\{[\s\S]*?\n\}/);
	assert.ok(normMacMatch, 'norm_mac helper must be defined');
	assert.match(normMacMatch[0], /!={1,2}\s*'00:00:00:00:00:00'/);

	// Hard caps and flood guards are present
	assert.match(src, /FDB_LIMIT\s*=\s*4096/);
	assert.match(src, /MAX_HOSTS\s*=\s*512/);
	assert.match(src, /MAX_PER_PORT\s*=\s*128/);
	assert.match(src, /FDB_DUMP_S\s*=\s*30/);

	// Exposes strictly wired and routes under luci.carbon_topology
	assert.match(src, /return\s*\{\s*'luci\.carbon_topology'\s*:\s*methods\s*\}/);
	const methodKeys = extractObjectKeys(src, /\bconst\s+methods\s*=\s*\{/);
	assert.deepEqual(methodKeys.sort(), ['routes', 'wired']);
});

test('luci-theme-carbon ACL grants read-only access to luci.carbon_topology wired and routes', () => {
	const acl = JSON.parse(fs.readFileSync(ACL, 'utf8'));
	const readUbus = acl['luci-theme-carbon']?.read?.ubus || {};
	assert.deepEqual(readUbus['luci.carbon_topology'], ['wired', 'routes']);
	const writeUbus = acl['luci-theme-carbon']?.write?.ubus || {};
	assert.equal(writeUbus['luci.carbon_topology'], undefined, 'no write methods granted');
});
