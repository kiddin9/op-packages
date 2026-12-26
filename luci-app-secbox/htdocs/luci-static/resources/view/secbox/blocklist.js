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

function fmtGeoText(geo) {
	if (!geo) return '';
	const parts = [];
	if (geo.country) parts.push(geo.country);
	if (geo.city && geo.city !== geo.country) parts.push(geo.city);
	if (!parts.length && geo.code) parts.push(geo.code);
	return parts.join(' · ');
}

function isPublicIpForGeo(token) {
	if (!token || macRegex.test(token) || domainRegex.test(token)) return false;
	const bare = String(token).split('/')[0];
	if (!bare) return false;
	if (!bare.includes(':')) {
		return !/^(127\.|10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[0-1])\.|169\.254\.|0\.|22[4-9]\.|23[0-9]\.|24[0-9]\.|25[0-5]\.)/.test(bare);
	}
	const l = bare.toLowerCase();
	return !(l === '::' || l === '::1' || l.startsWith('fe80') || l.startsWith('fc') || l.startsWith('fd') || l.startsWith('ff'));
}

function geoBadge(geo, pending, value) {
	const text = fmtGeoText(geo);
	if (text) {
		return E('span', {
			'class': 'secbox-pill secbox-pill-muted',
			'style': 'margin: 0; font-weight: 400; font-size: 11.5px;'
		}, [text]);
	}
	if (pending && isPublicIpForGeo(value)) {
		return E('span', {
			'class': 'secbox-pill secbox-pill-muted secbox-pill-loading',
			'style': 'margin: 0; font-weight: 400; font-size: 11.5px;'
		}, [_('Resolving GeoIP...')]);
	}
	return '';
}

