'use strict';
'require view';
'require form';
'require uci';
'require view.adblock.common as Common';

return view.extend({
	load: function () {
		return uci.load('adblock');
	},

	render: function () {
		let m, s, o;

		m = new form.Map(
			'adblock',
			_('Custom Feed Editor'),
			_('Manage blocklist rule sources in one place. Only a name and subscription URL are required — Domain, Hosts, AdGuard (||domain^), DNSMasq, SmartDNS and Clash rule formats are recognized and deduplicated automatically.')
		);

		s = m.section(form.TableSection, 'feed');
		s.anonymous = true;
		s.addremove = true;
		s.sortable = true;
		s.nodescriptions = true;
		s.addbtntitle = _('Add Rule Source');

		o = s.option(form.Value, 'name', _('Feed Name'));
		o.placeholder = '217heidai AdBlock Lite';
		o.width = '28%';
		o.rmempty = false;

		o = s.option(form.Value, 'url', _('Subscription URL'));
		o.placeholder = 'https://example.com/rules.txt';
		o.rmempty = false;
		o.validate = function (section_id, value) {
			const v = String(value ?? '').trim();
			if (!v) return _('Empty field not allowed');
			return v.match(/^https?:\/\/[A-Za-z0-9[\]/.?&+_@%=:~#-]+$/)
				? true
				: _('Protocol/URL format not supported');
		};

		return m.render().then(function (mapEl) {
			Common.syncNav();
			return mapEl;
		});
	}
});
