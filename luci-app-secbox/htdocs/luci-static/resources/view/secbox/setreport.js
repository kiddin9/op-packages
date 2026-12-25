'use strict';
'require view';
'require rpc';
'require dom';
'require poll';
'require uci';
'require ui';
'require view.secbox.common as secboxCommon';

const callSecboxReport = rpc.declare({ object: 'luci.secbox', method: 'report', expect: {} });

if (!document.getElementById('secbox-theme-css')) {
	document.head.appendChild(E('link', {
		'id': 'secbox-theme-css',
		'rel': 'stylesheet',
		'type': 'text/css',
		'href': L.resource('view/secbox/custom.css') + '?v=26127'
	}));
}

function fmtCount(value, emptyText) {
	const text = String(value ?? '').trim();
	if (!text || text === '-') {
		return emptyText !== undefined ? emptyText : '0';
	}
	if (!/^\d+$/.test(text)) {
		return text;
	}
	return text.replace(/\B(?=(\d{3})+(?!\d))/g, ' ');
}

function fmtTimestamp(raw) {
	const text = String(raw || '').trim();
	if (!text || text === '-') return '';
	const m = text.match(/date\s*\/\s*time:\s*([^,]+),\s*mode:\s*([^,]+),\s*duration:\s*(.+)/i);
	if (m) {
		return `${m[1].trim()} (${m[2].trim()}, ${m[3].trim()})`;
	}
	return text;
}

function hitStats(sets) {
	const stats = { 'sets': 0, 'counted': 0, 'total': 0, 'hits': [], 'worst': [] };

	Object.keys(sets || {}).forEach(function (key) {
		const set = sets[key];
		stats.sets++;
		if (`${set.cnt_inbound ?? ''}${set.cnt_outbound ?? ''}` === '') {
			return;
		}
		const count = (parseInt(set.cnt_inbound, 10) || 0) + (parseInt(set.cnt_outbound, 10) || 0);
		const elements = parseInt(String(set.cnt_elements).replace(/\D/g, ''), 10) || 0;
		stats.counted++;
		stats.total += count;
		if (count > 0) {
			stats.hits.push({ 'name': key, 'elements': elements, 'hits': count, 'value': count });
		}
		stats.worst.push({ 'name': key, 'elements': elements, 'hits': count, 'value': elements });
	});
	stats.hits.sort(function (a, b) { return b.value - a.value; });
	stats.worst.sort(function (a, b) { return (a.hits - b.hits) || (b.value - a.value); });
	return stats;
}

