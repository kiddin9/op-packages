'use strict';
'require baseclass';
'require rpc';
'require uci';
'require fs';
'require ui';
'require poll';
'require dom';
'require view';
'require form';
'require daeuniverse.navigation as navigation';
'require daeuniverse.editor as editor';

function showNotification(title, children, type, timeout) {
	timeout = (timeout != null) ? timeout : 3000;
	if (ui && ui.addTimeLimitedNotification) {
		return ui.addTimeLimitedNotification(title, children, timeout, type);
	}
	if (!ui || !ui.addNotification) return null;
	var node = ui.addNotification(title, children, type);
	if (node && timeout > 0) {
		setTimeout(function() {
			if (node && node.parentNode) {
				node.classList.add('fade-out');
				node.classList.remove('fade-in');
				setTimeout(function() {
					if (node && node.parentNode) {
						node.parentNode.removeChild(node);
					}
				}, 800);
			}
		}, timeout);
	}
	return node;
}

var callStatus = rpc.declare({
	object: 'luci.daeuniverse',
	method: 'status',
	expect: { }
});

var callGetCores = rpc.declare({
	object: 'luci.daeuniverse',
	method: 'get_cores',
	expect: { }
});

var callPrepareCoreSwitch = rpc.declare({
	object: 'luci.daeuniverse',
	method: 'prepare_core_switch',
	params: [ 'core' ],
	expect: { }
});

var callValidateConfig = rpc.declare({
	object: 'luci.daeuniverse',
	method: 'validate_config',
	params: [ 'core' ],
	expect: { }
});

var callSaveConfig = rpc.declare({
	object: 'luci.daeuniverse',
	method: 'save_config',
	params: [ 'core', 'files' ],
	expect: { }
});

var callReload = rpc.declare({
	object: 'luci.daeuniverse',
	method: 'reload',
	expect: { }
});

var callRestart = rpc.declare({
	object: 'luci.daeuniverse',
	method: 'restart',
	expect: { }
});

var callGetLog = rpc.declare({
	object: 'luci.daeuniverse',
	method: 'get_log',
	expect: { }
});

var callClearLog = rpc.declare({
	object: 'luci.daeuniverse',
	method: 'clear_log',
	expect: { }
});

var callDashboardInfo = rpc.declare({
	object: 'luci.daeuniverse',
	method: 'get_dashboard_info',
	params: [ 'type' ],
	expect: { }
});

var callDownloadDashboard = rpc.declare({
	object: 'luci.daeuniverse',
	method: 'download_dashboard',
	params: [ 'url', 'type' ],
	expect: { }
});

var callDownloadStatus = rpc.declare({
	object: 'luci.daeuniverse',
	method: 'download_status',
	params: [ 'task_id' ],
	expect: { }
});

var callSwitchDashboardApi = rpc.declare({
	object: 'luci.daeuniverse',
	method: 'switch_dashboard_api',
	params: [ 'type', 'defer_apply', 'core', 'ui_dir' ],
	expect: { }
});

var callGetHonkLayout = rpc.declare({
	object: 'luci.daeuniverse',
	method: 'get_honk_layout',
	expect: { }
});

var callConvertHonkLayout = rpc.declare({
	object: 'luci.daeuniverse',
	method: 'convert_honk_layout',
	params: [ 'mode' ],
	expect: { }
});

var honkLayout = null;
var honkLayoutRequest = null;

function loadHonkLayout() {
	if (honkLayoutRequest) return honkLayoutRequest;
	honkLayout = null;
	honkLayoutRequest = callGetHonkLayout().then(function(resp) {
		if (!resp || resp.supported !== true) {
			honkLayout = { supported: false, message: (resp && resp.message) || _('Configuration layout conversion is unavailable.') };
		} else if ([ 'merged', 'split', 'mixed' ].indexOf(resp.layout) === -1) {
			honkLayout = { supported: false, message: _('Invalid configuration layout response.') };
		} else {
			honkLayout = resp;
		}
		return honkLayout;
	}).catch(function(err) {
		honkLayout = { supported: false, message: _('Failed to read configuration layout:') + ' ' + (err.message || err) };
		return honkLayout;
	}).finally(function() { honkLayoutRequest = null; });
	return honkLayoutRequest;
}

function hasMergedHonkLayout() {
	return getConfiguredCore() === 'honk' && honkLayout &&
		honkLayout.supported === true && honkLayout.layout === 'merged';
}

function settingsSection() {
	var sections = uci.sections('daeuniverse', 'daeuniverse') || [];
	return sections[0] || {};
}

function isServiceEnabled() {
	return settingsSection().enabled === '1';
}

function getConfiguredCore() {
	var c = settingsSection().core;
	return (c === 'dae' || c === 'honk') ? c : 'honk';
}

function coreLabel(core) {
	return (core === 'dae') ? 'DAE' : 'HONK';
}

