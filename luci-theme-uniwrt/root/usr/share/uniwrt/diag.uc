// diag.uc — Wi-Fi, network ports, UniSense and the guest network for a UniWRT
// Dev Logs report. Run by uniwrt-report ("ucode /usr/share/uniwrt/diag.uc"), only when
// somebody presses "Create report".
//
// Prints numbers and states: no Wi-Fi names, passwords, addresses or device names.
// "[look at this first]" is what a person would notice in them.
//
// Copyright (C) 2026 ox1d3x3 — Apache-2.0

'use strict';

import { readfile, lsdir, stat } from 'fs';
import { connect } from 'ubus';
import { cursor } from 'uci';

const SYS = getenv('UNISENSE_SYS') ?? '/sys', PROC = getenv('UNISENSE_PROC') ?? '/proc';
let u = connect(null, 4), out = [], found = [];

function say(...a) { push(out, sprintf(...a)); }
function look(...a) { push(found, sprintf(...a)); }
function text(f) { return trim(readfile(f, 4096) ?? ''); }
function num(f) { return +(text(f) || 0); }
function some(n, one, more) { return n + ' ' + (n == 1 ? one : more); }
// what may be printed of a setting: a word, never free text
function word(v) { let m = match('' + (v ?? ''), /^[A-Za-z0-9_.+-]{1,24}/); return m ? m[0] : '-'; }

// ---------------------------------------------------------------- Wi-Fi
function wifi() {
	let st = u?.call('network.wireless', 'status') ?? {}, list = filter(u?.list() ?? [], (o) => substr(o, 0, 8) == 'hostapd.');
	let c = cursor();
	say('[wi-fi]  radio: set, then as it runs');
	for (let name, r in st) {
		let s = c.get_all('wireless', name) ?? {}, off = r.disabled || s.disabled == '1';
		say('%s: band %s, channel %s, %s, country %s, power %s: %s', word(name), word(s.band ?? s.hwmode), word(s.channel), word(s.htmode), word(s.country), word(s.txpower ?? 'auto'),
			off ? 'switched off' : r.up ? 'up' : r.pending ? 'starting' : 'DOWN');
		if (!off && !r.up && !r.pending) look('Wi-Fi radio %s is switched on but does not run%s', word(name), r.retry_setup_failed ? ': OpenWrt gave up after several tries' : '');
		if (!off && !s.country) look('Wi-Fi radio %s has no country set: channels and power are then limited to what is allowed everywhere', word(name));
	}
	for (let o in sort(list)) {
		let dev = word(substr(o, 8)), s = u.call(o, 'get_status');
		if (!s) { say('%s: no answer', dev); look('The Wi-Fi service does not answer for %s', dev); continue; }
		let cl = u.call(o, 'get_clients')?.clients ?? {}, n = 0, weak = 0, best, worst;
		for (let m, d in cl) {
			if (d.authorized === false || d.assoc === false) continue;
			n++;
			if (!d.signal) continue;
			best = max(best ?? d.signal, d.signal); worst = min(worst ?? d.signal, d.signal);
			if (d.signal < -75) weak++;
		}
		let busy = s.airtime?.utilization, share = busy == null ? null : int(busy * 100 / 255), cac = s.status == 'DFS' || s.dfs?.cac_active;
		say('  %s: %s, %s MHz (channel %s)%s, %s%s', dev, cac ? 'listening for radar' : word(s.status), s.freq ?? '?', s.channel ?? '?', share == null ? '' : `, ${share}% busy`,
			some(n, 'device', 'devices'), n && best != null ? `, signal ${best} to ${worst} dBm, ${weak} weak` : '');
		if (share >= 70) look('The channel of %s is %d%% busy: another channel may be faster', dev, share);
		if (!cac && s.status && s.status != 'ENABLED') look('Wi-Fi network %s is not on the air (%s)', dev, word(s.status));
		if (weak >= 3 || (weak && weak * 2 > n)) look('%s on %s with a weak signal (below -75 dBm): slow for everybody on that radio', some(weak, 'device is', 'devices are'), dev);
	}
	if (!length(st) && !length(list)) say('none');
}

