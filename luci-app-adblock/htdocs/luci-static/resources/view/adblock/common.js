'use strict';
'require baseclass';
'require fs';
'require ui';
'require uci';
'require session';

const maxListSize = 100000;
const REPORT_TABS = ['dnsreport'];
const MENU_BASE_KEY = 'adb-menu-base';
const MENU_STATE_KEY = 'adb-menu-state';
let lateLinksObserver = null;
let tcpdumpPresent = null;
let previewReportState = null;

function resetScroll() {
	if (document.body) document.body.scrollTop = 0;
	if (document.documentElement) document.documentElement.scrollTop = 0;
}

function notify(message, type) {
	document.querySelectorAll('.adblock-notification').forEach(function (node) {
		node.parentNode?.removeChild(node);
	});
	return ui.addNotification(null, E('p', message), type || 'info', 'adblock-notification');
}

function detectTcpdump() {
	if (typeof tcpdumpPresent === 'boolean')
		return Promise.resolve(tcpdumpPresent);
	return L.resolveDefault(fs.stat('/usr/sbin/tcpdump'), null).then(function (st) {
		if (st) {
			tcpdumpPresent = true;
			return true;
		}
		return L.resolveDefault(fs.stat('/usr/bin/tcpdump'), null).then(function (st2) {
			tcpdumpPresent = Boolean(st2);
			return tcpdumpPresent;
		});
	}).catch(function () {
		tcpdumpPresent = false;
		return false;
	});
}

function hasTcpdump() {
	return tcpdumpPresent === true;
}

function isAdvancedEnabled() {
	return uci.get('adblock', 'global', 'adb_advanced') === '1';
}

function isReportEnabled() {
	const cfg = uci.get('adblock', 'global', 'adb_report');
	if (cfg === '1') return true;
	if (cfg === '0') return false;
	return tcpdumpPresent === true;
}

function getHiddenTabs(forceShowReport) {
	const showReport = (typeof forceShowReport === 'boolean')
		? forceShowReport
		: ((typeof previewReportState === 'boolean') ? previewReportState : isReportEnabled());
	return showReport ? [] : REPORT_TABS.slice();
}

function adblockMenuNode(tree) {
	let node = tree;
	['admin', 'services', 'adblock'].forEach(function (name) {
		node = (node && node.children) ? node.children[name] : null;
	});
	return node || null;
}

function hideMenuEntries(hidden) {
	const state = hidden.join(',');
	return ui.menu.load().then(function (tree) {
		if (!L.isObject(tree) || !L.isObject(tree.children))
			return;

		const cached = session.getLocalData('menu');
		let base = session.getLocalData(MENU_BASE_KEY);

		if (!L.isObject(cached) || !L.isObject(base)) {
			base = JSON.parse(JSON.stringify(tree));
			session.setLocalData(MENU_BASE_KEY, base);
		}

		if (L.isObject(cached) && session.getLocalData(MENU_STATE_KEY) === state)
			return;

		const filtered = JSON.parse(JSON.stringify(base));
		const root = adblockMenuNode(filtered);

		if (root && L.isObject(root.children)) {
			hidden.forEach(function (name) {
				if (root.children[name])
					root.children[name].satisfied = false;
			});
		}

		ui.menu.menu = filtered;
		session.setLocalData('menu', filtered);
		session.setLocalData(MENU_STATE_KEY, state);
	}).catch(function () { });
}

function hideTabLinks(hidden) {
	const allTargets = {};
	REPORT_TABS.forEach(function (name) {
		allTargets[L.url('admin', 'services', 'adblock', name)] = hidden.indexOf(name) !== -1;
	});

	document.querySelectorAll('a[href]').forEach(function (link) {
		if (link.closest('#view') || !(link.pathname in allTargets))
			return;

		const el = link.closest('li') || link;
		if (allTargets[link.pathname]) {
			el.style.setProperty('display', 'none', 'important');
		} else {
			el.style.removeProperty('display');
		}
	});
}

function watchLateLinks() {
	if (lateLinksObserver || typeof MutationObserver === 'undefined' || !document.body)
		return;

	let queued = false;
	lateLinksObserver = new MutationObserver(function () {
		if (queued)
			return;
		queued = true;
		window.setTimeout(function () {
			queued = false;
			hideTabLinks(getHiddenTabs());
		}, 100);
	});
	lateLinksObserver.observe(document.body, { childList: true, subtree: true });
}

function syncNav(showReport) {
	if (typeof showReport === 'boolean') {
		previewReportState = showReport;
		const hidden = getHiddenTabs(showReport);
		hideTabLinks(hidden);
		watchLateLinks();
		return hideMenuEntries(hidden);
	}
	previewReportState = null;
	return Promise.all([
		uci.load('adblock'),
		detectTcpdump()
	]).then(function () {
		const hidden = getHiddenTabs();
		hideTabLinks(hidden);
		watchLateLinks();
		return hideMenuEntries(hidden);
	}).catch(function () { });
}

function refreshTabVisibility() {
	uci.unload('adblock');
	return syncNav();
}

function renderHiddenPage(title) {
	return E('div', { 'class': 'cbi-map' }, [
		E('style', {}, '.cbi-page-actions { display: none !important; }'),
		E('h2', {}, title),
		E('div', { 'class': 'cbi-section' }, [
			E('p', {}, _('DNS Report is currently disabled. Enable DNS Report in Overview > General Settings and click Save & Apply to view statistics.')),
			E('p', {}, E('a', {
				'class': 'btn cbi-button cbi-button-action',
				'href': L.url('admin', 'services', 'adblock', 'overview')
			}, _('Open Overview')))
		])
	]);
}

