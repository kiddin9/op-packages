#!/bin/sh
# Syntax/bytecode check and stubbed behavioral tests for the ucode rpcd plugin
# root/usr/share/rpcd/ucode/luci.carbon_topology (run inside OpenWrt containers).
set -eu

repo=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
PLUGIN="$repo/root/usr/share/rpcd/ucode/luci.carbon_topology"

fail() {
	echo "FAIL: $*" >&2
	exit 1
}

[ -f "$PLUGIN" ] || fail "plugin not found: $PLUGIN"
command -v ucode >/dev/null 2>&1 || fail "ucode binary not found"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/carbon-topo.XXXXXX")
trap 'rm -rf "$TMP"' EXIT HUP INT TERM

cat > "$TMP/uci.uc" <<'EOF'
if (type(global.__topo_uci) != 'object')
	global.__topo_uci = {
		load_ok: true,
		vlans: []
	};

export const state = global.__topo_uci;

export function cursor() {
	return {
		load: (cfg) => state.load_ok && cfg == 'network',
		foreach: (cfg, stype, cb) => {
			if (cfg != 'network' || stype != 'switch_vlan')
				return;

			for (let s in state.vlans) {
				if (cb(s) === false)
					break;
			}
		}
	};
};
EOF

cat > "$TMP/fs.uc" <<'EOF'
if (type(global.__topo_fs) != 'object')
	global.__topo_fs = {
		netdevs: [],
		files: {}
	};

export const state = global.__topo_fs;

export function lsdir(path) {
	return (path == '/sys/class/net') ? state.netdevs : null;
};

export function readfile(path, limit) {
	let v = state.files[path];

	if (type(v) != 'string')
		return null;

	return (type(limit) == 'int' && limit >= 0 && length(v) > limit) ? substr(v, 0, limit) : v;
};
EOF

write_rtnl_body() {
	cat <<'EOF'
if (type(global.__topo_rtnl) != 'object')
	global.__topo_rtnl = {
		calls: [],
		fdb: [],
		routes4: null,
		routes6: null
	};

const state = global.__topo_rtnl;

const CONSTS = {
	RTM_GETNEIGH: 30,
	NLM_F_DUMP: 768,
	AF_BRIDGE: 7,
	NUD_PERMANENT: 128,
	NTF_SELF: 2,
	NUD_NOARP: 64,
	AF_INET: 2,
	AF_INET6: 10,
	RTM_GETROUTE: 26,
	RTM_F_FIB_MATCH: 512,
	RT_TABLE_MAIN: 254,
	RTN_UNICAST: 1
};

function request(cmd, flags, payload) {
	push(state.calls, { cmd, flags, payload });

	if (cmd == CONSTS.RTM_GETNEIGH)
		return state.fdb;

	if (cmd == CONSTS.RTM_GETROUTE) {
		if (payload?.family == CONSTS.AF_INET)
			return state.routes4;

		if (payload?.family == CONSTS.AF_INET6)
			return state.routes6;
	}

	return null;
}
EOF
}

# `const` is a reserved keyword in ucode; probe which export form exposes
# `rtnl.const` to `import * as rtnl from 'rtnl'` inside an isolated search path.
rtnl_ready=0
for tail in \
	"export { CONSTS as 'const', request, state };" \
	"export { CONSTS as const, request, state };" \
	"export default { 'const': CONSTS, request, state };"
do
	{ write_rtnl_body; printf '\n%s\n' "$tail"; } > "$TMP/rtnl.uc"
	cat > "$TMP/probe.uc" <<'EOF'
import * as r from 'rtnl';
exit(r.const?.RTM_GETNEIGH == 30 && type(r.state) == 'object' ? 0 : 1);
EOF
	if ucode -L "$TMP/*.uc" -e 'const fn = loadfile(ARGV[0], { raw_mode: true, module_search_path: [ ARGV[1] + "/*.uc" ] }); fn();' "$TMP/probe.uc" "$TMP" >/dev/null 2>&1; then
		rtnl_ready=1
		break
	fi