// ---------------------------------------------------------------- network ports
function network(d) {
	let up = max(1, num(PROC + '/uptime')) / 86400.0;
	say(''); say('[network ports]  link, Mbit/s, times it changed, errors in/out, dropped in/out');
	for (let p in d?.sys?.ports ?? []) {
		let at = `${SYS}/class/net/${p[0]}/`, st = at + 'statistics/', n = num(at + 'carrier_changes'), dup = text(at + 'duplex');
		let ei = num(st + 'rx_errors'), eo = num(st + 'tx_errors');
		say('%s: %s, %s%s, %d, %d/%d, %d/%d', word(p[0]), p[1] ? 'up' : 'down', p[2] || '-', dup == 'half' ? ' half duplex' : '', n, ei, eo, num(st + 'rx_dropped'), num(st + 'tx_dropped'));
		if (p[1] && dup == 'half') look('Port %s runs in half duplex: usually a bad cable or socket', word(p[0]));
		// every start of the network counts a few, so only what goes on day after day
		if (n > 20 && n / max(1.0, up) > 20) look('Port %s lost and found its link %d times since the start: check the cable', word(p[0]), n);
		if (ei + eo > 1000) look('Port %s has %d errors: check the cable', word(p[0]), ei + eo);
	}
	let dev = {};
	for (let i in u?.call('network.interface', 'dump')?.interface ?? [])
		if (i.interface != 'loopback' && !i.up && i.autostart && !i.dynamic) push(dev[i.errors?.[0]?.code ?? ''] ??= [], i.interface);
	for (let code, names in dev) say('interfaces that should be up and are not: %s%s', join(', ', map(names, word)), length(code) ? ` (${word(code)})` : '');
}

// ---------------------------------------------------------------- UniSense and the guest network
function ago(s) { return s < 0 ? 'not since this start' : s < 120 ? s + ' s ago' : s < 7200 ? int(s / 60) + ' min ago' : int(s / 3600) + ' h ago'; }
function unisense(d) {
	say(''); say('[unisense]');
	if (!d) { say('its helper does not answer'); look('The helper for UniSense (rpcd plugin unisense-ap) does not answer'); return; }
	say('connected: %s', d.paired ? 'yes, ' + (d.manage ? 'may manage' : 'look only') : 'no');
	if (d.paired) {
		say('last asked: %s', ago(d.seen));
		say('web server for it: %s', word(d.web));
		say('names from the firewall: %d, blocked devices: %d', d.names, d.blocked);
		if (d.web != 'https' && d.web != 'http') look('UniSense can not reach this router: its web server has no /ubus (%s)', word(d.web));
		else if (d.manage && d.web != 'https') look('UniSense may manage this router, but its web server has no HTTPS any more');
	}
	say('Wi-Fi change waiting to be confirmed: %s; the last one was put back: %s', d.pending >= 0 ? d.pending + ' s left' : 'no', d.undone ? 'yes' : 'no');
	if (d.undone) look('The last Wi-Fi change from UniSense was undone, because not every network came back up or nobody confirmed it');
	if (d.pending == 0) look('A Wi-Fi change should have been undone by now and was not: restarting this router puts the earlier settings back');

	let boot = length(filter(lsdir('/etc/rc.d') ?? [], (f) => match(f, /^S[0-9]+unisense-guest$/))) > 0;
	if (d.guest) {
		say('guest network: %s, %s, limit %s, starts with this router: %s', length(d.guest.error) ? 'NOT RIGHT (' + word(d.guest.error) + ')' : 'ok', some(d.guest.devices, 'address given', 'addresses given'),
			d.guest.rate ? d.guest.rate + ' Mbit/s' : 'none', boot ? 'yes' : 'NO');
		let why = { rules: 'its firewall rules are not loaded, so guests may not be kept apart', network: 'its network is not up', addresses: 'its address service does not run, so guests get no address' };
		if (length(d.guest.error)) look('Guest Wi-Fi: %s', why[d.guest.error] ?? word(d.guest.error));
		if (!boot) look('Guest Wi-Fi: its rules do not load when this router starts. Install UniWRT again to put that right');
	} else say('guest network: none');
	if (d.home) {
		say('smart-home network: %s, Internet: %s, used by: %s, starts with this router: %s', length(d.home.error) ? 'NOT RIGHT (' + word(d.home.error) + ')' : 'ok', d.home.inet ? 'yes' : 'no',
			d.home.who == 'some' ? some(length(d.home.macs), 'chosen device', 'chosen devices') : 'everybody at home', boot ? 'yes' : 'NO');
		let why = { rules: 'its rules could not be loaded', bridger: 'the package bridger takes packets past its rules', bypass: 'something takes its packets past its rules' };
		if (length(d.home.error)) look('Smart-home Wi-Fi: %s, so it is kept switched off', why[d.home.error] ?? word(d.home.error));
		if (d.home.need) look('Smart-home Wi-Fi: install the package %s on this router, then switch this Wi-Fi on again in UniSense', word(d.home.need));
		if (!boot) look('Smart-home Wi-Fi: its rules do not load when this router starts. Install UniWRT again to put that right');
	} else say('smart-home network: none');

	if (length(d.calls)) {
		say(''); say('[unisense requests]  since %d min: count, average, slowest, refused', int((clock(true)[0] - d.since) / 60));
		for (let n in sort(keys(d.calls))) {
			let c = d.calls[n], avg = int(c.sum / max(1, c.count));
			say('%s: %d, %d ms, %d ms, %d', word(n), c.count, avg, c.max, c.errors);
			if (n == 'status' && c.count >= 5 && avg > 500) look('Each question from UniSense takes this router %d ms: LuCI waits that long, too', avg);
		}
		for (let e in slice(d.last, -15)) say('  %s ago: %s%s%s', e[0] ? int((clock(true)[0] - e[0]) / 60) + ' min' : '?', word(e[1]), length(e[2]) ? ' refused: ' + word(e[2]) : ' done', e[3] > 1 ? ' x' + e[3] : '');
	}
}

