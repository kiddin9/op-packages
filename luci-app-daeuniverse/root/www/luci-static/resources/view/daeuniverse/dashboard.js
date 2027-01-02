'use strict';
'require view';
'require ui';
'require uci';
'require daeuniverse.common as daeu';
'require daeuniverse.dashprofiles as dash';
'require daeuniverse.dashboardframe as frames';
'require daeuniverse.dashboarddownload as downloads';

function createDashboardSelect(dashType) {
	var sel = E('select', {
		'class': 'cbi-input-select',
		'aria-label': _('Dashboard Type'),
		'change': function(ev) {
			var newType = ev.target.value;
			sel.disabled = true;
			daeu.switchDashboardAndWait(newType).then(function(res) {
				if (res && res.pending) {
					daeu.showNotification(null, E('p', _('Saved, but the panel files are not installed yet — download the panel first.')), 'warning');
				}

				return daeu.refreshTabVisibility().then(function() {
					window.location.reload();
				});
			}).catch(function(err) {
				if (err.saved) {
					ui.showModal(_('Failed to restart service'), [
						E('p', {}, err.message),
						E('button', { 'class': 'btn', 'click': function() { window.location.reload(); } }, _('Close'))
					]);
					return;
				}
				sel.value = dashType;
				sel.disabled = false;
				daeu.showNotification(null, E('p', _('Failed to switch dashboard:') + ' ' + (err.message || err)), 'error');
			});
		}
	});
	var optNone = E('option', { 'value': 'none' }, _('None'));
	if (dashType === 'none') optNone.selected = true;
	sel.appendChild(optNone);
	dash.order.forEach(function(k) {
		var opt = E('option', { 'value': k }, dash.profiles[k].label());
		if (k === dashType) opt.selected = true;
		sel.appendChild(opt);
	});
	return sel;
}

function unconfiguredPanel(dashType, activeCore, profile, loadInfo) {
	var apiPathHint = (activeCore === 'dae')
		? '/etc/daeuniverse/dae/api.dae'
		: '/etc/daeuniverse/honk/config.d/api.dae';
	var quickEnableMsg = E('span', { 'style': 'margin-left: 8px;' });
	var enableBtnText = _('One-click Enable Default Native API');
	var btnQuickEnable = E('button', {
		'type': 'button',
		'class': 'cbi-button cbi-button-apply',
		'click': function() {
			btnQuickEnable.disabled = true;
			btnQuickEnable.innerText = _('Enabling Native API and restarting service...');
			daeu.switchDashboardAndWait(dashType).then(function(res) {
				btnQuickEnable.disabled = false;
				btnQuickEnable.innerText = enableBtnText;
				quickEnableMsg.innerText = (res && res.pending)
					? _('Saved, but the panel files are not installed yet — download the panel first.')
					: _('Successfully enabled! Restarting service and initializing dashboard...');
				loadInfo(true);
			}).catch(function(err) {
				btnQuickEnable.disabled = false;
				btnQuickEnable.innerText = enableBtnText;
				daeu.showNotification(null, E('p', _('Failed to enable:') + ' ' + (err.message || err)), 'error');
			});
		}
	}, enableBtnText);

	var unconfWarn = (activeCore === 'dae')
		? _('Please configure api { ... } block in API Settings, and ensure enabled, listen, secret and ui are configured.')
		: _('Please configure experimental.native_api block in API Settings, and ensure listen and ui are configured.');

	var stateUnconfigured = E('div', { 'class': 'cbi-section', 'style': 'display: none;' }, [
		E('h3', {}, _('Dashboard / Native API Unconfigured')),
		E('div', { 'class': 'cbi-section-descr' },
			_('The active core has not enabled Native API in its configuration file. Dashboard requires native API listener and dashboard UI path.')
		),
		E('div', { 'class': 'alert-message warning', 'style': 'margin: 12px 0;' }, unconfWarn),
		E('div', { 'style': 'margin-top: 10px;' }, [
			E('label', { 'class': 'cbi-value-title' }, E('strong', {}, _('Example Configuration (%s):').format(apiPathHint))),
			E('pre', { 'style': 'padding: 10px; margin-top: 6px; border: 1px solid var(--border-color-medium, #ccc); border-radius: 4px;' },
				dash.exampleConfig(profile, activeCore)
			)
		]),
		E('div', { 'style': 'margin-top: 16px; display: flex; gap: 10px; align-items: center; flex-wrap: wrap;' }, [
			createDashboardSelect(dashType),
			E('a', { 'href': L.url('admin/services/daeuniverse/api'), 'class': 'cbi-button' }, _('Configure in API Settings')),
			btnQuickEnable,
			quickEnableMsg
		])
	]);
	return stateUnconfigured;
}

