'use strict';
'require baseclass';
'require ui';
'require session';

var tabs = [ 'dns', 'node', 'route', 'api' ];

var MENU_BASE_KEY = 'daeu-menu-base';
var MENU_STATE_KEY = 'daeu-menu-state';

function daeuMenuNode(tree) {
	var node = tree;

	[ 'admin', 'services', 'daeuniverse' ].forEach(function(name) {
		node = (node && node.children) ? node.children[name] : null;
	});

	return node || null;
}

function hideMenuEntries(hidden) {
	var state = hidden.join(',');

	return ui.menu.load().then(function(tree) {
		if (!L.isObject(tree) || !L.isObject(tree.children))
			return;

		var cached = session.getLocalData('menu');
		var base = session.getLocalData(MENU_BASE_KEY);

		if (!L.isObject(cached) || !L.isObject(base)) {
			base = JSON.parse(JSON.stringify(tree));
			session.setLocalData(MENU_BASE_KEY, base);
		}

		if (L.isObject(cached) && session.getLocalData(MENU_STATE_KEY) === state)
			return;

		var filtered = JSON.parse(JSON.stringify(base));
		var root = daeuMenuNode(filtered);

		if (root && L.isObject(root.children)) {
			hidden.forEach(function(name) {
				if (root.children[name])
					root.children[name].satisfied = false;
			});
		}

		ui.menu.menu = filtered;

		session.setLocalData('menu', filtered);
		session.setLocalData(MENU_STATE_KEY, state);
	}).catch(function() {});
}

function hideTabLinks(hidden) {
	var allTargets = {};
	tabs.forEach(function(name) {
		allTargets[L.url('admin', 'services', 'daeuniverse', name)] = hidden.indexOf(name) !== -1;
	});

	document.querySelectorAll('a[href]').forEach(function(link) {
		if (link.closest('#view') || !(link.pathname in allTargets))
			return;

		var el = link.closest('li') || link;
		if (allTargets[link.pathname]) {
			el.style.setProperty('display', 'none', 'important');
		} else {
			el.style.removeProperty('display');
		}
	});
}

var lateLinks = null;

function watchLateLinks() {
	if (lateLinks || !window.MutationObserver)
		return;

	var queued = false;

	lateLinks = new MutationObserver(function() {
		if (queued)
			return;

		queued = true;

		window.setTimeout(function() {
			queued = false;
			hideTabLinks(currentHidden);
		}, 100);
	});

	lateLinks.observe(document.body, { childList: true, subtree: true });
}

var currentHidden = [];
function update(hidden) {
	currentHidden = hidden;
	hideTabLinks(hidden);
	watchLateLinks();
	return hideMenuEntries(hidden);
}

return baseclass.extend({ tabs: tabs, update: update });
