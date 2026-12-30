'use strict';
'require view';
'require form';
'require network';
'require uci';

function providerLabel(provider) {
	if (provider === 'aliyun')
		return _('Aliyun DNS');
	if (provider === 'tencent')
		return _('Tencent DNSPod');
	return 'Cloudflare';
}

function credentialLabel(c) {
	if (!c)
		return '';
	var displayName = (c.name && c.name.trim() !== '') ? c.name.trim() : c['.name'];
	return displayName + ' [' + providerLabel(c.provider) + ']';
}

function removeIfActive(section_id) {
	if (this.isActive(section_id))
		return form.Value.prototype.remove.call(this, section_id);
}

return view.extend({
	load: function() {
		return Promise.all([
			network.getNetworks().catch(function() { return []; }),
			uci.load('rddns').catch(function() { return null; })
		]);
	},

	render: function(data) {
		var networks = data[0] || [];
		var creds = uci.sections('rddns', 'credential') || [];
		var credMap = {};
		creds.forEach(function(c) {
			credMap[c['.name']] = c;
		});

		var m, cs, s, o;

		m = new form.Map('rddns', _('RDDNS') + ' - ' + _('DNS Records'),
			_('Manage provider credentials and dynamic DNS records. Records can reference a saved credential or specify credentials inline.'));

		// Optional shared provider credentials section
		cs = m.section(form.GridSection, 'credential', _('Provider Credentials'),
			_('Optional shared credentials for multiple DNS records.'));
		cs.addremove = true;
		cs.anonymous = true;
		cs.nodescriptions = true;
		cs.sortable = true;
		cs.modaltitle = function(section_id) {
			var name = uci.get('rddns', section_id, 'name');
			return _('Edit Credential') + (name ? (' - ' + name) : '');
		};

		o = cs.option(form.Value, 'name', _('Name'));
		o.placeholder = 'Cloudflare';
		o.rmempty = false;

		o = cs.option(form.ListValue, 'provider', _('Provider'));
		o.value('cloudflare', 'Cloudflare');
		o.value('aliyun', _('Aliyun DNS'));
		o.value('tencent', _('Tencent DNSPod'));
		o.default = 'cloudflare';
		o.rmempty = false;

		o = cs.option(form.Value, 'token', 'API Token',
			_('Cloudflare API Token with Zone DNS Edit permission.'));
		o.depends('provider', 'cloudflare');
		o.password = true;
		o.modalonly = true;
		o.rmempty = true;

		o = cs.option(form.Value, 'zone_id', 'Zone ID',
			_('Optional Cloudflare Zone ID. Leave blank to auto-detect from account zones.'));
		o.depends('provider', 'cloudflare');
		o.modalonly = true;
		o.rmempty = true;

		o = cs.option(form.Value, '_ali_ak', 'AccessKey ID');
		o.ucioption = 'access_key_id';
		o.depends('provider', 'aliyun');
		o.remove = removeIfActive;
		o.modalonly = true;
		o.rmempty = true;

		o = cs.option(form.Value, '_ali_sk', 'AccessKey Secret');
		o.ucioption = 'access_key_secret';
		o.depends('provider', 'aliyun');
		o.remove = removeIfActive;
		o.password = true;
		o.modalonly = true;
		o.rmempty = true;

		o = cs.option(form.Value, '_tc_id', 'SecretId');
		o.ucioption = 'access_key_id';
		o.depends('provider', 'tencent');
		o.remove = removeIfActive;
		o.modalonly = true;
		o.rmempty = true;

		o = cs.option(form.Value, '_tc_key', 'SecretKey');
		o.ucioption = 'access_key_secret';
		o.depends('provider', 'tencent');
		o.remove = removeIfActive;
		o.password = true;
		o.modalonly = true;
		o.rmempty = true;

		o = cs.option(form.DummyValue, '_cred_summary', _('Credential Status'));
		o.modalonly = false;
		o.textvalue = function(section_id) {
			var p = this.map.data.get('rddns', section_id, 'provider') || 'cloudflare';
			if (p === 'cloudflare')
				return this.map.data.get('rddns', section_id, 'token') ? _('Configured') : _('Incomplete');
			var ak = this.map.data.get('rddns', section_id, 'access_key_id');
			var sk = this.map.data.get('rddns', section_id, 'access_key_secret');
			return (ak && sk) ? _('Configured') : _('Incomplete');
		};

		// DNS records section
		s = m.section(form.GridSection, 'record', _('DNS Records'));
		s.addremove = true;
		s.anonymous = true;
		s.nodescriptions = true;
		s.sortable = true;
		s.modaltitle = function(section_id) {
			var domain = uci.get('rddns', section_id, 'domain');
			return _('Edit Record') + (domain ? (' - ' + domain) : '');
		};

		s.tab('basic', _('Basic'));
		s.tab('credentials', _('Credentials'));
		s.tab('advanced', _('Advanced'));

		// Basic tab
		o = s.taboption('basic', form.Flag, 'enabled', _('Enabled'));
		o.default = '1';
		o.rmempty = false;
		o.editable = true;

		o = s.taboption('basic', form.ListValue, 'provider', _('Provider'));
		o.depends('credential', '');
		o.value('cloudflare', 'Cloudflare');
		o.value('aliyun', _('Aliyun DNS'));
		o.value('tencent', _('Tencent DNSPod'));
		o.default = 'cloudflare';
		o.rmempty = false;
		o.textvalue = function(section_id) {
			var ref = this.map.data.get('rddns', section_id, 'credential');
			if (ref && credMap[ref])
				return credentialLabel(credMap[ref]);
			var p = this.map.data.get('rddns', section_id, 'provider') || 'cloudflare';
			return providerLabel(p);
		};

		o = s.taboption('basic', form.Value, 'domain', _('Domain'));
		o.placeholder = 'home.example.com';
		o.datatype = 'hostname';
		o.rmempty = false;

		o = s.taboption('basic', form.ListValue, 'record_type', _('Record Type'));
		o.value('A', 'A (IPv4)');
		o.value('AAAA', 'AAAA (IPv6)');
		o.default = 'A';
		o.rmempty = false;

		o = s.taboption('basic', form.ListValue, 'ip_source', _('IP Source'));
		o.value('interface', _('Network Interface'));
		o.value('url', _('External URL'));
		o.value('cmd', _('External Command'));
		o.default = 'interface';
		o.rmempty = false;

		o = s.taboption('basic', form.ListValue, 'interface', _('Interface'));
		o.depends('ip_source', 'interface');
		o.value('', _('Unspecified'));
		networks.forEach(function(net) {
			var name = net.getName();
			if (name && name !== 'loopback') {
				var l3 = net.getL3Device();
				var label = l3 ? (name + ' [' + l3.getName() + ']') : name;
				o.value(name, label);
			}
		});
		o.default = 'wan';
		o.rmempty = true;
		o.textvalue = function(section_id) {
			var src = this.map.data.get('rddns', section_id, 'ip_source') || 'interface';
			if (src === 'url')
				return _('URL');
			if (src === 'cmd')
				return _('Command');
			var dev = this.map.data.get('rddns', section_id, 'device');
			var iface = this.map.data.get('rddns', section_id, 'interface');
			return dev || iface || '-';
		};

		o = s.taboption('basic', form.Value, 'ip_cmd', _('IP Command'),
			_('Shell command executed via /bin/sh -c whose first stdout line outputs a public IP address.'));
		o.depends('ip_source', 'cmd');
		o.placeholder = 'curl -4s https://api4.ipify.org';
		o.modalonly = true;
		o.rmempty = true;

		// Credentials tab
		o = s.taboption('credentials', form.ListValue, 'credential', _('Credential'),
			_('Select a saved provider credential, or choose Manual Entry to enter credentials directly on this record.'));
		o.value('', _('Manual Entry'));
		creds.forEach(function(c) {
			o.value(c['.name'], credentialLabel(c));
		});
		o.default = '';
		o.modalonly = true;
		o.rmempty = true;

		o = s.taboption('credentials', form.Value, 'token', 'API Token',
			_('Cloudflare API Token with Zone DNS Edit permission.'));
		o.depends({ credential: '', provider: 'cloudflare' });
		o.password = true;
		o.modalonly = true;
		o.rmempty = true;

		o = s.taboption('credentials', form.Value, 'zone_id', 'Zone ID',
			_('Optional Cloudflare Zone ID. Leave blank to auto-detect from account zones.'));
		o.depends({ credential: '', provider: 'cloudflare' });
		o.modalonly = true;
		o.rmempty = true;

		o = s.taboption('credentials', form.Value, '_ali_ak', 'AccessKey ID');
		o.ucioption = 'access_key_id';
		o.depends({ credential: '', provider: 'aliyun' });
		o.remove = removeIfActive;
		o.modalonly = true;
		o.rmempty = true;

		o = s.taboption('credentials', form.Value, '_ali_sk', 'AccessKey Secret');
		o.ucioption = 'access_key_secret';
		o.depends({ credential: '', provider: 'aliyun' });
		o.remove = removeIfActive;
		o.password = true;
		o.modalonly = true;
		o.rmempty = true;

		o = s.taboption('credentials', form.Value, '_tc_id', 'SecretId');
		o.ucioption = 'access_key_id';
		o.depends({ credential: '', provider: 'tencent' });
		o.remove = removeIfActive;
		o.modalonly = true;
		o.rmempty = true;

		o = s.taboption('credentials', form.Value, '_tc_key', 'SecretKey');
		o.ucioption = 'access_key_secret';
		o.depends({ credential: '', provider: 'tencent' });
		o.remove = removeIfActive;
		o.password = true;
		o.modalonly = true;
		o.rmempty = true;

		// Advanced tab
		o = s.taboption('advanced', form.Value, 'zone', _('Root Zone Override'),
			_('Optional root domain override (for example example.com.cn). Leave blank for automatic suffix matching.'));
		o.placeholder = 'example.com';
		o.modalonly = true;
		o.rmempty = true;

		o = s.taboption('advanced', form.Value, 'ttl', 'TTL');
		o.datatype = 'and(uinteger,min(1))';
		o.default = '300';
		o.placeholder = '300';
		o.modalonly = true;
		o.rmempty = false;

		o = s.taboption('advanced', form.Flag, 'proxied', _('Cloudflare Proxied'),
			_('Enable orange-cloud proxy. When enabled, DNS IP comparison is skipped to avoid redundant updates.'));
		o.default = '0';
		o.rmempty = false;
		o.modalonly = true;

		o = s.taboption('advanced', form.Value, 'device', _('Kernel Device Override'),
			_('Optional Linux network device name (such as pppoe-wan or eth0.2). Overrides logical interface resolution.'));
		o.depends('ip_source', 'interface');
		o.placeholder = 'pppoe-wan';
		o.modalonly = true;
		o.rmempty = true;

		o = s.taboption('advanced', form.Flag, 'fallback_to_url', _('Fallback to External URL'),
			_('Fall back to configured IP probe URLs when interface or command detection fails or yields only private addresses.'));
		o.depends('ip_source', 'interface');
		o.depends('ip_source', 'cmd');
		o.default = '0';
		o.rmempty = false;
		o.modalonly = true;

		o = s.taboption('advanced', form.Flag, 'prefer_eui64', _('Prefer Stable IPv6 Address'),
			_('Exclude temporary privacy IPv6 addresses when selecting from interface addresses.'));
		o.depends({ ip_source: 'interface', record_type: 'AAAA' });
		o.default = '0';
		o.rmempty = false;
		o.modalonly = true;

		o = s.taboption('advanced', form.Value, 'ipv6_match', _('IPv6 Match Rule'),
			_('Optional IPv6 selector: @1 (1-based index), prefix:240e:, suffix::100, wildcard 240e:*:100, or substring.'));
		o.depends({ ip_source: 'interface', record_type: 'AAAA' });
		o.placeholder = '@1';
		o.modalonly = true;
		o.rmempty = true;

		return m.render();
	}
});
