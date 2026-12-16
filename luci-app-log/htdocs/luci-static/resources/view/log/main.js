'use strict';
'require view';
'require rpc';
'require uci';
'require ui';
'require dom';

const callLogReadLines = rpc.declare({
	object: 'log',
	method: 'read',
	params: [ 'lines', 'stream', 'oneshot' ]
});

const callLogReadAll = rpc.declare({
	object: 'log',
	method: 'read',
	params: [ 'stream', 'oneshot' ]
});

const callGetSysInfo = rpc.declare({
	object: 'luci.log',
	method: 'getSysInfo',
	expect: { '': {} }
});

const callGetKernelLog = rpc.declare({
	object: 'luci.log',
	method: 'getKernelLog',
	params: [ 'lines' ],
	expect: { '': {} }
});

const callReadExternalSyslog = rpc.declare({
	object: 'luci.log',
	method: 'readExternalSyslog',
	params: [ 'max_bytes' ],
	expect: { '': {} }
});

const callListLogFiles = rpc.declare({
	object: 'luci.log',
	method: 'listLogFiles',
	expect: { '': {} }
});

function extractLogFiles(res) {
	if (Array.isArray(res))
		return res;
	if (res && Array.isArray(res.files))
		return res.files;
	return [];
}

const callReadLogFile = rpc.declare({
	object: 'luci.log',
	method: 'readLogFile',
	params: [ 'path', 'max_bytes' ],
	expect: { '': {} }
});

const callClearLog = rpc.declare({
	object: 'luci.log',
	method: 'clearLog',
	params: [ 'path' ],
	expect: { '': {} }
});

const callRestartLogd = rpc.declare({
	object: 'luci.log',
	method: 'restartLogd',
	params: [ 'confirm' ],
	expect: { '': {} }
});

const FACILITIES = {
	0: 'kern',
	1: 'user',
	2: 'mail',
	3: 'daemon',
	4: 'auth',
	5: 'syslog',
	6: 'lpr',
	7: 'news',
	8: 'uucp',
	9: 'cron',
	10: 'authpriv',
	11: 'ftp',
	16: 'local0',
	17: 'local1',
	18: 'local2',
	19: 'local3',
	20: 'local4',
	21: 'local5',
	22: 'local6',
	23: 'local7'
};

const FACILITY_BY_NAME = {};
Object.keys(FACILITIES).forEach(function(k) {
	FACILITY_BY_NAME[FACILITIES[k]] = parseInt(k, 10);
});

const SEVERITY_NAMES = [
	'EMERG',
	'ALERT',
	'CRIT',
	'ERR',
	'WARN',
	'NOTICE',
	'INFO',
	'DEBUG'
];

const SEVERITY_BY_NAME = {
	'emerg': 0, 'panic': 0,
	'alert': 1,
	'crit': 2, 'critical': 2, 'fatal': 2,
	'err': 3, 'error': 3,
	'warn': 4, 'warning': 4,
	'notice': 5,
	'info': 6,
	'debug': 7, 'trace': 7
};

const MONTHS_MAP = {
	Jan: 0, Feb: 1, Mar: 2, Apr: 3, May: 4, Jun: 5,
	Jul: 6, Aug: 7, Sep: 8, Oct: 9, Nov: 10, Dec: 11
};

const RE_ANSI_CSI = new RegExp('\\x1b\\[[0-9;]*[A-Za-z]', 'g');

function stripAnsiCodes(str) {
	if (!str || str.indexOf('\x1b') < 0)
		return str || '';
	return str.replace(RE_ANSI_CSI, '');
}

function utf8ByteLength(str) {
	if (!str)
		return 0;
	if (typeof TextEncoder === 'function') {
		try {
			return new TextEncoder().encode(str).length;
		}
		catch (e) {}
	}
	return unescape(encodeURIComponent(str)).length;
}

function parseCssColor(raw) {
	if (!raw || typeof raw !== 'string')
		return null;
	const s = raw.trim();
	if (!s || s === 'transparent' || s === 'none' || s === 'inherit' || s === 'initial')
		return null;

	if (s.charAt(0) === '#') {
		const hex = s.slice(1);
		if (hex.length === 3 || hex.length === 4) {
			const r = parseInt(hex.charAt(0) + hex.charAt(0), 16);
			const g = parseInt(hex.charAt(1) + hex.charAt(1), 16);
			const b = parseInt(hex.charAt(2) + hex.charAt(2), 16);
			const a = hex.length === 4 ? (parseInt(hex.charAt(3) + hex.charAt(3), 16) / 255) : 1;
			if (!isNaN(r) && !isNaN(g) && !isNaN(b))
				return { r, g, b, a };
		}
		else if (hex.length === 6 || hex.length === 8) {
			const r = parseInt(hex.slice(0, 2), 16);
			const g = parseInt(hex.slice(2, 4), 16);
			const b = parseInt(hex.slice(4, 6), 16);
			const a = hex.length === 8 ? (parseInt(hex.slice(6, 8), 16) / 255) : 1;
			if (!isNaN(r) && !isNaN(g) && !isNaN(b))
				return { r, g, b, a };
		}
		return null;
	}

	const m = s.match(new RegExp('^rgba?\\(\\s*(\\d+(?:\\.\\d+)?)\\s*[,\\s]\\s*(\\d+(?:\\.\\d+)?)\\s*[,\\s]\\s*(\\d+(?:\\.\\d+)?)(?:\\s*[,/]\\s*(\\d*(?:\\.\\d+)?%?))?\\s*\\)', 'i'));
	if (m) {
		const r = Math.min(255, Math.max(0, Math.round(parseFloat(m[1]))));
		const g = Math.min(255, Math.max(0, Math.round(parseFloat(m[2]))));
		const b = Math.min(255, Math.max(0, Math.round(parseFloat(m[3]))));
		let a = 1;
		if (m[4] != null && m[4] !== '') {
			a = m[4].slice(-1) === '%' ? (parseFloat(m[4]) / 100) : parseFloat(m[4]);
		}
		if (!isNaN(r) && !isNaN(g) && !isNaN(b) && !isNaN(a))
			return { r, g, b, a };
	}

	return null;
}

function relativeLuminance(c) {
	const lin = function(v) {
		const n = v / 255;
		return n <= 0.03928 ? (n / 12.92) : Math.pow((n + 0.055) / 1.055, 2.4);
	};
	return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
}

function isUsableAccentColor(c) {
	if (!c || c.a < 0.25)
		return false;
	const max = Math.max(c.r, c.g, c.b);
	const min = Math.min(c.r, c.g, c.b);
	const lum = relativeLuminance(c);
	// Reject pure white / near-white / pure black neutral surfaces when probing button backgrounds
	if (lum > 0.9 || lum < 0.015)
		return false;
	if ((max - min) < 14 && (lum > 0.72 || lum < 0.08))
		return false;
	return true;
}

function getScenarios() {
	return [
		{ id: 'all', label: _('All Logs'), pattern: '', maxSev: 7 },
		{ id: 'warn_plus', label: _('Warnings & Errors'), pattern: '', maxSev: 4, isWarn: true },
		{
			id: 'wan',
			label: _('WAN & Dial-up'),
			pattern: '\\b(netifd|pppd|pppoe|udhcpc|odhcp6c|mwan3|wan|wan6|modem|wwan|qmi|mbim)\\b',
			isRegex: true
		},
		{
			id: 'wifi',
			label: _('Wi-Fi & Wireless'),
			pattern: '\\b(hostapd|wpa_supplicant|mt76|mt79\\d+|ath1[012]k|cfg80211|mac80211|ieee80211|wlan\\d*|phy\\d*|ap-sta|deauth|disassoc|eapol|dfs)\\b',
			isRegex: true
		},
		{
			id: 'dns_dhcp',
			label: _('DHCP & DNS'),
			pattern: '\\b(dnsmasq|dnsmasq-dhcp|odhcpd|mosdns|smartdns|unbound|adguard|dhcp(ack|offer|request|discover|nak)|rebind)\\b',
			isRegex: true
		},
		{
			id: 'firewall',
			label: _('Firewall & NAT'),
			pattern: '\\b(firewall|fw4|nft|iptables|conntrack|miniupnpd|upnp|drop|reject|nat)\\b',
			isRegex: true
		},
		{
			id: 'system_auth',
			label: _('System & Auth'),
			pattern: '\\b(procd|dropbear|uhttpd|luci|sysupgrade|cron|crond|kmodloader|oom-kill|auth|login)\\b',
			isRegex: true
		},
		{
			id: 'storage',
			label: _('Storage & USB'),
			pattern: '\\b(usb|xhci|ehci|nvme|mmc|sd[a-z]\\d*|ext4|f2fs|squashfs|overlayfs|jffs2|ubifs|blockd|mount)\\b',
			isRegex: true
		}
	];
}

function getDiagnosticRules() {
	return [
		{
			re: new RegExp('Timeout waiting for PADO packets', 'i'),
			title: _('PPPoE PADO Timeout (No Response from Modem)'),
			advice: _('Check whether the optical modem is in bridge mode, verify the WAN cable or VLAN ID settings, and confirm whether your ISP binds a specific MAC address.')
		},
		{
			re: new RegExp('(PAP|CHAP) authentication failed|E=691', 'i'),
			title: _('PPPoE Authentication Failed'),
			advice: _('Verify your broadband username and password, or check with your ISP whether the account is suspended or locked due to rapid redialing.')
		},
		{
			re: new RegExp('LCP terminated by peer|No response to \\d+ echo-requests', 'i'),
			title: _('PPPoE Link Dropped or Keepalive Timeout'),
			advice: _('Usually caused by ISP scheduled session reset, optical modem reboot, or unstable upstream fiber/cable link.')
		},
		{
			re: new RegExp('AP-STA-POSSIBLE-PSK-MISMATCH|4-Way Handshake failed', 'i'),
			title: _('Wi-Fi Password Mismatch or WPA3/PMF Incompatibility'),
			advice: _('The client entered an incorrect Wi-Fi password, or an older device cannot negotiate WPA3 / 802.11w (PMF). Try WPA2-PSK with 802.11w disabled if legacy clients fail to connect.')
		},
		{
			re: new RegExp('DFS-CAC-START|DFS-RADAR-DETECTED', 'i'),
			title: _('5GHz DFS Radar Channel Scan / Switch'),
			advice: _('5GHz DFS channels require a 60-second silent radar check (CAC) before broadcasting and jump channels upon radar signals. Use non-DFS channels (36-48 or 149-165) for instant availability.')
		},
		{
			re: new RegExp('Maximum number of concurrent DNS queries reached', 'i'),
			title: _('dnsmasq Concurrent DNS Query Queue Exhausted'),
			advice: _('Upstream DNS servers are unreachable/slow, or a DNS forwarding loop exists (e.g. between dnsmasq and MosDNS/SmartDNS/proxy plugins). Check upstream DNS settings and forwarding ports.')
		},
		{
			re: new RegExp('possible DNS-rebind attack detected', 'i'),
			title: _('DNS Rebind Protection Blocked Private IP Answer'),
			advice: _('A domain resolved to a private LAN IP or proxy Fake-IP. Whitelist trusted internal domains under Network -> DHCP and DNS -> Rebind protection.')
		},
		{
			re: new RegExp('nf_conntrack: table full, dropping packet', 'i'),
			title: _('Netfilter Conntrack Table Full (Dropping Packets)'),
			advice: _('Active connections exceeded nf_conntrack_max (common during heavy P2P/BT traffic). Check LAN clients for connection floods or raise net.netfilter.nf_conntrack_max.')
		},
		{
			re: new RegExp('Out of memory: Killed process|oom-kill|invoked oom-killer', 'i'),
			title: _('System Out of Memory (OOM Killer Triggered)'),
			advice: _('Available RAM was exhausted and the kernel terminated a process. Check large proxy rule-sets, /tmp tmpfs usage, or memory-heavy services.')
		},
		{
			re: new RegExp('No space left on device|overlayfs:.*failed', 'i'),
			title: _('Filesystem or /tmp RAM Disk Full'),
			advice: _('Check /overlay free flash space and /tmp memory usage. Large unrotated log files in /tmp or oversized packages can exhaust writable storage.')
		},
		{
			re: new RegExp('(EXT4-fs|F2FS-fs|SQUASHFS|UBIFS|JFFS2) error|I/O error, dev', 'i'),
			title: _('Storage or Filesystem Read/Write Error'),
			advice: _('Detected filesystem corruption or flash/USB media I/O errors. Back up your configuration immediately and inspect the storage device.')
		},
		{
			re: new RegExp('bad password attempt|failed login on|Exit before auth', 'i'),
			title: _('Failed SSH or Web Login Attempt'),
			advice: _('If repeated attempts originate from unfamiliar public IPs, disable WAN SSH/Web exposure immediately and use WireGuard/VPN or SSH keys instead.')
		},
		{
			re: new RegExp('segfault at|Unable to handle kernel|Internal error: Oops|Kernel panic', 'i'),
			title: _('Process Segfault or Kernel Oops / Panic'),
			advice: _('A binary or kernel driver hit an invalid memory access. Use Export Diagnostic Report to save the full call trace for firmware troubleshooting.')
		},
		{
			re: new RegExp('Instance .* s in a crash loop|respawned too fast', 'i'),
			title: _('Service Crash Loop Throttled by procd'),
			advice: _('The service exited repeatedly upon startup and was paused by procd. Check its configuration syntax, listening port conflicts, or missing runtime dependencies.')
		},
		{
			re: new RegExp('Link is Down|entered disabled state|carrier lost', 'i'),
			title: _('Ethernet / Port Physical Carrier Lost'),
			advice: _('Ethernet cable unplugged, peer switch/modem restarted, or link speed/duplex negotiation flapped.')
		}
	];
}

function pad2(n) {
	return n < 10 ? '0' + n : '' + n;
}

function pad3(n) {
	if (n < 10) return '00' + n;
	if (n < 100) return '0' + n;
	return '' + n;
}

function formatWallTime(ms, withDate, withMs) {
	if (ms == null || isNaN(ms) || ms <= 0)
		return '--:--:--';
	const d = new Date(ms);
	const hms = pad2(d.getHours()) + ':' + pad2(d.getMinutes()) + ':' + pad2(d.getSeconds()) +
		(withMs ? '.' + pad3(d.getMilliseconds()) : '');
	if (!withDate)
		return hms;
	return d.getFullYear() + '-' + pad2(d.getMonth() + 1) + '-' + pad2(d.getDate()) + ' ' + hms;
}

function formatBytes(bytes) {
	const b = Number(bytes) || 0;
	if (b < 1024) return b + ' B';
	if (b < 1048576) return (b / 1024).toFixed(1) + ' KiB';
	return (b / 1048576).toFixed(2) + ' MiB';
}