function disabledPanel(dashType) {
	var selectDashboardNone = createDashboardSelect(dashType);
	var stateNone = E('div', { 'class': 'cbi-section', 'style': 'display: none;' }, [
		E('h3', {}, _('Dashboard Disabled')),
		E('div', { 'class': 'cbi-section-descr' },
			_('Dashboard type is currently set to "None". Web dashboard and API listener are disabled.')
		),
		E('table', { 'class': 'table', 'style': 'margin: 14px 0;' }, [
			E('tr', {}, [
				E('th', { 'style': 'width: 25%; vertical-align: middle;' }, _('Dashboard Type')),
				E('td', {}, selectDashboardNone)
			])
		])
	]);
	return stateNone;
}

function missingPanel(dashType, profile, finish) {
	var metaUiDir = E('td', {}, profile.defaultDir);
	var metaController = E('td', {}, dash.defaults.host + ':' + dash.defaults.port);
	var metaSecret = E('td', {}, _('(Not set)'));
	var download = downloads.create(dashType, profile, false, finish);
	var selectDashboardMissing = createDashboardSelect(dashType);
	var stateMissingUi = E('div', { 'class': 'cbi-section', 'style': 'display: none;' }, [
		E('h3', {}, _('%s UI Files Not Found').format(profile.name)),
		E('div', { 'class': 'cbi-section-descr' },
			_('Native API is configured, but dashboard files are missing in the UI directory. You can download and deploy it directly.')
		),
		E('table', { 'class': 'table', 'style': 'margin: 14px 0;' }, [
			E('tr', {}, [ E('th', { 'style': 'width: 25%;' }, _('Target Dashboard')), E('td', {}, selectDashboardMissing) ]),
			E('tr', {}, [ E('th', {}, _('Target Directory (ui)')), metaUiDir ]),
			E('tr', {}, [ E('th', {}, _('Listen Address & Port')), metaController ]),
			E('tr', {}, [ E('th', {}, _('API Secret')), metaSecret ])
		]),
		E('div', { 'style': 'margin: 16px 0;' }, [
			E('label', { 'style': 'font-weight: bold; display: block; margin-bottom: 8px;' },
				_('Download Source:')
			),
			download.sources,
			download.custom
		]),
		download.progress,
		E('div', { 'style': 'margin-top: 16px;' }, [ download.button ])
	]);
	return {
		node: stateMissingUi,
		update: function(data) {
				metaUiDir.innerText = data.external_ui || profile.defaultDir;
				metaController.innerText = data.external_controller || (dash.defaults.host + ':' + profile.defaultPort);
				metaSecret.innerText = data.secret ? data.secret : _('Not configured (Empty)');
		}
	};
}

function updateButton(dashType, profile, finish) {
	var updateTargetLabel = E('code', {
		'style': 'background: var(--surface-sunken, var(--background-color-low, rgba(128, 128, 128, 0.12))); padding: 2px 6px; border-radius: 4px; font-family: var(--font-mono, monospace); font-weight: bold;'
	}, profile.defaultDir);

	var update = downloads.create(dashType, profile, true, finish);

	var btnUpdateDashboard = E('button', {
		'type': 'button',
		'class': 'btn cbi-button',
		'title': _('Update to latest') + ' ' + profile.name,
		'click': function() {
			update.reset();

			ui.showModal(_('Update Dashboard') + ' - ' + profile.name, [
				E('p', { 'class': 'cbi-section-descr' }, [
					_('The latest version (%s) will be downloaded and deployed to:').format(profile.pkgName),
					' ',
					updateTargetLabel
				]),
				E('div', { 'class': 'alert-message info', 'style': 'margin: 8px 0;' },
					_('If an old PWA still opens, close its tabs and clear this dashboard site\'s data in your browser settings.')
				),
				E('div', { 'class': 'cbi-value' }, [
					E('label', { 'class': 'cbi-value-title' }, _('Select download source')),
					E('div', { 'class': 'cbi-value-field' }, [ update.sources ])
				]),
				update.progress,
				E('div', { 'class': 'right', 'style': 'margin-top: 16px; display: flex; justify-content: flex-end; gap: 10px;' }, [
					update.cancel,
					update.button
				])
			]);
		}
	}, _('Update Dashboard'));

	return { button: btnUpdateDashboard, label: updateTargetLabel };
}

