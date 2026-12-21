'use strict';
'require form';
'require uci';
'require rpc';
'require poll';
'require view';
'require dom';
'require ui';
'require network';

const callGetStatus = rpc.declare({
	object: 'luci.flowproxy',
	method: 'get_status',
	expect: { }
});

const callGetLogs = rpc.declare({
	object: 'luci.flowproxy',
	method: 'get_logs',
	params: ['lines'],
	expect: { }
});

const callClearLogs = rpc.declare({
	object: 'luci.flowproxy',
	method: 'clear_logs'
});

const callGenerateNftConfig = rpc.declare({
	object: 'luci.flowproxy',
	method: 'generate_nft_config',
	expect: { }
});

const callGetRuntimeConfig = rpc.declare({
	object: 'luci.flowproxy',
	method: 'get_runtime_config',
	expect: { }
});

const callRestartService = rpc.declare({
	object: 'luci.flowproxy',
	method: 'restart_service'
});

const callGetChnrouteInfo = rpc.declare({
	object: 'luci.flowproxy',
	method: 'get_chnroute_info',
	params: ['path'],
	expect: { }
});

const callUpdateChnroute = rpc.declare({
	object: 'luci.flowproxy',
	method: 'update_chnroute',
	params: ['url', 'path']
});

function copyTextToClipboard(text) {
	if (navigator.clipboard && window.isSecureContext) {
		return navigator.clipboard.writeText(text);
	}
	return new Promise(function(resolve, reject) {
		try {
			const ta = document.createElement('textarea');
			ta.value = text;
			ta.setAttribute('readonly', '');
			ta.style.position = 'fixed';
			ta.style.top = '-9999px';
			ta.style.left = '-9999px';
			document.body.appendChild(ta);
			ta.select();
			const ok = document.execCommand('copy');
			document.body.removeChild(ta);
			if (ok) resolve();
			else reject(new Error('Copy command failed'));
		} catch (e) {
			reject(e);
		}
	});
}

