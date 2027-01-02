'use strict';

// Unit tests for the DOM-independent parts of carbon.js: formatting, i18n,
// version detection, device merging, ARP parsing and IPv6 uplink detection.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const source = fs.readFileSync('htdocs/luci-static/carbon/carbon.js', 'utf8');
const brands = fs.readFileSync('htdocs/luci-static/carbon/brands.js', 'utf8');

function load({ lang = 'en', src = '/luci-static/carbon/carbon.js?v=1.2.3-r4', catalogue = null, luciTr = null, location, storage = null } = {}) {
	const classes = new Set();
	const element = () => ({
		setAttribute() {}, getAttribute: () => null, classList: { toggle() {}, contains: () => false, add() {}, remove() {} },
		addEventListener() {}, appendChild() {}, style: { setProperty() {} }
	});
	const localStorage = storage || { getItem: () => null, setItem() {}, removeItem() {} };
	const window = {
		location,
		localStorage,
		matchMedia: () => ({ matches: false, addEventListener() {} }),
		addEventListener() {},
		atob: (b64) => Buffer.from(b64, 'base64').toString('latin1'),
		Carbon: catalogue ? { I18N: catalogue } : undefined
	};
	if (luciTr) window._ = luciTr;
	const document = {
		currentScript: { src },
		documentElement: {
			getAttribute: (name) => name === 'lang' ? lang : null,
			setAttribute() {},
			classList: { toggle: (c, on) => (on ? classes.add(c) : classes.delete(c)), contains: (c) => classes.has(c) }
		},
		querySelector: () => null,
		getElementById: () => null,
		createElement: element,
		addEventListener() {}
	};
	const context = { window, document, navigator: { language: lang }, Intl, Map, WeakSet, setTimeout, clearTimeout, console };
	vm.runInNewContext(source, context);
	return window.Carbon;
}

test('version comes from the ?v= parameter the theme header adds', () => {
	assert.equal(load().version, '1.2.3-r4');
	assert.equal(load({ src: '/luci-static/carbon/carbon.js' }).version, 'dev');
	assert.equal(load({ src: '/x/carbon.js?v=<script>' }).version, 'dev');
});

test('the theme remembers the initial entry before a firmware view rewrites the URL', () => {
	const location = { pathname: '/cgi-bin/luci/' };
	const C = load({ location });
	location.pathname = '/cgi-bin/luci/admin/quickstart';
	assert.equal(C.initialPath, '/cgi-bin/luci/');
});

test('bundled catalogue first, then LuCI catalogues, then English; placeholders fill in order', () => {
	const C = load({ lang: 'zh-cn', catalogue: { 'Show all %d devices': '显示全部 %d 台设备' }, luciTr: (s) => s === 'Memory' ? '内存(LuCI)' : s });
	assert.equal(C.t('Show all %d devices', 12), '显示全部 12 台设备');
	assert.equal(C.t('Memory'), '内存(LuCI)');
	assert.equal(C.t('Unknown string %s', 'x'), 'Unknown string x');
	assert.equal(C.locale, 'zh-CN');
	assert.equal(load({ lang: 'zh_Hant' }).locale, 'zh-TW');
	assert.equal(load({ lang: 'en', luciTr: () => 'wrong' }).t('Memory'), 'Memory');
});

test('placeholders are filled once, literally', () => {
	const C = load();
	assert.equal(C.t('%s and %s', '$& %s', 'b'), '$& %s and b');
	assert.equal(C.t('only %d', 1, 2), 'only 1');
	assert.equal(C.t('%s %s', 'a'), 'a %s');
});

test('durations use translatable patterns', () => {
	const en = load();
	assert.equal(en.fmt.duration(3 * 86400 + 5 * 3600), '3d 5h');
	assert.equal(en.fmt.duration(2 * 3600 + 7 * 60), '2h 7m');
	assert.equal(en.fmt.duration(30), '<1 min');
	const zh = load({ lang: 'zh-cn', catalogue: { '%dd %dh': '%d 天 %d 小时' } });
	assert.equal(zh.fmt.duration(86400 + 3600), '1 天 1 小时');
});

test('byte formatting', () => {
	const C = load();
	assert.deepEqual(Array.from(C.fmt.bytes(1536, true)), ['1.5', 'KB/s']);
	assert.equal(C.fmt.bytesStr(0), '0 B');
	assert.equal(C.fmt.pair(149 * 1048576, 428 * 1048576), '149 / 428 MB');
	assert.deepEqual(Array.from(C.fmt.bytes(null)), ['—', '']);
});

test('sensorName formats common Qualcomm, MediaTek, x86 and SoC sensors cleanly', () => {
	const en = load();
	assert.equal(en.fmt.sensorName('ath11k_hwmon'), 'Wi-Fi');
	assert.equal(en.fmt.sensorName('ath10k_hwmon'), 'Wi-Fi');
	assert.equal(en.fmt.sensorName('gephy-thermal'), 'GbE PHY');
	assert.equal(en.fmt.sensorName('cpu-thermal'), 'CPU');
	assert.equal(en.fmt.sensorName('cpu0-thermal'), 'CPU 0');
	assert.equal(en.fmt.sensorName('ubi32-thermal'), 'NPU');
	assert.equal(en.fmt.sensorName('nss-top-thermal'), 'NPU');
	assert.equal(en.fmt.sensorName('top-glue-thermal'), 'Top Glue');
	assert.equal(en.fmt.sensorName('mt7986_phy1'), 'Wi-Fi 1');
	assert.equal(en.fmt.sensorName('mt7915_phy0'), 'Wi-Fi 0');
	assert.equal(en.fmt.sensorName('iwlwifi_1'), 'Wi-Fi');
	assert.equal(en.fmt.sensorName('coretemp'), 'CPU');
	assert.equal(en.fmt.sensorName('k10temp'), 'CPU');
	assert.equal(en.fmt.sensorName('x86_pkg_temp'), 'CPU');
	assert.equal(en.fmt.sensorName('acpitz'), 'ACPI');
	assert.equal(en.fmt.sensorName('nvme'), 'NVMe');
	assert.equal(en.fmt.sensorName('soc-thermal'), 'SoC');
	assert.equal(en.fmt.sensorName('ddr-thermal'), 'DDR');
	assert.equal(en.fmt.sensorName('gpu-thermal'), 'GPU');
	assert.equal(en.fmt.sensorName('pmic-thermal'), 'PMIC');
	assert.equal(en.fmt.sensorName('nct6775'), 'nct6775');
	assert.equal(en.fmt.sensorName(''), '');

	const zh = load({ lang: 'zh-cn', catalogue: { 'GbE PHY': '千兆 PHY', CPU: 'CPU', 'Wi-Fi': 'Wi-Fi' } });
	assert.equal(zh.fmt.sensorName('gephy'), '千兆 PHY');
	const de = load({ lang: 'de', catalogue: { 'Wi-Fi': 'WLAN' } });
	assert.equal(de.fmt.sensorName('ath11k_hwmon'), 'WLAN');
});

test('sensors formats tooltips with raw names and disambiguates duplicate friendly labels', () => {
	const zh = load({
		lang: 'zh-cn',
		catalogue: { Temperature: '温度', 'GbE PHY': '千兆 PHY', CPU: 'CPU', 'Wi-Fi': 'Wi-Fi' }
	});
	const qcom = zh.fmt.sensors([
		{ name: 'ath11k_hwmon', value: 84000 },
		{ name: 'gephy-thermal', value: 76000 },
		{ name: 'cpu-thermal', value: 73000 },
		{ name: 'ubi32-thermal', value: 70000 },
		{ name: 'top-glue-thermal', value: 70000 }
	]);
	assert.deepEqual(qcom.map((x) => [x.label, x.tip]), [
		['Wi-Fi', 'Wi-Fi (ath11k_hwmon): 84.0 °C'],
		['千兆 PHY', '千兆 PHY (gephy-thermal): 76.0 °C'],
		['CPU', 'CPU: 73.0 °C'],
		['NPU', 'NPU (ubi32-thermal): 70.0 °C'],
		['Top Glue', 'Top Glue: 70.0 °C']
	]);

	const en = load();
	const dup = en.fmt.sensors([
		{ name: 'ath11k_hwmon', value: 84000 },
		{ name: 'ath10k_hwmon', value: 75000 }
	]);
	assert.deepEqual(dup.map((x) => [x.label, x.tip]), [
		['Wi-Fi (ath11k)', 'Wi-Fi (ath11k_hwmon): 84.0 °C'],
		['Wi-Fi (ath10k)', 'Wi-Fi (ath10k_hwmon): 75.0 °C']
	]);

	const unnamed = zh.fmt.sensors([{ name: '', value: 45000 }]);
	assert.deepEqual(unnamed.map((x) => [x.label, x.tip]), [['', '温度: 45.0 °C']]);

	const ru = load({ lang: 'ru', catalogue: { CPU: 'ЦП' } });
	assert.deepEqual(ru.fmt.sensors([{ name: 'cpu-thermal', value: 60000 }]).map((x) => [x.label, x.tip]), [
		['ЦП', 'ЦП (cpu-thermal): 60.0 °C']
	]);
});

test('device speeds use per-MAC counter deltas with correct directions and actual elapsed time', () => {
	const tracker = new (load().DeviceRates)();
	const sample = (data) => ({ interval: 30, columns: ['tx_bytes', 'mac', 'rx_bytes'], data });
	assert.equal(tracker.update(sample([[100, 'AA:11:22:33:44:55', 200]]), 1000).rates.size, 0);
	const r = tracker.update(sample([[400, 'aa:11:22:33:44:55', 1700], [50, '00:11:22:33:44:66', 100]]), 31000);
	assert.deepEqual(JSON.parse(JSON.stringify(r.rates.get('aa:11:22:33:44:55'))), { down: 50, up: 10 });
	assert.equal(r.rates.has('00:11:22:33:44:66'), false, 'new records need a baseline');
	assert.equal(tracker.update(sample([[400, 'aa:11:22:33:44:55', 1700]]), 61000).rates.get('aa:11:22:33:44:55').down, 0);
});

test('counter reset, missing device, failed read, suspend and changed interval do not show false device speeds', () => {
	const tracker = new (load().DeviceRates)();
	const sample = (n, interval = 30) => ({ interval, columns: ['mac', 'rx_bytes', 'tx_bytes'], data: [['00:11:22:33:44:55', n, n]] });
	tracker.update(sample(1000), 0);
	assert.equal(tracker.update(sample(10), 30000).rates.size, 0, 'reset');
	assert.equal(tracker.update({ ...sample(20), data: [] }, 60000).rates.size, 0, 'missing');
	assert.equal(tracker.update(sample(30), 90000).rates.size, 0, 'reappearing');
	assert.equal(tracker.update(null, 120000), null);
	assert.equal(tracker.update(sample(100), 150000).rates.size, 0, 'first read after error');
	assert.equal(tracker.update(sample(1000), 400000).rates.size, 0, 'suspend');
	assert.equal(tracker.update(sample(1100, 60), 460000).rates.size, 0, 'cadence changed');
	assert.equal(tracker.update(sample(NaN), 520000), null);
	assert.equal(tracker.update(sample(Number.MAX_SAFE_INTEGER + 1), 550000), null);
});

test('invalid placeholder MAC does not discard a valid device rate', () => {
	const tracker = new (load().DeviceRates)();
	const mac = '00:11:22:33:44:55';
	const sample = (n) => ({ interval: 5, columns: ['mac', 'rx_bytes', 'tx_bytes'],
		data: [['00:00:00:00:00:00', null, null], [mac, n, n * 2]] });
	tracker.update(sample(100), 0);
	const rate = tracker.update(sample(200), 5000).rates.get(mac);
	assert.equal(rate.down, 20);
	assert.equal(rate.up, 40);
});

test('switching accounting sources with identical cadence resets unrelated byte totals', () => {
	const tracker = new (load().DeviceRates)();
	const sample = (source, n) => ({ source, interval: 5, columns: ['mac', 'rx_bytes', 'tx_bytes'],
		data: [['00:11:22:33:44:55', n, n]] });
	tracker.update(sample('nlbwmon', 100), 0);
	assert.equal(tracker.update(sample('nftables', 1000000), 5000).rates.size, 0);
	assert.equal(tracker.update(sample('nftables', 172500000), 10000).rates.get('00:11:22:33:44:55').down, 34300000);
	assert.equal(tracker.update(sample('nlbwmon', 300000000), 20000).rates.size, 0);
});

test('nft device creation, removal and recreation leave other device baselines intact', () => {
	const tracker = new (load().DeviceRates)();
	const a = '00:11:22:33:44:55', b = '00:11:22:33:44:66';
	const sample = (data) => ({ source: 'nftables', interval: 5, columns: ['mac', 'rx_bytes', 'tx_bytes', 'identity'], data });
	tracker.update(sample([[a, 100, 100, '[1,2]']]), 0);
	let result = tracker.update(sample([[a, 200, 150, '[1,2]'], [b, 500, 500, '[3,4]']]), 5000);
	assert.equal(result.source, 'nftables');
	assert.equal(result.rates.get(a).down, 20);
	assert.equal(result.rates.has(b), false);
	result = tracker.update(sample([[b, 1000, 1000, '[5,6]'], [a, 300, 200, '[1,2]']]), 10000);
	assert.equal(result.rates.get(a).down, 20);
	assert.equal(result.rates.has(b), false, 'higher totals with new handles still reset');
	result = tracker.update(sample([[a, 400, 250, '[1,2]']]), 15000);
	assert.equal(result.rates.get(a).down, 20, 'removing b leaves a intact');
	assert.equal(tracker.update(null, 20000), null);
	assert.equal(tracker.update(sample([[a, 1000, 1000, '[1,2]']]), 80000).rates.size, 0, 'failure recovery needs fresh baseline');
});

test('early reads do not move the device-speed baseline or invent short-window spikes', () => {
	const tracker = new (load().DeviceRates)();
	const sample = (n) => ({ interval: 30, columns: ['mac', 'rx_bytes', 'tx_bytes'], data: [['00:11:22:33:44:55', n, n]] });
	tracker.update(sample(0), 0);
	assert.equal(tracker.update(sample(100), 5000).rates.size, 0);
	assert.equal(tracker.update(sample(300), 30000).rates.get('00:11:22:33:44:55').down, 10);
});

test('language matching maps LuCI codes to the installed catalogue', () => {
	const C = load();
	const options = [{ code: 'en' }, { code: 'zh_cn' }, { code: 'zh_tw' }, { code: 'pt_br' }];
	assert.equal(C.matchLanguage(options, 'zh-Hans').code, 'zh_cn');
	assert.equal(C.matchLanguage(options, 'zh_Hant').code, 'zh_tw');
	assert.equal(C.matchLanguage(options, 'pt-BR').code, 'pt_br');
	assert.equal(C.matchLanguage(options, 'de').code, 'en');
});

test('ARP parsing keeps complete LAN entries only', () => {
	const C = load();
	const arp = [
		'IP address       HW type     Flags       HW address            Mask     Device',
		'192.168.1.5      0x1         0x2         00:11:32:aa:bb:cc     *        br-lan',
		'192.168.1.9      0x1         0x0         00:00:00:00:00:00     *        br-lan',
		'192.168.1.7      0x1         0x6         AA:BB:CC:00:11:22     *        br-lan',
		'100.64.0.1       0x1         0x2         00:00:5e:00:01:01     *        pppoe-wan'
	].join('\n');
	assert.deepEqual(Array.from(C.parseArp(arp, ['br-lan']), (n) => n.ip), ['192.168.1.5', '192.168.1.7']);
	assert.equal(C.parseArp(arp, null).length, 3);
	assert.equal(C.parseArp(arp, ['br-lan'])[1].mac, 'aa:bb:cc:00:11:22');
});

test('LAN devices exclude non-static uplinks but keep a dumb AP\'s static LAN', () => {
	const C = load();
	const ifs = [
		{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', route: [{ target: '0.0.0.0', mask: 0 }] },
		{ interface: 'wan', up: true, proto: 'pppoe', device: 'eth1', l3_device: 'pppoe-wan', route: [{ target: '0.0.0.0', mask: 0 }] },
		{ interface: 'guest', up: false, proto: 'static', device: 'br-guest' },
		{ interface: 'loopback', up: true, proto: 'static', device: 'lo' }
	];
	assert.deepEqual(Array.from(C.lanDevices(ifs)), ['br-lan']);
	assert.equal(C.lanDevices(null), null);
});

test('DHCP-disabled side routers discover ARP clients even when LAN obtains its address by DHCP', () => {
	const C = load();
	const arp = 'IP address HW type Flags HW address Mask Device\n192.168.1.20 0x1 0x2 00:11:32:aa:bb:cc * br-lan';
	for (const proto of ['static', 'dhcp']) {
		const ifs = [
			{ interface: 'lan', up: true, proto, device: 'br-lan', route: [{ target: '0.0.0.0', mask: 0, nexthop: '192.168.1.1' }] },
			{ interface: 'guest', up: true, proto: 'static', device: 'br-guest' }
		];
		for (const leases of [[], null]) {
			const list = C.mergeDevices({ leases, arp: C.parseArp(arp, C.lanDevices(ifs), ifs) });
			assert.equal(list.length, 1, proto + ': empty or unavailable local DHCP must not hide ARP clients');
			assert.equal(list[0].ipaddr, '192.168.1.20');
			assert.equal(list[0].lease, false);
		}
	}
});

test('separate static and dynamic uplinks, including aliases, are not client networks', () => {
	const C = load();
	for (const proto of ['static', 'dhcp', 'pppoe']) {
		const ifs = [
			{ interface: 'lan', up: true, proto: 'static', device: 'br-lan' },
			{ interface: 'internet', up: true, proto, device: 'eth1', l3_device: 'eth1', route: [{ target: '0.0.0.0', mask: 0 }] },
			{ interface: 'internet6', up: true, proto: 'dhcpv6', device: 'eth1', l3_device: 'eth1', route: [] },
			{ interface: 'guest', up: true, proto: 'static', device: 'br-guest' }
		];
		assert.deepEqual(Array.from(C.lanDevices(ifs)), ['br-lan', 'br-guest'], proto);
	}
	assert.deepEqual(Array.from(C.lanDevices([
		{ interface: 'lan', up: false, device: 'br-lan' },
		{ interface: 'wan', up: true, proto: 'dhcp', device: 'eth1', route: [{ target: '0.0.0.0', mask: 0 }] }
	])), [], 'a disconnected LAN must not cause WAN neighbours to appear');
});

test('a single custom client link with IPv6 aliases remains discoverable', () => {
	const C = load();
	assert.deepEqual(Array.from(C.lanDevices([
		{ interface: 'home', up: true, proto: 'dhcp', device: 'br-home', l3_device: 'br-home', route: [{ target: '0.0.0.0', mask: 0 }] },
		{ interface: 'home6', up: true, proto: 'dhcpv6', device: 'br-home', l3_device: 'br-home', route: [{ target: '::', mask: 0 }] },
		{ interface: 'loopback', up: true, proto: 'static', device: 'lo' }
	])), ['br-home']);
});

test('custom side-router links are not discarded merely because a guest network exists', () => {
	const C = load();
	for (const proto of ['static', 'dhcp']) {
		assert.deepEqual(Array.from(C.lanDevices([
			{ interface: 'home', up: true, proto, device: 'br-home', route: [{ target: '0.0.0.0', mask: 0 }] },
			{ interface: 'guest', up: true, proto: 'static', device: 'br-guest' }
		])), ['br-home', 'br-guest']);
	}
});

test('gateways are identified on their own interface and retained as discovered devices', () => {
	const C = load();
	const ifs = [{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', route: [
		{ target: '0.0.0.0', mask: 0, nexthop: '192.168.1.1' },
		{ target: '10.0.0.0', mask: 8, nexthop: '192.168.1.2' }
	] }];
	const arp = C.parseArp([
		'IP address HW type Flags HW address Mask Device',
		'192.168.1.1 0x1 0x2 00:11:32:aa:bb:01 * br-lan',
		'192.168.1.1 0x1 0x2 00:11:32:aa:bb:02 * br-guest',
		'192.168.1.2 0x1 0x2 00:11:32:aa:bb:03 * br-lan'
	].join('\n'), null, ifs);
	const list = C.mergeDevices({ arp, leases: [{ macaddr: '00:11:32:aa:bb:01', ipaddr: '192.168.1.1' }] });
	assert.equal(list.length, 3);
	assert.deepEqual(Array.from(list, (d) => d.gateway), [true, false, false]);
});

