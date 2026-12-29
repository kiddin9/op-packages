'use strict';
'require baseclass';
'require rpc';

/*
 * What the router works longest on and what hardly ever changes: device names
 * (host hints), the Wi-Fi networks and the interfaces. The Overview and the
 * Network Map share one copy, also from page to page, and ask again
 *  - after 30 seconds,
 *  - as soon as a port, a radio or an interface comes, goes or changes state,
 *  - while a device that has just connected has no address yet (20 seconds),
 *  - every 6 seconds while the router looks for addresses.
 * The live figures are not in here: those are read at every refresh.
 */

var callHints  = rpc.declare({ object: 'luci-rpc', method: 'getHostHints', expect: { '': {} }, reject: true });
var callWifi   = rpc.declare({ object: 'luci-rpc', method: 'getWirelessDevices', expect: { '': {} }, reject: true });
var callIfDump = rpc.declare({ object: 'network.interface', method: 'dump', expect: { 'interface': [] }, reject: true });

var KEY = 'uniwrt-slow', KEEP = 30000, SHORT = 6000, YOUNG = 20000;
var now = null, asked = null, due = false, until = 0, state = null, since = null;
try { now = JSON.parse(sessionStorage.getItem(KEY) || 'null'); } catch (e) {}

function fresh() {
	var age = now ? Date.now() - now.t : -1;
	return !due && age >= 0 && age < (Date.now() < until ? SHORT : KEEP);
}

return baseclass.extend({
	/* { hints, wifi, ifaces }; asks the router in the same bundle as the caller's other calls */
	get: function() {
		if (fresh()) return Promise.resolve(now);
		if (asked) return asked;
		var ok = true, no = function(v) { return function() { ok = false; return v; }; };
		due = false;
		return (asked = Promise.all([ callHints().catch(no({})), callWifi().catch(no({})), callIfDump().catch(no([])) ]).then(function(r) {
			var d = { t: Date.now(), hints: r[0] || {}, wifi: r[1] || {}, ifaces: r[2] || [] };
			asked = null;
			/* no answer is not an answer: ask again next time */
			now = ok ? d : null;
			try { if (ok) sessionStorage.setItem(KEY, JSON.stringify(d)); else sessionStorage.removeItem(KEY); } catch (e) {}
			return d;
		}));
	},

	/* after every refresh: the devices of this router ({ name: { up, carrier } })
	   and the MAC addresses that are connected right now. True: ask again */
	seen: function(devs, macs) {
		var t = Date.now(), s = Object.keys(devs || {}).sort().map(function(n) {
			var d = devs[n] || {}, c = d.link ? d.link.carrier : d.carrier;
			return n + (d.up ? '+' : '-') + (c ? '+' : '-');
		}).join(' ');
		if (s && state != null && s !== state) due = true;
		if (s) state = s;

		/* what was there when the page opened is not new */
		var first = !since, hints = (now || {}).hints || {};
		since = since || {};
		(macs || []).forEach(function(m) {
			m = String(m).toUpperCase();
			if (!(m in since)) since[m] = first ? 0 : t;
			if (t - since[m] >= YOUNG) return;
			var h = hints[m] || hints[m.toLowerCase()] || {};
			if (!(h.ipaddrs || []).length) due = true;
		});
		return due;
	},

	/* something was started that will change it (the search for addresses) */
	expect: function(ms) { until = Date.now() + ms; }
});
