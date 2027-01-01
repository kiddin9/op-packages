// luci-app-vantage-updater: shared validation, package database parsers,
// version comparison and diff logic.
//
// Pure functions only: imports nothing, reads nothing, writes nothing,
// starts nothing. Used by /usr/libexec/rpcd/luci.vantage.updater and
// /usr/libexec/vantage/updater-worker.

'use strict';

// Only Vantage's own packages (theme, dashboard, add-ons, translations).
// Always starts with 'luci-' (never a leading '-'), lowercase ASCII only.
const RE_PKG = /^luci-(theme|app|i18n)-vantage(-[a-z0-9]+)*$/;
const RE_VER = /^[0-9]+(\.[0-9]+){1,3}(-r?[0-9]{1,6})?$/;
const RE_REL = /^(.+)-r([0-9]{1,6})$/;
const RE_OPKG_REL = /^(.+)-([0-9]{1,6})$/;
const RE_NUM = /^[0-9]+$/;
const RE_FEED_URL = /luci-theme-vantage/i;
const RE_FEED_OPKG = /^src(\/gz)?[ \t]+vantage[ \t]+/i;
const RE_APK_PIN = /^([a-z0-9-]+)></;
// bytes of a package database: some thirty times a plain image's
const MAX_DB_BYTES = 4194304;

function str(v) {
	return type(v) == 'string' && index(v, "\x00") < 0;
}

function valid_pkg(name) {
	return str(name) && length(name) <= 64 && !!match(name, RE_PKG);
}

function valid_ver(ver) {
	return str(ver) && length(ver) <= 64 && !!match(ver, RE_VER);
}

// Split '1.3.8-r1' or '1.3.8-1' into { base, rel }
function split_ver(v) {
	let m = match(v, RE_REL);
	if (m)
		return { base: m[1], rel: +m[2] };

	m = match(v, RE_OPKG_REL);
	if (m)
		return { base: m[1], rel: +m[2] };

	return { base: v, rel: 0 };
}

// Compare two Vantage package versions: -1 (a < b), 0 (a == b), 1 (a > b),
// or null if either string is not a valid version.
function cmp_ver(a, b) {
	if (!valid_ver(a) || !valid_ver(b))
		return null;
	if (a == b)
		return 0;

	let pa = split_ver(a), pb = split_ver(b);
	let sa = split(pa.base, '.'), sb = split(pb.base, '.');
	let n = (length(sa) > length(sb)) ? length(sa) : length(sb);

	for (let i = 0; i < n; i++) {
		let xa = sa[i] ?? '0', xb = sb[i] ?? '0';
		if (xa == xb)
			continue;
		if (match(xa, RE_NUM) && match(xb, RE_NUM)) {
			let na = +xa, nb = +xb;
			if (na != nb)
				return (na > nb) ? 1 : -1;
		} else {
			return (xa > xb) ? 1 : -1;
		}
	}

	if (pa.rel != pb.rel)
		return (pa.rel > pb.rel) ? 1 : -1;

	return 0;
}

// Parse /lib/apk/db/installed (plain text stanzas separated by blank lines,
// P:<name> and V:<version>). Returns { [pkg]: ver } for Vantage packages only.
function parse_apk_installed(text) {
	let out = {};
	if (type(text) != 'string')
		return out;

	let pkg = null, ver = null;
	let flush = () => {
		if (valid_pkg(pkg) && valid_ver(ver))
			out[pkg] = ver;
		pkg = null;
		ver = null;
	};

	for (let line in split(text, '\n')) {
		if (line == '' || line == '\r') {
			flush();
			continue;
		}
		if (substr(line, 0, 2) == 'P:')
			pkg = trim(substr(line, 2));
		else if (substr(line, 0, 2) == 'V:')
			ver = trim(substr(line, 2));
	}
	flush();
	return out;
}

// Parse /usr/lib/opkg/status (stanzas separated by blank lines, Package:,
// Version:, Status:). Returns { [pkg]: ver } for installed Vantage packages.
function parse_opkg_status(text) {
	let out = {};
	if (type(text) != 'string')
		return out;

	let pkg = null, ver = null, st = null;
	let flush = () => {
		let ok = str(st) && match(st, /^[^ \t]+[ \t]+[^ \t]+[ \t]+installed$/);
		if (ok && valid_pkg(pkg) && valid_ver(ver))
			out[pkg] = ver;
		pkg = null;
		ver = null;
		st = null;
	};

	for (let line in split(text, '\n')) {
		if (line == '' || line == '\r') {
			flush();
			continue;
		}
		if (substr(line, 0, 8) == 'Package:')
			pkg = trim(substr(line, 8));
		else if (substr(line, 0, 8) == 'Version:')
			ver = trim(substr(line, 8));
		else if (substr(line, 0, 7) == 'Status:')
			st = trim(substr(line, 7));
	}
	flush();
	return out;
}

// What is installed, from the package database as read up to one byte over
// MAX_DB_BYTES: { state, packages }, state 'complete', 'oversized' or
// 'unreadable'. Packages only from all of it: one left out of a part
// would look as if it were not installed.
function inventory(mgr, text) {
	if (!mgr || type(text) != 'string')
		return { state: 'unreadable', packages: {} };
	if (length(text) > MAX_DB_BYTES)
		return { state: 'oversized', packages: {} };
	return { state: 'complete', packages: (mgr == 'apk') ? parse_apk_installed(text) : parse_opkg_status(text) };
}

