<p align="center">
  <img src="docs/images/hero.png" alt="SideStore Loopback v1.1.0-r1 — OpenWrt LuCI app that reflects 10.7.0.1 loopback traffic on your router, showing the live Overview status table and the Devices picker" width="100%">
</p>

<h1 align="center">SideStore Loopback for OpenWrt</h1>

<p align="center">
  <a href="https://github.com/taney/luci-app-sidestore-loopback/releases/latest"><img src="https://img.shields.io/github/v/release/taney/luci-app-sidestore-loopback?label=release&color=00b5e2" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/OpenWrt-25.12%2B-00b5e2?logo=openwrt&logoColor=white" alt="OpenWrt 25.12+">
  <img src="https://img.shields.io/badge/LuCI-fw4%20%2F%20nftables-0f2942" alt="LuCI, fw4 / nftables">
  <img src="https://img.shields.io/badge/package-APKv3-0f2942" alt="APKv3 package">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache--2.0-blue" alt="Apache License 2.0"></a>
</p>

<p align="center">
  <b>Refresh SideStore, Locus, and other iOS sideloading apps without <code>localdevVPN</code>.</b><br>
  A native LuCI app that makes your OpenWrt router reflect traffic sent to <code>10.7.0.1</code> back to the iPhone or iPad that sent it.
</p>

---

`luci-app-sidestore-loopback` is a native **LuCI** app for **OpenWrt 25.12+** (`fw4` / `nftables` / **APKv3**). It reflects traffic sent to `10.7.0.1` back to the device that sent it, which lets iOS sideloading and developer-tunnel apps such as **SideStore** and **Locus** work **without running `localdevVPN`** on the iPhone. With `localdevVPN` no longer needed, the iOS VPN slot stays free for a real VPN such as WireGuard.

