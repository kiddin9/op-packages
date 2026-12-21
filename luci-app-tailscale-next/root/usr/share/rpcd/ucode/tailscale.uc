#!/usr/bin/env ucode

'use strict';

import { access, popen, readfile, writefile, unlink, stat } from 'fs';
import { cursor } from 'uci';
import { connect } from 'ubus';

function get_ts_bin() {
	if (access('/usr/sbin/tailscale')) return '/usr/sbin/tailscale';
	if (access('/usr/bin/tailscale')) return '/usr/bin/tailscale';
	return null;
}

function exec(command) {
	let stdout_content = '';
	let p = popen(command, 'r');
	if (p == null) {
		return { code: -1, stdout: [], stderr: `Failed to execute: ${command}` };
	}
	for (let line = p.read('line'); length(line); line = p.read('line')) {
		stdout_content = stdout_content + line;
	}
	stdout_content = rtrim(stdout_content, '\r\n');
	let lines = (stdout_content != '') ? split(stdout_content, '\n') : [];

	let exit_code = p.close();
	let stderr_content = (exit_code != 0) ? lines : [];
	return { code: exit_code, stdout: lines, stderr: stderr_content };
}

function shell_quote(s) {
	if (s == null || s == '') return "''";
	return "'" + replace('' + s, "'", "'\\''") + "'";
}

function get_status_json(ts_bin) {
	if (!ts_bin) return null;
	let res = exec(ts_bin + ' status --json 2>/dev/null');
	if (length(res.stdout) > 0) {
		try {
			let parsed = json(join('\n', res.stdout));
			if (type(parsed) == 'object')
				return parsed;
		} catch (e) {}
	}
	return null;
}

function get_connectivity_data(ts_bin) {
	if (!ts_bin) return null;

	const cache_file = '/tmp/tailscale_netcheck.json';
	const lock_file = '/tmp/tailscale_netcheck.lock';

	let cached_data = null;
	if (access(cache_file)) {
		try {
			let content = readfile(cache_file);
			if (content != null && content != '') {
				cached_data = json(content);
			}
		} catch (e) {}
	}

	let cache_st = access(cache_file) ? stat(cache_file) : null;
	let now = time();
	if (!cache_st || (now - cache_st.mtime) > 60) {
		let lock_st = access(lock_file) ? stat(lock_file) : null;
		if (!lock_st || (now - lock_st.mtime) > 30) {
			writefile(lock_file, '' + now);
			system('(' + ts_bin + ' netcheck --format=json > /tmp/tailscale_netcheck.tmp 2>/dev/null && mv /tmp/tailscale_netcheck.tmp /tmp/tailscale_netcheck.json; rm -f ' + lock_file + ') >/dev/null 2>&1 &');
		}
	}

	return cached_data;
}

