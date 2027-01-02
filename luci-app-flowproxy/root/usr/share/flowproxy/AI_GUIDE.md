# FlowProxy AI Configuration & Operations Guide

> Installed path on router: `/usr/share/flowproxy/AI_GUIDE.md`
> Repository path: `luci-app-flowproxy/root/usr/share/flowproxy/AI_GUIDE.md`

This document is the authoritative, machine-friendly reference for configuring, auditing, and troubleshooting `luci-app-flowproxy` on OpenWrt (`fw4` + `nftables`).

---

## 1. Architecture & Packet Flow Contract

FlowProxy runs on the OpenWrt main router and diverts matched IPv4 TCP/UDP traffic to a proxy gateway (such as Mihomo or Sing-box) via kernel `nftables` + policy routing (`ip rule` / `ip route`), while keeping China mainland and private traffic on direct WAN forwarding.

### nftables table (`table inet flowproxy`, atomic `flush + load`)

1. **`LAN_MARKFLOW_TCP` / `LAN_MARKFLOW_UDP`** (`type filter hook prerouting priority mangle; policy accept;`)
   Rule evaluation order:
   1. **Ingress interface guard (`iifname`)**:
      - If `global.proxy_interfaces` is set (multi-select whitelist of logical OpenWrt interfaces): resolves each logical interface to its L3 device (e.g., `lan` -> `br-lan`) and skips all other interfaces via `iifname != { ... } return`.
      - If `global.proxy_interfaces` is empty (default): automatically excludes `lo` and all firewall zones named `wan*` (`iifname { "lo", ... } return`).
   2. `fib daddr type { unspec, local, anycast, multicast } counter return`
   3. Proxy gateway bidirectional bypass:
      - `ip saddr <proxy_ip> ... return` (prevents proxy outbound loop)
      - `ip daddr <proxy_ip> ... return` (direct access to proxy gateway management/API)
   4. If `dns_proxy_enabled=1` and `dns_hijack=1`: `dport 53 return` (handled by `LAN_DNS_HIJACK`).
   5. If `fakeip_enabled=1`: `ip daddr <fakeip_range> ... meta mark set <mark> accept` (runs **before** all user bypass rules so FakeIP traffic never leaks to WAN).
   6. User rules (`tcp_rule` / `udp_rule`) evaluated top-to-bottom (`return`, `proxy`, `accept`, `drop`).
   7. Default fallback: `meta mark set <traffic_mark>`.

2. **`LAN_DNS_HIJACK`** (`type nat hook prerouting priority dstnat - 5`, active when `dns_proxy_enabled=1` and `dns_hijack=1`):
   - Applies the same `iifname` guard, excludes `ip saddr <proxy_ip>`, redirects IPv4 TCP/UDP port 53 to local `dnsmasq`.

3. **`LAN_IPV6_BLOCK`** (`type filter hook forward priority filter - 1`, active when `ipv6_mode=reject_wan`):
   - Allows `ct state established,related`, applies the same `iifname` guard, rejects new LAN-initiated `2000::/3` TCP/UDP forwarding with ICMPv6 `admin-prohibited`.

### Policy Routing & Sysctl
- `ip rule`: `fwmark <traffic_mark> lookup <routing_table> priority <rule_priority>` (default `0x666`, table `888`, priority `10000`).
- `ip route`: `default via <proxy_server_ip_addr> dev <resolved_iface> table <routing_table>`.
- Outgoing interface (`resolved_iface`) is auto-detected by longest-prefix match against local interface subnets (`global.interface='auto'`).
- **LAN-side proxy**: disables `send_redirects` on `all` and `<resolved_iface>` to prevent ICMP Redirect triangles; restored on stop.
- **WAN-side proxy** (interface belongs to a `wan*` zone): leaves `send_redirects` untouched; if `rp_filter` on `<resolved_iface>` is `1` (strict), relaxes it to `2` (loose) to prevent asymmetric return packet drops in multi-WAN/PPPoE setups; restored on stop.

### DNS & Failover (`dnsmasq`)
- When `dns_proxy_enabled=1`: backs up `dhcp.@dnsmasq[0]` (`noresolv`, `dns_redirect`, `filter_aaaa`, `cachesize`, `server`) to `flowproxy.dns_backup`, sets `noresolv=1`, `dns_redirect=0`, `server=<proxy_ip>#<port>`.
- When `dns_proxy_enabled=1` and `fakeip_enabled=1`: additionally sets `dhcp.@dnsmasq[0].cachesize='0'` to prevent stale FakeIP caching on the router.
- When `ipv6_mode` is `filter_aaaa` or `reject_wan`: sets `dhcp.@dnsmasq[0].filter_aaaa='1'`.
- On service stop or Watchdog hot-degrade: removes `table inet flowproxy`, flushes policy route/rule, and restores `dnsmasq` from backup.

---

## 2. UCI Configuration Reference (`/etc/config/flowproxy`)