function parseDomainList(raw) {
	const lines = raw.split('\n');
	const out = [];
	const seen = new Set();
	const domRe = /^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]([a-z0-9-]*[a-z0-9])?$/;

	for (let i = 0; i < lines.length; i++) {
		const line = lines[i].trim();
		if (!line) continue;
		if (line.startsWith('#')) {
			out.push(line);
			continue;
		}
		let token = line.replace(/\s+#.*$/, '').trim();
		if (token.startsWith('||')) {
			token = token.slice(2).split('^')[0];
		} else if (/^https?:\/\//i.test(token)) {
			token = token.replace(/^https?:\/\//i, '').split(/[/?#:]/)[0];
		} else if (/^(0\.0\.0\.0|127\.0\.0\.1|::1?|::0)\s+/.test(token)) {
			token = token.split(/\s+/)[1] || '';
		}
		token = token.replace(/^(\*\.|\+\.|\.+)/, '').replace(/\.+$/, '').toLowerCase();
		if (!token || token.length > 253 || !domRe.test(token)) {
			return { error: _('Invalid domain on line %d: %s').format(i + 1, line) };
		}
		if (!seen.has(token)) {
			seen.add(token);
			out.push(token);
		}
	}
	return { content: out.length ? (out.join('\n') + '\n') : '' };
}

function countActiveEntries(text) {
	let cnt = 0;
	(text || '').split('\n').forEach(function (line) {
		const t = line.trim();
		if (t && !t.startsWith('#')) cnt++;
	});
	return cnt;
}

syncNav();

function createListView(opts) {
	let notMsg = false;
	const parser = opts.parse || parseDomainList;

	function saveList(applyNow) {
		const ta = document.getElementById('adb_list_editor');
		const raw = (ta ? ta.value : '').replace(/\r\n?/g, '\n');
		const parsed = parser(raw);
		if (parsed.error) {
			resetScroll();
			notify(parsed.error, 'warning');
			return Promise.resolve();
		}
		const out = parsed.content;
		return fs.write(opts.file, out).then(function () {
			if (ta) ta.value = out;
			const cntEl = document.getElementById('adb_list_cnt');
			if (cntEl) cntEl.textContent = _('Active entries: %d').format(countActiveEntries(out));
			resetScroll();
			const enabled = uci.get('adblock', 'global', 'adb_enabled') === '1';
			if (applyNow && enabled && opts.applyAction) {
				return L.resolveDefault(fs.exec_direct('/etc/init.d/adblock', [opts.applyAction]), '').then(function () {
					notify(_(opts.appliedMsg), 'info');
				});
			}
			if (!notMsg) {
				notMsg = true;
				notify(_(opts.savedMsg), 'info');
			}
		}).catch(function (e) {
			resetScroll();
			notify(_('Unable to save modifications: %s').format(e.message), 'error');
		});
	}

	return L.view.extend({
		load: function () {
			return Promise.all([
				L.resolveDefault(fs.stat(opts.file), null).then(function (stat) {
					if (!stat) {
						const init = opts.initial || '';
						return fs.write(opts.file, init).then(() => [{ size: init.length }, init]);
					}
					return Promise.all([
						Promise.resolve(stat),
						L.resolveDefault(fs.read_direct(opts.file), '')
					]);
				}),
				uci.load('adblock').catch(() => 0),
				detectTcpdump()
			]);
		},

		render: function (res) {
			const listData = res[0] || [{ size: 0 }, ''];
			const content = listData[1] || '';
			const tooBig = (listData[0]?.size || 0) >= maxListSize;

			syncNav();
			if (tooBig) {
				resetScroll();
				notify(_(opts.tooBigMsg), 'error');
			}

			const countBadge = E('span', {
				'id': 'adb_list_cnt',
				'style': 'font-size:.85em;color:GrayText;font-variant-numeric:tabular-nums;'
			}, [_('Active entries: %d').format(countActiveEntries(content))]);

			const descrEl = E('div', {
				'style': 'display:flex;justify-content:space-between;align-items:baseline;gap:1em;flex-wrap:wrap;margin-bottom:.5em;'
			}, [
				E('span', {}, [_(opts.descr)]),
				countBadge
			]);

			return E('div', { 'class': 'cbi-map' }, [
				E('h2', {}, [_(opts.title)]),
				E('div', { 'class': 'cbi-section' }, [
					E('div', { 'class': 'cbi-section-descr' }, [descrEl]),
					E('textarea', {
						'id': 'adb_list_editor',
						'class': 'cbi-input-textarea',
						'style': 'width:100%!important;padding:8px;font-family:monospace;line-height:1.45;box-sizing:border-box;',
						'spellcheck': 'false',
						'wrap': 'off',
						'rows': 22,
						'placeholder': opts.placeholder || '',
						'readonly': tooBig ? 'readonly' : null,
						'input': function (ev) {
							notMsg = false;
							countBadge.textContent = _('Active entries: %d').format(countActiveEntries(ev.target.value));
						}
					}, [content])
				])
			]);
		},

		handleSave: function () {
			return saveList(false);
		},

		handleSaveApply: function () {
			return saveList(true);
		},

		handleReset: null
	});
}

return baseclass.extend({
	notify: notify,
	detectTcpdump: detectTcpdump,
	hasTcpdump: hasTcpdump,
	isAdvancedEnabled: isAdvancedEnabled,
	isReportEnabled: isReportEnabled,
	syncNav: syncNav,
	refreshTabVisibility: refreshTabVisibility,
	renderHiddenPage: renderHiddenPage,
	createListView: createListView
});
