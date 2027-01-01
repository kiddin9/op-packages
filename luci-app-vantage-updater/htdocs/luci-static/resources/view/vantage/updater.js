'use strict';
'require view';
'require rpc';
'require poll';
'require dom';

/* System -> Vantage Updates (luci-app-vantage-updater): opt-in two-step
   updater for installed Vantage packages. Step 1 refreshes repository
   indexes and compares installed vs available versions (read-only on
   installed packages). Step 2 upgrades only the allowlisted installed
   Vantage packages after explicit confirmation. All DOM is built via E()
   with array text children; never innerHTML. */

var callStatus = rpc.declare({ object: 'luci.vantage.updater', method: 'status', reject: true });
var callCheck = rpc.declare({ object: 'luci.vantage.updater', method: 'check', reject: true });
var callUpgrade = rpc.declare({ object: 'luci.vantage.updater', method: 'upgrade', params: [ 'confirmation' ], reject: true });

var INSTALL_GUIDE = 'https://github.com/anothaDev/luci-theme-vantage/blob/main/docs/INSTALL.md#signed-repository';
var POLL_S = 2;

var cssPromise = null;
function loadCss() {
	if (cssPromise) return cssPromise;
	if (!('adoptedStyleSheets' in document) || typeof CSSStyleSheet !== 'function') return (cssPromise = Promise.resolve());
	var sheet = new CSSStyleSheet();
	document.adoptedStyleSheets = document.adoptedStyleSheets.concat([ sheet ]);
	cssPromise = fetch(L.resource('vantage/updater.css') + '?v=' + L.env.resource_version).then(function(r) { return r.ok ? r.text() : ''; })
		.then(function(text) {
			sheet.replaceSync(text);
			if (window.vantageText) window.vantageText.adopt(sheet);
		})
		.catch(function() {});
	return cssPromise;
}

function fmtTime(epoch) {
	if (typeof epoch !== 'number' || !isFinite(epoch) || epoch <= 0) return '';
	try { return new Date(epoch * 1000).toLocaleString(); } catch (e) { return ''; }
}

function errorText(code) {
	if (code === 'busy') return _('Another check or upgrade is already running.');
	if (code === 'no_manager') return _('Neither apk nor opkg was found on this device.');
	if (code === 'state_dir') return _('Could not prepare the updater state directory.');
	if (code === 'check_required') return _('Check for updates first before upgrading.');
	if (code === 'up_to_date') return _('All installed Vantage packages are already up to date.');
	if (code === 'update_failed') return _('Could not refresh package lists. See the log below for details.');
	if (code === 'signature_failed') return _('A package repository failed signature verification. Check the log and repository keys before trying again.');
	if (code === 'query_failed') return _('Could not compare installed packages with the Vantage repository. Check the package lists and try again.');
	if (code === 'upgrade_failed') return _('The upgrade exited with an error. See the log below for details.');
	if (code === 'partial_upgrade') return _('Some packages did not reach the versions shown. Reload the page and check for updates again.');
	if (code === 'no_change') return _('The package manager finished without upgrading the selected packages. See the log below for details.');
	if (code === 'unconfirmed') return _('The upgrade ended without a saved result. Look at the installed versions below, then check for updates again.');
	if (code === 'inventory') return _('The package database could not be read in full, so no upgrade is offered.');
	if (code === 'interrupted') return _('The previous run stopped unexpectedly. Check the log and try again.');
	if (code === 'launch_failed') return _('Could not start the background worker.');
	return _('The updater returned an unexpected error.');
}