done

if [ "$rtnl_ready" -ne 1 ]; then
	{ write_rtnl_body; printf '\nexport { CONSTS, request, state };\n'; } > "$TMP/rtnl.uc"
fi

# 1. Byte-compile / syntax-check the real plugin with OpenWrt's ucode.
if ucode -h 2>&1 | grep -q '^[[:space:]]*-c'; then
	ucode -L "$TMP/*.uc" -c -o "$TMP/plugin.uc.out" "$PLUGIN"
	[ -s "$TMP/plugin.uc.out" ] || fail "ucode -c produced no bytecode"
else
	ucode -e 'const fn = loadfile(ARGV[0], { raw_mode: true, module_search_path: [ ARGV[1] + "/*.uc" ] }); exit(type(fn) == "function" ? 0 : 1);' "$PLUGIN" "$TMP"
fi

# 2. Behavioral verification of wired.call() and routes.call() against isolated stubs.
cat > "$TMP/harness.uc" <<'EOF'
import * as rtnl_mod from "rtnl";
import { state as uci_state } from "uci";
import { state as fs_state } from "fs";

function check(cond, msg) {
	if (!cond)
		die("FAIL: " + msg);
}

const rtnl_state = rtnl_mod.state;
const C = rtnl_mod.const ?? rtnl_mod.CONSTS;

if (!rtnl_mod.const && rtnl_mod.CONSTS) {
	try { rtnl_mod.const = rtnl_mod.CONSTS; } catch (e) {}

	if (!rtnl_mod.const && type(modules) == "object") {
		const wrapped = { "const": rtnl_mod.CONSTS, request: rtnl_mod.request, state: rtnl_mod.state };

		for (let k in keys(modules)) {
			if (modules[k] === rtnl_mod || k == "rtnl" || index(k, "/rtnl.uc") >= 0)
				modules[k] = wrapped;
		}

		modules.rtnl = wrapped;
	}
}

const fn = loadfile(ARGV[0], {
	raw_mode: true,
	module_search_path: [ ARGV[1] + "/*.uc" ]
});
check(type(fn) == "function", "loadfile compiled luci.carbon_topology");

const reg = fn();
check(type(reg) == "object" && type(reg["luci.carbon_topology"]) == "object", "exported luci.carbon_topology");
const api = reg["luci.carbon_topology"];
check(type(api.wired?.call) == "function" && type(api.routes?.call) == "function", "wired and routes methods present");

function fdb_entry(b0, b1, b2, b3, b4, b5, port_lo, is_local, age_cs, port_hi) {
	let a0 = age_cs & 255;
	let a1 = (age_cs >> 8) & 255;
	let a2 = (age_cs >> 16) & 255;
	let a3 = (age_cs >> 24) & 255;
	return chr(b0, b1, b2, b3, b4, b5, port_lo & 255, is_local ? 1 : 0, a0, a1, a2, a3, (port_hi ?? 0) & 255, 0, 0, 0);
}

// --- wired.call(): normal FDB dump, filtering, normalization, and per-port cap ---
fs_state.netdevs = [ "br-lan", "lo", "..", "bad/name" ];
fs_state.files = {};
fs_state.files["/sys/class/net/br-lan/brforward"] =
	fdb_entry(0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0x01, 1, 0, 300, 0) +
	fdb_entry(0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0x02, 2, 0, 400, 0) +
	fdb_entry(0xaa, 0x00, 0x00, 0x00, 0x00, 0x01, 1, 1, 0, 0);

