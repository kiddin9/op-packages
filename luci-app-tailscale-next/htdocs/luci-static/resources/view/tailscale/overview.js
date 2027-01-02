'use strict';
'require view';
'require rpc';
'require poll';
'require ui';
'require uci';

const callGetStatus = rpc.declare({
	object: 'luci.tailscale',
	method: 'get_status',
	expect: { }
});

const callServiceAction = rpc.declare({
	object: 'luci.tailscale',
	method: 'service_action',
	params: [ 'action' ]
});

const callDoLogin = rpc.declare({
	object: 'luci.tailscale',
	method: 'do_login',
	params: [ 'form_data' ]
});

const callDoLogout = rpc.declare({
	object: 'luci.tailscale',
	method: 'do_logout'
});

const callRunNetcheck = rpc.declare({
	object: 'luci.tailscale',
	method: 'run_netcheck',
	expect: { }
});

const DERP_REGIONS = {
	'1': 'NYC', '2': 'SFO', '3': 'SIN', '4': 'FRA', '5': 'SYD', '6': 'BLR',
	'7': 'NRT', '8': 'LHR', '9': 'DFW', '10': 'SEA', '11': 'MIA', '12': 'ORD',
	'13': 'MAD', '14': 'AMS', '15': 'WAW', '16': 'YUL', '17': 'LAX', '18': 'SCL',
	'19': 'DXB', '20': 'DEN', '21': 'JNB', '22': 'GRU', '23': 'DUB', '24': 'MAN',
	'25': 'HND', '26': 'YYZ'
};

function renderServiceState(st) {
	let text = _('Stopped');
	let color = 'red';

	if (st.status === 'not_installed') {
		text = _('Not Installed');
		color = 'red';
	} else if (st.status === 'logout') {
		text = _('Not Logged In');
		color = 'red';
	} else if (st.status === 'running') {
		if (st.process_state === 'unmanaged') {
			text = _('Running (Unmanaged)');
			color = 'orange';
		} else {
			text = _('Running');
			color = 'green';
		}
	} else if (st.process_state === 'unmanaged') {
		text = _('Running (Unmanaged)');
		color = 'orange';
	}

	if (st.pid)
		text += ' [PID: ' + st.pid + ']';

	return { text: text, color: color };
}

