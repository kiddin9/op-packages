'use strict';
'require view';
'require rpc';
'require poll';
'require ui';

const callGetLog = rpc.declare({
	object: 'luci.cloudflared',
	method: 'get_log',
	params: [ 'lines', 'level' ],
	expect: { }
});

const callClearLog = rpc.declare({
	object: 'luci.cloudflared',
	method: 'clear_log',
	expect: { }
});

function formatLocalTimestamps(text) {
	if (!text)
		return '';
	const pad = function(n) { return (n < 10 ? '0' : '') + n; };
	return text.replace(/\b(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z)\b/g, function(match) {
		const d = new Date(match);
		if (isNaN(d.getTime()))
			return match;
		return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()) +
			' ' + pad(d.getHours()) + ':' + pad(d.getMinutes()) + ':' + pad(d.getSeconds());
	});
}

return view.extend({
	handleSaveApply: null,
	handleSave: null,
	handleReset: null,
	_firstLoad: true,
	_logsLoading: false,
	_autoRefresh: true,
	_currentLevel: '',
	_currentLines: 200,
	_rootNode: null,

	load: function() {
		return L.resolveDefault(callGetLog(this._currentLines, this._currentLevel), {});
	},

	applyLogsDom: function(res, forceBottom) {
		const root = this._rootNode || document;
		const area = root.querySelector('#cf_log_content');
		if (!area)
			return;

		const isNearBottom = forceBottom || this._firstLoad || ((area.scrollHeight - area.scrollTop - area.clientHeight) <= 40);
		const logs = (res && Array.isArray(res.logs)) ? res.logs : null;
		const rawText = logs
			? (logs.length > 0 ? logs.join('\n') : '')
			: ((res && res.log) ? res.log : '');
		const text = formatLocalTimestamps(rawText);

		area.value = text ? text : _('No log entries found.');
		if (text && isNearBottom)
			area.scrollTop = area.scrollHeight;

		const clearBtn = root.querySelector('#cf_clear_log_btn');
		if (clearBtn && res && res.source) {
			clearBtn.style.display = (res.source === 'syslog') ? 'none' : 'inline-block';
		}

		this._firstLoad = false;
	},

	updateLogs: function(forceBottom) {
		if (this._logsLoading)
			return Promise.resolve();
		this._logsLoading = true;
		return L.resolveDefault(callGetLog(this._currentLines, this._currentLevel), {}).then(L.bind(function(res) {
			this.applyLogsDom(res, forceBottom);
		}, this)).finally(L.bind(function() {
			this._logsLoading = false;
		}, this));
	},

	handleClearLogs: function() {
		if (!window.confirm(_('Clear logs?')))
			return;
		return callClearLog().then(L.bind(function(res) {
			if (res && res.ok) {
				ui.addTimeLimitedNotification(null, E('p', _('Logs cleared.')), 3000, 'info');
			} else {
				ui.addTimeLimitedNotification(null, E('p', _('Failed to clear logs.')), 5000, 'error');
			}
			return this.updateLogs(true);
		}, this)).catch(function(err) {
			ui.addTimeLimitedNotification(null, E('p', _('Request failed: %s').format(err.message || err)), 5000, 'error');
		});
	},

	render: function(initialData) {
		const self = this;

		const styleEl = E('style', {}, [
			'.cf-log-toolbar { display: flex; flex-wrap: wrap; align-items: center; gap: 10px; margin-bottom: 10px; }',
			'.cf-log-toolbar label { display: inline-flex; align-items: center; gap: 6px; margin: 0; font-size: 13px; }',
			'.cf-log-toggle { cursor: pointer; user-select: none; color: #555; }',
			'.cf-log-toggle input { margin: 0; cursor: pointer; }',
			'#cf_log_content { width: 100% !important; height: 60vh; min-height: 400px; font-family: monospace; font-size: 12px; line-height: 1.5; background: #f5f5f5; color: #333; border: 1px solid #ccc; padding: 10px; resize: vertical; border-radius: 4px; box-sizing: border-box; overflow-y: auto; white-space: pre-wrap; word-break: break-all; }',
			'@media (prefers-color-scheme: dark) {',
			'  .cf-log-toggle { color: #94a3b8; }',
			'  #cf_log_content { background: #0f172a; color: #e2e8f0; border-color: #334155; }',
			'}',
			'[data-darkmode="true"] .cf-log-toggle, [data-theme="dark"] .cf-log-toggle, .dark .cf-log-toggle { color: #94a3b8; }',
			'[data-darkmode="true"] #cf_log_content, [data-theme="dark"] #cf_log_content, .dark #cf_log_content { background: #0f172a; color: #e2e8f0; border-color: #334155; }'
		].join('\n'));

		const levelSelect = E('select', {
			'class': 'cbi-input-select',
			'style': 'width:auto;',
			'change': function(ev) {
				self._currentLevel = ev.target.value;
				self.updateLogs(true);
			}
		}, [
			E('option', { value: '' }, _('All Levels')),
			E('option', { value: 'fatal' }, 'FATAL'),
			E('option', { value: 'error' }, 'ERROR'),
			E('option', { value: 'warn' }, 'WARN'),
			E('option', { value: 'info' }, 'INFO'),
			E('option', { value: 'debug' }, 'DEBUG')
		]);

		const linesSelect = E('select', {
			'class': 'cbi-input-select',
			'style': 'width:auto;',
			'change': function(ev) {
				self._currentLines = parseInt(ev.target.value, 10) || 200;
				self.updateLogs(true);
			}
		}, [
			E('option', { value: '100' }, '100'),
			E('option', { value: '200', selected: 'selected' }, '200'),
			E('option', { value: '500' }, '500')
		]);

		const autoCheckbox = E('input', {
			'type': 'checkbox',
			'checked': 'checked',
			'change': function(ev) {
				self._autoRefresh = !!ev.target.checked;
				if (self._autoRefresh)
					self.updateLogs(false);
			}
		});

		const refreshBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-action',
			'click': ui.createHandlerFn(this, function() {
				return this.updateLogs(true);
			})
		}, _('Refresh Logs'));

		const clearBtn = E('button', {
			'type': 'button',
			'id': 'cf_clear_log_btn',
			'class': 'btn cbi-button cbi-button-reset',
			'click': ui.createHandlerFn(this, 'handleClearLogs')
		}, _('Clear Logs'));

		const area = E('textarea', {
			'id': 'cf_log_content',
			'readonly': 'readonly'
		}, _('Loading logs...'));

		const node = E('div', { 'class': 'cbi-map' }, [
			styleEl,
			E('h2', {}, _('Cloudflare Tunnel') + ' - ' + _('Logs')),
			E('div', { 'class': 'cbi-map-descr' }, _('View and manage Cloudflare Tunnel runtime logs.')),
			E('fieldset', { 'class': 'cbi-section' }, [
				E('legend', {}, _('Logs')),
				E('div', { 'class': 'cbi-section-node' }, [
					E('div', { 'class': 'cf-log-toolbar' }, [
						E('label', {}, [ _('Level') + ':', levelSelect ]),
						E('label', {}, [ _('Lines') + ':', linesSelect ]),
						refreshBtn,
						clearBtn,
						E('label', { 'class': 'cf-log-toggle' }, [ autoCheckbox, _('Auto Refresh') ])
					]),
					area
				])
			])
		]);

		this._rootNode = node;
		this.applyLogsDom(initialData || {}, true);

		if (typeof window.requestAnimationFrame === 'function') {
			window.requestAnimationFrame(function() {
				area.scrollTop = area.scrollHeight;
			});
		}

		poll.add(L.bind(function() {
			if (document.hidden || !this._autoRefresh)
				return;
			return this.updateLogs(false);
		}, this), 5);

		return node;
	}
});
