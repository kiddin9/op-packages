'use strict';

import { connect } from 'ubus';
import { cursor } from 'uci';
import { access, readfile, writefile, popen, unlink, mkdir } from 'fs';

const LOG_CLEAR_MARKER = '/tmp/easytier_log_clear.marker';
let check_seq = 0;

function exec(cmd) {
	let p = popen(cmd, 'r');
	if (!p) return { code: -1, stdout: [] };
	let out = [];
	while (true) {
		let line = p.read('line');
		if (line == null) break;
		push(out, rtrim(line, '\r\n'));
	}
	let code = p.close();
	return { code: code, stdout: out };
}

const _trim = trim;

function trim(s) {
	if (s == null) return '';
	return _trim('' + s);
}

function get_settings() {
	let rpc_port = '15888';
	let dev_name = 'easytier0';
	try {
		let c = cursor();
		if (c) {
			let p = trim(c.get('easytier', 'settings', 'rpc_port') || '');
			if (match(p, /^[0-9]{1,5}$/) && +p >= 1 && +p <= 65535) {
				rpc_port = p;
			}
			let d = trim(c.get('easytier', 'settings', 'dev_name') || '');
			if (d != '' && match(d, /^[a-zA-Z0-9._-]+$/)) {
				dev_name = d;
			}
		}
	} catch (e) {}
	return {
		rpc_port: rpc_port,
		dev_name: dev_name
	};
}

function cli_cmd(rpc_port, subcmd) {
	return '/usr/bin/easytier-cli -p 127.0.0.1:' + rpc_port + ' ' + subcmd + ' 2>/dev/null';
}

function get_rogue_pid(bin_name) {
	let res = exec('pidof ' + bin_name + ' 2>/dev/null');
	if (res.code == 0 && length(res.stdout) > 0) {
		let pid_str = trim(join(' ', res.stdout));
		if (pid_str != '') {
			let pids = split(pid_str, /\s+/);
			for (let i = 0; i < length(pids); i++) {
				let pid = pids[i];
				if (pid != '' && match(pid, /^[0-9]+$/))
					return +pid;
			}
		}
	}
	return null;
}

function get_all_service_states() {
	let instances = null;
	let u = connect();
	if (u) {
		let res = u.call('service', 'list', { name: 'easytier' });
		u.disconnect();
		if (res && res['easytier'] && res['easytier'].instances) {
			instances = res['easytier'].instances;
		}
	}

	function resolve_state(bin_name, inst_name) {
		let inst = instances ? instances[inst_name] : null;
		if (inst && inst.running) {
			return {
				state: 'managed',
				running: true,
				pid: inst.pid || null
			};
		}
		let rogue_pid = get_rogue_pid(bin_name);
		if (rogue_pid) {
			return {
				state: 'unmanaged',
				running: true,
				pid: rogue_pid
			};
		}
		return {
			state: 'stopped',
			running: false,
			pid: null
		};
	}

	return {
		core: resolve_state('/usr/bin/easytier-core', 'core'),
		web: resolve_state('/usr/bin/easytier-web', 'web')
	};
}

function get_route_info_map(rpc_port) {
	let route_map = {};
	if (!access('/usr/bin/easytier-cli')) return route_map;
	let r_res = exec(cli_cmd(rpc_port, '-o json route'));
	if (r_res.code == 0 && length(r_res.stdout) > 0) {
		let r_data = null;
		try {
			r_data = json(join('\n', r_res.stdout));
		} catch (e) {}
		if (r_data && length(r_data) > 0) {
			for (let i = 0; i < length(r_data); i++) {
				let item = r_data[i];
				let cidrs = trim(item.proxy_cidrs || '');
				let ip = trim(item.ipv4 || '');
				let host = trim(item.hostname || '');
				let next_hop_host = trim(item.next_hop_hostname_lat_first || item.next_hop_hostname || '');
				let next_hop_ip = trim(item.next_hop_ipv4_lat_first || item.next_hop_ipv4 || '');
				let path_len = item.path_len_lat_first != null ? item.path_len_lat_first : item.path_len;
				let path_lat = item.path_latency_lat_first != null ? item.path_latency_lat_first : item.path_latency;

				let entry = {
					proxy_cidrs: cidrs,
					next_hop_hostname: next_hop_host,
					next_hop_ipv4: next_hop_ip,
					path_len: path_len,
					path_latency: path_lat
				};

				if (ip != '') {
					route_map[ip] = entry;
					let ip_clean = split(ip, '/')[0];
					route_map[ip_clean] = entry;
				}
				if (host != '') {
					route_map[host] = entry;
				}
			}
		}
	}
	return route_map;
}