function formatControlServer(st) {
	const url = (st && st.control_server) ? String(st.control_server).trim() : '';
	if (!url)
		return _('Official Server');
	return url.replace(/^https?:\/\//, '');
}

function formatDerp(conn) {
	if (!conn || !conn.preferred_derp)
		return '-';
	const code = DERP_REGIONS[String(conn.preferred_derp)] || ('DERP-' + conn.preferred_derp);
	return conn.derp_latency ? (code + ' (' + conn.derp_latency + ')') : code;
}

function formatBytes(bytes) {
	const num = Number(bytes) || 0;
	if (num <= 0) return '-';
	const k = 1000;
	const units = [ 'B', 'KB', 'MB', 'GB', 'TB' ];
	const i = Math.min(units.length - 1, Math.floor(Math.log(num) / Math.log(k)));
	return parseFloat((num / Math.pow(k, i)).toFixed(2)) + ' ' + units[i];
}

function formatLastSeen(ts) {
	if (!ts) return '-';
	if (ts === '0001-01-01T00:00:00Z') return _('Now');
	const d = new Date(ts);
	if (isNaN(d.getTime())) return '-';
	const diff = Math.floor((Date.now() - d.getTime()) / 1000);
	if (diff < 60) return _('Just now');
	if (diff < 3600) return _('%d min ago').format(Math.floor(diff / 60));
	if (diff < 86400) return _('%d hr ago').format(Math.floor(diff / 3600));
	if (diff < 2592000) return _('%d day ago').format(Math.floor(diff / 86400));
	return d.toISOString().slice(0, 10);
}

function renderPeersTable(st) {
	const peers = (st && st.peers) ? st.peers : {};
	const ids = Object.keys(peers).sort(function(a, b) {
		const pa = peers[a], pb = peers[b];
		if (!!pa.online !== !!pb.online)
			return pa.online ? -1 : 1;
		return String(pa.hostname || '').localeCompare(String(pb.hostname || ''));
	});

	if (ids.length === 0)
		return E('div', { 'style': 'color:#666;' }, _('No peer devices found.'));

	return E('table', { 'class': 'table cbi-section-table' }, [
		E('tr', { 'class': 'tr table-titles' }, [
			E('th', { 'class': 'th' }, _('Status')),
			E('th', { 'class': 'th' }, _('Hostname')),
			E('th', { 'class': 'th' }, _('Tailscale IP')),
			E('th', { 'class': 'th' }, _('OS')),
			E('th', { 'class': 'th' }, _('Connection')),
			E('th', { 'class': 'th' }, _('RX')),
			E('th', { 'class': 'th' }, _('TX')),
			E('th', { 'class': 'th' }, _('Last Seen'))
		])
	].concat(ids.map(function(id) {
		const p = peers[id];
		const ips = Array.isArray(p.ips) ? p.ips : [];
		const ipNode = ips.length > 0
			? E('div', {}, ips.map(function(ip) { return E('div', { 'style': 'font-family:monospace; font-size:12px;' }, ip); }))
			: '-';
		const hostText = (p.hostname || '-') + (p.exit_node ? (' [' + _('Active Exit Node') + ']') : (p.exit_node_option ? (' [' + _('Exit Node') + ']') : ''));

		return E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td' }, E('span', {
				'style': 'font-weight:bold; color:' + (p.online ? 'green' : '#757575') + ';'
			}, p.online ? _('Online') : _('Offline'))),
			E('td', { 'class': 'td' }, hostText),
			E('td', { 'class': 'td' }, ipNode),
			E('td', { 'class': 'td' }, p.ostype || '-'),
			E('td', { 'class': 'td', 'style': 'font-family:monospace; font-size:12px;' }, p.linkadress || '-'),
			E('td', { 'class': 'td', 'style': 'font-family:monospace; font-size:12px;' }, formatBytes(p.rx)),
			E('td', { 'class': 'td', 'style': 'font-family:monospace; font-size:12px;' }, formatBytes(p.tx)),
			E('td', { 'class': 'td', 'style': 'white-space:nowrap;' }, formatLastSeen(p.lastseen))
		]);
	})));
}

function renderConnectivityBody(conn) {
	if (!conn || !conn.checked) {
		return E('div', { 'style': 'color:#666;' },
			_('No connectivity check data yet. Click Run Connectivity Check to probe NAT and DERP latency.'));
	}

	const items = [
		{ label: _('NAT Mapping Varies'), val: conn.varies ? _('Yes') : _('No'), ok: !conn.varies },
		{ label: 'IPv4', val: conn.ipv4 ? _('Yes') : _('No'), ok: !!conn.ipv4 },
		{ label: 'IPv6', val: conn.ipv6 ? _('Yes') : _('No'), ok: !!conn.ipv6 },
		{ label: 'UDP', val: conn.udp ? _('Yes') : _('No'), ok: !!conn.udp },
		{ label: 'UPnP', val: conn.upnp ? _('Yes') : _('No'), ok: !!conn.upnp },
		{ label: 'PCP', val: conn.pcp ? _('Yes') : _('No'), ok: !!conn.pcp },
		{ label: 'NAT-PMP', val: conn.pmp ? _('Yes') : _('No'), ok: !!conn.pmp },
		{ label: _('Hairpinning'), val: conn.hairpinning ? _('Yes') : _('No'), ok: !!conn.hairpinning }
	];

	const endpointsText = (Array.isArray(conn.endpoints) && conn.endpoints.length > 0)
		? conn.endpoints.join(', ')
		: '-';

	return E('table', { 'class': 'table cbi-section-table' }, [
		E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td left', 'width': '33%' }, _('Nearest Relay')),
			E('td', { 'class': 'td left' }, formatDerp(conn))
		]),
		E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td left' }, _('Public Endpoints')),
			E('td', { 'class': 'td left', 'style': 'font-family:monospace; font-size:12px; word-break:break-all;' }, endpointsText)
		]),
		E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td left' }, _('Network Capabilities')),
			E('td', { 'class': 'td left' }, items.map(function(b) {
				return E('span', {
					'style': 'display:inline-block; margin-right:8px; margin-bottom:4px; padding:2px 8px; border-radius:3px; font-size:12px; font-weight:bold; background:rgba(148,163,184,0.14); color:' + (b.ok ? 'green' : '#757575') + '; border:1px solid rgba(148,163,184,0.35);'
				}, b.label + ': ' + b.val);
			}))
		])
	]);
}

