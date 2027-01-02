'use strict';
'require view';
'require rpc';
'require poll';
'require ui';

const callServiceStatus = rpc.declare({
	object: 'luci.rddns',
	method: 'service_status',
	expect: { }
});

const callServiceAction = rpc.declare({
	object: 'luci.rddns',
	method: 'service_action',
	params: [ 'action' ]
});

const callGetStatus = rpc.declare({
	object: 'luci.rddns',
	method: 'get_status',
	expect: { }
});

const callSyncRecord = rpc.declare({
	object: 'luci.rddns',
	method: 'sync_record',
	params: [ 'record' ]
});

const callDiagnoseRecord = rpc.declare({
	object: 'luci.rddns',
	method: 'diagnose_record',
	params: [ 'record' ]
});

const callClearRecordError = rpc.declare({
	object: 'luci.rddns',
	method: 'clear_record_error',
	params: [ 'record' ]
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

function renderRecordState(rec) {
	if (!rec || !rec.enabled)
		return E('span', { 'style': 'font-weight:bold; color:#757575;' }, _('Disabled'));

	const state = rec.state;
	const map = {
		ok:       { label: _('Normal'),   color: 'green' },
		checking: { label: _('Syncing'),  color: '#1565c0' },
		updating: { label: _('Syncing'),  color: '#1565c0' },
		idle:     { label: _('Syncing'),  color: '#1565c0' },
		backoff:  { label: _('Retrying'), color: 'orange' },
		halted:   { label: _('Fault'),    color: 'red' }
	};
	const info = map[state] || { label: state || '-', color: '#757575' };
	return E('span', { 'style': 'font-weight:bold; color:' + info.color + ';' }, info.label);
}

function formatCountdown(nextTs) {
	nextTs = Number(nextTs) || 0;
	if (nextTs <= 0)
		return '';
	const diff = nextTs - Math.floor(Date.now() / 1000);
	if (diff <= 0)
		return _('due now');
	if (diff < 60)
		return diff + 's';
	return Math.floor(diff / 60) + 'm ' + (diff % 60) + 's';
}

function formatUptime(sec) {
	sec = Number(sec) || 0;
	if (sec <= 0)
		return '-';
	const days = Math.floor(sec / 86400);
	const hours = Math.floor((sec % 86400) / 3600);
	const mins = Math.floor((sec % 3600) / 60);
	const rem = sec % 60;
	const parts = [];
	if (days > 0) parts.push(days + 'd');
	if (hours > 0 || days > 0) parts.push(hours + 'h');
	if (mins > 0 || hours > 0 || days > 0) parts.push(mins + 'm');
	parts.push(rem + 's');
	return parts.join(' ');
}

function formatTimestamp(ts) {
	ts = Number(ts) || 0;
	if (ts <= 0)
		return '-';
	const d = new Date(ts * 1000);
	const pad = function(n) { return (n < 10 ? '0' : '') + n; };
	const dateStr = d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()) +
		' ' + pad(d.getHours()) + ':' + pad(d.getMinutes()) + ':' + pad(d.getSeconds());
	const ago = Math.max(0, Math.floor(Date.now() / 1000) - ts);
	let rel = '';
	if (ago < 60)
		rel = ago + 's';
	else if (ago < 3600)
		rel = Math.floor(ago / 60) + 'm';
	else if (ago < 86400)
		rel = Math.floor(ago / 3600) + 'h';
	else
		rel = Math.floor(ago / 86400) + 'd';
	return dateStr + ' (' + rel + ')';
}

function renderDetailWithIps(detail) {
	const text = detail || '-';
	const ipRe = /((?:[0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}|(?:[0-9a-fA-F]{1,4}:){1,7}:[0-9a-fA-F]{1,4}(?::[0-9a-fA-F]{1,4})*|(?:[0-9a-fA-F]{1,4}:){1,7}:|::(?:[0-9a-fA-F]{1,4}(?::[0-9a-fA-F]{1,4})*)?|(?:(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d))/g;
	const nodes = [];
	let lastIndex = 0;
	let match;

	while ((match = ipRe.exec(text)) !== null) {
		const prev = match.index > 0 ? text.charAt(match.index - 1) : '';
		const next = text.charAt(match.index + match[0].length);
		if (/[0-9a-zA-Z.]/.test(prev) || /[0-9a-zA-Z.]/.test(next))
			continue;
		if (match.index > lastIndex)
			nodes.push(text.slice(lastIndex, match.index));
		nodes.push(E('strong', {
			'style': 'color:#1565c0; font-weight:700;'
		}, match[0]));
		lastIndex = match.index + match[0].length;
	}

	if (lastIndex < text.length)
		nodes.push(text.slice(lastIndex));

	return nodes.length > 0 ? nodes : [ text ];
}

return view.extend({
	handleSaveApply: null,
	handleSave: null,
	handleReset: null,

	load: function() {
		return Promise.all([
			L.resolveDefault(callServiceStatus(), {}),
			L.resolveDefault(callGetStatus(), {})
		]);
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

	handleSync: function(recordId) {
		return callSyncRecord(recordId || '').then(L.bind(function(res) {
			if (!res || !res.ok) {
				ui.addTimeLimitedNotification(null, E('p', _('Sync failed: %s').format((res && res.error) || _('Unknown error'))), 5000, 'error');
			} else {
				const queued = (res.data && res.data.queued) ? res.data.queued.length : 0;
				ui.addTimeLimitedNotification(null, E('p', _('Queued %d record(s) for sync.').format(queued)), 4000, 'info');
			}
			return this.refreshOverview();
		}, this)).catch(function(err) {
			ui.addTimeLimitedNotification(null, E('p', _('Request failed: %s').format(err.message || err)), 5000, 'error');
		});
	},

	handleClearError: function(recordId) {
		return callClearRecordError(recordId || '').then(L.bind(function(res) {
			if (!res || !res.ok) {
				ui.addTimeLimitedNotification(null, E('p', _('Clear error failed: %s').format((res && res.error) || _('Unknown error'))), 5000, 'error');
			} else {
				const cleared = (res.data && res.data.cleared) ? res.data.cleared.length : 0;
				ui.addTimeLimitedNotification(null, E('p', _('Cleared error state for %d record(s).').format(cleared)), 4000, 'info');
			}
			return this.refreshOverview();
		}, this)).catch(function(err) {
			ui.addTimeLimitedNotification(null, E('p', _('Request failed: %s').format(err.message || err)), 5000, 'error');
		});
	},

	handleDiagnose: function(recordId, displayLabel) {
		const modalTitle = _('Dry-Run Diagnostics') + ' - ' + (displayLabel || recordId);
		const setModalSize = function(modal) {
			if (modal && modal.style) {
				modal.style.maxWidth = '820px';
				modal.style.width = 'min(800px, 92vw)';
			}
		};

		setModalSize(ui.showModal(modalTitle, [
			E('p', { 'class': 'spinning' }, _('Running IP detection, DNS lookup, and provider authentication...'))
		]));

		return callDiagnoseRecord(recordId).then(function(res) {
			if (!res || !res.ok || !res.data) {
				setModalSize(ui.showModal(modalTitle, [
					E('p', { 'style': 'color:red;' }, (res && res.error) || _('Diagnostics failed.')),
					E('div', { 'class': 'right' }, [
						E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Close'))
					])
				]));
				return;
			}

			const stepLabels = {
				detect_ip: _('Detect Local IP'),
				dns_resolve: _('Resolve DNS Record'),
				provider_auth: _('Provider Authentication')
			};

			const rows = [
				E('tr', { 'class': 'tr table-titles' }, [
					E('th', { 'class': 'th', 'style': 'white-space:nowrap;' }, _('Step')),
					E('th', { 'class': 'th', 'style': 'white-space:nowrap;' }, _('Result')),
					E('th', { 'class': 'th right', 'style': 'white-space:nowrap;' }, _('Duration')),
					E('th', { 'class': 'th' }, _('Detail'))
				])
			];

			(res.data.steps || []).forEach(function(st) {
				rows.push(E('tr', { 'class': 'tr' }, [
					E('td', { 'class': 'td', 'style': 'white-space:nowrap;' }, stepLabels[st.step] || st.step),
					E('td', { 'class': 'td', 'style': 'white-space:nowrap;' }, E('span', {
						'style': 'font-weight:bold; color:' + (st.ok ? 'green' : 'red') + ';'
					}, st.ok ? _('Pass') : _('Fail'))),
					E('td', { 'class': 'td right', 'style': 'white-space:nowrap; font-family:monospace; font-size:12px;' }, (st.ms != null ? st.ms : 0) + ' ms'),
					E('td', { 'class': 'td', 'style': 'font-family:monospace; font-size:12px; overflow-wrap:anywhere;' }, renderDetailWithIps(st.detail))
				]));
			});

			setModalSize(ui.showModal(modalTitle, [
				E('p', { 'style': 'font-weight:bold; color:' + (res.data.ok ? 'green' : 'red') + '; margin-bottom:10px;' },
					res.data.ok ? _('All checks passed.') : _('One or more checks failed.')),
				E('div', { 'style': 'overflow-x:auto;' }, [
					E('table', { 'class': 'table cbi-section-table', 'style': 'width:100%; margin:0;' }, rows)
				]),
				E('div', { 'class': 'right', 'style': 'margin-top:12px;' }, [
					E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Close'))
				])
			]));
		}).catch(function(err) {
			setModalSize(ui.showModal(modalTitle, [
				E('p', { 'style': 'color:red;' }, _('Request failed: %s').format(err.message || err)),
				E('div', { 'class': 'right' }, [
					E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Close'))
				])
			]));
		});
	},

	renderRecordListNode: function(stResp) {
		const self = this;
		if (!stResp || !stResp.ok || !stResp.data)
			return E('div', {}, (stResp && stResp.error) || _('Unable to query daemon status.'));

		const records = stResp.data.records || {};
		const ids = Object.keys(records).sort();
		if (ids.length === 0)
			return E('div', {}, _('No DNS records configured yet.'));

		return E('table', { 'class': 'table cbi-section-table' }, [
			E('tr', { 'class': 'tr table-titles' }, [
				E('th', { 'class': 'th' }, _('Domain')),
				E('th', { 'class': 'th' }, _('Provider')),
				E('th', { 'class': 'th' }, _('State')),
				E('th', { 'class': 'th' }, _('Local IP / DNS IP')),
				E('th', { 'class': 'th' }, _('Last Update / Check')),
				E('th', { 'class': 'th right' }, _('Actions'))
			])
		].concat(ids.map(function(id) {
			const rec = records[id];
			const isErrorState = (rec.state === 'backoff' || rec.state === 'halted');
			const retryNode = (rec.state === 'backoff' && rec.next_retry_ts > 0)
				? E('div', { 'style': 'font-size:12px; color:orange;' }, _('Next retry') + ': ' + formatCountdown(rec.next_retry_ts))
				: '';
			const httpErrTag = (isErrorState && rec.last_http_code > 0)
				? (' [HTTP ' + rec.last_http_code + ']')
				: '';
			const errNode = rec.last_error
				? E('div', { 'style': 'font-size:12px; color:red; word-break:break-all;' }, rec.last_error + httpErrTag)
				: '';

			return E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td' }, [
					E('div', {}, (rec.domain || '-') + ' [' + (rec.record_type || '-') + ']')
				]),
				E('td', { 'class': 'td' }, rec.provider || '-'),
				E('td', { 'class': 'td' }, [
					renderRecordState(rec),
					retryNode,
					errNode
				]),
				E('td', { 'class': 'td', 'style': 'font-family:monospace; font-size:12px;' }, [
					E('div', {}, _('Local') + ': ' + (rec.detected_ip || '-')),
					E('div', {}, _('DNS') + ': ' + (rec.dns_ip || '-'))
				]),
				E('td', { 'class': 'td', 'style': 'font-family:monospace; font-size:12px; white-space:nowrap;' }, [
					E('div', {}, _('Updated') + ': ' + formatTimestamp(rec.last_update_ts)),
					E('div', { 'style': 'color:#666;' }, _('Checked') + ': ' + formatTimestamp(rec.last_check_ts))
				]),
				E('td', { 'class': 'td right', 'style': 'white-space:nowrap;' }, [
					E('button', {
						'type': 'button',
						'class': 'btn cbi-button cbi-button-action',
						'style': 'margin-right:4px;',
						'disabled': !rec.enabled,
						'click': ui.createHandlerFn(self, 'handleSync', id)
					}, _('Sync')),
					E('button', {
						'type': 'button',
						'class': 'btn cbi-button',
						'style': isErrorState ? 'margin-right:4px;' : '',
						'click': ui.createHandlerFn(self, 'handleDiagnose', id, (rec.domain || id) + ' [' + (rec.record_type || '-') + ']')
					}, _('Diagnose')),
					isErrorState ? E('button', {
						'type': 'button',
						'class': 'btn cbi-button cbi-button-reset',
						'click': ui.createHandlerFn(self, 'handleClearError', id)
					}, _('Clear Error')) : ''
				])
			]);
		})));
	},

	applyOverviewDom: function(svc, stResp) {
		const s = svc || {};
		const health = s.health || {};
		const stateInfo = renderServiceState(s);

		const statusNode = document.getElementById('rddns-status-text');
		if (statusNode) {
			statusNode.textContent = stateInfo.text;
			statusNode.style.color = stateInfo.color;
		}

		const restartBtn = document.getElementById('rddns-restart-btn');
		if (restartBtn)
			restartBtn.style.display = s.running ? 'inline-block' : 'none';

		const syncAllBtn = document.getElementById('rddns-sync-all-btn');
		if (syncAllBtn)
			syncAllBtn.style.display = s.running ? 'inline-block' : 'none';

		const versionNode = document.getElementById('rddns-version');
		if (versionNode)
			versionNode.textContent = health.version || '-';

		const uptimeNode = document.getElementById('rddns-uptime');
		if (uptimeNode)
			uptimeNode.textContent = s.running ? formatUptime(health.uptime_sec) : '-';

		const countNode = document.getElementById('rddns-record-summary');
		if (countNode) {
			const total = health.record_count != null ? health.record_count : 0;
			const ok = health.ok_count != null ? health.ok_count : 0;
			const degraded = health.degraded_count != null ? health.degraded_count : 0;
			countNode.textContent = _('Total') + ': ' + total + ' / ' + _('Normal') + ': ' + ok + ' / ' + _('Degraded') + ': ' + degraded;
		}

		const runtimeSection = document.getElementById('rddns-runtime-section');
		if (runtimeSection)
			runtimeSection.style.display = s.running ? '' : 'none';

		const listWrap = document.getElementById('rddns-record-list-wrap');
		if (listWrap && s.running)
			listWrap.replaceChildren(this.renderRecordListNode(stResp));
	},

	refreshOverview: function() {
		return this.load().then(L.bind(function(data) {
			this.applyOverviewDom(data[0] || {}, data[1] || {});
		}, this));
	},

	render: function(data) {
		const svc = (data && data[0]) ? data[0] : {};
		const stResp = (data && data[1]) ? data[1] : {};
		const health = svc.health || {};
		const stateInfo = renderServiceState(svc);

		const total = health.record_count != null ? health.record_count : 0;
		const ok = health.ok_count != null ? health.ok_count : 0;
		const degraded = health.degraded_count != null ? health.degraded_count : 0;
		const summaryText = _('Total') + ': ' + total + ' / ' + _('Normal') + ': ' + ok + ' / ' + _('Degraded') + ': ' + degraded;

		const container = E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, _('RDDNS') + ' - ' + _('Overview')),
			E('div', { 'class': 'cbi-map-descr' }, _('Overview of the rddns service state and live DNS record status.'))
		]);

		if (svc.binary_installed === false) {
			container.appendChild(E('div', { 'class': 'alert-message warning' },
				_('The rddnsd binary (/usr/bin/rddnsd) is not installed. Please install the rddns package first.')));
		}

		const statusSection = E('fieldset', { 'class': 'cbi-section' }, [
			E('legend', {}, _('Service Status')),
			E('div', { 'class': 'cbi-section-node' }, [
				E('table', { 'class': 'table cbi-section-table' }, [
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left', 'width': '33%' }, _('Current Status')),
						E('td', { 'class': 'td left' }, [
							E('span', {
								'id': 'rddns-status-text',
								'style': 'font-weight:bold; color:' + stateInfo.color + '; margin-right:10px;'
							}, stateInfo.text),
							E('button', {
								'type': 'button',
								'id': 'rddns-restart-btn',
								'class': 'btn cbi-button cbi-button-apply',
								'style': 'display:' + (svc.running ? 'inline-block' : 'none') + '; margin-right:6px;',
								'click': ui.createHandlerFn(this, 'handleRestart')
							}, _('Restart')),
							E('button', {
								'type': 'button',
								'id': 'rddns-sync-all-btn',
								'class': 'btn cbi-button cbi-button-action',
								'style': 'display:' + (svc.running ? 'inline-block' : 'none') + ';',
								'click': ui.createHandlerFn(this, 'handleSync', '')
							}, _('Sync All'))
						])
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left' }, _('Record Summary')),
						E('td', { 'class': 'td left', 'id': 'rddns-record-summary' }, summaryText)
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left' }, _('Uptime')),
						E('td', { 'class': 'td left', 'id': 'rddns-uptime' }, svc.running ? formatUptime(health.uptime_sec) : '-')
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left' }, _('Version')),
						E('td', { 'class': 'td left', 'id': 'rddns-version' }, health.version || '-')
					])
				])
			])
		]);
		container.appendChild(statusSection);

		const runtimeSection = E('fieldset', {
			'class': 'cbi-section',
			'id': 'rddns-runtime-section',
			'style': svc.running ? '' : 'display:none;'
		}, [
			E('legend', {}, _('Record Status')),
			E('div', { 'class': 'cbi-section-node', 'id': 'rddns-record-list-wrap' }, [
				svc.running ? this.renderRecordListNode(stResp) : ''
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
