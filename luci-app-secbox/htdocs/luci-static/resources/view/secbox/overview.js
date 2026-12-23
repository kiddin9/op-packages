'use strict';
'require dom';
'require view';
'require poll';
'require rpc';
'require ui';
'require uci';

const callSecboxStatus = rpc.declare({ object: 'luci.secbox', method: 'status', expect: {} });
const callSecboxStart = rpc.declare({ object: 'luci.secbox', method: 'start', expect: {} });
const callSecboxStop = rpc.declare({ object: 'luci.secbox', method: 'stop', params: ['disable'], expect: {} });
const callSecboxReload = rpc.declare({ object: 'luci.secbox', method: 'reload_local', expect: {} });

if (!document.getElementById('secbox-theme-css')) {
	document.head.appendChild(E('link', {
		'id': 'secbox-theme-css',
		'rel': 'stylesheet',
		'type': 'text/css',
		'href': L.resource('view/secbox/custom.css') + '?v=26123'
	}));
}

function showInlineNotice(type, message) {
	const slot = document.getElementById('secbox-notice-slot');
	if (!slot) return;
	const cls = (type === 'ok' ? 'secbox-note secbox-note-ok'
		: type === 'warn' ? 'secbox-note secbox-note-warn'
		: type === 'err' ? 'secbox-note secbox-note-err'
		: 'secbox-note');
	dom.content(slot, [
		E('div', { 'class': cls, 'style': 'margin: 8px 0 0 0;' }, [
			E('span', {}, [message]),
			E('button', {
				'type': 'button',
				'class': 'secbox-note-close',
				'aria-label': _('Close'),
				'click': function () {
					dom.content(slot, []);
				}
			}, ['\u00d7'])
		])
	]);
}

function handleToggleService(enable, onDone) {
	const title = enable ? _('Enabling and starting SecBox service...') : _('Stopping and disabling SecBox service...');
	ui.showIndicator('secbox-action', title);
	return (enable ? callSecboxStart() : callSecboxStop(true)).then(function (res) {
		uci.unload('secbox');
		return uci.load('secbox').catch(function () { return 0; }).then(function () {
			return res;
		});
	}).then(function () {
		ui.hideIndicator('secbox-action');
		const slot = document.getElementById('secbox-notice-slot');
		if (slot) dom.content(slot, []);
		if (typeof onDone === 'function') {
			return onDone();
		}
	}).catch(function (e) {
		ui.hideIndicator('secbox-action');
		showInlineNotice('err', _('Failed to update service status: %s').format(e.message));
	});
}

/*
	runtime string helpers
*/
function parsePairs(text) {
	const pairs = [];
	(text || '').split(', ').forEach(function (item) {
		const idx = item.indexOf(': ');
		if (idx > 0) {
			pairs.push([item.substring(0, idx), item.substring(idx + 2)]);
		} else if (item.trim()) {
			pairs.push([null, item.trim()]);
		}
	});
	return pairs;
}

function pickValue(pairs, key) {
	for (let i = 0; i < pairs.length; i++) {
		if (pairs[i][0] === key) {
			return pairs[i][1];
		}
	}
	return '-';
}

function expandPairs(pairs) {
	const result = [];
	pairs.forEach(function (pair) {
		if (!pair[0]) {
			result.push(pair);
			return;
		}
		const group = pair[0].match(/^(.*?)\s*\(([^()]*\/[^()]*)\)$/);
		if (group) {
			const names = group[2].split('/');
			const values = pair[1].split('/');
			if (names.length === values.length) {
				for (let i = 0; i < names.length; i++) {
					result.push([group[1] + ' ' + names[i], values[i]]);
				}
				return;
			}
		}
		result.push(pair);
	});
	return result;
}

function flagChips(text) {
	const pairs = expandPairs(parsePairs(text)).filter(p => p[0]);
	if (!pairs.length) {
		return [E('span', { 'class': 'secbox-muted' }, [_('No runtime flags')])];
	}
	return [E('div', { 'style': 'display: flex; flex-wrap: wrap; gap: 6px; align-items: center;' }, pairs.map(function (flag) {
		const on = flag[1] === '\u2714';
		return E('span', {
			'class': on ? 'secbox-pill secbox-pill-ok' : 'secbox-pill secbox-pill-muted',
			'style': 'margin: 0;'
		}, [
			(on ? '\u2714 ' : '\u2718 ') + flag[0]
		]);
	}))];
}