test('traffic picker lists interfaces plus physical ports such as an xPON uplink', () => {
	const C = load();
	/* xPON router: internet and IPTV are PPPoE sessions on VLANs of pon0 */
	const ifs = [
		{ interface: 'lan', up: true, device: 'br-lan', l3_device: 'br-lan' },
		{ interface: 'wan', up: true, device: 'pon0.41', l3_device: 'pppoe-wan' },
		{ interface: 'wan6', up: true, device: 'pppoe-wan', l3_device: 'pppoe-wan' },
		{ interface: 'IPTV', up: true, device: 'pon0mac0.42', l3_device: 'pppoe-IPTV' },
		{ interface: 'guest', up: false, device: 'br-guest' },
		{ interface: 'loopback', up: true, device: 'lo', l3_device: 'lo' }
	];
	const dev = (up, extra) => Object.assign({ flags: { up: up } }, extra);
	const netdevs = {
		lo: dev(true, { flags: { up: true, loopback: true } }), 'br-lan': dev(true), 'pppoe-wan': dev(true), 'pppoe-IPTV': dev(true),
		pon0: dev(true), 'pon0.41': dev(true), pon0mac0: dev(true), 'pon0mac0.42': dev(true), omci0: dev(true),
		lan1: dev(true), lan10: dev(true), lan2: dev(false), eth0: { up: true }, sit0: dev(false), ifb0: dev(true), gre0: dev(true)
	};
	const plain = (x) => JSON.parse(JSON.stringify(x));
	const src = plain(C.trafficSources(ifs, netdevs));
	assert.deepEqual(src.ifaces.map((g) => [g.dev, g.alt, g.names.join('/')]),
		[['br-lan', 'br-lan', 'LAN'], ['pppoe-wan', 'pon0.41', 'WAN/WAN6'], ['pppoe-IPTV', 'pon0mac0.42', 'IPTV']]);
	assert.deepEqual(src.devices.map((d) => d.dev), ['eth0', 'lan1', 'lan10', 'omci0', 'pon0', 'pon0.41', 'pon0mac0', 'pon0mac0.42']);
	/* no device list (old provider, failed call): interfaces only */
	assert.deepEqual(plain(C.trafficSources(ifs, null).devices), []);
	assert.deepEqual(plain(C.trafficSources(null, netdevs).ifaces), []);
});

test('devices merge leases, Wi-Fi stations, ARP and host hints by MAC', () => {
	const C = load();
	const list = C.mergeDevices({
		leases: [
			{ hostname: 'phone', ipaddr: '192.168.1.23', macaddr: 'A6:83:E7:2C:91:0F', expires: 3600 },
			{ hostname: 'laptop', ipaddr: '192.168.1.3', macaddr: 'f0:ee:7a:91:aa:12', expires: false }
		],
		leases6: [{ hostname: 'laptop', ip6addrs: ['fd00::3/128'] }],
		stations: [{ ifname: 'phy1-ap0', mac: 'a6:83:e7:2c:91:0f', signal: -48 }, { ifname: 'phy0-ap0', mac: '11:22:33:44:55:66', signal: 0 }],
		arp: [{ ip: '192.168.1.5', mac: '00:11:32:aa:bb:cc' }, { ip: '192.168.1.3', mac: 'f0:ee:7a:91:aa:12' }],
		hints: { '00:11:32:AA:BB:CC': { name: 'nas', ipaddrs: ['192.168.1.5'] } },
		bands: { 'phy1-ap0': '5 GHz', 'phy0-ap0': '2.4 GHz' }
	});
	const by = Object.fromEntries(list.map((d) => [d.macaddr, d]));
	assert.equal(list.length, 4);
	assert.deepEqual(Array.from(list, (d) => d.ipaddr), ['192.168.1.3', '192.168.1.5', '192.168.1.23', '']);
	assert.deepEqual({ ...by['a6:83:e7:2c:91:0f'].wifi }, { band: '5 GHz', signal: -48 });
	assert.equal(by['f0:ee:7a:91:aa:12'].ip6addr, 'fd00::3');
	assert.equal(by['f0:ee:7a:91:aa:12'].active, true);
	assert.equal(by['00:11:32:aa:bb:cc'].hostname, 'nas');
	assert.equal(by['00:11:32:aa:bb:cc'].lease, false);
	assert.equal(by['11:22:33:44:55:66'].wifi.signal, null);
	assert.deepEqual(Array.from(C.mergeDevices({ leases: [{ macaddr: 'bad' }] })), []);
});

test('mergeDevices preserves wifiIfname and merges downstream FDB wired ports without changing wifi object shape', () => {
	const C = load();
	const list = C.mergeDevices({
		leases: [{ hostname: 'PC', ipaddr: '192.168.1.20', macaddr: 'e4:c7:67:12:7d:c4', expires: 3600 }],
		stations: [{ ifname: 'phy1-ap0', mac: 'a6:83:e7:2c:91:0f', signal: -48 }],
		arp: [{ ip: '192.168.1.1', mac: 'cc:dd:ee:00:11:22', dev: 'br-lan', gateway: true }],
		bands: { 'phy1-ap0': '5 GHz' },
		fdbPorts: [
			{ mac: 'e4:c7:67:12:7d:c4', port: 'lan1' },
			{ mac: '00:11:32:aa:bb:cc', port: 'lan2' },
			{ mac: 'a6:83:e7:2c:91:0f', port: 'lan3' },
			{ mac: 'cc:dd:ee:00:11:22', port: 'lan4' }
		],
		hints: { '00:11:32:AA:BB:CC': { name: 'DiskStation', ipaddrs: ['192.168.1.5'] } }
	});
	const by = Object.fromEntries(list.map((d) => [d.macaddr, d]));
	assert.deepEqual({ ...by['a6:83:e7:2c:91:0f'].wifi }, { band: '5 GHz', signal: -48 });
	assert.equal(by['a6:83:e7:2c:91:0f'].wifiIfname, 'phy1-ap0');
	assert.equal(by['a6:83:e7:2c:91:0f'].port, null, 'Wi-Fi client does not inherit FDB wired port');
	assert.equal(by['cc:dd:ee:00:11:22'].port, null, 'gateway does not inherit FDB wired port');
	assert.equal(by['e4:c7:67:12:7d:c4'].port, 'lan1');
	assert.equal(by['00:11:32:aa:bb:cc'].port, 'lan2');
	assert.equal(by['00:11:32:aa:bb:cc'].hostname, 'DiskStation');
	assert.equal(by['00:11:32:aa:bb:cc'].active, true);
});

test('devices discard placeholder and IP-only hostnames and avoid false DHCPv6 merges', () => {
	const C = load();
	const list = C.mergeDevices({
		leases: [
			{ hostname: '10.0.0.194', ipaddr: '10.0.0.194', macaddr: '02:11:22:33:44:55', expires: 3600 },
			{ hostname: '*', ipaddr: '10.0.0.195', macaddr: '02:11:22:33:44:56', expires: 3600 },
			{ hostname: '-', ipaddr: '10.0.0.196', macaddr: '02:11:22:33:44:57', expires: 3600 }
		],
		leases6: [
			{ hostname: '*', ip6addrs: ['fd00::99/128'] },
			{ hostname: '10.0.0.194', ip6addrs: ['fd00::94/128'] }
		],
		hints: {
			'02:11:22:33:44:56': { name: 'LivingRoom' },
			'02:11:22:33:44:57': { name: '10.0.0.196' }
		}
	});
	const by = Object.fromEntries(list.map((d) => [d.macaddr, d]));
	assert.equal(by['02:11:22:33:44:55'].hostname, '');
	assert.equal(by['02:11:22:33:44:55'].ip6addr, '', 'IP-only hostname must not merge unrelated DHCPv6 lease');
	assert.equal(by['02:11:22:33:44:56'].hostname, 'LivingRoom', 'placeholder "*" must not shadow a real host hint');
	assert.equal(by['02:11:22:33:44:56'].ip6addr, '', 'placeholder "*" must not merge unrelated DHCPv6 lease');
	assert.equal(by['02:11:22:33:44:57'].hostname, '', 'IP-only host hint is discarded');
});

test('IPv6-only leases are known devices without claiming an ARP or Wi-Fi observation', () => {
	const C = load();
	const list = C.mergeDevices({ leases6: [
		{ hostname: 'ipv6-client', macaddr: '00:11:32:aa:bb:cc', ip6addrs: ['fd00::20/128'], expires: 3600 }
	] });
	assert.equal(list.length, 1);
	assert.equal(list[0].ip6addr, 'fd00::20');
	assert.equal(list[0].lease, true);
	assert.equal(list[0].expires, 3600);
	assert.equal(list[0].active, false);
});

test('IPv6 uplink address ignores link-local and needs a default route', () => {
	const C = load();
	assert.equal(C.wanIPv6([{ interface: 'lan', up: true, 'ipv6-address': [{ address: 'fd00::1', mask: 60 }], route: [] }]), null);
	const v6 = C.wanIPv6([{ interface: 'wan6', up: true, route: [{ target: '::', mask: 0 }],
		'ipv6-address': [{ address: 'fe80::1', mask: 64 }, { address: '240e:3a1::1', mask: 64 }] }]);
	assert.deepEqual({ ...v6 }, { address: '240e:3a1::1', mask: 64, iface: 'wan6' });
	const pd = C.wanIPv6([{ interface: 'wan6', up: true, route: [{ target: '::', mask: 0 }], 'ipv6-prefix': [{ address: '2001:db8:1::', mask: 56 }] }]);
	assert.equal(pd.address, '2001:db8:1::');
});

test('brand identification by hostname, OUI and randomised MAC', () => {
	const C = load();
	vm.runInNewContext(brands, { window: { Carbon: C } });
	assert.ok(C.BRAND_DATA);
	assert.equal(C.identify('iPhone-15', '').brand.n, 'Apple');
	assert.equal(C.identify('', 'f0:ee:7a:66:0b:3e').brand.n, 'Apple');
	assert.equal(C.identify('', 'de:ad:be:ef:12:34').priv, true);
	assert.equal(C.identify('', 'de:ad:be:ef:12:34').brand, null);
});

test('Docker uses the whale icon and its pages get their own icons', () => {
	const C = load();
	assert.equal(C.pageIcon('dockerman'), 'docker');
	assert.equal(C.pageIcon('docker'), 'docker');
	assert.deepEqual(['config', 'overview', 'containers', 'images', 'networks', 'volumes', 'events'].map((n) => C.pageIcon(n, 'docker')),
		['sliders', 'gauge', 'box', 'layers', 'nodes', 'disk', 'pulse']);
	/* the same names elsewhere keep the general rules */
	assert.equal(C.pageIcon('overview', 'status'), 'gauge');
	assert.equal(C.pageIcon('images', 'services'), 'carbon');
	assert.equal(C.pageIcon('podman-containers'), 'box');
	assert.match(C.icon('docker'), /<rect /);
	assert.notEqual(C.icon('nodes'), C.icon('nonexistent'));
});

test('FlowCone, HONK and irqbalance reuse existing semantic sidebar icons', () => {
	const C = load();
	assert.equal(C.pageIcon('flowcone', 'network'), 'zap');
	assert.equal(C.pageIcon('honk', 'services'), 'send');
	assert.equal(C.pageIcon('irqbalance', 'services'), 'cpu');
	for (const name of ['zap', 'send', 'cpu'])
		assert.notEqual(C.icon(name), C.icon('nonexistent'));
});

test('DAE family plugins reuse the proxy send sidebar icon', () => {
	const C = load();
	for (const name of ['dae', 'daed', 'daed-next', 'daeuniverse'])
		assert.equal(C.pageIcon(name, 'services'), 'send');
	assert.equal(C.pageIcon('daemon', 'services'), 'carbon');
	assert.notEqual(C.icon('send'), C.icon('nonexistent'));
});

test('iStore, FastNet and unmapped plugins have icons in the Simple and Pro menus', () => {
	const { C, document } = createDashboardEnv({ withTopology: false });
	const nav = document.createElement('nav');
	document.getElementById = (id) => id === 'topmenu' ? nav : null;
	const node = (path, title, children = []) => ({
		name: path.split('/').pop(), path, title, url: '/' + path, children
	});
	const categories = [
		node('admin/store', 'iStore'),
		node('admin/extras', 'Extras'),
		node('admin/system', 'System', [node('admin/system/opkg', 'Software')]),
		node('admin/services', 'Services', [
			node('admin/services/fastnet', 'FastNet'),
			node('admin/services/homebox', 'HomeBox')
		])
	];
	const icons = {
		store: 'box', extras: 'carbon', 'system/opkg': 'box',
		'services/fastnet': 'gauge', 'services/homebox': 'carbon'
	};
	C.store.set('carbon.simpleMenu', C.simpleMenu.encodeAttr({ common: Object.keys(icons), system: [] }));
	for (const mode of ['simple', 'pro']) {
		C.mode.set(mode);
		C.renderNav({ root: 'admin', activePath: ['admin', 'store'], categories, url: (path) => '/' + path });
		for (const [path, icon] of Object.entries(icons)) {
			const link = nav.querySelector('a[href="/admin/' + path + '"]');
			assert.equal(link.firstChild.innerHTML, C.icon(icon), mode + ' menu: ' + path);
		}
	}
});

test('dashboard layout defaults, UCI serialization and attribute round-trip', () => {
	const C = load();
	const L = C.dashboardLayout;
	const plain = (x) => JSON.parse(JSON.stringify(x));
	const def = plain(L.defaultLayout());
	assert.deepEqual(def, {
		hero: true,
		topology: true,
		sections: ['topology', 'monitor', 'tiles', 'details'],
		monitor: [{ type: 'traffic', source: 'auto' }, { type: 'resources' }],
		tiles: ['devices', 'connections', 'load', 'uptime'],
		details: ['clients', 'wireless', 'interfaces']
	});
	assert.equal(L.isDefault(def), true);
	assert.equal(L.matchPreset(def), 'default');

	const uci = plain(L.serialize(def));
	assert.deepEqual(uci, {
		hero: '1',
		topology: '1',
		sections: 'topology monitor tiles details',
		monitor: 'traffic:auto resources',
		tiles: 'devices connections load uptime',
		details: 'clients wireless interfaces'
	});
	assert.deepEqual(plain(L.normalize(uci)), def);

	const custom = L.normalize({
		hero: '0',
		topology: '0',
		sections: 'tiles monitor details topology',
		monitor: 'traffic:pppoe-wan traffic:br-lan resources',
		tiles: 'wifi temp',
		details: 'none'
	});
	assert.equal(L.isDefault(custom), false);
	assert.deepEqual(plain(custom), {
		hero: false,
		topology: false,
		sections: ['tiles', 'monitor', 'details', 'topology'],
		monitor: [
			{ type: 'traffic', source: 'pppoe-wan' },
			{ type: 'traffic', source: 'br-lan' },
			{ type: 'resources' }
		],
		tiles: ['wifi', 'temp'],
		details: []
	});
	assert.equal(L.serialize(custom).details, 'none');
	assert.equal(L.serialize(custom).topology, '0');
	const attr = L.encodeAttr(custom);
	assert.deepEqual(plain(L.parseAttr(attr)), plain(custom));
});

test('dashboard layout normalization enforces bounds, deduplication and non-empty invariant', () => {
	const C = load();
	const L = C.dashboardLayout;
	const plain = (x) => JSON.parse(JSON.stringify(x));

	// Duplicate items, invalid names, >4 traffic panels, missing sections, unsafe device names
	const cleaned = plain(L.normalize({
		hero: '1',
		sections: 'details bogus details',
		monitor: 'traffic:auto traffic:bad/dev traffic:eth0:0 traffic:pon0.41 traffic:br-lan traffic:eth2 resources resources',
		tiles: 'wifi bogus wifi temp',
		details: 'interfaces bogus interfaces'
	}));
	assert.equal(cleaned.topology, true);
	assert.deepEqual(cleaned.sections, ['topology', 'details', 'monitor', 'tiles']);
	assert.deepEqual(cleaned.monitor, [
		{ type: 'traffic', source: 'auto' },
		{ type: 'traffic', source: 'auto' },
		{ type: 'traffic', source: 'eth0:0' },
		{ type: 'traffic', source: 'pon0.41' },
		{ type: 'resources' }
	]);
	assert.deepEqual(cleaned.tiles, ['wifi', 'temp']);
	assert.deepEqual(cleaned.details, ['interfaces']);

	// Completely empty layout falls back to default
	assert.deepEqual(plain(L.normalize({ hero: '0', sections: 'monitor tiles details', monitor: 'none', tiles: 'none', details: 'none' })),
		plain(L.defaultLayout()));

	// Legacy carbon.traffic seeds the default layout when no custom layout exists
	const seeded = plain(L.defaultLayout('pon0'));
	assert.equal(seeded.monitor[0].source, 'pon0');
	assert.equal(L.isDefault(seeded), false);

	// Presets match structurally even when traffic sources differ
	const presets = L.presets();
	assert.deepEqual(Array.from(presets, (p) => p.id), ['default', 'wifi', 'multi']);
	const multi = plain(presets.find((p) => p.id === 'multi').layout);
	multi.monitor[1].source = 'wg0';
	assert.equal(L.matchPreset(multi), 'multi');
});