function fetch_peers(rpc_port, route_map) {
	if (!access('/usr/bin/easytier-cli')) {
		return { peers: [], raw: '' };
	}

	let rmap = route_map != null ? route_map : get_route_info_map(rpc_port);
	let json_res = exec(cli_cmd(rpc_port, '-o json peer'));
	if (json_res.code == 0 && length(json_res.stdout) > 0) {
		let j_data = null;
		try {
			j_data = json(join('\n', json_res.stdout));
		} catch (e) {}
		if (j_data && length(j_data) > 0) {
			let peers = [];
			for (let i = 0; i < length(j_data); i++) {
				let item = j_data[i];
				let p_ip = trim(item.cidr || item.ipv4 || '');
				let p_host = trim(item.hostname || '');
				let p_ip_clean = split(p_ip, '/')[0];
				let r_entry = rmap[p_ip] || rmap[p_ip_clean] || rmap[p_host] || {};
				let proxy_cidrs = r_entry.proxy_cidrs || '';
				let next_hop_hostname = r_entry.next_hop_hostname || '';
				let next_hop_ipv4 = r_entry.next_hop_ipv4 || '';
				let path_latency = r_entry.path_latency != null ? r_entry.path_latency : '';

				push(peers, {
					ipv4: p_ip,
					hostname: p_host,
					proxy_cidrs: proxy_cidrs,
					next_hop_hostname: next_hop_hostname,
					next_hop_ipv4: next_hop_ipv4,
					path_latency: path_latency,
					cost: trim(item.cost || ''),
					latency: (item.lat_ms != null && item.lat_ms != '-') ? ('' + item.lat_ms) : '-',
					loss_rate: trim(item.loss_rate || '-'),
					rx: trim(item.rx_bytes || '-'),
					tx: trim(item.tx_bytes || '-'),
					tunnel: trim(item.tunnel_proto || '-'),
					nat: trim(item.nat_type || '-'),
					version: trim(item.version || '-')
				});
			}
			return { peers: peers, raw: '' };
		}
	}

	let peer_res = exec(cli_cmd(rpc_port, 'peer'));
	let raw_output = (peer_res.code == 0) ? join('\n', peer_res.stdout) : '';
	let peers = [];
	if (peer_res.code == 0 && length(peer_res.stdout) > 0) {
		for (let i = 0; i < length(peer_res.stdout); i++) {
			let line = trim(peer_res.stdout[i]);
			if (line == '' || match(line, /ipv4|hostname|--/i) && match(line, /\|/)) continue;
			if (match(line, /^[-+─━=| ]+$/)) continue;

			let parts = split(line, '|');
			let cols = [];
			for (let idx = 0; idx < length(parts); idx++) {
				push(cols, trim(parts[idx]));
			}
			if (length(cols) > 0 && cols[0] == '') shift(cols);
			if (length(cols) > 0 && cols[length(cols) - 1] == '') pop(cols);

			if (length(cols) >= 2) {
				let peer_ip = trim(cols[0] || '');
				let peer_host = trim(cols[1] || '');
				let peer_ip_clean = split(peer_ip, '/')[0];
				let r_entry = rmap[peer_ip] || rmap[peer_ip_clean] || rmap[peer_host] || {};
				let proxy_cidrs = r_entry.proxy_cidrs || '';
				let next_hop_hostname = r_entry.next_hop_hostname || '';
				let next_hop_ipv4 = r_entry.next_hop_ipv4 || '';
				let path_latency = r_entry.path_latency != null ? r_entry.path_latency : '';

				push(peers, {
					ipv4: peer_ip,
					hostname: peer_host,
					proxy_cidrs: proxy_cidrs,
					next_hop_hostname: next_hop_hostname,
					next_hop_ipv4: next_hop_ipv4,
					path_latency: path_latency,
					cost: trim(cols[2] || ''),
					latency: trim(cols[3] || ''),
					loss_rate: trim(cols[4] || ''),
					rx: trim(cols[5] || ''),
					tx: trim(cols[6] || ''),
					tunnel: trim(cols[7] || ''),
					nat: trim(cols[8] || ''),
					version: trim(cols[9] || '')
				});
			}
		}
	}

	return { peers: peers, raw: raw_output };
}