function updateStatus(data, targetEl) {
	var el = targetEl || document.getElementById('daeu_status');
	if (!el) return;
	var core = (data && (data.active_core || data.configured_core)) || getConfiguredCore();
	var label = coreLabel(core);
	if (data && data.running) {
		var mem = data.memory ? ' (' + _('Memory Usage') + ': ' + data.memory + ')' : '';
		dom.content(el, [
			E('span', { 'style': 'color: var(--success, #22c55e); font-weight: bold;' }, label + ' ' + _('RUNNING')),
			' ',
			E('span', { 'style': 'color: var(--text-muted, #888); font-size: 0.9em;' }, mem)
		]);
	} else {
		dom.content(el, [
			E('span', { 'style': 'color: var(--danger, #ef4444); font-weight: bold;' }, label + ' ' + _('NOT RUNNING'))
		]);
	}
}

function addElementPoll(fn, el, interval, onDetach) {
	var missing = 0;

	var pollFn = function() {
		if (document.body.contains(el)) {
			missing = 0;
		} else if (++missing > 1) {
			poll.remove(pollFn);
			if (typeof onDetach === 'function')
				onDetach();
			return Promise.resolve();
		}

		return fn();
	};

	poll.add(pollFn, interval);

	return pollFn;
}

function checkOperationResult(resp) {
	if (!resp || resp.success !== true || resp.queued === true)
		throw new Error(msgText(resp, _('Service did not complete the request')));
	if (resp.status) updateStatus(resp.status);
	return resp;
}

var messages = {
	dae_not_installed: _('/usr/bin/dae is not installed'),
	dae_validate_failed: _('dae configuration validation failed'),
	invalid_core: _('Invalid core'),
	core_not_installed: _('Selected core is not installed'),
	layout_unmanaged: _('Entry file should only contain include { config.d/*.dae api.dae } for kdae managed editing.'),
	reload_failed: _('Failed to reload service'),
	restart_failed: _('Failed to restart service'),
	invalid_url: _('Invalid URL'),
	unsafe_target: _('Refusing to deploy to an unsafe target directory'),
	script_missing: _('Download script not found'),
	download_busy: _('A dashboard download is already running.'),
	download_failed: _('Failed to start download task'),
	log_clear_failed: _('Failed to clear logs'),
	invalid_dashboard_type: _('Invalid dashboard type'),
	native_secret_required: _('native_api.config_write requires secret or password_auth.'),
	native_listen_not_numeric: _('native_api.listen must be a numeric IP:port (for example 0.0.0.0:9527).')
};

function msgText(res, fallback) {
	if (!res || !Object.prototype.hasOwnProperty.call(messages, res.code))
		return (res && res.message) || fallback;
	var message = messages[res.code];
	if (!res.detail) return message;
	if (res.code === 'layout_unmanaged') return message + ' (' + res.detail + ')';
	if ([ 'dae_validate_failed', 'invalid_core', 'core_not_installed', 'script_missing' ].indexOf(res.code) !== -1)
		return message + ': ' + res.detail;
	return message;
}

function switchDashboardAndWait(type, deferApply, core, uiDir) {
	return callSwitchDashboardApi(type, !!deferApply, core || getConfiguredCore(), uiDir).then(function(resp) {
		if (resp && resp.saved && !resp.success) {
			var err = new Error(_('Settings were saved, but the service failed to restart.') + ' ' + (resp.message || ''));
			err.saved = true;
			throw err;
		}
		checkOperationResult(resp);
		return { pending: !!resp.pending_download, running: resp.status ? !!resp.status.running : null };
	});
}

function readFile(path) {
	if (fs.read_direct) {
		return fs.read_direct(path);
	}
	return fs.read(path);
}

// Map.save invokes its callback after every option has parsed, before reloading files.
function bindConfigSave(m, core) {
	m._pendingConfig = {};
	m._loadedConfig = {};
	m._configDirty = false;
	var save = m.save;
	m.save = function(callback, silent) {
		m._pendingConfig = {};
		return save.call(this, function() {
			return Promise.resolve().then(function() {
				return callback ? callback() : null;
			}).then(function() {
				var files = Object.keys(m._pendingConfig).map(function(path) {
					return { path: path, content: m._pendingConfig[path], expected: m._loadedConfig[path] };
				});
				if (!files.length) return;
				return callSaveConfig(core, files).then(function(resp) {
					if (!resp || resp.success !== true)
						throw new Error(msgText(resp, _('Failed to save configuration')));
					m._configDirty = true;
					files.forEach(function(file) { m._loadedConfig[file.path] = file.content; });
					m._pendingConfig = {};
				});
			});
		}, silent);
	};
}

