'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const carbonSrc = fs.readFileSync('htdocs/luci-static/carbon/carbon.js', 'utf8');
const topoPath = 'htdocs/luci-static/carbon/topology.js';

function createEnv({
	lang = 'en',
	catalogue = null,
	reducedMotion = false,
	hasResizeObserver = true,
	customLogoSrc = null,
	hasAnimate = true,
	hasCanvas = true
} = {}) {
	const topoSrc = fs.readFileSync(topoPath, 'utf8');
	const state = { reducedMotion: !!reducedMotion, hidden: false };
	const docListeners = new Map();
	const winListeners = new Map();
	const rafQueue = new Map();
	const resizeObservers = [];
	const animations = [];
	const canvasOps = [];
	let rafSeq = 0;
	let rafClock = 100;

	const addListener = (map, type, fn) => {
		if (typeof fn !== 'function') return;
		let set = map.get(type);
		if (!set) map.set(type, set = new Set());
		set.add(fn);
	};
	const removeListener = (map, type, fn) => {
		const set = map.get(type);
		if (set) set.delete(fn);
	};
	const dispatchFrom = (map, type, evt) => {
		const set = map.get(type);
		if (!set) return;
		Array.from(set).forEach((fn) => fn(evt || { type }));
	};

	const parseClasses = (str) => String(str || '').trim().split(/\s+/).filter(Boolean);

	function makeElement(tag, ns) {
		const attrs = Object.create(null);
		const styleProps = Object.create(null);
		const listeners = new Map();
		let classes = [];
		let html = '';

		const el = {
			nodeType: 1,
			tagName: ns ? String(tag) : String(tag || 'div').toUpperCase(),
			namespaceURI: ns || null,
			parentNode: null,
			childNodes: [],
			dataset: {},
			title: '',
			_connected: false,
			_rect: null,
			get children() {
				return this.childNodes.filter((c) => c.nodeType === 1);
			},
			get isConnected() {
				let cur = this;
				while (cur) {
					if (cur._connected) return true;
					cur = cur.parentNode;
				}
				return false;
			},
			get className() {
				return classes.join(' ');
			},
			set className(v) {
				classes = parseClasses(v);
				attrs.class = classes.join(' ');
			},
			classList: {
				add(...names) {
					names.forEach((n) => {
						if (n && classes.indexOf(n) < 0) classes.push(n);
					});
					attrs.class = classes.join(' ');
				},
				remove(...names) {
					classes = classes.filter((c) => names.indexOf(c) < 0);
					attrs.class = classes.join(' ');
				},
				contains(n) {
					return classes.indexOf(n) >= 0;
				},
				toggle(n, force) {
					const has = classes.indexOf(n) >= 0;
					const next = force === undefined ? !has : !!force;
					if (next && !has) classes.push(n);
					else if (!next && has) classes = classes.filter((c) => c !== n);
					attrs.class = classes.join(' ');
					return next;
				}
			},
			style: {
				setProperty(k, v) { styleProps[k] = String(v); },
				getPropertyValue(k) { return Object.prototype.hasOwnProperty.call(styleProps, k) ? styleProps[k] : ''; },
				removeProperty(k) { delete styleProps[k]; }
			},
			setAttribute(k, v) {
				const s = String(v);
				if (k === 'class') {
					el.className = s;
					return;
				}
				attrs[k] = s;
				if (k === 'title') el.title = s;
			},
			getAttribute(k) {
				if (k === 'class') return classes.length || Object.prototype.hasOwnProperty.call(attrs, 'class') ? classes.join(' ') : null;
				return Object.prototype.hasOwnProperty.call(attrs, k) ? attrs[k] : null;
			},
			removeAttribute(k) {
				if (k === 'class') classes = [];
				delete attrs[k];
			},
			addEventListener(type, fn) { addListener(listeners, type, fn); },
			removeEventListener(type, fn) { removeListener(listeners, type, fn); },
			dispatchEvent(evt) { dispatchFrom(listeners, evt.type, evt); },
			click() {
				dispatchFrom(listeners, 'click', { type: 'click', target: el, preventDefault() {}, stopPropagation() {} });
			},
			appendChild(child) {
				if (!child) return child;
				if (child.parentNode && typeof child.parentNode.removeChild === 'function')
					child.parentNode.removeChild(child);
				child.parentNode = el;
				el.childNodes.push(child);
				return child;
			},
			removeChild(child) {
				const idx = el.childNodes.indexOf(child);
				if (idx >= 0) {
					el.childNodes.splice(idx, 1);
					child.parentNode = null;
				}
				return child;
			},
			insertBefore(child, ref) {
				if (!child) return child;
				if (child.parentNode && typeof child.parentNode.removeChild === 'function')
					child.parentNode.removeChild(child);
				const idx = ref ? el.childNodes.indexOf(ref) : -1;
				child.parentNode = el;
				if (idx >= 0) el.childNodes.splice(idx, 0, child);
				else el.childNodes.push(child);
				return child;
			},
			get textContent() {
				if (!el.childNodes.length) return '';
				return el.childNodes.map((c) => (c.nodeType === 3 ? c.data : c.textContent)).join('');
			},
			set textContent(v) {
				el.childNodes.forEach((c) => { c.parentNode = null; });
				el.childNodes = [];
				html = '';
				const s = v == null ? '' : String(v);
				if (s !== '') el.appendChild({ nodeType: 3, data: s, parentNode: null });
			},
			get innerHTML() {
				return html;
			},
			set innerHTML(v) {
				el.childNodes.forEach((c) => { c.parentNode = null; });
				el.childNodes = [];
				html = v == null ? '' : String(v);
			},
			getBoundingClientRect() {
				const r = el._rect;
				if (!r) return { left: 0, top: 0, right: 0, bottom: 0, width: 0, height: 0 };
				const left = r.left || 0;
				const top = r.top || 0;
				const right = r.right != null ? r.right : left + (r.width || 0);
				const bottom = r.bottom != null ? r.bottom : top + (r.height || 0);
				return { left, top, right, bottom, width: right - left, height: bottom - top };
			}
		};

		if (hasCanvas && !ns && String(tag || '').toLowerCase() === 'canvas') {
			el.width = 0;
			el.height = 0;
			let ctx2d = null;
			el.getContext = function (kind) {
				if (kind !== '2d') return null;
				if (!ctx2d) {
					ctx2d = {
						globalAlpha: 1,
						globalCompositeOperation: 'source-over',
						lineCap: 'butt',
						lineJoin: 'miter',
						lineWidth: 1,
						strokeStyle: '#000',
						fillStyle: '#000',
						setTransform() {},
						scale() {},
						clearRect(x, y, w, h) { canvasOps.push({ el, op: 'clearRect', w, h }); },
						createRadialGradient() { return { addColorStop() {} }; },
						fillRect() {},
						beginPath() {},
						arc() {},
						fill() {},
						moveTo() {},
						lineTo() {},
						stroke() { canvasOps.push({ el, op: 'stroke', strokeStyle: this.strokeStyle, lineWidth: this.lineWidth, alpha: this.globalAlpha }); },
						drawImage(img, x, y, w, h) { canvasOps.push({ el, op: 'drawImage', x, y, w, h, alpha: this.globalAlpha }); }
					};
				}
				return ctx2d;
			};
		}
		if (hasAnimate) {
			el.animate = function (kf, opts) {
				const anim = {
					el, keyframes: kf, opts, playbackRate: 1, currentTime: 0, cancelled: false,
					cancel() { this.cancelled = true; }
				};
				animations.push(anim);
				return anim;
			};
		}
		return el;
	}

	const rootEl = makeElement('html');
	rootEl._connected = true;
	const origRootGetAttr = rootEl.getAttribute.bind(rootEl);
	rootEl.getAttribute = (n) => (n === 'lang' ? lang : origRootGetAttr(n));

	const body = makeElement('body');
	rootEl.appendChild(body);

	let customLogoEl = null;
	const setCustomLogo = (src) => {
		if (src == null) {
			customLogoEl = null;
			return;
		}
		customLogoEl = makeElement('img');
		customLogoEl.className = 'cb-brand-logo';
		customLogoEl.setAttribute('data-custom', '');
		customLogoEl.setAttribute('src', src);
	};
	if (customLogoSrc != null) setCustomLogo(customLogoSrc);

	const rmListeners = new Map();
	const rmMql = {
		get matches() { return state.reducedMotion; },
		addEventListener(type, fn) { addListener(rmListeners, type, fn); },
		removeEventListener(type, fn) { removeListener(rmListeners, type, fn); }
	};

	const window = {
		localStorage: { getItem: () => null, setItem() {} },
		matchMedia: (q) => (String(q).indexOf('prefers-reduced-motion') >= 0
			? rmMql
			: { matches: false, addEventListener() {}, removeEventListener() {} }),
		addEventListener(type, fn) { addListener(winListeners, type, fn); },
		removeEventListener(type, fn) { removeListener(winListeners, type, fn); },
		dispatchEvent(evt) { dispatchFrom(winListeners, evt.type, evt); },
		requestAnimationFrame(cb) {
			const id = ++rafSeq;
			rafQueue.set(id, cb);
			return id;
		},
		cancelAnimationFrame(id) {
			rafQueue.delete(id);
		},
		atob: (b64) => Buffer.from(b64, 'base64').toString('latin1'),
		Carbon: catalogue ? { I18N: catalogue } : undefined
	};

	const document = {
		currentScript: { src: '/luci-static/carbon/carbon.js?v=1.2.0' },
		documentElement: rootEl,
		body,
		get hidden() { return state.hidden; },
		querySelector: (sel) => (sel === '.cb-brand-logo[data-custom]' ? customLogoEl : null),
		getElementById: () => null,
		createElement: (tag) => makeElement(tag, null),
		createElementNS: (ns, tag) => makeElement(tag, ns),
		createTextNode: (t) => ({ nodeType: 3, data: String(t), parentNode: null }),
		addEventListener(type, fn) { addListener(docListeners, type, fn); },
		removeEventListener(type, fn) { removeListener(docListeners, type, fn); },
		dispatchEvent(evt) { dispatchFrom(docListeners, evt.type, evt); }
	};

	class MockResizeObserver {
		constructor(cb) {
			this.cb = cb;
			this.observed = [];
			this.disconnected = false;
			resizeObservers.push(this);
		}
		observe(target) { this.observed.push(target); }
		unobserve(target) { this.observed = this.observed.filter((x) => x !== target); }
		disconnect() { this.disconnected = true; this.observed = []; }
		trigger() { if (!this.disconnected) this.cb([]); }
	}

	const ctx = { window, document, navigator: { language: lang }, Intl, Map, Set, WeakSet, setTimeout, clearTimeout, console };
	if (hasResizeObserver) {
		ctx.ResizeObserver = MockResizeObserver;
		window.ResizeObserver = MockResizeObserver;
	}
	vm.runInNewContext(carbonSrc, ctx);
	vm.runInNewContext(topoSrc, ctx);

	return {
		C: window.Carbon,
		window,
		document,
		state,
		docListeners,
		winListeners,
		rmListeners,
		rafQueue,
		resizeObservers,
		animations,
		canvasOps,
		setCustomLogo,
		setReducedMotion(val) {
			state.reducedMotion = !!val;
			dispatchFrom(rmListeners, 'change', { type: 'change', matches: state.reducedMotion });
		},
		flushRaf(stepMs = 16) {
			const batch = Array.from(rafQueue.entries());
			rafQueue.clear();
			rafClock += stepMs;
			batch.forEach(([, cb]) => cb(rafClock));
		}
	};
}

function loadAll(opts) {
	return createEnv(opts).C;
}

function findAll(root, pred, out = []) {
	if (!root) return out;
	if (root.nodeType === 1 && pred(root)) out.push(root);
	(root.childNodes || []).forEach((c) => findAll(c, pred, out));
	return out;
}

const byClass = (root, cls) => findAll(root, (el) => el.classList.contains(cls));
const oneByClass = (root, cls) => byClass(root, cls)[0] || null;

const plain = (x) => JSON.parse(JSON.stringify(x));

test('topologyModel resolves multi-WAN, dual-stack merge, softwire, full-tunnel VPN, NAT and AP mode', () => {
	const C = loadAll();
	const M = C.topologyModel;

	const devs = {
		wan: { devtype: 'dsa', up: true, carrier: true, speed: '2500F', statistics: { rx_bytes: 1000, tx_bytes: 500 } },
		'pppoe-wan': { devtype: 'ppp', up: true, carrier: true, statistics: { rx_bytes: 900, tx_bytes: 400 } },
		eth2: { devtype: 'ethernet', up: true, carrier: true, speed: '1000F', 'link-supported': ['1000baseT-F'] },
		wg0: { devtype: 'wireguard', up: true },
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['lan1', 'lan2', 'phy0-ap0'] },
		lan1: { devtype: 'dsa', up: true, carrier: true, speed: '2500F', macaddr: '00:11:22:33:44:01' },
		lan2: { devtype: 'dsa', up: true, carrier: true, speed: '1000F', macaddr: '00:11:22:33:44:02' }
	};
	const ifs = [
		{ interface: 'loopback', up: true, proto: 'static', device: 'lo', l3_device: 'lo', route: [] },
		{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }], route: [] },
		{ interface: 'wan', up: true, proto: 'pppoe', device: 'wan', l3_device: 'pppoe-wan', metric: 10, 'ipv4-address': [{ address: '100.64.23.18', mask: 32 }], 'dns-server': ['1.1.1.1'], route: [{ target: '0.0.0.0', mask: 0, nexthop: '100.64.0.1' }] },
		{ interface: 'wan6', up: true, proto: 'dhcpv6', device: 'pppoe-wan', l3_device: 'pppoe-wan', 'ipv6-address': [{ address: '240e:3a1::1', mask: 64 }], route: [{ target: '::', mask: 0 }] },
		{ interface: 'wan2', up: true, proto: 'dhcp', device: 'eth2', l3_device: 'eth2', metric: 20, 'ipv4-address': [{ address: '192.168.50.2', mask: 24 }], route: [{ target: '0.0.0.0', mask: 0, nexthop: '192.168.50.1' }] },
		{ interface: 'wg_global', up: true, proto: 'wireguard', device: 'wg0', l3_device: 'wg0', metric: 5, route: [{ target: '0.0.0.0', mask: 0 }] }
	];

	const model = plain(M.build({
		board: { hostname: 'OpenWrt', model: 'Redmi AX6000' },
		info: { uptime: 3600 },
		ifs, devs,
		routes: [{ family: 4, dev: 'wg0', metric: 5 }],
		devRates: new Map([['wan', { rx: 1048576, tx: 262144 }], ['eth2', { rx: 50000, tx: 10000 }], ['wg0', { rx: 900000, tx: 200000 }]])
	}));

	assert.equal(model.mode, 'router');
	assert.equal(model.router.online, true);
	assert.equal(model.router.ip, '192.168.1.1');
	assert.equal(model.uplinks.length, 2, 'wan+wan6 merge into 1; wan2 is secondary; wg_global rides on main');
	assert.equal(model.overflowUplinks, 0);
	assert.equal(model.uplinks[0].iface, 'wan');
	assert.deepEqual(model.uplinks[0].ifaces, ['wan', 'wan6'], 'dual-stack merge records both interfaces');
	assert.deepEqual(model.uplinks[0].ipv6, ['240e:3a1::1/64'], 'dual-stack merge absorbs IPv6 addresses');
	assert.equal(model.uplinks[0].nat, 'shared', '100.64/10 detected as CGNAT');
	assert.equal(model.uplinks[0].statsDev, 'wan', 'PPPoE uses underlying physical port stats');
	assert.deepEqual(model.uplinks[0].rate, { down: 1048576, up: 262144 });
	assert.equal(model.uplinks[0].tunnel.iface, 'wg_global');
	assert.deepEqual(model.uplinks[0].tunnel.rate, { down: 900000, up: 200000 });
	assert.equal(model.uplinks[0].speed.mbps, 2500);
	assert.equal(model.uplinks[1].iface, 'wan2');
	assert.equal(model.uplinks[1].nat, 'private', '192.168/16 detected as double NAT');
	assert.deepEqual(model.uplinks[1].rate, { down: 50000, up: 10000 });
});

test('topologyModel detects AP / side-router mode and resolves upstream bridge port via gateway FDB', () => {
	const C = loadAll();
	const M = C.topologyModel;

	const devs = {
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['lan1', 'lan2', 'phy0-ap0'], macaddr: 'aa:00:00:00:00:10' },
		lan1: { devtype: 'dsa', up: true, carrier: true, speed: '2500F' },
		lan2: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' }
	};
	const ifs = [
		{ interface: 'loopback', up: true, proto: 'static', device: 'lo', l3_device: 'lo', route: [] },
		{
			interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan',
			'ipv4-address': [{ address: '192.168.1.2', mask: 24 }],
			route: [{ target: '0.0.0.0', mask: 0, nexthop: '192.168.1.1' }]
		}
	];
	const fdb = [
		{ mac: 'aa:bb:cc:dd:ee:01', port: 'lan1', bridge: 'br-lan', seen: 2 },
		{ mac: 'aa:bb:cc:dd:ee:02', port: 'lan2', bridge: 'br-lan', seen: 4 }
	];
	const devices = [
		{ macaddr: 'aa:bb:cc:dd:ee:01', hostname: 'Gateway', ipaddr: '192.168.1.1', wifi: null, gateway: true, port: 'lan1' },
		{ macaddr: 'aa:bb:cc:dd:ee:02', hostname: 'Workstation', ipaddr: '192.168.1.50', wifi: null, gateway: false, port: 'lan2' }
	];

	const model = plain(M.build({
		board: { hostname: 'AP-LivingRoom', board_name: 'xiaomi,ax3600', model: 'Qualcomm Technologies, Inc. IPQ8074/AP-HK01-C1' },
		info: { uptime: 7200 },
		ifs, devs, devices, fdb, crowded: false
	}));

	assert.equal(model.mode, 'ap');
	assert.equal(model.router.online, true);
	assert.equal(model.router.ip, '192.168.1.2');
	assert.equal(model.router.model, 'Xiaomi AX3600', 'generic Qualcomm reference model falls back to board_name');
	assert.equal(model.uplinks.length, 1);
	assert.equal(model.uplinks[0].iface, 'lan');
	assert.equal(model.uplinks[0].port, 'lan1', 'upstream bridge member identified via gateway MAC in FDB');
	assert.equal(model.uplinks[0].speed.mbps, 2500);
	assert.equal(model.uplinks[0].nat, null, 'non-WAN AP uplink is not flagged as double NAT');
	assert.equal(model.wired.mode, 'ports');
	assert.deepEqual(model.wired.ports.map((p) => p.port), ['lan2'], 'upstream port lan1 excluded from wired client ports');

	// Uppercase gwMac in AP mode resolves upstream port lan2 and keeps LAN client on lan1
	const apFdb = [
		{ mac: 'aa:bb:cc:dd:ee:01', port: 'lan2', bridge: 'br-lan', seen: 2 },
		{ mac: 'aa:bb:cc:dd:ee:99', port: 'lan2', bridge: 'br-lan', seen: 3 },
		{ mac: 'aa:bb:cc:dd:ee:02', port: 'lan1', bridge: 'br-lan', seen: 4 }
	];
	const apResolved = plain(M.resolveFdbPorts({
		fdb: apFdb, devs, ifs, wireless: {}, switches: null,
		gwMac: 'AA:BB:CC:DD:EE:01'
	}));
	assert.deepEqual(apResolved, [{ mac: 'aa:bb:cc:dd:ee:02', port: 'lan1' }], 'uppercase gwMac excludes upstream lan2 and preserves lan1 client');

	// Multi-port AP bridge without known gwMac does not misclassify lan1 as uplink
	const unknownGwDevices = [
		{ macaddr: 'aa:bb:cc:dd:ee:11', hostname: 'PC1', ipaddr: '192.168.1.51', wifi: null, gateway: false, port: 'lan1' },
		{ macaddr: 'aa:bb:cc:dd:ee:12', hostname: 'PC2', ipaddr: '192.168.1.52', wifi: null, gateway: false, port: 'lan2' }
	];
	const unknownGwFdb = [
		{ mac: 'aa:bb:cc:dd:ee:11', port: 'lan1', bridge: 'br-lan', seen: 2 },
		{ mac: 'aa:bb:cc:dd:ee:12', port: 'lan2', bridge: 'br-lan', seen: 3 }
	];
	const noGwModel = plain(M.build({
		board: { hostname: 'AP-NoGW' }, info: { uptime: 100 },
		ifs, devs, devices: unknownGwDevices, fdb: unknownGwFdb, crowded: false
	}));
	assert.equal(noGwModel.mode, 'ap');
	assert.equal(noGwModel.uplinks[0].port, null);
	assert.equal(noGwModel.uplinks[0].dev, 'br-lan', 'ambiguous multi-port bridge keeps bridge dev instead of hijacking lan1');
	assert.equal(noGwModel.uplinks[0].statsDev, 'br-lan', 'ambiguous multi-port bridge keeps bridge statsDev');
	assert.equal(noGwModel.uplinks[0].speed, null, 'ambiguous multi-port bridge does not report arbitrary lan1 speed');
	assert.equal(noGwModel.wired.mode, 'ports');
	assert.deepEqual(noGwModel.wired.ports.map((p) => p.port), ['lan1', 'lan2'], 'lan1 client preserved when uplink port is ambiguous');
	assert.deepEqual(noGwModel.wired.activePorts.map((p) => p.port), ['lan1', 'lan2'], 'lan1 preserved in activePorts');

	// Multi-port AP bridge with crowded: true ignores crowded FDB for uplink port resolution and keeps all activePorts
	const crowdedApModel = plain(M.build({
		board: { hostname: 'AP-Crowded' }, info: { uptime: 100 },
		ifs, devs, devices, fdb, crowded: true
	}));
	assert.equal(crowdedApModel.mode, 'ap');
	assert.equal(crowdedApModel.uplinks[0].port, null, 'crowded FDB is not trusted for gateway port resolution');
	assert.equal(crowdedApModel.uplinks[0].dev, 'br-lan', 'crowded multi-port AP bridge keeps bridge dev');
	assert.equal(crowdedApModel.uplinks[0].statsDev, 'br-lan', 'crowded multi-port AP bridge keeps bridge statsDev');
	assert.equal(crowdedApModel.wired.mode, 'aggregate');
	assert.deepEqual(crowdedApModel.wired.activePorts.map((p) => p.port), ['lan1', 'lan2'], 'all active LAN ports preserved when FDB is crowded');
});

