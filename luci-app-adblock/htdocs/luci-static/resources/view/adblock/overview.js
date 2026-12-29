'use strict';
'require dom';
'require view';
'require poll';
'require fs';
'require ui';
'require uci';
'require form';
'require uqr';
'require tools.widgets as widgets';
'require view.adblock.common as Common';

function resetTabSessionStorage() {
	try {
		for (let i = sessionStorage.length - 1; i >= 0; i--) {
			const k = sessionStorage.key(i);
			if (k && k !== 'mapData' && (
				k.indexOf('adblock') !== -1 ||
				k === 'luci.tab..0' ||
				k === 'luci.tab..1'
			)) {
				sessionStorage.removeItem(k);
			}
		}
	} catch (e) { }
}

function syncStatusMode(show) {
	const wrap = document.getElementById('adb-map-wrap');
	if (!show) resetTabSessionStorage();
	if (wrap) wrap.classList.toggle('adb-basic-mode', !show);
}

function markAdvanced(o, extraDep) {
	o.depends(extraDep ? Object.assign({ adb_advanced: '1' }, extraDep) : { adb_advanced: '1' });
	const origRemove = o.remove;
	if (!o._advGuarded && typeof origRemove === 'function') {
		o._advGuarded = true;
		o.remove = function (section_id) {
			if (this.section.formvalue(section_id, 'adb_advanced') !== '1')
				return;
			return origRemove.call(this, section_id);
		};
	}
	return o;
}

function formatStateLabel(state) {
	const labels = {
		'enabled': _('Running'),
		'disabled': _('Disabled'),
		'stopped': _('Disabled'),
		'paused': _('Paused'),
		'processing': _('Processing...'),
		'error': _('Error')
	};
	return labels[state] || state || '-';
}

function handleSuspendResume() {
	const status = document.getElementById('status');
	const btn = document.getElementById('btn_suspend');
	const curState = status ? (status.getAttribute('data-state') || '') : '';
	if (uci.get('adblock', 'global', 'adb_enabled') !== '1' || ['disabled', 'stopped', 'processing'].includes(curState)) {
		return Promise.resolve();
	}
	const action = (curState === 'paused') ? 'resume' : 'suspend';
	if (btn) btn.disabled = true;
	if (status) status._adbRuntime = null;
	return L.resolveDefault(fs.exec_direct('/etc/init.d/adblock', [action]), '').finally(function () {
		if (btn) btn.disabled = false;
	});
}

function handleQuickRefresh() {
	const btn = document.getElementById('btn_quick_refresh');
	const msgEl = document.getElementById('refresh_msg');
	const domEl = document.getElementById('domains');
	const status = document.getElementById('status');
	const map = document.getElementById('adb-map-wrap') || document.querySelector('.cbi-map');
	const prevDomains = domEl ? domEl.textContent.trim() : '0';

	if (btn) {
		btn.disabled = true;
		btn.textContent = _('Refresh...');
	}
	if (msgEl) msgEl.textContent = '';

	return dom.callClassMethod(map, 'save')
		.then(function () {
			return ui.changes.init();
		})
		.then(function () {
			const hasPending = ui.changes && ui.changes.changes && Object.keys(ui.changes.changes).length > 0;
			if (hasPending) {
				return ui.changes.apply(false).then(function () {
					return Common.refreshTabVisibility();
				}).then(() => true);
			}
			return false;
		})
		.then(function (appliedViaProcd) {
			if (uci.get('adblock', 'global', 'adb_enabled') !== '1') {
				if (btn) {
					btn.disabled = false;
					btn.textContent = _('Refresh Data');
				}
				Common.notify(_('Please enable the adblock service first before refreshing rules.'), 'warning');
				return;
			}

			if (status) {
				status._adbRuntime = null;
				status.setAttribute('data-state', 'processing');
				status.classList.add('spinning');
			}
			const stateEl = document.getElementById('state');
			if (stateEl) stateEl.textContent = formatStateLabel('processing');

			const triggerReload = appliedViaProcd
				? Promise.resolve()
				: fs.exec_direct('/etc/init.d/adblock', ['reload']);

			const prevLast = (document.getElementById('last')?.textContent || '').trim();
			return triggerReload.then(function () {
				let tries = 0;
				let sawProcessing = false;
				if (window._adbRefreshTimer) clearInterval(window._adbRefreshTimer);
				const timer = window._adbRefreshTimer = setInterval(function () {
					tries++;
					L.resolveDefault(fs.read_direct('/var/run/adblock/adblock.runtime.json'), null).then(function (res) {
						let info = null;
						try { info = res ? JSON.parse(res) : null; } catch (e) { }
						if (info && info.adblock_status === 'processing') sawProcessing = true;
						const curLast = info ? pickValue(parsePairs(info.last_run), 'date / time') : '-';
						const stillStarting = appliedViaProcd && !sawProcessing && curLast === prevLast && tries <= 2;
						if (!info || info.adblock_status === 'processing' || stillStarting) {
							if (tries >= 60) {
								clearInterval(timer);
								window._adbRefreshTimer = null;
								if (btn) {
									btn.disabled = false;
									btn.textContent = _('Refresh Data');
								}
							}
							return;
						}
						clearInterval(timer);
						window._adbRefreshTimer = null;
						if (btn) {
							btn.disabled = false;
							btn.textContent = _('Refresh Data');
						}
						if (msgEl) {
							const curDomains = String(info.blocked_domains || '0').trim();
							if (info.adblock_status === 'error') {
								msgEl.style.color = 'var(--adb-err)';
								msgEl.textContent = _('Refresh Error!');
							} else if (curDomains === prevDomains && curDomains !== '0' && curDomains !== '-') {
								msgEl.style.color = 'var(--adb-ok)';
								msgEl.textContent = _('No new data!');
							} else {
								msgEl.style.color = 'var(--adb-ok)';
								msgEl.textContent = _('Refresh OK!') + ' ' + _('Total Records:') + ' ' + curDomains;
							}
						}
					});
				}, 2000);
			});
		})
		.catch(function () {
			if (btn) {
				btn.disabled = false;
				btn.textContent = _('Refresh Data');
			}
			if (msgEl) {
				msgEl.style.color = 'var(--adb-err)';
				msgEl.textContent = _('Refresh Error!');
			}
		});
}