function fetch_topology(rpc_port, route_map) {
	if (!access('/usr/bin/easytier-cli')) {
		return { nodes: [] };
	}
	let rmap = route_map != null ? route_map : get_route_info_map(rpc_port);
	let res = exec(cli_cmd(rpc_port, '-o json peer-center'));
	if (res.code == 0 && length(res.stdout) > 0) {
		let data = null;
		try {
			data = json(join('\n', res.stdout));
		} catch (e) {}
		if (data && length(data) > 0) {
			let valid_nodes = [];
			for (let i = 0; i < length(data); i++) {
				let n_ip = trim(data[i].ipv4 || '');
				let n_host = trim(data[i].hostname || '');
				if (n_host == '' || match(n_host, /^unknown$/i)) continue;
				if (n_ip == '' || n_ip == '-') continue;

				let n_ip_clean = split(n_ip, '/')[0];
				let r_entry = rmap[n_ip] || rmap[n_ip_clean] || rmap[n_host] || {};
				data[i].proxy_cidrs = r_entry.proxy_cidrs || '';
				push(valid_nodes, data[i]);
			}
			return { nodes: valid_nodes };
		}
	}
	return { nodes: [] };
}

function ipv4_to_subnet(ip_str, mask) {
	let m = +mask;
	if (m < 1 || m > 32) return '';
	let parts = split(ip_str, '.');
	if (length(parts) != 4) return '';
	let ip_int = ((+parts[0] & 255) << 24) | ((+parts[1] & 255) << 16) | ((+parts[2] & 255) << 8) | (+parts[3] & 255);
	let mask_int = (m == 32) ? 0xFFFFFFFF : ((0xFFFFFFFF << (32 - m)) & 0xFFFFFFFF);
	let net = ip_int & mask_int;
	return ((net >> 24) & 255) + '.' + ((net >> 16) & 255) + '.' + ((net >> 8) & 255) + '.' + (net & 255) + '/' + m;
}

function get_subroutes_from_ubus(dev_name) {
	let subnets = [];
	let seen = {};
	let u = connect();
	if (!u) return subnets;
	let net_data = u.call('network.interface', 'dump');
	u.disconnect();

	if (net_data && net_data.interface && length(net_data.interface) > 0) {
		for (let i = 0; i < length(net_data.interface); i++) {
			let iface = net_data.interface[i];
			if (iface.interface == 'loopback' || iface.interface == 'easytier' || iface.device == dev_name || iface.l3_device == dev_name) continue;
			if (iface['ipv4-address'] && length(iface['ipv4-address']) > 0) {
				for (let j = 0; j < length(iface['ipv4-address']); j++) {
					let addr = iface['ipv4-address'][j];
					if (addr.address && addr.mask) {
						let subnet = ipv4_to_subnet(addr.address, addr.mask);
						if (subnet != '' && !seen[subnet]) {
							seen[subnet] = true;
							push(subnets, subnet);
						}
					}
				}
			}
		}
	}
	return subnets;
}

function stop_unmanaged_pid(pid) {
	if (!pid || !match('' + pid, /^[0-9]+$/)) return;
	exec('kill -TERM ' + pid + ' 2>/dev/null; for i in 1 2; do kill -0 ' + pid + ' 2>/dev/null || break; sleep 1; done; kill -0 ' + pid + ' 2>/dev/null && kill -KILL ' + pid + ' 2>/dev/null');
}

const methods = {};

