#!/bin/sh
# Syntax/bytecode check and stubbed behavioral tests for the ucode rpcd plugin
# root/usr/share/rpcd/ucode/luci.carbon_names (run inside OpenWrt containers).
set -eu

repo=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
PLUGIN="$repo/root/usr/share/rpcd/ucode/luci.carbon_names"

fail() {
	echo "FAIL: $*" >&2
	exit 1
}

[ -f "$PLUGIN" ] || fail "plugin not found: $PLUGIN"
command -v ucode >/dev/null 2>&1 || fail "ucode binary not found"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/carbon-names.XXXXXX")
trap 'rm -rf "$TMP"' EXIT HUP INT TERM

cat > "$TMP/fs.uc" <<'EOF'
if (type(global.__dn_fs) != 'object')
	global.__dn_fs = {
		files: {},
		override: false,
		write_fail: false,
		on_read: null
	};

export const state = global.__dn_fs;

export function access(path) {
	if (path == '/var/run/uci/carbon')
		return state.override;

	return (path in state.files);
};

export function readfile(path) {
	if (type(state.on_read) == 'function')
		state.on_read(path);

	return (path in state.files) ? state.files[path] : null;
};

export function writefile(path, data) {
	if (state.write_fail)
		return null;

	state.files[path] = data;
	return length(data);
};
EOF

cat > "$TMP/uci.uc" <<'EOF'
import { state as fs_state } from 'fs';

if (type(global.__dn_uci) != 'object')
	global.__dn_uci = {
		sections: {},
		order: [],
		load_fail: false,
		commit_fail: false,
		commits: 0
	};

export const state = global.__dn_uci;

function clone_sections() {
	let out = {};

	for (let sid in state.order) {
		let s = state.sections[sid];

		if (s)
			out[sid] = { ...s };
	}

	return out;
}

export function cursor() {
	let staged = null, staged_order = null;

	return {
		load: (cfg) => {
			if (state.load_fail || cfg != '/etc/config/carbon')
				return false;

			staged = clone_sections();
			staged_order = [ ...state.order ];
			return true;
		},

		foreach: (cfg, stype, cb) => {
			if (cfg != 'carbon' || !staged)
				return;

			for (let sid in [ ...staged_order ]) {
				let s = staged[sid];

				if (!s)
					continue;

				if (stype != null && s['.type'] != stype)
					continue;

				if (cb({ ...s }) === false)
					break;
			}
		},

		set: (cfg, sid, opt, val) => {
			if (cfg != 'carbon' || !staged)
				return false;

			if (val == null) {
				if (!(sid in staged))
					push(staged_order, sid);

				staged[sid] = { '.name': sid, '.type': opt };
				return true;
			}

			if (!(sid in staged))
				return false;

			staged[sid][opt] = val;
			return true;
		},

		delete: (cfg, sid, opt) => {
			if (cfg != 'carbon' || !staged || !(sid in staged))
				return false;

			if (opt == null) {
				delete staged[sid];
				staged_order = filter(staged_order, (x) => x != sid);
				return true;
			}

			delete staged[sid][opt];
			return true;
		},

		commit: (cfg) => {
			if (state.commit_fail || cfg != 'carbon' || !staged)
				return false;

			state.sections = staged;
			state.order = staged_order;
			state.commits++;
			fs_state.files['/etc/config/carbon'] = sprintf('rev-%d', state.commits);
			return true;
		}
	};
};
EOF

# 1. Byte-compile / syntax-check the real plugin with OpenWrt's ucode.
if ucode -h 2>&1 | grep -q '^[[:space:]]*-c'; then
	ucode -L "$TMP/*.uc" -c -o "$TMP/plugin.uc.out" "$PLUGIN"
	[ -s "$TMP/plugin.uc.out" ] || fail "ucode -c produced no bytecode"
