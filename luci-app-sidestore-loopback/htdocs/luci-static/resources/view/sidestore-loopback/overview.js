'use strict';
'require view';
'require form';
'require fs';
'require poll';
'require rpc';

const getSettings = rpc.declare({
	object: 'uci',
	method: 'get',
	params: [ 'config', 'section' ],
	expect: { values: {} },
	reject: true
});

// nftables-nojson is the default OpenWrt variant. Only recognize our own rule.
function parseRule(result) {
	if (result.code !== 0)
		return /^Error: No such file or directory\b/.test(result.stderr) ? null : undefined;

	const lines = (result.stdout || '').split('\n').map(line => line.trim()).filter(Boolean);
	// Extra rules or a different hook make the effective state ambiguous.
	if (lines.length !== 6 || lines[2] !== 'type filter hook prerouting priority -350; policy accept;')
		return undefined;

	const match = lines[3].match(/^iifname (.+) ip daddr ([\d.]+) counter packets (\d+) bytes (\d+) ip daddr set ip saddr ip saddr set ([\d.]+) notrack$/);
	if (!match || match[2] !== match[5])
		return undefined;

	const interfaces = Array.from(match[1].matchAll(/"([^"]+)"/g), m => m[1]);
	if (interfaces.length)
		return { interfaces, address: match[2], packets: match[3], bytes: match[4] };
}

function matchesSettings(rule, settings) {
	if (!/^(1|on|true|yes|enabled)$/.test(settings.enabled))
		return !rule && /^(0|off|false|no|disabled)$/.test(settings.enabled ?? '0');

	const names = new Set([].concat(settings.iface || 'br-lan'));
	return rule && rule.address === (settings.target_ip || '10.7.0.1') &&
		rule.interfaces.length === names.size && rule.interfaces.every(name => names.has(name));
}

async function updateStatus(node) {
	const [result, settings] = await Promise.all([
		L.resolveDefault(fs.exec('/usr/sbin/nft', [ '-n', 'list', 'chain', 'ip', 'sidestore', 'prerouting' ]), null),
		L.resolveDefault(getSettings('sidestore_loopback', 'main'), null)
	]);
	const rule = result ? parseRule(result) : undefined;
	const state = rule === undefined ? _('Unavailable') : rule ? _('Active') : _('Inactive');
	const rows = [ E('strong', {}, state) ];

	if (rule) {
		const labels = [ _('Target IPv4 Address'), _('Interfaces'), _('Packets'), _('Bytes') ];
		const values = [ rule.address, rule.interfaces.join(', '), rule.packets, rule.bytes ];
		rows.push(E('table', { 'class': 'table' }, [
			E('tr', { 'class': 'tr table-titles' }, labels.map(label =>
				E('th', { 'class': 'th', 'scope': 'col' }, label))),
			E('tr', { 'class': 'tr' }, values.map((value, i) =>
				E('td', { 'class': 'td', 'data-title': labels[i] }, document.createTextNode(value))))
		]));
	}

	if (rule !== undefined && !settings)
		rows.push(E('p', {}, _('Unable to read the UCI settings for comparison.')));
	else if (rule !== undefined && !matchesSettings(rule, settings))
		rows.push(E('p', { 'class': 'alert-message warning' },
			_('The loopback status differs from the UCI settings. Check for pending changes or errors in the system log.')));

	node.replaceChildren(...rows);
}

return view.extend({
	render: function() {
		var m, s, o;

		m = new form.Map('sidestore_loopback', _('SideStore Loopback'),
			_('Reflects traffic sent to the target IP back to the originating device so iOS apps can connect without localdevVPN.'));

		s = m.section(form.NamedSection, 'main', 'settings', _('Settings'));

		o = s.option(form.Flag, 'enabled', _('Enable Loopback'));
		o.rmempty = false;

		o = s.option(form.Value, 'target_ip', _('Target IPv4 Address'));
		o.depends('enabled', '1');
		o.retain = true;
		o.datatype = 'ip4addr("nomask")';
		o.validate = function(section_id, value) {
			return !/(^|\.)0\d/.test(value) || _('Remove leading zeros from the IPv4 address.');
		};
		o.default = '10.7.0.1';
		o.rmempty = false;

		o = s.option(form.DynamicList, 'iface', _('Interfaces'),
			_('Interfaces allowed to use the loopback (e.g. br-lan, wg0).'));
		o.depends('enabled', '1');
		o.retain = true;
		o.default = 'br-lan';
		o.rmempty = false;
		o.validate = function(section_id, value) {
			// Apply the same checks to the text input and saved DynamicList items.
			const names = value ? [value] : this.formvalue(section_id) || [];
			return names.every(name => name && name !== '.' && name !== '..' &&
				new Blob([name]).size <= 15 && !/[:\/%\s"\\*\x00-\x1f\x7f]/.test(name)) ||
				_('Use literal interface names of up to 15 bytes without spaces, double quotes, backslashes or wildcards.');
		};

		const status = E('div', {}, _('Checking…'));
		return m.render().then(map => {
			poll.add(() => updateStatus(status));
			return E('div', {}, [
				E('div', { 'class': 'cbi-section' }, [ E('h3', {}, _('Runtime status')), status ]),
				map
			]);
		});
	}
});
