'use strict';
'require view';
'require rpc';
'require poll';
'require ui';

const callServiceStatus = rpc.declare({
	object: 'luci.cloudflared',
	method: 'service_status',
	expect: { }
});

const callServiceAction = rpc.declare({
	object: 'luci.cloudflared',
	method: 'service_action',
	params: [ 'action' ]
});

function renderServiceState(svc) {
	let text = _('Stopped');
	let color = 'red';

	if (svc.state === 'managed') {
		text = _('Running');
		color = 'green';
	} else if (svc.state === 'unmanaged') {
		text = _('Running (Unmanaged)');
		color = 'orange';
	}

	if (svc.pid)
		text += ' [PID: ' + svc.pid + ']';

	return { text: text, color: color };
}

function formatMode(svc) {
	if (svc.mode === 'local')
		return _('Local Config') + ' (' + (svc.config_path || '/etc/cloudflared/config.yml') + ')';
	return _('Remote Token') + ' - ' + (svc.token_configured ? _('Configured') : _('Not Configured'));
}

function formatProtocol(proto) {
	if (proto === 'http2') return 'HTTP/2';
	if (proto === 'quic') return 'QUIC';
	return _('Auto');
}

function formatIpVersion(ver) {
	if (ver === '4') return 'IPv4';
	if (ver === '6') return 'IPv6';
	return _('Auto');
}

return view.extend({
	handleSaveApply: null,
	handleSave: null,
	handleReset: null,

	load: function() {
		return L.resolveDefault(callServiceStatus(), {});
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

	applyOverviewDom: function(svc) {
		const s = svc || {};
		const stateInfo = renderServiceState(s);

		const statusNode = document.getElementById('cf-status-text');
		if (statusNode) {
			statusNode.textContent = stateInfo.text;
			statusNode.style.color = stateInfo.color;
		}

		const restartBtn = document.getElementById('cf-restart-btn');
		if (restartBtn)
			restartBtn.style.display = s.running ? 'inline-block' : 'none';

		const modeNode = document.getElementById('cf-mode');
		if (modeNode)
			modeNode.textContent = formatMode(s);

		const protoNode = document.getElementById('cf-protocol');
		if (protoNode)
			protoNode.textContent = formatProtocol(s.protocol);

		const ipVerNode = document.getElementById('cf-ip-version');
		if (ipVerNode)
			ipVerNode.textContent = formatIpVersion(s.edge_ip_version);

		const logLevelNode = document.getElementById('cf-loglevel');
		if (logLevelNode)
			logLevelNode.textContent = s.loglevel || 'info';

		const versionNode = document.getElementById('cf-version');
		if (versionNode)
			versionNode.textContent = s.version || '-';
	},

	refreshOverview: function() {
		return this.load().then(L.bind(function(svc) {
			this.applyOverviewDom(svc || {});
		}, this));
	},

	render: function(data) {
		const svc = data || {};
		const stateInfo = renderServiceState(svc);

		const container = E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, _('Cloudflare Tunnel') + ' - ' + _('Overview')),
			E('div', { 'class': 'cbi-map-descr' }, _('Overview of the Cloudflare Tunnel service state and active connection settings.'))
		]);

		if (svc.binary_installed === false) {
			container.appendChild(E('div', { 'class': 'alert-message warning' },
				_('The cloudflared binary (/usr/bin/cloudflared) is not installed. Please install the cloudflared-next package first.')));
		}

		const statusSection = E('fieldset', { 'class': 'cbi-section' }, [
			E('legend', {}, _('Service Status')),
			E('div', { 'class': 'cbi-section-node' }, [
				E('table', { 'class': 'table cbi-section-table' }, [
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left', 'width': '33%' }, _('Current Status')),
						E('td', { 'class': 'td left' }, [
							E('span', {
								'id': 'cf-status-text',
								'style': 'font-weight:bold; color:' + stateInfo.color + '; margin-right:10px;'
							}, stateInfo.text),
							E('button', {
								'type': 'button',
								'id': 'cf-restart-btn',
								'class': 'btn cbi-button cbi-button-apply',
								'style': 'display:' + (svc.running ? 'inline-block' : 'none') + ';',
								'click': ui.createHandlerFn(this, 'handleRestart')
							}, _('Restart'))
						])
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left' }, _('Management Mode')),
						E('td', { 'class': 'td left', 'id': 'cf-mode' }, formatMode(svc))
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left' }, _('Transport Protocol')),
						E('td', { 'class': 'td left', 'id': 'cf-protocol' }, formatProtocol(svc.protocol))
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left' }, _('Edge IP Version')),
						E('td', { 'class': 'td left', 'id': 'cf-ip-version' }, formatIpVersion(svc.edge_ip_version))
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left' }, _('Log Level')),
						E('td', { 'class': 'td left', 'id': 'cf-loglevel' }, svc.loglevel || 'info')
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left' }, _('Dashboard')),
						E('td', { 'class': 'td left' }, [
							E('a', {
								'class': 'btn cbi-button',
								'href': 'https://one.dash.cloudflare.com/',
								'target': '_blank',
								'rel': 'noopener noreferrer'
							}, _('Open'))
						])
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left' }, _('Version')),
						E('td', { 'class': 'td left', 'id': 'cf-version' }, svc.version || '-')
					])
				])
			])
		]);
		container.appendChild(statusSection);

		poll.add(L.bind(function() {
			if (document.hidden)
				return;
			return this.refreshOverview();
		}, this), 5);

		return container;
	}
});