test('dashboard layout migrates legacy 3-section UCI configs by prepending topology', () => {
	const C = load();
	const L = C.dashboardLayout;
	const plain = (x) => JSON.parse(JSON.stringify(x));
	const legacy = plain(L.normalize({
		hero: '1',
		sections: 'tiles monitor details',
		monitor: 'resources',
		tiles: 'load',
		details: 'clients'
	}));
	assert.equal(legacy.topology, true);
	assert.deepEqual(legacy.sections, ['topology', 'tiles', 'monitor', 'details']);
	// Topology alone counts as an enabled panel
	const onlyTopo = plain(L.normalize({
		hero: '0',
		topology: '1',
		sections: 'topology monitor tiles details',
		monitor: 'none',
		tiles: 'none',
		details: 'none'
	}));
	assert.equal(onlyTopo.topology, true);
	assert.equal(onlyTopo.hero, false);
	assert.equal(L.countEnabled(onlyTopo), 1);
	// Legacy all-empty payload still falls back to default
	assert.deepEqual(
		plain(L.normalize({ hero: '0', sections: 'monitor tiles details', monitor: 'none', tiles: 'none', details: 'none' })),
		plain(L.defaultLayout())
	);
	// Explicit topology=0 with all other panels off also falls back to default
	assert.deepEqual(
		plain(L.normalize({ hero: '0', topology: '0', sections: 'topology monitor tiles details', monitor: 'none', tiles: 'none', details: 'none' })),
		plain(L.defaultLayout())
	);
});

test('dashboard auto-span packing guarantees balanced 12-column rows on desktop and mobile', () => {
	const C = load();
	const L = C.dashboardLayout;
	const plain = (x) => JSON.parse(JSON.stringify(x));
	const T = { type: 'traffic', source: 'auto' }, R = { type: 'resources' };

	assert.deepEqual(plain(L.monitorSpans([T, R])), [8, 4]);
	assert.deepEqual(plain(L.monitorSpans([R, T])), [4, 8]);
	assert.deepEqual(plain(L.monitorSpans([T, T])), [6, 6]);
	assert.deepEqual(plain(L.monitorSpans([T, T, R])), [6, 6, 12]);
	assert.deepEqual(plain(L.monitorSpans([R, T, T])), [4, 8, 12]);
	assert.deepEqual(plain(L.monitorSpans([T, R, T])), [8, 4, 12]);
	assert.deepEqual(plain(L.monitorSpans([T, T, T, R])), [6, 6, 8, 4]);
	assert.deepEqual(plain(L.monitorSpans([T, T, T, T, R])), [6, 6, 6, 6, 12]);
	assert.deepEqual(plain(L.monitorSpans([T])), [12]);
	assert.deepEqual(plain(L.monitorSpans([R])), [12]);

	assert.deepEqual(plain(L.tileSpans(0)), []);
	assert.deepEqual(plain(L.tileSpans(1)), [12]);
	assert.deepEqual(plain(L.tileSpans(2)), [6, 6]);
	assert.deepEqual(plain(L.tileSpans(3)), [4, 4, 4]);
	assert.deepEqual(plain(L.tileSpans(4)), [3, 3, 3, 3]);
	assert.deepEqual(plain(L.tileSpans(5)), [4, 4, 4, 6, 6]);
	assert.deepEqual(plain(L.tileSpans(6)), [4, 4, 4, 4, 4, 4]);

	assert.deepEqual(plain(L.detailSpans(['clients', 'wireless', 'interfaces'])), [12, 6, 6]);
	assert.deepEqual(plain(L.detailSpans(['clients', 'interfaces'])), [12, 12]);
	assert.deepEqual(plain(L.detailSpans(['wireless', 'interfaces', 'clients'])), [6, 6, 12]);
	assert.deepEqual(plain(L.detailSpans(['wireless', 'clients', 'interfaces'])), [12, 12, 12]);
	assert.deepEqual(plain(L.detailSpans(['wireless', 'interfaces'])), [6, 6]);
	assert.deepEqual(plain(L.detailSpans(['interfaces'])), [12]);
});

