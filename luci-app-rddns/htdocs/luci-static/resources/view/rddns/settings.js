'use strict';
'require view';
'require form';
'require rpc';
'require ui';
'require network';

var callTestNotify = rpc.declare({
	object: 'luci.rddns',
	method: 'test_notify',
	params: [ 'dry_run', 'event' ]
});

function formatPayloadPreview(rawBody) {
	if (!rawBody)
		return '';
	try {
		var parsed = JSON.parse(rawBody);
		if (parsed && typeof parsed === 'object') {
			if (typeof parsed.text === 'string') {
				return parsed.text;
			}
			if (typeof parsed.title === 'string' && typeof parsed.body === 'string') {
				return parsed.title + '\n\n' + parsed.body;
			}
			return JSON.stringify(parsed, null, 2);
		}
	} catch (e) {
		// Non-JSON payload, display as-is
	}
	return rawBody;
}

function buildEventSelect(id) {
	return E('select', {
		'id': id,
		'class': 'cbi-input-select',
		'style': 'width:auto;'
	}, [
		E('option', { value: 'ip_updated' }, _('IP Updated')),
		E('option', { value: 'backoff_reached' }, _('Repeated Failure')),
		E('option', { value: 'halted' }, _('Halted')),
		E('option', { value: 'recovered' }, _('Recovered'))
	]);
}

function runNotifyTest(dryRun, eventName) {
	var title = dryRun ? _('Notification Template Preview') : _('Send Test Notification');
	ui.showModal(title, [
		E('p', { 'class': 'spinning' }, _('Executing notification test against active daemon configuration...'))
	]);

	return callTestNotify(dryRun, eventName).then(function(res) {
		if (!res || !res.ok || !res.data) {
			ui.showModal(title, [
				E('p', { 'style': 'color:red;' }, (res && res.error) || _('Notification test failed.')),
				E('div', { 'class': 'right' }, [
					E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Close'))
				])
			]);
			return;
		}

		var d = res.data;
		var previewText = formatPayloadPreview(d.body || '');
		var previewBox = E('pre', {
			'style': 'max-height:260px; overflow:auto; padding:10px; border:1px solid #d0d0d0; border-radius:4px; font-family:monospace; font-size:12px; line-height:1.5; white-space:pre-wrap; word-break:break-word; margin:0;'
		}, previewText);

		ui.showModal(title, [
			E('table', { 'class': 'table cbi-section-table' }, [
				E('tr', { 'class': 'tr' }, [
					E('td', { 'class': 'td', 'style': 'width:25%; font-weight:bold;' }, _('Mode')),
					E('td', { 'class': 'td' }, d.dry_run ? _('Dry-Run Preview') : _('Live Delivery'))
				]),
				E('tr', { 'class': 'tr' }, [
					E('td', { 'class': 'td', 'style': 'font-weight:bold;' }, _('Request')),
					E('td', { 'class': 'td', 'style': 'word-break:break-all; font-family:monospace; font-size:12px;' },
						(d.method || 'POST') + ' ' + (d.url || '-'))
				]),
				!d.dry_run ? E('tr', { 'class': 'tr' }, [
					E('td', { 'class': 'td', 'style': 'font-weight:bold;' }, _('HTTP Status')),
					E('td', { 'class': 'td' }, String(d.http_status || 0) + ' (' + (d.ms || 0) + ' ms)')
				]) : ''
			]),
			E('p', { 'style': 'font-weight:bold; margin-top:12px; margin-bottom:4px;' }, _('Rendered Payload')),
			previewBox,
			E('div', { 'class': 'right', 'style': 'margin-top:12px;' }, [
				E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Close'))
			])
		]);
	}).catch(function(err) {
		ui.showModal(title, [
			E('p', { 'style': 'color:red;' }, _('Request failed: %s').format(err.message || err)),
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Close'))
			])
		]);
	});
}