function feedChips(feeds) {
	const chips = (Array.isArray(feeds) ? feeds : []).filter(f => f && f !== '-');
	if (!chips.length) {
		return [E('span', { 'class': 'secbox-muted' }, [_('No active feeds')])];
	}
	return [E('div', { 'style': 'display: flex; flex-wrap: wrap; gap: 6px; align-items: center;' }, chips.map(function (feed) {
		return E('span', {
			'class': 'secbox-pill secbox-pill-info',
			'style': 'margin: 0;'
		}, [feed]);
	}))];
}

function sysPairs(text) {
	let plain = 0;
	return parsePairs(text).filter(function (pair) {
		return pair[0] || ++plain === 1;
	});
}

function splitCount(text) {
	const value = text || '';
	const idx = value.indexOf(' (');
	if (idx < 0) {
		return { 'count': value || '-', 'detail': '-' };
	}
	return {
		'count': value.substring(0, idx) || '-',
		'detail': value.substring(idx + 2).replace(/\)$/, '') || '-'
	};
}

function splitUplinks(list) {
	const v4 = [], v6 = [];
	(Array.isArray(list) ? list : []).forEach(function (addr) {
		if (addr) {
			(addr.indexOf(':') >= 0 ? v6 : v4).push(addr);
		}
	});
	return {
		'v4': v4.length ? v4.join(', ') : '-',
		'v6': v6.length ? v6.join(', ') : '-'
	};
}

const keyMap = {
	'ver': _('NFT Version'),
	'table': _('Table'),
	'priority': _('Priority'),
	'policy': _('Policy'),
	'loglevel': _('NFT Log Level'),
	'expiry': _('Set Expiry'),
	'proto 4': _('IPv4 Protocol'),
	'proto 6': _('IPv6 Protocol'),
	'limit icmp': _('ICMP Limit'),
	'limit syn': _('SYN Limit'),
	'limit udp': _('UDP Limit'),
	'loglimit rate': _('Log Rate Limit'),
	'loglimit burst': _('Log Burst Limit'),
	'cores': _('CPU Cores'),
	'log': _('Log Service'),
	'fetch': _('Download Tool'),
	'wan-dev': _('WAN Device'),
	'wan-if': _('WAN Interface'),
	'vlan-allow': _('Allowed VLAN'),
	'vlan-block': _('Blocked VLAN'),
	'uplink IPv4': _('Uplink IPv4'),
	'uplink IPv6': _('Uplink IPv6')
};

const stateMap = {
	'active': _('Running (active)'),
	'processing': _('Processing...'),
	'waiting_wan': _('Waiting for WAN'),
	'disabled': _('Disabled'),
	'error': _('Not Ready'),
	'stopped': _('Stopped'),
	'not running': _('Not Running')
};

