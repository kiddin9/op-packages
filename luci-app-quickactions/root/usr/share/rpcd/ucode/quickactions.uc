'use strict';

import { readfile, writefile, stat, lsdir, mkdir, unlink, chmod, popen, access } from 'fs';
import { cursor } from 'uci';

const SCRIPTS_DIR = '/etc/quickactions/scripts';
const TASKPLAN_LOG = '/etc/quickactions-taskplan/taskplan.log';
const CRON_FILE = '/etc/crontabs/root';
const ADVEDIT_BAK_DIR = '/tmp/quickactions-advedit';
const ADVEDIT_UCI_TMP = '/tmp/.qa_advedit_uci';
const RAM_RELEASE_LOG = '/var/log/ram_release.log';

function as_str(v, dflt) {
	if (v == null || v == '')
		return (dflt != null) ? ('' + dflt) : '';
	if (type(v) == 'array')
		return join(' ', v);
	return '' + v;
}

function normalize_lf(s) {
	if (s == null)
		return '';
	let step1 = join('\n', split('' + s, '\r\n'));
	return join('\n', split(step1, '\r'));
}

function as_int(v, dflt) {
	let n = int(v);
	return (type(n) == 'int') ? n : (dflt ?? 0);
}

function shquote(s) {
	return "'" + replace(as_str(s, ''), /'/g, "'\"'\"'") + "'";
}

function sanitize_id(s, fallback) {
	let clean = replace(trim(as_str(s, '')), /[^A-Za-z0-9_.-]/g, '_');
	clean = replace(clean, /^\.+/, '');
	return length(clean) ? clean : (fallback ?? ('item_' + time()));
}

function ensure_dir(path) {
	let parts = split(path, '/');
	let cur = '';
	for (let p in parts) {
		if (!length(p))
			continue;
		cur += '/' + p;
		if (!stat(cur)) {
			mkdir(cur);
			chmod(cur, 0o755);
		}
	}
}

function exec_out(cmd_str) {
	let p = popen(cmd_str, 'r');
	if (!p)
		return { output: '', code: 127 };
	let out = p.read('all') ?? '';
	let rc = p.close();
	return {
		output: out,
		code: (type(rc) == 'int') ? rc : 0
	};
}


function tail_lines(text, max_lines) {
	if (!text)
		return '';
	let lines = split(text, '\n');
	let total = length(lines);
	if (total > 0 && lines[total - 1] == '') {
		splice(lines, total - 1, 1);
		total--;
	}
	if (total <= max_lines)
		return join('\n', lines);
	return join('\n', slice(lines, total - max_lines));
}

function find_bin(name) {
	let dirs = ['/usr/sbin', '/usr/bin', '/sbin', '/bin'];
	for (let d in dirs) {
		let full = d + '/' + name;
		if (access(full, 'x'))
			return full;
	}
	return null;
}

