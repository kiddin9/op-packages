'use strict';
'require view';
'require poll';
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
	load: () => Promise.all([uci.load('adblock').catch(() => 0), Common.detectTcpdump()]),

	render: function () {
		Common.syncNav();
		let filterKw = '';
		let cachedLines = [];

		const renderLines = () => {
			const logEl = document.getElementById('logfile');
			if (!logEl) return;
			const shown = filterKw
				? cachedLines.filter(l => l.toLowerCase().includes(filterKw))
				: cachedLines;
			const text = shown.length > 0
				? shown.join('\n')
				: _('No %s related logs yet!').format('adblock');
			if (text === logEl.value) return;
			const atBottom = logEl.scrollHeight - logEl.scrollTop - logEl.clientHeight < 24;
			logEl.value = text;
			if (atBottom) logEl.scrollTop = logEl.scrollHeight;
		};

		const pollFn = () => {
			return callLogRead(1000, false, true).then(res => {
				if (!document.getElementById('logfile')) return;
				const pad = n => String(n).padStart(2, '0');
				cachedLines = (res?.log ?? [])
					.filter(entry => /\badblock[-\[]/i.test(entry.msg))
					.map(entry => {
						const d = new Date(entry.time);
						return `[${pad(d.getDate())}/${pad(d.getMonth() + 1)}/${d.getFullYear()}-${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}] ${entry.msg}`;
					});
				renderLines();
			});
		};

		this._pollFn = pollFn;
		poll.add(pollFn);

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, [_('Log View')]),
			E('div', { 'class': 'cbi-section' }, [
				E('div', {
					'class': 'cbi-section-descr',
					'style': 'display:flex;justify-content:space-between;align-items:center;gap:.75em;flex-wrap:wrap;margin-bottom:.6em;'
				}, [
					E('span', {}, [_('The syslog output, pre-filtered for messages related to: %s').format('adblock')]),
					E('div', { 'style': 'display:flex;gap:.5em;align-items:center;' }, [
						E('input', {
							'type': 'text',
							'class': 'cbi-input-text',
							'style': 'width:14em;margin:0;',
							'spellcheck': 'false',
							'placeholder': _('Filter logs...'),
							'input': function (ev) {
								filterKw = ev.target.value.trim().toLowerCase();
								renderLines();
							}
						}),
						E('button', {
							'type': 'button',
							'class': 'btn cbi-button cbi-button-action',
							'click': pollFn
						}, [_('Refresh')])
					])
				]),
				E('textarea', {
					'id': 'logfile',
					'class': 'cbi-input-textarea',
					'style': 'min-height: 500px; max-height: 85vh; width: 100%; padding: 8px; font-family: monospace; line-height: 1.45; resize: vertical; box-sizing: border-box;',
					'readonly': 'readonly',
					'wrap': 'off'
				})
			])
		]);
	},

	unload: function () {
		if (this._pollFn) {
			poll.remove(this._pollFn);
			this._pollFn = null;
		}
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
