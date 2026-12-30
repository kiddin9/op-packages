'use strict';
'require view';
'require rpc';
'require poll';

const callGetLog = rpc.declare({
	object: 'luci.rddns',
	method: 'get_log',
	params: [ 'lines', 'level' ],
	expect: { }
});

return view.extend({
	handleSaveApply: null,
	handleSave: null,
	handleReset: null,
	_firstLoad: true,
	_currentLevel: '',

	render: function() {
		const self = this;

		const levelSelect = E('select', {
			'class': 'cbi-input-select',
			'style': 'width:auto; margin-left:6px;',
			'change': function(ev) {
				self._currentLevel = ev.target.value;
				self._firstLoad = true;
				self.updateLogs();
			}
		}, [
			E('option', { value: '' }, _('All Levels')),
			E('option', { value: 'error' }, 'ERROR'),
			E('option', { value: 'warn' }, 'WARN'),
			E('option', { value: 'info' }, 'INFO'),
			E('option', { value: 'debug' }, 'DEBUG')
		]);

		const area = E('textarea', {
			'id': 'rddns_log_content',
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
			E('h2', {}, _('RDDNS') + ' - ' + _('Logs')),
			E('div', { 'class': 'cbi-map-descr' }, _('Recent system log entries filtered for rddns.')),
			E('fieldset', { 'class': 'cbi-section' }, [
				E('legend', {}, _('Logs')),
				E('div', { 'class': 'cbi-section-node' }, [
					E('div', {}, [
						E('label', {}, [ _('Level') + ':', levelSelect ])
					]),
					area
				])
			])
		]);
	},

	updateLogs: function() {
		return L.resolveDefault(callGetLog(200, this._currentLevel), {}).then(L.bind(function(res) {
			const area = document.getElementById('rddns_log_content');
			if (!area)
				return;

			const isNearBottom = this._firstLoad || ((area.scrollHeight - area.scrollTop - area.clientHeight) <= 40);
			area.value = (res && res.log) ? res.log : _('No log entries found.');
			if (isNearBottom)
				area.scrollTop = area.scrollHeight;
			this._firstLoad = false;
		}, this));
	}
});