function parsePairs(text) {
	const pairs = [];
	(text || '').split(', ').forEach(function (item) {
		const idx = item.indexOf(': ');
		if (idx > 0) pairs.push([item.substring(0, idx), item.substring(idx + 2)]);
		else if (item.trim()) pairs.push([null, item.trim()]);
	});
	return pairs;
}

function pickValue(pairs, key) {
	for (let i = 0; i < pairs.length; i++) {
		if (pairs[i][0] === key) return pairs[i][1];
	}
	return '-';
}

const FLAG_LABELS = {
	'tld': 'TLD Compression',
	'cnshort': 'Short-Video Block',
	'cron': 'Scheduled Update',
	'search': 'SafeSearch',
	'report': 'DNS Report',
	'force': 'Force Local DNS',
	'shift': 'Shift DNS Blocklist',
	'flush': 'Flush DNS Cache',
	'mail': 'E-Mail Notification',
	'jail': 'Jail Mode',
	'debug': 'Debug Logging',
	'ext. DNS std': 'Unfiltered DNS',
	'ext. DNS prot': 'Filtered DNS',
	'ext. DNS remote': 'Remote DNS',
	'ext. DNS bridge': 'DNS Bridge'
};

function flagChips(text) {
	const flags = [];
	parsePairs(text).forEach(function (pair) {
		if (!pair[0]) return;
		const group = pair[0].match(/^(.*?)\s*\(([^()]*\/[^()]*)\)$/);
		if (group) {
			const names = group[2].split('/');
			const values = pair[1].split('/');
			if (names.length === values.length) {
				names.forEach((n, i) => flags.push([group[1] + ' ' + n, values[i]]));
				return;
			}
		}
		flags.push(pair);
	});
	return flags.map(function (flag) {
		const on = flag[1] === '\u2714';
		const label = FLAG_LABELS[flag[0]] ? _(FLAG_LABELS[flag[0]]) : flag[0];
		return E('span', { 'class': 'adb-chip ' + (on ? 'adb-chip-on' : 'adb-chip-off') }, [
			E('span', { 'class': 'adb-mark' }, [on ? '\u2714' : '\u2718']),
			label
		]);
	});
}

function stackNodes(pairs, mono) {
	const nodes = [];
	pairs.forEach(function (pair) {
		if (pair[0]) {
			nodes.push(E('span', { 'class': 'adb-key' }, [pair[0], ' ']));
			nodes.push(E('span', { 'class': mono ? 'adb-mono' : '' }, [pair[1]]));
		} else {
			nodes.push(E('span', { 'class': mono ? 'adb-full adb-mono' : 'adb-full' }, [pair[1]]));
		}
	});
	return nodes.length ? nodes : ['-'];
}

function shortenUrl(u) {
	const s = String(u || '').trim();
	return s.length > 68 ? (s.slice(0, 38) + '...' + s.slice(-26)) : s;
}