// ---------------------------------------------------------------- the router itself
function router(d) {
	let mem = {}, cores = max(1, length(filter(split(readfile(PROC + '/cpuinfo') ?? '', '\n'), (l) => substr(l, 0, 9) == 'processor')));
	for (let l in split(readfile(PROC + '/meminfo') ?? '', '\n')) { let m = match(l, /^([A-Za-z]+): +([0-9]+)/); if (m) mem[m[1]] = +m[2]; }
	let share = mem.MemTotal ? int(mem.MemAvailable * 100 / mem.MemTotal) : 100, load = +(split(text(PROC + '/loadavg'), ' ')[2] ?? 0), f = d?.sys?.flash;
	if (share < 12) look('Only %d%% of the memory is available', share);
	if (load > cores * 1.5) look('The processor has been overloaded for the last 15 minutes (load %.1f on %s)', load, some(cores, 'core', 'cores'));
	if (f && f[0] && f[1] * 100 / f[0] < 8) look('Only %d KB of flash are free: settings and updates may fail to save', int(f[1] / 1024));
	if (d?.sys?.temp >= 90) look('It is %d degrees hot inside', d.sys.temp);
	if (time() < 1750000000) look('The clock is wrong: certificates and updates need the right time');
	if (length(lsdir(SYS + '/fs/pstore') ?? []) || stat(SYS + '/kernel/debug/crashlog')) look('This router crashed before its last start');
}

// one part that fails must not take the others with it
let d = u?.call('unisense.ap', 'diag');
for (let part in [ wifi, network, unisense, router ])
	try { part(d); } catch (e) { say('(this part failed: %s)', substr('' + e, 0, 120)); }
print('[look at this first]\n', length(found) ? join('\n', map(found, (l) => '! ' + l)) : 'nothing stands out', '\n\n', join('\n', out), '\n');