test('inline hero logo stays in sync with logo.svg and uses unique defs IDs per render', () => {
	const C = load();
	const first = C.logo();
	const second = C.logo();
	const file = fs.readFileSync('htdocs/luci-static/carbon/logo.svg', 'utf8').trim();
	const ids = (svg) => [...svg.matchAll(/\bid="([^"]+)"/g)].map((m) => m[1]);
	const refs = (svg) => [...svg.matchAll(/\burl\(#([^)]+)\)/g)].map((m) => m[1]);
	const normalize = (svg) => svg
		.replace(/^<svg\b[^>]*>/, '<svg>')
		.replace(/\bcb-(?:logo|h\d+)-/g, 'cb-x-');

	assert.ok(ids(first).length > 0, 'logo defines gradients/clipPaths');
	for (const ref of refs(first)) assert.ok(ids(first).includes(ref), `unresolved ref ${ref}`);
	assert.equal(new Set(ids(first)).size, ids(first).length, 'no duplicate IDs within one logo');
	for (const id of ids(first)) assert.ok(!ids(second).includes(id), `reused ID ${id} across renders`);
	assert.equal(normalize(first), normalize(file), 'inline hero logo matches logo.svg geometry');
});

test('loadStatus classifies 1-minute load relative to CPU core count', () => {
	const C = load();
	const plain = (x) => JSON.parse(JSON.stringify(x));
	assert.deepEqual(plain(C.loadStatus(0.0, 4)), { level: 'ok', label: 'Normal' });
	assert.deepEqual(plain(C.loadStatus(2.79, 4)), { level: 'ok', label: 'Normal' });
	assert.deepEqual(plain(C.loadStatus(2.8, 4)), { level: 'warn', label: 'Busy' });
	assert.deepEqual(plain(C.loadStatus(3.99, 4)), { level: 'warn', label: 'Busy' });
	assert.deepEqual(plain(C.loadStatus(4.0, 4)), { level: 'bad', label: 'High' });
	assert.deepEqual(plain(C.loadStatus(0.69, 1)), { level: 'ok', label: 'Normal' });
	assert.deepEqual(plain(C.loadStatus(0.7, 1)), { level: 'warn', label: 'Busy' });
	assert.deepEqual(plain(C.loadStatus(1.0, 1)), { level: 'bad', label: 'High' });
	assert.equal(C.loadStatus(0.5, 0), null, 'unknown cores must not guess a single core');
	assert.equal(C.loadStatus(0.5, null), null);
	assert.equal(C.loadStatus(-0.1, 4), null);
	assert.equal(C.loadStatus(NaN, 4), null);
});

test('wirelessSummary computes per-SSID band, bandwidth, encryption and deduplicated client counts', () => {
	const C = load();
	const plain = (x) => JSON.parse(JSON.stringify(x));
	const wireless = {
		radio0: {
			up: true,
			config: { band: '2g', channel: '6', htmode: 'HE40' },
			interfaces: [
				{ ifname: 'phy0-ap0', config: { mode: 'ap', ssid: 'Home', encryption: 'psk2+ccmp' } },
				{ ifname: 'phy0-ap1', config: { mode: 'ap', ssid: 'Guest', encryption: 'psk-mixed', disabled: true } },
				{ ifname: 'phy0-sta0', config: { mode: 'sta', ssid: 'Uplink' } }
			]
		},
		radio1: {
			up: true,
			config: { band: '5g', channel: '149', htmode: 'HE160' },
			interfaces: [
				{ ifname: 'phy1-ap0', config: { mode: 'ap', ssid: 'Home', encryption: 'sae-mixed' } },
				{ ifname: 'phy1-ap1', config: { mode: 'ap', ssid: '', encryption: 'owe' } }
			]
		},
		radio2: {
			up: true,
			config: { channel: '36', htmode: 'VHT80' },
			interfaces: [
				{ ifname: 'phy2-ap0', config: { mode: 'ap', ssid: 'Fallback5G', encryption: 'none' } }
			]
		}
	};
	const stations = [
		{ ifname: 'phy0-ap0', mac: 'AA:11:22:33:44:55' },
		{ ifname: 'phy0-ap0', mac: 'aa:11:22:33:44:55' },
		{ ifname: 'phy0-ap0', mac: '00:00:00:00:00:00' },
		{ ifname: 'phy1-ap0', mac: 'bb:11:22:33:44:55' },
		{ ifname: 'phy1-ap0', mac: 'cc:11:22:33:44:55' }
	];
	const res = plain(C.wirelessSummary(wireless, stations));
	assert.equal(res.totalClients, 3);
	assert.equal(res.rows.length, 5, 'non-AP sta interface excluded; dual-band same SSID stays separate');
	assert.deepEqual(res.rows[0], {
		radio: 'radio0', ifname: 'phy0-ap0', ssid: 'Home', hidden: false,
		band: '2.4 GHz', bandKey: '2g', channel: '6', width: '40 MHz', encryption: 'WPA2',
		meta: 'CH 6 · 40 MHz · WPA2', sub: '2.4 GHz · CH 6 · 40 MHz · WPA2', on: true, clients: 1
	});
	assert.equal(res.rows[1].ssid, 'Guest');
	assert.equal(res.rows[1].encryption, 'WPA/WPA2');
	assert.equal(res.rows[1].on, false);
	assert.equal(res.rows[1].clients, null, 'disabled AP does not report a client count');
	assert.equal(res.rows[2].ssid, 'Home');
	assert.equal(res.rows[2].band, '5 GHz');
	assert.equal(res.rows[2].bandKey, '5g');
	assert.equal(res.rows[2].width, '160 MHz');
	assert.equal(res.rows[2].encryption, 'WPA2/WPA3');
	assert.equal(res.rows[2].clients, 2);
	assert.equal(res.rows[3].hidden, true);
	assert.equal(res.rows[3].encryption, 'OWE');
	assert.equal(res.rows[3].clients, 0, 'active AP with no stations reports 0');
	assert.equal(res.rows[4].band, '5 GHz', 'numeric channel fallback infers 5 GHz');
	assert.equal(res.rows[4].meta, 'CH 36 · 80 MHz');
	assert.equal(res.rows[4].clients, 0);

	// Unavailable stations (null) keeps client counts unknown instead of showing false 0
	const unknown = plain(C.wirelessSummary(wireless, null));
	assert.equal(unknown.totalClients, null);
	assert.ok(unknown.rows.every((r) => r.clients === null));

	// OpenWrt HT40+/HT40-/VHT80+80/NOHT widths, case-insensitive band, and active-AP-only totalClients
	const edgeW = {
		radio0: {
			up: true,
			config: { band: '2G', channel: '6', htmode: 'HT40+' },
			interfaces: [
				{ ifname: 'phy0-ap0', config: { mode: 'ap', ssid: 'Plus40', encryption: 'psk2' } },
				{ ifname: 'phy0-ap1', config: { mode: 'ap', ssid: 'DisabledAP', encryption: 'psk2', disabled: true } },
				{ ifname: 'phy0-sta0', config: { mode: 'sta', ssid: 'ClientLink' } }
			]
		},
		radio1: {
			up: true,
			config: { band: '5g', channel: '36', htmode: 'VHT80+80' },
			interfaces: [
				{ ifname: 'phy1-ap0', config: { mode: 'ap', ssid: 'Dual80', encryption: 'sae' } }
			]
		},
		radio2: {
			up: true,
			config: { band: '2g', channel: '11', htmode: 'HT40-' },
			interfaces: [
				{ ifname: 'phy2-ap0', config: { mode: 'ap', ssid: 'Minus40', encryption: 'none' } }
			]
		},
		radio3: {
			up: true,
			config: { band: '2g', channel: '1', htmode: 'NOHT' },
			interfaces: [
				{ ifname: 'phy3-ap0', config: { mode: 'ap', ssid: 'Legacy', encryption: 'none' } }
			]
		}
	};
	const edgeRes = plain(C.wirelessSummary(edgeW, [
		{ ifname: 'phy0-ap0', mac: '11:22:33:44:55:01' },
		{ ifname: 'phy0-ap1', mac: '11:22:33:44:55:02' },
		{ ifname: 'phy0-sta0', mac: '11:22:33:44:55:03' },
		{ ifname: 'stale-if0', mac: '11:22:33:44:55:04' }
	]));
	assert.equal(edgeRes.rows[0].band, '2.4 GHz');
	assert.equal(edgeRes.rows[0].width, '40 MHz');
	assert.equal(edgeRes.rows[2].width, '80+80 MHz');
	assert.equal(edgeRes.rows[3].width, '40 MHz');
	assert.equal(edgeRes.rows[4].width, null);
	assert.equal(edgeRes.totalClients, 1, 'stations on disabled, non-AP or unmatched interfaces do not inflate totalClients');
	assert.equal(C.wirelessSummary(edgeW, []).totalClients, 0, 'empty station list reports 0 total clients');

	// Phicomm N1 / brcmfmac via luci-rpc getWirelessDevices: UCI disabled='0' strings and iwinfo runtime fields (#15)
	const n1W = {
		radio0: {
			up: true,
			disabled: false,
			config: { type: 'mac80211', channel: 'auto', disabled: '0' },
			iwinfo: { channel: 36, frequency: 5180, country: 'CN', hwmodes: ['a', 'b', 'g', 'n', 'ac'] },
			interfaces: [
				{
					section: 'default_radio0',
					ifname: 'wlan0',
					config: { mode: 'ap', disabled: '0' },
					iwinfo: {
						ssid: 'n1_5G', mode: 'Master', channel: 36, frequency: 5180,
						bssid: 'BA:27:EB:74:F2:6D',
						encryption: { enabled: 1, wpa: [2], authentication: ['psk'], ciphers: ['ccmp'] }
					}
				},
				{
					section: 'disabled_vif',
					ifname: 'wlan0-1',
					config: { mode: 'ap', ssid: 'n1_guest', disabled: '1' }
				},
				{
					section: 'client_vif',
					ifname: 'wlan0-sta',
					config: {},
					iwinfo: { ssid: 'Upstream', mode: 'Client', channel: 36, frequency: 5180 }
				}
			]
		},
		radio1: {
			up: true,
			config: { channel: 'auto' },
			interfaces: [
				{
					ifname: 'wlan1',
					config: { mode: 'Master', ssid: 'Band24', encryption: 'none' },
					iwinfo: { frequency: 2437, channel: 6, encryption: { enabled: 1, wpa: [2], authentication: ['psk'] } }
				},
				{
					ifname: 'wlan2',
					config: { ssid: 'Band6G' },
					iwinfo: { mode: 'Master', frequency: 5955, channel: 1, encryption: { enabled: 1, wpa: [2, 3], authentication: ['psk', 'sae'] } }
				}
			]
		}
	};
	const n1Res = plain(C.wirelessSummary(n1W, [{ ifname: 'wlan0', mac: '11:22:33:44:55:66' }]));
	assert.equal(n1Res.totalClients, 1);
	assert.equal(n1Res.rows.length, 4, 'iwinfo Client mode excluded while AP/Master rows kept');
	assert.deepEqual(n1Res.rows[0], {
		radio: 'radio0', ifname: 'wlan0', ssid: 'n1_5G', hidden: false,
		band: '5 GHz', bandKey: '5g', channel: '36', width: null, encryption: 'WPA2',
		meta: 'CH 36 · WPA2', sub: '5 GHz · CH 36 · WPA2', on: true, clients: 1
	});
	assert.equal(n1Res.rows[1].ssid, 'n1_guest');
	assert.equal(n1Res.rows[1].on, false, 'UCI string disabled="1" marks interface off');
	assert.equal(n1Res.rows[1].channel, null, 'disabled interface with auto radio channel does not invent an active channel');
	assert.equal(n1Res.rows[2].band, '2.4 GHz');
	assert.equal(n1Res.rows[2].channel, '6');
	assert.equal(n1Res.rows[2].encryption, null, 'explicit config encryption="none" stays open even if stale iwinfo object exists');
	assert.equal(n1Res.rows[3].band, '6 GHz');
	assert.equal(n1Res.rows[3].bandKey, '6g');
	assert.equal(n1Res.rows[3].encryption, 'WPA2/WPA3');

	// Review edge cases: hwmode ('11axg', '11n' on 5G, 'auto', '11ad'), channel='0', ap-wds, Master (VLAN), and stopped brcmfmac AP
	const reviewW = {
		radio0: {
			up: true,
			config: { hwmode: '11axg', channel: '6' },
			interfaces: [
				{ ifname: 'rax0', config: { mode: 'ap-wds', ssid: 'WDS-2G', encryption: 'psk2' } }
			]
		},
		radio1: {
			up: true,
			config: { hwmode: '11n', channel: '0' },
			iwinfo: { channel: 36 },
			interfaces: [
				{ ifname: 'wlan1', config: { ssid: 'VLAN-5G' }, iwinfo: { mode: 'Master (VLAN)', channel: 36, encryption: { enabled: 1, wpa: [3], authentication: ['sae'] } } }
			]
		},
		radio2: {
			up: false,
			config: { hwmode: 'auto', channel: 'auto' },
			interfaces: [
				{ ifname: 'wlan2', config: { ssid: 'StoppedBrcm', disabled: '1' }, iwinfo: { mode: 'Client', frequency: 5180 } }
			]
		},
		radio3: {
			up: true,
			config: { hwmode: '11ad' },
			interfaces: [
				{ ifname: 'wlan3', config: { mode: 'ap', ssid: 'Millimeter' } }
			]
		}
	};
	const reviewRes = plain(C.wirelessSummary(reviewW, []));
	assert.equal(reviewRes.rows.length, 4);
	assert.equal(reviewRes.rows[0].band, '2.4 GHz', '11axg is 2.4 GHz, not 5 GHz');
	assert.equal(reviewRes.rows[0].ssid, 'WDS-2G', 'ap-wds is retained as AP');
	assert.equal(reviewRes.rows[1].band, '5 GHz', '11n with channel=0 falls back to iwinfo channel 36 -> 5 GHz');
	assert.equal(reviewRes.rows[1].channel, '36');
	assert.equal(reviewRes.rows[1].encryption, 'WPA3');
	assert.equal(reviewRes.rows[2].ssid, 'StoppedBrcm', 'stopped brcmfmac AP with omitted config.mode is retained as Off');
	assert.equal(reviewRes.rows[2].on, false);
	assert.equal(reviewRes.rows[2].band, '5 GHz', 'iwinfo frequency takes precedence over hwmode="auto"');
	assert.equal(reviewRes.rows[3].band, '60 GHz', '11ad maps to 60 GHz');
});

test('simpleMenu validates paths, resolves defaults and opkg/package-manager aliases, normalizes and round-trips attributes', () => {
	const C = load();
	const M = C.simpleMenu;
	const plain = (v) => JSON.parse(JSON.stringify(v));

	for (const ok of ['status/overview', 'system/package-manager', 'services/ssr-plus', 'services/v2rayA', 'status/channel_analysis', 'services/luci.app', 'docker'])
		assert.equal(M.isValidPath(ok), true, ok);
	for (const bad of ['', null, 'none', 'logout', 'logout/sub', '../etc', 'status/..', '.hidden', 'status/.hidden', 'a/b/c', 'a b', 'a;b', 'a/b..c'])
		assert.equal(M.isValidPath(bad), false, String(bad));

	// Default resolves installed paths (24.10 opkg without Wi-Fi vs 25.x package-manager with Wi-Fi)
	const known24 = {
		'admin/status/overview': { path: 'admin/status/overview', title: 'Overview' },
		'admin/network/network': { path: 'admin/network/network', title: 'Interfaces' },
		'admin/system/opkg': { path: 'admin/system/opkg', title: 'Software' },
		'admin/system/carbon-update': { path: 'admin/system/carbon-update', title: 'Carbon Theme Settings' },
		'admin/system/admin': { path: 'admin/system/admin', title: 'Administration' },
		'admin/system/flash': { path: 'admin/system/flash', title: 'Backup / Flash Firmware' },
		'admin/system/reboot': { path: 'admin/system/reboot', title: 'Reboot' }
	};
	const def24 = plain(M.defaultConfig(known24, 'admin'));
	assert.deepEqual(def24, {
		common: ['status/overview', 'network/network'],
		system: ['system/opkg', 'system/carbon-update', 'system/admin', 'system/flash', 'system/reboot']
	});
	assert.equal(M.isDefault(def24, known24, 'admin'), true);
	assert.equal(M.isDefault({ common: ['status/overview'], system: def24.system }, known24, 'admin'), false);

	// Alias resolution: saved system/opkg resolves to system/package-manager after OpenWrt upgrade
	const known25 = Object.assign({}, known24, { 'admin/system/package-manager': { path: 'admin/system/package-manager', title: 'Software' } });
	delete known25['admin/system/opkg'];
	const resolved = M.resolvePath('system/opkg', known25, 'admin');
	assert.equal(resolved.path, 'admin/system/package-manager');
	assert.equal(resolved.builtin.icon, 'box');
	assert.equal(M.resolvePath('services/missing', known25, 'admin'), null);

	// Normalization deduplicates across groups (common wins), strips invalid tokens, enforces 32-item cap, falls back when empty
	const norm = plain(M.normalize({
		common: 'status/overview ../bad status/overview services/openclash logout',
		system: 'services/openclash system/reboot none'
	}));
	assert.deepEqual(norm, {
		common: ['status/overview', 'services/openclash'],
		system: ['system/reboot']
	});

	const many = Array.from({ length: 40 }, (_, i) => 'services/p' + i);
	const capped = M.normalize({ common: many, system: ['system/reboot'] });
	assert.equal(M.count(capped), 32);
	assert.equal(capped.system.length, 0);

	// Per-group 1024-byte cap matches backend UCI validation
	const longPaths = Array.from({ length: 20 }, (_, i) => 'services/' + 'a'.repeat(55) + i);
	const byteCapped = M.normalize({ common: longPaths, system: [] });
	assert.ok(M.serialize(byteCapped).common.length <= M.MAX_BYTES);
	assert.ok(byteCapped.common.length < 20);

	assert.deepEqual(plain(M.normalize({ common: 'none', system: 'none' })), plain(M.defaultConfig()));

	// Serialization & attribute parsing
	const attr = M.encodeAttr({ common: ['status/overview', 'services/openclash'], system: [] });
	assert.equal(attr, 'common=status/overview services/openclash;system=none');
	assert.deepEqual(plain(M.parseAttr(attr)), { common: ['status/overview', 'services/openclash'], system: [] });
	assert.equal(M.parseAttr(''), null);
	assert.equal(M.parseAttr('common=none;system=none'), null);
	assert.equal(M.parseAttr('common=../bad;system=logout'), null);
	assert.equal(M.parseAttr('bogus=status/overview'), null);
});

const topologySource = fs.readFileSync('htdocs/luci-static/carbon/topology.js', 'utf8');

function createDashboardEnv({ withTopology = true, reducedMotion = false } = {}) {
	let nowMs = 1000000;
	let timerId = 0;
	const timers = new Map();
	const docListeners = new Map();
	const navAssigned = [];
	const scrolled = [];
	const storage = new Map();
	const session = new Map();
	let hidden = false;

	const addMap = (map, k, fn) => {
		let set = map.get(k);
		if (!set) map.set(k, set = new Set());
		set.add(fn);
	};
	const delMap = (map, k, fn) => {
		const set = map.get(k);
		if (set) set.delete(fn);
	};

	const toCamel = (s) => s.replace(/-([a-z])/g, (_, c) => c.toUpperCase());
	const toKebab = (s) => s.replace(/[A-Z]/g, (c) => '-' + c.toLowerCase());

	function matchesSimple(el, sel) {
		if (!el || el.nodeType !== 1) return false;
		sel = sel.trim();
		if (sel.includes(',')) return sel.split(',').some((p) => matchesSimple(el, p));
		if (sel.startsWith(':scope > ')) sel = sel.slice(9).trim();
		const attrMatches = [...sel.matchAll(/\[([^\]=]+)(?:="([^"]*)")?\]/g)];
		const cleaned = sel.replace(/\[[^\]]+\]/g, '').replace(/:not\([^)]+\)/g, '');
		const classes = [...cleaned.matchAll(/\.([A-Za-z0-9_-]+)/g)].map((m) => m[1]);
		const tagMatch = /^([A-Za-z][A-Za-z0-9_-]*)/.exec(cleaned);
		if (tagMatch && el.tagName.toLowerCase() !== tagMatch[1].toLowerCase()) return false;
		for (const c of classes) if (!el.classList.contains(c)) return false;
		for (const m of attrMatches) {
			const val = el.getAttribute(m[1]);
			if (val == null) return false;
			if (m[2] !== undefined && val !== m[2]) return false;
		}
		return true;
	}

	function findAll(root, sel, out = []) {
		sel = sel.trim();
		if (sel.includes(',')) {
			const seen = new Set();
			sel.split(',').forEach((part) => findAll(root, part).forEach((el) => { if (!seen.has(el)) { seen.add(el); out.push(el); } }));
			return out;
		}
		if (sel.startsWith(':scope > ')) sel = sel.slice(9).trim();
		const parts = sel.split(/\s+/).filter(Boolean);
		if (parts.length > 1) {
			let cur = [root];
			for (const p of parts) {
				const next = [], seen = new Set();
				cur.forEach((node) => findAll(node, p).forEach((el) => { if (!seen.has(el)) { seen.add(el); next.push(el); } }));
				cur = next;
			}
			return cur;
		}
		for (const ch of root.childNodes) {
			if (ch.nodeType !== 1) continue;
			if (matchesSimple(ch, sel)) out.push(ch);
			findAll(ch, sel, out);
		}
		return out;
	}

	function makeText(s) {
		return { nodeType: 3, textContent: String(s), parentNode: null };
	}

	function makeEl(tag, ns) {
		const attrs = Object.create(null);
		const styleProps = Object.create(null);
		const listeners = new Map();
		let classes = [];
		let rawHtml = '';
		let textVal = '';
		const dataset = new Proxy({}, {
			get(_, prop) { return attrs['data-' + toKebab(String(prop))]; },
			set(_, prop, val) { attrs['data-' + toKebab(String(prop))] = String(val); return true; },
			deleteProperty(_, prop) { delete attrs['data-' + toKebab(String(prop))]; return true; }
		});
		const el = {
			nodeType: 1,
			tagName: ns ? String(tag) : String(tag || 'div').toUpperCase(),
			namespaceURI: ns || null,
			parentNode: null,
			childNodes: [],
			dataset,
			checked: false,
			disabled: false,
			title: '',
			clientWidth: 400,
			clientHeight: 160,
			offsetHeight: 200,
			offsetWidth: 400,
			offsetParent: {},
			scrollTop: 0,
			_connected: false,
			get firstChild() { return this.childNodes[0] || null; },
			get children() { return this.childNodes.filter((c) => c.nodeType === 1); },
			get isConnected() {
				let cur = this;
				while (cur) { if (cur._connected) return true; cur = cur.parentNode; }
				return false;
			},
			get className() { return classes.join(' '); },
			set className(v) { classes = String(v || '').trim().split(/\s+/).filter(Boolean); attrs.class = classes.join(' '); },
			classList: {
				add(...names) { names.forEach((n) => { if (n && !classes.includes(n)) classes.push(n); }); attrs.class = classes.join(' '); },
				remove(...names) { classes = classes.filter((c) => !names.includes(c)); attrs.class = classes.join(' '); },
				contains(n) { return classes.includes(n); },
				toggle(n, force) {
					const has = classes.includes(n);
					const next = force === undefined ? !has : !!force;
					if (next && !has) classes.push(n);
					else if (!next && has) classes = classes.filter((c) => c !== n);
					attrs.class = classes.join(' ');
					return next;
				}
			},
			style: {
				setProperty(k, v) { styleProps[k] = String(v); },
				getPropertyValue(k) { return styleProps[k] || ''; },
				removeProperty(k) { delete styleProps[k]; }
			},
			setAttribute(k, v) {
				const s = String(v);
				if (k === 'class') { el.className = s; return; }
				attrs[k] = s;
				if (k === 'title') el.title = s;
			},
			getAttribute(k) {
				if (k === 'class') return classes.join(' ');
				return Object.prototype.hasOwnProperty.call(attrs, k) ? attrs[k] : null;
			},
			removeAttribute(k) { delete attrs[k]; },
			appendChild(child) {
				if (!child) return child;
				if (child.parentNode) child.parentNode.removeChild(child);
				child.parentNode = el;
				el.childNodes.push(child);
				return child;
			},
			insertBefore(child, ref) {
				if (!child) return child;
				if (child.parentNode) child.parentNode.removeChild(child);
				child.parentNode = el;
				const idx = ref ? el.childNodes.indexOf(ref) : -1;
				if (idx < 0) el.childNodes.push(child);
				else el.childNodes.splice(idx, 0, child);
				return child;
			},
			removeChild(child) {
				const idx = el.childNodes.indexOf(child);
				if (idx >= 0) { el.childNodes.splice(idx, 1); child.parentNode = null; }
				return child;
			},
			remove() { if (el.parentNode) el.parentNode.removeChild(el); },
			get innerHTML() { return rawHtml; },
			set innerHTML(v) {
				rawHtml = String(v == null ? '' : v);
				textVal = '';
				el.childNodes.forEach((c) => { c.parentNode = null; });
				el.childNodes = [];
			},
			get textContent() {
				if (el.childNodes.length) return el.childNodes.map((c) => c.textContent || '').join('');
				return textVal;
			},
			set textContent(v) {
				textVal = String(v == null ? '' : v);
				rawHtml = '';
				el.childNodes.forEach((c) => { c.parentNode = null; });
				el.childNodes = [];
			},
			addEventListener(type, fn) { addMap(listeners, type, fn); },
			removeEventListener(type, fn) { delMap(listeners, type, fn); },
			dispatchEvent(evt) {
				const set = listeners.get(evt.type);
				if (set) Array.from(set).forEach((fn) => fn(evt));
			},
			click() { el.dispatchEvent({ type: 'click', target: el, preventDefault() {}, stopPropagation() {} }); },
			focus() {},
			scrollIntoView(opts) { scrolled.push({ el, opts }); },
			getBoundingClientRect() { return { left: 0, top: 0, right: 400, bottom: 160, width: 400, height: 160 }; },
			querySelector(sel) { return findAll(el, sel)[0] || null; },
			querySelectorAll(sel) { return findAll(el, sel); }
		};
		return el;
	}

	const body = makeEl('body');
	body._connected = true;
	const head = makeEl('head');
	head._connected = true;
	const docEl = makeEl('html');
	docEl._connected = true;
	docEl.setAttribute('lang', 'en');

	const fakeSetTimeout = (fn, ms) => {
		const id = ++timerId;
		timers.set(id, { fn, due: nowMs + Math.max(0, Number(ms) || 0) });
		return id;
	};
	const fakeClearTimeout = (id) => { timers.delete(id); };

	const FakeDate = class extends Date {
		static now() { return nowMs; }
	};

	const window = {
		localStorage: {
			getItem: (k) => (storage.has(k) ? storage.get(k) : null),
			setItem: (k, v) => { storage.set(k, String(v)); },
			removeItem: (k) => { storage.delete(k); }
		},
		sessionStorage: {
			getItem: (k) => (session.has(k) ? session.get(k) : null),
			setItem: (k, v) => { session.set(k, String(v)); },
			removeItem: (k) => { session.delete(k); }
		},
		matchMedia: (q) => ({
			matches: /prefers-reduced-motion:\s*reduce/.test(q) ? reducedMotion : false,
			addEventListener() {}, removeEventListener() {}
		}),
		addEventListener() {},
		removeEventListener() {},
		location: { hash: '', pathname: '/', search: '', assign: (u) => navAssigned.push(u) },
		scrollX: 0, scrollY: 0, scrollTo() {},
		requestAnimationFrame: (fn) => fakeSetTimeout(fn, 16),
		cancelAnimationFrame: fakeClearTimeout,
		getComputedStyle: () => ({ gridTemplateColumns: '400px 400px' }),
		atob: (b64) => Buffer.from(b64, 'base64').toString('latin1'),
		setTimeout: fakeSetTimeout,
		clearTimeout: fakeClearTimeout
	};

	const document = {
		currentScript: { src: '/luci-static/carbon/carbon.js?v=1.5.0' },
		documentElement: docEl,
		body,
		head,
		get hidden() { return hidden; },
		createElement: (tag) => makeEl(tag),
		createElementNS: (ns, tag) => makeEl(tag, ns),
		createTextNode: makeText,
		querySelector: (sel) => body.querySelector(sel),
		getElementById: () => null,
		addEventListener: (type, fn) => addMap(docListeners, type, fn),
		removeEventListener: (type, fn) => delMap(docListeners, type, fn)
	};

	const context = {
		window, document, navigator: { language: 'en' },
		Intl, Map, Set, WeakSet, Date: FakeDate,
		getComputedStyle: window.getComputedStyle,
		requestAnimationFrame: window.requestAnimationFrame,
		cancelAnimationFrame: window.cancelAnimationFrame,
		setTimeout: fakeSetTimeout, clearTimeout: fakeClearTimeout,
		console: { warn() {}, error() {}, log() {} }
	};
	vm.runInNewContext(source, context);
	if (withTopology) vm.runInNewContext(topologySource, context);

	const flush = async (n = 8) => {
		for (let i = 0; i < n; i++) await new Promise((r) => setImmediate(r));
	};
	const advance = async (ms) => {
		const target = nowMs + ms;
		while (true) {
			let nextId = null, nextDue = Infinity;
			for (const [id, entry] of timers.entries()) {
				if (entry.due <= target && entry.due < nextDue) { nextId = id; nextDue = entry.due; }
			}
			if (nextId == null) break;
			const entry = timers.get(nextId);
			timers.delete(nextId);
			nowMs = entry.due;
			entry.fn();
			await flush();
		}
		nowMs = target;
		await flush();
	};
	const setHidden = (val) => {
		hidden = !!val;
		const set = docListeners.get('visibilitychange');
		if (set) Array.from(set).forEach((fn) => fn({ type: 'visibilitychange' }));
	};

	return { C: window.Carbon, document, window, body, navAssigned, scrolled, flush, advance, setHidden, getNow: () => nowMs };
}

test('Dashboard.mount has zero hard dependency when topology.js is not loaded', async () => {
	const env = createDashboardEnv({ withTopology: false });
	const host = env.document.createElement('div');
	env.body.appendChild(host);
	let allDevCalls = 0, wiredCalls = 0, routeCalls = 0;
	const P = {
		board: () => Promise.resolve({ hostname: 'Router', model: 'TestBox' }),
		interfaces: () => Promise.resolve([{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }] }]),
		allDevices: () => { allDevCalls++; return Promise.resolve({}); },
		topologyWired: () => { wiredCalls++; return Promise.resolve({ hosts: [], crowded: false }); },
		topologyRoutes: () => { routeCalls++; return Promise.resolve({ routes: [] }); },
		devStats: () => Promise.resolve({ rx_bytes: 100, tx_bytes: 200 }),
		cpuStat: () => Promise.resolve('cpu  10 0 10 80 0 0 0 0\ncpu0 10 0 10 80 0 0 0 0'),
		info: () => Promise.resolve({ uptime: 120, load: [6553, 6553, 6553], memory: { total: 1000, free: 500 } })
	};
	const dash = env.C.Dashboard.mount(host, P, { urls: { network: '/net', wireless: '/wifi', devices: '/dhcp' } });
	await env.flush();
	assert.equal(dash.querySelector('.cb-topology'), null);
	assert.equal(allDevCalls, 0);
	assert.equal(wiredCalls, 0);
	assert.equal(routeCalls, 0);
});