const fdb_rows = [
	{ lladdr: "AA-BB-CC-DD-EE-01", dev: "lan1", master: "br-lan", state: 2, flags: 0, vlan: 10, cacheinfo: { updated: 300 } },
	{ lladdr: "aa:bb:cc:dd:ee:02", dev: "lan2", master: "br-lan", state: C.NUD_NOARP, flags: 0, vlan: 0, cacheinfo: { updated: 400 } },
	{ lladdr: "01:00:5e:00:00:01", dev: "lan1", master: "br-lan", state: 2, flags: 0, cacheinfo: { updated: 100 } },
	{ lladdr: "02:00:00:00:00:02", dev: "lan1", master: "br-lan", state: C.NUD_PERMANENT, flags: 0, cacheinfo: { updated: 100 } },
	{ lladdr: "02:00:00:00:00:03", dev: "lan1", master: "br-lan", state: 2, flags: C.NTF_SELF, cacheinfo: { updated: 100 } },
	{ lladdr: "00:00:00:00:00:00", dev: "lan1", master: "br-lan", state: 2, flags: 0, cacheinfo: { updated: 100 } },
	{ lladdr: "02:00:00:00:00:04", dev: "..", master: "br-lan", state: 2, flags: 0, cacheinfo: { updated: 100 } }
];
rtnl_state.fdb = fdb_rows;
rtnl_state.calls = [];

const w1 = api.wired.call();
check(w1.crowded === false, "normal wired dump is not crowded");
check(!exists(w1, "switches"), "switches omitted when board.json absent");
check(length(rtnl_state.calls) == 1, "non-overflow wired.call() performs only one RTM_GETNEIGH");
check(rtnl_state.calls[0].cmd == C.RTM_GETNEIGH && rtnl_state.calls[0].flags == C.NLM_F_DUMP && rtnl_state.calls[0].payload?.family == C.AF_BRIDGE, "RTM_GETNEIGH arguments match AF_BRIDGE dump");
check(length(w1.hosts) == 2, "filters invalid/multicast/permanent/self/zero MACs");
check(w1.hosts[0].mac == "aa:bb:cc:dd:ee:01" && w1.hosts[0].port == "lan1" && w1.hosts[0].bridge == "br-lan" && w1.hosts[0].vlan == 10 && w1.hosts[0].seen == 3, "first host normalized cleanly");
check(w1.hosts[1].mac == "aa:bb:cc:dd:ee:02" && w1.hosts[1].port == "lan2" && w1.hosts[1].vlan === null && w1.hosts[1].seen === null, "NUD_NOARP host has null seen and vlan 0 -> null");

// --- wired.call(): 30 s signature cache hit skips RTM_GETNEIGH and refreshes seen age ---
fs_state.files["/sys/class/net/br-lan/brforward"] =
	fdb_entry(0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0x01, 1, 0, 600, 0) +
	fdb_entry(0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0x02, 2, 0, 700, 0) +
	fdb_entry(0xaa, 0x00, 0x00, 0x00, 0x00, 0x01, 1, 1, 0, 0);

const w2 = api.wired.call();
check(length(rtnl_state.calls) == 1, "signature cache hit must not re-call RTM_GETNEIGH");
check(w2.crowded === false && length(w2.hosts) == 2, "cached wired.call() preserves host list");
check(w2.hosts[0].seen == 6, "cached wired.call() refreshes seen age from brforward");
check(w2.hosts[1].seen === null, "cached wired.call() keeps null seen for NUD_NOARP host");

// --- wired.call(): per-port overflow (>128) pins default gateway MAC and keeps freshest hosts ---
const ov_rows = [];
for (let i = 0; i < 130; i++) {
	push(ov_rows, {
		lladdr: sprintf("02:00:00:00:01:%02x", i),
		dev: "lan3",
		master: "br-lan",
		state: 2,
		flags: 0,
		cacheinfo: { updated: 20000 }
	});
}
push(ov_rows, {
	lladdr: "02:00:00:00:02:01",
	dev: "lan3",
	master: "br-lan",
	state: 2,
	flags: 0,
	cacheinfo: { updated: 100 }
});
push(ov_rows, {
	lladdr: "1c:20:db:e4:fb:5b",
	dev: "lan3",
	master: "br-lan",
	state: 2,
	flags: 0,
	cacheinfo: { updated: 5000 }
});
fs_state.files["/sys/class/net/br-lan/brforward"] = fdb_entry(0x1c, 0x20, 0xdb, 0xe4, 0xfb, 0x5b, 3, 0, 5000, 0);
fs_state.files["/proc/net/arp"] =
	"IP address       HW type     Flags       HW address            Mask     Device\n" +
	"10.254.35.254    0x1         0x2         1c:20:db:e4:fb:5b     *        br-lan\n";
