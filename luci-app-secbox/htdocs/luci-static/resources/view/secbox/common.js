'use strict';
'require baseclass';
'require dom';
'require rpc';

const callSecboxStatus = rpc.declare({ object: 'luci.secbox', method: 'status', expect: {} });

return baseclass.extend({
	callStatus: callSecboxStatus,

	createRequestGate: function () {
		let seq = 0;
		return {
			next: function () { return ++seq; },
			isLatest: function (id) { return id === seq; },
			invalidate: function () { seq++; }
		};
	},

	createPageBanner: function (marginStyle) {
		let defaultState = {
			type: 'muted',
			msg: _('Loading...')
		};
		let flashTimer = null;
		let flashing = false;

		const el = E('div', {
			'id': 'secbox-page-banner',
			'class': 'secbox-note secbox-note-muted secbox-health-banner',
			'style': marginStyle || 'margin: 10px 0 0 0;'
		}, [
			E('span', { 'class': 'secbox-dot secbox-dot-muted' }),
			E('span', {}, [defaultState.msg])
		]);

		function clsFor(type) {
			if (type === 'ok') return 'secbox-note secbox-note-ok secbox-health-banner';
			if (type === 'warn') return 'secbox-note secbox-note-warn secbox-health-banner';
			if (type === 'err') return 'secbox-note secbox-note-err secbox-health-banner';
			if (type === 'loading') return 'secbox-note secbox-note-loading secbox-health-banner';
			if (type === 'info') return 'secbox-note secbox-health-banner';
			return 'secbox-note secbox-note-muted secbox-health-banner';
		}

		function dotFor(type) {
			if (type === 'ok') return 'secbox-dot secbox-dot-ok';
			if (type === 'warn') return 'secbox-dot secbox-dot-warn';
			if (type === 'err') return 'secbox-dot secbox-dot-err';
			if (type === 'loading') return 'secbox-dot secbox-dot-info secbox-dot-pulse';
			if (type === 'info') return 'secbox-dot secbox-dot-info';
			return 'secbox-dot secbox-dot-muted';
		}

		function renderDefault() {
			if (flashing) return;
			el.className = clsFor(defaultState.type);
			dom.content(el, [
				E('span', { 'class': dotFor(defaultState.type) }),
				E('span', {}, [defaultState.msg])
			]);
		}

		function setDefault(type, msg) {
			defaultState = { type: type || 'muted', msg: msg || '' };
			renderDefault();
		}

		function revert() {
			flashing = false;
			if (flashTimer) {
				clearTimeout(flashTimer);
				flashTimer = null;
			}
			renderDefault();
		}

		function flash(type, message) {
			if (flashTimer) {
				clearTimeout(flashTimer);
				flashTimer = null;
			}
			flashing = true;
			el.className = clsFor(type);
			dom.content(el, [
				E('span', { 'class': dotFor(type) }),
				E('span', {}, [message]),
				E('button', {
					'type': 'button',
					'class': 'secbox-note-close',
					'aria-label': _('Close'),
					'click': revert
				}, ['\u00d7'])
			]);
			if (type === 'ok' || type === 'info') {
				flashTimer = setTimeout(revert, 3200);
			}
		}

		return {
			el: el,
			setDefault: setDefault,
			flash: flash,
			revert: revert
		};
	}
});
