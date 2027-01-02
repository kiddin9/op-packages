'use strict';
'require view';
'require form';
'require ui';
'require uci';
'require daeuniverse.common as daeu';
'require daeuniverse.dashprofiles as dash';

// uci.get() includes staged values. A previous Save can therefore make a
// pending switch look unchanged until the user presses Save & Apply.
function pendingOptions(changes, sid) {
	var rows = (changes && changes.daeuniverse) || [];
	return rows.filter(function(row) { return row[1] === sid; })
		.map(function(row) { return row[2]; });
}

function prepareCore(core) {
	return daeu.callPrepareCoreSwitch(core).then(function(res) {
		if (!res || res.success !== true)
			throw new Error(daeu.msgText(res, _('Failed to prepare target core')));
		if (res.warning)
			daeu.showNotification(null, E('p', daeu.msgText(res.warning)), 'warning', 6000);
	});
}

function syncDashboard(core, dashboard) {
	return daeu.switchDashboardAndWait(dashboard, true, core).then(function(res) {
		if (res && res.pending)
			daeu.showNotification(null, E('p', _('Saved, but the panel files are not installed yet — download the panel first.')), 'warning');
	});
}

function applySettings(mode) {
	if (!ui.changes || typeof ui.changes.apply !== 'function')
		throw new Error(_('Unable to apply service settings'));
	var applyResult = ui.changes.apply(mode == '0');
	return Promise.resolve(applyResult).then(function(result) {
		if (result === false || (result && result.success === false))
			throw new Error(_('Failed to apply service settings'));
		return { applyPending: applyResult === undefined };
	});
}

function applyEditor(sid, dirty) {
	if (!dirty || uci.get('daeuniverse', sid, 'enabled') !== '1') {
		daeu.showNotification(null, E('p', _('Configuration saved.')), 'info');
		return;
	}
	return daeu.callReload().then(function(resp) {
		daeu.checkOperationResult(resp);
		daeu.showNotification(null, E('p', _('Configuration saved and service reload triggered successfully.')), 'info');
	});
}

