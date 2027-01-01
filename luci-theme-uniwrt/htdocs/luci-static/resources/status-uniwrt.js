'use strict';
'require baseclass';
'require rpc';
'require poll';
'require fs';

var callSystemInfo = rpc.declare({ object: 'system', method: 'info' });
var callInterfaceDump = rpc.declare({ object: 'network.interface', method: 'dump', expect: { 'interface': [] } });
var callDeviceStatus = rpc.declare({ object: 'network.device', method: 'status', params: ['name'] });

/* Count a number shown in `el` from its previous value to `to` over `ms`
   (one shared requestAnimationFrame loop for the whole page, running only
   while something is moving; text is rewritten only when the formatted
   value changes). `to` may be an array for texts built from several numbers.
   Skipped (set directly) for reduced motion and hidden tabs. */
function tween(el, to, fmt, ms) {
	if (!el) return;
	var T = window.__uniwrtTween || (window.__uniwrtTween = (function() {
		var items = new Map(), raf = 0;
		function ease(k) { return k < .5 ? 2 * k * k : 1 - Math.pow(-2 * k + 2, 2) / 2; }
		function mix(a, b, e) { return Array.isArray(b) ? b.map(function(v, i) { return a[i] + (v - a[i]) * e; }) : a + (b - a) * e; }
		function show(el, v, fmt) { var s = fmt(v); if (el.textContent !== s) el.textContent = s; }
		function step(t) {
			raf = 0;
			items.forEach(function(it, el) {
				var k = Math.min(1, (t - it.t0) / it.ms);
				el._uv = mix(it.from, it.to, ease(k));
				/* text changes need layout: ~20 updates a second reads as smooth counting */
				if (k >= 1 || t - (it.shown || 0) >= 48) { it.shown = t; show(el, el._uv, it.fmt); }
				if (k >= 1) items.delete(el);
			});
			if (items.size) raf = window.requestAnimationFrame(step);
		}
		return function(el, to, fmt, ms) {
			var from = el._uv, still = document.hidden ||
				(window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches);
			var ok = from != null && (Array.isArray(to) ? Array.isArray(from) && from.length === to.length && to.every(isFinite) && from.every(isFinite) : isFinite(from) && isFinite(to));
			if (!ok || still) { items.delete(el); el._uv = to; show(el, to, fmt); return; }
			items.set(el, { from: from, to: to, fmt: fmt, ms: ms || 800, t0: window.performance.now() });
			if (!raf) raf = window.requestAnimationFrame(step);
		};
	})());
	T(el, to, fmt, ms);
}

