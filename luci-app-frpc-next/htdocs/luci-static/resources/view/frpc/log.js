'use strict';
'require view';
'require rpc';
'require poll';

const callFrpcLog = rpc.declare({
	object: 'luci.frpc',
	method: 'get_log',
	expect: { }
});

return view.extend({
	handleSaveApply: null,
	handleSave: null,
	handleReset: null,
	_firstLoad: true,

	render: function() {
		const area = E('textarea', {
			'id': 'frpc_log_content',
			'class': 'cbi-input-textarea',
			'style': 'width:100%; height:500px; padding:10px; border-radius:4px; font-family:monospace; font-size:12px; line-height:1.5; resize:vertical; box-sizing:border-box; overflow-y:auto; white-space:pre-wrap; word-break:break-all; margin-top:10px;',
			'readonly': 'readonly'
		}, _('Loading logs...'));

		poll.add(L.bind(function() {
			if (document.hidden)
				return;
			return this.updateLogs();
		}, this), 5);

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, _('Frp Client Title') + ' - ' + _('Log')),
			E('div', { 'class': 'cbi-map-descr' }, _('Real-time background system logs of the active frpc process, helping you diagnose server handshake and protocol errors.')),
			E('fieldset', { 'class': 'cbi-section' }, [
				E('legend', {}, _('Logs')),
				E('div', { 'class': 'cbi-section-node' }, area)
			])
		]);
	},

	updateLogs: function() {
		return L.resolveDefault(callFrpcLog(), {}).then(L.bind(function(res) {
			const area = document.getElementById('frpc_log_content');
			if (!area)
				return;

			const isNearBottom = this._firstLoad || ((area.scrollHeight - area.scrollTop - area.clientHeight) <= 40);
			area.value = (res && res.log) ? res.log : _('No logs available...');
			if (isNearBottom) {
				area.scrollTop = area.scrollHeight;
			}
			this._firstLoad = false;
		}, this));
	}
});