function configFileOption(m, o, path) {
	o.load = function() {
		delete m._loadedConfig[path];
		return readFile(path).then(function(content) {
			if (typeof content !== 'string')
				throw new Error(_('Failed to read configuration') + ': ' + path);
			m._loadedConfig[path] = content;
			return content;
		});
	};
	o.write = function(section_id, formvalue) {
		if (!this.isActive(section_id) || formvalue == null) return;
		if (!Object.prototype.hasOwnProperty.call(m._loadedConfig, path))
			throw new Error(_('Configuration must be read successfully before saving') + ': ' + path);
		var content = formvalue.replace(/\r\n/g, '\n');
		if (content === m._loadedConfig[path]) {
			delete m._pendingConfig[path];
			return;
		}
		m._pendingConfig[path] = content;
	};
	o.remove = function(section_id) {
		return this.write(section_id, '');
	};
}

function bindCodeMirrorToMap(m, onSaveCallback) {
	return editor.bindCodeMirrorToMap(m, onSaveCallback, showNotification);
}

function initCodeMirror(textarea, onSaveCallback) {
	return editor.initCodeMirror(textarea, onSaveCallback, showNotification);
}

function renderHiddenPage(title, reason) {
	var hint = (reason === 'layout')
		? _('This configuration is merged. Edit it in Global Settings, or split the configuration to use this page.')
		: (reason === 'advanced')
		? _('This page belongs to the advanced mode. Enable Advanced Settings in the global settings to use it.')
		: _('This page belongs to a web dashboard. Select one in the global settings to use it.');

	return E('div', { 'class': 'cbi-map' }, [
		E('style', {}, '.cbi-page-actions { display: none !important; }'),
		E('h2', {}, title),
		E('div', { 'class': 'cbi-section' }, [
			E('p', {}, hint),
			E('p', {}, E('a', {
				'class': 'btn cbi-button cbi-button-action',
				'href': L.url('admin', 'services', 'daeuniverse', 'global')
			}, _('Open Global Settings')))
		])
	]);
}

function resolveConfigEntries(filesOrPath, core, fieldTitle) {
	var resolved = (typeof filesOrPath === 'function') ? filesOrPath(core) : filesOrPath;
	if (Array.isArray(resolved))
		return resolved;
	return [{ name: '_content', path: resolved, title: fieldTitle, rows: 25 }];
}

function createConfigFileView(filesOrPath, mapTitle, mapDesc, fieldTitle, successMsg, needRestart, opts) {
	var initialCore = 'honk';

	return view.extend({
		load: function() {
			return uci.load('daeuniverse').then(function() {
				initialCore = getConfiguredCore();
				return initialCore === 'honk' ? loadHonkLayout() : null;
			});
		},

		render: function() {
			var reason = hiddenTabReason(currentTab());

			if (reason)
				return renderHiddenPage(mapTitle, reason);

			var entries = resolveConfigEntries(filesOrPath, initialCore, fieldTitle);
			var desc = (typeof mapDesc === 'function') ? mapDesc(initialCore) : mapDesc;
			var m = new form.Map('daeuniverse', mapTitle, desc);

			var s = m.section(form.NamedSection, '_status');
			s.render = function() {
				return renderStatusHeader();
			};

			if (opts && typeof opts.renderBanner === 'function') {
				var banner = m.section(form.NamedSection, '_core_hint');
				banner.render = function() {
					return opts.renderBanner(initialCore);
				};
			}

			s = m.section(form.TypedSection, 'daeuniverse');
			s.anonymous = true;
			s.addremove = false;

			bindConfigSave(m, initialCore);
			this._configMap = m;
			entries.forEach(function(entry, idx) {
				var optName = entry.name || ('_content_' + idx);
				var o = s.option(form.TextValue, optName, entry.title, entry.description || undefined);
				o.rows = entry.rows || 25;
				o.wrap = 'off';
				configFileOption(m, o, entry.path);
			});

			bindCodeMirrorToMap(m);
			return m.render();
		},

		handleSaveApply: function(ev, mode) {
			var m = this._configMap;
			return this.handleSave(ev).then(function() {
				if (!m._configDirty) return { unchanged: true };
				if (!isServiceEnabled()) return { skipped: true };
				return (needRestart ? callRestart() : callReload()).then(checkOperationResult);
			}).then(function(resp) {
				m._configDirty = false;
				if (resp.unchanged) return;
				var message = resp.skipped
					? _('Configuration saved. DAE Universe is disabled, so the service was not started.')
					: (successMsg || _('Configuration saved and service reload triggered successfully.'));
				showNotification(null, E('p', message), 'info');
			}).catch(function(err) {
				showNotification(null, E('p', _('Failed to apply configuration:') + ' ' + (err.message || err)), 'error', 6000);
			});
		}
	});
}


function daeSettings() {
	return uci.get_first('daeuniverse', 'daeuniverse') || {};
}