test('Dashboard.mount wires topology, single-RPC allDevices reuse in fast(), and visibilitychange reset', async () => {
	const env = createDashboardEnv({ withTopology: true });
	const host = env.document.createElement('div');
	env.body.appendChild(host);
	let allDevCalls = 0;
	const devStatsCalls = [];
	let rxWan = 100000, txWan = 50000;
	const makeAllDevs = () => ({
		'pppoe-wan': { up: true, carrier: true, speed: '1000F', statistics: { rx_bytes: rxWan, tx_bytes: txWan } },
		'br-lan': { up: true, type: 'bridge', 'bridge-members': ['lan1', 'phy1-ap0'], macaddr: 'aa:00:00:00:00:01', statistics: { rx_bytes: 2000, tx_bytes: 3000 } },
		lan1: { up: true, devtype: 'dsa', carrier: true, speed: '1000F', statistics: { rx_bytes: 500, tx_bytes: 700 } },
		'phy1-ap0': { up: true, devtype: 'wlan', statistics: { rx_bytes: 400, tx_bytes: 800 } }
	});
	const P = {
		board: () => Promise.resolve({ hostname: 'CarbonBox', model: 'GL-MT6000' }),
		info: () => Promise.resolve({ uptime: 3600, load: [6553, 6553, 6553], memory: { total: 1000, free: 500 } }),
		cpuStat: () => Promise.resolve('cpu  10 0 10 80 0 0 0 0\ncpu0 10 0 10 80 0 0 0 0'),
		interfaces: () => Promise.resolve([
			{ interface: 'wan', up: true, proto: 'pppoe', device: 'eth1', l3_device: 'pppoe-wan', 'ipv4-address': [{ address: '203.0.113.5', mask: 32 }], route: [{ target: '0.0.0.0', mask: 0, nexthop: '203.0.113.1' }] },
			{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }] }
		]),
		allDevices: () => { allDevCalls++; return Promise.resolve(makeAllDevs()); },
		netDevices: () => Promise.resolve({ pon0: { name: 'pon0', up: true } }),
		devStats: (dev) => { devStatsCalls.push(dev); return Promise.resolve({ rx_bytes: 999, tx_bytes: 888 }); },
		topologyWired: () => Promise.resolve({
			hosts: [{ mac: 'e4:c7:67:12:7d:c4', port: 'lan1', bridge: 'br-lan', seen: 2 }],
			crowded: false
		}),
		topologyRoutes: () => Promise.resolve({ routes: [{ family: 4, dev: 'pppoe-wan', metric: 0 }] }),
		leases: () => Promise.resolve({
			dhcp_leases: [
				{ hostname: 'Workstation', ipaddr: '192.168.1.20', macaddr: 'e4:c7:67:12:7d:c4', expires: 3600 },
				{ hostname: 'Phone', ipaddr: '192.168.1.21', macaddr: 'a6:83:e7:2c:91:0f', expires: 3600 }
			]
		}),
		wireless: () => Promise.resolve({
			radio1: { up: true, config: { band: '5g', channel: '36', htmode: 'HE80' }, interfaces: [{ ifname: 'phy1-ap0', config: { mode: 'ap', ssid: 'Home-5G', encryption: 'sae' } }] }
		}),
		stations: () => Promise.resolve([{ ifname: 'phy1-ap0', mac: 'a6:83:e7:2c:91:0f', signal: -48 }]),
		neighbors: () => Promise.resolve('IP address HW type Flags HW address Mask Device\n192.168.1.20 0x1 0x2 e4:c7:67:12:7d:c4 * br-lan')
	};

	const dash = env.C.Dashboard.mount(host, P, {
		urls: { network: '/net', wireless: '/wifi', devices: '/dhcp' },
		dashboardAttr: 'hero=1;topology=1;sections=topology monitor details;monitor=traffic:auto traffic:pon0 resources;tiles=none;details=clients'
	});
	await env.flush();

	const topoEl = dash.querySelector('.cb-topology');
	assert.ok(topoEl, 'topology panel is rendered');
	assert.equal(topoEl.querySelector('.cb-topo-count').textContent, '2');
	assert.ok(topoEl.querySelector('.cb-topo-wired').textContent.includes('lan1'), 'DSA port from FDB appears in topology');

	// fast() ran after slow(): pppoe-wan reused allDevices(), pon0 (absent from allDevices) fell back to devStats()
	assert.equal(devStatsCalls.includes('pppoe-wan'), false, 'traffic card in allDevices must not duplicate devStats RPC');
	assert.equal(devStatsCalls.includes('pon0'), true, 'traffic card absent from allDevices falls back to devStats');

	const callsBeforeTick = allDevCalls;
	rxWan += 200000;
	txWan += 100000;
	await env.advance(2000);
	assert.equal(allDevCalls, callsBeforeTick + 1, 'fast() calls allDevices once per 2s tick');
	assert.match(topoEl.querySelector('.cb-topo-dn').textContent, /KB\/s/, 'topology rate capsule updates from allDevices delta');

	// visibilitychange resets rate baseline so returning after hiding does not spike
	env.setHidden(true);
	rxWan += 5000000;
	env.setHidden(false);
	await env.advance(2000);
	assert.equal(topoEl.querySelector('.cb-topo-dn').textContent, '↓ —', 'first tick after unhide establishes fresh baseline');
});

test('Dashboard.mount backs off topology backend for 60s on ubus denied/not-found without failing slow()', async () => {
	const env = createDashboardEnv({ withTopology: true });
	const host = env.document.createElement('div');
	env.body.appendChild(host);
	let wiredCalls = 0, routeCalls = 0;
	let failBackend = true;
	const P = {
		board: () => Promise.resolve({ hostname: 'OldRouter', model: 'ModelX' }),
		interfaces: () => Promise.resolve([
			{ interface: 'wan', up: true, proto: 'dhcp', device: 'eth1', l3_device: 'eth1', 'ipv4-address': [{ address: '10.0.0.2', mask: 24 }], route: [{ target: '0.0.0.0', mask: 0, nexthop: '10.0.0.1' }] },
			{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }] }
		]),
		allDevices: () => Promise.resolve({
			eth1: { up: true, carrier: true, speed: '1000F', statistics: { rx_bytes: 100, tx_bytes: 100 } },
			'br-lan': { up: true, type: 'bridge', 'bridge-members': ['lan1'] },
			lan1: { up: true, devtype: 'dsa', carrier: true, speed: '1000F', statistics: { rx_bytes: 0, tx_bytes: 0 } }
		}),
		topologyWired: () => {
			wiredCalls++;
			return failBackend
				? Promise.reject(new Error('RPC call to luci.carbon_topology/wired failed with ubus code 6: Access denied'))
				: Promise.resolve({ hosts: [{ mac: 'e4:c7:67:12:7d:c4', port: 'lan1', bridge: 'br-lan', seen: 1 }], crowded: false });
		},
		topologyRoutes: () => {
			routeCalls++;
			return failBackend
				? Promise.reject(Object.assign(new Error('not found'), { code: 4 }))
				: Promise.resolve({ routes: [{ family: 4, dev: 'eth1', metric: 0 }] });
		},
		leases: () => Promise.resolve({ dhcp_leases: [{ hostname: 'PC', ipaddr: '192.168.1.20', macaddr: 'e4:c7:67:12:7d:c4', expires: 3600 }] }),
		wireless: () => Promise.resolve({}),
		neighbors: () => Promise.resolve('')
	};

	const dash = env.C.Dashboard.mount(host, P, {
		dashboardAttr: 'hero=0;topology=1;sections=topology details;monitor=none;tiles=none;details=clients'
	});
	await env.flush();

	assert.equal(wiredCalls, 1);
	assert.equal(routeCalls, 1);
	assert.equal(dash.querySelector('.cb-clients .cb-count').textContent, '1', 'slow() still finishes rendering clients');

	// Within 60s backoff, subsequent 10s slow() ticks do NOT re-call topology backend
	await env.advance(50000);
	assert.equal(wiredCalls, 1, 'no retry during 60s backoff');
	assert.equal(routeCalls, 1, 'no retry during 60s backoff');

	// At 60s backoff expiry, next slow() retries once and succeeds
	failBackend = false;
	await env.advance(10000);
	assert.equal(wiredCalls, 2, 'retries after 60s backoff');
	assert.equal(routeCalls, 2, 'retries after 60s backoff');
	assert.ok(dash.querySelector('.cb-topo-wired').textContent.includes('lan1'));
});

test('Dashboard.mount filters clients from topology clicks, supports zero-match reset, and navigates when clients card hidden', async () => {
	const env = createDashboardEnv({ withTopology: true, reducedMotion: false });
	const host = env.document.createElement('div');
	env.body.appendChild(host);
	const P = {
		board: () => Promise.resolve({ hostname: 'Home', model: 'Router' }),
		interfaces: () => Promise.resolve([
			{ interface: 'wan', up: true, proto: 'dhcp', device: 'eth1', l3_device: 'eth1', 'ipv4-address': [{ address: '203.0.113.2', mask: 24 }], route: [{ target: '0.0.0.0', mask: 0, nexthop: '203.0.113.1' }] },
			{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }] }
		]),
		allDevices: () => Promise.resolve({
			eth1: { up: true, carrier: true, speed: '1000F', statistics: { rx_bytes: 100, tx_bytes: 100 } },
			'br-lan': { up: true, type: 'bridge', 'bridge-members': ['lan1', 'lan2', 'phy1-ap0', 'phy1-ap1'] },
			lan1: { up: true, devtype: 'dsa', carrier: true, speed: '1000F', statistics: { rx_bytes: 0, tx_bytes: 0 } },
			lan2: { up: true, devtype: 'dsa', carrier: true, speed: '1000F', statistics: { rx_bytes: 0, tx_bytes: 0 } }
		}),
		topologyWired: () => Promise.resolve({
			hosts: [
				{ mac: 'e4:c7:67:12:7d:c4', port: 'lan1', bridge: 'br-lan', seen: 1 },
				{ mac: '00:11:32:aa:bb:cc', port: 'lan2', bridge: 'br-lan', seen: 1 }
			],
			crowded: false
		}),
		topologyRoutes: () => Promise.resolve({ routes: [{ family: 4, dev: 'eth1', metric: 0 }] }),
		leases: () => Promise.resolve({
			dhcp_leases: [
				{ hostname: 'Desktop', ipaddr: '192.168.1.10', macaddr: 'e4:c7:67:12:7d:c4', expires: 3600 },
				{ hostname: 'NAS', ipaddr: '192.168.1.11', macaddr: '00:11:32:aa:bb:cc', expires: 3600 },
				{ hostname: 'Phone', ipaddr: '192.168.1.20', macaddr: 'a6:83:e7:2c:91:0f', expires: 3600 }
			]
		}),
		wireless: () => Promise.resolve({
			radio1: {
				up: true, config: { band: '5g', channel: '36', htmode: 'HE80' },
				interfaces: [
					{ ifname: 'phy1-ap0', config: { mode: 'ap', ssid: 'Home-5G', encryption: 'sae' } },
					{ ifname: 'phy1-ap1', config: { mode: 'ap', ssid: 'Guest-5G', encryption: 'sae' } }
				]
			}
		}),
		stations: () => Promise.resolve([{ ifname: 'phy1-ap0', mac: 'a6:83:e7:2c:91:0f', signal: -48 }]),
		neighbors: () => Promise.resolve('')
	};

	const dash = env.C.Dashboard.mount(host, P, {
		urls: { network: '/net', wireless: '/wifi', devices: '/dhcp' },
		dashboardAttr: 'hero=0;topology=1;sections=topology details;monitor=none;tiles=none;details=clients'
	});
	await env.flush();

	const clients = dash.querySelector('.cb-clients');
	assert.equal(clients.querySelector('.cb-count').textContent, '3');
	assert.equal(clients.querySelector('.cb-filter-bar').classList.contains('hidden'), true);

	// Click SSID row (Home-5G -> 1 device)
	const ssidRows = dash.querySelectorAll('.cb-topo-radio .cb-topo-row');
	ssidRows[0].click();
	assert.equal(clients.querySelector('.cb-filter-bar').classList.contains('hidden'), false);
	assert.equal(clients.querySelector('.cb-filter-chip-text').textContent, 'Home-5G · 5 GHz');
	assert.equal(clients.querySelector('.cb-count').textContent, '1 / 3');
	assert.equal(clients.querySelectorAll('.cb-list li').length, 1);
	assert.equal(clients.classList.contains('cb-card-flash'), true);
	assert.ok(env.scrolled.length >= 1);

	// Click empty SSID row (Guest-5G -> 0 / 3 with empty-match button)
	ssidRows[1].click();
	assert.equal(clients.querySelector('.cb-count').textContent, '0 / 3');
	assert.ok(clients.querySelector('.cb-empty').textContent.includes('No matching devices'));
	clients.querySelector('.cb-empty button').click();
	assert.equal(clients.querySelector('.cb-filter-bar').classList.contains('hidden'), true);
	assert.equal(clients.querySelector('.cb-count').textContent, '3');

	// Click wired port row (lan1 -> 1 / 3)
	const portRows = dash.querySelectorAll('.cb-topo-wired .cb-topo-row');
	portRows[0].click();
	assert.equal(clients.querySelector('.cb-filter-chip-text').textContent, 'lan1');
	assert.equal(clients.querySelector('.cb-count').textContent, '1 / 3');
	assert.ok(clients.querySelector('.cb-list').textContent.includes('Desktop'));

	// Click filter chip to clear
	clients.querySelector('.cb-filter-chip').click();
	assert.equal(clients.querySelector('.cb-filter-bar').classList.contains('hidden'), true);
	assert.equal(clients.querySelector('.cb-count').textContent, '3');

	// Click wired head (both lan1 + lan2 -> 2 / 3)
	dash.querySelector('.cb-topo-wired-head').click();
	assert.equal(clients.querySelector('.cb-count').textContent, '2 / 3');

	// When clients card is not in layout, clicking topology filter navigates to urls.devices
	const host2 = env.document.createElement('div');
	env.body.appendChild(host2);
	const dash2 = env.C.Dashboard.mount(host2, P, {
		urls: { network: '/net', wireless: '/wifi', devices: '/dhcp' },
		dashboardAttr: 'hero=0;topology=1;sections=topology;monitor=none;tiles=none;details=none'
	});
	await env.flush();
	dash2.querySelector('.cb-topo-wired-head').click();
	assert.deepEqual(env.navAssigned, ['/dhcp']);
});

test('Customizer drawer toggles Network topology, enforces non-empty guard, and destroys TopologyPanel cleanly', async () => {
	const env = createDashboardEnv({ withTopology: true });
	const host = env.document.createElement('div');
	env.body.appendChild(host);
	let destroyedCount = 0;
	const origDestroy = env.C.TopologyPanel.prototype.destroy;
	env.C.TopologyPanel.prototype.destroy = function () {
		destroyedCount++;
		return origDestroy.call(this);
	};
	const P = {
		board: () => Promise.resolve({ hostname: 'Home', model: 'Router' }),
		interfaces: () => Promise.resolve([{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }] }]),
		leases: () => Promise.resolve({ dhcp_leases: [] }),
		wireless: () => Promise.resolve({}),
		neighbors: () => Promise.resolve('')
	};

	const dash = env.C.Dashboard.mount(host, P, {
		dashboardAttr: 'hero=1;topology=1;sections=topology monitor tiles details;monitor=none;tiles=none;details=none'
	});
	await env.flush();
	assert.ok(dash.querySelector('.cb-topology'), 'topology rendered initially');

	host._cbCustomize();
	const topoRow = env.body.querySelector('[data-row-key="topology"]');
	assert.ok(topoRow, 'customizer shows Network topology row');
	const topoSwitch = topoRow.querySelector('input');
	assert.equal(topoSwitch.checked, true);
	assert.equal(topoSwitch.disabled, false);

	// Toggle topology off -> TopologyPanel.destroy() called and card removed
	topoSwitch.checked = false;
	topoSwitch.dispatchEvent({ type: 'change' });
	assert.equal(destroyedCount, 1, 'turning topology off destroys TopologyPanel');
	assert.equal(dash.querySelector('.cb-topology'), null);

	// Hero is now the only remaining panel -> its switch must be disabled
	assert.equal(env.body.querySelector('[data-row-key="hero"] input').disabled, true);

	// Toggle topology back on and turn hero off -> topology switch becomes disabled (non-empty guard)
	const topoSwitch2 = env.body.querySelector('[data-row-key="topology"] input');
	topoSwitch2.checked = true;
	topoSwitch2.dispatchEvent({ type: 'change' });
	assert.ok(dash.querySelector('.cb-topology'), 'topology restored');

	const heroSwitch = env.body.querySelector('[data-row-key="hero"] input');
	heroSwitch.checked = false;
	heroSwitch.dispatchEvent({ type: 'change' });
	assert.equal(env.body.querySelector('[data-row-key="topology"] input').disabled, true, 'cannot disable topology when it is the last visible panel');
});

test('sub-second out-of-band fast() preserves topology rates while counter reset clears them', async () => {
	const env = createDashboardEnv({ withTopology: true });
	const host = env.document.createElement('div');
	env.body.appendChild(host);
	let rxWan = 100000, txWan = 50000;
	const P = {
		board: () => Promise.resolve({ hostname: 'Home', model: 'Router' }),
		info: () => Promise.resolve({ uptime: 600, load: [6553, 6553, 6553], memory: { total: 1000, free: 500 } }),
		cpuStat: () => Promise.resolve('cpu  10 0 10 80 0 0 0 0\ncpu0 10 0 10 80 0 0 0 0'),
		interfaces: () => Promise.resolve([
			{ interface: 'wan', up: true, proto: 'pppoe', device: 'eth1', l3_device: 'pppoe-wan', 'ipv4-address': [{ address: '203.0.113.5', mask: 32 }], route: [{ target: '0.0.0.0', mask: 0, nexthop: '203.0.113.1' }] },
			{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }] }
		]),
		allDevices: () => Promise.resolve({
			'pppoe-wan': { up: true, carrier: true, speed: '1000F', statistics: { rx_bytes: rxWan, tx_bytes: txWan } },
			'br-lan': { up: true, type: 'bridge', 'bridge-members': ['lan1'], statistics: { rx_bytes: 0, tx_bytes: 0 } }
		}),
		leases: () => Promise.resolve({ dhcp_leases: [] }),
		wireless: () => Promise.resolve({}),
		neighbors: () => Promise.resolve('')
	};

	const dash = env.C.Dashboard.mount(host, P, {
		dashboardAttr: 'hero=0;topology=1;sections=topology monitor;monitor=traffic:auto;tiles=none;details=none'
	});
	await env.flush();

	rxWan += 200000;
	txWan += 100000;
	await env.advance(2000);
	const beforeRate = dash.querySelector('.cb-topo-dn').textContent;
	assert.match(beforeRate, /KB\/s/, 'initial 2s tick produces a live rate');

	// Advance 300ms (< 1s) and trigger out-of-band fast() by switching traffic card dropdown to br-lan
	await env.advance(300);
	dash.querySelector('.cb-traffic-select').click();
	const opts = env.body.querySelectorAll('[role="option"]');
	const lanOpt = opts.find((o) => o.textContent.includes('br-lan'));
	assert.ok(lanOpt, 'br-lan option available in traffic dropdown');
	lanOpt.click();
	await env.flush();
	assert.equal(dash.querySelector('.cb-topo-dn').textContent, beforeRate, 'sub-second fast() preserves existing topology rate');

	// Counter reset on a normal >= 1s tick must clear the rate
	rxWan = 500;
	txWan = 500;
	await env.advance(2000);
	assert.equal(dash.querySelector('.cb-topo-dn').textContent, '↓ —', 'counter reset clears stale topology rate');
});

test('visibilitychange immediately clears topology rates and discards in-flight pre-hide allDevices()', async () => {
	const env = createDashboardEnv({ withTopology: true });
	const host = env.document.createElement('div');
	env.body.appendChild(host);
	let rxWan = 100000, txWan = 50000;
	let deferNext = false;
	let resolveDeferred = null;
	const snapshot = () => ({
		'pppoe-wan': { up: true, carrier: true, speed: '1000F', statistics: { rx_bytes: rxWan, tx_bytes: txWan } },
		'br-lan': { up: true, type: 'bridge', 'bridge-members': ['lan1'], statistics: { rx_bytes: 0, tx_bytes: 0 } }
	});
	const P = {
		board: () => Promise.resolve({ hostname: 'Home', model: 'Router' }),
		interfaces: () => Promise.resolve([
			{ interface: 'wan', up: true, proto: 'pppoe', device: 'eth1', l3_device: 'pppoe-wan', 'ipv4-address': [{ address: '203.0.113.5', mask: 32 }], route: [{ target: '0.0.0.0', mask: 0, nexthop: '203.0.113.1' }] },
			{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }] }
		]),
		allDevices: () => {
			if (deferNext) {
				deferNext = false;
				return new Promise((resolve) => { resolveDeferred = resolve; });
			}
			return Promise.resolve(snapshot());
		},
		leases: () => Promise.resolve({ dhcp_leases: [] }),
		wireless: () => Promise.resolve({}),
		neighbors: () => Promise.resolve('')
	};

	const dash = env.C.Dashboard.mount(host, P, {
		dashboardAttr: 'hero=0;topology=1;sections=topology;monitor=none;tiles=none;details=none'
	});
	await env.flush();

	rxWan += 200000;
	txWan += 100000;
	await env.advance(2000);
	assert.match(dash.querySelector('.cb-topo-dn').textContent, /KB\/s/, 'live rate established before hide');

	// Start an in-flight allDevices() call before hiding the tab
	const stalePreHide = snapshot();
	deferNext = true;
	await env.advance(2000);
	assert.equal(typeof resolveDeferred, 'function', 'pre-hide allDevices() is in flight');

	// Hiding must immediately clear displayed rates in DOM
	env.setHidden(true);
	assert.equal(dash.querySelector('.cb-topo-dn').textContent, '↓ —', 'visibilitychange clears rendered topology rate immediately');

	// Unhide and resolve the stale pre-hide promise; it must NOT seed topoPrevDevs
	env.setHidden(false);
	resolveDeferred(stalePreHide);
	await env.flush();
	assert.equal(dash.querySelector('.cb-topo-dn').textContent, '↓ —', 'stale pre-hide response does not restore rates');

	// 1st post-unhide fast() tick establishes baseline only (huge counter jump must not produce spike)
	rxWan += 5000000;
	txWan += 2000000;
	await env.advance(2000);
	assert.equal(dash.querySelector('.cb-topo-dn').textContent, '↓ —', '1st post-unhide tick establishes fresh baseline without using stale pre-hide counters');

	// 2nd post-unhide fast() tick recovers live rate cleanly
	rxWan += 200000;
	txWan += 100000;
	await env.advance(2000);
	assert.match(dash.querySelector('.cb-topo-dn').textContent, /KB\/s/, '2nd post-unhide tick recovers live topology rate');
});

