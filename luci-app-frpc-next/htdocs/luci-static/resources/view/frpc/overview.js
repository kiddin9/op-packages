'use strict';
'require view';
'require rpc';
'require poll';
'require ui';

const callFrpcOverview = rpc.declare({
	object: 'luci.frpc',
	method: 'get_overview',
	expect: { }
});

const callAdoptProcess = rpc.declare({
	object: 'luci.frpc',
	method: 'adopt_process'
});

const callServiceAction = rpc.declare({
	object: 'luci.frpc',
	method: 'service_action',
	params: [ 'action' ]
});

function renderState(status) {
	let text = _('Unknown');
	let color = '#999';

	if (status.state === 'managed') {
		text = _('Running');
		color = 'green';
	} else if (status.state === 'unmanaged') {
		text = _('Running (Unmanaged)');
		color = 'orange';
	} else if (status.state === 'stopped') {
		text = _('Stopped');
		color = 'red';
	}

	if (status.pid)
		text += ' [PID: ' + status.pid + ']';

	return { text, color };
}

function buildWebPanelUrl(ov) {
	if (!ov || !ov.web_port_configured || !ov.web_port)
		return '';
	const addr = ov.web_addr ? String(ov.web_addr).trim() : '';
	const host = (!addr || addr === '0.0.0.0' || addr === '127.0.0.1' || addr === '::')
		? window.location.hostname
		: addr;
	const urlHost = (host.indexOf(':') !== -1 && host.charAt(0) !== '[') ? ('[' + host + ']') : host;
	return 'http://' + urlHost + ':' + ov.web_port;
}

function flattenProxies(statusObj) {
	const rows = [];
	if (!statusObj || typeof statusObj !== 'object')
		return rows;

	Object.keys(statusObj).forEach(function(ptype) {
		const arr = statusObj[ptype];
		if (!Array.isArray(arr))
			return;
		arr.forEach(function(p) {
			if (!p || typeof p !== 'object')
				return;
			rows.push({
				name: p.name || '-',
				type: p.type || ptype || '-',
				status: p.status || '-',
				local: p.local_addr || '-',
				remote: p.remote_addr || '-',
				err: p.err || ''
			});
		});
	});

	return rows;
}

function renderProxyListNode(statusObj) {
	const rows = flattenProxies(statusObj);
	if (rows.length === 0)
		return E('div', {}, _('No running proxies'));

	return E('table', { 'class': 'table cbi-section-table' }, [
		E('tr', { 'class': 'tr table-titles' }, [
			E('th', { 'class': 'th' }, _('Name')),
			E('th', { 'class': 'th' }, _('Type')),
			E('th', { 'class': 'th' }, _('Status')),
			E('th', { 'class': 'th' }, _('Local')),
			E('th', { 'class': 'th' }, _('Remote')),
			E('th', { 'class': 'th' }, _('Error'))
		])
	].concat(rows.map(function(row) {
		return E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td' }, row.name),
			E('td', { 'class': 'td' }, row.type),
			E('td', { 'class': 'td' }, row.status),
			E('td', { 'class': 'td' }, row.local),
			E('td', { 'class': 'td' }, row.remote),
			E('td', { 'class': 'td' }, row.err || '-')
		]);
	})));
}

function renderWebPanelNode(ov) {
	const webUrl = buildWebPanelUrl(ov);
	if (!webUrl)
		return document.createTextNode('-');
	return E('a', {
		'class': 'btn cbi-button',
		'href': webUrl,
		'target': '_blank',
		'rel': 'noopener noreferrer'
	}, _('Open'));
}