// Parse JSON array from apk query --from repositories --fields name,version --format json.
// Keeps the highest valid version per Vantage package.
function parse_apk_query(text) {
	let out = {};
	if (type(text) != 'string' || !length(trim(text)))
		return out;

	let arr;
	try {
		arr = json(text);
	} catch (e) {
		return out;
	}
	if (type(arr) != 'array')
		return out;

	for (let item in arr) {
		if (type(item) != 'object')
			continue;
		let name = item.name, ver = item.version;
		if (!valid_pkg(name) || !valid_ver(ver))
			continue;
		if (!out[name] || cmp_ver(ver, out[name]) > 0)
			out[name] = ver;
	}
	return out;
}

// Parse opkg list 'luci-*-vantage*' output lines: "<name> - <version>[ - <desc>]".
// Keeps the highest valid version per Vantage package.
function parse_opkg_list(text, installed) {
	let out = {};
	if (type(text) != 'string')
		return out;

	for (let line in split(text, '\n')) {
		let sep = index(line, ' - ');
		if (sep <= 0)
			continue;
		let name = trim(substr(line, 0, sep));
		if (!valid_pkg(name))
			continue;
		let rest = substr(line, sep + 3);
		let sep2 = index(rest, ' - ');
		let ver = trim((sep2 >= 0) ? substr(rest, 0, sep2) : rest);
		if (!valid_ver(ver))
			continue;
		// With no index, opkg still lists the installed version without
		// the description carried by the Vantage feed.
		if (sep2 < 0 && installed?.[name] === ver)
			continue;
		if (!out[name] || cmp_ver(ver, out[name]) > 0)
			out[name] = ver;
	}
	return out;
}

// Check whether active (non-comment) repository config text names a Vantage feed.
function has_vantage_feed(text) {
	if (type(text) != 'string')
		return false;

	for (let line in split(text, '\n')) {
		let hash = index(line, '#');
		let active = trim((hash >= 0) ? substr(line, 0, hash) : line);
		if (!length(active))
			continue;
		if (match(active, RE_FEED_URL) || match(active, RE_FEED_OPKG))
			return true;
	}
	return false;
}

// Return the subset of targets pinned by apk file-install hashes (pkg><...)
// in /etc/apk/world. Only valid_pkg() entries are considered.
function apk_pinned_pkgs(world_text, targets) {
	let pinned = {};
	if (type(world_text) == 'string') {
		for (let line in split(world_text, '\n')) {
			let m = match(trim(line), RE_APK_PIN);
			if (m && valid_pkg(m[1]))
				pinned[m[1]] = true;
		}
	}
	let out = [];
	if (type(targets) == 'array') {
		for (let t in targets) {
			if (valid_pkg(t) && pinned[t])
				push(out, t);
		}
	}
	return out;
}

function pkg_rank(name) {
	if (name == 'luci-theme-vantage')
		return 0;
	if (name == 'luci-app-vantage')
		return 1;
	if (substr(name, 0, 17) == 'luci-app-vantage-')
		return 2;
	return 3;
}

// Compare installed and available maps -> { packages, targets }.
// Only packages currently installed and matching valid_pkg() appear.
function diff_packages(installed, available) {
	let inst = (type(installed) == 'object') ? installed : {};
	let avail = (type(available) == 'object') ? available : {};
	let names = filter(keys(inst), n => valid_pkg(n) && valid_ver(inst[n]));

	sort(names, (a, b) => {
		let ra = pkg_rank(a), rb = pkg_rank(b);
		if (ra != rb)
			return ra - rb;
		return (a < b) ? -1 : (a > b) ? 1 : 0;
	});

	let packages = [], targets = [];
	for (let n in names) {
		let iv = inst[n];
		let av = valid_ver(avail[n]) ? avail[n] : null;
		let up = av != null && cmp_ver(av, iv) > 0;
		push(packages, { name: n, installed: iv, available: av, upgradable: up });
		if (up)
			push(targets, n);
	}

	return { packages: packages, targets: targets };
}

// Compare a stable list, independent of the order of the package database.
function snapshot(diff) {
	return sprintf('%J', map(diff.packages, p => [ p.name, p.installed, p.available ]));
}

function valid_confirmation(id) {
	return str(id) && length(id) == 36 &&
		!!match(id, /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/);
}

// Strip ANSI escape sequences and control bytes (other than \n and \t)
// and keep the tail within max_bytes on a line boundary.
function tail_log(text, max_bytes) {
	if (type(text) != 'string')
		return '';

	let raw = text;
	if (max_bytes && length(raw) > max_bytes * 2)
		raw = substr(raw, length(raw) - max_bytes * 2);

	let chars = [], len = length(raw);
	for (let i = 0; i < len; i++) {
		let b = ord(raw, i);
		if (b == 13) {
			if (i + 1 < len && ord(raw, i + 1) == 10)
				continue;
			push(chars, '\n');
			continue;
		}
		if (b == 27 && i + 1 < len && ord(raw, i + 1) == 91) {
			i += 2;
			while (i < len) {
				let c = ord(raw, i);
				if (c >= 64 && c <= 126)
					break;
				i++;
			}
			continue;
		}
		if (b == 9 || b == 10 || (b >= 32 && b < 127) || b >= 128)
			push(chars, chr(b));
	}

	let clean = join('', chars);
	if (max_bytes && length(clean) > max_bytes) {
		clean = substr(clean, length(clean) - max_bytes);
		let nl = index(clean, '\n');
		if (nl >= 0 && nl + 1 < length(clean))
			clean = substr(clean, nl + 1);
	}
	return clean;
}

export {
	RE_PKG, RE_VER, MAX_DB_BYTES, valid_pkg, valid_ver, cmp_ver,
	parse_apk_installed, parse_opkg_status, inventory, parse_apk_query, parse_opkg_list,
	has_vantage_feed, apk_pinned_pkgs, diff_packages, snapshot, valid_confirmation, tail_log
};