return view.extend({
	load: function () {
		return Promise.all([
			uci.load('secbox').catch(() => 0),
			L.resolveDefault(callSecboxStatus(), null)
		]);
	},

	render: function (loadResult) {
		const isEnabled = (uci.get('secbox', 'global', 'ban_enabled') === '1');
		let currentRunning = false;

		let viewNode = null;

		const setNodes = (id, nodes) => {
			const el = viewNode ? viewNode.querySelector('#' + id) : document.getElementById(id);
			if (el) dom.content(el, nodes);
		};

		const setText = (id, value, fallback) => {
			const el = viewNode ? viewNode.querySelector('#' + id) : document.getElementById(id);
			if (el) el.textContent = (value !== undefined && value !== null && value !== '') ? value : (fallback !== undefined ? fallback : '-');
		};

		const join = list => {
			const items = (Array.isArray(list) ? list : []).filter(v => v && v !== '-');
			return items.length ? items.join(', ') : '-';
		};

		const emptyTableRow = msg => [
			E('tr', { 'class': 'tr cbi-section-table-row cbi-rowstyle-1' }, [
				E('td', { 'colspan': 2, 'class': 'td cbi-section-table-cell', 'style': 'text-align: left !important; color: #64748b;' }, [msg])
			])
		];

		const applyRuntime = function (info) {
			const toggleBtn = viewNode ? viewNode.querySelector('#btn-toggle-service') : document.getElementById('btn-toggle-service');
			const dotEl = viewNode ? viewNode.querySelector('#status-dot') : document.getElementById('status-dot');
			const statusCard = viewNode ? viewNode.querySelector('#secbox-status-card') : document.getElementById('secbox-status-card');
			const titleBadge = viewNode ? viewNode.querySelector('#secbox-service-badge') : document.getElementById('secbox-service-badge');

			const isEnabled = (uci.get('secbox', 'global', 'ban_enabled') === '1');
			const rawState = info?.status || (isEnabled ? 'waiting_wan' : 'disabled');
			const isRunning = (rawState === 'active' || rawState === 'processing');

			const wanDevStr = join(info?.wan_devices);
			const wanIfStr = join(info?.wan_interfaces);
			const uplinks = splitUplinks(info?.active_uplink);
			const noWanUplink = (wanDevStr === '-' && wanIfStr === '-' && uplinks.v4 === '-' && uplinks.v6 === '-');
			const waitingForWan = (rawState === 'waiting_wan') || (isEnabled && !isRunning && noWanUplink && (!info || rawState === 'error' || rawState === 'not running' || rawState === 'stopped'));
			const isDisabledError = !isEnabled && !isRunning && rawState === 'error';
			currentRunning = isRunning || waitingForWan;

			const statusLabel = waitingForWan
				? _('Waiting for WAN')
				: (isDisabledError ? _('Disabled') : (stateMap[rawState] || rawState));
			setText('state_text', statusLabel);

			if (titleBadge) {
				const badgeCls = rawState === 'active' ? 'secbox-pill secbox-pill-ok'
					: rawState === 'processing' ? 'secbox-pill secbox-pill-info'
					: waitingForWan ? 'secbox-pill secbox-pill-warn'
					: (rawState === 'error' && !isDisabledError) ? 'secbox-pill secbox-pill-err'
					: 'secbox-pill secbox-pill-muted';
				const dotCls = rawState === 'active' ? 'secbox-dot secbox-dot-ok'
					: rawState === 'processing' ? 'secbox-dot secbox-dot-info'
					: waitingForWan ? 'secbox-dot secbox-dot-warn'
					: (rawState === 'error' && !isDisabledError) ? 'secbox-dot secbox-dot-err'
					: 'secbox-dot secbox-dot-muted';
				titleBadge.className = badgeCls;
				titleBadge.style.margin = '0';
				dom.content(titleBadge, [
					E('span', { 'class': dotCls }),
					statusLabel
				]);
			}

			const frontVer = (info?.frontend_ver && info.frontend_ver !== '-') ? info.frontend_ver : '26.12';
			setText('versions', `v${frontVer}`);
			const isAllowOnly = (uci.get('secbox', 'global', 'ban_allowlistonly') === '1') || ((info?.run_flags || '').indexOf('allowed only: ✔') >= 0);
			setText('card_mode_sub', isAllowOnly ? _('Allowlist-Only Mode') : _('Standard Block Mode'));

			if (dotEl) {
				if (rawState === 'active') {
					dotEl.className = 'secbox-dot secbox-dot-ok';
					if (statusCard) statusCard.className = 'secbox-summary-card secbox-card-ok';
				} else if (rawState === 'processing') {
					dotEl.className = 'secbox-dot secbox-dot-info';
					if (statusCard) statusCard.className = 'secbox-summary-card secbox-card-info';
				} else if (waitingForWan) {
					dotEl.className = 'secbox-dot secbox-dot-warn';
					if (statusCard) statusCard.className = 'secbox-summary-card secbox-card-warn';
				} else if (rawState === 'error' && !isDisabledError) {
					dotEl.className = 'secbox-dot secbox-dot-err';
					if (statusCard) statusCard.className = 'secbox-summary-card secbox-card-err';
				} else {
					dotEl.className = 'secbox-dot secbox-dot-muted';
					if (statusCard) statusCard.className = 'secbox-summary-card secbox-card-muted';
				}
			}

			if (toggleBtn) {
				if (isRunning) {
					toggleBtn.textContent = _('Stop Service');
					toggleBtn.className = 'btn cbi-button cbi-button-negative';
				} else if (waitingForWan) {
					toggleBtn.textContent = _('Disable Service');
					toggleBtn.className = 'btn cbi-button cbi-button-negative';
				} else {
					toggleBtn.textContent = _('Start Service');
					toggleBtn.className = 'btn cbi-button cbi-button-positive';
				}
			}

			const runPairs = parsePairs(info?.last_run);
			const allowCnt = (info && typeof info.allow_count === 'number') ? info.allow_count : 0;
			const blockCnt = (info && typeof info.block_count === 'number') ? info.block_count : 0;
			const allowDom = (info && typeof info.allow_domains === 'number') ? info.allow_domains : 0;
			const blockDom = (info && typeof info.block_domains === 'number') ? info.block_domains : 0;
			const allowActive = (info && typeof info.allow_active === 'number') ? info.allow_active : 0;
			const blockActive = (info && typeof info.block_active === 'number') ? info.block_active : 0;

			setText('allow_count', String(allowCnt));
			const allowSubParts = [];
			if (allowDom > 0) allowSubParts.push(_('%d dynamic').format(allowDom));
			allowSubParts.push(rawState === 'active' ? _('%d active in firewall').format(allowActive) : _('Not loaded'));
			setText('allow_sub', allowSubParts.join(' · '));

			setText('block_count', String(blockCnt));
			const blockSubParts = [];
			if (blockDom > 0) blockSubParts.push(_('%d dynamic').format(blockDom));
			blockSubParts.push(rawState === 'active' ? _('%d active in firewall').format(blockActive) : _('Not loaded'));
			setText('block_sub', blockSubParts.join(' · '));

			const blockedPkts = (info && typeof info.blocked_packets === 'number') ? info.blocked_packets : 0;
			const autoBlocked = (info && typeof info.auto_blocked_count === 'number') ? info.auto_blocked_count : 0;
			setText('blocked_hits', String(blockedPkts));
			if (rawState === 'active') {
				setText('blocked_sub', _('%d auto-banned in RAM').format(autoBlocked));
			} else {
				setText('blocked_sub', _('Waiting for service start'));
			}

			const lanStr = join(info?.lan_addrs);
			const wanCombined = (wanIfStr !== '-' && wanDevStr !== '-')
				? `${wanIfStr} (${wanDevStr})`
				: (wanIfStr !== '-' ? wanIfStr : wanDevStr);

			// Update persistent status health banner
			const healthEl = viewNode ? viewNode.querySelector('#secbox-health-banner') : document.getElementById('secbox-health-banner');
			if (healthEl) {
				let hCls = 'secbox-note secbox-note-muted secbox-health-banner';
				let dCls = 'secbox-dot secbox-dot-muted';
				let hMsg = _('SecBox protection is stopped. Click "Start Service" above to enable live firewall protection.');

				if (!info) {
					hCls = 'secbox-note secbox-note-err secbox-health-banner';
					dCls = 'secbox-dot secbox-dot-err';
					hMsg = _('SecBox daemon is unreachable. Please check system service status or view Processing Logs.');
				} else if ((rawState === 'error' && !isDisabledError) || info.last_error) {
					hCls = 'secbox-note secbox-note-err secbox-health-banner';
					dCls = 'secbox-dot secbox-dot-err';
					hMsg = (info.last_error === 'failed to initialize inet secbox nftables table')
						? _('Error: failed to initialize nftables firewall rules. Please check configuration and Processing Logs.')
						: _('Error: %s (see Processing Logs for details).').format(info.last_error || rawState);
				} else if (waitingForWan) {
					hCls = 'secbox-note secbox-note-warn secbox-health-banner';
					dCls = 'secbox-dot secbox-dot-warn';
					hMsg = _('Warning: waiting for an active WAN interface connection. Rules will activate automatically once online.');
				} else if (rawState === 'processing' || info.fetch_running) {
					hCls = 'secbox-note secbox-note-warn secbox-health-banner';
					dCls = 'secbox-dot secbox-dot-warn';
					hMsg = _('Updating threat feeds and firewall rules in background, please wait...');
				} else if (info.last_warning) {
					hCls = 'secbox-note secbox-note-warn secbox-health-banner';
					dCls = 'secbox-dot secbox-dot-warn';
					hMsg = _('Warning: %s').format(info.last_warning);
				} else if (rawState === 'active') {
					const v4On = uci.get('secbox', 'global', 'ban_protov4') === '1';
					const v6On = uci.get('secbox', 'global', 'ban_protov6') === '1';
					if (noWanUplink) {
						hCls = 'secbox-note secbox-note-warn secbox-health-banner';
						dCls = 'secbox-dot secbox-dot-warn';
						hMsg = _('Warning: protection is active, but no WAN uplink IP was detected yet.');
					} else if (!v4On && !v6On && uci.get('secbox', 'global', 'ban_autodetect') !== '1') {
						hCls = 'secbox-note secbox-note-warn secbox-health-banner';
						dCls = 'secbox-dot secbox-dot-warn';
						hMsg = _('Warning: both IPv4 and IPv6 protection are unchecked in Settings.');
					} else if (isAllowOnly && allowActive === 0) {
						hCls = 'secbox-note secbox-note-warn secbox-health-banner';
						dCls = 'secbox-dot secbox-dot-warn';
						hMsg = _('Warning: Allowlist-Only mode is enabled with 0 active allowlist rules.');
					} else {
						hCls = 'secbox-note secbox-note-ok secbox-health-banner';
						dCls = 'secbox-dot secbox-dot-ok';
						hMsg = _('SecBox firewall is running normally (%s) — protecting %s with no issues detected.')
							.format(isAllowOnly ? _('Allowlist-Only Mode') : _('Standard Block Mode'), wanCombined !== '-' ? wanCombined : _('WAN'));
					}
				}
				healthEl.className = hCls;
				dom.content(healthEl, [
					E('span', { 'class': dCls }),
					E('span', {}, [hMsg])
				]);
			}

			setNodes('wan_if', wanCombined !== '-' ? [E('span', { 'class': 'secbox-mono' }, [wanCombined])] : [E('span', { 'class': 'secbox-muted' }, [_('Not detected')])]);
			setNodes('uplink4', uplinks.v4 !== '-' ? [E('span', { 'class': 'secbox-mono' }, [uplinks.v4])] : [E('span', { 'class': 'secbox-muted' }, [_('No IPv4 uplink')])]);
			setNodes('uplink6', uplinks.v6 !== '-' ? [E('span', { 'class': 'secbox-mono' }, [uplinks.v6])] : [E('span', { 'class': 'secbox-muted' }, [_('No IPv6 uplink')])]);
			setNodes('lan_addr', lanStr !== '-' ? [E('span', { 'class': 'secbox-mono' }, [lanStr])] : [E('span', { 'class': 'secbox-muted' }, [_('Not detected')])]);

			// Render organized NFT Engine table with clear values and concise technical explanations
			const nftPairs = expandPairs(parsePairs(info?.nft_info));
			const nftMap = {};
			nftPairs.forEach(p => { if (p[0]) nftMap[p[0].trim()] = (p[1] || '').trim(); });
			const policyVal = nftMap.policy || 'memory';
			const prioVal = nftMap.priority || '-100';
			const expiryVal = (nftMap.expiry && nftMap.expiry !== '-') ? nftMap.expiry : _('Disabled');
			const floodVal = `ICMP ${nftMap['limit icmp'] || nftMap.icmp || '0'} / SYN ${nftMap['limit syn'] || nftMap.syn || '0'} / UDP ${nftMap['limit udp'] || nftMap.udp || '0'} pps`;
			const logVal = `${nftMap.loglevel || 'warn'} · ${nftMap['loglimit rate'] || nftMap.rate || '0'}/s (burst ${nftMap['loglimit burst'] || nftMap.burst || '0'})`;

			const nftRows = [
				[
					_('Set Optimization'),
					E('span', { 'class': 'secbox-pill secbox-pill-info secbox-mono' }, [policyVal]),
					_('memory saves RAM for large sets; performance prioritizes lookup speed.')
				],
				[
					_('Hook Priority'),
					E('span', { 'class': 'secbox-pill secbox-pill-muted secbox-mono' }, [prioVal]),
					_('Lower runs first; filters before fw4 to save conntrack overhead.')
				],
				[
					_('Auto-Ban TTL'),
					E('span', { 'class': (nftMap.expiry && nftMap.expiry !== '-') ? 'secbox-pill secbox-pill-ok secbox-mono' : 'secbox-pill secbox-pill-muted' }, [expiryVal]),
					_('In-memory TTL for auto-banned IPs; expires cleanly without flash wear.')
				],
				[
					_('WAN Flood Guard'),
					E('span', { 'class': 'secbox-mono' }, [floodVal]),
					_('WAN inbound packet-rate caps per second (0 disables).')
				],
				[
					_('Kernel Log Limit'),
					E('span', { 'class': 'secbox-mono' }, [logVal]),
					_('Syslog level and rate cap to prevent log buffer flooding.')
				]
			];
			setNodes('nft_tbody', nftRows.map((row, idx) => E('tr', { 'class': 'tr cbi-section-table-row cbi-rowstyle-' + ((idx % 2) ? 2 : 1) }, [
				E('td', { 'class': 'td cbi-section-table-cell', 'style': 'font-weight: 600; white-space: nowrap;' }, [row[0]]),
				E('td', { 'class': 'td cbi-section-table-cell', 'style': 'white-space: nowrap;' }, [row[1]]),
				E('td', { 'class': 'td cbi-section-table-cell secbox-muted', 'style': 'white-space: normal; line-height: 1.45;' }, [row[2]])
			])));

			// System Info (Left Card: Model, CPU Usage, Memory Usage, secboxd CPU/Memory)
			const m = info?.metrics || null;
			const serviceActive = (isRunning || waitingForWan);
			const serviceNode = m
				? (serviceActive
					? E('span', { 'class': 'secbox-pill secbox-pill-info secbox-mono' }, [`CPU ${m.proc_cpu_pct}% · ${_('RAM')} ${m.proc_mem_mb} MB`])
					: E('span', { 'class': 'secbox-pill secbox-pill-muted' }, [_('Not Started')]))
				: E('span', { 'class': 'secbox-muted' }, ['-']);
			const sysOrdered = m ? [
				[_('Device Model'), E('strong', {}, [m.model || '-'])],
				[_('CPU Usage'), E('span', { 'class': 'secbox-mono' }, [`${m.cpu_pct}% (${m.cores} ${_('Cores')})`])],
				[_('Memory Usage'), E('span', { 'class': 'secbox-mono' }, [`${m.mem_pct}% (${m.mem_used_mb} / ${m.mem_total_mb} MB)`])],
				[_('SecBox Service'), serviceNode]
			] : [
				[_('Device Model'), E('span', { 'class': 'secbox-muted' }, [_('Not detected')])],
				[_('CPU Usage'), E('span', { 'class': 'secbox-muted' }, ['-'])],
				[_('Memory Usage'), E('span', { 'class': 'secbox-muted' }, ['-'])],
				[_('SecBox Service'), E('span', { 'class': 'secbox-muted' }, ['-'])]
			];
			const sysNodes = sysOrdered.map((row, idx) => E('tr', { 'class': 'tr cbi-section-table-row cbi-rowstyle-' + ((idx % 2) ? 2 : 1) }, [
				E('td', { 'class': 'td cbi-section-table-cell op-col-key' }, [row[0]]),
				E('td', { 'class': 'td cbi-section-table-cell op-col-val' }, [row[1]])
			]));
			setNodes('sys_tbody', sysNodes);

			setNodes('feeds_container', feedChips(info?.active_feeds));
		};

		/*
			poll runtime information
		*/
		this._pollFn = function () {
			return L.resolveDefault(callSecboxStatus(), null).then(function (info) {
				applyRuntime(info);
			});
		};
		poll.add(this._pollFn, 3);

		const style = E('style', { 'type': 'text/css' }, [
			'#ban-op-grid .op-grid-2 { display: grid; gap: 16px; grid-template-columns: repeat(2, minmax(0, 1fr)); margin-bottom: 16px; align-items: stretch; }' +
			'#ban-op-grid .op-grid-2 > .secbox-panel { margin-bottom: 0; display: flex; flex-direction: column; }' +
			'@media (max-width: 900px) { #ban-op-grid .op-grid-2 { grid-template-columns: 1fr; } }' +
			'#ban-op-grid .op-grid-1 { margin-bottom: 14px; width: 100%; }' +
			'#ban-op-grid .op-card { display: flex; flex-direction: column; height: 100%; box-sizing: border-box; }' +
			'#ban-op-grid .op-card-body { flex: 1; display: flex; flex-direction: column; justify-content: center; }' +
			'#ban-op-grid .op-card-body-table { padding: 0 !important; justify-content: flex-start; }' +
			'#ban-op-grid table.table { table-layout: fixed; width: 100%; }' +
			'#ban-op-grid table.table td { text-align: left !important; box-sizing: border-box; }' +
			'#ban-op-grid .op-col-key { width: 24% !important; max-width: 24% !important; min-width: 24% !important; font-weight: 600; text-align: left !important; white-space: nowrap; }' +
			'#ban-op-grid .op-col-val { width: 76% !important; text-align: left !important; word-break: break-word; white-space: nowrap !important; }' +
			'#ban-op-grid .op-col-val .secbox-mono { white-space: nowrap !important; font-size: 12px; }' +
			'#ban-op-grid .op-full-key { width: 16% !important; max-width: 16% !important; min-width: 16% !important; font-weight: 600; text-align: left !important; word-break: break-word; }' +
			'#ban-op-grid .op-full-val { width: 84% !important; text-align: left !important; word-break: break-word; }' +
			'@media (max-width: 768px) { #ban-op-grid .op-full-key { width: 28% !important; min-width: 28% !important; } #ban-op-grid .op-full-val { width: 72% !important; } }'
		]);

		function ifRow(label, id, idx) {
			return E('tr', { 'class': 'tr cbi-section-table-row cbi-rowstyle-' + ((idx % 2) ? 2 : 1) }, [
				E('td', { 'class': 'td cbi-section-table-cell op-col-key' }, [label]),
				E('td', { 'class': 'td cbi-section-table-cell op-col-val', 'id': id }, ['-'])
			]);
		}

		viewNode = E('div', { 'class': 'cbi-map secbox-view secbox-view-split', 'id': 'ban-op-grid' }, [
			style,

			/* Panel 1: Header Bar + 4-Column Summary Grid + Notice (Spec Section 4.1 & 4.2) */
			E('div', { 'class': 'secbox-panel', 'id': 'secbox_status_panel' }, [
				E('h2', { 'name': 'content' }, [
					_('SecBox Overview'),
					E('span', { 'id': 'secbox-service-badge', 'class': 'secbox-pill secbox-pill-muted', 'style': 'margin: 0;' }, ['-'])
				]),
				E('div', { 'class': 'cbi-map-descr' }, [
					_('Real-time runtime status, active sets and blocking statistics for the SecBox service.')
				]),

				E('div', { 'class': 'secbox-header-bar' }, [
					E('div', { 'style': 'display: flex; align-items: center; gap: 8px;' }, [
						E('h3', { 'style': 'margin: 0; font-size: 14px; font-weight: 600;' }, [_('Status')]),
						E('span', { 'id': 'versions', 'class': 'secbox-pill secbox-pill-muted secbox-mono' }, ['v26.12'])
					]),
					E('div', { 'class': 'secbox-toolbar' }, [
						E('button', {
							'id': 'btn-toggle-service',
							'class': isEnabled ? 'btn cbi-button cbi-button-negative' : 'btn cbi-button cbi-button-positive',
							'click': ui.createHandlerFn(this, function () {
								return handleToggleService(!currentRunning, this._pollFn);
							})
						}, [isEnabled ? _('Stop Service') : _('Start Service')]),
						E('button', {
							'type': 'button',
							'class': 'btn cbi-button cbi-button-neutral',
							'click': ui.createHandlerFn(this, function () {
								ui.showIndicator('secbox-action', _('Reloading local rules...'));
								return callSecboxReload()
									.then(L.bind(function () {
										ui.hideIndicator('secbox-action');
										showInlineNotice('ok', _('SecBox rules reloaded.'));
										return this._pollFn ? this._pollFn() : null;
									}, this))
									.catch(function (e) {
										ui.hideIndicator('secbox-action');
										showInlineNotice('err', _('Failed to reload rules: %s').format(e.message));
									});
							})
						}, [_('Reload Rules')])
					])
				]),

				E('div', { 'class': 'secbox-summary-grid' }, [
					/* Card 1: Protection Status */
					E('div', { 'class': 'secbox-summary-card secbox-card-muted', 'id': 'secbox-status-card' }, [
						E('div', { 'class': 'secbox-card-head' }, [
							E('span', { 'class': 'secbox-card-title' }, [_('Status')]),
							E('span', { 'id': 'status-dot', 'class': 'secbox-dot secbox-dot-muted' })
						]),
						E('div', {}, [
							E('div', { 'class': 'secbox-card-main', 'id': 'state_text' }, ['-']),
							E('div', { 'class': 'secbox-card-sub', 'id': 'card_mode_sub' }, ['-'])
						])
					]),

					/* Card 2: Allowlist Entries */
					E('div', { 'class': 'secbox-summary-card secbox-card-info' }, [
						E('div', { 'class': 'secbox-card-head' }, [
							E('span', { 'class': 'secbox-card-title' }, [_('Allowlist Entries')])
						]),
						E('div', {}, [
							E('div', { 'class': 'secbox-card-main', 'id': 'allow_count' }, ['0']),
							E('div', { 'class': 'secbox-card-sub', 'id': 'allow_sub' }, ['-'])
						])
					]),

					/* Card 3: Blocklist Entries */
					E('div', { 'class': 'secbox-summary-card' }, [
						E('div', { 'class': 'secbox-card-head' }, [
							E('span', { 'class': 'secbox-card-title' }, [_('Blocklist Entries')])
						]),
						E('div', {}, [
							E('div', { 'class': 'secbox-card-main', 'id': 'block_count' }, ['0']),
							E('div', { 'class': 'secbox-card-sub', 'id': 'block_sub' }, ['-'])
						])
					]),

					/* Card 4: Blocked Hits */
					E('div', { 'class': 'secbox-summary-card' }, [
						E('div', { 'class': 'secbox-card-head' }, [
							E('span', { 'class': 'secbox-card-title' }, [_('Blocked Hits')])
						]),
						E('div', {}, [
							E('div', { 'class': 'secbox-card-main', 'id': 'blocked_hits' }, ['0']),
							E('div', { 'class': 'secbox-card-sub', 'id': 'blocked_sub' }, ['-'])
						])
					])
				]),

				E('div', { 'id': 'secbox-health-banner', 'class': 'secbox-note secbox-note-muted secbox-health-banner' }, [
					E('span', { 'class': 'secbox-dot secbox-dot-muted' }),
					E('span', {}, [_('Checking SecBox service health...')])
				]),
				E('div', { 'id': 'secbox-notice-slot' })
			]),

			/* Panel 2 & 3: Separate outer panels for System Info (left) and Network Status (right) */
			E('div', { 'class': 'op-grid-2' }, [
				E('div', { 'class': 'secbox-panel' }, [
					E('div', { 'class': 'op-card' }, [
						E('div', { 'class': 'op-card-header' }, [_('System Info')]),
						E('div', { 'class': 'op-card-body op-card-body-table' }, [
							E('table', { 'class': 'table cbi-section-table' }, [
								E('tbody', { 'id': 'sys_tbody' }, [
									E('tr', { 'class': 'tr cbi-section-table-row cbi-rowstyle-1' }, [
										E('td', { 'class': 'td cbi-section-table-cell op-col-key' }, ['-']),
										E('td', { 'class': 'td cbi-section-table-cell op-col-val' }, ['-'])
									])
								])
							])
						])
					])
				]),

				E('div', { 'class': 'secbox-panel' }, [
					E('div', { 'class': 'op-card' }, [
						E('div', { 'class': 'op-card-header' }, [_('Network Status')]),
						E('div', { 'class': 'op-card-body op-card-body-table' }, [
							E('table', { 'class': 'table cbi-section-table' }, [
								ifRow(_('WAN Interface'), 'wan_if', 0),
								ifRow(_('Egress IPv4'), 'uplink4', 1),
								ifRow(_('Egress IPv6'), 'uplink6', 2),
								ifRow(_('LAN Address'), 'lan_addr', 3)
							])
						])
					])
				])
			]),

			/* Panel 4: NFT Firewall Engine Parameters & Explanations */
			E('div', { 'class': 'secbox-panel' }, [
				E('div', { 'class': 'op-grid-1', 'style': 'margin-bottom: 0;' }, [
					E('div', { 'class': 'op-card' }, [
						E('div', { 'class': 'op-card-header' }, [_('Firewall Engine (nftables)')]),
						E('div', { 'class': 'op-card-body op-card-body-table' }, [
							E('table', { 'class': 'table cbi-section-table' }, [
								E('thead', {}, [
									E('tr', { 'class': 'tr cbi-section-table-titles' }, [
										E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 18%;' }, [_('Parameter')]),
										E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 26%;' }, [_('Active Value')]),
										E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 56%;' }, [_('Role & Meaning')])
									])
								]),
								E('tbody', { 'id': 'nft_tbody' }, [
									E('tr', { 'class': 'tr cbi-section-table-row cbi-rowstyle-1' }, [
										E('td', { 'class': 'td cbi-section-table-cell', 'colspan': '3' }, ['-'])
									])
								])
							])
						])
					])
				])
			])
		]);

		applyRuntime(loadResult[1]);
		return viewNode;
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