rtnl_state.routes4 = { family: C.AF_INET, dst: null, table: C.RT_TABLE_MAIN, type: C.RTN_UNICAST, oif: "br-lan", gateway: "10.254.35.254", priority: 0 };
rtnl_state.fdb = ov_rows;
rtnl_state.calls = [];

const w_ov = api.wired.call();
check(w_ov.crowded === false && length(w_ov.hosts) == 128, "per-port overflow strictly enforces MAX_PER_PORT=128");
check(w_ov.hosts[0].mac == "1c:20:db:e4:fb:5b", "pinned default gateway MAC survives MAX_PER_PORT cap at index 0");
check(w_ov.hosts[1].mac == "02:00:00:00:02:01" && w_ov.hosts[1].seen == 1, "freshest non-gateway host survives MAX_PER_PORT cap ahead of stale entries");
rtnl_state.calls = [];

// --- wired.call(): flood guard (brforward > 64 KiB -> { hosts: [], crowded: true }) ---
let big = fdb_entry(2, 0, 0, 0, 0, 1, 1, 0, 100, 0);
for (let i = 0; i < 12; i++)
	big += big;
big += fdb_entry(2, 0, 0, 0, 0, 2, 1, 0, 100, 0);
check(length(big) > 65536, "flood test payload exceeds 64 KiB");
fs_state.files["/sys/class/net/br-lan/brforward"] = big;

const w3 = api.wired.call();
check(w3.crowded === true && type(w3.hosts) == "array" && length(w3.hosts) == 0, "flood guard returns empty crowded response");
check(length(rtnl_state.calls) == 0, "flood guard skips RTM_GETNEIGH");

// Cache was cleared on flood; recovering triggers a fresh RTM_GETNEIGH
fs_state.files["/sys/class/net/br-lan/brforward"] = fdb_entry(0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0x01, 1, 0, 300, 0);
rtnl_state.fdb = [];
const w4 = api.wired.call();
check(w4.crowded === false && length(w4.hosts) == 0 && length(rtnl_state.calls) == 1, "recovery after flood refreshes via RTM_GETNEIGH");

// --- wired.call(): swconfig switch_vlan (UCI) and board.json roles fallback ---
fs_state.files["/etc/board.json"] = sprintf("%J", {
	"switch": {
		switch0: {
			ports: [
				{ num: 0, device: "eth0" },
				{ num: 1, role: "lan", index: 1 },
				{ num: 2, role: "lan", index: 2 },
				{ num: 4, role: "wan" }
			],
			roles: [
				{ role: "lan", device: "eth0.1", ports: "1 2 0t" }
			]
		},
		switch1: {
			ports: [
				{ num: 6, device: "eth1" },
				{ num: 1, role: "lan", index: 1 },
				{ num: 2, role: "lan", index: 2 }
			],
			roles: [
				{ role: "lan", device: "eth1.10", ports: "1 2 6t" }
			]
		}
	}
});
uci_state.load_ok = true;
uci_state.vlans = [
	{ device: "switch0", vlan: "1", vid: "100", ports: "1 2 0t" },
	{ device: "switch0", vlan: "2", ports: "4 0t" }
];

const wSw = api.wired.call();
check(type(wSw.switches) == "object", "switches populated from board.json + UCI");
check(wSw.switches["eth0.100"]?.name == "switch0" && wSw.switches["eth0.100"]?.vlan == 100 && length(wSw.switches["eth0.100"]?.ports) == 2, "UCI switch_vlan vid overrides vlan");
check(wSw.switches["eth0.2"]?.name == "switch0" && wSw.switches["eth0.2"]?.vlan == 2 && wSw.switches["eth0.2"]?.ports?.[0]?.role == "wan", "UCI switch_vlan maps wan port");
check(!exists(wSw.switches, "eth0.1"), "board.json roles fallback skipped when UCI switch_vlan exists");
check(wSw.switches["eth1.10"]?.name == "switch1" && wSw.switches["eth1.10"]?.vlan == 10 && length(wSw.switches["eth1.10"]?.ports) == 2, "board.json roles fallback populates unconfigured switch1");

