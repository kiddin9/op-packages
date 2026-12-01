'use strict';

import { readfile, writefile, stat, lsdir, mkdir, unlink, chmod, popen, access } from 'fs';
import { cursor } from 'uci';

const SCRIPTS_DIR = '/etc/quickactions/scripts';
const TASKPLAN_LOG = '/etc/quickactions-taskplan/taskplan.log';
const CRON_FILE = '/etc/crontabs/root';
const VLAN_DIR = '/etc/quickactions/vlan';
const VLAN_TPL_DIR = '/etc/quickactions/vlan/templates';
const VLAN_GEN_DIR = '/etc/quickactions/vlan/generated';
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

function format_ts() {
	let t = localtime();
	if (!t)
		return '' + time();
	return sprintf('%04d%02d%02d-%02d%02d%02d',
		t.year, t.mon, t.mday, t.hour, t.min, t.sec);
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
			let scheduled = 0, startup = 0, cron_tasks = 0;

			ctx.foreach('taskplan', 'stime', function() { scheduled++; });
			ctx.foreach('taskplan', 'ltime', function() { startup++; });

			let cron_txt = readfile(CRON_FILE) ?? '';
			for (let line in split(cron_txt, '\n')) {
				if (index(line, 'quickactions-taskplanhandler') >= 0)
					cron_tasks++;
			}

			let log_raw = readfile(TASKPLAN_LOG) ?? '';
			return {
				running: (cron_tasks > 0) ? 1 : 0,
				cron_tasks: cron_tasks,
				scheduled_tasks: scheduled,
				startup_tasks: startup,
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
					schedule: sprintf('%s %s %s %s',
						as_str(s.minute, '0'),
						as_str(s.hour, '*'),
						as_str(s.week, '*'),
						as_str(s.month, '*'))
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
	}
};

// ============================================================================
// 2. luci.quickactions-failover
// ============================================================================
const failover_methods = {
	status: {
		call: function() {
			let ctx = cursor();
			let en = ctx.get('quickactions', 'failover', 'enabled');
			let en_int = (en == null || en == '') ? 0 : as_int(en, 0);
			let on_backup = stat('/tmp/quickactions_wan_down.lock') ? 1 : 0;

			let last_log = '';
			if (find_bin('logread')) {
				let res = exec_out('logread 2>/dev/null');
				for (let line in split(res.output, '\n')) {
					if (index(line, 'quickactions-failover') >= 0 || index(line, 'quickactions-hotplug') >= 0)
						last_log = line;
				}
			}

			return {
				enabled: en_int,
				on_backup: on_backup,
				primary: as_str(ctx.get('quickactions', 'failover', 'primary'), 'wan'),
				backups: as_str(ctx.get('quickactions', 'failover', 'backups'), ''),
				check_ips: as_str(ctx.get('quickactions', 'failover', 'check_ips'), '1.1.1.1 8.8.8.8'),
				interval: as_str(ctx.get('quickactions', 'failover', 'check_interval'), '60'),
				last_log: last_log
			};
		}
	},

	interfaces: {
		call: function() {
			let ctx = cursor();
			let seen = {};
			let list = [];

			ctx.foreach('network', 'interface', function(s) {
				let n = s['.name'];
				if (n && n != 'loopback' && !seen[n]) {
					seen[n] = true;
					push(list, n);
				}
			});

			let netdevs = lsdir('/sys/class/net') ?? [];
			for (let d in netdevs) {
				if (match(d, /^(pppoe-|eth|usb|wan)/) && !seen[d]) {
					seen[d] = true;
					push(list, d);
				}
			}

			sort(list);
			return { interfaces: join(' ', list) };
		}
	},

	action: {
		args: { action: 'status' },
		call: function(req) {
			let act = as_str(req.args?.action, '');
			if (act != 'on' && act != 'off' && act != 'status' && act != 'test')
				return { output: 'unknown action: [' + act + ']' };

			let res = exec_out('/usr/bin/quickactions-failover ' + shquote(act) + ' 2>&1');
			return { output: trim(res.output) };
		}
	}
};

