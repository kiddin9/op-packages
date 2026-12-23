'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const ROOT = path.resolve(__dirname, '..');
const PLUGIN = path.join(ROOT, 'root/usr/share/rpcd/ucode/luci.carbon_names');
const READ_ACL = path.join(ROOT, 'root/usr/share/rpcd/acl.d/luci-theme-carbon.json');
const WRITE_ACL = path.join(ROOT, 'root/usr/share/rpcd/acl.d/luci-theme-carbon-update.json');

test('luci.carbon_names exists, has zero netlink/shell dependencies, and enforces strict bounds', () => {
	assert.equal(fs.existsSync(PLUGIN), true, 'plugin file must exist');
	const src = fs.readFileSync(PLUGIN, 'utf8');

	// Must import only uci and fs (never rtnl/nl80211, so stripped firmware without netlink modules still loads it)
	assert.match(src, /import\s*\{\s*cursor\s*\}\s*from\s*'uci'/);
	assert.match(src, /import\s*\{\s*access,\s*readfile,\s*writefile\s*\}\s*from\s*'fs'/);
	assert.doesNotMatch(src, /from\s*'(rtnl|nl80211)'/);
	assert.doesNotMatch(src, /\b(system|popen|unlink|rename|mkdir|rmdir|chmod|chown|symlink)\b/);

	// Targets /etc/config/carbon only and checks /var/run/uci/carbon runtime override
	assert.match(src, /const\s+CONFIG\s*=\s*'carbon'/);
	assert.match(src, /const\s+CONFIG_FILE\s*=\s*'\/etc\/config\/carbon'/);
	assert.match(src, /const\s+CONFIG_OVERRIDE\s*=\s*'\/var\/run\/uci\/carbon'/);
	assert.doesNotMatch(src, /\/etc\/config\/dhcp/);

	// Caps and validation rules align with carbon.js
	assert.match(src, /MAX_DEVICES\s*=\s*256/);
	assert.match(src, /NAME_MAX\s*=\s*48/);
	assert.match(src, /00:00:00:00:00:00/);
	assert.match(src, /ff:ff:ff:ff:ff:ff/);
	assert.match(src, /return\s*\{\s*'luci\.carbon_names'\s*:\s*methods\s*\}/);
	assert.match(src, /\blist\s*:/);
	assert.match(src, /\bset\s*:/);
	assert.match(src, /\breset\s*:/);
});

test('ACLs split luci.carbon_names read (theme) and write (theme-update) cleanly', () => {
	const readAcl = JSON.parse(fs.readFileSync(READ_ACL, 'utf8'));
	assert.deepEqual(readAcl['luci-theme-carbon']?.read?.ubus?.['luci.carbon_names'], ['list']);
	assert.equal(readAcl['luci-theme-carbon']?.write?.ubus?.['luci.carbon_names'], undefined, 'theme ACL must not grant write');

	const updateAcl = JSON.parse(fs.readFileSync(WRITE_ACL, 'utf8'));
	assert.deepEqual(updateAcl['luci-theme-carbon-update']?.read?.ubus?.['luci.carbon_names'], ['list']);
	assert.deepEqual(updateAcl['luci-theme-carbon-update']?.write?.ubus?.['luci.carbon_names'], ['set', 'reset']);
});
