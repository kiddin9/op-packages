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
		'href': L.resource('view/secbox/custom.css') + '?v=26126'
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

return view.extend({
	page: 1,
	limit: 50,
	search: '',
	ddnsData: { total: 0, items: [] },
	data: { total: 0, items: [], uplinks: [] },

	load: function () {
		return Promise.all([
			L.resolveDefault(callListRules('allowlist', 'domain', 1, 200, ''), { total: 0, items: [] }),
			L.resolveDefault(callListRules('allowlist', 'static', 1, 50, ''), { total: 0, items: [], uplinks: [] })
		]);
	},

	render: function (loaded) {
		this.ddnsData = (loaded && loaded[0]) || { total: 0, items: [] };
		this.data = (loaded && loaded[1]) || { total: 0, items: [], uplinks: [] };
		const self = this;
		const mainContainer = E('div', { 'class': 'cbi-map secbox-view secbox-view-split' });
		const banner = secboxCommon.createPageBanner('margin: 10px 0 0 0;');

		function updatePageBanner(statusStr) {
			const domCnt = self.ddnsData.total || 0;
			const staticCnt = self.data.total || 0;
			const uplinkCnt = Array.isArray(self.data.uplinks) ? self.data.uplinks.length : 0;
			const st = statusStr || self.data.service_status || self.ddnsData.service_status || '';
			if (st === 'active') {
				banner.setDefault('ok', _('Allowlist active: %d domain(s), %d static rule(s), and %d protected WAN uplink(s) — allowlist always overrides all block rules.').format(domCnt, staticCnt, uplinkCnt));
			} else if (st === 'disabled') {
				banner.setDefault('muted', _('Service is stopped: %d domain(s) and %d static rule(s) saved; they will take effect once SecBox is started.').format(domCnt, staticCnt));
			} else {
				banner.setDefault('info', _('Allowlist rules (%d domain(s), %d static) always take highest priority over blocklists and threat feeds.').format(domCnt, staticCnt));
			}
		}
		updatePageBanner(self.data.service_status || self.ddnsData.service_status);

		const ddnsGate = secboxCommon.createRequestGate();
		const staticGate = secboxCommon.createRequestGate();
		let resolveTimer = null;

		function fetchAll(p) {
			self.page = p || 1;
			const dTicket = ddnsGate.next();
			const sTicket = staticGate.next();
			return Promise.all([
				callListRules('allowlist', 'domain', 1, 200, ''),
				callListRules('allowlist', 'static', self.page, self.limit, self.search)
			]).then(function (res) {
				if (!ddnsGate.isLatest(dTicket) || !staticGate.isLatest(sTicket))
					return;
				self.ddnsData = res[0] || { total: 0, items: [] };
				self.data = res[1] || { total: 0, items: [], uplinks: [] };
				updatePageBanner();
				renderContainer();
			}).catch(function () {
				if (staticGate.isLatest(sTicket))
					banner.flash('warn', _('Request timed out or failed, please retry.'));
			});
		}

		function scheduleAsyncResolveRefresh(domName, attempt) {
			if (resolveTimer) {
				clearTimeout(resolveTimer);
				resolveTimer = null;
			}
			if (attempt > 4) return;
			resolveTimer = setTimeout(function () {
				resolveTimer = null;
				if (!document.body.contains(mainContainer)) return;
				const dTicket = ddnsGate.next();
				callListRules('allowlist', 'domain', 1, 200, '').then(function (res) {
					if (!document.body.contains(mainContainer) || !ddnsGate.isLatest(dTicket)) return;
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
				E('h2', { 'name': 'content' }, [_('SecBox Allowlist')]),
				E('div', { 'class': 'cbi-map-descr', 'style': 'margin-bottom: 0;' }, [
					_('Manage trusted domains (incl. DDNS), local devices, and subnets that will never be blocked by SecBox.')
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
				'placeholder': _('e.g. home.example.com')
			});
			const cmtInput = E('input', {
				'type': 'text',
				'class': 'cbi-input-text',
				'style': 'width: 100%;',
				'placeholder': _('Optional comment (e.g. Home DDNS)')
			});

			function doAddDdns() {
				const val = domInput.value.trim();
				const cmt = cmtInput.value.trim();
				if (!val || !domainRegex.test(val)) {
					banner.flash('warn', _('Please enter a valid domain name (e.g. home.example.com).'));
					domInput.focus();
					return;
				}
				return callAddRule('allowlist', val, cmt).then(function (res) {
					if (res && res.ok) {
						domInput.value = '';
						cmtInput.value = '';
						banner.flash('ok', _('Added domain "%s" to allowlist.').format(val));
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
					E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 24%; text-align: left !important;' }, [_('Comment / Note')]),
					E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 14%; text-align: right !important;' }, [_('Action')])
				])
			];

			if (!items.length) {
				rows.push(E('tr', { 'class': 'tr cbi-section-table-row' }, [
					E('td', { 'class': 'td cbi-section-table-cell secbox-muted', 'colspan': '4', 'style': 'text-align: center !important; padding: 14px !important;' }, [
						_('No allowlisted domains configured yet. Supports both static domains and DDNS.')
					])
				]));
			} else {
				items.forEach(function (item, idx) {
					let ips = Array.isArray(item.resolved)
						? item.resolved
						: [].concat(item.resolved?.v4 || [], item.resolved?.v6 || []);
					let ipEl = ips.length
						? E('div', { 'style': 'display: flex; flex-wrap: wrap; gap: 4px;' },
							ips.map(ip => E('span', { 'class': 'secbox-pill secbox-pill-ok secbox-mono', 'style': 'font-size: 11px;' }, [ip])))
						: E('span', { 'class': 'secbox-pill secbox-pill-muted secbox-pill-loading', 'style': 'font-size: 11px;' }, [_('Pending resolution...')]);

					rows.push(E('tr', { 'class': 'tr cbi-section-table-row cbi-rowstyle-' + ((idx % 2) ? 2 : 1) }, [
						E('td', { 'class': 'td cbi-section-table-cell secbox-mono', 'style': 'text-align: left !important; font-weight: 600;' }, [item.value]),
						E('td', { 'class': 'td cbi-section-table-cell', 'style': 'text-align: left !important;' }, [ipEl]),
						E('td', { 'class': 'td cbi-section-table-cell secbox-muted', 'style': 'text-align: left !important;' }, [item.comment || '-']),
						E('td', { 'class': 'td cbi-section-table-cell', 'style': 'text-align: right !important;' }, [
							E('button', {
								'class': 'btn cbi-button cbi-button-remove',
								'click': function () {
									return callDelRule('allowlist', item.value).then(() => fetchAll(self.page));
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
							E('span', { 'class': 'secbox-pill secbox-pill-info' }, [String(items.length)])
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

		function renderSystemUplinks() {
			const uplinks = Array.isArray(self.data.uplinks) ? self.data.uplinks : [];
			if (!uplinks.length) return '';
			const boxes = uplinks.map(function (ip) {
				return E('div', { 'class': 'secbox-rule-chip', 'style': 'display: flex; align-items: center; justify-content: space-between; gap: 12px;' }, [
					E('span', { 'class': 'secbox-mono', 'style': 'font-weight: 600;' }, [ip]),
					E('span', { 'class': 'secbox-muted', 'style': 'font-size: 12px; white-space: nowrap;' }, [_('Auto detected by SecBox / protected')])
				]);
			});
			return E('div', { 'class': 'secbox-panel' }, [
				E('div', { 'class': 'op-card' }, [
					E('div', { 'class': 'op-card-head-row' }, [
						E('div', { 'class': 'op-card-header' }, [_('System Auto-Protected Rules')]),
						E('span', { 'class': 'secbox-muted', 'style': 'font-size: 12px;' }, [_('Active WAN Uplinks (RAM only)')])
					]),
					E('div', { 'class': 'op-card-body', 'style': 'padding: 12px;' }, [
						E('div', { 'style': 'display: grid; grid-template-columns: 1fr; gap: 8px;' }, boxes)
					])
				])
			]);
		}

		function renderStaticGroupSection() {
			const valInput = E('input', {
				'type': 'text',
				'class': 'cbi-input-text',
				'style': 'width: 100%;',
				'placeholder': _('e.g. 192.168.1.100, 10.0.0.0/24, or AA:BB:CC:DD:EE:FF')
			});
			const commentInput = E('input', {
				'type': 'text',
				'class': 'cbi-input-text',
				'style': 'width: 100%;',
				'placeholder': _('Optional comment (e.g. Office NAS)')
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
				return callAddRule('allowlist', val, cmt).then(function (res) {
					if (res && res.ok) {
						valInput.value = '';
						commentInput.value = '';
						if (domainRegex.test(val)) {
							banner.flash('ok', _('Added domain "%s" to allowlist.').format(val));
							return fetchAll(1).then(function () {
								if (res.pending) scheduleAsyncResolveRefresh(val, 1);
							});
						}
						banner.flash('ok', _('Added "%s" to allowlist and reloaded.').format(val));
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
					E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 40%; text-align: left !important;' }, [_('Comment / Note')]),
					E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 15%; text-align: right !important;' }, [_('Action')])
				])
			];

			if (!items.length) {
				rows.push(E('tr', { 'class': 'tr cbi-section-table-row' }, [
					E('td', { 'class': 'td cbi-section-table-cell secbox-muted', 'colspan': '3', 'style': 'text-align: center !important; padding: 16px !important;' }, [
						_('No custom static allowlist entries yet.')
					])
				]));
			} else {
				items.forEach(function (item, idx) {
					rows.push(E('tr', { 'class': 'tr cbi-section-table-row cbi-rowstyle-' + ((idx % 2) ? 2 : 1) }, [
						E('td', { 'class': 'td cbi-section-table-cell secbox-mono', 'style': 'text-align: left !important; font-weight: 600;' }, [item.value]),
						E('td', { 'class': 'td cbi-section-table-cell secbox-muted', 'style': 'text-align: left !important;' }, [item.comment || '-']),
						E('td', { 'class': 'td cbi-section-table-cell', 'style': 'text-align: right !important;' }, [
							E('button', {
								'class': 'btn cbi-button cbi-button-remove',
								'click': function () {
									return callDelRule('allowlist', item.value).then(() => fetchAll(self.page));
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
							E('div', { 'class': 'op-card-header' }, [_('Static Allowlist Rules')]),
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

		function renderContainer() {
			dom.content(mainContainer, [
				renderHeaderSection(),
				renderDdnsSection(),
				renderStaticGroupSection(),
				renderSystemUplinks()
			]);
		}

		renderContainer();
		return mainContainer;
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