test('toggling topology OFF clears clientFilter and stale backend state, and toggling back ON restores port filtering', async () => {
	const env = createDashboardEnv({ withTopology: true });
	const host = env.document.createElement('div');
	env.body.appendChild(host);
	let wiredCalls = 0, allDevCalls = 0;
	const P = {
		board: () => Promise.resolve({ hostname: 'Home', model: 'Router' }),
		interfaces: () => Promise.resolve([
			{ interface: 'wan', up: true, proto: 'dhcp', device: 'eth1', l3_device: 'eth1', 'ipv4-address': [{ address: '203.0.113.2', mask: 24 }], route: [{ target: '0.0.0.0', mask: 0, nexthop: '203.0.113.1' }] },
			{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }] }
		]),
		allDevices: () => {
			allDevCalls++;
			return Promise.resolve({
				eth1: { up: true, carrier: true, speed: '1000F', statistics: { rx_bytes: 1000, tx_bytes: 1000 } },
				'br-lan': { up: true, type: 'bridge', 'bridge-members': ['lan1'], statistics: { rx_bytes: 1000, tx_bytes: 1000 } },
				lan1: { up: true, devtype: 'dsa', carrier: true, speed: '1000F', statistics: { rx_bytes: 500, tx_bytes: 500 } }
			});
		},
		topologyWired: () => {
			wiredCalls++;
			return Promise.resolve({
				hosts: [{ mac: 'e4:c7:67:12:7d:c4', port: 'lan1', bridge: 'br-lan', seen: 1 }],
				crowded: false
			});
		},
		topologyRoutes: () => Promise.resolve({ routes: [{ family: 4, dev: 'eth1', metric: 0 }] }),
		leases: () => Promise.resolve({
			dhcp_leases: [
				{ hostname: 'Desktop', ipaddr: '192.168.1.10', macaddr: 'e4:c7:67:12:7d:c4', expires: 3600 },
				{ hostname: 'Other', ipaddr: '192.168.1.11', macaddr: '00:11:32:aa:bb:cc', expires: 3600 }
			]
		}),
		wireless: () => Promise.resolve({}),
		neighbors: () => Promise.resolve('')
	};

	const dash = env.C.Dashboard.mount(host, P, {
		dashboardAttr: 'hero=1;topology=1;sections=topology details;monitor=none;tiles=none;details=clients'
	});
	await env.flush();

	// Apply wired port filter from topology
	dash.querySelector('.cb-topo-wired .cb-topo-row').click();
	const clients = dash.querySelector('.cb-clients');
	assert.equal(clients.querySelector('.cb-count').textContent, '1 / 2');
	assert.equal(clients.querySelector('.cb-filter-chip').getAttribute('aria-label'), 'Clear filter: lan1');

	// Toggle topology OFF via customizer -> clientFilter must clear immediately
	host._cbCustomize();
	const topoOff = env.body.querySelector('[data-row-key="topology"] input');
	topoOff.checked = false;
	topoOff.dispatchEvent({ type: 'change' });
	await env.flush();
	assert.equal(dash.querySelector('.cb-clients .cb-filter-bar').classList.contains('hidden'), true, 'removing topology clears active clientFilter');
	assert.equal(dash.querySelector('.cb-clients .cb-count').textContent, '2');

	// Run slow() + fast() ticks while topology is OFF -> no topology calls
	const wiredWhileOff = wiredCalls;
	const allDevWhileOff = allDevCalls;
	await env.advance(10000);
	assert.equal(wiredCalls, wiredWhileOff, 'slow() does not poll topologyWired while topology is OFF');
	assert.equal(allDevCalls, allDevWhileOff, 'fast() does not poll allDevices while topology is OFF');

	// Toggle topology back ON -> must trigger fresh fetches and restore d.port filtering
	const topoOn = env.body.querySelector('[data-row-key="topology"] input');
	topoOn.checked = true;
	topoOn.dispatchEvent({ type: 'change' });
	await env.flush();
	assert.ok(wiredCalls > wiredWhileOff, 're-enabling topology triggers fresh topologyWired fetch');
	assert.ok(allDevCalls > allDevWhileOff, 're-enabling topology triggers fresh allDevices fetch');

	dash.querySelector('.cb-topo-wired .cb-topo-row').click();
	assert.equal(dash.querySelector('.cb-clients .cb-count').textContent, '1 / 2', 'wired port filter matches expected device after re-enable');
});

test('Customizer hides topology section, guards last visible panel, and bounds move buttons when topology.js is not loaded', async () => {
	const env = createDashboardEnv({ withTopology: false });
	const host = env.document.createElement('div');
	env.body.appendChild(host);
	const P = {
		board: () => Promise.resolve({ hostname: 'Router', model: 'TestBox' }),
		interfaces: () => Promise.resolve([{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }] }])
	};

	env.C.Dashboard.mount(host, P, {
		dashboardAttr: 'hero=1;topology=1;sections=topology monitor tiles details;monitor=none;tiles=none;details=none'
	});
	await env.flush();

	host._cbCustomize();
	assert.equal(!!env.body.querySelector('[data-sec-key="topology"]'), false, 'topology section hidden when topology.js is not loaded');
	assert.equal(env.body.querySelector('[data-row-key="hero"] input').disabled, true, 'cannot disable last visible card when topology is unavailable');

	const groups = env.body.querySelectorAll('[data-sec-key]');
	assert.deepEqual(groups.map((g) => g.getAttribute('data-sec-key')), ['monitor', 'tiles', 'details']);
	assert.equal(groups[0].querySelector('.cbi-button-up').disabled, true, 'first visible section move-up is disabled');
	assert.equal(groups[0].querySelector('.cbi-button-down').disabled, false, 'first visible section move-down is enabled');
	assert.equal(groups[2].querySelector('.cbi-button-down').disabled, true, 'last visible section move-down is disabled');

	// Moving first visible section down swaps it below tiles in one click
	groups[0].querySelector('.cbi-button-down').click();
	const reordered = env.body.querySelectorAll('[data-sec-key]').map((g) => g.getAttribute('data-sec-key'));
	assert.deepEqual(reordered, ['tiles', 'monitor', 'details']);
});

test('mergeDevices ignores null/empty fdbPorts and radio filter supports showAll expansion while filtered', async () => {
	const env = createDashboardEnv({ withTopology: true });
	// Phantom device guard in mergeDevices
	const emptyFdb = env.C.mergeDevices({
		fdbPorts: [
			{ mac: '11:22:33:44:55:66', port: null },
			{ mac: '22:33:44:55:66:77', port: '' },
			null
		]
	});
	assert.deepEqual(Array.from(emptyFdb), [], 'fdbPorts without a port do not create phantom devices');

	const host = env.document.createElement('div');
	env.body.appendChild(host);
	const wifiLeases = [];
	const stations = [];
	for (let i = 1; i <= 15; i++) {
		const hex = i.toString(16).padStart(2, '0');
		const mac = 'aa:bb:cc:dd:ee:' + hex;
		wifiLeases.push({ hostname: 'WiFiDev-' + i, ipaddr: '192.168.1.' + (100 + i), macaddr: mac, expires: 3600 });
		stations.push({ ifname: i <= 8 ? 'phy1-ap0' : 'phy1-ap1', mac, signal: -50 });
	}
	const wiredLeases = [
		{ hostname: 'Wired-1', ipaddr: '192.168.1.10', macaddr: 'e4:c7:67:12:7d:01', expires: 3600 },
		{ hostname: 'Wired-2', ipaddr: '192.168.1.11', macaddr: 'e4:c7:67:12:7d:02', expires: 3600 }
	];
	const P = {
		board: () => Promise.resolve({ hostname: 'Home', model: 'Router' }),
		interfaces: () => Promise.resolve([
			{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }] }
		]),
		allDevices: () => Promise.resolve({ 'br-lan': { up: true, type: 'bridge', 'bridge-members': ['phy1-ap0', 'phy1-ap1'] } }),
		leases: () => Promise.resolve({ dhcp_leases: wiredLeases.concat(wifiLeases) }),
		wireless: () => Promise.resolve({
			radio1: {
				up: true, config: { band: '5g', channel: '36', htmode: 'HE80' },
				interfaces: [
					{ ifname: 'phy1-ap0', config: { mode: 'ap', ssid: 'Home-5G', encryption: 'sae' } },
					{ ifname: 'phy1-ap1', config: { mode: 'ap', ssid: 'Guest-5G', encryption: 'sae' } }
				]
			}
		}),
		stations: () => Promise.resolve(stations),
		neighbors: () => Promise.resolve('')
	};

	const dash = env.C.Dashboard.mount(host, P, {
		dashboardAttr: 'hero=0;topology=1;sections=topology details;monitor=none;tiles=none;details=clients'
	});
	await env.flush();

	// Click radio1 header -> filters across both phy1-ap0 and phy1-ap1 (15 / 17)
	dash.querySelector('.cb-topo-radio .cb-topo-branch-head').click();
	const clients = dash.querySelector('.cb-clients');
	assert.equal(clients.querySelector('.cb-count').textContent, '15 / 17');
	assert.equal(clients.querySelector('.cb-filter-chip').getAttribute('aria-label'), 'Clear filter: 5 GHz');
	assert.equal(clients.querySelectorAll('.cb-list li').length, 12, 'filtered list collapses at desktop 12-item threshold');
	assert.equal(clients.querySelector('.cb-more').classList.contains('hidden'), false);
	assert.equal(clients.querySelector('.cb-more').textContent, 'Show all 15 devices');

	// Expanding showAll shows all 15 filtered devices (still excluding the 2 wired devices)
	clients.querySelector('.cb-more').click();
	assert.equal(clients.querySelectorAll('.cb-list li').length, 15);
	assert.equal(clients.querySelector('.cb-more').textContent, 'Show less');
});

test('Dashboard.mount passes unfiltered ARP gwMac to topologyModel.build() for bridged WAN uplinks', async () => {
	const env = createDashboardEnv({ withTopology: true });
	const host = env.document.createElement('div');
	env.body.appendChild(host);
	const P = {
		board: () => Promise.resolve({ hostname: 'BridgedWanBox', model: 'Router' }),
		interfaces: () => Promise.resolve([
			{
				interface: 'wan', up: true, proto: 'dhcp', device: 'br-wan', l3_device: 'br-wan',
				'ipv4-address': [{ address: '203.0.113.20', mask: 24 }],
				route: [{ target: '0.0.0.0', mask: 0, nexthop: '203.0.113.1' }]
			},
			{
				interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan',
				'ipv4-address': [{ address: '192.168.1.1', mask: 24 }]
			}
		]),
		allDevices: () => Promise.resolve({
			'br-wan': { up: true, type: 'bridge', 'bridge-members': ['wan1', 'wan2'] },
			wan1: { up: true, devtype: 'dsa', carrier: true, speed: '1000F' },
			wan2: { up: true, devtype: 'dsa', carrier: true, speed: '2500F' },
			'br-lan': { up: true, type: 'bridge', 'bridge-members': ['lan1'] },
			lan1: { up: true, devtype: 'dsa', carrier: true, speed: '1000F' }
		}),
		topologyWired: () => Promise.resolve({
			hosts: [
				{ mac: 'cc:dd:ee:ff:00:01', port: 'wan2', bridge: 'br-wan', seen: 1 },
				{ mac: 'e4:c7:67:12:7d:01', port: 'lan1', bridge: 'br-lan', seen: 2 }
			],
			crowded: false
		}),
		topologyRoutes: () => Promise.resolve({ routes: [{ family: 4, dev: 'br-wan', metric: 0 }] }),
		leases: () => Promise.resolve({
			dhcp_leases: [{ hostname: 'Desktop', ipaddr: '192.168.1.10', macaddr: 'e4:c7:67:12:7d:01', expires: 3600 }]
		}),
		wireless: () => Promise.resolve({}),
		neighbors: () => Promise.resolve(
			'IP address HW type Flags HW address Mask Device\n' +
			'203.0.113.1 0x1 0x2 cc:dd:ee:ff:00:01 * br-wan\n' +
			'192.168.1.10 0x1 0x2 e4:c7:67:12:7d:01 * br-lan\n'
		)
	};

	const dash = env.C.Dashboard.mount(host, P, {
		dashboardAttr: 'hero=0;topology=1;sections=topology details;monitor=none;tiles=none;details=clients'
	});
	await env.flush();

	const linkMeta = dash.querySelector('.cb-topo-link-meta').textContent;
	assert.equal(linkMeta, 'wan2 · 2.5G FD', `bridged WAN gateway MAC resolves wan2 dev and speed (got: ${linkMeta})`);
});

test('Dashboard.mount decouples slow topologyWired RPC from overview loading, devices, CPU and traffic polling', async () => {
	const env = createDashboardEnv({ withTopology: true });
	const host = env.document.createElement('div');
	env.body.appendChild(host);
	let resolveWired = null;
	let cpuCalls = 0, allDevCalls = 0, wiredCalls = 0;
	let rxWan = 100000, txWan = 50000;
	let failNextWired = false;
	const P = {
		board: () => Promise.resolve({ hostname: 'FastOverview', model: 'Router' }),
		info: () => Promise.resolve({ uptime: 600, load: [6553, 6553, 6553], memory: { total: 1000, free: 500 } }),
		cpuStat: () => { cpuCalls++; return Promise.resolve('cpu  10 0 10 80 0 0 0 0\ncpu0 10 0 10 80 0 0 0 0'); },
		interfaces: () => Promise.resolve([
			{ interface: 'wan', up: true, proto: 'dhcp', device: 'eth1', l3_device: 'eth1', 'ipv4-address': [{ address: '203.0.113.5', mask: 24 }], route: [{ target: '0.0.0.0', mask: 0, nexthop: '203.0.113.1' }] },
			{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }] }
		]),
		allDevices: () => {
			allDevCalls++;
			return Promise.resolve({
				eth1: { up: true, carrier: true, speed: '1000F', statistics: { rx_bytes: rxWan, tx_bytes: txWan } },
				'br-lan': { up: true, type: 'bridge', 'bridge-members': ['lan1'] },
				lan1: { up: true, devtype: 'dsa', carrier: true, speed: '1000F', statistics: { rx_bytes: 0, tx_bytes: 0 } }
			});
		},
		topologyWired: () => {
			wiredCalls++;
			if (wiredCalls === 1) return new Promise((resolve) => { resolveWired = resolve; });
			if (failNextWired) return Promise.reject(new Error('Request timed out'));
			return Promise.resolve({
				hosts: [{ mac: 'e4:c7:67:12:7d:c4', port: 'lan1', bridge: 'br-lan', seen: 1 }],
				crowded: false
			});
		},
		topologyRoutes: () => Promise.resolve({ routes: [{ family: 4, dev: 'eth1', metric: 0 }] }),
		leases: () => Promise.resolve({
			dhcp_leases: [{ hostname: 'Desktop', ipaddr: '192.168.1.10', macaddr: 'e4:c7:67:12:7d:c4', expires: 3600 }]
		}),
		wireless: () => Promise.resolve({}),
		neighbors: () => Promise.resolve('')
	};

	const dash = env.C.Dashboard.mount(host, P, {
		dashboardAttr: 'hero=0;topology=1;sections=topology monitor details;monitor=traffic:auto resources;tiles=none;details=clients'
	});
	await env.flush();

	// While topologyWired is STILL hanging: clients rendered, CPU + traffic fast() already started, topology shows degraded aggregate mode
	assert.equal(typeof resolveWired, 'function', 'initial topologyWired is still pending');
	assert.equal(dash.querySelector('.cb-clients .cb-count').textContent, '1', 'discovered devices render immediately without waiting for topologyWired');
	assert.ok(cpuCalls >= 1, 'CPU polling starts immediately without waiting for topologyWired');
	assert.ok(dash.querySelector('.cb-topology'), 'topology renders immediately in degraded mode');
	assert.equal(dash.querySelectorAll('.cb-topo-wired .cb-topo-row').length, 0, 'degraded aggregate mode before FDB arrives');

	// Advance 2s (and another 2s) while topologyWired still hangs -> fast() keeps ticking live traffic & CPU
	const cpuBefore = cpuCalls, devBefore = allDevCalls;
	rxWan += 200000;
	txWan += 100000;
	await env.advance(2000);
	assert.ok(cpuCalls > cpuBefore, 'CPU polling continues ticking while topologyWired hangs');
	assert.ok(allDevCalls > devBefore, 'traffic allDevices polling continues ticking while topologyWired hangs');
	assert.match(dash.querySelector('.cb-topo-dn').textContent, /KB\/s/, 'topology live uplink rates work while FDB is still pending');

	rxWan += 200000;
	txWan += 100000;
	await env.advance(2000);
	assert.match(dash.querySelector('.cb-topo-dn').textContent, /KB\/s/, 'subsequent 2s ticks keep updating live rates while FDB hangs');

	// Release slow topologyWired -> topology upgrades smoothly to per-port mode and port filter works
	resolveWired({
		hosts: [{ mac: 'e4:c7:67:12:7d:c4', port: 'lan1', bridge: 'br-lan', seen: 2 }],
		crowded: false
	});
	await env.flush();
	assert.equal(dash.querySelectorAll('.cb-topo-wired .cb-topo-row').length, 1, 'per-port wired row appears once topologyWired resolves');
	dash.querySelector('.cb-topo-wired .cb-topo-row').click();
	assert.equal(dash.querySelector('.cb-clients .cb-count').textContent, '1 / 1', 'port filter works after late FDB merge');

	// Transient timeout on subsequent poll degrades cleanly back to aggregate mode without breaking clients, then recovers on next 10s poll
	failNextWired = true;
	await env.advance(10000);
	assert.equal(wiredCalls, 2);
	assert.equal(dash.querySelectorAll('.cb-topo-wired .cb-topo-row').length, 0, 'transient failure degrades topology to aggregate mode');
	dash.querySelector('.cb-filter-chip').click();
	assert.equal(dash.querySelector('.cb-clients .cb-count').textContent, '1', 'clients remain intact after transient topology failure');

	failNextWired = false;
	await env.advance(10000);
	assert.equal(wiredCalls, 3, 'transient failure retries on next 10s poll without 60s backoff');
	assert.equal(dash.querySelectorAll('.cb-topo-wired .cb-topo-row').length, 1, 'per-port wired mode recovers after transient failure');
});