methods.get_dashboard = {
	args: { include_topology: true, include_subroutes: true },
	call: function(req) {
		let include_topology = !!(req.args && req.args.include_topology);
		let include_subroutes = !!(req.args && req.args.include_subroutes);
		let states = get_all_service_states();
		let installed = access('/usr/bin/easytier-core') ? true : false;
		let web_installed = access('/usr/bin/easytier-web') ? true : false;
		let cfg = (include_subroutes || states.core.running) ? get_settings() : null;
		let subroutes = include_subroutes ? get_subroutes_from_ubus(cfg.dev_name) : null;

		if (!states.core.running || !access('/usr/bin/easytier-cli')) {
			return {
				installed: installed,
				web_installed: web_installed,
				core: states.core,
				web: states.web,
				peers: [],
				raw: '',
				topology: include_topology ? { nodes: [] } : null,
				subroutes: subroutes
			};
		}

		let route_map = get_route_info_map(cfg.rpc_port);
		let peers_res = fetch_peers(cfg.rpc_port, route_map);
		let topo_res = include_topology ? fetch_topology(cfg.rpc_port, route_map) : null;

		return {
			installed: installed,
			web_installed: web_installed,
			core: states.core,
			web: states.web,
			peers: peers_res.peers,
			raw: peers_res.raw,
			topology: topo_res,
			subroutes: subroutes
		};
	}
};

methods.get_status = {
	call: function() {
		let states = get_all_service_states();
		return {
			installed: access('/usr/bin/easytier-core') ? true : false,
			web_installed: access('/usr/bin/easytier-web') ? true : false,
			core: states.core,
			web: states.web
		};
	}
};

methods.get_peers = {
	call: function() {
		let states = get_all_service_states();
		if (!states.core.running || !access('/usr/bin/easytier-cli')) {
			return { peers: [], raw: '' };
		}
		let cfg = get_settings();
		return fetch_peers(cfg.rpc_port, null);
	}
};

methods.get_logs = {
	call: function() {
		let logs = [];
		let res = exec('logread -e easytier 2>/dev/null | tail -n 80');
		if (res.code == 0 && length(res.stdout) > 0) {
			logs = res.stdout;
			if (access(LOG_CLEAR_MARKER)) {
				let marker = rtrim(readfile(LOG_CLEAR_MARKER) || '', '\r\n');
				if (marker != '') {
					let last_idx = -1;
					for (let i = length(logs) - 1; i >= 0; i--) {
						if (logs[i] == marker) {
							last_idx = i;
							break;
						}
					}
					if (last_idx != -1) {
						logs = slice(logs, last_idx + 1);
					}
				}
			}
			return { logs: logs };
		}
		if (access('/tmp/easytier.log')) {
			let f_res = exec('tail -n 80 /tmp/easytier.log 2>/dev/null');
			if (f_res.code == 0) logs = f_res.stdout;
		}
		return { logs: logs };
	}
};

methods.get_topology = {
	call: function() {
		let states = get_all_service_states();
		if (!states.core.running || !access('/usr/bin/easytier-cli')) {
			return { nodes: [] };
		}
		let cfg = get_settings();
		return fetch_topology(cfg.rpc_port, null);
	}
};

