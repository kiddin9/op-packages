'use strict';
'require view';
'require rpc';
'require ui';

// Status → lookout. Asks rpcd for a one-time sign-in code (`lookout _handoff`, valid 60 s,
// usable once) and opens lookout's own dashboard with it in the URL fragment, which never
// reaches a server log. While setup is not finished it opens the setup wizard instead.
// lookout's settings live in its dashboard; nothing here changes them.

var callHandoff = rpc.declare({ object: 'lookout', method: 'handoff', expect: { '': {} } });

function target(r) {
	var host = window.location.hostname;
	if (host.indexOf(':') >= 0) host = '[' + host + ']';
	var base = 'http://' + host + ':' + (r.port || 8080) + '/';
	return r.setup ? base + '#setup=' + encodeURIComponent(r.code) : base + '#luci=' + encodeURIComponent(r.code);
}

function open(ev) {
	// open the tab in the click itself (pop-up blockers), then point it at the dashboard
	var w = window.open('about:blank', '_blank');
	return callHandoff().then(function(r) {
		if (!r || r.error || !r.code) {
			if (w) w.close();
			ui.addNotification(null, E('p', _('lookout could not make a sign-in code: %s').format((r && r.error) || _('no answer'))), 'error');
			return;
		}
		if (w) { w.opener = null; w.location.href = target(r); }
		else window.location.href = target(r);
	}).catch(function(e) {
		if (w) w.close();
		ui.addNotification(null, E('p', _('lookout could not make a sign-in code: %s').format(e.message || e)), 'error');
	});
}

return view.extend({
	render: function() {
		return E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, _('lookout')),
			E('div', { 'class': 'cbi-map-descr' }, _('Devices, apps, Wi-Fi and history for this network, in lookout\'s own dashboard. The button signs you in there with your LuCI login.')),
			E('div', { 'class': 'cbi-section' }, [
				E('button', { 'class': 'cbi-button cbi-button-action', 'click': ui.createHandlerFn(this, open) }, _('Open the lookout dashboard'))
			])
		]);
	},
	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});
