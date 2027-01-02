# OpenWrt package for lookout (plan section 11.1). Scripts only (PKGARCH all): the same
# Makefile gives an .apk with the 25.12 SDK and an .ipk with the 24.10 SDK.
#
# PKGARCH stays "all" on purpose. One file installs on every target (MIPS, ARMv7, ARM64, x86,
# either byte order) and the release has one package per format, not one per architecture. So
# nothing compiled ships here: a C module for conntrack over netlink would make the package
# per-architecture (a build and a test per target, and no install on a target nobody built
# for). The collector reads /proc/net/nf_conntrack instead, with the row filter and the reused
# buffers of lib/lookout/probes/flows_procfs.lua. If a compiled helper is ever worth it, it
# belongs in a package of its own that lookout uses when present and never depends on.
#
# One package, not several: split packages for the map, sync or remote access were weighed and
# left out. On flash (compressed, as staged) the map's files take about 36 kB, sync's 50 kB and
# remote access's 40 kB, of about 1170 kB: that is the most an install skipping one could save,
# and the cost is a second place where a feature can be half installed (the page offers it, the
# files are missing). The flash is saved for everyone instead: stage.sh strips comments and blank lines from every Lua,
# CSS and JS file, and keeps the larger scripts and stylesheets only compressed (manifest, wwwz).
#
# Use it as a feed (the repository's packaging/openwrt directory):
#   echo "src-link lookout /path/to/lookout/packaging/openwrt" >> feeds.conf
#   ./scripts/feeds update lookout && ./scripts/feeds install lookout
#   make defconfig && make package/lookout/compile V=s
# or let dev/build-packages.sh do all of it in the openwrt/sdk Docker images.
# What goes where, with which mode, is packaging/manifest (the tarballs use the same file);
# packaging/stage.sh lays it out from the repository.

include $(TOPDIR)/rules.mk

PKG_NAME:=lookout
PKG_VERSION:=2.1.1
PKG_RELEASE:=3

PKG_SOURCE:=$(PKG_NAME)-$(PKG_VERSION).tar.gz
PKG_SOURCE_URL:=https://codeload.github.com/TheRohit/lookout/tar.gz/v$(PKG_VERSION)?
PKG_HASH:=skip

PKG_MAINTAINER:=TheRohit <26402685+TheRohit@users.noreply.github.com>
PKG_LICENSE:=MIT
PKG_LICENSE_FILES:=LICENSE

include $(INCLUDE_DIR)/package.mk

LOOKOUT_PACKAGING := $(PKG_BUILD_DIR)/packaging

define Package/lookout
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=Web Servers/Proxies
  TITLE:=Network dashboard that runs on the router
  URL:=https://github.com/TheRohit/lookout
  PKGARCH:=all
  DEPENDS:=+lua +luci-lib-jsonc +luci-lib-nixio +libubus-lua +iw
  USERID:=lookout=383:lookout=383
endef

define Package/lookout/description
  lookout shows every device on the network, what it is doing right now, Wi-Fi
  health, DNS activity and history, from a web page served by the router itself.
  After install it waits in setup mode and records nothing until setup is done:
  open the address it prints, or run `lookout setup`.
  Recommended: libubus-lua libuci-lua. Optional by feature: tcpdump-mini (packet
  capture), ca-bundle (downloads), nlbwmon (byte accounting with hardware offload).
  App and provider logos (www/icons.js) are shapes from Simple Icons (CC0) and the
  services' own site icons; the names and logos are trademarks of their owners and
  only label which service a device is talking to.
  Remote access (Tailscale, Cloudflare Tunnel) is set up from Settings; nothing
  for it is installed until you ask.
endef

# /etc/lookout/ (setup code, key) is kept across sysupgrade by files/lookout.keep. It is not
# listed here: the build appends directory conffiles to keep.d, which would list it twice.
define Package/lookout/conffiles
/etc/config/lookout
endef

# the package's files as packaging/manifest lays them out; every page's scripts and stylesheets
# get a content version (plan 3.2), and the larger ones are kept only compressed. No web server
# is a dependency: the init script runs lookout's own (httpd.lua), so a router without uhttpd
# (or with LuCI's on another port) needs nothing more.
define Build/Compile
	sh $(LOOKOUT_PACKAGING)/stage.sh package $(PKG_BUILD_DIR)/root
endef

define Package/lookout/install
	$(CP) $(PKG_BUILD_DIR)/root/. $(1)/
	echo "$(PKG_VERSION)-r$(PKG_RELEASE)" > $(1)/usr/lib/lookout/VERSION
endef

# Upgrade: the default post-upgrade only starts the service, and procd leaves a running instance
# alone, so the old collector would keep running next to the new web pages until a reboot (apk
# runs no prerm on upgrade). Restart it.
define Package/lookout/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
[ "$${PKG_UPGRADE:-0}" = 1 ] && /etc/init.d/lookout restart >/dev/null 2>&1
exit 0
endef

# Removal: the default prerm stops and disables the service (a clean stop that saves history).
# This also drops lookout's own firewall rules and its RAM directory. History (data_dir) and
# settings (/etc/lookout, /etc/config/lookout) stay, so a reinstall needs no setup. On an opkg
# upgrade (PKG_UPGRADE=1) it only stops the service: the new version starts it again.
define Package/lookout/prerm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
/etc/init.d/lookout stop >/dev/null 2>&1
[ "$${PKG_UPGRADE:-0}" = 1 ] && exit 0
/usr/lib/lookout/cli.lua _uninstall 2>/dev/null || true
exit 0
endef

# opkg leaves the package's (now empty) directories behind; remove those, never a file.
define Package/lookout/postrm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
for d in /usr/lib/lookout /usr/share/lookout; do
	[ -d "$$d" ] && find "$$d" -depth -type d -exec rmdir {} \; 2>/dev/null
done
exit 0
endef

$(eval $(call BuildPackage,lookout))