else
	ucode -e 'const fn = loadfile(ARGV[0], { raw_mode: true, module_search_path: [ ARGV[1] + "/*.uc" ] }); exit(type(fn) == "function" ? 0 : 1);' "$PLUGIN" "$TMP"
fi

# 2. Behavioral verification of list, set, and reset against isolated stubs.
cat > "$TMP/harness.uc" <<'EOF'
import { state as uci_state } from 'uci';
import { state as fs_state } from 'fs';

function check(cond, msg) {
	if (!cond)
		die('FAIL: ' + msg);
}

const fn = loadfile(ARGV[0], {
	raw_mode: true,
	module_search_path: [ ARGV[1] + '/*.uc' ]
});
check(type(fn) == 'function', 'loadfile compiled luci.carbon_names');

const reg = fn();
check(type(reg) == 'object' && type(reg['luci.carbon_names']) == 'object', 'exports luci.carbon_names');
const m = reg['luci.carbon_names'];

// 1. Missing config returns empty list cleanly, and delete/reset do not create an empty file
let r = m.list.call();
check(r.count == 0 && r.max == 256 && length(keys(r.devices)) == 0, 'missing file returns empty list');
r = m.set.call({ args: { mac: '02:11:22:33:44:55', name: '', type: '' } });
check(r.ok && r.op == 'none' && r.count == 0 && !('/etc/config/carbon' in fs_state.files), 'delete on missing file does not create config');
r = m.reset.call();
check(r.ok && r.count == 0 && !('/etc/config/carbon' in fs_state.files), 'reset on missing file does not create config');

// 2. Add UTF-8 Chinese name + icon (creates missing config file cleanly)
r = m.set.call({ args: { mac: 'AA-BB-CC-DD-EE-FF', name: '  客厅\u3000Apple   TV ', type: 'tv' } });
check(r.ok && r.op == 'add' && r.mac == 'aa:bb:cc:dd:ee:ff' && r.count == 1, 'add normalized entry');
check(r.entry.name == '客厅 Apple TV' && r.entry.type == 'tv', 'collapsed unicode spaces and saved type');
check(uci_state.sections.dev_aabbccddeeff?.name == '客厅 Apple TV', 'stored under deterministic dev_<mac> section');

// 3. No-op set avoids unnecessary flash commit
let commits_before = uci_state.commits;
r = m.set.call({ args: { mac: 'aabb.ccdd.eeff', name: '客厅 Apple TV', type: 'tv' } });
check(r.ok && r.op == 'none' && uci_state.commits == commits_before, 'unchanged set does not commit');

// 4. Icon-only update drops name option
r = m.set.call({ args: { mac: 'aa:bb:cc:dd:ee:ff', name: '', type: 'nas' } });
check(r.ok && r.op == 'set' && !('name' in r.entry) && r.entry.type == 'nas', 'icon-only update');
check(!('name' in uci_state.sections.dev_aabbccddeeff), 'name option removed from uci');

// 5. Private unicast MAC is accepted; multicast / zero / broadcast rejected
r = m.set.call({ args: { mac: '02:11:22:33:44:55', name: '妈妈的手机', type: '' } });
check(r.ok && r.op == 'add' && r.count == 2, 'private unicast MAC accepted');
check(m.set.call({ args: { mac: '01:00:5e:00:00:01', name: 'bad', type: '' } }).error == 'invalid_mac', 'multicast rejected');
check(m.set.call({ args: { mac: '00:00:00:00:00:00', name: 'bad', type: '' } }).error == 'invalid_mac', 'zero MAC rejected');
check(m.set.call({ args: { mac: 'ff:ff:ff:ff:ff:ff', name: 'bad', type: '' } }).error == 'invalid_mac', 'broadcast rejected');