test('topologyModel supports wireless backhaul (sta / mesh / *.staN WDS) in gwVia() and explicit input.gwMac in build()', () => {
	const C = loadAll();
	const M = C.topologyModel;

	const devs = {
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['lan1', 'lan2', 'phy1-ap0', 'phy1-sta0', 'phy1-ap0.sta1'], macaddr: 'aa:00:00:00:00:10' },
		lan1: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' },
		lan2: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' },
		'phy1-ap0': { devtype: 'wlan', up: true, carrier: true },
		'phy1-sta0': { devtype: 'wlan', up: true, carrier: true },
		'phy1-ap0.sta1': { devtype: 'wlan', up: true, carrier: true }
	};
	const ifs = [
		{ interface: 'loopback', up: true, proto: 'static', device: 'lo', l3_device: 'lo', route: [] },
		{
			interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan',
			'ipv4-address': [{ address: '192.168.1.3', mask: 24 }],
			route: [{ target: '0.0.0.0', mask: 0, nexthop: '192.168.1.1' }]
		}
	];
	const wireless = {
		radio1: {
			up: true,
			config: { band: '5g', channel: '36', htmode: 'HE80' },
			interfaces: [
				{ ifname: 'phy1-ap0', config: { mode: 'ap', ssid: 'Repeater-5G', encryption: 'sae' }, iwinfo: { mode: 'Master' } },
				{ ifname: 'phy1-sta0', config: { mode: 'sta', ssid: 'Main-5G' }, iwinfo: { mode: 'Client' } }
			]
		}
	};
	const devices = [
		{ macaddr: 'aa:bb:cc:dd:ee:01', hostname: 'Gateway', ipaddr: '192.168.1.1', wifi: null, gateway: true },
		{ macaddr: 'aa:bb:cc:dd:ee:11', hostname: 'PC1', ipaddr: '192.168.1.51', wifi: null, gateway: false },
		{ macaddr: 'aa:bb:cc:dd:ee:12', hostname: 'PC2', ipaddr: '192.168.1.52', wifi: null, gateway: false }
	];

	// 1. STA backhaul (phy1-sta0) is accepted as AP uplink while lan1/lan2 remain LAN client ports
	const staFdb = [
		{ mac: 'aa:bb:cc:dd:ee:01', port: 'phy1-sta0', bridge: 'br-lan', seen: 2 },
		{ mac: 'aa:bb:cc:dd:ee:11', port: 'lan1', bridge: 'br-lan', seen: 3 },
		{ mac: 'aa:bb:cc:dd:ee:12', port: 'lan2', bridge: 'br-lan', seen: 4 }
	];
	const staModel = plain(M.build({
		board: { hostname: 'Repeater-STA' }, info: { uptime: 120 },
		ifs, devs, wireless, devices, fdb: staFdb, crowded: false,
		devRates: new Map([['phy1-sta0', { rx: 400000, tx: 100000 }]])
	}));
	assert.equal(staModel.mode, 'ap');
	assert.equal(staModel.uplinks[0].dev, 'phy1-sta0', 'STA wireless backhaul selected as uplink dev');
	assert.equal(staModel.uplinks[0].port, 'phy1-sta0', 'STA wireless backhaul selected as uplink port');
	assert.equal(staModel.uplinks[0].statsDev, 'phy1-sta0', 'STA wireless backhaul selected as uplink statsDev');
	assert.deepEqual(staModel.uplinks[0].rate, { down: 400000, up: 100000 });
	assert.deepEqual(staModel.wired.ports.map((p) => p.port), ['lan1', 'lan2'], 'LAN ports preserved behind wireless backhaul');
	assert.deepEqual(staModel.wired.activePorts.map((p) => p.port), ['lan1', 'lan2']);

	// 1b. Single-wired-port repeater with STA backhaul: resolveFdbPorts keeps lan1 as LAN port instead of treating it as uplink
	const singlePortDevs = {
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['lan1', 'phy1-ap0', 'phy1-sta0'] },
		lan1: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' },
		'phy1-ap0': { devtype: 'wlan', up: true, carrier: true },
		'phy1-sta0': { devtype: 'wlan', up: true, carrier: true }
	};
	const singlePortResolved = plain(M.resolveFdbPorts({
		fdb: [
			{ mac: 'aa:bb:cc:dd:ee:01', port: 'phy1-sta0', bridge: 'br-lan', seen: 1 },
			{ mac: 'aa:bb:cc:dd:ee:11', port: 'lan1', bridge: 'br-lan', seen: 2 }
		],
		devs: singlePortDevs, ifs, wireless, gwMac: 'aa:bb:cc:dd:ee:01'
	}));
	assert.deepEqual(singlePortResolved, [{ mac: 'aa:bb:cc:dd:ee:11', port: 'lan1' }], 'resolveFdbPorts preserves sole wired port lan1 behind STA backhaul');

	// 2. WDS slave interface (phy1-ap0.sta1) is recognized even when absent from top-level wireless SSIDs
	const wdsFdb = [
		{ mac: 'aa:bb:cc:dd:ee:01', port: 'phy1-ap0.sta1', bridge: 'br-lan', seen: 1 },
		{ mac: 'aa:bb:cc:dd:ee:11', port: 'lan1', bridge: 'br-lan', seen: 3 },
		{ mac: 'aa:bb:cc:dd:ee:12', port: 'lan2', bridge: 'br-lan', seen: 4 }
	];
	const wdsModel = plain(M.build({
		board: { hostname: 'Repeater-WDS' }, info: { uptime: 120 },
		ifs, devs, wireless, devices, fdb: wdsFdb, crowded: false
	}));
	assert.equal(wdsModel.uplinks[0].dev, 'phy1-ap0.sta1', 'WDS *.staN interface selected as uplink dev');
	assert.equal(wdsModel.uplinks[0].port, 'phy1-ap0.sta1', 'WDS *.staN interface selected as uplink port');
	assert.equal(wdsModel.uplinks[0].statsDev, 'phy1-ap0.sta1', 'WDS *.staN interface selected as uplink statsDev');

	// 3. Mesh backhaul (phy0-mesh0) and custom-named iwinfo Client / Mesh Point interfaces are accepted
	const meshDevs = {
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['lan1', 'lan2', 'phy0-mesh0', 'wlan0', 'ath0'] },
		lan1: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' },
		lan2: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' },
		'phy0-mesh0': { devtype: 'wlan', up: true, carrier: true },
		wlan0: { devtype: 'wlan', up: true, carrier: true },
		ath0: { devtype: 'wlan', up: true, carrier: true }
	};
	const customWireless = {
		radio0: {
			up: true,
			interfaces: [
				{ ifname: 'wlan0', config: {}, iwinfo: { mode: 'Client' } },
				{ ifname: 'ath0', config: {}, iwinfo: { mode: 'Mesh Point' } }
			]
		}
	};
	for (const bhPort of ['phy0-mesh0', 'wlan0', 'ath0']) {
		const m = plain(M.build({
			board: { hostname: 'Mesh' }, info: { uptime: 60 },
			ifs, devs: meshDevs, wireless: customWireless, devices,
			fdb: [{ mac: 'aa:bb:cc:dd:ee:01', port: bhPort, bridge: 'br-lan', seen: 2 }],
			crowded: false
		}));
		assert.equal(m.uplinks[0].dev, bhPort, `${bhPort} recognized as wireless backhaul dev`);
		assert.equal(m.uplinks[0].port, bhPort, `${bhPort} recognized as wireless backhaul port`);
		assert.equal(m.uplinks[0].statsDev, bhPort, `${bhPort} recognized as wireless backhaul statsDev`);
	}

	// 4. Ordinary AP wireless port (phy1-ap0) is STILL rejected by gwVia()
	const apOnlyFdb = [
		{ mac: 'aa:bb:cc:dd:ee:01', port: 'phy1-ap0', bridge: 'br-lan', seen: 1 },
		{ mac: 'aa:bb:cc:dd:ee:11', port: 'lan1', bridge: 'br-lan', seen: 3 },
		{ mac: 'aa:bb:cc:dd:ee:12', port: 'lan2', bridge: 'br-lan', seen: 4 }
	];
	const apRejectModel = plain(M.build({
		board: { hostname: 'AP-Reject' }, info: { uptime: 120 },
		ifs, devs, wireless, devices, fdb: apOnlyFdb, crowded: false
	}));
	assert.equal(apRejectModel.uplinks[0].port, null, 'ordinary AP phy1-ap0 must not be chosen as uplink port');
	assert.equal(apRejectModel.uplinks[0].dev, 'br-lan', 'ordinary AP rejection keeps bridge dev');
	assert.equal(apRejectModel.uplinks[0].statsDev, 'br-lan', 'ordinary AP rejection keeps bridge statsDev');

	// 5. Explicit input.gwMac in build() works symmetrically with resolveFdbPorts() (e.g. bridged WAN absent from LAN devices)
	const wanBrDevs = {
		'br-wan': { type: 'bridge', up: true, 'bridge-members': ['wan1', 'wan2'] },
		wan1: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' },
		wan2: { devtype: 'dsa', up: true, carrier: true, speed: '2500F' },
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['lan1'] },
		lan1: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' }
	};
	const wanBrIfs = [
		{
			interface: 'wan', up: true, proto: 'dhcp', device: 'br-wan', l3_device: 'br-wan',
			'ipv4-address': [{ address: '203.0.113.20', mask: 24 }],
			route: [{ target: '0.0.0.0', mask: 0, nexthop: '203.0.113.1' }]
		},
		{
			interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan',
			'ipv4-address': [{ address: '192.168.1.1', mask: 24 }], route: []
		}
	];
	const wanBrFdb = [
		{ mac: 'cc:dd:ee:ff:00:01', port: 'wan2', bridge: 'br-wan', seen: 2 },
		{ mac: 'aa:bb:cc:dd:ee:22', port: 'lan1', bridge: 'br-lan', seen: 3 }
	];
	const wanBrDevices = [
		{ macaddr: 'aa:bb:cc:dd:ee:22', hostname: 'Desktop', ipaddr: '192.168.1.40', wifi: null, gateway: false }
	];
	const wanBrModel = plain(M.build({
		board: { hostname: 'BridgedWAN' }, info: { uptime: 300 },
		ifs: wanBrIfs, devs: wanBrDevs, devices: wanBrDevices,
		fdb: wanBrFdb, crowded: false, gwMac: 'CC:DD:EE:FF:00:01'
	}));
	assert.equal(wanBrModel.mode, 'router');
	assert.equal(wanBrModel.uplinks[0].dev, 'wan2', 'explicit input.gwMac resolves bridged WAN member dev');
	assert.equal(wanBrModel.uplinks[0].port, 'wan2', 'explicit input.gwMac resolves bridged WAN member port');
	assert.equal(wanBrModel.uplinks[0].statsDev, 'wan2', 'explicit input.gwMac resolves bridged WAN member statsDev');
	assert.equal(wanBrModel.uplinks[0].speed.mbps, 2500);
	assert.deepEqual(wanBrModel.wired.ports.map((p) => p.port), ['lan1']);
});

test('topologyModel promotes softwire (dslite / map / 464xlat) to underlying IPv6 carrier without leaking into networks', () => {
	const C = loadAll();
	const M = C.topologyModel;

	for (const proto of ['dslite', 'map', '464xlat']) {
		const devs = {
			wan: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' },
			['sw-' + proto]: { devtype: 'tunnel', up: true },
			'br-lan': { type: 'bridge', up: true, 'bridge-members': ['lan1'] }
		};
		const ifs = [
			{
				interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan',
				'ipv4-address': [{ address: '192.168.1.1', mask: 24 }], route: []
			},
			{
				interface: 'wan', up: true, proto, device: 'sw-' + proto, l3_device: 'sw-' + proto,
				metric: 15, route: [{ target: '0.0.0.0', mask: 0 }]
			},
			{
				interface: 'wan6', up: true, proto: 'dhcpv6', device: 'wan', l3_device: 'wan',
				metric: 512, 'ipv6-address': [{ address: '2001:db8:1::10', mask: 64 }],
				route: [{ target: '::', mask: 0, nexthop: 'fe80::1' }]
			}
		];

		const model = plain(M.build({ board: { hostname: 'SW' }, info: { uptime: 60 }, ifs, devs }));
		assert.equal(model.uplinks.length, 1, `${proto} collapses onto its IPv6 carrier`);
		assert.equal(model.uplinks[0].iface, 'wan6', `${proto} promotes IPv6 carrier as main uplink`);
		assert.equal(model.uplinks[0].l3dev, 'wan');
		assert.equal(model.uplinks[0].metric, 15, `${proto} carrier inherits primary IPv4 softwire metric`);
		assert.equal(model.uplinks[0].speed.mbps, 1000);
		assert.deepEqual(model.networks.map((n) => n.name), ['lan'], `${proto} softwire does not leak into pure-wired networks`);
	}
});

test('topologyModel maps DSA FDB hosts per port, excludes uplink/gateway/own MACs, and degrades cleanly on swconfig or crowded FDB', () => {
	const C = loadAll();
	const M = C.topologyModel;

	const devs = {
		wan: { devtype: 'dsa', up: true, carrier: true, speed: '1000F', macaddr: 'aa:00:00:00:00:01' },
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['lan1', 'lan2', 'lan10', 'phy1-ap0'], macaddr: 'aa:00:00:00:00:02' },
		lan1: { devtype: 'dsa', up: true, carrier: true, speed: '2500F' },
		lan2: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' },
		lan10: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' }
	};
	const ifs = [
		{ interface: 'wan', up: true, proto: 'dhcp', device: 'wan', l3_device: 'wan', 'ipv4-address': [{ address: '203.0.113.10', mask: 24 }], route: [{ target: '0.0.0.0', mask: 0, nexthop: '203.0.113.1' }] },
		{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }], route: [] }
	];
	const fdb = [
		{ mac: '00:11:22:33:44:11', port: 'lan2', bridge: 'br-lan', seen: 4 },
		{ mac: '00:11:22:33:44:12', port: 'lan1', bridge: 'br-lan', seen: 12 },
		{ mac: '00:11:22:33:44:13', port: 'lan10', bridge: 'br-lan', seen: 3 },
		{ mac: 'aa:00:00:00:00:02', port: 'lan1', bridge: 'br-lan', seen: 1 }, // router own MAC
		{ mac: '00:11:22:33:44:99', port: 'phy1-ap0', bridge: 'br-lan', seen: 1 } // wireless port
	];
	const fdbPorts = plain(M.resolveFdbPorts({ fdb, devs, ifs, wireless: {}, switches: null }));
	assert.deepEqual(fdbPorts.map((x) => x.mac).sort(), ['00:11:22:33:44:11', '00:11:22:33:44:12', '00:11:22:33:44:13']);

	const devices = [
		{ macaddr: '00:11:22:33:44:11', hostname: 'PC', ipaddr: '192.168.1.11', wifi: null, gateway: false, port: 'lan2' },
		{ macaddr: '00:11:22:33:44:12', hostname: 'NAS', ipaddr: '192.168.1.12', wifi: null, gateway: false, port: 'lan1' },
		{ macaddr: '00:11:22:33:44:13', hostname: 'TV', ipaddr: '192.168.1.13', wifi: null, gateway: false, port: 'lan10' },
		{ macaddr: '00:11:22:33:44:99', hostname: 'Phone', ipaddr: '192.168.1.20', wifi: { band: '5 GHz', signal: -50 }, wifiIfname: 'phy1-ap0', gateway: false, port: null }
	];
	const model = plain(M.build({ board: { hostname: 'R' }, info: { uptime: 10 }, ifs, devs, devices, fdb, crowded: false, devRates: new Map([['lan1', { rx: 1000, tx: 5000 }]]) }));
	assert.equal(model.wired.mode, 'ports');
	assert.equal(model.wired.totalCount, 3);
	assert.deepEqual(model.wired.ports.map((p) => p.port), ['lan1', 'lan2', 'lan10'], 'natural numeric sort places lan2 before lan10');
	assert.equal(model.wired.ports[0].rate.down, 5000, 'LAN port tx is client download');
	assert.equal(model.wired.ports[0].rate.up, 1000, 'LAN port rx is client upload');

	// Crowded or missing FDB degrades cleanly to aggregate mode with active physical port badges
	const degraded = plain(M.build({ board: { hostname: 'R' }, info: { uptime: 10 }, ifs, devs, devices, fdb: [], crowded: true }));
	assert.equal(degraded.wired.mode, 'aggregate');
	assert.equal(degraded.wired.totalCount, 3);
	assert.deepEqual(degraded.wired.activePorts.map((p) => p.port), ['lan1', 'lan2', 'lan10']);

	// Pure wired router without Wi-Fi includes active non-uplink interfaces
	assert.equal(degraded.radios.length, 0);
	assert.deepEqual(degraded.networks.map((n) => n.name), ['lan']);
});

test('topologyModel.resolveFdbPorts excludes swconfig shared CPU ports, gateway MAC, and picks lowest seen age on multi-port duplicates', () => {
	const C = loadAll();
	const M = C.topologyModel;

	const devs = {
		'eth0.1': { devtype: 'vlan', up: true, carrier: true },
		'eth0.2': { devtype: 'vlan', up: true, carrier: true },
		lan1: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' },
		lan2: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' }
	};
	const ifs = [
		{ interface: 'wan', up: true, proto: 'dhcp', device: 'eth0.2', l3_device: 'eth0.2', route: [{ target: '0.0.0.0', mask: 0 }] },
		{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', route: [] }
	];
	const switches = {
		'eth0.1': { name: 'switch0', vlan: 1, ports: [{ num: 1 }, { num: 2 }] }
	};
	const fdb = [
		{ mac: '00:aa:bb:cc:dd:01', port: 'eth0.1', bridge: 'br-lan', seen: 1 }, // swconfig shared CPU port -> excluded
		{ mac: '00:aa:bb:cc:dd:02', port: 'lan1', bridge: 'br-lan', seen: 2 },   // gateway MAC -> excluded
		{ mac: '00:aa:bb:cc:dd:03', port: 'lan1', bridge: 'br-lan', seen: 20 },  // older seen
		{ mac: '00:aa:bb:cc:dd:03', port: 'lan2', bridge: 'br-lan', seen: 3 },   // newer seen -> wins
		{ mac: '00:aa:bb:cc:dd:03', port: 'lan1', bridge: 'br-lan', seen: 9 },   // older than 3 -> ignored
		{ mac: '00:aa:bb:cc:dd:04', port: 'lan2', bridge: 'br-lan' },            // unknown seen
		{ mac: '00:aa:bb:cc:dd:04', port: 'lan1', bridge: 'br-lan', seen: 7 }    // finite seen beats unknown
	];

	const resolved = plain(M.resolveFdbPorts({
		fdb, devs, ifs, wireless: {}, switches,
		gwMac: '00:AA:BB:CC:DD:02'
	}));

	assert.deepEqual(resolved, [
		{ mac: '00:aa:bb:cc:dd:03', port: 'lan2' },
		{ mac: '00:aa:bb:cc:dd:04', port: 'lan1' }
	]);

	// build() degrades to aggregate when all FDB entries sit on a shared multi-port swconfig CPU port
	const swDevices = [
		{ macaddr: '00:aa:bb:cc:dd:01', hostname: 'ClientA', ipaddr: '192.168.1.10', wifi: null, gateway: false, port: 'eth0.1' },
		{ macaddr: '00:aa:bb:cc:dd:05', hostname: 'ClientB', ipaddr: '192.168.1.11', wifi: null, gateway: false }
	];
	const swFdb = [
		{ mac: '00:aa:bb:cc:dd:01', port: 'eth0.1', bridge: 'br-lan', seen: 1 },
		{ mac: '00:aa:bb:cc:dd:05', port: 'eth0.1', bridge: 'br-lan', seen: 2 }
	];
	const swDevs = {
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['eth0.1'] },
		'eth0.1': { devtype: 'vlan', up: true, carrier: true },
		'eth0.2': { devtype: 'vlan', up: true, carrier: true }
	};
	const swModel = plain(M.build({
		board: { hostname: 'SwconfigRouter' }, info: { uptime: 100 },
		ifs, devs: swDevs, devices: swDevices, fdb: swFdb, switches, crowded: false
	}));
	assert.equal(swModel.wired.mode, 'aggregate', 'shared swconfig CPU port degrades cleanly to aggregate mode');
	assert.equal(swModel.wired.totalCount, 2);
	assert.deepEqual(swModel.wired.ports, []);
});

