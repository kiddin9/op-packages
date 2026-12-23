# luci-app-secbox

LuCI support for SecBox (Network Security & NFTables IP Set Management).

`luci-app-secbox` provides a clean, responsive, and native LuCI web interface for managing [secboxd](https://github.com/permails/secboxd) and `nftables`-based network security rules on OpenWrt systems.

---

## Features

- **Real-Time Overview**: High-efficiency dashboard displaying active service status, total element counts, execution time, uplink bindings, and NFT set parameters.
- **Rule Management**: Dedicated UI views for managing system and user-defined allowlists, blocklists, and custom threat feed sources.
- **Set Reporting**: Detailed NFT set hit/worst metrics and statistics covering SYN/UDP/ICMP flood mitigations and invalid connection drops.
- **Unified Log Viewer**: Streamlined real-time log viewer filtering firewall block events and `secboxd` processing logs.
- **Native OpenWrt Design**: 100% compliant with standard LuCI CBI/JavaScript components, zebra-striped data tables, and dark mode themes.

---

## Dependencies

Runtime and build dependencies:

- `secboxd` ([https://github.com/permails/secboxd](https://github.com/permails/secboxd))
- `luci-base`
- `msmtp` (Email notification support)

---

## Build Instructions

### 1. Add to OpenWrt Buildroot

Clone the repository into your OpenWrt source tree under the `package/` directory:

```bash
cd /path/to/openwrt

# Clone secboxd backend + luci-app-secbox frontend into package/
git clone https://github.com/permails/secboxd.git package/secboxd
git clone https://github.com/permails/luci-app-secbox.git package/luci-app-secbox

# Option B: Add to custom feeds (custom.feeds.conf)
# src-git secboxd https://github.com/permails/secboxd.git
# src-git secbox https://github.com/permails/luci-app-secbox.git
```

Update and install feeds if using external feed sources:

```bash
./scripts/feeds update -a
./scripts/feeds install -a
```

### 2. Configure Package Selection

Run the menu configuration utility:

```bash
make menuconfig
```

Navigate to:
```text
LuCI --->
    3. Applications --->
        <*> luci-app-secbox
```

### 3. Compile Package

To compile the single package and verify build output:

```bash
make package/luci-app-secbox/compile V=s
```

The resulting `.ipk` / `.apk` package will be located in:
```text
bin/packages/<architecture>/base/luci-app-secbox_26.12-1_all.ipk
```

---

## Manual Installation on Router

Transfer the compiled package to your router and install via `opkg`:

```bash
scp bin/packages/<arch>/base/luci-app-secbox_26.12-1_all.ipk root@192.168.1.1:/tmp/
ssh root@192.168.1.1

# Install package
opkg update
opkg install /tmp/luci-app-secbox_26.12-1_all.ipk

# Clear LuCI index cache
rm -rf /var/luci-indexcache* /tmp/luci-indexcache* /tmp/luci-modulecache
/etc/init.d/rpcd reload
/etc/init.d/uhttpd restart
```

Access the web interface at:
`http://192.168.1.1/cgi-bin/luci/admin/services/secbox`

---

## Project Structure

```text
luci-app-secbox/
├── Makefile                                # OpenWrt package build definition
├── root/
│   ├── etc/uci-defaults/                  # Post-install housekeeping scripts
│   └── usr/share/
│       ├── luci/menu.d/                   # LuCI routing and navigation entries
│       └── rpcd/acl.d/                    # RPCD ACL permission declarations
├── htdocs/
│   └── luci-static/resources/view/secbox/ # Frontend JavaScript controllers
│       ├── overview.js                    # Status overview view
│       ├── settings.js                    # Configuration settings view
│       ├── allowlist.js                   # Allowlist & domain/DDNS management
│       ├── blocklist.js                   # Blocklist & domain/DDNS management
│       ├── custom.css                     # Adaptive Light/Dark LuCI styling
│       ├── feeds.js                       # Custom threat feed editor
│       ├── setreport.js                   # NFT set metrics, search, and map
│       ├── logs.js                        # Unified firewall & daemon log viewer
│       └── map.html                       # GeoIP map view
└── po/                                    # Internationalization sources (i18n)
    └── zh_Hans/secbox.po                  # Simplified Chinese localization
```

---

## Configuration

UCI configuration file: `/etc/config/secbox`

Supported CLI actions:

```bash
/etc/init.d/secbox start      # Start secboxd and load NFT sets
/etc/init.d/secbox stop       # Stop secboxd and flush active sets
/etc/init.d/secbox restart    # Full restart
/etc/init.d/secbox reload     # Refresh feeds and reload sets
ubus call luci.secbox status  # Query runtime status, metrics, and uplinks
ubus call luci.secbox report  # Generate latest NFT set statistics report
```

---

## Acknowledgments

SecBox (`luci-app-secbox` and `secboxd`) is inspired by and refactored from the OpenWrt **banIP** project ([openwrt/packages/net/banip](https://github.com/openwrt/packages/tree/master/net/banip)). Special thanks to **Dirk Brenken (dibdot)** and all banIP contributors for their pioneering design and open-source foundation.

---

## Maintainer

- **Maintainer**: permails <logo@permails.com>
- **License**: Apache-2.0