// --- routes.call(): IPv4 + IPv6 default routes, partial null, both null ---
rtnl_state.calls = [];
rtnl_state.routes4 = { family: C.AF_INET, dst: null, table: C.RT_TABLE_MAIN, type: C.RTN_UNICAST, oif: "pppoe-wan", priority: 10 };
rtnl_state.routes6 = { family: C.AF_INET6, dst: null, table: C.RT_TABLE_MAIN, type: C.RTN_UNICAST, oif: "wan", priority: 512 };

const r1 = api.routes.call();
check(length(rtnl_state.calls) == 2, "routes.call() queries IPv4 and IPv6");
check(rtnl_state.calls[0].cmd == C.RTM_GETROUTE && rtnl_state.calls[0].payload?.dst == "198.51.100.1" && rtnl_state.calls[0].payload?.flags == C.RTM_F_FIB_MATCH, "IPv4 FIB probe uses 198.51.100.1");
check(rtnl_state.calls[1].cmd == C.RTM_GETROUTE && rtnl_state.calls[1].payload?.dst == "2001:db8::1" && rtnl_state.calls[1].payload?.flags == C.RTM_F_FIB_MATCH, "IPv6 FIB probe uses 2001:db8::1");
check(length(r1.routes) == 2, "both default routes returned");
check(r1.routes[0].family == 4 && r1.routes[0].dev == "pppoe-wan" && r1.routes[0].metric == 10, "IPv4 route fields match");
check(r1.routes[1].family == 6 && r1.routes[1].dev == "wan" && r1.routes[1].metric == 512, "IPv6 route fields match");

// Partial family null preserves IPv6
rtnl_state.routes4 = null;
rtnl_state.routes6 = { family: C.AF_INET6, dst: null, table: C.RT_TABLE_MAIN, type: C.RTN_UNICAST, oif: "wan6" };
const r2 = api.routes.call();
check(length(r2.routes) == 1 && r2.routes[0].family == 6 && r2.routes[0].dev == "wan6" && r2.routes[0].metric == 0, "null IPv4 preserves IPv6 route");

// Partial family null preserves IPv4
rtnl_state.routes4 = { family: C.AF_INET, dst: null, table: C.RT_TABLE_MAIN, type: C.RTN_UNICAST, oif: "eth1", priority: 20 };
rtnl_state.routes6 = null;
const r3 = api.routes.call();
check(length(r3.routes) == 1 && r3.routes[0].family == 4 && r3.routes[0].dev == "eth1" && r3.routes[0].metric == 20, "null IPv6 preserves IPv4 route");

// Non-default route (dst != null) filtered while keeping non-null empty array
rtnl_state.routes4 = { family: C.AF_INET, dst: "198.51.100.0/24", table: C.RT_TABLE_MAIN, type: C.RTN_UNICAST, oif: "eth1", priority: 10 };
rtnl_state.routes6 = null;
const r4 = api.routes.call();
check(type(r4.routes) == "array" && length(r4.routes) == 0, "non-default route filtered to empty array");

// Both families null -> { routes: null }
rtnl_state.routes4 = null;
rtnl_state.routes6 = null;
const r5 = api.routes.call();
check(r5.routes === null, "both null families yield { routes: null }");

print("topology plugin ucode tests OK\n");
EOF
ucode -L "$TMP/*.uc" -e 'const fn = loadfile(ARGV[1] + "/harness.uc", { raw_mode: true, module_search_path: [ ARGV[1] + "/*.uc" ] }); fn();' "$PLUGIN" "$TMP"
