#
# Vantage updater: an opt-in add-on for upgrading installed Vantage packages
# from within LuCI (System -> Vantage Updates). Runs apk (OpenWrt 25.12) or
# opkg (OpenWrt 24.10) against the already-configured signed repository,
# strictly limited to installed luci-(theme|app|i18n)-vantage* packages.
# Its state, log and lock are in /var/run/vantage-updater (RAM); after an
# upgrade it clears LuCI's index cache in /tmp.
# Admin-only ACL group (luci-app-vantage-updater); zero changes to core
# Vantage ACLs.
#
# This is free software, licensed under the GNU General Public License,
# version 3 or (at your option) any later version.
#

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-vantage-updater
PKG_VERSION:=1.5.3
PKG_RELEASE:=10
PKG_LICENSE:=GPL-3.0-or-later

LUCI_TITLE:=Vantage updater (in-LuCI upgrades)
LUCI_DESCRIPTION:=Opt-in System -> Vantage Updates page for checking and \
	upgrading installed Vantage packages from the configured signed \
	repository (apk on OpenWrt 25.12, opkg on 24.10). Admin-only ACL.
LUCI_DEPENDS:=+luci-base +rpcd +ucode +ucode-mod-fs
LUCI_PKGARCH:=all
LUCI_MAINTAINER:=anothaDev <10740588+anothaDev@users.noreply.github.com>
LUCI_URL:=https://github.com/anothaDev/luci-theme-vantage

LUCI_MINIFY_CSS:=0

PKG_PO_VERSION:=$(PKG_VERSION)-r$(PKG_RELEASE)

# Runtime state lives in /var/run/vantage-updater (RAM) and goes with the
# package. rpcd keeps an executable plugin's object until it reloads: a
# hangup drops it on uninstall (not on upgrade, where opkg runs the old
# package's postrm as "postrm upgrade").
define Package/luci-app-vantage-updater/postrm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || {
	if [ "$${1:-}" = upgrade ] || [ "$${PKG_UPGRADE:-}" = 1 ]; then
		[ ! -f /var/run/vantage-updater/upgrading ] || exit 0
	fi
	rm -rf /var/run/vantage-updater
	[ "$${1:-}" = upgrade ] || [ "$${PKG_UPGRADE:-}" = 1 ] || killall -HUP rpcd 2>/dev/null
}
exit 0
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