// ============================================================================
// 1. luci.quickactions-taskplan
// ============================================================================
const taskplan_methods = {
	status: {
		call: function() {
			let ctx = cursor();
			let scheduled = 0, startup = 0, enabled_scheduled = 0, enabled_startup = 0, cron_tasks = 0;

			ctx.foreach('taskplan', 'stime', function(s) {
				scheduled++;
				if (as_int(s.enable, 0) == 1)
					enabled_scheduled++;
			});
			ctx.foreach('taskplan', 'ltime', function(s) {
				startup++;
				if (as_int(s.enable, 0) == 1)
					enabled_startup++;
			});

			let cron_txt = readfile(CRON_FILE) ?? '';
			for (let line in split(cron_txt, '\n')) {
				let t = trim(line);
				if (length(t) && substr(t, 0, 1) != '#' && index(t, 'quickactions-taskplanhandler') >= 0)
					cron_tasks++;
			}

			let log_raw = readfile(TASKPLAN_LOG) ?? '';
			return {
				running: (cron_tasks > 0 || enabled_startup > 0) ? 1 : 0,
				cron_tasks: cron_tasks,
				scheduled_tasks: scheduled,
				startup_tasks: startup,
				enabled_scheduled: enabled_scheduled,
				enabled_startup: enabled_startup,
				log: tail_lines(log_raw, 50)
			};
		}
	},

	list: {
		call: function() {
			let ctx = cursor();
			let ssum = 0, lsum = 0;
			ctx.foreach('taskplan', 'stime', function() { ssum++; });
			ctx.foreach('taskplan', 'ltime', function() { lsum++; });
			return { scheduled: ssum, startup: lsum };
		}
	},

	task_list: {
		call: function() {
			let ctx = cursor();
			let tasks = [];
			let s_idx = 0, l_idx = 0;

			ctx.foreach('taskplan', 'stime', function(s) {
				push(tasks, {
					type: 'scheduled',
					index: s_idx++,
					enable: as_int(s.enable, 0),
					remarks: as_str(s.remarks, ''),
					stype: as_str(s.stype, ''),
					schedule: sprintf('%s %s * %s %s',
						as_str(s.minute, '0'),
						as_str(s.hour, '*'),
						as_str(s.month, '*'),
						as_str(s.week, '*'))
				});
			});

			ctx.foreach('taskplan', 'ltime', function(s) {
				push(tasks, {
					type: 'startup',
					index: l_idx++,
					enable: as_int(s.enable, 0),
					remarks: as_str(s.remarks, ''),
					stype: as_str(s.stype, ''),
					delay: as_int(s.delay, 10)
				});
			});

			return { tasks: tasks };
		}
	},

	start: {
		call: function() {
			let rc = system(['/etc/init.d/quickactions-taskplan', 'start']);
			return { result: rc, message: (rc == 0) ? 'Service start ok' : 'Service start failed' };
		}
	},

	stop: {
		call: function() {
			let rc = system(['/etc/init.d/quickactions-taskplan', 'stop']);
			return { result: rc, message: (rc == 0) ? 'Service stop ok' : 'Service stop failed' };
		}
	},

	restart: {
		call: function() {
			let rc = system(['/etc/init.d/quickactions-taskplan', 'restart']);
			return { result: rc, message: (rc == 0) ? 'Service restart ok' : 'Service restart failed' };
		}
	},

	reload: {
		call: function() {
			let rc = system(['/etc/init.d/quickactions-taskplan', 'reload']);
			return { result: rc, message: (rc == 0) ? 'Service reload ok' : 'Service reload failed' };
		}
	},

	run_custom: {
		args: { slot: '1' },
		call: function(req) {
			let slot = (as_str(req.args?.slot, '1') == '2') ? '2' : '1';
			let opt_name = (slot == '2') ? 'customscript2' : 'customscript';
			let file_name = (slot == '2') ? 'taskplancustomscript2' : 'taskplancustomscript';
			let act_name = (slot == '2') ? 'customscript2' : 'customscript';

			let ctx = cursor();
			let body = '';
			ctx.foreach('taskplan', 'global', function(s) {
				if (!length(body))
					body = normalize_lf(as_str(s[opt_name], ''));
			});
			ensure_dir('/etc/quickactions-taskplan');
			let script_file = '/etc/quickactions-taskplan/' + file_name;
			writefile(script_file, length(trim(body)) ? (body + '\n') : '');

			let timeout_bin = find_bin('timeout');
			let cmd = '';
			if (timeout_bin)
				cmd += shquote(timeout_bin) + ' 60 ';
			cmd += '/usr/bin/quickactions-taskplanhandler ' + act_name + ' Manual_test 2>&1';
			let res = exec_out(cmd);
			return {
				ok: true,
				exit_code: res.code,
				output: res.output,
				log: tail_lines(readfile(TASKPLAN_LOG) ?? '', 80)
			};
		}
	}
};

// ============================================================================
// 2. luci.quickactions-scripts
// ============================================================================
function resolve_script_path(ctx, sid) {
	let safe = sanitize_id(sid, '');
	if (!length(safe))
		return null;
	let p = as_str(ctx.get('quickactions', safe, 'path'), '');
	if (!length(p) || index(p, '..') >= 0 || substr(p, 0, length(SCRIPTS_DIR) + 1) != SCRIPTS_DIR + '/')
		p = SCRIPTS_DIR + '/' + safe + '.sh';
	return p;
}

function mode_to_rwx(perm) {
	if (!perm)
		return '-rwxr-xr-x';
	return '-' +
		(perm.user_read ? 'r' : '-') + (perm.user_write ? 'w' : '-') + (perm.user_exec ? 'x' : '-') +
		(perm.group_read ? 'r' : '-') + (perm.group_write ? 'w' : '-') + (perm.group_exec ? 'x' : '-') +
		(perm.other_read ? 'r' : '-') + (perm.other_write ? 'w' : '-') + (perm.other_exec ? 'x' : '-');
}

