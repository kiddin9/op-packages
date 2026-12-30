'use strict';
'require baseclass';
'require request';

/*
 * UniWRT Dev Logs: records how LuCI performs in this browser.
 *
 * Everything stays in this browser's storage until you export it yourself.
 * The router does nothing for it: timings come from the browser's own
 * Performance API, router load from the figures the header already shows.
 *
 * Always (unless switched off): totals per page and per request type, plus
 * errors, slow requests and freezes. "Detailed" adds every request, frame
 * rate and memory samples, and ends by itself after 24 hours.
 */

var KEY = 'uniwrt-devlog', DETAIL = 'uniwrt-devlog-detail';
var SLOW_REQ = 1500, FREEZE = 200, MAX_NAMES = 80, BUSY = 70;
var page = String(document.body.getAttribute('data-page') || '?').split('-').slice(0, 5).join('-');
var started = false, delta = fresh(), saved = 0, sampled = 0, busy = 0;

function fresh() { return { pages: {}, req: {}, load: {}, ev: [], fps: null }; }
function detailed() { try { return (+localStorage.getItem(DETAIL) || 0) > Date.now(); } catch (e) { return false; } }
function version() { return document.documentElement.getAttribute('data-uniwrt-version') || '?'; }

/* addresses never enter the log */
function redact(s) {
	return String(s == null ? '' : s)
		.replace(/([0-9a-f]{2}[:-]){5}[0-9a-f]{2}/ig, '<mac>')
		.replace(/\b\d{1,3}(\.\d{1,3}){3}\b/g, '<ip>')
		.replace(/\b([0-9a-f]{1,4}:){3,7}[0-9a-f]{0,4}/ig, '<ip6>')
		.replace(/[0-9a-f:]*[0-9a-f]::[0-9a-f:]*/ig, '<ip6>')
		.replace(/(https?:\/\/)[^\/\s)]+/ig, '$1<router>')
		.replace(/\?[^\s):]*/g, '');
}

/* running total: [ count, sum, max ] */
function add(o, k, v) {
	var a = o[k] || (o[k] = [ 0, 0, 0 ]);
	a[0]++; a[1] += v; if (v > a[2]) a[2] = v;
}
function mergeTotals(into, from) {
	Object.keys(from || {}).forEach(function(k) {
		var a = into[k], b = from[k];
		if (Array.isArray(b)) into[k] = a ? [ a[0] + b[0], a[1] + b[1], Math.max(a[2], b[2]) ] : b;
		else mergeTotals(a || (into[k] = {}), b);
	});
}

function event(type, text, ms) {
	text = redact(text).slice(0, 300);
	/* the same thing over and over is one line with a counter, also when a
	   few refreshes take turns */
	for (var i = delta.ev.length - 1; i >= 0 && i >= delta.ev.length - 5; i--) {
		var last = delta.ev[i];
		if (last[1] === type && last[2] === page && last[3] === text) { last[5] = (last[5] || 1) + 1; last[4] = Math.max(last[4] || 0, ms || 0); return; }
	}
	delta.ev.push([ Date.now(), type, page, text, Math.round(ms || 0), 1 ]);
	if (delta.ev.length > 400) delta.ev.splice(0, 100);
}
function here() { return delta.pages[page] || (delta.pages[page] = {}); }