function formatUptime(sec) {
	const s = Math.floor(Number(sec) || 0);
	const d = Math.floor(s / 86400);
	const h = Math.floor((s % 86400) / 3600);
	const m = Math.floor((s % 3600) / 60);
	if (d > 0)
		return d + 'd ' + h + 'h ' + m + 'm';
	if (h > 0)
		return h + 'h ' + m + 'm';
	return m + 'm ' + (s % 60) + 's';
}

function isPrivateIPv4(a, b) {
	if (a === 10 || a === 127 || a === 0)
		return true;
	if (a === 192 && b === 168)
		return true;
	if (a === 172 && b >= 16 && b <= 31)
		return true;
	if (a === 169 && b === 254)
		return true;
	if (a === 100 && b >= 64 && b <= 127)
		return true;
	if (a >= 224)
		return true;
	return false;
}

function maskSensitiveText(str) {
	if (!str)
		return '';
	let out = String(str);

	// 1. Mask credentials embedded in URLs (e.g. https://user:pass@host or socks5://user:pass@ip)
	out = out.replace(new RegExp('([A-Za-z][A-Za-z0-9+.-]*://)([^/\\s:@]+):([^/\\s@]+)@', 'g'), '$1***:***@');

	// 2. Mask MAC addresses while keeping OUI vendor prefix (aa:bb:cc:**:**:**)
	out = out.replace(new RegExp('\\b([0-9A-Fa-f]{2}[:-][0-9A-Fa-f]{2}[:-][0-9A-Fa-f]{2})([:-][0-9A-Fa-f]{2}){3}\\b', 'g'), '$1:**:**:**');

	// 3. Mask public IPv4 addresses while preserving private LAN / loopback / CGNAT / multicast addresses
	out = out.replace(new RegExp('\\b(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})\\b', 'g'), function(full, s1, s2, s3, s4) {
		const a = parseInt(s1, 10), b = parseInt(s2, 10), c = parseInt(s3, 10), d = parseInt(s4, 10);
		if (a > 255 || b > 255 || c > 255 || d > 255)
			return full;
		if (isPrivateIPv4(a, b))
			return full;
		return s1 + '.' + s2 + '.*.*';
	});

	// 4. Mask global unicast IPv6 addresses & DHCPv6-PD prefixes (2xxx: / 3xxx:, including compressed 240e::1 and trailing ::/60), keep fe80:: / fd00:: / ::1
	out = out.replace(new RegExp('\\b([23][0-9a-fA-F]{3}):([0-9a-fA-F:]{1,35})', 'g'), function(full, prefix, rest) {
		if (rest.indexOf(':') < 0 && rest.length > 4)
			return full;
		return prefix + ':****::****';
	});

	// 5. Mask Bearer tokens and common credential key=value patterns in logs
	out = out.replace(new RegExp('(\\bBearer\\s+)[A-Za-z0-9._~+/=-]{8,}', 'gi'), '$1******');
	out = out.replace(new RegExp('(\\b(?:password|passwd|pppoe_passwd|secret|token|api_key|apikey|auth_key|access_key|private_key|preshared_key)\\s*[=:]\\s*)(?:"[^"]*"|\'[^\']*\'|[^\\s,;\\"\']+)', 'gi'), '$1******');

	return out;
}

function splitTagAndBody(rawMsg, fallbackTag) {
	const msg = String(rawMsg || '');
	const m = msg.match(new RegExp('^([A-Za-z0-9_./+-]{1,48})(?:\\[(\\d+)\\])?:\\s+(.*)$', 's'));
	if (m) {
		return {
			tag: m[1],
			pid: m[2] || '',
			body: m[3]
		};
	}
	return {
		tag: fallbackTag || 'system',
		pid: '',
		body: msg
	};
}

function normalizeUbusSyslog(list) {
	if (!Array.isArray(list))
		return [];
	const out = [];
	for (let i = 0; i < list.length; i++) {
		const item = list[i];
		if (!item || typeof item !== 'object')
			continue;
		const pri = typeof item.priority === 'number' ? item.priority : 6;
		const sev = pri & 7;
		const fac = pri >> 3;
		const isKlog = item.source === 0 || fac === 0;
		const cleanMsg = stripAnsiCodes(item.msg);
		const parsed = splitTagAndBody(cleanMsg, isKlog ? 'kernel' : FACILITIES[fac] || 'system');
		const timeMs = typeof item.time === 'number' ? item.time : null;
		const facName = FACILITIES[fac] || ('fac' + fac);
		const sevName = (SEVERITY_NAMES[sev] || 'INFO').toLowerCase();

		out.push({
			uid: 'sys-' + (item.id != null ? item.id : i),
			seq: item.id != null ? item.id : i,
			origin: isKlog ? 'klog-fwd' : 'syslog',
			time: timeMs,
			ktime: null,
			facility: fac,
			facilityName: facName,
			severity: sev,
			tag: parsed.tag,
			pid: parsed.pid,
			body: parsed.body,
			raw: formatWallTime(timeMs, true, false) + ' ' + facName + '.' + sevName + ' ' + cleanMsg
		});
	}
	return out;
}

function splitKernelTagAndBody(rawMsg, fallbackTag) {
	const msg = String(rawMsg || '').replace(new RegExp('^\\[\\s*[TC]\\d+\\s*\\]\\s*'), '');
	const std = msg.match(new RegExp('^([A-Za-z0-9_./+-]{2,36})(?:\\[(\\d+)\\])?:\\s+(.*)$', 's'));
	if (std)
		return { tag: std[1], pid: std[2] || '', body: std[3] };
	const drv = msg.match(new RegExp('^([A-Za-z0-9_+-]{2,28})\\s+([0-9a-fA-F]{2,4}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\\.[0-9a-fA-F]|[A-Za-z0-9_.:-]+):\\s+(.*)$', 's'));
	if (drv && drv[1] !== 'Command' && drv[1] !== 'Kernel' && drv[1] !== 'Memory')
		return { tag: drv[1], pid: '', body: drv[2] + ': ' + drv[3] };
	return { tag: fallbackTag || 'kernel', pid: '', body: msg };
}

function synthesizeKernelFromSyslog(syslogEntries, bootTimeMs) {
	if (!Array.isArray(syslogEntries))
		return [];
	const out = [];
	const reKtime = new RegExp('^\\[\\s*(\\d+(?:\\.\\d+)?)\\]\\s*(?:\\[\\s*[TC]\\d+\\s*\\]\\s*)?(.*)$', 's');
	for (let i = 0; i < syslogEntries.length; i++) {
		const s = syslogEntries[i];
		if (s.origin !== 'klog-fwd')
			continue;
		let ktime = null;
		let cleanMsg = s.body;
		const m = cleanMsg.match(reKtime);
		if (m) {
			ktime = parseFloat(m[1]);
			cleanMsg = m[2];
		}
		const parsed = splitKernelTagAndBody(cleanMsg, 'kernel');
		const wallTime = (ktime != null && bootTimeMs > 0) ? Math.round(bootTimeMs + ktime * 1000) : s.time;
		out.push({
			uid: 'kfb-' + s.seq,
			seq: out.length + 1,
			origin: 'kernel',
			time: wallTime,
			ktime: ktime,
			facility: 0,
			facilityName: 'kern',
			severity: s.severity,
			tag: parsed.tag,
			pid: parsed.pid,
			body: parsed.body,
			raw: (ktime != null ? ('[' + ktime.toFixed(6) + '] ') : '') + cleanMsg
		});
	}
	return out;
}

function normalizeKernelEntries(entries) {
	if (!Array.isArray(entries))
		return [];
	const out = [];
	for (let i = 0; i < entries.length; i++) {
		const item = entries[i];
		if (!item)
			continue;
		const sev = typeof item.severity === 'number' ? (item.severity & 7) : 6;
		const fac = typeof item.facility === 'number' ? item.facility : 0;
		const cleanMsg = stripAnsiCodes(item.msg);
		const parsed = splitKernelTagAndBody(cleanMsg, fac === 0 ? 'kernel' : 'procd');
		const kprefix = item.ktime != null ? ('[' + item.ktime.toFixed(6) + '] ') : '';

		out.push({
			uid: 'kern-' + (item.id != null ? item.id : i),
			seq: item.id != null ? item.id : i,
			origin: 'kernel',
			time: item.time || null,
			ktime: item.ktime,
			facility: fac,
			facilityName: FACILITIES[fac] || 'kern',
			severity: sev,
			tag: parsed.tag,
			pid: parsed.pid,
			body: parsed.body,
			raw: kprefix + cleanMsg
		});
	}
	return out;
}

function parsePlainLogLines(content, originName, startOffset, bootTimeMs) {
	if (!content)
		return [];
	const rawLines = String(content).split('\n');
	const out = [];
	const nowMs = Date.now();
	const nowYear = new Date(nowMs).getFullYear();
	let cumOffset = Number(startOffset) > 0 ? Number(startOffset) : 0;

	const reLogread = new RegExp('^[A-Z][a-z]{2}\\s+([A-Z][a-z]{2})\\s+(\\d{1,2})\\s+(\\d{2}):(\\d{2}):(\\d{2})\\s+(\\d{4})\\s+([a-z0-9]+)\\.([a-z]+)\\s+(.*)$');
	const reSingBox = new RegExp('^[+-]\\d{4}\\s+(\\d{4})[-/](\\d{1,2})[-/](\\d{1,2})\\s+(\\d{2}):(\\d{2}):(\\d{2})\\s+([A-Za-z]+)\\s+(.*)$');
	const reLogrus = new RegExp('^time="(\\d{4})-(\\d{2})-(\\d{2})[T\\s](\\d{2}):(\\d{2}):(\\d{2})[^"]*"\\s+level=([A-Za-z]+)\\s+msg="(.*)"\\s*$');
	const reIso = new RegExp('^\\[?(\\d{4})[-/](\\d{1,2})[-/](\\d{1,2})[T\\s](\\d{2}):(\\d{2}):(\\d{2})(?:\\.(\\d{1,6}))?(?:Z|[+-]\\d{2}:?\\d{2})?\\]?:?\\s+(.*)$');
	const reRfc3164 = new RegExp('^([A-Z][a-z]{2})\\s+(\\d{1,2})\\s+(\\d{2}):(\\d{2}):(\\d{2})\\s+([^\\s]+)\\s+(.*)$');
	const reKmsg = new RegExp('^(?:<(\\d+)>)?\\[\\s*(\\d+\\.\\d+)\\]\\s*(?:\\[\\s*[TC]\\d+\\s*\\]\\s*)?(.*)$');

	for (let i = 0; i < rawLines.length; i++) {
		const rawLine = rawLines[i];
		const lineBytes = utf8ByteLength(rawLine) + 1;
		const linePos = cumOffset + lineBytes;
		cumOffset = linePos;

		if (!rawLine)
			continue;
		const line = stripAnsiCodes(rawLine.replace(/\r$/, ''));
		if (!line.trim())
			continue;

		let timeMs = null;
		let ktime = null;
		let fac = 1;
		let facName = 'file';
		let sev = 6;
		let rest = line;
		let isKernLine = false;

		let m = line.match(reLogread);
		if (m) {
			const mon = MONTHS_MAP[m[1]] != null ? MONTHS_MAP[m[1]] : 0;
			timeMs = new Date(parseInt(m[6], 10), mon, parseInt(m[2], 10), parseInt(m[3], 10), parseInt(m[4], 10), parseInt(m[5], 10)).getTime();
			facName = m[7];
			fac = FACILITY_BY_NAME[facName] != null ? FACILITY_BY_NAME[facName] : 1;
			sev = SEVERITY_BY_NAME[m[8].toLowerCase()] != null ? SEVERITY_BY_NAME[m[8].toLowerCase()] : 6;
			rest = m[9];
		}
		else if ((m = line.match(reSingBox))) {
			timeMs = new Date(
				parseInt(m[1], 10), parseInt(m[2], 10) - 1, parseInt(m[3], 10),
				parseInt(m[4], 10), parseInt(m[5], 10), parseInt(m[6], 10)
			).getTime();
			const slv = m[7].toLowerCase();
			sev = SEVERITY_BY_NAME[slv] != null ? SEVERITY_BY_NAME[slv] : detectHeuristicSeverity(m[7] + ' ' + m[8]);
			rest = m[8];
		}
		else if ((m = line.match(reLogrus))) {
			timeMs = new Date(
				parseInt(m[1], 10), parseInt(m[2], 10) - 1, parseInt(m[3], 10),
				parseInt(m[4], 10), parseInt(m[5], 10), parseInt(m[6], 10)
			).getTime();
			const llv = m[7].toLowerCase();
			sev = SEVERITY_BY_NAME[llv] != null ? SEVERITY_BY_NAME[llv] : detectHeuristicSeverity(m[7] + ' ' + m[8]);
			rest = m[8];
		}
		else if ((m = line.match(reIso))) {
			timeMs = new Date(
				parseInt(m[1], 10), parseInt(m[2], 10) - 1, parseInt(m[3], 10),
				parseInt(m[4], 10), parseInt(m[5], 10), parseInt(m[6], 10),
				m[7] ? parseInt((m[7].slice(0, 3) + '00').slice(0, 3), 10) : 0
			).getTime();
			rest = m[8];
			sev = detectHeuristicSeverity(rest);
		}
		else if ((m = line.match(reRfc3164))) {
			const mon2 = MONTHS_MAP[m[1]] != null ? MONTHS_MAP[m[1]] : 0;
			const yr = nowYear;
			let candidateMs = new Date(yr, mon2, parseInt(m[2], 10), parseInt(m[3], 10), parseInt(m[4], 10), parseInt(m[5], 10)).getTime();
			// Handle Dec -> Jan year rollover on yearless syslog lines
			if (candidateMs > nowMs + 86400000)
				candidateMs = new Date(yr - 1, mon2, parseInt(m[2], 10), parseInt(m[3], 10), parseInt(m[4], 10), parseInt(m[5], 10)).getTime();
			timeMs = candidateMs;
			rest = m[7];
			sev = detectHeuristicSeverity(rest);
		}
		else if ((m = line.match(reKmsg))) {
			isKernLine = true;
			fac = 0;
			facName = 'kern';
			ktime = parseFloat(m[2]);
			rest = m[3];
			if (m[1] != null && m[1] !== '') {
				const pri = parseInt(m[1], 10);
				sev = pri & 7;
			}
			else {
				sev = detectHeuristicSeverity(rest);
			}
			if (bootTimeMs && bootTimeMs > 0 && originName !== 'pstore')
				timeMs = Math.round(bootTimeMs + ktime * 1000);
		}
		else {
			sev = detectHeuristicSeverity(line);
		}

		if (timeMs != null && isNaN(timeMs))
			timeMs = null;

		const parsed = isKernLine
			? splitKernelTagAndBody(rest, originName || 'kernel')
			: splitTagAndBody(rest, originName || 'app');

		out.push({
			uid: 'file-' + linePos + '-' + i,
			seq: linePos,
			origin: isKernLine ? 'kernel' : 'file',
			time: timeMs,
			ktime: ktime,
			facility: fac,
			facilityName: facName,
			severity: sev,
			tag: parsed.tag,
			pid: parsed.pid,
			body: parsed.body,
			raw: line
		});
	}
	return out;
}