const scripts_methods = {
	list: {
		call: function() {
			ensure_dir(SCRIPTS_DIR);
			let ctx = cursor();
			let scripts = [];

			ctx.foreach('quickactions', 'script', function(s) {
				let sid = s['.name'];
				let path = resolve_script_path(ctx, sid);
				let st = path ? stat(path) : null;
				push(scripts, {
					sid: sid,
					name: as_str(s.name, sid),
					category: as_str(s.category, 'custom'),
					path: path ?? '',
					enabled: as_str(s.enabled, '1'),
					timeout: as_str(s.timeout, '60'),
					args: as_str(s.args, ''),
					description: as_str(s.description, ''),
					size: st ? (st.size ?? 0) : 0
				});
			});

			return { scripts: scripts };
		}
	},

	read: {
		args: { sid: 'sid' },
		call: function(req) {
			let sid = sanitize_id(req.args?.sid, '');
			if (!length(sid))
				return { error: 'no sid' };
			let ctx = cursor();
			let path = resolve_script_path(ctx, sid);
			return { content: (path && stat(path)) ? (readfile(path) ?? '') : '' };
		}
	},

	write: {
		args: {
			sid: 'sid',
			name: 'name',
			category: 'category',
			content: 'content',
			args: 'args',
			timeout: 'timeout',
			enabled: 'enabled',
			description: 'description'
		},
		call: function(req) {
			ensure_dir(SCRIPTS_DIR);
			let raw_sid = as_str(req.args?.sid, '');
			let sid = length(trim(raw_sid)) ? sanitize_id(raw_sid, '') : ('script_' + time());
			let name = trim(as_str(req.args?.name, sid)) || sid;
			let category = trim(as_str(req.args?.category, 'custom')) || 'custom';
			let content = normalize_lf(as_str(req.args?.content, ''));
			let script_args = replace(trim(as_str(req.args?.args, '')), /[\r\n]+/g, ' ');
			let description = replace(trim(as_str(req.args?.description, '')), /[\r\n]+/g, ' ');
			let timeout_num = as_int(req.args?.timeout, 60);
			if (timeout_num < 1) timeout_num = 60;
			let timeout = as_str(timeout_num, '60');
			let enabled = (as_str(req.args?.enabled, '1') == '0') ? '0' : '1';

			let ctx = cursor();
			ctx.load('quickactions');
			let path = resolve_script_path(ctx, sid);

			writefile(path, content);
			chmod(path, 0o755);

			ctx.set('quickactions', sid, 'script');
			ctx.set('quickactions', sid, 'name', name);
			ctx.set('quickactions', sid, 'category', category);
			ctx.set('quickactions', sid, 'path', path);
			ctx.set('quickactions', sid, 'enabled', enabled);
			ctx.set('quickactions', sid, 'timeout', timeout);
			if (length(script_args))
				ctx.set('quickactions', sid, 'args', script_args);
			else
				ctx.delete('quickactions', sid, 'args');
			if (length(description))
				ctx.set('quickactions', sid, 'description', description);
			else
				ctx.delete('quickactions', sid, 'description');
			ctx.commit('quickactions');

			return { sid: sid, ok: true };
		}
	},

	delete: {
		args: { sid: 'sid' },
		call: function(req) {
			let sid = sanitize_id(req.args?.sid, '');
			if (!length(sid))
				return { ok: false };
			let ctx = cursor();
			ctx.load('quickactions');
			let path = resolve_script_path(ctx, sid);
			if (path && stat(path))
				unlink(path);
			ctx.delete('quickactions', sid);
			ctx.commit('quickactions');
			return { ok: true };
		}
	},

	run: {
		args: { sid: 'sid' },
		call: function(req) {
			let sid = sanitize_id(req.args?.sid, '');
			if (!length(sid))
				return { error: 'no sid' };
			let ctx = cursor();
			let path = resolve_script_path(ctx, sid);
			if (!path || !stat(path))
				return { output: 'Script not found: ' + (path ?? sid), exit_code: 127 };

			chmod(path, 0o755);
			let timeout = as_int(ctx.get('quickactions', sid, 'timeout'), 60);
			if (timeout < 1) timeout = 60;
			let extra_args = replace(trim(as_str(ctx.get('quickactions', sid, 'args'), '')), /[\r\n]+/g, ' ');

			let start_sec = time();
			let timeout_bin = find_bin('timeout');
			let cmd = 'cd / && ';
			if (timeout_bin)
				cmd += shquote(timeout_bin) + ' ' + timeout + ' ';
			cmd += shquote(path);
			if (length(trim(extra_args)))
				cmd += ' ' + extra_args;
			cmd += ' 2>&1';

			let res = exec_out(cmd);
			let end_sec = time();
			return {
				output: res.output,
				exit_code: res.code,
				duration: end_sec - start_sec
			};
		}
	},

	chmod: {
		args: { sid: 'sid', mode: 'mode' },
		call: function(req) {
			let sid = sanitize_id(req.args?.sid, '');
			if (!length(sid))
				return { ok: false };
			let ctx = cursor();
			let path = resolve_script_path(ctx, sid);
			if (path && stat(path)) {
				let mode_str = as_str(req.args?.mode, '755');
				let mode_num = (mode_str == '644') ? 0o644 : 0o755;
				chmod(path, mode_num);
			}
			return { ok: true };
		}
	},

	detail: {
		args: { sid: 'sid' },
		call: function(req) {
			let sid = sanitize_id(req.args?.sid, '');
			if (!length(sid))
				return { error: 'no sid' };
			let ctx = cursor();
			let path = resolve_script_path(ctx, sid);
			let st = path ? stat(path) : null;
			return {
				sid: sid,
				name: as_str(ctx.get('quickactions', sid, 'name'), sid),
				category: as_str(ctx.get('quickactions', sid, 'category'), 'custom'),
				path: path ?? '',
				enabled: as_str(ctx.get('quickactions', sid, 'enabled'), '1'),
				timeout: as_str(ctx.get('quickactions', sid, 'timeout'), '60'),
				args: as_str(ctx.get('quickactions', sid, 'args'), ''),
				description: as_str(ctx.get('quickactions', sid, 'description'), ''),
				content: st ? (readfile(path) ?? '') : '',
				size: st ? (st.size ?? 0) : 0,
				permissions: st ? mode_to_rwx(st.perm) : ''
			};
		}
	}
};