test('Dashboard.mount matches primary bridged WAN gateway by nexthop/device when backup gateway appears first in ARP', async () => {
	const env = createDashboardEnv({ withTopology: true });
	const host = env.document.createElement('div');
	env.body.appendChild(host);
	const P = {
		board: () => Promise.resolve({ hostname: 'MultiWanBridge', model: 'Router' }),
		interfaces: () => Promise.resolve([
			{
				interface: 'wan', up: true, proto: 'dhcp', device: 'br-wan', l3_device: 'br-wan', metric: 10,
				'ipv4-address': [{ address: '203.0.113.20', mask: 24 }],
				route: [{ target: '0.0.0.0', mask: 0, nexthop: '203.0.113.1', metric: 10 }]
			},
			{
				interface: 'wan2', up: true, proto: 'dhcp', device: 'eth2', l3_device: 'eth2', metric: 20,
				'ipv4-address': [{ address: '198.51.100.20', mask: 24 }],
				route: [{ target: '0.0.0.0', mask: 0, nexthop: '198.51.100.1', metric: 20 }]
			},
			{
				interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan',
				'ipv4-address': [{ address: '192.168.1.1', mask: 24 }]
			}
		]),
		allDevices: () => Promise.resolve({
			'br-wan': { up: true, type: 'bridge', 'bridge-members': ['wan1', 'wan2'] },
			wan1: { up: true, devtype: 'dsa', carrier: true, speed: '1000F' },
			wan2: { up: true, devtype: 'dsa', carrier: true, speed: '2500F' },
			eth2: { up: true, devtype: 'ethernet', carrier: true, speed: '1000F' },
			'br-lan': { up: true, type: 'bridge', 'bridge-members': ['lan1'] },
			lan1: { up: true, devtype: 'dsa', carrier: true, speed: '1000F' }
		}),
		topologyWired: () => Promise.resolve({
			hosts: [
				{ mac: 'aa:aa:aa:aa:aa:01', port: 'wan2', bridge: 'br-wan', seen: 1 },
				{ mac: 'cc:cc:cc:cc:cc:03', port: 'wan2', bridge: 'br-wan', seen: 2 },
				{ mac: 'e4:c7:67:12:7d:01', port: 'lan1', bridge: 'br-lan', seen: 2 }
			],
			crowded: false
		}),
		topologyRoutes: () => Promise.resolve({ routes: [{ family: 4, dev: 'br-wan', metric: 10 }] }),
		leases: () => Promise.resolve({
			dhcp_leases: [{ hostname: 'Desktop', ipaddr: '192.168.1.10', macaddr: 'e4:c7:67:12:7d:01', expires: 3600 }]
		}),
		wireless: () => Promise.resolve({}),
		// Backup gateway (198.51.100.1 on eth2) appears BEFORE primary gateway (203.0.113.1 on br-wan)
		neighbors: () => Promise.resolve(
			'IP address HW type Flags HW address Mask Device\n' +
			'198.51.100.1 0x1 0x2 bb:bb:bb:bb:bb:02 * eth2\n' +
			'203.0.113.1 0x1 0x2 aa:aa:aa:aa:aa:01 * br-wan\n' +
			'192.168.1.10 0x1 0x2 e4:c7:67:12:7d:01 * br-lan\n'
		)
	};

	const dash = env.C.Dashboard.mount(host, P, {
		dashboardAttr: 'hero=0;topology=1;sections=topology details;monitor=none;tiles=none;details=clients'
	});
	await env.flush();

	assert.equal(dash.querySelector('.cb-topo-link-meta').textContent, 'wan2 · 2.5G FD', 'primary bridged WAN resolves wan2 despite backup gateway appearing first in ARP');
	assert.equal(dash.querySelector('.cb-clients .cb-count').textContent, '1', 'neither primary gateway nor upstream host on wan2 leaks into local clients');
	assert.equal(dash.querySelector('.cb-topo-count').textContent, '1');
	const portNames = dash.querySelectorAll('.cb-topo-wired .cb-topo-row-name').map((el) => el.textContent);
	assert.deepEqual(portNames, ['lan1'], 'only local LAN port lan1 appears in wired branch');
});

test('Dashboard wired filter stays aligned with topology count across DSA, swconfig, crowded, no-backend and routed LAN modes', async () => {
	async function mountAndClickWired(P) {
		const env = createDashboardEnv({ withTopology: true });
		const host = env.document.createElement('div');
		env.body.appendChild(host);
		const dash = env.C.Dashboard.mount(host, P, {
			dashboardAttr: 'hero=0;topology=1;sections=topology details;monitor=none;tiles=none;details=clients'
		});
		await env.flush();
		dash.querySelector('.cb-topo-wired-head').click();
		return {
			topoBadge: dash.querySelector('.cb-topo-count').textContent,
			wiredCount: dash.querySelector('.cb-topo-wired .cb-topo-count-btn').textContent,
			filteredCount: dash.querySelector('.cb-clients .cb-count').textContent,
			listText: dash.querySelector('.cb-clients .cb-list').textContent
		};
	}

	const baseIfs = [
		{ interface: 'wan', up: true, proto: 'dhcp', device: 'wan', l3_device: 'wan', route: [{ target: '0.0.0.0', mask: 0, nexthop: '203.0.113.1' }] },
		{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }] }
	];
	const baseLeases = {
		dhcp_leases: [
			{ hostname: 'Desktop', ipaddr: '192.168.1.10', macaddr: 'e4:c7:67:12:7d:01', expires: 3600 },
			{ hostname: 'DepartedPhone', ipaddr: '192.168.1.11', macaddr: 'e4:c7:67:12:7d:02', expires: 3600 }
		]
	};

	// 1. Bridged DSA with an offline DHCP lease -> only attached Desktop matches
	const dsa = await mountAndClickWired({
		board: () => Promise.resolve({ hostname: 'DSA', model: 'Router' }),
		interfaces: () => Promise.resolve(baseIfs),
		allDevices: () => Promise.resolve({
			wan: { up: true, devtype: 'dsa', carrier: true, speed: '1000F' },
			'br-lan': { up: true, type: 'bridge', 'bridge-members': ['lan1', 'lan2'] },
			lan1: { up: true, devtype: 'dsa', carrier: true, speed: '1000F' },
			lan2: { up: true, devtype: 'dsa', carrier: false }
		}),
		topologyWired: () => Promise.resolve({
			hosts: [{ mac: 'e4:c7:67:12:7d:01', port: 'lan1', bridge: 'br-lan', seen: 2 }],
			crowded: false
		}),
		topologyRoutes: () => Promise.resolve({ routes: [{ family: 4, dev: 'wan', metric: 0 }] }),
		leases: () => Promise.resolve(baseLeases),
		wireless: () => Promise.resolve({}),
		neighbors: () => Promise.resolve('')
	});
	assert.equal(dsa.topoBadge, '1');
	assert.equal(dsa.wiredCount, '1 device ›');
	assert.equal(dsa.filteredCount, '1 / 2');
	assert.ok(dsa.listText.includes('Desktop') && !dsa.listText.includes('DepartedPhone'));

	// 2. swconfig shared switch port (d.port is null on clients) -> still matches attached Desktop and excludes offline lease
	const sw = await mountAndClickWired({
		board: () => Promise.resolve({ hostname: 'Swconfig', model: 'Router' }),
		interfaces: () => Promise.resolve(baseIfs),
		allDevices: () => Promise.resolve({
			wan: { up: true, devtype: 'vlan', carrier: true, speed: '1000F' },
			'br-lan': { up: true, type: 'bridge', 'bridge-members': ['eth0.1'] },
			'eth0.1': { up: true, devtype: 'vlan', carrier: true }
		}),
		topologyWired: () => Promise.resolve({
			hosts: [{ mac: 'e4:c7:67:12:7d:01', port: 'eth0.1', bridge: 'br-lan', seen: 2 }],
			crowded: false,
			switches: { 'eth0.1': { name: 'switch0', vlan: 1, ports: [{ num: 1 }, { num: 2 }] } }
		}),
		topologyRoutes: () => Promise.resolve({ routes: [{ family: 4, dev: 'wan', metric: 0 }] }),
		leases: () => Promise.resolve(baseLeases),
		wireless: () => Promise.resolve({}),
		neighbors: () => Promise.resolve('')
	});
	assert.equal(sw.topoBadge, '1');
	assert.equal(sw.wiredCount, '1 device ›');
	assert.equal(sw.filteredCount, '1 / 2', 'swconfig wired filter still lists attached client despite null d.port');
	assert.ok(sw.listText.includes('Desktop') && !sw.listText.includes('DepartedPhone'));

	// 3. Crowded FDB fallback -> matches all non-Wi-Fi non-gateway devices instead of returning 0
	const crowded = await mountAndClickWired({
		board: () => Promise.resolve({ hostname: 'Crowded', model: 'Router' }),
		interfaces: () => Promise.resolve(baseIfs),
		allDevices: () => Promise.resolve({
			wan: { up: true, devtype: 'dsa', carrier: true, speed: '1000F' },
			'br-lan': { up: true, type: 'bridge', 'bridge-members': ['lan1'] },
			lan1: { up: true, devtype: 'dsa', carrier: true, speed: '1000F' }
		}),
		topologyWired: () => Promise.resolve({ hosts: [], crowded: true }),
		topologyRoutes: () => Promise.resolve({ routes: [{ family: 4, dev: 'wan', metric: 0 }] }),
		leases: () => Promise.resolve(baseLeases),
		wireless: () => Promise.resolve({}),
		neighbors: () => Promise.resolve('')
	});
	assert.equal(crowded.topoBadge, '2');
	assert.equal(crowded.wiredCount, '2 devices ›');
	assert.equal(crowded.filteredCount, '2 / 2', 'crowded FDB keeps wired filter aligned with aggregate count');

	// 4. Missing topologyWired backend -> degrades to aggregate count and matches all non-Wi-Fi non-gateway clients
	const noBackend = await mountAndClickWired({
		board: () => Promise.resolve({ hostname: 'NoBackend', model: 'Router' }),
		interfaces: () => Promise.resolve(baseIfs),
		allDevices: () => Promise.resolve({
			wan: { up: true, devtype: 'dsa', carrier: true, speed: '1000F' },
			'br-lan': { up: true, type: 'bridge', 'bridge-members': ['lan1'] },
			lan1: { up: true, devtype: 'dsa', carrier: true, speed: '1000F' }
		}),
		topologyWired: () => Promise.reject(new Error('ubus code 4')),
		topologyRoutes: () => Promise.reject(new Error('ubus code 4')),
		leases: () => Promise.resolve(baseLeases),
		wireless: () => Promise.resolve({}),
		neighbors: () => Promise.resolve('')
	});
	assert.equal(noBackend.topoBadge, '2');
	assert.equal(noBackend.wiredCount, '2 devices ›');
	assert.equal(noBackend.filteredCount, '2 / 2', 'missing backend keeps wired filter aligned with aggregate count');

	// 5. Non-bridged routed LAN (empty AF_BRIDGE FDB) -> keeps wired clients in count and filter
	const routed = await mountAndClickWired({
		board: () => Promise.resolve({ hostname: 'Routed', model: 'x86' }),
		interfaces: () => Promise.resolve([
			{ interface: 'wan', up: true, proto: 'dhcp', device: 'eth0', l3_device: 'eth0', route: [{ target: '0.0.0.0', mask: 0, nexthop: '203.0.113.1' }] },
			{ interface: 'lan', up: true, proto: 'static', device: 'eth1', l3_device: 'eth1', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }] }
		]),
		allDevices: () => Promise.resolve({
			eth0: { up: true, devtype: 'ethernet', carrier: true, speed: '1000F', 'link-supported': ['1000baseT/Full'] },
			eth1: { up: true, devtype: 'ethernet', carrier: true, speed: '1000F', 'link-supported': ['1000baseT/Full'] }
		}),
		topologyWired: () => Promise.resolve({ hosts: [], crowded: false }),
		topologyRoutes: () => Promise.resolve({ routes: [{ family: 4, dev: 'eth0', metric: 0 }] }),
		leases: () => Promise.resolve(baseLeases),
		wireless: () => Promise.resolve({}),
		neighbors: () => Promise.resolve('')
	});
	assert.equal(routed.topoBadge, '2');
	assert.equal(routed.wiredCount, '2 devices ›');
	assert.equal(routed.filteredCount, '2 / 2', 'non-bridged LAN keeps wired clients in both count and filter');

	// 6. Bridged DSA with only a Wi-Fi client and an offline lease (no wired link) -> badge 1, Wired 0, filter 0 / 2
	const zeroWired = await mountAndClickWired({
		board: () => Promise.resolve({ hostname: 'AX3000T', model: 'Xiaomi AX3000T' }),
		interfaces: () => Promise.resolve(baseIfs),
		allDevices: () => Promise.resolve({
			wan: { up: true, devtype: 'dsa', carrier: true, speed: '1000F' },
			'br-lan': { up: true, type: 'bridge', 'bridge-members': ['lan2', 'lan3', 'phy1-ap0'] },
			lan2: { up: false, devtype: 'dsa', carrier: false },
			lan3: { up: false, devtype: 'dsa', carrier: false }
		}),
		topologyWired: () => Promise.resolve({
			hosts: [{ mac: 'e4:c7:67:12:7d:01', port: 'phy1-ap0', bridge: 'br-lan', seen: 1 }],
			crowded: false
		}),
		topologyRoutes: () => Promise.resolve({ routes: [{ family: 4, dev: 'wan', metric: 0 }] }),
		leases: () => Promise.resolve(baseLeases),
		wireless: () => Promise.resolve({
			radio1: {
				up: true, config: { band: '5g', channel: '36', htmode: 'HE80' },
				interfaces: [{ ifname: 'phy1-ap0', config: { mode: 'ap', ssid: 'Home-5G', encryption: 'sae' } }]
			}
		}),
		stations: () => Promise.resolve([{ ifname: 'phy1-ap0', mac: 'e4:c7:67:12:7d:01', signal: -48 }]),
		neighbors: () => Promise.resolve('')
	});
	assert.equal(zeroWired.topoBadge, '1');
	assert.equal(zeroWired.wiredCount, '0 devices ›');
	assert.equal(zeroWired.filteredCount, '0 / 2');
});

test('renderNav scrolls only #topmenu without scrollIntoView and preserves scrollTop per mode', () => {
	const env = createDashboardEnv({ withTopology: false });
	const { C, document, window } = env;
	const nav = document.createElement('nav');
	nav.clientHeight = 200;
	nav.clientTop = 0;
	nav.scrollHeight = 600;
	nav.getBoundingClientRect = () => ({ left: 0, top: 100, right: 260, bottom: 300, width: 260, height: 200 });
	document.getElementById = (id) => id === 'topmenu' ? nav : null;

	const node = (path, title, children = []) => ({
		name: path.split('/').pop(), path, title, url: '/' + path, children
	});
	const categories = [
		node('admin/status', 'Status', [node('admin/status/overview', 'Overview')]),
		node('admin/services', 'Services', [
			node('admin/services/a', 'Service A'),
			node('admin/services/b', 'Service B'),
			node('admin/services/c', 'Service C')
		])
	];

	/* Assign deterministic vertical positions relative to nav.scrollTop whenever items are created. */
	const origCreate = document.createElement;
	const itemTops = {
		'/admin/status/overview': 20,
		'/admin/services/a': 240,
		'/admin/services/b': 340,
		'/admin/services/c': 440
	};
	document.createElement = (tag) => {
		const el = origCreate(tag);
		if (tag === 'a') {
			el.getBoundingClientRect = () => {
				const href = el.getAttribute('href');
				const y = itemTops[href];
				if (y == null) return { left: 0, top: 0, right: 200, bottom: 34, width: 200, height: 34 };
				const top = 100 + y - nav.scrollTop;
				return { left: 0, top, right: 240, bottom: top + 34, width: 240, height: 34 };
			};
		}
		return el;
	};

	C.mode.set('pro');
	/* 1. Active item below the fold scrolls only nav.scrollTop (never scrollIntoView). */
	C.renderNav({ root: 'admin', activePath: ['admin', 'services', 'b'], categories, url: (p) => '/' + p });
	assert.equal(env.scrolled.length, 0, 'renderNav must not call Element.scrollIntoView');
	assert.equal(nav.scrollTop, 174, 'scrolls nav just enough to align bottom of active item (340 + 34 - 200)');

	/* 2. User scrolls to 260 and navigates to another visible item: scrollTop is restored with zero jump. */
	nav.scrollTop = 260;
	nav.dispatchEvent({ type: 'scroll', target: nav });
	assert.equal(window.sessionStorage.getItem('carbon.navScroll.pro'), '260');

	C.renderNav({ root: 'admin', activePath: ['admin', 'services', 'b'], categories, url: (p) => '/' + p });
	assert.equal(env.scrolled.length, 0);
	assert.equal(nav.scrollTop, 260, 'keeps saved scrollTop when active item is already in view');

	/* 3. Navigating to an item above the restored scrollTop scrolls nav up to reveal it. */
	C.renderNav({ root: 'admin', activePath: ['admin', 'status', 'overview'], categories, url: (p) => '/' + p });
	assert.equal(env.scrolled.length, 0);
	assert.equal(nav.scrollTop, 20, 'aligns top of active item when above restored scrollTop');

	/* 4. Switching to Simple mode uses its own scroll slot without clobbering Pro scrollTop. */
	nav.scrollTop = 260;
	nav.dispatchEvent({ type: 'scroll', target: nav });
	C.mode.set('simple');
	C.renderNav({ root: 'admin', activePath: ['admin', 'status', 'overview'], categories, url: (p) => '/' + p });
	assert.equal(nav.scrollTop, 0);
	assert.equal(window.sessionStorage.getItem('carbon.navScroll.pro'), '260');
});