return view.extend({
	load: function () {
		return Promise.all([
			uci.load('adblock'),
			Common.detectTcpdump()
		]);
	},

	render: function () {
		if (!uci.sections('adblock').length) {
			Common.notify(_('No adblock config found!'), 'error');
			return;
		}

		if (!Common.isAdvancedEnabled()) {
			resetTabSessionStorage();
		}

		const feedSections = uci.sections('adblock', 'feed');
		const feedNameMap = {};
		feedSections.forEach(function (sec) {
			feedNameMap[sec['.name']] = sec.name || sec['.name'];
		});

		let m, s, o;
		m = new form.Map('adblock', _('Adblock'), _('Configuration of the adblock package to block ad/abuse domains by using DNS. For further information please check the %s.').format(`<a style="color:#37c;font-weight:bold;" href="https://github.com/openwrt/packages/blob/master/net/adblock/README.md" target="_blank" rel="noreferrer noopener">${_('online documentation')}</a>`));

		const setText = (id, value) => {
			const el = document.getElementById(id);
			if (el) el.textContent = (value === 0 || value) ? value : '-';
		};
		const setNodes = (id, nodes) => {
			const el = document.getElementById(id);
			if (el) dom.content(el, nodes);
		};

		if (!window._adbUciAppliedListener) {
			window._adbUciAppliedListener = true;
			document.addEventListener('uci-applied', function () {
				Common.refreshTabVisibility().then(function () {
					syncStatusMode(Common.isAdvancedEnabled());
					const status = document.getElementById('status');
					if (status) status._adbRuntime = null;
					if (uci.get('adblock', 'global', 'adb_enabled') !== '1') {
						if (status) {
							status.classList.remove('spinning');
							status.setAttribute('data-state', 'disabled');
						}
						setText('state', formatStateLabel('disabled'));
						setText('domains', '0');
					}
				}).catch(function () { });
			});
		}

		let parseErrCount = 0;
		const pollFn = function () {
			return L.resolveDefault(fs.read_direct('/var/run/adblock/adblock.runtime.json'), null).then(function (res) {
				const status = document.getElementById('status');
				if (!res || !res.trim()) {
					if (status && status._adbRuntime !== '__empty__') {
						const cfgEnabled = uci.get('adblock', 'global', 'adb_enabled') === '1';
						status.classList.remove('spinning');
						status.setAttribute('data-state', cfgEnabled ? '' : 'disabled');
						setText('state', cfgEnabled ? '-' : formatStateLabel('disabled'));
						if (!cfgEnabled) setText('domains', '0');
						status._adbRuntime = '__empty__';
					}
					return;
				}
				if (status && status._adbRuntime === res) return;

				let info = null;
				try {
					info = JSON.parse(res);
					parseErrCount = 0;
					if (!poll.active()) poll.start();
				} catch (e) {
					if (++parseErrCount >= 5) {
						Common.notify(_('Unable to parse the adblock runtime information!'), 'error');
						poll.stop();
					}
					if (status) {
						status.setAttribute('data-state', '');
						setText('state', '-');
						status.classList.remove('spinning');
					}
					return;
				}

				if (status && info) {
					const state = info.adblock_status || '-';
					status.setAttribute('data-state', state === 'stopped' ? 'disabled' : state);
					setText('state', formatStateLabel(state));
					setText('versions', `${info.frontend_ver || '-'} / ${info.backend_ver || '-'}`);
					const btnSuspend = document.getElementById('btn_suspend');
					if (state === 'processing') {
						status.classList.add('spinning');
						if (btnSuspend) btnSuspend.disabled = true;
					} else {
						status.classList.remove('spinning');
						if (btnSuspend) {
							btnSuspend.textContent = (state === 'paused') ? _('Resume') : _('Suspend');
							btnSuspend.disabled = !['enabled', 'paused'].includes(state);
						}
					}
				}
				if (info) {
					const runPairs = parsePairs(info.last_run);
					const activeFeeds = (Array.isArray(info.active_feeds) ? info.active_feeds : []).filter(f => f && f !== '-');
					let plain = 0;
					const sys = parsePairs(info.system_info).filter(p => p[0] || ++plain === 1).map(p => p[0] ? p : ['system', p[1]]);
					setText('domains', info.blocked_domains);
					setText('backup', info.backup_cnt);
					setText('last', pickValue(runPairs, 'date / time'));
					setText('last_sub', [pickValue(runPairs, 'mode'), pickValue(runPairs, 'duration'), pickValue(runPairs, 'memory')].filter(v => v !== '-').join(', '));
					setNodes('feeds', activeFeeds.length ? activeFeeds.map(f => E('span', { 'class': 'adb-chip adb-chip-feed' }, [feedNameMap[f] || f])) : ['-']);
					setNodes('flags', flagChips(info.run_flags));
					setNodes('backend', stackNodes(parsePairs(info.dns_backend), false));
					setNodes('ifaces', stackNodes(parsePairs(info.run_ifaces), false));
					setNodes('sys', stackNodes(sys, false));
					setNodes('run', stackNodes(parsePairs(info.run_information), true));
				}
				if (status) status._adbRuntime = res;
			});
		};
		this._pollFn = pollFn;
		poll.add(pollFn, 2);

		/*
			status dashboard
		*/
		s = m.section(form.NamedSection, 'global');
		s.render = function () {
			const initEnabled = uci.get('adblock', 'global', 'adb_enabled') === '1';
			const style = E('style', { 'type': 'text/css' }, [
				'.cbi-value.hidden{display:none!important}' +
				'#adb-map-wrap .cbi-dropdown[multiple]>ul>li>form{pointer-events:none}' +
				'#adb-status{--adb-card-bg:rgba(128,128,128,.07);--adb-card-border:rgba(128,128,128,.28);--adb-muted:GrayText;--adb-ok:#1f8a5f;--adb-warn:#a8760a;--adb-err:#c0392b;--adb-info:#2f6fb0;--adb-ok-bg:rgba(31,138,95,.14);--adb-info-bg:rgba(47,111,176,.14)}' +
				'@media (prefers-color-scheme:dark){#adb-status{--adb-ok:#63c79b;--adb-warn:#d9ab4e;--adb-err:#e8897e;--adb-info:#7fb3e8}}' +
				'#adb-status .adb-grid{display:grid;gap:.75em;grid-template-columns:repeat(auto-fit,minmax(12em,1fr));margin-bottom:.75em}' +
				'#adb-status .adb-grid:last-child,#adb-status .adb-block:last-child{margin-bottom:0}' +
				'#adb-status .adb-card{background:var(--adb-card-bg);border:1px solid var(--adb-card-border);border-radius:8px;padding:.75em .95em;min-width:0;overflow-wrap:break-word}' +
				'#adb-status .adb-block{margin-bottom:.75em}' +
				'#adb-status .adb-label{font-size:.85em;color:var(--adb-muted);margin-bottom:.3em;display:flex;align-items:center;justify-content:space-between;gap:.5em}' +
				'#adb-status .adb-sub{font-size:.8em;color:var(--adb-muted);margin-top:.3em}' +
				'#adb-status .adb-value{font-size:1.5em;line-height:1.3;font-variant-numeric:tabular-nums}' +
				'#adb-status .adb-dom-row{display:flex;align-items:center;justify-content:space-between;gap:.6em;flex-wrap:wrap}' +
				'#adb-status .adb-mini-btn{padding:.15em .65em!important;font-size:.82em!important;line-height:1.5!important;height:auto!important;min-height:0!important}' +
				'#adb-status .adb-state{display:flex;align-items:center;gap:.5em}' +
				'#adb-status .adb-dot{width:.6em;height:.6em;border-radius:50%;background:var(--adb-muted);flex:0 0 auto}' +
				'#adb-status .adb-state[data-state="enabled"] .adb-dot{background:var(--adb-ok)}' +
				'#adb-status .adb-state[data-state="paused"] .adb-dot{background:var(--adb-warn)}' +
				'#adb-status .adb-state[data-state="processing"] .adb-dot{background:var(--adb-info)}' +
				'#adb-status .adb-state[data-state="error"] .adb-dot{background:var(--adb-err)}' +
				'#adb-status .adb-title{font-weight:bold;margin-bottom:.6em}' +
				'#adb-status .adb-chips{display:flex;flex-wrap:wrap;gap:.35em}' +
				'#adb-status .adb-chip{font-size:.85em;padding:.15em .6em;border-radius:6px;border:1px solid transparent}' +
				'#adb-status .adb-chip-on{background:var(--adb-ok-bg);color:var(--adb-ok)}' +
				'#adb-status .adb-chip-off{color:var(--adb-muted);border-color:var(--adb-card-border)}' +
				'#adb-status .adb-chip-feed{background:var(--adb-info-bg);color:var(--adb-info)}' +
				'#adb-status .adb-mark{margin-right:.35em}' +
				'#adb-status .adb-key{color:var(--adb-muted)}' +
				'#adb-status .adb-mono{font-family:monospace;word-break:break-all}' +
				'#adb-status .adb-stack{display:grid;grid-template-columns:max-content minmax(0,1fr);gap:.25em .6em}' +
				'#adb-status .adb-stack .adb-full{grid-column:1/-1}' +
				'#adb-map-wrap.adb-basic-mode .adb-adv-only,#adb-map-wrap.adb-basic-mode .cbi-tabmenu{display:none!important}'
			]);

			return E('div', { 'class': 'cbi-section', 'id': 'adb-status' }, [
				style,
				E('div', { 'class': 'adb-grid' }, [
					E('div', { 'class': 'adb-card' }, [
						E('div', { 'class': 'adb-label' }, [
							E('span', {}, [_('Status')]),
							E('button', {
								'type': 'button',
								'class': 'btn cbi-button cbi-button-apply adb-mini-btn adb-adv-only',
								'id': 'btn_suspend',
								'disabled': initEnabled ? null : 'disabled',
								'click': handleSuspendResume
							}, [_('Suspend')])
						]),
						E('div', {
							'class': initEnabled ? 'adb-state spinning' : 'adb-state',
							'id': 'status',
							'data-state': initEnabled ? '' : 'disabled'
						}, [
							E('span', { 'class': 'adb-dot' }),
							E('span', { 'class': 'adb-value', 'id': 'state' }, [initEnabled ? '-' : formatStateLabel('disabled')])
						]),
						E('div', { 'class': 'adb-sub adb-adv-only' }, [
							_('Version'), ': ', E('span', { 'id': 'versions' }, ['-'])
						])
					]),
					E('div', { 'class': 'adb-card' }, [
						E('div', { 'class': 'adb-label' }, [
							E('span', {}, [_('Subscribe Rules Data')]),
							E('button', {
								'type': 'button',
								'class': 'btn cbi-button cbi-button-action adb-mini-btn',
								'id': 'btn_quick_refresh',
								'click': handleQuickRefresh
							}, [_('Refresh Data')])
						]),
						E('div', { 'class': 'adb-dom-row' }, [
							E('span', { 'class': 'adb-value', 'id': 'domains' }, [initEnabled ? '-' : '0']),
							E('span', { 'class': 'adb-sub', 'id': 'refresh_msg', 'style': 'margin-top:0;font-weight:bold;' }, [''])
						]),
						E('div', { 'class': 'adb-sub adb-adv-only' }, [
							_('Backup'), ': ', E('span', { 'id': 'backup' }, ['-'])
						])
					]),
					E('div', { 'class': 'adb-card' }, [
						E('div', { 'class': 'adb-label' }, [_('Last Update Checked')]),
						E('div', { 'class': 'adb-value', 'id': 'last' }, ['-']),
						E('div', { 'class': 'adb-sub adb-adv-only', 'id': 'last_sub' }, ['-'])
					])
				]),
				E('div', { 'class': 'adb-adv-only', 'id': 'adb-adv-status' }, [
					E('div', { 'class': 'adb-grid' }, [
						E('div', { 'class': 'adb-card' }, [
							E('div', { 'class': 'adb-title' }, [_('DNS Backend')]),
							E('div', { 'class': 'adb-stack', 'id': 'backend' }, ['-'])
						]),
						E('div', { 'class': 'adb-card' }, [
							E('div', { 'class': 'adb-title' }, [_('Run Interfaces')]),
							E('div', { 'class': 'adb-stack', 'id': 'ifaces' }, ['-'])
						]),
						E('div', { 'class': 'adb-card' }, [
							E('div', { 'class': 'adb-title' }, [_('System Info')]),
							E('div', { 'class': 'adb-stack', 'id': 'sys' }, ['-'])
						])
					]),
					E('div', { 'class': 'adb-card adb-block' }, [
						E('div', { 'class': 'adb-title' }, [_('Active Feeds')]),
						E('div', { 'class': 'adb-chips', 'id': 'feeds' }, ['-'])
					]),
					E('div', { 'class': 'adb-card adb-block' }, [
						E('div', { 'class': 'adb-title' }, [_('Run Flags')]),
						E('div', { 'class': 'adb-chips', 'id': 'flags' }, ['-'])
					]),
					E('div', { 'class': 'adb-card adb-block' }, [
						E('div', { 'class': 'adb-title' }, [_('Run Information')]),
						E('div', { 'class': 'adb-stack', 'id': 'run' }, ['-'])
					])
				])
			]);
		};

		const restartNote = '<em style="color:#37c;font-weight:bold;">' + _('Changes on this tab needs an adblock service restart to take effect.') + '</em><hr style="width: 200px; height: 1px;" />';
		const addSectionNote = (tab, name, extra) => {
			const opt = markAdvanced(s.taboption(tab, form.DummyValue, name));
			opt.rawhtml = true;
			opt.default = (extra || restartNote);
		};

		/*
			settings section
		*/
		s = m.section(form.NamedSection, 'global', 'adblock', _('Settings'));
		s.addremove = false;
		s.tab('general', _('General Settings'));
		s.tab('adv_dns', _('Advanced DNS Settings'));
		s.tab('additional', _('Additional Settings'));
		s.tab('firewall', _('Firewall Settings'));
		s.tab('adv_report', _('Advanced Report Settings'));
		s.tab('adv_email', _('Advanced E-Mail Settings'));

		/*
			general settings (basic + advanced)
		*/
		o = s.taboption('general', form.Flag, 'adb_enabled', _('Enabled'), _('Enable the adblock service.'));
		o.default = '0';
		o.rmempty = false;

		o = s.taboption('general', form.Flag, 'adb_block_cnshort', _('Block CNshort APP and Website'), _('Block mainstream domestic short-video & micro-drama platforms (Douyin, Kuaishou, Hongguo, WeChat Channels, Xigua, Haokan, Weishi, Pipixia, Hema, etc.).'));
		o.default = '0';
		o.rmempty = false;

		o = s.taboption('general', form.Flag, 'adb_safesearch', _('Enable SafeSearch'), _('Enforcing SafeSearch for google, bing, brave, duckduckgo, yandex, youtube and pixabay.'));
		o.default = '0';
		o.rmempty = false;

		o = markAdvanced(s.taboption('general', form.MultiValue, 'adb_safesearchlist', _('Limit SafeSearch'), _('Limit SafeSearch to certain providers.')), { adb_safesearch: '1' });
		['google', 'bing', 'brave', 'duckduckgo', 'yandex', 'youtube', 'pixabay'].forEach(v => o.value(v));
		o.rmempty = true;

		o = s.taboption('general', form.Flag, 'adb_cron_mode', _('Enable automatic update rules'), _('Automatically fetch and update subscribed blocklist rules on schedule when enabled.'));
		o.default = '1';
		o.rmempty = false;

		o = s.taboption('general', form.ListValue, 'adb_time_update', _('Update time (every day)'));
		for (let hr = 0; hr <= 23; hr++) o.value(String(hr), hr + ':00');
		o.default = '6';
		o.depends('adb_cron_mode', '1');
		o.rmempty = true;

		const tcpdumpInstalled = Common.hasTcpdump();
		const reportDesc = tcpdumpInstalled
			? _('Gather DNS query statistics via tcpdump and display the DNS Report tab.')
			: _('Gather DNS query statistics via tcpdump and display the DNS Report tab.') + '<br /><span style="color:#d97706;">' + _('Note: tcpdump or tcpdump-mini is not installed yet.') + '</span>';
		o = s.taboption('general', form.Flag, 'adb_report', _('DNS Report'), reportDesc);
		o.default = tcpdumpInstalled ? '1' : '0';
		o.rmempty = false;
		o.onchange = function (ev, section_id, value) {
			Common.syncNav(value === '1');
		};

		const feedLink = `<a style="color:#37c;font-weight:bold;" href="${L.url('admin/services/adblock/feeds')}">${_('Custom Feed Editor')}</a>`;
		o = s.taboption('general', form.MultiValue, 'adb_feed', _('Blocklist Sources'), _('Select active rule sources configured in %s (formats are recognized and deduplicated automatically).').format(feedLink));
		o.widget = 'checkbox';
		feedSections.forEach(function (sec) {
			const id = sec['.name'];
			const label = sec.name || id;
			const url = String(sec.url || '').trim();
			if (url) o.value(id, `${label} (${shortenUrl(url)})`);
		});
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('general', form.Flag, 'adb_advanced', _('Show Advanced Settings'), _('Show advanced options such as DNS backend, startup trigger, download parameters, firewall policies and report tuning.'));
		o.default = '0';
		o.rmempty = false;
		o.onchange = function (ev, section_id, value) {
			syncStatusMode(value === '1');
		};

		addSectionNote('general', '_gen_sub', '<hr style="width: 200px; height: 1px;" /><em style="color:#37c;font-weight:bold;">' + _('Changes on this tab needs an adblock service restart to take effect.') + '</em>');

		o = markAdvanced(s.taboption('general', widgets.NetworkSelect, 'adb_trigger', _('Startup Trigger Interface'), _('List of available network interfaces to trigger the adblock start.')));
		o.multiple = true;
		o.nocreate = true;
		o.rmempty = true;

		o = markAdvanced(s.taboption('general', form.Value, 'adb_triggerdelay', _('Trigger Delay'), _('Additional trigger delay in seconds before adblock processing begins.')));
		o.placeholder = '5';
		o.datatype = 'range(1,300)';
		o.rmempty = true;

		o = markAdvanced(s.taboption('general', form.Flag, 'adb_tld', _('TLD Compression'), _('The top level domain compression removes thousands of needless host entries from the final DNS blocklist.')));
		o.default = '1';
		o.rmempty = true;

		o = markAdvanced(s.taboption('general', form.Flag, 'adb_mail', _('E-Mail Notification'), _('Send adblock related notification e-mails. This needs the additional \'msmtp\' package installation.')));
		o.rmempty = false;

		o = markAdvanced(s.taboption('general', form.Value, 'adb_mailreceiver', _('E-Mail Receiver Address'), _('Receiver address for adblock notification e-mails.')), { adb_mail: '1' });
		o.placeholder = 'name@example.com';
		o.rmempty = true;

		/*
			additional settings tab
		*/
		addSectionNote('additional', '_add_sub');

		o = markAdvanced(s.taboption('additional', form.Flag, 'adb_debug', _('Verbose Debug Logging'), _('Enable verbose debug logging in case of any processing errors.')));
		o.rmempty = false;

		o = markAdvanced(s.taboption('additional', form.ListValue, 'adb_cores', _('CPU Cores'), _('Limit the cpu cores used by adblock to save RAM, autodetected by default.')));
		['1', '2', '4', '8', '16'].forEach(v => o.value(v));
		o.placeholder = _('-- default --');
		o.optional = true;
		o.rmempty = true;

		o = markAdvanced(s.taboption('additional', form.Value, 'adb_minmem', _('Low Memory Protection Threshold'), _('Reserve at least this amount of available RAM (MB). Automatically caps oversized blocklists (accounting for KWall multi-instance overhead) or skips loading when free memory drops below the threshold; set to 0 to disable.')));
		[['0', _('Disabled (0 MB)')], ['16', '16 MB'], ['32', _('32 MB (Default)')], ['48', '48 MB'], ['64', '64 MB'], ['128', '128 MB']].forEach(p => o.value(p[0], p[1]));
		o.placeholder = '32';
		o.datatype = 'range(0,512)';
		o.optional = true;
		o.rmempty = true;

		o = markAdvanced(s.taboption('additional', form.ListValue, 'adb_nicelimit', _('Nice Level'), _('The selected priority will be used for adblock background processing.')));
		[['-20', _('Highest Priority')], ['-10', _('High Priority')], ['0', _('Normal Priority')], ['10', _('Less Priority')], ['19', _('Least Priority')]].forEach(p => o.value(p[0], p[1]));
		o.default = '0';
		o.placeholder = _('-- default --');
		o.create = true;
		o.optional = true;
		o.rmempty = true;

		o = markAdvanced(s.taboption('additional', form.Value, 'adb_basedir', _('Base Directory'), _('Base working directory during adblock processing.')));
		o.placeholder = '/tmp';
		o.rmempty = true;

		o = markAdvanced(s.taboption('additional', form.Value, 'adb_backupdir', _('Backup Directory'), _('Target directory for blocklist backups.')));
		o.placeholder = '/etc/adblock/backup';
		o.rmempty = true;

		o = markAdvanced(s.taboption('additional', form.ListValue, 'adb_fetchcmd', _('Download Utility'), _('List of supported and fully pre-configured download utilities.')));
		['uclient-fetch', 'wget', 'curl'].forEach(v => o.value(v));
		o.optional = true;
		o.rmempty = true;

		o = markAdvanced(s.taboption('additional', form.Value, 'adb_fetchparm', _('Download Parameters'), _('Override the pre-configured download options for the selected download utility. The output flag, e.g. \'-o\' for curl or \'-O\' for wget, must be the last parameter.')));
		o.optional = true;
		o.rmempty = true;

		o = markAdvanced(s.taboption('additional', form.ListValue, 'adb_fetchretry', _('Download Retries'), _('Number of download attempts in case of an error.')));
		['1', '3', '5', '10', '20'].forEach(v => o.value(v));
		o.default = '5';
		o.placeholder = _('-- default --');
		o.create = true;
		o.optional = true;
		o.rmempty = true;

		o = markAdvanced(s.taboption('additional', form.Flag, 'adb_fetchinsecure', _('Download Insecure'), _('Don\'t check SSL server certificates during download.')));
		o.default = '0';
		o.rmempty = true;

		/*
			firewall settings tab
		*/
		const dnsUnfilteredV4 = [
			['223.5.5.5', _('AliDNS (223.5.5.5)')],
			['119.29.29.29', _('DNSPod (119.29.29.29)')],
			['114.114.114.114', _('114DNS (114.114.114.114)')],
			['180.76.76.76', _('Baidu DNS (180.76.76.76)')],
			['94.140.14.140', _('AdGuard (unfiltered)')],
			['1.1.1.1', _('Cloudflare (unfiltered)')],
			['9.9.9.10', _('Quad9 (unfiltered)')]
		];
		const dnsUnfilteredV6 = [
			['2400:3200::1', _('AliDNS IPv6')],
			['2402:4e00::', _('DNSPod IPv6')],
			['2a10:50c0::1:ff', _('AdGuard (unfiltered)')],
			['2606:4700:4700::1111', _('Cloudflare (unfiltered)')],
			['2620:fe::10', _('Quad9 (unfiltered)')]
		];
		const dnsFilteredV4 = [
			['114.114.115.115', _('114DNS (safe)')],
			['114.114.114.110', _('114DNS (family)')],
			['94.140.14.14', _('AdGuard (default)')],
			['94.140.14.15', _('AdGuard (family)')],
			['1.1.1.2', _('Cloudflare (malware)')],
			['1.1.1.3', _('Cloudflare (malware+family)')],
			['9.9.9.9', _('Quad9 (malware)')]
		];
		const dnsFilteredV6 = [
			['2a10:50c0::ad1:ff', _('AdGuard (default)')],
			['2a10:50c0::bad1:ff', _('AdGuard (family)')],
			['2606:4700:4700::1112', _('Cloudflare (malware)')],
			['2606:4700:4700::1113', _('Cloudflare (malware+family)')],
			['2620:fe::fe', _('Quad9 (malware)')]
		];
		const addDnsOpt = (name, title, desc, dep, dtype, list, defVal) => {
			const opt = markAdvanced(s.taboption('firewall', form.Value, name, title, desc), { [dep]: '1' });
			opt.datatype = dtype;
			list.forEach(r => opt.value(r[0], r[1]));
			opt.default = defVal;
			opt.rmempty = true;
		};

		addSectionNote('firewall', '_fw_sub1', restartNote + '<em style="color:#37c;font-weight:bold;">' + _('External Unfiltered DNS Policy (MAC-/Interface\u2011based DNS bypass)') + '</em>');

		o = markAdvanced(s.taboption('firewall', form.Flag, 'adb_nftallow', _('Enable Unfiltered DNS Routing'), _('Routes selected MACs or interfaces to an unfiltered external DNS resolver, bypassing local adblock.')));
		o.rmempty = false;

		o = markAdvanced(s.taboption('firewall', form.DynamicList, 'adb_nftmacallow', _('MAC DNS Filter Targets'), _('Devices with listed MAC addresses will always use the configured unfiltered DNS server.')), { adb_nftallow: '1' });
		o.datatype = 'macaddr';
		o.placeholder = '00:11:22:33:44:55';
		o.optional = true;
		o.rmempty = true;

		o = markAdvanced(s.taboption('firewall', widgets.DeviceSelect, 'adb_nftdevallow', _('Interface DNS Filter Targets'), _('Entire interfaces or VLANs will be routed to the unfiltered DNS server.')), { adb_nftallow: '1' });
		o.multiple = true;
		o.nocreate = true;
		o.optional = true;
		o.rmempty = true;

		addDnsOpt('adb_allowdnsv4', _('IPv4 DNS Resolver'), _('External IPv4 DNS resolver applied to MACs and interfaces using the unfiltered DNS policy.'), 'adb_nftallow', 'ip4addr("nomask")', dnsUnfilteredV4, '223.5.5.5');
		addDnsOpt('adb_allowdnsv6', _('IPv6 DNS Resolver'), _('External IPv6 DNS resolver applied to MACs and interfaces using the unfiltered DNS policy.'), 'adb_nftallow', 'ip6addr("nomask")', dnsUnfilteredV6, '2400:3200::1');

		addSectionNote('firewall', '_fw_sub2', '<hr style="width: 200px; height: 1px;" /><em style="color:#37c;font-weight:bold;">' + _('External Filtered DNS Policy (MAC-/Interface\u2011based DNS bypass)') + '</em>');

		o = markAdvanced(s.taboption('firewall', form.Flag, 'adb_nftblock', _('Enable Filtered DNS Routing'), _('Routes selected MACs or interfaces to a filtered external DNS resolver, bypassing local adblock.')));
		o.rmempty = false;

		o = markAdvanced(s.taboption('firewall', form.DynamicList, 'adb_nftmacblock', _('MAC DNS Filter Targets'), _('Devices with listed MAC addresses will always use the configured filtered DNS server.')), { adb_nftblock: '1' });
		o.datatype = 'macaddr';
		o.placeholder = '00:11:22:33:44:55';
		o.optional = true;
		o.rmempty = true;

		o = markAdvanced(s.taboption('firewall', widgets.DeviceSelect, 'adb_nftdevblock', _('Interface DNS Filter Targets'), _('Entire interfaces or VLANs will be routed to the filtered DNS server.')), { adb_nftblock: '1' });
		o.multiple = true;
		o.nocreate = true;
		o.optional = true;
		o.rmempty = true;

		addDnsOpt('adb_blockdnsv4', _('IPv4 DNS Resolver'), _('External IPv4 DNS resolver applied to MACs and interfaces using the filtered DNS policy.'), 'adb_nftblock', 'ip4addr("nomask")', dnsFilteredV4, '114.114.115.115');
		addDnsOpt('adb_blockdnsv6', _('IPv6 DNS Resolver'), _('External IPv6 DNS resolver applied to MACs and interfaces using the filtered DNS policy.'), 'adb_nftblock', 'ip6addr("nomask")', dnsFilteredV6, '2a10:50c0::ad1:ff');

		addSectionNote('firewall', '_fw_sub3', '<hr style="width: 200px; height: 1px;" /><em style="color:#37c;font-weight:bold;">' + _('External Remote DNS Policy (temporary MAC\u2011based remote DNS bypass)') + '</em>');

		o = markAdvanced(s.taboption('firewall', form.Flag, 'adb_nftremote', _('Enable Remote DNS Routing'), _('Allows temporary access to an unfiltered external DNS resolver, bypassing local adblock.')));
		o.rmempty = false;

		o = markAdvanced(s.taboption('firewall', form.DynamicList, 'adb_nftmacremote', _('MAC Remote Filter Targets'), _('Listed MAC addresses are allowed to use the remote DNS bypass.')), { adb_nftremote: '1' });
		o.datatype = 'macaddr';
		o.placeholder = '00:11:22:33:44:55';
		o.optional = true;
		o.rmempty = true;

		o = markAdvanced(s.taboption('firewall', form.Value, 'adb_nftremotetimeout', _('Remote DNS Timeout'), _('Time limit in minutes for using the remote DNS bypass per listed MAC address.')), { adb_nftremote: '1' });
		o.datatype = 'range(1,300)';
		[['5', _('5 minutes')], ['10', _('10 minutes')], ['15', _('15 minutes')], ['30', _('30 minutes')], ['60', _('60 minutes')]].forEach(p => o.value(p[0], p[1]));
		o.default = '15';
		o.rmempty = true;

		addDnsOpt('adb_remotednsv4', _('IPv4 Remote DNS Resolver'), _('External IPv4 DNS resolver applied to MACs using the unfiltered remote DNS policy.'), 'adb_nftremote', 'ip4addr("nomask")', dnsUnfilteredV4, '223.5.5.5');
		addDnsOpt('adb_remotednsv6', _('IPv6 Remote DNS Resolver'), _('External IPv6 DNS resolver applied to MACs using the unfiltered remote DNS policy.'), 'adb_nftremote', 'ip6addr("nomask")', dnsUnfilteredV6, '2400:3200::1');

		o = markAdvanced(s.taboption('firewall', form.DummyValue, '_fw_qr', _('QRCode for Remote Access')));
		o.rawhtml = true;
		o.default = uqr.renderSVG(`${window.location.protocol}//${window.location.host}/cgi-bin/adblock`, {
			pixelSize: 3, margin: 1, ecLevel: 'M', whiteColor: 'white', blackColor: 'black'
		});

		addSectionNote('firewall', '_fw_sub4', '<hr style="width: 200px; height: 1px;" /><em style="color:#37c;font-weight:bold;">' + _('External DNS Bridge (Zero\u2011Downtime during DNS Restarts)') + '</em>');

		o = markAdvanced(s.taboption('firewall', form.Flag, 'adb_nftbridge', _('Enable DNS Bridge'), _('Enables a temporary DNS bridge to an external DNS resolver during local DNS restarts.')));
		o.rmempty = false;

		addDnsOpt('adb_bridgednsv4', _('IPv4 DNS Resolver'), _('External IPv4 DNS resolver used during bridging.'), 'adb_nftbridge', 'ip4addr("nomask")', dnsUnfilteredV4.concat(dnsFilteredV4), '223.5.5.5');
		addDnsOpt('adb_bridgednsv6', _('IPv6 DNS Resolver'), _('External IPv6 DNS resolver used during bridging.'), 'adb_nftbridge', 'ip6addr("nomask")', dnsUnfilteredV6.concat(dnsFilteredV6), '2400:3200::1');

		addSectionNote('firewall', '_fw_sub5', '<hr style="width: 200px; height: 1px;" /><em style="color:#37c;font-weight:bold;">' + _('Local DNS Enforcement') + '</em>');

		o = markAdvanced(s.taboption('firewall', form.Flag, 'adb_nftforce', _('Force Local DNS'), _('Redirect all local DNS queries from specified LAN zones to the local DNS resolver, applies to UDP and TCP protocol.')));
		o.rmempty = false;

		o = markAdvanced(s.taboption('firewall', widgets.DeviceSelect, 'adb_nftdevforce', _('Forced Devices/VLANs'), _('Firewall LAN Devices/VLANs that should be forced locally.')), { adb_nftforce: '1' });
		o.multiple = true;
		o.nocreate = true;
		o.optional = true;
		o.rmempty = true;

		o = markAdvanced(s.taboption('firewall', form.DynamicList, 'adb_nftportforce', _('Forced Ports'), _('Firewall ports that should be forced locally.')), { adb_nftforce: '1' });
		o.nocreate = false;
		o.datatype = 'port';
		['53', '853', '5353'].forEach(v => o.value(v));
		o.rmempty = true;

		/*
			advanced dns settings tab
		*/
		addSectionNote('adv_dns', '_dns_sub');

		o = markAdvanced(s.taboption('adv_dns', form.ListValue, 'adb_dns', _('DNS Backend'), _('List of supported DNS backends.')));
		[['dnsmasq', _('dnsmasq')], ['unbound', _('unbound')], ['named', _('bind')], ['smartdns', _('smartdns')], ['kresd', _('kresd')], ['raw', _('raw')]].forEach(p => o.value(p[0], p[1]));
		o.placeholder = _('-- default --');
		o.optional = true;
		o.rmempty = true;

		o = s.taboption('adv_dns', form.Value, 'adb_dnsinstance', _('DNS Instance'), _('Set the dns backend instance used by adblock.'));
		markAdvanced(o, { adb_dns: 'dnsmasq' });
		markAdvanced(o, { adb_dns: 'smartdns' });
		o.datatype = 'uinteger';
		o.placeholder = '0';
		o.default = '0';
		o.optional = true;
		o.rmempty = true;

		o = markAdvanced(s.taboption('adv_dns', form.Flag, 'adb_dnsshift', _('Shift DNS Blocklist'), _('Shift the final DNS blocklist to the backup directory and only set a soft link to this file in memory. As long as your backup directory resides on an external drive, enable this option to save memory.')));
		o.default = '1';
		o.rmempty = true;

		o = markAdvanced(s.taboption('adv_dns', form.Flag, 'adb_dnsflush', _('Flush DNS Cache'), _('Empty the DNS cache before adblock processing starts to reduce the memory consumption.')));
		o.rmempty = true;

		o = markAdvanced(s.taboption('adv_dns', form.Value, 'adb_lookupdomain', _('DNS Lookup Domain'), _('Domain to check for a successful DNS backend restart.')));
		o.placeholder = 'localhost';
		o.rmempty = true;

		o = markAdvanced(s.taboption('adv_dns', form.Value, 'adb_dnsdir', _('DNS Directory'), _('Overwrite the default target directory for the generated blocklist.')));
		o.rmempty = true;

		o = markAdvanced(s.taboption('adv_dns', form.Value, 'adb_dnstimeout', _('DNS Restart Timeout'), _('Timeout to wait for a successful DNS backend restart.')));
		o.placeholder = '30';
		o.datatype = 'range(5,60)';
		o.rmempty = true;

		o = markAdvanced(s.taboption('adv_dns', form.Flag, 'adb_jail', _('Jail Mode'), _('Only domains on the allowlist are permitted, all other DNS requests are rejected.')));
		o.rmempty = true;

		/*
			advanced report settings tab
		*/
		addSectionNote('adv_report', '_rep_sub');

		o = markAdvanced(s.taboption('adv_report', widgets.DeviceSelect, 'adb_repiface', _('Report Interface'), _('List of available network devices used by tcpdump.')));
		o.nocreate = false;
		o.rmempty = true;

		o = markAdvanced(s.taboption('adv_report', form.Value, 'adb_reportdir', _('Report Directory'), _('Target directory for DNS related report files.')));
		o.placeholder = '/tmp/adblock-report';
		o.rmempty = true;

		o = markAdvanced(s.taboption('adv_report', form.Value, 'adb_repchunkcnt', _('Report Chunk Count'), _('Report chunk count used by tcpdump.')));
		o.placeholder = '5';
		o.datatype = 'range(1,10)';
		o.rmempty = true;

		o = markAdvanced(s.taboption('adv_report', form.Value, 'adb_repchunksize', _('Report Chunk Size'), _('Report chunk size used by tcpdump in MByte.')));
		o.placeholder = '1';
		o.datatype = 'range(1,10)';
		o.rmempty = true;

		o = markAdvanced(s.taboption('adv_report', form.DynamicList, 'adb_repport', _('Report Ports'), _('The list of ports used by tcpdump.')));
		o.datatype = 'port';
		o.placeholder = '53';
		o.optional = true;
		o.rmempty = true;

		o = markAdvanced(s.taboption('adv_report', form.Value, 'adb_repfilter', _('Report Filter'), _('Optional tcpdump filter expression, logically ANDed to the internal port filter.')));
		o.placeholder = 'not net 10.0.0.0/24';
		o.optional = true;
		o.rmempty = true;
		o.validate = function (section_id, value) {
			return (!value || /^[a-zA-Z0-9 \t.:/()[\]!&|<>=+*%\\-]+$/.test(value))
				? true
				: _('Invalid characters in the tcpdump filter expression!');
		};

		o = markAdvanced(s.taboption('adv_report', form.Flag, 'adb_represolve', _('Resolve IPs'), _('Resolve reporting IP addresses by using reverse DNS (PTR) lookups.')));
		o.rmempty = true;

		o = markAdvanced(s.taboption('adv_report', form.Flag, 'adb_map', _('GeoIP Map'), _('Enable a GeoIP map that shows the geographical location of the blocked domains.')));
		o.optional = true;
		o.rmempty = true;

		/*
			advanced email settings tab
		*/
		addSectionNote('adv_email', '_mail_sub');

		o = markAdvanced(s.taboption('adv_email', form.Value, 'adb_mailsender', _('E-Mail Sender Address'), _('Sender address for adblock notification E-Mails.')));
		o.placeholder = 'no-reply@adblock';
		o.rmempty = true;

		o = markAdvanced(s.taboption('adv_email', form.Value, 'adb_mailtopic', _('E-Mail Topic'), _('Topic for adblock notification E-Mails.')));
		o.placeholder = 'adblock notification';
		o.rmempty = true;

		o = markAdvanced(s.taboption('adv_email', form.Value, 'adb_mailprofile', _('E-Mail Profile'), _('Profile used by \'msmtp\' for adblock notification E-Mails.')));
		o.placeholder = 'adb_notify';
		o.rmempty = true;

		return m.render().then(function (mapEl) {
			mapEl.id = 'adb-map-wrap';
			const isAdv = Common.isAdvancedEnabled();
			mapEl.classList.toggle('adb-basic-mode', !isAdv);
			Common.syncNav();
			return mapEl;
		});
	},

	handleReset: function () {
		return Promise.resolve(view.prototype.handleReset.apply(this, arguments)).then(function () {
			syncStatusMode(Common.isAdvancedEnabled());
			return Common.syncNav();
		});
	},

	unload: function () {
		if (this._pollFn) {
			poll.remove(this._pollFn);
			this._pollFn = null;
		}
		if (window._adbRefreshTimer) {
			clearInterval(window._adbRefreshTimer);
			window._adbRefreshTimer = null;
		}
	}
});
