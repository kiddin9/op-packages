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

function validateDomainList(section_id, value) {
	if (!value || !value.trim())
		return _('Domain is required.');
	var parts = value.trim().split(/[\s,;]+/).filter(function(s) { return s !== ''; });
	if (parts.length === 0)
		return _('Domain is required.');
	var re = /^(\*\.)?([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,63}\.?$/;
	for (var i = 0; i < parts.length; i++) {
		if (!re.test(parts[i]))
			return _('Invalid domain: %s').format(parts[i]);
	}
	return true;
}

function validateMacAddr(section_id, value) {
	if (!value || !value.trim())
		return _('MAC address is required.');
	var trimmed = value.trim();
	if (/^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$/.test(trimmed) ||
	    /^([0-9a-fA-F]{2}-){5}[0-9a-fA-F]{2}$/.test(trimmed))
		return true;
	return _('Must be a valid MAC address such as aa:bb:cc:dd:ee:ff.');
}

function validateIpv6Suffix(section_id, value) {
	if (!value || !value.trim())
		return _('IPv6 suffix is required.');
	var trimmed = value.trim();
	if (/^eui64:/i.test(trimmed)) {
		var mac = trimmed.slice(6).trim();
		if (/^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$/.test(mac) ||
		    /^([0-9a-fA-F]{2}-){5}[0-9a-fA-F]{2}$/.test(mac))
			return true;
		return _('Invalid eui64 MAC suffix.');
	}
	if (/^[:0-9a-fA-F]+$/.test(trimmed))
		return true;
	return _('Must be an IPv6 suffix (e.g. ::10:2) or eui64:<MAC>.');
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

		o = s.taboption('basic', form.Value, 'domain', _('Domain'),
			_('Supports wildcard domains (e.g. *.home.example.com) and multiple domains separated by commas.'));
		o.placeholder = 'home.example.com';
		o.validate = validateDomainList;
		o.rmempty = false;

		o = s.taboption('basic', form.ListValue, 'record_type', _('Record Type'));
		o.value('A', 'A (IPv4)');
		o.value('AAAA', 'AAAA (IPv6)');
		o.value('BOTH', _('Dual Stack'));
		o.default = 'A';
		o.rmempty = false;
		o.validate = function(section_id, value) {
			var srcOpt = this.section.getOption('ip_source');
			var srcVal = srcOpt ? srcOpt.formvalue(section_id) : null;
			if ((srcVal === 'neighbor' || srcVal === 'ipv6_prefix') && value !== 'AAAA')
				return _('LAN IPv6 neighbor and prefix modes require record type AAAA.');
			return true;
		};

		o = s.taboption('basic', form.ListValue, 'ip_source', _('IP Source'));
		o.value('interface', _('Network Interface'));
		o.value('url', _('External URL'));
		o.value('cmd', _('External Command'));
		o.value('neighbor', _('LAN Neighbor MAC'));
		o.value('ipv6_prefix', _('IPv6 Prefix Composition'));
		o.default = 'interface';
		o.rmempty = false;

		o = s.taboption('basic', form.ListValue, 'interface', _('Interface'));
		o.depends('ip_source', 'interface');
		o.depends('ip_source', 'ipv6_prefix');
		o.depends('ip_source', 'neighbor');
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
			if (src === 'neighbor')
				return 'MAC: ' + (this.map.data.get('rddns', section_id, 'neighbor_mac') || '-');
			if (src === 'ipv6_prefix') {
				var pdev = this.map.data.get('rddns', section_id, 'device') || this.map.data.get('rddns', section_id, 'interface') || '-';
				var psuf = this.map.data.get('rddns', section_id, 'ipv6_suffix') || '-';
				return pdev + ' + ' + psuf;
			}
			var dev = this.map.data.get('rddns', section_id, 'device');
			var iface = this.map.data.get('rddns', section_id, 'interface');
			var iface6 = this.map.data.get('rddns', section_id, 'interface6');
			var rtype = this.map.data.get('rddns', section_id, 'record_type');
			var primary = dev || iface || '-';
			if (rtype === 'BOTH' && iface6 && iface6 !== iface)
				return primary + ' / ' + iface6;
			return primary;
		};

		o = s.taboption('basic', form.ListValue, 'interface6', _('IPv6 Interface'),
			_('Optional separate logical interface for AAAA in Dual Stack mode. Leave blank to reuse the primary interface.'));
		o.depends({ ip_source: 'interface', record_type: 'BOTH' });
		o.value('', _('Same as Primary Interface'));
		networks.forEach(function(net) {
			var name = net.getName();
			if (name && name !== 'loopback') {
				var l3 = net.getL3Device();
				var label = l3 ? (name + ' [' + l3.getName() + ']') : name;
				o.value(name, label);
			}
		});
		o.default = '';
		o.modalonly = true;
		o.rmempty = true;

		o = s.taboption('basic', form.Value, 'neighbor_mac', _('Target MAC Address'),
			_('MAC address of the LAN host whose global IPv6 address will be discovered from the kernel neighbor table.'));
		o.depends('ip_source', 'neighbor');
		o.placeholder = 'aa:bb:cc:dd:ee:ff';
		o.validate = validateMacAddr;
		o.modalonly = true;
		o.rmempty = true;

		o = s.taboption('basic', form.Value, 'ipv6_suffix', _('IPv6 Host Suffix'),
			_('Host suffix appended to the interface IPv6 prefix. Supports ::10:2 or eui64:aa:bb:cc:dd:ee:ff.'));
		o.depends('ip_source', 'ipv6_prefix');
		o.placeholder = '::10:2';
		o.validate = validateIpv6Suffix;
		o.modalonly = true;
		o.rmempty = true;

		o = s.taboption('basic', form.Value, 'ipv6_prefix_len', _('IPv6 Prefix Length'),
			_('Prefix bit length used for composition. Set 0 to inherit from the selected interface address (typically 64).'));
		o.depends('ip_source', 'ipv6_prefix');
		o.datatype = 'range(0,127)';
		o.default = '0';
		o.placeholder = '0';
		o.modalonly = true;
		o.rmempty = true;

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
			_('Optional Linux network device name (such as pppoe-wan or br-lan). Overrides logical interface resolution.'));
		o.depends('ip_source', 'interface');
		o.depends('ip_source', 'ipv6_prefix');
		o.depends('ip_source', 'neighbor');
		o.placeholder = 'pppoe-wan';
		o.modalonly = true;
		o.rmempty = true;

		o = s.taboption('advanced', form.Value, 'device6', _('IPv6 Kernel Device Override'),
			_('Optional Linux device name for AAAA in Dual Stack mode. Overrides the IPv6 logical interface.'));
		o.depends({ ip_source: 'interface', record_type: 'BOTH' });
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
			_('Prefer EUI-64 or non-temporary IPv6 addresses when multiple global addresses exist.'));
		o.depends({ ip_source: 'interface', record_type: 'AAAA' });
		o.depends({ ip_source: 'interface', record_type: 'BOTH' });
		o.depends({ ip_source: 'neighbor', record_type: 'AAAA' });
		o.depends({ ip_source: 'ipv6_prefix', record_type: 'AAAA' });
		o.default = '0';
		o.rmempty = false;
		o.modalonly = true;

		o = s.taboption('advanced', form.Value, 'ipv6_match', _('IPv6 Match Rule'),
			_('Optional IPv6 selector: @1 (1-based index), prefix:240e:, suffix::100, wildcard 240e:*:100, or substring.'));
		o.depends({ ip_source: 'interface', record_type: 'AAAA' });
		o.depends({ ip_source: 'interface', record_type: 'BOTH' });
		o.depends({ ip_source: 'neighbor', record_type: 'AAAA' });
		o.depends({ ip_source: 'ipv6_prefix', record_type: 'AAAA' });
		o.placeholder = '@1';
		o.modalonly = true;
		o.rmempty = true;

		o = s.taboption('advanced', form.Value, 'on_updated_cmd', _('Post-Update Command Override'),
			_('Optional command executed after this record updates. Leave blank to inherit the global command, or enter none to disable.'));
		o.placeholder = '/usr/local/bin/on-ddns-updated.sh';
		o.modalonly = true;
		o.rmempty = true;

		return m.render();
	}
});