function ipWithGeoCell(value, geo, pending) {
	return E('div', { 'style': 'display: flex; align-items: center; gap: 10px; flex-wrap: wrap;' }, [
		E('span', { 'style': 'display: inline-block; min-width: 15ch;' }, [value]),
		geoBadge(geo, pending, value)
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

		const ddnsGate = secboxCommon.createRequestGate();
		const staticGate = secboxCommon.createRequestGate();
		const autoGate = secboxCommon.createRequestGate();
		let resolveTimer = null;
		let ddnsGaveUp = false;
		let geoTimer = null;
		let geoGaveUp = false;

		function hasPendingDomains() {
			const items = Array.isArray(self.ddnsData.items) ? self.ddnsData.items : [];
			return items.some(it => it.resolved && it.resolved.state === 'pending');
		}

		/* Persistent form controls: never destroyed on background table/GeoIP refreshes */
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

		const ddnsTbody = E('tbody', {});
		const ddnsCountPill = E('span', { 'class': 'secbox-pill secbox-pill-err' }, ['0']);
		const staticTbody = E('tbody', {});
		const staticCountPill = E('span', { 'class': 'secbox-pill secbox-pill-muted' }, ['0']);
		const staticPager = E('div', {});
		const autoSlot = E('div', {});

		function updatePageBanner(statusStr) {
			const domCnt = self.ddnsData.total || 0;
			const staticCnt = self.data.total || 0;
			const autoCnt = self.autoData.total || 0;
			const geoEnabled = !!(self.autoData.geo_enabled || self.data.geo_enabled || self.ddnsData.geo_enabled);
			const geoPending = !geoGaveUp && !!(self.autoData.geo_pending || self.data.geo_pending || self.ddnsData.geo_pending);
			const geoTag = !geoEnabled ? _('GeoIP tags disabled')
				: geoPending ? _('Resolving GeoIP...')
				: _('GeoIP tags enabled');
			const st = statusStr || self.autoData.service_status || self.data.service_status || self.ddnsData.service_status || '';
			if (st === 'active') {
				banner.setDefault(geoPending ? 'loading' : 'ok', _('Blocklist active: %d domain(s), %d static rule(s), %d auto-banned IP(s) in RAM (%s).').format(domCnt, staticCnt, autoCnt, geoTag));
			} else if (st === 'disabled') {
				banner.setDefault('muted', _('Service is stopped: %d domain(s) and %d static rule(s) saved; protection will enforce them after start.').format(domCnt, staticCnt));
			} else {
				banner.setDefault(geoPending ? 'loading' : 'info', _('Blocklist summary: %d domain(s), %d static rule(s), %d auto-banned IP(s) (%s).').format(domCnt, staticCnt, autoCnt, geoTag));
			}
		}
		updatePageBanner();

		function handleDeleteClick(value, btn, rowEl, mode) {
			if (btn.disabled) return;
			btn.disabled = true;
			const origText = btn.textContent;
			btn.textContent = _('Deleting...');
			if (rowEl) rowEl.style.opacity = '0.5';
			return callDelRule('blocklist', value).then(function () {
				if (mode === 'auto') {
					banner.flash('ok', _('Unblocked "%s" from RAM blocklist.').format(value));
					const curLen = (self.autoData.auto_blocked || []).length;
					const nextAutoPage = (curLen <= 1 && self.autoPage > 1) ? self.autoPage - 1 : self.autoPage;
					return fetchAuto(nextAutoPage);
				}
				banner.flash('ok', _('Deleted "%s".').format(value));
				const nextPage = (mode === 'static' && (self.data.items || []).length <= 1 && self.page > 1) ? self.page - 1 : self.page;
				return fetchAll(nextPage);
			}).catch(function (e) {
				btn.disabled = false;
				btn.textContent = origText;
				if (rowEl) rowEl.style.opacity = '';
				banner.flash('err', _('Failed to delete rule: %s').format(e?.message || e || 'error'));
			});
		}

		function scheduleGeoRefresh(attempt) {
			if (geoTimer) {
				clearTimeout(geoTimer);
				geoTimer = null;
			}
			const needDom = !!self.ddnsData.geo_pending;
			const needStatic = !!self.data.geo_pending;
			const needAuto = !!self.autoData.geo_pending;
			if (!needDom && !needStatic && !needAuto) {
				geoGaveUp = false;
				return;
			}
			if ((attempt || 1) > 4) {
				geoGaveUp = true;
				updatePageBanner();
				updateTables();
				return;
			}
			geoGaveUp = false;
			geoTimer = setTimeout(function () {
				geoTimer = null;
				if (!document.body.contains(mainContainer)) return;
				const tasks = [];
				const dTicket = needDom ? ddnsGate.next() : 0;
				const sTicket = needStatic ? staticGate.next() : 0;
				const aTicket = needAuto ? autoGate.next() : 0;
				if (needDom) tasks.push(callListRules('blocklist', 'domain', 1, 200, '').then(r => { if (r && ddnsGate.isLatest(dTicket)) self.ddnsData = r; }));
				if (needStatic) tasks.push(callListRules('blocklist', 'static', self.page, self.limit, self.search).then(r => { if (r && staticGate.isLatest(sTicket)) self.data = r; }));
				if (needAuto) tasks.push(callListRules('blocklist', 'auto', self.autoPage, self.autoLimit, '').then(r => { if (r && autoGate.isLatest(aTicket)) self.autoData = r; }));
				Promise.all(tasks).then(function () {
					if (!document.body.contains(mainContainer)) return;
					if ((needDom && !ddnsGate.isLatest(dTicket)) || (needStatic && !staticGate.isLatest(sTicket)) || (needAuto && !autoGate.isLatest(aTicket)))
						return;
					updatePageBanner();
					updateTables();
					scheduleGeoRefresh((attempt || 1) + 1);
				}).catch(() => {});
			}, 1200);
		}

		function fetchAll(p, ap) {
			self.page = p || 1;
			if (ap !== undefined) self.autoPage = ap || 1;
			const dTicket = ddnsGate.next();
			const sTicket = staticGate.next();
			const aTicket = autoGate.next();
			return Promise.all([
				callListRules('blocklist', 'domain', 1, 200, ''),
				callListRules('blocklist', 'static', self.page, self.limit, self.search),
				callListRules('blocklist', 'auto', self.autoPage, self.autoLimit, '')
			]).then(function (res) {
				if (!ddnsGate.isLatest(dTicket) || !staticGate.isLatest(sTicket) || !autoGate.isLatest(aTicket))
					return;
				self.ddnsData = res[0] || { total: 0, items: [] };
				self.data = res[1] || { total: 0, items: [] };
				self.autoData = res[2] || { total: 0, auto_blocked: [] };
				updatePageBanner();
				updateTables();
				scheduleGeoRefresh(1);
			}).catch(function () {
				if (staticGate.isLatest(sTicket))
					banner.flash('warn', _('Request timed out or failed, please retry.'));
			});
		}

		function fetchAuto(ap) {
			self.autoPage = ap || 1;
			const aTicket = autoGate.next();
			return callListRules('blocklist', 'auto', self.autoPage, self.autoLimit, '').then(function (res) {
				if (!autoGate.isLatest(aTicket)) return;
				self.autoData = res || { total: 0, auto_blocked: [] };
				updatePageBanner();
				updateAutoBlockedSection();
				scheduleGeoRefresh(1);
			}).catch(function () {
				if (autoGate.isLatest(aTicket))
					banner.flash('warn', _('Request timed out or failed, please retry.'));
			});
		}

		function schedulePendingDomainRefresh(attempt) {
			if (resolveTimer) {
				clearTimeout(resolveTimer);
				resolveTimer = null;
			}
			if (!hasPendingDomains()) {
				ddnsGaveUp = false;
				return;
			}
			if ((attempt || 1) > 6) {
				ddnsGaveUp = true;
				updateDdnsTable();
				return;
			}
			ddnsGaveUp = false;
			resolveTimer = setTimeout(function () {
				resolveTimer = null;
				if (!document.body.contains(mainContainer)) return;
				const dTicket = ddnsGate.next();
				callListRules('blocklist', 'domain', 1, 200, '').then(function (res) {
					if (!document.body.contains(mainContainer) || !ddnsGate.isLatest(dTicket)) return;
					self.ddnsData = res || { total: 0, items: [] };
					updatePageBanner();
					updateDdnsTable();
					if (hasPendingDomains()) {
						schedulePendingDomainRefresh((attempt || 1) + 1);
					}
				}).catch(() => {
					if (document.body.contains(mainContainer) && (attempt || 1) < 6) {
						schedulePendingDomainRefresh((attempt || 1) + 1);
					}
				});
			}, (attempt || 1) === 1 ? 500 : 1200);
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

		function updateDdnsTable() {
			const items = Array.isArray(self.ddnsData.items) ? self.ddnsData.items : [];
			ddnsCountPill.textContent = String(items.length);
			if (!items.length) {
				dom.content(ddnsTbody, [
					E('tr', { 'class': 'tr cbi-section-table-row' }, [
						E('td', { 'class': 'td cbi-section-table-cell secbox-muted', 'colspan': '4', 'style': 'text-align: center !important; padding: 14px !important;' }, [
							_('No blocked domains yet. Supports both static domains and DDNS.')
						])
					])
				]);
				return;
			}
			const geoMap = self.ddnsData.geo_map || {};
			dom.content(ddnsTbody, items.map(function (item, idx) {
				const ips = Array.isArray(item.resolved)
					? item.resolved
					: [].concat(item.resolved?.v4 || [], item.resolved?.v6 || []);
				const resState = item.resolved?.state || (ips.length ? 'resolved' : 'empty');
				let ipEl;
				if (ips.length) {
					ipEl = E('div', { 'style': 'display: flex; flex-wrap: wrap; gap: 4px;' },
						ips.map(ip => {
							const gTxt = fmtGeoText(geoMap[ip]);
							return E('span', { 'class': 'secbox-pill secbox-pill-err secbox-mono', 'style': 'font-size: 11px;' }, [
								gTxt ? `${ip} (${gTxt})` : ip
							]);
						}));
				} else if (resState === 'pending' && !ddnsGaveUp) {
					ipEl = E('span', { 'class': 'secbox-pill secbox-pill-muted secbox-pill-loading', 'style': 'font-size: 11px;' }, [_('Pending resolution...')]);
				} else {
					ipEl = E('span', { 'class': 'secbox-pill secbox-pill-muted', 'style': 'font-size: 11px;' }, [_('No public IP')]);
				}
				const delBtn = E('button', { 'type': 'button', 'class': 'btn cbi-button cbi-button-remove' }, [_('Delete')]);
				const tr = E('tr', { 'class': 'tr cbi-section-table-row cbi-rowstyle-' + ((idx % 2) ? 2 : 1) }, [
					E('td', { 'class': 'td cbi-section-table-cell secbox-mono', 'style': 'text-align: left !important; font-weight: 600;' }, [item.value]),
					E('td', { 'class': 'td cbi-section-table-cell', 'style': 'text-align: left !important;' }, [ipEl]),
					E('td', { 'class': 'td cbi-section-table-cell secbox-muted', 'style': 'text-align: left !important;' }, [item.comment || '-']),
					E('td', { 'class': 'td cbi-section-table-cell', 'style': 'text-align: right !important;' }, [delBtn])
				]);
				delBtn.addEventListener('click', () => handleDeleteClick(item.value, delBtn, tr, 'domain'));
				return tr;
			}));
		}

		function renderDdnsSection() {
			const addDomBtn = E('button', { 'type': 'button', 'class': 'btn cbi-button cbi-button-add', 'style': 'margin: 0;' }, [_('Add Domain')]);

			function doAddDdns() {
				if (addDomBtn.disabled) return;
				const val = domInput.value.trim();
				const cmt = cmtInput.value.trim();
				if (!val || !domainRegex.test(val)) {
					banner.flash('warn', _('Please enter a valid domain name (e.g. ads.example.com).'));
					domInput.focus();
					return;
				}
				addDomBtn.disabled = true;
				return callAddRule('blocklist', val, cmt).then(function (res) {
					if (res && res.ok) {
						domInput.value = '';
						cmtInput.value = '';
						ddnsGaveUp = false;
						banner.flash('ok', _('Added domain "%s" to blocklist.').format(val));
						return fetchAll(self.page).then(function () {
							if (res.pending) schedulePendingDomainRefresh(1);
						});
					}
					banner.flash('err', res?.error || _('Invalid format or duplicate entry.'));
				}).catch(function (e) {
					banner.flash('err', _('Failed to save rule: %s').format(e?.message || e || 'error'));
				}).finally(function () {
					addDomBtn.disabled = false;
				});
			}

			addDomBtn.addEventListener('click', doAddDdns);
			domInput.addEventListener('keydown', ev => { if (ev.key === 'Enter') doAddDdns(); });
			cmtInput.addEventListener('keydown', ev => { if (ev.key === 'Enter') doAddDdns(); });

			return E('div', { 'class': 'secbox-panel' }, [
				E('div', { 'class': 'op-card' }, [
					E('div', { 'class': 'op-card-head-row' }, [
						E('div', { 'style': 'display: flex; align-items: center; gap: 8px;' }, [
							E('div', { 'class': 'op-card-header' }, [_('Domains & DDNS')]),
							ddnsCountPill
						]),
						E('span', { 'class': 'secbox-muted', 'style': 'font-size: 12px;' }, [_('Supports DDNS · auto-refreshes every 10 min in RAM')])
					]),
					E('div', { 'class': 'op-card-body', 'style': 'padding: 12px 14px; margin-bottom: 12px;' }, [
						E('div', { 'style': 'display: grid; grid-template-columns: 2fr 2fr auto; gap: 8px; align-items: center;' }, [
							domInput,
							cmtInput,
							addDomBtn
						])
					]),
					E('div', { 'class': 'op-card-body', 'style': 'padding: 0; overflow: hidden;' }, [
						E('table', { 'class': 'table cbi-section-table' }, [
							E('thead', {}, [
								E('tr', { 'class': 'tr cbi-section-table-titles' }, [
									E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 28%; text-align: left !important;' }, [_('Domain')]),
									E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 34%; text-align: left !important;' }, [_('Resolved IPs (RAM)')]),
									E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 24%; text-align: left !important;' }, [_('Comment / Source')]),
									E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 14%; text-align: right !important;' }, [_('Action')])
								])
							]),
							ddnsTbody
						])
					])
				])
			]);
		}

		function updateStaticTable() {
			const items = Array.isArray(self.data.items) ? self.data.items : [];
			const total = self.data.total || 0;
			const totalPages = Math.max(1, Math.ceil(total / self.limit));
			staticCountPill.textContent = String(total);

			if (!items.length) {
				dom.content(staticTbody, [
					E('tr', { 'class': 'tr cbi-section-table-row' }, [
						E('td', { 'class': 'td cbi-section-table-cell secbox-muted', 'colspan': '3', 'style': 'text-align: center !important; padding: 16px !important;' }, [
							_('Currently no static blocked entries.')
						])
					])
				]);
			} else {
				dom.content(staticTbody, items.map(function (item, idx) {
					const delBtn = E('button', { 'type': 'button', 'class': 'btn cbi-button cbi-button-remove' }, [_('Delete')]);
					const tr = E('tr', { 'class': 'tr cbi-section-table-row cbi-rowstyle-' + ((idx % 2) ? 2 : 1) }, [
						E('td', { 'class': 'td cbi-section-table-cell secbox-mono', 'style': 'text-align: left !important; font-weight: 600;' }, [
							ipWithGeoCell(item.value, item.geo, !geoGaveUp && !!self.data.geo_pending)
						]),
						E('td', { 'class': 'td cbi-section-table-cell secbox-muted', 'style': 'text-align: left !important;' }, [item.comment || '-']),
						E('td', { 'class': 'td cbi-section-table-cell', 'style': 'text-align: right !important;' }, [delBtn])
					]);
					delBtn.addEventListener('click', () => handleDeleteClick(item.value, delBtn, tr, 'static'));
					return tr;
				}));
			}

			if (totalPages > 1) {
				dom.content(staticPager, [
					E('div', { 'style': 'display: flex; justify-content: space-between; align-items: center; padding: 10px 14px; border-top: 1px solid var(--border-color-low);' }, [
						E('span', { 'class': 'secbox-muted', 'style': 'font-size: 12px;' }, [_('Page %d / %d').format(self.page, totalPages)]),
						E('div', { 'style': 'display: flex; gap: 6px;' }, [
							E('button', {
								'type': 'button',
								'class': 'btn cbi-button cbi-button-neutral',
								'disabled': self.page <= 1 ? 'disabled' : null,
								'click': () => fetchAll(self.page - 1)
							}, [_('Previous')]),
							E('button', {
								'type': 'button',
								'class': 'btn cbi-button cbi-button-neutral',
								'disabled': self.page >= totalPages ? 'disabled' : null,
								'click': () => fetchAll(self.page + 1)
							}, [_('Next')])
						])
					])
				]);
			} else {
				dom.content(staticPager, []);
			}
		}

		function renderStaticGroupSection() {
			const addRuleBtn = E('button', { 'type': 'button', 'class': 'btn cbi-button cbi-button-add', 'style': 'margin: 0;' }, [_('Add Rule')]);

			function doAdd() {
				if (addRuleBtn.disabled) return;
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
				addRuleBtn.disabled = true;
				return callAddRule('blocklist', val, cmt).then(function (res) {
					if (res && res.ok) {
						valInput.value = '';
						commentInput.value = '';
						if (domainRegex.test(val)) {
							ddnsGaveUp = false;
							banner.flash('ok', _('Added domain "%s" to blocklist.').format(val));
							return fetchAll(1).then(function () {
								if (res.pending) schedulePendingDomainRefresh(1);
							});
						}
						banner.flash('ok', _('Added "%s" to blocklist and reloaded.').format(val));
						return fetchAll(1);
					}
					banner.flash('err', res?.error || _('Invalid format or duplicate entry.'));
				}).catch(function (e) {
					banner.flash('err', _('Failed to save rule: %s').format(e?.message || e || 'error'));
				}).finally(function () {
					addRuleBtn.disabled = false;
				});
			}

			addRuleBtn.addEventListener('click', doAdd);
			valInput.addEventListener('keydown', ev => { if (ev.key === 'Enter') doAdd(); });
			commentInput.addEventListener('keydown', ev => { if (ev.key === 'Enter') doAdd(); });

			return E('div', { 'class': 'secbox-panel' }, [
				E('div', { 'class': 'op-card', 'style': 'margin-bottom: 16px;' }, [
					E('div', { 'class': 'op-card-head-row' }, [
						E('div', { 'class': 'op-card-header' }, [_('Add Static IP / Subnet / MAC')])
					]),
					E('div', { 'class': 'op-card-body', 'style': 'padding: 12px 14px;' }, [
						E('div', { 'style': 'display: grid; grid-template-columns: 2fr 2fr auto; gap: 8px; align-items: center;' }, [
							valInput,
							commentInput,
							addRuleBtn
						])
					])
				]),
				E('div', { 'class': 'op-card' }, [
					E('div', { 'class': 'op-card-head-row' }, [
						E('div', { 'style': 'display: flex; align-items: center; gap: 8px;' }, [
							E('div', { 'class': 'op-card-header' }, [_('Static Blocklist Rules')]),
							staticCountPill
						]),
						E('div', { 'style': 'display: flex; align-items: center; gap: 6px;' }, [
							searchBox,
							E('button', {
								'type': 'button',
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
						E('table', { 'class': 'table cbi-section-table' }, [
							E('thead', {}, [
								E('tr', { 'class': 'tr cbi-section-table-titles' }, [
									E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 45%; text-align: left !important;' }, [_('Address / Subnet / MAC')]),
									E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 40%; text-align: left !important;' }, [_('Comment / Source')]),
									E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 15%; text-align: right !important;' }, [_('Action')])
								])
							]),
							staticTbody
						]),
						staticPager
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

		function updateAutoBlockedSection() {
			const autoList = Array.isArray(self.autoData.auto_blocked) ? self.autoData.auto_blocked : [];
			const autoTotal = self.autoData.total || autoList.length;
			if (!autoTotal && !autoList.length) {
				dom.content(autoSlot, []);
				return;
			}
			const totalAutoPages = Math.max(1, Math.ceil(autoTotal / self.autoLimit));
			const rows = [
				E('tr', { 'class': 'tr cbi-section-table-titles' }, [
					E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 45%; text-align: left !important;' }, [_('Address / Subnet / MAC')]),
					E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 40%; text-align: left !important;' }, [_('Remaining TTL')]),
					E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 15%; text-align: right !important;' }, [_('Action')])
				])
			];
			autoList.forEach(function (item, idx) {
				const unblockBtn = E('button', { 'type': 'button', 'class': 'btn cbi-button cbi-button-remove' }, [_('Unblock')]);
				const tr = E('tr', { 'class': 'tr cbi-section-table-row cbi-rowstyle-' + ((idx % 2) ? 2 : 1) }, [
					E('td', { 'class': 'td cbi-section-table-cell secbox-mono', 'style': 'text-align: left !important; font-weight: 600;' }, [
						ipWithGeoCell(item.value, item.geo, !geoGaveUp && !!self.autoData.geo_pending)
					]),
					E('td', { 'class': 'td cbi-section-table-cell secbox-muted', 'style': 'text-align: left !important;' }, [fmtRemaining(item.remaining_secs)]),
					E('td', { 'class': 'td cbi-section-table-cell', 'style': 'text-align: right !important;' }, [unblockBtn])
				]);
				unblockBtn.addEventListener('click', () => handleDeleteClick(item.value, unblockBtn, tr, 'auto'));
				rows.push(tr);
			});
			dom.content(autoSlot, [
				E('div', { 'class': 'secbox-panel' }, [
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
										'type': 'button',
										'class': 'btn cbi-button cbi-button-neutral',
										'disabled': self.autoPage <= 1 ? 'disabled' : null,
										'click': () => fetchAuto(self.autoPage - 1)
									}, [_('Previous')]),
									E('button', {
										'type': 'button',
										'class': 'btn cbi-button cbi-button-neutral',
										'disabled': self.autoPage >= totalAutoPages ? 'disabled' : null,
										'click': () => fetchAuto(self.autoPage + 1)
									}, [_('Next')])
								])
							]) : ''
						])
					])
				])
			]);
		}

		function updateTables() {
			updateDdnsTable();
			updateStaticTable();
			updateAutoBlockedSection();
		}

		dom.content(mainContainer, [
			renderHeaderSection(),
			renderDdnsSection(),
			renderStaticGroupSection(),
			autoSlot
		]);
		updateTables();
		scheduleGeoRefresh(1);
		if (hasPendingDomains()) {
			schedulePendingDomainRefresh(1);
		}
		return mainContainer;
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
