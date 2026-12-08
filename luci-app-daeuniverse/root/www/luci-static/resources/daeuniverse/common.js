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
'require session';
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
	expect: { success: true }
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
	expect: { }
});

var callSwitchDashboardApi = rpc.declare({
	object: 'luci.daeuniverse',
	method: 'switch_dashboard_api',
	params: [ 'type', 'defer_apply', 'core' ],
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
		} else if ([ 'merged', 'split', 'mixed' ].indexOf(resp.layout) === -1 ||
			!Array.isArray(resp.files) || !resp.files.length ||
			!resp.files.every(function(path) { return typeof path === 'string' && path.charAt(0) === '/'; })) {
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

function msgText(res, fallback) {
	var d = (res && res.detail) ? String(res.detail) : '';

	if (res && res.code) {
		switch (res.code) {
		case 'dae_not_installed':
			return _('/usr/bin/dae is not installed');
		case 'dae_validate_failed':
			return _('dae configuration validation failed') + (d ? ': ' + d : '');
		case 'invalid_core':
			return _('Invalid core') + (d ? ': ' + d : '');
		case 'core_not_installed':
			return _('Selected core is not installed') + (d ? ': ' + d : '');
		case 'layout_unmanaged':
			return _('Entry file should only contain include { config.d/*.dae api.dae } for kdae managed editing.') + (d ? ' (' + d + ')' : '');
		case 'reload_failed':
			return _('Failed to reload service');
		case 'restart_failed':
			return _('Failed to restart service');
		case 'invalid_url':
			return _('Invalid URL');
		case 'unsafe_target':
			return _('Refusing to deploy to an unsafe target directory');
		case 'script_missing':
			return _('Download script not found') + (d ? ': ' + d : '');
		case 'download_failed':
			return _('Failed to start download task');
		case 'invalid_dashboard_type':
			return _('Invalid dashboard type');
		case 'native_secret_required':
			return _('native_api.config_write requires secret or password_auth.');
		case 'native_listen_not_numeric':
			return _('native_api.listen must be a numeric IP:port (for example 0.0.0.0:9527).');
		}
	}

	return (res && res.message) || fallback;
}

function switchDashboardAndWait(type, deferApply, core) {
	return callSwitchDashboardApi(type, !!deferApply, core || getConfiguredCore()).then(function(resp) {
		checkOperationResult(resp);
		return { pending: !!resp.pending_download, running: resp.status ? !!resp.status.running : null };
	});
}

var DOWNLOAD_MAX_TICKS = 900;
var DOWNLOAD_STALE_TICKS = 90;
var activeDownloadCancel = null;

function triggerDashboardDownload(url, type, logBox, progressWrap, onFinish) {
	progressWrap.style.display = 'block';
	logBox.innerText = _('Initializing download task...\n');

	var ticks = 0, stale = 0, idleTicks = 0, lastStatus = '', lastLog = '', pollFn = null;
	var statusError = false, logBeforeError = '';

	if (activeDownloadCancel)
		activeDownloadCancel();

	function stop() {
		if (pollFn) {
			poll.remove(pollFn);
			pollFn = null;
		}

		if (activeDownloadCancel === cancel)
			activeDownloadCancel = null;
	}

	function cancel() {
		stop();

		if (onFinish)
			onFinish(false);
	}

	activeDownloadCancel = cancel;

	function fail(message) {
		stop();
		if (message) {
			logBox.innerText += message + '\n';
			logBox.scrollTop = logBox.scrollHeight;
		}
		if (onFinish)
			onFinish(false);
	}

	callDownloadDashboard(url, type).then(function(resp) {
		if (!resp || resp.success === false) {
			fail(_('Failed to trigger download:') + ' ' + (resp ? msgText(resp, _('Unknown error')) : _('Unknown error')));
			return;
		}

		pollFn = function() {
			if (!document.body.contains(progressWrap)) {
				stop();
				return Promise.resolve();
			}

			if (++ticks > DOWNLOAD_MAX_TICKS) {
				fail(_('Download did not finish in time.'));
				return Promise.resolve();
			}

			return callDownloadStatus().then(function(sResp) {
				if (!sResp || typeof sResp.status !== 'string' || !sResp.status)
					throw new Error(_('Unknown error'));

				if (statusError) {
					logBox.innerText = logBeforeError;
					statusError = false;
				}

				if (sResp.status !== lastStatus || sResp.log !== lastLog) {
					lastStatus = sResp.status;
					lastLog = sResp.log || '';
					stale = 0;
				} else {
					stale++;
				}

				if (sResp.log) {
					logBox.innerText = sResp.log;
					logBox.scrollTop = logBox.scrollHeight;
				}

				idleTicks = (sResp.status === 'IDLE') ? idleTicks + 1 : 0;

				if (sResp.status === 'SUCCESS') {
					stop();
					logBox.scrollTop = logBox.scrollHeight;
					if (onFinish)
						onFinish(true);
				} else if (sResp.status === 'FAILED') {
					fail(null);
				} else if (idleTicks >= 5) {
					fail(_('Download task did not start. Check the system log.'));
				} else if (stale > DOWNLOAD_STALE_TICKS) {
					fail(_('Download task stopped reporting progress.'));
				}
			}).catch(function(err) {
				if (!statusError) logBeforeError = logBox.innerText;
				statusError = true;
				logBox.innerText = logBeforeError + '\n' + _('Failed to fetch download status:') + ' ' +
					(err.message || err) + ' ' + _('Retrying automatically.');
				logBox.scrollTop = logBox.scrollHeight;
			});
		};

		poll.add(pollFn, 1);
	}).catch(function(err) {
		fail(_('Download error:') + ' ' + (err.message || err));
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
					return { path: path, content: m._pendingConfig[path] };
				});
				if (!files.length) return;
				return callSaveConfig(core, files).then(function(resp) {
					if (!resp || resp.success !== true)
						throw new Error(msgText(resp, _('Failed to save configuration')));
					m._pendingConfig = {};
				});
			});
		}, silent);
	};
}