// ============================================================================
// 3. luci.quickactions-advedit (Whitelisted Direct Configuration Editor)
// ============================================================================
const ADVEDIT_TARGETS = [
	{
		id: 'dnsmasq',
		label: 'dnsmasq',
		path: '/etc/dnsmasq.conf',
		uci_pkg: '',
		service: 'dnsmasq',
		reload: '[ -x /etc/init.d/dnsmasq ] && /etc/init.d/dnsmasq restart'
	},
	{
		id: 'network',
		label: 'network',
		path: '/etc/config/network',
		uci_pkg: 'network',
		service: 'network',
		reload: '[ -x /etc/init.d/network ] && /etc/init.d/network restart'
	},
	{
		id: 'wireless',
		label: 'wireless',
		path: '/etc/config/wireless',
		uci_pkg: 'wireless',
		service: 'wireless',
		reload: 'command -v wifi >/dev/null 2>&1 && wifi reload'
	},
	{
		id: 'hosts',
		label: 'hosts',
		path: '/etc/hosts',
		uci_pkg: '',
		service: 'dnsmasq',
		reload: '[ -x /etc/init.d/dnsmasq ] && /etc/init.d/dnsmasq restart'
	},
	{
		id: 'arpbind',
		label: 'arpbind',
		path: '/etc/config/arpbind',
		uci_pkg: 'arpbind',
		service: 'arpbind',
		reload: '[ -x /etc/init.d/arpbind ] && /etc/init.d/arpbind restart'
	},
	{
		id: 'firewall',
		label: 'firewall',
		path: '/etc/config/firewall',
		uci_pkg: 'firewall',
		service: 'firewall',
		reload: '[ -x /etc/init.d/firewall ] && /etc/init.d/firewall restart'
	},
	{
		id: 'mwan3',
		label: 'mwan3',
		path: '/etc/config/mwan3',
		uci_pkg: 'mwan3',
		service: 'mwan3',
		reload: '[ -x /etc/init.d/mwan3 ] && /etc/init.d/mwan3 restart'
	},
	{
		id: 'dhcp',
		label: 'DHCP',
		path: '/etc/config/dhcp',
		uci_pkg: 'dhcp',
		service: 'dnsmasq / network',
		reload: '[ -x /etc/init.d/dnsmasq ] && /etc/init.d/dnsmasq restart; [ -x /etc/init.d/odhcpd ] && /etc/init.d/odhcpd restart; [ -x /etc/init.d/network ] && /etc/init.d/network reload'
	},
	{
		id: 'ddns',
		label: 'DDNS',
		path: '/etc/config/ddns',
		uci_pkg: 'ddns',
		service: 'ddns',
		reload: '[ -x /etc/init.d/ddns ] && /etc/init.d/ddns restart'
	},
	{
		id: 'parentcontrol',
		label: 'parentcontrol',
		path: '/etc/config/parentcontrol',
		uci_pkg: 'parentcontrol',
		service: 'parentcontrol',
		reload: '[ -x /etc/init.d/parentcontrol ] && /etc/init.d/parentcontrol restart'
	},
	{
		id: 'autotimeset',
		label: 'autotimeset',
		path: '/etc/config/autotimeset',
		uci_pkg: 'autotimeset',
		service: 'autotimeset',
		reload: '[ -x /etc/init.d/autotimeset ] && /etc/init.d/autotimeset restart'
	},
	{
		id: 'wolplus',
		label: 'wolplus',
		path: '/etc/config/wolplus',
		uci_pkg: 'wolplus',
		service: 'wolplus',
		reload: '[ -x /etc/init.d/wolplus ] && /etc/init.d/wolplus restart'
	},
	{
		id: 'socat',
		label: 'socat',
		path: '/etc/config/socat',
		uci_pkg: 'socat',
		service: 'socat',
		reload: '[ -x /etc/init.d/socat ] && /etc/init.d/socat restart'
	},
	{
		id: 'nginx',
		label: 'NGINX',
		path: '/etc/config/nginx',
		uci_pkg: 'nginx',
		service: 'nginx',
		reload: '[ -x /etc/init.d/nginx ] && (/etc/init.d/nginx reload || /etc/init.d/nginx restart)'
	},
	{
		id: 'ddnsgo',
		label: 'DDNS-GO',
		path: '/etc/ddns-go/ddns-go-config.yaml',
		uci_pkg: '',
		service: 'ddns-go',
		reload: '[ -x /etc/init.d/ddns-go ] && /etc/init.d/ddns-go restart'
	},
	{
		id: 'passwall',
		label: 'PassWall',
		path: '/etc/config/passwall',
		uci_pkg: 'passwall',
		service: 'passwall',
		reload: '[ -x /etc/init.d/passwall ] && /etc/init.d/passwall restart'
	},
	{
		id: 'openclash',
		label: 'openclash',
		path: '/etc/config/openclash',
		uci_pkg: 'openclash',
		service: 'openclash',
		reload: '[ -x /etc/init.d/openclash ] && /etc/init.d/openclash restart'
	},
	{
		id: 'smartdns',
		label: 'SMARTDNS',
		path: '/etc/config/smartdns',
		uci_pkg: 'smartdns',
		service: 'smartdns',
		reload: '[ -x /etc/init.d/smartdns ] && /etc/init.d/smartdns restart'
	}
];