function renderHighlightedNft(text) {
	const frag = document.createDocumentFragment();
	if (!text || text.trim() === '') {
		frag.appendChild(E('span', { 'style': 'color: #999;' }, [ _('(no content / table not loaded)') ]));
		return frag;
	}

	const tokenRex = /(#[^\n]*)|(\b(?:table|chain|set|elements|type)\b)|(\b(?:ip6?|tcp|udp|ether|meta)\b)|(\b(?:saddr|daddr|sport|dport|mark)\b)|(\b(?:return|accept|drop|reject|counter)\b)|(@[\w_]+)|([{}])/g;
	let lastIndex = 0;
	let m;

	while ((m = tokenRex.exec(text)) !== null) {
		if (m.index > lastIndex) {
			frag.appendChild(document.createTextNode(text.slice(lastIndex, m.index)));
		}

		let cls = '';
		if (m[1]) cls = 'comment';
		else if (m[2]) cls = 'keyword';
		else if (m[3]) cls = 'proto';
		else if (m[4]) cls = 'match';
		else if (m[5]) cls = 'action';
		else if (m[6]) cls = 'variable';
		else if (m[7]) cls = 'bracket';

		frag.appendChild(E('span', { 'class': 'nft-' + cls }, m[0]));
		lastIndex = tokenRex.lastIndex;
	}

	if (lastIndex < text.length) {
		frag.appendChild(document.createTextNode(text.slice(lastIndex)));
	}
	return frag;
}

return view.extend({
	_rootNode: null,
	_logsFirstLoad: true,

	load: function() {
		return Promise.all([
			uci.load('flowproxy').catch(function() { return {}; }),
			network.getDevices().catch(function() { return []; }),
			L.resolveDefault(callGetStatus(), {}),
			network.getNetworks().catch(function() { return []; })
		]);
	},

	applyStatusDom: function(status, node) {
		if (!status) return;
		const isRunning = (status.running == 1);
		const isDegraded = (status.degraded == 1);
		const container = node || this._rootNode || document;

		const statusEl = container.querySelector('#service-status');
		if (statusEl) {
			const content = [];
			if (isRunning && isDegraded) {
				content.push(E('span', { 'style': 'color: #FF9800; font-weight: bold;' }, [ _('degraded (direct fallback)') ]));
				content.push(' ');
				content.push(E('button', {
					'type': 'button',
					'class': 'btn cbi-button cbi-button-apply',
					'style': 'margin-left: 10px;',
					'click': ui.createHandlerFn(this, 'handleRestart')
				}, [ _('Restart') ]));
			} else if (isRunning) {
				const chains = [];
				if (status.nft && status.nft.tcp) chains.push('TCP');
				if (status.nft && status.nft.udp) chains.push('UDP');
				const ip = status.proxy_server_ip_addr || '-';
				content.push(E('span', { 'style': 'color: green; font-weight: bold;' }, [ _('running') ]));
				content.push(' (' + ip + ':');
				content.push(E('span', { 'style': 'color: #FF9800; font-weight: bold;' }, [ chains.join('+') || '-' ]));
				content.push(') ');
				content.push(E('button', {
					'type': 'button',
					'class': 'btn cbi-button cbi-button-apply',
					'style': 'margin-left: 10px;',
					'click': ui.createHandlerFn(this, 'handleRestart')
				}, [ _('Restart') ]));
			} else {
				content.push(E('span', { 'style': 'color: red; font-weight: bold;' }, [ _('stopped') ]));
			}
			dom.content(statusEl, content);
		}

		const dnsEl = container.querySelector('#dns-status');
		if (dnsEl) {
			const dcontent = [];
			if (status.dns_running == 1) {
				const dip = status.proxy_server_ip_addr || '-';
				const port = status.proxy_server_dns_port || '53';
				dcontent.push(E('span', { 'style': 'color: green; font-weight: bold;' }, [ _('running') ]));
				dcontent.push(' (' + dip + ':');
				dcontent.push(E('span', { 'style': 'color: #FF9800; font-weight: bold;' }, [ port ]));
				dcontent.push(')');
			} else {
				dcontent.push(E('span', { 'style': 'color: red; font-weight: bold;' }, [ _('stopped') ]));
			}
			dom.content(dnsEl, dcontent);
		}

		const wdEl = container.querySelector('#watchdog-status');
		if (wdEl) {
			const wcontent = [];
			if (status.monitor_enabled != 1) {
				wcontent.push(E('span', { 'style': 'color: #888;' }, [ _('not enabled') ]));
			} else if (!isRunning) {
				wcontent.push(E('span', { 'style': 'color: red; font-weight: bold;' }, [ _('stopped') ]));
			} else if (status.watchdog_running == 1 && isDegraded) {
				wcontent.push(E('span', { 'style': 'color: #FF9800; font-weight: bold;' }, [ _('running - degraded direct fallback') ]));
			} else if (status.watchdog_running == 1) {
				const wip = status.proxy_server_ip_addr || '-';
				const interval = status.monitor_interval || 5;
				wcontent.push(E('span', { 'style': 'color: green; font-weight: bold;' }, [ _('running') ]));
				wcontent.push(' (' + wip + ' / ' + interval + 's)');
			} else {
				wcontent.push(E('span', { 'style': 'color: red; font-weight: bold;' }, [ _('not running') ]));
			}
			dom.content(wdEl, wcontent);
		}
	},

	refreshStatus: function(node) {
		return L.resolveDefault(callGetStatus(), null).then(L.bind(function(status) {
			if (status)
				this.applyStatusDom(status, node);
		}, this));
	},

	refreshLogs: function(forceBottom) {
		return L.resolveDefault(callGetLogs(500), { logs: [] }).then(L.bind(function(data) {
			const root = this._rootNode || document;
			const logEl = root.querySelector('#log-content');
			if (logEl) {
				const isNearBottom = forceBottom || this._logsFirstLoad || ((logEl.scrollHeight - logEl.scrollTop - logEl.clientHeight) <= 40);
				const logs = (data && Array.isArray(data.logs)) ? data.logs : [];
				logEl.value = logs.length > 0 ? logs.join('\n') : _('no logs available');
				if (logs.length > 0 && isNearBottom)
					logEl.scrollTop = logEl.scrollHeight;
				this._logsFirstLoad = false;
			}
		}, this));
	},

	loadGeneratedPreview: function() {
		const root = this._rootNode || document;
		const el = root.querySelector('#gen-code');
		if (el) dom.content(el, E('em', {}, _('loading...')));
		return L.resolveDefault(callGenerateNftConfig(), { config: '' }).then(L.bind(function(res) {
			const target = (this._rootNode || document).querySelector('#gen-code');
			if (target)
				dom.content(target, renderHighlightedNft(res ? res.config : ''));
		}, this));
	},

	loadRuntimePreview: function() {
		const root = this._rootNode || document;
		const el = root.querySelector('#run-code');
		if (el) dom.content(el, E('em', {}, _('loading...')));
		return L.resolveDefault(callGetRuntimeConfig(), { runtime: '' }).then(L.bind(function(res) {
			const target = (this._rootNode || document).querySelector('#run-code');
			if (target)
				dom.content(target, renderHighlightedNft(res ? res.runtime : ''));
		}, this));
	},

	loadChnrouteCount: function(path) {
		const root = this._rootNode || document;
		const cn = root.querySelector('#line-count-status');
		if (!cn) return Promise.resolve();
		const targetPath = path || uci.get('flowproxy', 'chnroute_dst_ip_v4', 'file_path') || '/usr/share/flowproxy/chnroute.txt';
		return L.resolveDefault(callGetChnrouteInfo(targetPath), { exists: false, lines: 0 }).then(L.bind(function(res) {
			const target = (this._rootNode || document).querySelector('#line-count-status');
			if (target)
				dom.content(target, (res && res.exists) ? [ _('(%d lines)').format(res.lines || 0) ] : [ _('(n/a)') ]);
		}, this));
	},

	handleRestart: function() {
		ui.showModal(null, [
			E('p', { 'class': 'spinning' }, _('Restarting FlowProxy service...'))
		]);

		return callRestartService().then(L.bind(function(res) {
			ui.hideModal();
			if (res && res.result) {
				ui.addTimeLimitedNotification(null, E('p', _('FlowProxy service restarted successfully.')), 4000, 'info');
				return new Promise(function(resolve) { window.setTimeout(resolve, 1000); }).then(L.bind(function() {
					return this.refreshStatus();
				}, this));
			} else {
				ui.addTimeLimitedNotification(null, E('p', _('Failed to restart FlowProxy service.')), 5000, 'error');
			}
		}, this)).catch(function(err) {
			ui.hideModal();
			ui.addTimeLimitedNotification(null, E('p', _('RPC error: %s').format((err && (err.message || String(err))) || 'Unknown error')), 5000, 'error');
		});
	},

	render: function(data) {
		const self = this;
		const devices = data[1] || [];
		const status = data[2] || {};
		const ifaces = data[3] || [];
		let m, s, o;

		let listsLoaded = false;
		let previewLoaded = false;
		let logsLoaded = false;

		m = new form.Map('flowproxy', _('FlowProxy'),
			_('Traffic diversion based on nftables rules. The service will automatically start/stop when you click "Save & Apply".'));

		if (!document.getElementById('flowproxy-style')) {
			const css = [
				'#log-content { width: 100% !important; height: 60vh; min-height: 400px; font-family: monospace; font-size: 12px; background: #f5f5f5; color: #333; border: 1px solid #ccc; padding: 10px; resize: vertical; border-radius: 4px; box-sizing: border-box; }',
				'.nft-code-view { background: #f5f5f5; color: #333333; padding: 15px; font-family: monospace; font-size: 12px; overflow-x: auto; white-space: pre-wrap; width: 100%; border: 1px solid #cccccc; border-radius: 4px; box-sizing: border-box; max-height: 70vh; }',
				'.nft-comment { color: #777777; font-style: italic; } .nft-keyword { color: #a626a1; font-weight: bold; } .nft-proto { color: #4078f2; } .nft-match { color: #986801; } .nft-action { color: #e45649; font-weight: bold; } .nft-variable { color: #50a14f; font-weight: bold; }',
				'.cbi-section-table-titles th[data-sortable-row]::after, .cbi-section-table-titles th[data-sortable-row]::before { display: none !important; }',
				'.cbi-section-table-titles th[data-sortable-row] { pointer-events: none !important; cursor: default !important; }',
				'@media (prefers-color-scheme: dark) {',
				'  #log-content, .nft-code-view { background: #0f172a; color: #e2e8f0; border-color: #334155; }',
				'  .nft-comment { color: #94a3b8; } .nft-keyword { color: #c084fc; } .nft-proto { color: #60a5fa; } .nft-match { color: #fbbf24; } .nft-action { color: #f87171; } .nft-variable { color: #4ade80; }',
				'}',
				'[data-darkmode="true"] #log-content, [data-theme="dark"] #log-content, .dark #log-content, [data-darkmode="true"] .nft-code-view, [data-theme="dark"] .nft-code-view, .dark .nft-code-view { background: #0f172a; color: #e2e8f0; border-color: #334155; }',
				'[data-darkmode="true"] .nft-comment, [data-theme="dark"] .nft-comment, .dark .nft-comment { color: #94a3b8; }',
				'[data-darkmode="true"] .nft-keyword, [data-theme="dark"] .nft-keyword, .dark .nft-keyword { color: #c084fc; }',
				'[data-darkmode="true"] .nft-proto, [data-theme="dark"] .nft-proto, .dark .nft-proto { color: #60a5fa; }',
				'[data-darkmode="true"] .nft-match, [data-theme="dark"] .nft-match, .dark .nft-match { color: #fbbf24; }',
				'[data-darkmode="true"] .nft-action, [data-theme="dark"] .nft-action, .dark .nft-action { color: #f87171; }',
				'[data-darkmode="true"] .nft-variable, [data-theme="dark"] .nft-variable, .dark .nft-variable { color: #4ade80; }'
			].join('\n');
			document.head.appendChild(E('style', { 'id': 'flowproxy-style' }, css));
		}

		s = m.section(form.NamedSection, 'global', 'flowproxy');
		s.tab('settings', _('Settings'));
		s.tab('rules', _('Rules'));
		s.tab('lists', _('Lists'));
		s.tab('preview', _('Preview'));
		s.tab('logs', _('Logs'));

		// --- Settings ---
		o = s.taboption('settings', form.DummyValue, '_service_status', _('Current Status'));
		o.renderWidget = function() {
			return E('div', { 'id': 'service-status', 'style': 'display:inline-block;' }, [
				E('em', { 'class': 'spinning' }, _('checking...'))
			]);
		};

		o = s.taboption('settings', form.DummyValue, '_dns_status', _('DNS Redirection'));
		o.renderWidget = function() {
			return E('div', { 'id': 'dns-status', 'style': 'display:inline-block;' }, '-');
		};

		o = s.taboption('settings', form.DummyValue, '_watchdog_status', _('Watchdog Status'));
		o.renderWidget = function() {
			return E('div', { 'id': 'watchdog-status', 'style': 'display:inline-block;' }, '-');
		};

		s.taboption('settings', form.Flag, 'enabled', _('Enable FlowProxy')).rmempty = false;
		s.taboption('settings', form.Flag, 'dns_proxy_enabled', _('Force upstream DNS to proxy server')).rmempty = false;
		o = s.taboption('settings', form.Flag, 'monitor_enabled', _('Enable proxy server monitoring'));
		o.default = '0';
		o.rmempty = false;

		o = s.taboption('settings', form.Value, 'monitor_interval', _('Probe interval (seconds)'));
		o.datatype = 'and(uinteger,min(2))';
		o.default = '5';
		o.rmempty = false;
		o.depends('monitor_enabled', '1');

		o = s.taboption('settings', form.Value, 'monitor_fail_threshold', _('Failure threshold'));
		o.datatype = 'and(uinteger,min(1))';
		o.default = '3';
		o.rmempty = false;
		o.depends('monitor_enabled', '1');

		o = s.taboption('settings', form.Value, 'monitor_recover_threshold', _('Recovery threshold'));
		o.datatype = 'and(uinteger,min(1))';
		o.default = '2';
		o.rmempty = false;
		o.depends('monitor_enabled', '1');

		o = s.taboption('settings', form.Value, 'proxy_server_ip_addr', _('Proxy server IP address'));
		o.datatype = 'ip4addr';
		o.rmempty = true;
		o.placeholder = '192.168.1.254';

		m.save = function() {
			const enabled = s.formvalue('global', 'enabled') || uci.get('flowproxy', 'global', 'enabled');
			if (enabled === '1') {
				const ipVal = s.formvalue('global', 'proxy_server_ip_addr') || uci.get('flowproxy', 'global', 'proxy_server_ip_addr');
				const ifaceVal = s.formvalue('global', 'interface') || uci.get('flowproxy', 'global', 'interface') || 'auto';

				if (ipVal) {
					const ipInCidr = function(ipStr, cidrStr) {
						if (!cidrStr || cidrStr.indexOf(':') !== -1 || !ipStr || ipStr.indexOf(':') !== -1) return false;
						const parts = cidrStr.split('/');
						const cidrIp = parts[0];
						const maskBits = parseInt(parts[1] || '32', 10);
						const ipToNum = function(str) {
							const p = str.split('.');
							if (p.length !== 4) return 0;
							return (((parseInt(p[0], 10) << 24) |
								(parseInt(p[1], 10) << 16) |
								(parseInt(p[2], 10) << 8) |
								parseInt(p[3], 10)) >>> 0);
						};
						const ipNum = ipToNum(ipStr);
						const cidrNum = ipToNum(cidrIp);
						if (maskBits === 0) return true;
						const mask = (0xffffffff << (32 - maskBits)) >>> 0;
						return (ipNum & mask) === (cidrNum & mask);
					};

					if (ifaceVal === 'auto') {
						const allIps = [];
						for (let i = 0; i < ifaces.length; i++) {
							if (ifaces[i].getName() === 'loopback') continue;
							const netIps = ifaces[i].getIPAddrs ? ifaces[i].getIPAddrs() : [];
							for (let k = 0; k < netIps.length; k++) {
								if (allIps.indexOf(netIps[k]) === -1) allIps.push(netIps[k]);
							}
						}
						for (let dIdx = 0; dIdx < devices.length; dIdx++) {
							if (devices[dIdx].getName() === 'lo') continue;
							const devIps = devices[dIdx].getIPAddrs ? devices[dIdx].getIPAddrs() : [];
							for (let dk = 0; dk < devIps.length; dk++) {
								if (allIps.indexOf(devIps[dk]) === -1) allIps.push(devIps[dk]);
							}
						}
						if (allIps.length > 0) {
							let matchedAny = false;
							for (let mIdx = 0; mIdx < allIps.length; mIdx++) {
								if (ipInCidr(ipVal, allIps[mIdx])) {
									matchedAny = true;
									break;
								}
							}
							if (!matchedAny) {
								ui.addTimeLimitedNotification(null, E('p', _('The proxy server IP address must be within a local interface subnet (%s).').format(allIps.join(', '))), 6000, 'danger');
								return Promise.reject(new Error('Proxy IP subnet mismatch'));
							}
						}
					} else {
						let target_iface = null;
						for (let i = 0; i < ifaces.length; i++) {
							const dev = ifaces[i].getL3Device() || ifaces[i].getDevice();
							if ((dev && dev.getName() === ifaceVal) || ifaces[i].getName() === ifaceVal) {
								target_iface = ifaces[i];
								break;
							}
						}
						if (!target_iface) {
							for (let dIdx2 = 0; dIdx2 < devices.length; dIdx2++) {
								if (devices[dIdx2].getName() === ifaceVal) {
									target_iface = devices[dIdx2];
									break;
								}
							}
						}

						if (target_iface && target_iface.getIPAddrs) {
							const ips = target_iface.getIPAddrs();
							if (ips && ips.length > 0) {
								let inSubnet = false;
								for (let j = 0; j < ips.length; j++) {
									if (ipInCidr(ipVal, ips[j])) {
										inSubnet = true;
										break;
									}
								}
								if (!inSubnet) {
									ui.addTimeLimitedNotification(null, E('p', _('The proxy server IP address must be within the subnet of the selected interface (%s).').format(ips.join(', '))), 6000, 'danger');
									return Promise.reject(new Error('Proxy IP subnet mismatch'));
								}
							}
						}
					}
				}
			}
			return form.Map.prototype.save.apply(m, arguments);
		};

		o = s.taboption('settings', form.Value, 'proxy_server_dns_port', _('Proxy server DNS port'));
		o.datatype = 'port';
		o.default = '53';
		o.rmempty = false;

		o = s.taboption('settings', form.ListValue, 'interface', _('Proxy server interface'));
		o.value('auto', _('Auto detect'));
		devices.forEach(function(d) { o.value(d.getName(), d.getName()); });
		o.default = 'auto';
		o.rmempty = false;

		o = s.taboption('settings', form.Value, 'traffic_mark', _('Traffic Mark'));
		o.datatype = 'or(uinteger, hex)';
		o.default = '0x666';

		o = s.taboption('settings', form.Value, 'routing_table', _('Routing Table ID'));
		o.datatype = 'and(uinteger,range(1, 4294967295))';
		o.default = '888';

		o = s.taboption('settings', form.Value, 'rule_priority', _('Rule Priority'));
		o.datatype = 'and(uinteger,range(0, 4294967295))';
		o.default = '10000';

		// --- Rules ---
		const nftsets = uci.sections('flowproxy', 'nftset').map(function(ss) { return '@' + ss['.name']; });

		const setupRuleTable = function(type, title, switch_opt) {
			const st = s.taboption('rules', form.SectionValue, '_tab_' + type, form.TableSection, type, title);
			const ss = st.subsection;
			ss.addremove = true;
			ss.anonymous = true;
			ss.sortable = true;

			const refreshTable = function() {
				return ss.render().then(function(newNode) {
					const el = document.getElementById('flowproxy-table-' + type);
					if (el && el.parentNode) {
						el.parentNode.replaceChild(newNode, el);
					}
				});
			};

			const createTemplateButtons = function() {
				const presets = {
					'priv': { name: 'private (dst)', type: 'dst_ip', val: '@private_dst_ip_v4' },
					'china': { name: 'china (dst)', type: 'dst_ip', val: '@chnroute_dst_ip_v4' },
					'src_ip': { name: 'ip (src)', type: 'src_ip', val: '@no_proxy_src_ip_v4' },
					'dst_ip': { name: 'ip (dst)', type: 'dst_ip', val: '@no_proxy_dst_ip_v4' },
					'mac': { name: 'mac (src)', type: 'src_mac', val: '@no_proxy_src_mac' },
					'ports': { name: 'ports (dst)', type: 'dst_port', val: (type === 'tcp_rule') ? '@no_proxy_dst_tcp_ports' : '@no_proxy_dst_udp_ports' }
				};
				const btnGroup = E('div', { 'style': 'display: flex; flex-wrap: wrap; gap: 4px; margin-top: 8px; align-items: center;' }, [
					E('small', { 'style': 'margin-right: 5px; color: #888;' }, _('Quick add:'))
				]);
				const bgColors = {
					'dst_ip': '#2196F3',
					'src_ip': '#2196F3',
					'custom': '#2196F3',
					'src_mac': '#9C27B0',
					'dst_port': '#FF9800'
				};
				Object.keys(presets).forEach(function(k) {
					const p = presets[k];
					const bgColor = bgColors[p.type] || '#607d8b';
					const btnStyle = 'padding: 0 6px; font-size: 0.75rem; height: 22px; line-height: 22px; opacity: 0.9; margin-bottom: 4px; border: none; color: #fff; border-radius: 3px; cursor: pointer; background-color: ' + bgColor + ';';

					btnGroup.appendChild(E('button', {
						'type': 'button',
						'style': btnStyle,
						'title': p.val,
						'click': ui.createHandlerFn(self, function() {
							const sid = uci.add('flowproxy', type);
							uci.set('flowproxy', sid, 'enabled', '1');
							uci.set('flowproxy', sid, 'match_type', p.type);
							uci.set('flowproxy', sid, 'match_value', p.val);
							uci.set('flowproxy', sid, 'action', 'return');
							uci.set('flowproxy', sid, 'counter', '0');
							return m.load().then(function() {
								return refreshTable();
							});
						})
					}, [ E('em', { 'class': 'icon-plus' }), ' ', p.name ]));
				});
				return btnGroup;
			};

			ss.render = function() {
				return form.TableSection.prototype.render.apply(ss).then(function(node) {
					node.id = 'flowproxy-table-' + type;
					const titleEl = node.querySelector('h3');
					if (titleEl) {
						titleEl.style.display = 'block';
						const val = uci.get('flowproxy', 'global', switch_opt);
						const headerRow = E('div', { 'style': 'display: flex; align-items: center; gap: 10px;' }, [
							E('span', {}, title),
							E('div', { 'style': 'font-size: 0.8em; font-weight: normal; display: inline-flex; align-items: center; gap: 5px; color: #666;' }, [
								E('input', {
									'type': 'checkbox',
									'style': 'width: 16px; height: 18px; cursor: pointer;',
									'checked': (val !== '0') ? 'checked' : null,
									'change': function(ev) {
										uci.set('flowproxy', 'global', switch_opt, ev.target.checked ? '1' : '0');
										ui.addTimeLimitedNotification(null, E('p', _('Master switch updated.')), 3000, 'info');
									}
								}),
								E('span', {}, _('enable protocol'))
							])
						]);
						dom.content(titleEl, [ headerRow, createTemplateButtons() ]);
					}
					return node;
				});
			};

			ss.renderSectionAdd = function(extra_class) {
				const node = form.TableSection.prototype.renderSectionAdd.apply(this, [extra_class]);
				const label = (type === 'tcp_rule') ? 'TCP' : 'UDP';
				const addBtn = node.querySelector('.cbi-button-add');
				if (addBtn) addBtn.textContent = _('Add rule');
				const resetBtn = E('button', {
					'type': 'button',
					'class': 'cbi-button cbi-button-reset',
					'style': 'margin-left: 10px; border: 1px solid #cc0000; color: #cc0000;',
					'click': ui.createHandlerFn(self, function() {
						if (window.confirm(_('this will delete ALL current %s rules and generate default templates. are you sure?').format(label))) {
							uci.sections('flowproxy', type).forEach(function(r) { uci.remove('flowproxy', r['.name']); });
							const defs = [
								{ t: 'src_mac', v: '@no_proxy_src_mac' },
								{ t: 'dst_ip', v: '@private_dst_ip_v4' },
								{ t: 'dst_ip', v: '@chnroute_dst_ip_v4' }
							];
							if (type === 'tcp_rule') defs.push({ t: 'dst_port', v: '@no_proxy_dst_tcp_ports' });
							else if (type === 'udp_rule') defs.push({ t: 'dst_port', v: '@no_proxy_dst_udp_ports' });
							defs.forEach(function(r) {
								const sid = uci.add('flowproxy', type);
								uci.set('flowproxy', sid, 'enabled', '1');
								uci.set('flowproxy', sid, 'match_type', r.t);
								uci.set('flowproxy', sid, 'match_value', r.v);
								uci.set('flowproxy', sid, 'action', 'return');
								uci.set('flowproxy', sid, 'counter', '0');
							});
							return m.load().then(function() {
								return refreshTable();
							});
						}
					})
				}, [ E('em', { 'class': 'icon-reload' }), ' ', _('reset %s templates').format(label) ]);
				node.appendChild(resetBtn);
				return node;
			};

			ss.option(form.Flag, 'enabled', _('Enabled')).width = '8%';
			const match_type = ss.option(form.ListValue, 'match_type', _('Match Type'));
			match_type.value('dst_ip', 'dest ip');
			match_type.value('src_ip', 'src ip');
			match_type.value('src_mac', 'src mac');
			match_type.value('dst_port', 'dest port');
			match_type.value('src_port', 'src port');
			match_type.value('custom', 'custom (raw)');
			match_type.default = 'dst_ip';
			match_type.rmempty = false;
			match_type.width = '15%';

			const match_value = ss.option(form.Value, 'match_value', _('Match Value'));
			match_value.rmempty = false;
			match_value.width = '45%';
			nftsets.forEach(function(setName) { match_value.value(setName); });
			match_value.validate = function(sid, val) {
				if (!val || val === '') return _('Expecting: %s').format(_('Match Value'));

				let curType = match_type.formvalue(sid);
				if (!curType) {
					const typeEl = document.querySelector('[name="cbid.flowproxy.' + sid + '.match_type"]');
					if (typeEl && typeEl.value) curType = typeEl.value;
				}
				if (!curType) curType = uci.get('flowproxy', sid, 'match_type');

				if (val.match(/^@/)) {
					const setName = val.substring(1);
					const section = uci.get('flowproxy', setName);
					const setType = (section && section['.type'] === 'nftset') ? uci.get('flowproxy', setName, 'type') : null;
					if (!setType) return true;

					let expectedType = '';
					if (curType === 'dst_ip' || curType === 'src_ip') expectedType = 'ipv4_addr';
					else if (curType === 'src_mac') expectedType = 'ether_addr';
					else if (curType === 'dst_port' || curType === 'src_port') expectedType = 'inet_service';

					if (expectedType && setType !== expectedType && curType !== 'custom') {
						return _('Set type mismatch: expected %s, got %s').format(expectedType, setType);
					}
					return true;
				}

				switch (curType) {
					case 'dst_ip':
					case 'src_ip':
						if (!val.match(/^([0-9]{1,3}\.){3}[0-9]{1,3}(\/[0-9]{1,2})?$/)) return _('Invalid IPv4 address or CIDR');
						break;
					case 'src_mac':
						if (!val.match(/^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$/)) return _('Invalid MAC address');
						break;
					case 'dst_port':
					case 'src_port':
						if (!val.match(/^[0-9]+(-[0-9]+)?$/)) return _('Invalid port or range');
						break;
				}
				return true;
			};

			match_type.onchange = function(ev, sid) {
				const value_input = m.lookupOption('match_value', sid)[0];
				if (value_input) {
					window.setTimeout(function() {
						const el = document.getElementById(value_input.cbid(sid));
						if (el) {
							const inputEl = (el.tagName === 'INPUT') ? el : el.querySelector('input');
							if (inputEl) {
								inputEl.dispatchEvent(new CustomEvent('change', { bubbles: true }));
								inputEl.dispatchEvent(new CustomEvent('blur', { bubbles: true }));
								inputEl.dispatchEvent(new CustomEvent('input', { bubbles: true }));
							}
						}
					}, 0);
				}
			};

			ss.option(form.Flag, 'counter', _('Counter')).width = '8%';
			o = ss.option(form.ListValue, 'action', _('Action'));
			o.value('return', 'return');
			o.value('accept', 'accept');
			o.value('drop', 'drop');
			o.default = 'return';
			o.width = '12%';
		};
		setupRuleTable('tcp_rule', _('TCP Matching Rules'), 'tcp_enabled');
		setupRuleTable('udp_rule', _('UDP Matching Rules'), 'udp_enabled');

		// --- Lists ---
		const predefined = [
			{ id: 'no_proxy_src_mac', name: _('no_proxy_src_mac'), type: 'macaddr' },
			{ id: 'no_proxy_src_ip_v4', name: _('no_proxy_src_ip_v4'), type: 'or(ip4addr, cidr4)' },
			{ id: 'no_proxy_dst_ip_v4', name: _('no_proxy_dst_ip_v4'), type: 'or(ip4addr, cidr4)' },
			{ id: 'no_proxy_dst_tcp_ports', name: _('no_proxy_dst_tcp_ports'), type: 'or(port, portrange)' },
			{ id: 'no_proxy_dst_udp_ports', name: _('no_proxy_dst_udp_ports'), type: 'or(port, portrange)' }
		];
		predefined.forEach(function(p) {
			const sl = s.taboption('lists', form.SectionValue, '_list_' + p.id, form.NamedSection, p.id, 'nftset', p.name + ' (@' + p.id + ')');
			sl.subsection.option(form.Flag, 'enabled', _('Enabled')).default = '1';
			sl.subsection.option(form.DynamicList, 'elements', _('Elements')).datatype = p.type;
		});

		const spriv = s.taboption('lists', form.SectionValue, '_list_priv', form.NamedSection, 'private_dst_ip_v4', 'nftset', _('private_dst_ip_v4') + ' (@private_dst_ip_v4)');
		spriv.subsection.option(form.Flag, 'enabled', _('Enabled')).default = '1';
		spriv.subsection.option(form.Flag, 'auto_generate', _('auto_generate')).default = '1';
		o = spriv.subsection.option(form.DynamicList, 'elements', _('elements'));
		o.datatype = 'cidr4';
		o.depends('auto_generate', '0');

		const sc = s.taboption('lists', form.SectionValue, '_list_chnroute', form.NamedSection, 'chnroute_dst_ip_v4', 'nftset', _('chnroute_dst_ip_v4') + ' (@chnroute_dst_ip_v4)');
		sc.subsection.option(form.Flag, 'enabled', _('Enabled')).default = '1';
		o = sc.subsection.option(form.Value, 'file_path', _('File Path'));
		o.default = '/usr/share/flowproxy/chnroute.txt';
		o.render = function() {
			return form.Value.prototype.render.apply(this, arguments).then(function(node) {
				const resNode = E('span', { 'style': 'margin-left: 10px; font-weight: bold; color: #666;', 'id': 'line-count-status' }, [ '...' ]);
				const input = node.querySelector('input');
				if (input) input.parentNode.appendChild(resNode);
				return node;
			});
		};
		sc.subsection.option(form.Value, 'download_url', _('Download URL'));
		o = sc.subsection.option(form.Button, '_download', _('Update Chnroute'));
		o.inputstyle = 'apply';
		o.onclick = function(ev, sid) {
			const urlOpt = m.lookupOption('download_url', sid)[0];
			const url = urlOpt ? urlOpt.formvalue(sid) : uci.get('flowproxy', sid, 'download_url');
			const pathOpt = m.lookupOption('file_path', sid)[0];
			const path = (pathOpt ? pathOpt.formvalue(sid) : uci.get('flowproxy', sid, 'file_path')) || '/usr/share/flowproxy/chnroute.txt';
			if (!url) {
				ui.addTimeLimitedNotification(null, E('p', _('Please set download_url first')), 5000, 'error');
				return;
			}
			ui.showModal(null, [ E('p', { 'class': 'spinning', 'id': 'download-msg' }, [ _('Downloading chnroute data...') ]) ]);
			return callUpdateChnroute(url, path).then(function(res) {
				const msgEl = document.getElementById('download-msg');
				if (res && res.success) {
					if (msgEl) {
						msgEl.classList.remove('spinning');
						dom.content(msgEl, [ _('Updated successfully.') ]);
					}
					const cn = document.getElementById('line-count-status');
					if (cn) dom.content(cn, [ _('(%d lines)').format(res.lines || 0) ]);
					window.setTimeout(ui.hideModal, 1200);
				} else {
					ui.hideModal();
					ui.addTimeLimitedNotification(null, E('p', (res && res.error) ? res.error : _('Download failed')), 6000, 'error');
				}
			}).catch(function(e) {
				ui.hideModal();
				ui.addTimeLimitedNotification(null, E('p', _('Error: %s').format(e.message || e)), 6000, 'error');
			});
		};

		const sg = s.taboption('lists', form.SectionValue, '_list_custom', form.GridSection, 'nftset', _('Custom nftables sets'));
		sg.subsection.addremove = true;
		sg.subsection.anonymous = false;
		sg.subsection.nodescription = true;
		sg.subsection.filter = function(sid) {
			const pre = predefined.map(function(p) { return p.id; });
			pre.push('private_dst_ip_v4', 'chnroute_dst_ip_v4');
			return pre.indexOf(sid) === -1;
		};
		sg.subsection.option(form.Flag, 'enabled', _('Enabled')).default = '1';
		o = sg.subsection.option(form.ListValue, 'type', _('Element Type'));
		o.value('ipv4_addr', 'IPv4 Address/CIDR');
		o.value('ether_addr', 'MAC Address');
		o.value('inet_service', 'Port/Service');
		o.default = 'ipv4_addr';
		sg.subsection.option(form.DynamicList, 'elements', _('Elements'));

		// --- Preview & Logs ---
		const sp = s.taboption('preview', form.SectionValue, '_preview_section', form.NamedSection, 'global', 'flowproxy');
		sp.subsection.tab('generated', _('Generated Config'));
		sp.subsection.tab('runtime', _('Live Runtime State'));

		o = sp.subsection.taboption('generated', form.DummyValue, '_preview_gen');
		o.render = function() {
			return E('div', { 'style': 'width:100%; box-sizing:border-box; margin-top: 10px;' }, [
				E('div', { 'style': 'margin-bottom: 10px;' }, [
					E('button', {
						'type': 'button',
						'class': 'btn cbi-button cbi-button-apply',
						'click': ui.createHandlerFn(self, function() {
							const el = document.getElementById('gen-code');
							if (!el) return;
							return copyTextToClipboard(el.textContent || '').then(function() {
								ui.addTimeLimitedNotification(null, E('p', _('Copied')), 3000, 'info');
							}).catch(function(e) {
								ui.addTimeLimitedNotification(null, E('p', _('Error: %s').format(e.message || e)), 5000, 'error');
							});
						})
					}, [ _('Copy Config') ]),
					' ',
					E('button', {
						'type': 'button',
						'class': 'btn cbi-button cbi-button-action',
						'click': ui.createHandlerFn(self, 'loadGeneratedPreview')
					}, [ _('Refresh Status') ])
				]),
				E('pre', { 'class': 'nft-code-view', 'id': 'gen-code' }, [ _('loading...') ])
			]);
		};

		o = sp.subsection.taboption('runtime', form.DummyValue, '_preview_run');
		o.render = function() {
			return E('div', { 'style': 'width:100%; box-sizing:border-box; margin-top: 10px;' }, [
				E('div', { 'style': 'margin-bottom: 10px;' }, [
					E('button', {
						'type': 'button',
						'class': 'btn cbi-button cbi-button-action',
						'click': ui.createHandlerFn(self, 'loadRuntimePreview')
					}, [ _('Refresh Status') ])
				]),
				E('pre', { 'class': 'nft-code-view', 'id': 'run-code' }, [ _('loading...') ])
			]);
		};

		o = s.taboption('logs', form.ListValue, 'log_level', _('Log Level'));
		o.value('debug');
		o.value('info');
		o.value('warn');
		o.value('error');
		o.default = 'info';
		s.taboption('logs', form.Value, 'log_size', _('Log Size (KB)')).datatype = 'uinteger';

		o = s.taboption('logs', form.DummyValue, '_log_view');
		o.render = function() {
			return E('div', { 'style': 'width:100%; box-sizing:border-box; margin-top: 15px;' }, [
				E('div', { 'style': 'margin-bottom: 5px; text-align: left;' }, [
					E('button', {
						'type': 'button',
						'class': 'btn cbi-button cbi-button-action',
						'click': ui.createHandlerFn(self, function() { return self.refreshLogs(true); })
					}, [ _('Refresh Logs') ]),
					E('button', {
						'type': 'button',
						'class': 'btn cbi-button cbi-button-reset',
						'style': 'margin-left: 10px;',
						'click': ui.createHandlerFn(self, function() {
							if (window.confirm(_('Clear logs?'))) {
								return callClearLogs().then(function() { return self.refreshLogs(true); });
							}
						})
					}, [ _('Clear Logs') ])
				]),
				E('textarea', { 'id': 'log-content', 'readonly': 'readonly' }, [ _('loading logs...') ])
			]);
		};

		return m.render().then(L.bind(function(node) {
			this._rootNode = node;
			this.applyStatusDom(status, node);

			const handleTabActivated = L.bind(function(tabName) {
				if (tabName === 'lists' && !listsLoaded) {
					listsLoaded = true;
					this.loadChnrouteCount();
				} else if (tabName === 'preview' && !previewLoaded) {
					previewLoaded = true;
					this.loadGeneratedPreview();
					this.loadRuntimePreview();
				} else if (tabName === 'logs' && !logsLoaded) {
					logsLoaded = true;
					this.refreshLogs(true);
				}
			}, this);

			// LuCI ui.js 派发的 cbi-tab-active 默认 bubbles=false，必须使用捕获阶段监听
			node.addEventListener('cbi-tab-active', function(ev) {
				const tabName = (ev && ev.detail && ev.detail.tab) ? String(ev.detail.tab) : '';
				if (tabName) handleTabActivated(tabName);
			}, true);

			// 兼容刷新页面后从 session 自动恢复到非首页 Tab 的初始渲染
			window.requestAnimationFrame(function() {
				node.querySelectorAll('[data-tab][data-tab-active="true"]').forEach(function(pane) {
					const tabName = pane.getAttribute('data-tab');
					if (tabName) handleTabActivated(tabName);
				});
			});

			poll.add(L.bind(function() {
				if (!document.body.contains(node)) return false;
				if (document.hidden) return;
				return this.refreshStatus(node);
			}, this), 5);

			return node;
		}, this));
	}
});