| Option (`flowproxy.global.*`) | Type / Default | Notes |
| :--- | :--- | :--- |
| `enabled` | bool (`0`) | Master switch |
| `tcp_enabled` / `udp_enabled` | bool (`1` / `1`) | At least one must be `1` |
| `proxy_server_ip_addr` | ipv4 (empty) | Required; must reside in a local interface subnet (LAN or WAN) |
| `proxy_interfaces` | list (empty) | Logical interface names (e.g., `lan`, `easytier`). Empty = all non-`wan*` interfaces |
| `interface` | string (`auto`) | Outbound interface to proxy server; `auto` recommended |
| `ipv6_mode` | enum (`ignore`) | `ignore` / `filter_aaaa` / `reject_wan` |
| `dns_proxy_enabled` | bool (`0`) | Applies globally to `dhcp.@dnsmasq[0]` |
| `proxy_server_dns_port` | port (`53`) | Proxy DNS listening port |
| `dns_hijack` | bool (`0`) | Intercept TCP/UDP 53 on active interfaces |
| `fakeip_enabled` | bool (`0`) | Force `<fakeip_range>` to proxy before bypass rules; sets `dnsmasq.cachesize=0` when DNS redirection is on |
| `fakeip_range` | cidr4 (`198.18.0.0/15`) | FakeIP pool assigned by proxy server |
| `monitor_enabled` | bool (`0`) | Watchdog ARP/Ping (+ optional UDP DNS) failover |
| `monitor_interval` | uint (`5`, min `2`) | Seconds between probes |
| `monitor_fail_threshold` | uint (`3`, min `1`) | Failures to trigger hot-degrade |
| `monitor_recover_threshold` | uint (`2`, min `1`) | Successes to trigger hot-recover |
| `monitor_dns_check` | bool (`0`) | Probe `nslookup -port=<dns_port> localhost <proxy_ip>` |
| `traffic_mark` | hex/uint (`0x666`) | fwmark value |
| `routing_table` | uint (`888`) | Custom routing table ID |
| `rule_priority` | uint (`10000`) | `ip rule` priority |

---

## 3. Recommended Configuration Templates

### Template A: LAN-Side Proxy + Mihomo FakeIP (Recommended)
Best paired with Mihomo `fake-ip-filter` including `geosite:cn` (mainland domains return real IPs for direct WAN forwarding; overseas domains return `198.18.x.x` for proxy forwarding) and `profile.store-fake-ip: true`.
```sh
uci set flowproxy.global.enabled='1'
uci set flowproxy.global.proxy_server_ip_addr='192.168.10.21'
uci set flowproxy.global.dns_proxy_enabled='1'
uci set flowproxy.global.proxy_server_dns_port='53'
uci set flowproxy.global.fakeip_enabled='1'
uci set flowproxy.global.fakeip_range='198.18.0.0/15'
uci set flowproxy.global.ipv6_mode='filter_aaaa'
uci set flowproxy.global.monitor_enabled='1'
uci set flowproxy.global.monitor_dns_check='1'
uci commit flowproxy
/etc/init.d/flowproxy restart
```

### Template B: Secondary Router with WAN-Side Proxy
Router WAN is `192.168.1.2/24`, primary router is `192.168.1.1`, proxy gateway is `192.168.1.254` on the WAN subnet:
```sh
uci set flowproxy.global.enabled='1'
uci set flowproxy.global.proxy_server_ip_addr='192.168.1.254'
uci set flowproxy.global.interface='auto'
uci set flowproxy.global.dns_proxy_enabled='1'
uci set flowproxy.global.monitor_enabled='1'
uci commit flowproxy
/etc/init.d/flowproxy restart
```

### Template C: Multi-VLAN / VPN Whitelist (Divert `lan` only, exclude Guest/IoT/EasyTier)
```sh
uci -q delete flowproxy.global.proxy_interfaces
uci add_list flowproxy.global.proxy_interfaces='lan'
uci commit flowproxy
/etc/init.d/flowproxy reload
```

---

## 4. Operational Boundaries & Diagnostics

- **DNS scope**: `dns_proxy_enabled` modifies `dhcp.@dnsmasq[0]` globally, even when `proxy_interfaces` restricts nftables diversion to a subset of interfaces.
- **IPv6 + FakeIP**: Always set `ipv6_mode` to `filter_aaaa` or `reject_wan` (or set `dns.ipv6: false` on Mihomo) when using FakeIP to avoid IPv6 FakeIP blackholes.
- **Bypass devices under full FakeIP**: Because FakeIP rules precede `@no_proxy_src_mac` / `@no_proxy_src_ip_v4`, devices using router DNS that receive `198.18.x.x` will still reach the proxy instead of blackholing to WAN. To bypass the proxy completely for a device, use selective `fake-ip-filter` (`geosite:cn`) or assign direct DNS to that device via DHCP.
- **Diagnostics**:
  ```sh
  ubus call luci.flowproxy get_status
  ubus call luci.flowproxy get_runtime_config
  nft -t list table inet flowproxy
  ip rule show && ip route show table 888
  tail -n 100 /var/log/flowproxy.log
  ```
