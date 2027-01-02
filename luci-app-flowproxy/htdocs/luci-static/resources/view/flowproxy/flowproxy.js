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
	params: ['url', 'path'],
	expect: { }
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

	const tokenRex = /(#[^\n]*)|(\b(?:table|chain|set|elements|type|flags|interval|auto-merge)\b)|(\b(?:ip6?|tcp|udp|ether|meta|th|ct|icmpv6)\b)|(\b(?:saddr|daddr|sport|dport|mark|iifname|state)\b)|(\b(?:return|accept|drop|reject|redirect|counter)\b)|(@[\w_]+)|([{}])/g;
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
	_genLoading: false,
	_runLoading: false,
	_logsLoading: false,

	load: function() {
		return Promise.all([
			uci.load('flowproxy').catch(function() { return {}; }),
			network.getDevices().catch(function() { return []; }),
			L.resolveDefault(callGetStatus(), {}),
			network.getNetworks().catch(function() { return []; }),
			uci.load('firewall').catch(function() { return {}; })
		]);
	},

	applyStatusDom: function(status, node) {
		if (!status) return;
		const isRunning = (status.running == 1);
		const isDegraded = (status.degraded == 1);
		const isEnabled = (status.enabled == 1);
		const isDnsEnabled = (status.dns_proxy_enabled == 1);
		const isMonitorEnabled = (status.monitor_enabled == 1);
		const container = node || this._rootNode || document;

		const statusEl = container.querySelector('#service-status');
		if (statusEl) {
			const content = [];
			if (isRunning && isDegraded) {
				content.push(E('span', { 'class': 'fp-status-warn' }, [ _('degraded (direct fallback)') ]));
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
				content.push(E('span', { 'class': 'fp-status-ok' }, [ _('running') ]));
				content.push(' (' + ip + ':');
				content.push(E('span', { 'class': 'fp-status-warn' }, [ chains.join('+') || '-' ]));
				content.push(')');
				content.push(E('button', {
					'type': 'button',
					'class': 'btn cbi-button cbi-button-apply',
					'style': 'margin-left: 10px;',
					'click': ui.createHandlerFn(this, 'handleRestart')
				}, [ _('Restart') ]));
			} else if (!isEnabled) {
				content.push(E('span', { 'class': 'fp-status-muted' }, [ _('not enabled') ]));
			} else {
				content.push(E('span', { 'class': 'fp-status-err' }, [ _('stopped') ]));
			}
			dom.content(statusEl, content);
		}

		const dnsEl = container.querySelector('#dns-status');
		if (dnsEl) {
			const dcontent = [];
			if (!isDnsEnabled || (!isEnabled && !isRunning)) {
				dcontent.push(E('span', { 'class': 'fp-status-muted' }, [ _('not enabled') ]));
			} else if (status.dns_running == 1) {
				const dip = status.proxy_server_ip_addr || '-';
				const port = status.proxy_server_dns_port || '53';
				dcontent.push(E('span', { 'class': 'fp-status-ok' }, [ _('running') ]));
				dcontent.push(' (' + dip + ':');
				dcontent.push(E('span', { 'class': 'fp-status-warn' }, [ port ]));
				if (status.dns_hijack_active == 1) {
					dcontent.push(' + ' + _('port 53 hijack'));
				}
				dcontent.push(')');
			} else if (isRunning && isDegraded) {
				dcontent.push(E('span', { 'class': 'fp-status-warn' }, [ _('degraded (direct fallback)') ]));
			} else {
				dcontent.push(E('span', { 'class': 'fp-status-err' }, [ _('stopped') ]));
			}
			dom.content(dnsEl, dcontent);
		}

		const wdEl = container.querySelector('#watchdog-status');
		if (wdEl) {
			const wcontent = [];
			if (!isMonitorEnabled || (!isEnabled && !isRunning)) {
				wcontent.push(E('span', { 'class': 'fp-status-muted' }, [ _('not enabled') ]));
			} else if (!isRunning) {
				wcontent.push(E('span', { 'class': 'fp-status-err' }, [ _('stopped') ]));
			} else if (status.watchdog_running == 1 && isDegraded) {
				const wip = status.proxy_server_ip_addr || '-';
				const interval = status.monitor_interval || 5;
				wcontent.push(E('span', { 'class': 'fp-status-warn' }, [ _('degraded (direct fallback)') ]));
				wcontent.push(' (' + wip + '/');
				wcontent.push(E('span', { 'class': 'fp-status-warn' }, [ interval + 's' ]));
				wcontent.push(')');
			} else if (status.watchdog_running == 1) {
				const wip = status.proxy_server_ip_addr || '-';
				const interval = status.monitor_interval || 5;
				wcontent.push(E('span', { 'class': 'fp-status-ok' }, [ _('running') ]));
				wcontent.push(' (' + wip + '/');
				wcontent.push(E('span', { 'class': 'fp-status-warn' }, [ interval + 's' ]));
				wcontent.push(')');
			} else {
				wcontent.push(E('span', { 'class': 'fp-status-err' }, [ _('not running') ]));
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
		if (this._logsLoading) return Promise.resolve();
		this._logsLoading = true;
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
		}, this)).finally(L.bind(function() {
			this._logsLoading = false;
		}, this));
	},

	loadGeneratedPreview: function() {
		if (this._genLoading) return Promise.resolve();
		this._genLoading = true;
		const root = this._rootNode || document;
		const el = root.querySelector('#gen-code');
		if (el) dom.content(el, E('em', {}, _('loading...')));
		return L.resolveDefault(callGenerateNftConfig(), { config: '' }).then(L.bind(function(res) {
			const target = (this._rootNode || document).querySelector('#gen-code');
			if (target)
				dom.content(target, renderHighlightedNft(res ? res.config : ''));
		}, this)).finally(L.bind(function() {
			this._genLoading = false;
		}, this));
	},

	loadRuntimePreview: function() {
		if (this._runLoading) return Promise.resolve();
		this._runLoading = true;
		const root = this._rootNode || document;
		const el = root.querySelector('#run-code');
		if (el) dom.content(el, E('em', {}, _('loading...')));
		return L.resolveDefault(callGetRuntimeConfig(), { runtime: '' }).then(L.bind(function(res) {
			const target = (this._rootNode || document).querySelector('#run-code');
			if (target)
				dom.content(target, renderHighlightedNft(res ? res.runtime : ''));
		}, this)).finally(L.bind(function() {
			this._runLoading = false;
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
				dom.content(target, (res && res.exists) ? [ _('%d entries').format(res.lines || 0) ] : [ _('n/a') ]);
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

		m = new form.Map('flowproxy', _('FlowProxy'),
			_('Traffic diversion based on nftables rules. The service will automatically start/stop when you click "Save & Apply".'));

		if (!document.getElementById('flowproxy-style')) {
			const css = [
				'.fp-status-ok { color: #16a34a; font-weight: bold; }',
				'.fp-status-warn { color: #ea580c; font-weight: bold; }',
				'.fp-status-err { color: #dc2626; font-weight: bold; }',
				'.fp-status-muted { color: #888888; }',
				'.fp-hint { margin: 4px 0 12px 0; color: #666666; font-size: 0.9em; line-height: 1.5; }',
				'.fp-group-header { margin: 16px 0 8px 0; padding: 10px 0 4px 0; border-top: 1px solid rgba(128, 128, 128, 0.22); font-size: 0.92em; font-weight: 600; color: #4b5563; letter-spacing: 0.02em; display: flex; justify-content: space-between; align-items: center; }',
				'.fp-desc-toggle { font-size: 0.85em; font-weight: normal; color: #666666; display: inline-flex; align-items: center; gap: 5px; cursor: pointer; user-select: none; }',
				'.fp-desc-toggle input { margin: 0; cursor: pointer; }',
				'.fp-hide-desc [data-tab="settings"] .cbi-value-description, .fp-hide-desc [data-tab="advanced"] .cbi-value-description { display: none !important; }',
				'.fp-unit-suffix { margin-left: 8px; color: #666666; font-size: 0.9em; vertical-align: middle; }',
				'#cbi-flowproxy-global-enabled > .cbi-value-title, #cbi-flowproxy-global-dns_proxy_enabled > .cbi-value-title, #cbi-flowproxy-global-monitor_enabled > .cbi-value-title { font-weight: 600; }',
				'#log-content { width: 100% !important; height: 60vh; min-height: 400px; font-family: monospace; font-size: 12px; background: #f5f5f5; color: #333; border: 1px solid #ccc; padding: 10px; resize: vertical; border-radius: 4px; box-sizing: border-box; }',
				'.nft-code-view { background: #f5f5f5; color: #333333; padding: 15px; font-family: monospace; font-size: 12px; overflow-x: auto; white-space: pre-wrap; width: 100%; border: 1px solid #cccccc; border-radius: 4px; box-sizing: border-box; max-height: 70vh; }',
				'.nft-comment { color: #777777; font-style: italic; } .nft-keyword { color: #a626a1; font-weight: bold; } .nft-proto { color: #4078f2; } .nft-match { color: #986801; } .nft-action { color: #e45649; font-weight: bold; } .nft-variable { color: #50a14f; font-weight: bold; }',
				'.cbi-section-table-titles th[data-sortable-row]::after, .cbi-section-table-titles th[data-sortable-row]::before { display: none !important; }',
				'.cbi-section-table-titles th[data-sortable-row] { pointer-events: none !important; cursor: default !important; }',
				'@media (prefers-color-scheme: dark) {',
				'  .fp-hint, .fp-unit-suffix, .fp-desc-toggle { color: #94a3b8; }',
				'  .fp-group-header { color: #cbd5e1; }',
				'  #log-content, .nft-code-view { background: #0f172a; color: #e2e8f0; border-color: #334155; }',
				'  .nft-comment { color: #94a3b8; } .nft-keyword { color: #c084fc; } .nft-proto { color: #60a5fa; } .nft-match { color: #fbbf24; } .nft-action { color: #f87171; } .nft-variable { color: #4ade80; }',
				'}',
				'[data-darkmode="true"] .fp-hint, [data-theme="dark"] .fp-hint, .dark .fp-hint, [data-darkmode="true"] .fp-unit-suffix, [data-theme="dark"] .fp-unit-suffix, .dark .fp-unit-suffix, [data-darkmode="true"] .fp-desc-toggle, [data-theme="dark"] .fp-desc-toggle, .dark .fp-desc-toggle { color: #94a3b8; }',
				'[data-darkmode="true"] .fp-group-header, [data-theme="dark"] .fp-group-header, .dark .fp-group-header { color: #cbd5e1; }',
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
		s.tab('advanced', _('Advanced'));
		s.tab('preview', _('Preview'));
		s.tab('logs', _('Log'));

		// --- Settings ---
		let showDesc = false;
		try { showDesc = (window.localStorage.getItem('flowproxy_show_desc') === '1'); } catch (e) {}

		const setShowDesc = function(enabled) {
			showDesc = !!enabled;
			try { window.localStorage.setItem('flowproxy_show_desc', showDesc ? '1' : '0'); } catch (e) {}
			const root = self._rootNode || document.querySelector('#maincontent');
			if (root) {
				root.classList.toggle('fp-hide-desc', !showDesc);
				root.querySelectorAll('.fp-desc-toggle-cb').forEach(function(cb) {
					if (cb.checked !== showDesc) cb.checked = showDesc;
				});
			}
		};

		const createDescToggle = function() {
			return E('label', { 'class': 'fp-desc-toggle' }, [
				E('input', {
					'type': 'checkbox',
					'class': 'fp-desc-toggle-cb',
					'checked': showDesc ? 'checked' : null,
					'change': function(ev) { setShowDesc(ev.target.checked); }
				}),
				E('span', {}, [ _('Show field descriptions') ])
			]);
		};

		const addGroupHeader = function(id, label, withDescToggle, isFirst) {
			const hdr = s.taboption('settings', form.DummyValue, id);
			hdr.render = function() {
				const children = [ E('span', {}, [ label ]) ];
				if (withDescToggle) children.push(createDescToggle());
				const attrs = { 'class': 'fp-group-header' };
				if (isFirst) attrs.style = 'margin-top: 4px; border-top: none; padding-top: 4px;';
				return E('div', attrs, children);
			};
		};

		addGroupHeader('_group_status', _('Running Status'), false, true);

		o = s.taboption('settings', form.DummyValue, '_service_status', _('FlowProxy'));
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

		const attachUnitSuffix = function(opt, unitText) {
			opt.render = function() {
				return form.Value.prototype.render.apply(this, arguments).then(function(node) {
					const input = node.querySelector('input');
					if (input && input.parentNode) {
						input.parentNode.appendChild(E('span', { 'class': 'fp-unit-suffix' }, [ unitText ]));
					}
					return node;
				});
			};
		};

		addGroupHeader('_group_basic', _('Basic Settings'), true);

		const enabledOpt = s.taboption('settings', form.Flag, 'enabled', _('Enable FlowProxy'),
			_('Start or stop traffic diversion after saving and applying.'));
		enabledOpt.rmempty = false;

		o = s.taboption('settings', form.Value, 'proxy_server_ip_addr', _('Proxy server IP address'),
			_('IPv4 address of the LAN or WAN-side proxy gateway. Must be in a local interface subnet.'));
		o.datatype = 'ip4addr';
		o.rmempty = true;
		o.placeholder = '192.168.1.254';

		o = s.taboption('settings', form.MultiValue, 'proxy_interfaces', _('Active interfaces'),
			_('Select logical interfaces where diversion rules apply. Leave empty to apply to all non-WAN interfaces. DNS redirection still applies globally to dnsmasq.'));
		o.rmempty = true;
		o.placeholder = _('Auto (all non-WAN interfaces)');
		const wanZoneIfaces = {};
		uci.sections('firewall', 'zone', function(z) {
			if (z.name && /^wan/i.test(String(z.name))) {
				const nets = Array.isArray(z.network) ? z.network : (z.network ? String(z.network).split(/\s+/) : []);
				for (let wi = 0; wi < nets.length; wi++) {
					if (nets[wi]) wanZoneIfaces[nets[wi]] = true;
				}
			}
		});
		const addedIfaceMap = {};
		for (let i = 0; i < ifaces.length; i++) {
			const ifName = ifaces[i].getName();
			if (!ifName || ifName === 'loopback' || wanZoneIfaces[ifName]) continue;
			const l3Dev = ifaces[i].getL3Device ? ifaces[i].getL3Device() : null;
			const devName = (l3Dev && l3Dev.getName) ? l3Dev.getName() : '';
			const label = (devName && devName !== ifName) ? (ifName + ' [' + devName + ']') : ifName;
			o.value(ifName, label);
			addedIfaceMap[ifName] = true;
		}
		const savedProxyIfaces = uci.get('flowproxy', 'global', 'proxy_interfaces');
		const savedList = Array.isArray(savedProxyIfaces) ? savedProxyIfaces : (savedProxyIfaces ? [savedProxyIfaces] : []);
		for (let si = 0; si < savedList.length; si++) {
			const sName = savedList[si];
			if (sName && !addedIfaceMap[sName]) {
				o.value(sName, sName);
				addedIfaceMap[sName] = true;
			}
		}

		o = s.taboption('settings', form.ListValue, 'ipv6_mode', _('IPv6 Handling'),
			_('Control IPv6 DNS responses or forwarding to prevent overseas IPv6 traffic from bypassing IPv4 diversion.'));
		o.value('ignore', _('Do not modify IPv6'));
		o.value('filter_aaaa', _('Filter AAAA DNS responses'));
		o.value('reject_wan', _('Reject public IPv6 forwarding and filter AAAA'));
		o.default = 'ignore';
		o.rmempty = false;

		addGroupHeader('_group_dns', _('DNS Redirection'));

		const dnsProxyOpt = s.taboption('settings', form.Flag, 'dns_proxy_enabled', _('Force upstream DNS to proxy server'),
			_('Redirect dnsmasq upstream DNS to the proxy server. Automatically restored on stop or failover.'));
		dnsProxyOpt.rmempty = false;

		o = s.taboption('settings', form.Value, 'proxy_server_dns_port', _('Proxy server DNS port'),
			_('UDP/TCP DNS listening port on the proxy server.'));
		o.datatype = 'port';
		o.default = '53';
		o.rmempty = false;

		o = s.taboption('settings', form.Flag, 'dns_hijack', _('Force DNS redirect'),
			_('Redirect port 53 DNS queries from active interfaces to local dnsmasq. Excludes the proxy server IP.'));
		o.default = '0';
		o.rmempty = false;

		o = s.taboption('settings', form.Flag, 'fakeip_enabled', _('FakeIP mode'),
			_('Enable if the proxy server uses FakeIP. Forces FakeIP range traffic to the proxy before bypass rules and disables local dnsmasq cache when DNS redirection is enabled.'));
		o.default = '0';
		o.rmempty = false;

		o = s.taboption('settings', form.Value, 'fakeip_range', _('FakeIP range'),
			_('IPv4 CIDR pool assigned by the proxy server in FakeIP mode.'));
		o.datatype = 'cidr4';
		o.default = '198.18.0.0/15';
		o.placeholder = '198.18.0.0/15';
		o.rmempty = false;
		o.depends('fakeip_enabled', '1');

		addGroupHeader('_group_monitor', _('Proxy Availability Monitoring'));

		const monitorOpt = s.taboption('settings', form.Flag, 'monitor_enabled', _('Enable proxy server monitoring'),
			_('Periodically probe the proxy server and fall back to direct routing on failure.'));
		monitorOpt.default = '0';
		monitorOpt.rmempty = false;

		o = s.taboption('settings', form.Value, 'monitor_interval', _('Probe interval'),
			_('Interval between availability probes.'));
		o.datatype = 'and(uinteger,min(2))';
		o.default = '5';
		o.rmempty = false;
		o.depends('monitor_enabled', '1');
		attachUnitSuffix(o, _('seconds'));

		o = s.taboption('settings', form.Value, 'monitor_fail_threshold', _('Failure threshold'),
			_('Consecutive probe failures required before falling back to direct routing.'));
		o.datatype = 'and(uinteger,min(1))';
		o.default = '3';
		o.rmempty = false;
		o.depends('monitor_enabled', '1');
		attachUnitSuffix(o, _('times'));

		o = s.taboption('settings', form.Value, 'monitor_recover_threshold', _('Recovery threshold'),
			_('Consecutive probe successes required before restoring proxy diversion.'));
		o.datatype = 'and(uinteger,min(1))';
		o.default = '2';
		o.rmempty = false;
		o.depends('monitor_enabled', '1');
		attachUnitSuffix(o, _('times'));

		o = s.taboption('settings', form.Flag, 'monitor_dns_check', _('Probe proxy DNS service'),
			_('Also probe UDP DNS availability on the configured proxy DNS port when DNS redirection is enabled.'));
		o.default = '0';
		o.rmempty = false;
		o.depends('monitor_enabled', '1');

		enabledOpt.onchange = function(ev, sid, value) {
			if (value === '1') return;
			const root = self._rootNode || document;
			[dnsProxyOpt, monitorOpt].forEach(function(opt) {
				const wrap = document.getElementById(opt.cbid(sid));
				const cb = (wrap && wrap.querySelector('input[type="checkbox"]')) ||
					root.querySelector('input[type="checkbox"][name="' + opt.cbid(sid) + '"]');
				if (cb && cb.checked) {
					cb.checked = false;
					cb.dispatchEvent(new Event('change', { bubbles: true }));
				}
			});
			m.checkDepends();
		};

		m.save = function() {
			const enabled = s.formvalue('global', 'enabled') || uci.get('flowproxy', 'global', 'enabled');
			if (enabled === '1') {
				const tcpEnabled = uci.get('flowproxy', 'global', 'tcp_enabled');
				const udpEnabled = uci.get('flowproxy', 'global', 'udp_enabled');
				if (tcpEnabled === '0' && udpEnabled === '0') {
					ui.addTimeLimitedNotification(null, E('p', _('At least one of TCP or UDP diversion must be enabled.')), 6000, 'danger');
					return Promise.reject(new Error('Both TCP and UDP disabled'));
				}

				const ipVal = s.formvalue('global', 'proxy_server_ip_addr') || uci.get('flowproxy', 'global', 'proxy_server_ip_addr');
				const ifaceVal = uci.get('flowproxy', 'global', 'interface') || 'auto';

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

		// --- Rules ---
		o = s.taboption('rules', form.DummyValue, '_rules_hint');
		o.render = function() {
			return E('div', { 'class': 'fp-hint' }, [
				_('Rules are matched from top to bottom. Unmatched traffic is forwarded to the proxy server by default.')
			]);
		};

		const nftsets = uci.sections('flowproxy', 'nftset').map(function(ss) { return '@' + ss['.name']; });

		const setupRuleTable = function(type, title, switch_opt) {
			const label = (type === 'tcp_rule') ? 'TCP' : 'UDP';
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
					'priv': { name: _('Private IP'), type: 'dst_ip', val: '@private_dst_ip_v4', action: 'return' },
					'china': { name: _('China Mainland IP'), type: 'dst_ip', val: '@chnroute_dst_ip_v4', action: 'return' },
					'src_ip': { name: _('Bypass Source IP'), type: 'src_ip', val: '@no_proxy_src_ip_v4', action: 'return' },
					'dst_ip': { name: _('Bypass Destination IP'), type: 'dst_ip', val: '@no_proxy_dst_ip_v4', action: 'return' },
					'mac': { name: _('Bypass Source MAC'), type: 'src_mac', val: '@no_proxy_src_mac', action: 'return' },
					'ports': { name: _('Bypass Destination Ports'), type: 'dst_port', val: (type === 'tcp_rule') ? '@no_proxy_dst_tcp_ports' : '@no_proxy_dst_udp_ports', action: 'return' }
				};
				if (type === 'udp_rule') {
					presets['quic'] = { name: _('Drop QUIC 443'), type: 'dst_port', val: '443', action: 'drop' };
				}
				const btnGroup = E('div', { 'style': 'display: flex; flex-wrap: wrap; gap: 4px; margin-top: 8px; align-items: center;' }, [
					E('small', { 'style': 'margin-right: 5px; color: #888;' }, _('Quick add:'))
				]);
				const bgColors = {
					'dst_ip': '#2196F3',
					'src_ip': '#2196F3',
					'custom': '#2196F3',
					'src_mac': '#9C27B0',
					'dst_port': '#FF9800',
					'drop': '#E53935'
				};
				Object.keys(presets).forEach(function(k) {
					const p = presets[k];
					const bgColor = (p.action === 'drop') ? bgColors.drop : (bgColors[p.type] || '#607d8b');
					const btnStyle = 'padding: 0 8px; font-size: 0.75rem; height: 22px; line-height: 22px; opacity: 0.9; margin-bottom: 4px; border: none; color: #fff; border-radius: 3px; cursor: pointer; background-color: ' + bgColor + ';';

					btnGroup.appendChild(E('button', {
						'type': 'button',
						'style': btnStyle,
						'title': p.val + ' -> ' + p.action,
						'click': ui.createHandlerFn(self, function() {
							const sid = uci.add('flowproxy', type);
							uci.set('flowproxy', sid, 'enabled', '1');
							uci.set('flowproxy', sid, 'match_type', p.type);
							uci.set('flowproxy', sid, 'match_value', p.val);
							uci.set('flowproxy', sid, 'action', p.action || 'return');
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
						const headerRow = E('div', { 'style': 'display: flex; align-items: center; gap: 12px;' }, [
							E('span', {}, title),
							E('label', { 'style': 'font-size: 0.8em; font-weight: normal; display: inline-flex; align-items: center; gap: 5px; color: #666; cursor: pointer;' }, [
								E('input', {
									'type': 'checkbox',
									'style': 'margin: 0; cursor: pointer;',
									'checked': (val !== '0') ? 'checked' : null,
									'change': function(ev) {
										uci.set('flowproxy', 'global', switch_opt, ev.target.checked ? '1' : '0');
										ui.addTimeLimitedNotification(null, E('p', _('%s diversion switch updated. Click "Save & Apply" to take effect.').format(label)), 3500, 'info');
									}
								}),
								E('span', {}, _('Enable %s diversion').format(label))
							])
						]);
						dom.content(titleEl, [ headerRow, createTemplateButtons() ]);
					}
					return node;
				});
			};

			ss.renderSectionAdd = function(extra_class) {
				const node = form.TableSection.prototype.renderSectionAdd.apply(this, [extra_class]);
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
				}, [ E('em', { 'class': 'icon-reload' }), ' ', _('Reset %s default templates').format(label) ]);
				node.appendChild(resetBtn);
				return node;
			};

			ss.option(form.Flag, 'enabled', _('Enabled')).width = '8%';
			const match_type = ss.option(form.ListValue, 'match_type', _('Match Type'));
			match_type.value('dst_ip', _('Destination IP'));
			match_type.value('src_ip', _('Source IP'));
			match_type.value('src_mac', _('Source MAC'));
			match_type.value('dst_port', _('Destination Port'));
			match_type.value('src_port', _('Source Port'));
			match_type.value('custom', _('Custom Expression'));
			match_type.default = 'dst_ip';
			match_type.rmempty = false;
			match_type.width = '16%';

			const match_value = ss.option(form.Value, 'match_value', _('Match Value'));
			match_value.rmempty = false;
			match_value.width = '42%';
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
			o.value('return', _('Direct bypass'));
			o.value('proxy', _('Force proxy'));
			o.value('accept', _('Accept direct'));
			o.value('drop', _('Drop traffic'));
			o.default = 'return';
			o.width = '14%';
		};
		setupRuleTable('tcp_rule', _('TCP Matching Rules'), 'tcp_enabled');
		setupRuleTable('udp_rule', _('UDP Matching Rules'), 'udp_enabled');

		// --- Lists ---
		const slRoot = s.taboption('lists', form.SectionValue, '_lists_section', form.NamedSection, 'global', 'flowproxy');
		slRoot.subsection.tab('builtin', _('Built-in Lists'));
		slRoot.subsection.tab('bypass', _('Bypass Lists'));
		slRoot.subsection.tab('custom', _('Custom Sets'));

		// Built-in: China Mainland IP
		const sc = slRoot.subsection.taboption('builtin', form.SectionValue, '_list_chnroute', form.NamedSection, 'chnroute_dst_ip_v4', 'nftset',
			_('China Mainland IP'), _('Rule reference: %s').format('@chnroute_dst_ip_v4'));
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

		o = sc.subsection.option(form.Flag, 'auto_update', _('Enable scheduled update'));
		o.default = '0';
		o.rmempty = false;

		o = sc.subsection.option(form.Value, 'update_cron', _('Update schedule'),
			_('Standard 5-field cron expression. Takes effect after Save & Apply.'));
		o.value('0 4 * * 1', _('Every Monday 04:00'));
		o.value('0 4 * * *', _('Every day 04:00'));
		o.value('30 3 * * 0', _('Every Sunday 03:30'));
		o.value('0 4 1 * *', _('Monthly on day 1 04:00'));
		o.default = '0 4 * * 1';
		o.rmempty = false;
		o.depends('auto_update', '1');
		o.validate = function(sid, val) {
			if (!val) return _('Invalid cron expression');
			const parts = val.trim().split(/\s+/);
			if (parts.length !== 5) return _('Invalid cron expression');
			for (let i = 0; i < 5; i++) {
				if (!/^[0-9*,\/-]+$/.test(parts[i])) return _('Invalid cron expression');
			}
			return true;
		};

		o = sc.subsection.option(form.Button, '_download', _('Manual Update'));
		o.inputtitle = _('Update Now');
		o.inputstyle = 'apply';
		o.onclick = function(ev, sid) {
			const urlOpt = m.lookupOption('download_url', sid)[0];
			const url = urlOpt ? urlOpt.formvalue(sid) : uci.get('flowproxy', sid, 'download_url');
			const pathOpt = m.lookupOption('file_path', sid)[0];
			const path = (pathOpt ? pathOpt.formvalue(sid) : uci.get('flowproxy', sid, 'file_path')) || '/usr/share/flowproxy/chnroute.txt';
			if (!url) {
				ui.addTimeLimitedNotification(null, E('p', _('Please set download URL first')), 5000, 'error');
				return;
			}
			ui.showModal(null, [ E('p', { 'class': 'spinning', 'id': 'download-msg' }, [ _('Downloading chnroute data...') ]) ]);
			return callUpdateChnroute(url, path).then(function(res) {
				const msgEl = document.getElementById('download-msg');
				if (res && res.success) {
					if (msgEl) {
						msgEl.classList.remove('spinning');
						dom.content(msgEl, [ res.reloaded ? _('Updated successfully and reloaded rules.') : _('Updated successfully.') ]);
					}
					const cn = document.getElementById('line-count-status');
					if (cn) dom.content(cn, [ _('%d entries').format(res.lines || 0) ]);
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

		// Built-in: Private IP
		const spriv = slRoot.subsection.taboption('builtin', form.SectionValue, '_list_priv', form.NamedSection, 'private_dst_ip_v4', 'nftset',
			_('Private IP'), _('Rule reference: %s').format('@private_dst_ip_v4'));
		spriv.subsection.option(form.Flag, 'enabled', _('Enabled')).default = '1';
		spriv.subsection.option(form.Flag, 'auto_generate', _('Auto generate')).default = '1';
		o = spriv.subsection.option(form.DynamicList, 'elements', _('Elements'));
		o.datatype = 'cidr4';
		o.depends('auto_generate', '0');

		// Bypass Lists
		const predefined = [
			{ id: 'no_proxy_src_mac', name: _('Bypass Source MAC'), type: 'macaddr' },
			{ id: 'no_proxy_src_ip_v4', name: _('Bypass Source IP'), type: 'or(ip4addr, cidr4)' },
			{ id: 'no_proxy_dst_ip_v4', name: _('Bypass Destination IP'), type: 'or(ip4addr, cidr4)' },
			{ id: 'no_proxy_dst_tcp_ports', name: _('Bypass Destination TCP Ports'), type: 'or(port, portrange)' },
			{ id: 'no_proxy_dst_udp_ports', name: _('Bypass Destination UDP Ports'), type: 'or(port, portrange)' }
		];
		predefined.forEach(function(p) {
			const sl = slRoot.subsection.taboption('bypass', form.SectionValue, '_list_' + p.id, form.NamedSection, p.id, 'nftset',
				p.name, _('Rule reference: %s').format('@' + p.id));
			sl.subsection.option(form.Flag, 'enabled', _('Enabled')).default = '1';
			sl.subsection.option(form.DynamicList, 'elements', _('Elements')).datatype = p.type;
		});

		// Custom Sets
		const sg = slRoot.subsection.taboption('custom', form.SectionValue, '_list_custom', form.GridSection, 'nftset', _('Custom nftables sets'));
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
		o.value('ipv4_addr', _('IPv4 Address or CIDR'));
		o.value('ether_addr', _('MAC Address'));
		o.value('inet_service', _('Port or Range'));
		o.default = 'ipv4_addr';
		sg.subsection.option(form.DynamicList, 'elements', _('Elements'));

		// --- Advanced ---
		o = s.taboption('advanced', form.DummyValue, '_advanced_hint');
		o.render = function() {
			return E('div', { 'class': 'fp-group-header', 'style': 'margin-top: 4px; border-top: none;' }, [
				E('span', { 'style': 'font-weight: normal;' }, [ _('Low-level policy routing parameters. Default values work for most environments.') ]),
				createDescToggle()
			]);
		};

		o = s.taboption('advanced', form.Value, 'traffic_mark', _('Traffic Mark'),
			_('Packet fwmark value used to match policy routing rules.'));
		o.datatype = 'or(uinteger, hex)';
		o.default = '0x666';

		o = s.taboption('advanced', form.Value, 'routing_table', _('Routing Table ID'),
			_('Custom routing table ID holding the default route to the proxy server.'));
		o.datatype = 'and(uinteger,range(1, 4294967295))';
		o.default = '888';

		o = s.taboption('advanced', form.Value, 'rule_priority', _('Rule Priority'),
			_('Priority of the ip rule entry. Lower numbers are evaluated first.'));
		o.datatype = 'and(uinteger,range(0, 4294967295))';
		o.default = '10000';

		// --- Preview ---
		const sp = s.taboption('preview', form.SectionValue, '_preview_section', form.NamedSection, 'global', 'flowproxy');
		sp.subsection.tab('generated', _('Generated Config'));
		sp.subsection.tab('runtime', _('Live Runtime State'));

		o = sp.subsection.taboption('generated', form.DummyValue, '_preview_gen');
		o.render = function() {
			return E('div', { 'style': 'width:100%; box-sizing:border-box; margin-top: 10px;' }, [
				E('div', { 'class': 'fp-hint' }, [
					_('Preview is generated from saved configuration. Click "Save & Apply" first after making changes.')
				]),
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
					}, [ _('Refresh Config') ])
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
						'class': 'btn cbi-button cbi-button-apply',
						'click': ui.createHandlerFn(self, function() {
							const el = document.getElementById('run-code');
							if (!el) return;
							return copyTextToClipboard(el.textContent || '').then(function() {
								ui.addTimeLimitedNotification(null, E('p', _('Copied')), 3000, 'info');
							}).catch(function(e) {
								ui.addTimeLimitedNotification(null, E('p', _('Error: %s').format(e.message || e)), 5000, 'error');
							});
						})
					}, [ _('Copy State') ]),
					' ',
					E('button', {
						'type': 'button',
						'class': 'btn cbi-button cbi-button-action',
						'click': ui.createHandlerFn(self, 'loadRuntimePreview')
					}, [ _('Refresh State') ])
				]),
				E('pre', { 'class': 'nft-code-view', 'id': 'run-code' }, [ _('loading...') ])
			]);
		};

		// --- Logs ---
		o = s.taboption('logs', form.ListValue, 'log_level', _('Log Level'));
		o.value('debug');
		o.value('info');
		o.value('warn');
		o.value('error');
		o.default = 'info';

		o = s.taboption('logs', form.Value, 'log_size', _('Log Size'));
		o.datatype = 'uinteger';
		o.default = '1024';
		attachUnitSuffix(o, 'KB');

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
			node.classList.toggle('fp-hide-desc', !showDesc);
			this.applyStatusDom(status, node);

			const handleTabActivated = L.bind(function(tabName) {
				if (tabName === 'lists' || tabName === 'builtin') {
					this.loadChnrouteCount();
				} else if (tabName === 'preview') {
					this.loadGeneratedPreview();
					this.loadRuntimePreview();
				} else if (tabName === 'generated') {
					this.loadGeneratedPreview();
				} else if (tabName === 'runtime') {
					this.loadRuntimePreview();
				} else if (tabName === 'logs') {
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
					let parent = pane.parentElement;
					while (parent && parent !== node) {
						if (parent.hasAttribute('data-tab') && parent.getAttribute('data-tab-active') !== 'true')
							return;
						parent = parent.parentElement;
					}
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