function formatSetName(rawKey) {
	const key = String(rawKey || '').trim();
	const exactMap = {
		'allowlist.v4': _('Local Allowlist (IPv4)'),
		'allowlist.v6': _('Local Allowlist (IPv6)'),
		'allowlist.4MAC': _('Local Allowlist (IPv4 MAC)'),
		'allowlist.6MAC': _('Local Allowlist (IPv6 MAC)'),
		'blocklist.v4': _('Local Blocklist (IPv4)'),
		'blocklist.v6': _('Local Blocklist (IPv6)'),
		'blocklist.4MAC': _('Local Blocklist (IPv4 MAC)'),
		'blocklist.6MAC': _('Local Blocklist (IPv6 MAC)'),
		'allowurl.v4': _('Remote Allowlist (IPv4)'),
		'allowurl.v6': _('Remote Allowlist (IPv6)'),
		'country.v4': _('Country Blocklist (IPv4)'),
		'country.v6': _('Country Blocklist (IPv6)'),
		'asn.v4': _('ASN Blocklist (IPv4)'),
		'asn.v6': _('ASN Blocklist (IPv6)')
	};
	if (exactMap[key]) {
		return exactMap[key];
	}

	const suffixMatch = key.match(/^(.+?)\.(v4|v6|4MAC|6MAC)$/);
	if (!suffixMatch) {
		return key;
	}
	const base = suffixMatch[1];
	const proto = suffixMatch[2] === 'v4' ? 'IPv4'
		: suffixMatch[2] === 'v6' ? 'IPv6'
		: suffixMatch[2] === '4MAC' ? 'IPv4 MAC' : 'IPv6 MAC';

	const cm = base.match(/^country_([a-z0-9]+)$/i);
	if (cm) {
		return _('Country %s (%s)').format(cm[1].toUpperCase(), proto);
	}
	const am = base.match(/^asn_([0-9]+)$/i);
	if (am) {
		return 'ASN ' + am[1] + ' (' + proto + ')';
	}

	const feedMap = {
		'abuseipdb': _('AbuseIPDB Threat Feed'),
		'backscatterer': _('Backscatterer Spam Feed'),
		'becyber': _('BeCyber Attacker Feed'),
		'binarydefense': _('Binary Defense Feed'),
		'bogon': _('Bogon Reserved Prefixes'),
		'bruteforceblock': _('BruteForceBlocker Feed'),
		'cinsscore': _('CINSscore Attacker Feed'),
		'debl': _('Blocklist.de Fail2ban Feed'),
		'dns': _('Public DNS Servers'),
		'doh': _('Public DoH Servers'),
		'dshield': _('DShield Threat Feed'),
		'etcompromised': _('ET Compromised Hosts'),
		'feodo': _('Feodo Botnet Tracker'),
		'firehol1': _('FireHOL Level 1 Feed'),
		'firehol2': _('FireHOL Level 2 Feed'),
		'firehol3': _('FireHOL Level 3 Feed'),
		'firehol4': _('FireHOL Level 4 Feed'),
		'greensnow': _('GreenSnow Attacker Feed'),
		'hagezi': _('HaGeZi Threat Feed'),
		'ipblackhole': _('IP Blackhole Feed'),
		'ipexdbl': _('IPEX Dynamic Feed'),
		'ipsum': _('IPsum Malicious IPs'),
		'ipthreat': _('IPThreat Botnet Feed'),
		'myip': _('MyIP Live Blocklist'),
		'proxy': _('Open Proxy Nodes'),
		'spamhaus': _('Spamhaus DROP Feed'),
		'threat': _('Emerging Threats Feed'),
		'threatfox': _('ThreatFox IOC Feed'),
		'threatview': _('ThreatView Malicious IPs'),
		'tor': _('Tor Exit Nodes'),
		'turris': _('Turris Sentinel Feed'),
		'uceprotect1': _('UCEPROTECT Level 1'),
		'uceprotect2': _('UCEPROTECT Level 2'),
		'uceprotect3': _('UCEPROTECT Level 3'),
		'urlhaus': _('URLhaus Malware Feed'),
		'voip': _('VoIP Fraud Feed'),
		'vpn': _('Public VPN Nodes'),
		'vpndc': _('VPN Datacenter IPs'),
		'webclient': _('Malware Webclient Feed')
	};
	const feedBase = base.replace(/_[0-9]+$/, '');
	if (feedMap[feedBase]) {
		return feedMap[feedBase] + ' (' + proto + ')';
	}
	return _('Feed %s (%s)').format(base, proto);
}

function dirNode(direction, count, bold) {
	const dirText = (direction && direction !== '-') ? direction : '-';
	const attrs = bold
		? { 'style': 'font-weight: 600; text-align: left !important;' }
		: { 'style': 'text-align: left !important;' };
	if (dirText === '-') {
		return E('span', { 'class': 'secbox-muted', 'style': bold ? 'font-weight: 600;' : '' }, ['-']);
	}
	return E('span', attrs, [_('%s Hits').format(fmtCount(count))]);
}