return view.extend({
	handleSaveApply: null,
	handleSave: null,
	handleReset: null,

	load: function() {
		return Promise.all([
			loadCss(),
			L.resolveDefault(callStatus(), null)
		]);
	},

	render: function(loaded) {
		var self = this;
		this.st = loaded && loaded[1] ? loaded[1] : null;
		this.confirming = false;
		this.actionErr = null;
		this.polling = false;
		this.logOpen = false;
		this.pollFn = function() { return self.refresh(); };

		var el = this.el = {};
		el.mgrPill = E('span', { 'class': 'vtu-pill' });
		el.statePill = E('span', { 'class': 'vtu-pill', 'role': 'status' });
		el.checkedAt = E('p', { 'class': 'vtu-sub' });
		el.checkBtn = E('button', { 'type': 'button', 'class': 'vtu-btn', 'click': function() { self.startCheck(); } }, [ _('Check for updates') ]);
		el.upgradeBtn = E('button', { 'type': 'button', 'class': 'vtu-btn vtu-btn-primary', 'click': function() { self.askConfirm(); } }, [ _('Upgrade') ]);
		el.banners = E('div');
		el.confirmBox = E('div', { 'class': 'vtu-confirm', 'hidden': 'hidden' });
		el.tableBody = E('tbody');
		el.emptyNote = E('p', { 'class': 'vtu-sub', 'hidden': 'hidden' }, [ _('No installed Vantage packages were detected.') ]);
		el.logCard = E('section', { 'class': 'vtu-card', 'hidden': 'hidden', 'aria-label': _('Updater log') });
		el.logToggle = E('button', { 'type': 'button', 'class': 'vtu-btn', 'click': function() {
			self.logOpen = !self.logOpen;
			self.paintLog();
		} }, [ _('Show log') ]);
		el.logPre = E('pre', { 'class': 'vtu-log', 'hidden': 'hidden' });
		dom.content(el.logCard, [
			E('div', { 'class': 'vtu-log-head' }, [
				E('h3', { 'class': 'vtu-log-title' }, [ _('Command output') ]),
				el.logToggle
			]),
			el.logPre
		]);

		var root = E('div', { 'class': 'vtu-app' }, [
			E('section', { 'class': 'vtu-card', 'aria-label': _('Vantage Updates') }, [
				E('div', { 'class': 'vtu-head' }, [
					E('div', { 'class': 'vtu-title-wrap' }, [
						E('h2', { 'class': 'vtu-title' }, [ _('Vantage Updates') ]),
						E('p', { 'class': 'vtu-sub' }, [ _('Check the configured signed repository and upgrade installed Vantage packages only.') ]),
						el.checkedAt
					]),
					E('div', { 'class': 'vtu-meta' }, [ el.mgrPill, el.statePill ])
				]),
				E('div', { 'class': 'vtu-actions' }, [ el.checkBtn, el.upgradeBtn ]),
				el.banners,
				el.confirmBox
			]),
			E('section', { 'class': 'vtu-card', 'aria-label': _('Installed packages') }, [
				E('h3', { 'class': 'vtu-log-title' }, [ _('Installed Vantage packages') ]),
				el.emptyNote,
				E('div', { 'class': 'vtu-table-wrap' }, [
					E('table', { 'class': 'vtu-table' }, [
						E('thead', {}, [
							E('tr', {}, [
								E('th', {}, [ _('Package') ]),
								E('th', {}, [ _('Installed') ]),
								E('th', {}, [ _('Available') ]),
								E('th', {}, [ _('Status') ])
							])
						]),
						el.tableBody
					])
				])
			]),
			el.logCard
		]);

		this.paint();
		if (this.st && this.st.busy) this.startPoll();
		return root;
	},

	startPoll: function() {
		if (this.polling) return;
		this.polling = true;
		poll.add(this.pollFn, POLL_S);
	},

	stopPoll: function() {
		if (!this.polling) return;
		this.polling = false;
		poll.remove(this.pollFn);
	},

	jobStarted: function(action) {
		/* A self-upgrade can reload rpcd before the first status reply. */
		this.st = Object.assign({}, this.st, { busy: true, status: 'running', action: action, log: '' });
		this.paint();
		this.startPoll();
		this.refresh();
	},

	refresh: function() {
		var self = this;
		if (this.refreshing) return this.refreshing;
		this.refreshing = callStatus().then(function(st) {
			self.st = st;
			if (!st || !st.busy) self.stopPoll();
			self.paint();
		}, function() {
			/* rpcd may reload briefly during a self-upgrade: keep polling while upgrading */
			if (!self.st || !self.st.busy) self.stopPoll();
		}).finally(function() {
			self.refreshing = null;
		});
		return this.refreshing;
	},

	startCheck: function() {
		var self = this;
		this.confirming = false;
		this.actionErr = null;
		this.el.checkBtn.disabled = true;
		this.el.upgradeBtn.disabled = true;
		this.paintConfirm();
		callCheck().then(function(res) {
			if (!res || res.ok !== true) {
				self.actionErr = errorText(res && res.error);
				self.paint();
				return;
			}
			self.jobStarted('check');
		}).catch(function() {
			self.actionErr = _('Could not start the update check.');
			self.paint();
		});
	},

	askConfirm: function() {
		var pkgs = this.upgradablePackages();
		if (!pkgs.length || !this.st.confirmation) return;
		this.confirming = this.st.confirmation;
		this.actionErr = null;
		this.paintConfirm();
	},

	startUpgrade: function(id) {
		if (!id || id !== this.confirming || id !== this.st.confirmation) return;
		var self = this;
		this.confirming = false;
		this.actionErr = null;
		this.logOpen = true;
		this.el.checkBtn.disabled = true;
		this.el.upgradeBtn.disabled = true;
		this.paintConfirm();
		callUpgrade(id).then(function(res) {
			if (!res || res.ok !== true) {
				if (res && res.error === 'check_required') self.st.confirmation = null;
				self.actionErr = errorText(res && res.error);
				self.paint();
				return;
			}
			self.jobStarted('upgrade');
		}).catch(function() {
			self.actionErr = _('Could not start the upgrade.');
			self.paint();
		});
	},

	upgradablePackages: function() {
		var list = this.st && Array.isArray(this.st.packages) ? this.st.packages : [];
		return list.filter(function(p) { return p && p.upgradable === true; });
	},

	paint: function() {
		var el = this.el, st = this.st;
		if (!st) {
			el.mgrPill.hidden = true;
			el.statePill.className = 'vtu-pill vtu-pill-err';
			el.statePill.textContent = _('Unavailable');
			el.checkBtn.disabled = true;
			el.upgradeBtn.disabled = true;
			dom.content(el.banners, [
				E('div', { 'class': 'vtu-banner vtu-banner-err', 'role': 'alert' }, [
					E('span', { 'class': 'vtu-banner-text' }, [ _('Could not reach luci.vantage.updater. Reload or log out and back in after installing.') ])
				])
			]);
			return;
		}

		var busy = st.busy === true;
		var upgradable = this.upgradablePackages();
		var hasMgr = st.manager === 'apk' || st.manager === 'opkg';

		el.mgrPill.hidden = !hasMgr;
		el.mgrPill.textContent = hasMgr ? st.manager : '';

		if (busy) {
			el.statePill.className = 'vtu-pill vtu-pill-accent';
			el.statePill.textContent = st.action === 'upgrade' ? _('Upgrading…') : _('Checking…');
		} else if (st.status === 'failed') {
			el.statePill.className = 'vtu-pill vtu-pill-err';
			el.statePill.textContent = _('Failed');
		} else if (st.action === 'upgrade' && st.status === 'done' && st.upgraded && st.upgraded.length) {
			el.statePill.className = 'vtu-pill vtu-pill-ok';
			el.statePill.textContent = _('Updated');
		} else if (upgradable.length > 0) {
			el.statePill.className = 'vtu-pill vtu-pill-warn';
			el.statePill.textContent = upgradable.length === 1
				? _('1 update available')
				: _('%d updates available').format(upgradable.length);
		} else if (st.checked_at && Array.isArray(st.packages) && st.packages.some(function(p) { return !p.available; })) {
			el.statePill.className = 'vtu-pill vtu-pill-warn';
			el.statePill.textContent = _('Incomplete check');
		} else if (st.checked_at) {
			el.statePill.className = 'vtu-pill vtu-pill-ok';
			el.statePill.textContent = _('Up to date');
		} else {
			el.statePill.className = 'vtu-pill';
			el.statePill.textContent = _('Not checked yet');
		}

		var stamp = fmtTime(st.checked_at);
		el.checkedAt.textContent = stamp ? _('Last checked: %s').format(stamp) : '';
		el.checkedAt.hidden = !stamp;

		el.checkBtn.disabled = busy || !hasMgr;
		el.upgradeBtn.disabled = busy || !hasMgr || !upgradable.length || !st.confirmation;
		el.upgradeBtn.textContent = upgradable.length === 1
			? _('Upgrade 1 package')
			: upgradable.length > 1
				? _('Upgrade %d packages').format(upgradable.length)
				: _('Upgrade');

		this.paintBanners();
		this.paintConfirm();
		this.paintTable();
		this.paintLog();
	},

	paintBanners: function() {
		var st = this.st, out = [];

		var message = this.actionErr;
		if (!message && !st.busy && st.status === 'done' && !st.confirmation && this.upgradablePackages().length)
			message = errorText('check_required');
		if (message) {
			out.push(E('div', { 'class': 'vtu-banner vtu-banner-err', 'role': 'alert' }, [
				E('span', { 'class': 'vtu-banner-text' }, [ message ])
			]));
		}

		if (st.manager !== 'apk' && st.manager !== 'opkg') {
			out.push(E('div', { 'class': 'vtu-banner vtu-banner-err', 'role': 'alert' }, [
				E('span', { 'class': 'vtu-banner-text' }, [ errorText('no_manager') ])
			]));
		} else if (st.feed_configured === false) {
			out.push(E('div', { 'class': 'vtu-banner vtu-banner-warn' }, [
				E('span', { 'class': 'vtu-banner-text' }, [
					_('No Vantage package repository was found in this router\'s feed configuration. Add the signed Vantage repository once over SSH before checking for updates.'),
					' ',
					E('a', { 'href': INSTALL_GUIDE, 'target': '_blank', 'rel': 'noopener noreferrer' }, [ _('Repository setup guide') ])
				])
			]));
		}

		/* part of the database would show packages as not installed */
		var unread = !!st.inventory && st.inventory !== 'complete' && !!st.manager;
		if (unread) {
			out.push(E('div', { 'class': 'vtu-banner vtu-banner-err', 'role': 'alert' }, [
				E('span', { 'class': 'vtu-banner-text' }, [ errorText('inventory') ])
			]));
		}

		if (!st.busy && st.status === 'failed' && st.error && !(unread && st.error === 'inventory')) {
			out.push(E('div', { 'class': 'vtu-banner vtu-banner-err', 'role': 'alert' }, [
				E('span', { 'class': 'vtu-banner-text' }, [ errorText(st.error) ])
			]));
		} else if (!st.busy && st.feed_warning === true) {
			out.push(E('div', { 'class': 'vtu-banner vtu-banner-warn' }, [
				E('span', { 'class': 'vtu-banner-text' }, [ _('The Vantage feed or other feeds reported errors. Package versions may be cached. Check the log before upgrading.') ])
			]));
		}

		if (!st.busy && st.action === 'upgrade' && st.status === 'done' && st.upgraded && st.upgraded.length) {
			out.push(E('div', { 'class': 'vtu-banner vtu-banner-ok', 'role': 'status' }, [
				E('span', { 'class': 'vtu-banner-text' }, [
					_('Vantage packages were upgraded. Reload this page to load the updated interface; log out and back in if a release changed permissions.')
				]),
				E('span', { 'class': 'vtu-banner-actions' }, [
					E('button', { 'type': 'button', 'class': 'vtu-btn vtu-btn-primary', 'click': function() { window.location.reload(); } }, [ _('Reload page') ])
				])
			]));
		}

		dom.content(this.el.banners, out);
	},

	paintConfirm: function() {
		var self = this, box = this.el.confirmBox, pkgs = this.upgradablePackages();
		var id = this.confirming;
		if (!id || !pkgs.length || this.st.busy || id !== this.st.confirmation) {
			this.confirming = false;
			box.hidden = true;
			dom.content(box, []);
			return;
		}
		box.hidden = false;
		dom.content(box, [
			E('p', { 'class': 'vtu-confirm-title' }, [ _('Confirm Vantage package upgrade') ]),
			E('ul', { 'class': 'vtu-confirm-list' }, pkgs.map(function(p) {
				return E('li', {}, [ p.name + ': ' + p.installed + ' → ' + p.available ]);
			})),
			E('div', { 'class': 'vtu-actions' }, [
				E('button', { 'type': 'button', 'class': 'vtu-btn vtu-btn-primary', 'click': function() { self.startUpgrade(id); } }, [ _('Confirm upgrade') ]),
				E('button', { 'type': 'button', 'class': 'vtu-btn', 'click': function() { self.confirming = false; self.paintConfirm(); } }, [ _('Cancel') ])
			])
		]);
	},

	paintTable: function() {
		var list = this.st && Array.isArray(this.st.packages) ? this.st.packages : [];
		var checked = this.st && this.st.checked_at;
		this.el.emptyNote.hidden = list.length > 0 || !!(this.st && this.st.inventory && this.st.inventory !== 'complete');
		dom.content(this.el.tableBody, list.map(function(p) {
			var avail = p.available ? p.available : '—';
			var badge;
			if (p.upgradable) badge = E('span', { 'class': 'vtu-pill vtu-pill-warn' }, [ _('Update available') ]);
			else if (p.available) badge = E('span', { 'class': 'vtu-pill vtu-pill-ok' }, [ _('Up to date') ]);
			else badge = E('span', { 'class': 'vtu-muted' }, [ checked ? _('Not in repository') : '—' ]);
			return E('tr', {}, [
				E('td', { 'class': 'vtu-mono' }, [ p.name ]),
				E('td', { 'class': 'vtu-mono' }, [
					E('span', { 'class': 'vtu-version-label', 'aria-hidden': 'true' }, [ _('Installed') ]), p.installed
				]),
				E('td', { 'class': 'vtu-mono' + (p.available ? '' : ' vtu-muted') }, [
					E('span', { 'class': 'vtu-version-label', 'aria-hidden': 'true' }, [ _('Available') ]), avail
				]),
				E('td', {}, [ badge ])
			]);
		}));
	},

	paintLog: function() {
		var st = this.st, text = st && typeof st.log === 'string' ? st.log : '';
		if (!text) {
			this.el.logCard.hidden = true;
			return;
		}
		if (st.busy || st.status === 'failed') this.logOpen = true;
		this.el.logCard.hidden = false;
		this.el.logPre.hidden = !this.logOpen;
		this.el.logToggle.textContent = this.logOpen ? _('Hide log') : _('Show log');
		this.el.logPre.textContent = text;
		if (this.logOpen && this.el.logPre.scrollHeight)
			this.el.logPre.scrollTop = this.el.logPre.scrollHeight;
	}
});
