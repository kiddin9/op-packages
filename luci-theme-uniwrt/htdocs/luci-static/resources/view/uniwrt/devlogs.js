'use strict';
'require view';
'require rpc';
'require fs';
'require ui';
'require devlog-uniwrt as devlog';

/*
 * UniWRT Dev Logs: shows what devlog-uniwrt.js recorded in this browser, and
 * turns it into a report to download and attach to a GitHub issue. Nothing is
 * sent by itself; the report is shown before it is saved.
 */

var ISSUES = 'https://github.com/ox1d3x3/uniwrt-luci/issues/new?template=performance.yml';
var callInfo = rpc.declare({ object: 'system', method: 'info', nobatch: true });
var callDevs = rpc.declare({ object: 'luci-rpc', method: 'getNetworkDevices', nobatch: true });

function ms(v) { return v == null ? '–' : v >= 9950 ? (v / 1000).toFixed(0) + ' s' : v >= 1000 ? (v / 1000).toFixed(1) + ' s' : Math.round(v) + ' ms'; }
function avg(a) { return a && a[0] ? a[1] / a[0] : null; }
function sorted(o, val) { return Object.keys(o || {}).filter(function(k) { return val(o[k]) != null; }).sort(function(a, b) { return val(o[b]) - val(o[a]); }); }
function btn(label, cls, fn) { return E('button', { 'type': 'button', 'class': 'btn cbi-button' + (cls ? ' ' + cls : ''), 'click': fn }, [ label ]); }
function pageName(p) { return p.replace(/^admin-(system-uniwrt|uniwrt)/, 'uniwrt').replace(/^uniwrt$/, 'UniWRT settings').replace(/^admin-/, '').replace(/^uniwrt-/, 'UniWRT ').replace(/-/g, ' / '); }
function stamp(t) { return new Date(t).toISOString().replace('T', ' ').slice(0, 19); }
function errors(d) { return d.ev.filter(function(e) { return e[1] === 'error' || /^http/.test(e[1]); }); }
function count(list) { return list.reduce(function(n, e) { return n + (e[5] || 1); }, 0); }

function table(head, rows, empty) {
	return E('table', { 'class': 'table u-dl-table' }, [
		E('tr', { 'class': 'tr table-titles' }, head.map(function(h, i) { return E('th', { 'class': 'th' + (i ? ' num' : '') }, [ h ]); }))
	].concat(rows.length ? rows.map(function(r) {
		return E('tr', { 'class': 'tr' }, r.map(function(c, i) { return E('td', { 'class': 'td' + (i ? ' num' : ''), 'data-title': head[i] }, [ c ]); }));
	}) : [ E('tr', { 'class': 'tr placeholder' }, [ E('td', { 'class': 'td', 'colspan': head.length }, [ E('em', {}, [ empty ]) ]) ]) ]));
}

