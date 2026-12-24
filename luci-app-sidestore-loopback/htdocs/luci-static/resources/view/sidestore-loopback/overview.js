'use strict';
'require view';
'require form';
'require fs';
'require poll';
'require rpc';
'require tools.widgets as widgets';
'require sidestore_loopback.status as loopback';

const getSettings = rpc.declare({
	object: 'uci',
	method: 'get',
	params: [ 'config', 'section' ],
	expect: { values: {} },
	reject: true
});

async function updateStatus(table, warning) {
	const [result, settings] = await Promise.all([
		L.resolveDefault(fs.exec('/usr/sbin/nft', [ '-n', 'list', 'chain', 'ip', 'sidestore', 'prerouting' ]), null),
		L.resolveDefault(getSettings('sidestore_loopback', 'main'), null)
	]);
	const rule = result ? loopback.parseRule(result) : undefined;
	const matches = rule !== undefined && settings && loopback.matchesSettings(rule, settings);
	const state = rule === undefined ? _('No information available')
		: rule ? _('Active')
		: matches ? _('Disabled')
		: _('Not Found');

	cbi_update_table(table, rule ? [[
		E('strong', {}, state),
		rule.address,
		document.createTextNode(rule.interfaces.join(', ')),
		rule.packets,
		E('span', { title: rule.bytes + ' B' }, '%1024.2mB'.format(rule.bytes))
	]] : [], E('strong', {}, state));

	let message;
	if (rule !== undefined && !settings)
		message = _('Unable to read the UCI settings for comparison.');
	else if (rule !== undefined && !matches)
		message = _('The loopback status differs from the UCI settings. Check for pending changes or errors in the system log.');

	warning.hidden = !message;
	warning.textContent = message || '';
}

return view.extend({
	render: function() {
		var m, s, o;

		m = new form.Map('sidestore_loopback', _('SideStore Loopback'),
			_('Reflects traffic sent to the target IP back to the originating device so iOS apps can connect without localdevVPN.'));

		const labels = [ _('Status'), _('IPv4 address'), _('Devices'), _('Packets'), _('Traffic') ];
		const table = E('table', { 'class': 'table' }, [
			E('tr', { 'class': 'tr table-titles' }, labels.map(label => E('th', { 'class': 'th', scope: 'col' }, label)))
		]);
		const warning = E('p', { 'class': 'alert-message warning', hidden: true });
		cbi_update_table(table, [], _('Loading data…'));

		s = m.section(form.TypedSection, '_status');
		s.render = () => E('div', { 'class': 'cbi-section' }, [
			E('h3', {}, _('Overview')), table, warning
		]);

		s = m.section(form.NamedSection, 'main', 'settings', _('Settings'));

		o = s.option(form.Flag, 'enabled', _('Enable'));
		o.rmempty = false;

		o = s.option(form.Value, 'target_ip', _('IPv4 address'));
		o.depends('enabled', '1');
		o.retain = true;
		o.datatype = 'ip4addr("nomask")';
		o.validate = function(section_id, value) {
			return !/(^|\.)0\d/.test(value) || _('Remove leading zeros from the IPv4 address.');
		};
		o.default = '10.7.0.1';
		o.rmempty = false;

		o = s.option(widgets.DeviceSelect, 'iface', _('Devices'),
			_('Select devices or enter device names, such as br-lan or wg0.'));
		o.multiple = true;
		o.noaliases = true;
		o.depends('enabled', '1');
		o.retain = true;
		o.default = ['br-lan'];
		o.rmempty = false;
		o.validate = function(section_id, value) {
			// DeviceSelect validates both custom input and a space-separated selection.
			return L.toArray(value).every(name => name && name !== '.' && name !== '..' &&
				new Blob([name]).size <= 15 && !/[:\/%\s"\\*\x00-\x1f\x7f]/.test(name)) ||
				_('Use literal interface names of up to 15 bytes without spaces, double quotes, backslashes or wildcards.');
		};

		return m.render().then(map => {
			poll.add(() => updateStatus(table, warning));
			return map;
		});
	}
});