function tokenBadge() {
	var tokenText = E('span', {
		'style': 'user-select: all; -webkit-user-select: all; font-weight: bold; text-transform: none !important;',
		'title': _('Click to copy API Token')
	});
	var tokenPill = E('span', {
		'class': 'label info',
		'style': 'font-family: monospace; display: none; cursor: pointer; text-transform: none !important; letter-spacing: normal;',
		'title': _('Click to copy API Token'),
		'click': function(ev) {
			ev.stopPropagation();
			var val = (tokenText.innerText || tokenText.textContent || '').trim();
			if (!val) return;
			if (navigator.clipboard && navigator.clipboard.writeText) {
				navigator.clipboard.writeText(val).then(function() {
					daeu.showNotification(null, E('p', _('Token copied to clipboard: ') + val), 'info', 2000);
				}).catch(function() {
					daeu.showNotification(null, E('p', _('Token: ') + val), 'info', 3000);
				});
			} else {
				daeu.showNotification(null, E('p', _('Token: ') + val), 'info', 3000);
			}
		}
	}, [ E('span', {}, [ _('Token: '), tokenText ]) ]);
	return { node: tokenPill, text: tokenText };
}

function retainRevision(previous, data) {
	if (previous && !data.ui_revision && data.has_ui &&
	    data.external_ui === previous.external_ui && data.external_controller === previous.external_controller)
		data.ui_revision = previous.ui_revision;
	return data;
}

function readyPanel(dashType, profile, activeCore, frame, finish) {
	var coreTag = daeu.coreLabel(activeCore);
	var updater = updateButton(dashType, profile, finish);
	var httpsAlert = E('div', { 'class': 'alert-message warning', 'style': 'display: none; margin-bottom: 10px; flex-wrap: wrap; gap: 8px; align-items: center;' }, [
		E('div', { 'style': 'flex: 1 1 20em; min-width: 0;' }, [
			E('strong', {}, _('HTTPS access detected:') + ' '),
			E('span', {}, _('Modern browsers may block HTTP iframe resources under HTTPS. If the dashboard fails to display, open it in a new tab.'))
		]),
		E('a', { 'href': '#', 'target': '_blank', 'class': 'cbi-button cbi-button-action', 'style': 'white-space: nowrap; margin-left: auto;' }, _('Open in New Tab'))
	]);

	var servicePortLabel = E('span', { 'class': 'daeu_port_label' }, profile.defaultPort);
	var serviceStopAlert = E('div', { 'class': 'alert-message warning', 'style': 'display: none; margin-bottom: 10px; flex-wrap: wrap; gap: 8px; align-items: center;' }, [
		E('div', { 'style': 'flex: 1 1 20em; min-width: 0;' }, [
			E('strong', {}, _('Service is currently not running:') + ' '),
			E('span', {}, [ _('Dashboard API port ('), servicePortLabel, _(') is not listening. Start the service to display data.') ])
		]),
		E('a', { 'href': L.url('admin/services/daeuniverse/global'), 'class': 'cbi-button cbi-button-action', 'style': 'white-space: nowrap; margin-left: auto;' }, _('Open Global Settings'))
	]);

	var statusServicePill = E('span', { 'class': 'label success' }, coreTag + ' ' + _('Running'));
	var statusEndpointPill = E('span', { 'class': 'label notice', 'style': 'font-family: monospace; text-transform: none !important; letter-spacing: normal;' });
	var token = tokenBadge();
	var btnExternalOpen = E('a', { 'href': '#', 'target': '_blank', 'class': 'cbi-button cbi-button-action', 'title': _('Open independently in a new tab') }, _('New Tab'));
	var btnRefreshIframe = E('button', {
		'type': 'button',
		'class': 'btn cbi-button',
		'title': _('Refresh dashboard content'),
		'click': frame.reload
	}, _('Refresh'));

	var selectDashboard = createDashboardSelect(dashType);

	var dashToolbar = E('div', { 'class': 'dash-toolbar' }, [
		E('div', { 'class': 'dash-toolbar-info' }, [
			statusServicePill,
			statusEndpointPill,
			token.node
		]),
		E('div', { 'class': 'dash-toolbar-actions' }, [
			selectDashboard,
			updater.button,
			frame.scaleButton,
			btnRefreshIframe,
			btnExternalOpen
		])
	]);

	var stateReady = E('div', { 'style': 'display: none;' }, [
		httpsAlert,
		serviceStopAlert,
		dashToolbar,
		frame.wrapper
	]);

	function update(data, force) {
		var running = data.running;
		var label = daeu.coreLabel(data.active_core || data.configured_core || activeCore);
		var targetHost = dash.getTargetHost(data.host);
		var port = data.port || profile.defaultPort;
		var fullUrl = dash.buildUrl(dashType, data);
		statusServicePill.className = running ? 'label success' : 'label warning';
		statusServicePill.innerText = label + ' ' + (running ? _('Running') : _('Not Running'));
		serviceStopAlert.style.display = running ? 'none' : 'flex';
		servicePortLabel.innerText = port;
		dashToolbar.style.display = frame.wrapper.style.display = running ? '' : 'none';
		statusEndpointPill.innerText = targetHost + ':' + port;
		if (data.secret) {
			token.text.innerText = data.secret;
			token.node.style.display = 'inline-flex';
		} else {
			token.node.style.display = 'none';
		}
		btnExternalOpen.href = fullUrl;

		var httpsBtn = httpsAlert.querySelector('a');
		if (httpsBtn) httpsBtn.href = fullUrl;
		httpsAlert.style.display = window.location.protocol === 'https:' ? 'flex' : 'none';
		updater.label.innerText = data.external_ui || profile.defaultDir;
		frame.update(data, force);
	}
	return { node: stateReady, update: update };
}

