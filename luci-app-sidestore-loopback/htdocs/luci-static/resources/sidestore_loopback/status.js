'use strict';
'require baseclass';

const header = [
	'table ip sidestore {',
	'chain prerouting {',
	'type filter hook prerouting priority -350; policy accept;'
].join('\n') + '\n';
const footer = '\n}\n}';

// Split only between quoted names: a device name can contain a comma.
function parseInterfaces(value) {
	const set = value.startsWith('{') && value.endsWith('}');
	const quoted = set ? value.slice(1, -1).trim() : value;
	if (!quoted.startsWith('"') || !quoted.endsWith('"'))
		return undefined;

	const inner = quoted.slice(1, -1);
	const names = set ? inner.split(/"\s*,\s*"/) : [inner];
	if (names.every(name => /^[^"\\*\s]+$/.test(name)))
		return names;
}

// nftables-nojson: null means absent, undefined means unreadable or unfamiliar.
function parseRule(result) {
	if (result.code !== 0)
		return /^Error: No such file or directory\b/.test(result.stderr) ? null : undefined;

	// Preserve rule boundaries: flattening newlines can turn two rules into one.
	const text = (result.stdout || '').split('\n')
		.map(line => line.trim().replace(/[ \t]+/g, ' ')).filter(Boolean).join('\n');
	if (!text.startsWith(header) || !text.endsWith(footer))
		return undefined;

	const rule = text.slice(header.length, -footer.length);
	const match = rule.match(/^iifname ([\s\S]+) ip daddr ([\d.]+) counter packets (\d+) bytes (\d+) ip daddr set ip saddr ip saddr set \2 notrack$/);
	if (!match)
		return undefined;

	const [, devices, address, packets, bytes] = match;
	const interfaces = parseInterfaces(devices);
	if (interfaces)
		return { interfaces, address, packets, bytes };
}

function matchesSettings(rule, settings) {
	if (!/^(1|on|true|yes|enabled)$/.test(settings.enabled))
		return !rule && /^(0|off|false|no|disabled)$/.test(settings.enabled ?? '0');

	const names = new Set([].concat(settings.iface || 'br-lan'));
	return rule && rule.address === (settings.target_ip || '10.7.0.1') &&
		rule.interfaces.length === names.size && rule.interfaces.every(name => names.has(name));
}

return baseclass.extend({ parseRule, matchesSettings });
