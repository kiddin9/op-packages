'use strict';
'require view';
'require rpc';
'require poll';
'require ui';

var callGetLog = rpc.declare({
	object: 'luci.linkback',
	method: 'get_log'
});

var callClearLog = rpc.declare({
	object: 'luci.linkback',
	method: 'clear_log'
});

return view.extend({
	handleSaveApply: null,
	handleSave: null,
	handleReset: null,
	_firstLoad: true,

	injectStyle: function() {
		if (document.getElementById('linkback_log_style'))
			return;

		var css = [
			'#linkback_log_content { width:100%; height:60vh; min-height:420px; background:#f5f5f5; color:#333; padding:10px; border:1px solid #ccc; border-radius:4px; font-family:monospace; font-size:12px; line-height:1.5; overflow-y:auto; white-space:pre-wrap; word-break:break-all; box-sizing:border-box; resize:vertical; }',
			'@media (prefers-color-scheme: dark) {',
			'  #linkback_log_content { background:#0f172a; color:#e2e8f0; border-color:#334155; }',
			'}',
			'[data-darkmode="true"] #linkback_log_content, [data-theme="dark"] #linkback_log_content, .dark #linkback_log_content { background:#0f172a; color:#e2e8f0; border-color:#334155; }'
		].join('\n');

		document.head.appendChild(E('style', { id: 'linkback_log_style' }, css));
	},

	render: function() {
		var self = this;
		this.injectStyle();

		var toolbar = E('div', { 'style': 'margin-bottom: 8px; display: flex; gap: 8px;' }, [
			E('button', {
				'type': 'button',
				'class': 'btn cbi-button cbi-button-action',
				'click': ui.createHandlerFn(this, function() {
					return self.updateLogs(true);
				})
			}, _('Refresh Logs')),
			E('button', {
				'type': 'button',
				'class': 'btn cbi-button cbi-button-reset',
				'click': ui.createHandlerFn(this, function() {
					if (window.confirm(_('Clear logs?'))) {
						return callClearLog().then(function() {
							return self.updateLogs(true);
						});
					}
				})
			}, _('Clear Logs'))
		]);

		var area = E('textarea', {
			id: 'linkback_log_content',
			readonly: 'readonly'
		}, _('Loading logs...'));

		this.updateLogs(true);

		poll.add(L.bind(function() {
			if (document.hidden) return;
			return this.updateLogs(false);
		}, this), 5);

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, _('LinkBack') + ' - ' + _('Log')),
			E('div', { 'class': 'cbi-map-descr' }, _('Real-time routing adjustments and health check state transitions from the linkbackd daemon.')),
			E('fieldset', { 'class': 'cbi-section' }, [
				E('legend', {}, _('System Logs')),
				E('div', { 'class': 'cbi-section-node' }, [ toolbar, area ])
			])
		]);
	},

	updateLogs: function(forceBottom) {
		var self = this;
		return callGetLog().then(function(res) {
			var area = document.getElementById('linkback_log_content');
			if (area) {
				var isNearBottom = forceBottom || self._firstLoad || ((area.scrollHeight - area.scrollTop - area.clientHeight) <= 40);
				var text = (res && res.log && res.log.trim() !== '') ? res.log : _('No logs available.');
				area.value = text;
				if (isNearBottom) {
					area.scrollTop = area.scrollHeight;
				}
				self._firstLoad = false;
			}
		});
	}
});