function detectHeuristicSeverity(text) {
	if (new RegExp('\\b(PANIC|FATAL|CRIT|CRITICAL|EMERG|Oops)\\b', 'i').test(text))
		return 2;
	if (new RegExp('\\b(ERR|ERROR|FAIL|FAILED)\\b|\\[E\\]', 'i').test(text))
		return 3;
	if (new RegExp('\\b(WARN|WARNING)\\b|\\[W\\]', 'i').test(text))
		return 4;
	if (new RegExp('\\b(DEBUG|TRACE)\\b|\\[D\\]', 'i').test(text))
		return 7;
	return 6;
}

function highlightNodes(text, regex) {
	if (!text)
		return [ '' ];
	if (!regex)
		return [ text ];

	const nodes = [];
	let lastIdx = 0;
	const flags = regex.flags.indexOf('g') >= 0 ? regex.flags : (regex.flags + 'g');
	const globalRe = new RegExp(regex.source, flags);
	let match;
	let safety = 0;

	while ((match = globalRe.exec(text)) !== null && safety < 80) {
		safety++;
		if (match[0].length === 0) {
			globalRe.lastIndex++;
			continue;
		}
		if (match.index > lastIdx)
			nodes.push(text.slice(lastIdx, match.index));
		nodes.push(E('mark', { 'class': 'll-hl' }, [ match[0] ]));
		lastIdx = match.index + match[0].length;
	}

	if (lastIdx < text.length)
		nodes.push(text.slice(lastIdx));

	return nodes.length ? nodes : [ text ];
}

async function copyTextSafe(text) {
	if (navigator.clipboard && window.isSecureContext) {
		try {
			await navigator.clipboard.writeText(text);
			return true;
		}
		catch (e) {}
	}
	const ta = document.createElement('textarea');
	ta.value = text;
	ta.setAttribute('readonly', 'readonly');
	ta.style.position = 'fixed';
	ta.style.top = '-9999px';
	ta.style.opacity = '0';
	document.body.appendChild(ta);
	ta.focus();
	ta.select();
	let ok = false;
	try {
		ok = document.execCommand('copy');
	}
	catch (e) {}
	document.body.removeChild(ta);
	return ok;
}

function downloadBlobFile(filename, content, mime) {
	const blob = new Blob([ content ], { type: mime || 'text/plain;charset=utf-8' });
	const url = URL.createObjectURL(blob);
	const a = document.createElement('a');
	a.href = url;
	a.download = filename;
	document.body.appendChild(a);
	a.click();
	document.body.removeChild(a);
	setTimeout(function() {
		URL.revokeObjectURL(url);
	}, 2000);
}

const PREFS_KEY = 'luci-app-log.prefs.v1';