The loopback runs on the router, so it works for any iPhone or iPad on your home Wi-Fi (`br-lan`), and also for devices connected through a WireGuard tunnel back to your router (see [Using it over VPNs like WireGuard](#using-it-over-vpns-like-wireguard-and-the-wi-fi-requirement)).

> **About the `.apk` file:** OpenWrt 25.12 replaced `opkg` (`.ipk`) with Alpine's `apk-tools` v3 (**APKv3**). Its packages are `.apk` files in the `ADBd` binary container format. They are **not** Android APKs, and they are not the older `.ipk` archives.

**Contents**

- [Features](#features)
- [LuCI Interface](#luci-interface)
- [How It Works](#how-it-works)
- [Installation](#installation)
- [Configuration](#configuration)
- [Verify & Uninstall](#verify--uninstall)
- [Using It over VPNs like WireGuard, and the Wi-Fi Requirement](#using-it-over-vpns-like-wireguard-and-the-wi-fi-requirement)
- [Firmware Upgrades (`sysupgrade`) and `owut`](#firmware-upgrades-sysupgrade-and-owut)
- [CLI-Only Alternative (No Package Required)](#cli-only-alternative-no-package-required)
- [Changelog](#changelog)
- [Repository Layout](#repository-layout)
- [Publishing a Release](#publishing-a-release)
- [Credits](#credits) · [License](#license)

---

## Features

- **No `localdevVPN` on iOS.** The router does the reflection that `localdevVPN` used to do on the phone, so the single iOS VPN slot stays free for WireGuard or another real VPN.
- **No app changes.** SideStore and Locus keep sending pairing traffic to `10.7.0.1`, the same address `localdevVPN` used.
- **One stateless `nftables` rule.** A `prerouting` filter rule at priority `-350` with `notrack` swaps the source and destination IPv4 addresses of packets sent to the target IP. It lives in its own `table ip sidestore`, separate from `fw4`.
- **LAN and WireGuard.** Reflect traffic arriving on `br-lan`, and add your WireGuard interface (for example `wg0`) to cover devices tunneled back to the router.
- **Configurable target address.** Defaults to `10.7.0.1`; change it in LuCI if your app uses a different tunnel address.
- **LuCI settings page** under **Services → SideStore Loopback**, backed by the UCI config `/etc/config/sidestore_loopback` and reloaded automatically by `procd` when the config changes.
- **Native device selector.** The **Devices** option uses LuCI's built-in multi-select device picker, so you can pick `br-lan`, `wg0`, and other devices from a list or type a device name.
- **Live status on the settings page.** An **Overview** table shows whether the loopback is active, the IPv4 address, devices, packet count, and traffic from the live `nftables` rule, and warns when the rule differs from the saved settings.
- **Validated, atomic updates.** The service checks the enabled flag, IPv4 address, and device names, and replaces the `nftables` table in a single transaction, so an invalid setting or a failed update leaves the previous rule in place.
- **Disabled by default.** Nothing changes on the router until you tick **Enable**.
- **Survives firmware upgrades.** The install scripts register the app's files, including the `status.js` module, in `/etc/sysupgrade.conf`.
- **Clean uninstall.** `apk del` removes the package, deletes the `nftables` table, and removes its `sysupgrade.conf` entries.

---

## LuCI Interface

<p align="center">
  <img src="docs/images/luci-settings.png" alt="LuCI: Services → SideStore Loopback v1.1.0-r1 page with the live Overview table showing Active, 10.7.0.1, br-lan, wg0, and Settings with Enable ticked, IPv4 address 10.7.0.1, and Devices br-lan and wg0 selected" width="900">
</p>

<p align="center"><i>Services → SideStore Loopback in <code>v1.1.0-r1</code>: the live <b>Overview</b> table (status, IPv4 address, devices, packets, traffic) above <b>Settings</b>, with <b>Enable</b> ticked and <code>br-lan</code> and <code>wg0</code> selected in the <b>Devices</b> picker.</i></p>

---

## How It Works

### At a glance

```mermaid
flowchart LR
    A["iPhone / iPad<br/>SideStore or Locus"] -- "src 10.0.0.23 → dst 10.7.0.1:49152" --> B{"OpenWrt router<br/>nftables prerouting, priority -350"}
    B -- "swap src/dst:<br/>src 10.7.0.1 → dst 10.0.0.23:49152" --> A
    A --> C["remotepairingd accepts it<br/>as an external connection"]
```


### The problem

SideStore, Locus, and similar apps talk to iOS's developer-pairing service, `remotepairingd`, which listens on **TCP port `49152`**. iOS only accepts these connections when they look like they come from *outside* the device, over the network. An app on the same iPhone can't simply connect to its own `127.0.0.1`/`localhost`.

`localdevVPN` works around this by running a **local packet-tunnel VPN on the iPhone**. It gives the phone a fake "remote" address, `10.7.0.1`, and reflects packets sent to that address back into the phone, so iOS treats them as coming from the network. The downside is that `localdevVPN` takes the **one VPN slot** iOS allows at a time, so you can't use your real VPN (WireGuard, etc.) at the same time.

### The router-side fix

This package moves that reflection off the phone and onto your **OpenWrt router**, so no VPN app is needed on iOS:

1. The iPhone sends its pairing traffic to `10.7.0.1`, the same address `localdevVPN` used, so the apps need no changes.
2. The packet reaches the router (over Wi-Fi on `br-lan`, or through a WireGuard tunnel on `wg0`).
3. A single **stateless `nftables` rule** in the `prerouting` hook, at priority **`-350`**, matches packets that arrive on a configured interface **and** are addressed to `10.7.0.1`.
4. The rule **swaps the source and destination IPv4 addresses**: the destination becomes the iPhone's own address, and the source becomes `10.7.0.1`.
5. The router sends the packet **straight back to the iPhone** it came from. The iPhone receives it as a connection *from* `10.7.0.1` *to* its `remotepairingd` on port `49152`, which is exactly what `localdevVPN` produced.

The rule runs in a `filter` chain rather than a `nat` chain because `nftables` requires `nat` chains to have a priority above `-200`, and this rule has to run very early, before the normal firewall routing decisions. `notrack` keeps connection tracking out of the way, and because the rule keeps no state, it doesn't matter which direction or how many connections are involved.

### Packet-flow example

```
  iPhone (10.0.0.23 on Wi-Fi, or 10.4.11.101 on WireGuard)
     │
     │  (1) SideStore/Locus → remotepairingd
     │      src 10.0.0.23:65261  →  dst 10.7.0.1:49152
     ▼
 ┌──────────────────────── OpenWrt router ────────────────────────┐
 │  nftables: table ip sidestore, prerouting hook, priority -350   │
 │                                                                │
 │  (2) match:  iifname { "br-lan", "wg0" }  ip daddr 10.7.0.1     │
 │  (3) swap:   ip daddr ← ip saddr   (dst becomes 10.0.0.23)      │
 │              ip saddr ← 10.7.0.1   (src becomes 10.7.0.1)      │
 │              notrack                                           │
 └────────────────────────────────────────────────────────────────┘
     │
     │  (4) reflected back to the same iPhone
     │      src 10.7.0.1:65261  →  dst 10.0.0.23:49152
     ▼
  iPhone remotepairingd accepts it as an "external" pairing connection
     │
     │  (5) replies go back to 10.7.0.1 and are reflected the same way
     ▼
  SideStore / Locus tunnel established, with no localdevVPN and the iOS VPN slot free
```

The actual rule, as installed by `/etc/init.d/sidestore-loopback`:

```nft
table ip sidestore {
    chain prerouting {
        type filter hook prerouting priority -350; policy accept;
        iifname { "br-lan" } ip daddr 10.7.0.1 counter ip daddr set ip saddr ip saddr set 10.7.0.1 notrack
    }
}
```

A real capture from a WireGuard client shows the swap happening on the router: the original SYN arrives, and microseconds later the reflected SYN goes back out with the addresses swapped.

```
IP 10.4.11.101.65261 > 10.7.0.1.49152: Flags [SEW] ...   ← from the iPhone
IP 10.7.0.1.65261 > 10.4.11.101.49152: Flags [SEW] ...   ← reflected by OpenWrt
```

---

## Installation

**Requirements:** OpenWrt **25.12 or newer** (which uses `apk` and `fw4`/`nftables`), with LuCI installed. Dependencies `luci-base` and `nftables` are declared by the package.

**Signed APK feed (recommended, no `--allow-untrusted`)**

The signed APKv3 feed is published on GitHub Pages:

- Feed: <https://taney.github.io/luci-app-sidestore-loopback/>
- Index: <https://taney.github.io/luci-app-sidestore-loopback/packages.adb>
- Public key: <https://taney.github.io/luci-app-sidestore-loopback/taney-sidestore-loopback.pem>

SSH into the router as `root`. These commands trust the feed public key, point `apk` at the signed `packages.adb` index, and install the package with signature checks enabled:

```sh
wget -O /etc/apk/keys/taney-sidestore-loopback.pem \
  https://taney.github.io/luci-app-sidestore-loopback/taney-sidestore-loopback.pem &&
    echo https://taney.github.io/luci-app-sidestore-loopback/packages.adb \
        > /etc/apk/repositories.d/sidestore-loopback.list &&
    apk update &&
    apk add luci-app-sidestore-loopback
```

The public key is ECDSA P-256, the same key type OpenWrt 25.12 uses for its own packages. Its SHA-256 is `98a1fdec5ba0e96be5b69db86e51975ad9368ee2b92508be09bd060a3f015d9b`. If `wget` is missing, use `uclient-fetch` with the same arguments.

For later upgrades, run:

```sh
apk update && apk upgrade luci-app-sidestore-loopback
```

`/etc/apk/keys/` and `/etc/apk/repositories.d/` are under `/etc`, so the key and the feed stay configured across `sysupgrade`.

**Fallback: download the `.apk` directly**

Use this if the router cannot reach GitHub Pages. The manual examples use `1.1.0-r1`. For another [release](https://github.com/taney/luci-app-sidestore-loopback/releases), replace that version throughout the commands, including the tag and filenames.

Download on the router:

```sh
wget -O /tmp/luci-app-sidestore-loopback-1.1.0-r1.apk \
  https://github.com/taney/luci-app-sidestore-loopback/releases/download/v1.1.0-r1/luci-app-sidestore-loopback-1.1.0-r1.apk &&
wget -O /tmp/SHA256SUMS.txt \
  https://github.com/taney/luci-app-sidestore-loopback/releases/download/v1.1.0-r1/SHA256SUMS.txt
```

Or copy the same two files from your computer with `scp`. Replace `192.168.1.1` with your router's IP address.

```sh
scp luci-app-sidestore-loopback-1.1.0-r1.apk SHA256SUMS.txt root@192.168.1.1:/tmp/
ssh root@192.168.1.1
```

Then, on the router, install only if the checksum matches. A direct file install skips the feed, so it uses `--allow-untrusted`:

```sh
cd /tmp &&
    awk '$2 == "luci-app-sidestore-loopback-1.1.0-r1.apk"' SHA256SUMS.txt | sha256sum -c - &&
    apk add --allow-untrusted ./luci-app-sidestore-loopback-1.1.0-r1.apk
```

If **SideStore Loopback** doesn't appear in the LuCI menu right away, clear the LuCI cache:

```sh
rm -f /tmp/luci-indexcache.*; rm -rf /tmp/luci-modulecache/; /etc/init.d/rpcd reload
```

---

## Configuration

In LuCI, open **Services → SideStore Loopback**:

| Setting | Default | What it does |
| --- | --- | --- |
| **Enable** | off | Turns the reflection rule on. The package installs with it **disabled**, so tick this box. |
| **IPv4 address** | `10.7.0.1` | The **IPv4 address** and **Devices** options appear once **Enable** is ticked. The address the router reflects back to the sender. Leave it as `10.7.0.1` unless your app uses a different tunnel address. |
| **Devices** | `br-lan` | Devices allowed to use the loopback, chosen with LuCI's multi-select device picker or typed in. Keep `br-lan` for home Wi-Fi, and add your WireGuard interface (for example `wg0`) if you use WireGuard. |

Then click **Save & Apply**.

The same settings live in `/etc/config/sidestore_loopback`:

```
config settings 'main'
	option enabled '1'
	option target_ip '10.7.0.1'
	list iface 'br-lan'
	list iface 'wg0'
```

From SSH you can change them with UCI, for example:

```sh
uci set sidestore_loopback.main.enabled='1'
uci add_list sidestore_loopback.main.iface='wg0'
uci commit sidestore_loopback
/etc/init.d/sidestore-loopback reload
```

---

## Verify & Uninstall

### Verify

In LuCI, the **Overview** table at the top of **Services → SideStore Loopback** shows the active IPv4 address, devices, packet count, and traffic directly from nftables. It refreshes automatically and warns if the rule differs from the UCI settings. **Active** means the rule is installed, **Disabled** means the loopback is off and no rule is present, and **Not Found** means the loopback is enabled but no matching rule is present. **No information available** means LuCI could not read or recognize the rule.

Show the active rule and its packet counter:

```sh
nft list table ip sidestore
```

You should see something like this:

```
table ip sidestore {
        chain prerouting {
                type filter hook prerouting priority -350; policy accept;
                iifname { "wg0", "br-lan" } ip daddr 10.7.0.1 counter packets 14 bytes 704 ip daddr set ip saddr ip saddr set 10.7.0.1 notrack
        }
}
```

Open SideStore or Locus on the iPhone, then run the command again. If the `packets` counter goes up, the router is seeing and reflecting the app's traffic.

The previous rule stays active if validation fails or nftables rejects the update.
If the active rule differs from the settings saved in LuCI, check the router log:

```sh
logread -e sidestore-loopback
```

To watch the reflection live (install with `apk add tcpdump` if needed):

```sh
tcpdump -ni br-lan host 10.7.0.1
```

### Uninstall

```sh
apk del luci-app-sidestore-loopback
```

This removes the package, deletes the `nftables` table, and removes its entries from `/etc/sysupgrade.conf`.

---

## Using It over VPNs like WireGuard, and the Wi-Fi Requirement

### It works over WireGuard

When your iPhone is connected to your home router through WireGuard, for example from cellular or another Wi-Fi network, its traffic arrives on the router's WireGuard interface instead of `br-lan`. The same reflection rule works there too, as long as three things are set up:

1. **Add the WireGuard interface in LuCI.** Go to **Services → SideStore Loopback → Devices** and add your WireGuard interface name, for example `wg0`. Check the name with `wg show interfaces`. Then click **Save & Apply**.
2. **Route `10.7.0.1` into the tunnel on the phone.** In the WireGuard app on the iPhone, make sure `10.7.0.1/32` is covered by the peer's **AllowedIPs**, for example `AllowedIPs = 0.0.0.0/0` (full tunnel), or add `10.7.0.1/32` to a split-tunnel list. Otherwise the phone won't send traffic for `10.7.0.1` through WireGuard.
3. **Allow forwarding in the WireGuard firewall zone.** The reflected packet has to be sent back out through the tunnel. The simplest setup is to put the WireGuard interface in the `lan` zone, which has `forward = ACCEPT`. If WireGuard is in its own zone, that zone must allow forwarding back to itself (WireGuard → WireGuard).

Then check with `nft list table ip sidestore` that `wg0` is listed in `iifname`, and use `tcpdump -ni wg0 host 10.7.0.1` to watch the traffic.

### BUT: stock iOS still needs an active Wi-Fi connection

The router can reflect packets correctly, but on **stock (non-jailbroken) iOS**, Apple's `remotepairingd` daemon (TCP port `49152`) **only listens while the iPhone is connected to a Wi-Fi network** (`en0`).

- **On cellular alone (Wi-Fi off):** `remotepairingd` stops listening. The iPhone answers the reflected connection on port `49152` with a **TCP reset (`RST`)**, so SideStore or Locus can't start a new tunnel, even though the OpenWrt rule is working. Neither `localdevVPN` nor this router loopback can get around this, because it's a restriction inside iOS.
- **On Wi-Fi:** `remotepairingd` is listening, and the loopback works over home Wi-Fi and over WireGuard.

A capture on `wg0` while the phone was on cellular alone shows the router reflecting correctly, followed by the iPhone resetting the connection:

```
IP 10.4.11.101.65261 > 10.7.0.1.49152: Flags [SEW] ...   ← from the iPhone
IP 10.7.0.1.65261 > 10.4.11.101.49152: Flags [SEW] ...   ← reflected by OpenWrt  ✔
IP 10.4.11.101.49152 > 10.7.0.1.65261: Flags [R.]  ...   ← iPhone resets: remotepairingd not listening ✘
```

No app, Shortcut, or Settings toggle on stock iOS can force `remotepairingd` on without Wi-Fi.

### Practical workarounds away from home

- **Connect to *any* Wi-Fi while using WireGuard.** A coffee shop, a friend's network, your car, or **another phone's Personal Hotspot** all work. Joining Wi-Fi wakes `remotepairingd`, and the WireGuard tunnel carries the traffic to your OpenWrt router, which reflects it. Even a Wi-Fi network with no internet access is enough to keep `en0` connected.
- **For Locus:** start the location spoof **while still on Wi-Fi**. Once it's running, it can keep working after you switch to cellular, as Locus itself notes: *"Start a spoof on Wi-Fi first; it can keep working on cellular afterward."*

---

## Firmware Upgrades (`sysupgrade`) and `owut`

OpenWrt `sysupgrade` does not reinstall locally installed custom packages. To handle this, the `post-install` and `post-upgrade` scripts add these paths to `/etc/sysupgrade.conf`, skipping any that are already listed:

```
/etc/config/sidestore_loopback
/etc/init.d/sidestore-loopback
/usr/share/luci/menu.d/luci-app-sidestore-loopback.json
/usr/share/rpcd/acl.d/luci-app-sidestore-loopback.json
/www/luci-static/resources/view/sidestore-loopback/overview.js
/www/luci-static/resources/sidestore_loopback/status.js
/etc/rc.d/S95sidestore-loopback
```

The files are then kept across `sysupgrade`. `pre-deinstall` removes only these lines when you uninstall the package.

**`owut` / Attended Sysupgrade note:** `owut` builds a new image from the packages listed in apk's installed database. It may warn about or fail on `luci-app-sidestore-loopback` because the package isn't in the official online repositories. If that happens, exclude it from the image request, for example with `owut upgrade --remove luci-app-sidestore-loopback`. The preserved files in `/etc/sysupgrade.conf` still carry the app over.

---

## CLI-Only Alternative (No Package Required)

If you don't need the LuCI UI (the toggle switch, device picker, validation, and live packet/traffic stats) and want zero-friction Attended Sysupgrade / `owut` without excluding an external `.apk`, you can drop a single file into `/etc/nftables.d/`. `fw4` loads every `*.nft` file in that directory automatically inside `table inet fw4`, and `sysupgrade` preserves `/etc/nftables.d/` natively, so there is no package to install or exclude.

SSH in as `root` and create the file:

```sh
cat << 'EOF' > /etc/nftables.d/99-sidestore.nft
chain sidestore_prerouting {
  type filter hook prerouting priority -350; policy accept;
  iifname "br-lan" ip daddr 10.7.0.1 ip daddr set ip saddr ip saddr set 10.7.0.1 notrack
}
EOF
fw4 reload
```

To also cover WireGuard clients, replace `"br-lan"` with `{ "br-lan", "wg0" }` (use your WireGuard interface name if it isn't `wg0`).

`priority -350` is used so the rule runs ahead of `fw4`'s `raw` chains at priority `-300` and ahead of connection tracking at `-200`.

Use either this file or the LuCI package, not both at the same time. If both rules are active, each one swaps the addresses and the second swap undoes the first.

To remove the CLI-only rule:

```sh
rm -f /etc/nftables.d/99-sidestore.nft && fw4 reload
```

---

## Changelog

### [v1.1.0-r1](https://github.com/taney/luci-app-sidestore-loopback/releases/tag/v1.1.0-r1) — OpenWrt 25.12+ (APKv3)

- **Native LuCI device selector:** **Interfaces** is now **Devices** and uses LuCI's built-in multi-select device picker (`tools.widgets.DeviceSelect`), with validation of literal device names.
- **Live status on the settings page:** a new **Overview** table shows status, IPv4 address, devices, packets, and traffic from the live `nftables` rule, refreshed automatically, with a warning when the rule differs from the saved settings.
- **`status.js` module:** the nftables status parsing moved into `/www/luci-static/resources/sidestore_loopback/status.js`, which the install and upgrade scripts now keep in `/etc/sysupgrade.conf` and removal cleans up.
- **Validated, atomic nftables updates:** invalid enabled, IPv4 address, or device values are rejected and logged, and the table is replaced in one transaction so the previous rule stays active on failure.
- Settings labels renamed to **Enable** and **IPv4 address**; both dependent options are shown only while the loopback is enabled.
- **Reproducible builds:** the release workflow pins `apk-tools` 3.0.12 from the Alpine 3.25.1 minirootfs release archive, verified by SHA-256.
- **Automated tests:** CI now runs nftables tests in an isolated network namespace and LuCI status parser tests (19 cases); the release workflow tests installation, upgrade from an older package, configuration preservation, sysupgrade entries, and removal on OpenWrt 25.12.6.
- Upgrades cleanly from `v1.0.0-r2` and keeps your existing `/etc/config/sidestore_loopback` settings.

### [v1.0.0-r2](https://github.com/taney/luci-app-sidestore-loopback/releases/tag/v1.0.0-r2) — OpenWrt 25.12+ (APKv3)

- Native OpenWrt 25.12+ LuCI app for the SideStore / localdevVPN loopback, packaged as APKv3 for `apk`.
- Stateless `nftables` `prerouting` filter rule (priority `-350`, `notrack`) that swaps the source and destination IPv4 addresses for packets sent to `10.7.0.1`.
- LuCI page under **Services → SideStore Loopback** with **Enable Loopback**, **Target IPv4 Address**, and **Interfaces**.
- Works on LAN (`br-lan`) and over WireGuard (add `wg0` under **Interfaces**).
- `post-install` / `post-upgrade` register the package files in `/etc/sysupgrade.conf`; `pre-deinstall` removes them.

---

## Repository Layout

```
Makefile                                   OpenWrt/LuCI package Makefile
.github/workflows/release.yml              manual GitHub Actions release workflow
.github/workflows/pages.yml                build and publish the signed APK feed to GitHub Pages
keys/taney-sidestore-loopback.pem          public key for the signed APK feed
.github/workflows/test.yml                 nftables tests on pull requests and main
.github/scripts/build-apk.sh               build the APK and optional signed indexes
.github/scripts/test-apk.sh                test installation, upgrade and removal
.github/scripts/test-nftables.sh           test service in an isolated Linux network namespace
.github/scripts/test-status.mjs            LuCI status parser tests
.github/workflows/test-status.yml          LuCI status tests on pull requests and main
root/etc/config/sidestore_loopback         default UCI config (disabled by default)
root/etc/init.d/sidestore-loopback         procd init script that installs the nftables rule
root/usr/share/luci/menu.d/                LuCI menu entry (Services → SideStore Loopback)
root/usr/share/rpcd/acl.d/                 rpcd ACL for the sidestore_loopback UCI config
htdocs/luci-static/resources/view/...      LuCI settings page with live Overview status
htdocs/luci-static/resources/sidestore_loopback/status.js  LuCI status parser module
scripts/post-install, post-upgrade         register files in /etc/sysupgrade.conf
scripts/pre-deinstall                      remove those /etc/sysupgrade.conf entries
docs/images/                               hero banner and LuCI screenshot used in this README
LICENSE                                    Apache License 2.0
```

The prebuilt `.apk` is attached to the [GitHub Releases](https://github.com/taney/luci-app-sidestore-loopback/releases) page and is not stored in the git history. You can also build the package in the OpenWrt 25.12 SDK or buildroot by placing this directory under `feeds/luci/applications/`.

## Publishing a Release

Update `PKG_VERSION` or `PKG_RELEASE` in the Makefile, then select **Actions → Release APK → Run workflow**.

The workflow uses the commit timestamp as `SOURCE_DATE_EPOCH` for reproducible builds. It tests installation, upgrade, configuration preservation and removal on OpenWrt before publishing.

The signed GitHub Pages feed is published by **Actions → Publish signed APK feed**. It signs the APK and `packages.adb` with the Actions secret `APK_SIGNING_KEY` (an unencrypted ECDSA P-256 private key) and checks that key against `keys/taney-sidestore-loopback.pem` before publishing. The same secret signs release assets when it is set. With an empty secret, the release workflow publishes the unsigned APK and its checksum.

## Community Ports (Older OpenWrt / GL.iNet)

- **GL.iNet Beryl AX / OpenWrt 21.02 (`opkg`):** [PatrickPro/glinet-app-sidestore-loopback](https://github.com/PatrickPro/glinet-app-sidestore-loopback) — independent third-party backport targeting stock GL.iNet firmware (OpenWrt 21.02) with a native GL.iNet Admin Panel UI and `opkg` feed.

## Credits

- **Taney Dich**: concept, and testing on OpenWrt 25.12.6 and iOS 27.1.
- **Grok Bot**: implementation and packaging for OpenWrt 25.12 (APKv3).

## License

Licensed under the [Apache License 2.0](LICENSE).