function get_cached_version(ts_bin) {
	const cache_file = '/tmp/tailscale_version.cache';
	if (!ts_bin) return 'Unknown';

	let bin_st = stat(ts_bin);
	let cache_st = access(cache_file) ? stat(cache_file) : null;

	if (cache_st && cache_st.size > 0 && bin_st && cache_st.mtime >= bin_st.mtime) {
		let cached = trim(readfile(cache_file) || '');
		if (cached != '') return cached;
	}

	let ver_res = exec(ts_bin + ' version 2>/dev/null');
	if (ver_res.code == 0 && length(ver_res.stdout) > 0) {
		let ver_line = trim(ver_res.stdout[0]);
		if (ver_line != '') {
			writefile(cache_file, ver_line + '\n');
			return ver_line;
		}
	}
	return 'Unknown';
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

function ensure_service_enabled(enabled_val) {
	try {
		let c = cursor();
		if (c) {
			if (!c.get('tailscale', 'settings'))
				c.set('tailscale', 'settings', 'settings');
			if (c.get('tailscale', 'settings', 'service_enabled') != enabled_val) {
				c.set('tailscale', 'settings', 'service_enabled', enabled_val);
				c.commit('tailscale');
			}
		}
	} catch (e) {}
}

function stop_stale_login() {
	const pid_file = '/tmp/tailscale_login.pid';
	if (access(pid_file)) {
		let old_pid = trim(readfile(pid_file) || '');
		if (match(old_pid, /^[0-9]+$/)) {
			system(['kill', '-TERM', old_pid]);
		}
		unlink(pid_file);
	}
}

const methods = {};

methods.get_status = {
	call: function() {
		let data = {
			status: '',
			version: '',
			TUNMode: false,
			health: '',
			ipv4: null,
			ipv6: null,
			account: '',
			domain_name: '',
			auth_url: '',
			peers: {},
			connectivity: null
		};

		let ts_bin = get_ts_bin();
		if (!ts_bin) {
			data.status = 'not_installed';
			return data;
		}

		let status_data = get_status_json(ts_bin);
		let peer_map = {};

		if (status_data != null) {
			data.version = status_data?.Version || get_cached_version(ts_bin);
			data.health = status_data?.Health || '';
			data.TUNMode = (status_data?.TUN !== false);
			data.auth_url = status_data?.AuthURL || '';

			if (status_data?.BackendState == 'NeedsLogin' || status_data?.AuthURL || status_data?.BackendState == 'NoState' || (status_data?.HaveNodeKey == false && status_data?.BackendState != 'Running')) {
				data.status = 'logout';
			} else if (status_data?.BackendState == 'Running' && status_data?.HaveNodeKey == true) {
				data.status = 'running';
			} else if (status_data?.HaveNodeKey == true) {
				data.status = 'stopped';
			} else {
				data.status = (status_data?.BackendState == 'Stopped') ? 'stopped' : 'logout';
			}

			if (status_data?.Self?.TailscaleIPs) {
				data.ipv4 = status_data.Self.TailscaleIPs[0] || null;
				data.ipv6 = status_data.Self.TailscaleIPs[1] || null;
			}

			let account_str = '';
			if (status_data?.CurrentTailnet?.Name) {
				account_str = status_data.CurrentTailnet.Name;
			}
			if (status_data?.Self?.UserID && status_data?.User) {
				let uid = '' + status_data.Self.UserID;
				let uinfo = status_data.User[uid];
				if (uinfo) {
					let login_name = uinfo?.LoginName || uinfo?.Username || '';
					let display_name = uinfo?.DisplayName || '';
					if (login_name != '' && display_name != '' && login_name != display_name) {
						account_str = login_name + ' (' + display_name + ')';
					} else if (login_name != '') {
						account_str = login_name;
					} else if (display_name != '') {
						account_str = display_name;
					}
				}
			}
			if (account_str == '' && status_data?.Self?.DNSName) {
				account_str = status_data.Self.DNSName;
			}
			data.account = account_str;
			data.domain_name = account_str;

			if (status_data?.Peer) {
				for (let id, p in status_data.Peer) {
					let ips_arr = (type(p?.TailscaleIPs) == 'array') ? p.TailscaleIPs : [];
					let hostname = p?.DNSName || '';
					if (hostname != '') {
						let parts = split(hostname, '.');
						hostname = parts[0];
					}

					peer_map[id] = {
						ips: ips_arr,
						ip: join('\n', ips_arr),
						hostname: hostname,
						ostype: p?.OS,
						online: p?.Online || false,
						linkadress: (!p?.CurAddr || p?.CurAddr == '') ? p?.Relay : p?.CurAddr,
						lastseen: p?.LastSeen,
						exit_node: !(!p?.ExitNode),
						exit_node_option: !(!p?.ExitNodeOption),
						tx: p?.TxBytes || '',
						rx: p?.RxBytes || ''
					};
				}
			}

			if (data.status == 'running') {
				let netcheck = get_connectivity_data(ts_bin);
				let derp_lat_str = '';
				let pref_derp = netcheck?.PreferredDERP || status_data?.Self?.Relay || 0;
				if (pref_derp != 0 && pref_derp != '' && netcheck?.DERPLatencies) {
					let lat = netcheck.DERPLatencies['' + pref_derp];
					if (lat) {
						derp_lat_str = sprintf('%d ms', lat * 1000);
					}
				}

				let ep_list = [];
				if (status_data?.Self?.Addrs && length(status_data.Self.Addrs) > 0) {
					ep_list = status_data.Self.Addrs;
				} else if (status_data?.Self?.Endpoints && length(status_data.Self.Endpoints) > 0) {
					ep_list = status_data.Self.Endpoints;
				} else if (netcheck) {
					if (netcheck.GlobalV4) push(ep_list, netcheck.GlobalV4);
					if (netcheck.GlobalV6) push(ep_list, netcheck.GlobalV6);
					if (netcheck.GlobalAddrs && length(netcheck.GlobalAddrs) > 0) {
						for (let a in netcheck.GlobalAddrs) push(ep_list, a);
					}
				}

				data.connectivity = {
					varies: (netcheck?.MappingVariesByDestIP == true) ? 'Yes' : 'No',
					ipv4: (netcheck?.IPv4 == true || (ep_list && length(ep_list) > 0)) ? 'Yes' : 'No',
					ipv6: (netcheck?.IPv6 == true) ? 'Yes' : 'No',
					udp: (netcheck?.UDP == true || (ep_list && length(ep_list) > 0)) ? 'Yes' : 'No',
					upnp: (netcheck?.UPnP == true) ? 'Yes' : 'No',
					pcp: (netcheck?.PCP == true) ? 'Yes' : 'No',
					pmp: (netcheck?.PMP == true) ? 'Yes' : 'No',
					hairpinning: (netcheck?.HairPinning == true) ? 'Yes' : 'No',
					preferred_derp: pref_derp,
					derp_latency: derp_lat_str,
					endpoints: ep_list
				};
			}
		} else {
			data.version = get_cached_version(ts_bin);
			let c = cursor();
			let state_file_path = (c ? c.get('tailscale', 'settings', 'state_file') : null) || '/etc/tailscale/tailscaled.state';
			let has_state = false;
			if (access(state_file_path) && stat(state_file_path)?.size > 0) {
				has_state = true;
			} else if (access('/var/lib/tailscale/tailscaled.state') && stat('/var/lib/tailscale/tailscaled.state')?.size > 0) {
				has_state = true;
			}
			data.status = has_state ? 'stopped' : 'logout';
		}

		data.peers = peer_map;
		return data;
	}
};

methods.get_settings = {
	call: function() {
		let settings = {};
		let c = cursor();
		let state_file_path = (c ? c.get('tailscale', 'settings', 'state_file') : null) || '/etc/tailscale/tailscaled.state';
		if (access(state_file_path)) {
			try {
				let state_content = readfile(state_file_path);
				if (state_content != null) {
					let state_data = json(state_content);
					let profiles_b64 = state_data?._profiles;
					if (!profiles_b64) return settings;

					let profiles_data = json(b64dec(profiles_b64));
					let profiles_key = null;
					for (let key in profiles_data) {
						profiles_key = key;
						break;
					}
					if (!profiles_key) return settings;
					profiles_key = 'profile-' + profiles_key;

					let status_data = json(b64dec(state_data?.[profiles_key]));
					if (status_data != null) {
						settings.accept_routes = status_data?.RouteAll || false;
						settings.advertise_exit_node = status_data?.AdvertiseExitNode || false;
						settings.advertise_routes = status_data?.AdvertiseRoutes || [];
						settings.exit_node = status_data?.ExitNodeID || '';
						settings.exit_node_allow_lan_access = status_data?.ExitNodeAllowLANAccess || false;
						settings.shields_up = status_data?.ShieldsUp || false;
						settings.ssh = status_data?.RunSSH || false;
						settings.runwebclient = status_data?.RunWebClient || false;
						settings.tunnel_snat = (c ? c.get('tailscale', 'settings', 'tunnel_snat') : null) || '0';
						settings.dns_mode = (c ? c.get('tailscale', 'settings', 'dns_mode') : null) || 'disabled';
					}
				}
			} catch (e) {}
		}
		return settings;
	}
};

methods.do_login = {
	args: { form_data: {} },
	call: function(request) {
		let ts_bin = get_ts_bin();
		if (!ts_bin) {
			return { error: 'Tailscale is not installed.' };
		}

		const form_data = request.args?.form_data || {};
		let cur_st = get_status_json(ts_bin);
		if (cur_st?.BackendState == 'Running' && cur_st?.HaveNodeKey == true) {
			return { logged_in: true };
		}

		// Ensure service_enabled=1 so /etc/init.d/tailscale start actually launches tailscaled
		ensure_service_enabled('1');

		if (cur_st == null) {
			system(['/etc/init.d/tailscale', 'enable']);
			system(['/etc/init.d/tailscale', 'start']);
			for (let i = 0; i < 6; i++) {
				sleep(1000);
				cur_st = get_status_json(ts_bin);
				if (cur_st != null) break;
			}
			if (cur_st == null) {
				return { error: 'Tailscale daemon failed to start. Please check system logs.' };
			}
		}

		if (cur_st?.BackendState == 'Running' && cur_st?.HaveNodeKey == true) {
			system(['/etc/init.d/tailscale-settings', 'reload']);
			return { logged_in: true };
		}

		let loginargs = ['--netfilter-mode=off'];
		const loginserver = trim(form_data.loginserver || '');
		const loginserver_authkey = trim(form_data.loginserver_authkey || '');

		if (loginserver != '') {
			push(loginargs, '--login-server=' + shell_quote(loginserver));
		}
		if (loginserver_authkey != '') {
			push(loginargs, '--auth-key=' + shell_quote(loginserver_authkey));
		}

		// Stop any stale login attempt before spawning a fresh one
		stop_stale_login();
		let login_cmd = ts_bin + ' up ' + join(' ', loginargs);
		system('(' + login_cmd + ' >/dev/null 2>&1 & echo $! > /tmp/tailscale_login.pid) >/dev/null 2>&1');

		// Poll structured status --json for either Running (AuthKey) or AuthURL (interactive)
		let max_attempts = 15;
		for (let i = 0; i < max_attempts; i++) {
			sleep(1000);
			let st = get_status_json(ts_bin);
			if (!st) continue;

			if (st.BackendState == 'Running' && st.HaveNodeKey == true) {
				stop_stale_login();
				system(['/etc/init.d/tailscale-settings', 'reload']);
				return { logged_in: true };
			}
			if (st.AuthURL && trim(st.AuthURL) != '') {
				return { url: trim(st.AuthURL) };
			}
		}

		return { error: 'Could not retrieve login URL from tailscale after 15 seconds.' };
	}
};

methods.do_logout = {
	call: function() {
		let ts_bin = get_ts_bin();
		if (!ts_bin) {
			return { error: 'Tailscale is not installed.' };
		}

		stop_stale_login();

		let c = cursor();
		let state_file_path = (c ? c.get('tailscale', 'settings', 'state_file') : null) || '/etc/tailscale/tailscaled.state';

		let st = get_status_json(ts_bin);
		if (st != null && st.HaveNodeKey == true) {
			exec(ts_bin + ' logout 2>/dev/null');
		}

		ensure_service_enabled('0');
		system(['/etc/init.d/tailscale-settings', 'reload']);
		system(['/etc/init.d/tailscale', 'stop']);

		if (access(state_file_path)) {
			unlink(state_file_path);
		}
		if (state_file_path != '/var/lib/tailscale/tailscaled.state' && access('/var/lib/tailscale/tailscaled.state')) {
			unlink('/var/lib/tailscale/tailscaled.state');
		}

		return { success: true };
	}
};

methods.get_subroutes = {
	call: function() {
		try {
			let subnets = [];
			let seen = {};
			let u = connect();
			if (u) {
				let net_data = u.call('network.interface', 'dump');
				u.disconnect();
				if (net_data && net_data.interface && length(net_data.interface) > 0) {
					for (let i = 0; i < length(net_data.interface); i++) {
						let iface = net_data.interface[i];
						if (iface.interface == 'loopback' || iface.interface == 'tailscale' || iface.device == 'tailscale0' || iface.l3_device == 'tailscale0') continue;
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
			}

			if (length(subnets) == 0) {
				let result = exec('ip -j route 2>/dev/null');
				if (result.code == 0 && length(result.stdout) > 0) {
					let routes_json = json(join('', result.stdout));
					for (let route in routes_json) {
						if (route?.dst && route.dst != 'default' && route?.scope == 'link' && index(route.dst, '.') != -1 && route.dev != 'tailscale0' && route.dev != 'lo') {
							if (!seen[route.dst]) {
								seen[route.dst] = true;
								push(subnets, route.dst);
							}
						}
					}
				}
			}

			return { routes: subnets };
		} catch (e) {
			return { routes: [] };
		}
	}
};

methods.get_logs = {
	args: { lines: 200 },
	call: function(request) {
		let lines = int(request?.args?.lines) || 200;
		if (lines < 1) lines = 1;
		if (lines > 500) lines = 500;
		let cmd = 'logread -e tailscale 2>/dev/null | tail -n ' + lines;
		let result = exec(cmd);
		if (result.code == 0) {
			return { logs: result.stdout };
		}
		return { logs: [], error: join(' ', result.stderr) };
	}
};

methods.reload_settings = {
	call: function() {
		system(['/etc/init.d/tailscale-settings', 'reload']);
		return { success: true };
	}
};

methods.restart = {
	call: function() {
		ensure_service_enabled('1');
		writefile('/tmp/tailscale_hotplug.lock', '' + time() + '\n');
		system(['/etc/init.d/tailscale', 'enable']);
		system(['/etc/init.d/tailscale', 'restart']);
		system(['/etc/init.d/tailscale-settings', 'reload']);
		return { success: true };
	}
};

return { 'tailscale': methods };
