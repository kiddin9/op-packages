#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
set -eu
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
MODULE="$ROOT/root/usr/share/rpcd/ucode/smartsafehub/devices.uc"
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
[ -f "$MODULE" ] || fail 'connected devices module not found'
grep -Fq "|| upstream[parts[5]]" "$MODULE" ||
 fail 'ARP neighbours on the upstream link must not be counted as home devices'
grep -Fq "safe_call('network.interface', 'dump', {})" "$MODULE" ||
 fail 'upstream links must come from netifd, not from fixed interface names'
if ! command -v ucode >/dev/null 2>&1; then
 [ "${SMARTSAFEHUB_REQUIRE_UCODE:-0}" != 1 ] || fail 'CI must execute connected device runtime cases'
 printf 'PASS: connected devices exclude upstream neighbours (runtime requires CI ucode)\n'
 exit 0
fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT INT TERM
mkdir "$TMP/smartsafehub"
cp "$MODULE" "$TMP/smartsafehub/devices.uc"
cat > "$TMP/smartsafehub/wifi.uc" <<'EOF_WIFI'
export function wifi_band(ctx, radio) { return { value: '5g', label: '5 GHz' }; };
EOF_WIFI
cat > "$TMP/smartsafehub/core.uc" <<'EOF_CORE'
export function new_uci_cursor() {
 return { foreach: function() {}, get_all: function() { return { mode: 'ap', ssid: 'Home' }; } };
};
export function safe_call(object, method, args) {
 if (object == 'network.interface') return global.mock_interfaces ?? {};
 if (object == 'network.wireless') return global.mock_wireless ?? {};
 return {};
};
export function string_value(value, fallback) {
 return type(value) == 'string' && length(value) ? value : fallback;
};
export function success(data) { return { ok: true, data: data, error: null }; };
EOF_CORE
cat > "$TMP/fs.uc" <<'EOF_FS'
export function readfile(path) {
 return path == '/proc/net/arp' ? global.mock_arp : path == '/tmp/dhcp.leases' ? global.mock_leases : null;
};
EOF_FS
cat > "$TMP/runner.uc" <<'EOF_RUNNER'
import { read_connected_devices } from './smartsafehub/devices.uc';
const HEAD = 'IP address HW type Flags HW address Mask Device\n';
const DEFAULT_ROUTE = [ { target: '0.0.0.0', mask: 0, nexthop: '192.0.2.1' } ];
function arp(ip, last, device) {
 return sprintf('%s 0x1 0x2 02:00:00:00:00:%s * %s\n', ip, last, device);
}
function check(label, interfaces, rows, expected, ethernet) {
 global.mock_interfaces = interfaces;
 global.mock_arp = HEAD + join('', rows);
 const result = read_connected_devices().data;
 const actual = join(',', map(result.devices, (device) => substr(device.mac, 15)));
 if (actual != expected || result.totals.online != length(result.devices) ||
  result.totals.ethernet != ethernet) {
  printf('FAIL: %s: devices=%s totals=%J\n', label, actual, result.totals);
  exit(1);
 }
}
const LAN = { interface: 'lan', device: 'br-lan', l3_device: 'br-lan' };
const home = arp('192.168.1.10', '10', 'br-lan');
const gateway = arp('192.0.2.1', '01', 'eth1');
check('DHCP gateway', { interface: [ LAN,
 { interface: 'wan', device: 'eth1', l3_device: 'eth1', route: DEFAULT_ROUTE } ] }, [ home, gateway ], '10', 1);
check('WAN without a default route', { interface: [ LAN,
 { interface: 'wan', device: 'eth1' } ] }, [ home, gateway ], '10', 1);
check('PPPoE Ethernet port', { interface: [ LAN,
 { interface: 'wan', device: 'eth1', l3_device: 'pppoe-wan', route: DEFAULT_ROUTE } ] }, [ home, gateway ], '10', 1);
check('Wi-Fi uplink', { interface: [ LAN,
 { interface: 'trm_wwan', device: 'phy1-sta0', l3_device: 'phy1-sta0', route: DEFAULT_ROUTE } ] },
 [ home, arp('198.51.100.1', '02', 'phy1-sta0') ], '10', 1);
check('guest network', { interface: [ LAN,
 { interface: 'ssh_guest', device: 'br-guest', l3_device: 'br-guest', route: [] },
 { interface: 'wan', device: 'eth1', l3_device: 'eth1', route: DEFAULT_ROUTE } ] },
 [ home, arp('192.168.3.20', '20', 'br-guest'), gateway ], '10,20', 2);
check('access point LAN route', { interface: [
 { interface: 'lan', device: 'br-lan', l3_device: 'br-lan', route: DEFAULT_ROUTE },
 { interface: 'wan', device: 'br-lan', route: DEFAULT_ROUTE } ] }, [ home ], '10', 1);
check('interface list unavailable', {}, [ home, gateway ], '10,01', 2);

// Leases and Wi-Fi clients are independent from the ARP filter.
global.mock_leases = '0 02:00:00:00:00:10 192.168.1.10 laptop *\n';
global.mock_wireless = { radio0: { interfaces: [ { section: 'home', ifname: 'phy0-ap0',
 stations: { '02:00:00:00:00:30': { signal: -50 } } } ] } };
global.mock_interfaces = { interface: [ LAN, { interface: 'wan', device: 'eth1', l3_device: 'eth1' } ] };
global.mock_arp = HEAD + home + gateway;
const merged = read_connected_devices().data;
if (merged.totals.online != 2 || merged.totals.wireless != 1 || merged.totals.ethernet != 1 ||
 merged.devices[0].hostname != 'laptop') {
 printf('FAIL: lease and Wi-Fi merge: %J\n', merged);
 exit(1);
}
printf('PASS: connected devices count home networks and exclude upstream neighbours\n');
EOF_RUNNER
ucode -L "$TMP" "$TMP/runner.uc" || fail 'connected devices runtime contract failed'