return view.extend({
	handleSaveApply: null,
	handleSave: null,
	handleReset: null,

	load: function() {
		return L.resolveDefault(callFrpcOverview(), {});
	},

	applyOverviewDom: function(ov) {
		const s = ov || {};
		const next = renderState(s);

		const statusNode = document.getElementById('frpc-status-text');
		if (statusNode) {
			statusNode.textContent = next.text;
			statusNode.style.color = next.color;
		}

		const restartBtnNode = document.getElementById('frpc-restart-btn');
		if (restartBtnNode) {
			restartBtnNode.style.display = (s.state === 'managed') ? 'inline-block' : 'none';
		}

		const adoptBtnNode = document.getElementById('frpc-adopt-btn');
		if (adoptBtnNode) {
			adoptBtnNode.style.display = (s.state === 'unmanaged') ? 'inline-block' : 'none';
		}

		const runtimeConfigNode = document.getElementById('frpc-runtime-config');
		if (runtimeConfigNode)
			runtimeConfigNode.textContent = s.runtime_config || '-';

		const proxyCountNode = document.getElementById('frpc-proxy-count');
		if (proxyCountNode)
			proxyCountNode.textContent = String(s.proxy_count || 0);

		const versionNode = document.getElementById('frpc-version');
		if (versionNode)
			versionNode.textContent = s.version || '-';

		const runtimeSectionNode = document.getElementById('frpc-runtime-section');
		if (runtimeSectionNode)
			runtimeSectionNode.style.display = (s.state === 'managed') ? '' : 'none';

		const webNode = document.getElementById('frpc-web-api');
		if (webNode) {
			webNode.replaceChildren(renderWebPanelNode(s));
		}

		const serverNode = document.getElementById('frpc-connected-server');
		if (serverNode)
			serverNode.textContent = (s.server_addr && s.server_port) ? (s.server_addr + ':' + s.server_port) : '-';

		const listWrap = document.getElementById('frpc-proxy-list-wrap');
		if (listWrap) {
			listWrap.replaceChildren(renderProxyListNode(s.status));
		}
	},

	refreshOverview: function() {
		return L.resolveDefault(callFrpcOverview(), {}).then(L.bind(function(ov) {
			this.applyOverviewDom(ov || {});
		}, this));
	},

	render: function(overview) {
		const ov = overview || {};
		const stateInfo = renderState(ov);

		const container = E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, _('Frp Client Title') + ' - ' + _('Overview')),
			E('div', { 'class': 'cbi-map-descr' }, _('Overview of the local frpc service state, active process PID, loaded config files, and detailed online proxy information.'))
		]);

		const statusSection = E('fieldset', { 'class': 'cbi-section' }, [
			E('legend', {}, _('Service Status')),
			E('div', { 'class': 'cbi-section-node' }, [
				E('table', { 'class': 'table cbi-section-table' }, [
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left', 'width': '33%' }, _('Current Status')),
						E('td', { 'class': 'td left' }, [
							E('span', { 'id': 'frpc-status-text', 'style': 'font-weight:bold; color:' + stateInfo.color + '; margin-right:10px;' }, stateInfo.text),
							E('button', {
								'type': 'button',
								'id': 'frpc-restart-btn',
								'class': 'btn cbi-button cbi-button-apply',
								'style': 'display:' + ((ov.state === 'managed') ? 'inline-block' : 'none') + ';',
								'click': ui.createHandlerFn(this, function() {
									ui.addTimeLimitedNotification(null, E('p', _('Restarting service, please wait...')), 4000, 'info');
									return callServiceAction('restart').then(L.bind(function(res) {
										if (res && res.success) {
											ui.addTimeLimitedNotification(null, E('p', _('Service restarted successfully.')), 4000, 'info');
										} else {
											ui.addTimeLimitedNotification(null, E('p', _('Failed to restart service.')), 5000, 'error');
										}
										return this.refreshOverview();
									}, this)).catch(function(err) {
										ui.addTimeLimitedNotification(null, E('p', _('An error occurred: ') + (err.message || err)), 5000, 'error');
									});
								})
							}, _('Restart')),
							E('button', {
								'type': 'button',
								'id': 'frpc-adopt-btn',
								'class': 'btn cbi-button cbi-button-action',
								'style': 'display:' + ((ov.state === 'unmanaged') ? 'inline-block' : 'none') + ';',
								'click': ui.createHandlerFn(this, function() {
									ui.addTimeLimitedNotification(null, E('p', _('Adopting process, please wait...')), 4000, 'info');
									return callAdoptProcess().then(L.bind(function(res) {
										if (!res || !res.success) {
											ui.addTimeLimitedNotification(null, E('p', _('Failed to restart service.')), 5000, 'error');
										}
										return this.refreshOverview();
									}, this)).catch(function(err) {
										ui.addTimeLimitedNotification(null, E('p', _('An error occurred: ') + (err.message || err)), 5000, 'error');
									});
								})
							}, _('Restart and Take Over'))
						])
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left' }, _('Generated Runtime Config')),
						E('td', { 'class': 'td left', 'id': 'frpc-runtime-config' }, ov.runtime_config || '-')
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left' }, _('Configured Proxies')),
						E('td', { 'class': 'td left', 'id': 'frpc-proxy-count' }, String(ov.proxy_count || 0))
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left' }, _('frpc Version')),
						E('td', { 'class': 'td left', 'id': 'frpc-version' }, ov.version || '-')
					])
				])
			])
		]);
		container.appendChild(statusSection);

		const runtimeSection = E('fieldset', {
			'class': 'cbi-section',
			'id': 'frpc-runtime-section',
			'style': (ov.state === 'managed') ? '' : 'display:none'
		}, [
			E('legend', {}, _('Runtime Details')),
			E('div', { 'class': 'cbi-section-node' }, [
				E('table', { 'class': 'table cbi-section-table' }, [
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left', 'width': '33%' }, _('Web Panel')),
						E('td', { 'class': 'td left' }, [
							E('span', { 'id': 'frpc-web-api' }, [ renderWebPanelNode(ov) ])
						])
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left' }, _('Connected Server')),
						E('td', { 'class': 'td left' }, [
							E('span', { 'id': 'frpc-connected-server' }, (ov.server_addr && ov.server_port) ? (ov.server_addr + ':' + ov.server_port) : '-'),
							E('div', { 'class': 'cbi-value-description', 'style': 'margin: 4px 0 0 0;' }, _('Connect to FRP server'))
						])
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left' }, _('Proxy Runtime List')),
						E('td', { 'class': 'td left' }, [
							E('div', { 'class': 'cbi-value-description', 'style': 'margin: 0 0 6px 0;' }, _('Running proxy list')),
							E('div', {
								'id': 'frpc-proxy-list-wrap',
								'style': 'max-height:220px; overflow:auto;'
							}, [ renderProxyListNode(ov.status) ])
						])
					])
				])
			])
		]);
		container.appendChild(runtimeSection);

		poll.add(L.bind(function() {
			if (document.hidden)
				return;
			return this.refreshOverview();
		}, this), 5);

		return container;
	}
});
