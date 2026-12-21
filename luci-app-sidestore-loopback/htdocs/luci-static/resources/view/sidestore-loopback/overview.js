'use strict';
'require view';
'require form';

return view.extend({
	render: function() {
		var m, s, o;

		m = new form.Map('sidestore_loopback', _('SideStore Loopback'),
			_('Reflects traffic sent to the target IP back to the originating device so iOS apps can connect without localdevVPN.'));

		s = m.section(form.NamedSection, 'main', 'settings', _('Settings'));

		o = s.option(form.Flag, 'enabled', _('Enable Loopback'));
		o.rmempty = false;

		o = s.option(form.Value, 'target_ip', _('Target IPv4 Address'));
		o.datatype = 'ip4addr';
		o.default = '10.7.0.1';
		o.rmempty = false;

		o = s.option(form.DynamicList, 'iface', _('Interfaces'),
			_('Interfaces allowed to use the loopback (e.g. br-lan, wg0).'));
		o.default = 'br-lan';

		return m.render();
	}
});
