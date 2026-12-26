'use strict';
'require dom';
'require view';
'require fs';
'require ui';
'require uci';
'require form';
'require tools.widgets as widgets';
'require view.secbox.common as secboxCommon';

if (!document.getElementById('secbox-theme-css')) {
	document.head.appendChild(E('link', {
		'id': 'secbox-theme-css',
		'rel': 'stylesheet',
		'type': 'text/css',
		'href': L.resource('view/secbox/custom.css') + '?v=26126'
	}));
}

function addGroupHeader(s, tab, id, title, desc) {
	let o = s.taboption(tab, form.DummyValue, id);
	o.rawhtml = true;
	o.default = '<div class="secbox-adv-group">' +
		'<div class="secbox-adv-group-title">' + title + '</div>' +
		(desc ? '<div class="secbox-adv-group-desc">' + desc + '</div>' : '') +
		'</div>';
}

return view.extend({
	load: function () {
		return Promise.all([
			L.resolveDefault(fs.read_direct('/etc/secbox/secbox.custom.feeds'), ''),
			L.resolveDefault(fs.read_direct('/etc/secbox/secbox.feeds'), ''),
			L.resolveDefault(fs.read_direct('/etc/secbox/secbox.countries'), ''),
			uci.load('secbox').catch(() => 0)
		]);
	},

	render: function (result) {
		const banner = secboxCommon.createPageBanner('margin: 10px 0 0 0;');
		if (!result[3] || result[3].length === 0) {
			banner.flash('err', _('No SecBox config found!'));
			return E('div', { 'class': 'cbi-map secbox-view' }, [
				E('h2', { 'name': 'content' }, [_('SecBox Settings')]),
				banner.el
			]);
		}
		const isEnabled = uci.get('secbox', 'global', 'ban_enabled') === '1';
		const isAllowOnly = uci.get('secbox', 'global', 'ban_allowlistonly') === '1';
		const v4On = uci.get('secbox', 'global', 'ban_protov4') === '1';
		const v6On = uci.get('secbox', 'global', 'ban_protov6') === '1';
		if (!isEnabled) {
			banner.setDefault('muted', _('SecBox protection is currently disabled. You can adjust settings below and enable protection in Overview or Basic Protection.'));
		} else if (!v4On && !v6On) {
			banner.setDefault('warn', _('Warning: both IPv4 and IPv6 protection are unchecked. Enable at least one protocol below and click Save & Apply.'));
		} else {
			banner.setDefault('ok', _('Configuration loaded (%s) — edit any option across tabs and click Save & Apply at the bottom to apply.').format(
				isAllowOnly ? _('Allowlist-Only Mode') : _('Standard Block Mode')
			));
		}

		let m, s, o;
		let parseErr = '';
		const mapDescr = _('Manage core protection rules, threat feeds, and advanced firewall parameters.');
		m = new form.Map('secbox', _('SecBox Settings'), mapDescr);

		s = m.section(form.NamedSection, 'global', 'secbox');
		s.addremove = false;
		s.tab('general', _('Basic Protection'));
		s.tab('feeds', _('Feeds & GeoIP'));
		s.tab('alerts', _('Alerts & Logs'));
		s.tab('advanced', _('Advanced Settings'));

		/* =========================================================
		 * TAB 1: Basic Protection (Intuitive everyday settings)
		 * ========================================================= */
		addGroupHeader(s, 'general', '_grp_core', _('Core Switch & Mode'),
			_('Enable protection and choose whether to block known threats or allow only trusted targets.'));

		o = s.taboption('general', form.Flag, 'ban_enabled', _('Enable SecBox Protection'),
			_('Master switch for the SecBox firewall daemon.'));
		o.rmempty = false;

		o = s.taboption('general', form.Flag, 'ban_allowlistonly', _('Allowlist-Only Mode'),
			_('Strict mode: block all external traffic except entries in your Allowlist.'));
		o.rmempty = false;

		o = s.taboption('general', form.Flag, 'ban_monitorallowed', _('Monitor Allowed Traffic'),
			_('Log and count matched allowlist traffic while in Allowlist-Only mode.'));
		o.depends('ban_allowlistonly', '1');
		o.rmempty = false;

		o = s.taboption('general', form.Flag, 'ban_protov4', _('IPv4 Protection'),
			_('Protect IPv4 WAN traffic.'));
		o.default = '1';
		o.rmempty = false;

		o = s.taboption('general', form.Flag, 'ban_protov6', _('IPv6 Protection'),
			_('Protect IPv6 WAN traffic.'));
		o.default = '1';
		o.rmempty = false;

		addGroupHeader(s, 'general', '_grp_net', _('Network Interfaces'),
			_('Automatically detect WAN interfaces for protection.'));

		o = s.taboption('general', form.Flag, 'ban_autodetect', _('Auto-Detect WAN Interfaces'),
			_('Recommended. Automatically detect WAN devices and IPv4/IPv6 interfaces.'));
		o.rmempty = false;

		o = s.taboption('general', widgets.DeviceSelect, 'ban_dev', _('Manual WAN Devices'),
			_('Select WAN network device(s) manually when Auto-Detect is off.'));
		o.depends('ban_autodetect', '0');
		o.multiple = true;
		o.nocreate = true;
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('general', widgets.NetworkSelect, 'ban_ifv4', _('Manual IPv4 Interfaces'),
			_('Select logical IPv4 WAN interface(s) when Auto-Detect is off.'));
		o.depends('ban_autodetect', '0');
		o.multiple = true;
		o.nocreate = true;
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('general', widgets.NetworkSelect, 'ban_ifv6', _('Manual IPv6 Interfaces'),
			_('Select logical IPv6 WAN interface(s) when Auto-Detect is off.'));
		o.depends('ban_autodetect', '0');
		o.multiple = true;
		o.nocreate = true;
		o.optional = true;
		o.rmempty = true;

		addGroupHeader(s, 'general', '_grp_autoban', _('Auto-Ban & Statistics'),
			_('Automatically block brute-force attackers in RAM with zero flash wear, and track hit statistics.'));

		o = s.taboption('general', form.ListValue, 'ban_logcount', _('Brute-Force Threshold'),
			_('Failed login attempts from the same IP before temporary auto-ban.'));
		o.value('1', _('1 attempt (Strict)'));
		o.value('3', _('3 attempts'));
		o.value('5', _('5 attempts'));
		o.value('8', _('8 attempts (Recommended)'));
		o.value('10', _('10 attempts'));
		o.default = '8';
		o.create = true;
		o.datatype = 'uinteger';
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('general', form.ListValue, 'ban_logwindow', _('Detection Time Window'),
			_('Time window for counting failed attempts per IP.'));
		o.value('60', _('1 minute'));
		o.value('300', _('5 minutes (Recommended)'));
		o.value('600', _('10 minutes'));
		o.value('1800', _('30 minutes'));
		o.value('3600', _('1 hour'));
		o.default = '300';
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('general', form.ListValue, 'ban_nftexpiry', _('Auto-Ban Duration'),
			_('How long auto-banned IPs remain blocked in RAM before expiring automatically.'));
		o.value('1h', _('1 hour'));
		o.value('6h', _('6 hours'));
		o.value('1d', _('1 day'));
		o.value('48h', _('48 hours (Recommended)'));
		o.value('7d', _('7 days'));
		o.value('365d', _('1 year'));
		o.default = '48h';
		o.create = true;
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('general', form.Flag, 'ban_nftcount', _('Enable Hit Counters'),
			_('Count blocked packets per rule for the Block Statistics page and GeoIP Map.'));
		o.rmempty = false;

		o = s.taboption('general', form.Flag, 'ban_map', _('Enable Blocklist GeoIP Tags'),
			_('Show country and city tags for blocked IPs and auto-banned attackers in the Blocklist page.'));
		o.default = '1';
		o.rmempty = false;

		/* =========================================================
		 * TAB 2: Feeds & GeoIP
		 * ========================================================= */
		addGroupHeader(s, 'feeds', '_grp_feeds_src', _('Threat Feeds & GeoIP'),
			_('Select external threat feeds, countries, or ASNs to block. Changes require a service reload.'));

		let feeds = null;
		if (result[0] && result[0].trim() !== '') {
			try { feeds = JSON.parse(result[0]); }
			catch (e) { parseErr = _('Unable to parse the custom feed file!'); }
		}
		if (!feeds && result[1] && result[1].trim() !== '') {
			try { feeds = JSON.parse(result[1]); }
			catch (e) { parseErr = _('Unable to parse the default feed file!'); }
		}

		if (feeds && Object.keys(feeds).length) {
			o = s.taboption('feeds', form.MultiValue, 'ban_feed', _('Blocklist Feeds'),
				_('Select external threat blocklists to enforce against malicious IPs.'));
			for (let feed of Object.keys(feeds)) {
				let chain = feeds[feed].chain?.trim() || 'in';
				let descr = feeds[feed].descr?.trim() || '-';
				o.value(feed.trim(), feed.trim() + ' (' + chain + ', ' + descr + ')');
			}
			o.placeholder = _('-- none --');
			o.optional = true;
			o.rmempty = true;
		}

		let countries = [];
		if (result[2] && result[2].trim() !== '') {
			countries = result[2].trim().split('\n');
			if (countries.length) {
				o = s.taboption('feeds', form.MultiValue, 'ban_country', _('Blocked Countries') + ' (<abbr title="Regional Internet Registries">RIR</abbr>)',
					_('Block entire IP allocations assigned to selected countries or regions.'));
				for (let line of countries) {
					let parts = line.split('\t');
					if (parts.length >= 2) {
						o.value(parts[0].trim(), parts[1].trim());
					}
				}
				o.placeholder = _('-- none --');
				o.optional = true;
				o.rmempty = true;
			}
		}

		o = s.taboption('feeds', form.MultiValue, 'ban_region', _('Blocked Regions (RIR)'),
			_('Block IP allocations by Regional Internet Registry.'));
		o.value('AFRINIC', _('AFRINIC - Africa'));
		o.value('APNIC', _('APNIC - Asia-Pacific'));
		o.value('ARIN', _('ARIN - North America'));
		o.value('LACNIC', _('LACNIC - Latin America & Caribbean'));
		o.value('RIPE', _('RIPE - Europe, Middle East & Central Asia'));
		o.placeholder = _('-- none --');
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('feeds', form.Flag, 'ban_countrysplit', _('Split Country Sets'),
			_('Store each selected country in its own nftables Set for per-country statistics.'));
		o.rmempty = false;

		o = s.taboption('feeds', form.DynamicList, 'ban_asn', _('Blocked ASNs'),
			_('Block IP ranges belonging to specific Autonomous System Numbers (e.g. 15169).'));
		o.datatype = 'uinteger';
		o.placeholder = '15169';
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('feeds', form.Flag, 'ban_asnsplit', _('Split ASN Sets'),
			_('Store each selected ASN in its own nftables Set.'));
		o.rmempty = false;

		o = s.taboption('feeds', form.DynamicList, 'ban_allowurl', _('Remote Allowlist URLs'),
			_('External URLs containing trusted IPs or domains to always allow.'));
		o.placeholder = 'https://example.com/allowlist.txt';
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('feeds', form.ListValue, 'ban_feed_interval', _('Feed Auto-Refresh Interval'),
			_('How often SecBox re-downloads selected threat feeds, GeoIP countries, and ASNs into RAM.'));
		o.value('0', _('Disabled'));
		o.value('3600', _('Every 1 hour'));
		o.value('21600', _('Every 6 hours'));
		o.value('43200', _('Every 12 hours'));
		o.value('86400', _('Every 24 hours'));
		o.default = '21600';
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('feeds', form.Value, 'ban_authkey', _('Feed Auth Key'),
			_('Optional API key replacing {authkey} in ThreatFox or URLhaus feed URLs.'));
		o.password = true;
		o.optional = true;
		o.rmempty = true;

		addGroupHeader(s, 'feeds', '_grp_learn', _('Automatic Allow/Block Behavior'),
			_('Control how SecBox automatically handles local uplinks and suspicious IPs.'));

		o = s.taboption('feeds', form.Flag, 'ban_autoallowlist', _('Auto-Allow Local Domains & Uplinks'),
			_('Automatically trust resolved allowlist domains and local WAN uplink IPs in RAM.'));
		o.rmempty = false;

		o = s.taboption('feeds', form.ListValue, 'ban_autoallowuplink', _('Uplink Auto-Allow Scope'),
			_('Limit which uplink addresses are automatically trusted.'));
		o.depends('ban_autoallowlist', '1');
		o.value('disable', _('Disabled'));
		o.value('subnet', _('Entire Subnet'));
		o.value('ip', _('Single IP Only'));
		o.default = 'subnet';
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('feeds', form.Flag, 'ban_autoblocklist', _('Auto-Block Suspicious IPs'),
			_('Automatically block resolved blocklist domains and repeated attackers in RAM.'));
		o.rmempty = false;

		o = s.taboption('feeds', form.Flag, 'ban_autoblocksubnet', _('Auto-Block Entire Subnet (RDAP)'),
			_('Query RDAP and block the entire subnet of a suspicious IP.'));
		o.depends('ban_autoblocklist', '1');
		o.rmempty = false;

		/* =========================================================
		 * TAB 3: Alerts & Logs
		 * ========================================================= */
		addGroupHeader(s, 'alerts', '_grp_log_events', _('Firewall Event Logging'),
			_('Choose which firewall chains record blocked or suspicious packets to system logs.'));

		o = s.taboption('alerts', form.Flag, 'ban_logprerouting', _('Log Prerouting Events'),
			_('Log suspicious packets in the Prerouting chain.'));
		o.rmempty = false;

		o = s.taboption('alerts', form.Flag, 'ban_loginbound', _('Log Inbound Blocks'),
			_('Log blocked incoming packets on WAN-Input and WAN-Forward.'));
		o.rmempty = false;

		o = s.taboption('alerts', form.Flag, 'ban_logoutbound', _('Log Outbound Blocks'),
			_('Log blocked outgoing packets from LAN devices.'));
		o.rmempty = false;

		o = s.taboption('alerts', form.ListValue, 'ban_loglimit', _('Log Monitor Depth'),
			_('Number of recent log lines inspected for brute-force detection (0 to disable).'));
		o.value('0', _('0 (Disabled)'));
		o.value('50');
		o.value('100');
		o.value('250');
		o.value('500');
		o.default = '100';
		o.create = true;
		o.datatype = 'uinteger';
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('alerts', form.DynamicList, 'ban_logterm', _('Watched Log Patterns'),
			_('Regular expressions matched against system logs to detect failed logins.'));
		o.default = [
			'luci: failed login',
			'Bad password attempt for',
			'Login attempt for nonexistent user',
			'Exit before auth from',
			'nginx.*password mismatch',
			'Failed password for',
			'error: maximum authentication attempts exceeded',
			'sshd.*Connection closed by.*\\[preauth\\]'
		];
		o.optional = true;
		o.rmempty = true;

		addGroupHeader(s, 'alerts', '_grp_email', _('E-Mail Notifications'),
			_('Send summary reports via msmtp when SecBox reloads or updates.'));

		o = s.taboption('alerts', form.Flag, 'ban_mailnotification', _('Enable E-Mail Notification'),
			_('Requires msmtp to be configured on the router.'));
		o.rmempty = false;

		o = s.taboption('alerts', form.Value, 'ban_mailreceiver', _('Recipient Address'),
			_('Destination e-mail address for SecBox reports.'));
		o.depends('ban_mailnotification', '1');
		o.placeholder = 'admin@example.com';
		o.rmempty = true;

		o = s.taboption('alerts', form.Value, 'ban_mailsender', _('Sender Address'),
			_('From address for notification e-mails.'));
		o.depends('ban_mailnotification', '1');
		o.placeholder = 'secbox@router.local';
		o.rmempty = true;

		o = s.taboption('alerts', form.Value, 'ban_mailtopic', _('E-Mail Subject'),
			_('Custom subject line for SecBox notification e-mails.'));
		o.depends('ban_mailnotification', '1');
		o.placeholder = 'SecBox status report';
		o.rmempty = true;

		o = s.taboption('alerts', form.Value, 'ban_mailprofile', _('msmtp Profile'),
			_('Account profile name configured in /etc/msmtprc.'));
		o.depends('ban_mailnotification', '1');
		o.placeholder = 'ban_notify';
		o.rmempty = true;

		/* =========================================================
		 * TAB 4: Advanced Settings (All low-level/expert knobs)
		 * ========================================================= */
		o = s.taboption('advanced', form.DummyValue, '_adv_warn');
		o.rawhtml = true;
		o.default = '<div class="secbox-note" style="margin-bottom:4px;">' + _('Expert parameters for DNS, download behavior, nftables internals, and resource limits. Default values work well for most routers.') + '</div>';

		/* --- 4.1 DNS & Download --- */
		addGroupHeader(s, 'advanced', '_grp_adv_dns', _('DNS & Download Engine'));

		o = s.taboption('advanced', form.ListValue, 'ban_ddns_interval', _('DDNS Refresh Interval'),
			_('How often SecBox re-resolves dynamic domains in allowlist/blocklist without writing to flash.'));
		o.value('0', _('Disabled'));
		o.value('60', _('Every 1 minute'));
		o.value('300', _('Every 5 minutes'));
		o.value('600', _('Every 10 minutes (Recommended)'));
		o.value('900', _('Every 15 minutes'));
		o.value('3600', _('Every 1 hour'));
		o.default = '600';
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('advanced', form.Value, 'ban_resolver', _('Custom DNS Resolver'),
			_('Optional DNS server IP for dynamic domain lookups (e.g. 1.1.1.1 or 223.5.5.5).'));
		o.placeholder = '223.5.5.5';
		o.datatype = 'ipaddr';
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('advanced', form.ListValue, 'ban_fetchcmd', _('Download Utility'),
			_('CLI tool used to fetch external threat feeds.'));
		o.value('uclient-fetch');
		o.value('wget');
		o.value('curl');
		o.value('aria2c');
		o.default = 'curl';
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('advanced', form.Value, 'ban_fetchparm', _('Download Parameters'),
			_('Override download flags; output flag (-o / -O) must be last.'));
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('advanced', form.ListValue, 'ban_fetchretry', _('Download Retries'),
			_('Retry count on feed download failure (not supported by uclient-fetch).'));
		o.value('1'); o.value('3'); o.value('5'); o.value('10'); o.value('20');
		o.default = '5';
		o.create = true;
		o.datatype = 'range(1,20)';
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('advanced', form.Flag, 'ban_fetchinsecure', _('Skip SSL Verification'),
			_('Disable SSL certificate checks during feed downloads.'));
		o.rmempty = false;

		o = s.taboption('advanced', widgets.NetworkSelect, 'ban_trigger', _('Startup Trigger Interface'),
			_('Network interfaces whose up event triggers SecBox startup.'));
		o.multiple = true;
		o.nocreate = true;
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('advanced', form.Value, 'ban_triggerdelay', _('Trigger Delay (s)'),
			_('Extra delay in seconds before SecBox starts processing.'));
		o.placeholder = '10';
		o.datatype = 'range(1,300)';
		o.rmempty = true;

		/* --- 4.2 Cache & Set Splitting --- */
		addGroupHeader(s, 'advanced', '_grp_adv_perf', _('Memory Cache & Set Optimization'));

		o = s.taboption('advanced', form.ListValue, 'ban_splitsize', _('Set Split Size'),
			_('Batch size when loading large external IP sets into nftables.'));
		o.value('0', _('Disabled'));
		o.value('512'); o.value('1024'); o.value('2048');
		o.default = '0';
		o.create = true;
		o.datatype = 'uinteger';
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('advanced', form.Flag, 'ban_deduplicate', _('Deduplicate IPs'),
			_('Remove duplicate IP entries across active sets.'));
		o.rmempty = false;

		o = s.taboption('advanced', form.Value, 'ban_basedir', _('Base Cache Directory'),
			_('RAM directory for feed cache (/tmp, /var, or /mnt).'));
		o.placeholder = '/tmp';
		o.rmempty = true;
		o.validate = function (section_id, value) {
			if (!value || !value.trim()) return true;
			const v = value.trim();
			if (/^\/(tmp|var|mnt)(\/[a-zA-Z0-9._-]+)*$/.test(v) && v.indexOf('..') < 0) return true;
			return _('Path must be under /tmp, /var, or /mnt.');
		};

		/* --- 4.3 nftables Table/Chain Internals --- */
		addGroupHeader(s, 'advanced', '_grp_adv_nft', _('nftables Table, Chain & DoS Safeguards'));

		o = s.taboption('advanced', form.ListValue, 'ban_nftpriority', _('Chain Priority'),
			_('nftables hook priority (lower values execute earlier).'));
		o.value('10'); o.value('0'); o.value('-100'); o.value('-150');
		o.default = '-100';
		o.create = true;
		o.datatype = 'integer';
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('advanced', form.ListValue, 'ban_nftpolicy', _('Set Optimization Policy'),
			_('"memory" minimizes RAM usage for large IP lists; "performance" uses extra RAM for faster matching.'));
		o.value('memory', _('memory'));
		o.value('performance', _('performance'));
		o.default = 'memory';
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('advanced', form.ListValue, 'ban_nftretry', _('Set Load Retries'),
			_('Number of retries when applying rules to nftables temporarily fails.'));
		o.value('1'); o.value('3'); o.value('5');
		o.default = '3';
		o.create = true;
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('advanced', form.ListValue, 'ban_blockpolicy', _('Inbound Block Action'),
			_('"drop" silently discards blocked traffic (recommended); "reject" sends an error reply back.'));
		o.value('drop', _('drop (Silent)'));
		o.value('reject', _('reject (Active)'));
		o.default = 'drop';
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('advanced', form.Value, 'ban_allowflag', _('Always Allow Protocol/Ports'),
			_('Bypass blocking for specific protocol and ports on WAN (e.g. tcp 80 443).'));
		o.placeholder = 'tcp 80 443-445';
		o.rmempty = true;
		o.validate = function (section_id, value) {
			if (!value || !value.trim()) return true;
			const tokens = value.trim().split(/\s+/);
			for (let i = 0; i < tokens.length; i++) {
				const t = tokens[i].toLowerCase();
				if (t === 'tcp' || t === 'udp') continue;
				const pm = t.match(/^([0-9]+)(?:-([0-9]+))?$/);
				if (!pm) return _('Flag not supported');
				const p1 = parseInt(pm[1], 10);
				const p2 = pm[2] ? parseInt(pm[2], 10) : p1;
				if (p1 < 1 || p1 > 65535 || p2 < 1 || p2 > 65535 || p1 > p2)
					return _('Flag not supported');
			}
			return true;
		};

		o = s.taboption('advanced', widgets.DeviceSelect, 'ban_vlanallow', _('Allow VLAN Forwards'),
			_('Exempt specific VLAN or bridge interfaces from SecBox forwarding blocks.'));
		o.multiple = true; o.nocreate = true; o.optional = true; o.rmempty = true;

		o = s.taboption('advanced', widgets.DeviceSelect, 'ban_vlanblock', _('Block VLAN Forwards'),
			_('Enforce SecBox blocking rules on traffic forwarded through these VLAN interfaces.'));
		o.multiple = true; o.nocreate = true; o.optional = true; o.rmempty = true;

		o = s.taboption('advanced', form.Flag, 'ban_bcp38', _('Enable BCP38 Spoof Protection'),
			_('Drop packets with spoofed or martian source addresses.'));
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('advanced', form.ListValue, 'ban_icmplimit', _('ICMP DoS Threshold (pps)'),
			_('Maximum allowed Ping probes per second from WAN; excess is dropped (0 disables).'));
		o.value('0', _('0 (Disabled)')); o.value('25'); o.value('50'); o.value('100'); o.value('250'); o.value('500'); o.value('1000');
		o.default = '25'; o.create = true; o.optional = true; o.rmempty = true;

		o = s.taboption('advanced', form.ListValue, 'ban_synlimit', _('SYN Flood Threshold (pps)'),
			_('Maximum new TCP connection requests per second from WAN; excess is dropped (0 disables).'));
		o.value('0', _('0 (Disabled)')); o.value('10'); o.value('50'); o.value('100'); o.value('250'); o.value('500'); o.value('1000');
		o.default = '10'; o.create = true; o.optional = true; o.rmempty = true;

		o = s.taboption('advanced', form.ListValue, 'ban_udplimit', _('UDP Flood Threshold (pps)'),
			_('Maximum inbound UDP packets per second from WAN; excess is dropped (0 disables).'));
		o.value('0', _('0 (Disabled)')); o.value('100'); o.value('250'); o.value('500'); o.value('1000'); o.value('2500'); o.value('5000');
		o.default = '100'; o.create = true; o.optional = true; o.rmempty = true;

		if (feeds && Object.keys(feeds).length) {
			const feedKeys = Object.keys(feeds);
			const addFeedOverride = (key, title, desc) => {
				let opt = s.taboption('advanced', form.MultiValue, key, title, desc);
				opt.value('allowlist', _('local allowlist'));
				opt.value('blocklist', _('local blocklist'));
				feedKeys.forEach(f => opt.value(f.trim()));
				opt.placeholder = _('-- default --');
				opt.optional = true;
				opt.rmempty = true;
			};
			addFeedOverride('ban_feedin', _('Force Inbound-Only Feeds'),
				_('Force selected feeds or lists to filter incoming WAN traffic only.'));
			addFeedOverride('ban_feedout', _('Force Outbound-Only Feeds'),
				_('Force selected feeds or lists to filter outgoing LAN-to-WAN traffic only.'));
			addFeedOverride('ban_feedinout', _('Force Bidirectional Feeds'),
				_('Force selected feeds or lists to filter both incoming and outgoing traffic.'));
			addFeedOverride('ban_feedreset', _('Reset Feed Port/Proto Filters'),
				_('Ignore default port limits on selected feeds and block all ports instead.'));
			addFeedOverride('ban_feedcomplete', _('Skip Deduplication for Feeds'),
				_('Keep selected feeds separate without removing duplicate IPs across sets.'));
		}

		/* --- 4.4 Debug & Remote Logging --- */
		addGroupHeader(s, 'advanced', '_grp_adv_dbg', _('Debug & Remote Logging'));

		o = s.taboption('advanced', form.Flag, 'ban_debug', _('Verbose Debug Logging'),
			_('Emit detailed diagnostic messages to system log.'));
		o.rmempty = false;

		o = s.taboption('advanced', form.ListValue, 'ban_nftloglevel', _('NFT Log Level'),
			_('Severity level label recorded in system logs for SecBox firewall drops.'));
		['emerg', 'alert', 'crit', 'err', 'warn', 'notice', 'info', 'debug'].forEach(lv => o.value(lv, _(lv)));
		o.default = 'warn';
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('advanced', form.Value, 'ban_logreadfile', _('Custom Logfile Path'),
			_('Read logs from a custom file instead of logread.'));
		o.placeholder = '/var/log/messages';
		o.rmempty = true;

		o = s.taboption('advanced', form.ListValue, 'ban_logratelimit', _('NFT Log Rate Limit (/s)'),
			_('Maximum number of firewall block logs written per second (0 disables).'));
		o.value('0', _('0 (Disabled)')); o.value('5'); o.value('10'); o.value('25'); o.value('50'); o.value('100');
		o.default = '10'; o.create = true; o.datatype = 'uinteger'; o.optional = true; o.rmempty = true;

		o = s.taboption('advanced', form.ListValue, 'ban_logburstlimit', _('NFT Log Burst Limit'),
			_('Maximum burst of consecutive firewall log entries allowed before rate-limiting applies.'));
		o.value('1'); o.value('5'); o.value('10'); o.value('25'); o.value('50');
		o.default = '5'; o.create = true; o.datatype = 'uinteger'; o.optional = true; o.rmempty = true;

		return m.render().then(function (node) {
			node.classList.add('secbox-view', 'secbox-view-split', 'secbox-settings-cards');
			const titleEl = node.querySelector(':scope > h2');
			const descrEl = node.querySelector(':scope > .cbi-map-descr');
			const headerPanel = E('div', { 'class': 'secbox-panel' });
			if (titleEl) headerPanel.appendChild(titleEl);
			if (descrEl) {
				descrEl.style.marginBottom = '0';
				headerPanel.appendChild(descrEl);
			}
			headerPanel.appendChild(banner.el);
			node.insertBefore(headerPanel, node.firstChild);
			if (parseErr) banner.flash('err', parseErr);

			node.querySelectorAll('.cbi-section').forEach(function (sec) {
				sec.classList.add('secbox-panel');
			});

			node.querySelectorAll('.cbi-value-description img, .cbi-value-description svg, .cbi-tooltip-icon').forEach(function (ic) {
				ic.remove();
			});

			node.querySelectorAll('div[data-tab]').forEach(function (pane) {
				let children = Array.from(pane.children);
				let currentCard = null;
				let currentBody = null;
				let looseNodes = [];

				function flushLoose() {
					if (!looseNodes.length) return;
					let card = E('div', { 'class': 'secbox-settings-card' });
					let body = E('div', { 'class': 'secbox-settings-card-body' });
					looseNodes.forEach(n => body.appendChild(n));
					card.appendChild(body);
					pane.appendChild(card);
					looseNodes = [];
				}

				children.forEach(function (el) {
					let grp = el.querySelector('.secbox-adv-group');
					if (grp) {
						flushLoose();
						let titleEl = grp.querySelector('.secbox-adv-group-title');
						let descEl = grp.querySelector('.secbox-adv-group-desc');
						currentCard = E('div', { 'class': 'secbox-settings-card' });
						let head = E('div', { 'class': 'secbox-settings-card-head' }, [
							E('div', { 'class': 'secbox-settings-card-title' }, [titleEl ? titleEl.textContent : '']),
							descEl ? E('div', { 'class': 'secbox-settings-card-desc' }, [descEl.textContent]) : ''
						]);
						currentBody = E('div', { 'class': 'secbox-settings-card-body' });
						currentCard.appendChild(head);
						currentCard.appendChild(currentBody);
						pane.appendChild(currentCard);
						el.remove();
					} else if (el.classList.contains('cbi-value') && el.querySelector('.secbox-note')) {
						let note = el.querySelector('.secbox-note');
						note.style.cssText = 'margin: 0 !important; width: 100%; box-sizing: border-box;';
						pane.appendChild(note);
						el.remove();
					} else if (currentBody) {
						let descEl = el.querySelector('.cbi-value-description');
						if (descEl && descEl.parentNode !== el) {
							el.appendChild(descEl);
						}
						currentBody.appendChild(el);
					} else {
						looseNodes.push(el);
					}
				});
				flushLoose();
			});

			node.appendChild(E('div', { 'class': 'cbi-page-actions' }, [
				E('button', {
					'class': 'btn cbi-button cbi-button-apply',
					'click': ui.createHandlerFn(this, function () {
						return m.save()
							.then(L.bind(ui.changes.apply, ui.changes));
					})
				}, [_('Save & Apply')])
			]));
			return node;
		}.bind(this));
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