return view.extend({
	load: function() {
		return Promise.all([
			uci.load('daeuniverse'),
			daeu.callGetCores().catch(function() { return {}; }),
			daeu.loadHonkLayout()
		]);
	},

	render: function(loadResults) {
		var coresInfo = loadResults[1] || {};
		var installed = coresInfo.installed_cores || { honk: true, dae: true };
		var versions = coresInfo.versions || {};

		var sections = uci.sections('daeuniverse', 'daeuniverse');
		var sid = (sections && sections[0]) ? sections[0]['.name'] : '@daeuniverse[0]';
		var initialCore = uci.get('daeuniverse', sid, 'core') || 'honk';
		if (initialCore !== 'dae' && initialCore !== 'honk') initialCore = 'honk';

		var m, s;
		var layoutOptions = [];
		this._layoutStatus = loadResults[2];
		this._layoutBusy = false;
		this._layoutNeedsRefresh = false;
		this._sectionId = sid;

		m = new form.Map('daeuniverse', _('Global Settings'), _('Configure global settings for DAE Universe.'));

		s = m.section(form.NamedSection, '_status');
		s.render = function() {
			return daeu.renderStatusHeader();
		};

		s = m.section(form.TypedSection, 'daeuniverse');
		s.anonymous = true;
		s.addremove = false;

		this.addServiceOptions(s, installed, versions, layoutOptions);
		this.addEditor(m, s, sid, initialCore, layoutOptions);
		var self = this;
		this._initialCore = initialCore;
		this._configMap = m;
		this._layoutOptions = layoutOptions;
		daeu.bindConfigSave(m, initialCore);
		var mapSave = m.save;
		m.save = function() {
			var args = arguments;
			return Promise.resolve().then(function() {
				self.assertLayoutWritable();
				return mapSave.apply(m, args).then(function(result) {
					self._layoutValues = self.layoutValues();
					return result;
				});
			});
		};
		if (initialCore === 'honk') {
			var layoutSection = m.section(form.NamedSection, '_layout');
			layoutSection.render = function() { return self.renderLayoutControls(); };
		}
		return m.render().then(function(node) {
			self._layoutValues = self.layoutValues();
			return node;
		});
	},

	layoutValues: function() {
		var sid = this._sectionId;
		return this._layoutOptions.map(function(option) { return JSON.stringify(option.formvalue(sid)); });
	},

	addServiceOptions: function(s, installed, versions, layoutOptions) {
		var o;
		var installedVers = [];
		if (versions.honk) installedVers.push('honk ' + versions.honk);
		if (versions.dae) installedVers.push('dae ' + versions.dae);
		var enabledDesc = installedVers.length
			? _('Installed versions:') + ' ' + installedVers.join(' \u00b7 ')
			: null;

		o = s.option(form.Flag, 'enabled', _('Enabled'), enabledDesc);
		o.rmempty = false;

		var coreDesc = _('Select the proxy engine core. Each core uses its own native configuration directory under /etc/daeuniverse/.');

		layoutOptions.push(o);
		o = s.option(form.ListValue, 'core', _('Core Engine'), coreDesc);
		o.value('honk', installed.honk !== false ? _('honk') : _('honk (Not installed)'));
		o.value('dae', installed.dae !== false ? _('dae') : _('dae (Not installed)'));
		o.default = 'honk';
		o.rmempty = false;
		o.validate = function(section_id, value) {
			if (value === 'honk' && installed.honk === false)
				return _('honk-core is not installed on this system.');
			if (value === 'dae' && installed.dae === false)
				return _('dae is not installed on this system.');
			return true;
		};
		this._coreOption = o;
		layoutOptions.push(o);

		o = s.option(form.Flag, 'advanced', _('Advanced Settings'), _('Enable to display full configuration editor and advanced routing/DNS/node tabs.'));
		o.rmempty = false;
		o.default = '0';

		layoutOptions.push(o);
		o = s.option(form.ListValue, 'dashboard', _('Dashboard Type'), _('Select the active web dashboard.'));
		o.value('none', _('None'));
		dash.order.forEach(function(k) { o.value(k, dash.profiles[k].label()); });
		o.default = 'doona';
		layoutOptions.push(o);
	},

	addEditor: function(m, s, sid, initialCore, layoutOptions) {
		var o;
		var globalFilePath = (initialCore === 'dae')
			? '/etc/daeuniverse/dae/config.d/global.dae'
			: '/etc/daeuniverse/honk/config.dae';

		var entryOption = initialCore === 'dae' ? 'dae_config_file' : 'honk_config_file';
		var defaultEntry = initialCore === 'dae'
			? '/etc/daeuniverse/dae/config.dae'
			: '/etc/daeuniverse/honk/config.dae';
		var customEntry = uci.get('daeuniverse', sid, entryOption);
		if (customEntry && customEntry !== defaultEntry) {
			o = s.option(form.DummyValue, '_entry_hint', _('Entry File'));
			o.cfgvalue = function() { return customEntry; };
			o.description = _('The built-in editor only supports the default managed configuration entry.');
			o.depends('advanced', '1');
		} else {
			if (initialCore === 'dae') {
				o = s.option(form.DummyValue, '_entry_hint', _('Entry File'));
				o.depends('advanced', '1');
				o.rawhtml = true;
				o.cfgvalue = function() {
					return '<code>/etc/daeuniverse/dae/config.dae</code> &mdash; ' +
						_('automatically includes config.d/*.dae and api.dae.');
				};
			}
			o = s.option(form.TextValue, '_config', _('Global Configuration'),
				(initialCore === 'dae')
					? _('Editing /etc/daeuniverse/dae/config.d/global.dae (dae core).')
					: _('Editing /etc/daeuniverse/honk/config.dae (honk core). Configure include for split configs or full global block.')
			);
			o.depends('advanced', '1');
			o.rows = 25;
			o.wrap = 'off';
			layoutOptions.push(o);
			daeu.configFileOption(m, o, globalFilePath);
			daeu.bindCodeMirrorToMap(m);
		}
	},

	assertLayoutWritable: function() {
		if (this._layoutNeedsRefresh || this._layoutBusy) {
			var message = this._layoutNeedsRefresh
				? _('Configuration layout changed. Refresh this page before editing or saving.')
				: _('Configuration layout conversion is in progress. Wait before editing or saving.');
			daeu.showNotification(null, E('p', message), 'error', 6000);
			throw new Error(message);
		}
	},

	hasLayoutEdits: function() {
		var saved = this._layoutValues;
		return !saved || this.layoutValues().some(function(value, index) {
			return value !== saved[index];
		});
	},

	checkLayoutEdits: function() {
		var self = this;
		return uci.changes().then(function(changes) {
			if (self.hasLayoutEdits() || Object.keys(changes || {}).some(function(config) {
				return changes[config] && changes[config].length;
			})) throw new Error(_('Save or revert all unsaved changes, then refresh this page before converting the configuration layout.'));
		});
	},

	renderLayoutControls: function() {
		var self = this;
		var status = this._layoutStatus || { supported: false };
		var label = status.layout === 'merged' ? _('Merged configuration') :
			status.layout === 'split' ? _('Split configuration') : _('Mixed configuration');
		this._layoutButtons = [ [ 'merge', _('Merge Configuration') ], [ 'split', _('Split Configuration') ] ].map(function(item) {
			return E('button', {
				'type': 'button', 'class': 'btn cbi-button cbi-button-action',
				'disabled': (status.supported !== true || self._layoutNeedsRefresh || self._layoutBusy) ? true : null,
				'click': function() { return self.convertLayout(item[0]); }
			}, item[1]);
		});
		return E('div', { 'class': 'cbi-section' }, [
			E('h3', { 'style': 'display:flex;align-items:center;gap:12px;flex-wrap:wrap' }, [
				_('Configuration Layout'),
				status.supported === true ? E('span', { 'class': 'label', 'role': 'status', 'style': 'font-size:12px;font-weight:normal' }, _('Current layout:') + ' ' + label) : ''
			]),
			E('p', {}, _('Merge effective configuration into the main file, or split DNS, nodes and routing into separate files. API configuration always stays separate.')),
			status.supported === true ? '' : E('p', { 'role': 'status' }, status.message || _('Configuration layout conversion is unavailable.')),
			E('div', { 'style': 'display:flex;gap:8px;flex-wrap:wrap' }, this._layoutButtons)
		]);
	},

	convertLayout: function(mode) {
		if (this._layoutBusy || this._layoutNeedsRefresh || this._initialCore !== 'honk' ||
			!this._layoutStatus || this._layoutStatus.supported !== true) return Promise.resolve();
		var self = this;
		this._layoutBusy = true;
		var root = this._configMap.root;
		var wasInert = root ? root.inert : false;
		if (root) root.inert = true;
		this._layoutButtons.forEach(function(button) { button.disabled = true; });
		return this.checkLayoutEdits().then(function() {
			if (self._coreOption.formvalue(self._sectionId) !== 'honk')
				throw new Error(_('Save or revert the core selection, then refresh this page before converting the configuration layout.'));
			return daeu.callConvertHonkLayout(mode);
		}).then(function(resp) {
			if (!resp || resp.success !== true)
				throw new Error(daeu.msgText(resp, _('Failed to convert configuration layout.')));
			// Files may have changed even if the success response is incomplete.
			self._layoutNeedsRefresh = true;
			if (resp.layout !== (mode === 'merge' ? 'merged' : 'split') || typeof resp.changed !== 'boolean' ||
				typeof resp.backup_dir !== 'string' || (resp.changed && !resp.backup_dir))
				throw new Error(_('Invalid configuration layout response.'));
			var reload = resp.changed && daeu.isServiceEnabled();
			var finishing = false;
			var reloadError = E('p', { 'class': 'alert-message warning', 'role': 'alert', 'style': 'display:none' });
			ui.showModal(_('Configuration Layout'), [
				E('p', {}, resp.changed ? _('Configuration layout converted.') : _('Configuration layout is already in the requested mode.')),
				E('p', {}, _('Backup directory:') + ' ' + (resp.backup_dir || _('No files changed.'))),
				reloadError,
				E('div', { 'class': 'right' }, [
					E('button', { 'type': 'button', 'class': 'btn cbi-button-action', 'click': function(ev) {
						if (finishing) return Promise.resolve();
						finishing = true;
						var button = ev.currentTarget;
						button.disabled = true;
						reloadError.style.display = 'none';
						return self.checkLayoutEdits().then(function() {
							return reload ? daeu.callReload().then(daeu.checkOperationResult) : null;
						}).then(function() {
							window.location.reload();
						}).catch(function(err) {
							reloadError.innerText = _('Failed to reload service:') + ' ' + (err.message || String(err));
							reloadError.style.display = 'block';
						}).finally(function() {
							finishing = false;
							button.disabled = false;
						});
					} }, reload ? _('Reload and Refresh') : _('Refresh Page'))
				])
			]);
		}).catch(function(err) {
			daeu.showNotification(null, E('p', _('Failed to convert configuration layout:') + ' ' + (err.message || err)), 'error', 6000);
		}).finally(function() {
			self._layoutBusy = false;
			if (root && !self._layoutNeedsRefresh) root.inert = wasInert;
			self._layoutButtons.forEach(function(button) { button.disabled = self._layoutNeedsRefresh; });
		});
	},

	handleSaveApply: function(ev, mode) {
		try { this.assertLayoutWritable(); } catch (err) { return Promise.reject(err); }
		var sid = this._sectionId;
		var oldCore = uci.get('daeuniverse', sid, 'core') || 'honk';
		var oldDashboard = uci.get('daeuniverse', sid, 'dashboard') || 'doona';
		var selectedCore = (this._coreOption && this._coreOption.formvalue(sid)) || oldCore;
		var self = this;

		var coreChanged, dashboardChanged;
		return uci.changes().then(function(changes) {
			var staged = pendingOptions(changes, sid);
			coreChanged = selectedCore !== oldCore || staged.indexOf('core') !== -1;
			dashboardChanged = staged.indexOf('dashboard') !== -1;
			if (coreChanged) return prepareCore(selectedCore);
		}).then(function() {
			return self.handleSave(ev);
		}).then(function() {
			var newDashboard = uci.get('daeuniverse', sid, 'dashboard') || 'doona';
			var newCore = uci.get('daeuniverse', sid, 'core') || 'honk';
			if (coreChanged || dashboardChanged || newDashboard !== oldDashboard || newCore !== oldCore)
				return syncDashboard(newCore, newDashboard);
		}).then(function() {
			daeu.applyTabVisibility();
			return uci.changes();
		}).then(function(changes) {
			if (changes && changes.daeuniverse && changes.daeuniverse.length)
				return applySettings(mode);
			return applyEditor(sid, self._configMap._configDirty);
		}).then(function(result) {
			if (result && result.applyPending) return;
			self._configMap._configDirty = false;
		}).catch(function(err) {
			daeu.showNotification(null, E('p', _('Failed to apply configuration:') + ' ' + (err.message || err)), 'error', 6000);
		});
	}
});
