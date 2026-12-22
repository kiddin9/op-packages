'use strict';
'require baseclass';
'require fs';
'require ui';

/*
 * Updates: tells you about new UniWRT and OpenWrt versions, installs UniWRT's
 * from LuCI, and hands OpenWrt's to LuCI's own Attended Sysupgrade page.
 *
 * All decisions are made on the router by /usr/libexec/uniwrt-ota: what is
 * installed (standalone or package, Standard or Full), whether a newer release
 * exists, and whether installing it is safe here. This file only shows them.
 * The router is asked at most every 30 minutes per browser session, and
 * itself looks for new versions every day at 12 am (or, if it was off then,
 * the next time LuCI is opened).
 */

var HELPER = '/usr/libexec/uniwrt-ota';
var NOTES = 'https://github.com/ox1d3x3/uniwrt-luci/releases/tag/v';
var KEY = 'uniwrt-ota', KEEP_MS = 30 * 60 * 1000;
var ICON = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3v12"/><polyline points="7 10.5 12 15.5 17 10.5"/><path d="M4 20h16"/></svg>';

function call() {
	return fs.exec(HELPER, Array.prototype.slice.call(arguments)).then(function(r) {
		return JSON.parse((r && r.stdout) || '');
	});
}
function wait(ms) { return new Promise(function(done) { window.setTimeout(done, ms); }); }
function remember(s) { try { sessionStorage.setItem(KEY, JSON.stringify({ t: Date.now(), s: s })); } catch (e) {} }
function recall() {
	try {
		var c = JSON.parse(sessionStorage.getItem(KEY) || 'null');
		if (c && c.s && Date.now() - c.t < KEEP_MS && Date.now() >= c.t) return c.s;
	} catch (e) {}
	return null;
}
function mb(kb) { return (kb / 1024).toFixed(1) + ' MB'; }

/* why the router refuses, and what to do about it */
function reason(b) {
	switch (b.id) {
	case 'hold':     return _('This release must be installed by hand: %s').format(b.a);
	case 'mixed':    return _('UniWRT is installed twice, as a package and standalone. Run the installer over SSH once to clean that up.');
	case 'unknown':  return _('This copy of UniWRT was not installed by the UniWRT installer or as a package (it may be built into the firmware), so it cannot be replaced safely.');
	case 'too-old':  return _('Version %s is too old to update directly; at least %s is needed. Run the installer over SSH.').format(b.a, b.b);
	case 'fw-device':  return _('OpenWrt %s has no firmware for this model (%s).').format(b.b, b.a);
	case 'fw-package': return _('UniWRT is installed as a package, which OpenWrt\'s build server does not know, so the firmware request would fail. Run the UniWRT installer over SSH once to switch to the standalone install.');
	case 'fw-theme':   return _('This UniWRT version is not tested with OpenWrt %s (tested with: %s). Wait for a UniWRT update first.').format(b.a, b.b);
	case 'openwrt':  return _('This release is not tested with OpenWrt %s (tested with: %s).').format(b.a, b.b);
	case 'flash':    return _('Not enough free flash: %s needed, %s free. Remove something you no longer need first.').format(mb(b.a), mb(b.b));
	case 'ram':      return _('Not enough free memory: %s needed, %s free. Restart the router and try again.').format(mb(b.a), mb(b.b));
	case 'volatile': return _('The router is running from temporary storage (still starting up, or in failsafe mode), so the update would be lost at the next restart.');
	case 'readonly': return _('The router\'s storage is read-only. This can mean the flash is failing.');
	case 'busy':     return _('Another installation or firmware upgrade is running. Wait until it has finished.');
	default:         return _('The release information is incomplete.');
	}
}
function installedAs(s) {
	var how = { 'standalone': _('Standalone'), 'package': _('Package (%s)').format(s.pm), 'mixed': _('Package and standalone') }[s.type] || _('Unknown');
	return how + ' · ' + (s.edition === 'full' ? _('Full edition') : _('Standard edition'));
}
function fwNew(s) { return (s.fw && s.fw.latest) || ''; }
function btn(label, cls, fn) { return E('button', { 'type': 'button', 'class': 'btn' + (cls ? ' ' + cls : ''), 'click': fn }, [ label ]); }
function row(btns) {
	var out = [];
	btns.forEach(function(b, i) { if (i) out.push(' '); out.push(b); });
	return E('div', { 'class': 'right' }, out);
}
function list(items) { return E('ul', { 'class': 'u-ota-list' }, items.map(function(t) { return E('li', {}, [ t ]); })); }