function renderStatRow(label, val, idx, isText, isMono) {
	const hasVal = val !== undefined && val !== null && String(val).trim() !== '' && String(val).trim() !== '-';
	const displayNode = isText
		? (hasVal ? E('span', { 'class': isMono ? 'secbox-mono' : '' }, [String(val)]) : E('span', { 'class': 'secbox-muted' }, [_('Not generated yet')]))
		: E('span', { 'class': 'secbox-mono' }, [fmtCount(val)]);
	return E('tr', { 'class': 'tr cbi-section-table-row cbi-rowstyle-' + ((idx % 2) ? 2 : 1) }, [
		E('td', { 'class': 'td cbi-section-table-cell op-col-key', 'style': 'width: 40% !important; font-weight: 600; text-align: left !important; white-space: nowrap !important;' }, [label]),
		E('td', { 'class': 'td cbi-section-table-cell op-col-val', 'style': 'width: 60% !important; text-align: left !important; white-space: nowrap !important;' }, [displayNode])
	]);
}

function renderTopPanel(title, hint, list, emptyMsg) {
	const rows = list.slice(0, 10).map(function (item, index) {
		return E('tr', { 'class': 'tr cbi-section-table-row cbi-rowstyle-' + ((index % 2) ? 2 : 1) }, [
			E('td', { 'class': 'td cbi-section-table-cell', 'style': 'width: 50% !important; text-align: left !important; font-weight: 600;' }, [formatSetName(item.name)]),
			E('td', { 'class': 'td cbi-section-table-cell secbox-mono', 'style': 'width: 25% !important; text-align: left !important;' }, [fmtCount(item.elements)]),
			E('td', { 'class': 'td cbi-section-table-cell secbox-mono', 'style': 'width: 25% !important; text-align: left !important; font-weight: 600;' }, [fmtCount(item.hits)])
		]);
	});

	return E('div', { 'class': 'secbox-panel' }, [
		E('div', { 'class': 'op-card' }, [
			E('div', { 'class': 'op-card-head-row' }, [
				E('div', { 'class': 'op-card-header' }, [title]),
				hint ? E('span', { 'class': 'secbox-muted', 'style': 'font-size: 12px;' }, [hint]) : ''
			]),
			E('div', { 'class': 'op-card-body', 'style': 'padding: 0; overflow: hidden;' }, [
				E('table', { 'class': 'table cbi-section-table', 'style': 'table-layout: fixed; width: 100%;' }, [
					E('thead', {}, [
						E('tr', { 'class': 'tr cbi-section-table-titles' }, [
							E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 50% !important; text-align: left !important;' }, [_('Rule List Name')]),
							E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 25% !important; text-align: left !important;' }, [_('Entries')]),
							E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 25% !important; text-align: left !important;' }, [_('Hits')])
						])
					]),
					E('tbody', {}, rows.length ? rows : [
						E('tr', { 'class': 'tr cbi-section-table-row cbi-rowstyle-1' }, [
							E('td', { 'colspan': 3, 'class': 'td cbi-section-table-cell secbox-muted', 'style': 'text-align: center !important; padding: 16px !important;' }, [
								emptyMsg || _('No Set statistics available yet.')
							])
						])
					])
				])
			])
		])
	]);
}

function openSampleModal(title, list, totalCount) {
	ui.showModal(title, [
		E('div', { 'class': 'secbox-muted', 'style': 'margin-bottom: 10px; font-size: 12.5px;' }, [
			_('Showing %d sample entries (total %s in set)').format(list.length, fmtCount(totalCount))
		]),
		E('div', { 'class': 'secbox-sample-modal-grid' }, list.map(function (el) {
			return E('span', { 'class': 'secbox-sample-chip secbox-mono' }, [el]);
		})),
		E('div', { 'class': 'right', 'style': 'margin-top: 14px;' }, [
			E('button', {
				'type': 'button',
				'class': 'btn cbi-button cbi-button-neutral',
				'click': ui.hideModal
			}, [_('Close')])
		])
	]);
}

function renderSamplePreview(key, setObj) {
	const list = Array.isArray(setObj.set_elements) ? setObj.set_elements : [];
	if (!list.length) {
		return E('span', { 'class': 'secbox-muted' }, [_('None')]);
	}
	const maxInline = 3;
	const chips = list.slice(0, maxInline).map(function (el) {
		return E('span', { 'class': 'secbox-sample-chip secbox-mono' }, [el]);
	});
	if (list.length > maxInline) {
		chips.push(E('button', {
			'type': 'button',
			'class': 'secbox-sample-more',
			'click': function () {
				openSampleModal(formatSetName(key), list, setObj.cnt_elements);
			}
		}, [_('View all (%d)').format(list.length)]));
	}
	return E('div', { 'class': 'secbox-sample-list' }, chips);
}

