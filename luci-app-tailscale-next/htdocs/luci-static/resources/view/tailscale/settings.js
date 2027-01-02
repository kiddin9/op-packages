'use strict';
'require view';
'require form';
'require rpc';
'require ui';
'require uci';

const callGetStatus = rpc.declare({
	object: 'luci.tailscale',
	method: 'get_status',
	expect: { }
});

const callGetSubroutes = rpc.declare({
	object: 'luci.tailscale',
	method: 'get_subroutes',
	expect: { }
});

const callServiceAction = rpc.declare({
	object: 'luci.tailscale',
	method: 'service_action',
	params: [ 'action' ]
});

return view.extend({
	load: function() {
		return Promise.all([
			L.resolveDefault(callGetStatus(), {}),
			L.resolveDefault(callGetSubroutes(), { routes: [] }),
			L.resolveDefault(uci.load('tailscale'), null)
		]);
	},

	handleSaveApply: function(ev, mode) {
		return this.handleSave(ev).then(function() {
			return Promise.resolve(ui.changes.apply(mode == '0'));
		}).then(function() {
			return L.resolveDefault(callServiceAction('reload'), null);
		});
	},

	render: function(data) {
		const status = (data && data[0]) ? data[0] : {};
		const subroutes = (data && data[1] && Array.isArray(data[1].routes)) ? data[1].routes : [];

		let m, s, o;

		m = new form.Map('tailscale', _('Tailscale') + ' - ' + _('Settings'),
			_('Configure Tailscale service, subnet routing, exit node role, DNS handling, and daemon options.'));

		s = m.section(form.NamedSection, 'settings', 'settings');
		s.addremove = false;
		s.anonymous = true;

		s.tab('basic', _('Basic'));
		s.tab('advanced', _('Advanced'));

		// Basic tab (home-router essentials)
		o = s.taboption('basic', form.Flag, 'service_enabled', _('Enable Service'),
			_('Enable or disable the Tailscale background daemon.'));
		o.default = '0';
		o.rmempty = false;

		o = s.taboption('basic', form.ListValue, 'dns_mode', _('DNS Mode'),
			_('Disabled uses system DNS only. MagicDNS overrides resolv.conf. OpenWrt Forward routes ts.net queries via dnsmasq.'));
		o.value('disabled', _('Disabled'));
		o.value('magicdns', 'MagicDNS');
		o.value('openwrt_forward', _('OpenWrt Forward'));
		o.default = 'disabled';
		o.rmempty = false;

		o = s.taboption('basic', form.Flag, 'tunnel_snat', _('Enable Tunnel Traffic SNAT'),
			_('Apply source NAT to Tailscale tunnel and subnet traffic. Disable to preserve original peer source IPs on LAN.'));
		o.default = '0';
		o.rmempty = false;

		o = s.taboption('basic', form.Flag, 'accept_routes', _('Accept Subnet Routes'),
			_('Accept subnet routes advertised by other nodes in your Tailnet.'));
		o.default = '0';
		o.rmempty = false;

		o = s.taboption('basic', form.DynamicList, 'advertise_routes', _('Advertise Subnet Routes'),
			_('Announce local subnets behind this router in CIDR notation (e.g. 192.168.10.0/24).'));
		subroutes.forEach(function(subnet) {
			o.value(subnet, subnet);
		});
		o.placeholder = '192.168.10.0/24';
		o.rmempty = true;

		o = s.taboption('basic', form.ListValue, '_exit_role', _('Exit Node Role'),
			_('Choose whether this router acts as an exit node or routes outbound traffic through another exit node.'));
		o.value('off', _('Disabled'));
		o.value('advertise', _('Advertise as Exit Node'));
		o.value('use', _('Use Another Exit Node'));
		o.default = 'off';
		o.rmempty = false;
		o.cfgvalue = function(section_id) {
			const adv = uci.get('tailscale', section_id, 'advertise_exit_node');
			const exitNode = uci.get('tailscale', section_id, 'exit_node');
			if (exitNode && String(exitNode).trim() !== '')
				return 'use';
			if (adv === '1')
				return 'advertise';
			return 'off';
		};
		o.write = function(section_id, value) {
			if (value === 'advertise') {
				uci.set('tailscale', section_id, 'advertise_exit_node', '1');
				uci.unset('tailscale', section_id, 'exit_node');
			} else if (value === 'use') {
				uci.set('tailscale', section_id, 'advertise_exit_node', '0');
			} else {
				uci.set('tailscale', section_id, 'advertise_exit_node', '0');
				uci.unset('tailscale', section_id, 'exit_node');
			}
		};
		o.remove = function() {};

		o = s.taboption('basic', form.Flag, 'exit_node_allow_lan_access', _('Allow LAN Access'),
			_('Allow direct local LAN access when advertising this router as an exit node.'));
		o.depends('_exit_role', 'advertise');
		o.default = '0';
		o.rmempty = false;

		o = s.taboption('basic', form.ListValue, 'exit_node', _('Exit Node'),
			_('Select a Tailnet exit node to route all outbound traffic through.'));
		o.depends('_exit_role', 'use');
		o.value('', _('None'));
		if (status.peers) {
			Object.values(status.peers).forEach(function(peer) {
				if (peer && peer.exit_node_option && Array.isArray(peer.ips) && peer.ips.length > 0) {
					const primaryIp = String(peer.ips[0]);
					const label = peer.hostname ? (peer.hostname + ' [' + primaryIp + ']') : primaryIp;
					o.value(primaryIp, label);
				}
			});
		}
		o.default = '';
		o.rmempty = true;

		// Advanced tab
		o = s.taboption('advanced', form.Value, 'hostname', _('Device Hostname'),
			_('Optional custom node hostname shown in your Tailnet.'));
		o.placeholder = 'openwrt';
		o.rmempty = true;

		o = s.taboption('advanced', form.Value, 'port', _('Listen Port'),
			_('UDP port used by tailscaled for WireGuard traffic.'));
		o.datatype = 'port';
		o.default = '41641';
		o.placeholder = '41641';
		o.rmempty = false;

		o = s.taboption('advanced', form.Value, 'state_file', _('State File Path'),
			_('Path inside /etc/tailscale, /var/lib/tailscale, /tmp, or /mnt for persistent node state.'));
		o.default = '/etc/tailscale/tailscaled.state';
		o.placeholder = '/etc/tailscale/tailscaled.state';
		o.rmempty = false;
		o.validate = function(section_id, value) {
			const v = String(value || '').trim();
			if (!v) return true;
			if (v.indexOf('..') >= 0 || !/^\/(etc\/tailscale|var\/lib\/tailscale|tmp|mnt)\/[A-Za-z0-9._\/-]+$/.test(v))
				return _('State file path must reside under /etc/tailscale, /var/lib/tailscale, /tmp, or /mnt.');
			return true;
		};

		o = s.taboption('advanced', form.Value, 'custom_login_url', _('Custom Control Server'),
			_('Optional Headscale or custom control server URL. Leave blank for official Tailscale servers.'));
		o.placeholder = 'https://headscale.example.com';
		o.rmempty = true;
		o.validate = function(section_id, value) {
			const v = String(value || '').trim();
			if (!v) return true;
			if (!/^https?:\/\/[A-Za-z0-9._:\/-]+$/.test(v))
				return _('Must be a valid http or https URL.');
			return true;
		};

		o = s.taboption('advanced', form.Value, 'custom_login_AuthKey', _('Pre-Authentication Key'),
			_('Optional auth key for headless login against official or custom control servers.'));
		o.password = true;
		o.rmempty = true;

		o = s.taboption('advanced', form.Flag, 'ssh', _('Enable Tailscale SSH'),
			_('Allow connecting to this router via Tailscale SSH.'));
		o.default = '0';
		o.rmempty = false;

		o = s.taboption('advanced', form.Flag, 'shields_up', _('Shields Up'),
			_('Block all inbound connections from the Tailscale network.'));
		o.default = '0';
		o.rmempty = false;

		o = s.taboption('advanced', form.Flag, 'runwebclient', _('Enable Web Interface'),
			_('Expose the built-in Tailscale web management interface on port 5252.'));
		o.default = '0';
		o.rmempty = false;

		o = s.taboption('advanced', form.Flag, 'enable_relay', _('Enable Peer Relay'),
			_('Operate this router as a Peer Relay server (requires Tailscale 1.90.5+ and an open UDP port).'));
		o.default = '0';
		o.rmempty = false;

		o = s.taboption('advanced', form.Value, 'relay_server_port', _('Peer Relay Port'),
			_('UDP port for Peer Relay traffic.'));
		o.depends('enable_relay', '1');
		o.datatype = 'port';
		o.default = '40000';
		o.placeholder = '40000';
		o.rmempty = false;

		o = s.taboption('advanced', form.Flag, 'daemon_reduce_memory', _('Reduce Memory Usage'),
			_('Set GOGC=50 and GOMEMLIMIT=64MiB to limit daemon memory footprint on routers.'));
		o.default = '0';
		o.rmempty = false;

		o = s.taboption('advanced', form.Flag, 'log_stdout', _('Enable System Logging'),
			_('Forward tailscaled output to OpenWrt system log.'));
		o.default = '1';
		o.rmempty = false;

		return m.render();
	}
});