return baseclass.extend({
	prevStats: null, prevTime: null,
	netDevice: null, netLabel: null, netChecked: false,
	numCores: 1,

	__init__: function() {
		var self = this, known = null;
		/* the core count never changes: read /proc/cpuinfo once per browser session */
		try { known = parseInt(sessionStorage.getItem('uniwrt-cores'), 10) || null; } catch (e) {}
		this.cores = known ? Promise.resolve(known) : L.resolveDefault(fs.read('/proc/cpuinfo'), '').then(function(text) {
			var m = String(text || '').match(/^processor\s*:/gm), n = (m && m.length) || 1;
			try { sessionStorage.setItem('uniwrt-cores', n); } catch (e) {}
			return n;
		});
		this.knownCores = known;
		this.cores.then(function(n) { self.numCores = n; });
		this.setup();
	},

	/* Enhanced animation: the light live figures refresh every 2 s instead of
	   5 s. Setting (System -> UniWRT Theme): auto = on with 2+ CPU cores. */
	interval: function(cores) {
		var m = document.documentElement.getAttribute('data-uniwrt-motion');
		return (m === '1' || (m !== '0' && cores >= 2)) ? 2 : 5;
	},

	icons: {
		cpu:    '<svg xmlns="http://www.w3.org/2000/svg" class="indicator-icon" viewBox="0 0 14 14" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><polyline points="1 9 4 4 7 11 10 2 13 9"/></svg>',
		ram:    '<svg xmlns="http://www.w3.org/2000/svg" class="indicator-icon" viewBox="0 0 14 14" fill="none" stroke="currentColor" stroke-width="1" stroke-linecap="round" stroke-linejoin="round"><path d="M1 3 H13 V10 H8 V9 H6 V10 H1 Z"/><rect x="2.2" y="4.5" width="2" height="3"/><rect x="6" y="4.5" width="2" height="3"/><rect x="9.8" y="4.5" width="2" height="3"/></svg>',
		net:    '<svg xmlns="http://www.w3.org/2000/svg" class="indicator-icon" viewBox="0 0 14 14" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><line x1="7" y1="1" x2="7" y2="13"/><polyline points="3 4 7 1 11 4"/><polyline points="3 10 7 13 11 10"/></svg>',
		uptime: '<svg xmlns="http://www.w3.org/2000/svg" class="indicator-icon" viewBox="0 0 14 14" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><circle cx="7" cy="7" r="6"/><polyline points="7 3 7 7 10 9"/></svg>'
	},

	makeIcon: function(name) {
		var markup = this.icons[name];
		if (!markup) return document.createTextNode('');
		var doc = new DOMParser().parseFromString(markup, 'image/svg+xml');
		return document.importNode(doc.documentElement, true);
	},

	chip: function(name, title) {
		var el = document.createElement('span');
		el.className = 'u-chip';
		el.setAttribute('data-indicator', name);
		el.title = title;
		el.appendChild(this.makeIcon(name));
		var val = document.createElement('span');
		val.className = 'indicator-value';
		var cached = null;
		try { cached = sessionStorage.getItem('uniwrt-stat-' + name); } catch(e) {}
		val.textContent = cached || '--';
		/* the next page carries on counting from the value shown on the last one */
		if (cached && /%$/.test(cached)) val._uv = parseFloat(cached);
		el.appendChild(val);
		return el;
	},

	setLevel: function(el, level) { el.setAttribute('data-level', level); },

	setup: function() {
		this.box = document.getElementById('u-stats');
		if (!this.box) return;
		this.cpuEl = this.chip('cpu', _('CPU Load'));
		this.ramEl = this.chip('ram', _('Memory Usage'));
		this.uptimeEl = this.chip('uptime', _('Uptime'));
		this.box.appendChild(this.cpuEl);
		this.box.appendChild(this.ramEl);
		this.box.appendChild(this.uptimeEl);
		if (document.documentElement.getAttribute('data-uniwrt-inet') !== '0')
			this.setupInternet();
		this.tick();
		/* use LuCI's poll loop instead of setInterval so it batches with the
		   framework's polling; tick() itself skips while the tab is hidden */
		/* Start straight away, as LuCI's own loop expects: starting it later,
		   after LuCI has set up its header indicators, would add a
		   "Refreshing" badge. The pace is the remembered one (or 5 s on the
		   very first page), switched once the core count is known; the new
		   task is added before the old one goes, so the loop never stops. */
		var self = this, task = L.bind(this.tick, this);
		this.every = this.knownCores ? this.interval(this.knownCores) : 5;
		try { window.__uniwrtEvery = this.every; } catch (e) {}
		poll.add(task, this.every);
		poll.start();
		this.cores.then(function(n) {
			var every = self.interval(n);
			if (every === self.every) return;
			poll.add(L.bind(self.tick, self), every);
			poll.remove(task);
			self.every = every;
			try { window.__uniwrtEvery = every; } catch (e) {}
		});
	},

	/* Internet light: one ping to 1.1.1.1 (8.8.8.8 if that fails) every 30 s,
	   only while the tab is visible. The last answer is kept for the browser
	   session so a page change shows it at once instead of re-checking. */
	setupInternet: function() {
		var el = document.createElement('span'), dot = document.createElement('i'), txt = document.createElement('span');
		el.className = 'u-chip u-inet';
		dot.className = 'u-inet-dot';
		txt.className = 'indicator-value';
		el.appendChild(dot); el.appendChild(txt);
		this.box.insertBefore(el, this.box.firstChild);
		this.inetEl = el; this.inetTxt = txt;

		var last = null, self = this;
		try { last = JSON.parse(sessionStorage.getItem('uniwrt-inet') || 'null'); } catch (e) {}
		this.showInternet(last ? last.ok : null);
		var wait = last ? Math.max(0, 30000 - (Date.now() - last.t)) : 0;
		/* one timer only, also when the tab is shown again while a ping still runs */
		var plan = function(ms) { clearTimeout(self.inetTimer); self.inetTimer = setTimeout(run, ms); };
		var run = function() {
			if (document.hidden) return plan(5000);
			self.checkInternet().then(function() { plan(30000); });
		};
		plan(wait);
		document.addEventListener('visibilitychange', function() {
			if (document.hidden) return;
			var l = null;
			try { l = JSON.parse(sessionStorage.getItem('uniwrt-inet') || 'null'); } catch (e) {}
			if (!l || Date.now() - l.t > 30000) { clearTimeout(self.inetTimer); run(); }
		});
	},

	checkInternet: function() {
		var self = this;
		if (this.inetBusy) return this.inetBusy;
		/* true: replies; false: no reply; null: could not run ping at all
		   (e.g. the login session expired), which says nothing about the
		   internet, so the light is left as it was */
		var ping = function(ip) {
			return fs.exec('/bin/ping', [ '-c', '1', '-W', '2', '-q', ip ])
				.then(function(r) { return r && r.code === 0; }, function() { return null; });
		};
		return (this.inetBusy = ping('1.1.1.1').then(function(ok) { return ok || ping('8.8.8.8').then(function(ok2) { return ok2 == null ? ok : ok2; }); }).then(function(ok) {
			self.inetBusy = null;
			if (ok == null) return;
			try { sessionStorage.setItem('uniwrt-inet', JSON.stringify({ ok: ok, t: Date.now() })); } catch (e) {}
			self.showInternet(ok);
			document.dispatchEvent(new CustomEvent('uniwrt-internet', { detail: { ok: ok } }));
		}));
	},

	showInternet: function(ok) {
		if (!this.inetEl) return;
		this.inetEl.setAttribute('data-state', ok == null ? 'unknown' : ok ? 'up' : 'down');
		this.inetTxt.textContent = ok == null ? _('Internet') : ok ? _('Online') : _('Offline');
		this.inetEl.title = ok == null ? _('Checking internet access…')
			: ok ? _('The router can reach the internet') : _('The router cannot reach the internet');
	},

	/* One round at a time. A busy router (a Wi-Fi scan, an upgrade) can take
	   seconds to answer: asking again meanwhile makes it slower still, and the
	   waiting requests take up every connection the browser has, so that even
	   the next page has to queue. */
	tick: function() {
		var self = this;
		/* LuCI's poll loop keeps running in background tabs; don't make the
		   router answer system.info for a page nobody is looking at */
		if (document.hidden) return;
		if (this.asking) return this.asking;
		var done = function() { self.asking = null; };
		return (this.asking = Promise.all([ this.askSystem(), this.askNet() ]).then(done, done));
	},

	askSystem: function() {
		var self = this;
		/* system.info and the kernel's CPU counters go out in the same batch;
		   CPU usage is the busy share of CPU time since the previous tick */
		return Promise.all([
			L.resolveDefault(callSystemInfo(), {}),
			L.resolveDefault(fs.read('/proc/stat'), '')
		]).then(function(r) {
			var info = r[0];
			self.cpuUsage(r[1]);
			self.updateSystem(info);
			/* publish for same-page consumers (the overview dashboard) so the two
			   widgets don't both hit the router every poll cycle, and show the
			   same CPU figure */
			try { window.__uniwrtInfo = { t: Date.now(), info: info, cpu: self.cpuPct }; } catch (e) {}
		});
	},

	askNet: function() {
		var self = this;
		if (!this.netChecked) {
			this.netChecked = true;
			/* which port leads to the internet: found once, then remembered for ten
			   minutes, so a new page asks for its counters and nothing else */
			var up = null;
			try { up = JSON.parse(sessionStorage.getItem('uniwrt-uplink') || 'null'); } catch (e) {}
			if (up && up.dev && Date.now() >= up.t && Date.now() - up.t < 600000) {
				this.netDevice = up.dev; this.netLabel = up.label; this.netKept = true;
				this.showNet();
				return this.pollNet();
			}
			return L.resolveDefault(callInterfaceDump(), []).then(function(ifaces) {
				var find = function(test) { for (var i = 0; i < ifaces.length; i++) if (test(ifaces[i])) return ifaces[i]; };
				/* 'wan' / 'wan6' by name; otherwise whatever holds the default
				   route (e.g. 'lan' on an access point behind a main router) */
				var w = find(function(i) { return i.interface === 'wan'; })
				     || find(function(i) { return i.interface === 'wan6'; })
				     || find(function(i) { return i.up && (i.route || []).some(function(r) { return r.target === '0.0.0.0' && r.mask === 0; }); });
				return self.resolveDevice(w ? (w.l3_device || w.device) : 'wan');
			});
		}
		return this.netDevice ? this.pollNet() : null;
	},

	resolveDevice: function(devName) {
		var self = this;
		return L.resolveDefault(callDeviceStatus(devName), {}).then(function(dev) {
			if (!dev) return;
			var members = dev['bridge-members'];
			if (dev.type === 'bridge' && members && members.length > 0)
				/* the uplink port carries everything, so it is the busiest wired member */
				return L.resolveDefault(callDeviceStatus(), {}).then(function(all) {
					var best = null, most = -1;
					members.forEach(function(m) {
						if (/^(wl|phy|wlan|ath|ra|rai|apcli)\d/.test(m)) return;
						var st = (all && all[m] || {}).statistics || {}, b = (st.rx_bytes || 0) + (st.tx_bytes || 0);
						if (b > most) { most = b; best = m; }
					});
					self.netDevice = best || members[0];
					return self.netDevice;
				});
			if (dev.statistics) self.netDevice = devName;
			return self.netDevice;
		}).then(function() {
			if (!self.netDevice) return;

			return L.resolveDefault(callDeviceStatus(self.netDevice), {}).then(function(phys) {
				if (phys && phys.devtype === 'dsa' && phys['hw-tc-offload'] && phys.conduit) {
					self.netLabel = self.netDevice;
					self.netDevice = phys.conduit;
				}
				try { sessionStorage.setItem('uniwrt-uplink', JSON.stringify({ t: Date.now(), dev: self.netDevice, label: self.netLabel })); } catch (e) {}
				self.showNet();
				return self.pollNet();
			});
		});
	},

	showNet: function() {
		if (this.netEl) return;
		this.netEl = this.chip('net', _('Throughput'));
		this.box.insertBefore(this.netEl, this.uptimeEl);
	},

	pollNet: function() {
		var self = this, answer = L.resolveDefault(callDeviceStatus(this.netDevice), {});
		/* the Overview draws the same counters */
		window.__uniwrtNet = { dev: this.netDevice, t: Date.now(), answer: answer };
		return answer.then(function(dev) {
			/* the remembered port is gone: look for it again */
			if (self.netKept && !(dev && dev.statistics)) {
				try { sessionStorage.removeItem('uniwrt-uplink'); } catch (e) {}
				self.netDevice = null; self.netLabel = null; self.netKept = self.netChecked = false;
				self.prevStats = self.prevTime = null;
				return;
			}
			self.updateNet(dev);
		});
	},

	/* first line of /proc/stat: cpu user nice system idle iowait irq softirq steal ... */
	cpuUsage: function(stat) {
		var m = String(stat || '').match(/^cpu\s+([\d\s]+)/);
		if (!m) { this.cpuPct = null; return; }
		var v = m[1].trim().split(/\s+/).map(Number), total = 0;
		for (var i = 0; i < v.length && i < 8; i++) total += v[i];   /* guest time is already in user */
		var idle = v[3] + (v[4] || 0), p = this.prevCpu, now = Date.now();
		/* after a pause (background tab) the difference would be a long average */
		var raw = (p && total > p.total && now - p.t < 20000) ? Math.max(0, Math.min(100, (1 - (idle - p.idle) / (total - p.total)) * 100)) : null;
		/* light smoothing: the busy share of a 5 s window swings a lot on a router */
		this.cpuPct = raw == null ? null : (this.cpuPct == null ? raw : this.cpuPct * .4 + raw * .6);
		this.prevCpu = { total: total, idle: idle, t: now };
	},

	updateSystem: function(info) {
		if (!info) return;
		if (info.load && info.load.length) {
			var load1 = info.load[0] / 65536;
			/* real CPU usage once two readings exist; the load average until then
			   (and wherever the counters can't be read) */
			var pct = this.cpuPct != null ? this.cpuPct : Math.min(load1 / this.numCores, 1) * 100;
			var s = pct.toFixed(0) + '%';
			tween(this.cpuEl.querySelector('.indicator-value'), pct, function(v) { return v.toFixed(0) + '%'; });
			try { sessionStorage.setItem('uniwrt-stat-cpu', s); } catch(e) {}
			this.cpuEl.title = _('CPU: %s (load %s, cores: %d)').format(s, load1.toFixed(2), this.numCores);
			this.setLevel(this.cpuEl, pct < 60 ? 'ok' : pct < 85 ? 'warn' : 'crit');
		}
		if (info.memory && info.memory.total) {
			var total = info.memory.total;
			var avail = info.memory.available || info.memory.free;
			var pct = ((total - avail) / total * 100).toFixed(0);
			tween(this.ramEl.querySelector('.indicator-value'), +pct, function(v) { return v.toFixed(0) + '%'; });
			try { sessionStorage.setItem('uniwrt-stat-ram', pct + '%'); } catch(e) {}
			this.ramEl.title = _('Memory: %s / %s (%s)').format(this.fmtBytes(total - avail), this.fmtBytes(total), pct + '%');
			this.setLevel(this.ramEl, pct < 60 ? 'ok' : pct < 85 ? 'warn' : 'crit');
		}
		if (info.uptime) {
			var u = this.fmtUptime(info.uptime);
			this.uptimeEl.querySelector('.indicator-value').textContent = u;
			try { sessionStorage.setItem('uniwrt-stat-uptime', u); } catch(e) {}
			this.uptimeEl.title = _('Uptime: %s').format(u);
		}
	},

	updateNet: function(dev) {
		if (!dev || !dev.statistics || !this.netEl) return;
		var now = Date.now() / 1000;
		var rx = dev.statistics.rx_bytes || 0, tx = dev.statistics.tx_bytes || 0;
		if (this.prevStats && this.prevTime) {
			var dt = now - this.prevTime;
			if (dt > 0) {
				var rxS = Math.max((rx - this.prevStats.rx) / dt, 0);
				var txS = Math.max((tx - this.prevStats.tx) / dt, 0);
				var txt = '\u2193' + this.fmtMbps(rxS) + ' \u2191' + this.fmtMbps(txS) + ' Mbps';
				var self = this;
				tween(this.netEl.querySelector('.indicator-value'), [ rxS, txS ], function(v) {
					return '\u2193' + self.fmtMbps(v[0]) + ' \u2191' + self.fmtMbps(v[1]) + ' Mbps';
				});
				try { sessionStorage.setItem('uniwrt-stat-net', txt); } catch(e) {}
				this.netEl.title = (this.netLabel || this.netDevice) + ': \u2193 ' + this.fmtSpeedFull(rxS) + ' / \u2191 ' + this.fmtSpeedFull(txS);
				var peak = Math.max(rxS, txS);
				this.setLevel(this.netEl, peak < 1048576 ? 'ok' : peak < 52428800 ? 'active' : 'busy');
			}
		}
		this.prevStats = { rx: rx, tx: tx };
		this.prevTime = now;
	},

	fmtUptime: function(s) {
		var d = Math.floor(s / 86400), h = Math.floor((s % 86400) / 3600), m = Math.floor((s % 3600) / 60);
		return d > 0 ? _('%dd %dh').format(d, h) : _('%dh %dm').format(h, m);
	},
	fmtBytes: function(b) {
		if (b >= 1073741824) return (b / 1073741824).toFixed(1) + ' GB';
		if (b >= 1048576) return (b / 1048576).toFixed(0) + ' MB';
		return (b / 1024).toFixed(0) + ' KB';
	},
	fmtMbps: function(bps) {
		var mbps = bps * 8 / 1e6;            /* bytes/s -> Mbps */
		if (mbps >= 100) return mbps.toFixed(0);
		if (mbps >= 10)  return mbps.toFixed(1);
		return mbps.toFixed(2);
	},
	fmtSpeedFull: function(bps) {
		var bits = bps * 8;
		if (bits >= 1e9) return (bits / 1e9).toFixed(1) + ' Gbps';
		if (bits >= 1e6) return (bits / 1e6).toFixed(1) + ' Mbps';
		if (bits >= 1e3) return (bits / 1e3).toFixed(1) + ' kbps';
		return Math.round(bits) + ' bps';
	}
});