return view.extend({
	handleSaveApply: null,
	handleSave: null,
	handleReset: null,

	load: function() {
		return uci.load('daeuniverse');
	},

	render: function() {
		var sec = (uci.sections('daeuniverse', 'daeuniverse')[0] || {});
		var sid = sec['.name'] || 'config';
		var dashType = uci.get('daeuniverse', sid, 'dashboard') || 'doona';
		var activeCore = daeu.getConfiguredCore();
		var profile = dash.getProfile(dashType);
		var currentInfo = null;
		var style = E('link', { rel: 'stylesheet', href: L.resource('daeuniverse/dashboard.css') });
		var frame = frames.create(dashType);
		var stateLoading = E('div', { 'class': 'cbi-section', 'style': 'text-align: center; padding: 30px;' }, [
			E('p', {}, E('em', {}, _('Checking Dashboard and API configuration...')))
		]);

		var rpcErrorText = E('span');
		var rpcError = E('div', { 'class': 'alert-message warning', 'style': 'display: none;', 'role': 'status' }, [
			rpcErrorText, ' ',
			E('button', {
				'type': 'button', 'class': 'cbi-button',
				'click': function() { return loadInfo(); }
			}, _('Retry'))
		]);

		function finishDashboardInstall(targetDir) {
			return daeu.switchDashboardAndWait(dashType, false, activeCore, targetDir)
				.finally(function() { loadInfo(true); });
		}

		var missing = missingPanel(dashType, profile, finishDashboardInstall);
		var ready = readyPanel(dashType, profile, activeCore, frame, finishDashboardInstall);
		var states = {
			loading: stateLoading, none: disabledPanel(dashType),
			unconfigured: unconfiguredPanel(dashType, activeCore, profile, loadInfo),
			missing_ui: missing.node, ready: ready.node
		};

		function showState(name) {
			if (name !== 'ready') frame.update(null);
			Object.keys(states).forEach(function(key) {
				states[key].style.display = key === name ? 'block' : 'none';
			});
		}

		var requestId = 0;
		function loadInfo(forceReload) {
			if (dashType === 'none') {
				showState('none');
				return;
			}
			var id = ++requestId;
			return daeu.callDashboardInfo(dashType).then(function(data) {
				if (id !== requestId) return;
				if (!data || typeof data.configured !== 'boolean' || (data.configured && typeof data.has_ui !== 'boolean'))
					throw new Error(_('Unknown error'));

				rpcError.style.display = 'none';
				currentInfo = retainRevision(currentInfo, data);
				if (data.configured === false) {
					showState('unconfigured');
					return;
				}

				if (!data.has_ui) {
					missing.update(data);
					showState('missing_ui');
					return;
				}

				showState('ready');
				ready.update(data, forceReload);
			}).catch(function(err) {
				if (id !== requestId) return;

				stateLoading.style.display = 'none';
				rpcErrorText.innerText = _('Failed to fetch dashboard information:') + ' ' + (err.message || err) + ' ' + _('Retrying automatically.');
				rpcError.style.display = 'block';
			});
		}

		loadInfo();

		function dashStatusPollFn() {
			return document.hidden ? Promise.resolve() : loadInfo();
		}

		daeu.addElementPoll(dashStatusPollFn, frame.iframe, 5, function() {
			requestId++;
			frame.dispose();
		});

		return E('div', { 'class': 'dash-wrap' }, [
			style,
			rpcError,
			states.loading, states.none, states.unconfigured, states.missing_ui, states.ready
		]);
	}
});