// 6. Validation: control chars, bidi, invalid UTF-8, >48 code points, invalid type
check(m.set.call({ args: { mac: '02:11:22:33:44:55', name: "bad\nname", type: '' } }).error == 'invalid_name', 'newline rejected');
check(m.set.call({ args: { mac: '02:11:22:33:44:55', name: 'bad\u202ename', type: '' } }).error == 'invalid_name', 'bidi override rejected');
check(m.set.call({ args: { mac: '02:11:22:33:44:55', name: chr(0xc0) + chr(0xaf), type: '' } }).error == 'invalid_name', 'overlong UTF-8 rejected');
check(m.set.call({ args: { mac: '02:11:22:33:44:55', name: chr(0xed) + chr(0xa0) + chr(0x80), type: '' } }).error == 'invalid_name', 'UTF-8 surrogate rejected');
let s48 = '', s49 = '';
for (let i = 0; i < 48; i++) s48 += '中';
s49 = s48 + '国';
check(m.set.call({ args: { mac: '02:11:22:33:44:55', name: s48, type: '' } }).ok, '48 CJK chars allowed');
check(m.set.call({ args: { mac: '02:11:22:33:44:55', name: s49, type: '' } }).error == 'name_too_long', '49 CJK chars rejected');
check(m.set.call({ args: { mac: '02:11:22:33:44:55', name: 'ok', type: 'spaceship' } }).error == 'invalid_type', 'invalid type rejected');

// 7. Concurrent file modification retries cleanly
let bumped = 0;
fs_state.on_read = (p) => {
	if (p == '/etc/config/carbon' && bumped == 1) {
		fs_state.files[p] = 'concurrent-bump';
	}
	bumped++;
};
r = m.set.call({ args: { mac: '02:11:22:33:44:55', name: '重试成功', type: 'phone' } });
fs_state.on_read = null;
check(r.ok && r.entry.name == '重试成功', 'concurrent modification retries cleanly');

// 8. Runtime override blocks writes cleanly
fs_state.override = true;
check(m.set.call({ args: { mac: '02:11:22:33:44:55', name: 'x', type: '' } }).error == 'state', 'override blocks set');
check(m.reset.call().error == 'state', 'override blocks reset');
fs_state.override = false;

// 9. List returns all valid entries and skips malformed ones
uci_state.sections.dashboard = { '.name': 'dashboard', '.type': 'dashboard', hero: '1' };
push(uci_state.order, 'dashboard');
r = m.list.call();
check(r.count == 2 && r.devices['02:11:22:33:44:55'].name == '重试成功' && r.devices['aa:bb:cc:dd:ee:ff'].type == 'nas', 'list returns saved entries');

// 10. Delete single entry by setting empty name and type
r = m.set.call({ args: { mac: '02:11:22:33:44:55', name: '', type: '' } });
check(r.ok && r.op == 'delete' && r.entry == null && r.count == 1, 'empty name + type deletes entry');

// 11. 256-entry cap enforced
for (let i = 1; i < 256; i++) {
	let mac = sprintf('02:00:00:00:%02x:%02x', (i >> 8) & 0xff, i & 0xff);
	let sid = 'dev_' + replace(mac, /:/g, '');
	uci_state.sections[sid] = { '.name': sid, '.type': 'device', mac, name: 'd' + i };
	push(uci_state.order, sid);
}
check(m.set.call({ args: { mac: '02:00:00:01:00:01', name: 'overflow', type: '' } }).error == 'too_many', '256 cap rejects 257th device');

// 12. Reset removes all device sections while keeping non-device carbon sections intact
r = m.reset.call();
check(r.ok && r.count == 0, 'reset succeeds');
check(m.list.call().count == 0, 'list empty after reset');
check(uci_state.sections.dashboard?.hero == '1', 'dashboard section untouched by reset');

print('OK\n');
EOF

out=$(ucode -L "$TMP/*.uc" "$TMP/harness.uc" "$PLUGIN" "$TMP")
[ "$out" = "OK" ] || fail "unexpected output: $out"
echo "luci.carbon_names ucode plugin tests passed"