test('deviceNames validates MACs, UTF-8 names, types, 256-entry cap and local persistence', async () => {
	const mem = new Map();
	const C = load({
		storage: {
			getItem: (k) => (mem.has(k) ? mem.get(k) : null),
			setItem: (k, v) => mem.set(k, String(v)),
			removeItem: (k) => mem.delete(k)
		}
	});
	const DN = C.deviceNames;
	const plain = (v) => JSON.parse(JSON.stringify(v));

	// MAC normalization: unicast formats allowed, zero/broadcast/multicast rejected
	assert.equal(DN.normMac('AA:BB:CC:DD:EE:FF'), 'aa:bb:cc:dd:ee:ff');
	assert.equal(DN.normMac('02-11-22-33-44-55'), '02:11:22:33:44:55');
	assert.equal(DN.normMac('0211.2233.4455'), '02:11:22:33:44:55');
	assert.equal(DN.normMac('021122334455'), '02:11:22:33:44:55');
	assert.equal(DN.isPrivateMac('02:11:22:33:44:55'), true);
	assert.equal(DN.isPrivateMac('00:11:22:33:44:55'), false);
	assert.equal(DN.normMac('00:00:00:00:00:00'), null);
	assert.equal(DN.normMac('ff:ff:ff:ff:ff:ff'), null);
	assert.equal(DN.normMac('01:00:5e:00:00:01'), null);
	assert.equal(DN.normMac('not-a-mac'), null);

	// Name validation: Unicode space collapse, CJK + emoji code points, forbidden controls/bidi/surrogates
	assert.deepEqual(plain(DN.validateName('  客厅\u3000Apple   TV  ')), { ok: true, value: '客厅 Apple TV' });
	assert.deepEqual(plain(DN.validateName('   ')), { ok: true, value: '' });
	assert.deepEqual(plain(DN.validateName(null)), { ok: true, value: '' });
	assert.deepEqual(plain(DN.validateName('中'.repeat(48))), { ok: true, value: '中'.repeat(48) });
	assert.equal(DN.validateName('中'.repeat(49)).error, 'name_too_long');
	assert.equal(DN.validateName('😀'.repeat(48)).ok, true);
	assert.equal(DN.validateName('😀'.repeat(49)).error, 'name_too_long');
	assert.equal(DN.validateName('bad\nname').error, 'invalid_name');
	assert.equal(DN.validateName('bad\tname').error, 'invalid_name');
	assert.equal(DN.validateName('bad\u202ename').error, 'invalid_name');
	assert.equal(DN.validateName('bad\u200bname').error, 'invalid_name');
	assert.equal(DN.validateName('\ud800').error, 'invalid_name');
	assert.equal(DN.validateName(123).error, 'invalid_name');

	// Type validation
	assert.deepEqual(plain(DN.validateType('')), { ok: true, value: '' });
	assert.deepEqual(plain(DN.validateType('auto')), { ok: true, value: '' });
	assert.deepEqual(plain(DN.validateType('nas')), { ok: true, value: 'nas' });
	assert.equal(DN.validateType('spaceship').error, 'invalid_type');

	// normalizeMap drops invalid entries and caps at 256
	const raw = { 'bad': { name: 'x' }, '01:00:5e:00:00:01': { name: 'mc' }, '02:00:00:00:00:00': { name: '' } };
	for (let i = 0; i < 270; i++) {
		const mac = `02:00:00:00:${((i >> 8) & 0xff).toString(16).padStart(2, '0')}:${(i & 0xff).toString(16).padStart(2, '0')}`;
		raw[mac] = { name: `Dev ${i}`, type: i % 2 ? 'iot' : '' };
	}
	const norm = DN.normalizeMap(raw);
	assert.equal(DN.count(norm), 256);

	// Local persistence round-trip: save, update icon-only, delete, reset
	await DN.saveEntry('02-aa-bb-cc-dd-ee', '客厅电视', 'tv');
	assert.deepEqual(plain(DN.getEntry('02:aa:bb:cc:dd:ee')), { name: '客厅电视', type: 'tv' });
	assert.deepEqual(plain(DN.readLocal()), { '02:aa:bb:cc:dd:ee': { name: '客厅电视', type: 'tv' } });

	await DN.saveEntry('02:aa:bb:cc:dd:ee', '', 'nas');
	assert.deepEqual(plain(DN.getEntry('02:aa:bb:cc:dd:ee')), { type: 'nas' });

	await DN.saveEntry('02:aa:bb:cc:dd:ee', '', '');
	assert.equal(DN.getEntry('02:aa:bb:cc:dd:ee'), null);
	assert.deepEqual(plain(DN.readLocal()), {});

	// Adapter mode delegates save/reset and surfaces errors
	const calls = [];
	DN.configure({
		load: async () => ({ devices: { '02:11:22:33:44:55': { name: 'FromRouter', type: 'phone' } } }),
		save: async (mac, name, type) => { calls.push(['save', mac, name, type]); return { ok: true }; },
		reset: async () => { calls.push(['reset']); return { ok: true }; }
	});
	await DN.ensureLoaded();
	assert.deepEqual(plain(DN.getEntry('02:11:22:33:44:55')), { name: 'FromRouter', type: 'phone' });
	await DN.saveEntry('02:11:22:33:44:55', '妈妈的手机', 'phone');
	await DN.resetAll();
	assert.equal(DN.count(DN.get()), 0);
	assert.deepEqual(calls, [
		['save', '02:11:22:33:44:55', '妈妈的手机', 'phone'],
		['reset']
	]);
});

test('identify and mergeDevices follow alias-first / hostname-fallback / explicit-type precedence', () => {
	const C = load();
	C.BRAND_DATA = {
		brands: {
			apple: { n: 'Apple', inv: 1, p: 'M0 0' },
			dell: { n: 'Dell', bg: '#007DB8', p: 'M1 1' }
		},
		host: [
			['iphone', 'apple', 'phone'],
			['ipad', 'apple', 'tablet'],
			['phone|手机', null, 'phone']
		],
		oui: {
			dell: Buffer.from([0x00, 0x14, 0x22]).toString('base64')
		}
	};

	// A. Private MAC named with keyword matches brand automatically
	const a = C.identify('', '02:11:22:33:44:55', { name: '客厅 iPad', type: '' });
	assert.equal(a.key, 'apple');
	assert.equal(a.type, 'tablet');
	assert.equal(a.customType, false);

	// B. Private MAC renamed in Chinese preserves brand from original hostname
	const b = C.identify('iPhone-15', '02:11:22:33:44:55', { name: '妈妈的手机', type: '' });
	assert.equal(b.key, 'apple');
	assert.equal(b.type, 'phone');
	assert.equal(b.customType, false);

	// C. Private MAC named in Chinese with manual icon uses customType
	const c = C.identify('', '02:11:22:33:44:55', { name: '客厅空调', type: 'iot' });
	assert.equal(c.brand, null);
	assert.equal(c.type, 'iot');
	assert.equal(c.customType, true);

	// D. Real MAC with icon-only override preserves OUI brand while switching avatar to customType
	const d = C.identify('optiplex', '00:14:22:aa:bb:cc', { name: '', type: 'nas' });
	assert.equal(d.key, 'dell');
	assert.equal(d.type, 'nas');
	assert.equal(d.customType, true);

	// mergeDevices attaches alias/aliasType while keeping hostname for DHCPv6 correlation and skipping offline aliases
	const merged = C.mergeDevices({
		leases: [{ hostname: 'laptop', ipaddr: '192.168.1.10', macaddr: '02:11:22:33:44:55', expires: 3600 }],
		leases6: [{ hostname: 'laptop', ip6addrs: ['fd00::10/128'] }],
		aliases: {
			'02:11:22:33:44:55': { name: '书房本', type: 'pc' },
			'02:99:88:77:66:55': { name: '已离线设备', type: 'phone' }
		}
	});
	assert.equal(merged.length, 1, 'offline aliases must not materialize as discovered devices');
	assert.equal(merged[0].hostname, 'laptop', 'original detected hostname preserved');
	assert.equal(merged[0].ip6addr, 'fd00::10', 'DHCPv6 hostname correlation still works');
	assert.equal(merged[0].alias, '书房本');
	assert.equal(merged[0].aliasType, 'pc');
});

test('Dashboard and wanIPv6 ignore loopback, non-unicast, and policy-table default routes (#43)', async () => {
	const env = createDashboardEnv({ withTopology: false });
	const host = env.document.createElement('div');
	env.body.appendChild(host);

	let wanUp = true;
	const devStatsCalls = [];
	const glInetLoopback = {
		interface: 'loopback', up: true, proto: 'static', device: 'lo', l3_device: 'lo',
		'ipv4-address': [{ address: '127.0.0.1', mask: 8 }],
		'ipv6-address': [{ address: '::1', mask: 128 }],
		route: [
			{ target: '0.0.0.0', mask: 0, nexthop: '0.0.0.0', type: 6, metric: 254, table: 1001, source: '0.0.0.0/0' },
			{ target: '::', mask: 0, nexthop: '::', type: 6, metric: 25400, table: 1001, source: '::/0' }
		]
	};
	const wgClientPolicy = {
		interface: 'wgclient1', up: true, proto: 'wgclient', device: 'wgclient1', l3_device: 'wgclient1',
		'ipv4-address': [{ address: '10.64.0.2', mask: 32 }],
		route: [{ target: '0.0.0.0', mask: 0, nexthop: '0.0.0.0', metric: 10, table: 1001 }]
	};
	const blackholeMain = {
		interface: 'killswitch', up: true, proto: 'static', device: 'dummy0', l3_device: 'dummy0',
		'ipv4-address': [{ address: '192.0.2.99', mask: 32 }],
		'ipv6-address': [{ address: '2001:db8:dead::1', mask: 128 }],
		route: [
			{ target: '0.0.0.0', mask: 0, type: 6 },
			{ target: '::', mask: 0, type: 'prohibit' }
		]
	};
	const makeIfs = () => [
		glInetLoopback,
		wgClientPolicy,
		blackholeMain,
		{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', 'ipv4-address': [{ address: '192.168.8.1', mask: 24 }], route: [] },
		{
			interface: 'wan', up: wanUp, proto: 'dhcp', device: 'eth2', l3_device: 'eth2',
			'ipv4-address': wanUp ? [{ address: '203.0.113.42', mask: 24 }] : [],
			route: wanUp ? [{ target: '0.0.0.0', mask: 0, nexthop: '203.0.113.1' }] : []
		},
		{
			interface: 'wan6', up: wanUp, proto: 'dhcpv6', device: 'eth2', l3_device: 'eth2',
			'ipv6-address': wanUp ? [{ address: '240e:3a1:4c2::1', mask: 64 }] : [],
			route: wanUp ? [{ target: '::', mask: 0, nexthop: 'fe80::1' }] : []
		}
	];

	// 1. Unit check on C.wanIPv6 and C.lanDevices with loopback/blackhole/policy default routes
	assert.deepEqual({ ...env.C.wanIPv6(makeIfs()) }, { address: '240e:3a1:4c2::1', mask: 64, iface: 'wan6' });
	assert.equal(env.C.wanIPv6([glInetLoopback, blackholeMain]), null);
	assert.equal(env.C.lanDevices(makeIfs()).includes('lo'), false);
	assert.equal(env.C.lanDevices(makeIfs()).includes('eth2'), false);
	// Policy-table VPN or blackhole dummy interface is not mistaken for a main-table uplink
	assert.equal(env.C.lanDevices([
		glInetLoopback,
		{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', l3_device: 'br-lan', route: [] },
		{ interface: 'iot', up: true, proto: 'static', device: 'br-iot', l3_device: 'br-iot', route: [{ target: '0.0.0.0', mask: 0, type: 6 }] }
	]).includes('br-iot'), true, 'blackhole route on local bridge does not exclude it as an uplink');

	// 2. Dashboard Hero card & Auto traffic source choose real eth2 WAN instead of 127.0.0.1 or wgclient1
	const P = {
		board: () => Promise.resolve({ hostname: 'GL-BE14000', model: 'Flint 3' }),
		interfaces: () => Promise.resolve(makeIfs()),
		devStats: (dev) => { devStatsCalls.push(dev); return Promise.resolve({ rx_bytes: 1000, tx_bytes: 500 }); },
		cpuStat: () => Promise.resolve('cpu  10 0 10 80 0 0 0 0\ncpu0 10 0 10 80 0 0 0 0'),
		info: () => Promise.resolve({ uptime: 300, load: [6553, 6553, 6553], memory: { total: 1000, free: 500 } })
	};
	const dash = env.C.Dashboard.mount(host, P, { urls: { network: '/net', wireless: '/wifi', devices: '/dhcp' } });
	await env.flush();

	const pill = dash.querySelector('.cb-hero .cb-pill');
	const [wanVal, wan6Val, lanVal] = dash.querySelectorAll('.cb-hero .cb-meta-val');
	assert.equal(pill.textContent, 'Online');
	assert.equal(wanVal.textContent, '203.0.113.42', 'WAN IP shows eth2 public IPv4 instead of 127.0.0.1');
	assert.equal(wan6Val.textContent, '240e:3a1:4c2::1', 'WAN IPv6 ignores loopback ::1 and blackhole ::/0');
	assert.equal(lanVal.textContent, '192.168.8.1');
	assert.equal(devStatsCalls.includes('eth2'), true, 'Auto traffic card tracks real WAN eth2');
	assert.equal(devStatsCalls.includes('lo'), false, 'Auto traffic card never tracks loopback');

	// 3. When real WAN drops while loopback blackhole and policy wgclient1 stay up, Hero reports Offline
	wanUp = false;
	await env.advance(10000);
	assert.equal(pill.textContent, 'Offline', 'kill-switch blackhole and policy routes do not report Online');
	assert.equal(wanVal.textContent, '—');
	assert.equal(wan6Val.parentNode.classList.contains('hidden'), true);
});

test('privacy.mask hides public IPv4/IPv6 and partial MACs while preserving private addresses, versions and invalid tokens', () => {
	const mask = load().privacy.mask;

	// Public IPv4, IPv4 ranges and CGNAT
	assert.equal(mask('203.0.113.7'), '•••.•••.•••.•••');
	assert.equal(mask('100.64.23.18'), '•••.•••.•••.•••');
	assert.equal(mask('203.0.113.1-203.0.113.10'), '•••.•••.•••.•••-•••.•••.•••.•••');
	assert.equal(mask('WAN:203.0.113.7/24 (203.0.113.1:8080)'), 'WAN:•••.•••.•••.•••/24 (•••.•••.•••.•••:8080)');
	assert.equal(mask('::ffff:203.0.113.7'), '::ffff:•••.•••.•••.•••');
	assert.equal(mask('中文223.5.5.5测试'), '中文•••.•••.•••.•••测试');

	// Global IPv6 (2000::/3), including 8-colon trailing :: and embedded IPv4 without leaking trailing octets
	assert.equal(mask('2001:db8:10:20:30::1'), '••••:••••:••••::••••');
	assert.equal(mask('2001:db8:10:20::/64'), '••••:••••:••••::••••/64');
	assert.equal(mask('2001:db8:1:2:3:4:5::/112'), '••••:••••:••••::••••/112');
	assert.equal(mask('2001:0:1:2:3:4:5:6'), '••••:••••:••••::••••');
	assert.equal(mask('[2408:8207:1234::1]:443'), '[••••:••••:••••::••••]:443');
	assert.equal(mask('240e::/16'), '••••:••••:••••::••••/16');
	assert.equal(mask('2001:db8::203.0.113.7'), '••••:••••:••••::••••');

	// MAC addresses and DHCPv6 DUID-LL/DUID-LLT preserve 3-octet OUI
	assert.equal(mask('00:11:32:aa:bb:cc'), '00:11:32:••:••:••');
	assert.equal(mask('A4:83:E7:12:34:56'), 'A4:83:E7:••:••:••');
	assert.equal(mask('AA-BB-CC-11-22-33'), 'AA-BB-CC-••-••-••');
	assert.equal(mask('MAC:AA:BB:CC:DD:EE:FF'), 'MAC:AA:BB:CC:••:••:••');
	assert.equal(mask('MAC地址:AA:BB:CC:DD:EE:FF'), 'MAC地址:AA:BB:CC:••:••:••');
	assert.equal(mask('eth0.1:AA:BB:CC:DD:EE:FF'), 'eth0.1:AA:BB:CC:••:••:••');
	assert.equal(mask(':AA:BB:CC:DD:EE:FF'), ':AA:BB:CC:••:••:••');
	assert.equal(mask('00030001001132aabbcc'), '00030001001132••••••');
	assert.equal(mask('000100012c3d4e5fA483E7123456'), '000100012c3d4e5fA483E7••••••');

	// Left untouched: private/special IPv4, Fake-IP, versions, ULA/link-local IPv6, invalid tokens, null/broadcast MACs
	const untouched = [
		'192.168.1.1', '10.0.0.2', '172.20.1.1', '127.0.0.1', '169.254.1.2',
		'198.18.0.1', '198.19.2.3', '192.0.0.2', '255.255.255.0', '0.0.0.0',
		'24.10.0', '3.0.15.1-r1', '1.24.0.1-1', '1.2.3.4~rc1', '1.2.3.4+git', 'OpenWrt 24.10.0.1', 'Linux 6.6.73.1',
		'24.10.0.1-rc2', 'v1.2.3.4', '1.2.3.4.5', '26.01.02.01', 'foo_223.5.5.5',
		'fd08:8::1', 'fd12:34:56:78:9a:bc:de:f0', 'fe80::1', '2408::11::22', '2408:1:2:3:4:5:6:7:8:9',
		'2001:db8::.1.2.3', '2001:db8::1e2.1.2.3',
		'00:00:00:00:00:00', 'FF:FF:FF:FF:FF:FF', '00030001000000000000', '12:34:56'
	];
	for (const sample of untouched)
		assert.equal(mask(sample), sample, `${sample} must remain unmasked`);
});

test('Dashboard mounts privacy toggle in hero card instead of global toolbar', async () => {
	const env = createDashboardEnv({ withTopology: false });
	const toolbar = env.document.createElement('header');
	toolbar.className = 'cb-toolbar';
	env.body.appendChild(toolbar);
	const host = env.document.createElement('div');
	env.body.appendChild(host);

	env.C.initShell({});
	assert.equal(toolbar.querySelector('.cb-privacy'), null, 'global toolbar must not contain privacy button');

	const dash = env.C.Dashboard.mount(host, {
		board: () => Promise.resolve({ hostname: 'OpenWrt', model: 'Router' }),
		interfaces: () => Promise.resolve([
			{ interface: 'lan', up: true, proto: 'static', device: 'br-lan', 'ipv4-address': [{ address: '192.168.1.1', mask: 24 }], route: [] },
			{ interface: 'wan', up: true, proto: 'dhcp', device: 'eth1', 'ipv4-address': [{ address: '203.0.113.7', mask: 24 }], route: [{ target: '0.0.0.0', mask: 0 }] }
		])
	}, {});
	await env.flush();

	const btn = dash.querySelector('.cb-hero .cb-privacy');
	assert.ok(btn, 'hero card contains privacy toggle button');
	assert.equal(btn.getAttribute('aria-pressed'), 'false');
	assert.equal(btn.getAttribute('aria-label'), 'Hide public IP and MAC addresses');
});
