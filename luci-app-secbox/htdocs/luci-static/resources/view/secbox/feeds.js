'use strict';
'require dom';
'require view';
'require fs';
'require ui';
'require view.secbox.common as secboxCommon';

if (!document.getElementById('secbox-theme-css')) {
	document.head.appendChild(E('link', {
		'id': 'secbox-theme-css',
		'rel': 'stylesheet',
		'type': 'text/css',
		'href': L.resource('view/secbox/custom.css') + '?v=26126'
	}));
}

const CUSTOM_FEEDS_PATH = '/etc/secbox/secbox.custom.feeds';
const DEFAULT_FEEDS_PATH = '/etc/secbox/secbox.feeds';
const NAME_RE = /^[a-z0-9]{3,15}$/;
const URL_RE = /^https?:\/\/[A-Za-z0-9._~:\/?#=@!*+,;%&\[\]{}-]+$/;
const CHAIN_SET = { 'in': true, 'out': true, 'inout': true };

function validateUploadedFeeds(obj) {
	if (!obj || typeof obj !== 'object' || Array.isArray(obj)) return false;
	const keys = Object.keys(obj);
	if (!keys.length) return false;
	for (let i = 0; i < keys.length; i++) {
		const k = keys[i];
		const f = obj[k];
		if (!NAME_RE.test(k) || !f || typeof f !== 'object' || Array.isArray(f)) return false;
		if (f.chain && !CHAIN_SET[f.chain]) return false;
		if (!f.url_4 && !f.url_6) return false;
		if ((f.url_4 && !URL_RE.test(f.url_4)) || (f.url_6 && !URL_RE.test(f.url_6))) return false;
		if (f.flag && !FLAG_RE.test(f.flag)) return false;
	}
	return true;
}
const FLAG_RE = /^(?:(?:gz|tcp|udp|[0-9]+(?:-[0-9]+)?)(?:\s+(?:gz|tcp|udp|[0-9]+(?:-[0-9]+)?))*)?$/;

function saveCustomFeeds(obj) {
	const keys = Object.keys(obj || {});
	if (!keys.length) {
		return fs.write(CUSTOM_FEEDS_PATH, '');
	}
	return fs.write(CUSTOM_FEEDS_PATH, JSON.stringify(obj, null, 4) + '\n');
}

function chainBadge(chain) {
	if (chain === 'out') {
		return E('span', { 'class': 'secbox-pill secbox-pill-warn', 'style': 'font-size: 11px;' }, [_('Outbound')]);
	}
	if (chain === 'inout') {
		return E('span', { 'class': 'secbox-pill secbox-pill-info', 'style': 'font-size: 11px;' }, [_('Inbound & Outbound')]);
	}
	return E('span', { 'class': 'secbox-pill secbox-pill-ok', 'style': 'font-size: 11px;' }, [_('Inbound')]);
}

function urlRow(tag, url) {
	if (!url) return '';
	return E('div', { 'style': 'display: flex; align-items: center; gap: 6px; min-width: 0; margin-bottom: 3px;' }, [
		E('span', { 'class': 'secbox-pill secbox-pill-muted secbox-mono', 'style': 'font-size: 10.5px; flex-shrink: 0;' }, [tag]),
		E('span', {
			'class': 'secbox-mono secbox-muted',
			'style': 'font-size: 12px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; display: block; min-width: 0;',
			'title': url
		}, [url])
	]);
}

return view.extend({
	feeds: {},
	search: '',
	editingKey: null,

	load: function () {
		return L.resolveDefault(fs.read_direct(CUSTOM_FEEDS_PATH, 'json'), null);
	},

	render: function (loaded) {
		this.feeds = (loaded && typeof loaded === 'object' && !Array.isArray(loaded)) ? loaded : {};
		const self = this;
		const mainContainer = E('div', { 'class': 'cbi-map secbox-view secbox-view-split' });
		const banner = secboxCommon.createPageBanner('margin: 10px 0 0 0;');

		function updateFeedsBanner() {
			const cnt = Object.keys(self.feeds || {}).length;
			if (cnt > 0) {
				banner.setDefault('ok', _('Custom feeds active: %d custom feed(s) defined in /etc/secbox/secbox.custom.feeds. Select them in Settings → Feeds & GeoIP.').format(cnt));
			} else {
				banner.setDefault('info', _('Using built-in default threat feeds (no custom overrides configured). Add a feed below or click "Import Defaults" to customize.'));
			}
		}
		updateFeedsBanner();

		function renderHeaderSection() {
			return E('div', { 'class': 'secbox-panel' }, [
				E('h2', { 'name': 'content' }, [_('Custom Feeds')]),
				E('div', { 'class': 'cbi-map-descr', 'style': 'margin-bottom: 0;' }, [
					_('Add, edit, or import custom remote threat feeds (/etc/secbox/secbox.custom.feeds). Clear all entries to revert to built-in default feeds.')
				]),
				banner.el
			]);
		}

		function renderFormSection() {
			const isEdit = !!(self.editingKey && self.feeds[self.editingKey]);
			const cur = isEdit ? self.feeds[self.editingKey] : {};

			const nameInput = E('input', {
				'type': 'text',
				'class': 'cbi-input-text',
				'style': 'width: 100%;',
				'value': isEdit ? self.editingKey : '',
				'placeholder': _('e.g. myfeed (3-15 lowercase a-z0-9)')
			});
			const chainSelect = E('select', { 'class': 'cbi-input-select', 'style': 'width: 100%;' }, [
				E('option', { 'value': 'in', 'selected': (!cur.chain || cur.chain === 'in') ? 'selected' : null }, [_('Inbound')]),
				E('option', { 'value': 'out', 'selected': cur.chain === 'out' ? 'selected' : null }, [_('Outbound')]),
				E('option', { 'value': 'inout', 'selected': cur.chain === 'inout' ? 'selected' : null }, [_('Inbound & Outbound')])
			]);
			const descrInput = E('input', {
				'type': 'text',
				'class': 'cbi-input-text',
				'style': 'width: 100%;',
				'value': cur.descr || '',
				'placeholder': _('Short description (5-30 chars)')
			});
			const url4Input = E('input', {
				'type': 'text',
				'class': 'cbi-input-text',
				'style': 'width: 100%;',
				'value': cur.url_4 || '',
				'placeholder': 'https://example.com/blocklist-v4.txt'
			});
			const url6Input = E('input', {
				'type': 'text',
				'class': 'cbi-input-text',
				'style': 'width: 100%;',
				'value': cur.url_6 || '',
				'placeholder': _('Optional IPv6 feed URL (https://...)')
			});
			const flagInput = E('input', {
				'type': 'text',
				'class': 'cbi-input-text',
				'style': 'width: 100%;',
				'value': cur.flag || '',
				'placeholder': _('Optional flags: e.g. gz, tcp 80 443')
			});

			function fieldBox(label, control) {
				return E('div', { 'style': 'display: flex; flex-direction: column; gap: 4px; min-width: 0;' }, [
					E('label', { 'style': 'font-size: 12px; font-weight: 600; color: var(--text-color-medium);' }, [label]),
					control
				]);
			}

			function doSubmit() {
				const name = nameInput.value.trim().toLowerCase();
				const chain = chainSelect.value;
				const descr = descrInput.value.trim();
				const url_4 = url4Input.value.trim();
				const url_6 = url6Input.value.trim();
				const flag = flagInput.value.trim();

				if (!NAME_RE.test(name)) {
					banner.flash('warn', _('Feed Name must be 3-15 lowercase letters or digits.'));
					nameInput.focus();
					return;
				}
				if (!descr || descr.length < 5 || descr.length > 30) {
					banner.flash('warn', _('Description must be 5-30 characters.'));
					descrInput.focus();
					return;
				}
				if (!url_4 && !url_6) {
					banner.flash('warn', _('Please provide at least one URLv4 or URLv6.'));
					url4Input.focus();
					return;
				}
				if ((url_4 && !URL_RE.test(url_4)) || (url_6 && !URL_RE.test(url_6))) {
					banner.flash('err', _('Protocol/URL format not supported'));
					return;
				}
				if (flag && !FLAG_RE.test(flag)) {
					banner.flash('err', _('Flag not supported'));
					flagInput.focus();
					return;
				}
				if ((!isEdit || name !== self.editingKey) && self.feeds[name]) {
					banner.flash('warn', _('Feed "%s" already exists.').format(name));
					nameInput.focus();
					return;
				}

				const entry = {
					rule: cur.rule || 'feed 1',
					chain: chain,
					descr: descr
				};
				if (url_4) entry.url_4 = url_4;
				if (url_6) entry.url_6 = url_6;
				if (flag) entry.flag = flag;

				if (isEdit && name !== self.editingKey) {
					delete self.feeds[self.editingKey];
				}
				self.feeds[name] = entry;
				self.editingKey = null;

				return saveCustomFeeds(self.feeds).then(function () {
					banner.flash('ok', isEdit ? _('Updated feed "%s".').format(name) : _('Added feed "%s".').format(name));
					renderContainer();
				}).catch(function (e) {
					banner.flash('err', _('Failed to save custom feeds: %s').format(e.message));
				});
			}

			return E('div', { 'class': 'secbox-panel' }, [
				E('div', { 'class': 'op-card' }, [
					E('div', { 'class': 'op-card-head-row' }, [
						E('div', { 'class': 'op-card-header' }, [
							isEdit ? _('Edit Feed: %s').format(self.editingKey) : _('Add Custom Feed')
						]),
						E('span', { 'class': 'secbox-muted', 'style': 'font-size: 12px;' }, [
							_('Saved feeds appear in Settings → Feeds & Geo')
						])
					]),
					E('div', { 'class': 'op-card-body', 'style': 'padding: 14px 16px;' }, [
						E('div', { 'style': 'display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 12px; margin-bottom: 12px;' }, [
							fieldBox(_('Feed Name'), nameInput),
							fieldBox(_('Chain'), chainSelect),
							fieldBox(_('Description'), descrInput)
						]),
						E('div', { 'style': 'display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 12px; margin-bottom: 12px;' }, [
							fieldBox(_('URLv4'), url4Input),
							fieldBox(_('URLv6'), url6Input),
							fieldBox(_('Flag'), flagInput)
						]),
						E('div', { 'style': 'display: flex; justify-content: flex-end; gap: 8px;' }, [
							isEdit ? E('button', {
								'class': 'btn cbi-button cbi-button-neutral',
								'click': function () {
									self.editingKey = null;
									renderContainer();
								}
							}, [_('Cancel')]) : '',
							E('button', {
								'class': 'btn cbi-button cbi-button-add',
								'click': doSubmit
							}, [isEdit ? _('Save Changes') : _('Add Feed')])
						])
					])
				])
			]);
		}

		function renderTableSection() {
			const allKeys = Object.keys(self.feeds).sort();
			const q = self.search.trim().toLowerCase();
			const filteredKeys = q ? allKeys.filter(k => {
				const f = self.feeds[k] || {};
				return k.toLowerCase().includes(q) ||
					(f.descr || '').toLowerCase().includes(q) ||
					(f.url_4 || '').toLowerCase().includes(q) ||
					(f.url_6 || '').toLowerCase().includes(q);
			}) : allKeys;

			const searchBox = E('input', {
				'type': 'text',
				'class': 'cbi-input-text',
				'placeholder': _('Search feeds...'),
				'value': self.search,
				'style': 'width: 180px !important; height: 30px; min-height: 30px; font-size: 12.5px;',
				'input': function () {
					self.search = this.value;
					const tbody = mainContainer.querySelector('#secbox-feeds-tbody');
					if (tbody) dom.content(tbody, buildRows(filteredList(this.value)));
				}
			});

			function filteredList(query) {
				const ql = (query || '').trim().toLowerCase();
				if (!ql) return allKeys;
				return allKeys.filter(k => {
					const f = self.feeds[k] || {};
					return k.toLowerCase().includes(ql) ||
						(f.descr || '').toLowerCase().includes(ql) ||
						(f.url_4 || '').toLowerCase().includes(ql) ||
						(f.url_6 || '').toLowerCase().includes(ql);
				});
			}

			function buildRows(keys) {
				if (!keys.length) {
					return [E('tr', { 'class': 'tr cbi-section-table-row cbi-rowstyle-1' }, [
						E('td', { 'class': 'td cbi-section-table-cell secbox-muted', 'colspan': '4', 'style': 'text-align: center !important; padding: 18px !important;' }, [
							allKeys.length === 0
								? _('No custom feeds configured — built-in default feeds are active. Add a feed above or click "Import Defaults" to customize.')
								: _('No feeds match your search.')
						])
					])];
				}
				return keys.map(function (k, idx) {
					const f = self.feeds[k] || {};
					return E('tr', { 'class': 'tr cbi-section-table-row cbi-rowstyle-' + ((idx % 2) ? 2 : 1) }, [
						E('td', { 'class': 'td cbi-section-table-cell', 'style': 'text-align: left !important; vertical-align: middle;' }, [
							E('div', { 'class': 'secbox-mono', 'style': 'font-weight: 600; margin-bottom: 4px;' }, [k]),
							chainBadge(f.chain || 'in')
						]),
						E('td', { 'class': 'td cbi-section-table-cell', 'style': 'text-align: left !important; vertical-align: middle; max-width: 0;' }, [
							urlRow('v4', f.url_4),
							urlRow('v6', f.url_6)
						]),
						E('td', { 'class': 'td cbi-section-table-cell', 'style': 'text-align: left !important; vertical-align: middle;' }, [
							E('div', { 'style': 'font-size: 13px; margin-bottom: 3px;' }, [f.descr || '-']),
							f.flag ? E('span', { 'class': 'secbox-pill secbox-pill-info secbox-mono', 'style': 'font-size: 11px;' }, [f.flag]) : ''
						]),
						E('td', { 'class': 'td cbi-section-table-cell', 'style': 'text-align: right !important; vertical-align: middle; white-space: nowrap;' }, [
							E('button', {
								'class': 'btn cbi-button cbi-button-neutral',
								'style': 'margin-right: 6px;',
								'click': function () {
									self.editingKey = k;
									renderContainer();
									mainContainer.scrollIntoView({ behavior: 'smooth', block: 'start' });
								}
							}, [_('Edit')]),
							E('button', {
								'class': 'btn cbi-button cbi-button-remove',
								'click': function () {
									delete self.feeds[k];
									if (self.editingKey === k) self.editingKey = null;
									return saveCustomFeeds(self.feeds).then(function () {
										banner.flash('ok', _('Deleted feed "%s".').format(k));
										renderContainer();
									});
								}
							}, [_('Delete')])
						])
					]);
				});
			}

			return E('div', { 'class': 'secbox-panel' }, [
				E('div', { 'class': 'op-card' }, [
					E('div', { 'class': 'op-card-head-row', 'style': 'flex-wrap: wrap;' }, [
						E('div', { 'style': 'display: flex; align-items: center; gap: 8px;' }, [
							E('div', { 'class': 'op-card-header' }, [_('Custom Feeds List')]),
							E('span', { 'class': 'secbox-pill secbox-pill-info' }, [String(allKeys.length)])
						]),
						E('div', { 'class': 'secbox-toolbar' }, [
							searchBox,
							E('button', {
								'id': 'btnCreate',
								'class': 'btn cbi-button cbi-button-neutral',
								'click': function () {
									return fs.read_direct(DEFAULT_FEEDS_PATH, 'json').then(function (defaults) {
										if (!defaults || typeof defaults !== 'object') return;
										self.feeds = Object.assign({}, defaults, self.feeds);
										return saveCustomFeeds(self.feeds).then(function () {
											banner.flash('ok', _('Imported built-in default feeds into custom list.'));
											renderContainer();
										});
									});
								}
							}, [_('Import Defaults')]),
							E('button', {
								'id': 'btnUpload',
								'class': 'btn cbi-button cbi-button-neutral',
								'click': function () {
									return ui.uploadFile(CUSTOM_FEEDS_PATH).then(function () {
										return L.resolveDefault(fs.read_direct(CUSTOM_FEEDS_PATH, 'json'), null).then(function (data) {
											if (validateUploadedFeeds(data)) {
												self.feeds = data;
												self.editingKey = null;
												banner.flash('ok', _('Uploaded custom feed file.'));
												renderContainer();
												return;
											}
											return saveCustomFeeds(self.feeds).then(function () {
												banner.flash('err', _('Upload of the custom feed file failed.'));
											});
										});
									}).catch(function () {});
								}
							}, [_('Upload')]),
							allKeys.length > 0 ? E('button', {
								'id': 'btnDownload',
								'class': 'btn cbi-button cbi-button-neutral',
								'click': function () {
									return fs.read_direct(CUSTOM_FEEDS_PATH, 'blob').then(function (blob) {
										const url = window.URL.createObjectURL(blob);
										const d = new Date();
										const name = 'secbox.custom.feeds_%04d-%02d-%02d.json'.format(d.getFullYear(), d.getMonth() + 1, d.getDate());
										const link = E('a', { 'style': 'display:none', 'href': url, 'download': name });
										document.body.appendChild(link);
										link.click();
										document.body.removeChild(link);
										window.URL.revokeObjectURL(url);
									}).catch(function () {});
								}
							}, [_('Download')]) : '',
							allKeys.length > 0 ? E('button', {
								'id': 'btnClear',
								'class': 'btn cbi-button cbi-button-remove',
								'click': function () {
									self.feeds = {};
									self.editingKey = null;
									return saveCustomFeeds({}).then(function () {
										banner.flash('ok', _('Cleared custom feeds and reverted to defaults.'));
										renderContainer();
									});
								}
							}, [_('Clear All')]) : ''
						])
					]),
					E('div', { 'class': 'op-card-body', 'style': 'padding: 0; overflow: hidden;' }, [
						E('table', { 'class': 'table cbi-section-table', 'style': 'table-layout: fixed; width: 100%;' }, [
							E('thead', {}, [
								E('tr', { 'class': 'tr cbi-section-table-titles' }, [
									E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 18%; text-align: left !important;' }, [_('Feed Name')]),
									E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 40%; text-align: left !important;' }, [_('URLs')]),
									E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 26%; text-align: left !important;' }, [_('Description & Flags')]),
									E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width: 16%; text-align: right !important;' }, [_('Action')])
								])
							]),
							E('tbody', { 'id': 'secbox-feeds-tbody' }, buildRows(filteredKeys))
						])
					])
				])
			]);
		}

		function renderContainer() {
			updateFeedsBanner();
			dom.content(mainContainer, [
				renderHeaderSection(),
				renderFormSection(),
				renderTableSection()
			]);
		}

		renderContainer();
		return mainContainer;
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
