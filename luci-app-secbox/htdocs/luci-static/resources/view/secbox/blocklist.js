'use strict';
'require dom';
'require view';
'require rpc';
'require view.secbox.common as secboxCommon';

if (!document.getElementById('secbox-theme-css')) {
	document.head.appendChild(E('link', {
		'id': 'secbox-theme-css',
		'rel': 'stylesheet',
		'type': 'text/css',
		'href': L.resource('view/secbox/custom.css') + '?v=26124'
	}));
}

const callListRules = rpc.declare({ object: 'luci.secbox', method: 'list_rules', params: ['list', 'kind', 'page', 'limit', 'search'], expect: {} });
const callAddRule = rpc.declare({ object: 'luci.secbox', method: 'add_rule', params: ['list', 'value', 'comment'], expect: {} });
const callDelRule = rpc.declare({ object: 'luci.secbox', method: 'del_rule', params: ['list', 'value'], expect: {} });

const ipv4Regex = /^((25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)\.){3}(25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)$/;
const cidrRegex = /^((25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)\.){3}(25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)(\/([0-9]|[12][0-9]|3[0-2]))$/;
const macRegex = /^([0-9A-Fa-f]{2}[:-]){5}([0-9A-Fa-f]{2})$/;
const domainRegex = /^([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,}$/;

function isValidIpv6(token) {
	const parts = token.split('/');
	if (parts.length > 2) return false;
	const addr = parts[0];
	if (parts.length === 2) {
		if (!/^(?:0|[1-9][0-9]?|1[01][0-9]|12[0-8])$/.test(parts[1])) return false;
	}
	if (!addr || !addr.includes(':') || !/^[0-9a-fA-F:]+$/.test(addr)) return false;
	const doubleColons = addr.match(/::/g);
	if (doubleColons && doubleColons.length > 1) return false;
	if (addr.includes(':::')) return false;
	const halves = addr.split('::');
	const left = halves[0] ? halves[0].split(':') : [];
	const right = halves.length === 2 && halves[1] ? halves[1].split(':') : [];
	const groups = left.concat(right);
	if (groups.some(g => !/^[0-9a-fA-F]{1,4}$/.test(g))) return false;
	return halves.length === 2 ? groups.length <= 7 : groups.length === 8;
}

function isValidRule(token) {
	return macRegex.test(token) || cidrRegex.test(token) || ipv4Regex.test(token) ||
		isValidIpv6(token) || domainRegex.test(token);
}

function fmtGeoText(geo) {
	if (!geo) return '';
	const parts = [];
	if (geo.country) parts.push(geo.country);
	if (geo.city && geo.city !== geo.country) parts.push(geo.city);
	if (!parts.length && geo.code) parts.push(geo.code);
	return parts.join(' · ');
}

function geoBadge(geo) {
	const text = fmtGeoText(geo);
	if (!text) return '';
	return E('span', {
		'class': 'secbox-pill secbox-pill-muted',
		'style': 'margin: 0; font-weight: 400; font-size: 11.5px;'
	}, [text]);
}

function ipWithGeoCell(value, geo) {
	return E('div', { 'style': 'display: flex; align-items: center; gap: 10px; flex-wrap: wrap;' }, [
		E('span', { 'style': 'display: inline-block; min-width: 15ch;' }, [value]),
		geoBadge(geo)
	]);
}

return view.extend({
	page: 1,
	limit: 50,
	autoPage: 1,
	autoLimit: 30,
	search: '',
	ddnsData: { total: 0, items: [] },
	data: { total: 0, items: [] },
	autoData: { total: 0, auto_blocked: [], geo_enabled: false },

	load: function () {
		return Promise.all([
			L.resolveDefault(callListRules('blocklist', 'domain', 1, 200, ''), { total: 0, items: [] }),
			L.resolveDefault(callListRules('blocklist', 'static', 1, 50, ''), { total: 0, items: [] }),
			L.resolveDefault(callListRules('blocklist', 'auto', 1, 30, ''), { total: 0, auto_blocked: [] })
		]);
	},

	render: function (loaded) {
		this.ddnsData = (loaded && loaded[0]) || { total: 0, items: [] };
		this.data = (loaded && loaded[1]) || { total: 0, items: [] };
		this.autoData = (loaded && loaded[2]) || { total: 0, auto_blocked: [] };
		const self = this;
		const mainContainer = E('div', { 'class': 'cbi-map secbox-view secbox-view-split' });
		const banner = secboxCommon.createPageBanner('margin: 10px 0 0 0;');

		function updatePageBanner(statusInfo) {
			const domCnt = self.ddnsData.total || 0;
			const staticCnt = self.data.total || 0;
			const autoCnt = self.autoData.total || 0;
			const geoTag = (self.autoData.geo_enabled || self.data.geo_enabled) ? _('GeoIP tags enabled') : _('GeoIP tags disabled');
			if (statusInfo && statusInfo.status === 'active') {
				banner.setDefault('ok', _('Blocklist active: %d domain(s), %d static rule(s), %d auto-banned IP(s) in RAM (%s).').format(domCnt, staticCnt, autoCnt, geoTag));
			} else if (statusInfo && statusInfo.status === 'disabled') {
				banner.setDefault('muted', _('Service is stopped: %d domain(s) and %d static rule(s) saved; protection will enforce them after start.').format(domCnt, staticCnt));
			} else {
				banner.setDefault('info', _('Blocklist summary: %d domain(s), %d static rule(s), %d auto-banned IP(s) (%s).').format(domCnt, staticCnt, autoCnt, geoTag));
			}
		}
		let lastStatusInfo = null;
		L.resolveDefault(secboxCommon.callStatus(), null).then(function (st) {
			lastStatusInfo = st;
			updatePageBanner(st);
		});
		updatePageBanner(null);

		function fetchAll(p, ap) {
			self.page = p || 1;
			if (ap !== undefined) self.autoPage = ap || 1;
			return Promise.all([
				callListRules('blocklist', 'domain', 1, 200, ''),
				callListRules('blocklist', 'static', self.page, self.limit, self.search),
				callListRules('blocklist', 'auto', self.autoPage, self.autoLimit, '')
			]).then(function (res) {
				self.ddnsData = res[0] || { total: 0, items: [] };
				self.data = res[1] || { total: 0, items: [] };
				self.autoData = res[2] || { total: 0, auto_blocked: [] };
				updatePageBanner(lastStatusInfo);
				renderContainer();
			});
		}

		function fetchAuto(ap) {
			self.autoPage = ap || 1;
			return callListRules('blocklist', 'auto', self.autoPage, self.autoLimit, '').then(function (res) {
				self.autoData = res || { total: 0, auto_blocked: [] };
				updatePageBanner(lastStatusInfo);
				renderContainer();
			});
		}

		function scheduleAsyncResolveRefresh(domName, attempt) {
			if (attempt > 4) return;
			setTimeout(function () {
				if (!document.body.contains(mainContainer)) return;
				callListRules('blocklist', 'domain', 1, 200, '').then(function (res) {
					if (!document.body.contains(mainContainer)) return;
					self.ddnsData = res || { total: 0, items: [] };
					renderContainer();
					const found = (self.ddnsData.items || []).find(it => (it.value || '').toLowerCase() === domName.toLowerCase());
					const hasIps = found && ((found.resolved?.v4?.length || 0) > 0 || (found.resolved?.v6?.length || 0) > 0);
					if (found && !hasIps) {
						scheduleAsyncResolveRefresh(domName, attempt + 1);
					}
				}).catch(() => {});
			}, attempt === 1 ? 450 : 1000);
		}

		function renderHeaderSection() {
			return E('div', { 'class': 'secbox-panel' }, [
				E('h2', { 'name': 'content' }, [_('SecBox Blocklist')]),
				E('div', { 'class': 'cbi-map-descr', 'style': 'margin-bottom: 0;' }, [
					_('Manage blocked domains (incl. DDNS), IP addresses, subnets, and MAC addresses.')
				]),
				banner.el
			]);
		}

		function renderDdnsSection() {
			const items = Array.isArray(self.ddnsData.items) ? self.ddnsData.items : [];
			const domInput = E('input', {
				'type': 'text',
				'class': 'cbi-input-text',
				'style': 'width: 100%;',
				'placeholder': _('e.g. ads.example.com')
			});
			const cmtInput = E('input', {
				'type': 'text',
				'class': 'cbi-input-text',
				'style': 'width: 100%;',
				'placeholder': _('Optional comment (e.g. Tracker Domain)')
			});

			function doAddDdns() {
				const val = domInput.value.trim();
				const cmt = cmtInput.value.trim();
				if (!val || !domainRegex.test(val)) {
					banner.flash('warn', _('Please enter a valid domain name (e.g. ads.example.com).'));
					domInput.focus();
					return;
				}
				return callAddRule('blocklist', val, cmt).then(function (res) {
					if (res && res.ok) {
						domInput.value = '';
						cmtInput.value = '';
						banner.flash('ok', _('Added domain "%s" to blocklist.').format(val));
						return fetchAll(self.page).then(function () {
							if (res.pending) scheduleAsyncResolveRefresh(val, 1);
						});
					}
					banner.flash('err', res?.error || _('Invalid format or duplicate entry.'));
				});
			}

			domInput.addEventListener('keydown', ev => { if (ev.key === 'Enter') doAddDdns(); });
			cmtInput.addEventListener('keydown', ev => { if (ev.key === 'Enter') doAddDdns(); });

			const rows = [
				E('tr', { 'class': 'tr cbi-section-table-titles' }, [
					E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 28%; text-align: left !important;' }, [_('Domain')]),
					E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 34%; text-align: left !important;' }, [_('Resolved IPs (RAM)')]),
					E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 24%; text-align: left !important;' }, [_('Comment / Source')]),
					E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 14%; text-align: right !important;' }, [_('Action')])
				])
			];

			if (!items.length) {
				rows.push(E('tr', { 'class': 'tr cbi-section-table-row' }, [
					E('td', { 'class': 'td cbi-section-table-cell secbox-muted', 'colspan': '4', 'style': 'text-align: center !important; padding: 14px !important;' }, [
						_('No blocked domains yet. Supports both static domains and DDNS.')
					])
				]));
			} else {
				items.forEach(function (item, idx) {
					let ips = Array.isArray(item.resolved)
						? item.resolved
						: [].concat(item.resolved?.v4 || [], item.resolved?.v6 || []);
					let geoMap = self.ddnsData.geo_map || {};
					let ipEl = ips.length
						? E('div', { 'style': 'display: flex; flex-wrap: wrap; gap: 4px;' },
							ips.map(ip => {
								const gTxt = fmtGeoText(geoMap[ip]);
								return E('span', { 'class': 'secbox-pill secbox-pill-err secbox-mono', 'style': 'font-size: 11px;' }, [
									gTxt ? `${ip} (${gTxt})` : ip
								]);
							}))
						: E('span', { 'class': 'secbox-pill secbox-pill-muted', 'style': 'font-size: 11px;' }, [_('Pending resolution...')]);

					rows.push(E('tr', { 'class': 'tr cbi-section-table-row cbi-rowstyle-' + ((idx % 2) ? 2 : 1) }, [
						E('td', { 'class': 'td cbi-section-table-cell secbox-mono', 'style': 'text-align: left !important; font-weight: 600;' }, [item.value]),
						E('td', { 'class': 'td cbi-section-table-cell', 'style': 'text-align: left !important;' }, [ipEl]),
						E('td', { 'class': 'td cbi-section-table-cell secbox-muted', 'style': 'text-align: left !important;' }, [item.comment || '-']),
						E('td', { 'class': 'td cbi-section-table-cell', 'style': 'text-align: right !important;' }, [
							E('button', {
								'class': 'btn cbi-button cbi-button-remove',
								'click': function () {
									return callDelRule('blocklist', item.value).then(() => fetchAll(self.page));
								}
							}, [_('Delete')])
						])
					]));
				});
			}

			return E('div', { 'class': 'secbox-panel' }, [
				E('div', { 'class': 'op-card' }, [
					E('div', { 'class': 'op-card-head-row' }, [
						E('div', { 'style': 'display: flex; align-items: center; gap: 8px;' }, [
							E('div', { 'class': 'op-card-header' }, [_('Domains & DDNS')]),
							E('span', { 'class': 'secbox-pill secbox-pill-err' }, [String(items.length)])
						]),
						E('span', { 'class': 'secbox-muted', 'style': 'font-size: 12px;' }, [_('Supports DDNS · auto-refreshes every 10 min in RAM')])
					]),
					E('div', { 'class': 'op-card-body', 'style': 'padding: 12px 14px; margin-bottom: 12px;' }, [
						E('div', { 'style': 'display: grid; grid-template-columns: 2fr 2fr auto; gap: 8px; align-items: center;' }, [
							domInput,
							cmtInput,
							E('button', { 'class': 'btn cbi-button cbi-button-add', 'style': 'margin: 0;', 'click': doAddDdns }, [_('Add Domain')])
						])
					]),
					E('div', { 'class': 'op-card-body', 'style': 'padding: 0; overflow: hidden;' }, [
						E('table', { 'class': 'table cbi-section-table' }, rows)
					])
				])
			]);
		}

		function renderStaticGroupSection() {
			const valInput = E('input', {
				'type': 'text',
				'class': 'cbi-input-text',
				'style': 'width: 100%;',
				'placeholder': _('e.g. 198.51.100.1, 203.0.113.0/24, or AA:BB:CC:DD:EE:FF')
			});
			const commentInput = E('input', {
				'type': 'text',
				'class': 'cbi-input-text',
				'style': 'width: 100%;',
				'placeholder': _('Optional comment (e.g. Malicious Bot)')
			});

			function doAdd() {
				const val = valInput.value.trim();
				const cmt = commentInput.value.trim();
				if (!val) {
					banner.flash('warn', _('Please specify a valid IP, CIDR, Domain or MAC address.'));
					valInput.focus();
					return;
				}
				if (!isValidRule(val)) {
					banner.flash('err', _('Format invalid: "%s" is not a valid IP, CIDR, MAC, MAC+IP, or domain.').format(val));
					valInput.focus();
					return;
				}
				return callAddRule('blocklist', val, cmt).then(function (res) {
					if (res && res.ok) {
						valInput.value = '';
						commentInput.value = '';
						if (domainRegex.test(val)) {
							banner.flash('ok', _('Added domain "%s" to blocklist.').format(val));
							return fetchAll(1).then(function () {
								if (res.pending) scheduleAsyncResolveRefresh(val, 1);
							});
						}
						banner.flash('ok', _('Added "%s" to blocklist and reloaded.').format(val));
						return fetchAll(1);
					}
					banner.flash('err', res?.error || _('Invalid format or duplicate entry.'));
				});
			}

			valInput.addEventListener('keydown', ev => { if (ev.key === 'Enter') doAdd(); });
			commentInput.addEventListener('keydown', ev => { if (ev.key === 'Enter') doAdd(); });

			const items = Array.isArray(self.data.items) ? self.data.items : [];
			const total = self.data.total || 0;
			const totalPages = Math.max(1, Math.ceil(total / self.limit));

			const searchBox = E('input', {
				'type': 'text',
				'class': 'cbi-input-text',
				'placeholder': _('Search rules...'),
				'value': self.search,
				'style': 'width: 200px !important; height: 30px; min-height: 30px; font-size: 12.5px;',
				'keydown': function (ev) {
					if (ev.key === 'Enter') {
						self.search = this.value.trim();
						fetchAll(1);
					}
				}
			});

			const rows = [
				E('tr', { 'class': 'tr cbi-section-table-titles' }, [
					E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 45%; text-align: left !important;' }, [_('Address / Subnet / MAC')]),
					E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 40%; text-align: left !important;' }, [_('Comment / Source')]),
					E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 15%; text-align: right !important;' }, [_('Action')])
				])
			];

			if (!items.length) {
				rows.push(E('tr', { 'class': 'tr cbi-section-table-row' }, [
					E('td', { 'class': 'td cbi-section-table-cell secbox-muted', 'colspan': '3', 'style': 'text-align: center !important; padding: 16px !important;' }, [
						_('Currently no static blocked entries.')
					])
				]));
			} else {
				items.forEach(function (item, idx) {
					rows.push(E('tr', { 'class': 'tr cbi-section-table-row cbi-rowstyle-' + ((idx % 2) ? 2 : 1) }, [
						E('td', { 'class': 'td cbi-section-table-cell secbox-mono', 'style': 'text-align: left !important; font-weight: 600;' }, [
							ipWithGeoCell(item.value, item.geo)
						]),
						E('td', { 'class': 'td cbi-section-table-cell secbox-muted', 'style': 'text-align: left !important;' }, [item.comment || '-']),
						E('td', { 'class': 'td cbi-section-table-cell', 'style': 'text-align: right !important;' }, [
							E('button', {
								'class': 'btn cbi-button cbi-button-remove',
								'click': function () {
									return callDelRule('blocklist', item.value).then(() => fetchAll(self.page));
								}
							}, [_('Delete')])
						])
					]));
				});
			}

			return E('div', { 'class': 'secbox-panel' }, [
				E('div', { 'class': 'op-card', 'style': 'margin-bottom: 16px;' }, [
					E('div', { 'class': 'op-card-head-row' }, [
						E('div', { 'class': 'op-card-header' }, [_('Add Static IP / Subnet / MAC')])
					]),
					E('div', { 'class': 'op-card-body', 'style': 'padding: 12px 14px;' }, [
						E('div', { 'style': 'display: grid; grid-template-columns: 2fr 2fr auto; gap: 8px; align-items: center;' }, [
							valInput,
							commentInput,
							E('button', { 'class': 'btn cbi-button cbi-button-add', 'style': 'margin: 0;', 'click': doAdd }, [_('Add Rule')])
						])
					])
				]),
				E('div', { 'class': 'op-card' }, [
					E('div', { 'class': 'op-card-head-row' }, [
						E('div', { 'style': 'display: flex; align-items: center; gap: 8px;' }, [
							E('div', { 'class': 'op-card-header' }, [_('Static Blocklist Rules')]),
							E('span', { 'class': 'secbox-pill secbox-pill-muted' }, [String(total)])
						]),
						E('div', { 'style': 'display: flex; align-items: center; gap: 6px;' }, [
							searchBox,
							E('button', {
								'class': 'btn cbi-button cbi-button-neutral',
								'style': 'margin: 0;',
								'click': function () {
									self.search = searchBox.value.trim();
									fetchAll(1);
								}
							}, [_('Search')])
						])
					]),
					E('div', { 'class': 'op-card-body', 'style': 'padding: 0; overflow: hidden;' }, [
						E('table', { 'class': 'table cbi-section-table' }, rows),
						totalPages > 1 ? E('div', { 'style': 'display: flex; justify-content: space-between; align-items: center; padding: 10px 14px; border-top: 1px solid var(--border-color-low);' }, [
							E('span', { 'class': 'secbox-muted', 'style': 'font-size: 12px;' }, [_('Page %d / %d').format(self.page, totalPages)]),
							E('div', { 'style': 'display: flex; gap: 6px;' }, [
								E('button', {
									'class': 'btn cbi-button cbi-button-neutral',
									'disabled': self.page <= 1 ? 'disabled' : null,
									'click': () => fetchAll(self.page - 1)
								}, [_('Previous')]),
								E('button', {
									'class': 'btn cbi-button cbi-button-neutral',
									'disabled': self.page >= totalPages ? 'disabled' : null,
									'click': () => fetchAll(self.page + 1)
								}, [_('Next')])
							])
						]) : ''
					])
				])
			]);
		}

		function fmtRemaining(sec) {
			if (sec < 0) return '-';
			if (sec >= 259200) return Math.floor(sec / 86400) + 'd ' + Math.floor((sec % 86400) / 3600) + 'h';
			if (sec >= 3600) return Math.floor(sec / 3600) + 'h ' + Math.floor((sec % 3600) / 60) + 'm';
			if (sec >= 60) return Math.floor(sec / 60) + 'm ' + (sec % 60) + 's';
			return sec + 's';
		}

		function renderAutoBlockedSection() {
			const autoList = Array.isArray(self.autoData.auto_blocked) ? self.autoData.auto_blocked : [];
			const autoTotal = self.autoData.total || autoList.length;
			if (!autoTotal && !autoList.length) return '';
			const totalAutoPages = Math.max(1, Math.ceil(autoTotal / self.autoLimit));
			const rows = [
				E('tr', { 'class': 'tr cbi-section-table-titles' }, [
					E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 45%; text-align: left !important;' }, [_('Address / Subnet / MAC')]),
					E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 40%; text-align: left !important;' }, [_('Remaining TTL')]),
					E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 15%; text-align: right !important;' }, [_('Action')])
				])
			];
			autoList.forEach(function (item, idx) {
				rows.push(E('tr', { 'class': 'tr cbi-section-table-row cbi-rowstyle-' + ((idx % 2) ? 2 : 1) }, [
					E('td', { 'class': 'td cbi-section-table-cell secbox-mono', 'style': 'text-align: left !important; font-weight: 600;' }, [
						ipWithGeoCell(item.value, item.geo)
					]),
					E('td', { 'class': 'td cbi-section-table-cell secbox-muted', 'style': 'text-align: left !important;' }, [fmtRemaining(item.remaining_secs)]),
					E('td', { 'class': 'td cbi-section-table-cell', 'style': 'text-align: right !important;' }, [
						E('button', {
							'class': 'btn cbi-button cbi-button-remove',
							'click': function () {
								return callDelRule('blocklist', item.value).then(() => {
									banner.flash('ok', _('Unblocked "%s" from RAM blocklist.').format(item.value));
									const nextPage = (autoList.length <= 1 && self.autoPage > 1) ? self.autoPage - 1 : self.autoPage;
									return fetchAuto(nextPage);
								});
							}
						}, [_('Unblock')])
					])
				]));
			});
			return E('div', { 'class': 'secbox-panel' }, [
				E('div', { 'class': 'op-card' }, [
					E('div', { 'class': 'op-card-head-row' }, [
						E('div', { 'style': 'display: flex; align-items: center; gap: 8px;' }, [
							E('div', { 'class': 'op-card-header' }, [_('Auto-Blocked IPs (RAM)')]),
							E('span', { 'class': 'secbox-pill secbox-pill-err' }, [String(autoTotal)])
						]),
						E('span', { 'class': 'secbox-muted', 'style': 'font-size: 12px;' }, [_('Temporary brute-force bans')])
					]),
					E('div', { 'class': 'op-card-body', 'style': 'padding: 0; overflow: hidden;' }, [
						E('table', { 'class': 'table cbi-section-table' }, rows),
						totalAutoPages > 1 ? E('div', { 'style': 'display: flex; justify-content: space-between; align-items: center; padding: 10px 14px; border-top: 1px solid var(--border-color-low);' }, [
							E('span', { 'class': 'secbox-muted', 'style': 'font-size: 12px;' }, [_('Page %d / %d').format(self.autoPage, totalAutoPages)]),
							E('div', { 'style': 'display: flex; gap: 6px;' }, [
								E('button', {
									'class': 'btn cbi-button cbi-button-neutral',
									'disabled': self.autoPage <= 1 ? 'disabled' : null,
									'click': () => fetchAuto(self.autoPage - 1)
								}, [_('Previous')]),
								E('button', {
									'class': 'btn cbi-button cbi-button-neutral',
									'disabled': self.autoPage >= totalAutoPages ? 'disabled' : null,
									'click': () => fetchAuto(self.autoPage + 1)
								}, [_('Next')])
							])
						]) : ''
					])
				])
			]);
		}

		function renderContainer() {
			dom.content(mainContainer, [
				renderHeaderSection(),
				renderDdnsSection(),
				renderStaticGroupSection(),
				renderAutoBlockedSection()
			]);
		}

		renderContainer();
		if (self.autoData.geo_pending || self.data.geo_pending || self.ddnsData.geo_pending) {
			setTimeout(function () { fetchAll(self.page, self.autoPage); }, 1500);
		}
		return mainContainer;
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