return view.extend({
	handleSaveApply: null, handleSave: null, handleReset: null,

	render: function() {
		this.off = document.documentElement.getAttribute('data-uniwrt-devlog') === '0';
		this.box = E('div', { 'class': 'u-dl' });
		this.paint();
		return this.box;
	},

	paint: function() {
		var self = this, d = devlog.data(), det = devlog.detailed(), err = errors(d);
		var pages = sorted(d.pages, function(p) { return avg(p.ready); }), reqs = sorted(d.req, avg).filter(function(n) { return n !== 'static files'; });
		var freezes = d.ev.filter(function(e) { return e[1] === 'freeze'; });
		function card(label, value, sub) {
			return E('div', { 'class': 'u-card' }, [ E('div', { 'class': 'u-card-title' }, [ label ]), E('div', { 'class': 'u-dl-big' }, [ value ]), E('div', { 'class': 'u-card-sub' }, [ sub || '' ]) ]);
		}
		var cpu = avg(d.load.cpu), mem = avg(d.load.memory);

		this.box.replaceChildren.apply(this.box, [
			E('h2', {}, [ _('Dev Logs') ]),
			E('div', { 'class': 'cbi-map-descr' }, [ _('How fast and stable UniWRT runs on this router, recorded in this browser while you use LuCI. Nothing is sent anywhere: if something is slow or breaks, create a report, look through it, and attach it to a GitHub issue.') ]),
			this.off ? E('div', { 'class': 'alert-message warning' }, [ E('p', {}, [ _('Recording is switched off in the UniWRT settings.') ]) ]) : '',
			E('div', { 'class': 'u-dl-actions' }, [
				btn(_('Create report'), 'cbi-button-action important', function(ev) { return self.report(ev.currentTarget); }),
				btn(_('Run speed test'), 'cbi-button-action', function(ev) { return self.speed(ev.currentTarget); }),
				this.off ? '' : btn(det ? _('Stop detailed recording') : _('Record in detail for 24 hours'), '', function() { devlog.setDetailed(!det); self.paint(); }),
				btn(_('Clear'), 'cbi-button-negative', function() { devlog.clear(); self.test = null; self.paint(); })
			]),
			E('p', { 'class': 'u-card-sub' }, [ (det ? _('Recording every request, frame rate and memory use.') : _('Recording totals, errors and anything slow.')) + ' ' + _('Since %s').format(new Date(d.since).toLocaleString()) ]),
			E('div', { 'class': 'u-dl-cards' }, [
				card(_('Slowest page'), pages.length ? ms(avg(d.pages[pages[0]].ready)) : '–', pages.length ? pageName(pages[0]) : ''),
				card(_('Slowest request'), reqs.length ? ms(avg(d.req[reqs[0]])) : '–', reqs[0] || ''),
				card(_('Freezes'), String(count(freezes)), _('page did not react for 0.2 s or more')),
				card(_('Errors'), String(count(err)), cpu != null ? _('router: CPU %s, memory %s on average').format(Math.round(cpu) + '%', mem != null ? Math.round(mem) + '%' : '–') : '')
			]),
			this.test ? E('div', { 'class': 'u-card' }, [ E('div', { 'class': 'u-card-title' }, [ _('Speed test') ]),
				table([ _('What'), _('Typical'), _('Slowest') ], this.test.map(function(t) { return [ t[0] + (t[3] ? ' – ' + _('%d failed').format(t[3]) : ''), ms(t[1]), ms(t[2]) ]; })) ]) : '',
			E('div', { 'class': 'u-card' }, [ E('div', { 'class': 'u-card-title' }, [ _('Pages') ]),
				table([ _('Page'), _('Opened'), _('Router answered'), _('Ready on average'), _('Slowest') ], pages.slice(0, 15).map(function(p) {
					var x = d.pages[p]; return [ pageName(p), String(x.ready[0]), ms(avg(x.answer)), ms(avg(x.ready)), ms(x.ready[2]) ];
				}), _('Nothing recorded yet.')) ]),
			E('div', { 'class': 'u-card' }, [ E('div', { 'class': 'u-card-title' }, [ _('Requests to the router') ]),
				table([ _('Request'), _('Count'), _('Average'), _('Slowest') ], reqs.slice(0, 15).map(function(n) { var a = d.req[n]; return [ n, String(a[0]), ms(avg(a)), ms(a[2]) ]; }), _('Nothing recorded yet.')) ]),
			E('div', { 'class': 'u-card' }, [ E('div', { 'class': 'u-card-title' }, [ _('Latest events') ]),
				table([ _('What'), _('Page'), _('Time'), _('Duration') ], d.ev.slice(-25).reverse().map(function(e) {
					return [ e[1] + ': ' + e[3] + (e[5] > 1 ? ' ×' + e[5] : ''), pageName(e[2]), new Date(e[0]).toLocaleTimeString(), e[4] ? ms(e[4]) : '' ];
				}), _('Nothing recorded yet.')) ])
		].filter(Boolean));
	},

	/* how long this router takes for typical work, one request at a time */
	measure: function() {
		var out = [], tests = [
			[ _('Web server (small file)'), 5, function() { return window.fetch(L.resource('cbi.js'), { cache: 'no-store', credentials: 'same-origin' }).then(function(r) { if (!r.ok) throw new Error('HTTP ' + r.status); return r.text(); }); } ],
			[ _('Simple request (system.info)'), 5, function() { return callInfo(); } ],
			[ _('File read (/proc/stat)'), 3, function() { return fs.read('/proc/stat'); } ],
			[ _('Heavy request (network devices)'), 3, function() { return callDevs(); } ]
		];
		return tests.reduce(function(chain, t) {
			return chain.then(function() {
				var times = [], failed = 0;
				var one = function() {
					var t0 = performance.now();
					return Promise.resolve(t[2]()).then(function() { times.push(performance.now() - t0); }, function() { failed++; })
						.then(function() { if (times.length + failed < t[1]) return one(); });
				};
				return one().then(function() { times.sort(function(a, b) { return a - b; }); out.push([ t[0], times[times.length >> 1], times[times.length - 1], failed ]); });
			});
		}, Promise.resolve()).then(function() { return out; });
	},

	speed: function(b) {
		var self = this;
		b.disabled = true; b.classList.add('spinning');
		return this.measure().then(function(t) { self.test = t; self.paint(); });
	},

	report: function(b) {
		var self = this, denied = false;
		b.disabled = true; b.classList.add('spinning');
		return Promise.all([
			this.test ? Promise.resolve(this.test) : this.measure(),
			fs.exec('/usr/libexec/uniwrt-report').then(function(r) { return (r && r.stdout) || ''; }, function(e) { denied = e.name === 'PermissionError'; return '[router]\nnot available: ' + e.message + '\n'; })
		]).then(function(r) {
			var hint = '';
			self.test = r[0]; self.paint();
			if (/^\[router\]\nnot available/.test(r[1])) {
				/* OpenWrt's web server has no status 499; antivirus programs answer with it */
				var blocked = devlog.data().ev.some(function(e) { return e[1] === 'http 499' && Date.now() - e[0] < 60000; });
				hint = blocked ? _('A program on this computer, most likely an antivirus, blocked the requests to the router. Reload the page and create the report again. If that does not help, add the router to the trusted addresses of that program.')
					: denied ? _('Sign out and in again to allow it, then create the report again.')
					: _('The router did not answer. Reload the page and create the report again.');
			}
			self.preview(self.text(r[0], r[1]), hint);
		});
	},

	text: function(test, router) {
		var d = devlog.data(), o = [], h = document.documentElement, line = function(s) { o.push(s); };
		line('UniWRT Dev Logs report');
		line('created: ' + stamp(Date.now()) + ' UTC');
		line('uniwrt: ' + d.version + ', recording since ' + stamp(d.since) + (devlog.detailed() ? ' (detailed)' : ''));
		line(''); line('[browser]');
		line(navigator.userAgent);
		line('window: ' + window.innerWidth + 'x' + window.innerHeight + ' @' + (window.devicePixelRatio || 1) + ', cores: ' + (navigator.hardwareConcurrency || '?') + ', memory: ' + (navigator.deviceMemory || '?') + ' GB');
		line('animation: ' + (h.getAttribute('data-uniwrt-motion') || '?') + ', reduced motion: ' + window.matchMedia('(prefers-reduced-motion: reduce)').matches);
		line(''); line('[speed test]  typical / slowest');
		test.forEach(function(t) { line(t[0] + ': ' + ms(t[1]) + ' / ' + ms(t[2]) + (t[3] ? '  (' + t[3] + ' failed)' : '')); });
		line(''); line('[router load while LuCI was open]  average / highest');
		[ 'cpu', 'memory' ].forEach(function(k) { var a = d.load[k]; if (a) line(k + ': ' + Math.round(avg(a)) + '% / ' + Math.round(a[2]) + '% (' + a[0] + ' samples)'); });
		line(''); line('[pages]  opened | router answered avg/max | ready avg/max | page busy total');
		sorted(d.pages, function(p) { return avg(p.ready) || 0; }).forEach(function(p) {
			var x = d.pages[p], two = function(a) { return a ? ms(avg(a)) + '/' + ms(a[2]) : '-'; };
			line(p + ': ' + (x.ready ? x.ready[0] : 0) + ' | ' + two(x.answer) + ' | ' + two(x.ready) + ' | ' + (x.busy ? ms(x.busy[1]) + ' in ' + x.busy[0] : '-')
				+ (d.fps && d.fps[p] ? ' | ' + Math.round(avg(d.fps[p])) + ' fps' : '') + (x.heap ? ' | ' + Math.round(x.heap[2]) + ' MB' : ''));
		});
		line(''); line('[requests]  count | average | slowest');
		sorted(d.req, function(a) { return a[1]; }).forEach(function(n) { var a = d.req[n]; line(n + ': ' + a[0] + ' | ' + ms(avg(a)) + ' | ' + ms(a[2])); });
		line(''); line('[events]  UTC');
		d.ev.forEach(function(e) { line(stamp(e[0]) + ' ' + e[1] + ' (' + e[2] + ') ' + e[3] + (e[4] ? ' ' + ms(e[4]) : '') + (e[5] > 1 ? ' x' + e[5] : '')); });
		line('');
		return o.join('\n') + '\n' + devlog.redact(router).trim() + '\n';
	},

	/* a few lines for the issue itself; the rest is in the attached file */
	summary: function(text) {
		var pick = function(re) { var m = text.match(re); return m ? m[0] : ''; };
		var section = function(name, n) { var i = text.indexOf('\n[' + name + ']'); return i < 0 ? '' : text.slice(i + 1).split('\n').slice(0, n).join('\n'); };
		return [ pick(/^uniwrt: .*/m), pick(/^model: .*/m), pick(/^RELEASE: .*/m), pick(/^cores: .*/m), pick(/^MemTotal.*/m), '', section('look at this first', 8), '', section('speed test', 5), '', section('pages', 5) ].join('\n').slice(0, 1500);
	},

	preview: function(text, hint) {
		var name = 'uniwrt-report-' + stamp(Date.now()).slice(0, 16).replace(/[ :]/g, '-') + '.txt';
		var save = function() {
			var url = URL.createObjectURL(new Blob([ text ], { type: 'text/plain' }));
			var a = E('a', { 'href': url, 'download': name, 'style': 'display:none' });
			document.body.appendChild(a); a.click(); a.remove();
			window.setTimeout(function() { URL.revokeObjectURL(url); }, 10000);
		};
		var area = E('textarea', { 'class': 'u-dl-report', 'readonly': 'readonly', 'rows': 16, 'aria-label': _('Report') }, [ text ]), self = this;
		/* what the router's own checks noticed (/usr/share/uniwrt/diag.uc) */
		var found = ((text.match(/\n\[look at this first\]\n([\s\S]*?)\n\n/) || [])[1] || '').split('\n').filter(function(l) { return l.charAt(0) === '!'; });
		ui.showModal(_('Report'), [
			hint ? E('div', { 'class': 'alert-message warning' }, [ E('p', {}, [ E('strong', {}, [ _('The part about the router is missing.') ]), ' ', hint ]) ]) : '',
			E('p', {}, [ _('This is everything the report contains. Addresses, Wi-Fi names, device names and the hostname are replaced, and passwords are never included. Please still look through it before sharing: GitHub issues are public.') ]),
			found.length ? E('div', { 'class': 'alert-message warning u-dl-found' }, [
				E('strong', {}, [ _('Look at this first') ]), E('ul', {}, found.map(function(l) { return E('li', {}, [ l.slice(2) ]); }))
			]) : '',
			area,
			E('p', { 'class': 'u-card-sub' }, [ _('To report a problem: download the file, open the issue page, and drop the file into it.') ]),
			E('div', { 'class': 'right' }, [
				btn(_('Close'), '', ui.hideModal), ' ',
				btn(_('Copy'), '', function(ev) {
					var b = ev.currentTarget, ok = function() { b.textContent = _('Copied'); };
					/* the clipboard API needs HTTPS, which routers rarely have */
					if (navigator.clipboard && window.isSecureContext) return navigator.clipboard.writeText(text).then(ok);
					area.focus(); area.select();
					if (document.execCommand('copy')) ok();
				}), ' ',
				btn(_('Open issue page'), '', function() { window.open(ISSUES + '&summary=' + encodeURIComponent(self.summary(text)), '_blank', 'noopener'); }), ' ',
				btn(_('Download'), 'cbi-button-positive important', save)
			])
		]);
	}
});