test('topologyModel integrates wireless radio/SSID summary, wifiGen standards, client counts and client-oriented rates', () => {
	const C = loadAll();
	const M = C.topologyModel;

	assert.equal(M.wifiGen('EHT320', '6g'), 'Wi-Fi 7');
	assert.equal(M.wifiGen('EHT160', '5g'), 'Wi-Fi 7');
	assert.equal(M.wifiGen('HE160', '6g'), 'Wi-Fi 6E');
	assert.equal(M.wifiGen('HE80', '5g'), 'Wi-Fi 6');
	assert.equal(M.wifiGen('VHT80', '5g'), 'Wi-Fi 5');
	assert.equal(M.wifiGen('HT40', '2g'), 'Wi-Fi 4');
	assert.equal(M.wifiGen('NOHT', '2g'), null);

	const wireless = {
		radio0: {
			up: true,
			config: { band: '2g', channel: '6', htmode: 'HT40' },
			interfaces: [
				{ ifname: 'phy0-ap0', config: { mode: 'ap', ssid: 'Home-2G', encryption: 'psk2' } }
			]
		},
		radio1: {
			up: true,
			config: { band: '5g', channel: '36', htmode: 'HE160' },
			interfaces: [
				{ ifname: 'phy1-ap0', config: { mode: 'ap', ssid: 'Home-5G', encryption: 'sae-mixed' } },
				{ ifname: 'phy1-ap1', config: { mode: 'ap', ssid: 'Guest-5G', encryption: 'none' } }
			]
		},
		radio2: {
			up: true,
			config: { band: '6g', channel: '37', htmode: 'HE160' },
			interfaces: [
				{ ifname: 'phy2-ap0', config: { mode: 'ap', ssid: 'Home-6E', encryption: 'sae' } }
			]
		},
		radio3: {
			up: false,
			config: { band: '5g', channel: '149', htmode: 'EHT320', disabled: '1' },
			interfaces: [
				{ ifname: 'phy3-ap0', config: { mode: 'ap', ssid: 'Lab-7', encryption: 'sae' } }
			]
		}
	};
	const stations = [
		{ ifname: 'phy0-ap0', mac: 'aa:bb:cc:00:00:01' },
		{ ifname: 'phy1-ap0', mac: 'aa:bb:cc:00:00:02' },
		{ ifname: 'phy1-ap0', mac: 'aa:bb:cc:00:00:03' },
		{ ifname: 'phy1-ap1', mac: 'aa:bb:cc:00:00:04' }
	];
	const devRates = new Map([
		['phy0-ap0', { rx: 300, tx: 1200 }],
		['phy1-ap0', { rx: 1000, tx: 8000 }],
		['phy1-ap1', { rx: 500, tx: 2000 }]
	]);

	const model = plain(M.build({
		board: { hostname: 'TriBand' },
		info: { uptime: 120 },
		ifs: [{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }], route: [] }],
		devs: {},
		wireless, stations, devRates
	}));

	assert.equal(model.radios.length, 4);
	assert.equal(model.networks.length, 0, 'logical networks list is only surfaced for pure wired routers');

	const [r0, r1, r2, r3] = model.radios;
	assert.equal(r0.gen, 'Wi-Fi 4');
	assert.equal(r0.totalClients, 1);
	assert.deepEqual(r0.rate, { down: 1200, up: 300 }, 'AP tx is client download, rx is client upload');

	assert.equal(r1.gen, 'Wi-Fi 6');
	assert.equal(r1.totalClients, 3);
	assert.deepEqual(r1.rate, { down: 10000, up: 1500 }, 'radio rate sums SSID rates');
	assert.equal(r1.ssids.length, 2);
	assert.equal(r1.ssids[0].open, false);
	assert.deepEqual(r1.ssids[0].rate, { down: 8000, up: 1000 });
	assert.equal(r1.ssids[1].open, true, 'active unencrypted SSID marked open');
	assert.equal(r1.ssids[1].clients, 1);

	assert.equal(r2.gen, 'Wi-Fi 6E');
	assert.equal(r2.totalClients, 0);

	assert.equal(r3.gen, 'Wi-Fi 7');
	assert.equal(r3.up, false);
	assert.equal(r3.totalClients, null);
});

test('topologyModel.updateRates computes monotonic Byte/s deltas and rejects wraps or spikes', () => {
	const C = loadAll();
	const M = C.topologyModel;

	const t1 = M.updateRates(null, { wan: { statistics: { rx_bytes: 10000, tx_bytes: 5000 } } }, 1000);
	assert.equal(t1.rates.size, 0, 'first sample establishes baseline only');

	const t2 = M.updateRates(t1.next, { wan: { statistics: { rx_bytes: 30000, tx_bytes: 15000 } } }, 3000);
	assert.deepEqual(plain(t2.rates.get('wan')), { rx: 10000, tx: 5000 });

	// Sub-second poll preserves baseline and skips rate calculation
	const tSub = M.updateRates(t2.next, { wan: { statistics: { rx_bytes: 35000, tx_bytes: 17000 } } }, 3500);
	assert.equal(tSub.rates.has('wan'), false);
	assert.equal(tSub.next.get('wan').at, 3000);

	// Counter reset (lower value) drops rate safely
	const t3 = M.updateRates(t2.next, { wan: { statistics: { rx_bytes: 500, tx_bytes: 200 } } }, 5000);
	assert.equal(t3.rates.has('wan'), false);

	// Stale interval > 15s (suspended tab) resets safely
	const t4 = M.updateRates(t3.next, { wan: { statistics: { rx_bytes: 50000, tx_bytes: 50000 } } }, 25000);
	assert.equal(t4.rates.has('wan'), false);

	// Unrealistic spike (> 50 GB/s) rejected safely
	const t5 = M.updateRates(t4.next, { wan: { statistics: { rx_bytes: 50000 + 200e9, tx_bytes: 50000 } } }, 27000);
	assert.equal(t5.rates.has('wan'), false);

	// Backward clock step (dt < 0) drops delta AND resets baseline so subsequent valid sample computes normally
	const tBack = M.updateRates(t5.next, { wan: { statistics: { rx_bytes: 60000, tx_bytes: 55000 } } }, 20000);
	assert.equal(tBack.rates.has('wan'), false);
	assert.equal(tBack.next.get('wan').at, 20000, 'backward clock step resets stored timestamp');
	const tRecover = M.updateRates(tBack.next, { wan: { statistics: { rx_bytes: 70000, tx_bytes: 65000 } } }, 22000);
	assert.deepEqual(plain(tRecover.rates.get('wan')), { rx: 5000, tx: 5000 }, 'sample after backward clock step computes normally');

	// Non-finite now is ignored cleanly
	for (const badNow of [NaN, Infinity, -Infinity, undefined, null]) {
		const tBad = M.updateRates(tRecover.next, { wan: { statistics: { rx_bytes: 80000, tx_bytes: 70000 } } }, badNow);
		assert.equal(tBad.rates.size, 0);
		assert.equal(tBad.next.size, 0);
	}
});

test('topologyModel helper functions and empty/fallback edge cases behave defensively', () => {
	const C = loadAll();
	const M = C.topologyModel;

	// Speed parsing and formatting
	assert.deepEqual(plain(M.parseSpeed('2500F')), { mbps: 2500, duplex: 'full' });
	assert.deepEqual(plain(M.parseSpeed('100H')), { mbps: 100, duplex: 'half' });
	assert.deepEqual(plain(M.parseSpeed('1000')), { mbps: 1000, duplex: null });
	assert.equal(M.parseSpeed('0F'), null);
	assert.equal(M.parseSpeed('unknown'), null);
	assert.equal(M.formatSpeed(M.parseSpeed('2500F')), '2.5G FD');
	assert.equal(M.formatSpeed(M.parseSpeed('100H')), '100M HD');
	assert.equal(M.formatSpeed(M.parseSpeed('1000')), '1G');
	assert.equal(M.formatSpeed(null), '');

	// NAT classification boundaries
	assert.equal(M.lineNat({ isWan: true, ipv4: ['10.0.0.2/8'] }), 'private');
	assert.equal(M.lineNat({ isWan: true, ipv4: ['172.16.0.1/16'] }), 'private');
	assert.equal(M.lineNat({ isWan: true, ipv4: ['172.31.255.1/16'] }), 'private');
	assert.equal(M.lineNat({ isWan: true, ipv4: ['172.15.0.1/16'] }), null);
	assert.equal(M.lineNat({ isWan: true, ipv4: ['172.32.0.1/16'] }), null);
	assert.equal(M.lineNat({ isWan: true, ipv4: ['100.64.0.1/10'] }), 'shared');
	assert.equal(M.lineNat({ isWan: true, ipv4: ['100.127.255.1/10'] }), 'shared');
	assert.equal(M.lineNat({ isWan: true, ipv4: ['100.63.0.1/10'] }), null);
	assert.equal(M.lineNat({ isWan: true, ipv4: ['100.128.0.1/10'] }), null);
	assert.equal(M.lineNat({ isWan: true, ipv4: ['192.168.1.2/24', '203.0.113.5/24'] }), null, 'public + private is not NAT-only');
	assert.equal(M.lineNat({ isWan: false, ipv4: ['192.168.1.2/24'] }), null);

	// Empty build() returns safe baseline
	const empty = plain(M.build());
	assert.equal(empty.mode, 'router');
	assert.equal(empty.router.hostname, 'OpenWrt');
	assert.equal(empty.router.online, false);
	assert.deepEqual(empty.uplinks, []);
	assert.deepEqual(empty.radios, []);
	assert.equal(empty.wired.mode, 'aggregate');
	assert.equal(empty.wired.totalCount, null);
	assert.equal(empty.totalDevices, null);

	// build() resolves wired client ports from FDB even when device objects omit port
	const fdbOnly = plain(M.build({
		ifs: [{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', route: [] }],
		devs: { lan1: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' } },
		devices: [{ macaddr: '00:11:22:33:44:55', hostname: 'Server', wifi: null, gateway: false }],
		fdb: [{ mac: '00:11:22:33:44:55', port: 'lan1', bridge: 'br-lan', seen: 2 }],
		crowded: false
	}));
	assert.equal(fdbOnly.wired.mode, 'ports');
	assert.equal(fdbOnly.wired.ports.length, 1);
	assert.equal(fdbOnly.wired.ports[0].port, 'lan1');
	assert.equal(fdbOnly.wired.ports[0].count, 1);
});

test('topologyModel keeps offline router in router mode with wan down and lan up', () => {
	const C = loadAll();
	const M = C.topologyModel;

	const devs = {
		wan: { devtype: 'dsa', up: true, carrier: false, speed: '1000F' },
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['lan1'] },
		lan1: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' }
	};
	const ifs = [
		{ interface: 'loopback', up: true, proto: 'static', device: 'lo', l3_device: 'lo', route: [] },
		{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }], route: [] },
		{ interface: 'wan', up: false, proto: 'pppoe', device: 'wan', route: [] }
	];

	const model = plain(M.build({ board: { hostname: 'OfflineRouter' }, info: { uptime: 300 }, ifs, devs }));
	assert.equal(model.mode, 'router', 'offline router with wan down must never flip to AP mode');
	assert.equal(model.router.online, false);
	assert.equal(model.router.ip, '192.168.1.1');
	assert.equal(model.uplinks.length, 1);
	assert.equal(model.uplinks[0].iface, 'wan');
	assert.equal(model.uplinks[0].up, false);
	assert.deepEqual(model.networks.map((n) => n.name), ['lan'], 'lan remains in pure-wired networks when wan is down');
});

test('topologyModel excludes VLAN-tagged WAN parents and swconfig base CPU ports from activePorts and wired.rate', () => {
	const C = loadAll();
	const M = C.topologyModel;

	// Case 1: VLAN-tagged WAN (wan.35 over physical wan)
	const vlanDevs = {
		wan: { devtype: 'dsa', up: true, carrier: true, speed: '2500F' },
		'wan.35': { devtype: 'vlan', parent: 'wan', up: true, carrier: true },
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['lan1'] },
		lan1: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' }
	};
	const vlanIfs = [
		{ interface: 'wan', up: true, proto: 'dhcp', device: 'wan.35', l3_device: 'wan.35', 'ipv4-address': [{ address: '203.0.113.5', mask: 24 }], route: [{ target: '0.0.0.0', mask: 0 }] },
		{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }], route: [] }
	];
	const vlanRates = new Map([
		['wan', { rx: 90000, tx: 80000 }],
		['lan1', { rx: 1000, tx: 4000 }]
	]);
	const vlanModel = plain(M.build({
		board: { hostname: 'VlanWan' }, info: { uptime: 60 },
		ifs: vlanIfs, devs: vlanDevs, devRates: vlanRates
	}));
	assert.deepEqual(vlanModel.wired.activePorts.map((p) => p.port), ['lan1'], 'physical parent of wan.35 excluded from activePorts');
	assert.deepEqual(vlanModel.wired.rate, { down: 4000, up: 1000 }, 'wan parent traffic excluded from wired.rate');

	// Case 2: swconfig base CPU port eth0 with switches['eth0.1']
	const swDevs = {
		eth0: { devtype: 'ethernet', up: true, carrier: true, speed: '1000F', 'link-supported': ['1000baseT-F'] },
		'eth0.1': { devtype: 'vlan', parent: 'eth0', up: true, carrier: true },
		'eth0.2': { devtype: 'vlan', parent: 'eth0', up: true, carrier: true },
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['eth0.1'] }
	};
	const swIfs = [
		{ interface: 'wan', up: true, proto: 'dhcp', device: 'eth0.2', l3_device: 'eth0.2', route: [{ target: '0.0.0.0', mask: 0 }] },
		{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }], route: [] }
	];
	const switches = { 'eth0.1': { name: 'switch0', vlan: 1, ports: [{ num: 1 }, { num: 2 }] } };
	const swModel = plain(M.build({
		board: { hostname: 'SwBase' }, info: { uptime: 60 },
		ifs: swIfs, devs: swDevs, switches,
		devRates: new Map([['eth0', { rx: 50000, tx: 50000 }]])
	}));
	assert.deepEqual(swModel.wired.activePorts, [], 'swconfig base CPU port eth0 excluded from activePorts');
	assert.equal(swModel.wired.rate, null, 'swconfig base CPU port excluded from wired.rate');
});

test('topologyModel promotes DSA hw-tc-offload statsDev to conduit only when conduit is dedicated', () => {
	const C = loadAll();
	const M = C.topologyModel;

	const ifs = [
		{ interface: 'wan', up: true, proto: 'dhcp', device: 'wan', l3_device: 'wan', route: [{ target: '0.0.0.0', mask: 0 }] },
		{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }], route: [] }
	];

	// Single-conduit DSA (MT7621 / MT7981): wan + lan1 share conduit eth0 -> keep statsDev = 'wan'
	const singleConduitDevs = {
		eth0: { devtype: 'ethernet', up: true, carrier: true },
		wan: { devtype: 'dsa', up: true, carrier: true, speed: '1000F', 'hw-tc-offload': true, conduit: 'eth0' },
		lan1: { devtype: 'dsa', up: true, carrier: true, speed: '1000F', conduit: 'eth0' },
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['lan1'] }
	};
	const singleModel = plain(M.build({ ifs, devs: singleConduitDevs }));
	assert.equal(singleModel.uplinks[0].statsDev, 'wan', 'shared DSA conduit does not hijack statsDev');

	// Dedicated WAN conduit (dual-GMAC MT7986): only wan uses eth1 -> promote statsDev = 'eth1'
	const dualConduitDevs = {
		eth0: { devtype: 'ethernet', up: true, carrier: true },
		eth1: { devtype: 'ethernet', up: true, carrier: true },
		wan: { devtype: 'dsa', up: true, carrier: true, speed: '2500F', 'hw-tc-offload': true, conduit: 'eth1' },
		lan1: { devtype: 'dsa', up: true, carrier: true, speed: '1000F', conduit: 'eth0' },
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['lan1'] }
	};
	const dualModel = plain(M.build({ ifs, devs: dualConduitDevs }));
	assert.equal(dualModel.uplinks[0].statsDev, 'eth1', 'dedicated DSA conduit promotes statsDev');
});

test('topologyModel recognizes non-wan-named router uplinks (PPPoE isp / DHCP fiber alongside lan)', () => {
	const C = loadAll();
	const M = C.topologyModel;

	const devs = {
		eth0: { devtype: 'ethernet', up: true, carrier: true, speed: '1000F', 'link-supported': ['1000baseT-F'] },
		'pppoe-isp': { devtype: 'ppp', up: true, carrier: true },
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['lan1'] },
		lan1: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' }
	};

	// Case 1: PPPoE named 'isp'
	const ispModel = plain(M.build({
		ifs: [
			{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.10.1', mask: 24 }], route: [] },
			{ interface: 'isp', up: true, proto: 'pppoe', device: 'eth0', l3_device: 'pppoe-isp', 'ipv4-address': [{ address: '100.64.1.2', mask: 32 }], route: [{ target: '0.0.0.0', mask: 0 }] }
		],
		devs
	}));
	assert.equal(ispModel.mode, 'router');
	assert.equal(ispModel.router.ip, '192.168.10.1');
	assert.equal(ispModel.uplinks[0].isWan, true);
	assert.equal(ispModel.uplinks[0].nat, 'shared');

	// Case 2: DHCP named 'fiber' alongside separate 'lan'
	const fiberModel = plain(M.build({
		ifs: [
			{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.20.1', mask: 24 }], route: [] },
			{ interface: 'fiber', up: true, proto: 'dhcp', device: 'eth0', l3_device: 'eth0', 'ipv4-address': [{ address: '192.168.100.2', mask: 24 }], route: [{ target: '0.0.0.0', mask: 0, nexthop: '192.168.100.1' }] }
		],
		devs
	}));
	assert.equal(fiberModel.mode, 'router');
	assert.equal(fiberModel.router.ip, '192.168.20.1');
	assert.equal(fiberModel.uplinks[0].isWan, true);
	assert.equal(fiberModel.uplinks[0].nat, 'private');
});

test('topologyModel caps uplinks at MAX_LINES (1 primary + 4 secondary), reports overflowUplinks, and excludes excess uplinks from networks', () => {
	const C = loadAll();
	const M = C.topologyModel;
	assert.equal(M.MAX_LINES, 5, 'MAX_LINES allows 1 primary + 4 secondary uplinks');

	const buildMultiWan = (count) => {
		const devs = {
			'br-lan': { type: 'bridge', up: true, 'bridge-members': ['lan1'] },
			lan1: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' }
		};
		const ifs = [
			{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }], route: [] }
		];
		for (let k = 1; k <= count; k++) {
			const dev = 'eth' + k;
			devs[dev] = { devtype: 'ethernet', up: true, carrier: true, speed: '1000F', 'link-supported': ['1000baseT-F'] };
			ifs.push({
				interface: k === 1 ? 'wan' : 'wan' + k,
				up: true, proto: 'dhcp', device: dev, l3_device: dev, metric: k * 10,
				'ipv4-address': [{ address: `203.0.113.${k}`, mask: 24 }],
				route: [{ target: '0.0.0.0', mask: 0, nexthop: '203.0.113.254' }]
			});
		}
		return M.build({ ifs, devs });
	};

	// Exact boundary: 5 active WANs -> 1 primary + 4 secondary, zero overflow
	const m5 = plain(buildMultiWan(5));
	assert.equal(m5.uplinks.length, 5);
	assert.equal(m5.overflowUplinks, 0);
	assert.deepEqual(m5.uplinks.map((u) => u.iface), ['wan', 'wan2', 'wan3', 'wan4', 'wan5']);

	// Overflow: 7 active WANs -> capped at 5 with overflowUplinks = 2 and zero leak into networks
	const m7 = plain(buildMultiWan(7));
	assert.equal(m7.uplinks.length, 5);
	assert.equal(m7.overflowUplinks, 2);
	assert.deepEqual(m7.networks.map((n) => n.name), ['lan'], 'excess uplinks beyond MAX_LINES do not leak into networks');

	// TopologyPanel renders all 4 secondary cards at 5 WANs, surfaces overflowUplinks button at 6/7 WANs, and tracks overflowUplinks in structKey
	const env = createEnv();
	const navs = [];
	const panel = new env.C.TopologyPanel({ onNavigate: (k) => navs.push(k) });
	env.document.body.appendChild(panel.el);
	const m6 = buildMultiWan(6);
	assert.notEqual(env.C.TopologyPanel.structKey(m5), env.C.TopologyPanel.structKey(m6), 'overflowUplinks 0 -> 1 changes structKey');
	assert.notEqual(env.C.TopologyPanel.structKey(m6), env.C.TopologyPanel.structKey(m7), 'overflowUplinks 1 -> 2 changes structKey');

	panel.render(m5);
	assert.equal(panel.nodes.extra.length, 4, '5 active WANs render 1 primary + 4 secondary cards');
	assert.equal(panel.nodes.extraMore, undefined, 'no overflow indicator when exactly 5 WANs');

	panel.render(m7);
	assert.equal(panel.nodes.extra.length, 4, '7 active WANs still render 4 secondary cards');
	assert.ok(panel.nodes.extraMore, 'overflow indicator button is rendered for excess uplinks');
	assert.equal(panel.nodes.extraMore.textContent, '+2 more');
	panel.nodes.extraMore.click();
	assert.deepEqual(navs, ['network'], 'clicking overflow uplink button navigates to network interfaces');
	panel.destroy();
});