return view.extend({
	load: function() {
		return network.getNetworks().catch(function() { return []; });
	},

	render: function(networks) {
		var m, s, o;

		m = new form.Map('rddns', _('RDDNS') + ' - ' + _('Global Settings'),
			_('Configure daemon runtime options, IP probing sources, DNS resolvers, and state transition notifications.'));

		s = m.section(form.NamedSection, 'main', 'global');
		s.addremove = false;
		s.anonymous = true;

		s.tab('general', _('General'));
		s.tab('probing', _('IP Probing & DNS'));
		s.tab('notify', _('Notifications'));
		s.tab('templates', _('Notification Templates'));

		// General tab
		o = s.taboption('general', form.Flag, 'enabled', _('Enable Service'));
		o.default = '0';
		o.rmempty = false;

		o = s.taboption('general', form.ListValue, 'log_level', _('Log Level'));
		o.value('error', 'error');
		o.value('warn', 'warn');
		o.value('info', 'info');
		o.value('debug', 'debug');
		o.default = 'info';
		o.rmempty = false;

		o = s.taboption('general', form.Value, 'log_size', _('Log Size'),
			_('Maximum size in KB for /var/log/rddns.log before automatic truncation.'));
		o.datatype = 'and(uinteger,min(16))';
		o.default = '512';
		o.placeholder = '512';
		o.rmempty = false;

		o = s.taboption('general', form.Value, 'timezone', _('Timezone'),
			_('Display timezone for notifications. Leave blank to inherit system timezone (e.g. Asia/Shanghai, +08:00, UTC).'));
		o.placeholder = 'Asia/Shanghai';
		o.rmempty = true;

		o = s.taboption('general', form.Value, 'check_interval', _('Check Interval'),
			_('Fallback polling interval in seconds.'));
		o.datatype = 'and(uinteger,min(60))';
		o.default = '600';
		o.placeholder = '600';
		o.rmempty = false;

		o = s.taboption('general', form.Value, 'debounce_sec', _('Debounce Delay'),
			_('Quiet period in seconds after network interface events before running checks.'));
		o.datatype = 'uinteger';
		o.default = '5';
		o.placeholder = '5';
		o.rmempty = false;

		o = s.taboption('general', form.Value, 'http_timeout', _('HTTP Timeout'),
			_('Timeout in seconds for provider API calls, IP probe URLs, and external commands.'));
		o.datatype = 'and(uinteger,min(1))';
		o.default = '15';
		o.placeholder = '15';
		o.rmempty = false;

		o = s.taboption('general', form.Value, 'dns_timeout', _('DNS Timeout'),
			_('Timeout in seconds for each UDP DNS lookup.'));
		o.datatype = 'and(uinteger,min(1))';
		o.default = '3';
		o.placeholder = '3';
		o.rmempty = false;

		o = s.taboption('general', form.Value, 'max_backoff', _('Max Backoff'),
			_('Maximum exponential backoff delay in seconds for transient failures (minimum 30).'));
		o.datatype = 'and(uinteger,min(30))';
		o.default = '3600';
		o.placeholder = '3600';
		o.rmempty = false;

		o = s.taboption('general', form.Value, 'backoff_notify_threshold', _('Failure Alert Threshold'),
			_('Consecutive transient failures before sending a failure notification. Set 0 to disable backoff alerts.'));
		o.datatype = 'uinteger';
		o.default = '3';
		o.placeholder = '3';
		o.rmempty = false;

		o = s.taboption('general', form.Value, 'provider_verify_cooldown_sec', _('Provider Verify Cooldown'),
			_('Cooldown in seconds after authoritative provider verification to avoid redundant queries while recursive DNS cache expires. Set 0 to disable.'));
		o.datatype = 'uinteger';
		o.default = '1800';
		o.placeholder = '1800';
		o.rmempty = false;

		o = s.taboption('general', form.Value, 'on_updated_cmd', _('Post-Update Command'),
			_('Optional shell command executed asynchronously after any record updates. Context is passed via RDDNS_DOMAIN, RDDNS_RECORD_TYPE, RDDNS_OLD_IP, and RDDNS_NEW_IP environment variables.'));
		o.placeholder = '/usr/local/bin/on-ddns-updated.sh';
		o.rmempty = true;

		o = s.taboption('general', form.Value, 'hook_timeout', _('Post-Update Command Timeout'),
			_('Timeout in seconds for post-update hook execution.'));
		o.datatype = 'and(uinteger,min(1))';
		o.default = '30';
		o.placeholder = '30';
		o.rmempty = false;

		o = s.taboption('general', form.Value, 'ca_file', _('Extra CA Certificate File'),
			_('Optional PEM CA file appended to built-in root certificates for DNS provider HTTPS requests.'));
		o.placeholder = '/etc/ssl/certs/ca-certificates.crt';
		o.rmempty = true;

		// Probing & DNS tab
		o = s.taboption('probing', form.DynamicList, 'dns_servers', _('Upstream DNS Servers'),
			_('Optional UDP DNS servers (IP or IP:port). Leave blank to use /etc/resolv.conf with public DNS fallback.'));
		o.default = [ '223.5.5.5:53', '119.29.29.29:53', '114.114.114.114:53' ];
		o.placeholder = '223.5.5.5:53';

		o = s.taboption('probing', form.Flag, 'ip4_force_v4', _('Force IPv4 for IPv4 Probe URLs'));
		o.default = '1';
		o.rmempty = false;

		o = s.taboption('probing', form.DynamicList, 'ip4_urls', _('IPv4 Probe URLs'));
		o.default = [ 'https://4.ipw.cn', 'https://myip4.ipip.net', 'https://ddns.oray.com/checkip', 'https://ip.3322.net' ];
		o.placeholder = 'https://4.ipw.cn';

		o = s.taboption('probing', form.Flag, 'ip6_force_v6', _('Force IPv6 for IPv6 Probe URLs'));
		o.default = '1';
		o.rmempty = false;

		o = s.taboption('probing', form.DynamicList, 'ip6_urls', _('IPv6 Probe URLs'));
		o.default = [ 'https://6.ipw.cn', 'https://speed.neu6.edu.cn/getIP.php' ];
		o.placeholder = 'https://6.ipw.cn';

		o = s.taboption('probing', form.Flag, 'probe_bypass_proxy', _('Bypass Proxy for IP Probing'),
			_('Apply SO_BINDTODEVICE or SO_MARK to IP probe requests only so transparent proxies do not mask the real WAN IP. Does not affect DNS provider or notification traffic.'));
		o.default = '0';
		o.rmempty = false;

		o = s.taboption('probing', form.ListValue, 'probe_interface', _('Probe Outbound Interface'),
			_('Optional logical interface whose kernel L3 device will be bound via SO_BINDTODEVICE for IP probing.'));
		o.depends('probe_bypass_proxy', '1');
		o.value('', _('Unspecified'));
		(networks || []).forEach(function(net) {
			var name = net.getName();
			if (name && name !== 'loopback') {
				var l3 = net.getL3Device();
				var label = l3 ? (name + ' [' + l3.getName() + ']') : name;
				o.value(name, label);
			}
		});
		o.default = '';
		o.rmempty = true;

		o = s.taboption('probing', form.Value, 'probe_bind_device', _('Probe Device Override'),
			_('Optional Linux device name (e.g. pppoe-wan) for SO_BINDTODEVICE. Overrides the logical interface above.'));
		o.depends('probe_bypass_proxy', '1');
		o.placeholder = 'pppoe-wan';
		o.rmempty = true;

		o = s.taboption('probing', form.Value, 'probe_so_mark', _('Probe Socket Mark'),
			_('Optional firewall mark (SO_MARK) in decimal or 0x hex (e.g. 255 or 0xff) to bypass transparent proxy rules. Use 0 to disable.'));
		o.depends('probe_bypass_proxy', '1');
		o.default = '0';
		o.placeholder = '0';
		o.validate = function(section_id, value) {
			if (!value || value === '0')
				return true;
			var trimmed = value.trim();
			if (/^(0x[0-9a-fA-F]+|[0-9]+)$/.test(trimmed)) {
				var num = trimmed.indexOf('0x') === 0 || trimmed.indexOf('0X') === 0
					? parseInt(trimmed, 16)
					: parseInt(trimmed, 10);
				if (num >= 0 && num <= 0xffffffff)
					return true;
			}
			return _('Must be a non-negative decimal integer or 0x hex value.');
		};
		o.rmempty = false;

		// Notifications tab
		o = s.taboption('notify', form.Flag, 'webhook_enabled', _('Enable Notifications'),
			_('Send notifications on IP updates, repeated retries, faults, and recovery.'));
		o.default = '0';
		o.rmempty = false;

		o = s.taboption('notify', form.ListValue, 'webhook_type', _('Channel Type'));
		o.depends('webhook_enabled', '1');
		o.value('custom', _('Custom Webhook'));
		o.value('bark', 'Bark');
		o.value('telegram', 'Telegram');
		o.default = 'custom';
		o.rmempty = false;

		o = s.taboption('notify', form.MultiValue, 'webhook_events', _('Subscribed Events'),
			_('Select which events trigger notifications. Leave all unchecked to subscribe to all events.'));
		o.depends('webhook_enabled', '1');
		o.value('ip_updated', _('IP Updated'));
		o.value('backoff_reached', _('Repeated Failure'));
		o.value('halted', _('Halted'));
		o.value('recovered', _('Recovered'));
		o.rmempty = true;

		o = s.taboption('notify', form.Value, 'webhook_batch_window_sec', _('Batch Aggregation Window'),
			_('Coalesce multiple records updated within this window in seconds into one summary message. Set 0 to send each event individually.'));
		o.depends('webhook_enabled', '1');
		o.datatype = 'uinteger';
		o.default = '10';
		o.placeholder = '10';
		o.rmempty = false;

		o = s.taboption('notify', form.Value, 'webhook_url', _('Webhook URL'),
			_('Required for Custom Webhook and Bark. Optional for Telegram when using a custom API proxy.'));
		o.depends('webhook_enabled', '1');
		o.placeholder = 'https://api.day.app/your_key';
		o.rmempty = true;

		o = s.taboption('notify', form.ListValue, 'webhook_method', _('HTTP Method'));
		o.depends({ webhook_enabled: '1', webhook_type: 'custom' });
		o.value('POST', 'POST');
		o.value('GET', 'GET');
		o.value('PUT', 'PUT');
		o.value('DELETE', 'DELETE');
		o.default = 'POST';
		o.rmempty = false;

		o = s.taboption('notify', form.Value, 'webhook_bot_token', _('Bot Token'));
		o.depends({ webhook_enabled: '1', webhook_type: 'telegram' });
		o.password = true;
		o.rmempty = true;

		o = s.taboption('notify', form.Value, 'webhook_chat_id', _('Chat ID'));
		o.depends({ webhook_enabled: '1', webhook_type: 'telegram' });
		o.rmempty = true;

		o = s.taboption('notify', form.ListValue, 'webhook_parse_mode', _('Parse Mode'));
		o.depends({ webhook_enabled: '1', webhook_type: 'telegram' });
		o.value('', _('Default (HTML)'));
		o.value('HTML', 'HTML');
		o.value('Markdown', 'Markdown');
		o.value('MarkdownV2', 'MarkdownV2');
		o.default = '';

		o = s.taboption('notify', form.Value, 'webhook_timeout', _('Notification Timeout'),
			_('Timeout in seconds for each notification request.'));
		o.depends('webhook_enabled', '1');
		o.datatype = 'and(uinteger,min(1))';
		o.default = '10';
		o.placeholder = '10';
		o.rmempty = false;

		o = s.taboption('notify', form.DynamicList, 'webhook_headers', _('Custom HTTP Headers'),
			_('Format: Header-Name: Value. Authorization, Token, and Secret header values are automatically redacted in logs.'));
		o.depends('webhook_enabled', '1');
		o.placeholder = 'Authorization: Bearer your_token';

		o = s.taboption('notify', form.Value, 'webhook_ca_file', _('Webhook CA Certificate File'),
			_('Optional PEM CA file for self-signed notification endpoints. Does not affect DNS provider TLS checks.'));
		o.depends('webhook_enabled', '1');
		o.placeholder = '/etc/ssl/certs/custom-ca.pem';
		o.rmempty = true;

		o = s.taboption('notify', form.Flag, 'webhook_insecure_skip_verify', _('Skip Webhook TLS Verification'),
			_('Allow self-signed HTTPS certificates for notification endpoints only. DNS provider APIs always enforce strict TLS verification.'));
		o.depends('webhook_enabled', '1');
		o.default = '0';
		o.rmempty = false;

		o = s.taboption('notify', form.DummyValue, '_notify_test', _('Notification Test'),
			_('Save and apply changes before testing. Uses the active daemon configuration.'));
		o.depends('webhook_enabled', '1');
		o.rawhtml = false;
		o.cfgvalue = function() { return ''; };
		o.renderWidget = function() {
			var sel = buildEventSelect('rddns-test-notify-event');
			return E('div', { 'style': 'display:flex; flex-wrap:wrap; gap:8px; align-items:center;' }, [
				sel,
				E('button', {
					'type': 'button',
					'class': 'btn cbi-button cbi-button-action',
					'click': function() {
						return runNotifyTest(false, sel.value);
					}
				}, _('Send Test Notification'))
			]);
		};

		// Notification Templates tab
		o = s.taboption('templates', form.DummyValue, '_tpl_disabled_hint', '');
		o.depends('webhook_enabled', '0');
		o.rawhtml = false;
		o.cfgvalue = function() {
			return _('Enable notifications in the Notifications tab first to customize templates.');
		};

		o = s.taboption('templates', form.DummyValue, '_tpl_vars', _('Available Variables'));
		o.depends('webhook_enabled', '1');
		o.rawhtml = false;
		o.cfgvalue = function() { return ''; };
		o.renderWidget = function() {
			var vars = [
				{ key: '{{event}}',                desc: _('Trigger event name (ip_updated, backoff_reached, halted, recovered)') },
				{ key: '{{state}}',                desc: _('Current record state (ok, backoff, halted)') },
				{ key: '{{domain}}',               desc: _('Full domain name') },
				{ key: '{{record_type}}',          desc: _('DNS record type (A or AAAA)') },
				{ key: '{{provider}}',             desc: _('DNS provider identifier (cloudflare, aliyun, tencent)') },
				{ key: '{{record_id}}',            desc: _('Record configuration ID') },
				{ key: '{{old_ip}}',               desc: _('Previous IP address before update') },
				{ key: '{{new_ip}}',               desc: _('Current detected public IP address') },
				{ key: '{{consecutive_failures}}', desc: _('Consecutive failure count') },
				{ key: '{{error}}',                desc: _('Latest redacted error message') },
				{ key: '{{time_local}}',           desc: _('Formatted time in configured timezone') },
				{ key: '{{time_utc}}',             desc: _('UTC time in ISO-8601 format') },
				{ key: '{{timestamp}}',            desc: _('Unix timestamp in seconds') }
			];
			var rows = vars.map(function(item) {
				return E('tr', { 'class': 'tr' }, [
					E('td', { 'class': 'td', 'style': 'width:38%; padding:4px 8px; white-space:nowrap;' },
						E('code', { 'style': 'font-size:12px;' }, item.key)),
					E('td', { 'class': 'td', 'style': 'padding:4px 8px; font-size:12px;' }, item.desc)
				]);
			});
			return E('table', { 'class': 'table cbi-section-table', 'style': 'margin:4px 0;' }, rows);
		};

		o = s.taboption('templates', form.Value, 'webhook_title_template', _('Title Template'),
			_('Unified title template for all notification events. Leave blank to use built-in summary title.'));
		o.depends('webhook_enabled', '1');
		o.placeholder = 'RDDNS [{{state}}] - {{domain}}';
		o.rmempty = true;

		o = s.taboption('templates', form.TextValue, 'webhook_body_template', _('Body Template'),
			_('Unified body template for all notification events. Use {{state}} or {{event}} to display status details. Leave blank to use built-in message body.'));
		o.depends('webhook_enabled', '1');
		o.placeholder = '{{domain}} ({{record_type}}) [{{state}}]: {{old_ip}} -> {{new_ip}} @ {{time_local}} {{error}}';
		o.rows = 5;
		o.rmempty = true;

		o = s.taboption('templates', form.DummyValue, '_tpl_preview', _('Template Preview'),
			_('Save and apply changes before previewing. Uses the active daemon configuration.'));
		o.depends('webhook_enabled', '1');
		o.rawhtml = false;
		o.cfgvalue = function() { return ''; };
		o.renderWidget = function() {
			var sel = buildEventSelect('rddns-preview-notify-event');
			return E('div', { 'style': 'display:flex; flex-wrap:wrap; gap:8px; align-items:center;' }, [
				sel,
				E('button', {
					'type': 'button',
					'class': 'btn cbi-button',
					'click': function() {
						return runNotifyTest(true, sel.value);
					}
				}, _('Preview Template'))
			]);
		};

		return m.render();
	}
});
