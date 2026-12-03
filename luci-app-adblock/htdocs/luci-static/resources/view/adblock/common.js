'use strict';
'require baseclass';
'require fs';
'require ui';
'require uci';
'require session';

const maxListSize = 100000;
const ADVANCED_TABS = ['dnsreport'];
const MENU_BASE_KEY = 'adb-menu-base';
const MENU_STATE_KEY = 'adb-menu-state';
let lateLinksObserver = null;

function resetScroll() {
	document.body.scrollTop = document.documentElement.scrollTop = 0;
}

function notify(message, type) {
	document.querySelectorAll('.adblock-notification').forEach(function (node) {
		node.parentNode?.removeChild(node);
	});
	return ui.addNotification(null, E('p', message), type || 'info', 'adblock-notification');
}

function isAdvancedEnabled() {
	return uci.get('adblock', 'global', 'adb_advanced') === '1';
}

function getHiddenTabs(forceShow) {
	const adv = (typeof forceShow === 'boolean') ? forceShow : isAdvancedEnabled();
	return adv ? [] : ADVANCED_TABS.slice();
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
	ADVANCED_TABS.forEach(function (name) {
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

function syncNav(show) {
	if (typeof show === 'boolean') {
		const hidden = getHiddenTabs(show);
		hideTabLinks(hidden);
		watchLateLinks();
		return hideMenuEntries(hidden);
	}
	return uci.load('adblock').then(function () {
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
			E('p', {}, _('This page belongs to the advanced mode. Enable Advanced Settings in Overview to use it.')),
			E('p', {}, E('a', {
				'class': 'btn cbi-button cbi-button-action',
				'href': L.url('admin', 'services', 'adblock', 'overview')
			}, _('Open Overview')))
		])
	]);
}

syncNav();

function createListView(opts) {
	let notMsg = false;

	function saveList(applyNow) {
		const raw = (document.querySelector('textarea').value || '').replace(/\r\n?/g, '\n');
		let out = '';
		if (opts.parse) {
			const parsed = opts.parse(raw);
			if (parsed.error) {
				resetScroll();
				notify(parsed.error, 'warning');
				return Promise.resolve();
			}
			out = parsed.content;
		} else {
			const val = raw.trim().toLowerCase().replace(/[^a-z0-9.\-# \n]/g, '');
			out = val ? (val + '\n') : '';
		}
		return fs.write(opts.file, out).then(function () {
			document.querySelector('textarea').value = out;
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
				uci.load('adblock').catch(() => 0)
			]);
		},

		render: function (res) {
			const listData = res[0] || [{ size: 0 }, ''];
			const tooBig = (listData[0]?.size || 0) >= maxListSize;

			syncNav();
			if (tooBig) {
				resetScroll();
				notify(_(opts.tooBigMsg), 'error');
			}
			return E('div', { 'class': 'cbi-section cbi-section-descr' }, [
				E('p', _(opts.descr)),
				E('textarea', {
					'style': 'width: 100% !important; padding: 5px; font-family: monospace; margin-top: .4em',
					'spellcheck': 'false',
					'wrap': 'off',
					'rows': 22,
					'placeholder': opts.placeholder || '',
					'readonly': tooBig ? 'readonly' : null,
					'input': function () { notMsg = false; }
				}, [listData[1] || ''])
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
	isAdvancedEnabled: isAdvancedEnabled,
	syncNav: syncNav,
	refreshTabVisibility: refreshTabVisibility,
	renderHiddenPage: renderHiddenPage,
	createListView: createListView
});