methods.get_subroutes = {
	call: function() {
		try {
			let cfg = get_settings();
			let dev_name = cfg.dev_name;
			let subnets = [];
			let seen = {};

			// 1. 尝试 ip -j route (支持 JSON 的 iproute2)
			let res = exec('ip -j route 2>/dev/null');
			if (res && res.code == 0 && length(res.stdout) > 0) {
				let routes_json = null;
				try {
					routes_json = json(join('', res.stdout));
				} catch (e) {}
				if (routes_json && length(routes_json) > 0) {
					for (let i = 0; i < length(routes_json); i++) {
						let r = routes_json[i];
						if (r.dst && r.dst != 'default' && r.scope == 'link' && index(r.dst, '.') != -1 && r.dev != dev_name && r.dev != 'lo') {
							if (!seen[r.dst]) {
								seen[r.dst] = true;
								push(subnets, r.dst);
							}
						}
					}
				}
			}

			// 2. 降级：标准文本格式 ip route (兼容 BusyBox)
			if (length(subnets) == 0) {
				let txt_res = exec('ip route 2>/dev/null');
				if (txt_res && txt_res.code == 0 && length(txt_res.stdout) > 0) {
					for (let i = 0; i < length(txt_res.stdout); i++) {
						let line = trim(txt_res.stdout[i]);
						if (line == '' || match(line, /^default/i)) continue;
						let m = match(line, /^([0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\/[0-9]+)\s+dev\s+([^ \t\r\n]+)/);
						if (m && m[1]) {
							let subnet = m[1];
							let dev = m[2];
							if (dev != dev_name && dev != 'lo' && !seen[subnet]) {
								seen[subnet] = true;
								push(subnets, subnet);
							}
						}
					}
				}
			}

			// 3. 终极兜底：通过原生 ubus 调用 network.interface dump 提取各接口 IPv4 直连子网
			if (length(subnets) == 0) {
				subnets = get_subroutes_from_ubus(dev_name);
			}

			return { routes: subnets };
		} catch (e) {
			return { routes: [] };
		}
	}
};

methods.clear_logs = {
	call: function() {
		let res = exec('logread -e easytier 2>/dev/null | tail -n 1');
		let last_line = (res.code == 0 && length(res.stdout) > 0) ? res.stdout[0] : '';
		writefile(LOG_CLEAR_MARKER, last_line + '\n');
		if (access('/tmp/easytier.log')) writefile('/tmp/easytier.log', '');
		if (access('/tmp/easytier-web.log')) writefile('/tmp/easytier-web.log', '');
		return { success: true };
	}
};

methods.service_action = {
	args: { action: 'action' },
	call: function(req) {
		let action = req.args?.action;
		if (action != 'start' && action != 'stop' && action != 'restart') {
			return { success: false, error: 'Invalid action' };
		}

		let states = get_all_service_states();
		if (action == 'stop' || action == 'restart') {
			if (states.core.state == 'unmanaged' && states.core.pid) {
				stop_unmanaged_pid(states.core.pid);
			}
			if (states.web.state == 'unmanaged' && states.web.pid) {
				stop_unmanaged_pid(states.web.pid);
			}
		}

		exec('/etc/init.d/easytier ' + action + ' >/dev/null 2>&1');
		return { success: true };
	}
};

function validate_toml_path(p) {
	let target = trim(p);
	if (target == '')
		target = '/etc/easytier/config.toml';
	if (!match(target, /^\/etc\/easytier\/[a-zA-Z0-9._\/-]+\.toml$/))
		return null;
	if (index(target, '..') != -1)
		return null;
	return target;
}

methods.read_config_file = {
	args: { path: '' },
	call: function(req) {
		let target = validate_toml_path(req.args?.path);
		if (!target)
			return { exists: false, content: '', error: 'Invalid path (must be a .toml file under /etc/easytier/)' };
		if (!access(target, 'r'))
			return { exists: false, content: '' };
		return { exists: true, content: readfile(target) || '' };
	}
};

methods.write_config_file = {
	args: { path: '', content: '' },
	call: function(req) {
		let target = validate_toml_path(req.args?.path);
		if (!target)
			return { success: false, error: 'Invalid path (must be a .toml file under /etc/easytier/)' };
		let content = (type(req.args?.content) === 'string') ? req.args.content : '';
		if (length(content) > 262144)
			return { success: false, error: 'Config file too large (max 256 KB)' };
		if (!access('/etc/easytier'))
			mkdir('/etc/easytier', 0o755);
		let ok = writefile(target, content);
		return { success: !!ok, error: ok ? null : 'Failed to write config file' };
	}
};

methods.check_config_file = {
	args: { content: '' },
	call: function(req) {
		if (!access('/usr/bin/easytier-core', 'x'))
			return { valid: false, output: 'easytier-core not found' };
		let content = (type(req.args?.content) === 'string') ? req.args.content : '';
		if (length(content) > 262144)
			return { valid: false, output: 'Config file too large (max 256 KB)' };
		let tmp_path = '/tmp/easytier_check_' + time() + '_' + (++check_seq) + '.toml';
		if (!writefile(tmp_path, content))
			return { valid: false, output: 'Failed to create temp file' };
		let res = exec('/usr/bin/easytier-core --check-config -c ' + tmp_path + ' 2>&1');
		if (access(tmp_path))
			unlink(tmp_path);
		return {
			valid: (res.code === 0),
			output: join('\n', res.stdout)
		};
	}
};

return { 'easytier': methods };
