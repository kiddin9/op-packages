'use strict';
'require view';
'require rpc';
'require poll';
'require ui';
'require dom';

var callGetStatus = rpc.declare({
	object: 'luci.linkback',
	method: 'get_status'
});

var callManageService = rpc.declare({
	object: 'luci.linkback',
	method: 'manage_service',
	params: [ 'action' ]
});

var callSwitchLink = rpc.declare({
	object: 'luci.linkback',
	method: 'switch_link',
	params: [ 'target' ]
});

function formatSwitchTime(ts) {
	if (!ts || ts <= 0) return '';
	var d = new Date(ts * 1000);
	var pad = function(n) { return (n < 10 ? '0' : '') + n; };
	return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()) + ' ' +
		pad(d.getHours()) + ':' + pad(d.getMinutes()) + ':' + pad(d.getSeconds());
}

return view.extend({
	handleSaveApply: null,
	handleSave: null,
	handleReset: null,

	injectStyle: function() {
		if (document.getElementById('linkback_status_style'))
			return;

		var css = [
			'.linkback-dot{display:inline-block;width:9px;height:9px;border-radius:50%;margin-right:6px;vertical-align:middle}',
			'.linkback-dot-green{background-color:#16a34a}',
			'.linkback-dot-red{background-color:#dc2626}',
			'.linkback-dot-grey{background-color:#9e9e9e}',
			'.linkback-indicator{display:inline-flex;align-items:center;padding:3px 9px;border-radius:12px;font-size:12px;font-weight:600;background-color:rgba(128,128,128,.12)}',
			'.linkback-badge{display:inline-block;padding:3px 8px;border-radius:4px;font-size:11px;font-weight:bold;color:#fff;text-align:center}',
			'.linkback-badge-active{background-color:#16a34a}',
			'.linkback-badge-locked{background-color:#d97706}',
			'.linkback-badge-standby{background-color:#2563eb}',
			'.linkback-badge-faulted{background-color:#dc2626}',
			'.linkback-dev-tag{font-size:11px;color:#555;margin-left:6px;background:rgba(128,128,128,.14);padding:2px 5px;border-radius:3px;font-weight:normal}',
			'.linkback-subtext{font-size:11px;color:#666;margin-top:4px}',
			'.linkback-status-ok{color:#16a34a;font-weight:bold}',
			'.linkback-status-warn{color:#ea580c;font-weight:bold}',
			'.linkback-status-err{color:#dc2626;font-weight:bold}',
			'.linkback-status-muted{color:#888}',
			'@media (prefers-color-scheme: dark){',
			'  .linkback-dev-tag,.linkback-subtext{color:#94a3b8}',
			'}',
			'[data-darkmode="true"] .linkback-dev-tag,[data-theme="dark"] .linkback-dev-tag,.dark .linkback-dev-tag,[data-darkmode="true"] .linkback-subtext,[data-theme="dark"] .linkback-subtext,.dark .linkback-subtext{color:#94a3b8}'
		].join('\n');

		document.head.appendChild(E('style', { id: 'linkback_status_style' }, css));
	},

	load: function() {
		return callGetStatus();
	},

	render: function(status) {
		this.injectStyle();

		var container = E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, _('LinkBack') + ' - ' + _('Overview')),
			E('div', { 'class': 'cbi-map-descr' }, _('Real-time health state, priority mapping, and service control for Multi-WAN / Multi-Gateway failover.'))
		]);

		var statusSection = E('fieldset', { 'class': 'cbi-section' }, [
			E('legend', {}, _('Service Status')),
			E('div', { 'class': 'cbi-section-node' }, [
				E('table', { 'class': 'table cbi-section-table' }, [
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left', 'width': '33%' }, _('Running State')),
						E('td', { 'class': 'td left' }, [
							E('span', {
								id: 'linkback-service-state',
								style: 'margin-right:15px;'
							}, _('Collecting...')),
							E('button', {
								id: 'linkback-start-btn',
								'type': 'button',
								'class': 'btn cbi-button cbi-button-apply',
								style: 'display:none;',
								click: ui.createHandlerFn(this, 'handleServiceAction', 'start')
							}, _('Start')),
							E('button', {
								id: 'linkback-restart-btn',
								'type': 'button',
								'class': 'btn cbi-button cbi-button-apply',
								style: 'display:none;',
								click: ui.createHandlerFn(this, 'handleServiceAction', 'restart')
							}, _('Restart'))
						])
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left', 'width': '33%' }, _('Working Mode')),
						E('td', { 'class': 'td left', 'id': 'linkback-service-mode' }, '-')
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left', 'width': '33%' }, _('Failback Policy')),
						E('td', { 'class': 'td left', 'id': 'linkback-failback-mode' }, '-')
					]),
					E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left', 'width': '33%' }, _('Last Switch')),
						E('td', { 'class': 'td left', 'id': 'linkback-last-switch' }, '-')
					])
				])
			])
		]);
		container.appendChild(statusSection);

		var linkSection = E('fieldset', { 'class': 'cbi-section' }, [
			E('legend', {}, _('Link / Gateway Status')),
			E('div', { 'class': 'cbi-section-node' }, [
				E('div', { id: 'linkback-status-box' }, [
					E('p', { 'class': 'spinning' }, _('Loading real-time link status...'))
				])
			])
		]);
		container.appendChild(linkSection);

		this.updateStatusView(status);

		poll.add(L.bind(function() {
			if (document.hidden) return;
			return callGetStatus().then(L.bind(function(res) {
				this.updateStatusView(res);
			}, this));
		}, this), 3);

		return container;
	},

	updateStatusView: function(status) {
		var self = this;
		var box = document.getElementById('linkback-status-box');
		if (!box)
			return;

		var svcState = (status && status.service_state) ? status.service_state : ((status && status.running) ? 'managed' : 'stopped');
		var isRunning = (svcState === 'managed' || svcState === 'unmanaged');
		var pid = status ? status.pid : null;
		var isEnabled = !!(status && status.enabled);

		var stateEl = document.getElementById('linkback-service-state');
		if (stateEl) {
			if (svcState === 'managed') {
				stateEl.className = 'linkback-status-ok';
				stateEl.textContent = _('Running') + (pid ? (' [PID: ' + pid + ']') : '');
			} else if (svcState === 'unmanaged') {
				stateEl.className = 'linkback-status-warn';
				stateEl.textContent = _('Running (Unmanaged)') + (pid ? (' [PID: ' + pid + ']') : '');
			} else if (!isEnabled) {
				stateEl.className = 'linkback-status-muted';
				stateEl.textContent = _('Not Enabled');
			} else {
				stateEl.className = 'linkback-status-err';
				stateEl.textContent = _('Stopped');
			}
		}

		var modeEl = document.getElementById('linkback-service-mode');
		if (modeEl && status) {
			if (status.mode === 'multi_gw') {
				modeEl.textContent = _('Single-WAN Multi-Gateway') + ' (' + _('WAN Interface') + ': ' + (status.interface || 'wan') + ')';
			} else {
				modeEl.textContent = _('Multi-WAN Failover');
			}
		}

		var fbEl = document.getElementById('linkback-failback-mode');
		if (fbEl && status) {
			var fbNodes = [];
			var isManualPolicy = (status.failback_mode === 'manual');
			var manualTarget = status.manual_target || '';
			fbNodes.push(E('span', {}, isManualPolicy ? _('Manual Failback') : _('Auto Failback')));

			var showRestoreBtn = false;
			if (isRunning && manualTarget) {
				fbNodes.push(' ');
				fbNodes.push(E('span', { 'class': 'linkback-status-warn', 'style': 'margin-left:8px;' },
					_('Locked to: %s').format(manualTarget)));
				showRestoreBtn = true;
			} else if (isRunning && isManualPolicy && status.links && status.links.length > 0) {
				var firstHealthy = null;
				for (var h = 0; h < status.links.length; h++) {
					if (status.links[h].is_up && status.links[h].healthy) {
						firstHealthy = status.links[h].name;
						break;
					}
				}
				if (firstHealthy && status.active_link && firstHealthy !== status.active_link) {
					showRestoreBtn = true;
				}
			}

			if (showRestoreBtn) {
				fbNodes.push(E('button', {
					'type': 'button',
					'class': 'btn cbi-button cbi-button-action',
					'style': 'margin-left:12px;',
					'click': ui.createHandlerFn(self, 'handleSwitchLink', 'auto')
				}, _('Restore Auto')));
			}
			dom.content(fbEl, fbNodes);
		}

		var switchEl = document.getElementById('linkback-last-switch');
		if (switchEl) {
			if (status && status.last_switch_time > 0 && status.last_switch_reason) {
				switchEl.textContent = formatSwitchTime(status.last_switch_time) + ' (' + status.last_switch_reason + ')';
			} else {
				switchEl.textContent = '-';
			}
		}

		var startBtn = document.getElementById('linkback-start-btn');
		if (startBtn) {
			startBtn.style.display = (!isRunning && isEnabled) ? 'inline-block' : 'none';
		}

		var restartBtn = document.getElementById('linkback-restart-btn');
		if (restartBtn) {
			restartBtn.style.display = isRunning ? 'inline-block' : 'none';
		}

		if (!isRunning) {
			dom.content(box, [
				E('p', { 'class': 'linkback-status-muted', style: 'font-weight:bold; padding:16px;' },
					_('LinkBack daemon is not running or no targets are configured. Please check Settings page.'))
			]);
			return;
		}

		if (!status || !status.links || status.links.length === 0) {
			dom.content(box, [
				E('p', { 'class': 'spinning', style: 'padding:16px;' },
					_('Running initial health check...'))
			]);
			return;
		}

		var activeLink = status.active_link || 'none';
		var lockedTarget = status.manual_target || '';

		var table = E('table', { 'class': 'table cbi-section-table' }, [
			E('tr', { 'class': 'tr table-titles' }, [
				E('th', { 'class': 'th', 'style': 'text-align:center; width:5%;' }, '#'),
				E('th', { 'class': 'th', 'style': 'text-align:left;' }, _('Target / Interface')),
				E('th', { 'class': 'th', 'style': 'text-align:left;' }, _('Status')),
				E('th', { 'class': 'th', 'style': 'text-align:left;' }, _('Routing Attributes')),
				E('th', { 'class': 'th', 'style': 'text-align:left;' }, _('Latency Details')),
				E('th', { 'class': 'th', 'style': 'text-align:left; width:12%;' }, _('Action'))
			])
		]);

		status.links.forEach(function(link, index) {
			var roleTitle = '';
			var roleClass = '';
			var flapNote = '';

			if (link.is_up && link.healthy) {
				if (link.name === activeLink) {
					if (lockedTarget && lockedTarget === link.name) {
						roleTitle = _('Active (Locked)');
						roleClass = 'linkback-badge-locked';
					} else {
						roleTitle = _('Active');
						roleClass = 'linkback-badge-active';
					}
				} else {
					roleTitle = _('Standby');
					roleClass = 'linkback-badge-standby';
				}
				if (link.consecutive_failure > 0 && link.failover_delay > 0) {
					flapNote = _('Failover progress: %d/%d').format(link.consecutive_failure, link.failover_delay);
				}
			} else {
				roleTitle = _('Faulted');
				roleClass = 'linkback-badge-faulted';
				if (link.is_up && link.consecutive_success > 0 && link.recovery_delay > 0) {
					flapNote = _('Recovery progress: %d/%d').format(link.consecutive_success, link.recovery_delay);
				}
			}

			var checkBadges = [];
			if (link.check_type === 'ping' && link.ping) {
				var dotClass = link.ping.ok ? 'linkback-dot-green' : 'linkback-dot-red';
				checkBadges.push(E('span', { 'class': 'linkback-indicator', 'style': 'margin-bottom:4px; margin-right:6px;' }, [
					E('span', { 'class': 'linkback-dot ' + dotClass }),
					'Ping: ' + (link.ping.ok ? link.ping.rtt + 'ms' : _('Failed'))
				]));
			} else if (link.check_type === 'dns' && link.dns) {
				var dotClass = link.dns.ok ? 'linkback-dot-green' : 'linkback-dot-red';
				checkBadges.push(E('span', { 'class': 'linkback-indicator', 'style': 'margin-bottom:4px; margin-right:6px;' }, [
					E('span', { 'class': 'linkback-dot ' + dotClass }),
					'DNS: ' + (link.dns.ok ? link.dns.rtt + 'ms' : _('Failed'))
				]));
			} else if (link.check_type === 'tcp' && link.tcp) {
				var dotClass = link.tcp.ok ? 'linkback-dot-green' : 'linkback-dot-red';
				checkBadges.push(E('span', { 'class': 'linkback-indicator', 'style': 'margin-bottom:4px; margin-right:6px;' }, [
					E('span', { 'class': 'linkback-dot ' + dotClass }),
					'TCP: ' + (link.tcp.ok ? link.tcp.rtt + 'ms' : _('Failed'))
				]));
			}

			if (checkBadges.length === 0) {
				checkBadges.push(E('span', { 'style': 'color:#999;' }, '-'));
			}

			var routeDetails = E('div', { 'style': 'font-size:12px; line-height:1.6;' }, [
				E('div', {}, [
					E('strong', {}, _('Gateway') + ': '),
					link.gateway || '-'
				]),
				E('div', {}, [
					E('strong', {}, _('Priority') + ': '),
					String(link.priority),
					' | ',
					E('strong', {}, _('Metric') + ': '),
					link.metric + ' → ' + link.current_metric
				])
			]);

			var statusCellChildren = [
				E('span', { 'class': 'linkback-badge ' + roleClass }, roleTitle)
			];
			if (flapNote) {
				statusCellChildren.push(E('div', { 'class': 'linkback-subtext' }, flapNote));
			}

			var actionCell = E('span', { 'class': 'linkback-status-muted' }, '-');
			if (link.is_up && link.healthy) {
				if (link.name !== activeLink) {
					actionCell = E('button', {
						'type': 'button',
						'class': 'btn cbi-button cbi-button-action',
						'click': ui.createHandlerFn(self, 'handleSwitchLink', link.name)
					}, _('Switch Here'));
				} else if (lockedTarget && lockedTarget === link.name) {
					actionCell = E('button', {
						'type': 'button',
						'class': 'btn cbi-button cbi-button-neutral',
						'click': ui.createHandlerFn(self, 'handleSwitchLink', 'auto')
					}, _('Restore Auto'));
				}
			}

			var row = E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td', 'style': 'text-align:center; font-weight:bold; vertical-align:middle;' }, String(index + 1)),
				E('td', { 'class': 'td', 'style': 'font-weight:bold; vertical-align:middle;' }, [
					E('span', { 'style': 'font-size:14px;' }, link.name),
					link.device ? E('span', { 'class': 'linkback-dev-tag' }, link.device) : ''
				]),
				E('td', { 'class': 'td', 'style': 'vertical-align:middle;' }, statusCellChildren),
				E('td', { 'class': 'td', 'style': 'vertical-align:middle;' }, routeDetails),
				E('td', { 'class': 'td', 'style': 'vertical-align:middle;' }, E('div', { 'style': 'display:flex; flex-wrap:wrap; align-items:center;' }, checkBadges)),
				E('td', { 'class': 'td', 'style': 'vertical-align:middle;' }, actionCell)
			]);

			table.appendChild(row);
		});

		dom.content(box, [ table ]);
	},

	handleSwitchLink: function(target) {
		return callSwitchLink(target).then(L.bind(function(res) {
			if (res && res.success) {
				var msg = (target === 'auto') ?
					_('Restored automatic scheduling.') :
					_('Switched active link to %s.').format(target);
				ui.addTimeLimitedNotification(null, E('p', msg), 4000, 'info');
				return new Promise(function(resolve) { window.setTimeout(resolve, 600); }).then(L.bind(function() {
					return callGetStatus().then(L.bind(this.updateStatusView, this));
				}, this));
			} else {
				ui.addTimeLimitedNotification(null, E('p', (res && res.error) ? res.error : _('Failed to switch link.')), 5000, 'error');
			}
		}, this)).catch(function(err) {
			ui.addTimeLimitedNotification(null, E('p', _('RPC error: %s').format(err.message)), 5000, 'error');
		});
	},

	handleServiceAction: function(action) {
		ui.showModal(null, [
			E('p', { 'class': 'spinning' }, _('Executing service action: %s ...').format(action))
		]);

		return callManageService(action).then(L.bind(function(res) {
			ui.hideModal();
			if (res && res.success) {
				ui.addTimeLimitedNotification(null, E('p', _('Service action completed successfully.')), 4000, 'info');
				return new Promise(function(resolve) { window.setTimeout(resolve, 800); }).then(L.bind(function() {
					return callGetStatus().then(L.bind(this.updateStatusView, this));
				}, this));
			} else {
				ui.addTimeLimitedNotification(null, E('p', _('Failed to execute service action.')), 5000, 'error');
			}
		}, this)).catch(function(err) {
			ui.hideModal();
			ui.addTimeLimitedNotification(null, E('p', _('RPC error: %s').format(err.message)), 5000, 'error');
		});
	}
});