function kind(url) {
	if (/\/ubus\b/.test(url)) return 'ubus';
	if (/\/luci-static\//.test(url)) return 'static files';
	if (/\/cgi-bin\//.test(url)) return 'LuCI page data';
	var u; try { u = new URL(url, window.location.href); } catch (e) { return 'other'; }
	/* not the router's work: inline images, and add-ons of this browser */
	if (/^(data|blob|about):$/.test(u.protocol)) return 'inline';
	if (!/^https?:$/.test(u.protocol)) return 'browser add-on';
	if (u.host === window.location.host) return 'router: ' + redact(u.pathname).slice(0, 60);
	/* the only outside addresses worth naming; any other is none of our business */
	return /(^|\.)(openwrt\.org|github\.com)$/.test(u.hostname) ? 'internet: ' + u.hostname : 'internet: another site';
}
function record(name, ms, status) {
	/* a refused request says nothing about how fast the router is */
	if (status >= 400) return event('http ' + status, name, ms);
	add(delta.req, name, ms);
	if (ms >= SLOW_REQ) event('slow request', name, ms);
	else if (name !== 'static files' && name !== 'browser add-on' && detailed()) event('request', name, ms);
}
function onResource(e) {
	var k = kind(e.name);
	if (k !== 'ubus' && k !== 'inline') record(k, e.duration, e.responseStatus);   /* ubus is timed by name below */
}

/* what a bundle of calls to the router asks for: "file.exec uniwrt-ota +
   system.info". Program and file names only, never arguments or data. */
function callNames(content) {
	var seen = {};
	(Array.isArray(content) ? content : [ content ]).forEach(function(m) {
		var p = (m && m.params) || [], a = p[3] || {}, f = a.command || a.path;
		/* no method: LuCI asks what this service can do */
		if (p[1] && !p[2]) seen['list ' + p[1]] = 1;
		else if (p[1]) seen[p[1] + '.' + p[2] + (p[1] === 'file' && f ? ' ' + String(f).split('/').pop() : '')] = 1;
	});
	return Object.keys(seen).sort().join(' + ').slice(0, 320) || 'ubus';
}
/* LuCI bundles calls and sends them through request.request() */
function timeCalls() {
	var send = request.request;
	if (typeof(send) != 'function') return;
	request.request = function(url, opt) {
		var res = send.apply(this, arguments);
		/* single calls still waiting to be bundled come through here first */
		if (!opt || opt.nobatch !== true || kind(String(url)) !== 'ubus') return res;
		var name = callNames(opt.content), t0 = performance.now();
		res.then(function(r) { record(name, performance.now() - t0, r && r.status); },
			function(e) { event('error', 'request failed: ' + name + ': ' + ((e && e.message) || e), performance.now() - t0); });
		return res;
	};
}
function observe(type, fn) {
	try {
		if (window.PerformanceObserver && (PerformanceObserver.supportedEntryTypes || []).indexOf(type) >= 0)
			new PerformanceObserver(function(l) { l.getEntries().forEach(fn); }).observe({ type: type, buffered: true });
	} catch (e) {}
}

function save() {
	var d = delta, cap = detailed() ? 1500 : 300;
	if (!d.ev.length && !Object.keys(d.req).length && !Object.keys(d.pages).length) return;
	/* other tabs write as well: add to what is stored now */
	var s = read();
	[ 'pages', 'req', 'load' ].forEach(function(k) { mergeTotals(s[k], d[k]); });
	if (d.fps) { s.fps = s.fps || {}; mergeTotals(s.fps, d.fps); }
	var names = Object.keys(s.req);
	if (names.length > MAX_NAMES)
		names.sort(function(a, b) { return s.req[a][1] - s.req[b][1]; }).slice(0, names.length - MAX_NAMES).forEach(function(n) { delete s.req[n]; });
	s.ev = s.ev.concat(d.ev).slice(-cap);
	delta = fresh();
	try { localStorage.setItem(KEY, JSON.stringify(s)); }
	catch (e) {
		s.ev = s.ev.slice(-50);
		try { localStorage.setItem(KEY, JSON.stringify(s)); } catch (e2) {}
	}
	saved = Date.now();
}
function read() {
	var s = null;
	try { s = JSON.parse(localStorage.getItem(KEY) || 'null'); } catch (e) {}
	/* figures of two versions must not be mixed */
	if (!s || s.v !== 1 || s.version !== version())
		s = { v: 1, version: version(), since: Date.now(), pages: {}, req: {}, load: {}, ev: [] };
	return s;
}

/* what the header's status bar read last; returns the processor load, if there is a new one */
function sample() {
	var i = window.__uniwrtInfo;
	if (!i || i.t === sampled) return;
	sampled = i.t;
	var m = (i.info || {}).memory || {};
	if (i.cpu != null) add(delta.load, 'cpu', i.cpu);
	if (m.total) add(delta.load, 'memory', 100 - 100 * (m.available || m.free || 0) / m.total);
	return i.cpu;
}
/* one high figure is a page that opens. Several in a row explain why everything was slow just then */
function load(cpu) {
	if (cpu == null) return;
	busy = cpu >= BUSY ? busy + 1 : 0;
	if (busy > 1) event('router busy', 'processor at ' + BUSY + '% or more for a while');
}

/* frames per second over two seconds, detailed recording only */
function frames() {
	var n = 0, t0 = 0, last = 0;
	function tick(t) {
		if (document.hidden) return;
		/* the computer slept, or the tab was in the background */
		if (last && t - last > 1000) return;
		last = t;
		if (!t0) t0 = t; else n++;
		if (t - t0 < 2000) return window.requestAnimationFrame(tick);
		var fps = n * 1000 / (t - t0);
		delta.fps = delta.fps || {};
		add(delta.fps, page, fps);
		if (fps < 30) event('low frame rate', Math.round(fps) + ' fps', 0);
	}
	window.requestAnimationFrame(tick);
}

return baseclass.extend({
	start: function() {
		if (started) return;
		started = true;

		window.addEventListener('error', function(ev) {
			if (!ev.message) return;
			event('error', ev.message + ' @ ' + (ev.filename || '?') + ':' + (ev.lineno || 0));
		});
		window.addEventListener('unhandledrejection', function(ev) {
			var r = ev.reason;
			/* left open for a long time: LuCI asks to sign in again, nothing is wrong */
			if (r && r.name === 'SessionError') return event('signed out', 'the session ended');
			event('error', (r && (r.name ? r.name + ': ' : '') + (r.message || '')) || String(r));
		});
		observe('resource', onResource);
		observe('longtask', function(e) {
			add(here(), 'busy', e.duration);
			if (e.duration >= FREEZE) event('freeze', 'page did not react', e.duration);
		});
		timeCalls();

		var nav = (performance.getEntriesByType('navigation') || [])[0];
		if (nav) add(here(), 'answer', nav.responseStart);
		/* LuCI replaces its spinner with the finished page in one go */
		var view = document.getElementById('view');
		if (view && view.querySelector('.spinning') && window.MutationObserver)
			new MutationObserver(function(l, mo) {
				if (view.querySelector(':scope > .spinning')) return;
				mo.disconnect();
				var ms = performance.now();
				add(here(), 'ready', ms);
				event('page', 'ready', ms);
			}).observe(view, { childList: true });
		else add(here(), 'ready', performance.now());

		window.setInterval(function() {
			if (document.hidden) return;
			load(sample());
			if (detailed()) {
				frames();
				if (performance.memory) add(here(), 'heap', performance.memory.usedJSHeapSize / 1048576);
			}
			if (Date.now() - saved > 60000) save();
		}, 20000);
		if (detailed()) window.setTimeout(frames, 4000);
		window.addEventListener('pagehide', function() { sample(); save(); });
	},

	data: function() { save(); return read(); },
	clear: function() { delta = fresh(); try { localStorage.removeItem(KEY); } catch (e) {} },
	detailed: detailed,
	setDetailed: function(on) {
		try { if (on) localStorage.setItem(DETAIL, String(Date.now() + 86400000)); else localStorage.removeItem(DETAIL); } catch (e) {}
		event('recording', on ? 'detailed for 24 hours' : 'normal');
	},
	redact: redact
});