test('topologyModel excludes roamed Wi-Fi clients with stale wired FDB entries and resists malformed/prototype-key inputs', () => {
	const C = loadAll();
	const M = C.topologyModel;

	// Client roamed from lan1 (seen: 120) to phy1-ap0 (seen: 2) must not leave a stale wired ghost
	const roamedFdb = [
		{ mac: '00:11:22:33:44:88', port: 'lan1', bridge: 'br-lan', seen: 120 },
		{ mac: '00:11:22:33:44:88', port: 'phy1-ap0', bridge: 'br-lan', seen: 2 },
		{ mac: '00:11:22:33:44:77', port: 'lan2', bridge: 'br-lan', seen: 5 }
	];
	const resolved = plain(M.resolveFdbPorts({
		fdb: roamedFdb,
		devs: {
			lan1: { devtype: 'dsa', up: true, carrier: true },
			lan2: { devtype: 'dsa', up: true, carrier: true }
		},
		ifs: [{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', route: [] }]
	}));
	assert.deepEqual(resolved, [{ mac: '00:11:22:33:44:77', port: 'lan2' }], 'freshest wireless FDB entry suppresses stale wired ghost');

	// Prototype-key and malformed ubus payloads do not throw or leak Object.prototype
	const malformed = plain(M.build({
		board: { hostname: 'Safe', board_name: 12345 },
		ifs: [
			{
				interface: 'wan', up: true, proto: 'dhcp', device: 'toString', l3_device: '__proto__',
				'ipv4-address': [{ address: '203.0.113.1', mask: null }],
				route: [{ target: '0.0.0.0', mask: null }]
			},
			{
				interface: 'lan', up: true, proto: 'static', device: 'constructor', l3_device: 'constructor',
				'ipv4-address': [{ address: '192.168.1.1', mask: 24 }],
				route: []
			}
		],
		devs: {},
		routes: [{ family: 99, dev: 'toString', metric: 1 }],
		devices: [
			{ macaddr: '00:11:22:33:44:66', hostname: 'Ghost', wifi: null, gateway: false, port: 'phy0-ap0' },
			{ macaddr: '00:11:22:33:44:67', hostname: 'MissingDev', wifi: null, gateway: false, port: 'lan9' }
		],
		fdb: [{ mac: '00:11:22:33:44:67', port: 'lan9', bridge: 'br-lan', seen: 1 }],
		crowded: false
	}));
	assert.equal(malformed.router.online, false, 'route with mask: null is not treated as /0 default route');
	assert.equal(malformed.router.model, '12345');
	assert.deepEqual(malformed.uplinks[0].ipv4, [], 'address with null mask is omitted from CIDRs');
	assert.equal(malformed.wired.ports.length, 1, 'wireless d.port is filtered out');
	assert.equal(malformed.wired.ports[0].port, 'lan9');
	assert.equal(malformed.wired.ports[0].carrier, null, 'port absent from devs reports carrier: null');

	// Non-Map prevMap in updateRates does not throw
	const nonMapRes = M.updateRates({ not: 'a map' }, { wan: { statistics: { rx_bytes: 100, tx_bytes: 50 } } }, 1000);
	assert.equal(nonMapRes.rates.size, 0);
	assert.equal(nonMapRes.next.get('wan').rx, 100);
});

test('topologyWires generates horizontal S-curves, mobile rounded elbows, non-crossing multi-WAN lanes and resampled keyframes', () => {
	const C = loadAll();
	const W = C.topologyWires;

	assert.equal(W.speedTier(0), 0);
	assert.equal(W.speedTier(5000), 0);
	assert.equal(W.speedTier(10000), 1);
	assert.equal(W.speedTier(1000000), 2);
	assert.equal(W.speedTier(20000000), 3);

	// Horizontal S-curve
	const a = { l: 0, r: 180, t: 20, b: 100, cy: 60 };
	const b = { l: 280, r: 460, t: 80, b: 160, cy: 120 };
	const horiz = W.curve(a, b);
	assert.match(horiz.d, /^M180\.0 60\.0C230\.0 60\.0 230\.0 120\.0 280\.0 120\.0$/);
	assert.equal(horiz.pts.length, 33);
	assert.deepEqual(plain(horiz.pts[0]), [180, 60]);
	assert.deepEqual(plain(horiz.pts[16]), [230, 90]);
	assert.deepEqual(plain(horiz.pts[32]), [280, 120]);

	// Vertical stacked elbow (phone layout)
	const top = { l: 0, r: 320, t: 0, b: 80, cy: 40 };
	const child = { l: 24, r: 320, t: 100, b: 160, cy: 130 };
	const elbow = W.curve(top, child);
	assert.match(elbow.d, /^M18\.0 80\.0V.*Q18\.0 130\.0 .*H24\.0$/);
	assert.deepEqual(plain(elbow.pts[0]), [18, 80]);
	assert.deepEqual(plain(elbow.pts[5]), [19.5, 128.5], 'quadratic corner midpoint matches B(0.5)');
	assert.deepEqual(plain(elbow.pts[elbow.pts.length - 1]), [24, 130]);

	// Multi-WAN extra line bends under router without crossing main rate capsule
	const wan2 = { l: 0, r: 180, t: 130, b: 200, cy: 165 };
	const router = { l: 320, r: 520, t: 20, b: 110, cy: 65 };
	const line0 = W.extraLine(wan2, router, 0);
	const line1 = W.extraLine(wan2, router, 1);
	const line50 = W.extraLine(wan2, router, 50);
	assert.match(line0.d, /^M180\.0 165\.0H.*V110\.0$/);
	assert.notEqual(line0.d, line1.d, 'subsequent WAN lines offset horizontally to avoid overlap');
	assert.equal(line50.d, 'M180.0 165.0H412.0Q420.0 165.0 420.0 157.0V110.0', 'large k clamps x2 at router midpoint');
	assert.deepEqual(plain(line50.pts[line50.pts.length - 1]), [420, 110]);

	// Resampling & WAAPI keyframes
	const rs = W.resample(horiz.pts, 8);
	assert.ok(rs.len > 100);
	assert.ok(rs.pts.length >= 10);
	assert.ok(Math.hypot(rs.pts[0][0] - 180, rs.pts[0][1] - 60) < 1e-6, 'resample preserves start point');
	const rsLast = rs.pts[rs.pts.length - 1];
	assert.ok(Math.hypot(rsLast[0] - 280, rsLast[1] - 120) < 1e-6, 'resample preserves end point');
	const expectedSpacing = rs.len / (rs.pts.length - 1);
	for (let i = 1; i < rs.pts.length; i++) {
		const dist = Math.hypot(rs.pts[i][0] - rs.pts[i - 1][0], rs.pts[i][1] - rs.pts[i - 1][1]);
		assert.ok(Math.abs(dist - expectedSpacing) < 0.25, `uniform arc-length spacing (got ${dist}, expected ~${expectedSpacing})`);
	}
	const kf = W.keyframes(rs.pts);
	assert.equal(kf.length, rs.pts.length);
	const kfRe = /^translate\(-?\d+\.\d{2}px, -?\d+\.\d{2}px\) rotate\(-?\d+\.\ddeg\)$/;
	kf.forEach((frame) => assert.match(frame.transform, kfRe));
	assert.ok(W.dotCount(2000) <= 16, 'dot count is capped for ultra-wide screens');
	assert.ok(W.playbackRate(3) > W.playbackRate(2) && W.playbackRate(2) > W.playbackRate(1));
});

test('topologyWires handles vertical straight connectors, stacked extraLine, degenerate resample, angle unwrapping, tripMs and invalid bounds', () => {
	const C = loadAll();
	const W = C.topologyWires;

	// speedTier boundaries & invalid inputs
	assert.equal(W.speedTier(-500), 0);
	assert.equal(W.speedTier(NaN), 0);
	assert.equal(W.speedTier(Infinity), 0);
	assert.equal(W.speedTier(null), 0);
	assert.equal(W.speedTier(undefined), 0);
	assert.equal(W.speedTier(6144), 0);
	assert.equal(W.speedTier(6145), 1);
	assert.equal(W.speedTier(625000), 1);
	assert.equal(W.speedTier(625001), 2);
	assert.equal(W.speedTier(12.5e6), 2);
	assert.equal(W.speedTier(12.5e6 + 1), 3);

	// Vertical straight connector (when child.l <= parent.l + 20)
	const parent = { l: 0, r: 320, t: 0, b: 80, cy: 40 };
	const directBelow = { l: 0, r: 320, t: 100, b: 180, cy: 140 };
	const straight = W.curve(parent, directBelow);
	assert.equal(straight.d, 'M18.0 80.0V100.0');
	assert.deepEqual(plain(straight.pts), [[18, 80], [18, 100]]);

	const nearBoundary = { l: 20, r: 320, t: 100, b: 180, cy: 140 };
	assert.equal(W.curve(parent, nearBoundary).d, 'M18.0 80.0V100.0', 'x2 === x1 + 2 stays vertical straight');

	// Zero-radius elbow fallback emits crisp V/H without zero-radius Q or duplicate corner points
	const zeroRadChild = { l: 40, r: 320, t: 50, b: 110, cy: 80 };
	const zeroRad = W.curve(parent, zeroRadChild);
	assert.equal(zeroRad.d, 'M18.0 80.0V80.0H40.0');
	assert.deepEqual(plain(zeroRad.pts), [[18, 80], [18, 80], [40, 80]]);

	// Stacked extraLine (secondary WAN indented above router in mobile layout)
	const stackedWan = { l: 48, r: 320, t: 60, b: 110, cy: 85 };
	const stackedRouter = { l: 0, r: 320, t: 130, b: 210, cy: 170 };
	const stacked = W.extraLine(stackedWan, stackedRouter, 0);
	assert.equal(stacked.d, 'M48.0 85.0H36.0Q28.0 85.0 28.0 93.0V130.0');
	assert.equal(stacked.pts.length, 11);

	// extraLine falls back to curve() when geometry cannot form a rounded elbow (rad <= 0 or non-offset alignment)
	const narrowStackedWan = { l: 24, r: 320, t: 60, b: 110, cy: 85 };
	assert.equal(W.extraLine(narrowStackedWan, stackedRouter, 0).d, W.curve(narrowStackedWan, stackedRouter).d);
	const alignedWan = { l: 0, r: 180, t: 20, b: 100, cy: 60 };
	const alignedRouter = { l: 320, r: 520, t: 20, b: 110, cy: 65 };
	assert.equal(W.extraLine(alignedWan, alignedRouter, 0).d, W.curve(alignedWan, alignedRouter).d);

	// Degenerate / empty / invalid resample inputs
	for (const bad of [null, undefined, 'pts', [], [[10, 20]], [[5, 5], [5, 5], [5, 5]], [[0, 0], [Infinity, 0]], [[0, 0], [NaN, 10]]]) {
		assert.deepEqual(plain(W.resample(bad, 8)), { pts: [], len: 0 });
	}
	assert.deepEqual(plain(W.keyframes(null)), []);
	assert.deepEqual(plain(W.keyframes([])), []);

	// Invalid step falls back to default step (8)
	const fallbackStep = W.resample([[0, 0], [80, 0]], 0);
	assert.equal(fallbackStep.len, 80);
	assert.equal(fallbackStep.pts.length, 11);
	assert.equal(W.resample([[0, 0], [80, 0]], -4).pts.length, 11);
	assert.equal(W.resample([[0, 0], [80, 0]], NaN).pts.length, 11);

	// Leading and trailing duplicate points preserve true tangent angle (never collapse to 0°)
	const leadDup = W.resample([[0, 0], [0, 0], [0, 40]], 10);
	assert.equal(leadDup.len, 40);
	assert.ok(Math.abs(leadDup.pts[0][2] - 90) < 0.01, 'leading duplicate inherits forward segment tangent');

	const trailDup = W.resample([[0, 0], [0, 40], [0, 40]], 10);
	assert.equal(trailDup.len, 40);
	assert.ok(Math.abs(trailDup.pts[trailDup.pts.length - 1][2] - 90) < 0.01, 'trailing duplicate preserves previous segment tangent');

	// Tight vertical extraLine whose Q curve ends exactly on y2 produces trailing duplicate; final tangent points upward (~ -90°)
	const tightWan = { l: 0, r: 180, t: 108, b: 120, cy: 114 };
	const tightRouter = { l: 320, r: 520, t: 20, b: 110, cy: 65 };
	const tightRs = W.resample(W.extraLine(tightWan, tightRouter, 0).pts, 4);
	assert.ok(tightRs.pts[tightRs.pts.length - 1][2] < -60, 'tight upward corner endpoint tangent stays upward, not 0°');

	// Angle unwrapping across ±180° branch cut (both +170° -> -170° and -170° -> +170°)
	const crossPosToNeg = W.resample([[100, 100], [0, 117.6327], [-100, 100]], 20);
	for (let i = 1; i < crossPosToNeg.pts.length; i++) {
		const diff = Math.abs(crossPosToNeg.pts[i][2] - crossPosToNeg.pts[i - 1][2]);
		assert.ok(diff <= 45, `angle step across +180° stays continuous (got ${diff})`);
	}
	assert.ok(crossPosToNeg.pts[crossPosToNeg.pts.length - 1][2] > 180, 'unwraps +170° -> -170° to > 180°');

	const crossNegToPos = W.resample([[100, 100], [0, 82.3673], [-100, 100]], 20);
	for (let i = 1; i < crossNegToPos.pts.length; i++) {
		const diff = Math.abs(crossNegToPos.pts[i][2] - crossNegToPos.pts[i - 1][2]);
		assert.ok(diff <= 45, `angle step across -180° stays continuous (got ${diff})`);
	}
	assert.ok(crossNegToPos.pts[crossNegToPos.pts.length - 1][2] < -180, 'unwraps -170° -> +170° to < -180°');

	// tripMs, dotCount and playbackRate edge cases
	assert.equal(W.tripMs(36), 1800);
	assert.equal(W.tripMs(72), 3600);
	for (const badLen of [0, -10, NaN, Infinity, -Infinity, null, undefined]) {
		assert.equal(W.tripMs(badLen), 1800, `tripMs(${String(badLen)}) falls back to base period`);
		assert.equal(W.dotCount(badLen), 1, `dotCount(${String(badLen)}) falls back to 1`);
	}
	assert.equal(W.dotCount(5), 1);
	assert.equal(W.dotCount(100), 5);
	assert.equal(W.dotCount(2000), 16);

	assert.equal(W.playbackRate(1), 1);
	assert.equal(W.playbackRate(0), 1);
	assert.equal(W.playbackRate(99), 1);
	assert.equal(W.playbackRate('toString'), 1);
	assert.equal(W.playbackRate(null), 1);
});

test('topologyWires.resample caps sample count for tiny steps and avoids intermediate length overflow', () => {
	const C = loadAll();
	const W = C.topologyWires;

	const horiz = W.curve(
		{ l: 0, r: 180, t: 20, b: 100, cy: 60 },
		{ l: 280, r: 460, t: 80, b: 160, cy: 120 }
	);

	// Guard against hanging before cap is implemented: 0.05 fails immediately if uncapped
	const rsDense = W.resample(horiz.pts, 0.05);
	assert.ok(rsDense.pts.length <= 513, `dense resample capped at <= 513 samples (got ${rsDense.pts.length})`);

	// Extreme tiny step caps cleanly at <= 513 samples without hanging
	const rsExtreme = W.resample(horiz.pts, 1e-9);
	assert.ok(rsExtreme.pts.length <= 513, `extreme tiny step capped at <= 513 samples (got ${rsExtreme.pts.length})`);
	assert.ok(Math.hypot(rsExtreme.pts[0][0] - 180, rsExtreme.pts[0][1] - 60) < 1e-6);
	const last = rsExtreme.pts[rsExtreme.pts.length - 1];
	assert.ok(Math.hypot(last[0] - 280, last[1] - 120) < 1e-6);

	// Large finite length avoids len * i intermediate overflow to Infinity
	const rsHuge = W.resample([[0, 0], [1e307, 0]], 5e305);
	assert.equal(rsHuge.pts.length, 21);
	assert.ok(rsHuge.pts.every((p) => Number.isFinite(p[0]) && Number.isFinite(p[1]) && Number.isFinite(p[2])));
});

function samplePanelModel(M, overrides = {}) {
	const devs = Object.assign({
		wan: { devtype: 'dsa', up: true, carrier: true, speed: '2500F' },
		'pppoe-wan': { devtype: 'ppp', up: true, carrier: true },
		eth2: { devtype: 'ethernet', up: true, carrier: true, speed: '1000F', 'link-supported': ['1000baseT-F'] },
		wg0: { devtype: 'wireguard', up: true },
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['lan1', 'lan2', 'phy0-ap0', 'phy1-ap0', 'phy1-ap1', 'phy2-ap0'] },
		lan1: { devtype: 'dsa', up: true, carrier: true, speed: '2500F' },
		lan2: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' }
	}, overrides.devs || {});

	const ifs = overrides.ifs || [
		{ interface: 'loopback', up: true, proto: 'static', device: 'lo', l3_device: 'lo', route: [] },
		{
			interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan',
			'ipv4-address': [{ address: '192.168.1.1', mask: 24 }], route: []
		},
		{
			interface: 'wan', up: overrides.wanUp !== false, proto: 'pppoe', device: 'wan', l3_device: 'pppoe-wan',
			metric: 10, 'ipv4-address': [{ address: '100.64.23.18', mask: 32 }], 'dns-server': ['1.1.1.1'],
			route: overrides.wanUp !== false ? [{ target: '0.0.0.0', mask: 0, nexthop: '100.64.0.1' }] : []
		},
		...(overrides.extraWan === false ? [] : [{
			interface: 'wan2', up: overrides.wan2Up !== false, proto: 'dhcp', device: 'eth2', l3_device: 'eth2',
			metric: 20, 'ipv4-address': [{ address: '192.168.50.2', mask: 24 }],
			route: overrides.wan2Up !== false ? [{ target: '0.0.0.0', mask: 0, nexthop: '192.168.50.1' }] : []
		}]),
		...(overrides.tunnel === false ? [] : [{
			interface: 'wg_global', up: true, proto: 'wireguard', device: 'wg0', l3_device: 'wg0',
			metric: 5, route: [{ target: '0.0.0.0', mask: 0 }]
		}])
	];

	const wireless = overrides.wireless !== undefined ? overrides.wireless : {
		radio0: {
			up: true,
			config: { band: '2g', channel: '6', htmode: 'HT40' },
			interfaces: [
				{ ifname: 'phy0-ap0', config: { mode: 'ap', ssid: 'Open-2G', encryption: 'none' } }
			]
		},
		radio1: {
			up: true,
			config: { band: '5g', channel: '36', htmode: 'HE160' },
			interfaces: [
				{ ifname: 'phy1-ap0', config: { mode: 'ap', ssid: 'Home-5G', encryption: 'sae-mixed' } },
				{ ifname: 'phy1-ap1', config: { mode: 'ap', ssid: 'Guest-5G', encryption: 'psk2', disabled: '1' } }
			]
		},
		radio2: {
			up: true,
			config: { band: '6g', channel: '37', htmode: 'HE160' },
			interfaces: [
				{ ifname: 'phy2-ap0', config: { mode: 'ap', ssid: 'Home-6E', encryption: 'sae' } }
			]
		}
	};

	const stations = overrides.stations || [
		{ ifname: 'phy0-ap0', mac: 'aa:bb:cc:00:00:01' },
		{ ifname: 'phy1-ap0', mac: 'aa:bb:cc:00:00:02' },
		{ ifname: 'phy1-ap0', mac: 'aa:bb:cc:00:00:03' }
	];

	const devices = overrides.devices || [
		{ macaddr: 'aa:bb:cc:00:00:01', hostname: 'Sensor', ipaddr: '192.168.1.10', wifi: { band: '2.4 GHz' }, wifiIfname: 'phy0-ap0', gateway: false },
		{ macaddr: 'aa:bb:cc:00:00:02', hostname: 'Phone', ipaddr: '192.168.1.11', wifi: { band: '5 GHz' }, wifiIfname: 'phy1-ap0', gateway: false },
		{ macaddr: 'aa:bb:cc:00:00:03', hostname: 'Laptop', ipaddr: '192.168.1.12', wifi: { band: '5 GHz' }, wifiIfname: 'phy1-ap0', gateway: false },
		{ macaddr: 'aa:bb:cc:00:00:11', hostname: 'NAS', ipaddr: '192.168.1.20', wifi: null, gateway: false, port: 'lan1' },
		{ macaddr: 'aa:bb:cc:00:00:12', hostname: 'Desktop', ipaddr: '192.168.1.21', wifi: null, gateway: false, port: 'lan2' }
	];

	const fdb = overrides.fdb !== undefined ? overrides.fdb : [
		{ mac: 'aa:bb:cc:00:00:11', port: 'lan1', bridge: 'br-lan', seen: 2 },
		{ mac: 'aa:bb:cc:00:00:12', port: 'lan2', bridge: 'br-lan', seen: 4 }
	];

	const devRates = overrides.devRates || new Map([
		['wan', { rx: 2097152, tx: 524288 }],
		['eth2', { rx: 0, tx: 0 }],
		['wg0', { rx: 1048576, tx: 262144 }],
		['phy0-ap0', { rx: 1000, tx: 4000 }],
		['phy1-ap0', { rx: 100000, tx: 1500000 }],
		['lan1', { rx: 50000, tx: 800000 }]
	]);

	return M.build({
		board: { hostname: overrides.hostname || 'MainRouter', model: 'Redmi AX6000' },
		info: { uptime: overrides.uptime != null ? overrides.uptime : 3660 },
		ifs,
		devs,
		routes: overrides.routes !== undefined ? overrides.routes : (overrides.tunnel === false ? [] : [{ family: 4, dev: 'wg0', metric: 5 }]),
		wireless,
		stations,
		devices,
		fdb,
		crowded: !!overrides.crowded,
		devRates
	});
}

test('TopologyPanel.structKey is invariant to dynamic telemetry updates and distinct on structural changes', () => {
	const C = loadAll();
	assert.equal(typeof C.TopologyPanel, 'function');
	assert.equal(typeof C.TopologyPanel.structKey, 'function');
	assert.equal(C.TopologyPanel.structKey(null), 'empty');

	const M = C.topologyModel;
	const m1 = samplePanelModel(M);
	const m2 = samplePanelModel(M, {
		uptime: 99999,
		devRates: new Map([['wan', { rx: 50000000, tx: 12000000 }], ['lan1', { rx: 100, tx: 200 }]]),
		stations: [
			{ ifname: 'phy0-ap0', mac: 'aa:bb:cc:00:00:01' },
			{ ifname: 'phy1-ap0', mac: 'aa:bb:cc:00:00:02' },
			{ ifname: 'phy2-ap0', mac: 'aa:bb:cc:00:00:04' }
		]
	});
	m2.totalDevices = 12;
	m2.router.online = false;

	assert.equal(
		C.TopologyPanel.structKey(m1),
		C.TopologyPanel.structKey(m2),
		'uptime, rates, counts and online status must not change structKey'
	);

	// Structural changes produce distinct keys
	const singleWan = samplePanelModel(M, { extraWan: false });
	assert.notEqual(C.TopologyPanel.structKey(m1), C.TopologyPanel.structKey(singleWan), 'removing WAN changes structKey');

	const aggregateWired = samplePanelModel(M, { crowded: true });
	assert.equal(aggregateWired.wired.mode, 'aggregate');
	assert.notEqual(C.TopologyPanel.structKey(m1), C.TopologyPanel.structKey(aggregateWired), 'ports <-> aggregate changes structKey');

	const extraPort = samplePanelModel(M, {
		devs: { lan3: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' } },
		devices: [
			{ macaddr: 'aa:bb:cc:00:00:11', hostname: 'NAS', ipaddr: '192.168.1.20', wifi: null, gateway: false, port: 'lan1' },
			{ macaddr: 'aa:bb:cc:00:00:12', hostname: 'Desktop', ipaddr: '192.168.1.21', wifi: null, gateway: false, port: 'lan2' },
			{ macaddr: 'aa:bb:cc:00:00:13', hostname: 'Printer', ipaddr: '192.168.1.22', wifi: null, gateway: false, port: 'lan3' }
		],
		fdb: [
			{ mac: 'aa:bb:cc:00:00:11', port: 'lan1', bridge: 'br-lan', seen: 2 },
			{ mac: 'aa:bb:cc:00:00:12', port: 'lan2', bridge: 'br-lan', seen: 4 },
			{ mac: 'aa:bb:cc:00:00:13', port: 'lan3', bridge: 'br-lan', seen: 6 }
		]
	});
	assert.notEqual(C.TopologyPanel.structKey(m1), C.TopologyPanel.structKey(extraPort), 'new wired port changes structKey');

	const extraSsid = samplePanelModel(M, {
		wireless: {
			radio0: {
				up: true,
				config: { band: '2g', channel: '6', htmode: 'HT40' },
				interfaces: [
					{ ifname: 'phy0-ap0', config: { mode: 'ap', ssid: 'Open-2G', encryption: 'none' } },
					{ ifname: 'phy0-ap1', config: { mode: 'ap', ssid: 'IoT-2G', encryption: 'psk2' } }
				]
			},
			radio1: {
				up: true,
				config: { band: '5g', channel: '36', htmode: 'HE160' },
				interfaces: [
					{ ifname: 'phy1-ap0', config: { mode: 'ap', ssid: 'Home-5G', encryption: 'sae-mixed' } },
					{ ifname: 'phy1-ap1', config: { mode: 'ap', ssid: 'Guest-5G', encryption: 'psk2', disabled: '1' } }
				]
			},
			radio2: {
				up: true,
				config: { band: '6g', channel: '37', htmode: 'HE160' },
				interfaces: [
					{ ifname: 'phy2-ap0', config: { mode: 'ap', ssid: 'Home-6E', encryption: 'sae' } }
				]
			}
		}
	});
	assert.notEqual(C.TopologyPanel.structKey(m1), C.TopologyPanel.structKey(extraSsid), 'new SSID changes structKey');

	const apMode = plain(m1);
	apMode.mode = 'ap';
	assert.notEqual(C.TopologyPanel.structKey(m1), C.TopologyPanel.structKey(apMode), 'mode change changes structKey');
});

test('TopologyPanel updates DOM in-place without rebuilding skeleton, uses .cb-topo-count (never .cb-count), and wires click handlers cleanly', () => {
	const env = createEnv();
	const { C, document } = env;
	const filterCalls = [];
	const navCalls = [];
	const panel = new C.TopologyPanel({
		onFilter: (arg) => filterCalls.push(plain(arg)),
		onNavigate: (arg) => navCalls.push(arg)
	});
	document.body.appendChild(panel.el);

	assert.equal(panel.el.getAttribute('data-panel-key'), 'topology');
	assert.ok(panel.el.classList.contains('cb-card'));
	assert.ok(panel.el.classList.contains('cb-topology'));
	assert.ok(panel.el.classList.contains('span-12'));

	const m1 = samplePanelModel(C.topologyModel);
	panel.render(m1);

	// Critical contract: .cb-topo-count ONLY, NEVER .cb-count
	const topoCount = oneByClass(panel.el, 'cb-topo-count');
	assert.ok(topoCount, 'renders .cb-topo-count in card header');
	assert.equal(topoCount.textContent, '5');
	assert.equal(byClass(panel.el, 'cb-count').length, 0, 'must never emit .cb-count class');

	// Online pill, uplink/tunnel/router/radio/SSID/wired content
	assert.equal(panel.statusEl.className, 'cb-pill sm ok');
	assert.equal(panel.statusEl.textContent, 'Online');
	assert.equal(panel.nodes.gwKicker.textContent, 'WAN');
	assert.equal(panel.nodes.gwTag.classList.contains('hidden'), false);
	assert.equal(panel.nodes.gwTag.textContent, 'Via wg_global');
	assert.equal(panel.nodes.gwTitle.textContent, '100.64.23.18');
	assert.equal(panel.nodes.gwSub.textContent, 'PPPoE · CGNAT');
	assert.equal(panel.nodes.dnVal.textContent, '↓ 2 MB/s');
	assert.equal(panel.nodes.upVal.textContent, '↑ 512 KB/s');
	assert.equal(panel.nodes.linkMeta.textContent, 'wan · 2.5G FD');
	assert.equal(panel.nodes.tunnelBadge.classList.contains('hidden'), false);
	assert.equal(panel.nodes.tunnelText.textContent, 'wg_global · WIREGUARD');
	assert.equal(panel.nodes.extra.length, 1);
	assert.equal(panel.nodes.extra[0].kicker.textContent, 'WAN2');
	assert.equal(panel.nodes.extra[0].title.textContent, '192.168.50.2');
	assert.equal(panel.nodes.extra[0].sub.textContent, 'Idle');
	assert.equal(panel.nodes.rtTitle.textContent, 'MainRouter');
	assert.equal(panel.nodes.rtModel.textContent, 'Redmi AX6000');
	assert.equal(panel.nodes.rtIp.textContent, '192.168.1.1');
	assert.equal(panel.nodes.rtUp.textContent, 'Uptime · 1h 1m');

	// Radios & SSIDs
	assert.equal(panel.nodes.radios.length, 3);
	assert.equal(panel.nodes.radios[0].ssids[0].warn.classList.contains('hidden'), false, 'open SSID shows warning icon');
	assert.equal(panel.nodes.radios[1].ssids[0].warn.classList.contains('hidden'), true, 'encrypted SSID hides warning icon');
	assert.equal(panel.nodes.radios[1].ssids[0].count.textContent, '2 devices ›');
	assert.equal(panel.nodes.radios[1].ssids[1].el.classList.contains('is-off'), true, 'disabled SSID marked is-off');
	assert.equal(panel.nodes.radios[1].ssids[1].count.textContent, 'Off');
	assert.equal(panel.nodes.wiredCount.textContent, '2 devices ›');
	assert.equal(panel.nodes.wiredPorts.length, 2);
	assert.equal(panel.nodes.wiredPorts[0].name.textContent, 'lan1');
	assert.equal(panel.nodes.wiredPorts[0].speed.textContent, '2.5G FD');
	assert.equal(panel.nodes.wiredPorts[0].count.textContent, '1 device ›');

	// Click radio2 header while it has 0 clients -> onNavigate('wireless')
	panel.nodes.radios[2].head.click();
	assert.deepEqual(navCalls, ['wireless']);
	assert.deepEqual(filterCalls, []);

	// Snapshot skeleton node identities before second render with identical structure
	const snap = {
		gw: panel.nodes.gw,
		extra0: panel.nodes.extra[0].el,
		router: panel.nodes.router,
		radio1: panel.nodes.radios[1].el,
		radio2Head: panel.nodes.radios[2].head,
		ssid5g: panel.nodes.radios[1].ssids[0].el,
		wired: panel.nodes.wired,
		lan1: panel.nodes.wiredPorts[0].el
	};

	// Second render with identical structure but updated uptime/rates/counts/offline state & radio2 now having 1 client
	const m2 = samplePanelModel(C.topologyModel, {
		uptime: 7320,
		stations: [
			{ ifname: 'phy0-ap0', mac: 'aa:bb:cc:00:00:01' },
			{ ifname: 'phy1-ap0', mac: 'aa:bb:cc:00:00:02' },
			{ ifname: 'phy1-ap0', mac: 'aa:bb:cc:00:00:03' },
			{ ifname: 'phy2-ap0', mac: 'aa:bb:cc:00:00:04' }
		],
		devRates: new Map([
			['wan', { rx: 4194304, tx: 1048576 }],
			['eth2', { rx: 10240, tx: 2048 }],
			['lan1', { rx: 10000, tx: 1048576 }]
		])
	});
	m2.totalDevices = 6;
	m2.router.online = false;
	panel.render(m2);

	// Skeleton DOM nodes reused in-place (strict identity)
	assert.strictEqual(panel.nodes.gw, snap.gw);
	assert.strictEqual(panel.nodes.extra[0].el, snap.extra0);
	assert.strictEqual(panel.nodes.router, snap.router);
	assert.strictEqual(panel.nodes.radios[1].el, snap.radio1);
	assert.strictEqual(panel.nodes.radios[2].head, snap.radio2Head);
	assert.strictEqual(panel.nodes.radios[1].ssids[0].el, snap.ssid5g);
	assert.strictEqual(panel.nodes.wired, snap.wired);
	assert.strictEqual(panel.nodes.wiredPorts[0].el, snap.lan1);

	// Dynamic content updated in-place
	assert.equal(topoCount.textContent, '6');
	assert.equal(panel.statusEl.className, 'cb-pill sm bad');
	assert.equal(panel.statusEl.textContent, 'Offline');
	assert.equal(panel.nodes.dnVal.textContent, '↓ 4 MB/s');
	assert.equal(panel.nodes.upVal.textContent, '↑ 1 MB/s');
	assert.equal(panel.nodes.rtUp.textContent, 'Uptime · 2h 2m');

	// Verify all click handlers
	filterCalls.length = 0;
	navCalls.length = 0;

	panel.viewAllBtn.click();
	assert.deepEqual(filterCalls.pop(), null, 'View devices button -> onFilter(null)');

	panel.nodes.gw.click();
	panel.nodes.extra[0].el.click();
	panel.nodes.router.click();
	assert.deepEqual(navCalls, ['network', 'network', 'network'], 'uplinks & router hub -> onNavigate(network)');
	navCalls.length = 0;

	// Active SSID row -> onFilter({ type: 'ssid', ifname, label })
	panel.nodes.radios[1].ssids[0].el.click();
	assert.deepEqual(filterCalls.pop(), { type: 'ssid', ifname: 'phy1-ap0', label: 'Home-5G · 5 GHz' });

	// Disabled SSID row -> onNavigate('wireless')
	panel.nodes.radios[1].ssids[1].el.click();
	assert.deepEqual(navCalls.pop(), 'wireless');

	// Radio header with clients > 0 -> onFilter({ type: 'radio', ifnames, label })
	panel.nodes.radios[1].head.click();
	assert.deepEqual(filterCalls.pop(), { type: 'radio', ifnames: ['phy1-ap0', 'phy1-ap1'], label: '5 GHz' });

	// Radio2 now has 1 client after in-place update -> click uses latest model, not stale closure
	panel.nodes.radios[2].head.click();
	assert.deepEqual(filterCalls.pop(), { type: 'radio', ifnames: ['phy2-ap0'], label: '6 GHz' });

	// Wired header -> onFilter({ type: 'wired', label: 'Wired' })
	panel.nodes.wiredHead.click();
	assert.deepEqual(filterCalls.pop(), { type: 'wired', label: 'Wired' });

	// Specific wired port row -> onFilter({ type: 'port', port: 'lan1', label: 'lan1' })
	panel.nodes.wiredPorts[0].el.click();
	assert.deepEqual(filterCalls.pop(), { type: 'port', port: 'lan1', label: 'lan1' });

	// Pure-wired router with aggregate mode + active port pills + logical network row
	const pureWired = samplePanelModel(C.topologyModel, { wireless: null, crowded: true, extraWan: false, tunnel: false });
	panel.render(pureWired);
	assert.notStrictEqual(panel.nodes.gw, snap.gw, 'structural change rebuilds skeleton');
	assert.equal(panel.nodes.gwKicker.textContent, 'Internet');
	assert.equal(panel.nodes.gwTag.classList.contains('hidden'), true);
	assert.deepEqual(
		plain(panel.nodes.activePortPills.map((p) => p.el.textContent)),
		['eth2 · 1G FD', 'lan1 · 2.5G FD', 'lan2 · 1G FD']
	);
	assert.equal(panel.nodes.networks.length, 1);
	assert.equal(panel.nodes.networks[0].title.textContent, 'LAN');
	panel.nodes.networks[0].el.click();
	assert.deepEqual(navCalls.pop(), 'network');

	// Wired overflow ports button (+N ports -> onFilter wired) & AP mode kicker
	const overflowDevs = { 'br-lan': { type: 'bridge', up: true, 'bridge-members': [] } };
	const overflowDevices = [];
	const overflowFdb = [];
	for (let i = 1; i <= 10; i++) {
		const p = 'lan' + i;
		const mac = 'aa:bb:cc:11:22:' + String(i).padStart(2, '0');
		overflowDevs[p] = { devtype: 'dsa', up: true, carrier: true, speed: '1000F' };
		overflowDevs['br-lan']['bridge-members'].push(p);
		overflowDevices.push({ macaddr: mac, hostname: 'Host' + i, ipaddr: '192.168.1.' + (30 + i), wifi: null, gateway: false, port: p });
		overflowFdb.push({ mac, port: p, bridge: 'br-lan', seen: i });
	}
	const overflowModel = samplePanelModel(C.topologyModel, {
		devs: overflowDevs,
		devices: overflowDevices,
		fdb: overflowFdb,
		wireless: null,
		extraWan: false,
		tunnel: false
	});
	overflowModel.mode = 'ap';
	panel.render(overflowModel);
	assert.equal(panel.nodes.gwKicker.textContent, 'Upstream gateway');
	const moreBtn = oneByClass(panel.el, 'cb-topo-row-more');
	assert.ok(moreBtn, 'wired overflow button rendered when > MAX_WIRED_PORTS');
	assert.equal(moreBtn.textContent, '+2 ports');
	moreBtn.click();
	assert.deepEqual(filterCalls.pop(), { type: 'wired', label: 'Wired' });

	// Rendering null resets cleanly without throwing
	assert.doesNotThrow(() => panel.render(null));
	assert.equal(panel.nodes, null);
	assert.equal(topoCount.textContent, '');
	assert.equal(panel.statusEl.className, 'cb-pill sm off');

	// Custom brand logo uses <img> instead of C.logo()
	const customEnv = createEnv({ customLogoSrc: '/luci-static/carbon/custom-logo.png' });
	const customPanel = new customEnv.C.TopologyPanel();
	customPanel.render(samplePanelModel(customEnv.C.topologyModel, { extraWan: false, tunnel: false }));
	const logoWrap = oneByClass(customPanel.el, 'cb-topo-logo');
	assert.ok(logoWrap.classList.contains('custom'));
	assert.equal(logoWrap.children[0].tagName, 'IMG');
	assert.equal(logoWrap.children[0].getAttribute('src'), '/luci-static/carbon/custom-logo.png');

	panel.destroy();
	customPanel.destroy();
});

test('TopologyPanel draws SVG wires, animates WAAPI flow dots with reduced-motion/visibilitychange, and cleans up idempotently on destroy()', () => {
	const env = createEnv({ hasResizeObserver: true, reducedMotion: false });
	const { C, document, state, docListeners, rafQueue, resizeObservers, animations } = env;

	const panel = new C.TopologyPanel();
	document.body.appendChild(panel.el);

	assert.equal(resizeObservers.length, 1);
	assert.deepEqual(resizeObservers[0].observed, [panel.stage]);
	assert.equal((docListeners.get('visibilitychange') || new Set()).size, 1);

	const m1 = samplePanelModel(C.topologyModel, {
		devRates: new Map([
			['wan', { rx: 2000000, tx: 500000 }],   // tier 2
			['eth2', { rx: 10000, tx: 2000 }],      // tier 1
			['phy0-ap0', { rx: 0, tx: 0 }],         // tier 0 (idle)
			['phy1-ap0', { rx: 100000, tx: 1500000 }], // tier 2
			['lan1', { rx: 50000, tx: 800000 }]     // tier 2
		])
	});
	panel.render(m1);

	// Assign stage & node geometry so drawWires() can lay out SVG paths & flow dots
	panel.stage._rect = { left: 0, top: 0, width: 800, height: 320 };
	panel.nodes.gw._rect = { left: 0, top: 20, width: 180, height: 80 };
	panel.nodes.extra[0].el._rect = { left: 0, top: 140, width: 180, height: 70 };
	panel.nodes.router._rect = { left: 300, top: 40, width: 200, height: 90 };
	panel.nodes.radios[0].el._rect = { left: 580, top: 10, width: 200, height: 60 };
	panel.nodes.radios[1].el._rect = { left: 580, top: 90, width: 200, height: 80 };
	panel.nodes.radios[2].el._rect = { left: 580, top: 190, width: 200, height: 60 };
	panel.nodes.wired._rect = { left: 580, top: 260, width: 200, height: 60 };

	assert.equal(rafQueue.size, 1, 'render schedules wire layout on rAF');
	env.flushRaf();
	assert.equal(panel.svg.getAttribute('viewBox'), '0 0 800 320');
	assert.equal(panel.canvas.width, 800);
	assert.equal(panel.canvas.height, 320);
	assert.ok(panel.wireMap.gw.base.getAttribute('d').startsWith('M180.0'));
	assert.ok(panel.wireMap.gw.base.classList.contains('is-main'));
	assert.ok(panel.wireMap.gw.base.classList.contains('is-active'));
	assert.equal(panel.wireMap.gw.dirs.down.active, true);
	assert.equal(panel.wireMap.gw.dirs.up.active, true);
	assert.ok(panel.flowRaf > 0, 'active wires start single shared canvas rAF loop');
	assert.equal(panel.wireMap.gw.tier, 2);
	assert.equal(panel.wireMap['r:radio0'].dirs.down.active, false, 'idle wire has no active download flow');
	assert.equal(panel.wireMap['r:radio0'].dirs.up.active, false, 'idle wire has no active upload flow');

	// Upgrading speed updates targets in-place with zero wire redraw reflow and smooth velocity easing
	const prevDownRate = panel.wireMap.gw.dirs.down.targetRate;
	const prevUpRate = panel.wireMap.gw.dirs.up.targetRate;
	const posBefore = panel.wireMap.gw.dirs.down.pos;
	assert.equal(prevDownRate, C.topologyWires.flowRate(2000000));
	assert.equal(prevUpRate, C.topologyWires.flowRate(500000));
	assert.ok(prevDownRate > prevUpRate, 'faster download runs faster than slower upload on same wire');
	const mFast = samplePanelModel(C.topologyModel, {
		devRates: new Map([
			['wan', { rx: 20000000, tx: 5000000 }], // tier 3
			['eth2', { rx: 10000, tx: 2000 }],
			['phy1-ap0', { rx: 100000, tx: 1500000 }],
			['lan1', { rx: 50000, tx: 800000 }]
		])
	});
	panel.render(mFast);
	assert.equal(panel.wireRaf, 0, 'steady-structure poll updates flow targets without scheduling layout reflow');
	assert.equal(panel.wireMap.gw.tier, 3);
	assert.equal(panel.wireMap.gw.dirs.down.pos, posBefore, 'speed update preserves exact continuous phase without jumping');
	assert.equal(panel.wireMap.gw.dirs.down.targetRate, C.topologyWires.flowRate(20000000));
	assert.equal(panel.wireMap.gw.dirs.up.targetRate, C.topologyWires.flowRate(5000000));
	// Stepping frames smoothly eases velocity upward and advances photon positions
	env.flushRaf(16);
	env.flushRaf(32);
	assert.ok(panel.wireMap.gw.dirs.down.rate > prevDownRate, 'download beam velocity smoothly accelerates toward higher speed');
	assert.ok(panel.wireMap.gw.dirs.up.rate > prevUpRate, 'upload beam velocity smoothly accelerates toward higher speed');
	assert.notEqual(panel.wireMap.gw.dirs.down.pos, posBefore, 'canvas frame advances comet position smoothly');

	// visibilitychange -> hidden stops canvas loop cleanly; visible restores it
	state.hidden = true;
	document.dispatchEvent({ type: 'visibilitychange' });
	assert.equal(panel.flowRaf, 0, 'hiding tab cancels canvas rAF loop');
	assert.equal(panel.wireMap.gw.dirs.down.active, false);

	state.hidden = false;
	document.dispatchEvent({ type: 'visibilitychange' });
	assert.ok(panel.flowRaf > 0, 'showing tab restarts canvas rAF loop');
	assert.equal(panel.wireMap.gw.dirs.down.active, true);

	// prefers-reduced-motion suppresses flow loop cleanly
	state.reducedMotion = true;
	panel.paintWireState();
	assert.equal(panel.flowRaf, 0);
	assert.equal(panel.wireMap.gw.dirs.down.active, false);

	// Restore motion, start flows, queue a rAF via ResizeObserver, then destroy()
	state.reducedMotion = false;
	panel.paintWireState();
	assert.ok(panel.flowRaf > 0);
	resizeObservers[0].trigger();
	assert.ok(panel.wireRaf > 0, 'ResizeObserver schedules wire redraw');

	panel.destroy();
	assert.equal(panel.wireRaf, 0);
	assert.equal(panel.flowRaf, 0);
	assert.equal(rafQueue.size, 0, 'destroy cancels all pending rAFs');
	assert.equal(resizeObservers[0].disconnected, true, 'destroy disconnects ResizeObserver');
	assert.equal((docListeners.get('visibilitychange') || new Set()).size, 0, 'destroy removes visibilitychange listener');
	assert.equal(panel.wireMap.gw.dirs.down.active, false, 'destroy clears active flows');

	// Idempotent second destroy()
	assert.doesNotThrow(() => panel.destroy());

	// Fallback path when ResizeObserver & Canvas 2D are unavailable -> static SVG wires still render cleanly
	const fallbackEnv = createEnv({ hasResizeObserver: false, hasAnimate: false, hasCanvas: false });
	const fallbackPanel = new fallbackEnv.C.TopologyPanel();
	fallbackEnv.document.body.appendChild(fallbackPanel.el);
	assert.equal((fallbackEnv.winListeners.get('resize') || new Set()).size, 1);
	assert.equal((fallbackEnv.docListeners.get('visibilitychange') || new Set()).size, 1);
	fallbackPanel.render(samplePanelModel(fallbackEnv.C.topologyModel, { extraWan: false, tunnel: false }));
	fallbackPanel.stage._rect = { left: 0, top: 0, width: 600, height: 240 };
	fallbackPanel.nodes.gw._rect = { left: 0, top: 20, width: 150, height: 60 };
	fallbackPanel.nodes.router._rect = { left: 240, top: 20, width: 150, height: 60 };
	fallbackPanel.nodes.wired._rect = { left: 450, top: 20, width: 150, height: 60 };
	assert.doesNotThrow(() => fallbackEnv.flushRaf(), 'draws static SVG wires cleanly when Canvas 2D is unavailable');
	assert.equal(fallbackPanel.flowRaf, 0);
	assert.ok(fallbackPanel.wireMap.gw.base.classList.contains('is-active'));
	fallbackPanel.destroy();
	assert.equal((fallbackEnv.winListeners.get('resize') || new Set()).size, 0, 'destroy removes window resize fallback listener');
	assert.equal((fallbackEnv.docListeners.get('visibilitychange') || new Set()).size, 0);
	assert.doesNotThrow(() => fallbackPanel.destroy());
});

test('TopologyPanel guards detached or zero-sized stage on visibilitychange and recovers after background-tab render', () => {
	const env = createEnv({ hasResizeObserver: true });
	const { C, document, state } = env;
	const panel = new C.TopologyPanel();
	document.body.appendChild(panel.el);

	const m = samplePanelModel(C.topologyModel, {
		extraWan: false,
		tunnel: false,
		devRates: new Map([
			['wan', { rx: 2000000, tx: 500000 }],
			['phy1-ap0', { rx: 100000, tx: 1500000 }],
			['lan1', { rx: 50000, tx: 800000 }]
		])
	});
	const setSizedRects = () => {
		panel.stage._rect = { left: 0, top: 0, width: 800, height: 300 };
		panel.nodes.gw._rect = { left: 0, top: 20, width: 180, height: 80 };
		panel.nodes.router._rect = { left: 300, top: 40, width: 200, height: 90 };
		panel.nodes.radios[0].el._rect = { left: 580, top: 10, width: 200, height: 60 };
		panel.nodes.radios[1].el._rect = { left: 580, top: 90, width: 200, height: 80 };
		panel.nodes.radios[2].el._rect = { left: 580, top: 180, width: 200, height: 50 };
		panel.nodes.wired._rect = { left: 580, top: 240, width: 200, height: 60 };
	};

	// 1. Render while attached & sized -> canvas loop starts
	panel.render(m);
	setSizedRects();
	env.flushRaf();
	assert.ok(panel.flowRaf > 0);

	// 2. Detach stage -> visibilitychange (hidden: false) must NOT run flow loop
	document.body.removeChild(panel.el);
	assert.equal(panel.stage.isConnected, false);
	state.hidden = false;
	document.dispatchEvent({ type: 'visibilitychange' });
	env.flushRaf();
	assert.equal(panel.flowRaf, 0, 'detached stage never runs flow loop on visibilitychange');
	assert.equal(panel.wireMap.gw.dirs.down.active, false);

	// 3. Re-attach with zero-sized stage (0x0) -> visibilitychange must NOT run flow loop
	document.body.appendChild(panel.el);
	panel.stage._rect = { left: 0, top: 0, width: 0, height: 0 };
	panel.drawWires();
	state.hidden = false;
	document.dispatchEvent({ type: 'visibilitychange' });
	env.flushRaf();
	assert.equal(panel.flowRaf, 0, 'zero-sized stage never runs flow loop on visibilitychange');
	assert.equal(panel.wireMap.gw.dirs.down.active, false);
	panel.destroy();

	// 4. Background-tab initial render (hidden: true, 0x0) followed by tab reveal (hidden: false, sized)
	const bgEnv = createEnv({ hasResizeObserver: true });
	bgEnv.state.hidden = true;
	const bgPanel = new bgEnv.C.TopologyPanel();
	bgEnv.document.body.appendChild(bgPanel.el);
	bgPanel.render(samplePanelModel(bgEnv.C.topologyModel, {
		extraWan: false,
		tunnel: false,
		devRates: new Map([['wan', { rx: 2000000, tx: 500000 }]])
	}));
	bgPanel.stage._rect = { left: 0, top: 0, width: 0, height: 0 };
	bgEnv.flushRaf();
	assert.equal(bgPanel.flowRaf, 0, 'background-tab 0x0 render does not start flow loop');

	// Tab becomes visible and browser lays out non-zero geometry
	bgEnv.state.hidden = false;
	bgPanel.stage._rect = { left: 0, top: 0, width: 800, height: 300 };
	bgPanel.nodes.gw._rect = { left: 0, top: 20, width: 180, height: 80 };
	bgPanel.nodes.router._rect = { left: 300, top: 40, width: 200, height: 90 };
	bgPanel.nodes.radios[0].el._rect = { left: 580, top: 10, width: 200, height: 60 };
	bgPanel.nodes.radios[1].el._rect = { left: 580, top: 90, width: 200, height: 80 };
	bgPanel.nodes.radios[2].el._rect = { left: 580, top: 180, width: 200, height: 50 };
	bgPanel.nodes.wired._rect = { left: 580, top: 240, width: 200, height: 60 };
	bgEnv.document.dispatchEvent({ type: 'visibilitychange' });
	assert.equal(bgEnv.rafQueue.size, 1, 'visibilitychange schedules wire layout after background-tab render');
	bgEnv.flushRaf();
	assert.ok(bgPanel.flowRaf > 0, 'revealed tab lays out wires and starts flow loop cleanly');
	assert.equal(bgPanel.svg.getAttribute('viewBox'), '0 0 800 300');
	bgPanel.destroy();
});

test('TopologyPanel is a strict no-op after destroy() and cleans up matchMedia change listener', () => {
	const env = createEnv({ hasResizeObserver: true });
	const { C, document, rmListeners, rafQueue } = env;
	const panel = new C.TopologyPanel();
	document.body.appendChild(panel.el);

	assert.equal((rmListeners.get('change') || new Set()).size, 1, 'subscribes to prefers-reduced-motion change');

	const m = samplePanelModel(C.topologyModel, {
		extraWan: false,
		tunnel: false,
		devRates: new Map([['wan', { rx: 2000000, tx: 500000 }]])
	});
	panel.render(m);
	panel.stage._rect = { left: 0, top: 0, width: 800, height: 300 };
	panel.nodes.gw._rect = { left: 0, top: 20, width: 180, height: 80 };
	panel.nodes.router._rect = { left: 300, top: 40, width: 200, height: 90 };
	panel.nodes.radios[0].el._rect = { left: 580, top: 10, width: 200, height: 60 };
	panel.nodes.radios[1].el._rect = { left: 580, top: 90, width: 200, height: 80 };
	panel.nodes.radios[2].el._rect = { left: 580, top: 180, width: 200, height: 50 };
	panel.nodes.wired._rect = { left: 580, top: 240, width: 200, height: 60 };
	env.flushRaf();
	assert.ok(panel.flowRaf > 0);

	// Live prefers-reduced-motion change event stops & restores flows immediately
	env.setReducedMotion(true);
	assert.equal(panel.flowRaf, 0, 'matchMedia change stops flows immediately');
	env.setReducedMotion(false);
	assert.ok(panel.flowRaf > 0, 'matchMedia change restores flows immediately');

	panel.destroy();
	assert.equal((rmListeners.get('change') || new Set()).size, 0, 'destroy removes matchMedia change listener');
	assert.equal(panel.wireRaf, 0);
	assert.equal(panel.flowRaf, 0);
	assert.equal(rafQueue.size, 0);

	const prevCountText = panel.countEl.textContent;
	const nextModel = samplePanelModel(C.topologyModel, { extraWan: false, tunnel: false, uptime: 9999 });
	nextModel.totalDevices = 99;

	assert.doesNotThrow(() => {
		panel.render(nextModel);
		panel.scheduleWires();
		panel.drawWires();
		panel.paintWireState();
	});
	assert.equal(rafQueue.size, 0, 'post-destroy calls never schedule rAF');
	assert.equal(panel.wireRaf, 0);
	assert.equal(panel.flowRaf, 0, 'post-destroy calls never restart canvas flow loop');
	assert.equal(panel.countEl.textContent, prevCountText, 'post-destroy render does not mutate DOM');
});

test('TopologyPanel validates custom brand logo src and syncs logo in-place without rebuilding skeleton', () => {
	const env = createEnv({ customLogoSrc: '' });
	const { C, document } = env;
	const panel = new C.TopologyPanel();
	document.body.appendChild(panel.el);

	const m = samplePanelModel(C.topologyModel, { extraWan: false, tunnel: false });
	panel.render(m);

	const snapRouter = panel.nodes.router;
	const snapLogo = panel.nodes.routerIco;

	// Empty src falls back to C.logo()
	assert.equal(snapLogo.classList.contains('custom'), false);
	assert.equal(snapLogo.children.length, 0);
	assert.ok(snapLogo.innerHTML.includes('<svg'), 'empty custom logo src falls back to C.logo()');

	// Unsafe schemes fall back to C.logo() without rebuilding skeleton
	for (const badSrc of [
		'   ',
		'javascript:alert(1)',
		'JaVaScRiPt:alert(1)',
		'java\tscript:alert(1)',
		'vbscript:msgbox(1)',
		'data:text/html,<script>alert(1)</script>',
		'data:application/javascript,alert(1)'
	]) {
		env.setCustomLogo(badSrc);
		panel.render(m);
		assert.strictEqual(panel.nodes.router, snapRouter, 'logo sync does not rebuild skeleton');
		assert.equal(snapLogo.classList.contains('custom'), false, `rejects unsafe custom logo: ${badSrc}`);
		assert.equal(snapLogo.children.length, 0);
		assert.ok(snapLogo.innerHTML.includes('<svg'));
	}

	// Safe custom URLs & safe data:image/* URIs switch in-place without skeleton rebuild
	for (const goodSrc of [
		'/luci-static/carbon/custom-logo.png',
		'/luci-static/carbon/custom-logo-2.webp?v=2',
		'data:image/png;base64,iVBORw0KGgo=',
		'data:image/svg+xml;utf8,<svg xmlns="http://www.w3.org/2000/svg"/>'
	]) {
		env.setCustomLogo(goodSrc);
		panel.render(m);
		assert.strictEqual(panel.nodes.router, snapRouter, 'updating custom logo preserves skeleton');
		assert.equal(snapLogo.classList.contains('custom'), true, `accepts safe custom logo: ${goodSrc}`);
		assert.equal(snapLogo.children.length, 1);
		assert.equal(snapLogo.children[0].tagName, 'IMG');
		assert.equal(snapLogo.children[0].getAttribute('src'), goodSrc);
	}

	// Removing custom logo reverts cleanly in-place to C.logo()
	env.setCustomLogo(null);
	panel.render(m);
	assert.strictEqual(panel.nodes.router, snapRouter);
	assert.equal(snapLogo.classList.contains('custom'), false);
	assert.equal(snapLogo.children.length, 0);
	assert.ok(snapLogo.innerHTML.includes('<svg'));
	panel.destroy();
});

test('TopologyPanel treats XSS-like strings in hostname, ssid, iface and port as literal textContent', () => {
	const env = createEnv();
	const { C, document } = env;
	const xss = '<img src=x onerror=alert(1)>';
	const panel = new C.TopologyPanel();
	document.body.appendChild(panel.el);

	const m = samplePanelModel(C.topologyModel, {
		hostname: xss,
		extraWan: false,
		tunnel: false,
		devs: {
			wan: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' },
			'br-lan': { type: 'bridge', up: true, 'bridge-members': [xss, 'phy0-ap0'] },
			[xss]: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' }
		},
		ifs: [
			{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }], route: [] },
			{ interface: xss, up: true, proto: 'dhcp', device: 'wan', l3_device: 'wan', 'ipv4-address': [{ address: '203.0.113.1', mask: 24 }], route: [{ target: '0.0.0.0', mask: 0 }] },
			{ interface: 'wan2-' + xss, up: true, proto: 'dhcp', device: 'eth2', l3_device: 'eth2', metric: 20, 'ipv4-address': [{ address: '198.51.100.2', mask: 24 }], route: [{ target: '0.0.0.0', mask: 0 }] }
		],
		wireless: {
			radio0: {
				up: true,
				config: { band: '2g', channel: '6', htmode: 'HT40' },
				interfaces: [{ ifname: 'phy0-ap0', config: { mode: 'ap', ssid: xss, encryption: 'psk2' } }]
			}
		},
		stations: [{ ifname: 'phy0-ap0', mac: 'aa:bb:cc:00:00:01' }],
		devices: [
			{ macaddr: 'aa:bb:cc:00:00:11', hostname: 'Box', ipaddr: '192.168.1.20', wifi: null, gateway: false, port: xss }
		],
		fdb: [{ mac: 'aa:bb:cc:00:00:11', port: xss, bridge: 'br-lan', seen: 1 }]
	});

	panel.render(m);
	assert.equal(panel.nodes.rtTitle.textContent, xss);
	assert.equal(panel.nodes.gwKicker.textContent, xss.toUpperCase());
	assert.equal(panel.nodes.extra[0].kicker.textContent, ('wan2-' + xss).toUpperCase());
	assert.equal(panel.nodes.radios[0].ssids[0].name.textContent, xss);
	assert.equal(panel.nodes.wiredPorts[0].name.textContent, xss);
	assert.equal(findAll(panel.el, (el) => el.tagName === 'IMG').length, 0, 'no <img> element injected by XSS payloads');
	assert.equal(panel.nodes.rtTitle.innerHTML, '');
	assert.equal(panel.nodes.radios[0].ssids[0].name.innerHTML, '');
	assert.equal(panel.nodes.wiredPorts[0].name.innerHTML, '');
	panel.destroy();
});

