/**
 * luci-app-quickactions (OpenWrt LuCI 25.12 Edition)
 * Integrated Setup Wizard (from luci-app-wizard) + All-in-One Quick Actions Dashboard.
 *
 * Licensed under the GNU General Public License v3.0 or later.
 */

'use strict';
'require baseclass';
'require view';
'require ui';
'require uci';
'require rpc';
'require form';
'require fs';
'require poll';
'require dom';
'require uqr';
'require tools.widgets as widgets';

// Guard LuCI 25.12 dom.data() against detached data-idref nodes during sub-map re-renders
(function patchDOMData() {
	try {
		if (!dom || dom._qaDataPatched) return;
		var orig = dom.data;
		dom.data = function(node, key, val) {
			if (node && typeof node.getAttribute === 'function') {
				var id = node.getAttribute('data-idref');
				if (id != null && this.registry && !this.registry[id])
					this.registry[id] = {};
			}
			return orig.apply(this, arguments);
		};
		dom._qaDataPatched = true;
	} catch (e) {}
})();

// ============================================================================
// Shared Helpers (Canonical implementations from luci-app-wizard)
// ============================================================================

function toArray(val) {
	if (Array.isArray(val)) return val.filter(Boolean);
	return typeof val === 'string' ? val.trim().split(/\s+/).filter(Boolean) : [];
}

function getFirstIp(val, defaultVal) {
	if (Array.isArray(val)) val = val[0];
	if (typeof val === 'string' && val.trim()) return val.split('/')[0].trim();
	return defaultVal || '';
}

function isEqual(a, b) {
	if (Array.isArray(a) || Array.isArray(b)) {
		var arrA = toArray(a).slice().sort();
		var arrB = toArray(b).slice().sort();
		return arrA.length === arrB.length && arrA.every(function(v, i) { return v === arrB[i]; });
	}
	return String(a == null ? '' : a) === String(b == null ? '' : b);
}

function has(arr, item) {
	return Array.isArray(arr) && arr.indexOf(item) !== -1;
}

function safeUnset(conf, sid, opt) {
	try {
		if (uci.get(conf, sid, opt) != null) {
			uci.unset(conf, sid, opt);
			return true;
		}
	} catch (e) {}
	return false;
}

function getRadioBand(devName) {
	if (!devName) return '2.4G';
	var b = uci.get('wireless', devName, 'band');
	if (b === '6g') return '6G';
	if (b === '5g') return '5G';
	if (b === '2g') return '2.4G';

	var ch = parseInt(uci.get('wireless', devName, 'channel'), 10);
	if (!isNaN(ch)) {
		if (ch >= 1 && ch <= 14) return '2.4G';
		if (ch >= 32 && ch <= 196) return '5G';
		if (ch > 196) return '6G';
	}

	var hw = (uci.get('wireless', devName, 'hwmode') || '').toLowerCase();
	if (hw.indexOf('a') !== -1 && hw.indexOf('ax') === -1) return '5G';
	if (hw.indexOf('b') !== -1 || hw.indexOf('g') !== -1) return '2.4G';

	var ht = (uci.get('wireless', devName, 'htmode') || '').toUpperCase();
	if (/^(HE160|HE80|EHT|VHT)/.test(ht)) return '5G';

	var dl = devName.toLowerCase();
	if (dl.indexOf('6g') !== -1) return '6G';
	if (dl.indexOf('5g') !== -1) return '5G';
	return '2.4G';
}

function notifyToast(title, body, style, timeoutMs) {
	var node = (typeof body === 'string') ? E('p', {}, body) : body;
	if (timeoutMs && typeof ui.addTimeLimitedNotification === 'function')
		return ui.addTimeLimitedNotification(title, node, timeoutMs, style || 'info');
	return ui.addNotification(title, node, style || 'info');
}

function buildLuciUrl(rawPath) {
	var clean = String(rawPath || '').trim().replace(/^\/+|\/+$/g, '').replace(/^cgi-bin\/luci\/?/i, '');
	if (!clean) return L.url();
	return L.url.apply(L, clean.split('/'));
}

