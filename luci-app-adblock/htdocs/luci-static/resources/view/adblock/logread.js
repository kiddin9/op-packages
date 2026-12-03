'use strict';
'require view';
'require rpc';
'require uci';
'require view.adblock.common as Common';

const callLogRead = rpc.declare({
	object: 'log',
	method: 'read',
	params: ['lines', 'stream', 'oneshot'],
	expect: {}
});

return view.extend({
	load: () => uci.load('adblock').catch(() => 0),

	render: function () {
		Common.syncNav();

		const pollFn = () => {
			return callLogRead(1000, false, true).then(res => {
				const logEl = document.getElementById('logfile');
				if (!logEl) return;
				const filtered = (res?.log ?? [])
					.filter(entry => entry.msg.includes('adblock-'))
					.map(entry => {
						const d = new Date(entry.time);
						const pad = n => String(n).padStart(2, '0');
						return `[${pad(d.getDate())}/${pad(d.getMonth() + 1)}/${d.getFullYear()}-${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}] ${entry.msg}`;
					});
				const text = filtered.length > 0
					? filtered.join('\n')
					: _('No %s related logs yet!').format('adblock');
				if (text === logEl.value) return;
				const atBottom = logEl.scrollHeight - logEl.scrollTop - logEl.clientHeight < 20;
				logEl.value = text;
				if (atBottom) logEl.scrollTop = logEl.scrollHeight;
			});
		};

		this._pollFn = pollFn;
		L.Poll.add(pollFn);

		return E('div', { class: 'cbi-map' }, [
			E('div', { class: 'cbi-section' }, [
				E('div', { class: 'cbi-section-descr' },
					_('The syslog output, pre-filtered for messages related to: %s').format('adblock')),
				E('textarea', {
					id: 'logfile',
					style: 'min-height: 500px; max-height: 90vh; width: 100%; padding: 5px; font-family: monospace; resize: vertical;',
					readonly: 'readonly',
					wrap: 'off'
				})
			])
		]);
	},

	unload: function () {
		if (this._pollFn) {
			L.Poll.remove(this._pollFn);
			this._pollFn = null;
		}
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