function has_wifi_hardware() {
	let ctx = cursor();
	let found = false;
	ctx.foreach('wireless', 'wifi-device', function() { found = true; });
	if (found)
		return true;
	let phys = lsdir('/sys/class/ieee80211') ?? [];
	return length(phys) > 0;
}

function is_advedit_available(t, wifi_ok) {
	if (!t)
		return false;
	let st = stat(t.path);
	if (!st || st.type != 'file')
		return false;
	if (t.id == 'wireless') {
		let ok = (wifi_ok != null) ? wifi_ok : has_wifi_hardware();
		if (!ok)
			return false;
	}
	return true;
}

function find_advedit_target(raw_id) {
	let id = trim(as_str(raw_id, ''));
	if (!length(id))
		return null;
	if (length(id) > 4 && substr(id, -4) == 'conf')
		id = substr(id, 0, length(id) - 4);
	if (id == 'netwrok')
		id = 'network';
	for (let t in ADVEDIT_TARGETS) {
		if (t.id == id)
			return t;
	}
	return null;
}

const advedit_methods = {
	list: {
		call: function() {
			let files = [];
			let wifi_ok = has_wifi_hardware();
			for (let t in ADVEDIT_TARGETS) {
				if (!is_advedit_available(t, wifi_ok))
					continue;
				let st = stat(t.path);
				let bak_st = stat(ADVEDIT_BAK_DIR + '/' + t.id + '.bak');
				push(files, {
					id: t.id,
					label: t.label,
					path: t.path,
					uci_pkg: t.uci_pkg,
					service: t.service,
					size: st ? (st.size ?? 0) : 0,
					mtime: st ? (st.mtime ?? 0) : 0,
					has_backup: (bak_st && bak_st.type == 'file') ? 1 : 0
				});
			}
			return { files: files };
		}
	},

	read: {
		args: { id: 'id' },
		call: function(req) {
			let t = find_advedit_target(req.args?.id);
			if (!t || !is_advedit_available(t, null))
				return { ok: false, error: 'Configuration file not found or unavailable' };
			let st = stat(t.path);
			let content = normalize_lf(readfile(t.path) ?? '');
			let bak_st = stat(ADVEDIT_BAK_DIR + '/' + t.id + '.bak');
			return {
				ok: true,
				id: t.id,
				label: t.label,
				path: t.path,
				uci_pkg: t.uci_pkg,
				service: t.service,
				content: content,
				size: st ? (st.size ?? 0) : length(content),
				mtime: st ? (st.mtime ?? 0) : 0,
				has_backup: (bak_st && bak_st.type == 'file') ? 1 : 0
			};
		}
	},

	write: {
		args: { id: 'id', content: 'content' },
		call: function(req) {
			let t = find_advedit_target(req.args?.id);
			if (!t || !is_advedit_available(t, null))
				return { ok: false, error: 'Configuration file not found or unavailable' };
			if (req.args?.content == null)
				return { ok: false, error: 'Missing content parameter' };

			let norm = normalize_lf('' + req.args.content);
			if ((t.id == 'network' || t.id == 'firewall') && !length(trim(norm)))
				return { ok: false, error: 'Refusing to write empty content to critical configuration ' + t.path };

			let orig_raw = readfile(t.path);
			let orig_norm = normalize_lf(orig_raw ?? '');
			let final_content = (length(norm) > 0 && substr(norm, -1) != '\n') ? (norm + '\n') : norm;

			if (norm == orig_norm || final_content == orig_norm) {
				let bak_st0 = stat(ADVEDIT_BAK_DIR + '/' + t.id + '.bak');
				return {
					ok: true,
					changed: false,
					id: t.id,
					path: t.path,
					service: t.service,
					has_backup: (bak_st0 && bak_st0.type == 'file') ? 1 : 0
				};
			}

			let uci_bin = find_bin('uci');
			if (length(t.uci_pkg) && uci_bin) {
				ensure_dir(ADVEDIT_UCI_TMP);
				let tmp_cfg = ADVEDIT_UCI_TMP + '/' + t.uci_pkg;
				writefile(tmp_cfg, final_content);
				let chk = exec_out(shquote(uci_bin) + ' -c ' + shquote(ADVEDIT_UCI_TMP) + ' export ' + shquote(t.uci_pkg) + ' 2>&1 >/dev/null');
				unlink(tmp_cfg);
				if (chk.code != 0) {
					let msg = trim(chk.output);
					return {
						ok: false,
						error: length(msg) ? msg : ('UCI syntax check failed for ' + t.path)
					};
				}
			}

			ensure_dir(ADVEDIT_BAK_DIR);
			if (orig_raw != null)
				writefile(ADVEDIT_BAK_DIR + '/' + t.id + '.bak', orig_raw);

			let written = writefile(t.path, final_content);
			if (written == null)
				return { ok: false, error: 'Failed to write ' + t.path };

			if (length(t.reload))
				system('(sleep 1; ' + t.reload + ') </dev/null >/dev/null 2>&1 &');

			return {
				ok: true,
				changed: true,
				id: t.id,
				path: t.path,
				service: t.service,
				size: length(final_content),
				has_backup: 1
			};
		}
	},

	restore_backup: {
		args: { id: 'id' },
		call: function(req) {
			let t = find_advedit_target(req.args?.id);
			if (!t || !is_advedit_available(t, null))
				return { ok: false, error: 'Configuration file not found or unavailable' };

			let bak_path = ADVEDIT_BAK_DIR + '/' + t.id + '.bak';
			let bak_st = stat(bak_path);
			if (!bak_st || bak_st.type != 'file')
				return { ok: false, error: 'No backup available for ' + t.path };

			let bak_raw = readfile(bak_path);
			if (bak_raw == null)
				return { ok: false, error: 'Failed to read backup file' };

			let written = writefile(t.path, bak_raw);
			if (written == null)
				return { ok: false, error: 'Failed to restore ' + t.path };

			if (length(t.reload))
				system('(sleep 1; ' + t.reload + ') </dev/null >/dev/null 2>&1 &');

			return {
				ok: true,
				id: t.id,
				path: t.path,
				service: t.service,
				content: normalize_lf(bak_raw),
				size: length(bak_raw),
				has_backup: 1
			};
		}
	}
};