test('TopologyPanel draws smooth Canvas 2D optical comets and preserves continuous phase across ResizeObserver geometry changes', () => {
	const env = createEnv({ hasResizeObserver: true });
	const { C, document, resizeObservers, canvasOps } = env;
	const panel = new C.TopologyPanel();
	document.body.appendChild(panel.el);

	const m = samplePanelModel(C.topologyModel, {
		extraWan: false,
		tunnel: false,
		devRates: new Map([
			['wan', { rx: 3000000, tx: 1000000 }],
			['phy1-ap0', { rx: 100000, tx: 1500000 }],
			['lan1', { rx: 50000, tx: 800000 }]
		])
	});
	panel.render(m);

	panel.stage._rect = { left: 0, top: 0, width: 800, height: 300 };
	panel.nodes.gw._rect = { left: 0, top: 20, width: 180, height: 80 };
	panel.nodes.router._rect = { left: 300, top: 40, width: 200, height: 90 };
	panel.nodes.radios[0].el._rect = { left: 580, top: 10, width: 200, height: 60 };
	panel.nodes.radios[1].el._rect = { left: 580, top: 90, width: 200, height: 80 };
	panel.nodes.radios[2].el._rect = { left: 580, top: 180, width: 200, height: 50 };
	panel.nodes.wired._rect = { left: 580, top: 240, width: 200, height: 60 };
	env.flushRaf(); // layout wires
	assert.ok(panel.pinLayer.children.length >= 4, 'terminal anchor pins rendered at wire endpoints');
	assert.ok(panel.flowRaf > 0, 'canvas loop scheduled for active bidirectional wires');
	assert.equal(panel.wireMap.gw.dirs.down.active, true);
	assert.equal(panel.wireMap.gw.dirs.up.active, true);

	// Step several canvas frames to verify continuous smooth stroke + sprite draws without SVG animations
	canvasOps.length = 0;
	for (let i = 0; i < 4; i++) env.flushRaf(16);
	assert.ok(canvasOps.some((o) => o.op === 'stroke'), 'canvas renders multi-taper optical comet strokes');
	assert.ok(canvasOps.some((o) => o.op === 'drawImage'), 'canvas stamps cached radial bloom photon sprites');

	const oldPath = panel.wireMap.gw.d;
	const oldPos = panel.wireMap.gw.dirs.down.pos;

	// Change layout geometry and trigger ResizeObserver -> updates arc & canvas size while preserving phase
	panel.stage._rect = { left: 0, top: 0, width: 1000, height: 340 };
	panel.nodes.router._rect = { left: 420, top: 80, width: 200, height: 90 };
	panel.nodes.radios[1].el._rect = { left: 740, top: 110, width: 220, height: 80 };
	panel.nodes.wired._rect = { left: 740, top: 250, width: 220, height: 60 };
	resizeObservers[0].trigger();
	env.flushRaf(16);

	assert.equal(panel.svg.getAttribute('viewBox'), '0 0 1000 340');
	assert.equal(panel.canvas.width, 1000);
	assert.equal(panel.canvas.height, 340);
	assert.notEqual(panel.wireMap.gw.d, oldPath, 'geometry change updates SVG wire path d');
	assert.ok(panel.wireMap.gw.dirs.down.pos >= 0 && panel.wireMap.gw.dirs.down.pos < panel.wireMap.gw.spec.period);
	assert.ok(Math.abs(panel.wireMap.gw.dirs.down.pos - oldPos) < 40, 'geometry resize preserves smooth continuous phase');
	panel.destroy();
});