function buildReportPanels(sum, expiryVal) {
	sum = sum || {};
	const setKeys = sum.sets ? Object.keys(sum.sets).sort() : [];
	const rowSets = [];
	const tblSets = E('table', { 'class': 'table cbi-section-table', 'id': 'sets', 'style': 'table-layout: fixed; width: 100%;' }, [
		E('tr', { 'class': 'tr cbi-section-table-titles' }, [
			E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 22%; text-align: left !important;' }, [_('Rule List Name')]),
			E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 9%; text-align: left !important;' }, [_('Entries')]),
			E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 12%; text-align: left !important;' }, [_('Inbound Protection')]),
			E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 12%; text-align: left !important;' }, [_('Outbound Protection')]),
			E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 11%; text-align: left !important;' }, [_('Port / Protocol')]),
			E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 34%; text-align: left !important;' }, [_('Sample Entries (max. 50)')])
		])
	]);

	if (setKeys.length > 0) {
		setKeys.forEach(function (key) {
			const setObj = sum.sets[key] || {};
			rowSets.push([
				E('span', { 'style': 'font-weight: 600;' }, formatSetName(key)),
				E('span', { 'class': 'secbox-mono' }, fmtCount(setObj.cnt_elements)),
				dirNode(setObj.inbound, setObj.cnt_inbound, false),
				dirNode(setObj.outbound, setObj.cnt_outbound, false),
				setObj.port && setObj.port !== '-' ? E('span', { 'class': 'secbox-mono' }, setObj.port) : E('span', { 'class': 'secbox-muted' }, ['-']),
				renderSamplePreview(key, setObj)
			]);
		});
		rowSets.push([
			E('span', { 'style': 'font-weight: 600;' }, [_('Total') + ' (' + sum.sum_sets + ')']),
			E('span', { 'class': 'secbox-mono', 'style': 'font-weight: 600;' }, fmtCount(sum.sum_cntelements)),
			dirNode(sum.sum_setinbound, sum.sum_cntinbound, true),
			dirNode(sum.sum_setoutbound, sum.sum_cntoutbound, true),
			E('span', { 'style': 'font-weight: 600;' }, sum.sum_setports || '-'),
			E('span', { 'class': 'secbox-muted' }, ['-'])
		]);
		cbi_update_table(tblSets, rowSets);
	} else {
		tblSets.appendChild(E('tr', { 'class': 'tr cbi-section-table-row cbi-rowstyle-1' }, [
			E('td', { 'colspan': 6, 'class': 'td cbi-section-table-cell secbox-muted', 'style': 'text-align: center !important; padding: 16px !important;' }, [
				_('No Set details available yet.')
			])
		]));
	}

	const hits = hitStats(sum.sets);
	const blockMetrics = [
		[_('Connection Flood (SYN)'), sum.sum_synflood, _('Stops sudden bursts of fake connection requests meant to exhaust router memory or freeze your network.')],
		[_('UDP Traffic Flood'), sum.sum_udpflood, _('Drops massive bursts of junk external UDP traffic that try to clog your internet bandwidth.')],
		[_('Excessive Ping (ICMP)'), sum.sum_icmpflood, _('Limits repeated external Ping probes used to check if your router is online or slow it down.')],
		[_('Stray Unknown Packets'), sum.sum_ctinvalid, _('Drops orphan packets that do not belong to any real connection, saving CPU and reducing attack surface.')],
		[_('Malformed Control Packets'), sum.sum_tcpinvalid, _('Blocks corrupted or impossible packet patterns used by attackers to probe ports or bypass firewalls.')],
		[_('Fake Local-IP Packets (BCP38)'), sum.sum_bcp38, _('Stops packets arriving from the internet that pretend to come from your home LAN or reserved addresses.')]
	];

	return [
		/* Overview & Auto-Added */
		E('div', { 'class': 'op-grid-2' }, [
			E('div', { 'class': 'secbox-panel' }, [
				E('div', { 'class': 'op-card' }, [
					E('div', { 'class': 'op-card-header' }, [_('Set Overview')]),
					E('div', { 'class': 'op-card-body', 'style': 'padding: 0; overflow: hidden;' }, [
						E('table', { 'class': 'table cbi-section-table' }, [
							renderStatRow(_('Active Rule Lists'), sum.sum_sets, 0),
							renderStatRow(_('Total Rule Entries'), sum.sum_cntelements, 1),
							renderStatRow(_('Last Rule Refresh'), fmtTimestamp(sum.timestamp), 2, true, true)
						])
					])
				])
			]),
			E('div', { 'class': 'secbox-panel' }, [
				E('div', { 'class': 'op-card' }, [
					E('div', { 'class': 'op-card-header' }, [_('Auto-added IPs')]),
					E('div', { 'class': 'op-card-body', 'style': 'padding: 0; overflow: hidden;' }, [
						E('table', { 'class': 'table cbi-section-table' }, [
							renderStatRow(_('Auto-added to Allowlist'), sum.autoadd_allow, 0),
							renderStatRow(_('Auto-added to Blocklist'), sum.autoadd_block, 1),
							renderStatRow(_('Auto-Ban Duration'), expiryVal, 2, true, true)
						])
					])
				])
			])
		]),

		/* Blocked Packets */
		E('div', { 'class': 'secbox-panel' }, [
			E('div', { 'class': 'op-card' }, [
				E('div', { 'class': 'op-card-head-row' }, [
					E('div', { 'class': 'op-card-header' }, [_('Blocked Packets')]),
					E('span', { 'class': 'secbox-muted', 'style': 'font-size: 12px;' }, [_('Total suspicious packets stopped since protection started')])
				]),
				E('div', { 'class': 'op-card-body', 'style': 'padding: 0; overflow: hidden;' }, [
					E('table', { 'class': 'table cbi-section-table', 'style': 'table-layout: fixed; width: 100%;' }, [
						E('thead', {}, [
							E('tr', { 'class': 'tr cbi-section-table-titles' }, [
								E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 24%; text-align: left !important;' }, [_('Defense Type')]),
								E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 14%; text-align: left !important;' }, [_('Blocked Count')]),
								E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 62%; text-align: left !important;' }, [_('Protection & Purpose')])
							])
						]),
						E('tbody', {}, blockMetrics.map(function (m, idx) {
							return E('tr', { 'class': 'tr cbi-section-table-row cbi-rowstyle-' + ((idx % 2) ? 2 : 1) }, [
								E('td', { 'class': 'td cbi-section-table-cell', 'style': 'font-weight: 600;' }, [m[0]]),
								E('td', { 'class': 'td cbi-section-table-cell secbox-mono' }, [fmtCount(m[1])]),
								E('td', { 'class': 'td cbi-section-table-cell secbox-muted' }, [m[2]])
							]);
						}))
					])
				])
			])
		]),

		/* Top & Worst Sets stacked vertically */
		renderTopPanel(_('Top Sets (Most Hits)'), _('Most frequently triggered rule lists'), hits.hits, _('No traffic has matched any rule list yet.')),
		renderTopPanel(_('Worst Sets (Least Hits)'), _('Rarely hit lists occupying extra memory'), hits.worst, _('No rule lists available yet.')),

		/* Set Details */
		E('div', { 'class': 'secbox-panel' }, [
			E('div', { 'class': 'op-card' }, [
				E('div', { 'class': 'op-card-head-row' }, [
					E('div', { 'class': 'op-card-header' }, [_('Set details')]),
					E('span', { 'class': 'secbox-muted', 'style': 'font-size: 12px;' }, [_('Tracks inbound and outbound hits per list (enable Hit Counters in Settings for per-IP stats)')])
				]),
				E('div', { 'class': 'op-card-body', 'style': 'padding: 0; overflow-x: auto;' }, [
					tblSets
				])
			])
		])
	];
}

