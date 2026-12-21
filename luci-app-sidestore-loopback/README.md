# luci-app-sidestore-loopback

A native **LuCI** app for **OpenWrt 25.12+** (`fw4` / `nftables` / **APKv3**) that reflects traffic sent to `10.7.0.1` back to the device that sent it. This lets iOS sideloading and developer-tunnel apps such as **SideStore** and **Locus** work **without running `localdevVPN`** on the iPhone. With `localdevVPN` no longer needed, the iOS VPN slot stays free for a real VPN such as WireGuard.

The loopback runs on the router, so it works for any iPhone or iPad on your home Wi-Fi (`br-lan`), and also for devices connected through a WireGuard tunnel back to your router (see [Using it over VPNs like WireGuard](#3-using-it-over-vpns-like-wireguard-and-the-wi-fi-requirement)).

> **About the `.apk` file:** OpenWrt 25.12 replaced `opkg` (`.ipk`) with Alpine's `apk-tools` v3 (**APKv3**). Its packages are `.apk` files in the `ADBd` binary container format. They are **not** Android APKs, and they are not the older `.ipk` archives.

**Contents**

1. [How it works](#1-how-it-works)
2. [How to use it](#2-how-to-use-it)
3. [Using it over VPNs like WireGuard, and the Wi-Fi requirement](#3-using-it-over-vpns-like-wireguard-and-the-wi-fi-requirement)
4. [Firmware upgrades (`sysupgrade`) and `owut`](#firmware-upgrades-sysupgrade-and-owut)
5. [Repository layout](#repository-layout) · [Credits](#credits) · [License](#license)

---

## 1. How it works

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

## 2. How to use it

### Step 1: Install the package (OpenWrt 25.12+)

**Option A: download directly on the router (SSH in as `root`)**

```sh
wget -O /tmp/luci-app-sidestore-loopback-1.0.0-r2.apk \
  https://github.com/taney/luci-app-sidestore-loopback/releases/latest/download/luci-app-sidestore-loopback-1.0.0-r2.apk
apk add --allow-untrusted /tmp/luci-app-sidestore-loopback-1.0.0-r2.apk
```

Stock OpenWrt ships `uclient-fetch` as `wget`. If `wget` is missing or fails, use:

```sh
uclient-fetch -O /tmp/luci-app-sidestore-loopback-1.0.0-r2.apk \
  https://github.com/taney/luci-app-sidestore-loopback/releases/latest/download/luci-app-sidestore-loopback-1.0.0-r2.apk
```

**Option B: copy it from your computer with `scp`**

```sh
# on your computer
scp luci-app-sidestore-loopback-1.0.0-r2.apk root@<router-ip>:/tmp/
ssh root@<router-ip> 'apk add --allow-untrusted /tmp/luci-app-sidestore-loopback-1.0.0-r2.apk'
```

`--allow-untrusted` is needed because this package isn't signed by a key in the router's trusted key list. To check the download first, compare its hash with `SHA256SUMS.txt` from the [v1.0.0-r2 release](https://github.com/taney/luci-app-sidestore-loopback/releases/tag/v1.0.0-r2):

```sh
sha256sum /tmp/luci-app-sidestore-loopback-1.0.0-r2.apk
```

If **SideStore Loopback** doesn't appear in the LuCI menu right away, clear the LuCI cache:

```sh
rm -f /tmp/luci-indexcache.*; rm -rf /tmp/luci-modulecache/; /etc/init.d/rpcd reload
```

### Step 2: Configure it in LuCI

1. Open **Services → SideStore Loopback** in the LuCI web interface.
2. Tick **Enable Loopback**. The package installs with it **disabled**, so this step is required.
3. **Target IPv4 Address**: leave it as `10.7.0.1` unless your app uses a different tunnel address.
4. **Interfaces**: keep `br-lan` for home Wi-Fi. If you also use WireGuard, add your WireGuard interface (for example `wg0`).
5. Click **Save & Apply**.

### Step 3: Verify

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

## 3. Using it over VPNs like WireGuard, and the Wi-Fi requirement

### It works over WireGuard

When your iPhone is connected to your home router through WireGuard, for example from cellular or another Wi-Fi network, its traffic arrives on the router's WireGuard interface instead of `br-lan`. The same reflection rule works there too, as long as three things are set up:

1. **Add the WireGuard interface in LuCI.** Go to **Services → SideStore Loopback → Interfaces** and add your WireGuard interface name, for example `wg0`. Check the name with `wg show interfaces`. Then click **Save & Apply**.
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

## Firmware upgrades (`sysupgrade`) and `owut`

OpenWrt `sysupgrade` does not reinstall locally installed custom packages. To handle this, the `post-install` and `post-upgrade` scripts add these paths to `/etc/sysupgrade.conf`, skipping any that are already listed:

```
/etc/config/sidestore_loopback
/etc/init.d/sidestore-loopback
/usr/share/luci/menu.d/luci-app-sidestore-loopback.json
/usr/share/rpcd/acl.d/luci-app-sidestore-loopback.json
/www/luci-static/resources/view/sidestore-loopback/overview.js
/etc/rc.d/S95sidestore-loopback
```

The files are then kept across `sysupgrade`. `pre-deinstall` removes only these lines when you uninstall the package.

**`owut` / Attended Sysupgrade note:** `owut` builds a new image from the packages listed in apk's installed database. It may warn about or fail on `luci-app-sidestore-loopback` because the package isn't in the official online repositories. If that happens, exclude it from the image request, for example with `owut upgrade --remove luci-app-sidestore-loopback`. The preserved files in `/etc/sysupgrade.conf` still carry the app over.

## Repository layout

```
Makefile                                   OpenWrt/LuCI package Makefile
root/etc/config/sidestore_loopback         default UCI config (disabled by default)
root/etc/init.d/sidestore-loopback         procd init script that installs the nftables rule
root/usr/share/luci/menu.d/                LuCI menu entry (Services → SideStore Loopback)
root/usr/share/rpcd/acl.d/                 rpcd ACL for the sidestore_loopback UCI config
htdocs/luci-static/resources/view/...      LuCI settings page
scripts/post-install, post-upgrade         register files in /etc/sysupgrade.conf
scripts/pre-deinstall                      remove those /etc/sysupgrade.conf entries
LICENSE                                    Apache License 2.0
```

The prebuilt `.apk` is attached to the [GitHub Releases](https://github.com/taney/luci-app-sidestore-loopback/releases) page and is not stored in the git history. You can also build the package in the OpenWrt 25.12 SDK or buildroot by placing this directory under `feeds/luci/applications/`.

## Credits

- **Taney Dich**: concept, and testing on OpenWrt 25.12.6 and iOS 27.1.
- **Grok Bot**: implementation and packaging for OpenWrt 25.12 (APKv3).

## License

Licensed under the [Apache License 2.0](LICENSE).