// ============================================================================
// 4. luci.quickactions-syscontrol (RAM Status, Safe Release, Schedule & Power)
// ============================================================================
const VALID_WEEKDAYS = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];

function is_valid_day(d) {
	for (let w in VALID_WEEKDAYS) {
		if (w == d)
			return true;
	}
	return false;
}

function lower_day(s) {
	let t = trim(as_str(s, ''));
	let map = {
		'MON': 'mon', 'Mon': 'mon', 'mon': 'mon', '1': 'mon',
		'TUE': 'tue', 'Tue': 'tue', 'tue': 'tue', '2': 'tue',
		'WED': 'wed', 'Wed': 'wed', 'wed': 'wed', '3': 'wed',
		'THU': 'thu', 'Thu': 'thu', 'thu': 'thu', '4': 'thu',
		'FRI': 'fri', 'Fri': 'fri', 'fri': 'fri', '5': 'fri',
		'SAT': 'sat', 'Sat': 'sat', 'sat': 'sat', '6': 'sat',
		'SUN': 'sun', 'Sun': 'sun', 'sun': 'sun', '0': 'sun', '7': 'sun'
	};
	return map[t] ?? '';
}

function parse_days_input(raw) {
	let tokens = [];
	if (type(raw) == 'array') {
		for (let item in raw)
			push(tokens, lower_day(as_str(item, '')));
	} else {
		let norm = replace(as_str(raw, ''), /,/g, ' ');
		for (let part in split(norm, /[[:space:]]+/))
			push(tokens, lower_day(part));
	}

	let seen = {};
	let out = [];
	for (let w in VALID_WEEKDAYS) {
		for (let tok in tokens) {
			if (tok == w && !seen[w]) {
				seen[w] = true;
				push(out, w);
			}
		}
	}
	return out;
}