return view.extend({
	load: function () {
		return Promise.all([
			L.resolveDefault(callSecboxReport(), {}),
			uci.load('secbox').catch(() => 0)
		]);
	},

	render: function (report) {
		const expiryVal = uci.get('secbox', 'global', 'ban_nftexpiry') || '-';
		const banner = secboxCommon.createPageBanner('margin: 10px 0 0 0;');

		function updateReportBanner(data) {
			const enabled = uci.get('secbox', 'global', 'ban_enabled') === '1';
			const nftCountOn = uci.get('secbox', 'global', 'ban_nftcount') === '1';
			const setsCnt = data && typeof data.sum_sets === 'number' ? data.sum_sets : 0;
			const elemCnt = data && typeof data.sum_cntelements === 'number' ? data.sum_cntelements : 0;
			if (!enabled) {
				banner.setDefault('muted', _('Service is stopped: start SecBox protection to collect live hit counts and blocked packet statistics.'));
			} else if (setsCnt === 0) {
				banner.setDefault('loading', _('Loading firewall statistics... (auto-refreshes every 5s).'));
			} else if (!nftCountOn) {
				banner.setDefault('warn', _('Hit Counters are disabled in Basic Protection — enable "Enable Hit Counters" to record per-list and per-IP hits.'));
			} else {
				banner.setDefault('ok', _('Hit statistics active: monitoring %d rule list(s) with %s total entries (auto-refreshes every 5s).').format(setsCnt, fmtCount(elemCnt)));
			}
		}

		updateReportBanner(report && report[0]);
		const bodyContainer = E('div', { 'id': 'secbox-report-body' }, buildReportPanels(report && report[0], expiryVal));

		const style = E('style', { 'type': 'text/css' }, [
			'#ban-report-grid .op-grid-2 { display: grid; gap: 16px; grid-template-columns: repeat(2, 1fr); margin-bottom: 16px; align-items: stretch; }' +
			'#ban-report-grid .op-grid-2 > .secbox-panel { margin-bottom: 0; display: flex; flex-direction: column; }' +
			'#ban-report-grid .op-grid-2 > .secbox-panel > .op-card { flex: 1; display: flex; flex-direction: column; }' +
			'#ban-report-grid .op-grid-2 > .secbox-panel > .op-card > .op-card-body { flex: 1; }' +
			'@media (max-width: 960px) { #ban-report-grid .op-grid-2 { grid-template-columns: 1fr; } }' +
			'#ban-report-grid table.table .td { white-space: normal !important; word-break: break-word; text-align: left !important; }'
		]);

		let inFlight = false;
		this._pollFn = function () {
			if (inFlight) return Promise.resolve();
			inFlight = true;
			return L.resolveDefault(callSecboxReport(), null).then(function (data) {
				if (data) {
					dom.content(bodyContainer, buildReportPanels(data, uci.get('secbox', 'global', 'ban_nftexpiry') || '-'));
					updateReportBanner(data);
				} else {
					banner.setDefault('warn', _('Request timed out or failed, retrying...'));
				}
			}).finally(function () {
				inFlight = false;
			});
		};
		poll.add(this._pollFn, 5);

		return E('div', { 'class': 'cbi-map secbox-view secbox-view-split', 'id': 'ban-report-grid' }, [
			style,
			E('div', { 'class': 'secbox-panel' }, [
				E('h2', { 'name': 'content', 'style': 'margin-top: 0; margin-bottom: 6px;' }, [_('SecBox Set Reporting')]),
				E('div', { 'class': 'cbi-map-descr', 'style': 'margin-bottom: 0;' }, [
					_('View active rule counts and blocked traffic statistics in real time.')
				]),
				banner.el
			]),
			bodyContainer
		]);
	},

	unload: function () {
		if (this._pollFn) {
			poll.remove(this._pollFn);
			this._pollFn = null;
		}
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