test('topologyWires.flowRate & flowOpacity scale monotonically with speed and TopologyPanel isolates download vs upload flows', () => {
	const env = createEnv({ hasResizeObserver: true });
	const { C, document } = env;
	const W = C.topologyWires;

	for (const idle of [0, -100, 500, 1023, NaN, Infinity, null, undefined]) {
		assert.equal(W.flowRate(idle), 0, `flowRate(${String(idle)}) is 0 below 1 KB/s`);
		assert.equal(W.flowOpacity(idle), 0, `flowOpacity(${String(idle)}) is 0 below 1 KB/s`);
	}
	const samples = [1024, 10240, 102400, 1048576, 10485760, 104857600, 320000000];
	const rates = samples.map((bps) => W.flowRate(bps));
	for (let i = 1; i < rates.length; i++) {
		assert.ok(rates[i] > rates[i - 1], `flowRate strictly increases: ${samples[i - 1]} (${rates[i - 1]}) < ${samples[i]} (${rates[i]})`);
	}
	assert.equal(W.flowRate(1e9), W.flowRate(5e8), 'extreme speed saturates cleanly at upper cap');
	assert.ok(W.flowOpacity(1024) >= 0.6 && W.flowOpacity(1024) < W.flowOpacity(1048576));
	assert.equal(W.flowOpacity(20e6), 1);

	const panel = new C.TopologyPanel();
	document.body.appendChild(panel.el);
	const setRects = () => {
		panel.stage._rect = { left: 0, top: 0, width: 800, height: 300 };
		panel.nodes.gw._rect = { left: 0, top: 20, width: 180, height: 80 };
		panel.nodes.router._rect = { left: 300, top: 40, width: 200, height: 90 };
		panel.nodes.radios[0].el._rect = { left: 580, top: 10, width: 200, height: 60 };
		panel.nodes.radios[1].el._rect = { left: 580, top: 90, width: 200, height: 80 };
		panel.nodes.radios[2].el._rect = { left: 580, top: 180, width: 200, height: 50 };
		panel.nodes.wired._rect = { left: 580, top: 240, width: 200, height: 60 };
	};

	// Download-only on wan, upload-only on lan1
	panel.render(samplePanelModel(C.topologyModel, {
		extraWan: false,
		tunnel: false,
		devRates: new Map([
			['wan', { rx: 5000000, tx: 0 }],    // download only
			['lan1', { rx: 2000000, tx: 0 }]    // LAN rx = client upload only
		])
	}));
	setRects();
	env.flushRaf();

	assert.equal(panel.wireMap.gw.dirs.down.active, true, 'download-only WAN activates only download flow');
	assert.equal(panel.wireMap.gw.dirs.up.active, false, 'download-only WAN keeps upload flow inactive');
	assert.equal(panel.wireMap.gw.dirs.down.targetRate, W.flowRate(5000000));
	assert.equal(panel.wireMap.gw.dirs.up.targetRate, 0);

	assert.equal(panel.wireMap.w.dirs.down.active, false, 'upload-only wired keeps download flow inactive');
	assert.equal(panel.wireMap.w.dirs.up.active, true, 'upload-only wired activates only upload flow');
	assert.equal(panel.wireMap.w.dirs.up.targetRate, W.flowRate(2000000));

	// Enabling upload on WAN & idling wired preserves running download position and fades idle wire cleanly
	const prevDownPos = panel.wireMap.gw.dirs.down.pos;
	panel.render(samplePanelModel(C.topologyModel, {
		extraWan: false,
		tunnel: false,
		devRates: new Map([
			['wan', { rx: 25000000, tx: 500000 }],
			['lan1', { rx: 0, tx: 0 }]
		])
	}));
	assert.equal(panel.wireMap.gw.dirs.down.pos, prevDownPos, 'enabling upload preserves download phase without jump');
	assert.equal(panel.wireMap.gw.dirs.down.targetRate, W.flowRate(25000000));
	assert.equal(panel.wireMap.gw.dirs.up.active, true);
	assert.equal(panel.wireMap.gw.dirs.up.targetRate, W.flowRate(500000));
	assert.equal(panel.wireMap.w.dirs.up.active, false);
	assert.equal(panel.wireMap.w.dirs.up.targetOp, 0);

	// All wires idle -> after fade-out frames, canvas loop stops cleanly (0% idle CPU)
	panel.render(samplePanelModel(C.topologyModel, { extraWan: false, tunnel: false, devRates: new Map() }));
	for (let i = 0; i < 30; i++) env.flushRaf(40);
	assert.equal(panel.flowRaf, 0, 'all-idle topology stops canvas rAF loop after fade-out');
	panel.destroy();
});