return baseclass.extend({
	/* called on every page (footer.ut), unless switched off in the settings */
	watch: function() {
		var self = this, s = recall();
		this.resumeFirmware();
		if (s) return this.show(s);
		/* let the page load its own data first */
		return wait(1500).then(function() { return self.check(false); }).then(function(s) {
			self.show(s);
			if (s.run && s.run.state === 'running') self.progress(s);
		}, function() { if (self.box && !self.painted) self.box.hidden = true;   /* no permission, or signed out: stay quiet */ });
	},

	/* asks the router; waits while it is still asking GitHub */
	check: function(force) {
		var tries = 0;
		function settle(s) {
			if (!s.checking || ++tries > 45) { remember(s); return s; }
			return wait(force ? 1000 : 3000).then(function() { return call('status'); }).then(settle);
		}
		return (force ? call('check', 'force') : call('check')).then(settle);
	},

	show: function(s) {
		var self = this, old = document.getElementById('u-ota-btn'), bar = document.getElementById('u-ota-bar'), fw = fwNew(s);
		if (old) old.remove();
		if (bar) bar.remove();
		this.paint(s);
		if (!s.update && !fw) return;
		var names = [ s.update ? 'UniWRT ' + s.latest : '', fw ? 'OpenWrt ' + fw : '' ].filter(Boolean).join(' + ');
		var title = _('Update available: %s').format(names);
		var open = function() { return s.update ? self.open(false) : self.firmware(s); };

		var b = E('button', { 'type': 'button', 'class': 'u-ota-btn', 'id': 'u-ota-btn', 'title': title, 'aria-label': title, 'click': open });
		b.innerHTML = ICON;   /* static markup from this file only */
		b.appendChild(E('span', {}, [ _('Update') ]));
		var ind = document.getElementById('indicators');
		if (ind) ind.parentNode.insertBefore(b, ind);

		var later = null, main = document.getElementById('maincontent'), id = (s.update ? s.latest : '') + '|' + fw;
		try { later = localStorage.getItem('uniwrt-ota-later'); } catch (e) {}
		if (!main || later === id || !/uniwrt-overview$/.test(document.body.getAttribute('data-page') || '')) return;
		var have = [ s.update ? 'UniWRT ' + s.version : '', fw ? 'OpenWrt ' + s.fw.version : '' ].filter(Boolean).join(', ');
		main.insertBefore(E('div', { 'class': 'u-card u-ota-bar', 'id': 'u-ota-bar', 'role': 'status' }, [
			E('div', {}, [ E('b', {}, [ title ]), E('span', {}, [ _('You have %s.').format(have) ]) ]),
			btn(_('Later'), '', function() {
				try { localStorage.setItem('uniwrt-ota-later', id); } catch (e) {}
				document.getElementById('u-ota-bar').remove();
			}),
			s.update ? btn(_('Update UniWRT'), 'cbi-button-action', function() { self.open(false); }) : '',
			fw ? btn(_('Update OpenWrt'), 'cbi-button-action', function() { self.firmware(s); }) : ''
		]), main.firstChild);
	},

	/* the Updates card on the Overview; filled in by paint() */
	card: function() {
		var self = this, last = recall();
		function line(name) {
			return E('div', { 'class': 'u-ota-item' }, [ E('div', {}, [ E('b', {}, [ name ]), E('span', {}, [ _('Checking…') ]) ]), E('div') ]);
		}
		this.box = E('div', { 'class': 'u-card u-ota-card' }, [
			E('div', { 'class': 'u-ota-head' }, [
				E('div', { 'class': 'u-card-title' }, [ _('Updates') ]), E('span', { 'class': 'u-ota-when' }),
				btn(_('Check now'), 'u-ota-check', function(ev) {
					var b = ev.currentTarget;
					b.disabled = true;
					self.box.querySelector('.u-ota-when').textContent = _('Checking…');
					return self.check(true).then(function(s) { self.show(s); }, function() { self.denied(); }).then(function() { b.disabled = false; });
				})
			]),
			E('div', { 'class': 'u-ota-items' }, [ line('UniWRT'), line('OpenWrt') ])
		]);
		if (last) this.paint(last);
		else if (document.documentElement.getAttribute('data-uniwrt-ota') === '0')
			/* automatic checks are off: show what is installed, ask nobody */
			wait(1500).then(function() { return call('status'); }).then(function(s) { self.paint(s); }, function() { self.box.hidden = true; });
		return this.box;
	},

	paint: function(s) {
		var self = this;
		if (!this.box) return;
		this.painted = true;
		this.box.hidden = false;
		var it = this.box.querySelectorAll('.u-ota-item'), fw = s.fw || {}, never = !s.checked;
		function set(el, state, text, button) {
			el.setAttribute('data-state', state);
			el.firstChild.lastChild.textContent = text;
			el.lastChild.replaceChildren.apply(el.lastChild, button ? [ button ] : []);
		}
		if (s.update) set(it[0], s.block.length ? 'warn' : 'new', _('%s → %s is available').format(s.version, s.latest), btn(_('Update to %s').format(s.latest), 'cbi-button-action', function() { self.open(false); }));
		else set(it[0], s.error ? 'warn' : never ? '' : 'ok', s.version + ' · ' + (s.error ? _('could not check') : never ? _('not checked yet') : _('up to date')));
		if (fw.latest) set(it[1], fw.block.length ? 'warn' : 'new', _('%s → %s is available').format(fw.version, fw.latest), btn(_('Update to %s').format(fw.latest), 'cbi-button-action', function() { self.firmware(s); }));
		else set(it[1], fw.error ? 'warn' : never ? '' : 'ok', (fw.version || '?') + ' · ' + (!/^\d+\.\d+\.\d+$/.test(fw.version || '') ? _('development build, not checked') : fw.error ? _('could not check') : never ? _('not checked yet') : _('up to date')));
		var when = this.box.querySelector('.u-ota-when'), off = document.documentElement.getAttribute('data-uniwrt-ota') === '0';
		when.textContent = [ never ? '' : _('Checked %s').format(new Date(s.checked * 1000).toLocaleString([], { dateStyle: 'medium', timeStyle: 'short' })),
			off ? _('automatic checks are off') : s.cron ? _('checks every day at 12 am') : '' ].filter(Boolean).join(' · ');
	},

	/* OpenWrt itself. Building and flashing the image is the job of LuCI's own
	   Attended Sysupgrade page: this explains, checks what can go wrong, and
	   opens it with the search already started. */
	firmware: function(s) {
		var fw = s.fw || {}, branch = String(fw.latest).split('.').slice(0, 2).join('.'), close = btn(_('Close'), '', ui.hideModal);
		var body = [ E('dl', { 'class': 'u-ota-facts' }, [
			E('dt', {}, [ _('Installed version') ]), E('dd', {}, [ 'OpenWrt ' + fw.version ]),
			E('dt', {}, [ _('New version') ]), E('dd', {}, [ 'OpenWrt ' + fw.latest ]),
			E('dt', {}, [ _('Kind') ]), E('dd', {}, [ fw.kind === 'service' ? _('Maintenance release: fixes for the version you run') : _('New release series: bigger changes') ])
		]), E('p', {}, [ E('a', { 'href': 'https://openwrt.org/releases/' + branch + '/notes-' + fw.latest, 'target': '_blank', 'rel': 'noopener' }, [ _('Full release notes') ]) ]) ];

		if (fw.block && fw.block.length) {
			body.push(E('div', { 'class': 'alert-message error' }, [
				E('h4', {}, [ _('Update rejected: it is too risky on this router right now') ]), list(fw.block.map(reason)) ]));
			ui.showModal(_('OpenWrt update'), body.concat(row([ close ])));
			return;
		}
		body.push(E('div', { 'class': 'alert-message warning' }, [
			E('h4', {}, [ _('This replaces the router\'s firmware') ]),
			list([
				_('The router restarts, and your network and internet are down for a few minutes.'),
				_('Never cut the power while it is flashing: that can leave the router unusable.'),
				_('Download a backup first, and leave “Keep settings” on; UniWRT then stays installed too.')
			].concat(fw.kind === 'service' ? [] : [ _('Read the release notes: a new series can need changes to your settings or packages.') ]))
		]));
		body.push(E('p', {}, [ fw.asu ? _('The next page is OpenWrt\'s own Attended Sysupgrade. It builds a firmware with your packages and asks once more before anything is installed.')
			: _('This needs OpenWrt\'s own upgrade tool, luci-app-attendedsysupgrade, which is not installed. Install it on the next page, then come back here.') ]));
		ui.showModal(_('OpenWrt update'), body.concat(row([ close,
			btn(_('Backup'), '', function() { window.location.href = L.url('admin/system/flash'); }),
			btn(fw.asu ? _('Continue to upgrade') : _('Install upgrade tool'), 'cbi-button-positive important', function() {
				if (!fw.asu) {
					window.location.href = L.url(/^23\./.test(fw.version) ? 'admin/system/opkg' : 'admin/system/package-manager') + '?query=luci-app-attendedsysupgrade';
					return;
				}
				try { sessionStorage.setItem('uniwrt-asu', Date.now() + '|' + fw.latest); } catch (e) {}
				window.location.href = L.url('admin/system/attendedsysupgrade/overview');
			}) ])));
	},

	/* arriving on the Attended Sysupgrade page from our dialog: press its
	   "Search for firmware upgrade" button. That only looks; it still asks
	   before building and before flashing. */
	resumeFirmware: function() {
		var t = 0, tries = 0, to = '';
		if (!/attendedsysupgrade/.test(window.location.pathname)) return;
		try { var f = (sessionStorage.getItem('uniwrt-asu') || '').split('|'); t = +f[0] || 0; to = f[1] || ''; sessionStorage.removeItem('uniwrt-asu'); } catch (e) {}
		if (Date.now() - t > 60000 || Date.now() < t) return;
		(function find() {
			var b = document.querySelectorAll('#view button.cbi-button-positive.important');
			if (b.length === 1) { b[0].click(); tries = 0; return choose(); }
			if (!b.length && ++tries < 60) window.setTimeout(find, 250);
		})();
		/* in advanced mode the list starts with the version you have now;
		   select the one our dialog announced instead */
		function choose() {
			var sel = Array.prototype.filter.call(document.querySelectorAll('.modal select'), function(s) {
				return Array.prototype.some.call(s.options, function(o) { return o.value === to; });
			})[0];
			if (sel) {
				if (sel.value === to) return;
				sel.value = to;
				sel.dispatchEvent(new Event('change', { bubbles: true }));
			}
			else if (to && ++tries < 120) window.setTimeout(choose, 250);
		}
	},

	denied: function() {
		ui.showModal(_('UniWRT update'), [
			E('p', {}, [ _('This session is not allowed to update UniWRT. Sign out and in again; if that does not help, sign in as root.') ]),
			row([ btn(_('Close'), '', ui.hideModal) ])
		]);
	},

	/* force: ask GitHub now; otherwise only look at this router again, since
	   free space and running jobs change */
	open: function(force) {
		var self = this;
		ui.showModal(_('UniWRT update'), [ E('p', { 'class': 'spinning' }, [ _('Checking…') ]) ]);
		return (force ? this.check(true) : call('status')).then(function(s) {
			remember(s);
			self.show(s);
			if (s.run && s.run.state === 'running') return self.progress(s);
			self.dialog(s, force);
		}, function() { self.denied(); });
	},

	dialog: function(s, force) {
		var self = this, close = btn(_('Close'), '', ui.hideModal),
		    again = btn(_('Check again'), '', function() { self.open(true); });
		var facts = [ E('dt', {}, [ _('Installed version') ]), E('dd', {}, [ s.version || '?' ]) ];
		if (s.update) facts.push(E('dt', {}, [ _('New version') ]), E('dd', {}, [ s.latest ]));
		facts.push(E('dt', {}, [ _('Installed as') ]), E('dd', {}, [ installedAs(s) ]));
		var body = [ E('dl', { 'class': 'u-ota-facts' }, facts) ];

		if (!s.update) {
			if (s.error) body.push(E('div', { 'class': 'alert-message warning' }, [ E('p', {}, [ _('Could not ask GitHub for the newest version: %s').format(s.error) ]) ]));
			else body.push(E('p', {}, [ s.latest ? _('You have the newest version.') : _('Not checked yet.') ]));
			var fwn = fwNew(s);
			if (s.fw) body[0].appendChild(E('dt', {}, [ 'OpenWrt' ])), body[0].appendChild(E('dd', {}, [ fwn ? _('%s → %s is available').format(s.fw.version, fwn) : s.fw.version ]));
			ui.showModal(_('UniWRT update'), body.concat(row([ again, close ].concat(fwn ? [ btn(_('Update OpenWrt'), 'cbi-button-action', function() { self.firmware(s); }) ] : []))));
			return;
		}

		if (s.notes && s.notes.length) body.push(E('b', {}, [ _('What is new') ]), list(s.notes));
		body.push(E('p', {}, [ E('a', { 'href': NOTES + s.latest, 'target': '_blank', 'rel': 'noopener' }, [ _('Full release notes') ]) ]));

		if (s.block && s.block.length) {
			body.push(E('div', { 'class': 'alert-message error' }, [
				E('h4', {}, [ _('Update rejected: it is too risky on this router right now') ]),
				list(s.block.map(reason)),
				E('p', {}, [ _('Nothing has been changed, and UniWRT %s keeps working.').format(s.version) ])
			]));
			ui.showModal(_('UniWRT update'), body.concat(row([ again, close ])));
			return;
		}

		body.push(E('p', {}, [ s.type === 'package'
			? _('The safety checks passed. The update installs the same package and edition again in the new version; your settings are kept. The internet connection is not interrupted. Do not switch the router off while it runs.')
			: _('The safety checks passed. The update keeps your edition and settings, and puts the old version back if copying fails. The internet connection is not interrupted. Do not switch the router off while it runs.') ]));
		ui.showModal(_('UniWRT update'), body.concat(row([ close,
			btn(_('Update now'), 'cbi-button-positive important', function(ev) {
				ev.currentTarget.disabled = true;
				call('start').then(function(n) {
					if (n.run && n.run.state === 'running') return self.progress(n);
					remember(n);
					self.dialog(n);      /* something changed since: shows why it was refused */
				}, function() { self.denied(); });
			}) ])));
	},

	progress: function(s) {
		var self = this, failures = 0;
		var steps = [ [ 'check', _('Safety checks') ], [ 'download', _('Download') ], [ 'install', _('Install') ], [ 'verify', _('Verify') ] ];
		var ol = E('ol', { 'class': 'u-ota-steps' }, steps.map(function(x) { return E('li', {}, [ x[1] ]); }));
		var line = E('p', { 'class': 'u-card-sub', 'aria-live': 'polite' }, [ '' ]);
		ui.showModal(_('Updating UniWRT to %s').format(s.run.to || s.latest), [ ol, line,
			E('p', {}, [ _('Do not switch the router off. You can close this page; the update carries on.') ]) ]);

		function paint(run) {
			var at = steps.map(function(x) { return x[0]; }).indexOf(run.step);
			Array.prototype.forEach.call(ol.children, function(li, i) {
				li.className = run.state === 'done' || i < at ? 'done' : i > at ? '' : run.state === 'running' ? 'now' : 'bad';
			});
			line.textContent = run.line || '';
		}
		function ended(n) {
			remember(n);
			if (n.run.state === 'done') {
				/* what the old version cached for its pages */
				try { Object.keys(sessionStorage).forEach(function(k) { if (/^uniwrt-/.test(k) && k !== KEY) sessionStorage.removeItem(k); }); } catch (e) {}
				ui.showModal(_('UniWRT is up to date'), [
					E('p', {}, [ _('UniWRT %s is installed. The page reloads by itself.').format(n.version) ]),
					row([ btn(_('Reload'), 'cbi-button-action', function() { window.location.reload(); }) ])
				]);
				window.setTimeout(function() { window.location.reload(); }, 2500);
				return;
			}
			self.show(n);
			ui.showModal(_('The update did not finish'), [ ol,
				E('div', { 'class': 'alert-message error' }, [ E('p', {}, [ n.run.line || _('The update was interrupted.') ]) ]),
				E('p', {}, [ _('UniWRT is on version %s now.').format(n.version || '?') ]),
				row([ btn(_('Check again'), '', function() { self.open(true); }), btn(_('Close'), '', ui.hideModal) ])
			]);
		}
		function next() {
			return wait(1500).then(function() { return call('status'); }).then(function(n) {
				failures = 0;
				if (!n.run) return;
				paint(n.run);
				return n.run.state === 'running' ? next() : ended(n);
			}, function() {
				/* rpcd reloads during the update; give it a minute */
				if (++failures < 40) return next();
				ui.showModal(_('UniWRT update'), [ E('p', {}, [ _('The router stopped answering. Reload the page to see how the update ended.') ]),
					row([ btn(_('Reload'), 'cbi-button-action', function() { window.location.reload(); }) ]) ]);
			});
		}
		paint(s.run);
		return next();
	}
});
