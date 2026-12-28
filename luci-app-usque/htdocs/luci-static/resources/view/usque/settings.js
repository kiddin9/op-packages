'use strict';
'require view';
'require form';
'require uci';
'require ui';
'require usque.shared as shared';

/* ui.changes.apply() 不返回 Promise；等配置真正写入后再动服务 */
function applyChanges(checked) {
	return uci.changes().then(function (changes) {
		if (!Object.keys(changes || {}).length) return;
		return new Promise(function (resolve, reject) {
			var timer = window.setTimeout(function () {
				document.removeEventListener('uci-applied', done);
				reject(new Error('apply_timeout'));
			}, ((L.env.apply_rollback || 90) + 10) * 1000);
			function done() {
				window.clearTimeout(timer);
				resolve();
			}
			document.addEventListener('uci-applied', done, { once: true });
			ui.changes.apply(checked);
		});
	});
}

return view.extend({
	load: function () {
		return Promise.all([uci.load('usque'), shared.readStatus()]);
	},

	render: function (data) {
		var self = this;
		self.state = data[1];
		self.busy = false;

		var m = new form.Map('usque');
		var s = m.section(form.NamedSection, 'main', 'usque');
		s.anonymous = true;
		s.addremove = false;

		var o = s.option(form.Flag, 'enabled', _('Enable and start at boot'));
		o.rmempty = false;
		o.description = _('Applying starts the service now and keeps it on after a reboot.');
		o = s.option(form.ListValue, 'mode', _('Operating mode'));
		o.value('socks', _('SOCKS5 · local proxy'));
		o.value('tun', _('TUN · network interface'));
		o.rmempty = false;
		o = s.option(form.Value, 'bind', _('Listen address'));
		o.retain = true;
		o.depends('mode', 'socks');
		o.datatype = 'ipaddr';
		o.rmempty = false;
		o.description = _('127.0.0.1 stays on this router. Other addresses expose an unauthenticated proxy.');
		o = s.option(form.Value, 'port', _('Listen port'));
		o.retain = true;
		o.depends('mode', 'socks');
		o.datatype = 'port';
		o.rmempty = false;
		o = s.option(form.Value, 'ifname', _('TUN device'));
		o.retain = true;
		o.depends('mode', 'tun');
		o.rmempty = false;
		o.validate = self.validateInterface;
		o = s.option(form.Flag, 'route_lan', _('Route LAN IPv4'));
		o.retain = true;
		o.depends('mode', 'tun');
		o.rmempty = false;
		o.description = _('Only forwarded IPv4 from this device goes through TUN. IPv6 stays as is.');
		o = s.option(form.Value, 'lan_device', _('LAN device'));
		o.retain = true;
		o.depends({ mode: 'tun', route_lan: '1' });
		o.rmempty = false;
		o.validate = self.validateInterface;
		o.description = _('Use a device in the firewall LAN zone, normally br-lan.');
		o = s.option(form.Flag, 'route_dns', _('Route LAN DNS into the tunnel'));
		o.retain = true;
		o.depends({ mode: 'tun', route_lan: '1' });
		o.rmempty = false;
		o.description = _('Only this device uses the resolver inside the tunnel.');
		o = s.option(form.Value, 'endpoint', _('Endpoint address'));
		o.value('', _('Auto · IPv4 address stored in the account'));
		o.value('auto6', _('Auto · IPv6 address stored in the account'));
		[
			'162.159.198.1', '162.159.198.2', '162.159.198.3',
			'162.159.192.1', '162.159.193.1', '162.159.195.1', '162.159.204.1',
			'2606:4700:103::1', '2606:4700:103::2'
		].forEach(function (ip) { o.value(ip, ip); });
		o.default = '';
		o.description = _('Defaults to IPv4. Choose an IPv6 entry or enter a custom IPv4/IPv6 address to connect over IPv6.');
		o.validate = function (section, value) {
			if (!value || value === 'auto6') return true;
			if (/^(\d{1,3}\.){3}\d{1,3}$/.test(value))
				return value.split('.').every(function (p) { return +p >= 0 && +p <= 255; })
					? true
					: _('The endpoint address is not a valid IPv4 or IPv6 address.');
			if (/^[0-9A-Fa-f:]+$/.test(value) && value.indexOf(':') !== -1 && value !== '::' && value.indexOf(':::') === -1) {
				if (/^:[^:]|[^:]:$/.test(value))
					return _('The endpoint address is not a valid IPv4 or IPv6 address.');
				var parts = value.split('::');
				if (parts.length > 2) return _('The endpoint address is not a valid IPv4 or IPv6 address.');
				var count = 0;
				for (var i = 0; i < parts.length; i++) {
					if (!parts[i]) continue;
					var groups = parts[i].split(':');
					for (var j = 0; j < groups.length; j++)
						if (!/^[0-9A-Fa-f]{1,4}$/.test(groups[j]))
							return _('The endpoint address is not a valid IPv4 or IPv6 address.');
					count += groups.length;
				}
				if ((parts.length === 1 && count === 8) || (parts.length === 2 && count < 8)) return true;
			}
			return _('The endpoint address is not a valid IPv4 or IPv6 address.');
		};
		o = s.option(form.Value, 'device_name', _('Registration device name'));
		o.rmempty = false;
		o.description = _('Apply before registering. Changing it does not rename an existing account.');
		o.validate = function (section, value) {
			return /^[A-Za-z0-9._-]{1,32}$/.test(value || '')
				? true
				: _('Use 1–32 letters, numbers, dots, underscores or hyphens.');
		};

		self.map = m;
		return m.render().then(function (formNode) {
			var body = E('div', { class: 'usque-grid' }, [
				E('section', { class: 'usque-card usque-settings' }, [formNode])
			]);
			return shared.page(self.state.ui_version, body);
		});
	},

	validateInterface: function (section, value) {
		return /^[A-Za-z][A-Za-z0-9._-]{0,14}$/.test(value || '')
			? true
			: _('Start with a letter and use at most 15 letters, numbers, dots, underscores or hyphens.');
	},

	handleSaveApply: function (ev, mode) {
		var self = this;
		if (self.busy) return Promise.resolve();
		self.busy = true;
		return self
			.handleSave(ev)
			.then(function () {
				return applyChanges(mode === '0');
			})
			.then(function () {
				var enabled = uci.get('usque', 'main', 'enabled') === '1';
				return shared
					.init(enabled ? 'enable' : 'disable')
					.then(function () {
						return shared.init(enabled ? 'restart' : 'stop');
					})
					.then(function () {
						return shared.waitForService(enabled);
					})
					.then(function () {
						shared.notify(_('Settings applied.'));
					});
			})
			.catch(function (error) {
				shared.notify(
					shared.errors[error && error.message] ||
						_('The operation failed. Your settings are kept. Refresh the status and try again.'),
					true
				);
			})
			.finally(function () {
				self.busy = false;
			});
	}
});