function getHiddenTabs() {
	return navigation.tabs.filter(hiddenTabReason);
}

function hiddenTabReason(tab) {
	if (navigation.tabs.indexOf(tab) === -1) return null;
	var settings = daeSettings();
	if (tab === 'api') return settings.dashboard === 'none' ? 'dashboard' : null;
	if (settings.advanced !== '1') return 'advanced';
	return hasMergedHonkLayout() ? 'layout' : null;
}

function currentTab() {
	var dispatch = (window.L && L.env && Array.isArray(L.env.dispatchpath)) ? L.env.dispatchpath : [];
	var fromUrl = window.location.pathname.match(/\/daeuniverse\/([a-z0-9_-]+)/);

	return (dispatch.length > 3) ? dispatch[3] : (fromUrl ? fromUrl[1] : '');
}

function applyTabVisibility() {
	return uci.load('daeuniverse').then(function() {
		return getConfiguredCore() === 'honk' ? loadHonkLayout() : null;
	}).then(function() {
		return navigation.update(getHiddenTabs());
	}).catch(function() {
	});
}

function refreshTabVisibility() {
	uci.unload('daeuniverse');

	return applyTabVisibility();
}

applyTabVisibility();

function renderStatusHeader() {
	var statusEl = E('span', { 'id': 'daeu_status', 'style': 'font-weight: 500;' }, [
		E('em', {}, _('Collecting data...'))
	]);

	var reloadBtn = E('button', {
		'type': 'button',
		'class': 'btn cbi-button cbi-button-action',
		'click': function(ev) {
			var btn = ev.target;
			btn.disabled = true;
			btn.innerText = _('Reloading...');
			callReload().then(function(resp) {
				checkOperationResult(resp);
				btn.disabled = false;
				btn.innerText = _('Reload Service');
				showNotification(null, E('p', _('Service reload triggered successfully.')), 'info');
			}).catch(function(err) {
				btn.disabled = false;
				btn.innerText = _('Reload Service');
				showNotification(null, E('p', _('Failed to reload service:') + ' ' + (err.message || err)), 'error');
			});
		}
	}, _('Reload Service'));

	var statusError = E('span', { 'class': 'label warning', 'style': 'display: none;', 'role': 'status' });
	var section = E('div', { 'class': 'cbi-section' }, [
		E('h3', {}, _('Status')),
		E('div', { 'class': 'cbi-section-node' }, [
			E('div', { 'class': 'cbi-value' }, [
				E('label', { 'class': 'cbi-value-title' }, _('Running Status')),
				E('div', { 'class': 'cbi-value-field daeu-status-field' }, [
					statusEl,
					statusError,
					reloadBtn
				])
			])
		])
	]);

	function refreshStatus() {
		return callStatus().then(function(st) {
			if (!st || typeof st.running !== 'boolean')
				throw new Error(_('Unknown error'));
			updateStatus(st, statusEl);
			statusError.style.display = 'none';
		}).catch(function(err) {
			statusError.innerText = _('Failed to fetch service status:') + ' ' + (err.message || err) + ' ' + _('Retrying automatically.');
			statusError.style.display = 'inline';
		});
	}

	refreshStatus();
	addElementPoll(refreshStatus, statusEl, 5);

	return section;
}

return baseclass.extend({
	loadHonkLayout: loadHonkLayout,
	callConvertHonkLayout: callConvertHonkLayout,
	applyTabVisibility: applyTabVisibility,
	refreshTabVisibility: refreshTabVisibility,
	callStatus: callStatus,
	callGetCores: callGetCores,
	callPrepareCoreSwitch: callPrepareCoreSwitch,
	callValidateConfig: callValidateConfig,
	callSaveConfig: callSaveConfig,
	bindConfigSave: bindConfigSave,
	configFileOption: configFileOption,
	checkOperationResult: checkOperationResult,
	callReload: callReload,
	callRestart: callRestart,
	callGetLog: callGetLog,
	callClearLog: callClearLog,
	callDashboardInfo: callDashboardInfo,
	callDownloadDashboard: callDownloadDashboard,
	callDownloadStatus: callDownloadStatus,
	callSwitchDashboardApi: callSwitchDashboardApi,
	readFile: readFile,
	ensureCodeMirror: editor.ensureCodeMirror,
	formatEditor: editor.formatEditor,
	initCodeMirror: initCodeMirror,
	bindCodeMirrorToMap: bindCodeMirrorToMap,
	renderStatusHeader: renderStatusHeader,
	createConfigFileView: createConfigFileView,
	switchDashboardAndWait: switchDashboardAndWait,
	isServiceEnabled: isServiceEnabled,
	getConfiguredCore: getConfiguredCore,
	coreLabel: coreLabel,
	showNotification: showNotification,
	msgText: msgText,
	updateStatus: updateStatus,
	addElementPoll: addElementPoll
});