function normalizeLandingPath(val) {
	var p = String(val || '').trim()
		.replace(/[?#].*$/, '')
		.replace(/^.*?\/?cgi-bin\/luci(?:\/?;stok=[^/]+)?|^https?:\/\/[^/]+/i, '')
		.replace(/\/+/g, '/').replace(/^\/|\/$/g, '')
		.replace(/^admin(?:\/|$)/i, '');
	return (p.toLowerCase() === 'auto') ? '' : p;
}

function ensureScopedStyles() {
	if (document.getElementById('qa-scoped-styles')) return;
	var style = document.createElement('style');
	style.id = 'qa-scoped-styles';
	style.textContent = [
		':root {',
		'  --qa-surface: rgba(127, 127, 127, 0.04);',
		'  --qa-surface-alt: rgba(30, 144, 255, 0.07);',
		'  --qa-border: rgba(127, 127, 127, 0.16);',
		'  --qa-border-accent: rgba(30, 144, 255, 0.28);',
		'  --qa-muted: #6b7280;',
		'  --qa-accent: #1e90ff;',
		'  --gw-badge-on-bg: #28a745;',
		'  --gw-badge-off-bg: #6c757d;',
		'  --gw-badge-text: #ffffff;',
		'}',
		':root[data-darkmode="true"] {',
		'  --qa-surface: rgba(255, 255, 255, 0.04);',
		'  --qa-surface-alt: rgba(30, 144, 255, 0.12);',
		'  --qa-border: rgba(255, 255, 255, 0.12);',
		'  --qa-border-accent: rgba(59, 130, 246, 0.35);',
		'  --qa-muted: #9ca3af;',
		'  --gw-badge-on-bg: rgba(46, 204, 113, 0.32);',
		'  --gw-badge-off-bg: rgba(255, 255, 255, 0.14);',
		'  --gw-badge-text: #f3f4f6;',
		'}',
		'.qa-root .qa-tabbar {',
		'  display: flex; gap: 2px; flex-wrap: wrap;',
		'  border-bottom: 2px solid var(--qa-border); margin: 0 0 18px 0;',
		'}',
		'.qa-root .qa-tab {',
		'  padding: 10px 18px; cursor: pointer; user-select: none;',
		'  border-bottom: 3px solid transparent; margin-bottom: -2px; border-radius: 6px 6px 0 0;',
		'  color: var(--qa-muted); font-weight: 600; font-size: 0.95em;',
		'  transition: color .15s ease, background-color .15s ease, border-color .15s ease;',
		'}',
		'.qa-root .qa-tab:hover { color: var(--qa-accent); background: var(--qa-surface); }',
		'.qa-root .qa-tab.is-active {',
		'  border-bottom-color: var(--qa-accent); color: var(--qa-accent); background: var(--qa-surface-alt); font-weight: 700;',
		'}',
		'.qa-root .qa-subbar {',
		'  display: inline-flex; flex-wrap: wrap; gap: 6px; padding: 5px;',
		'  background: var(--qa-surface); border: 1px solid var(--qa-border);',
		'  border-radius: 9px; margin: 0 0 16px 0;',
		'}',
		'.qa-root .qa-pill {',
		'  padding: 6px 15px; border-radius: 6px; cursor: pointer; user-select: none;',
		'  font-size: 0.9em; font-weight: 600; color: var(--qa-muted);',
		'  transition: color .15s ease, background-color .15s ease, box-shadow .15s ease;',
		'}',
		'.qa-root .qa-pill:hover { color: var(--qa-accent); }',
		'.qa-root .qa-pill.is-active {',
		'  background: var(--qa-accent); color: #ffffff; box-shadow: 0 2px 6px rgba(30, 144, 255, 0.28);',
		'}',
		'.qa-root .qa-chipbar {',
		'  display: flex; flex-wrap: wrap; gap: 6px; margin: 0 0 14px 0;',
		'  padding-bottom: 10px; border-bottom: 1px dashed var(--qa-border);',
		'}',
		'.qa-root .qa-chip {',
		'  padding: 4px 12px; border-radius: 999px; cursor: pointer; user-select: none;',
		'  font-size: 0.85em; font-weight: 600; color: var(--qa-muted);',
		'  border: 1px solid var(--qa-border); background: var(--qa-surface);',
		'}',
		'.qa-root .qa-chip:hover { border-color: var(--qa-accent); color: var(--qa-accent); }',
		'.qa-root .qa-chip.is-active {',
		'  border-color: var(--qa-accent); background: var(--qa-surface-alt); color: var(--qa-accent);',
		'}',
		'.qa-root .cbi-map { margin-top: 0; }',
		'.qa-root .cbi-map > h2 { font-size: 1.3rem; margin: 4px 0 6px 0; }',
		'.qa-root .qa-card {',
		'  background: var(--qa-surface); border: 1px solid var(--qa-border);',
		'  border-radius: 8px; padding: 16px; margin-bottom: 16px;',
		'}',
		'.qa-root .qa-card .cbi-section { margin: 0; padding: 0; border: none; background: transparent; box-shadow: none; }',
		'.qa-root .qa-card .cbi-section > h3 { margin: 0 0 6px 0; font-size: 1.05em; }',
		'.qa-root .qa-danger-banner {',
		'  background: rgba(220, 53, 69, 0.09); border: 1px solid rgba(220, 53, 69, 0.38);',
		'  color: #b91c1c; border-radius: 8px; padding: 12px 16px; margin-bottom: 16px;',
		'  font-size: 0.92em; font-weight: 600; line-height: 1.5;',
		'}',
		':root[data-darkmode="true"] .qa-root .qa-danger-banner {',
		'  background: rgba(239, 68, 68, 0.14); border-color: rgba(239, 68, 68, 0.42); color: #fca5a5;',
		'}',
		'.qa-root .qa-code-editor {',
		'  width: 100%; min-height: 440px; box-sizing: border-box; resize: vertical;',
		'  font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;',
		'  font-size: 13px; line-height: 1.5; tab-size: 4;',
		'  padding: 12px 14px; border-radius: 6px; border: 1px solid var(--qa-border);',
		'  background: var(--qa-surface); color: inherit;',
		'}',
		'.qa-root .qa-code-editor:focus {',
		'  outline: none; border-color: var(--qa-accent); box-shadow: 0 0 0 2px rgba(30, 144, 255, 0.18);',
		'}',
		'.qa-root .qa-stat-grid {',
		'  display: grid; grid-template-columns: repeat(auto-fit, minmax(155px, 1fr)); gap: 10px; margin: 12px 0;',
		'}',
		'.qa-root .qa-stat-box {',
		'  background: var(--qa-surface); border: 1px solid var(--qa-border); border-radius: 7px; padding: 10px 12px;',
		'}',
		'.qa-root .qa-stat-label { font-size: 0.83em; color: var(--qa-muted); margin-bottom: 4px; }',
		'.qa-root .qa-stat-val { font-size: 1.15em; font-weight: 700; line-height: 1.25; }',
		'.qa-root .qa-stat-sub { font-size: 0.78em; color: var(--qa-muted); margin-top: 2px; }',
		'.qa-root .qa-meter {',
		'  height: 12px; width: 100%; border-radius: 999px; overflow: hidden; display: flex;',
		'  background: rgba(127, 127, 127, 0.15); border: 1px solid var(--qa-border);',
		'}',
		'.qa-root .qa-meter-seg { height: 100%; transition: width .3s ease; }',
		'.qa-root .qa-banner {',
		'  background: var(--qa-surface-alt); border: 1px solid var(--qa-border-accent);',
		'  border-radius: 8px; padding: 12px 16px; margin-bottom: 16px; font-size: 0.92em; line-height: 1.5;',
		'}',
		'.qa-root .qa-console {',
		'  background: #14171c; color: #4ade80; padding: 12px 14px; border-radius: 6px;',
		'  font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;',
		'  font-size: 0.86em; line-height: 1.45; white-space: pre-wrap; word-break: break-word;',
		'  max-height: 460px; overflow: auto; margin: 10px 0 0 0; box-sizing: border-box;',
		'}',
		'.qa-root .qa-page-actions {',
		'  margin-top: 18px; padding-top: 14px; border-top: 1px solid var(--qa-border);',
		'  display: flex; gap: 8px; justify-content: flex-end; flex-wrap: wrap;',
		'}',
		'.qa-root .qa-table { width: 100%; border-collapse: collapse; font-size: 0.91em; }',
		'.qa-root .qa-table th {',
		'  text-align: left; padding: 8px 10px; border-bottom: 2px solid var(--qa-border); font-weight: 600;',
		'}',
		'.qa-root .qa-table td { padding: 8px 10px; border-bottom: 1px solid var(--qa-border); vertical-align: middle; }',
		'.gw-badge {',
		'  display: inline-block; padding: 3px 9px; border-radius: 4px;',
		'  color: var(--gw-badge-text); font-size: 12px; font-weight: 600; white-space: nowrap;',
		'}',
		'.gw-badge-on { background: var(--gw-badge-on-bg); }',
		'.gw-badge-off { background: var(--gw-badge-off-bg); }',
		'.btn.qr-code { display: inline-flex; align-items: center; gap: .5em; }',
		'.btn.qr-code svg { display: block; height: 1.4em; width: auto; }',
		'.cw-root .cron-multiselect {',
		'  width: 100%; min-height: 140px; background: var(--qa-surface); color: inherit;',
		'  border: 1px solid var(--qa-border); border-radius: 4px; padding: 4px; font-size: 13px;',
		'}',
		'.cw-root .cron-minute-head  { background: #fdd2d6; color: #263238; font-weight: 700; padding: 7px 10px; border-radius: 7px 7px 0 0; }',
		'.cw-root .cron-hour-head    { background: #cfead1; color: #263238; font-weight: 700; padding: 7px 10px; border-radius: 7px 7px 0 0; }',
		'.cw-root .cron-day-head     { background: #ffd8ad; color: #263238; font-weight: 700; padding: 7px 10px; border-radius: 7px 7px 0 0; }',
		'.cw-root .cron-month-head   { background: #bbdefb; color: #263238; font-weight: 700; padding: 7px 10px; border-radius: 7px 7px 0 0; }',
		'.cw-root .cron-weekday-head { background: #e1bee7; color: #263238; font-weight: 700; padding: 7px 10px; border-radius: 7px 7px 0 0; }',
		':root[data-darkmode="true"] .cw-root .cron-minute-head  { background: #8b4f5a; color: #ffcdd2; }',
		':root[data-darkmode="true"] .cw-root .cron-hour-head    { background: #4f6b52; color: #c8e6c9; }',
		':root[data-darkmode="true"] .cw-root .cron-day-head     { background: #7a5838; color: #ffe0b2; }',
		':root[data-darkmode="true"] .cw-root .cron-month-head   { background: #4a6b8e; color: #bbdefb; }',
		':root[data-darkmode="true"] .cw-root .cron-weekday-head { background: #5a4f71; color: #e1bee7; }',
		'.cw-root .cron-badge {',
		'  display: inline-block; padding: 2px 7px; border-radius: 5px; margin-right: 4px;',
		'  border: 1px solid var(--qa-border); font-weight: 600; font-family: monospace;',
		'}',
		'.cw-root #cw_preview {',
		'  min-height: 38px; padding: 8px 10px; border-radius: 6px;',
		'  border: 1px solid var(--qa-border); font-family: monospace; background: var(--qa-surface);',
		'}'
	].join('\n');
	document.head.appendChild(style);
}

// ============================================================================
// Setup Wizard Module (Canonical implementation from luci-app-wizard)
// ============================================================================

var SetupWizardModule = baseclass.extend({
	initialValues: null,
	originalLanIp: null,
	hasWireless: false,
	hasNginx: false,
	hasQuickstart: false,
	hasRoutergo: false,
	map: null,
	fields: null,
	optMap: null,

	load: function() {
		var pkgs = ['network', 'wireless', 'dhcp', 'uhttpd', 'firewall', 'luci', 'wizard', 'nginx'];
		var tasks = pkgs.map(function(p) {
			return L.resolveDefault(uci.load(p), null);
		});
		tasks.push(L.resolveDefault(fs.stat('/etc/nginx/uci.conf'), null));
		tasks.push(L.resolveDefault(fs.stat('/tmp/run/quickstart/local.sock'), null));
		tasks.push(L.resolveDefault(fs.stat('/tmp/run/routergo/local.sock'), null));

		return Promise.all(tasks).then(function(res) {
			if (!uci.get('wizard', 'default'))
				uci.add('wizard', 'wizard', 'default');

			var wifiSecs = res[1] ? (uci.sections('wireless', 'wifi-device') || []) : [];
			return {
				hasWireless: wifiSecs.length > 0,
				hasNginx: !!res[8],
				hasQuickstart: !!res[9],
				hasRoutergo: !!res[10]
			};
		});
	},

	getSystemConfig: function() {
		var lanGw = getFirstIp(uci.get('network', 'lan', 'gateway'), '');
		var wanSec = uci.get('network', 'wan');
		var isWanDisabled = !wanSec ||
			uci.get('network', 'wan', 'auto') === '0' ||
			uci.get('network', 'wan', 'disabled') === '1' ||
			uci.get('network', 'wan', 'proto') === 'none';

		var isSideRouter = !!lanGw && isWanDisabled;

		var ap = null;
		if (this.hasWireless) {
			var ifaces = uci.sections('wireless', 'wifi-iface') || [];
			for (var i = 0; i < ifaces.length; i++) {
				if (ifaces[i].guest_owner)
					continue;
				if (ifaces[i].mode === 'ap' || !ifaces[i].mode) {
					ap = ifaces[i];
					break;
				}
			}
		}

		var rawSsid = (ap && ap.ssid) || (this.hasWireless ? 'Kwrt' : '');
		var baseSsid = rawSsid.replace(/_(2\.4G|5G|6G)$/i, '').trim();

		var wan6Sec = uci.get('network', 'wan6');
		var ipv6Off = wan6Sec
			? (uci.get('network', 'wan6', 'auto') === '0' || uci.get('network', 'wan6', 'disabled') === '1')
			: (uci.get('dhcp', 'lan', 'ra') === 'disabled' && uci.get('dhcp', 'lan', 'dhcpv6') === 'disabled');

		var wizHttps = uci.get('wizard', 'default', 'https');
		var httpsState = (wizHttps != null && wizHttps !== '')
			? wizHttps
			: (this.hasNginx
				? (uci.get('nginx', '_redirect2ssl') ? '1' : '0')
				: (uci.get('uhttpd', 'main', 'redirect_https') === '1' ? '1' : '0'));

		return {
			wan_proto: isSideRouter ? 'siderouter' : (uci.get('network', 'wan', 'proto') || 'dhcp'),
			wan_pppoe_user: uci.get('network', 'wan', 'username') || '',
			wan_pppoe_pass: uci.get('network', 'wan', 'password') || '',
			lan_ipaddr: getFirstIp(uci.get('network', 'lan', 'ipaddr'), '10.0.0.1'),
			lan_gateway: lanGw,
			lan_dns: toArray(uci.get('network', 'lan', 'dns')),
			dhcp: uci.get('dhcp', 'lan', 'ignore') === '1' ? '0' : '1',
			ipv6: ipv6Off ? '0' : '1',
			https: httpsState === '1' ? '1' : '0',
			persistent_cookies: uci.get('luci', 'main', 'persistent_cookies') || '1',
			landing_page: normalizeLandingPath(uci.get('luci', 'main', 'landing_page')),
			autoupgrade_fm: uci.get('luci', 'main', 'autoupgrade_fm') || '0',
			coremark: uci.get('wizard', 'default', 'coremark') || '0',
			wifi_ssid: baseSsid || (this.hasWireless ? 'Kwrt' : ''),
			wifi_key: (ap && ap.key) || ''
		};
	},

	render: function(data) {
		this.hasWireless = !!(data && data.hasWireless);
		this.hasNginx = !!(data && data.hasNginx);
		this.hasQuickstart = !!(data && data.hasQuickstart);
		this.hasRoutergo = !!(data && data.hasRoutergo);

		var sys = this.getSystemConfig();
		this.initialValues = Object.assign({}, sys);
		this.originalLanIp = sys.lan_ipaddr;

		var m = new form.Map('wizard', '', _('Quickly configure common network, wireless, and system settings.'));
		var s = m.section(form.NamedSection, 'default', 'wizard');
		s.anonymous = true;
		s.addremove = false;

		s.tab('netsetup', _('Net Settings'));
		s.tab('firmware', _('Firmware Settings'));
		if (this.hasWireless)
			s.tab('wifisetup', _('Wireless Settings'));

		var landingChoices = {
			'': _('Auto'),
			'status/overview': _('Overview')
		};
		if (this.hasQuickstart)
			landingChoices['quickstart'] = _('iStoreOS');
		landingChoices['status/dashboard'] = _('Dashboard');
		if (this.hasRoutergo)
			landingChoices['routerdog'] = _('RouterDog');
		if (this.hasQuickstart) {
			landingChoices['istorex/nas'] = _('NAS');
			landingChoices['istorex/next-nas'] = _('Next-NAS');
			landingChoices['istorex/router'] = _('Router');
		}

		var opt, fields = [
			{ tab: 'netsetup', type: form.ListValue, id: 'wan_proto', title: _('WAN Protocol / Mode'),
				choices: { dhcp: _('DHCP Client (Default Router)'), pppoe: _('PPPoE Dial-up'), siderouter: _('Side-Router Mode (Bypass Gateway)') } },
			{ tab: 'netsetup', type: form.Value, id: 'wan_pppoe_user', title: _('PPPoE Username'), depends: { wan_proto: 'pppoe' } },
			{ tab: 'netsetup', type: form.Value, id: 'wan_pppoe_pass', title: _('PPPoE Password'), depends: { wan_proto: 'pppoe' }, password: true },
			{ tab: 'netsetup', type: form.Value, id: 'lan_ipaddr', title: _('LAN IPv4 Address'), datatype: 'ip4addr', placeholder: '10.0.0.1' },
			{ tab: 'netsetup', type: form.DynamicList, id: 'lan_dns', title: _('Custom DNS Server(s)'), datatype: 'ipaddr', placeholder: '223.5.5.5', desc: _('Leave empty for ISP DNS.') },
			{ tab: 'netsetup', type: form.Value, id: 'lan_gateway', title: _('Gateway Address'), datatype: 'ip4addr', placeholder: '', depends: { wan_proto: 'siderouter' }, desc: _('Primary router IP address used when operating in side-router mode.') },
			{ tab: 'netsetup', type: form.Flag, id: 'dhcp', title: _('Enable DHCP Server'), desc: _("If this DHCP is enabled, disable the main router's DHCP. If disabled, manually set client devices' gateway and DNS to this bypass router's IP.") },
			{ tab: 'netsetup', type: form.Flag, id: 'ipv6', title: _('IPv6 Support'), desc: _('Enable or disable IPv6 router advertisements and DHCPv6.') },

			{ tab: 'firmware', type: form.Flag, id: 'autoupgrade_fm', title: _('Firmware Upgrade Notice'), desc: _('Check and display notices for newer firmware versions.') },
			{ tab: 'firmware', type: form.Flag, id: 'coremark', title: _('Run CoreMark on Boot'), desc: _('Run CPU benchmark asynchronously upon router initialization.') },
			{ tab: 'firmware', type: form.Flag, id: 'persistent_cookies', title: _('Persistent Cookie Session'), desc: _('Maintain persistent login sessions in the web browser.') },
			{ tab: 'firmware', type: form.Flag, id: 'https', title: _('Enforce HTTPS Access'), desc: _('Automatically redirect HTTP requests to secure HTTPS.') },
			{ tab: 'firmware', type: form.Value, id: 'landing_page', title: _('Landing Dashboard Mode'),
				desc: _('You can enter a custom path directly, e.g. services/passwall'),
				choices: landingChoices, optional: true }
		];

		if (this.hasWireless) {
			fields.push(
				{ tab: 'wifisetup', type: form.Value, id: 'wifi_ssid', title: _('Wireless Network Name (SSID)'), placeholder: 'Kwrt' },
				{ tab: 'wifisetup', type: form.Value, id: 'wifi_key', title: _('Wireless Password (Key)'), password: true, placeholder: _('Leave empty for open network or 8+ characters') }
			);
		}

		var optMap = {};
		fields.forEach(function(f) {
			opt = s.taboption(f.tab, f.type, f.id, f.title, f.desc);
			opt.cfgvalue = function() { return sys[f.id]; };
			opt.default = sys[f.id];
			opt.write = function() {};
			opt.remove = function() {};
			if (f.optional) opt.optional = true;
			if (f.password) opt.password = true;
			if (f.datatype) opt.datatype = f.datatype;
			if (f.placeholder) opt.placeholder = f.placeholder;
			if (f.choices) Object.keys(f.choices).forEach(function(k) { opt.value(k, f.choices[k]); });
			if (f.depends) Object.keys(f.depends).forEach(function(k) { opt.depends(k, f.depends[k]); });

			if (f.id === 'wifi_key') {
				opt.validate = function(section_id, value) {
					if (!value) return true;
					if (value.length < 8 || value.length > 64)
						return _('Wireless key must be between 8 and 64 characters long');
					return true;
				};
			}
			optMap[f.id] = opt;
		});

		this.map = m;
		this.fields = fields;
		this.optMap = optMap;

		return m.render();
	},

	handleSave: function() {
		var self = this;
		if (!this.map) return Promise.resolve(false);

		return this.map.parse().then(function() {
			var cur = {};
			self.fields.forEach(function(f) {
				var v = self.optMap[f.id].formvalue('default');
				if (f.type === form.Flag)
					cur[f.id] = (v == '1') ? '1' : '0';
				else
					cur[f.id] = (v != null) ? v : '';
			});
			cur.lan_dns = toArray(cur.lan_dns);
			cur.landing_page = normalizeLandingPath(cur.landing_page);

			var changed = self.fields.map(function(f) { return f.id; }).filter(function(id) {
				return !isEqual(cur[id], self.initialValues[id]);
			});

			if (changed.length === 0) {
				notifyToast(null, _('There are no changes to apply'), 'info', 4000);
				return false;
			}

			// A. Wireless settings (primary APs only — never overwrite Guest WiFi VAPs)
			if (self.hasWireless && (has(changed, 'wifi_ssid') || has(changed, 'wifi_key'))) {
				var rawInputSsid = (cur.wifi_ssid || '').trim();
				var baseSsid = rawInputSsid.replace(/_(2\.4G|5G|6G)$/i, '').trim() || rawInputSsid;

				var ifaces = uci.sections('wireless', 'wifi-iface') || [];
				ifaces.forEach(function(ifc) {
					if (ifc.guest_owner)
						return;
					if (ifc.mode === 'ap' || !ifc.mode) {
						var band = getRadioBand(ifc.device);
						var autoSsid = baseSsid ? (baseSsid + '_' + band) : '';

						if (has(changed, 'wifi_ssid') && autoSsid)
							uci.set('wireless', ifc['.name'], 'ssid', autoSsid);

						if (has(changed, 'wifi_key')) {
							if (cur.wifi_key) {
								uci.set('wireless', ifc['.name'], 'key', cur.wifi_key);
								var enc = ifc.encryption || uci.get('wireless', ifc['.name'], 'encryption') || '';
								if (enc.indexOf('psk') === -1 && enc.indexOf('sae') === -1)
									uci.set('wireless', ifc['.name'], 'encryption', 'psk2');
							} else {
								safeUnset('wireless', ifc['.name'], 'key');
								uci.set('wireless', ifc['.name'], 'encryption', 'none');
							}
						}
						if (ifc.device)
							safeUnset('wireless', ifc.device, 'disabled');
						safeUnset('wireless', ifc['.name'], 'disabled');
					}
				});
			}

			// B. WAN mode & PPPoE + LAN zone masquerading
			if (has(changed, 'wan_proto') || has(changed, 'wan_pppoe_user') || has(changed, 'wan_pppoe_pass')) {
				var zones = uci.sections('firewall', 'zone') || [];
				var lanZone = null;
				for (var zi = 0; zi < zones.length; zi++) {
					if (zones[zi].name === 'lan') {
						lanZone = zones[zi];
						break;
					}
				}

				var hasWanSec = !!uci.get('network', 'wan');
				if (cur.wan_proto === 'siderouter') {
					if (hasWanSec) uci.set('network', 'wan', 'auto', '0');
					if (lanZone) uci.set('firewall', lanZone['.name'], 'masq', '1');
				} else {
					if (hasWanSec) {
						safeUnset('network', 'wan', 'disabled');
						uci.set('network', 'wan', 'auto', '1');
						uci.set('network', 'wan', 'proto', cur.wan_proto);
						if (cur.wan_proto === 'pppoe') {
							uci.set('network', 'wan', 'username', cur.wan_pppoe_user);
							uci.set('network', 'wan', 'password', cur.wan_pppoe_pass);
						} else {
							safeUnset('network', 'wan', 'username');
							safeUnset('network', 'wan', 'password');
						}
					}
					if (lanZone) safeUnset('firewall', lanZone['.name'], 'masq');
				}
			}

			// C. LAN IPv4 (preserves list ipaddr / CIDR suffix)
			if (has(changed, 'lan_ipaddr') && cur.lan_ipaddr) {
				var origIpRaw = uci.get('network', 'lan', 'ipaddr');
				var firstIp = Array.isArray(origIpRaw) ? origIpRaw[0] : origIpRaw;
				var mask = '';
				if (typeof firstIp === 'string') {
					var slashIdx = firstIp.indexOf('/');
					if (slashIdx !== -1)
						mask = '/' + firstIp.substring(slashIdx + 1).trim();
				}
				var cleanIp = (typeof cur.lan_ipaddr === 'string') ? cur.lan_ipaddr.split('/')[0].trim() : String(cur.lan_ipaddr);
				var targetVal = cleanIp + mask;

				if (Array.isArray(origIpRaw)) {
					var newArr = origIpRaw.slice();
					newArr[0] = targetVal;
					uci.set('network', 'lan', 'ipaddr', newArr);
				} else {
					uci.set('network', 'lan', 'ipaddr', targetVal);
					if (!mask && !uci.get('network', 'lan', 'netmask'))
						uci.set('network', 'lan', 'netmask', '255.255.255.0');
				}
			}

			// D. Custom LAN DNS (with automatic side-router fallback)
			if (has(changed, 'lan_dns') || has(changed, 'wan_proto') || has(changed, 'lan_gateway')) {
				if (cur.wan_proto === 'siderouter') {
					var effectiveDns = toArray(cur.lan_dns);
					if (effectiveDns.length === 0) {
						var cleanGw = getFirstIp(cur.lan_gateway, '');
						if (cleanGw)
							effectiveDns.push(cleanGw);
						else
							effectiveDns.push('223.5.5.5', '119.29.29.29');
					}
					uci.set('network', 'lan', 'dns', effectiveDns);
				} else {
					if (cur.lan_dns && cur.lan_dns.length > 0)
						uci.set('network', 'lan', 'dns', cur.lan_dns);
					else
						safeUnset('network', 'lan', 'dns');
				}
			}

			// E. LAN Gateway
			if (has(changed, 'lan_gateway') || has(changed, 'wan_proto')) {
				if (cur.wan_proto === 'siderouter' && cur.lan_gateway)
					uci.set('network', 'lan', 'gateway', cur.lan_gateway);
				else
					safeUnset('network', 'lan', 'gateway');
			}

			// F. DHCP Server
			if (has(changed, 'dhcp') || has(changed, 'wan_proto')) {
				if (cur.dhcp === '0')
					uci.set('dhcp', 'lan', 'ignore', '1');
				else
					safeUnset('dhcp', 'lan', 'ignore');
			}

			// G. IPv6
			if (has(changed, 'ipv6')) {
				var enabled = (cur.ipv6 === '1');
				if (uci.get('network', 'wan6')) {
					safeUnset('network', 'wan6', 'disabled');
					uci.set('network', 'wan6', 'auto', enabled ? '1' : '0');
				}
				uci.set('dhcp', 'lan', 'ra', enabled ? 'server' : 'disabled');
				uci.set('dhcp', 'lan', 'dhcpv6', enabled ? 'server' : 'disabled');
				uci.set('dhcp', 'lan', 'ndp', enabled ? 'server' : 'disabled');
			}

			// H. HTTPS redirect
			if (has(changed, 'https'))
				uci.set('wizard', 'default', 'https', cur.https);

			// I. Session & Landing Page (unset UCI option completely when Auto is selected)
			if (has(changed, 'persistent_cookies'))
				uci.set('luci', 'main', 'persistent_cookies', cur.persistent_cookies);
			if (has(changed, 'landing_page')) {
				if (cur.landing_page)
					uci.set('luci', 'main', 'landing_page', cur.landing_page);
				else
					safeUnset('luci', 'main', 'landing_page');
			}

			// J. Firmware upgrade notice & CoreMark
			if (has(changed, 'autoupgrade_fm'))
				uci.set('luci', 'main', 'autoupgrade_fm', cur.autoupgrade_fm);
			if (has(changed, 'coremark'))
				uci.set('wizard', 'default', 'coremark', cur.coremark);

			self.initialValues = Object.assign({}, cur);

			return uci.save().then(function() {
				return true;
			});
		});
	},

	handleSaveApply: function(ev, mode) {
		var self = this;
		var oldIp = (self.originalLanIp || (self.initialValues && self.initialValues.lan_ipaddr) || '').split('/')[0].trim();
		var newIp = (self.optMap && self.optMap['lan_ipaddr'] ? self.optMap['lan_ipaddr'].formvalue('default') : '') || '';
		newIp = String(newIp).split('/')[0].trim();
		var ipChanged = !!(newIp && oldIp && (newIp !== oldIp));

		return this.handleSave(ev).then(function(hasChanges) {
			if (!hasChanges) return false;

			if (ipChanged) {
				var sec = 15;
				var portPart = window.location.port ? (':' + window.location.port) : '';
				var targetUrl = window.location.protocol + '//' + newIp + portPart +
					(window.location.pathname || '/cgi-bin/luci/') + (window.location.hash || '#wizard');
				var countSpan = E('strong', {}, String(sec));

				var callUciApply = rpc.declare({
					object: 'uci',
					method: 'apply',
					params: ['rollback'],
					expect: { '': {} }
				});

				L.post(L.url('admin', 'uci', 'apply_unchecked')).catch(function() {
					return callUciApply(false).catch(function() {});
				});

				ui.showModal(_('LAN IP Address Changed'), [
					E('p', {}, [_('LAN IP has been changed to'), ' ', E('strong', {}, newIp), '.']),
					E('p', {}, [_('Applying changes without rollback. Redirecting to the new address in'), ' ', countSpan, ' ', _('seconds...')]),
					E('p', { 'class': 'alert-message notice', 'style': 'margin-top: 1em;' },
						_('Tip: After changing the LAN subnet, if the new page does not load automatically, reconnect the Ethernet cable or Wi-Fi to obtain an IP address in the new subnet.')),
					E('div', { 'class': 'spinning', 'style': 'margin: 1.5em auto;' }),
					E('div', { 'class': 'right' }, [
						E('button', {
							'class': 'btn cbi-button cbi-button-action',
							'click': function() {
								window.location.href = targetUrl;
							}
						}, _('Redirect Now'))
					])
				]);

				var timer = window.setInterval(function() {
					sec--;
					countSpan.textContent = String(sec);
					if (sec <= 0) {
						window.clearInterval(timer);
						window.location.href = targetUrl;
					}
				}, 1000);

				return true;
			}

			return ui.changes.apply(mode == '0');
		});
	},

	handleReset: null
});

// ============================================================================
// Guest Wi-Fi Module (Inline LuCI 25.12 — Zero Iframe Overhead)
// ============================================================================

var GuestWifiModule = (function() {
	var DEFAULTS = {
		ssid: 'Guest-WiFi',
		encryption: 'psk2',
		password: '',
		radio: 'radio0',
		isolate: '1',
		macaddr: '',
		ip: '172.16.0.1',
		netmask: '255.255.255.0',
		dhcpStart: '100',
		dhcpLimit: '150',
		dhcpLease: '12h',
		fwForwardDest: 'wan',
		fwInput: 'REJECT',
		fwOutput: 'ACCEPT',
		fwForward: 'REJECT',
		fwDhcpPorts: '67-68',
		fwDnsPort: '53'
	};

	var OWNER_TAG = 'guest_owner';

	var ENCRYPTION_MODES = [
		['psk2',       'WPA2-PSK'],
		['sae',        'WPA3-SAE'],
		['sae-mixed',  'WPA2-PSK/WPA3-SAE ' + _('Mixed Mode')],
		['psk-mixed',  'WPA-PSK/WPA2-PSK ' + _('Mixed Mode')],
		['psk',        'WPA-PSK'],
		['owe',        'OWE (' + _('Enhanced Open') + ')'],
		['wep-open',   _('WEP Open System')],
		['wep-shared', _('WEP Shared Key')],
		['none',       _('No encryption (open network)')]
	];

	var PASSWORD_CHARSETS = {
		upper:   'ABCDEFGHIJKLMNOPQRSTUVWXYZ',
		lower:   'abcdefghijklmnopqrstuvwxyz',
		digits:  '1234567890',
		special: '!@#$%^&*()-_=+[]{}?'
	};

	function ssidBadge(section_id, text) {
		var val = uci.get('guestwifi', section_id, 'enable');
		var enabled = (val == null) ? true : (val === '1');
		return E('span', { 'class': 'gw-badge ' + (enabled ? 'gw-badge-on' : 'gw-badge-off') }, text || '');
	}

	function radioLabel(radioName, wifiDevices) {
		var dev = (wifiDevices || []).filter(function(d) { return d['.name'] === radioName; })[0];
		var band = dev ? getRadioBand(dev['.name']) : '';
		return band ? (radioName + ' (' + band + ')') : radioName;
	}

	function radioBadge(section_id, radioName, wifiDevices) {
		var val = uci.get('guestwifi', section_id, 'enable');
		var enabled = (val == null) ? true : (val === '1');
		return E('span', { 'class': 'ifacebadge' }, [
			E('img', { 'src': L.resource('icons/wifi%s.svg').format(enabled ? '' : '_disabled') }),
			' ',
			radioLabel(radioName, wifiDevices),
			'\u00A0'
		]);
	}

	function encryptionLabel(key) {
		var hit = ENCRYPTION_MODES.filter(function(m) { return m[0] === key; })[0];
		return hit ? hit[1] : key;
	}

	function secureRandomInt(max) {
		var cryptoObj = window.crypto || window.msCrypto;
		if (cryptoObj && cryptoObj.getRandomValues) {
			var arr = new Uint32Array(1);
			cryptoObj.getRandomValues(arr);
			return arr[0] % max;
		}
		return Math.floor(Math.random() * max);
	}

	function generateStrongPassword(length, components) {
		var chosenSets = (components || []).map(function(c) { return PASSWORD_CHARSETS[c]; }).filter(Boolean);
		if (!chosenSets.length)
			chosenSets = [PASSWORD_CHARSETS.lower, PASSWORD_CHARSETS.digits];

		length = Math.min(Math.max(parseInt(length, 10) || 13, chosenSets.length, 8), 63);
		var pool = chosenSets.join('');
		var result = chosenSets.map(function(set) { return set.charAt(secureRandomInt(set.length)); });
		for (var i = result.length; i < length; i++)
			result.push(pool.charAt(secureRandomInt(pool.length)));

		for (var k = result.length - 1; k > 0; k--) {
			var j = secureRandomInt(k + 1);
			var tmp = result[k];
			result[k] = result[j];
			result[j] = tmp;
		}
		return result.join('');
	}

	var cbiPasswordComponentsValue = form.ListValue.extend({
		renderWidget: function(section_id, option_index, cfgvalue) {
			var choices = this.transformChoices();
			var widget = new ui.Dropdown(
				(cfgvalue != null) ? cfgvalue : this.default,
				choices,
				{
					id: this.cbid(section_id),
					sort: this.keylist,
					optional: true,
					multiple: true,
					display_items: 4,
					dropdown_items: 4,
					select_placeholder: this.placeholder,
					validate: L.bind(this.validate, this, section_id),
					disabled: (this.readonly != null) ? this.readonly : this.map.readonly
				}
			);
			return widget.render();
		}
	});

	function buildSVGQRCode(data, options) {
		var opts = Object.assign({
			pixelSize: 4,
			whiteColor: 'white',
			blackColor: 'black',
			ecc: 'M'
		}, options || {});
		return uqr.renderSVG(data, opts);
	}

	function assignNetIndexes() {
		var defs = uci.sections('guestwifi', 'guest') || [];
		var used = {};
		defs.forEach(function(def) {
			var idx = parseInt(def.net_idx, 10);
			if (idx > 0) used[idx] = true;
		});
		var nextIdx = 1;
		defs.forEach(function(def) {
			var idx = parseInt(def.net_idx, 10);
			if (!(idx > 0)) {
				while (used[nextIdx]) nextIdx++;
				used[nextIdx] = true;
				uci.set('guestwifi', def['.name'], 'net_idx', String(nextIdx));
			}
		});
	}

	function namesForNetIndex(idx) {
		var suf = (idx > 1) ? String(idx) : '';
		return {
			networkName: 'guest'     + (suf ? '_' + suf : ''),
			deviceName:  'br-guest'  + suf,
			wifiName:    'guestwifi' + (suf ? '_' + suf : ''),
			dhcpName:    'guest'     + (suf ? '_' + suf : '')
		};
	}

	function usedInterfaceIps(excludeSid) {
		var used = {};
		(uci.sections('guestwifi', 'guest') || []).forEach(function(s) {
			if (s['.name'] === excludeSid) return;
			if (s.interface_ip) used[s.interface_ip] = true;
		});
		(uci.sections('network', 'interface') || []).forEach(function(s) {
			if (excludeSid != null && s[OWNER_TAG] === excludeSid) return;
			var ip = getFirstIp(s.ipaddr, '');
			if (ip) used[ip] = true;
		});
		return used;
	}

	function randomFreeGuestIp(excludeSid) {
		var used = usedInterfaceIps(excludeSid);
		var candidates = [];
		for (var o2 = 16; o2 <= 31; o2++) {
			var ip = '172.' + o2 + '.0.1';
			if (!used[ip]) candidates.push(ip);
		}
		return candidates.length ? candidates[Math.floor(Math.random() * candidates.length)] : null;
	}

	function cleanupGuestConfig(validSids, ownerSid) {
		function shouldRemove(s) {
			var owner = s[OWNER_TAG];
			if (!owner) return false;
			if (ownerSid != null) return owner === ownerSid;
			return validSids.indexOf(owner) === -1;
		}
		[
			['network', 'interface'],
			['network', 'device'],
			['wireless', 'wifi-iface'],
			['dhcp', 'dhcp'],
			['firewall', 'zone'],
			['firewall', 'forwarding'],
			['firewall', 'rule']
		].forEach(function(pair) {
			(uci.sections(pair[0], pair[1]) || []).forEach(function(s) {
				if (shouldRemove(s)) uci.remove(pair[0], s['.name']);
			});
		});
	}

	function collectOwnerSids() {
		var sids = {};
		[
			['network', 'interface'],
			['network', 'device'],
			['wireless', 'wifi-iface'],
			['dhcp', 'dhcp'],
			['firewall', 'zone'],
			['firewall', 'forwarding'],
			['firewall', 'rule']
		].forEach(function(pair) {
			(uci.sections(pair[0], pair[1]) || []).forEach(function(s) {
				if (s[OWNER_TAG]) sids[s[OWNER_TAG]] = true;
			});
		});
		return Object.keys(sids);
	}

	function importGuestNetwork(sid) {
		var iface = (uci.sections('network', 'interface') || []).filter(function(s) { return s[OWNER_TAG] === sid; })[0];
		var dhcp  = (uci.sections('dhcp', 'dhcp') || []).filter(function(s) { return s[OWNER_TAG] === sid; })[0];
		var wifi  = (uci.sections('wireless', 'wifi-iface') || []).filter(function(s) { return s[OWNER_TAG] === sid; })[0];
		var zone  = (uci.sections('firewall', 'zone') || []).filter(function(s) { return s[OWNER_TAG] === sid; })[0];
		var fwd   = (uci.sections('firewall', 'forwarding') || []).filter(function(s) { return s[OWNER_TAG] === sid; })[0];
		var rules = (uci.sections('firewall', 'rule') || []).filter(function(s) { return s[OWNER_TAG] === sid; });

		var dhcpRule = rules.filter(function(r) { return r.proto === 'udp'; })[0];
		var dnsRule  = rules.filter(function(r) { return r.proto === 'tcpudp'; })[0];

		uci.add('guestwifi', 'guest', sid);
		uci.set('guestwifi', sid, 'enable', (wifi && wifi.disabled === '1') ? '0' : '1');

		if (wifi) {
			uci.set('guestwifi', sid, 'ssid', wifi.ssid || DEFAULTS.ssid);
			uci.set('guestwifi', sid, 'radio', wifi.device || DEFAULTS.radio);
			uci.set('guestwifi', sid, 'isolate', wifi.isolate || DEFAULTS.isolate);
			if (wifi.macaddr) uci.set('guestwifi', sid, 'macaddr', wifi.macaddr);

			if (!wifi.encryption || wifi.encryption === 'none' || wifi.encryption === 'owe') {
				uci.set('guestwifi', sid, 'encryption', wifi.encryption || 'none');
			} else if (wifi.encryption === 'wep-open' || wifi.encryption === 'wep-shared') {
				uci.set('guestwifi', sid, 'encryption', wifi.encryption);
				uci.set('guestwifi', sid, 'password', wifi.key1 || DEFAULTS.password);
			} else {
				uci.set('guestwifi', sid, 'encryption', wifi.encryption);
				uci.set('guestwifi', sid, 'password', wifi.key || DEFAULTS.password);
			}
		}
		if (iface) {
			uci.set('guestwifi', sid, 'interface_ip', getFirstIp(iface.ipaddr, DEFAULTS.ip));
			uci.set('guestwifi', sid, 'netmask', iface.netmask || DEFAULTS.netmask);
		}
		if (dhcp) {
			uci.set('guestwifi', sid, 'dhcp_start', dhcp.start || DEFAULTS.dhcpStart);
			uci.set('guestwifi', sid, 'dhcp_limit', dhcp.limit || DEFAULTS.dhcpLimit);
			uci.set('guestwifi', sid, 'dhcp_lease', dhcp.leasetime || DEFAULTS.dhcpLease);
		}
		if (zone) {
			uci.set('guestwifi', sid, 'fw_input', zone.input || DEFAULTS.fwInput);
			uci.set('guestwifi', sid, 'fw_output', zone.output || DEFAULTS.fwOutput);
			uci.set('guestwifi', sid, 'fw_forward', zone.forward || DEFAULTS.fwForward);
		}
		if (fwd) uci.set('guestwifi', sid, 'fw_forward_dest', fwd.dest || DEFAULTS.fwForwardDest);
		if (dhcpRule) uci.set('guestwifi', sid, 'fw_dhcp_ports', dhcpRule.dest_port || DEFAULTS.fwDhcpPorts);
		if (dnsRule) uci.set('guestwifi', sid, 'fw_dns_port', dnsRule.dest_port || DEFAULTS.fwDnsPort);
	}

	function resolveDuplicateInterfaceIps() {
		var seen = {};
		(uci.sections('guestwifi', 'guest') || []).forEach(function(def) {
			var sid = def['.name'];
			var ip = def.interface_ip;
			if (!ip) return;
			if (seen[ip]) {
				var newIp = randomFreeGuestIp(sid);
				if (newIp) {
					uci.set('guestwifi', sid, 'interface_ip', newIp);
					seen[newIp] = true;
				}
			} else {
				seen[ip] = true;
			}
		});
	}

	function importExistingGuestNetworks() {
		var known = (uci.sections('guestwifi', 'guest') || []).map(function(s) { return s['.name']; });
		collectOwnerSids().forEach(function(sid) {
			if (known.indexOf(sid) === -1) {
				importGuestNetwork(sid);
				known.push(sid);
			}
		});
	}

	return baseclass.extend({
		load: function() {
			return Promise.all([
				L.resolveDefault(uci.load('network'), null),
				L.resolveDefault(uci.load('wireless'), null),
				L.resolveDefault(uci.load('dhcp'), null),
				L.resolveDefault(uci.load('firewall'), null),
				L.resolveDefault(uci.load('guestwifi'), null)
			]).then(function() {
				importExistingGuestNetworks();
			});
		},

		buildGuestNetwork: function(sid) {
			var get = function(name, def) { return uci.get('guestwifi', sid, name) || def; };
			var enabled = get('enable', '1') === '1';
			uci.set('guestwifi', sid, 'enable', enabled ? '1' : '0');

			var ssid       = get('ssid', DEFAULTS.ssid);
			var encryption = get('encryption', DEFAULTS.encryption);
			var password   = get('password', DEFAULTS.password);
			var radio      = get('radio', DEFAULTS.radio);
			var isolate    = get('isolate', DEFAULTS.isolate);
			var macaddr    = get('macaddr', DEFAULTS.macaddr);
			var ip         = get('interface_ip', DEFAULTS.ip);
			var netmask    = get('netmask', DEFAULTS.netmask);
			var dhcpStart  = get('dhcp_start', DEFAULTS.dhcpStart);
			var dhcpLimit  = get('dhcp_limit', DEFAULTS.dhcpLimit);
			var dhcpLease  = get('dhcp_lease', DEFAULTS.dhcpLease);
			var fwDest     = get('fw_forward_dest', DEFAULTS.fwForwardDest);
			var fwInput    = get('fw_input', DEFAULTS.fwInput);
			var fwOutput   = get('fw_output', DEFAULTS.fwOutput);
			var fwForward  = get('fw_forward', DEFAULTS.fwForward);
			var fwDhcpPorts= get('fw_dhcp_ports', DEFAULTS.fwDhcpPorts);
			var fwDnsPort  = get('fw_dns_port', DEFAULTS.fwDnsPort);

			var netIdx = parseInt(get('net_idx', ''), 10);
			var names = namesForNetIndex(netIdx > 0 ? netIdx : 1);

			uci.add('network', 'interface', names.networkName);
			uci.set('network', names.networkName, OWNER_TAG, sid);
			uci.set('network', names.networkName, 'device', names.deviceName);
			uci.set('network', names.networkName, 'proto', 'static');
			uci.set('network', names.networkName, 'ipaddr', ip);
			uci.set('network', names.networkName, 'netmask', netmask);

			var devSid = uci.add('network', 'device');
			uci.set('network', devSid, OWNER_TAG, sid);
			uci.set('network', devSid, 'name', names.deviceName);
			uci.set('network', devSid, 'type', 'bridge');
			uci.set('network', devSid, 'bridge_empty', '1');

			uci.add('dhcp', 'dhcp', names.dhcpName);
			uci.set('dhcp', names.dhcpName, OWNER_TAG, sid);
			uci.set('dhcp', names.dhcpName, 'start', dhcpStart);
			uci.set('dhcp', names.dhcpName, 'limit', dhcpLimit);
			uci.set('dhcp', names.dhcpName, 'leasetime', dhcpLease);
			uci.set('dhcp', names.dhcpName, 'interface', names.networkName);
			uci.set('dhcp', names.dhcpName, 'dhcpv4', 'server');
			uci.set('dhcp', names.dhcpName, 'ignore', enabled ? '0' : '1');

			uci.add('wireless', 'wifi-iface', names.wifiName);
			uci.set('wireless', names.wifiName, OWNER_TAG, sid);
			uci.set('wireless', names.wifiName, 'device', radio);
			uci.set('wireless', names.wifiName, 'mode', 'ap');
			uci.set('wireless', names.wifiName, 'network', names.networkName);
			uci.set('wireless', names.wifiName, 'ssid', ssid);
			uci.set('wireless', names.wifiName, 'isolate', isolate);
			if (macaddr) uci.set('wireless', names.wifiName, 'macaddr', macaddr);
			uci.set('wireless', names.wifiName, 'disabled', enabled ? '0' : '1');

			if (encryption === 'none' || encryption === 'owe') {
				uci.set('wireless', names.wifiName, 'encryption', encryption);
			} else if (encryption === 'wep-open' || encryption === 'wep-shared') {
				uci.set('wireless', names.wifiName, 'encryption', encryption);
				uci.set('wireless', names.wifiName, 'key', '1');
				uci.set('wireless', names.wifiName, 'key1', password);
			} else {
				uci.set('wireless', names.wifiName, 'encryption', encryption);
				uci.set('wireless', names.wifiName, 'key', password);
			}

			var zoneSid = uci.add('firewall', 'zone');
			uci.set('firewall', zoneSid, OWNER_TAG, sid);
			uci.set('firewall', zoneSid, 'name', names.networkName);
			uci.set('firewall', zoneSid, 'network', [names.networkName]);
			uci.set('firewall', zoneSid, 'input', fwInput);
			uci.set('firewall', zoneSid, 'output', fwOutput);
			uci.set('firewall', zoneSid, 'forward', fwForward);

			var fwdSid = uci.add('firewall', 'forwarding');
			uci.set('firewall', fwdSid, OWNER_TAG, sid);
			uci.set('firewall', fwdSid, 'src', names.networkName);
			uci.set('firewall', fwdSid, 'dest', fwDest);

			var dhcpRuleSid = uci.add('firewall', 'rule');
			uci.set('firewall', dhcpRuleSid, OWNER_TAG, sid);
			uci.set('firewall', dhcpRuleSid, 'src', names.networkName);
			uci.set('firewall', dhcpRuleSid, 'proto', 'udp');
			uci.set('firewall', dhcpRuleSid, 'src_port', fwDhcpPorts);
			uci.set('firewall', dhcpRuleSid, 'dest_port', fwDhcpPorts);
			uci.set('firewall', dhcpRuleSid, 'target', 'ACCEPT');
			uci.set('firewall', dhcpRuleSid, 'family', 'ipv4');

			var dnsRuleSid = uci.add('firewall', 'rule');
			uci.set('firewall', dnsRuleSid, OWNER_TAG, sid);
			uci.set('firewall', dnsRuleSid, 'src', names.networkName);
			uci.set('firewall', dnsRuleSid, 'dest_port', fwDnsPort);
			uci.set('firewall', dnsRuleSid, 'target', 'ACCEPT');
			uci.set('firewall', dnsRuleSid, 'family', 'ipv4');
			uci.set('firewall', dnsRuleSid, 'proto', 'tcpudp');
		},

		applyAll: function(m) {
			var self = this;
			return Promise.resolve().then(function() {
				return m.save();
			}).then(function() {
				resolveDuplicateInterfaceIps();
				assignNetIndexes();
				var defs = uci.sections('guestwifi', 'guest') || [];
				var validSids = defs.map(function(s) { return s['.name']; });
				cleanupGuestConfig(validSids, null);
				defs.forEach(function(def) {
					var sid = def['.name'];
					cleanupGuestConfig(validSids, sid);
					self.buildGuestNetwork(sid);
				});
				return uci.save();
			}).catch(function(err) {
				var msg = (err && err.message) ? err.message : String(err);
				if (/No data|code 5/i.test(msg)) return;
				notifyToast(null, _('Error saving configuration:') + ' ' + msg, 'error');
				return Promise.reject(err);
			});
		},

		render: function() {
			var self = this;
			var wifiDevices = uci.sections('wireless', 'wifi-device') || [];
			var radios = wifiDevices.map(function(d) { return d['.name']; });
			if (!radios.length) radios = ['radio0', 'radio1', 'radio2'];

			var m = new form.Map('guestwifi', _('Guest Wi-Fi'),
				_('Easily create and manage isolated guest Wi-Fi networks, each with its own access point, DHCP pool, and firewall rules.'));
			self.map = m;

			m.handleSave = function() { return self.applyAll(m); };
			m.handleSaveApply = function() { return self.applyAll(m); };

			var s = m.section(form.GridSection, 'guest', _('Guest networks'));
			s.anonymous = true;
			s.addremove = true;
			s.sortable = true;
			s.nodescriptions = true;
			s.addbtntitle = _('Add new guest network...');

			var o = s.option(form.Flag, 'enable', _('Enabled'), _('Enable guest network.'));
			o.rmempty = false;
			o.default = '1';
			o.editable = true;
			o.cfgvalue = function(section_id) {
				var v = uci.get('guestwifi', section_id, 'enable');
				return (v == null || v === '') ? '1' : v;
			};
			o.formvalue = function(section_id) {
				var el = document.getElementById(this.cbid(section_id));
				var inp = el;
				if (inp && inp.tagName !== 'INPUT')
					inp = inp.querySelector('input[type="checkbox"]');
				if (inp && typeof inp.checked === 'boolean')
					return inp.checked ? '1' : '0';
				if (el && el.closest) {
					var rowCb = el.closest('tr, .tr');
					if (rowCb) {
						var rInput = rowCb.querySelector('input[type="checkbox"]');
						if (rInput && typeof rInput.checked === 'boolean')
							return rInput.checked ? '1' : '0';
					}
				}
				var v = uci.get('guestwifi', section_id, 'enable');
				return (v == null || v === '') ? '1' : v;
			};
			o.write = function(section_id, formvalue) {
				var on = (formvalue === '1' || formvalue === true || formvalue === 1 || formvalue === 'on');
				uci.set('guestwifi', section_id, 'enable', on ? '1' : '0');
			};

			o = s.option(form.Value, 'ssid', _('Network name (SSID)'));
			o.rmempty = false;
			o.default = DEFAULTS.ssid;
			o.textvalue = function(section_id) {
				return ssidBadge(section_id, this.cfgvalue(section_id) || this.default);
			};

			o = s.option(form.ListValue, 'radio', _('Radio'), _('The radio on which the guest network will work.'));
			radios.forEach(function(r) { o.value(r, radioLabel(r, wifiDevices)); });
			o.default = radios[0] || DEFAULTS.radio;
			o.rmempty = false;
			o.textvalue = function(section_id) {
				return radioBadge(section_id, this.cfgvalue(section_id) || this.default, wifiDevices);
			};

			o = s.option(form.ListValue, 'encryption', _('Encryption'),
				_('WPA2-PSK is recommended for most devices. WPA3-SAE offers the strongest security but requires WPA3-capable clients.'));
			ENCRYPTION_MODES.forEach(function(em) { o.value(em[0], em[1]); });
			o.default = DEFAULTS.encryption;
			o.rmempty = false;
			o.textvalue = function(section_id) {
				return encryptionLabel(this.cfgvalue(section_id) || this.default);
			};

			var passwordDependsOn = function(opt) {
				['psk', 'psk2', 'psk-mixed', 'sae', 'sae-mixed', 'wep-open', 'wep-shared'].forEach(function(k) {
					opt.depends('encryption', k);
				});
			};

			o = s.option(form.Value, 'password', _('Password'), ' ');
			o.password = true;
			passwordDependsOn(o);
			o.default = DEFAULTS.password;
			o.modalonly = true;
			o.validate = function(section_id, value) {
				var encOpt = this.map.lookupOption('encryption', section_id);
				var enc = encOpt && encOpt[0] ? encOpt[0].formvalue(section_id) : 'psk2';

				var inputEl = document.getElementById(this.cbid(section_id));
				var strength = inputEl && inputEl.parentNode ? inputEl.parentNode.querySelector('.cbi-value-description') : null;
				if (strength) {
					if (!value || !value.length) {
						dom.content(strength, []);
					} else if (value.length < 6) {
						dom.content(strength, [_('Password strength') + ': ', E('span', { 'style': 'color:#dc3545;font-weight:600;' }, _('More Characters'))]);
					} else if (/^(?=.{8,})(?=.*[A-Z])(?=.*[a-z])(?=.*[0-9])(?=.*\W).*$/.test(value)) {
						dom.content(strength, [_('Password strength') + ': ', E('span', { 'style': 'color:#28a745;font-weight:600;' }, _('Strong'))]);
					} else if (/^(?=.{7,})(((?=.*[A-Z])(?=.*[a-z]))|((?=.*[A-Z])(?=.*[0-9]))|((?=.*[a-z])(?=.*[0-9]))).*$/.test(value)) {
						dom.content(strength, [_('Password strength') + ': ', E('span', { 'style': 'color:#f59e0b;font-weight:600;' }, _('Medium'))]);
					} else {
						dom.content(strength, [_('Password strength') + ': ', E('span', { 'style': 'color:#dc3545;font-weight:600;' }, _('Weak'))]);
					}
				}

				if (!value) return true;
				if (enc === 'wep-open' || enc === 'wep-shared') {
					var isHex = /^[0-9a-fA-F]+$/.test(value);
					var validLen = isHex ? (value.length === 10 || value.length === 26) : (value.length === 5 || value.length === 13);
					if (!validLen)
						return _('WEP key must be 5 or 13 ASCII characters, or 10 or 26 hexadecimal digits.');
					return true;
				}
				if (enc !== 'none' && enc !== 'owe' && (value.length < 8 || value.length > 63))
					return _('Password must be at least 8 characters long (WPA-PSK/WPA2-PSK/WPA3-SAE).');
				return true;
			};

			o = s.option(form.Value, 'password_length', _('Password length'), _('Minimum length is 8 characters, 13 characters recommended.'));
			o.datatype = 'range(8,63)';
			o.default = '13';
			o.rmempty = true;
			o.modalonly = true;
			passwordDependsOn(o);

			o = s.option(cbiPasswordComponentsValue, 'password_components', _('Password composition'), _('Character types to use when generating a password.'));
			o.value('upper',   _('Uppercase letters'));
			o.value('lower',   _('Lowercase letters'));
			o.value('digits',  _('Digits'));
			o.value('special', _('Special characters'));
			o.default = ['upper', 'lower', 'digits', 'special'];
			o.placeholder = _('Select password components...');
			o.rmempty = true;
			o.modalonly = true;
			passwordDependsOn(o);

			o = s.option(form.Button, '_password_generate', _('Generate password'));
			o.inputtitle = _('Generate');
			o.inputstyle = 'action';
			o.modalonly = true;
			passwordDependsOn(o);
			o.onclick = function(ev, section_id) {
				var section = this.section;
				var lengthEl = section.getUIElement(section_id, 'password_length');
				var componentsEl = section.getUIElement(section_id, 'password_components');
				var passwordEl = section.getUIElement(section_id, 'password');

				var len = lengthEl ? parseInt(lengthEl.getValue(), 10) : 13;
				var comps = componentsEl ? componentsEl.getValue() : [];
				if (!Array.isArray(comps)) comps = comps ? [comps] : [];

				var newPw = generateStrongPassword(len, comps);
				if (passwordEl) {
					passwordEl.setValue(newPw);
					if (typeof passwordEl.triggerValidation === 'function')
						passwordEl.triggerValidation();
				}
			};

			// Inline QR Generator inside Edit Modal (crash-free, live-updating)
			o = s.option(form.DummyValue, '_qrops', _('QR Code'),
				_('Generates a QR code with the guest network data (SSID, encryption, password) so a client device can scan and connect.'));
			o.modalonly = true;
			o.renderWidget = function(section_id) {
				var section = this.section;
				var qrPanel = E('div', { 'style': 'display:none;margin-top:10px;padding:12px;border:1px solid var(--qa-border);border-radius:6px;background:var(--qa-surface);' });
				var eccSel = E('select', { 'class': 'cbi-input-select', 'style': 'max-width:180px;margin-bottom:10px;' }, [
					E('option', { 'value': 'L' }, _('Low') + ' (L)'),
					E('option', { 'value': 'M', 'selected': true }, _('Medium') + ' (M)'),
					E('option', { 'value': 'Q' }, _('Quartile') + ' (Q)'),
					E('option', { 'value': 'H' }, _('High') + ' (H)')
				]);
				var qrSvgBox = E('div', { 'style': 'width:180px;max-width:100%;background:#fff;padding:8px;border-radius:6px;' });
				var qrRawPre = E('pre', { 'style': 'flex:1;min-width:180px;margin:0;padding:8px;border-radius:4px;background:rgba(0,0,0,0.06);word-break:break-all;white-space:pre-wrap;font-size:0.85em;' });

				function pctEncode(str) {
					var bytes = new TextEncoder().encode(str || '');
					var out = '';
					for (var i = 0; i < bytes.length; i++) {
						var b = bytes[i];
						var printable = (b >= 0x20 && b <= 0x3A && b !== 0x3B) || (b >= 0x3C && b <= 0x7E);
						out += printable ? String.fromCharCode(b) : ('%' + b.toString(16).toUpperCase().padStart(2, '0'));
					}
					return out;
				}

				function refreshQR() {
					var ssidUI = section.getUIElement(section_id, 'ssid');
					var encUI  = section.getUIElement(section_id, 'encryption');
					var pwUI   = section.getUIElement(section_id, 'password');

					var wSsid = (ssidUI ? ssidUI.getValue() : uci.get('guestwifi', section_id, 'ssid')) || DEFAULTS.ssid;
					var wEnc  = (encUI ? encUI.getValue() : uci.get('guestwifi', section_id, 'encryption')) || 'psk2';
					var wKey  = (pwUI ? pwUI.getValue() : uci.get('guestwifi', section_id, 'password')) || '';
					if (wEnc === 'none' || wEnc === 'owe') wKey = '';

					var trdisable = (wEnc === 'sae') ? '0' : ((wEnc === 'owe') ? '3' : '');
					var payload = [
						'WIFI:',
						wKey ? ((wEnc.indexOf('wep') === 0) ? 'T:WEP;' : 'T:WPA;') : null,
						trdisable !== '' ? ('R:' + trdisable + ';') : null,
						'S:' + pctEncode(wSsid) + ';',
						wKey ? ('P:' + pctEncode(wKey) + ';') : null
					].filter(Boolean).join('') + ';';

					qrRawPre.textContent = payload;
					var svgStr = buildSVGQRCode(payload, { ecc: eccSel.value || 'M', pixelSize: 4 });
					dom.content(qrSvgBox, Object.assign(E(svgStr), { style: 'width:100%;height:auto;display:block;' }));
				}

				eccSel.addEventListener('change', refreshQR);
				dom.content(qrPanel, [
					E('div', { 'style': 'margin-bottom:6px;font-size:0.88em;font-weight:600;' }, _('QR Error Correction Code Level')),
					eccSel,
					E('div', { 'style': 'display:flex;flex-wrap:wrap;gap:12px;align-items:center;' }, [qrSvgBox, qrRawPre])
				]);

				var toggleBtn = E('button', {
					'type': 'button',
					'class': 'btn cbi-button qr-code',
					'click': function() {
						var hidden = (qrPanel.style.display === 'none');
						qrPanel.style.display = hidden ? 'block' : 'none';
						if (hidden) refreshQR();
					}
				}, [
					E(buildSVGQRCode('openwrt.org', { pixelSize: 1, ecc: 'L' })),
					_('Generate QR…')
				]);

				return E('div', {}, [toggleBtn, qrPanel]);
			};

			o = s.option(form.Value, 'interface_ip', _('Interface IP address'));
			o.datatype = 'ip4addr';
			o.rmempty = false;
			o.default = DEFAULTS.ip;
			o.cfgvalue = function(section_id) {
				return uci.get('guestwifi', section_id, 'interface_ip') || randomFreeGuestIp(section_id) || DEFAULTS.ip;
			};
			o.textvalue = function(section_id) {
				return E('code', {}, this.cfgvalue(section_id) || this.default);
			};
			o.validate = function(section_id, value) {
				if (!/^(\d{1,3}\.){3}\d{1,3}$/.test(value)) return true;
				var used = usedInterfaceIps(section_id);
				if (!used[value]) return true;
				var newIp = randomFreeGuestIp(section_id);
				if (!newIp)
					return _('The address %s is already in use and no free address is available in the 172.16.0.1 - 172.31.0.1 range.').format(value);
				var el = this.getUIElement(section_id);
				if (el) el.setValue(newIp);
				return true;
			};

			o = s.option(form.Value, 'netmask', _('Netmask'));
			o.datatype = 'ip4addr';
			o.rmempty = false;
			o.default = DEFAULTS.netmask;
			o.modalonly = true;

			o = s.option(form.Value, 'dhcp_start', _('DHCP range start'), _('Lowest leased address, as offset from the network address.'));
			o.datatype = 'uinteger';
			o.rmempty = false;
			o.default = DEFAULTS.dhcpStart;
			o.modalonly = true;

			o = s.option(form.Value, 'dhcp_limit', _('DHCP client limit'), _('Maximum number of leased addresses.'));
			o.datatype = 'uinteger';
			o.rmempty = false;
			o.default = DEFAULTS.dhcpLimit;
			o.modalonly = true;

			o = s.option(form.Value, 'dhcp_lease', _('DHCP lease time'), _('E.g. "1h", "30m", "12h". Minimum is "2m".'));
			o.rmempty = false;
			o.default = DEFAULTS.dhcpLease;

			o = s.option(form.ListValue, 'isolate', _('Client isolation'), _('Blocks communication between clients on this guest network.'));
			o.value('1', _('Yes'));
			o.value('0', _('No'));
			o.default = DEFAULTS.isolate;
			o.rmempty = false;
			o.modalonly = true;

			o = s.option(form.Value, 'macaddr', _('MAC address'), _('Override default MAC address - the range of usable addresses might be limited by the driver'));
			o.value('', _('driver default'));
			o.value('random', _('randomly generated'));
			o.datatype = "or('random',macaddr)";
			o.default = DEFAULTS.macaddr;
			o.rmempty = true;
			o.modalonly = true;

			o = s.option(widgets.ZoneSelect, 'fw_forward_dest', _('Forwarding destination zone'),
				_('Firewall zone to which guest traffic is forwarded (usually "wan"). Select an existing zone or enter a custom zone name.'));
			o.rmempty = false;
			o.default = DEFAULTS.fwForwardDest;
			o.modalonly = true;

			o = s.option(form.ListValue, 'fw_input', _('Input'), _('Traffic from guests to the router itself (e.g. LuCI, SSH).'));
			o.value('REJECT', _('reject')); o.value('ACCEPT', _('accept')); o.value('DROP', _('drop'));
			o.default = DEFAULTS.fwInput; o.rmempty = false; o.modalonly = true;

			o = s.option(form.ListValue, 'fw_output', _('Output'), _('Traffic from the router itself to guests. ACCEPT is recommended so router services (DHCP, DNS) keep working.'));
			o.value('REJECT', _('reject')); o.value('ACCEPT', _('accept')); o.value('DROP', _('drop'));
			o.default = DEFAULTS.fwOutput; o.rmempty = false; o.modalonly = true;

			o = s.option(form.ListValue, 'fw_forward', _('Forward'), _('Intra-zone traffic forwarding within this guest zone. Keep this set to REJECT or DROP to block forwarding between interfaces in this zone.'));
			o.value('REJECT', _('reject')); o.value('ACCEPT', _('accept')); o.value('DROP', _('drop'));
			o.default = DEFAULTS.fwForward; o.rmempty = false; o.modalonly = true;

			o = s.option(form.Value, 'fw_dhcp_ports', _('DHCP rule ports'), _('UDP port range for DHCP traffic, e.g. "67-68".'));
			o.rmempty = false; o.default = DEFAULTS.fwDhcpPorts; o.modalonly = true;

			o = s.option(form.Value, 'fw_dns_port', _('DNS rule port'));
			o.datatype = 'port'; o.rmempty = false; o.default = DEFAULTS.fwDnsPort; o.modalonly = true;

			return m.render();
		}
	});
})();

// ============================================================================
// Main Unified View (OpenWrt LuCI 25.12)
// ============================================================================

var LANG_NAMES = {
	'auto': _('Auto'),
	'en': 'English', 'bn': 'বাংলা', 'bn_BD': 'বাংলা',
	'zh_Hans': '简体中文', 'zh-cn': '简体中文', 'zh_cn': '简体中文',
	'zh_Hant': '繁體中文', 'zh-tw': '繁體中文', 'zh_tw': '繁體中文',
	'ar': 'العربية', 'cs': 'Čeština', 'da': 'Dansk',
	'de': 'Deutsch', 'el': 'Ελληνικά', 'es': 'Español',
	'fa': 'فارسی', 'fi': 'Suomi', 'fil': 'Filipino',
	'fr': 'Français', 'he': 'עברית', 'hi': 'हिन्दी',
	'hu': 'Magyar', 'it': 'Italiano', 'ja': '日本語',
	'ko': '한국어', 'ms': 'Bahasa Melayu', 'nb_NO': 'Norsk Bokmål',
	'nl': 'Nederlands', 'pl': 'Polski', 'pt': 'Português',
	'pt_BR': 'Português (BR)', 'pt-br': 'Português (BR)',
	'ro': 'Română', 'ru': 'Русский', 'sk': 'Slovenčina',
	'sv': 'Svenska', 'tr': 'Türkçe', 'uk': 'Українська', 'vi': 'Tiếng Việt'
};

function canonLangCode(code) {
	var c = String(code || '').trim().toLowerCase().replace(/-/g, '_');
	if (c === 'zh_hans' || c === 'zh_cn') return 'zh_cn';
	if (c === 'zh_hant' || c === 'zh_tw') return 'zh_tw';
	if (c === 'bn_bd' || c === 'bn') return 'bn';
	if (c === 'nb_no' || c === 'no') return 'no';
	return c;
}

return view.extend({
	pollInterval: 5,
	hasNginx: false,
	installedThemes: [],
	installedLanguages: [],
	activeTab: 'wizard',
	wizardInstance: null,
	guestWifiInstance: null,
	_pollFn: null,
	_hashListener: null,

	callInitStatus: rpc.declare({
		object: 'luci',
		method: 'getInitList',
		expect: { '': {} }
	}),

	callSetInitAction: rpc.declare({
		object: 'luci',
		method: 'setInitAction',
		params: ['name', 'action'],
		expect: { result: false }
	}),

	callGetThemes: rpc.declare({
		object: 'luci',
		method: 'getThemes',
		expect: { '': {} }
	}),

	callSetPassword: rpc.declare({
		object: 'luci',
		method: 'setPassword',
		params: ['username', 'password'],
		expect: { result: false }
	}),

	callSystemCommand: rpc.declare({
		object: 'file',
		method: 'exec',
		params: ['command', 'params'],
		expect: { '': {} }
	}),

	// Single-pass parallel data preload (LuCI 25.12 zero-shell fast path)
	load: function() {
		var self = this;
		var wiz = new SetupWizardModule();
		this.wizardInstance = wiz;
		this._wizPreloaded = true;

		return Promise.all([
			wiz.load(),
			L.resolveDefault(uci.load('quickactions'), null),
			L.resolveDefault(uci.load('system'), null),
			L.resolveDefault(uci.load('guestwifi'), null),
			L.resolveDefault(uci.load('luci'), null),
			L.resolveDefault(this.callGetThemes(), {}),
			L.resolveDefault(fs.stat('/usr/bin/ttyd'), null),
			L.resolveDefault(fs.stat('/usr/sbin/ttyd'), null)
		]).then(function(res) {
			var wizData = res[0] || {};
			var rpcThemes = res[5] || {};
			var hasTtyd = !!(res[6] || res[7]);

			self.hasWireless = !!wizData.hasWireless;
			self.hasNginx = !!wizData.hasNginx;
			self.hasTtyd = hasTtyd;

			// Resolve installed themes directly from UCI luci.themes (identical to LuCI System -> Language and Style,
			// preserving virtual template variants such as BootstrapDark & BootstrapLight while excluding app asset dirs)
			var themeByPath = {};
			function addRegisteredTheme(label, rawPath) {
				if (!label || label.charAt(0) === '.') return;
				var mediaPath = String(rawPath || '').trim().replace(/\/+$/, '');
				if (!/^\/luci-static\/[A-Za-z0-9_.-]+$/.test(mediaPath)) return;
				if (mediaPath === '/luci-static/resources') return;
				var key = mediaPath.toLowerCase();
				if (!themeByPath[key])
					themeByPath[key] = { name: label, path: mediaPath };
			}

			var uciThemes = uci.get('luci', 'themes') || {};
			Object.keys(uciThemes).forEach(function(k) {
				addRegisteredTheme(k, uciThemes[k]);
			});
			if (Object.keys(themeByPath).length === 0) {
				Object.keys(rpcThemes || {}).forEach(function(k) {
					addRegisteredTheme(k, rpcThemes[k]);
				});
			}

			self.installedThemes = Object.keys(themeByPath).map(function(k) {
				return themeByPath[k];
			}).sort(function(a, b) {
				return a.name.localeCompare(b.name);
			});

			// Resolve installed languages strictly from UCI luci.languages with canonical + label deduplication
			var langList = [];
			var seenCanon = {};
			var seenLabels = {};
			function pushLang(code, rawLabel) {
				if (!code || code.charAt(0) === '.' || !/^[a-zA-Z0-9_-]+$/.test(code)) return;
				var canon = (code === 'auto') ? 'auto' : canonLangCode(code);
				var label = LANG_NAMES[code] || String(rawLabel || code).trim();
				if (seenCanon[canon] || seenLabels[label]) return;
				seenCanon[canon] = true;
				seenLabels[label] = true;
				langList.push({ code: code, label: label });
			}

			pushLang('auto', _('Auto'));
			var uciLangs = uci.get('luci', 'languages') || {};
			if (uciLangs.en)
				pushLang('en', uciLangs.en);
			else
				pushLang('en', 'English');

			Object.keys(uciLangs).sort().forEach(function(k) {
				if (k !== 'auto' && k !== 'en')
					pushLang(k, uciLangs[k]);
			});
			self.installedLanguages = langList;

			return {
				wizData: wizData,
				hasWireless: !!wizData.hasWireless,
				hasNginx: !!wizData.hasNginx,
				hasTtyd: hasTtyd
			};
		});
	},

	clearSubTimers: function() {
		if (this._ttydWatchdogTimeout)  { clearTimeout(this._ttydWatchdogTimeout);  this._ttydWatchdogTimeout = null; }
		if (this._ttydWatchdogInterval) { clearInterval(this._ttydWatchdogInterval); this._ttydWatchdogInterval = null; }
		if (this._tpLogTimeout)         { clearTimeout(this._tpLogTimeout);         this._tpLogTimeout = null; }
		if (this._tpLogInterval)        { clearInterval(this._tpLogInterval);        this._tpLogInterval = null; }
		if (this._syscontrolTimer)      { clearInterval(this._syscontrolTimer);      this._syscontrolTimer = null; }
		if (this._rebootWaitTimeout)    { clearTimeout(this._rebootWaitTimeout);    this._rebootWaitTimeout = null; }
		if (this._rebootPollInterval)   { clearInterval(this._rebootPollInterval);   this._rebootPollInterval = null; }
		if (this._rebootLongTimeout)    { clearTimeout(this._rebootLongTimeout);    this._rebootLongTimeout = null; }
	},

	pollTick: function() {
		this.refreshPendingCount();
	},

	refreshPendingCount: function() {
		return L.resolveDefault(uci.changes(), {}).then(function(changes) {
			var n = 0;
			if (changes && typeof changes === 'object') {
				Object.keys(changes).forEach(function(k) {
					var list = changes[k];
					n += Array.isArray(list) ? list.length : Object.keys(list || {}).length;
				});
			}
			var bar = document.getElementById('qa-pending-bar');
			var cnt = document.getElementById('qa-pending-count');
			if (!bar) return;
			if (n === 0) {
				bar.style.display = 'none';
			} else {
				bar.style.display = 'flex';
				if (cnt) cnt.textContent = _('%d pending change(s) in memory (not committed)').format(n);
			}
		});
	},

	pendingApply: function() {
		var self = this;
		return L.resolveDefault(uci.changes(), {}).then(function(changes) {
			var total = 0;
			Object.keys(changes || {}).forEach(function(conf) {
				var items = changes[conf];
				total += Array.isArray(items) ? items.length : Object.keys(items || {}).length;
			});
			if (total === 0) {
				notifyToast(_('Nothing to apply'), _('No pending changes.'), 'info', 4000);
				return;
			}
			return ui.changes.apply(false).then(function() {
				self.refreshPendingCount();
			});
		});
	},

	// ------------------------------------------------------------------------
	// Tab 1: Setup Wizard (Priority #1 — Canonical luci-app-wizard)
	// ------------------------------------------------------------------------
	renderSetupWizard: function(wizData) {
		var self = this;
		var wiz = this.wizardInstance || new SetupWizardModule();
		this.wizardInstance = wiz;

		var loadStep;
		if (this._wizPreloaded && wizData) {
			this._wizPreloaded = false;
			loadStep = Promise.resolve(wizData);
		} else {
			loadStep = wiz.load();
		}
		return loadStep.then(function(freshData) {
			return wiz.render(freshData || wizData || {});
		}).then(function(mapNode) {
			var actions = E('div', { 'class': 'qa-page-actions' }, [
				E('button', {
					'class': 'btn cbi-button cbi-button-reset',
					'click': function() {
						['network', 'wireless', 'dhcp', 'uhttpd', 'firewall', 'luci', 'wizard', 'nginx'].forEach(function(p) {
							try { uci.unload(p); } catch (e) {}
						});
						self.switchTab('wizard');
					}
				}, _('Reset')),
				E('button', {
					'class': 'btn cbi-button cbi-button-save',
					'click': ui.createHandlerFn(self, function() {
						return wiz.handleSave().then(function(saved) {
							if (saved) {
								notifyToast(_('Saved'), _('Configuration saved to memory. Use Save & Apply to commit.'), 'info', 5000);
								self.refreshPendingCount();
							}
						});
					})
				}, _('Save')),
				E('button', {
					'class': 'btn cbi-button cbi-button-apply important',
					'click': ui.createHandlerFn(self, function(ev) {
						return wiz.handleSaveApply(ev, '1').then(function() {
							self.refreshPendingCount();
						});
					})
				}, _('Save & Apply'))
			]);

			return E('div', {}, [mapNode, actions]);
		});
	},

	// ------------------------------------------------------------------------
	// Tab 2: Dashboard (Theme & Language Quick Switchers)
	// ------------------------------------------------------------------------
	handleThemeSwitch: function(themeName, themePath) {
		uci.load('luci').then(function() {
			var cur = String(uci.get('luci', 'main', 'mediaurlbase') || '').replace(/\/+$/, '');
			var nb = String(themePath || ('/luci-static/' + themeName)).replace(/\/+$/, '');
			if (cur === nb) {
				notifyToast(_('Theme'), _('Already using "%s".').format(themeName), 'info', 3000);
				return;
			}
			notifyToast(_('Theme'), _('Applying "%s"...').format(themeName), 'info', 5000);
			uci.set('luci', 'main', 'mediaurlbase', nb);
			return uci.save().then(function() {
				return ui.changes.apply(false);
			}).then(function() {
				setTimeout(function() { window.location.reload(); }, 400);
			});
		}).catch(function(err) {
			notifyToast(_('Theme Error'), (err && err.message) ? err.message : String(err), 'danger');
		});
	},

	handleLanguageSwitch: function(langCode, langLabel) {
		uci.load('luci').then(function() {
			var cur = uci.get('luci', 'main', 'lang') || 'auto';
			var isSame = (cur === 'auto') ? (langCode === 'auto') : (langCode !== 'auto' && canonLangCode(cur) === canonLangCode(langCode));
			if (isSame && cur === langCode) {
				notifyToast(_('Language'), _('Already set.'), 'info', 3000);
				return;
			}
			var label = langLabel || LANG_NAMES[langCode] || langCode;
			notifyToast(_('Language'), _('Switching to %s...').format(label), 'info', 5000);
			uci.set('luci', 'main', 'lang', langCode);
			return uci.save().then(function() {
				return ui.changes.apply(false);
			}).then(function() {
				setTimeout(function() { window.location.reload(); }, 400);
			});
		}).catch(function(err) {
			notifyToast(_('Language Error'), (err && err.message) ? err.message : String(err), 'danger');
		});
	},

	runCommand: function(cmd, label, outputContainer) {
		return this.callSystemCommand('/bin/sh', ['-c', cmd]).then(function(r) {
			var out = (r && r.stdout) ? r.stdout : '';
			if (r && r.stderr) out += (out ? '\n' : '') + '[stderr]\n' + r.stderr;
			var failed = (r && r.code != null && r.code !== 0);
			if (!out.trim()) out = failed ? _('(no output)') : _('Done.');
			if (failed) out = _('[exit code %s]').format(r.code) + '\n' + out;

			if (outputContainer) {
				outputContainer.style.display = 'block';
				outputContainer.textContent = out;
			} else {
				var pre = E('pre', { 'class': 'qa-console', 'style': 'max-height:60vh;margin:0;' }, out);
				notifyToast(
					failed ? _('%s — exit %s').format(label, r.code) : _('%s Done').format(label),
					pre,
					failed ? 'warning' : 'info'
				);
			}
			return r;
		});
	},

	moveItem: function(section, name, direction) {
		var secs = (uci.sections('quickactions', section) || []).slice();
		if (secs.length < 2) return Promise.resolve();
		secs.sort(function(a, b) { return (parseInt(a.order, 10) || 999) - (parseInt(b.order, 10) || 999); });
		var idx = -1;
		for (var i = 0; i < secs.length; i++) {
			if (secs[i]['.name'] === name) { idx = i; break; }
		}
		if (idx < 0) return Promise.resolve();
		var target = direction === 'up' ? idx - 1 : idx + 1;
		if (target < 0 || target >= secs.length) return Promise.resolve();

		secs.forEach(function(s, i) { uci.set('quickactions', s['.name'], 'order', String((i + 1) * 10)); });
		uci.set('quickactions', secs[idx]['.name'], 'order', String((target + 1) * 10));
		uci.set('quickactions', secs[target]['.name'], 'order', String((idx + 1) * 10));

		var self = this;
		return uci.save().then(function() {
			self.refreshPendingCount();
			notifyToast(_('Reordered'), (direction === 'up' ? _('%s moved up') : _('%s moved down')).format(name), 'info', 3000);
		});
	},

	renderQuickPanel: function(openConfig) {
		var self = this;
		var currentMediaUrl = String(uci.get('luci', 'main', 'mediaurlbase') || '').replace(/\/+$/, '').toLowerCase();
		var currentLang = uci.get('luci', 'main', 'lang') || 'auto';

		// 1. Compact Appearance & Language Switcher Card
		var themeRow = E('div', { 'style': 'display:flex;align-items:center;gap:8px;flex-wrap:wrap;' }, [
			E('strong', { 'style': 'min-width:110px;' }, _('Theme Switcher:'))
		]);
		if (this.installedThemes.length === 0) {
			themeRow.appendChild(E('span', { 'style': 'color:var(--qa-muted);font-style:italic;' }, _('No themes detected')));
		} else {
			this.installedThemes.forEach(function(t) {
				var active = (currentMediaUrl === t.path.toLowerCase());
				themeRow.appendChild(E('button', {
					'class': 'btn cbi-button ' + (active ? 'cbi-button-action important' : 'cbi-button-neutral'),
					'style': 'padding:4px 12px;font-weight:600;',
					'click': function() { self.handleThemeSwitch(t.name, t.path); }
				}, t.name));
			});
		}

		var langRow = E('div', { 'style': 'display:flex;align-items:center;gap:8px;flex-wrap:wrap;padding-top:10px;margin-top:10px;border-top:1px solid var(--qa-border);' }, [
			E('strong', { 'style': 'min-width:110px;' }, _('Language Switcher:'))
		]);
		this.installedLanguages.forEach(function(item) {
			var active = (currentLang === 'auto')
				? (item.code === 'auto')
				: (item.code !== 'auto' && canonLangCode(currentLang) === canonLangCode(item.code));
			langRow.appendChild(E('button', {
				'class': 'btn cbi-button ' + (active ? 'cbi-button-action important' : 'cbi-button-neutral'),
				'style': 'padding:4px 14px;font-weight:600;',
				'click': function() { self.handleLanguageSwitch(item.code, item.label); }
			}, item.label));
		});

		var appearanceCard = E('div', { 'class': 'qa-card' }, [themeRow, langRow]);

		// 2. Essential One-Tap Operations Card
		var secs = (uci.sections('quickactions', 'essential') || []).filter(function(s) {
			return self.hasWireless || s['.name'] !== 'wifi_toggle';
		});
		secs.sort(function(a, b) { return (parseInt(a.order, 10) || 999) - (parseInt(b.order, 10) || 999); });
		var essGrid = E('div', { 'style': 'display:grid;grid-template-columns:repeat(auto-fit,minmax(220px,1fr));gap:12px;' });

		if (secs.length === 0) {
			essGrid.appendChild(E('p', { 'style': 'grid-column:1/-1;color:var(--qa-muted);margin:0;' },
				_('No essential buttons configured. Expand "Customize Panel Buttons" below to add buttons.')));
		} else {
			secs.forEach(function(s, idx) {
				var cmd = s.command || '';
				var label = s.label || s['.name'];
				var icon = s.icon || '';
				var needsConfirm = s.confirm === '1';
				var isFirst = idx === 0, isLast = idx === secs.length - 1;
				var style = 'padding:12px 10px;font-weight:bold;cursor:pointer;text-align:center;' +
					'color:#ffffff;background:#1e90ff;box-shadow:0 3px 6px rgba(0,0,0,0.12);' +
					'word-wrap:break-word;white-space:normal;line-height:1.35;flex:1;';
				style += 'border-radius:8px;border:none;border-bottom:4px solid #197ad9;';

				var btn = E('button', { 'class': 'btn cbi-button', 'style': style, 'data-executing': 'false' },
					(icon ? icon + '  ' : '') + _(label));
				btn.addEventListener('click', function() {
					if (btn.getAttribute('data-executing') === 'true') return;
					if (!cmd) { notifyToast(_('Error'), _('No command'), 'danger'); return; }
					if (needsConfirm && !confirm(_('Confirm: %s\n\nCommand:\n%s\n\nProceed?').format(_(label), cmd))) return;
					btn.setAttribute('data-executing', 'true');
					btn.style.opacity = '0.55';
					notifyToast(_('Running'), _(label) + '...', 'info', 5000);
					self.runCommand(cmd, _(label)).then(function() {
						btn.setAttribute('data-executing', 'false');
						btn.style.opacity = '1';
					}).catch(function(err) {
						btn.setAttribute('data-executing', 'false');
						btn.style.opacity = '1';
						notifyToast(_('Failed'), (err && err.message) ? err.message : String(err), 'danger');
					});
				});

				var upBtn = E('button', {
					'class': 'btn cbi-button',
					'style': 'padding:2px 6px;font-size:0.72em;line-height:1;',
					'title': _('Move up'),
					'disabled': isFirst ? 'disabled' : null,
					'click': function() {
						if (!isFirst) self.moveItem('essential', s['.name'], 'up').then(function() { self.switchTab('dashboard'); });
					}
				}, '▲');
				var downBtn = E('button', {
					'class': 'btn cbi-button',
					'style': 'padding:2px 6px;font-size:0.72em;line-height:1;',
					'title': _('Move down'),
					'disabled': isLast ? 'disabled' : null,
					'click': function() {
						if (!isLast) self.moveItem('essential', s['.name'], 'down').then(function() { self.switchTab('dashboard'); });
					}
				}, '▼');

				essGrid.appendChild(E('div', { 'style': 'display:flex;gap:5px;align-items:stretch;' }, [
					btn,
					E('div', { 'style': 'display:flex;flex-direction:column;gap:2px;' }, [upBtn, downBtn])
				]));
			});
		}

		var essentialCard = E('div', { 'class': 'qa-card' }, [
			E('h3', { 'style': 'margin:0 0 12px 0;font-size:1.05em;' }, _('Essential')),
			essGrid
		]);

		// 3. Two-Column Row: Quick Navigation Shortcuts + Change Root Password
		var shortcutSecs = (uci.sections('quickactions', 'shortcut') || []).slice();
		shortcutSecs.sort(function(a, b) { return (parseInt(a.order, 10) || 999) - (parseInt(b.order, 10) || 999); });
		var shortcutBody;
		if (!shortcutSecs.length) {
			shortcutBody = E('p', { 'style': 'color:var(--qa-muted);margin:0;' }, _('No shortcuts.'));
		} else {
			shortcutBody = E('div', { 'style': 'display:grid;grid-template-columns:repeat(auto-fit,minmax(170px,1fr));gap:10px;' });
			shortcutSecs.forEach(function(s, idx) {
				var path = s.path || '', label = s.label || s['.name'], icon = s.icon || '';
				var isFirst = idx === 0, isLast = idx === shortcutSecs.length - 1;
				var navBtn = E('button', {
					'class': 'btn cbi-button',
					'style': 'padding:9px 10px;font-weight:600;flex:1;',
					'click': function() { if (path) window.location.href = buildLuciUrl(path); }
				}, (icon ? icon + '  ' : '') + _(label));
				var upBtn = E('button', {
					'class': 'btn cbi-button',
					'style': 'padding:2px 6px;font-size:0.72em;line-height:1;',
					'disabled': isFirst ? 'disabled' : null,
					'click': function() { if (!isFirst) self.moveItem('shortcut', s['.name'], 'up').then(function() { self.switchTab('dashboard'); }); }
				}, '▲');
				var downBtn = E('button', {
					'class': 'btn cbi-button',
					'style': 'padding:2px 6px;font-size:0.72em;line-height:1;',
					'disabled': isLast ? 'disabled' : null,
					'click': function() { if (!isLast) self.moveItem('shortcut', s['.name'], 'down').then(function() { self.switchTab('dashboard'); }); }
				}, '▼');
				shortcutBody.appendChild(E('div', { 'style': 'display:flex;gap:5px;align-items:stretch;' }, [
					navBtn,
					E('div', { 'style': 'display:flex;flex-direction:column;gap:2px;' }, [upBtn, downBtn])
				]));
			});
		}

		var shortcutCard = E('div', { 'class': 'qa-card', 'style': 'flex:1 1 340px;margin-bottom:0;' }, [
			E('h3', { 'style': 'margin:0 0 12px 0;font-size:1.05em;' }, _('Quick Navigation Shortcuts')),
			shortcutBody
		]);

		var pwCard = E('div', { 'class': 'qa-card', 'style': 'flex:1 1 320px;margin-bottom:0;' }, [
			E('h3', { 'style': 'margin:0 0 12px 0;font-size:1.05em;' }, _('Change Root Password')),
			E('div', { 'style': 'display:flex;gap:10px;flex-wrap:wrap;align-items:flex-end;' }, [
				E('div', { 'style': 'flex:1 1 140px;' }, [
					E('label', { 'style': 'display:block;font-size:0.86em;color:var(--qa-muted);margin-bottom:4px;' }, _('New Password')),
					E('input', { 'id': 'qa-pw', 'type': 'password', 'class': 'cbi-input-text', 'style': 'width:100%;' })
				]),
				E('div', { 'style': 'flex:1 1 140px;' }, [
					E('label', { 'style': 'display:block;font-size:0.86em;color:var(--qa-muted);margin-bottom:4px;' }, _('Confirm Password')),
					E('input', { 'id': 'qa-pw2', 'type': 'password', 'class': 'cbi-input-text', 'style': 'width:100%;' })
				]),
				E('button', {
					'class': 'btn cbi-button cbi-button-action important',
					'click': function() {
						var p1 = document.getElementById('qa-pw').value;
						var p2 = document.getElementById('qa-pw2').value;
						if (!p1 || p1.length < 4) { notifyToast(_('Error'), _('Password too short.'), 'danger'); return; }
						if (p1 !== p2) { notifyToast(_('Error'), _('Passwords do not match.'), 'danger'); return; }
						if (!confirm(_('Change root password?'))) return;
						self.callSetPassword('root', p1).then(function() {
							document.getElementById('qa-pw').value = '';
							document.getElementById('qa-pw2').value = '';
							notifyToast(_('Success'), _('Password changed successfully.'), 'info', 5000);
						}).catch(function(err) {
							notifyToast(_('Failed'), (err && err.message) ? err.message : String(err), 'danger');
						});
					}
				}, _('Change Password'))
			])
		]);

		var splitRow = E('div', { 'style': 'display:flex;gap:16px;flex-wrap:wrap;margin-bottom:16px;' }, [
			shortcutCard,
			pwCard
		]);

		// 4. Domain Quick Redirects (Shortcuts — shown when Nginx UCI is available) + Panel Button Customizer
		return Promise.all([
			self.hasNginx
				? L.resolveDefault(uci.load('wizard'), null).then(function() { return self.renderShortcutsForm(); })
				: Promise.resolve(null),
			self.renderConfigForm()
		]).then(function(subNodes) {
			var scFormNode = subNodes[0];
			var cfgNode = subNodes[1];
			var domainShortcutsCard = null;

			if (scFormNode) {
				domainShortcutsCard = E('div', { 'class': 'qa-card' }, [
					scFormNode,
					E('div', { 'class': 'qa-page-actions' }, [
						E('button', {
							'class': 'btn cbi-button cbi-button-reset',
							'click': function() {
								if (!confirm(_('Discard unsaved changes to this tab?'))) return;
								try { uci.unload('wizard'); } catch (e) {}
								L.resolveDefault(uci.load('wizard'), null).then(function() {
									self.switchTab('dashboard');
								});
							}
						}, _('Reset')),
						E('button', {
							'class': 'btn cbi-button cbi-button-save',
							'click': ui.createHandlerFn(self, function() {
								return self.shortcutsMap.save().then(function() {
									self.refreshPendingCount();
									self.switchTab('dashboard');
									notifyToast(_('Saved'), _('Configuration saved to memory. Use Save & Apply to commit.'), 'info', 4000);
								});
							})
						}, _('Save')),
						E('button', {
							'class': 'btn cbi-button cbi-button-apply important',
							'click': ui.createHandlerFn(self, function() {
								return self.shortcutsMap.save().then(function() {
									return ui.changes.apply(false);
								}).then(function() {
									self.refreshPendingCount();
									self.switchTab('dashboard');
								});
							})
						}, _('Save & Apply'))
					])
				]);
			}

			var cfgDetails = E('details', {
				'class': 'qa-card',
				'open': openConfig ? 'open' : null
			}, [
				E('summary', { 'style': 'cursor:pointer;font-weight:700;color:var(--qa-accent);user-select:none;' },
					'⚙️ ' + _('Customize Panel Buttons')),
				E('div', { 'style': 'padding-top:12px;' }, [
					cfgNode,
					E('div', { 'class': 'qa-page-actions' }, [
						E('button', {
							'class': 'btn cbi-button cbi-button-reset',
							'click': function() {
								if (!confirm(_('Discard unsaved changes to this tab?'))) return;
								try { uci.unload('quickactions'); } catch (e) {}
								L.resolveDefault(uci.load('quickactions'), null).then(function() {
									self.switchTab('dashboard/config');
								});
							}
						}, _('Reset')),
						E('button', {
							'class': 'btn cbi-button cbi-button-save',
							'click': ui.createHandlerFn(self, function() {
								return self.configMap.save().then(function() {
									self.refreshPendingCount();
									self.switchTab('dashboard/config');
									notifyToast(_('Saved'), _('Configuration saved to memory. Use Save & Apply to commit.'), 'info', 4000);
								});
							})
						}, _('Save')),
						E('button', {
							'class': 'btn cbi-button cbi-button-apply important',
							'click': ui.createHandlerFn(self, function() {
								return self.configMap.save().then(function() {
									return ui.changes.apply(false);
								}).then(function() {
									self.refreshPendingCount();
									self.switchTab('dashboard');
								});
							})
						}, _('Save & Apply'))
					])
				])
			]);

			var cards = [appearanceCard, essentialCard, splitRow];
			if (domainShortcutsCard)
				cards.push(domainShortcutsCard);
			cards.push(cfgDetails);
			return E('div', {}, cards);
		});
	},

	renderShortcutsForm: function() {
		var m = new form.Map('wizard');
		var ss = m.section(form.GridSection, 'shortcuts', _('Shortcuts'),
			_('For example, set the shortcut "g" for https://google.com, then enter "g/" in any browser on this LAN to jump directly to google.com.'));
		ss.addremove = true;
		ss.anonymous = true;
		ss.sortable = true;

		var o_sc = ss.option(form.Value, 'shortcut', _('Shortcut'));
		o_sc.rmempty = false;
		o_sc.placeholder = 'g';
		o_sc.validate = function(section_id, value) {
			if (!value) return _('Shortcut phrase cannot be empty');
			if (!/^[a-zA-Z0-9_-]+$/.test(value))
				return _('Only alphanumeric characters, dashes and underscores are allowed');
			return true;
		};

		var o_url = ss.option(form.Value, 'to_url', _('Target URL'));
		o_url.rmempty = false;
		o_url.placeholder = 'https://example.com';
		o_url.validate = function(section_id, value) {
			if (value && /^https?:\/\/.+/i.test(value))
				return true;
			return _('Please enter a valid URL starting with http:// or https://');
		};

		var o_comm = ss.option(form.Value, 'comments', _('Comments'));
		o_comm.optional = true;
		o_comm.placeholder = _('Optional');

		this.shortcutsMap = m;
		return m.render();
	},

	// ------------------------------------------------------------------------
	// Wireless Quick Edit (Sub-view inside Network & Wireless Hub)
	// ------------------------------------------------------------------------
	wirelessQuickEdit: function(sid) {
		var self = this;
		var dev = uci.get('wireless', sid, 'device') || '';
		var ssid = uci.get('wireless', sid, 'ssid') || '';
		var enc = uci.get('wireless', sid, 'encryption') || 'psk2';
		var key = uci.get('wireless', sid, 'key') || uci.get('wireless', sid, 'key1') || '';
		var net = uci.get('wireless', sid, 'network') || '';
		var isolate = uci.get('wireless', sid, 'isolate') === '1';
		var disabled = uci.get('wireless', sid, 'disabled') === '1';

		var ssidEl = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'value': ssid, 'style': 'width:100%;' });
		var encSel = E('select', { 'class': 'cbi-input-select', 'style': 'width:100%;' });
		[
			['psk2', 'WPA2-PSK'],
			['sae', 'WPA3-SAE'],
			['sae-mixed', _('WPA2/WPA3 mixed')],
			['psk-mixed', _('WPA/WPA2 mixed')],
			['psk', 'WPA-PSK'],
			['owe', _('OWE (enhanced open)')],
			['none', _('Open')]
		].forEach(function(o) {
			var opt = E('option', { 'value': o[0] }, o[1]);
			if (o[0] === enc) opt.selected = true;
			encSel.appendChild(opt);
		});
		var keyEl = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'value': key, 'style': 'width:100%;font-family:monospace;' });

		var netSel = E('select', { 'class': 'cbi-input-select', 'style': 'width:100%;' });
		var netOpts = (uci.sections('network', 'interface') || []).map(function(s) { return s['.name']; });
		if (net && netOpts.indexOf(net) === -1) netOpts.push(net);
		netOpts.sort();
		netOpts.forEach(function(n) {
			var opt = E('option', { 'value': n }, n);
			if (n === net) opt.selected = true;
			netSel.appendChild(opt);
		});

		var enCb = E('input', { 'type': 'checkbox' });
		enCb.checked = !disabled;
		var isoCb = E('input', { 'type': 'checkbox' });
		isoCb.checked = isolate;

		function gather() {
			if (encSel.value !== 'none' && encSel.value !== 'owe' && keyEl.value && (keyEl.value.length < 8 || keyEl.value.length > 64)) {
				notifyToast(_('Error'), _('Wireless key must be between 8 and 64 characters long'), 'danger');
				return false;
			}
			uci.set('wireless', sid, 'ssid', ssidEl.value.trim());
			uci.set('wireless', sid, 'encryption', encSel.value);
			if (encSel.value === 'none' || encSel.value === 'owe' || !keyEl.value) {
				safeUnset('wireless', sid, 'key');
				safeUnset('wireless', sid, 'key1');
			} else {
				uci.set('wireless', sid, 'key', keyEl.value);
			}
			if (netSel.value) uci.set('wireless', sid, 'network', netSel.value);
			uci.set('wireless', sid, 'isolate', isoCb.checked ? '1' : '0');
			uci.set('wireless', sid, 'disabled', enCb.checked ? '0' : '1');

			var owner = uci.get('wireless', sid, 'guest_owner');
			if (owner && uci.get('guestwifi', owner)) {
				uci.set('guestwifi', owner, 'ssid', ssidEl.value.trim());
				uci.set('guestwifi', owner, 'encryption', encSel.value);
				if (encSel.value !== 'none' && encSel.value !== 'owe')
					uci.set('guestwifi', owner, 'password', keyEl.value);
				uci.set('guestwifi', owner, 'isolate', isoCb.checked ? '1' : '0');
				uci.set('guestwifi', owner, 'enable', enCb.checked ? '1' : '0');
			}
			return true;
		}

		ui.showModal(_('Edit wireless: %s').format(ssid || sid), [
			E('div', { 'style': 'margin-bottom:10px;' }, [E('label', { 'style': 'display:block;margin-bottom:4px;font-weight:600;' }, _('SSID')), ssidEl]),
			E('div', { 'style': 'margin-bottom:10px;' }, [E('label', { 'style': 'display:block;margin-bottom:4px;font-weight:600;' }, _('Security')), encSel]),
			E('div', { 'style': 'margin-bottom:10px;' }, [E('label', { 'style': 'display:block;margin-bottom:4px;font-weight:600;' }, _('Password')), keyEl]),
			E('div', { 'style': 'margin-bottom:10px;' }, [E('label', { 'style': 'display:block;margin-bottom:4px;font-weight:600;' }, _('Network interface')), netSel]),
			E('div', { 'style': 'margin-bottom:8px;display:flex;align-items:center;gap:8px;' }, [enCb, E('span', {}, _('Enabled'))]),
			E('div', { 'style': 'margin-bottom:10px;display:flex;align-items:center;gap:8px;' }, [isoCb, E('span', {}, _('Client isolation'))]),
			E('div', { 'style': 'font-size:0.84em;color:var(--qa-muted);' }, _('Device: %s').format(dev + ' (' + getRadioBand(dev) + ')')),
			E('div', { 'class': 'right', 'style': 'margin-top:16px;display:flex;gap:8px;justify-content:flex-end;' }, [
				E('button', { 'class': 'btn cbi-button', 'click': ui.hideModal }, _('Cancel')),
				E('button', {
					'class': 'btn cbi-button cbi-button-save',
					'click': function() {
						if (!gather()) return;
						uci.save().then(function() {
							ui.hideModal();
							self.refreshPendingCount();
							self.switchTab('network/wireless');
							notifyToast(_('Saved'), _('Saved to memory. Use Save & Apply to commit.'), 'info', 4000);
						});
					}
				}, _('Save')),
				E('button', {
					'class': 'btn cbi-button cbi-button-apply important',
					'click': function() {
						if (!gather()) return;
						uci.save().then(function() {
							ui.hideModal();
							return ui.changes.apply(false);
						}).then(function() {
							self.refreshPendingCount();
							self.switchTab('network/wireless');
						});
					}
				}, _('Save & Apply'))
			])
		]);
	},

	renderWirelessOverview: function() {
		var self = this;
		return Promise.all([
			L.resolveDefault(uci.load('wireless'), null),
			L.resolveDefault(uci.load('network'), null),
			L.resolveDefault(uci.load('guestwifi'), null)
		]).then(function() {
			var ifaces = uci.sections('wireless', 'wifi-iface') || [];
			var wifiContent;
			if (!ifaces.length) {
				wifiContent = E('p', { 'style': 'color:var(--qa-muted);margin:0;' }, _('No wireless interfaces found.'));
			} else {
				var table = E('table', { 'class': 'qa-table' }, [
					E('tr', {}, [
						E('th', {}, _('Status')),
						E('th', {}, _('Radio')),
						E('th', {}, _('Mode')),
						E('th', {}, _('SSID')),
						E('th', {}, _('Security')),
						E('th', {}, _('Password')),
						E('th', {}, _('Attached network')),
						E('th', { 'style': 'text-align:right;' }, '')
					])
				]);
				ifaces.forEach(function(w) {
					var sid = w['.name'];
					var disabled = (w.disabled === '1');
					var key = w.key || w.key1 || '';
					var keyShown = key ? (key.length > 6 ? key.slice(0, 2) + '••••' + key.slice(-2) : '••••') : '—';
					table.appendChild(E('tr', {}, [
						E('td', {}, E('span', { 'class': 'gw-badge ' + (disabled ? 'gw-badge-off' : 'gw-badge-on') },
							disabled ? _('disabled') : _('enabled'))),
						E('td', {}, (w.device || '—') + (w.device ? ' (' + getRadioBand(w.device) + ')' : '')),
						E('td', {}, w.mode || 'ap'),
						E('td', {}, w.ssid || '—'),
						E('td', {}, w.encryption || '—'),
						E('td', { 'style': 'font-family:monospace;' }, keyShown),
						E('td', {}, w.network || '—'),
						E('td', { 'style': 'text-align:right;' }, E('button', {
							'class': 'btn cbi-button',
							'style': 'padding:3px 12px;font-size:0.85em;',
							'click': function() { self.wirelessQuickEdit(sid); }
						}, _('Edit')))
					]));
				});
				wifiContent = E('div', { 'style': 'overflow-x:auto;' }, [table]);
			}

			return E('div', { 'class': 'qa-card' }, [
				E('h3', { 'style': 'margin:0 0 8px 0;font-size:1.05em;' }, _('Wireless Quick Edit')),
				E('p', { 'style': 'color:var(--qa-muted);font-size:0.9em;margin:0 0 12px 0;' },
					_('Change SSID, security, password, or attach a network interface — for every wireless interface on every radio (master / client / mesh / guest / iot).')),
				wifiContent
			]);
		});
	},

	// ------------------------------------------------------------------------
	// Tab 5: Services (Interactive LuCI 25.12 RPC Service Manager)
	// ------------------------------------------------------------------------
	renderServices: function() {
		var self = this;
		var filterText = '';
		var filterState = 'all';
		var tableWrap = E('div', { 'style': 'overflow-x:auto;' }, [
			E('p', { 'style': 'color:var(--qa-muted);' }, _('Loading...'))
		]);
		var outConsole = E('pre', { 'class': 'qa-console', 'style': 'display:none;' });

		var searchInput = E('input', {
			'type': 'text',
			'class': 'cbi-input-text',
			'placeholder': _('e.g. dnsmasq, firewall, uhttpd'),
			'style': 'max-width:280px;'
		});
		var stateSelect = E('select', { 'class': 'cbi-input-select', 'style': 'max-width:180px;' }, [
			E('option', { 'value': 'all' }, _('All')),
			E('option', { 'value': 'running' }, _('Running')),
			E('option', { 'value': 'enabled' }, _('Enabled Services')),
			E('option', { 'value': 'disabled' }, _('Disabled Services'))
		]);

		var cachedInitList = {};
		function renderRows() {
			var names = Object.keys(cachedInitList).sort(function(a, b) {
				var ia = cachedInitList[a].index != null ? cachedInitList[a].index : 999;
				var ib = cachedInitList[b].index != null ? cachedInitList[b].index : 999;
				return (ia - ib) || a.localeCompare(b);
			});

			var filtered = names.filter(function(name) {
				var info = cachedInitList[name] || {};
				if (filterText && name.toLowerCase().indexOf(filterText) === -1)
					return false;
				if (filterState === 'running' && !info.running)
					return false;
				if (filterState === 'enabled' && !info.enabled)
					return false;
				if (filterState === 'disabled' && info.enabled)
					return false;
				return true;
			});

			if (!filtered.length) {
				dom.content(tableWrap, E('p', { 'style': 'color:var(--qa-muted);padding:8px 0;' }, _('(none)')));
				return;
			}

			var table = E('table', { 'class': 'qa-table' }, [
				E('tr', {}, [
					E('th', {}, _('Start priority')),
					E('th', {}, _('Service Name')),
					E('th', {}, _('Enabled')),
					E('th', {}, _('Status')),
					E('th', { 'style': 'text-align:right;' }, _('Actions'))
				])
			]);

			filtered.forEach(function(name) {
				var info = cachedInitList[name] || {};
				var doAct = function(act) {
					notifyToast(_('Running'), name + ': ' + act, 'info', 3000);
					self.callSetInitAction(name, act).then(function() {
						return reloadList();
					}).catch(function(err) {
						notifyToast(_('Failed'), (err && err.message) ? err.message : String(err), 'danger');
					});
				};

				table.appendChild(E('tr', {}, [
					E('td', { 'style': 'color:var(--qa-muted);font-family:monospace;' }, info.index != null ? String(info.index) : '—'),
					E('td', {}, E('strong', {}, name)),
					E('td', {}, E('button', {
						'class': 'btn cbi-button ' + (info.enabled ? 'cbi-button-apply' : 'cbi-button-neutral'),
						'style': 'padding:2px 10px;font-size:0.82em;',
						'click': function() { doAct(info.enabled ? 'disable' : 'enable'); }
					}, info.enabled ? _('Enabled') : _('disabled'))),
					E('td', {}, E('span', { 'class': 'gw-badge ' + (info.running ? 'gw-badge-on' : 'gw-badge-off') },
						info.running ? _('ON') : _('OFF'))),
					E('td', { 'style': 'text-align:right;white-space:nowrap;' }, [
						E('button', { 'class': 'btn cbi-button cbi-button-action', 'style': 'padding:2px 10px;font-size:0.82em;margin-right:4px;', 'click': function() { doAct('start'); } }, _('Start')),
						E('button', { 'class': 'btn cbi-button', 'style': 'padding:2px 10px;font-size:0.82em;margin-right:4px;', 'click': function() { doAct('restart'); } }, _('Restart')),
						E('button', { 'class': 'btn cbi-button cbi-button-negative', 'style': 'padding:2px 10px;font-size:0.82em;', 'click': function() { doAct('stop'); } }, _('Stop'))
					])
				]));
			});
			dom.content(tableWrap, table);
		}

		function reloadList() {
			return self.callInitStatus().then(function(list) {
				cachedInitList = list || {};
				renderRows();
			});
		}

		searchInput.addEventListener('input', function() {
			filterText = searchInput.value.trim().toLowerCase();
			renderRows();
		});
		stateSelect.addEventListener('change', function() {
			filterState = stateSelect.value;
			renderRows();
		});

		reloadList();

		return E('div', {}, [
			E('div', { 'class': 'qa-card' }, [
				E('div', { 'style': 'display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:10px;margin-bottom:12px;' }, [
					E('h3', { 'style': 'margin:0;font-size:1.05em;' }, _('Service Mode Applier')),
					E('div', { 'style': 'display:flex;gap:8px;flex-wrap:wrap;align-items:center;' }, [
						searchInput,
						stateSelect,
						E('button', { 'class': 'btn cbi-button', 'click': reloadList }, _('↻ Refresh')),
						E('button', {
							'class': 'btn cbi-button cbi-button-neutral',
							'click': function() { self.runCommand('ubus list | sort', _('All ubus services'), outConsole); }
						}, _('Active ubus Services'))
					])
				]),
				outConsole,
				tableWrap
			])
		]);
	},

	// ------------------------------------------------------------------------
	// Tab 6: Logs (Inline Console + Persistent Log Level)
	// ------------------------------------------------------------------------
	renderLogs: function() {
		var self = this;
		var levels = [
			{ v: '8', label: _('Debug (8)') }, { v: '7', label: _('Info (7)') }, { v: '6', label: _('Notice (6)') },
			{ v: '5', label: _('Warning (5)') }, { v: '4', label: _('Error (4)') }, { v: '3', label: _('Critical (3)') },
			{ v: '2', label: _('Alert (2)') }, { v: '1', label: _('Emergency (1)') }, { v: '0', label: _('Silent (0)') }
		];
		var sysSecs = uci.sections('system', 'system') || [];
		var sysSid = sysSecs.length ? sysSecs[0]['.name'] : '@system[0]';
		var current = String(uci.get('system', sysSid, 'log_level') || uci.get_first('system', 'system', 'log_level') || '5');

		var select = E('select', { 'id': 'qa-log-level', 'class': 'cbi-input-select', 'style': 'min-width:200px;' });
		levels.forEach(function(l) {
			var opt = E('option', { 'value': l.v }, l.label);
			if (l.v === current) opt.selected = true;
			select.appendChild(opt);
		});

		var logConsole = E('pre', { 'class': 'qa-console', 'style': 'min-height:320px;' }, _('Loading...'));
		var activeCmd = 'logread | tail -n 100';

		function loadLog(cmd, title) {
			activeCmd = cmd;
			logConsole.textContent = _('Loading...');
			return self.runCommand(cmd, title, logConsole);
		}

		setTimeout(function() { loadLog(activeCmd, _('Last 100 log lines')); }, 0);

		return E('div', {}, [
			E('div', { 'class': 'qa-card' }, [
				E('h3', { 'style': 'margin:0 0 8px 0;font-size:1.05em;' }, _('System Log Level')),
				E('p', { 'style': 'color:var(--qa-muted);font-size:0.9em;margin:0 0 12px 0;' }, _('Current: %s. Lower = fewer logs.').format(current)),
				E('div', { 'style': 'display:flex;gap:8px;flex-wrap:wrap;align-items:center;' }, [
					select,
					E('button', {
						'class': 'btn cbi-button cbi-button-action important',
						'click': function() {
							var v = select.value;
							uci.set('system', sysSid, 'log_level', v);
							uci.save().then(function() {
								return ui.changes.apply(false);
							}).then(function() {
								notifyToast(_('Done'), _('Log level set to %s — reloading service...').format(v), 'info', 4000);
							});
						}
					}, _('Apply')),
					E('button', {
						'class': 'btn cbi-button cbi-button-neutral',
						'click': function() {
							self.runCommand('/etc/init.d/cron restart && logger -t cron "cron restarted"', _('Restart cron')).then(function() {
								loadLog(activeCmd, _('Log Viewer'));
							});
						}
					}, _('Restart Cron'))
				])
			]),
			E('div', { 'class': 'qa-card' }, [
				E('div', { 'style': 'display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:8px;margin-bottom:8px;' }, [
					E('h3', { 'style': 'margin:0;font-size:1.05em;' }, _('Log Viewer')),
					E('div', { 'style': 'display:flex;gap:6px;flex-wrap:wrap;' }, [
						E('button', { 'class': 'btn cbi-button', 'click': function() { loadLog('logread | tail -n 100', _('Last 100 log lines')); } }, _('Last 100 lines')),
						E('button', { 'class': 'btn cbi-button', 'click': function() { loadLog('logread | grep -iE "err|warn|fail|crit" | tail -n 80', _('Errors')); } }, _('Errors only')),
						E('button', { 'class': 'btn cbi-button', 'click': function() { loadLog('logread | grep -i cron | tail -n 60', _('Recent cron log')); } }, _('Show Recent Cron Log')),
						E('button', { 'class': 'btn cbi-button', 'click': function() { loadLog('dmesg | tail -n 100', _('Kernel messages')); } }, _('Kernel (dmesg)')),
						E('button', {
							'class': 'btn cbi-button cbi-button-neutral',
							'click': function() {
								var blob = new Blob([logConsole.textContent || ''], { type: 'text/plain' });
								var a = document.createElement('a');
								a.href = URL.createObjectURL(blob);
								a.download = 'openwrt-system.log';
								a.click();
							}
						}, _('Download Log'))
					])
				]),
				logConsole
			])
		]);
	},

	// ------------------------------------------------------------------------
	// Tab 7: Guest Wi-Fi (Inline, Zero-Iframe)
	// ------------------------------------------------------------------------
	renderGuestWifi: function() {
		var self = this;
		var gw = new GuestWifiModule();
		this.guestWifiInstance = gw;

		return gw.load().then(function() {
			return gw.render();
		}).then(function(node) {
			var actions = E('div', { 'class': 'qa-page-actions' }, [
				E('button', {
					'class': 'btn cbi-button cbi-button-reset',
					'click': function() {
						['guestwifi', 'network', 'wireless', 'dhcp', 'firewall'].forEach(function(p) {
							try { uci.unload(p); } catch (e) {}
						});
						self.switchTab('guestwifi');
					}
				}, _('Reset')),
				E('button', {
					'class': 'btn cbi-button cbi-button-save',
					'click': ui.createHandlerFn(self, function() {
						return gw.applyAll(gw.map).then(function() {
							self.refreshPendingCount();
							notifyToast(_('Saved'), _('Saved to memory. Use Save & Apply to commit.'), 'info', 4000);
						});
					})
				}, _('Save')),
				E('button', {
					'class': 'btn cbi-button cbi-button-apply important',
					'click': ui.createHandlerFn(self, function() {
						return gw.applyAll(gw.map).then(function() {
							return ui.changes.apply(false);
						}).then(function() {
							self.refreshPendingCount();
							self.switchTab('guestwifi');
						});
					})
				}, _('Save & Apply'))
			]);
			return E('div', {}, [node, actions]);
		});
	},



	// ------------------------------------------------------------------------
	// Tab 10: Task Plan
	// ------------------------------------------------------------------------
	addTaskPlanTypes: function(opt) {
		[
			['1',  _('Reboot System')],
			['2',  _('Power Off')],
			['3',  _('Restart Network')],
			['4',  _('Restart Samba')],
			['5',  _('Restart WAN')],
			['16', _('Restart LAN')],
			['6',  _('Stop WAN')],
			['7',  _('Drop Memory Caches')],
			['8',  _('Clean Temp Caches & Reboot')],
			['9',  _('Reconnect WAN if Offline')],
			['10', _('Reboot if Offline')],
			['11', _('Check & Restart MWAN3')],
			['13', _('Enable Wi-Fi')],
			['14', _('Disable Wi-Fi')],
			['12', _('Custom Script 1')],
			['15', _('Custom Script 2')]
		].forEach(function(item) { opt.value(item[0], item[1]); });
	},

	renderTaskPlan: function() {
		var self = this;
		return uci.load('taskplan').then(function() {
			var m = new form.Map('taskplan', _('Preset & Boot Tasks'),
				_('Scheduled and startup tasks. Presets include reboot, shutdown, network restart, memory cleanup, custom scripts.'));

			var ss = m.section(form.TableSection, 'stime', _('Scheduled Tasks'));
			ss.addremove = true;
			ss.anonymous = true;
			ss.sortable = true;
			ss.option(form.Value, 'remarks', _('Remarks'));
			var enable = ss.option(form.Flag, 'enable', _('Enable')); enable.rmempty = false; enable.default = '1';
			var stype = ss.option(form.ListValue, 'stype', _('Task Type'));
			self.addTaskPlanTypes(stype);
			stype.rmempty = false; stype.default = '1';
			var month = ss.option(form.Value, 'month', _('Month (1–12)')); month.rmempty = false; month.default = '*';
			var week = ss.option(form.Value, 'week', _('Weekday (0–6)')); week.rmempty = false; week.default = '*';
			var hour = ss.option(form.Value, 'hour', _('Hour (0–23)')); hour.rmempty = false; hour.default = '0';
			var minute = ss.option(form.Value, 'minute', _('Minute (0–59)')); minute.rmempty = false; minute.default = '0';

			var ls = m.section(form.TableSection, 'ltime', _('Startup Tasks'));
			ls.addremove = true; ls.anonymous = true; ls.sortable = true;
			ls.option(form.Value, 'remarks', _('Remarks'));
			var lenable = ls.option(form.Flag, 'enable', _('Enable')); lenable.rmempty = false; lenable.default = '1';
			var lstype = ls.option(form.ListValue, 'stype', _('Startup Type'));
			self.addTaskPlanTypes(lstype);
			lstype.rmempty = false; lstype.default = '7';
			var delay = ls.option(form.Value, 'delay', _('Startup Delay (seconds)')); delay.datatype = 'uinteger'; delay.rmempty = false; delay.default = '10';

			var gs = m.section(form.TypedSection, 'global', _('Custom Task Scripts'));
			gs.anonymous = true;
			var e1 = gs.option(form.TextValue, 'customscript', _('Edit Custom Script 1'), _('Shell commands executed for the "Custom Script 1" task type.'));
			e1.rows = 4; e1.optional = true;
			var e2 = gs.option(form.TextValue, 'customscript2', _('Edit Custom Script 2'), _('Shell commands executed for the "Custom Script 2" task type.'));
			e2.rows = 4; e2.optional = true;

			return m.render().then(function(formNode) {
				var logPath = '/etc/quickactions-taskplan/taskplan.log';
				var logArea = E('textarea', {
					'id': 'qa-tp-log',
					'readonly': 'readonly',
					'wrap': 'off',
					'class': 'qa-console',
					'style': 'width:100%;height:300px;resize:vertical;'
				});
				var reversed = false;

				function refreshLog() {
					return L.resolveDefault(fs.read(logPath), '').then(function(content) {
						var txt = content || '';
						if (reversed) txt = txt.split('\n').reverse().join('\n');
						logArea.value = txt;
						if (!reversed) logArea.scrollTop = logArea.scrollHeight;
					});
				}

				var logDetails = E('details', {
					'class': 'qa-card',
					'style': 'margin-top:16px;'
				}, [
					E('summary', {
						'style': 'cursor:pointer;font-weight:700;color:var(--qa-accent);user-select:none;',
						'click': function() { setTimeout(refreshLog, 50); }
					}, '📋 ' + _('Log Viewer')),
					E('div', { 'style': 'padding-top:12px;' }, [
						E('div', { 'style': 'margin-bottom:10px;display:flex;gap:8px;flex-wrap:wrap;' }, [
							E('button', { 'class': 'btn cbi-button', 'click': refreshLog }, _('Refresh')),
							E('button', { 'class': 'btn cbi-button', 'click': function() { reversed = !reversed; refreshLog(); } }, _('Reverse Order')),
							E('button', {
								'class': 'btn cbi-button cbi-button-neutral',
								'click': function() {
									L.resolveDefault(fs.read(logPath), '').then(function(c) {
										if (!c) { notifyToast(_('Empty'), _('Log is empty.'), 'info', 3000); return; }
										var blob = new Blob([c], { type: 'text/plain' });
										var a = document.createElement('a');
										a.href = URL.createObjectURL(blob);
										a.download = 'quickactions-taskplan.log';
										a.click();
									});
								}
							}, _('Download Log')),
							E('button', {
								'class': 'btn cbi-button cbi-button-negative',
								'click': function() {
									if (!confirm(_('Clear the task plan log?'))) return;
									fs.write(logPath, '').then(function() { notifyToast(_('Cleared'), _('Log cleared.'), 'info', 3000); refreshLog(); });
								}
							}, _('Clear Log'))
						]),
						logArea
					])
				]);

				return E('div', {}, [
					formNode,
					E('div', { 'class': 'qa-page-actions' }, [
						E('button', {
							'class': 'btn cbi-button cbi-button-apply important',
							'click': ui.createHandlerFn(self, function() {
								return m.save().then(function() {
									return ui.changes.apply(false);
								}).then(function() {
									self.refreshPendingCount();
								});
							})
						}, _('Save & Apply Scheduled Tasks'))
					]),
					logDetails
				]);
			});
		});
	},

	// ------------------------------------------------------------------------
	// Tab 11: Crontab (XSS-Free Preview + Live Crontab Manager)
	// ------------------------------------------------------------------------
	cwColors: {
		light: { minute: '#fdd2d6', hour: '#cfead1', day: '#ffd8ad', month: '#bbdefb', weekday: '#e1bee7' },
		dark:  { minute: '#5b2f35', hour: '#2f4732', day: '#4a3828', month: '#30475e', weekday: '#3a2f41' }
	},

	cwGetSelectedValues: function(selectId) {
		var sel = document.getElementById(selectId);
		if (!sel) return [];
		return Array.prototype.slice.call(sel.selectedOptions || []).map(function(o) { return o.value; });
	},

	cwNormalizeSelection: function(values) {
		if (!values || !values.length || values.indexOf('*') >= 0) return ['*'];
		var seen = {};
		values.forEach(function(v) { var n = parseInt(v, 10); if (!isNaN(n)) seen[n] = 1; });
		return Object.keys(seen).map(Number).sort(function(a, b) { return a - b; }).map(String);
	},

	cwCompressValues: function(values) {
		if (!values || !values.length) return '*';
		if (values.length === 1) return values[0];
		var nums = values.map(Number), parts = [], start = nums[0], prev = nums[0];
		for (var i = 1; i < nums.length; i++) {
			var cur = nums[i];
			if (cur === prev + 1) { prev = cur; continue; }
			parts.push(start === prev ? String(start) : (start + '-' + prev));
			start = prev = cur;
		}
		parts.push(start === prev ? String(start) : (start + '-' + prev));
		return parts.join(',');
	},

	cwBuildField: function(selectId, checkboxId) {
		var vals = this.cwNormalizeSelection(this.cwGetSelectedValues(selectId));
		if (checkboxId) {
			var cb = document.getElementById(checkboxId);
			if (cb && cb.checked) {
				var sel = vals[0];
				return (!sel || sel === '*' || sel === '0') ? '*' : ('*/' + sel);
			}
		}
		return (!vals.length || vals[0] === '*') ? '*' : this.cwCompressValues(vals);
	},

	cwDescribeCron: function(minute, hour, day, month, weekday, command) {
		var parts = [];
		if (minute !== '*') parts.push(_('minute: %s').format(minute));
		if (hour !== '*') parts.push(_('hour: %s').format(hour));
		if (day !== '*') parts.push(_('day: %s').format(day));
		if (month !== '*') parts.push(_('month: %s').format(month));
		if (weekday !== '*') parts.push(_('weekday: %s').format(weekday));
		if (!parts.length) return command ? _('Command "%s" will run every minute.').format(command) : '';
		return command ? (_('Command "%s" will run at').format(command) + ': ' + parts.join('; '))
		               : (_('Runs at') + ': ' + parts.join('; '));
	},

	cwUpdatePreview: function() {
		var minute  = this.cwBuildField('cw_minute', 'cw_minute_cb');
		var hour    = this.cwBuildField('cw_hour',   'cw_hour_cb');
		var day     = this.cwBuildField('cw_day',    'cw_day_cb');
		var month   = this.cwBuildField('cw_month');
		var weekday = this.cwBuildField('cw_weekday');
		var cmdEl   = document.getElementById('cw_command');
		var command = cmdEl ? cmdEl.value.replace(/[\r\n]+/g, ' ').trim() : '';

		var isDark = !!(document.documentElement && document.documentElement.getAttribute('data-darkmode') === 'true');
		var colors = isDark ? this.cwColors.dark : this.cwColors.light;
		var txtColor = isDark ? '#ffffff' : '#111111';

		function badgeNode(bg, text) {
			if (text === '*') return E('span', { 'style': 'margin-right:6px;' }, '*');
			return E('span', { 'class': 'cron-badge', 'style': 'background:' + bg + ';color:' + txtColor + ';' }, text);
		}

		var prev = document.getElementById('cw_preview');
		if (prev) {
			var nodes = [
				badgeNode(colors.minute, minute),
				badgeNode(colors.hour, hour),
				badgeNode(colors.day, day),
				badgeNode(colors.month, month),
				badgeNode(colors.weekday, weekday)
			];
			if (command)
				nodes.push(E('span', { 'class': 'cron-badge', 'style': 'background:#607d8b;color:#fff;' }, command));
			dom.content(prev, nodes);
		}

		var txt = document.getElementById('cw_preview_text');
		if (txt) txt.value = minute + ' ' + hour + ' ' + day + ' ' + month + ' ' + weekday + (command ? (' ' + command) : '');
		var hum = document.getElementById('cw_human');
		if (hum) hum.value = this.cwDescribeCron(minute, hour, day, month, weekday, command);
	},

	renderCrontabWizard: function() {
		var self = this;
		var existingWrap = E('div');

		function refreshExistingCron() {
			L.resolveDefault(fs.read('/etc/crontabs/root'), '').then(function(raw) {
				var lines = String(raw || '').replace(/\r\n/g, '\n').split('\n').filter(function(l) { return l.trim().length > 0; });
				if (!lines.length) {
					dom.content(existingWrap, E('p', { 'style': 'color:var(--qa-muted);' }, _('(empty)')));
					return;
				}
				var tbl = E('table', { 'class': 'qa-table' }, [
					E('tr', {}, [E('th', {}, '#'), E('th', {}, _('Crontab')), E('th', { 'style': 'text-align:right;' }, '')])
				]);
				lines.forEach(function(line, idx) {
					tbl.appendChild(E('tr', {}, [
						E('td', { 'style': 'color:var(--qa-muted);width:36px;' }, String(idx + 1)),
						E('td', { 'style': 'font-family:monospace;word-break:break-all;' }, line),
						E('td', { 'style': 'text-align:right;' }, E('button', {
							'class': 'btn cbi-button cbi-button-negative',
							'style': 'padding:2px 10px;font-size:0.82em;',
							'click': function() {
								if (!confirm(_('Delete this cron entry?\n\n%s').format(line))) return;
								var next = lines.filter(function(_, i) { return i !== idx; });
								fs.write('/etc/crontabs/root', next.length ? (next.join('\n') + '\n') : '').then(function() {
									return fs.exec('/etc/init.d/cron', ['reload']);
								}).then(refreshExistingCron);
							}
						}, _('Delete')))
					]));
				});
				dom.content(existingWrap, tbl);
			});
		}

		function genOpts(start, end, labels) {
			var opts = [E('option', { 'value': '*', 'selected': true }, '*')];
			if (labels) {
				for (var i = 0; i < labels.length; i++) opts.push(E('option', { 'value': String(start + i) }, labels[i]));
			} else {
				for (var j = start; j <= end; j++) opts.push(E('option', { 'value': String(j) }, String(j)));
			}
			return opts;
		}

		function cwSelect(id, opts, cbId, title) {
			var sel = E('select', { 'id': id, 'class': 'cron-multiselect', 'multiple': true, 'size': 8, 'change': function() { self.cwUpdatePreview(); } }, opts);
			var kids = [sel];
			if (cbId) {
				kids.push(E('label', { 'style': 'display:flex;align-items:center;gap:5px;margin-top:6px;font-size:12px;cursor:pointer;' }, [
					E('input', { 'type': 'checkbox', 'id': cbId, 'change': function() { self.cwUpdatePreview(); } }),
					E('span', {}, _('Step interval (*/N)'))
				]));
			}
			return E('div', { 'class': 'qa-card', 'style': 'padding:0;' }, [
				E('div', { 'class': id.replace('cw_', 'cron-') + '-head' }, title),
				E('div', { 'style': 'padding:8px;' }, kids)
			]);
		}

		var months = [_('January'), _('February'), _('March'), _('April'), _('May'), _('June'),
			_('July'), _('August'), _('September'), _('October'), _('November'), _('December')];
		var weekdays = [_('Sunday'), _('Monday'), _('Tuesday'), _('Wednesday'), _('Thursday'), _('Friday'), _('Saturday')];

		var grid = E('div', { 'style': 'display:grid;grid-template-columns:repeat(auto-fit,minmax(180px,1fr));gap:12px;margin-bottom:14px;' }, [
			cwSelect('cw_minute',  genOpts(0, 59), 'cw_minute_cb', _('Minute')),
			cwSelect('cw_hour',    genOpts(0, 23), 'cw_hour_cb',   _('Hour')),
			cwSelect('cw_day',     genOpts(1, 31), 'cw_day_cb',    _('Day')),
			cwSelect('cw_month',   genOpts(1, 12, months), null,   _('Month')),
			cwSelect('cw_weekday', genOpts(0, 6, weekdays), null,  _('Weekday'))
		]);

		refreshExistingCron();
		setTimeout(function() { self.cwUpdatePreview(); }, 0);

		return E('div', { 'class': 'cw-root' }, [
			E('h3', { 'style': 'margin:0 0 4px 0;' }, _('Graphical Crontab Configurator')),
			E('p', { 'style': 'color:var(--qa-muted);font-size:0.9em;margin:0 0 14px 0;' },
				_('Pick time units, type a command, preview the generated cron line, then add it.')),
			grid,
			E('div', { 'class': 'qa-card' }, [
				E('label', { 'style': 'font-weight:bold;display:block;margin-bottom:5px;' }, _('Command to execute:')),
				E('input', {
					'id': 'cw_command',
					'class': 'cbi-input-text',
					'style': 'width:100%;margin-bottom:12px;',
					'placeholder': '/usr/bin/quickactions-wifi-toggle',
					'input': function() { self.cwUpdatePreview(); }
				}),
				E('label', { 'style': 'font-weight:bold;display:block;margin-bottom:5px;' }, _('Preview:')),
				E('div', { 'id': 'cw_preview' }),
				E('label', { 'style': 'font-weight:bold;display:block;margin:12px 0 5px 0;' }, _('Description:')),
				E('textarea', { 'id': 'cw_human', 'readonly': true, 'class': 'cbi-input-textarea', 'style': 'width:100%;min-height:46px;font-size:0.86em;' }),
				E('label', { 'style': 'font-weight:bold;display:block;margin:12px 0 5px 0;' }, _('Generated cron entry:')),
				E('input', { 'id': 'cw_preview_text', 'readonly': true, 'class': 'cbi-input-text', 'style': 'width:100%;font-family:monospace;' }),
				E('div', { 'class': 'qa-page-actions' }, [
					E('button', {
						'class': 'btn cbi-button cbi-button-reset',
						'click': function() {
							['cw_minute', 'cw_hour', 'cw_day', 'cw_month', 'cw_weekday'].forEach(function(id) {
								var sel = document.getElementById(id);
								if (sel) Array.prototype.slice.call(sel.options).forEach(function(o) { o.selected = (o.value === '*'); });
							});
							document.getElementById('cw_command').value = '';
							['cw_minute_cb', 'cw_hour_cb', 'cw_day_cb'].forEach(function(id) { var e = document.getElementById(id); if (e) e.checked = false; });
							self.cwUpdatePreview();
						}
					}, _('Reset')),
					E('button', {
						'class': 'btn cbi-button cbi-button-apply important',
						'click': function() {
							var input = document.getElementById('cw_preview_text');
							var line = input ? input.value.replace(/[\r\n]+/g, ' ').trim() : '';
							if (!line || line.split(/\s+/).length < 6) {
								notifyToast(_('Error'), _('Please enter the command'), 'danger');
								return;
							}
							if (!confirm(_('Add this cron entry?\n\n%s').format(line))) return;
							L.resolveDefault(fs.read('/etc/crontabs/root'), '').then(function(content) {
								var cur = String(content || '').replace(/\r\n/g, '\n');
								var haystack = '\n' + cur + (cur.slice(-1) === '\n' ? '' : '\n');
								if (haystack.indexOf('\n' + line + '\n') >= 0) {
									notifyToast(_('Duplicate'), _('This entry already exists'), 'info', 4000);
									return;
								}
								if (cur && cur.slice(-1) !== '\n') cur += '\n';
								cur += line + '\n';
								return fs.write('/etc/crontabs/root', cur).then(function() {
									return fs.exec('/etc/init.d/cron', ['reload']);
								}).then(function() {
									notifyToast(_('Added'), line, 'info', 4000);
									refreshExistingCron();
								});
							}).catch(function(e) {
								notifyToast(_('Error'), (e && e.message) ? e.message : String(e), 'danger');
							});
						}
					}, _('Add to Cron'))
				])
			]),
			E('div', { 'class': 'qa-card' }, [
				E('div', { 'style': 'display:flex;justify-content:space-between;align-items:center;margin-bottom:10px;' }, [
					E('h4', { 'style': 'margin:0;' }, '/etc/crontabs/root'),
					E('button', { 'class': 'btn cbi-button', 'click': refreshExistingCron }, _('↻ Refresh'))
				]),
				existingWrap
			])
		]);
	},

	// ------------------------------------------------------------------------
	// Tab 12: Hotplug
	// ------------------------------------------------------------------------
	renderHotplug: function() {
		var self = this;
		return L.resolveDefault(uci.load('hotplug'), null).then(function() {
			var regenBar = E('div', { 'class': 'qa-banner', 'style': 'display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:10px;' }, [
				E('div', {}, [
					E('strong', {}, _('Generator:') + ' '),
					_('Rules are stored in UCI. Save & Apply automatically regenerates handler scripts in /etc/hotplug.d/iface/.')
				]),
				E('button', {
					'class': 'btn cbi-button cbi-button-action',
					'click': function() {
						self.callSystemCommand('/etc/init.d/quickactions-hotplug', ['restart']).then(function() {
							notifyToast(_('Regenerated'), _('Handlers regenerated.'), 'info', 4000);
						});
					}
				}, _('Regenerate Handlers'))
			]);

			var m = new form.Map('hotplug', _('Hotplug Rules'),
				_('Run commands on network interface events or when connectivity monitors fail. Replaces luci-app-hotplug.'));

			var s = m.section(form.GridSection, 'iface', _('Interface Events'),
				_('Execute commands when a logical interface goes up, down, or changes state.'));
			s.addremove = true;
			s.nodescriptions = true;
			var o = s.option(form.Value, 'description', _('Description'));
			o.placeholder = _('e.g. Restart firewall on WAN up');
			o = s.option(form.Flag, 'enabled', _('Enabled'));
			o.default = '1'; o.rmempty = false;
			o = s.option(form.ListValue, 'action', _('Trigger event'));
			o.default = 'ifup';
			o.value('ifup', _('Interface up'));
			o.value('ifdown', _('Interface down'));
			o.value('ifup-failed', _('Interface up failed'));
			o.value('ifupdate', _('Interface changed'));
			o.value('free', _('Interface removed'));
			o.value('reload', _('Interface reload'));
			o.value('iflink', _('Interface received link'));
			o.value('create', _('Interface created'));
			o = s.option(form.Value, 'interface', _('Interface'), _('The logical interface to watch (e.g. wan, lan)'));
			o.rmempty = false;
			o = s.option(form.DynamicList, 'command', _('Commands to run'));
			o.placeholder = _('/etc/init.d/firewall restart');

			var s2 = m.section(form.GridSection, 'hotplug', _('Connectivity Monitors'),
				_('Ping test hosts through an interface. After consecutive failures, reset the interface or reboot.'));
			s2.addremove = true;
			s2.nodescriptions = true;
			o = s2.option(form.Flag, 'enabled', _('Enabled')); o.default = '1'; o.rmempty = false;
			o = s2.option(form.Value, 'iface', _('Ping interface')); o.rmempty = false;
			o = s2.option(form.DynamicList, 'testip', _('Test hosts'));
			o.datatype = 'or(hostname,ipaddr("nomask"))'; o.placeholder = '223.5.5.5';
			o = s2.option(form.Value, 'check_period', _('Check period (seconds)'));
			o.default = '60'; o.datatype = 'and(uinteger,min(20))'; o.rmempty = false;
			o = s2.option(form.Value, 'sw_before_modres', _('Failures before interface reset'));
			o.default = '3'; o.datatype = 'and(uinteger,min(0),max(100))'; o.rmempty = false;
			o = s2.option(form.Value, 'sw_before_sysres', _('Failures before reboot'));
			o.default = '0'; o.datatype = 'and(uinteger,min(0),max(100))'; o.rmempty = false;

			return m.render().then(function(formNode) {
				return E('div', {}, [
					regenBar,
					formNode,
					E('div', { 'class': 'qa-page-actions' }, [
						E('button', {
							'class': 'btn cbi-button cbi-button-apply important',
							'click': ui.createHandlerFn(self, function() {
								return m.save().then(function() {
									return ui.changes.apply(false);
								}).then(function() {
									self.refreshPendingCount();
								});
							})
						}, _('Save & Apply Hotplug'))
					])
				]);
			});
		});
	},

	// ------------------------------------------------------------------------
	// Tab 13: Scripts
	// ------------------------------------------------------------------------
	renderScripts: function() {
		var self = this;
		var rpcList   = rpc.declare({ object: 'luci.quickactions-scripts', method: 'list', expect: { '': {} } });
		var rpcWrite  = rpc.declare({ object: 'luci.quickactions-scripts', method: 'write', params: ['sid', 'name', 'category', 'content', 'args', 'timeout', 'enabled'], expect: { '': {} } });
		var rpcDelete = rpc.declare({ object: 'luci.quickactions-scripts', method: 'delete', params: ['sid'], expect: { '': {} } });
		var rpcRun    = rpc.declare({ object: 'luci.quickactions-scripts', method: 'run', params: ['sid'], expect: { '': {} } });
		var rpcChmod  = rpc.declare({ object: 'luci.quickactions-scripts', method: 'chmod', params: ['sid', 'mode'], expect: { '': {} } });
		var rpcDetail = rpc.declare({ object: 'luci.quickactions-scripts', method: 'detail', params: ['sid'], expect: { '': {} } });

		function catIcon(c) {
			return ({ 'network': '🌐', 'system': '⚙️', 'iot': '📡', 'custom': '📜' })[c] || '📜';
		}
		function catLabel(c) {
			var map = { 'network': _('Network'), 'system': _('System'), 'iot': _('IoT'), 'custom': _('Custom') };
			return map[c] || c;
		}

		var tableWrap = E('div', { 'style': 'overflow-x:auto;' });
		var runOut = E('pre', { 'class': 'qa-console', 'style': 'display:none;' });

		function openEditor(sid) {
			function show(fields) {
				var nameIn = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'value': fields.name || '', 'style': 'width:100%;' });
				var catSel = E('select', { 'class': 'cbi-input-select', 'style': 'width:100%;' });
				[['network', _('Network')], ['system', _('System')], ['iot', _('IoT')], ['custom', _('Custom')]].forEach(function(c) {
					var o = E('option', { 'value': c[0] }, c[1]);
					if (c[0] === (fields.category || 'custom')) o.selected = true;
					catSel.appendChild(o);
				});
				var timeoutIn = E('input', { 'type': 'number', 'class': 'cbi-input-text', 'value': fields.timeout || '60', 'style': 'width:100%;' });
				var argsIn = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'value': fields.args || '', 'style': 'width:100%;' });
				var contentIn = E('textarea', {
					'spellcheck': 'false',
					'class': 'cbi-input-textarea',
					'style': 'width:100%;min-height:280px;font-family:monospace;font-size:0.88em;'
				}, fields.content || '#!/bin/sh\n\n# Write your script here\n');

				ui.showModal(!sid ? _('Create script') : _('Edit: %s').format(fields.name || sid), [
					E('div', { 'style': 'margin-bottom:10px;' }, [E('label', { 'style': 'display:block;margin-bottom:4px;' }, _('Name *')), nameIn]),
					E('div', { 'style': 'display:flex;gap:12px;margin-bottom:10px;flex-wrap:wrap;' }, [
						E('div', { 'style': 'flex:1 1 180px;' }, [E('label', { 'style': 'display:block;margin-bottom:4px;' }, _('Category')), catSel]),
						E('div', { 'style': 'flex:1 1 180px;' }, [E('label', { 'style': 'display:block;margin-bottom:4px;' }, _('Timeout (s)')), timeoutIn])
					]),
					E('div', { 'style': 'margin-bottom:10px;' }, [E('label', { 'style': 'display:block;margin-bottom:4px;' }, _('Arguments (space-separated)')), argsIn]),
					E('div', { 'style': 'margin-bottom:10px;' }, [E('label', { 'style': 'display:block;margin-bottom:4px;' }, _('Script body *')), contentIn]),
					E('div', { 'class': 'right', 'style': 'margin-top:14px;display:flex;gap:8px;justify-content:flex-end;' }, [
						E('button', { 'class': 'btn cbi-button', 'click': ui.hideModal }, _('Cancel')),
						E('button', {
							'class': 'btn cbi-button cbi-button-save important',
							'click': function() {
								var n = nameIn.value.trim();
								if (!n) { notifyToast(null, _('Name required'), 'danger'); return; }
								if (!contentIn.value.trim()) { notifyToast(null, _('Script body required'), 'danger'); return; }
								rpcWrite(sid || '', n, catSel.value, contentIn.value, argsIn.value, timeoutIn.value || '60', fields.enabled || '1').then(function() {
									ui.hideModal();
									notifyToast(null, _('Saved'), 'info', 3000);
									refreshTable();
								});
							}
						}, _('Save'))
					])
				]);
			}

			if (!sid) show({});
			else rpcDetail(sid).then(show);
		}

		function refreshTable() {
			dom.content(tableWrap, E('p', { 'style': 'color:var(--qa-muted);' }, _('Loading scripts...')));
			rpcList().then(function(r) {
				var scripts = (r && r.scripts) || [];
				var addBar = E('div', { 'style': 'display:flex;gap:8px;flex-wrap:wrap;margin-bottom:12px;' }, [
					E('button', { 'class': 'btn cbi-button cbi-button-action important', 'click': function() { openEditor(null); } }, _('+ Create new script'))
				]);

				if (!scripts.length) {
					dom.content(tableWrap, [addBar, E('p', { 'style': 'color:var(--qa-muted);' }, _('No scripts yet.'))]);
					return;
				}

				var table = E('table', { 'class': 'qa-table' }, [
					E('tr', {}, [
						E('th', {}, _('Name')),
						E('th', {}, _('Category')),
						E('th', { 'style': 'text-align:right;' }, _('Size')),
						E('th', { 'style': 'text-align:right;' }, _('Actions'))
					])
				]);

				scripts.forEach(function(s) {
					var sid = s.sid;
					table.appendChild(E('tr', {}, [
						E('td', {}, [
							E('strong', {}, catIcon(s.category || 'custom') + ' ' + (s.name || sid)),
							E('br'),
							E('code', { 'style': 'font-size:0.8em;color:var(--qa-muted);' }, s.path || '')
						]),
						E('td', {}, catLabel(s.category || 'custom')),
						E('td', { 'style': 'text-align:right;color:var(--qa-muted);' }, (s.size || 0) + ' B'),
						E('td', { 'style': 'text-align:right;white-space:nowrap;' }, [
							E('button', {
								'class': 'btn cbi-button',
								'style': 'padding:2px 10px;font-size:0.85em;margin-right:4px;',
								'click': function() {
									rpcDetail(sid).then(function(d) {
										ui.showModal(_('Script detail: %s').format(d.name || sid), [
											E('div', { 'style': 'line-height:1.7;' }, [
												E('div', {}, [E('strong', {}, _('Name:') + ' '), d.name || '—']),
												E('div', {}, [E('strong', {}, _('Path:') + ' '), E('code', {}, d.path || '')]),
												E('div', {}, [E('strong', {}, _('Timeout:') + ' '), (d.timeout || '60') + 's']),
												E('div', {}, [E('strong', {}, _('Permissions:') + ' '), E('code', {}, d.permissions || '—')])
											]),
											E('div', { 'class': 'right', 'style': 'margin-top:14px;display:flex;gap:8px;justify-content:flex-end;' }, [
												E('button', { 'class': 'btn cbi-button', 'click': function() { rpcChmod(sid, '755').then(function() { notifyToast(null, _('chmod 755 ok'), 'info', 2500); }); } }, _('Make executable')),
												E('button', { 'class': 'btn cbi-button cbi-button-action', 'click': ui.hideModal }, _('Close'))
											])
										]);
									});
								}
							}, _('Details')),
							E('button', { 'class': 'btn cbi-button', 'style': 'padding:2px 10px;font-size:0.85em;margin-right:4px;', 'click': function() { openEditor(sid); } }, _('Edit')),
							E('button', {
								'class': 'btn cbi-button cbi-button-action',
								'style': 'padding:2px 10px;font-size:0.85em;margin-right:4px;',
								'click': function() {
									runOut.style.display = 'block';
									runOut.textContent = _('Running %s...').format(s.name || sid);
									rpcRun(sid).then(function(res) {
										var head = '[' + (s.name || sid) + ' · exit ' + (res.exit_code != null ? res.exit_code : '?') + ' · ' + (res.duration || 0) + 's]\n';
										runOut.textContent = head + (res.output || _('(no output)'));
									});
								}
							}, _('Run')),
							E('button', {
								'class': 'btn cbi-button cbi-button-negative',
								'style': 'padding:2px 10px;font-size:0.85em;',
								'click': function() {
									if (!confirm(_('Delete script "%s"? Removes file and UCI entry.').format(s.name || sid))) return;
									rpcDelete(sid).then(refreshTable);
								}
							}, _('Delete'))
						])
					]));
				});
				dom.content(tableWrap, [addBar, table]);
			});
		}

		refreshTable();

		return E('div', {}, [
			E('div', { 'class': 'qa-banner' }, [
				E('strong', {}, _('Scripts')), ' — ',
				_('Create, edit, run, and manage shell scripts. Files live in'), ' ',
				E('code', {}, '/etc/quickactions/scripts/'), ', ',
				_('and metadata in'), ' ',
				E('code', {}, '/etc/config/quickactions'), '.'
			]),
			E('div', { 'class': 'qa-card' }, [tableWrap, runOut])
		]);
	},

	// ------------------------------------------------------------------------
	// Tab 14: Terminal (ttyd — Supports both Anonymous @ttyd[0] & Named Section)
	// ------------------------------------------------------------------------
	renderTtyd: function() {
		var self = this;
		var getTtydOpt = function(opt, dflt) {
			var v = uci.get_first('ttyd', 'ttyd', opt);
			if (v == null) v = uci.get('ttyd', 'ttyd', opt);
			return (v == null || v === '') ? dflt : v;
		};

		var enabled = getTtydOpt('enable', '1') !== '0';
		var port = getTtydOpt('port', '7681');
		var ssl = getTtydOpt('ssl', '0');
		var override = getTtydOpt('url_override', '');
		var currentCmd = getTtydOpt('command', '/bin/login');
		var autoLogin = (currentCmd === '/bin/sh' || currentCmd === '/bin/ash' || currentCmd === '/bin/login -f root');

		function setTtydCommand(newCmd, label) {
			uci.load('ttyd').then(function() {
				var secs = uci.sections('ttyd', 'ttyd') || [];
				var targetSec = secs.length ? secs[0]['.name'] : null;
				if (!targetSec) {
					uci.add('ttyd', 'ttyd', 'ttyd');
					targetSec = 'ttyd';
				}
				uci.set('ttyd', targetSec, 'command', newCmd);
				return uci.save();
			}).then(function() {
				return ui.changes.apply(false);
			}).then(function() {
				notifyToast(_('Success'), _('%s applied. ttyd restarted.').format(label), 'info', 4000);
				self.switchTab('ttyd');
			}).catch(function(err) {
				notifyToast(_('Error'), (err && err.message) ? err.message : String(err), 'danger');
			});
		}

		var loginStatusBadge = E('span', {
			'class': 'gw-badge ' + (autoLogin ? 'gw-badge-off' : 'gw-badge-on'),
			'style': autoLogin ? 'background:#dc3545;' : ''
		}, autoLogin ? _('🔴 Auto-Login: ON') : _('🔒 Login Required'));

		var statusBar = E('div', { 'class': 'qa-banner', 'style': 'display:flex;align-items:center;gap:10px;flex-wrap:wrap;' }, [
			E('strong', {}, _('Terminal (ttyd):')),
			E('code', {}, currentCmd),
			loginStatusBadge,
			E('span', { 'style': 'flex:1;' }),
			E('button', {
				'class': 'btn cbi-button ' + (autoLogin ? 'cbi-button-apply' : ''),
				'click': function() {
					if (autoLogin) return;
					if (!confirm(_('⚠️ WARNING: Enable root auto-login?\n\nThis changes ttyd command to /bin/sh. Anyone who can reach port %s gets a root shell without credentials.\n\nEnsure ttyd is bound to loopback or LAN-only and your network is trusted.\n\nProceed?').format(port)))
						return;
					setTtydCommand('/bin/sh', _('Auto-login enabled'));
				}
			}, _('Enable Auto-Login')),
			E('button', {
				'class': 'btn cbi-button ' + (!autoLogin ? 'cbi-button-negative' : ''),
				'click': function() {
					if (!autoLogin) return;
					if (!confirm(_('Disable root auto-login and return to /bin/login prompt?'))) return;
					setTtydCommand('/bin/login', _('Auto-login disabled'));
				}
			}, _('Disable Auto-Login'))
		]);

		var parts = [statusBar];

		if (!enabled) {
			parts.push(E('div', { 'class': 'alert-message warning' }, _('ttyd is disabled. Enable it below and save.')));
		} else if (port === '0') {
			parts.push(E('div', { 'class': 'alert-message warning' }, _('Random ttyd port not supported. Set a fixed port below.')));
		} else {
			var url = override || ((ssl === '1' ? 'https' : 'http') + '://' + window.location.hostname + ':' + port);
			if (window.location.protocol !== 'https:' && ssl === '1') {
				parts.push(E('div', { 'class': 'alert-message warning' }, [
					E('strong', {}, _('⚠️ Mixed content block:') + ' '),
					_('ttyd is configured with SSL but you access LuCI over HTTP. The browser will refuse to load the terminal.')
				]));
			}

			var iframeEl = E('iframe', {
				'id': 'qa-ttyd-iframe',
				'src': url,
				'style': 'width:100%;min-height:58vh;border:1px solid var(--qa-border);border-radius:6px;resize:vertical;background:#000;'
			});
			parts.push(iframeEl);

			parts.push(E('div', { 'style': 'margin-top:10px;display:flex;gap:8px;flex-wrap:wrap;' }, [
				E('button', {
					'class': 'btn cbi-button cbi-button-action',
					'click': function() {
						if (!confirm(_('Force reconnect?\n\nThis kills all ttyd sessions and restarts the service. Any open terminal in another tab will be disconnected.')))
							return;
						self.callSystemCommand('/bin/sh', ['-c', 'killall ttyd 2>/dev/null; /etc/init.d/ttyd restart 2>/dev/null; sleep 1']).then(function() {
							var f = document.getElementById('qa-ttyd-iframe');
							if (f) {
								var baseSrc = f.src.split('?')[0];
								f.src = 'about:blank';
								setTimeout(function() { f.src = baseSrc + '?_t=' + Date.now(); }, 250);
							}
							notifyToast(_('Reconnected'), _('Terminal service restarted. If blank, click Force Reconnect again.'), 'info', 4000);
						});
					}
				}, _('↻ Force Reconnect')),
				E('a', {
					'class': 'btn cbi-button cbi-button-neutral',
					'href': url,
					'target': '_blank',
					'rel': 'noopener noreferrer',
					'style': 'text-decoration:none;'
				}, _('↗ Open in New Tab')),
				E('button', {
					'class': 'btn cbi-button',
					'click': function() {
						var f = document.getElementById('qa-ttyd-iframe');
						if (f) {
							f.focus();
							try { if (f.contentWindow) f.contentWindow.focus(); } catch (e) {}
						}
					}
				}, _('Focus Terminal'))
			]));
		}

		var m = new form.Map('ttyd', _('ttyd Configuration'), _('All backend options. Save applies and restarts ttyd.'));
		var s = m.section(form.TypedSection, 'ttyd', _('ttyd Instance'));
		s.anonymous = true;
		s.addremove = false;

		var o = s.option(form.Flag, 'enable', _('Enable')); o.default = '1';
		s.option(form.Flag, 'unix_sock', _('UNIX socket'), _('Bind to UNIX domain socket instead of IP port'));
		o = s.option(form.Value, 'port', _('Port'), _('Port to listen (default: 7681, use 0 for random)'));
		o.depends('unix_sock', '0'); o.datatype = 'port'; o.placeholder = '7681';
		o = s.option(widgets.DeviceSelect, 'interface', _('Interface'), _('Network interface to bind (e.g. br-lan, lo)'));
		o.depends('unix_sock', '0'); o.noaliases = true; o.optional = true;
		o = s.option(form.Value, 'credential', _('Credential'), _('Basic auth user:password')); o.placeholder = 'username:password';
		o = s.option(form.Value, 'uid', _('User ID')); o.datatype = 'uinteger';
		o = s.option(form.Value, 'gid', _('Group ID')); o.datatype = 'uinteger';
		o = s.option(form.Value, 'signal', _('Signal'), _('Signal to send to command on exit (default: 1)')); o.datatype = 'uinteger';
		s.option(form.Flag, 'url_arg', _('Allow URL args'));
		s.option(form.Flag, 'readonly', _('Read-only'), _('Deny client write access to TTY'));
		o = s.option(form.DynamicList, 'client_option', _('Client option'), _('Send option to client')); o.placeholder = 'key=value';
		o = s.option(form.Value, 'terminal_type', _('Terminal type')); o.placeholder = 'xterm-256color';
		s.option(form.Flag, 'check_origin', _('Check origin'), _('Block cross-origin WebSocket'));
		o = s.option(form.Value, 'max_clients', _('Max clients')); o.datatype = 'uinteger'; o.placeholder = '0';
		s.option(form.Flag, 'once', _('Once'), _('Accept one client then exit'));
		s.option(form.Value, 'index', _('Index'), _('Custom index.html path'));
		s.option(form.Flag, 'ipv6', _('IPv6'));
		s.option(form.Flag, 'ssl', _('SSL'));
		o = s.option(form.Value, 'ssl_cert', _('SSL cert')); o.depends('ssl', '1');
		o = s.option(form.Value, 'ssl_key', _('SSL key')); o.depends('ssl', '1');
		o = s.option(form.Value, 'ssl_ca', _('SSL CA')); o.depends('ssl', '1');
		o = s.option(form.ListValue, 'debug', _('Debug'), _('Log level'));
		o.value('1', _('Error')); o.value('3', _('Warning')); o.value('7', _('Notice')); o.value('15', _('Info')); o.default = '7';
		o = s.option(form.Value, 'command', _('Command'), _('Command to run in the shell')); o.placeholder = '/bin/login';
		s.option(form.Value, 'url_override', _('URL override'), _('Override URL in Terminal tab (for reverse proxy)'));

		return m.render().then(function(formNode) {
			var saveBtn = E('button', {
				'class': 'btn cbi-button cbi-button-apply important',
				'style': 'margin-top:12px;',
				'click': ui.createHandlerFn(self, function() {
					return m.save().then(function() {
						return ui.changes.apply(false);
					}).then(function() {
						return self.callSystemCommand('/etc/init.d/ttyd', ['restart']).catch(function() {});
					}).then(function() {
						self.refreshPendingCount();
						self.switchTab('ttyd');
					});
				})
			}, _('Save & Restart ttyd'));

			parts.push(E('details', { 'class': 'qa-card', 'style': 'margin-top:16px;' }, [
				E('summary', { 'style': 'cursor:pointer;font-weight:bold;color:var(--qa-accent);' }, _('ttyd Configuration — full settings')),
				E('div', { 'style': 'padding-top:12px;' }, [formNode, E('div', { 'class': 'qa-page-actions' }, [saveBtn])])
			]));
			return E('div', {}, parts);
		});
	},

	// ------------------------------------------------------------------------
	// Tab 15: Command (Inline Console + Reference)
	// ------------------------------------------------------------------------
	renderCommand: function() {
		var self = this;
		var cmdOut = E('pre', { 'class': 'qa-console', 'style': 'display:none;' });
		var cmdInput = E('textarea', {
			'id': 'qa-cmd-input',
			'class': 'cbi-input-textarea',
			'placeholder': _('e.g. df -h'),
			'style': 'width:100%;min-height:90px;font-family:monospace;'
		});

		function docBox(title, code) {
			return E('details', { 'class': 'qa-card', 'style': 'margin-bottom:10px;padding:10px 14px;' }, [
				E('summary', { 'style': 'cursor:pointer;font-weight:600;color:var(--qa-accent);' }, title),
				E('pre', { 'class': 'qa-console' }, code)
			]);
		}

		return E('div', {}, [
			E('div', { 'class': 'qa-card' }, [
				E('h3', { 'style': 'margin:0 0 6px 0;' }, _('Direct Command Execution')),
				E('p', { 'style': 'color:var(--qa-muted);font-size:0.9em;margin:0 0 10px 0;' }, _('Run shell commands as root.')),
				cmdInput,
				E('div', { 'style': 'margin-top:10px;display:flex;gap:8px;flex-wrap:wrap;' }, [
					E('button', {
						'class': 'btn cbi-button cbi-button-action important',
						'click': function() {
							var cmd = cmdInput.value.trim();
							if (!cmd) return;
							if (!confirm(_('Run this command?\n\n%s').format(cmd))) return;
							cmdOut.style.display = 'block';
							cmdOut.textContent = _('Command executing...');
							self.runCommand(cmd, _('Run Command'), cmdOut);
						}
					}, _('Run Command')),
					E('button', {
						'class': 'btn cbi-button',
						'click': function() { cmdInput.value = ''; cmdOut.style.display = 'none'; cmdOut.textContent = ''; }
					}, _('Clear'))
				]),
				cmdOut
			]),
			E('h3', { 'style': 'margin:18px 0 10px 0;' }, _('OpenWrt Command Reference')),
			docBox(_('System Information'), 'uname -a\ncat /etc/openwrt_release\nfree -h\ndf -h\nuptime'),
			docBox(_('Network Diagnostics'), 'ip addr show\nip route show\nping -c 4 223.5.5.5\nnslookup openwrt.org'),
			docBox(_('Wi-Fi Management'), '/sbin/wifi status\n/sbin/wifi reload\niwinfo'),
			docBox(_('Firewall / Routing'), 'nft list ruleset\nfw4 reload\nuci show firewall'),
			docBox(_('Package Management'), 'apk update && apk list -I\nopkg update && opkg list-installed'),
			docBox(_('UCI Configuration'), 'uci changes\nuci show network\nuci commit')
		]);
	},

	// ------------------------------------------------------------------------
	// Tab 16: Dependencies (APK 25.12 + OPKG Dual Support)
	// ------------------------------------------------------------------------
	renderDependencies: function() {
		var self = this;
		var outConsole = E('pre', { 'class': 'qa-console', 'style': 'display:none;' });
		var pkgInput = E('input', {
			'id': 'qa-dep-pkg',
			'class': 'cbi-input-text',
			'placeholder': _('e.g. luci-app-firewall'),
			'style': 'max-width:340px;width:100%;'
		});

		function execPkg(cmd, title) {
			outConsole.style.display = 'block';
			outConsole.textContent = _('Loading...');
			self.runCommand(cmd, title, outConsole);
		}

		return E('div', {}, [
			E('div', { 'class': 'qa-card' }, [
				E('h3', { 'style': 'margin:0 0 6px 0;' }, _('Package Dependency Inspector')),
				E('p', { 'style': 'color:var(--qa-muted);font-size:0.9em;margin:0 0 12px 0;' },
					_('Auto-detects apk (OpenWrt 25.12+) vs opkg (older). Enter a package name to view its dependencies.')),
				E('div', { 'style': 'display:flex;gap:8px;flex-wrap:wrap;align-items:center;margin-bottom:12px;' }, [
					pkgInput,
					E('button', {
						'class': 'btn cbi-button cbi-button-action important',
						'click': function() {
							var pkg = pkgInput.value.trim();
							if (!pkg || !/^[a-zA-Z0-9_.+-]+$/.test(pkg)) {
								notifyToast(_('Error'), _('Invalid package name'), 'danger');
								return;
							}
							var cmd = 'if command -v apk >/dev/null 2>&1; then apk info -R ' + pkg + ' 2>&1; echo ""; apk info -r ' + pkg + ' 2>&1; else opkg info ' + pkg + ' 2>&1; fi';
							execPkg(cmd, _('Dependencies: %s').format(pkg));
						}
					}, _('Show Dependencies'))
				]),
				E('div', { 'style': 'display:flex;gap:8px;flex-wrap:wrap;' }, [
					E('button', {
						'class': 'btn cbi-button',
						'click': function() {
							execPkg('if command -v apk >/dev/null 2>&1; then echo "Package manager: apk (OpenWrt 25.12+)"; echo -n "Total installed: "; apk list -I 2>/dev/null | wc -l; echo ""; apk list -I 2>/dev/null | head -n 200; else echo "Package manager: opkg"; opkg list-installed | head -n 200; fi', _('All packages'));
						}
					}, _('List All Packages')),
					E('button', {
						'class': 'btn cbi-button',
						'click': function() {
							execPkg('if command -v apk >/dev/null 2>&1; then apk list -I --depends 2>/dev/null | head -n 250; else awk \'/^Package:/{p=$2} /^Depends:/{print p " -> " $0}\' /usr/lib/opkg/status | head -n 250; fi', _('Package dependencies'));
						}
					}, _('List All Dependencies')),
					E('button', {
						'class': 'btn cbi-button',
						'click': function() {
							execPkg('echo "Package manager:"; command -v apk >/dev/null 2>&1 && echo "apk (OpenWrt 25.12+)" || echo "opkg (OpenWrt <=24.10)"; echo ""; echo "Total installed packages:"; if command -v apk >/dev/null 2>&1; then apk list -I 2>/dev/null | wc -l; else opkg list-installed | wc -l; fi', _('Package summary'));
						}
					}, _('System Package Summary'))
				]),
				outConsole
			])
		]);
	},

	// ------------------------------------------------------------------------
	// Panel Button Configuration (Essential Buttons & Navigation Shortcuts)
	// ------------------------------------------------------------------------
	renderConfigForm: function() {
		var m = new form.Map('quickactions', _('Quick Actions Configuration'),
			_('Manage custom quick action buttons and navigation links. Use Order field to control sequence (lower = first).'));
		var o;

		var s2 = m.section(form.GridSection, 'essential', _('Essential Buttons'), _('Lower Order values appear first.'));
		s2.anonymous = true; s2.addremove = true;
		o = s2.option(form.Value, 'order', _('Order')); o.datatype = 'integer'; o.placeholder = '10';
		s2.option(form.Value, 'label', _('Button Label'));
		o = s2.option(form.Value, 'icon', _('Icon / Emoji')); o.placeholder = '🔄';
		o = s2.option(form.Value, 'command', _('Shell Command')); o.placeholder = '/sbin/reboot';
		s2.option(form.Flag, 'confirm', _('Require Confirmation'));

		var s4 = m.section(form.GridSection, 'shortcut', _('Navigation Shortcuts'), _('Buttons that jump to other LuCI pages.'));
		s4.anonymous = true; s4.addremove = true;
		o = s4.option(form.Value, 'order', _('Order')); o.datatype = 'integer';
		s4.option(form.Value, 'label', _('Button Label'));
		o = s4.option(form.Value, 'icon', _('Icon / Emoji')); o.placeholder = '🔗';
		o = s4.option(form.Value, 'path', _('LuCI Path')); o.placeholder = 'admin/network/firewall';

		this.configMap = m;
		return m.render();
	},

	// ------------------------------------------------------------------------
	// Advanced Edit Tab (Direct System Configuration File Editor)
	// ------------------------------------------------------------------------
	renderAdvancedEdit: function(initialFileId) {
		var self = this;
		var rpcList    = rpc.declare({ object: 'luci.quickactions-advedit', method: 'list', expect: { '': {} } });
		var rpcRead    = rpc.declare({ object: 'luci.quickactions-advedit', method: 'read', params: ['id'], expect: { '': {} } });
		var rpcWrite   = rpc.declare({ object: 'luci.quickactions-advedit', method: 'write', params: ['id', 'content'], expect: { '': {} } });
		var rpcRestore = rpc.declare({ object: 'luci.quickactions-advedit', method: 'restore_backup', params: ['id'], expect: { '': {} } });

		function normalizeFileId(raw) {
			var id = String(raw || '').trim();
			if (id.length > 4 && id.slice(-4) === 'conf')
				id = id.slice(0, -4);
			if (id === 'netwrok')
				id = 'network';
			return id;
		}

		return L.resolveDefault(rpcList(), {}).then(function(res) {
			var files = (res && Array.isArray(res.files)) ? res.files : [];
			var warningBanner = E('div', { 'class': 'qa-danger-banner' },
				'⚠️ ' + _('Direct raw configuration editor. Do not modify these files unless you know what you are doing — invalid syntax or settings may break network connectivity or prevent the router from booting.'));

			if (!files.length) {
				return E('div', {}, [
					warningBanner,
					E('div', { 'class': 'qa-card' }, [
						E('p', { 'style': 'color:var(--qa-muted);margin:0;' }, _('No editable configuration files found on this device.'))
					])
				]);
			}

			var fileById = {};
			files.forEach(function(f) { fileById[f.id] = f; });

			var requested = normalizeFileId(initialFileId);
			var currentId = fileById[requested] ? requested : files[0].id;
			var origContent = '';
			var isDirty = false;
			var isSaving = false;
			var searchCursor = 0;

			self._activeSubMap = self._activeSubMap || {};
			self._activeSubMap['advedit'] = currentId;

			var pillBar = E('div', { 'class': 'qa-subbar', 'style': 'display:flex;flex-wrap:wrap;' });
			var pillMap = {};

			var pathCode = E('code', { 'style': 'font-size:0.92em;font-weight:700;' }, '');
			var metaSpan = E('span', { 'style': 'font-size:0.84em;color:var(--qa-muted);' }, '');
			var dirtyBadge = E('span', { 'class': 'gw-badge gw-badge-off' }, _('Unmodified'));
			var descText = E('p', { 'style': 'margin:6px 0 10px 0;font-size:0.9em;color:var(--qa-muted);' }, '');

			var searchInput = E('input', {
				'type': 'text',
				'class': 'cbi-input-text',
				'placeholder': _('Find text...'),
				'style': 'max-width:190px;padding:4px 8px;font-size:0.86em;'
			});
			var wrapCb = E('input', { 'type': 'checkbox' });

			var editor = E('textarea', {
				'id': 'qa-advedit-textarea',
				'class': 'cbi-input-textarea qa-code-editor',
				'rows': '22',
				'wrap': 'off',
				'spellcheck': 'false',
				'autocapitalize': 'off',
				'autocorrect': 'off'
			});

			var restoreBtn = E('button', {
				'class': 'btn cbi-button cbi-button-neutral',
				'style': 'display:none;'
			}, _('Restore Backup'));

			var reloadBtn = E('button', {
				'class': 'btn cbi-button cbi-button-reset'
			}, _('Reload'));

			var saveBtn = E('button', {
				'class': 'btn cbi-button cbi-button-apply important'
			}, _('Save & Apply'));

			function updateStats() {
				var val = editor.value || '';
				var lines = val.length ? val.split('\n').length : 0;
				isDirty = (val !== origContent);
				metaSpan.textContent = _('%d lines · %d bytes').format(lines, val.length);
				dirtyBadge.className = 'gw-badge ' + (isDirty ? 'gw-badge-on' : 'gw-badge-off');
				dirtyBadge.textContent = isDirty ? _('Unsaved changes') : _('Unmodified');
			}

			function findNext() {
				var needle = searchInput.value;
				if (!needle) return;
				var hay = editor.value || '';
				var idx = hay.toLowerCase().indexOf(needle.toLowerCase(), searchCursor);
				if (idx === -1 && searchCursor > 0)
					idx = hay.toLowerCase().indexOf(needle.toLowerCase(), 0);
				if (idx === -1) {
					notifyToast(null, _('Text "%s" not found.').format(needle), 'info', 2500);
					return;
				}
				searchCursor = idx + needle.length;
				if (typeof editor.focus === 'function') editor.focus();
				if (typeof editor.setSelectionRange === 'function')
					editor.setSelectionRange(idx, idx + needle.length);
			}

			searchInput.addEventListener('keydown', function(ev) {
				if (ev.key === 'Enter') {
					ev.preventDefault();
					findNext();
				} else {
					searchCursor = 0;
				}
			});

			wrapCb.addEventListener('change', function() {
				editor.setAttribute('wrap', wrapCb.checked ? 'soft' : 'off');
				editor.style.whiteSpace = wrapCb.checked ? 'pre-wrap' : 'pre';
			});

			editor.addEventListener('input', updateStats);
			editor.addEventListener('keydown', function(ev) {
				if ((ev.ctrlKey || ev.metaKey) && (ev.key === 's' || ev.key === 'S')) {
					ev.preventDefault();
					doSave();
					return;
				}
				if (ev.key === 'Tab' && !ev.ctrlKey && !ev.metaKey && !ev.altKey) {
					ev.preventDefault();
					var start = editor.selectionStart || 0;
					var end = editor.selectionEnd || 0;
					var val = editor.value || '';
					editor.value = val.slice(0, start) + '\t' + val.slice(end);
					editor.selectionStart = editor.selectionEnd = start + 1;
					updateStats();
				}
			});

			function loadFile(id, updateHash, forceDiscard) {
				var normId = normalizeFileId(id);
				if (!fileById[normId]) normId = files[0].id;
				if (!forceDiscard && isDirty && normId !== currentId) {
					var prevFile = fileById[currentId];
					if (!confirm(_('Discard unsaved changes in %s?').format(prevFile ? _(prevFile.label) : currentId)))
						return Promise.resolve();
				}

				currentId = normId;
				self._activeSubMap['advedit'] = currentId;
				searchCursor = 0;

				Object.keys(pillMap).forEach(function(k) {
					pillMap[k].classList.toggle('is-active', k === currentId);
				});

				if (updateHash !== false) {
					try {
						var targetHash = '#advedit/' + currentId;
						if (window.location.hash !== targetHash && window.history && window.history.replaceState)
							window.history.replaceState(null, '', targetHash);
					} catch (e) {}
				}

				var fInfo = fileById[currentId];
				pathCode.textContent = fInfo.path;
				descText.textContent = _('This page edits %s. Saving changes will automatically restart %s to take effect.').format(fInfo.path, fInfo.service);
				editor.disabled = true;

				return L.resolveDefault(rpcRead(currentId), {}).then(function(r) {
					editor.disabled = false;
					if (!r || r.ok === false || r.error) {
						notifyToast(_('Error'), (r && r.error) ? r.error : _('Failed to read file'), 'danger');
						return;
					}
					origContent = (r.content != null) ? String(r.content) : '';
					editor.value = origContent;
					fInfo.has_backup = r.has_backup ? 1 : 0;
					restoreBtn.style.display = fInfo.has_backup ? '' : 'none';
					updateStats();
				});
			}

			function doSave() {
				if (isSaving) return Promise.resolve();
				var fInfo = fileById[currentId];
				if (!fInfo) return Promise.resolve();

				isSaving = true;
				saveBtn.disabled = true;

				return L.resolveDefault(rpcWrite(currentId, editor.value), {}).then(function(r) {
					isSaving = false;
					saveBtn.disabled = false;

					if (!r || r.ok === false) {
						notifyToast(_('Save Failed'), (r && r.error) ? r.error : _('Failed to save configuration file'), 'danger');
						return;
					}
					if (!r.changed) {
						origContent = editor.value;
						updateStats();
						notifyToast(null, _('There are no changes to apply'), 'info', 3500);
						return;
					}

					var normalizedSaved = editor.value;
					if (normalizedSaved.length > 0 && normalizedSaved.slice(-1) !== '\n')
						normalizedSaved += '\n';
					origContent = normalizedSaved;
					editor.value = normalizedSaved;
					fInfo.has_backup = 1;
					restoreBtn.style.display = '';
					updateStats();

					if (fInfo.uci_pkg) {
						try { uci.unload(fInfo.uci_pkg); } catch (e) {}
					}
					self.refreshPendingCount();
					notifyToast(_('Saved & Applied'), _('Saved %s and restarted %s.').format(fInfo.path, fInfo.service), 'info', 4500);
				}).catch(function(err) {
					isSaving = false;
					saveBtn.disabled = false;
					notifyToast(_('Error'), (err && err.message) ? err.message : String(err), 'danger');
				});
			}

			reloadBtn.addEventListener('click', function() {
				if (isDirty && !confirm(_('Discard unsaved changes and reload from disk?')))
					return;
				loadFile(currentId, false, true);
			});

			restoreBtn.addEventListener('click', function() {
				var fInfo = fileById[currentId];
				if (!fInfo || !fInfo.has_backup) return;
				if (!confirm(_('Restore previous backup of %s and restart %s?').format(fInfo.path, fInfo.service)))
					return;

				L.resolveDefault(rpcRestore(currentId), {}).then(function(r) {
					if (!r || r.ok === false) {
						notifyToast(_('Restore Failed'), (r && r.error) ? r.error : _('Failed to restore backup'), 'danger');
						return;
					}
					origContent = (r.content != null) ? String(r.content) : '';
					editor.value = origContent;
					updateStats();
					if (fInfo.uci_pkg) {
						try { uci.unload(fInfo.uci_pkg); } catch (e) {}
					}
					self.refreshPendingCount();
					notifyToast(_('Restored'), _('Restored backup for %s and restarted %s.').format(fInfo.path, fInfo.service), 'info', 4500);
				});
			});

			saveBtn.addEventListener('click', doSave);

			files.forEach(function(f) {
				var p = E('div', {
					'class': 'qa-pill' + (f.id === currentId ? ' is-active' : ''),
					'click': function() { loadFile(f.id, true, false); }
				}, _(f.label));
				pillMap[f.id] = p;
				pillBar.appendChild(p);
			});

			self._hubSelectFn = self._hubSelectFn || {};
			self._hubSelectFn['advedit'] = function(subId, updateHash) {
				return loadFile(subId, updateHash, false);
			};

			return loadFile(currentId, true, true).then(function() {
				var editorCard = E('div', { 'class': 'qa-card' }, [
					E('div', { 'style': 'display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:10px;' }, [
						E('div', { 'style': 'display:flex;align-items:center;gap:10px;flex-wrap:wrap;' }, [
							pathCode,
							dirtyBadge,
							metaSpan
						]),
						E('div', { 'style': 'display:flex;align-items:center;gap:8px;flex-wrap:wrap;' }, [
							searchInput,
							E('button', {
								'type': 'button',
								'class': 'btn cbi-button',
								'style': 'padding:3px 10px;font-size:0.84em;',
								'click': findNext
							}, _('Find')),
							E('label', { 'style': 'display:inline-flex;align-items:center;gap:5px;font-size:0.85em;cursor:pointer;user-select:none;' }, [
								wrapCb,
								_('Wrap lines')
							])
						])
					]),
					descText,
					editor,
					E('p', { 'style': 'margin:8px 0 0 0;font-size:0.86em;color:var(--qa-muted);' },
						_('Lines starting with "#" or ";" are treated as comments. Remove the leading comment symbol to enable an option.')),
					E('div', { 'class': 'qa-page-actions' }, [
						reloadBtn,
						restoreBtn,
						saveBtn
					])
				]);

				return E('div', {}, [
					warningBanner,
					E('div', {}, [pillBar]),
					editorCard
				]);
			});
		});
	},

	// System Control Tab (Integrated & Hardened luci-app-syscontrol)
	// ------------------------------------------------------------------------
	renderSysControl: function(focusSection) {
		var self = this;
		var rpcStatus       = rpc.declare({ object: 'luci.quickactions-syscontrol', method: 'status', expect: { '': {} } });
		var rpcRelease      = rpc.declare({ object: 'luci.quickactions-syscontrol', method: 'release_ram', params: ['mode', 'compact', 'swap'], expect: { '': {} } });
		var rpcSaveSchedule = rpc.declare({ object: 'luci.quickactions-syscontrol', method: 'save_schedule', params: ['enabled', 'time', 'days', 'mode', 'compact', 'min_avail_pct'], expect: { '': {} } });
		var rpcClearLog     = rpc.declare({ object: 'luci.quickactions-syscontrol', method: 'clear_log', expect: { '': {} } });
		var rpcReboot       = rpc.declare({ object: 'luci.quickactions-syscontrol', method: 'reboot', params: ['force'], expect: { '': {} } });
		var rpcPoweroff     = rpc.declare({ object: 'luci.quickactions-syscontrol', method: 'poweroff', expect: { '': {} } });

		var DAY_DEFS = [
			{ id: 'mon', label: _('Monday') },
			{ id: 'tue', label: _('Tuesday') },
			{ id: 'wed', label: _('Wednesday') },
			{ id: 'thu', label: _('Thursday') },
			{ id: 'fri', label: _('Friday') },
			{ id: 'sat', label: _('Saturday') },
			{ id: 'sun', label: _('Sunday') }
		];

		function fmtMB(kb) {
			var mb = (Number(kb) || 0) / 1024;
			return (mb >= 100 ? mb.toFixed(0) : mb.toFixed(1)) + ' MB';
		}

		function fmtSignedMB(kb) {
			var mb = (Number(kb) || 0) / 1024;
			var sign = mb >= 0 ? '+' : '';
			return sign + mb.toFixed(1) + ' MB';
		}

		function pctOf(part, total) {
			var t = Number(total) || 0;
			if (t <= 0) return 0;
			return Math.min(100, Math.max(0, Math.round((Number(part) || 0) * 100 / t)));
		}

		return Promise.all([
			L.resolveDefault(rpcStatus(), {}),
			L.resolveDefault(uci.changes(), {})
		]).then(function(initRes) {
			var initData = initRes[0] || {};
			var uciChanges = initRes[1] || {};
			var mem = initData.memory || {};
			var sched = initData.schedule || {};

			// ---- 1. Live RAM Status & One-Click Release Card ----
			var usedSeg  = E('div', { 'class': 'qa-meter-seg', 'style': 'width:0%;background:#3b82f6;' });
			var cacheSeg = E('div', { 'class': 'qa-meter-seg', 'style': 'width:0%;background:rgba(59,130,246,0.38);' });
			var ramMeter = E('div', { 'class': 'qa-meter', 'title': _('Used RAM / Cached & Buffered RAM / Free RAM') }, [usedSeg, cacheSeg]);
			var statGrid = E('div', { 'class': 'qa-stat-grid' });
			var releaseBanner = E('div', { 'class': 'qa-banner', 'style': 'display:none;margin:12px 0 0 0;' });

			var relModeSel = E('select', { 'class': 'cbi-input-select', 'style': 'max-width:290px;' }, [
				E('option', { 'value': '3', 'selected': true }, _('PageCache + Dentries & Inodes (Recommended)')),
				E('option', { 'value': '1' }, _('PageCache Only (Light)')),
				E('option', { 'value': '2' }, _('Dentries & Inodes Only'))
			]);
			var relCompactCb = E('input', { 'type': 'checkbox', 'checked': true });
			var relSwapCb = E('input', { 'type': 'checkbox' });
			var relSwapWrap = E('label', {
				'style': (mem.has_disk_swap ? 'display:inline-flex;' : 'display:none;') + 'align-items:center;gap:6px;font-size:0.88em;cursor:pointer;user-select:none;'
			}, [relSwapCb, _('Cycle non-ZRam Swap (safe check)')]);

			var releaseBtn = E('button', {
				'class': 'btn cbi-button cbi-button-action important'
			}, '⚡ ' + _('Release RAM'));

			function renderMemoryWidgets(m) {
				if (!m) return;
				var total = Number(m.total_kb) || 0;
				var used  = Number(m.used_kb) || 0;
				var cache = Number(m.buff_cache_kb) || 0;
				var avail = Number(m.avail_kb) || 0;
				var free  = Number(m.free_kb) || 0;
				var swTot = Number(m.swap_total_kb) || 0;
				var swUsd = Number(m.swap_used_kb) || 0;

				var usedPct  = pctOf(used, total);
				var cachePct = Math.min(100 - usedPct, pctOf(cache, total));
				var availPct = pctOf(avail, total);

				usedSeg.style.width = usedPct + '%';
				usedSeg.style.background = (usedPct >= 85) ? '#ef4444' : ((usedPct >= 70) ? '#f59e0b' : '#3b82f6');
				cacheSeg.style.width = cachePct + '%';
				relSwapWrap.style.display = m.has_disk_swap ? 'inline-flex' : 'none';

				var boxes = [
					E('div', { 'class': 'qa-stat-box' }, [
						E('div', { 'class': 'qa-stat-label' }, _('Total RAM')),
						E('div', { 'class': 'qa-stat-val' }, fmtMB(total)),
						E('div', { 'class': 'qa-stat-sub' }, _('Physical memory'))
					]),
					E('div', { 'class': 'qa-stat-box' }, [
						E('div', { 'class': 'qa-stat-label' }, _('Used RAM')),
						E('div', { 'class': 'qa-stat-val' }, fmtMB(used) + ' (' + usedPct + '%)'),
						E('div', { 'class': 'qa-stat-sub' }, _('Active processes & kernel'))
					]),
					E('div', { 'class': 'qa-stat-box' }, [
						E('div', { 'class': 'qa-stat-label' }, _('Cached RAM')),
						E('div', { 'class': 'qa-stat-val' }, fmtMB(cache) + ' (' + pctOf(cache, total) + '%)'),
						E('div', { 'class': 'qa-stat-sub' }, _('Reclaimable buffers & cache'))
					]),
					E('div', { 'class': 'qa-stat-box' }, [
						E('div', { 'class': 'qa-stat-label' }, _('Available RAM')),
						E('div', { 'class': 'qa-stat-val' }, fmtMB(avail) + ' (' + availPct + '%)'),
						E('div', { 'class': 'qa-stat-sub' }, _('Free RAM') + ': ' + fmtMB(free))
					])
				];

				if (swTot > 0) {
					boxes.push(E('div', { 'class': 'qa-stat-box' }, [
						E('div', { 'class': 'qa-stat-label' }, m.has_zram ? _('ZRam / Swap') : _('Swap')),
						E('div', { 'class': 'qa-stat-val' }, fmtMB(swUsd) + ' / ' + fmtMB(swTot)),
						E('div', { 'class': 'qa-stat-sub' }, pctOf(swUsd, swTot) + '% ' + _('used'))
					]));
				}

				dom.content(statGrid, boxes);
			}

			// ---- 4. Log Viewer Elements (declared early so Release & Schedule can update it) ----
			var logPre = E('pre', { 'class': 'qa-console', 'style': 'max-height:320px;' },
				(initData.log && String(initData.log).trim()) ? initData.log : _('No log entries found'));

			function setLogContent(txt) {
				logPre.textContent = (txt && String(txt).trim()) ? String(txt) : _('No log entries found');
			}

			releaseBtn.addEventListener('click', function() {
				if (releaseBtn.disabled) return;
				releaseBtn.disabled = true;
				var origLabel = releaseBtn.textContent;
				releaseBtn.textContent = _('Releasing...');

				L.resolveDefault(rpcRelease(
					relModeSel.value || '3',
					relCompactCb.checked ? '1' : '0',
					(relSwapWrap.style.display !== 'none' && relSwapCb.checked) ? '1' : '0'
				), {}).then(function(r) {
					releaseBtn.disabled = false;
					releaseBtn.textContent = origLabel;

					if (!r || r.ok === false) {
						notifyToast(_('Failed'), _('Failed to release RAM.'), 'danger');
						return;
					}
					if (r.after) renderMemoryWidgets(r.after);
					if (r.log != null) setLogContent(r.log);

					var bAvail = r.before ? fmtMB(r.before.avail_kb) : '—';
					var aAvail = r.after ? fmtMB(r.after.avail_kb) : '—';
					var dAvail = fmtSignedMB(r.freed_avail_kb || 0);
					var msg = _('RAM release completed: Available RAM %s → %s (%s)').format(bAvail, aAvail, dAvail);
					releaseBanner.style.display = 'block';
					releaseBanner.textContent = '✅ ' + msg;
					notifyToast(_('Release RAM'), msg, 'info', 4500);
				}).catch(function(err) {
					releaseBtn.disabled = false;
					releaseBtn.textContent = origLabel;
					notifyToast(_('Error'), (err && err.message) ? err.message : String(err), 'danger');
				});
			});

			renderMemoryWidgets(mem);

			var ramCard = E('div', { 'class': 'qa-card' }, [
				E('div', { 'style': 'display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:8px;margin-bottom:10px;' }, [
					E('h3', { 'style': 'margin:0;font-size:1.05em;' }, _('RAM Status')),
					E('span', { 'style': 'font-size:0.83em;color:var(--qa-muted);' }, _('Auto-refreshes every 5 seconds'))
				]),
				ramMeter,
				statGrid,
				E('div', { 'style': 'padding-top:12px;margin-top:8px;border-top:1px solid var(--qa-border);display:flex;flex-wrap:wrap;gap:12px;align-items:center;justify-content:space-between;' }, [
					E('div', { 'style': 'display:flex;flex-wrap:wrap;gap:12px;align-items:center;' }, [
						relModeSel,
						E('label', { 'style': 'display:inline-flex;align-items:center;gap:6px;font-size:0.88em;cursor:pointer;user-select:none;' }, [
							relCompactCb,
							_('Compact memory fragmentation')
						]),
						relSwapWrap
					]),
					releaseBtn
				]),
				releaseBanner
			]);

			// ---- 2. Power Control Card (Normal Reboot, Force Reboot & System Shutdown) ----
			var pendingKeys = Object.keys(uciChanges || {}).filter(function(k) {
				var v = uciChanges[k];
				return Array.isArray(v) ? v.length > 0 : Object.keys(v || {}).length > 0;
			});
			var unsavedWarn = E('div', {
				'class': 'qa-danger-banner',
				'style': pendingKeys.length ? 'margin-bottom:12px;' : 'display:none;margin-bottom:12px;'
			}, '⚠️ ' + _('Warning: There are unsaved changes that will get lost on reboot!'));

			function startReconnectMonitor(statusTextEl) {
				var elapsed = 0;
				var tickTimer = window.setInterval(function() {
					elapsed++;
					if (statusTextEl)
						statusTextEl.textContent = _('Waiting for device... (%ds)').format(elapsed);
				}, 1000);

				// Wait 12s grace period so the router actually goes down before probing HTTP
				self._rebootWaitTimeout = window.setTimeout(function() {
					self._rebootPollInterval = window.setInterval(function() {
						var probeUrl = (window.location.pathname || '/cgi-bin/luci/') + '?_qa_ping=' + Date.now();
						fetch(probeUrl, { method: 'HEAD', cache: 'no-store' }).then(function(resp) {
							if (resp && resp.status < 500) {
								window.clearInterval(tickTimer);
								self.clearSubTimers();
								window.location.reload();
							}
						}).catch(function() {});
					}, 3000);
				}, 12000);

				self._rebootLongTimeout = window.setTimeout(function() {
					window.clearInterval(tickTimer);
					ui.showModal(_('Rebooting…'), [
						E('p', { 'class': 'spinning alert-message warning' },
							_('Device unreachable! Still waiting for device...')),
						E('div', { 'class': 'right', 'style': 'margin-top:12px;' }, [
							E('button', {
								'class': 'btn cbi-button',
								'click': function() { window.location.reload(); }
							}, _('Reload Page'))
						])
					]);
				}, 150000);
			}

			function openRebootModal(force) {
				var title = force ? _('Confirm Force Reboot') : _('Confirm Reboot');
				var btnLabel = force ? _('Force Reboot') : _('Normal Reboot');
				var desc = force
					? _('Force reboot syncs filesystems and immediately triggers a kernel restart (reboot -f), bypassing service stop scripts. Use only when normal reboot hangs.')
					: _('This will gracefully stop running services and restart your device.');

				ui.showModal(title, [
					E('h4', { 'style': 'color:#dc3545;margin:0 0 8px 0;' }, _('Are you absolutely sure you want to reboot the system?')),
					E('p', { 'style': 'margin:0 0 14px 0;' }, desc),
					E('div', { 'class': 'right', 'style': 'display:flex;gap:8px;justify-content:flex-end;' }, [
						E('button', { 'class': 'btn cbi-button', 'click': ui.hideModal }, _('Cancel')),
						E('button', {
							'class': 'btn cbi-button ' + (force ? 'cbi-button-negative important' : 'cbi-button-action important'),
							'click': function() {
								ui.hideModal();
								L.resolveDefault(rpcReboot(force ? '1' : '0'), {}).then(function(r) {
									if (!r || r.ok === false) {
										notifyToast(_('Failed'), _('Failed to trigger system reboot.'), 'danger');
										return;
									}
									var waitMsg = E('p', { 'class': 'spinning' }, _('Waiting for device...'));
									ui.showModal(_('Rebooting…'), [waitMsg]);
									startReconnectMonitor(waitMsg);
								});
							}
						}, btnLabel)
					])
				]);
			}

			function openShutdownModal() {
				ui.showModal(_('Confirm Shutdown'), [
					E('h4', { 'style': 'color:#dc3545;margin:0 0 8px 0;' }, _('Are you absolutely sure you want to shut down the system?')),
					E('p', { 'style': 'margin:0 0 14px 0;' }, _('This will power off your device. You will need physical access or Wake-on-LAN / smart plug power cycling to turn it back on.')),
					E('div', { 'class': 'right', 'style': 'display:flex;gap:8px;justify-content:flex-end;' }, [
						E('button', { 'class': 'btn cbi-button', 'click': ui.hideModal }, _('Cancel')),
						E('button', {
							'class': 'btn cbi-button cbi-button-negative important',
							'click': function() {
								ui.hideModal();
								L.resolveDefault(rpcPoweroff(), {}).then(function(r) {
									if (!r || r.ok === false) {
										notifyToast(_('Failed'), _('Failed to trigger system shutdown.'), 'danger');
										return;
									}
									self.clearSubTimers();
									ui.showModal(_('Shutting down...'), [
										E('p', { 'class': 'spinning' }, _('The system is shutting down. Wait until status LEDs turn off before disconnecting power.'))
									]);
								});
							}
						}, _('Shutdown System'))
					])
				]);
			}

			var powerCard = E('div', { 'class': 'qa-card', 'id': 'qa-syscontrol-power' }, [
				E('h3', { 'style': 'margin:0 0 8px 0;font-size:1.05em;' }, _('Power Control')),
				unsavedWarn,
				E('div', { 'style': 'display:grid;grid-template-columns:repeat(auto-fit,minmax(230px,1fr));gap:12px;' }, [
					E('div', { 'class': 'qa-stat-box', 'style': 'display:flex;flex-direction:column;justify-content:space-between;gap:10px;' }, [
						E('div', {}, [
							E('strong', {}, '🔄 ' + _('Normal Reboot')),
							E('p', { 'style': 'margin:4px 0 0 0;font-size:0.85em;color:var(--qa-muted);' },
								_('Gracefully stop services, sync disks, and restart the operating system.'))
						]),
						E('button', {
							'class': 'btn cbi-button cbi-button-action important',
							'click': function() { openRebootModal(false); }
						}, _('Normal Reboot'))
					]),
					E('div', { 'class': 'qa-stat-box', 'style': 'display:flex;flex-direction:column;justify-content:space-between;gap:10px;' }, [
						E('div', {}, [
							E('strong', {}, '⚠️ ' + _('Force Reboot')),
							E('p', { 'style': 'margin:4px 0 0 0;font-size:0.85em;color:var(--qa-muted);' },
								_('Sync disks and force immediate kernel restart (reboot -f) if services hang.'))
						]),
						E('button', {
							'class': 'btn cbi-button cbi-button-negative',
							'click': function() { openRebootModal(true); }
						}, _('Force Reboot'))
					]),
					E('div', { 'class': 'qa-stat-box', 'style': 'display:flex;flex-direction:column;justify-content:space-between;gap:10px;' }, [
						E('div', {}, [
							E('strong', {}, '⏻ ' + _('System shutdown')),
							E('p', { 'style': 'margin:4px 0 0 0;font-size:0.85em;color:var(--qa-muted);' },
								_('Shutting down the system will power off your device safely.'))
						]),
						E('button', {
							'class': 'btn cbi-button cbi-button-negative important',
							'click': openShutdownModal
						}, _('Shutdown System'))
					])
				])
			]);

			// ---- 3. RAM Release Schedule Card ----
			var schedBadge = E('span', { 'class': 'gw-badge gw-badge-off' }, _('Disabled'));
			var schedCronCode = E('code', { 'style': 'font-size:0.82em;color:var(--qa-muted);display:none;' }, '');

			var schedEnableCb = E('input', { 'type': 'checkbox' });
			schedEnableCb.checked = !!sched.enabled;

			var schedTimeInput = E('input', {
				'type': 'time',
				'class': 'cbi-input-text',
				'value': sched.time || '03:00',
				'style': 'max-width:150px;font-family:monospace;'
			});

			var schedThresholdSel = E('select', { 'class': 'cbi-input-select', 'style': 'max-width:260px;' });
			[
				['0',  _('Always run at scheduled time')],
				['20', _('Only when available RAM < 20%')],
				['30', _('Only when available RAM < 30%')],
				['50', _('Only when available RAM < 50%')]
			].forEach(function(opt) {
				var el = E('option', { 'value': opt[0] }, opt[1]);
				if (String(sched.min_avail_pct || 0) === opt[0])
					el.selected = true;
				schedThresholdSel.appendChild(el);
			});

			var schedModeSel = E('select', { 'class': 'cbi-input-select', 'style': 'max-width:290px;' });
			[
				['3', _('PageCache + Dentries & Inodes (Recommended)')],
				['1', _('PageCache Only (Light)')],
				['2', _('Dentries & Inodes Only')]
			].forEach(function(opt) {
				var el = E('option', { 'value': opt[0] }, opt[1]);
				if (String(sched.mode || '3') === opt[0])
					el.selected = true;
				schedModeSel.appendChild(el);
			});

			var schedCompactCb = E('input', { 'type': 'checkbox' });
			schedCompactCb.checked = (sched.compact == null) ? true : !!sched.compact;

			var selectedDays = {};
			(Array.isArray(sched.days) && sched.days.length ? sched.days : DAY_DEFS.map(function(d) { return d.id; })).forEach(function(d) {
				selectedDays[d] = true;
			});

			var dayChipsWrap = E('div', { 'style': 'display:flex;flex-wrap:wrap;gap:6px;align-items:center;' });
			var dayChipEls = {};
			function syncDayChipUI() {
				DAY_DEFS.forEach(function(d) {
					if (dayChipEls[d.id])
						dayChipEls[d.id].classList.toggle('is-active', !!selectedDays[d.id]);
				});
			}
			DAY_DEFS.forEach(function(d) {
				var chip = E('span', {
					'class': 'qa-chip' + (selectedDays[d.id] ? ' is-active' : ''),
					'click': function() {
						selectedDays[d.id] = !selectedDays[d.id];
						syncDayChipUI();
					}
				}, d.label);
				dayChipEls[d.id] = chip;
				dayChipsWrap.appendChild(chip);
			});

			function updateScheduleBadge(sc) {
				if (sc && sc.enabled && sc.cron_active) {
					schedBadge.className = 'gw-badge gw-badge-on';
					schedBadge.textContent = _('Scheduled');
					if (sc.cron_line) {
						schedCronCode.style.display = 'inline';
						schedCronCode.textContent = sc.cron_line.replace(' /usr/bin/quickactions-ram-release release --scheduled', '');
					}
				} else {
					schedBadge.className = 'gw-badge gw-badge-off';
					schedBadge.textContent = _('Disabled');
					schedCronCode.style.display = 'none';
				}
			}
			updateScheduleBadge(sched);

			var saveSchedBtn = E('button', {
				'class': 'btn cbi-button cbi-button-apply important',
				'click': function() {
					var tVal = String(schedTimeInput.value || '').trim().slice(0, 5);
					if (!/^([01]\d|2[0-3]):([0-5]\d)$/.test(tVal)) {
						notifyToast(_('Error'), _('Invalid time format. Please use HH:MM (24-hour format).'), 'danger');
						return;
					}
					var chosenDays = DAY_DEFS.map(function(d) { return d.id; }).filter(function(id) { return !!selectedDays[id]; });
					if (schedEnableCb.checked && !chosenDays.length) {
						notifyToast(_('Error'), _('Please select at least one day for scheduled RAM release.'), 'danger');
						return;
					}

					saveSchedBtn.disabled = true;
					L.resolveDefault(rpcSaveSchedule(
						schedEnableCb.checked ? '1' : '0',
						tVal,
						chosenDays.join(' '),
						schedModeSel.value || '3',
						schedCompactCb.checked ? '1' : '0',
						schedThresholdSel.value || '0'
					), {}).then(function(r) {
						saveSchedBtn.disabled = false;
						if (!r || r.ok === false) {
							notifyToast(_('Save Failed'), (r && r.error) ? r.error : _('Failed to save schedule'), 'danger');
							return;
						}
						if (r.schedule) updateScheduleBadge(r.schedule);
						if (r.log != null) setLogContent(r.log);
						try { uci.unload('quickactions'); } catch (e) {}
						notifyToast(_('Saved & Applied'), _('RAM release schedule updated.'), 'info', 4000);
					}).catch(function(err) {
						saveSchedBtn.disabled = false;
						notifyToast(_('Error'), (err && err.message) ? err.message : String(err), 'danger');
					});
				}
			}, _('Save & Apply Schedule'));

			var scheduleCard = E('div', { 'class': 'qa-card', 'id': 'qa-syscontrol-schedule' }, [
				E('div', { 'style': 'display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:8px;margin-bottom:12px;' }, [
					E('h3', { 'style': 'margin:0;font-size:1.05em;' }, _('RAM Release Schedule')),
					E('div', { 'style': 'display:flex;align-items:center;gap:8px;flex-wrap:wrap;' }, [schedBadge, schedCronCode])
				]),
				E('div', { 'style': 'display:grid;grid-template-columns:repeat(auto-fit,minmax(240px,1fr));gap:12px;margin-bottom:12px;' }, [
					E('div', {}, [
						E('label', { 'style': 'display:block;font-size:0.86em;font-weight:600;margin-bottom:5px;' }, _('Enable')),
						E('label', { 'style': 'display:inline-flex;align-items:center;gap:8px;cursor:pointer;padding-top:4px;' }, [
							schedEnableCb,
							_('Enable automatic RAM release schedule')
						])
					]),
					E('div', {}, [
						E('label', { 'style': 'display:block;font-size:0.86em;font-weight:600;margin-bottom:5px;' }, _('Time (24-hour HH:MM)')),
						schedTimeInput
					]),
					E('div', {}, [
						E('label', { 'style': 'display:block;font-size:0.86em;font-weight:600;margin-bottom:5px;' }, _('Trigger Condition')),
						schedThresholdSel
					]),
					E('div', {}, [
						E('label', { 'style': 'display:block;font-size:0.86em;font-weight:600;margin-bottom:5px;' }, _('Release Mode')),
						schedModeSel,
						E('label', { 'style': 'display:flex;align-items:center;gap:6px;font-size:0.85em;margin-top:6px;cursor:pointer;' }, [
							schedCompactCb,
							_('Compact memory fragmentation')
						])
					])
				]),
				E('div', { 'style': 'margin-bottom:10px;' }, [
					E('div', { 'style': 'display:flex;align-items:center;gap:10px;flex-wrap:wrap;margin-bottom:6px;' }, [
						E('label', { 'style': 'font-size:0.86em;font-weight:600;' }, _('Days')),
						E('button', {
							'type': 'button',
							'class': 'btn cbi-button',
							'style': 'padding:1px 8px;font-size:0.78em;',
							'click': function() {
								DAY_DEFS.forEach(function(d) { selectedDays[d.id] = true; });
								syncDayChipUI();
							}
						}, _('Every Day')),
						E('button', {
							'type': 'button',
							'class': 'btn cbi-button',
							'style': 'padding:1px 8px;font-size:0.78em;',
							'click': function() {
								DAY_DEFS.forEach(function(d) { selectedDays[d.id] = (d.id !== 'sat' && d.id !== 'sun'); });
								syncDayChipUI();
							}
						}, _('Weekdays'))
					]),
					dayChipsWrap
				]),
				E('div', { 'class': 'qa-page-actions' }, [saveSchedBtn])
			]);

			// ---- 4. RAM Release Log Card ----
			var clearLogBtn = E('button', {
				'class': 'btn cbi-button cbi-button-remove',
				'click': function() {
					if (!confirm(_('Clear RAM release log?'))) return;
					clearLogBtn.disabled = true;
					L.resolveDefault(rpcClearLog(), {}).then(function() {
						clearLogBtn.disabled = false;
						setLogContent('');
						notifyToast(_('Cleared'), _('RAM release log cleared.'), 'info', 3000);
					}).catch(function() {
						clearLogBtn.disabled = false;
					});
				}
			}, _('Clear Log'));

			var refreshLogBtn = E('button', {
				'class': 'btn cbi-button',
				'click': function() {
					L.resolveDefault(rpcStatus(), {}).then(function(st) {
						if (st && st.memory) renderMemoryWidgets(st.memory);
						if (st && st.schedule) updateScheduleBadge(st.schedule);
						if (st && st.log != null) setLogContent(st.log);
					});
				}
			}, _('↻ Refresh'));

			var logCard = E('div', { 'class': 'qa-card', 'id': 'qa-syscontrol-log' }, [
				E('div', { 'style': 'display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:8px;margin-bottom:8px;' }, [
					E('h3', { 'style': 'margin:0;font-size:1.05em;' }, _('RAM Release Log')),
					E('div', { 'style': 'display:flex;gap:8px;' }, [refreshLogBtn, clearLogBtn])
				]),
				logPre
			]);

			// Managed 5s auto-refresh while on System Control tab
			self._syscontrolTimer = window.setInterval(function() {
				if (self.activeTab !== 'syscontrol') return;
				L.resolveDefault(rpcStatus(), {}).then(function(st) {
					if (self.activeTab !== 'syscontrol' || !st) return;
					if (st.memory) renderMemoryWidgets(st.memory);
					if (st.schedule) updateScheduleBadge(st.schedule);
					if (st.log != null) setLogContent(st.log);
				});
			}, 5000);

			if (focusSection === 'power') {
				window.setTimeout(function() {
					if (powerCard && typeof powerCard.scrollIntoView === 'function')
						powerCard.scrollIntoView({ behavior: 'smooth', block: 'start' });
				}, 50);
			}

			return E('div', {}, [ramCard, powerCard, scheduleCard, logCard]);
		});
	},

	// ------------------------------------------------------------------------
	// Reusable Segmented Pill Hub Helper & 6-Tab Main View Router
	// ------------------------------------------------------------------------
	renderPillHub: function(groupId, items, activeSub) {
		var self = this;
		var validIds = items.map(function(i) { return i.id; });
		var chosen = (validIds.indexOf(activeSub) !== -1) ? activeSub : items[0].id;
		this._activeSubMap = this._activeSubMap || {};
		this._activeSubMap[groupId] = chosen;

		var subBar = E('div', { 'class': 'qa-subbar' });
		var subPane = E('div');
		var pillMap = {};

		function selectPill(subId, updateHash) {
			if (validIds.indexOf(subId) === -1) subId = items[0].id;
			self.clearSubTimers();
			self._activeSubMap[groupId] = subId;
			Object.keys(pillMap).forEach(function(k) {
				pillMap[k].classList.toggle('is-active', k === subId);
			});
			if (updateHash !== false) {
				try {
					var targetHash = '#' + groupId + '/' + subId;
					if (window.location.hash !== targetHash && window.history && window.history.replaceState)
						window.history.replaceState(null, '', targetHash);
				} catch (e) {}
			}
			dom.content(subPane, E('p', { 'style': 'color:var(--qa-muted);padding:12px 0;' }, _('Loading...')));
			var hit = items.filter(function(i) { return i.id === subId; })[0];
			return Promise.resolve(hit.render()).then(function(node) {
				if (self.activeTab === groupId && self._activeSubMap[groupId] === subId && node)
					dom.content(subPane, node);
			}).catch(function(err) {
				dom.content(subPane, E('div', { 'class': 'alert-message error' },
					_('Error: %s').format(err && err.message ? err.message : String(err))));
			});
		}

		items.forEach(function(it) {
			var p = E('div', {
				'class': 'qa-pill' + (it.id === chosen ? ' is-active' : ''),
				'click': function() { selectPill(it.id, true); }
			}, it.label);
			pillMap[it.id] = p;
			subBar.appendChild(p);
		});

		this._hubSelectFn = this._hubSelectFn || {};
		this._hubSelectFn[groupId] = selectPill;
		selectPill(chosen, true);

		return E('div', {}, [
			E('div', {}, [subBar]),
			subPane
		]);
	},

	render: function(data) {
		var self = this;
		ensureScopedStyles();

		var wizData = (data && data.wizData) || {};
		var hasWireless = !!(data && data.hasWireless != null ? data.hasWireless : wizData.hasWireless);
		var hasNginx = !!(data && data.hasNginx != null ? data.hasNginx : wizData.hasNginx);
		var hasTtyd = !!(data && data.hasTtyd != null ? data.hasTtyd : this.hasTtyd);
		this.hasWireless = hasWireless;
		this.hasNginx = hasNginx;
		this.hasTtyd = hasTtyd;
		this._activeSubMap = this._activeSubMap || {};
		this._hubSelectFn = {};

		// Streamlined Tab Architecture (adapts dynamically to WiFi / ttyd availability)
		var tabs = [
			{ id: 'wizard',     label: _('Setup Wizard') },
			{ id: 'dashboard',  label: _('Quick Panel') }
		];
		if (hasWireless)
			tabs.push({ id: 'network', label: _('Network & Wireless') });
		tabs.push(
			{ id: 'automation', label: _('Automation') },
			{ id: 'syscontrol', label: _('System Control') },
			{ id: 'terminal',   label: hasTtyd ? _('Terminal & Scripts') : _('Commands & Scripts') },
			{ id: 'system',     label: _('Services & Logs') },
			{ id: 'advedit',    label: _('Advanced Edit') }
		);
		var knownIds = tabs.map(function(t) { return t.id; });

		var LEGACY_ROUTES = {
			'netwizard':    { tab: 'wizard',     sub: '' },
			'essential':    { tab: 'dashboard',  sub: '' },
			'tools':        { tab: 'dashboard',  sub: '' },
			'config':       { tab: 'dashboard',  sub: 'config' },
			'shortcuts':    { tab: 'dashboard',  sub: '' },
			'advancededit': { tab: 'advedit',    sub: '' },
			'release-ram':  { tab: 'syscontrol', sub: '' },
			'release_ram':  { tab: 'syscontrol', sub: '' },
			'reboot':       { tab: 'syscontrol', sub: 'power' },
			'shutdown':     { tab: 'syscontrol', sub: 'power' },
			'guestwifi':    { tab: 'network',    sub: 'guestwifi' },
			'wireless':     { tab: 'network',    sub: 'wireless' },
			'taskplan':     { tab: 'automation', sub: 'taskplan' },
			'crontab':      { tab: 'automation', sub: 'crontab' },
			'hotplug':      { tab: 'automation', sub: 'hotplug' },
			'ttyd':         { tab: 'terminal',   sub: 'ttyd' },
			'command':      { tab: 'terminal',   sub: 'command' },
			'scripts':      { tab: 'terminal',   sub: 'scripts' },
			'services':     { tab: 'system',     sub: 'services' },
			'logs':         { tab: 'system',     sub: 'logs' },
			'dependencies': { tab: 'system',     sub: 'packages' }
		};

		function parseRoute(raw) {
			var clean = String(raw || '').replace(/^#/, '').split('?')[0].trim();
			if (!clean) return { tab: 'wizard', sub: '' };
			var parts = clean.split('/');
			var head = (parts[0] || '').trim();
			var sub = (parts[1] || '').trim();
			if (LEGACY_ROUTES[head]) {
				var targetTab = LEGACY_ROUTES[head].tab;
				if (knownIds.indexOf(targetTab) === -1)
					return { tab: 'wizard', sub: '' };
				return {
					tab: targetTab,
					sub: sub || LEGACY_ROUTES[head].sub
				};
			}
			if (knownIds.indexOf(head) !== -1)
				return { tab: head, sub: sub };
			return { tab: 'wizard', sub: '' };
		}

		var tabBar = E('div', { 'class': 'qa-tabbar' });
		var tabContent = E('div');
		var tabButtons = {};

		function showTab(rawTarget) {
			var route = parseRoute(rawTarget);
			var id = route.tab;
			var sub = route.sub || self._activeSubMap[id] || '';

			// Fast in-place pill switch if already on the same hub tab (except dashboard reload)
			if (self.activeTab === id && route.sub && id !== 'dashboard' && id !== 'wizard' && self._hubSelectFn[id]) {
				return self._hubSelectFn[id](route.sub, true);
			}

			self.activeTab = id;
			self.clearSubTimers();

			try {
				var newHash = '#' + id + (sub && id !== 'wizard' && id !== 'dashboard' ? '/' + sub : '');
				if (window.location.hash !== newHash && window.history && window.history.replaceState)
					window.history.replaceState(null, '', newHash);
			} catch (e) {}

			Object.keys(tabButtons).forEach(function(tid) {
				tabButtons[tid].classList.toggle('is-active', tid === id);
			});

			dom.content(tabContent, E('p', { 'style': 'color:var(--qa-muted);padding:16px 0;' }, _('Loading...')));

			return Promise.resolve().then(function() {
				switch (id) {
					case 'wizard':
						return self.renderSetupWizard(wizData);

					case 'dashboard':
						return self.renderQuickPanel(route.sub === 'config');

					case 'syscontrol':
						return self.renderSysControl(sub);

					case 'network':
						return self.renderPillHub('network', [
							{ id: 'guestwifi', label: _('Guest Wi-Fi'),         render: function() { return self.renderGuestWifi(); } },
							{ id: 'wireless',  label: _('Wireless Quick Edit'), render: function() { return self.renderWirelessOverview(); } }
						], sub || 'guestwifi');

					case 'automation':
						return self.renderPillHub('automation', [
							{ id: 'taskplan', label: _('Preset & Boot Tasks'), render: function() { return self.renderTaskPlan(); } },
							{ id: 'crontab',  label: _('Crontab Builder'),     render: function() { return self.renderCrontabWizard(); } },
							{ id: 'hotplug',  label: _('Hotplug & Monitor'),   render: function() { return self.renderHotplug(); } }
						], sub || 'taskplan');

					case 'terminal':
						var termItems = [];
						if (hasTtyd) {
							termItems.push({
								id: 'ttyd',
								label: _('Web Terminal'),
								render: function() {
									return L.resolveDefault(uci.unload('ttyd'), null).then(function() {
										return L.resolveDefault(uci.load('ttyd'), null);
									}).then(function() {
										return self.renderTtyd();
									});
								}
							});
						}
						termItems.push(
							{ id: 'command', label: _('Quick Command'),  render: function() { return self.renderCommand(); } },
							{ id: 'scripts', label: _('Script Manager'), render: function() { return self.renderScripts(); } }
						);
						return self.renderPillHub('terminal', termItems, sub || (hasTtyd ? 'ttyd' : 'command'));

					case 'system':
						return self.renderPillHub('system', [
							{ id: 'services', label: _('System Services'),      render: function() { return self.renderServices(); } },
							{ id: 'logs',     label: _('System Logs'),          render: function() { return self.renderLogs(); } },
							{ id: 'packages', label: _('Package Dependencies'), render: function() { return self.renderDependencies(); } }
						], sub || 'services');

					case 'advedit':
						return self.renderAdvancedEdit(sub);
				}
			}).then(function(node) {
				if (self.activeTab === id && node)
					dom.content(tabContent, node);
			}).catch(function(err) {
				dom.content(tabContent, E('div', { 'class': 'alert-message error' },
					_('Error: %s').format(err && err.message ? err.message : String(err))));
			});
		}

		tabs.forEach(function(t) {
			var b = E('div', { 'class': 'qa-tab', 'click': function() { showTab(t.id); } }, t.label);
			tabButtons[t.id] = b;
			tabBar.appendChild(b);
		});

		var pendingBar = E('div', {
			'id': 'qa-pending-bar',
			'style': 'display:none;background:rgba(255,193,7,0.16);border:1px solid rgba(255,193,7,0.5);border-radius:6px;padding:10px 14px;margin-bottom:14px;align-items:center;gap:12px;flex-wrap:wrap;'
		}, [
			E('span', { 'id': 'qa-pending-count', 'style': 'font-weight:bold;' }, ''),
			E('span', { 'style': 'flex:1;' }),
			E('button', {
				'class': 'btn cbi-button cbi-button-reset',
				'click': function() {
					if (!confirm(_('Discard ALL pending UCI changes?'))) return;
					Promise.resolve(ui.changes.revert()).then(function() {
						self.refreshPendingCount();
					});
				}
			}, _('Discard All')),
			E('button', {
				'class': 'btn cbi-button cbi-button-apply important',
				'click': function() { self.pendingApply(); }
			}, _('Save & Apply All'))
		]);

		this.switchTab = showTab;

		// Register managed poller via LuCI.poll (automatically cleaned up on SPA view switch)
		if (this._pollFn) poll.remove(this._pollFn);
		this._pollFn = L.bind(this.pollTick, this);
		poll.add(this._pollFn, this.pollInterval);

		if (this._hashListener)
			window.removeEventListener('hashchange', this._hashListener);
		this._hashListener = function() {
			var r = parseRoute(window.location.hash);
			var curSub = self._activeSubMap[r.tab] || '';
			if (r.tab !== self.activeTab || (r.sub && r.sub !== curSub))
				showTab(window.location.hash);
		};
		window.addEventListener('hashchange', this._hashListener);

		showTab(window.location.hash || 'wizard');
		this.refreshPendingCount();

		return E('div', { 'class': 'cbi-map qa-root' }, [
			E('h2', { 'style': 'margin-bottom:4px;' }, _('Quick Actions')),
			E('p', { 'style': 'margin:0 0 16px 0;color:var(--qa-muted);font-size:0.94em;' },
				_('Setup Wizard, Network Management, Automation & System Tools')),
			pendingBar,
			tabBar,
			tabContent
		]);
	},

	// Disable global LuCI page footer buttons (each tab provides dedicated contextual action buttons)
	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