function read_mem_stats() {
	let raw = readfile('/proc/meminfo') ?? '';
	let vals = {};
	for (let line in split(raw, '\n')) {
		let m = match(line, /^([A-Za-z0-9_()]+):[[:space:]]*([0-9]+)/);
		if (m && m[1] && m[2] != null)
			vals[m[1]] = as_int(m[2], 0);
	}

	let total_kb = vals['MemTotal'] ?? 0;
	let free_kb = vals['MemFree'] ?? 0;
	let buffers_kb = vals['Buffers'] ?? 0;
	let cached_kb = vals['Cached'] ?? 0;
	let srec_kb = vals['SReclaimable'] ?? 0;
	let shmem_kb = vals['Shmem'] ?? 0;
	let buff_cache_kb = buffers_kb + cached_kb + srec_kb;
	let avail_kb = vals['MemAvailable'] ?? 0;
	if (avail_kb <= 0)
		avail_kb = free_kb + buff_cache_kb;

	let used_kb = total_kb - free_kb - buff_cache_kb;
	if (used_kb < 0)
		used_kb = 0;

	let swap_total_kb = vals['SwapTotal'] ?? 0;
	let swap_free_kb = vals['SwapFree'] ?? 0;
	let swap_used_kb = swap_total_kb - swap_free_kb;
	if (swap_used_kb < 0)
		swap_used_kb = 0;

	let has_zram = 0;
	let has_disk_swap = 0;
	let swaps_txt = readfile('/proc/swaps') ?? '';
	let idx = 0;
	for (let sline in split(swaps_txt, '\n')) {
		idx++;
		if (idx == 1)
			continue;
		let st = trim(sline);
		if (!length(st))
			continue;
		if (index(st, 'zram') >= 0)
			has_zram = 1;
		else
			has_disk_swap = 1;
	}

	return {
		total_kb: total_kb,
		used_kb: used_kb,
		free_kb: free_kb,
		shared_kb: shmem_kb,
		buffers_kb: buffers_kb,
		cached_kb: cached_kb + srec_kb,
		buff_cache_kb: buff_cache_kb,
		avail_kb: avail_kb,
		swap_total_kb: swap_total_kb,
		swap_used_kb: swap_used_kb,
		swap_free_kb: swap_free_kb,
		has_zram: has_zram,
		has_disk_swap: has_disk_swap
	};
}

function read_syscontrol_schedule() {
	let ctx = cursor();
	let enabled = as_str(ctx.get('quickactions', 'syscontrol', 'enabled'), '0');
	let time_val = as_str(ctx.get('quickactions', 'syscontrol', 'time'), '03:00');
	if (!match(time_val, /^([01][0-9]|2[0-3]):[0-5][0-9]$/))
		time_val = '03:00';

	let mode = as_str(ctx.get('quickactions', 'syscontrol', 'mode'), '3');
	if (mode != '1' && mode != '2' && mode != '3')
		mode = '3';

	let compact = (as_str(ctx.get('quickactions', 'syscontrol', 'compact'), '1') == '0') ? '0' : '1';
	let min_avail = as_int(ctx.get('quickactions', 'syscontrol', 'min_avail_pct'), 0);
	if (min_avail < 0 || min_avail > 90)
		min_avail = 0;

	let raw_days = ctx.get('quickactions', 'syscontrol', 'days');
	let days = (raw_days != null) ? parse_days_input(raw_days) : slice(VALID_WEEKDAYS, 0);
	if (!length(days))
		days = slice(VALID_WEEKDAYS, 0);

	let cron_line = '';
	let cron_txt = readfile(CRON_FILE) ?? '';
	for (let line in split(cron_txt, '\n')) {
		if (index(line, 'quickactions-ram-release') >= 0) {
			cron_line = trim(line);
			break;
		}
	}

	return {
		enabled: (enabled == '1') ? 1 : 0,
		time: time_val,
		days: days,
		mode: mode,
		compact: (compact == '1') ? 1 : 0,
		min_avail_pct: min_avail,
		cron_active: length(cron_line) ? 1 : 0,
		cron_line: cron_line
	};
}

function read_sys_overview() {
	let up_raw = trim(readfile('/proc/uptime') ?? '');
	let up_parts = split(up_raw, /[[:space:]]+/);
	let uptime_sec = length(up_parts) ? as_int(split(up_parts[0], '.')[0], 0) : 0;

	let la_raw = trim(readfile('/proc/loadavg') ?? '');
	let la_parts = split(la_raw, /[[:space:]]+/);
	let loadavg = (length(la_parts) >= 3)
		? (la_parts[0] + ' / ' + la_parts[1] + ' / ' + la_parts[2])
		: '';

	let host = trim(readfile('/proc/sys/kernel/hostname') ?? 'OpenWrt');
	return {
		uptime_sec: uptime_sec,
		loadavg: loadavg,
		hostname: length(host) ? host : 'OpenWrt'
	};
}