function configFileOption(m, o, path, onChange) {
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
		m._configDirty = true;
		if (onChange) onChange();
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

var ADVANCED_TABS = [ 'dns', 'node', 'route' ];
var MENU_BASE_KEY = 'daeu-menu-base';
var MENU_STATE_KEY = 'daeu-menu-state';

function daeSettings() {
	return uci.get_first('daeuniverse', 'daeuniverse') || {};
}

function getHiddenTabs() {
	var settings = daeSettings();
	var hidden = [];

	if (settings.advanced !== '1' || hasMergedHonkLayout())
		hidden = hidden.concat(ADVANCED_TABS);

	if (settings.dashboard === 'none')
		hidden.push('api');

	return hidden;
}

function hiddenTabReason(tab) {
	var settings = daeSettings();

	if (tab && ADVANCED_TABS.indexOf(tab) !== -1 && settings.advanced !== '1')
		return 'advanced';

	if (tab && ADVANCED_TABS.indexOf(tab) !== -1 && hasMergedHonkLayout())
		return 'layout';

	if (tab === 'api' && settings.dashboard === 'none')
		return 'dashboard';

	return null;
}

function currentTab() {
	var dispatch = (window.L && L.env && Array.isArray(L.env.dispatchpath)) ? L.env.dispatchpath : [];
	var fromUrl = window.location.pathname.match(/\/daeuniverse\/([a-z0-9_-]+)/);

	return (dispatch.length > 3) ? dispatch[3] : (fromUrl ? fromUrl[1] : '');
}

function daeuMenuNode(tree) {
	var node = tree;

	[ 'admin', 'services', 'daeuniverse' ].forEach(function(name) {
		node = (node && node.children) ? node.children[name] : null;
	});

	return node || null;
}

function hideMenuEntries(hidden) {
	var state = hidden.join(',');

	return ui.menu.load().then(function(tree) {
		if (!L.isObject(tree) || !L.isObject(tree.children))
			return;

		var cached = session.getLocalData('menu');
		var base = session.getLocalData(MENU_BASE_KEY);

		if (!L.isObject(cached) || !L.isObject(base)) {
			base = JSON.parse(JSON.stringify(tree));
			session.setLocalData(MENU_BASE_KEY, base);
		}

		if (L.isObject(cached) && session.getLocalData(MENU_STATE_KEY) === state)
			return;

		var filtered = JSON.parse(JSON.stringify(base));
		var root = daeuMenuNode(filtered);

		if (root && L.isObject(root.children)) {
			hidden.forEach(function(name) {
				if (root.children[name])
					root.children[name].satisfied = false;
			});
		}

		ui.menu.menu = filtered;

		session.setLocalData('menu', filtered);
		session.setLocalData(MENU_STATE_KEY, state);
	}).catch(function() {});
}

function hideTabLinks(hidden) {
	var allTargets = {};
	ADVANCED_TABS.concat(['api']).forEach(function(name) {
		allTargets[L.url('admin', 'services', 'daeuniverse', name)] = hidden.indexOf(name) !== -1;
	});

	document.querySelectorAll('a[href]').forEach(function(link) {
		if (link.closest('#view') || !(link.pathname in allTargets))
			return;

		var el = link.closest('li') || link;
		if (allTargets[link.pathname]) {
			el.style.setProperty('display', 'none', 'important');
		} else {
			el.style.removeProperty('display');
		}
	});
}

var lateLinks = null;

function watchLateLinks() {
	if (lateLinks || !window.MutationObserver)
		return;

	var queued = false;

	lateLinks = new MutationObserver(function() {
		if (queued)
			return;

		queued = true;

		window.setTimeout(function() {
			queued = false;
			hideTabLinks(getHiddenTabs());
		}, 100);
	});

	lateLinks.observe(document.body, { childList: true, subtree: true });
}

function applyTabVisibility() {
	return uci.load('daeuniverse').then(function() {
		return getConfiguredCore() === 'honk' ? loadHonkLayout() : null;
	}).then(function() {
		var hidden = getHiddenTabs();

		hideTabLinks(hidden);
		watchLateLinks();

		return hideMenuEntries(hidden);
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

editor.preloadCodeMirror();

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
	preloadCodeMirror: editor.preloadCodeMirror,
	formatEditor: editor.formatEditor,
	initCodeMirror: initCodeMirror,
	bindCodeMirrorToMap: bindCodeMirrorToMap,
	renderStatusHeader: renderStatusHeader,
	createConfigFileView: createConfigFileView,
	triggerDashboardDownload: triggerDashboardDownload,
	switchDashboardAndWait: switchDashboardAndWait,
	isServiceEnabled: isServiceEnabled,
	getConfiguredCore: getConfiguredCore,
	coreLabel: coreLabel,
	showNotification: showNotification,
	msgText: msgText,
	updateStatus: updateStatus,
	addElementPoll: addElementPoll
});
