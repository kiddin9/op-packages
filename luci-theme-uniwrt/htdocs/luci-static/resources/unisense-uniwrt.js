'use strict';
'require baseclass';
'require rpc';
'require ui';

/*
 * System -> UniWRT Theme -> UniSense: connects this router to a UniSense
 * firewall (an OPNsense theme by the same author). The router makes an account
 * for it and shows a pairing code once. The person decides here whether UniSense
 * may only look or also manage this access point, and can change that any time;
 * what each may do is decided in /usr/share/rpcd/ucode/unisense-ap. While a new code is shown,
 * the router is asked every 5 seconds (at most 10 minutes) whether UniSense
 * has used it; otherwise nothing is polled.
 */

var callInfo   = rpc.declare({ object: 'unisense.ap', method: 'info', expect: { '': {} }, reject: true });
var callPair   = rpc.declare({ object: 'unisense.ap', method: 'pair', params: [ 'manage' ], expect: { '': {} }, reject: true });
var callManage = rpc.declare({ object: 'unisense.ap', method: 'manage', params: [ 'on' ], expect: { '': {} }, reject: true });
var callUnpair = rpc.declare({ object: 'unisense.ap', method: 'unpair', expect: { '': {} }, reject: true });
var HOME = 'https://github.com/ox1d3x3/unisense';

function why(id) {
	switch (id) {
	case 'no-uhttpd':
	case 'no-hash':    return _('This needs OpenWrt\'s own web server (uhttpd).');
	case 'no-ubus':    return _('The package uhttpd-mod-ubus is missing. Install it under System, Software.');
	case 'no-tls':     return _('Managing needs HTTPS, so that passwords are not readable on the way. Install the package luci-ssl under System, Software, then sign in again.');
	case 'no-address': return _('This router has no IPv4 address UniSense could reach.');
	default:           return _('The router could not save the connection (%s).').format(id);
	}
}

function ago(s) {
	return s < 60 ? _('%d seconds ago').format(s) : s < 5400 ? _('%d minutes ago').format(Math.round(s / 60)) : _('%d hours ago').format(Math.round(s / 3600));
}

function btn(label, cls, fn) { return E('button', { 'type': 'button', 'class': 'btn cbi-button ' + cls, 'click': fn }, [ label ]); }