// ============================================================================
// 3. luci.quickactions-scripts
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
			enabled: 'enabled'
		},
		call: function(req) {
			ensure_dir(SCRIPTS_DIR);
			let raw_sid = as_str(req.args?.sid, '');
			let sid = length(trim(raw_sid)) ? sanitize_id(raw_sid, '') : ('script_' + time());
			let name = trim(as_str(req.args?.name, sid)) || sid;
			let category = trim(as_str(req.args?.category, 'custom')) || 'custom';
			let content = normalize_lf(as_str(req.args?.content, ''));
			let script_args = trim(as_str(req.args?.args, ''));
			let timeout = as_str(as_int(req.args?.timeout, 60), '60');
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
			let extra_args = as_str(ctx.get('quickactions', sid, 'args'), '');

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
	},

	install_preset: {
		args: { preset: 'preset' },
		call: function() {
			ensure_dir(SCRIPTS_DIR);
			let sid = 'failover_lite';
			let path = SCRIPTS_DIR + '/' + sid + '.sh';
			let script_body = join('\n', [
				'#!/bin/sh',
				'# Failover-lite — MWAN3 substitute for low-RAM routers.',
				'exec /usr/bin/wan-watchdog.sh',
				''
			]);
			writefile(path, script_body);
			chmod(path, 0o755);

			let ctx = cursor();
			ctx.load('quickactions');
			ctx.set('quickactions', sid, 'script');
			ctx.set('quickactions', sid, 'name', 'Failover-lite');
			ctx.set('quickactions', sid, 'category', 'failover');
			ctx.set('quickactions', sid, 'path', path);
			ctx.set('quickactions', sid, 'enabled', '0');
			ctx.set('quickactions', sid, 'timeout', '30');
			ctx.set('quickactions', sid, 'description', 'MWAN3 substitute: ping test + conntrack flush');
			ctx.commit('quickactions');

			return { sid: sid, path: path, ok: true };
		}
	}
};

// ============================================================================
// 4. luci.quickactions-vlan (Pure ucode — Zero python3 Dependency!)
// ============================================================================
function parse_plan(raw) {
	if (!raw)
		return null;
	if (type(raw) == 'object')
		return raw;
	let parsed = null;
	try {
		parsed = json(as_str(raw, ''));
	} catch (e) {
		parsed = null;
	}
	return (type(parsed) == 'object') ? parsed : null;
}

function prune_dir_files(dir, suffix, keep_count) {
	let entries = lsdir(dir) ?? [];
	let matched = [];
	for (let f in entries) {
		if (length(suffix)) {
			if (substr(f, -length(suffix)) != suffix)
				continue;
		} else {
			if (substr(f, -5) == '.note')
				continue;
			if (index(f, 'network.bak.') != 0)
				continue;
		}
		let full = dir + '/' + f;
		let st = stat(full);
		if (st && st.type == 'file')
			push(matched, { name: f, path: full, mtime: st.mtime ?? 0 });
	}
	sort(matched, function(a, b) {
		return (b.mtime - a.mtime);
	});
	for (let i = keep_count; i < length(matched); i++) {
		unlink(matched[i].path);
		unlink(matched[i].path + '.note');
		if (length(suffix) && substr(matched[i].path, -4) == '.txt')
			unlink(substr(matched[i].path, 0, length(matched[i].path) - 4) + '.target');
	}
}

