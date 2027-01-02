'use strict';
'require view';
'require form';
'require uci';
'require ui';
'require rpc';

const callServiceAction = rpc.declare({
	object: 'luci.cloudflared',
	method: 'service_action',
	params: [ 'action' ]
});

function cleanTunnelToken(raw) {
	if (!raw)
		return '';
	let s = String(raw).replace(/[\r\n]+/g, ' ').trim();
	const m = s.match(/cloudflared\s+service\s+install\s+(\S+)/i);
	if (m && m[1])
		s = m[1];
	return s.trim();
}

return view.extend({
	handleSaveApply: function(ev, mode) {
		return this.handleSave(ev).then(function() {
			return Promise.resolve(ui.changes.apply(mode == '0'));
		}).then(function() {
			return L.resolveDefault(callServiceAction('reload'), null);
		});
	},

	render: function() {
		let m, s, o;

		m = new form.Map('cloudflared', _('Cloudflare Tunnel') + ' - ' + _('Settings'),
			_('Configure Cloudflare Tunnel connection mode, network transport options, and logging.'));

		s = m.section(form.NamedSection, 'config', 'cloudflared');
		s.addremove = false;
		s.anonymous = true;

		s.tab('basic', _('Basic'));
		s.tab('advanced', _('Advanced'));

		// Basic tab
		o = s.taboption('basic', form.Flag, 'enabled', _('Enable Service'));
		o.default = '0';
		o.rmempty = false;

		o = s.taboption('basic', form.ListValue, 'mode', _('Management Mode'),
			_('Remote Token mode manages routes in the Cloudflare Zero Trust dashboard without local files.'));
		o.value('token', _('Remote Token'));
		o.value('local', _('Local Config'));
		o.default = 'token';
		o.rmempty = false;
		o.cfgvalue = function(section_id) {
			const val = uci.get('cloudflared', section_id, 'mode');
			if (val === 'token' || val === 'local')
				return val;
			const token = uci.get('cloudflared', section_id, 'token');
			const cfgPath = uci.get('cloudflared', section_id, 'config');
			if (!token && cfgPath)
				return 'local';
			return 'token';
		};

		o = s.taboption('basic', form.Value, 'token', _('Tunnel Token'),
			_('Paste the tunnel token or full install command from the Cloudflare Zero Trust dashboard.'));
		o.depends('mode', 'token');
		o.password = true;
		o.rmempty = true;
		o.validate = function(section_id, value) {
			const cleaned = cleanTunnelToken(value);
			if (!cleaned)
				return true;
			if (!/^[A-Za-z0-9+\/_=-]+$/.test(cleaned))
				return _('Invalid tunnel token format.');
			return true;
		};
		o.write = function(section_id, value) {
			const cleaned = cleanTunnelToken(value);
			return form.Value.prototype.write.call(this, section_id, cleaned);
		};

		o = s.taboption('basic', form.FileUpload, 'config', _('Config File Path'),
			_('Path to the local YAML configuration file.'));
		o.depends('mode', 'local');
		o.root_directory = '/etc/cloudflared';
		o.default = '/etc/cloudflared/config.yml';
		o.rmempty = true;

		o = s.taboption('basic', form.FileUpload, 'origincert', _('Origin Certificate'),
			_('Path to the account origin certificate (cert.pem) used by locally-managed tunnels.'));
		o.depends('mode', 'local');
		o.root_directory = '/etc/cloudflared';
		o.default = '/etc/cloudflared/cert.pem';
		o.rmempty = true;

		o = s.taboption('basic', form.ListValue, 'protocol', _('Transport Protocol'),
			_('Select HTTP/2 if UDP or QUIC traffic is throttled by your ISP.'));
		o.value('auto', _('Auto'));
		o.value('http2', 'HTTP/2');
		o.value('quic', 'QUIC');
		o.default = 'auto';
		o.rmempty = false;

		o = s.taboption('basic', form.ListValue, 'edge_ip_version', _('Edge IP Version'),
			_('IP version used to connect to Cloudflare Edge servers.'));
		o.value('auto', _('Auto'));
		o.value('4', 'IPv4');
		o.value('6', 'IPv6');
		o.default = 'auto';
		o.rmempty = false;

		o = s.taboption('basic', form.ListValue, 'loglevel', _('Log Level'));
		o.value('fatal', 'fatal');
		o.value('error', 'error');
		o.value('warn', 'warn');
		o.value('info', 'info');
		o.value('debug', 'debug');
		o.default = 'info';
		o.rmempty = false;

		o = s.taboption('basic', form.Value, 'log_size', _('Log Size'),
			_('Maximum size in KB for /var/log/cloudflared.log before automatic truncation on service start.'));
		o.datatype = 'and(uinteger,min(16))';
		o.default = '512';
		o.placeholder = '512';
		o.rmempty = false;

		// Advanced tab
		o = s.taboption('advanced', form.Value, 'edge_bind_address', _('Edge Bind Address'),
			_('Optional local IP address for outgoing connections to Cloudflare Edge.'));
		o.datatype = 'ipaddr';
		o.placeholder = '0.0.0.0';
		o.rmempty = true;

		o = s.taboption('advanced', form.Value, 'grace_period', _('Grace Period'),
			_('Timeout for waiting on in-progress requests during shutdown (e.g. 30s).'));
		o.placeholder = '30s';
		o.rmempty = true;

		o = s.taboption('advanced', form.Value, 'retries', _('Connection Retries'),
			_('Maximum number of retries for connection or protocol errors.'));
		o.datatype = 'and(uinteger,min(1))';
		o.placeholder = '5';
		o.rmempty = true;

		o = s.taboption('advanced', form.Value, 'metrics', _('Metrics Address'),
			_('Optional listen address for Prometheus metrics (e.g. 127.0.0.1:20241).'));
		o.placeholder = '127.0.0.1:20241';
		o.rmempty = true;

		o = s.taboption('advanced', form.Value, 'logfile', _('Log File Path'),
			_('Path inside /var/log or /tmp where runtime logs are written.'));
		o.default = '/var/log/cloudflared.log';
		o.placeholder = '/var/log/cloudflared.log';
		o.rmempty = false;
		o.validate = function(section_id, value) {
			const v = String(value || '').trim();
			if (!v)
				return true;
			if (v.indexOf('..') >= 0 || !/^\/(var\/log|tmp)\/[A-Za-z0-9._\/-]+$/.test(v))
				return _('Log file path must reside under /var/log or /tmp.');
			return true;
		};

		return m.render();
	}
});