return baseclass.extend({
	widget: function() {
		var self = this;
		this.box = E('div', { 'class': 'u-us' }, [ E('em', {}, [ _('Loading…') ]) ]);
		callInfo().then(function(d) { self.draw(d); }, function() {
			/* the page is open since before the update that added this */
			self.box.replaceChildren(E('em', {}, [ _('Sign out and in again to use this.') ]));
		});
		return this.box;
	},

	draw: function(d, code) {
		var self = this, kids = [];
		if (d.error && !d.paired) {
			this.box.replaceChildren(E('span', {}, [ why(d.error) ]));
			return;
		}
		if (d.paired)
			kids.push(E('div', { 'class': 'u-us-state' }, [
				E('span', { 'class': 'u-us-dot' + (d.seen >= 0 && d.seen < 600 ? ' is-on' : '') }),
				E('b', {}, [ d.seen >= 0 ? _('Connected') : code ? _('Waiting for UniSense…') : _('Connected') ]), ' ',
				E('span', {}, [ d.seen >= 0 ? _('UniSense last asked %s.').format(ago(d.seen)) : code ? '' : _('UniSense has not asked since this router started.') ])
			]));
		if (code) {
			var area = E('textarea', { 'class': 'cbi-input-textarea u-us-code', 'readonly': 'readonly', 'rows': 5, 'spellcheck': 'false', 'click': function() { this.select(); } }, [ code.code ]);
			kids.push(E('p', {}, [ _('In OPNsense open Lobby, Wi-Fi (or Network Map), press Access points and paste this code. It is shown only once.') ]), area,
				E('div', { 'class': 'u-us-row' }, [ btn(_('Copy'), 'cbi-button-action', function() { self.copy(area, this); }) ]));
			if (!code.tls)
				kids.push(E('p', { 'class': 'u-us-warn' }, [ _('This router has no HTTPS, so UniSense signs in without encryption. The account can only read who is connected.') ]));
			if (!code.ap)
				kids.push(E('p', { 'class': 'u-us-warn' }, [ _('This router does its own routing. UniSense can place devices only when it runs as an access point (same network as the firewall).') ]));
		}
		if (d.paired && d.manage !== undefined)
			kids.push(E('div', { 'class': 'u-us-row' }, [
				E('span', {}, [ d.manage ?
					_('UniSense may manage this access point: change its Wi-Fi networks and radios, block devices and restart it.') :
					_('UniSense may only look: who is connected, and how well.') ]), ' ',
				btn(d.manage ? _('Look only') : _('Allow managing'), d.manage ? 'cbi-button-neutral' : 'cbi-button-action', ui.createHandlerFn(this, 'manage', !d.manage, code))
			]));
		if (!d.paired)
			kids.push(E('p', {}, [ d.tls === false ?
				_('This router has no HTTPS, so UniSense can only look, not manage it. For managing, install the package luci-ssl first.') :
				_('UniSense can run this access point for you (Wi-Fi networks, passwords, channels, blocking devices), or only show who is connected. You can change this here at any time.') ]));
		kids.push(E('div', { 'class': 'u-us-row' }, d.paired ? [
			btn(_('New code'), 'cbi-button-neutral', ui.createHandlerFn(this, 'pair', d.paired && !code, d.manage)), ' ',
			btn(_('Disconnect'), 'cbi-button-remove', ui.createHandlerFn(this, 'unpair'))
		] : [
			d.tls === false ? '' : btn(_('Connect and manage from UniSense'), 'cbi-button-action', ui.createHandlerFn(this, 'pair', false, true)), ' ',
			btn(_('Connect, look only'), d.tls === false ? 'cbi-button-action' : 'cbi-button-neutral', ui.createHandlerFn(this, 'pair', false, false)), ' ',
			E('a', { 'href': HOME, 'target': '_blank', 'rel': 'noopener noreferrer' }, [ _('What is UniSense?') ])
		]));
		this.box.replaceChildren.apply(this.box, kids);
	},

	fail: function(e) {
		ui.addNotification(null, E('p', {}, [ e && e.error ? why(e.error) : String((e && e.message) || e) ]), 'danger');
	},

	manage: function(on, code) {
		var self = this;
		return callManage(on).then(function(r) {
			if (!r.ok) return self.fail(r);
			return callInfo().then(function(d) { self.draw(d, code); });
		}, this.fail);
	},

	pair: function(replacing, manage) {
		var self = this;
		if (replacing && !window.confirm(_('A new code ends the current connection. Continue?'))) return Promise.resolve();
		return callPair(!!manage).then(function(c) {
			if (!c.code) return self.fail(c);
			self.draw({ paired: true, seen: -1, manage: c.manage }, c);
			self.wait(c, Date.now() + 600000);
		}, this.fail);
	},

	unpair: function() {
		var self = this;
		clearTimeout(this.timer);
		return callUnpair().then(function(r) { return r.ok ? callInfo().then(function(d) { self.draw(d); }) : self.fail(r); }, this.fail);
	},

	/* until UniSense has used the code */
	wait: function(code, until) {
		var self = this;
		clearTimeout(this.timer);
		this.timer = setTimeout(function() {
			if (Date.now() > until || !document.contains(self.box)) return;
			if (document.hidden) return self.wait(code, until);
			callInfo().then(function(d) {
				if (d.paired && d.seen >= 0) return self.draw(d);
				self.wait(code, until);
			}, function() { self.wait(code, until); });
		}, 5000);
	},

	copy: function(area, b) {
		var ok = function() { b.textContent = _('Copied'); setTimeout(function() { b.textContent = _('Copy'); }, 1500); };
		var byHand = function() { area.select(); if (document.execCommand('copy')) ok(); };
		/* the clipboard API needs HTTPS, which routers rarely have, and may be refused */
		if (navigator.clipboard && window.isSecureContext) return navigator.clipboard.writeText(area.value).then(ok, byHand);
		byHand();
	}
});