test('TopologyPanel recovers from render(null), handles empty uplinks, clears tunnel title, sets warn a11y, and structKey tracks overflowPorts/activePorts/networks', () => {
	const env = createEnv({ hasResizeObserver: true });
	const { C, document, rafQueue } = env;
	const panel = new C.TopologyPanel();
	document.body.appendChild(panel.el);

	// 1. render(model) with pending rAF -> render(null) cancels pending rAF -> render(model) recovers cleanly
	const mWithTunnel = samplePanelModel(C.topologyModel);
	panel.render(mWithTunnel);
	assert.equal(rafQueue.size, 1);
	assert.ok(panel.nodes.tunnelBadge.title.length > 0, 'tunnel badge has tooltip when tunnel is active');

	// Verify open-network warn icon accessibility attributes
	const openWarn = panel.nodes.radios[0].ssids[0].warn;
	assert.equal(openWarn.getAttribute('role'), 'img');
	assert.equal(openWarn.getAttribute('aria-label'), 'Open network');
	assert.equal(openWarn.title, 'Open network');

	// Clearing tunnel in-place clears tunnelBadge.title
	const mNoTunnel = samplePanelModel(C.topologyModel, { tunnel: false });
	panel.render(mNoTunnel);
	assert.equal(panel.nodes.tunnelBadge.classList.contains('hidden'), true);
	assert.equal(panel.nodes.tunnelBadge.title, '', 'tunnelBadge.title cleared when tunnel disappears');

	panel.render(null);
	assert.equal(rafQueue.size, 0, 'render(null) cancels pending rAF');
	assert.equal(panel.wireRaf, 0);
	assert.equal(panel.nodes, null);

	// Recover with valid model
	panel.render(mWithTunnel);
	assert.ok(panel.nodes && panel.nodes.gw, 'render(model) after render(null) rebuilds skeleton cleanly');
	assert.equal(panel.countEl.textContent, '5');
	assert.equal(rafQueue.size, 1);

	// 2. Empty uplinks: [] -> "No default route"
	const emptyModel = C.topologyModel.build({ board: { hostname: 'Isolated' }, info: { uptime: 60 }, ifs: [], devs: {} });
	panel.render(emptyModel);
	assert.equal(panel.nodes.gwTitle.textContent, 'No default route');
	assert.equal(panel.nodes.gw.classList.contains('is-off'), true);
	assert.equal(panel.nodes.linkMeta.textContent, '—');
	assert.equal(panel.nodes.tunnelBadge.title, '');

	// 3. structKey sensitivity to overflowPorts, activePorts, and networks
	const basePorts = plain(mNoTunnel);
	const withOverflow1 = plain(mNoTunnel);
	withOverflow1.wired.overflowPorts = 1;
	const withOverflow2 = plain(mNoTunnel);
	withOverflow2.wired.overflowPorts = 2;
	assert.notEqual(C.TopologyPanel.structKey(basePorts), C.TopologyPanel.structKey(withOverflow1), 'overflowPorts 0 -> 1 changes structKey');
	assert.notEqual(C.TopologyPanel.structKey(withOverflow1), C.TopologyPanel.structKey(withOverflow2), 'overflowPorts 1 -> 2 changes structKey');

	const agg1 = plain(samplePanelModel(C.topologyModel, { wireless: null, crowded: true, extraWan: false, tunnel: false }));
	const agg2 = plain(agg1);
	agg2.wired.activePorts = agg2.wired.activePorts.slice(0, 1);
	assert.notEqual(C.TopologyPanel.structKey(agg1), C.TopologyPanel.structKey(agg2), 'activePorts change in aggregate mode changes structKey');

	const net2 = plain(agg1);
	net2.networks = net2.networks.concat([{ name: 'guest', proto: 'static', dev: 'br-guest', ip: '192.168.2.1/24', rate: null }]);
	assert.notEqual(C.TopologyPanel.structKey(agg1), C.TopologyPanel.structKey(net2), 'networks change changes structKey');

	panel.destroy();
});

test('TopologyPanel displays upstream gateway IP in AP/side-router mode and excludes resolved uplink port from wired branch', () => {
	const env = createEnv();
	const { C, document } = env;
	const panel = new C.TopologyPanel();
	document.body.appendChild(panel.el);

	const devs = {
		'br-lan': { type: 'bridge', devtype: 'bridge', up: true, carrier: true, speed: '10000F', 'bridge-members': ['dheth0', 'eth0'], macaddr: '8c:8a:47:e1:ec:e8' },
		dheth0: { devtype: 'ethernet', up: true, carrier: true, speed: '10000F', 'link-supported': [] },
		eth0: { devtype: 'ethernet', up: true, carrier: true, 'link-supported': [], macaddr: '8c:8a:47:e1:ec:e8' }
	};
	const ifs = [
		{ interface: 'lan', up: true, proto: 'dhcp', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '10.254.33.20', mask: 22 }], 'dns-server': ['10.0.0.68'], route: [{ target: '0.0.0.0', mask: 0, nexthop: '10.254.35.254' }] }
	];
	const fdb = [
		{ mac: '1c:20:db:e4:fb:5b', port: 'eth0', bridge: 'br-lan', seen: 1 },
		{ mac: '00:11:22:33:44:55', port: 'eth0', bridge: 'br-lan', seen: 2 }
	];
	const fdbPorts = C.topologyModel.resolveFdbPorts({ fdb, devs, ifs, gwMac: '1c:20:db:e4:fb:5b' });
	assert.deepEqual(plain(fdbPorts), [], 'upstream eth0 hosts are excluded when gateway MAC resolves on eth0');

	const devices = [
		{ macaddr: '1c:20:db:e4:fb:5b', hostname: '', ipaddr: '10.254.35.254', wifi: null, gateway: true, port: null },
		{ macaddr: '00:11:22:33:44:55', hostname: 'Peer-PC', ipaddr: '10.254.32.10', wifi: null, gateway: false, port: null }
	];
	const m = C.topologyModel.build({
		board: { hostname: 'iStoreOS', model: 'QEMU Standard PC' },
		info: { uptime: 360000 },
		ifs, devs, devices, fdb, crowded: false,
		gwMac: '1c:20:db:e4:fb:5b',
		routes: [{ family: 4, dev: 'br-lan', metric: 0 }]
	});
	assert.equal(m.mode, 'ap');
	assert.equal(m.uplinks[0].dev, 'eth0');
	assert.equal(m.uplinks[0].port, 'eth0');
	assert.equal(m.wired.mode, 'aggregate');
	assert.equal(m.wired.ports.length, 0);
	assert.equal(m.wired.activePorts.length, 0, 'virtual veth dheth0 without link-supported is excluded');

	panel.render(m);
	assert.equal(panel.nodes.gwKicker.textContent, 'Upstream gateway');
	assert.equal(panel.nodes.gwTitle.textContent, '10.254.35.254', 'AP mode shows upstream gateway IP instead of duplicating router IP');
	assert.equal(panel.nodes.rtIp.textContent, '10.254.33.20');
	assert.equal(panel.nodes.linkMeta.textContent, 'eth0');
	assert.equal(panel.nodes.wiredPorts.length, 0);
	panel.destroy();
});

test('no default route suppresses uplink rate, displays No default route, and keeps main wire static', () => {
	const env = createEnv({ hasResizeObserver: true });
	const { C, document, animations } = env;
	const M = C.topologyModel;
	const panel = new C.TopologyPanel();
	document.body.appendChild(panel.el);

	// LAN-only router with empty route: [] and active traffic on br-lan
	const devs = {
		'br-lan': { type: 'bridge', up: true, carrier: true, speed: '1000F', 'bridge-members': ['lan1'] },
		lan1: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' }
	};
	const ifs = [
		{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }], route: [] }
	];
	const devRates = new Map([
		['br-lan', { rx: 500000, tx: 250000 }],
		['lan1', { rx: 100000, tx: 400000 }]
	]);

	const model = M.build({ board: { hostname: 'LanOnly' }, info: { uptime: 120 }, ifs, devs, devRates });
	assert.equal(model.router.online, false);
	assert.equal(model.uplinks[0].defaultRoute, false);
	assert.equal(model.uplinks[0].rate, null, 'fallback uplink without default route must not inherit br-lan rate');

	panel.render(model);
	assert.equal(panel.nodes.gw.classList.contains('is-off'), true);
	assert.equal(panel.nodes.gwKicker.textContent, 'Internet');
	assert.equal(panel.nodes.gwTitle.textContent, 'No default route', 'LAN IP must not be shown as Internet address');
	assert.equal(panel.nodes.gwSub.textContent, '—');
	assert.equal(panel.nodes.dnVal.textContent, '↓ —');
	assert.equal(panel.nodes.upVal.textContent, '↑ —');
	assert.equal(panel.nodes.linkMeta.textContent, '—');
	assert.equal(panel.nodes.rtIp.textContent, '192.168.1.1');
	assert.equal(panel.wireList()[0].bps, 0, 'main wire bps stays 0 without default route');

	// Verify drawWires keeps main wire static even if a synthetic model has defaultRoute: false + rate
	const synthetic = plain(model);
	synthetic.uplinks[0].rate = { down: 500000, up: 250000 };
	panel.render(synthetic);
	panel.stage._rect = { left: 0, top: 0, width: 800, height: 240 };
	panel.nodes.gw._rect = { left: 0, top: 40, width: 180, height: 80 };
	panel.nodes.router._rect = { left: 300, top: 40, width: 200, height: 80 };
	panel.nodes.wired._rect = { left: 580, top: 40, width: 200, height: 80 };
	env.flushRaf();

	assert.equal(panel.nodes.dnVal.textContent, '↓ —', 'renderer guards link rate by up && defaultRoute');
	assert.equal(panel.nodes.upVal.textContent, '↑ —');
	assert.equal(panel.wireMap.gw.dirs.down.active, false, 'main wire stays static when defaultRoute is false');
	assert.equal(panel.wireMap.gw.dirs.up.active, false);
	assert.ok(panel.flowRaf > 0 && panel.wireMap.w.dirs.down.active, 'downstream wired link still animates normally');
	panel.destroy();
});

test('topologyModel matches per-uplink gateway by default-route nexthop and device regardless of ARP order', () => {
	const C = loadAll();
	const M = C.topologyModel;

	const devs = {
		'br-wan': { type: 'bridge', up: true, 'bridge-members': ['wan1', 'wan2'] },
		wan1: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' },
		wan2: { devtype: 'dsa', up: true, carrier: true, speed: '2500F' },
		'br-wan2': { type: 'bridge', up: true, 'bridge-members': ['wan3', 'wan4'] },
		wan3: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' },
		wan4: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' },
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['lan1'] },
		lan1: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' }
	};
	const ifs = [
		{
			interface: 'wan', up: true, proto: 'dhcp', device: 'br-wan', l3_device: 'br-wan', metric: 10,
			'ipv4-address': [{ address: '203.0.113.20', mask: 24 }],
			route: [{ target: '0.0.0.0', mask: 0, nexthop: '192.168.100.1', metric: 10 }]
		},
		{
			interface: 'wan2', up: true, proto: 'dhcp', device: 'br-wan2', l3_device: 'br-wan2', metric: 20,
			'ipv4-address': [{ address: '198.51.100.20', mask: 24 }],
			route: [{ target: '0.0.0.0', mask: 0, nexthop: '192.168.100.1', metric: 20 }]
		},
		{
			interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan',
			'ipv4-address': [{ address: '192.168.1.1', mask: 24 }], route: []
		}
	];
	// Backup WAN gateway appears FIRST and shares the same modem IP 192.168.100.1 on a different bridge device
	const gateways = [
		{ ip: '192.168.100.1', dev: 'br-wan2', mac: 'bb:bb:bb:bb:bb:02' },
		{ ip: '192.168.100.1', dev: 'br-wan', mac: 'aa:aa:aa:aa:aa:01' }
	];
	const fdb = [
		{ mac: 'aa:aa:aa:aa:aa:01', port: 'wan2', bridge: 'br-wan', seen: 1 },
		{ mac: 'cc:cc:cc:cc:cc:03', port: 'wan2', bridge: 'br-wan', seen: 2 },
		{ mac: 'bb:bb:bb:bb:bb:02', port: 'wan4', bridge: 'br-wan2', seen: 1 },
		{ mac: 'ee:ee:ee:ee:ee:05', port: 'wan4', bridge: 'br-wan2', seen: 2 },
		{ mac: 'dd:dd:dd:dd:dd:04', port: 'lan1', bridge: 'br-lan', seen: 2 }
	];

	const fdbPorts = plain(M.resolveFdbPorts({ fdb, devs, ifs, gateways }));
	assert.deepEqual(fdbPorts, [{ mac: 'dd:dd:dd:dd:dd:04', port: 'lan1' }], 'both gateways and upstream hosts on primary and backup WAN bridges are excluded');

	const model = plain(M.build({
		board: { hostname: 'DualBridgedWan' },
		info: { uptime: 600 },
		ifs, devs, fdb, crowded: false, gateways,
		devices: [{ macaddr: 'dd:dd:dd:dd:dd:04', hostname: 'Desktop', ipaddr: '192.168.1.10', wifi: null, gateway: false, port: 'lan1' }]
	}));
	assert.equal(model.uplinks[0].port, 'wan2', 'primary WAN matches its own (dev, nexthop) gateway despite backup appearing first');
	assert.equal(model.uplinks[0].speed.mbps, 2500);
	assert.equal(model.uplinks[1].port, 'wan4', 'secondary bridged WAN also resolves its own physical port');
	assert.deepEqual(model.wired.ports.map((p) => p.port), ['lan1']);
});

test('wired totalCount ignores devices without a bridge port', () => {
	const C = loadAll();
	const M = C.topologyModel;

	const devs = {
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['lan1', 'lan2', 'phy0-ap0'], macaddr: '02:00:00:00:00:10' },
		lan2: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' }
	};
	const ifs = [
		{ interface: 'loopback', up: true, proto: 'static', device: 'lo', l3_device: 'lo', route: [] },
		{
			interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan',
			'ipv4-address': [{ address: '192.168.1.1', mask: 24 }], route: []
		}
	];
	const fdb = [{ mac: 'aa:bb:cc:dd:ee:20', port: 'lan2', bridge: 'br-lan', seen: 2 }];
	const devices = [
		{ macaddr: 'aa:bb:cc:dd:ee:20', hostname: 'Desktop', ipaddr: '192.168.1.20', wifi: null, gateway: false, port: 'lan2' },
		// DHCP lease of a device that left the network: no Wi-Fi association, no bridge port
		{ macaddr: 'aa:bb:cc:dd:ee:21', hostname: '', ipaddr: '192.168.1.21', wifi: null, gateway: false, port: null, lease: true }
	];

	const model = plain(M.build({
		board: { hostname: 'Router' },
		info: { uptime: 600 },
		ifs, devs, devices, fdb, crowded: false
	}));

	assert.equal(model.wired.totalCount, 1, 'a lease without a bridge port is not a wired client');
	assert.deepEqual(model.wired.macs, ['aa:bb:cc:dd:ee:20']);
	assert.deepEqual(model.wired.ports.map((p) => p.port), ['lan2']);
	assert.equal(model.totalDevices, 1, 'the topology badge counts attached clients only');
});

test('wired client counting respects FDB recency, swconfig, malformed MACs, and non-bridged routed LANs', () => {
	const C = loadAll();
	const M = C.topologyModel;

	// 1. Bridged DSA LAN: roamed client with stale wired FDB, malformed FDB MAC, and wireless d.port are excluded
	const dsaDevs = {
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['lan1', 'lan2', 'phy1-ap0'], macaddr: '02:00:00:00:00:10' },
		lan1: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' },
		lan2: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' }
	};
	const dsaIfs = [
		{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }], route: [] }
	];
	const dsaFdb = [
		{ mac: 'aa:bb:cc:dd:ee:01', port: 'lan1', bridge: 'br-lan', seen: 120 }, // stale wired entry
		{ mac: 'aa:bb:cc:dd:ee:01', port: 'phy1-ap0', bridge: 'br-lan', seen: 2 }, // fresher wireless entry -> wins
		{ mac: 'aa:bb:cc:dd:ee:02', port: 'lan2', bridge: 'br-lan', seen: 5 },
		{ mac: 'aa:bb:cc:dd:ee:03', port: 'lan1', bridge: 'br-lan', seen: 4 },
		{ mac: '00:00:00:00:00:00', port: 'lan1', bridge: 'br-lan', seen: 1 } // invalid MAC must not poison Set
	];
	const dsaDevices = [
		{ macaddr: 'aa:bb:cc:dd:ee:01', hostname: 'Roamed', ipaddr: '192.168.1.11', wifi: null, gateway: false, port: null },
		{ macaddr: 'aa:bb:cc:dd:ee:02', hostname: 'Desktop', ipaddr: '192.168.1.12', wifi: null, gateway: false, port: null },
		{ macaddr: 'aa:bb:cc:dd:ee:03', hostname: 'BadPort', ipaddr: '192.168.1.13', wifi: null, gateway: false, port: 'phy1-ap0' },
		{ macaddr: 'invalid-mac', hostname: 'Malformed', ipaddr: '192.168.1.14', wifi: null, gateway: false, port: null }
	];
	const dsaModel = plain(M.build({
		board: { hostname: 'DSA' }, info: { uptime: 100 },
		ifs: dsaIfs, devs: dsaDevs, devices: dsaDevices, fdb: dsaFdb, crowded: false
	}));
	assert.equal(dsaModel.wired.totalCount, 1, 'roamed, wireless-port, and invalid-MAC entries are excluded');
	assert.deepEqual(dsaModel.wired.macs, ['aa:bb:cc:dd:ee:02']);
	assert.deepEqual(dsaModel.wired.ports.map((p) => p.port), ['lan2']);
	assert.equal(dsaModel.totalDevices, 1);

	// 2. swconfig shared switch port: attached host is counted and exposed in wired.macs while lease-only host is dropped
	const swDevs = {
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['eth0.1'] },
		'eth0.1': { devtype: 'vlan', up: true, carrier: true }
	};
	const switches = { 'eth0.1': { name: 'switch0', vlan: 1, ports: [{ num: 1 }, { num: 2 }] } };
	const swModel = plain(M.build({
		board: { hostname: 'Swconfig' }, info: { uptime: 100 },
		ifs: dsaIfs, devs: swDevs, switches, crowded: false,
		fdb: [{ mac: 'aa:bb:cc:dd:ee:10', port: 'eth0.1', bridge: 'br-lan', seen: 3 }],
		devices: [
			{ macaddr: 'aa:bb:cc:dd:ee:10', hostname: 'WiredBox', ipaddr: '192.168.1.10', wifi: null, gateway: false, port: null },
			{ macaddr: 'aa:bb:cc:dd:ee:11', hostname: 'DepartedPhone', ipaddr: '192.168.1.11', wifi: null, gateway: false, port: null, lease: true }
		]
	}));
	assert.equal(swModel.wired.mode, 'aggregate');
	assert.equal(swModel.wired.totalCount, 1);
	assert.deepEqual(swModel.wired.macs, ['aa:bb:cc:dd:ee:10']);
	assert.equal(swModel.totalDevices, 1);

	// 3. Non-bridged (routed) LAN: empty AF_BRIDGE FDB must not wipe out active wired clients
	const routedDevs = {
		eth0: { devtype: 'ethernet', up: true, carrier: true, speed: '1000F', 'link-supported': ['1000baseT/Full'] },
		eth1: { devtype: 'ethernet', up: true, carrier: true, speed: '1000F', 'link-supported': ['1000baseT/Full'] }
	};
	const routedIfs = [
		{ interface: 'wan', up: true, proto: 'dhcp', device: 'eth0', l3_device: 'eth0', route: [{ target: '0.0.0.0', mask: 0, nexthop: '203.0.113.1' }] },
		{ interface: 'lan', up: true, proto: 'static', device: 'eth1', l3_device: 'eth1', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }], route: [] }
	];
	const routedDevices = [
		{ macaddr: 'aa:bb:cc:dd:ee:30', hostname: 'Workstation', ipaddr: '192.168.1.30', wifi: null, gateway: false, port: null, active: true },
		{ macaddr: 'aa:bb:cc:dd:ee:31', hostname: 'NAS', ipaddr: '192.168.1.31', wifi: null, gateway: false, port: null, active: true }
	];
	const routedModel = plain(M.build({
		board: { hostname: 'x86Router' }, info: { uptime: 100 },
		ifs: routedIfs, devs: routedDevs, devices: routedDevices, fdb: [], crowded: false
	}));
	assert.equal(routedModel.wired.mode, 'aggregate');
	assert.equal(routedModel.wired.totalCount, 2, 'non-bridged LAN keeps wired clients even when AF_BRIDGE FDB is empty');
	assert.deepEqual(routedModel.wired.macs, ['aa:bb:cc:dd:ee:30', 'aa:bb:cc:dd:ee:31']);
	assert.equal(routedModel.totalDevices, 2);
});