const syscontrol_methods = {
	status: {
		call: function() {
			let log_raw = readfile(RAM_RELEASE_LOG) ?? '';
			return {
				system: read_sys_overview(),
				memory: read_mem_stats(),
				schedule: read_syscontrol_schedule(),
				log: tail_lines(log_raw, 200)
			};
		}
	},

	create_backup: {
		call: function() {
			let tmp_tar = '/tmp/.qa_sysbackup_' + time() + '.tar.gz';
			let host = replace(trim(readfile('/proc/sys/kernel/hostname') ?? 'OpenWrt'), /[^A-Za-z0-9_.-]/g, '_');
			if (!length(host)) host = 'OpenWrt';
			let stamp = trim(exec_out('date +%Y-%m-%d_%H%M%S 2>/dev/null').output) || ('' + time());
			let gen = exec_out('/sbin/sysupgrade -b ' + shquote(tmp_tar) + ' 2>&1');
			if (gen.code != 0 || !stat(tmp_tar)) {
				if (stat(tmp_tar)) unlink(tmp_tar);
				return { ok: false, error: trim(gen.output) || 'sysupgrade -b failed' };
			}
			let b64 = exec_out('base64 ' + shquote(tmp_tar) + ' 2>/dev/null');
			unlink(tmp_tar);
			if (b64.code != 0 || !length(trim(b64.output)))
				return { ok: false, error: 'Failed to encode backup archive' };
			return {
				ok: true,
				filename: sprintf('backup-%s-%s.tar.gz', host, stamp),
				data_b64: replace(b64.output, /[[:space:]]+/g, '')
			};
		}
	},

	release_ram: {
		args: { mode: '3', compact: '1', swap: '0' },
		call: function(req) {
			let mode = as_str(req.args?.mode, '3');
			if (mode != '1' && mode != '2' && mode != '3')
				mode = '3';
			let compact = (as_str(req.args?.compact, '1') == '0') ? '0' : '1';
			let do_swap = (as_str(req.args?.swap, '0') == '1') ? '1' : '0';

			let before = read_mem_stats();
			let cmd = sprintf('/usr/bin/quickactions-ram-release release %s compact=%s swap=%s 2>/dev/null',
				shquote(mode), shquote(compact), shquote(do_swap));
			exec_out(cmd);
			let after = read_mem_stats();
			let log_raw = readfile(RAM_RELEASE_LOG) ?? '';

			return {
				ok: true,
				before: before,
				after: after,
				freed_avail_kb: after.avail_kb - before.avail_kb,
				freed_cache_kb: before.buff_cache_kb - after.buff_cache_kb,
				log: tail_lines(log_raw, 200)
			};
		}
	},

	save_schedule: {
		args: {
			enabled: '0',
			time: '03:00',
			days: 'days',
			mode: '3',
			compact: '1',
			min_avail_pct: '0'
		},
		call: function(req) {
			let enabled = (as_str(req.args?.enabled, '0') == '1') ? '1' : '0';
			let time_val = trim(as_str(req.args?.time, '03:00'));
			if (!match(time_val, /^([01][0-9]|2[0-3]):[0-5][0-9]$/))
				return { ok: false, error: 'Invalid time format (expected HH:MM)' };

			let days = parse_days_input(req.args?.days);
			if (enabled == '1' && !length(days))
				return { ok: false, error: 'Please select at least one day of the week' };
			if (!length(days))
				days = slice(VALID_WEEKDAYS, 0);

			let mode = as_str(req.args?.mode, '3');
			if (mode != '1' && mode != '2' && mode != '3')
				mode = '3';
			let compact = (as_str(req.args?.compact, '1') == '0') ? '0' : '1';
			let min_avail = as_int(req.args?.min_avail_pct, 0);
			if (min_avail < 0 || min_avail > 90)
				min_avail = 0;

			let ctx = cursor();
			ctx.load('quickactions');
			ctx.set('quickactions', 'syscontrol', 'syscontrol');
			ctx.set('quickactions', 'syscontrol', 'enabled', enabled);
			ctx.set('quickactions', 'syscontrol', 'time', time_val);
			ctx.set('quickactions', 'syscontrol', 'days', days);
			ctx.set('quickactions', 'syscontrol', 'mode', mode);
			ctx.set('quickactions', 'syscontrol', 'compact', compact);
			ctx.set('quickactions', 'syscontrol', 'min_avail_pct', '' + min_avail);
			ctx.commit('quickactions');

			system(['/usr/bin/quickactions-ram-release', 'sync-cron']);

			let log_raw = readfile(RAM_RELEASE_LOG) ?? '';
			return {
				ok: true,
				schedule: read_syscontrol_schedule(),
				log: tail_lines(log_raw, 200)
			};
		}
	},

	clear_log: {
		call: function() {
			if (stat(RAM_RELEASE_LOG))
				writefile(RAM_RELEASE_LOG, '');
			return { ok: true, log: '' };
		}
	},

	reboot: {
		args: { force: '0' },
		call: function(req) {
			let is_force = (as_str(req.args?.force, '0') == '1');
			if (is_force)
				system('(sync; sleep 1; /sbin/reboot -f) </dev/null >/dev/null 2>&1 &');
			else
				system('(sync; sleep 1; /sbin/reboot) </dev/null >/dev/null 2>&1 &');
			return { ok: true, force: is_force ? 1 : 0 };
		}
	},

	poweroff: {
		call: function() {
			system('(sync; sleep 1; /sbin/poweroff) </dev/null >/dev/null 2>&1 &');
			return { ok: true };
		}
	}
};

return {
	'luci.quickactions-taskplan': taskplan_methods,
	'luci.quickactions-scripts': scripts_methods,
	'luci.quickactions-advedit': advedit_methods,
	'luci.quickactions-syscontrol': syscontrol_methods
};