const vlan_methods = {
	detect: {
		call: function() {
			let ctx = cursor();
			let mode = 'none';
			let bridges = [];
			let bridge_vlans = [];
			let interfaces = [];
			let dhcp_list = [];
			let zones = [];
			let wifi = [];
			let easymesh = [];

			ctx.foreach('network', 'device', function(s) {
				if (s.type == 'bridge') {
					mode = 'dsa';
					push(bridges, {
						sid: s['.name'],
						name: as_str(s.name, s['.name']),
						vlan_filtering: as_str(s.vlan_filtering, '0')
					});
				}
			});

			ctx.foreach('network', 'switch', function() {
				if (mode == 'none')
					mode = 'swconfig';
			});

			ctx.foreach('network', 'bridge-vlan', function(s) {
				push(bridge_vlans, {
					sid: s['.name'],
					device: as_str(s.device, ''),
					vlan: as_str(s.vlan, ''),
					ports: as_str(s.ports, '')
				});
			});

			ctx.foreach('network', 'interface', function(s) {
				push(interfaces, {
					sid: s['.name'],
					device: as_str(s.device, as_str(s.ifname, '')),
					proto: as_str(s.proto, ''),
					ipaddr: as_str(s.ipaddr, ''),
					netmask: as_str(s.netmask, '')
				});
			});

			ctx.foreach('dhcp', 'dhcp', function(s) {
				push(dhcp_list, {
					sid: s['.name'],
					interface: as_str(s.interface, s['.name']),
					start: as_str(s.start, ''),
					limit: as_str(s.limit, '')
				});
			});

			ctx.foreach('firewall', 'zone', function(s) {
				if (!s.name)
					return;
				push(zones, {
					name: as_str(s.name, ''),
					network: as_str(s.network, ''),
					input: as_str(s.input, ''),
					output: as_str(s.output, ''),
					forward: as_str(s.forward, '')
				});
			});

			ctx.foreach('wireless', 'wifi-iface', function(s) {
				push(wifi, {
					sid: s['.name'],
					device: as_str(s.device, ''),
					mode: as_str(s.mode, 'ap'),
					ssid: as_str(s.ssid, ''),
					network: as_str(s.network, '')
				});
			});

			let sys_nets = lsdir('/sys/class/net') ?? [];
			for (let n in sys_nets) {
				if (index(n, 'bat0.') == 0)
					push(easymesh, n);
			}

			let mem_mb = '0';
			let meminfo = readfile('/proc/meminfo') ?? '';
			let mm = match(meminfo, /MemTotal:[[:space:]]*([0-9]+)/);
			if (mm && mm[1])
				mem_mb = '' + int(int(mm[1]) / 1024);

			let ver_str = trim(readfile('/proc/sys/kernel/osrelease') ?? '');
			let host_str = trim(readfile('/proc/sys/kernel/hostname') ?? '');

			return {
				mode: mode,
				bridges: bridges,
				bridge_vlans: bridge_vlans,
				interfaces: interfaces,
				dhcp: dhcp_list,
				zones: zones,
				wifi: wifi,
				easymesh: easymesh,
				kernel: ver_str,
				mem_mb: mem_mb,
				hostname: host_str
			};
		}
	},

	kernel_ifaces: {
		call: function() {
			let ifaces = [];
			let names = lsdir('/sys/class/net') ?? [];
			sort(names);
			for (let n in names) {
				if (match(n, /^(lo|sit|ip6tnl|gre|gretap|erspan|ifb|veth)/))
					continue;
				let state = trim(readfile('/sys/class/net/' + n + '/operstate') ?? '');
				push(ifaces, {
					name: n,
					up: (state == 'up') ? 1 : 0
				});
			}
			return { ifaces: ifaces };
		}
	},

	preview: {
		args: { plan: 'plan' },
		call: function(req) {
			let plan = parse_plan(req.args?.plan);
			if (!plan)
				return { error: 'invalid plan JSON' };

			let lines = [];
			let vlans = (type(plan.vlans) == 'array') ? plan.vlans : [];
			for (let v in vlans) {
				push(lines, sprintf('network.%s=bridge-vlan device=%s vlan=%s',
					as_str(v.sid, 'vlan'), as_str(v.bridge, ''), as_str(v.vlan, '')));
			}
			let ifs = (type(plan.interfaces) == 'array') ? plan.interfaces : [];
			for (let i in ifs) {
				push(lines, sprintf('network.%s=interface device=%s proto=%s ip=%s',
					as_str(i.name, ''), as_str(i.device, ''), as_str(i.proto, ''), as_str(i.ipaddr, '')));
			}
			return { diff: join('\n', lines) };
		}
	},

	apply: {
		args: { plan: 'plan', safe: 'safe' },
		call: function(req) {
			ensure_dir(VLAN_DIR);
			let plan = parse_plan(req.args?.plan);
			if (!plan)
				return { error: 'Invalid VLAN plan JSON' };

			let safe = (as_str(req.args?.safe, '0') == '1');
			let ts = format_ts();
			let snap_path = VLAN_DIR + '/network.bak.' + ts;
			let net_orig = readfile('/etc/config/network');
			if (net_orig != null) {
				writefile(snap_path, net_orig);
				writefile(snap_path + '.note', 'auto before apply\n');
				prune_dir_files(VLAN_DIR, '', 20);
			}
			writefile(VLAN_DIR + '/last-plan.json', sprintf('%J\n', plan));

			let ctx = cursor();
			ctx.load('network');
			ctx.load('dhcp');
			ctx.load('firewall');
			ctx.load('wireless');

			let vlans = (type(plan.vlans) == 'array') ? plan.vlans : [];
			for (let v in vlans) {
				let bridge = sanitize_id(v.bridge, 'br-lan');
				let vid = as_str(v.vlan, '');
				if (!length(vid))
					continue;

				// Ensure parent bridge exists and has vlan_filtering enabled
				let bridge_sid = null;
				ctx.foreach('network', 'device', function(s) {
					if (s.name == bridge || s['.name'] == bridge)
						bridge_sid = s['.name'];
				});
				if (!bridge_sid) {
					bridge_sid = sanitize_id('dev_' + bridge, 'dev_br_vlan');
					ctx.set('network', bridge_sid, 'device');
					ctx.set('network', bridge_sid, 'name', bridge);
					ctx.set('network', bridge_sid, 'type', 'bridge');
				}
				ctx.set('network', bridge_sid, 'vlan_filtering', '1');

				let vsid = sanitize_id(v.sid, 'vlan_' + replace(bridge, /[^A-Za-z0-9_]/g, '_') + '_' + vid);
				ctx.set('network', vsid, 'bridge-vlan');
				ctx.set('network', vsid, 'device', bridge);
				ctx.set('network', vsid, 'vlan', vid);

				let ports = [];
				if (type(v.tagged) == 'array') {
					for (let p in v.tagged) {
						if (length(as_str(p, '')))
							push(ports, as_str(p, '') + ':t');
					}
				}
				if (type(v.untagged) == 'array') {
					for (let p in v.untagged) {
						if (length(as_str(p, '')))
							push(ports, as_str(p, '') + ':u*');
					}
				}
				if (length(ports))
					ctx.set('network', vsid, 'ports', ports);
				else
					ctx.delete('network', vsid, 'ports');
			}

			let ifs = (type(plan.interfaces) == 'array') ? plan.interfaces : [];
			for (let i in ifs) {
				let n = sanitize_id(i.name, '');
				if (!length(n))
					continue;
				ctx.set('network', n, 'interface');
				ctx.set('network', n, 'device', as_str(i.device, ''));
				let proto = as_str(i.proto, 'static');
				ctx.set('network', n, 'proto', proto);
				if (proto == 'static') {
					if (length(as_str(i.ipaddr, '')))
						ctx.set('network', n, 'ipaddr', as_str(i.ipaddr, ''));
					if (length(as_str(i.netmask, '')))
						ctx.set('network', n, 'netmask', as_str(i.netmask, ''));
				}
			}

			let dhcps = (type(plan.dhcp) == 'array') ? plan.dhcp : [];
			for (let d in dhcps) {
				let n = sanitize_id(d.name, '');
				if (!length(n))
					continue;
				ctx.set('dhcp', n, 'dhcp');
				ctx.set('dhcp', n, 'interface', as_str(d.interface, n));
				ctx.set('dhcp', n, 'start', as_str(d.start, '100'));
				ctx.set('dhcp', n, 'limit', as_str(d.limit, '150'));
				ctx.set('dhcp', n, 'leasetime', as_str(d.leasetime, '12h'));
			}

			let plan_zones = (type(plan.zones) == 'array') ? plan.zones : [];
			for (let z in plan_zones) {
				let zname = sanitize_id(z.name, '');
				if (!length(zname))
					continue;

				let zsid = null;
				ctx.foreach('firewall', 'zone', function(s) {
					if (s.name == zname || s['.name'] == zname)
						zsid = s['.name'];
				});
				if (!zsid) {
					zsid = zname;
					ctx.set('firewall', zsid, 'zone');
				}
				ctx.set('firewall', zsid, 'name', zname);
				if (type(z.network) == 'array' && length(z.network))
					ctx.set('firewall', zsid, 'network', z.network);
				ctx.set('firewall', zsid, 'input', as_str(z.input, 'REJECT'));
				ctx.set('firewall', zsid, 'output', as_str(z.output, 'ACCEPT'));
				ctx.set('firewall', zsid, 'forward', as_str(z.forward, 'REJECT'));
				if (as_str(z.masq, '0') == '1')
					ctx.set('firewall', zsid, 'masq', '1');

				let dest = as_str(z.forward_to, '');
				if (length(dest)) {
					let has_fwd = false;
					ctx.foreach('firewall', 'forwarding', function(f) {
						if (f.src == zname && f.dest == dest)
							has_fwd = true;
					});
					if (!has_fwd) {
						let fsid = sanitize_id('fwd_' + zname + '_' + dest, '');
						ctx.set('firewall', fsid, 'forwarding');
						ctx.set('firewall', fsid, 'src', zname);
						ctx.set('firewall', fsid, 'dest', dest);
					}
				}
			}

			let attach_wifi = (type(plan.attach_wifi) == 'array') ? plan.attach_wifi : [];
			for (let w in attach_wifi) {
				let wsid = as_str(w.sid, '');
				let wnet = as_str(w.network, '');
				if (length(wsid) && length(wnet) && ctx.get('wireless', wsid))
					ctx.set('wireless', wsid, 'network', wnet);
			}

			ctx.commit('network');
			ctx.commit('dhcp');
			ctx.commit('firewall');
			if (length(attach_wifi))
				ctx.commit('wireless');

			if (safe && stat(snap_path)) {
				let deadline = time() + 90;
				let pfile = VLAN_DIR + '/pending_rollback';
				writefile(pfile, '' + deadline);
				let rb_cmd = sprintf(
					'(sleep 90; if [ -f %s ] && [ "$(cat %s 2>/dev/null)" = "%d" ]; then cp %s /etc/config/network && uci commit network && /etc/init.d/network reload; rm -f %s; fi) </dev/null >/dev/null 2>&1 &',
					shquote(pfile), shquote(pfile), deadline, shquote(snap_path), shquote(pfile)
				);
				system(rb_cmd);
			}

			system('(/etc/init.d/network reload; /etc/init.d/firewall reload; /etc/init.d/dnsmasq reload) </dev/null >/dev/null 2>&1 &');

			let res = { ok: true, snapshot: snap_path };
			if (safe)
				res.rollback_in = 90;
			return res;
		}
	},

	snapshot: {
		args: { note: 'note' },
		call: function(req) {
			ensure_dir(VLAN_DIR);
			let note = trim(as_str(req.args?.note, 'manual')) || 'manual';
			let ts = format_ts();
			let path = VLAN_DIR + '/network.bak.' + ts;
			let content = readfile('/etc/config/network');
			if (content == null)
				return { error: 'Failed to read /etc/config/network' };
			writefile(path, content);
			writefile(path + '.note', note + '\n');
			prune_dir_files(VLAN_DIR, '', 20);
			return { path: path, ts: ts };
		}
	},

	list_snapshots: {
		call: function() {
			ensure_dir(VLAN_DIR);
			let entries = lsdir(VLAN_DIR) ?? [];
			let snaps = [];
			for (let f in entries) {
				if (index(f, 'network.bak.') != 0 || substr(f, -5) == '.note')
					continue;
				let full = VLAN_DIR + '/' + f;
				let st = stat(full);
				if (!st || st.type != 'file')
					continue;
				let note = trim(readfile(full + '.note') ?? '');
				push(snaps, {
					path: full,
					size: '' + (st.size ?? 0),
					note: note,
					mtime: st.mtime ?? 0
				});
			}
			sort(snaps, function(a, b) { return b.mtime - a.mtime; });
			let pending = trim(readfile(VLAN_DIR + '/pending_rollback') ?? '');
			return { snapshots: snaps, pending: pending };
		}
	},

	restore: {
		args: { path: 'path' },
		call: function(req) {
			let p = as_str(req.args?.path, '');
			if (index(p, VLAN_DIR + '/network.bak.') != 0 || index(p, '..') >= 0 || !stat(p))
				return { error: 'bad snapshot path' };
			let content = readfile(p);
			if (content == null)
				return { error: 'read failed' };
			writefile('/etc/config/network', content);
			unlink(VLAN_DIR + '/pending_rollback');
			system('(/sbin/uci commit network; /etc/init.d/network reload) </dev/null >/dev/null 2>&1 &');
			return { ok: true };
		}
	},

	confirm: {
		call: function() {
			unlink(VLAN_DIR + '/pending_rollback');
			return { ok: true };
		}
	},

	generate_cli: {
		args: { plan: 'plan', target: 'target' },
		call: function(req) {
			let plan = parse_plan(req.args?.plan);
			if (!plan)
				return { error: 'Invalid plan JSON' };
			let target = as_str(req.args?.target, 'generic');
			let vlans = (type(plan.vlans) == 'array') ? plan.vlans : [];
			let out = [];

			if (target == 'mikrotik') {
				let bridge = (length(vlans) && vlans[0].bridge) ? as_str(vlans[0].bridge, 'bridge1') : 'bridge1';
				let pvid = {};
				for (let v in vlans) {
					if (type(v.untagged) == 'array') {
						for (let p in v.untagged)
							pvid[p] = as_str(v.vlan, '');
					}
				}
				push(out, '/interface bridge');
				push(out, sprintf('add name=%s vlan-filtering=yes', bridge));
				push(out, '/interface bridge port');
				for (let p, vid in pvid)
					push(out, sprintf('add bridge=%s interface=%s pvid=%s', bridge, p, vid));
				push(out, '/interface bridge vlan');
				for (let v in vlans) {
					let t = (type(v.tagged) == 'array') ? join(',', v.tagged) : '';
					let u = (type(v.untagged) == 'array') ? join(',', v.untagged) : '';
					let parts = ['bridge=' + bridge, 'vlan-ids=' + as_str(v.vlan, '')];
					if (length(t)) push(parts, 'tagged=' + t);
					if (length(u)) push(parts, 'untagged=' + u);
					push(out, 'add ' + join(' ', parts));
				}
			} else if (target == 'cisco') {
				let trunks = {};
				for (let v in vlans) {
					let vid = as_str(v.vlan, '');
					push(out, 'vlan ' + vid);
					push(out, ' name VLAN_' + vid);
					if (type(v.tagged) == 'array') {
						for (let p in v.tagged) {
							if (!trunks[p]) trunks[p] = [];
							push(trunks[p], vid);
						}
					}
				}
				push(out, '!');
				let trunk_ports = keys(trunks);
				sort(trunk_ports);
				for (let p in trunk_ports) {
					push(out, 'interface ' + p);
					push(out, ' switchport trunk encapsulation dot1q');
					push(out, ' switchport mode trunk');
					push(out, ' switchport trunk allowed vlan ' + join(',', trunks[p]));
					push(out, '!');
				}
				for (let v in vlans) {
					if (type(v.untagged) == 'array') {
						for (let p in v.untagged) {
							push(out, 'interface ' + p);
							push(out, ' switchport mode access');
							push(out, ' switchport access vlan ' + as_str(v.vlan, ''));
							push(out, '!');
						}
					}
				}
			} else if (target == 'edgeos') {
				for (let v in vlans) {
					let vid = as_str(v.vlan, '');
					if (type(v.tagged) == 'array') {
						for (let p in v.tagged)
							push(out, sprintf('set interfaces ethernet %s vif %s description VLAN_%s', p, vid, vid));
					}
					if (type(v.untagged) == 'array') {
						for (let p in v.untagged) {
							push(out, sprintf('set interfaces ethernet %s description VLAN_%s', p, vid));
							push(out, sprintf('set interfaces ethernet %s pvid %s', p, vid));
						}
					}
				}
			} else if (target == 'openwrt-dsa') {
				for (let v in vlans) {
					let vid = as_str(v.vlan, '');
					let br = as_str(v.bridge, 'br-lan');
					let sid = sanitize_id(v.sid, 'vlan' + vid);
					push(out, sprintf("uci set network.%s=bridge-vlan", sid));
					push(out, sprintf("uci set network.%s.device='%s'", sid, br));
					push(out, sprintf("uci set network.%s.vlan='%s'", sid, vid));
					if (type(v.tagged) == 'array') {
						for (let p in v.tagged)
							push(out, sprintf("uci add_list network.%s.ports='%s:t'", sid, p));
					}
					if (type(v.untagged) == 'array') {
						for (let p in v.untagged)
							push(out, sprintf("uci add_list network.%s.ports='%s:u*'", sid, p));
					}
				}
				push(out, 'uci commit network && /etc/init.d/network reload');
			} else {
				push(out, 'VLAN  Ports (T=tagged, U=untagged)');
				for (let v in vlans) {
					let plist = [];
					if (type(v.tagged) == 'array') {
						for (let p in v.tagged) push(plist, p + ' T');
					}
					if (type(v.untagged) == 'array') {
						for (let p in v.untagged) push(plist, p + ' U');
					}
					push(out, sprintf('%-5s %s', as_str(v.vlan, ''), join(', ', plist)));
				}
			}

			let cli_txt = join('\n', out);
			ensure_dir(VLAN_GEN_DIR);
			let gen_name = 'vlan-' + target + '-' + format_ts();
			writefile(VLAN_GEN_DIR + '/' + gen_name + '.txt', cli_txt + '\n');
			writefile(VLAN_GEN_DIR + '/' + gen_name + '.target', target);
			prune_dir_files(VLAN_GEN_DIR, '.txt', 50);

			return { cli: cli_txt, target: target };
		}
	},

	save_template: {
		args: { name: 'name', target: 'target', plan: 'plan', notes: 'notes' },
		call: function(req) {
			ensure_dir(VLAN_TPL_DIR);
			let raw_name = trim(as_str(req.args?.name, ''));
			if (!length(raw_name))
				return { error: 'name required' };
			let fname = sanitize_id(raw_name, 'tpl_' + time());
			let plan_str = as_str(req.args?.plan, '{}');
			let meta_obj = {
				target: as_str(req.args?.target, 'openwrt-dsa'),
				notes: as_str(req.args?.notes, '')
			};
			writefile(VLAN_TPL_DIR + '/' + fname + '.json', plan_str + '\n');
			writefile(VLAN_TPL_DIR + '/' + fname + '.meta', sprintf('%J\n', meta_obj));
			return { name: fname };
		}
	},

	list_templates: {
		call: function() {
			ensure_dir(VLAN_TPL_DIR);
			let entries = lsdir(VLAN_TPL_DIR) ?? [];
			sort(entries);
			let templates = [];
			for (let f in entries) {
				if (substr(f, -5) != '.json')
					continue;
				let base = substr(f, 0, length(f) - 5);
				let meta = readfile(VLAN_TPL_DIR + '/' + base + '.meta') ?? '{}';
				push(templates, { name: base, meta: trim(meta) });
			}
			return { templates: templates };
		}
	},

	load_template: {
		args: { name: 'name' },
		call: function(req) {
			let fname = sanitize_id(req.args?.name, '');
			let p = VLAN_TPL_DIR + '/' + fname + '.json';
			if (!length(fname) || !stat(p))
				return { error: 'not found' };
			return {
				plan: readfile(p) ?? '{}',
				meta: readfile(VLAN_TPL_DIR + '/' + fname + '.meta') ?? '{}'
			};
		}
	},

	delete_template: {
		args: { name: 'name' },
		call: function(req) {
			let fname = sanitize_id(req.args?.name, '');
			if (length(fname)) {
				unlink(VLAN_TPL_DIR + '/' + fname + '.json');
				unlink(VLAN_TPL_DIR + '/' + fname + '.meta');
			}
			return { ok: true };
		}
	},

	save_generated: {
		args: { name: 'name', target: 'target', content: 'content' },
		call: function(req) {
			ensure_dir(VLAN_GEN_DIR);
			let fname = sanitize_id(req.args?.name, 'gen-' + time());
			writefile(VLAN_GEN_DIR + '/' + fname + '.txt', as_str(req.args?.content, '') + '\n');
			writefile(VLAN_GEN_DIR + '/' + fname + '.target', as_str(req.args?.target, 'generic'));
			prune_dir_files(VLAN_GEN_DIR, '.txt', 50);
			return { name: fname };
		}
	},

	list_generated: {
		call: function() {
			ensure_dir(VLAN_GEN_DIR);
			let entries = lsdir(VLAN_GEN_DIR) ?? [];
			sort(entries);
			let generated = [];
			for (let f in entries) {
				if (substr(f, -4) != '.txt')
					continue;
				let base = substr(f, 0, length(f) - 4);
				let tgt = trim(readfile(VLAN_GEN_DIR + '/' + base + '.target') ?? '');
				let content = readfile(VLAN_GEN_DIR + '/' + base + '.txt') ?? '';
				push(generated, { name: base, target: tgt, content: content });
			}
			return { generated: generated };
		}
	},

	delete_generated: {
		args: { name: 'name' },
		call: function(req) {
			let fname = sanitize_id(req.args?.name, '');
			if (length(fname)) {
				unlink(VLAN_GEN_DIR + '/' + fname + '.txt');
				unlink(VLAN_GEN_DIR + '/' + fname + '.target');
			}
			return { ok: true };
		}
	},

	lldp_neighbors: {
		call: function() {
			let bin = find_bin('lldpcli');
			if (!bin)
				return { error: 'lldpcli not installed' };
			let res = exec_out(shquote(bin) + ' show neighbors 2>&1');
			return { output: res.output };
		}
	},

	snmp_query: {
		args: { ip: 'ip', community: 'community' },
		call: function(req) {
			let bin = find_bin('snmpwalk');
			if (!bin)
				return { error: 'snmpwalk not installed' };
			let ip = trim(as_str(req.args?.ip, ''));
			if (!match(ip, /^[A-Za-z0-9_.:-]+$/))
				return { error: 'invalid ip' };
			let comm = trim(as_str(req.args?.community, 'public')) || 'public';
			let cmd = sprintf('%s -v2c -c %s -t 3 -r 1 %s 1.3.6.1.2.1.17.7.1.4.3.1.2 2>&1',
				shquote(bin), shquote(comm), shquote(ip));
			let res = exec_out(cmd);
			return { ip: ip, output: res.output };
		}
	},

	bridge_vlan_show: {
		call: function() {
			let bin = find_bin('bridge');
			if (!bin)
				return { output: 'bridge utility (ip-bridge) not installed' };
			let res = exec_out(shquote(bin) + ' vlan show 2>&1');
			return { output: res.output };
		}
	},

	iface_stats: {
		args: { ifaces: 'ifaces' },
		call: function(req) {
			let raw = trim(as_str(req.args?.ifaces, ''));
			let stats = [];
			for (let i in split(raw, /[[:space:]]+/)) {
				if (!length(i) || !match(i, /^[A-Za-z0-9_.:@-]+$/))
					continue;
				let base = '/sys/class/net/' + i + '/statistics';
				if (!stat(base))
					continue;
				let rx = as_int(trim(readfile(base + '/rx_bytes') ?? '0'), 0);
				let tx = as_int(trim(readfile(base + '/tx_bytes') ?? '0'), 0);
				let rx_p = as_int(trim(readfile(base + '/rx_packets') ?? '0'), 0);
				let tx_p = as_int(trim(readfile(base + '/tx_packets') ?? '0'), 0);
				push(stats, { iface: i, rx: rx, tx: tx, rx_packets: rx_p, tx_packets: tx_p });
			}
			return { stats: stats };
		}
	},

	ping_test: {
		args: { iface: 'iface', ip: 'ip' },
		call: function(req) {
			let iface = trim(as_str(req.args?.iface, ''));
			let ip = trim(as_str(req.args?.ip, ''));
			if (!length(iface) || !match(iface, /^[A-Za-z0-9_.:@-]+$/))
				return { error: 'invalid interface' };
			if (!length(ip) || !match(ip, /^[A-Za-z0-9_.:-]+$/))
				return { error: 'invalid target ip/host' };

			let cmd = sprintf('ping -I %s -c 3 -W 3 %s 2>&1', shquote(iface), shquote(ip));
			let res = exec_out(cmd);
			return { output: res.output, exit_code: res.code };
		}
	}
};

// ============================================================================
// 5. luci.quickactions-advedit (Whitelisted Direct Configuration Editor)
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
// 6. luci.quickactions-syscontrol (RAM Status, Safe Release, Schedule & Power)
// ============================================================================
const VALID_WEEKDAYS = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];

function is_valid_day(d) {
	for (let w in VALID_WEEKDAYS) {
		if (w == d)
			return true;
	}
	return false;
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

const syscontrol_methods = {
	status: {
		call: function() {
			let log_raw = readfile(RAM_RELEASE_LOG) ?? '';
			return {
				memory: read_mem_stats(),
				schedule: read_syscontrol_schedule(),
				log: tail_lines(log_raw, 200)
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
	'luci.quickactions-failover': failover_methods,
	'luci.quickactions-scripts': scripts_methods,
	'luci.quickactions-vlan': vlan_methods,
	'luci.quickactions-advedit': advedit_methods,
	'luci.quickactions-syscontrol': syscontrol_methods
};
