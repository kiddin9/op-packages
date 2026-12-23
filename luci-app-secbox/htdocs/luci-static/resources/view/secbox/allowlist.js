'use strict';
'require dom';
'require view';
'require fs';
'require ui';
'require rpc';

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
const callRefreshDdns = rpc.declare({ object: 'luci.secbox', method: 'refresh_ddns', expect: {} });

const domainRegex = /^([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,}$/;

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

		function fetchAll(p) {
			self.page = p || 1;
			return Promise.all([
				callListRules('allowlist', 'domain', 1, 200, ''),
				callListRules('allowlist', 'static', self.page, self.limit, self.search)
			]).then(function (res) {
				self.ddnsData = res[0] || { total: 0, items: [] };
				self.data = res[1] || { total: 0, items: [], uplinks: [] };
				renderContainer();
			});
		}

		function renderHeaderSection() {
			return E('div', { 'class': 'secbox-panel' }, [
				E('h2', { 'name': 'content' }, [_('SecBox Allowlist')]),
				E('div', { 'class': 'cbi-map-descr' }, [
					_('Manage trusted domains (incl. DDNS), local devices, and subnets that will never be blocked by SecBox.')
				])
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
					ui.addNotification(null, E('p', _('Please enter a valid domain name (e.g. home.example.com).')), 'warning');
					domInput.focus();
					return;
				}
				return callAddRule('allowlist', val, cmt).then(function (res) {
					if (res && res.ok) {
						domInput.value = '';
						cmtInput.value = '';
						ui.addNotification(null, E('p', _('Added domain "%s" to allowlist.').format(val)), 'info');
						return callRefreshDdns().then(() => fetchAll(self.page));
					}
					ui.addNotification(null, E('p', res?.error || _('Invalid format or duplicate entry.')), 'error');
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
						: E('span', { 'class': 'secbox-pill secbox-pill-muted', 'style': 'font-size: 11px;' }, [_('Pending resolution...')]);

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
					ui.addNotification(null, E('p', _('Please specify a valid IP, CIDR, Domain or MAC address.')), 'warning');
					valInput.focus();
					return;
				}
				return callAddRule('allowlist', val, cmt).then(function (res) {
					if (res && res.ok) {
						valInput.value = '';
						commentInput.value = '';
						if (domainRegex.test(val)) {
							ui.addNotification(null, E('p', _('Added domain "%s" to allowlist.').format(val)), 'info');
							return callRefreshDdns().then(() => fetchAll(1));
						}
						ui.addNotification(null, E('p', _('Added "%s" to allowlist and reloaded.').format(val)), 'info');
						return fetchAll(1);
					}
					ui.addNotification(null, E('p', res?.error || _('Invalid format or duplicate entry.')), 'error');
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
							E('span', { 'class': 'secbox-muted', 'style': 'font-size: 12px;' }, ['Page ' + self.page + ' / ' + totalPages]),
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