test('topologyModel pairs policy-routed or defaultroute=0 PPPoE wan2 with wan2_6 instead of showing wan2_6 (#35)', () => {
	const env = createEnv();
	const { C, document } = env;
	const M = C.topologyModel;
	const panel = new C.TopologyPanel();
	document.body.appendChild(panel.el);

	const devs = {
		eth0: { devtype: 'ethernet', up: true, carrier: true, speed: '1000F', 'link-supported': ['1000baseT-F'] },
		eth1: { devtype: 'ethernet', up: true, carrier: true, speed: '1000F', 'link-supported': ['1000baseT-F'] },
		'pppoe-wan': { devtype: 'ppp', up: true, carrier: true },
		'pppoe-wan2': { devtype: 'ppp', up: true, carrier: true },
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['lan1'] },
		'br-wifi': { type: 'bridge', up: true, 'bridge-members': ['phy0-ap0'] },
		lan1: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' }
	};
	const baseIfs = [
		{ interface: 'loopback', up: true, proto: 'static', device: 'lo', l3_device: 'lo', route: [] },
		{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.6.1', mask: 24 }], route: [] },
		{ interface: 'wifi', up: true, proto: 'static', device: 'br-wifi', l3_device: 'br-wifi', 'ipv4-address': [{ address: '192.168.7.1', mask: 24 }], route: [] },
		{
			interface: 'wan', up: true, proto: 'pppoe', device: 'eth0', l3_device: 'pppoe-wan', metric: 20,
			'ipv4-address': [{ address: '123.21.0.10', mask: 32 }],
			route: [{ target: '0.0.0.0', mask: 0, nexthop: '203.210.144.239', metric: 20 }]
		},
		{
			interface: 'wan_6', up: true, proto: 'dhcpv6', device: 'pppoe-wan', l3_device: 'pppoe-wan',
			'ipv6-address': [{ address: '2001:db8:a::1', mask: 64 }],
			route: [{ target: '::', mask: 0, nexthop: 'fe80::1' }]
		}
	];
	const wan2_6 = {
		interface: 'wan2_6', up: true, proto: 'dhcpv6', device: 'pppoe-wan2', l3_device: 'pppoe-wan2',
		'ipv6-address': [{ address: '2001:db8:b::1', mask: 64 }],
		'dns-server': ['2001:4860:4860::8888'],
		route: [{ target: '::', mask: 0, nexthop: 'fe80::2' }]
	};
	const devRates = new Map([
		['eth0', { rx: 200000, tx: 50000 }],
		['eth1', { rx: 120000, tx: 30000 }]
	]);

	// 1. wan2 has ip4table=2 (metric 0) while wan2_6 has ::/0 in main table
	const pbrTableModel = plain(M.build({
		board: { hostname: 'OpenWrt' }, info: { uptime: 600 }, devs, devRates,
		routes: [{ family: 4, dev: 'pppoe-wan', metric: 20 }],
		ifs: baseIfs.concat([
			{
				interface: 'wan2', up: true, proto: 'pppoe', device: 'eth1', l3_device: 'pppoe-wan2',
				ip4table: 2, 'ipv4-address': [{ address: '123.20.10.20', mask: 32 }],
				route: [{ target: '0.0.0.0', mask: 0, nexthop: '203.210.144.239', table: 2 }]
			},
			wan2_6
		])
	}));
	assert.equal(pbrTableModel.uplinks.length, 2);
	assert.equal(pbrTableModel.uplinks[0].iface, 'wan', 'main-table wan stays primary despite policy wan2 having lower metric');
	assert.equal(pbrTableModel.uplinks[1].iface, 'wan2', 'wan2 is promoted over dynamic wan2_6');
	assert.deepEqual(pbrTableModel.uplinks[1].ifaces, ['wan2', 'wan2_6']);
	assert.equal(pbrTableModel.uplinks[1].proto, 'pppoe');
	assert.equal(pbrTableModel.uplinks[1].dev, 'eth1');
	assert.equal(pbrTableModel.uplinks[1].l3dev, 'pppoe-wan2');
	assert.deepEqual(pbrTableModel.uplinks[1].ipv4, ['123.20.10.20/32']);
	assert.deepEqual(pbrTableModel.uplinks[1].ipv6, ['2001:db8:b::1/64']);
	assert.deepEqual(pbrTableModel.uplinks[1].dns, ['2001:4860:4860::8888']);
	assert.equal(pbrTableModel.uplinks[1].gateway, '203.210.144.239');
	assert.equal(pbrTableModel.uplinks[1].defaultRoute, true);
	assert.deepEqual(pbrTableModel.uplinks[1].rate, { down: 120000, up: 30000 });
	assert.deepEqual(pbrTableModel.networks.map((n) => n.name), ['lan', 'wifi'], 'neither wan2 nor wan2_6 leaks into networks');

	panel.render(pbrTableModel);
	assert.equal(panel.nodes.extra.length, 1);
	assert.equal(panel.nodes.extra[0].kicker.textContent, 'WAN2');
	assert.equal(panel.nodes.extra[0].title.textContent, '123.20.10.20');
	assert.equal(panel.nodes.extra[0].el.classList.contains('is-off'), false);

	// 2. wan2 has defaultroute=0 (route: []) while wan2_6 has ::/0 in main table
	const noDefRouteModel = plain(M.build({
		board: { hostname: 'OpenWrt' }, info: { uptime: 600 }, devs, devRates,
		routes: [{ family: 4, dev: 'pppoe-wan', metric: 20 }],
		ifs: baseIfs.concat([
			{
				interface: 'wan2', up: true, proto: 'pppoe', device: 'eth1', l3_device: 'pppoe-wan2',
				'ipv4-address': [{ address: '123.20.10.20', mask: 32 }],
				route: []
			},
			wan2_6
		])
	}));
	assert.equal(noDefRouteModel.uplinks.length, 2);
	assert.equal(noDefRouteModel.uplinks[1].iface, 'wan2', 'defaultroute=0 wan2 is still promoted over wan2_6');
	assert.deepEqual(noDefRouteModel.uplinks[1].ifaces, ['wan2', 'wan2_6']);
	assert.deepEqual(noDefRouteModel.uplinks[1].ipv4, ['123.20.10.20/32']);
	assert.deepEqual(noDefRouteModel.uplinks[1].ipv6, ['2001:db8:b::1/64']);
	assert.equal(noDefRouteModel.uplinks[1].gateway, 'fe80::2');
	assert.equal(noDefRouteModel.uplinks[1].defaultRoute, true);
	assert.deepEqual(noDefRouteModel.uplinks[1].rate, { down: 120000, up: 30000 });

	panel.render(noDefRouteModel);
	assert.equal(panel.nodes.extra[0].kicker.textContent, 'WAN2');
	assert.equal(panel.nodes.extra[0].title.textContent, '123.20.10.20');
	assert.equal(panel.nodes.extra[0].el.classList.contains('is-off'), false);

	// 3. Policy-routed wan2 with IPv6 disabled (ip4table=2 only) and shared physical port eth0
	const sharedPortRates = new Map([
		['eth0', { rx: 300000, tx: 80000 }],
		['pppoe-wan', { rx: 200000, tx: 50000 }],
		['pppoe-wan2', { rx: 100000, tx: 30000 }]
	]);
	const v4OnlyPbrModel = plain(M.build({
		board: { hostname: 'OpenWrt' }, info: { uptime: 600 }, devs, devRates: sharedPortRates,
		routes: [{ family: 4, dev: 'pppoe-wan', metric: 20 }],
		ifs: baseIfs.concat([
			{
				interface: 'wan2', up: true, proto: 'pppoe', device: 'eth0', l3_device: 'pppoe-wan2',
				ip4table: 'wifi', 'ipv4-address': [{ address: '123.20.10.20', mask: 32 }],
				route: [{ target: '0.0.0.0', mask: 0, nexthop: '203.210.144.239' }]
			}
		])
	}));
	assert.equal(v4OnlyPbrModel.uplinks.length, 2);
	assert.equal(v4OnlyPbrModel.uplinks[0].iface, 'wan');
	assert.equal(v4OnlyPbrModel.uplinks[0].statsDev, 'pppoe-wan');
	assert.equal(v4OnlyPbrModel.uplinks[1].iface, 'wan2');
	assert.equal(v4OnlyPbrModel.uplinks[1].statsDev, 'pppoe-wan2', 'shared physical port isolates PPPoE stats per session');
	assert.equal(v4OnlyPbrModel.uplinks[1].defaultRoute, true);
	assert.deepEqual(v4OnlyPbrModel.uplinks[1].rate, { down: 100000, up: 30000 });
	assert.deepEqual(v4OnlyPbrModel.networks.map((n) => n.name), ['lan', 'wifi']);

	panel.destroy();
});

test('topologyModel policy routing and IPv6 sibling pairing do not promote split-tunnel VPNs, modem UI aliases, or IPTV PPPoE', () => {
	const C = loadAll();
	const M = C.topologyModel;

	// 1. Policy-routed WireGuard (ip4table=100) and unrouted IPTV PPPoE stay out of uplinks & ridingTunnel
	const pbrVpnDevs = {
		eth0: { devtype: 'ethernet', up: true, carrier: true, speed: '1000F' },
		'pppoe-wan': { devtype: 'ppp', up: true, carrier: true },
		'pppoe-IPTV': { devtype: 'ppp', up: true, carrier: true },
		wg_pbr: { devtype: 'wireguard', up: true },
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['lan1'] },
		lan1: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' }
	};
	const pbrVpnModel = plain(M.build({
		board: { hostname: 'Router' }, info: { uptime: 300 },
		devs: pbrVpnDevs,
		ifs: [
			{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }], route: [] },
			{ interface: 'wan', up: true, proto: 'pppoe', device: 'eth0', l3_device: 'pppoe-wan', metric: 20, 'ipv4-address': [{ address: '203.0.113.5', mask: 32 }], route: [{ target: '0.0.0.0', mask: 0, nexthop: '203.0.113.1', metric: 20 }] },
			{ interface: 'IPTV', up: true, proto: 'pppoe', device: 'eth0', l3_device: 'pppoe-IPTV', 'ipv4-address': [{ address: '10.20.30.40', mask: 32 }], route: [] },
			{ interface: 'wg_pbr', up: true, proto: 'wireguard', device: 'wg_pbr', l3_device: 'wg_pbr', ip4table: 100, route: [{ target: '0.0.0.0', mask: 0, table: 100 }] }
		]
	}));
	assert.deepEqual(pbrVpnModel.uplinks.map((u) => u.iface), ['wan'], 'neither policy-table VPN nor unrouted IPTV PPPoE becomes an uplink');
	assert.equal(pbrVpnModel.uplinks[0].tunnel, null, 'policy-table VPN does not masquerade as full-tunnel ridingTunnel');

	// 2. Optical modem management aliases (including wan-named static alias) on eth1 must not hijack an IPv6-only wan6 on eth1
	const v6OnlyDevs = {
		eth1: { devtype: 'ethernet', up: true, carrier: true, speed: '1000F' },
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['lan1'] },
		lan1: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' }
	};
	const v6OnlyModel = plain(M.build({
		board: { hostname: 'V6Only' }, info: { uptime: 300 },
		devs: v6OnlyDevs,
		ifs: [
			{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }], route: [] },
			{ interface: 'modem', up: true, proto: 'static', device: 'eth1', l3_device: 'eth1', 'ipv4-address': [{ address: '192.168.100.2', mask: 24 }], route: [] },
			{ interface: 'wan_modem', up: true, proto: 'static', device: 'eth1', l3_device: 'eth1', 'ipv4-address': [{ address: '192.168.100.3', mask: 24 }], route: [] },
			{ interface: 'wan6', up: true, proto: 'dhcpv6', device: 'eth1', l3_device: 'eth1', 'ipv6-address': [{ address: '2001:db8:1::10', mask: 64 }], route: [{ target: '::', mask: 0, nexthop: 'fe80::1' }] }
		]
	}));
	assert.equal(v6OnlyModel.uplinks.length, 1);
	assert.equal(v6OnlyModel.uplinks[0].iface, 'wan6', 'modem management static aliases do not hijack IPv6-only wan6');
	assert.deepEqual(v6OnlyModel.uplinks[0].ipv4, []);
});

test('topologyModel isolates PPPoE stats on macvlan/VLAN children and ancestor-shared physical WAN ports (#35)', () => {
	const env = createEnv();
	const { C, document } = env;
	const M = C.topologyModel;
	const panel = new C.TopologyPanel();
	document.body.appendChild(panel.el);

	// 1. Dual PPPoE: wan on physical DSA port 'wan', wan2 on macvlan (parent: 'wan', ip4table: 200)
	const devs = {
		eth0: { devtype: 'ethernet', up: true, carrier: true, speed: '2500F', 'hw-tc-offload': true },
		wan: { devtype: 'dsa', conduit: 'eth0', up: true, carrier: true, speed: '1000F', 'hw-tc-offload': true },
		macvlan: { type: 'macvlan', parent: 'wan', devtype: 'ethernet', up: true, carrier: true, speed: '1000F', 'hw-tc-offload': false },
		'pppoe-wan': { type: 'Network device', up: true, carrier: true },
		'pppoe-wan2': { type: 'Network device', up: true, carrier: true },
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['lan3'] },
		'br-wifi': { type: 'bridge', up: true, 'bridge-members': ['ra0', 'rax0'] },
		lan3: { devtype: 'dsa', conduit: 'eth0', up: true, carrier: true, speed: '1000F' }
	};
	const ifs = [
		{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.6.1', mask: 24 }], route: [] },
		{ interface: 'wifi', up: true, proto: 'static', device: 'br-wifi', l3_device: 'br-wifi', 'ipv4-address': [{ address: '192.168.7.1', mask: 24 }], route: [] },
		{ interface: 'wan', up: true, proto: 'pppoe', device: 'wan', l3_device: 'pppoe-wan', metric: 20, 'ipv4-address': [{ address: '198.51.100.10', mask: 32 }], route: [{ target: '0.0.0.0', mask: 0, nexthop: '203.0.113.1' }] },
		{ interface: 'wan_6', up: true, proto: 'dhcpv6', device: 'pppoe-wan', l3_device: 'pppoe-wan', 'ipv6-address': [{ address: '2001:db8:200:1::1', mask: 64 }], route: [{ target: '::', mask: 0, nexthop: 'fe80::99', metric: 512 }] },
		{ interface: 'wan2', up: true, proto: 'pppoe', device: 'macvlan', l3_device: 'pppoe-wan2', ip4table: 200, metric: 19, 'ipv4-address': [{ address: '198.51.100.20', mask: 32 }], route: [{ target: '0.0.0.0', mask: 0, nexthop: '203.0.113.1' }] },
		{ interface: 'wan2_6', up: true, proto: 'dhcpv6', device: 'pppoe-wan2', l3_device: 'pppoe-wan2', 'ipv6-address': [{ address: '2001:db8:200:2::1', mask: 64 }], route: [{ target: '::', mask: 0, nexthop: 'fe80::99', metric: 512 }] }
	];
	const devRates = new Map([
		['wan', { rx: 447000, tx: 39400000 }],
		['macvlan', { rx: 819, tx: 13200 }],
		['pppoe-wan', { rx: 37000, tx: 500000 }],
		['pppoe-wan2', { rx: 410000, tx: 33500000 }]
	]);
	const m = plain(M.build({ board: { hostname: 'NR3053' }, info: { uptime: 7980 }, ifs, devs, devRates }));
	assert.equal(m.uplinks.length, 2);
	assert.equal(m.uplinks[0].iface, 'wan');
	assert.equal(m.uplinks[0].dev, 'wan', 'primary WAN preserves physical link metadata');
	assert.equal(m.uplinks[0].speed.mbps, 1000);
	assert.equal(m.uplinks[0].statsDev, 'pppoe-wan', 'ancestor-shared physical wan port switches statsDev to pppoe-wan');
	assert.deepEqual(m.uplinks[0].rate, { down: 37000, up: 500000 }, 'primary WAN does not absorb wan2 upload traffic');
	assert.equal(m.uplinks[1].iface, 'wan2');
	assert.equal(m.uplinks[1].statsDev, 'pppoe-wan2', 'macvlan PPPoE uses pppoe-wan2 instead of offloaded-bypassed macvlan stats');
	assert.deepEqual(m.uplinks[1].rate, { down: 410000, up: 33500000 }, 'wan2 rate matches pppoe-wan2 live traffic counter');

	panel.render(m);
	assert.equal(panel.nodes.linkMeta.textContent, 'wan · 1G FD');
	assert.equal(panel.nodes.extra[0].kicker.textContent, 'WAN2');
	assert.equal(panel.nodes.extra[0].title.textContent, '198.51.100.20');
	assert.match(panel.nodes.extra[0].sub.textContent, /31\.9 MB\/s|32\.0 MB\/s/);

	// 2. VLAN-named child (wan.35) without explicit parent field still isolates ancestor 'wan' and prefers pppoe-wan2
	const vlanDevs = {
		wan: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' },
		'wan.35': { devtype: 'vlan', up: true, carrier: true },
		'pppoe-wan': { devtype: 'ppp', up: true, carrier: true },
		'pppoe-wan2': { devtype: 'ppp', up: true, carrier: true }
	};
	const vlanIfs = [
		{ interface: 'wan', up: true, proto: 'pppoe', device: 'wan', l3_device: 'pppoe-wan', metric: 10, route: [{ target: '0.0.0.0', mask: 0 }] },
		{ interface: 'wan2', up: true, proto: 'pppoe', device: 'wan.35', l3_device: 'pppoe-wan2', metric: 20, route: [{ target: '0.0.0.0', mask: 0 }] }
	];
	const vlanModel = plain(M.build({ ifs: vlanIfs, devs: vlanDevs, devRates: new Map([['pppoe-wan', { rx: 100, tx: 200 }], ['pppoe-wan2', { rx: 300, tx: 400 }]]) }));
	assert.equal(vlanModel.uplinks[0].statsDev, 'pppoe-wan');
	assert.equal(vlanModel.uplinks[1].statsDev, 'pppoe-wan2');
	assert.deepEqual(vlanModel.uplinks[1].rate, { down: 300, up: 400 });

	// 3. Single-WAN PPPoE over macvlan uses pppoe-wan when present, and falls back to macvlan when pppoe-wan is absent from devRates
	const singleMacvlanIfs = [
		{ interface: 'wan', up: true, proto: 'pppoe', device: 'macvlan', l3_device: 'pppoe-wan', route: [{ target: '0.0.0.0', mask: 0 }] }
	];
	const fallbackModel = plain(M.build({ ifs: singleMacvlanIfs, devs, devRates: new Map([['macvlan', { rx: 5000, tx: 2000 }]]) }));
	assert.equal(fallbackModel.uplinks[0].statsDev, 'pppoe-wan');
	assert.deepEqual(fallbackModel.uplinks[0].rate, { down: 5000, up: 2000 }, 'falls back cleanly to u.dev when l3dev is absent from devRates');

	// 4. Cyclic parent metadata in devs does not hang devAncestors()
	const cyclicDevs = {
		a: { type: 'macvlan', parent: 'b', up: true, carrier: true },
		b: { type: 'macvlan', parent: 'a', up: true, carrier: true },
		'pppoe-wan': { up: true, carrier: true },
		'pppoe-wan2': { up: true, carrier: true }
	};
	const cyclicModel = plain(M.build({
		devs: cyclicDevs,
		ifs: [
			{ interface: 'wan', up: true, proto: 'pppoe', device: 'a', l3_device: 'pppoe-wan', metric: 10, route: [{ target: '0.0.0.0', mask: 0 }] },
			{ interface: 'wan2', up: true, proto: 'pppoe', device: 'b', l3_device: 'pppoe-wan2', metric: 20, route: [{ target: '0.0.0.0', mask: 0 }] }
		]
	}));
	assert.equal(cyclicModel.uplinks[0].statsDev, 'pppoe-wan');
	assert.equal(cyclicModel.uplinks[1].statsDev, 'pppoe-wan2');

	panel.destroy();
});

test('topologyModel ignores non-unicast default routes (blackhole / unreachable / prohibit) on loopback, VPNs, and WANs (#43)', () => {
	const C = loadAll();
	const M = C.topologyModel;

	const devs = {
		eth2: { devtype: 'ethernet', up: true, carrier: true, speed: '2500F' },
		wgclient1: { devtype: 'wireguard', up: true },
		dummy0: { devtype: 'ethernet', up: true },
		'br-lan': { type: 'bridge', up: true, 'bridge-members': ['lan1'] },
		lan1: { devtype: 'dsa', up: true, carrier: true, speed: '1000F' }
	};
	const baseIfs = [
		{
			interface: 'loopback', up: true, proto: 'static', device: 'lo', l3_device: 'lo',
			'ipv4-address': [{ address: '127.0.0.1', mask: 8 }],
			route: [
				{ target: '0.0.0.0', mask: 0, nexthop: '0.0.0.0', type: 6, metric: 254, table: 1001 },
				{ target: '::', mask: 0, nexthop: '::', type: 6, metric: 25400, table: 1001 }
			]
		},
		{
			interface: 'killswitch', up: true, proto: 'static', device: 'dummy0', l3_device: 'dummy0',
			'ipv4-address': [{ address: '192.0.2.99', mask: 32 }],
			route: [{ target: '0.0.0.0', mask: 0, type: 6, metric: 1 }]
		},
		{
			interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan',
			'ipv4-address': [{ address: '192.168.8.1', mask: 24 }], route: []
		}
	];

	// 1. With real WAN up, dummy0 main-table blackhole route (metric 1) does not outrank or appear as an uplink
	const online = plain(M.build({
		board: { hostname: 'GL-BE14000' }, info: { uptime: 120 }, devs,
		ifs: baseIfs.concat([{
			interface: 'wan', up: true, proto: 'dhcp', device: 'eth2', l3_device: 'eth2',
			'ipv4-address': [{ address: '203.0.113.42', mask: 24 }],
			route: [{ target: '0.0.0.0', mask: 0, nexthop: '203.0.113.1', metric: 10 }]
		}])
	}));
	assert.deepEqual(online.uplinks.map((u) => u.iface), ['wan']);
	assert.equal(online.uplinks[0].defaultRoute, true);

	// 2. With real WAN carrying only a prohibit/unreachable fallback route (disconnected ISP), defaultRoute is false
	const offline = plain(M.build({
		board: { hostname: 'GL-BE14000' }, info: { uptime: 120 }, devs,
		ifs: baseIfs.concat([{
			interface: 'wan', up: true, proto: 'dhcp', device: 'eth2', l3_device: 'eth2',
			'ipv4-address': [],
			route: [{ target: '0.0.0.0', mask: 0, type: 7 }]
		}])
	}));
	assert.equal(offline.uplinks.length, 1);
	assert.equal(offline.uplinks[0].iface, 'wan');
	assert.equal(offline.uplinks[0].defaultRoute, false, 'RTN_UNREACHABLE route must not mark WAN as having a default route');
});