return view.extend({
	handleSaveApply: null,
	handleSave: null,
	handleReset: null,

	loadPrefs() {
		const defaults = {
			wrapLines: true,
			foldDuplicates: true,
			sortDesc: false,
			terminalDark: false,
			timeMode: 'wall',
			pollInterval: 3,
			fetchLimit: 2000,
			privacyMask: false
		};
		try {
			const raw = window.localStorage.getItem(PREFS_KEY);
			if (raw)
				return Object.assign(defaults, JSON.parse(raw));
		}
		catch (e) {}
		return defaults;
	},

	savePrefs() {
		try {
			window.localStorage.setItem(PREFS_KEY, JSON.stringify(this.prefs));
		}
		catch (e) {}
	},

	async fetchSyslogData(limit) {
		try {
			const res = limit > 0
				? await callLogReadLines(limit, false, true)
				: await callLogReadAll(false, true);
			if (res && Array.isArray(res.log) && res.log.length > 0)
				return { mode: 'ubus', entries: normalizeUbusSyslog(res.log) };
		}
		catch (e) {}

		try {
			const ext = await callReadExternalSyslog(524288);
			if (ext && ext.content) {
				return {
					mode: ext.source_type || 'logread',
					entries: parsePlainLogLines(ext.content, 'syslog', ext.start_offset || 0, this.sysInfo && this.sysInfo.boot_time_ms)
				};
			}
		}
		catch (e) {}

		return { mode: 'ubus', entries: [] };
	},

	async load() {
		this.prefs = this.loadPrefs();
		this._fileReqSeq = 0;
		const reqPath = (L.env && Array.isArray(L.env.requestpath)) ? L.env.requestpath : [];
		const lastSeg = reqPath[reqPath.length - 1] || '';

		this.state = {
			sourceTab: lastSeg === 'dmesg' ? 'dmesg' : 'syslog',
			scenario: 'all',
			maxSeverity: 7,
			searchQuery: '',
			searchRegex: false,
			searchCase: false,
			excludeQuery: '',
			tagFilter: '',
			timeWindowSec: 0,
			sinceMarkOnly: false,
			markAnchor: null,
			isPaused: false,
			userScrolledAway: false,
			renderCap: 1200,
			selectedUid: null,
			activeFilePath: '',
			activeFileMeta: null,
			fileEntries: [],
			lastUpdatedMs: Date.now()
		};

		const [ sysInfo, syslogData, kernelData, fileList ] = await Promise.all([
			L.resolveDefault(callGetSysInfo(), {}),
			this.fetchSyslogData(this.prefs.fetchLimit),
			L.resolveDefault(callGetKernelLog(Number(this.prefs.fetchLimit) || 0), { entries: [] }),
			L.resolveDefault(callListLogFiles(), { files: [] }),
			L.resolveDefault(uci.load('system'), null)
		]);

		this.sysInfo = sysInfo || {};
		this.clockOffsetMs = (this.sysInfo.now_ms && this.sysInfo.now_ms > 0) ? (this.sysInfo.now_ms - Date.now()) : 0;
		this.syslogEntries = syslogData.entries || [];
		this.syslogMode = syslogData.mode;
		this.kernelEntries = normalizeKernelEntries(kernelData.entries || []);
		if (!this.kernelEntries.length && this.syslogEntries.length)
			this.kernelEntries = synthesizeKernelFromSyslog(this.syslogEntries, this.sysInfo.boot_time_ms || 0);
		this.logFiles = extractLogFiles(fileList);

		if (this.logFiles.length > 0)
			this.state.activeFilePath = this.logFiles[0].path;

		return true;
	},

	flushMenuCaches() {
		try {
			if (ui.menu && typeof ui.menu.flushCache === 'function')
				ui.menu.flushCache();
		}
		catch (e) {}
		try {
			if (window.sessionStorage) {
				const keys = [];
				for (let i = 0; i < window.sessionStorage.length; i++) {
					const k = window.sessionStorage.key(i);
					if (k && (k.indexOf('menu') >= 0 || k.indexOf('luci') >= 0 || k.indexOf('vantage') >= 0 || k.indexOf('aurora') >= 0))
						keys.push(k);
				}
				keys.forEach(function(k) { window.sessionStorage.removeItem(k); });
			}
		}
		catch (e) {}
	},

	hideThemeLegacySubtabs() {
		const rootEl = this.dom && this.dom.root;
		let foundLegacy = false;

		const vtTabs = (typeof document.getElementById === 'function') ? document.getElementById('vt-tabs') : null;
		if (vtTabs && (!rootEl || typeof rootEl.contains !== 'function' || !rootEl.contains(vtTabs))) {
			if (!vtTabs.hidden || (vtTabs.children && vtTabs.children.length > 0))
				foundLegacy = true;
			vtTabs.hidden = true;
			vtTabs.style.display = 'none';
		}

		const directBars = document.querySelectorAll('#tabmenu, .tabmenu, #maincontent > ul.tabs, #maincontent > .container > ul.tabs');
		directBars.forEach(function(el) {
			if (!rootEl || typeof rootEl.contains !== 'function' || !rootEl.contains(el))
				el.style.display = 'none';
		});

		const mainArea = document.querySelector('#maincontent') || document.querySelector('main');
		if (mainArea && rootEl && typeof rootEl.contains === 'function' && typeof mainArea.querySelectorAll === 'function') {
			const links = mainArea.querySelectorAll('a[href*="/status/logs/"]');
			links.forEach(function(a) {
				if (rootEl.contains(a))
					return;
				let box = a.parentElement;
				while (box && box.parentElement && box.parentElement !== mainArea && !box.parentElement.contains(rootEl)) {
					box = box.parentElement;
				}
				if (box && !box.contains(rootEl)) {
					const allAnchors = box.querySelectorAll('a[href]');
					let onlyLogSubtabs = allAnchors.length > 0;
					allAnchors.forEach(function(x) {
						const h = x.getAttribute('href') || '';
						if (h.indexOf('/status/logs') < 0)
							onlyLogSubtabs = false;
					});
					if (onlyLogSubtabs) {
						box.style.display = 'none';
						foundLegacy = true;
					}
				}
			});
		}

		if (foundLegacy || (this.sysInfo && this.sysInfo.menu_cleaned))
			this.flushMenuCaches();
	},

	syncThemeAdaptation() {
		if (!this.dom || !this.dom.root || typeof window.getComputedStyle !== 'function')
			return;

		const rootEl = this.dom.root;
		if (!document.body.contains(rootEl))
			return;

		const htmlEl = document.documentElement;
		const bodyEl = document.body;

		// 1. Detect zero-padding outer .cbi-section cards (e.g. Argon / Material) without modifying .cbi-section
		if (this.dom.controlSection && this.dom.controlNode) {
			const secStyle = window.getComputedStyle(this.dom.controlSection);
			const nodeStyle = window.getComputedStyle(this.dom.controlNode);
			const secPadX = parseFloat(secStyle.paddingLeft) || 0;
			const nodePadX = parseFloat(nodeStyle.paddingLeft) || 0;
			const needsInnerPad = (secPadX < 6 && nodePadX < 6);
			rootEl.setAttribute('data-ll-pad', needsInnerPad ? 'true' : 'false');
		}

		// 2. Resolve opaque surface background & dark mode via html[data-darkmode="true"] + luminance detection
		const explicitDark = (
			htmlEl.getAttribute('data-darkmode') === 'true' ||
			htmlEl.getAttribute('data-theme') === 'dark' ||
			bodyEl.getAttribute('data-darkmode') === 'true' ||
			(htmlEl.classList && htmlEl.classList.contains('dark')) ||
			(bodyEl.classList && bodyEl.classList.contains('dark'))
		);

		let surfaceColor = null;
		let probeNode = this.dom.logSection || this.dom.controlSection || rootEl;
		while (probeNode && probeNode.nodeType === 1) {
			const bg = parseCssColor(window.getComputedStyle(probeNode).backgroundColor);
			if (bg && bg.a >= 0.2) {
				surfaceColor = bg;
				break;
			}
			probeNode = probeNode.parentElement;
		}
		if (!surfaceColor) {
			surfaceColor = parseCssColor(window.getComputedStyle(bodyEl).backgroundColor) ||
				parseCssColor(window.getComputedStyle(htmlEl).backgroundColor);
		}

		const isDark = explicitDark || (surfaceColor ? (relativeLuminance(surfaceColor) < 0.42) : false);
		rootEl.setAttribute('data-ll-dark', isDark ? 'true' : 'false');

		if (surfaceColor && surfaceColor.a >= 0.85) {
			rootEl.style.setProperty('--ll-surface-bg', 'rgb(' + surfaceColor.r + ', ' + surfaceColor.g + ', ' + surfaceColor.b + ')');
		}
		else {
			rootEl.style.setProperty('--ll-surface-bg', isDark ? '#1e293b' : '#ffffff');
		}

		// 3. Multi-theme accent color waterfall (--v-accent -> --primary-color-high -> --brand -> --primary -> probed button)
		const cssVars = [
			'--v-accent',
			'--primary-color-high',
			'--primary-color-medium',
			'--argon-primary',
			'--brand',
			'--primary',
			'--bs-primary'
		];
		const htmlStyle = window.getComputedStyle(htmlEl);
		const bodyStyle = window.getComputedStyle(bodyEl);
		let accent = null;

		for (let i = 0; i < cssVars.length; i++) {
			const val = (htmlStyle.getPropertyValue(cssVars[i]) || bodyStyle.getPropertyValue(cssVars[i]) || '').trim();
			const parsed = parseCssColor(val);
			if (isUsableAccentColor(parsed)) {
				accent = parsed;
				break;
			}
		}

		if (!accent) {
			const probeBtn = document.createElement('button');
			probeBtn.type = 'button';
			probeBtn.className = 'btn cbi-button cbi-button-action important';
			probeBtn.style.cssText = 'position:absolute;visibility:hidden;pointer-events:none;left:-9999px;top:-9999px';
			rootEl.appendChild(probeBtn);
			const btnStyle = window.getComputedStyle(probeBtn);
			const bgParsed = parseCssColor(btnStyle.backgroundColor);
			const bdParsed = parseCssColor(btnStyle.borderTopColor);
			const fgParsed = parseCssColor(btnStyle.color);
			rootEl.removeChild(probeBtn);

			if (isUsableAccentColor(bgParsed))
				accent = bgParsed;
			else if (isUsableAccentColor(bdParsed))
				accent = bdParsed;
			else if (isUsableAccentColor(fgParsed))
				accent = fgParsed;
		}

		if (!accent)
			accent = isDark ? { r: 59, g: 130, b: 246, a: 1 } : { r: 37, g: 99, b: 235, a: 1 };

		rootEl.style.setProperty('--ll-accent', 'rgb(' + accent.r + ', ' + accent.g + ', ' + accent.b + ')');
		rootEl.style.setProperty('--ll-accent-soft', 'rgba(' + accent.r + ', ' + accent.g + ', ' + accent.b + ', ' + (isDark ? '0.22' : '0.12') + ')');
		rootEl.style.setProperty('--ll-accent-border', 'rgba(' + accent.r + ', ' + accent.g + ', ' + accent.b + ', ' + (isDark ? '0.55' : '0.42') + ')');
	},

	scrollToLatest() {
		if (!this.dom || !this.dom.viewport)
			return;
		const vp = this.dom.viewport;
		this._programmaticScroll = true;
		vp.scrollTop = this.prefs.sortDesc ? 0 : vp.scrollHeight;
		this.state.userScrolledAway = false;
		if (this.dom.followTailBtn)
			this.dom.followTailBtn.style.display = 'none';
		setTimeout(() => {
			this._programmaticScroll = false;
		}, 50);
	},

	ensureStylesheet() {
		const ver = '1.1.0';
		const cssHref = L.resource('log/log.css') + '?v=' + ver;
		let link = document.querySelector('link[data-luci-app-log]');
		if (!link) {
			link = document.createElement('link');
			link.rel = 'stylesheet';
			link.setAttribute('data-luci-app-log', ver);
			if (typeof link.addEventListener === 'function') {
				link.addEventListener('load', () => {
					this.syncThemeAdaptation();
					if (!this.state || !this.state.userScrolledAway)
						this.scrollToLatest();
				});
			}
			link.href = cssHref;
			document.head.appendChild(link);
		}
		else if (link.getAttribute('data-luci-app-log') !== ver) {
			link.setAttribute('data-luci-app-log', ver);
			link.href = cssHref;
		}
	},

	getRouterNowMs(rawList) {
		const approxRouterNow = Date.now() + (this.clockOffsetMs || 0);
		if (Array.isArray(rawList) && rawList.length > 0) {
			const last = rawList[rawList.length - 1];
			// Guard against bogus far-future timestamps in malformed custom files
			if (last && last.time && last.time > approxRouterNow && last.time <= approxRouterNow + 86400000)
				return last.time;
		}
		return approxRouterNow;
	},

	setBookmarkAtTail() {
		const lastSys = this.syslogEntries.length ? this.syslogEntries[this.syslogEntries.length - 1] : null;
		const lastKern = this.kernelEntries.length ? this.kernelEntries[this.kernelEntries.length - 1] : null;
		const lastFile = this.state.fileEntries.length ? this.state.fileEntries[this.state.fileEntries.length - 1] : null;
		const refNow = (lastSys && lastSys.time) || this.getRouterNowMs();

		this.state.markAnchor = {
			label: formatWallTime(refNow, false, false),
			timeMs: refNow,
			sysMode: this.syslogMode || 'ubus',
			sysSeq: lastSys ? lastSys.seq : -1,
			kernSeq: lastKern ? lastKern.seq : -1,
			kernKtime: (lastKern && lastKern.ktime != null) ? lastKern.ktime : -1,
			filePath: this.state.activeFilePath || '',
			fileSize: (this.state.activeFileMeta && this.state.activeFileMeta.size) || 0,
			fileSeq: lastFile ? lastFile.seq : 0
		};
	},

	setBookmarkFromEntry(entry) {
		if (!entry)
			return;
		const tab = this.state.sourceTab;
		const refTime = entry.time || this.getRouterNowMs();
		const lastSys = this.syslogEntries.length ? this.syslogEntries[this.syslogEntries.length - 1] : null;
		const lastKern = this.kernelEntries.length ? this.kernelEntries[this.kernelEntries.length - 1] : null;
		const lastFile = this.state.fileEntries.length ? this.state.fileEntries[this.state.fileEntries.length - 1] : null;

		this.state.markAnchor = {
			label: entry.time ? formatWallTime(refTime, false, false) : (entry.ktime != null ? ('+' + entry.ktime.toFixed(3) + 's') : ('#' + entry.seq)),
			timeMs: refTime,
			sysMode: this.syslogMode || 'ubus',
			sysSeq: tab === 'syslog' ? (entry.seq - 1) : (lastSys ? lastSys.seq : -1),
			kernSeq: tab === 'dmesg' ? (entry.seq - 1) : (lastKern ? lastKern.seq : -1),
			kernKtime: (tab === 'dmesg' && entry.ktime != null) ? (entry.ktime - 0.0000005) : ((lastKern && lastKern.ktime != null) ? lastKern.ktime : -1),
			filePath: this.state.activeFilePath || '',
			fileSize: (this.state.activeFileMeta && this.state.activeFileMeta.size) || 0,
			fileSeq: tab === 'files' ? Math.max(0, entry.seq - 1) : (lastFile ? lastFile.seq : 0)
		};
	},

	clearBookmark() {
		this.state.markAnchor = null;
		this.state.sinceMarkOnly = false;
	},

	isEntryAfterBookmark(item) {
		if (!item)
			return false;
		const anchor = this.state.markAnchor;
		if (!anchor)
			return true;
		const tab = this.state.sourceTab;
		if (tab === 'syslog') {
			if (anchor.sysSeq >= 0) {
				// If logd restarted and ring buffer sequence reset smaller than anchor, show new entries
				const lastSys = this.syslogEntries.length ? this.syslogEntries[this.syslogEntries.length - 1] : null;
				if (lastSys && lastSys.seq < anchor.sysSeq)
					return true;
				return item.seq > anchor.sysSeq;
			}
			return true;
		}
		if (tab === 'dmesg') {
			if (anchor.kernKtime >= 0 && item.ktime != null)
				return item.ktime > anchor.kernKtime;
			if (anchor.kernSeq >= 0)
				return item.seq > anchor.kernSeq;
			return true;
		}
		if (tab === 'files') {
			if (anchor.filePath && this.state.activeFilePath === anchor.filePath) {
				const curSize = (this.state.activeFileMeta && this.state.activeFileMeta.size) || 0;
				// If file was truncated/rotated smaller than previous byte size, show post-rotation lines
				if (anchor.fileSize > 0 && curSize > 0 && curSize < anchor.fileSize)
					return true;
				return item.seq > anchor.fileSeq;
			}
			return true;
		}
		return true;
	},

	getActiveSourceDataset() {
		const tab = this.state.sourceTab;
		if (tab === 'dmesg')
			return this.kernelEntries;
		if (tab === 'files')
			return this.state.fileEntries;
		return this.syslogEntries;
	},

	compileSearchMatcher() {
		const q = this.state.searchQuery;
		if (!q)
			return { re: null, invalid: false };

		const flags = this.state.searchCase ? '' : 'i';
		if (this.state.searchRegex) {
			try {
				return { re: new RegExp(q, flags), invalid: false };
			}
			catch (e) {
				return { re: null, invalid: true };
			}
		}
		const escaped = q.replace(new RegExp('[.*+?^${}()|[\\]\\\\]', 'g'), '\\$&');
		return { re: new RegExp(escaped, flags), invalid: false };
	},

	compileExcludeMatcher() {
		const ex = this.state.excludeQuery.trim();
		if (!ex)
			return null;
		try {
			return new RegExp(ex, this.state.searchCase ? '' : 'i');
		}
		catch (e) {
			const escaped = ex.replace(new RegExp('[.*+?^${}()|[\\]\\\\]', 'g'), '\\$&');
			return new RegExp(escaped, 'i');
		}
	},

	computeFilteredData() {
		const rawList = this.getActiveSourceDataset();
		const sevCounts = [ 0, 0, 0, 0, 0, 0, 0, 0 ];
		const tagMap = {};

		for (let i = 0; i < rawList.length; i++) {
			const e = rawList[i];
			const sv = (e.severity >= 0 && e.severity <= 7) ? e.severity : 6;
			sevCounts[sv]++;
			if (e.tag)
				tagMap[e.tag] = (tagMap[e.tag] || 0) + 1;
		}

		const searchInfo = this.compileSearchMatcher();
		const excludeRe = this.compileExcludeMatcher();
		const routerNowMs = this.getRouterNowMs(rawList);
		const cutoffMs = this.state.timeWindowSec > 0 ? (routerNowMs - this.state.timeWindowSec * 1000) : 0;
		const hasMark = !!this.state.markAnchor;
		const onlyAfterMark = hasMark && this.state.sinceMarkOnly;
		const maxSev = this.state.maxSeverity;
		const tagFilter = this.state.tagFilter;

		let scenarioRe = null;
		if (this.state.scenario && this.state.scenario !== 'all') {
			const sc = getScenarios().find(s => s.id === this.state.scenario);
			if (sc && sc.pattern)
				scenarioRe = new RegExp(sc.pattern, 'i');
		}

		let afterMarkCount = 0;
		const filtered = [];
		for (let i = 0; i < rawList.length; i++) {
			const item = rawList[i];
			const isAfter = hasMark ? this.isEntryAfterBookmark(item) : false;
			if (isAfter)
				afterMarkCount++;

			if (onlyAfterMark && !isAfter)
				continue;
			if (item.severity > maxSev)
				continue;
			if (tagFilter && item.tag !== tagFilter)
				continue;
			if (cutoffMs > 0 && item.time && item.time < cutoffMs)
				continue;

			const hay = (item.tag ? (item.tag + ': ') : '') + item.body;
			if (scenarioRe && !scenarioRe.test(hay))
				continue;
			if (searchInfo.re && !searchInfo.re.test(hay))
				continue;
			if (excludeRe && excludeRe.test(hay))
				continue;

			filtered.push(item);
		}

		let displayList = filtered;
		if (this.prefs.foldDuplicates && filtered.length > 1) {
			const folded = [];
			for (let i = 0; i < filtered.length; i++) {
				const cur = filtered[i];
				const prev = folded.length > 0 ? folded[folded.length - 1] : null;
				// Never fold a post-bookmark entry into a pre-bookmark entry across the bookmark divider
				const sameMarkSide = !hasMark || !prev || (this.isEntryAfterBookmark(prev) === this.isEntryAfterBookmark(cur));
				if (prev && sameMarkSide && prev.tag === cur.tag && prev.severity === cur.severity && prev.body === cur.body) {
					prev._repeatCount = (prev._repeatCount || 1) + 1;
					prev._lastTime = cur.time;
				}
				else {
					const clone = Object.assign({}, cur, { _repeatCount: 1, _lastTime: cur.time });
					folded.push(clone);
				}
			}
			displayList = folded;
		}

		if (this.prefs.sortDesc)
			displayList = displayList.slice().reverse();

		return {
			totalRaw: rawList.length,
			afterMarkCount,
			totalFiltered: filtered.length,
			filteredRaw: filtered,
			displayList,
			sevCounts,
			tagMap,
			searchRe: searchInfo.re,
			searchInvalid: searchInfo.invalid
		};
	},

	async loadSelectedFile(path, forceScroll) {
		if (!path)
			return;
		const reqId = (this._fileReqSeq = (this._fileReqSeq || 0) + 1);
		this.state.activeFilePath = path;
		const meta = this.logFiles.find(f => f.path === path) || null;
		this.state.activeFileMeta = meta;
		try {
			const res = await callReadLogFile(path, 393216);
			if (reqId !== this._fileReqSeq || this.state.activeFilePath !== path)
				return;
			if (res && !res.error) {
				const isPstore = !!(meta && meta.is_pstore);
				this.state.activeFileMeta = Object.assign({}, meta || {}, {
					size: res.size,
					start_offset: res.start_offset || 0,
					mtime: res.mtime,
					truncated: res.truncated
				});
				const label = isPstore
					? 'pstore'
					: (meta ? meta.name.replace(new RegExp('\\.log.*$', 'i'), '') : 'file');
				this.state.fileEntries = parsePlainLogLines(
					res.content || '',
					label,
					res.start_offset || 0,
					this.sysInfo && this.sysInfo.boot_time_ms
				);
			}
			else {
				this.state.fileEntries = [];
				if (res && res.error)
					ui.addNotification(null, E('p', {}, _('Unable to read log file: %s').format(res.error)), 'warning');
			}
		}
		catch (e) {
			if (reqId !== this._fileReqSeq)
				return;
			this.state.fileEntries = [];
		}
		this.refreshUI(forceScroll !== false);
	},

	async refreshLogsFromBackend(isManual) {
		if (this.state.isPaused && !isManual)
			return;
		if (this._fetching) {
			if (isManual)
				this._pendingManualRefresh = true;
			return;
		}

		// Protect active user mouse text selection inside log viewport during background poll
		if (!isManual && this.dom && this.dom.viewport) {
			const sel = window.getSelection ? window.getSelection() : null;
			if (sel && !sel.isCollapsed && sel.anchorNode &&
			    typeof this.dom.viewport.contains === 'function' &&
			    this.dom.viewport.contains(sel.anchorNode))
				return;
		}

		const tab = this.state.sourceTab;
		const limit = this.prefs.fetchLimit;
		this._fetching = true;

		if (isManual && this.dom && this.dom.refreshBtn)
			this.dom.refreshBtn.classList.add('spinning');

		try {
			if (tab === 'files') {
				const fl = await L.resolveDefault(callListLogFiles(), { files: [] });
				this.logFiles = extractLogFiles(fl);
				if (this.state.activeFilePath && !this.logFiles.some(f => f.path === this.state.activeFilePath))
					this.state.activeFilePath = this.logFiles[0] ? this.logFiles[0].path : '';
				if (!this.state.activeFilePath && this.logFiles.length > 0)
					this.state.activeFilePath = this.logFiles[0].path;
				this.state.lastUpdatedMs = Date.now();
				if (this.state.activeFilePath)
					await this.loadSelectedFile(this.state.activeFilePath, false);
				else {
					this.state.fileEntries = [];
					this.refreshUI(false);
				}
				return;
			}
			else if (tab === 'syslog') {
				const [ sdata, fl ] = await Promise.all([
					this.fetchSyslogData(limit),
					L.resolveDefault(callListLogFiles(), { files: [] })
				]);
				this.syslogEntries = sdata.entries;
				this.syslogMode = sdata.mode;
				this.logFiles = extractLogFiles(fl);
				if (!this.state.activeFilePath && this.logFiles.length > 0)
					this.state.activeFilePath = this.logFiles[0].path;
			}
			else if (tab === 'dmesg') {
				const kdata = await L.resolveDefault(callGetKernelLog(Number(limit) || 0), { entries: [] });
				const normK = normalizeKernelEntries(kdata.entries || []);
				if (normK.length > 0)
					this.kernelEntries = normK;
				else if (this.syslogEntries.length > 0)
					this.kernelEntries = synthesizeKernelFromSyslog(this.syslogEntries, this.sysInfo.boot_time_ms || 0);
			}
			this.state.lastUpdatedMs = Date.now();
			this.refreshUI(false);
		}
		catch (e) {}
		finally {
			this._fetching = false;
			if (this.dom && this.dom.refreshBtn)
				this.dom.refreshBtn.classList.remove('spinning');
			if (this._pendingManualRefresh) {
				this._pendingManualRefresh = false;
				this.refreshLogsFromBackend(true);
			}
		}
	},

	formatEntryTimestamp(entry) {
		const mode = this.prefs.timeMode;
		if (entry.origin === 'kernel') {
			const kstr = entry.ktime != null ? ('+' + entry.ktime.toFixed(3) + 's') : '';
			if (mode === 'boot' && kstr)
				return kstr;
			if (mode === 'both' && entry.time)
				return formatWallTime(entry.time, false, true) + ' (' + kstr + ')';
			if (entry.time)
				return formatWallTime(entry.time, true, false);
			return kstr || '--:--:--';
		}
		return entry.time ? formatWallTime(entry.time, true, false) : '--:--:--';
	},

	findDiagnosticForEntry(entry) {
		const text = (entry.tag ? (entry.tag + ': ') : '') + entry.body;
		const rules = getDiagnosticRules();
		for (let i = 0; i < rules.length; i++) {
			if (rules[i].re.test(text))
				return rules[i];
		}
		return null;
	},

	renderInspectorNode(entry) {
		if (!entry) {
			this.dom.inspectorHost.style.display = 'none';
			dom.content(this.dom.inspectorHost, []);
			return;
		}

		const maskedRaw = this.prefs.privacyMask ? maskSensitiveText(entry.raw) : entry.raw;
		const diag = this.findDiagnosticForEntry(entry);
		const sevLabel = SEVERITY_NAMES[entry.severity] || 'INFO';
		const isFilteredModule = (this.state.tagFilter === entry.tag);

		const node = E('div', { 'class': 'cbi-section ll-inspector-section' }, [
			E('div', { 'class': 'cbi-section-node' }, [
				E('div', { 'class': 'll-inner-pad' }, [
					E('div', { 'class': 'll-inspector-head' }, [
						E('div', { 'class': 'll-inspector-meta' }, [
							E('span', { 'class': 'll-badge-sev ll-sev-' + entry.severity }, [ sevLabel ]),
							E('strong', {}, [ entry.tag + (entry.pid ? '[' + entry.pid + ']' : '') ]),
							E('span', { 'class': 'll-meta-pill' }, [ _('Time: %s').format(entry.time ? formatWallTime(entry.time, true, true) : '--') ]),
							entry.ktime != null ? E('span', { 'class': 'll-meta-pill' }, [ _('Boot Offset: +%ss').format(entry.ktime.toFixed(6)) ]) : '',
							E('span', { 'class': 'll-meta-pill' }, [ _('Facility: %s').format(entry.facilityName || 'system') ])
						]),
						E('div', { 'class': 'll-btn-group' }, [
							E('button', {
								'type': 'button',
								'class': 'btn cbi-button cbi-button-action',
								'click': async () => {
									const ok = await copyTextSafe(maskedRaw);
									ui.addTimeLimitedNotification(null, E('p', {}, ok ? _('Copied log line to clipboard') : _('Copy failed')), 2200, 'info');
								}
							}, [ _('Copy Line') ]),
							entry.tag ? E('button', {
								'type': 'button',
								'class': 'btn cbi-button ' + (isFilteredModule ? 'cbi-button-action' : 'cbi-button-neutral'),
								'click': () => {
									this.state.tagFilter = isFilteredModule ? '' : entry.tag;
									this.refreshUI(true);
								}
							}, [ isFilteredModule ? _('Clear Module Filter') : _('Only This Module') ]) : '',
							entry.tag ? E('button', {
								'type': 'button',
								'class': 'btn cbi-button cbi-button-neutral',
								'click': () => {
									const cur = this.state.excludeQuery.trim();
									const escapedTag = '\\b' + entry.tag.replace(new RegExp('[.*+?^${}()|[\\]\\\\]', 'g'), '\\$&') + '\\b';
									this.state.excludeQuery = cur ? (cur + '|' + escapedTag) : escapedTag;
									if (this.dom.excludeInput)
										this.dom.excludeInput.value = this.state.excludeQuery;
									this.state.selectedUid = null;
									this.refreshUI(true);
								}
							}, [ _('Exclude Module') ]) : '',
							entry.seq != null ? E('button', {
								'type': 'button',
								'class': 'btn cbi-button cbi-button-neutral',
								'click': () => {
									this.setBookmarkFromEntry(entry);
									this.state.sinceMarkOnly = true;
									this.refreshUI(true);
								}
							}, [ _('Filter From This Time') ]) : '',
							E('button', {
								'type': 'button',
								'class': 'btn cbi-button cbi-button-neutral',
								'click': () => {
									this.state.selectedUid = null;
									this.renderInspectorNode(null);
									const prevRow = this.dom.viewport.querySelector('.ll-row.is-selected');
									if (prevRow)
										prevRow.classList.remove('is-selected');
								}
							}, [ _('Close') ])
						])
					]),
					diag ? E('div', { 'class': 'alert-message warning ll-diag-alert' }, [
						E('strong', {}, [ '💡 ' + _('Diagnostic Hint:') + ' ' + diag.title ]),
						E('div', {}, [ diag.advice ])
					]) : '',
					E('pre', { 'class': 'll-inspector-raw' }, [ maskedRaw ])
				])
			])
		]);

		this.dom.inspectorHost.style.display = '';
		dom.content(this.dom.inspectorHost, [ node ]);
	},

	async openSettingsModal() {
		const canWrite = L.hasViewPermission() !== false;
		try {
			if (typeof uci.unload === 'function')
				uci.unload('system');
			await L.resolveDefault(uci.load('system'), null);
		}
		catch (e) {}

		const sections = uci.sections('system', 'system');
		const sid = sections && sections[0] ? sections[0]['.name'] : null;

		if (!sid) {
			ui.addNotification(null, E('p', {}, _('Unable to locate system configuration section.')), 'warning');
			return;
		}

		const curSize = uci.get('system', sid, 'log_size') || String(this.sysInfo.log_size || 64);
		const curCon = uci.get('system', sid, 'conloglevel') || String(this.sysInfo.conloglevel || 7);
		const curCron = uci.get('system', sid, 'cronloglevel') || String(this.sysInfo.cronloglevel || 5);
		const curFile = uci.get('system', sid, 'log_file') || '';
		const curIp = uci.get('system', sid, 'log_ip') || '';
		const curPort = uci.get('system', sid, 'log_port') || '514';
		const curProto = uci.get('system', sid, 'log_proto') || 'udp';

		const inputSize = E('input', {
			'type': 'number',
			'class': 'cbi-input-text',
			'min': '16',
			'max': '16384',
			'value': curSize,
			'disabled': !canWrite ? 'disabled' : null
		});

		const selectCon = E('select', { 'class': 'cbi-input-select', 'disabled': !canWrite ? 'disabled' : null }, [
			[ '8', _('Debug (8)') ],
			[ '7', _('Info (7)') ],
			[ '6', _('Notice (6)') ],
			[ '5', _('Warning (5)') ],
			[ '4', _('Error (4)') ],
			[ '2', _('Critical (2)') ]
		].map(([ v, l ]) => E('option', { 'value': v, 'selected': String(curCon) === v ? 'selected' : null }, [ l ])));

		const selectCron = E('select', { 'class': 'cbi-input-select', 'disabled': !canWrite ? 'disabled' : null }, [
			[ '5', _('Debug / Verbose (5)') ],
			[ '7', _('Info (7)') ],
			[ '8', _('Normal (8)') ],
			[ '9', _('Warnings & Errors Only (9)') ]
		].map(([ v, l ]) => E('option', { 'value': v, 'selected': String(curCron) === v ? 'selected' : null }, [ l ])));

		const inputFile = E('input', {
			'type': 'text',
			'class': 'cbi-input-text',
			'placeholder': '/var/log/messages',
			'value': curFile,
			'disabled': !canWrite ? 'disabled' : null
		});

		const inputIp = E('input', {
			'type': 'text',
			'class': 'cbi-input-text ll-remote-host',
			'placeholder': _('Optional remote syslog IP / host'),
			'value': curIp,
			'disabled': !canWrite ? 'disabled' : null
		});

		const inputPort = E('input', {
			'type': 'number',
			'class': 'cbi-input-text ll-remote-port',
			'min': '1',
			'max': '65535',
			'value': curPort,
			'disabled': !canWrite ? 'disabled' : null
		});

		const selectProto = E('select', {
			'class': 'cbi-input-select ll-remote-proto',
			'disabled': !canWrite ? 'disabled' : null
		}, [
			E('option', { 'value': 'udp', 'selected': curProto === 'udp' ? 'selected' : null }, [ 'UDP' ]),
			E('option', { 'value': 'tcp', 'selected': curProto === 'tcp' ? 'selected' : null }, [ 'TCP' ])
		]);

		const resetBufBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-remove',
			'disabled': !canWrite ? 'disabled' : null,
			'click': async () => {
				if (!window.confirm(_('Restart logd service to clear the current in-memory system log buffer?')))
					return;
				resetBufBtn.classList.add('spinning');
				resetBufBtn.disabled = true;
				try {
					await callRestartLogd('CLEAR');
					ui.hideModal();
					ui.addTimeLimitedNotification(null, E('p', {}, _('System log buffer cleared.')), 2500, 'info');
					setTimeout(() => this.refreshLogsFromBackend(true), 900);
				}
				finally {
					resetBufBtn.classList.remove('spinning');
					resetBufBtn.disabled = !canWrite;
				}
			}
		}, [ _('Reset Memory Buffer') ]);

		const saveBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-positive important',
			'disabled': !canWrite ? 'disabled' : null,
			'click': async () => {
				const sz = parseInt(inputSize.value, 10);
				if (isNaN(sz) || sz < 16 || sz > 16384) {
					inputSize.focus();
					return;
				}
				const lf = inputFile.value.trim();
				if (lf && (lf.charAt(0) !== '/' || lf.indexOf('/../') >= 0 || lf.slice(-3) === '/..')) {
					inputFile.focus();
					return;
				}
				const rip = inputIp.value.trim();
				const rport = parseInt(inputPort.value.trim() || '514', 10);
				if (rip && (isNaN(rport) || rport < 1 || rport > 65535)) {
					inputPort.focus();
					return;
				}

				saveBtn.classList.add('spinning');
				saveBtn.disabled = true;
				try {
					uci.set('system', sid, 'log_size', String(sz));
					uci.set('system', sid, 'conloglevel', selectCon.value);
					uci.set('system', sid, 'cronloglevel', selectCron.value);

					if (lf)
						uci.set('system', sid, 'log_file', lf);
					else
						uci.unset('system', sid, 'log_file');

					if (rip) {
						uci.set('system', sid, 'log_ip', rip);
						uci.set('system', sid, 'log_port', String(rport));
						uci.set('system', sid, 'log_proto', selectProto.value);
					}
					else {
						uci.unset('system', sid, 'log_ip');
					}

					await uci.save();
					ui.hideModal();
					await ui.changes.apply(true);
					this.sysInfo = await L.resolveDefault(callGetSysInfo(), this.sysInfo);
					if (this.dom && this.dom.bufferText)
						this.dom.bufferText.textContent = _('Buffer: %d KiB').format(this.sysInfo.log_size || 64);
					this.refreshUI(true);
				}
				finally {
					saveBtn.classList.remove('spinning');
					saveBtn.disabled = !canWrite;
				}
			}
		}, [ _('Save & Apply') ]);

		ui.showModal(_('Log Buffer & Remote Syslog Settings'), [
			E('div', { 'class': 'cbi-map' }, [
				E('div', { 'class': 'cbi-section' }, [
					E('div', { 'class': 'cbi-section-node' }, [
						E('div', { 'class': 'cbi-value' }, [
							E('label', { 'class': 'cbi-value-title' }, [ _('Memory Buffer Size (KiB)') ]),
							E('div', { 'class': 'cbi-value-field' }, [
								inputSize,
								E('div', { 'class': 'cbi-value-description' }, [
									_('In-RAM ring buffer size for logd (e.g. 64, 128, 256, 512).')
								])
							])
						]),
						E('div', { 'class': 'cbi-value' }, [
							E('label', { 'class': 'cbi-value-title' }, [ _('Console Log Level') ]),
							E('div', { 'class': 'cbi-value-field' }, [ selectCon ])
						]),
						E('div', { 'class': 'cbi-value' }, [
							E('label', { 'class': 'cbi-value-title' }, [ _('Cron Log Level') ]),
							E('div', { 'class': 'cbi-value-field' }, [ selectCron ])
						]),
						E('div', { 'class': 'cbi-value' }, [
							E('label', { 'class': 'cbi-value-title' }, [ _('Persistent Log File') ]),
							E('div', { 'class': 'cbi-value-field' }, [
								inputFile,
								E('div', { 'class': 'cbi-value-description' }, [
									_('Leave empty to keep logs in RAM only and reduce flash wear.')
								])
							])
						]),
						E('div', { 'class': 'cbi-value cbi-value-last' }, [
							E('label', { 'class': 'cbi-value-title' }, [ _('Remote Syslog Server') ]),
							E('div', { 'class': 'cbi-value-field' }, [
								E('div', { 'class': 'll-remote-row' }, [
									inputIp,
									inputPort,
									selectProto
								])
							])
						])
					])
				])
			]),
			E('div', { 'class': 'right ll-modal-footer' }, [
				resetBufBtn,
				E('div', { 'class': 'll-btn-group' }, [
					E('button', {
						'type': 'button',
						'class': 'btn cbi-button cbi-button-neutral',
						'click': ui.hideModal
					}, [ _('Cancel') ]),
					saveBtn
				])
			])
		]);
	},

	exportCurrentLogs(asDiagnosticBundle) {
		const computed = this.computeFilteredData();
		const mask = this.prefs.privacyMask;
		const lines = [];
		const tsNow = formatWallTime(Date.now(), true, false).replace(new RegExp('[:\\s]', 'g'), '-');

		if (asDiagnosticBundle) {
			const host = mask ? maskSensitiveText(this.sysInfo.hostname || 'OpenWrt') : (this.sysInfo.hostname || 'OpenWrt');
			lines.push('================================================================');
			lines.push(' OpenWrt / LuCI Diagnostic Log Report');
			lines.push('================================================================');
			lines.push('Generated At : ' + formatWallTime(Date.now(), true, false));
			lines.push('Hostname     : ' + host);
			lines.push('Firmware     : ' + (this.sysInfo.release || 'OpenWrt'));
			lines.push('Uptime       : ' + formatUptime(this.sysInfo.uptime_sec));
			lines.push('Log Buffer   : ' + (this.sysInfo.log_size || 64) + ' KiB');
			lines.push('Privacy Mask : ' + (mask ? 'ENABLED (Public IP / MAC / Secrets Masked)' : 'DISABLED'));
			lines.push('Active View  : ' + this.state.sourceTab + ' (' + computed.totalFiltered + ' / ' + computed.totalRaw + ' entries)');
			if (this.state.searchQuery)
				lines.push('Search Query : ' + this.state.searchQuery);
			if (this.state.tagFilter)
				lines.push('Module Filter: ' + this.state.tagFilter);
			lines.push('Severity Sum : CRIT+=' + (computed.sevCounts[0] + computed.sevCounts[1] + computed.sevCounts[2]) +
				', ERR=' + computed.sevCounts[3] + ', WARN=' + computed.sevCounts[4] +
				', NOTICE=' + computed.sevCounts[5] + ', INFO=' + computed.sevCounts[6]);
			lines.push('================================================================');
			lines.push('');
		}

		const rows = computed.filteredRaw;
		for (let i = 0; i < rows.length; i++) {
			const r = rows[i];
			lines.push(mask ? maskSensitiveText(r.raw) : r.raw);
		}

		const fname = (asDiagnosticBundle ? 'diag-report-' : ('openwrt-' + this.state.sourceTab + '-')) + tsNow + '.log';
		downloadBlobFile(fname, lines.join('\n') + '\n', 'text/plain;charset=utf-8');
	},

	scheduleFilterRefresh() {
		if (this._filterTimer)
			clearTimeout(this._filterTimer);
		this._filterTimer = setTimeout(() => {
			this._filterTimer = null;
			this.refreshUI(true);
		}, 100);
	},

	setNativeToggleState(btn, dotEl, isOn, activeVariant) {
		const variant = activeVariant || 'cbi-button-action';
		btn.className = 'btn cbi-button ' + (isOn ? variant : 'cbi-button-neutral');
		btn.setAttribute('aria-pressed', isOn ? 'true' : 'false');
		if (dotEl)
			dotEl.classList.toggle('is-on', !!isOn);
	},

	refreshUI(forceScrollAnchor) {
		if (!this.dom || !this.dom.root)
			return;

		const computed = this.computeFilteredData();
		const vp = this.dom.viewport;

		// 1. Update Native LuCI .cbi-tabmenu counts & active states
		const sysErrCount = this.syslogEntries.filter(e => e.severity <= 3).length;
		const kernErrCount = this.kernelEntries.filter(e => e.severity <= 3).length;

		this.dom.tabItems.forEach(item => {
			const isActive = (this.state.sourceTab === item.id);
			item.li.className = isActive ? 'cbi-tab' : 'cbi-tab-disabled';
			item.link.setAttribute('aria-selected', isActive ? 'true' : 'false');
			if (item.id === 'syslog') {
				item.badge.textContent = String(this.syslogEntries.length);
				item.badge.classList.toggle('is-danger', sysErrCount > 0);
			}
			else if (item.id === 'dmesg') {
				item.badge.textContent = String(this.kernelEntries.length);
				item.badge.classList.toggle('is-danger', kernErrCount > 0);
			}
			else if (item.id === 'files') {
				item.badge.textContent = String(this.logFiles.length);
				item.badge.classList.toggle('is-danger', (this.sysInfo.pstore_count || 0) > 0);
			}
		});

		// 2. Show / Hide App & Crash Files Selector Bar
		if (this.state.sourceTab === 'files') {
			this.dom.filesBar.style.display = '';
			this.renderFilesBar();
		}
		else {
			this.dom.filesBar.style.display = 'none';
		}

		// 3. Update Scenario Preset Chips
		this.dom.scenarioChips.forEach(item => {
			item.el.classList.toggle('is-active', this.state.scenario === item.id);
		});

		// 4. Update Severity Ribbon
		const critTotal = computed.sevCounts[0] + computed.sevCounts[1] + computed.sevCounts[2];
		const sevValues = {
			7: computed.totalRaw,
			2: critTotal,
			3: computed.sevCounts[3],
			4: computed.sevCounts[4],
			5: computed.sevCounts[5],
			6: computed.sevCounts[6],
			8: computed.sevCounts[7]
		};
		this.dom.sevPills.forEach(p => {
			p.countEl.textContent = String(sevValues[p.key] || 0);
			const active = (p.maxSev === 7 && this.state.maxSeverity === 7) ||
				(p.maxSev !== 7 && this.state.maxSeverity === p.maxSev);
			p.el.classList.toggle('is-active', active);
		});

		// 5. Update Search box regex validity & Module Dropdown
		this.dom.searchGroup.classList.toggle('is-invalid', computed.searchInvalid);
		this.dom.searchInput.classList.toggle('cbi-input-invalid', computed.searchInvalid);
		this.dom.regexBtn.classList.toggle('is-active', this.state.searchRegex);
		this.dom.caseBtn.classList.toggle('is-active', this.state.searchCase);

		const sortedTags = Object.keys(computed.tagMap).sort((a, b) => computed.tagMap[b] - computed.tagMap[a]);
		const curTag = this.state.tagFilter;
		dom.content(this.dom.tagSelect, [
			E('option', { 'value': '' }, [ _('All Modules (%d)').format(sortedTags.length) ]),
			...sortedTags.slice(0, 80).map(t =>
				E('option', { 'value': t, 'selected': curTag === t ? 'selected' : null }, [
					t + ' (' + computed.tagMap[t] + ')'
				])
			)
		]);
		if (curTag && !computed.tagMap[curTag]) {
			this.dom.tagSelect.appendChild(E('option', { 'value': curTag, 'selected': 'selected' }, [ curTag + ' (0)' ]));
		}

		// 6. Update Native Stream & View Toggle Buttons
		if (this.state.isPaused) {
			this.dom.pauseBtn.className = 'btn cbi-button cbi-button-neutral';
			dom.content(this.dom.pauseBtn, [ '⏸ ' + _('Paused') ]);
		}
		else {
			this.dom.pauseBtn.className = 'btn cbi-button cbi-button-positive';
			dom.content(this.dom.pauseBtn, [
				E('span', { 'class': 'll-live-dot is-live' }),
				E('span', {}, [ _('Live Follow') ])
			]);
		}

		const hasMark = !!this.state.markAnchor;
		this.dom.sinceMarkBtn.style.display = hasMark ? '' : 'none';
		this.setNativeToggleState(this.dom.sinceMarkBtn, this.dom.sinceMarkDot, this.state.sinceMarkOnly, 'cbi-button-action');
		if (hasMark)
			this.dom.sinceMarkLabel.textContent = _('Since Mark (%d)').format(computed.afterMarkCount);
		this.dom.clearMarkBtn.style.display = hasMark ? '' : 'none';

		this.setNativeToggleState(this.dom.foldBtn, this.dom.foldDot, this.prefs.foldDuplicates, 'cbi-button-action');
		this.setNativeToggleState(this.dom.wrapBtn, this.dom.wrapDot, this.prefs.wrapLines, 'cbi-button-action');
		this.setNativeToggleState(this.dom.sortBtn, null, this.prefs.sortDesc, 'cbi-button-action');
		this.dom.sortBtn.textContent = this.prefs.sortDesc ? ('↓ ' + _('Newest First')) : ('↑ ' + _('Oldest First'));

		this.setNativeToggleState(this.dom.maskBtn, null, this.prefs.privacyMask, 'cbi-button-positive');
		this.dom.maskBtn.textContent = this.prefs.privacyMask ? ('🛡️ ' + _('Masking: ON')) : ('🛡️ ' + _('Privacy Mask'));

		this.setNativeToggleState(this.dom.termDarkBtn, this.dom.termDarkDot, this.prefs.terminalDark, 'cbi-button-action');
		this.dom.timeModeSelect.style.display = (this.state.sourceTab === 'dmesg') ? '' : 'none';

		this.dom.logSection.classList.toggle('is-terminal-dark', !!this.prefs.terminalDark);
		vp.classList.toggle('is-wrap', !!this.prefs.wrapLines);

		// 7. Status Strip Summary
		this.dom.statusLeft.textContent = _('Showing %d of %d entries').format(computed.totalFiltered, computed.totalRaw) +
			(this.prefs.foldDuplicates && computed.displayList.length < computed.totalFiltered
				? (' · ' + _('Folded into %d rows').format(computed.displayList.length))
				: '');
		this.dom.statusRight.textContent = _('Updated %s').format(formatWallTime(this.state.lastUpdatedMs, false, false));

		// 8. Render Native table.table.cbi-section-table Log Rows (capped at renderCap for instant DOM speed)
		const rowsToRender = computed.displayList;
		const totalRows = rowsToRender.length;
		let startIdx = 0;
		let endIdx = totalRows;
		let truncatedCount = 0;

		if (totalRows > this.state.renderCap) {
			truncatedCount = totalRows - this.state.renderCap;
			if (this.prefs.sortDesc) {
				endIdx = this.state.renderCap;
			}
			else {
				startIdx = totalRows - this.state.renderCap;
			}
		}

		const theadEl = E('thead', {}, [
			E('tr', { 'class': 'tr table-titles ll-table-titles' }, [
				E('th', { 'class': 'th cbi-section-table-cell ll-col-num' }, [ '#' ]),
				E('th', { 'class': 'th cbi-section-table-cell ll-col-time' }, [ _('Time') ]),
				E('th', { 'class': 'th cbi-section-table-cell ll-col-sev' }, [ _('Level') ]),
				E('th', { 'class': 'th cbi-section-table-cell ll-col-tag' }, [ _('Module') ]),
				E('th', { 'class': 'th cbi-section-table-cell ll-col-msg' }, [ _('Message') ])
			])
		]);

		const maskOn = this.prefs.privacyMask;
		const hlRe = computed.searchRe;
		const trNodes = [];
		let markInserted = false;
		const anchor = this.state.markAnchor;
		const buildMarkDivider = () => E('tr', { 'class': 'tr cbi-section-table-row ll-mark-row' }, [
			E('td', { 'class': 'td', 'colspan': '5' }, [
				'── 📌 ' + _('Bookmark (%s) · %d new entries after mark').format(anchor.label, computed.afterMarkCount) + ' ──'
			])
		]);

		// When sorted Newest First and 0 new entries arrived yet, place bookmark divider at top
		if (anchor && !this.state.sinceMarkOnly && this.prefs.sortDesc && computed.afterMarkCount === 0 && endIdx > startIdx) {
			markInserted = true;
			trNodes.push(buildMarkDivider());
		}

		for (let i = startIdx; i < endIdx; i++) {
			const entry = rowsToRender[i];

			if (anchor && !this.state.sinceMarkOnly && !markInserted) {
				const isAfter = this.isEntryAfterBookmark(entry);
				const crossed = this.prefs.sortDesc ? !isAfter : isAfter;
				if (crossed) {
					markInserted = true;
					trNodes.push(buildMarkDivider());
				}
			}

			const sevName = SEVERITY_NAMES[entry.severity] || 'INFO';
			const shownBody = maskOn ? maskSensitiveText(entry.body) : entry.body;
			const msgChildren = highlightNodes(shownBody, hlRe);
			if (entry._repeatCount > 1) {
				msgChildren.push(E('span', {
					'class': 'll-repeat-badge',
					'title': _('Repeated %d times (last at %s)').format(entry._repeatCount, formatWallTime(entry._lastTime, false, false))
				}, [ '×' + entry._repeatCount ]));
			}

			const tagDisplay = entry.tag + (entry.pid ? ('[' + entry.pid + ']') : '');
			const rowStyleClass = 'cbi-rowstyle-' + (((i - startIdx) % 2) + 1);
			const tr = E('tr', {
				'class': 'tr cbi-section-table-row ' + rowStyleClass + ' ll-row sev-' + entry.severity +
					(this.state.selectedUid === entry.uid ? ' is-selected' : ''),
				'click': (ev) => {
					if (ev.target && ev.target.classList && ev.target.classList.contains('ll-tag-pill'))
						return;
					if (this.state.selectedUid === entry.uid) {
						this.state.selectedUid = null;
						tr.classList.remove('is-selected');
						this.renderInspectorNode(null);
					}
					else {
						this.state.selectedUid = entry.uid;
						const prev = vp.querySelector('.ll-row.is-selected');
						if (prev)
							prev.classList.remove('is-selected');
						tr.classList.add('is-selected');
						this.renderInspectorNode(entry);
					}
				}
			}, [
				E('td', { 'class': 'td ll-cell ll-col-num' }, [ String(i + 1) ]),
				E('td', { 'class': 'td ll-cell ll-col-time' }, [ this.formatEntryTimestamp(entry) ]),
				E('td', { 'class': 'td ll-cell ll-col-sev' }, [
					E('span', { 'class': 'll-badge-sev ll-sev-' + entry.severity }, [ sevName ])
				]),
				E('td', { 'class': 'td ll-cell ll-col-tag' }, [
					E('span', {
						'class': 'll-tag-pill' + (this.state.tagFilter === entry.tag ? ' is-filtered' : ''),
						'title': _('Click to filter module "%s" (Alt+Click to exclude)').format(entry.tag),
						'click': (ev) => {
							ev.stopPropagation();
							if (ev.altKey) {
								const cur = this.state.excludeQuery.trim();
								const esc = '\\b' + entry.tag.replace(new RegExp('[.*+?^${}()|[\\]\\\\]', 'g'), '\\$&') + '\\b';
								this.state.excludeQuery = cur ? (cur + '|' + esc) : esc;
								this.dom.excludeInput.value = this.state.excludeQuery;
							}
							else {
								this.state.tagFilter = (this.state.tagFilter === entry.tag) ? '' : entry.tag;
							}
							this.refreshUI(true);
						}
					}, [ tagDisplay ])
				]),
				E('td', { 'class': 'td ll-cell ll-col-msg' }, msgChildren)
			]);

			trNodes.push(tr);
		}

		if (anchor && !this.state.sinceMarkOnly && !this.prefs.sortDesc && !markInserted && endIdx > startIdx) {
			markInserted = true;
			trNodes.push(buildMarkDivider());
		}

		if (totalRows === 0) {
			let emptyChildren;
			if (anchor && this.state.sinceMarkOnly && computed.afterMarkCount === 0) {
				emptyChildren = [
					E('div', { 'style': 'margin-bottom:10px' }, [
						'📌 ' + _('Waiting for new logs generated after bookmark (%s)… Reproduce the issue now to capture new entries in real time.').format(anchor.label)
					]),
					E('button', {
						'type': 'button',
						'class': 'btn cbi-button cbi-button-action',
						'click': () => {
							this.state.sinceMarkOnly = false;
							this.refreshUI(true);
						}
					}, [ _('Show Historical Logs') ])
				];
			}
			else {
				emptyChildren = [
					computed.totalRaw === 0
						? _('No log entries available in the current source.')
						: _('No log entries match the active filters.')
				];
			}

			const emptyTable = E('table', { 'class': 'table cbi-section-table ll-table' }, [
				theadEl,
				E('tbody', {}, [
					E('tr', { 'class': 'tr placeholder cbi-section-table-row' }, [
						E('td', { 'class': 'td ll-empty', 'colspan': '5' }, emptyChildren)
					])
				])
			]);
			dom.content(vp, [ emptyTable ]);
		}
		else {
			const loadMoreBar = truncatedCount > 0 ? E('div', { 'class': 'll-more-bar' }, [
				E('button', {
					'type': 'button',
					'class': 'btn cbi-button cbi-button-neutral',
					'click': () => {
						this.state.renderCap += 2000;
						this.refreshUI(false);
					}
				}, [ _('Show %d Older / Remaining Rows').format(truncatedCount) ])
			]) : '';

			const tableEl = E('table', { 'class': 'table cbi-section-table ll-table' }, [
				theadEl,
				E('tbody', {}, trNodes)
			]);
			dom.content(vp, this.prefs.sortDesc ? [ tableEl, loadMoreBar ] : [ loadMoreBar, tableEl ]);
		}

		// Update inspector if selected entry is still present
		if (this.state.selectedUid) {
			const found = computed.displayList.find(e => e.uid === this.state.selectedUid);
			this.renderInspectorNode(found || null);
		}

		// Maintain natural Live Follow scroll behavior
		if (forceScrollAnchor || (!this.state.isPaused && !this.state.userScrolledAway)) {
			this.scrollToLatest();
			if (typeof window.requestAnimationFrame === 'function')
				window.requestAnimationFrame(() => this.scrollToLatest());
		}
		else if (this.dom.followTailBtn) {
			this.dom.followTailBtn.style.display = (!this.state.isPaused && this.state.userScrolledAway) ? '' : 'none';
		}
	},

	renderFilesBar() {
		const canWrite = L.hasViewPermission() !== false;
		if (!this.logFiles.length) {
			dom.content(this.dom.filesBar, [
				E('span', { 'class': 'll-files-empty' }, [
					_('No persistent log files (/var/log, /tmp/*.log) or pstore crash dumps detected.')
				])
			]);
			return;
		}

		const chips = this.logFiles.map(f => E('button', {
			'type': 'button',
			'class': 'll-file-chip' +
				(this.state.activeFilePath === f.path ? ' is-active' : '') +
				(f.is_pstore ? ' is-pstore' : ''),
			'title': f.realpath || f.path,
			'click': () => this.loadSelectedFile(f.path)
		}, [
			E('span', {}, [ (f.is_pstore ? '💥 ' : '📄 ') + f.name ]),
			E('span', { 'class': 'll-file-size' }, [ formatBytes(f.size) ])
		]));

		const meta = this.state.activeFileMeta;
		let clearFileBtn = '';
		if (this.state.activeFilePath) {
			clearFileBtn = E('button', {
				'type': 'button',
				'class': 'btn cbi-button cbi-button-remove',
				'disabled': !canWrite ? 'disabled' : null,
				'click': async () => {
					const isPstore = meta && meta.is_pstore;
					const msg = isPstore
						? _('Delete crash dump "%s"?').format(this.state.activeFilePath)
						: _('Truncate (empty) log file "%s"?').format(this.state.activeFilePath);
					if (!window.confirm(msg))
						return;
					clearFileBtn.classList.add('spinning');
					clearFileBtn.disabled = true;
					try {
						const res = await callClearLog(this.state.activeFilePath);
						if (res && res.ok) {
							ui.addTimeLimitedNotification(null, E('p', {}, _('Log file cleared.')), 2200, 'info');
							const fl = await callListLogFiles();
							this.logFiles = extractLogFiles(fl);
							this.sysInfo = await L.resolveDefault(callGetSysInfo(), this.sysInfo);
							this.state.activeFilePath = this.logFiles[0] ? this.logFiles[0].path : '';
							this.state.fileEntries = [];
							if (this.state.activeFilePath)
								await this.loadSelectedFile(this.state.activeFilePath);
							else
								this.refreshUI(true);
						}
						else {
							ui.addNotification(null, E('p', {}, _('Failed to clear file: %s').format((res && res.error) || 'Error')), 'danger');
						}
					}
					finally {
						clearFileBtn.classList.remove('spinning');
						clearFileBtn.disabled = !canWrite;
					}
				}
			}, [ (meta && meta.is_pstore) ? _('Delete Crash Dump') : _('Truncate File') ]);
		}

		const actions = E('div', { 'class': 'll-btn-group' }, [
			meta && meta.truncated ? E('span', { 'class': 'll-meta-pill' }, [ _('Tail 384 KiB shown') ]) : '',
			clearFileBtn
		]);

		dom.content(this.dom.filesBar, [
			E('div', { 'class': 'll-file-chips' }, chips),
			actions
		]);
	},

	stopLivePolling() {
		if (this._pollTimer) {
			clearTimeout(this._pollTimer);
			this._pollTimer = null;
		}
	},

	cleanupDetachedView() {
		this.stopLivePolling();
		if (this._filterTimer) {
			clearTimeout(this._filterTimer);
			this._filterTimer = null;
		}
		if (this._keyHandler) {
			window.removeEventListener('keydown', this._keyHandler);
			this._keyHandler = null;
		}
		if (this._visHandler) {
			document.removeEventListener('visibilitychange', this._visHandler);
			this._visHandler = null;
		}
		if (this._themeObserver) {
			this._themeObserver.disconnect();
			this._themeObserver = null;
		}
	},

	setupPolling() {
		this.stopLivePolling();

		const sec = Number(this.prefs.pollInterval) || 0;
		if (sec <= 0 || this.state.isPaused)
			return;

		this._pollTimer = setTimeout(async () => {
			this._pollTimer = null;
			if (!this.dom || !this.dom.root)
				return;

			const inDom = document.body.contains(this.dom.root);
			if (inDom) {
				this._hasMounted = true;
			}
			else if (this._hasMounted) {
				this.cleanupDetachedView();
				return;
			}

			if (inDom && !document.hidden)
				await this.refreshLogsFromBackend(false);

			this.setupPolling();
		}, sec * 1000);
	},

	render() {
		this.cleanupDetachedView();
		this.ensureStylesheet();
		this.dom = {};

		// Native LuCI .alert-message.danger banner if pstore kernel panic logs exist
		const crashBanner = (this.sysInfo.pstore_count > 0) ? E('div', { 'class': 'alert-message danger ll-crash-alert' }, [
			E('div', { 'class': 'll-crash-text' }, [
				E('strong', {}, [ '⚠️ ' + _('Crash Dump Detected:') + ' ' ]),
				E('span', {}, [
					_('Found %d pstore kernel crash log(s) from a previous abnormal reboot (%s).').format(
						this.sysInfo.pstore_count,
						(this.sysInfo.pstore_files || []).join(', ')
					)
				])
			]),
			E('button', {
				'type': 'button',
				'class': 'btn cbi-button cbi-button-remove',
				'click': () => {
					this.state.sourceTab = 'files';
					const pfile = this.logFiles.find(f => f.is_pstore);
					if (pfile)
						this.loadSelectedFile(pfile.path);
					else
						this.refreshLogsFromBackend(true);
				}
			}, [ _('Inspect Crash Log') ])
		]) : '';

		this.dom.bufferText = E('span', {}, [ _('Buffer: %d KiB').format(this.sysInfo.log_size || 64) ]);
		this.dom.bufferPill = E('span', { 'class': 'll-meta-pill' }, [
			E('span', { 'class': 'll-meta-dot is-accent' }),
			this.dom.bufferText
		]);

		// Native .cbi-map-descr Header Meta & Actions
		const mapDescrEl = E('div', { 'class': 'cbi-map-descr ll-map-head' }, [
			E('div', { 'class': 'll-meta-pills' }, [
				E('span', { 'class': 'll-meta-pill' }, [
					E('span', { 'class': 'll-meta-dot is-ok' }),
					E('span', {}, [ _('Uptime: %s').format(formatUptime(this.sysInfo.uptime_sec)) ])
				]),
				this.dom.bufferPill,
				this.sysInfo.log_file_exists ? E('span', { 'class': 'll-meta-pill' }, [
					E('span', { 'class': 'll-meta-dot is-file' }),
					E('span', {}, [ _('File: %s (%s)').format(this.sysInfo.log_file, formatBytes(this.sysInfo.log_file_size)) ])
				]) : ''
			]),
			E('div', { 'class': 'll-header-actions' }, [
				E('button', {
					'type': 'button',
					'class': 'btn cbi-button cbi-button-neutral',
					'click': () => this.exportCurrentLogs(false)
				}, [ '⬇ ' + _('Export .log') ]),
				E('button', {
					'type': 'button',
					'class': 'btn cbi-button cbi-button-action',
					'title': _('Export filtered logs with system metadata header for bug reports'),
					'click': () => this.exportCurrentLogs(true)
				}, [ '🩺 ' + _('Diagnostic Report') ]),
				E('button', {
					'type': 'button',
					'class': 'btn cbi-button cbi-button-action',
					'click': () => this.openSettingsModal()
				}, [ '⚙ ' + _('Log Settings') ])
			])
		]);

		// Native LuCI Source Switcher Tabs (ul.cbi-tabmenu > li.cbi-tab | li.cbi-tab-disabled > a)
		const tabDefs = [
			{ id: 'syslog', label: _('System Log') },
			{ id: 'dmesg', label: _('Kernel Log') },
			{ id: 'files', label: _('App & Crash Logs') }
		];
		this.dom.tabItems = tabDefs.map(t => {
			const badge = E('span', { 'class': 'll-tab-count' }, [ '0' ]);
			const link = E('a', {
				'href': '#',
				'role': 'tab',
				'click': (ev) => {
					ev.preventDefault();
					if (this.state.sourceTab === t.id)
						return;
					this.state.sourceTab = t.id;
					this.state.tagFilter = '';
					this.state.selectedUid = null;
					this.state.userScrolledAway = false;
					this.refreshUI(true);
					this.refreshLogsFromBackend(true);
				}
			}, [ E('span', {}, [ t.label ]), badge ]);
			const li = E('li', {
				'class': this.state.sourceTab === t.id ? 'cbi-tab' : 'cbi-tab-disabled',
				'data-tab': t.id
			}, [ link ]);
			return { id: t.id, li, link, badge };
		});

		const tabsEl = E('ul', { 'class': 'cbi-tabmenu ll-tabmenu', 'role': 'tablist' }, this.dom.tabItems.map(x => x.li));
		this.dom.filesBar = E('div', { 'class': 'll-files-bar', 'style': 'display:none' }, []);

		// Quick Debug Scenario Presets
		this.dom.scenarioChips = getScenarios().map(sc => {
			const el = E('button', {
				'type': 'button',
				'class': 'll-chip' + (sc.isWarn ? ' is-warn' : ''),
				'click': () => {
					this.state.scenario = sc.id;
					if (sc.maxSev != null)
						this.state.maxSeverity = sc.maxSev;
					else if (sc.id !== 'warn_plus' && this.state.maxSeverity === 4)
						this.state.maxSeverity = 7;
					this.refreshUI(true);
				}
			}, [ sc.label ]);
			return { id: sc.id, el };
		});

		const presetsRow = E('div', { 'class': 'll-row-presets' }, [
			E('span', { 'class': 'll-row-label' }, [ _('Quick Troubleshoot:') ]),
			...this.dom.scenarioChips.map(c => c.el)
		]);

		// Severity KPI Ribbon
		const sevDefs = [
			{ key: 7, maxSev: 7, label: _('All'), dot: '' },
			{ key: 2, maxSev: 2, label: _('Critical+'), dot: 'll-dot-crit' },
			{ key: 3, maxSev: 3, label: _('Error+'), dot: 'll-dot-err' },
			{ key: 4, maxSev: 4, label: _('Warning+'), dot: 'll-dot-warn' },
			{ key: 5, maxSev: 5, label: _('Notice+'), dot: 'll-dot-notice' },
			{ key: 6, maxSev: 6, label: _('Info+'), dot: 'll-dot-info' },
			{ key: 8, maxSev: 7, label: _('Debug'), dot: 'll-dot-debug', isDebugInfo: true }
		];

		this.dom.sevPills = sevDefs.map(sd => {
			const countEl = E('span', {}, [ '0' ]);
			const el = E('button', {
				'type': 'button',
				'class': 'll-sev-pill',
				'title': _('Click to filter severity threshold'),
				'click': () => {
					if (sd.isDebugInfo) {
						this.state.maxSeverity = 7;
					}
					else {
						this.state.maxSeverity = (this.state.maxSeverity === sd.maxSev && sd.maxSev !== 7) ? 7 : sd.maxSev;
					}
					this.refreshUI(true);
				}
			}, [
				sd.dot ? E('span', { 'class': 'll-sev-dot ' + sd.dot }) : '',
				E('span', {}, [ sd.label + ':' ]),
				countEl
			]);
			return { key: sd.key, maxSev: sd.isDebugInfo ? -1 : sd.maxSev, el, countEl };
		});

		const sevRibbon = E('div', { 'class': 'll-sev-ribbon' }, this.dom.sevPills.map(p => p.el));

		// Native LuCI Search, Exclude, Module, Time Window & Limit Controls
		this.dom.searchInput = E('input', {
			'type': 'text',
			'class': 'cbi-input-text ll-has-addons',
			'placeholder': _('Search keyword or /regex/ (Press "/" to focus)…'),
			'input': (ev) => {
				this.state.searchQuery = this.dom.searchInput.value;
				if (ev && ev.isComposing)
					return;
				this.scheduleFilterRefresh();
			},
			'compositionend': () => {
				this.state.searchQuery = this.dom.searchInput.value;
				this.scheduleFilterRefresh();
			}
		});

		this.dom.regexBtn = E('button', {
			'type': 'button',
			'class': 'll-inline-toggle',
			'title': _('Regular Expression Mode'),
			'click': () => {
				this.state.searchRegex = !this.state.searchRegex;
				this.refreshUI(true);
			}
		}, [ '.*' ]);

		this.dom.caseBtn = E('button', {
			'type': 'button',
			'class': 'll-inline-toggle',
			'title': _('Case Sensitive'),
			'click': () => {
				this.state.searchCase = !this.state.searchCase;
				this.refreshUI(true);
			}
		}, [ 'Aa' ]);

		this.dom.searchGroup = E('div', { 'class': 'll-input-wrap' }, [
			this.dom.searchInput,
			E('div', { 'class': 'll-input-addons' }, [
				this.dom.regexBtn,
				this.dom.caseBtn
			])
		]);

		this.dom.excludeInput = E('input', {
			'type': 'text',
			'class': 'cbi-input-text',
			'placeholder': _('Exclude noise (e.g. arp|DHCPREQUEST)…'),
			'input': (ev) => {
				this.state.excludeQuery = this.dom.excludeInput.value;
				if (ev && ev.isComposing)
					return;
				this.scheduleFilterRefresh();
			},
			'compositionend': () => {
				this.state.excludeQuery = this.dom.excludeInput.value;
				this.scheduleFilterRefresh();
			}
		});

		const excludeGroup = E('div', { 'class': 'll-exclude-wrap' }, [
			this.dom.excludeInput
		]);

		this.dom.tagSelect = E('select', {
			'class': 'cbi-input-select',
			'change': () => {
				this.state.tagFilter = this.dom.tagSelect.value;
				this.refreshUI(true);
			}
		});

		const timeSelect = E('select', {
			'class': 'cbi-input-select',
			'change': (ev) => {
				this.state.timeWindowSec = parseInt(ev.target.value, 10) || 0;
				this.refreshUI(true);
			}
		}, [
			[ '0', _('All Time') ],
			[ '60', _('Last 1 Min') ],
			[ '300', _('Last 5 Mins') ],
			[ '900', _('Last 15 Mins') ],
			[ '3600', _('Last 1 Hour') ]
		].map(([ v, l ]) => E('option', { 'value': v }, [ l ])));

		const limitSelect = E('select', {
			'class': 'cbi-input-select',
			'title': _('Maximum buffer entries fetched from backend'),
			'change': async (ev) => {
				this.prefs.fetchLimit = parseInt(ev.target.value, 10);
				this.savePrefs();
				await this.refreshLogsFromBackend(true);
			}
		}, [
			[ '500', _('Last 500 Rows') ],
			[ '1000', _('Last 1000 Rows') ],
			[ '2000', _('Last 2000 Rows') ],
			[ '5000', _('Last 5000 Rows') ],
			[ '0', _('Full Buffer (All)') ]
		].map(([ v, l ]) => E('option', {
			'value': v,
			'selected': String(this.prefs.fetchLimit) === v ? 'selected' : null
		}, [ l ])));

		const resetFilterBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-neutral',
			'click': () => {
				if (this._filterTimer) {
					clearTimeout(this._filterTimer);
					this._filterTimer = null;
				}
				this.state.scenario = 'all';
				this.state.maxSeverity = 7;
				this.state.searchQuery = '';
				this.state.excludeQuery = '';
				this.state.tagFilter = '';
				this.state.timeWindowSec = 0;
				this.clearBookmark();
				this.dom.searchInput.value = '';
				this.dom.excludeInput.value = '';
				timeSelect.value = '0';
				this.refreshUI(true);
			}
		}, [ _('Reset Filters') ]);

		const filterBar = E('div', { 'class': 'll-filter-bar' }, [
			this.dom.searchGroup,
			excludeGroup,
			this.dom.tagSelect,
			timeSelect,
			limitSelect,
			resetFilterBtn
		]);

		// Stream & View Native Button Toolbar
		this.dom.pauseBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-positive',
			'click': async () => {
				this.state.isPaused = !this.state.isPaused;
				if (!this.state.isPaused) {
					this.state.userScrolledAway = false;
					await this.refreshLogsFromBackend(true);
					this.scrollToLatest();
					this.setupPolling();
				}
				else {
					this.stopLivePolling();
					this.refreshUI(false);
				}
			}
		}, [
			E('span', { 'class': 'll-live-dot is-live' }),
			E('span', {}, [ _('Live Follow') ])
		]);

		const pollSelect = E('select', {
			'class': 'cbi-input-select',
			'change': (ev) => {
				this.prefs.pollInterval = parseInt(ev.target.value, 10) || 0;
				this.savePrefs();
				this.setupPolling();
			}
		}, [
			[ '2', _('Every 2s') ],
			[ '3', _('Every 3s') ],
			[ '5', _('Every 5s') ],
			[ '10', _('Every 10s') ],
			[ '0', _('Manual Only') ]
		].map(([ v, l ]) => E('option', {
			'value': v,
			'selected': String(this.prefs.pollInterval) === v ? 'selected' : null
		}, [ l ])));

		this.dom.refreshBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-neutral',
			'click': () => this.refreshLogsFromBackend(true)
		}, [ '↻ ' + _('Refresh') ]);

		const markBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-neutral',
			'title': _('Insert a visual divider at the end of current logs to separate historical entries from newly generated logs'),
			'click': () => {
				this.setBookmarkAtTail();
				this.refreshUI(true);
			}
		}, [ '📌 ' + _('Set Mark') ]);

		this.dom.sinceMarkDot = E('span', { 'class': 'll-toggle-dot' });
		this.dom.sinceMarkLabel = E('span', {}, [ _('Since Mark (%d)').format(0) ]);
		this.dom.sinceMarkBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-neutral',
			'style': 'display:none',
			'title': _('Hide historical logs before the bookmark and only display newly arrived entries'),
			'click': () => {
				this.state.sinceMarkOnly = !this.state.sinceMarkOnly;
				this.refreshUI(true);
			}
		}, [ this.dom.sinceMarkDot, this.dom.sinceMarkLabel ]);

		this.dom.clearMarkBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-remove',
			'style': 'display:none',
			'title': _('Remove active bookmark'),
			'click': () => {
				this.clearBookmark();
				this.refreshUI(false);
			}
		}, [ '× ' + _('Clear Mark') ]);

		this.dom.foldDot = E('span', { 'class': 'll-toggle-dot' });
		this.dom.foldBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-neutral',
			'click': () => {
				this.prefs.foldDuplicates = !this.prefs.foldDuplicates;
				this.savePrefs();
				this.refreshUI(false);
			}
		}, [ this.dom.foldDot, E('span', {}, [ _('Fold Duplicates') ]) ]);

		this.dom.wrapDot = E('span', { 'class': 'll-toggle-dot' });
		this.dom.wrapBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-neutral',
			'click': () => {
				this.prefs.wrapLines = !this.prefs.wrapLines;
				this.savePrefs();
				this.refreshUI(false);
			}
		}, [ this.dom.wrapDot, E('span', {}, [ _('Wrap Lines') ]) ]);

		this.dom.sortBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-neutral',
			'click': () => {
				this.prefs.sortDesc = !this.prefs.sortDesc;
				this.savePrefs();
				this.refreshUI(true);
			}
		}, [ '↑ ' + _('Oldest First') ]);

		this.dom.timeModeSelect = E('select', {
			'class': 'cbi-input-select',
			'change': (ev) => {
				this.prefs.timeMode = ev.target.value;
				this.savePrefs();
				this.refreshUI(false);
			}
		}, [
			[ 'wall', _('Wall Clock') ],
			[ 'both', _('Clock + Boot') ],
			[ 'boot', _('Boot Seconds') ]
		].map(([ v, l ]) => E('option', {
			'value': v,
			'selected': this.prefs.timeMode === v ? 'selected' : null
		}, [ l ])));

		this.dom.maskBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-neutral',
			'title': _('Mask public IP addresses, MAC addresses, and credentials for safe sharing'),
			'click': () => {
				this.prefs.privacyMask = !this.prefs.privacyMask;
				this.savePrefs();
				this.refreshUI(false);
			}
		}, [ '🛡️ ' + _('Privacy Mask') ]);

		this.dom.termDarkDot = E('span', { 'class': 'll-toggle-dot' });
		this.dom.termDarkBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-neutral',
			'title': _('Toggle dark console theme inside log viewport'),
			'click': () => {
				this.prefs.terminalDark = !this.prefs.terminalDark;
				this.savePrefs();
				this.refreshUI(false);
			}
		}, [ this.dom.termDarkDot, E('span', {}, [ '🖥 ' + _('Dark Console') ]) ]);

		const copyAllBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-action important',
			'click': async () => {
				const computed = this.computeFilteredData();
				const mask = this.prefs.privacyMask;
				const text = computed.filteredRaw.map(r => mask ? maskSensitiveText(r.raw) : r.raw).join('\n');
				const ok = await copyTextSafe(text);
				ui.addTimeLimitedNotification(null, E('p', {},
					ok ? _('Copied %d log lines to clipboard.').format(computed.filteredRaw.length) : _('Copy failed')
				), 2400, 'info');
			}
		}, [ '📋 ' + _('Copy Filtered') ]);

		const streamBar = E('div', { 'class': 'll-stream-bar' }, [
			E('div', { 'class': 'll-btn-group' }, [
				this.dom.pauseBtn,
				pollSelect,
				this.dom.refreshBtn,
				markBtn,
				this.dom.sinceMarkBtn,
				this.dom.clearMarkBtn
			]),
			E('div', { 'class': 'll-btn-group' }, [
				this.dom.timeModeSelect,
				this.dom.foldBtn,
				this.dom.wrapBtn,
				this.dom.sortBtn,
				this.dom.maskBtn,
				this.dom.termDarkBtn,
				copyAllBtn
			])
		]);

		// Native LuCI .cbi-section Control Card
		this.dom.controlNode = E('div', { 'class': 'cbi-section-node' }, [
			E('div', { 'class': 'll-inner-pad' }, [
				this.dom.filesBar,
				presetsRow,
				sevRibbon,
				filterBar,
				streamBar
			])
		]);
		this.dom.controlSection = E('div', { 'class': 'cbi-section ll-control-section' }, [
			this.dom.controlNode
		]);

		this.dom.inspectorHost = E('div', { 'style': 'display:none' }, []);

		this.dom.statusLeft = E('span', {}, []);
		this.dom.statusRight = E('span', { 'class': 'll-status-time' }, []);
		this.dom.followTailBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-action important ll-mini-btn',
			'style': 'display:none',
			'click': () => this.scrollToLatest()
		}, [ '⬇ ' + _('Resume Follow') ]);

		this.dom.viewport = E('div', {
			'class': 'll-viewport',
			'scroll': () => {
				if (this._programmaticScroll)
					return;
				const vp = this.dom.viewport;
				if (!vp || vp.clientHeight <= 0)
					return;
				if (this.prefs.sortDesc) {
					this.state.userScrolledAway = (vp.scrollTop > 56);
				}
				else {
					const dist = vp.scrollHeight - vp.scrollTop - vp.clientHeight;
					this.state.userScrolledAway = (dist > 56);
				}
				this.dom.followTailBtn.style.display = (!this.state.isPaused && this.state.userScrolledAway) ? '' : 'none';
			}
		}, []);

		const statusStrip = E('div', { 'class': 'll-status-strip' }, [
			this.dom.statusLeft,
			E('div', { 'class': 'll-btn-group' }, [
				this.dom.followTailBtn,
				this.dom.statusRight,
				E('button', {
					'type': 'button',
					'class': 'btn cbi-button cbi-button-neutral ll-mini-btn',
					'click': () => {
						if (this.prefs.sortDesc) {
							this.scrollToLatest();
						}
						else {
							this.dom.viewport.scrollTop = 0;
							this.state.userScrolledAway = true;
							this.dom.followTailBtn.style.display = !this.state.isPaused ? '' : 'none';
						}
					}
				}, [ '⤒ ' + _('Top') ]),
				E('button', {
					'type': 'button',
					'class': 'btn cbi-button cbi-button-neutral ll-mini-btn',
					'click': () => {
						if (!this.prefs.sortDesc) {
							this.scrollToLatest();
						}
						else {
							this.dom.viewport.scrollTop = this.dom.viewport.scrollHeight;
							this.state.userScrolledAway = true;
							this.dom.followTailBtn.style.display = !this.state.isPaused ? '' : 'none';
						}
					}
				}, [ '⤓ ' + _('Bottom') ])
			])
		]);

		// Native LuCI .cbi-section.cbi-tblsection Table Card
		this.dom.logSection = E('div', { 'class': 'cbi-section cbi-tblsection ll-log-section' }, [
			statusStrip,
			E('div', { 'class': 'cbi-section-node ll-viewport-node' }, [
				this.dom.viewport
			])
		]);

		// Native LuCI .cbi-map Outer Container
		this.dom.root = E('div', { 'class': 'cbi-map ll-root' }, [
			E('h2', { 'name': 'content' }, [ _('System Log') ]),
			mapDescrEl,
			crashBanner,
			tabsEl,
			this.dom.controlSection,
			this.dom.inspectorHost,
			this.dom.logSection
		]);

		// Keyboard shortcuts: '/' focuses search (when not bound to theme global palette), 'Escape' clears search or closes inspector
		this._keyHandler = (ev) => {
			if (!document.body.contains(this.dom.root))
				return;
			if (document.body.classList && document.body.classList.contains('modal-overlay-active'))
				return;
			if (typeof document.querySelector === 'function' && document.querySelector('.vt-pal-overlay'))
				return;

			const tag = (ev.target && ev.target.tagName) ? ev.target.tagName.toLowerCase() : '';
			const inInput = (tag === 'input' || tag === 'textarea' || tag === 'select' || (ev.target && ev.target.isContentEditable));
			const hasThemeSlashPalette = (typeof document.getElementById === 'function' && !!document.getElementById('vt-search-btn'));
			if (ev.key === '/' && !hasThemeSlashPalette && !inInput && !ev.ctrlKey && !ev.metaKey && !ev.altKey) {
				ev.preventDefault();
				this.dom.searchInput.focus();
				this.dom.searchInput.select();
			}
			else if (ev.key === 'Escape') {
				if (inInput && ev.target === this.dom.searchInput && this.dom.searchInput.value) {
					if (this._filterTimer) {
						clearTimeout(this._filterTimer);
						this._filterTimer = null;
					}
					this.dom.searchInput.value = '';
					this.state.searchQuery = '';
					this.refreshUI(true);
				}
				else if (this.state.selectedUid) {
					this.state.selectedUid = null;
					this.renderInspectorNode(null);
				}
			}
		};
		window.addEventListener('keydown', this._keyHandler);

		this._visHandler = () => {
			if (!document.hidden && !this.state.isPaused && this.dom && document.body.contains(this.dom.root)) {
				this.refreshLogsFromBackend(false);
				this.setupPolling();
			}
		};
		document.addEventListener('visibilitychange', this._visHandler);

		if (typeof MutationObserver === 'function') {
			this._themeObserver = new MutationObserver(() => {
				this.syncThemeAdaptation();
			});
			this._themeObserver.observe(document.documentElement, {
				attributes: true,
				attributeFilter: [ 'data-darkmode', 'data-theme', 'class', 'style' ]
			});
			if (document.body) {
				this._themeObserver.observe(document.body, {
					attributes: true,
					attributeFilter: [ 'data-darkmode', 'data-theme', 'class' ]
				});
			}
		}

		this._hasMounted = false;
		this.refreshUI(true);
		this.setupPolling();
		this.hideThemeLegacySubtabs();

		if (typeof window.requestAnimationFrame === 'function')
			window.requestAnimationFrame(() => this.syncThemeAdaptation());

		setTimeout(() => {
			this.syncThemeAdaptation();
			this.hideThemeLegacySubtabs();
			if (!this.state.userScrolledAway)
				this.scrollToLatest();
		}, 50);
		setTimeout(() => {
			this.syncThemeAdaptation();
			this.hideThemeLegacySubtabs();
			if (!this.state.userScrolledAway)
				this.scrollToLatest();
		}, 250);

		return this.dom.root;
	}
});
