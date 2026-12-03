'use strict';
'require view.adblock.common as Common';

function isValidIpOrCidr(entry) {
	const v4 = entry.match(/^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})(?:\/(\d{1,2}))?$/);
	if (v4) {
		for (let i = 1; i <= 4; i++) {
			if (Number(v4[i]) > 255) return false;
		}
		return v4[5] === undefined || Number(v4[5]) <= 32;
	}
	if (entry.includes(':') && /^[0-9a-fA-F:]+(?:\/(\d{1,3}))?$/.test(entry)) {
		const parts = entry.split('/');
		return parts.length < 2 || Number(parts[1]) <= 128;
	}
	return false;
}

return Common.createListView({
	title: 'Block IP List',
	file: '/etc/adblock/adblock.iplist',
	placeholder: '# Block specific IPv4 / IPv6 or CIDR\n203.0.113.10\n198.51.100.0/24',
	applyAction: 'nftreload',
	descr: 'Always block these IP addresses or CIDR subnets via nftables when adblock is enabled (supports IPv4 & IPv6, one entry per line, \'#\' comments supported).',
	tooBigMsg: 'The IP blocklist is too big, unable to save modifications.',
	savedMsg: 'IP blocklist modifications have been saved.',
	appliedMsg: 'IP blocklist saved and firewall rules updated.',
	parse: function (raw) {
		const lines = raw.split('\n');
		const cleaned = [];
		const seen = new Set();
		for (let i = 0; i < lines.length; i++) {
			const line = lines[i].trim();
			if (!line) continue;
			if (line.startsWith('#')) {
				cleaned.push(line);
				continue;
			}
			const addr = line.replace(/\s+#.*$/, '').trim().toLowerCase();
			if (!isValidIpOrCidr(addr)) {
				return { error: _('Invalid IP or CIDR on line %d: %s').format(i + 1, addr) };
			}
			if (!seen.has(addr)) {
				seen.add(addr);
				cleaned.push(addr);
			}
		}
		return { content: cleaned.length ? (cleaned.join('\n') + '\n') : '' };
	}
});