return view.extend({
	handleSaveApply: null,
	handleSave: null,
	handleReset: null,
	_lastStatus: '',

	load: function() {
		return Promise.all([
			L.resolveDefault(callGetStatus(), {}),
			L.resolveDefault(uci.load('tailscale'), null)
		]).then(function(res) {
			return res[0] || {};
		});
	},

	showAuthUrlModal: function(url) {
		const opened = window.open(url, '_blank', 'noopener,noreferrer');
		ui.showModal(_('Tailscale Login'), [
			E('p', {}, opened
				? _('The login page has been opened in a new tab. Complete authentication there; this page will update automatically.')
				: _('Click the button below to open the Tailscale authentication page in a new tab.')),
			E('p', { 'style': 'word-break:break-all; font-family:monospace; font-size:12px;' }, url),
			E('div', { 'class': 'right', 'style': 'margin-top:12px;' }, [
				E('a', {
					'class': 'btn cbi-button cbi-button-action',
					'href': url,
					'target': '_blank',
					'rel': 'noopener noreferrer',
					'style': 'margin-right:6px;'
				}, _('Open Login Page')),
				E('button', {
					'type': 'button',
					'class': 'btn cbi-button',
					'click': ui.hideModal
				}, _('Close'))
			])
		]);
	},

	waitForLoginUrl: function(attemptsLeft) {
		if (attemptsLeft <= 0) {
			ui.hideModal();
			ui.addTimeLimitedNotification(null, E('p', _('Timed out waiting for login URL. Please check system logs.')), 6000, 'error');
			return this.refreshOverview();
		}
		return new Promise(function(resolve) {
			window.setTimeout(resolve, 1500);
		}).then(L.bind(function() {
			return L.resolveDefault(callGetStatus(), {});
		}, this)).then(L.bind(function(st) {
			if (st.status === 'running') {
				ui.hideModal();
				ui.addTimeLimitedNotification(null, E('p', _('Tailscale logged in successfully.')), 4000, 'info');
				return callServiceAction('reload').then(L.bind(this.refreshOverview, this));
			}
			if (st.auth_url) {
				ui.hideModal();
				this.showAuthUrlModal(st.auth_url);
				return this.refreshOverview();
			}
			return this.waitForLoginUrl(attemptsLeft - 1);
		}, this));
	},

	executeLogin: function(payload) {
		ui.showModal(_('Tailscale Login'), [
			E('p', { 'class': 'spinning' }, _('Requesting Tailscale login URL, please wait...'))
		]);

		return callDoLogin(payload).then(L.bind(function(res) {
			if (res && res.logged_in) {
				ui.hideModal();
				ui.addTimeLimitedNotification(null, E('p', _('Tailscale logged in successfully.')), 4000, 'info');
				return this.refreshOverview();
			}
			if (res && res.url) {
				ui.hideModal();
				this.showAuthUrlModal(res.url);
				return this.refreshOverview();
			}
			if (res && res.pending) {
				return this.waitForLoginUrl(8);
			}
			ui.hideModal();
			ui.addTimeLimitedNotification(null, E('p', _('Failed to get login URL: %s').format((res && res.error) || _('Unknown error'))), 6000, 'error');
		}, this)).catch(function(err) {
			ui.hideModal();
			ui.addTimeLimitedNotification(null, E('p', _('Request failed: %s').format(err.message || err)), 5000, 'error');
		});
	},

	handleLogin: function() {
		const self = this;
		const savedUrl = uci.get('tailscale', 'settings', 'custom_login_url') || '';
		const savedKey = uci.get('tailscale', 'settings', 'custom_login_AuthKey') || '';

		const urlInput = E('input', {
			'type': 'text',
			'class': 'cbi-input-text',
			'style': 'width:100%; box-sizing:border-box;',
			'placeholder': 'https://headscale.example.com',
			'value': savedUrl
		});

		const keyInput = E('input', {
			'type': 'password',
			'class': 'cbi-input-password',
			'style': 'width:100%; box-sizing:border-box;',
			'placeholder': 'tskey-auth-...',
			'value': savedKey
		});

		const errNode = E('p', { 'style': 'color:red; display:none; margin:8px 0 0 0;' }, '');

		ui.showModal(_('Tailscale Login'), [
			E('p', {}, _('Leave fields blank for official Tailscale browser login, or specify a custom server and auth key.')),
			E('div', { 'style': 'margin-top:10px;' }, [
				E('label', { 'style': 'display:block; font-weight:bold; margin-bottom:4px;' }, _('Custom Control Server')),
				urlInput
			]),
			E('div', { 'style': 'margin-top:10px;' }, [
				E('label', { 'style': 'display:block; font-weight:bold; margin-bottom:4px;' }, _('Pre-Authentication Key')),
				keyInput
			]),
			errNode,
			E('div', { 'class': 'right', 'style': 'margin-top:14px;' }, [
				E('button', {
					'type': 'button',
					'class': 'btn cbi-button',
					'style': 'margin-right:6px;',
					'click': ui.hideModal
				}, _('Cancel')),
				E('button', {
					'type': 'button',
					'class': 'btn cbi-button cbi-button-action',
					'click': function() {
						const url = (urlInput.value || '').trim();
						const key = (keyInput.value || '').trim();
						if (url && !/^https?:\/\/[A-Za-z0-9._:\/-]+$/.test(url)) {
							errNode.textContent = _('Must be a valid http or https URL.');
							errNode.style.display = 'block';
							return;
						}
						if (key && !/^[!-~]+$/.test(key)) {
							errNode.textContent = _('Invalid authentication key format.');
							errNode.style.display = 'block';
							return;
						}
						errNode.style.display = 'none';
						return self.executeLogin({
							loginserver: url,
							loginserver_authkey: key,
							save_server: true,
							clear_authkey: (key === '')
						});
					}
				}, _('Continue'))
			])
		]);
	},

	handleLogout: function() {
		if (!window.confirm(_('Log out and disconnect this device from your Tailnet?')))
			return;
		ui.showModal(_('Logging Out'), [
			E('p', { 'class': 'spinning' }, _('Disconnecting from Tailnet, please wait...'))
		]);
		return callDoLogout().then(L.bind(function(res) {
			ui.hideModal();
			if (res && res.ok) {
				ui.addTimeLimitedNotification(null, E('p', _('Logged out successfully.')), 4000, 'info');
			} else {
				ui.addTimeLimitedNotification(null, E('p', _('Logout failed: %s').format((res && res.error) || _('Unknown error'))), 5000, 'error');
			}
			return this.refreshOverview();
		}, this)).catch(function(err) {
			ui.hideModal();
			ui.addTimeLimitedNotification(null, E('p', _('Request failed: %s').format(err.message || err)), 5000, 'error');
		});
	},

	handleRestart: function() {
		ui.addTimeLimitedNotification(null, E('p', _('Restarting service, please wait...')), 4000, 'info');
		return callServiceAction('restart').then(L.bind(function(res) {
			if (res && res.ok) {
				ui.addTimeLimitedNotification(null, E('p', _('Service restarted successfully.')), 4000, 'info');
			} else {
				ui.addTimeLimitedNotification(null, E('p', _('Failed to restart service.')), 5000, 'error');
			}
			return this.refreshOverview();
		}, this)).catch(function(err) {
			ui.addTimeLimitedNotification(null, E('p', _('Request failed: %s').format(err.message || err)), 5000, 'error');
		});
	},

	handleNetcheck: function() {
		const btn = document.getElementById('ts-netcheck-btn');
		if (btn) btn.disabled = true;
		ui.addTimeLimitedNotification(null, E('p', _('Running connectivity check...')), 4000, 'info');
		return callRunNetcheck().then(L.bind(function(res) {
			if (res && res.ok && res.connectivity) {
				const wrap = document.getElementById('ts-conn-wrap');
				if (wrap)
					wrap.replaceChildren(renderConnectivityBody(res.connectivity));
				ui.addTimeLimitedNotification(null, E('p', _('Connectivity check completed.')), 3000, 'info');
			} else {
				ui.addTimeLimitedNotification(null, E('p', (res && res.error) || _('Connectivity check failed.')), 5000, 'error');
			}
		}, this)).catch(function(err) {
			ui.addTimeLimitedNotification(null, E('p', _('Request failed: %s').format(err.message || err)), 5000, 'error');
		}).finally(function() {
			if (btn) btn.disabled = false;
		});
	},

	applyOverviewDom: function(st) {
		const s = st || {};
		const isRunning = (s.status === 'running');
		const stateInfo = renderServiceState(s);

		const statusNode = document.getElementById('ts-status-text');
		if (statusNode) {
			statusNode.textContent = stateInfo.text;
			statusNode.style.color = stateInfo.color;
		}

		const loginBtn = document.getElementById('ts-login-btn');
		if (loginBtn)
			loginBtn.style.display = (s.status === 'logout') ? 'inline-block' : 'none';

		const restartBtn = document.getElementById('ts-restart-btn');
		if (restartBtn)
			restartBtn.style.display = s.running ? 'inline-block' : 'none';

		const logoutBtn = document.getElementById('ts-logout-btn');
		if (logoutBtn)
			logoutBtn.style.display = (isRunning || s.status === 'stopped') ? 'inline-block' : 'none';

		const mapText = {
			'ts-control-server': formatControlServer(s),
			'ts-account': s.account || '-',
			'ts-ipv4': s.ipv4 || '-',
			'ts-ipv6': s.ipv6 || '-',
			'ts-tun': s.TUNMode ? _('Enabled') : _('Disabled'),
			'ts-version': s.version || '-'
		};
		Object.keys(mapText).forEach(function(id) {
			const el = document.getElementById(id);
			if (el) el.textContent = mapText[id];
		});

		[ 'ts-row-account', 'ts-row-ipv4', 'ts-row-ipv6', 'ts-row-tun' ].forEach(function(id) {
			const row = document.getElementById(id);
			if (row) row.style.display = isRunning ? '' : 'none';
		});

		const peersSection = document.getElementById('ts-peers-section');
		if (peersSection)
			peersSection.style.display = isRunning ? '' : 'none';

		const peersWrap = document.getElementById('ts-peers-wrap');
		if (peersWrap && isRunning)
			peersWrap.replaceChildren(renderPeersTable(s));

		const connSection = document.getElementById('ts-conn-section');
		if (connSection)
			connSection.style.display = isRunning ? '' : 'none';

		const connWrap = document.getElementById('ts-conn-wrap');
		if (connWrap && isRunning)
			connWrap.replaceChildren(renderConnectivityBody(s.connectivity));
	},

	refreshOverview: function() {
		return L.resolveDefault(callGetStatus(), {}).then(L.bind(function(st) {
			if (this._lastStatus === 'logout' && st.status === 'running') {
				this._lastStatus = st.status;
				return L.resolveDefault(callServiceAction('reload'), null).then(L.bind(function() {
					this.applyOverviewDom(st);
				}, this));
			}
			if (st.status)
				this._lastStatus = st.status;
			this.applyOverviewDom(st);
		}, this));
	},

	render: function(data) {
		const st = data || {};
		const isRunning = (st.status === 'running');
		this._lastStatus = st.status || '';
		const stateInfo = renderServiceState(st);

		const container = E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, _('Tailscale') + ' - ' + _('Overview')),
			E('div', { 'class': 'cbi-map-descr' }, _('Overview of the Tailscale service state, connected peers, and network connectivity.'))
		]);

		if (st.binary_installed === false) {
			container.appendChild(E('div', { 'class': 'alert-message warning' },
				_('The tailscaled binary (/usr/sbin/tailscaled) is not installed. Please install the tailscale-next package first.')));
		}

		const statusSection = E('fieldset', { 'class': 'cbi-section' }, [
			E('legend', {}, _('Service Status')),
			E('div', { 'class': 'cbi-section-node' }, [
				E('table', { 'class': 'table cbi-section-table' }, [
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left', 'width': '33%' }, _('Current Status')),
						E('td', { 'class': 'td left' }, [
							E('span', {
								'id': 'ts-status-text',
								'style': 'font-weight:bold; color:' + stateInfo.color + '; margin-right:10px;'
							}, stateInfo.text),
							E('button', {
								'type': 'button',
								'id': 'ts-login-btn',
								'class': 'btn cbi-button cbi-button-action',
								'style': 'display:' + (st.status === 'logout' ? 'inline-block' : 'none') + '; margin-right:6px;',
								'click': ui.createHandlerFn(this, 'handleLogin')
							}, _('Login')),
							E('button', {
								'type': 'button',
								'id': 'ts-restart-btn',
								'class': 'btn cbi-button cbi-button-apply',
								'style': 'display:' + (st.running ? 'inline-block' : 'none') + '; margin-right:6px;',
								'click': ui.createHandlerFn(this, 'handleRestart')
							}, _('Restart')),
							E('button', {
								'type': 'button',
								'id': 'ts-logout-btn',
								'class': 'btn cbi-button cbi-button-reset',
								'style': 'display:' + ((isRunning || st.status === 'stopped') ? 'inline-block' : 'none') + ';',
								'click': ui.createHandlerFn(this, 'handleLogout')
							}, _('Logout'))
						])
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left' }, _('Control Server')),
						E('td', { 'class': 'td left', 'id': 'ts-control-server' }, formatControlServer(st))
					]),
					E('tr', { 'class': 'tr', 'id': 'ts-row-account', 'style': isRunning ? '' : 'display:none;' }, [
						E('td', { 'class': 'td left' }, _('Tailnet Account')),
						E('td', { 'class': 'td left', 'id': 'ts-account' }, st.account || '-')
					]),
					E('tr', { 'class': 'tr', 'id': 'ts-row-ipv4', 'style': isRunning ? '' : 'display:none;' }, [
						E('td', { 'class': 'td left' }, _('Tailscale IPv4')),
						E('td', { 'class': 'td left', 'id': 'ts-ipv4', 'style': 'font-family:monospace;' }, st.ipv4 || '-')
					]),
					E('tr', { 'class': 'tr', 'id': 'ts-row-ipv6', 'style': isRunning ? '' : 'display:none;' }, [
						E('td', { 'class': 'td left' }, _('Tailscale IPv6')),
						E('td', { 'class': 'td left', 'id': 'ts-ipv6', 'style': 'font-family:monospace;' }, st.ipv6 || '-')
					]),
					E('tr', { 'class': 'tr', 'id': 'ts-row-tun', 'style': isRunning ? '' : 'display:none;' }, [
						E('td', { 'class': 'td left' }, _('TUN Mode')),
						E('td', { 'class': 'td left', 'id': 'ts-tun' }, st.TUNMode ? _('Enabled') : _('Disabled'))
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left' }, _('Version')),
						E('td', { 'class': 'td left', 'id': 'ts-version' }, st.version || '-')
					])
				])
			])
		]);
		container.appendChild(statusSection);

		const peersSection = E('fieldset', {
			'class': 'cbi-section',
			'id': 'ts-peers-section',
			'style': isRunning ? '' : 'display:none;'
		}, [
			E('legend', {}, _('Peer Devices')),
			E('div', { 'class': 'cbi-section-node' }, [
				E('div', { 'id': 'ts-peers-wrap', 'style': 'overflow-x:auto;' }, [
					isRunning ? renderPeersTable(st) : ''
				])
			])
		]);
		container.appendChild(peersSection);

		const connSection = E('fieldset', {
			'class': 'cbi-section',
			'id': 'ts-conn-section',
			'style': isRunning ? '' : 'display:none;'
		}, [
			E('legend', {}, _('Client Connectivity')),
			E('div', { 'class': 'cbi-section-node' }, [
				E('div', { 'style': 'margin-bottom:10px;' }, [
					E('button', {
						'type': 'button',
						'id': 'ts-netcheck-btn',
						'class': 'btn cbi-button cbi-button-action',
						'click': ui.createHandlerFn(this, 'handleNetcheck')
					}, _('Run Connectivity Check'))
				]),
				E('div', { 'id': 'ts-conn-wrap' }, [
					isRunning ? renderConnectivityBody(st.connectivity) : ''
				])
			])
		]);
		container.appendChild(connSection);

		poll.add(L.bind(function() {
			if (document.hidden)
				return;
			return this.refreshOverview();
		}, this), 10);

		return container;
	}
});
