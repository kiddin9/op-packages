include $(TOPDIR)/rules.mk

PKG_NAME:=minigate
PKG_VERSION:=2026.12.24
PKG_RELEASE:=11
PKG_LICENSE:=MIT
PKG_MAINTAINER:=MiniGate

LUCI_NAME:=luci-app-minigate
LUCI_TITLE:=MiniGate (DDNS + ACME + Reverse Proxy + Login Guard)
LUCI_DEPENDS:=+luci-base +luci-compat +nginx-ssl +nginx-mod-stream +openssl-util +wget +curl +jsonfilter +coreutils-stat +nftables
LUCI_PKGARCH:=all
LUCI_URL:=https://github.com/tpxcer/MiniGate
LUCI_MAINTAINER:=MiniGate
LUCI_DESCRIPTION:=Lightweight gateway management for OpenWrt: Cloudflare DDNS, \
  Let's Encrypt SSL certificates, Nginx reverse proxy, and SSH/LuCI brute-force \
  protection with a LuCI web interface.
LUCI_MINIFY_LUA:=0

PKG_PROVIDES:=luci-app-minigate
PKG_PO_VERSION:=$(PKG_VERSION)-r$(PKG_RELEASE)

define Package/$(PKG_NAME)/conffiles
/etc/config/minigate
endef

define Package/$(PKG_NAME)/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
rm -f /tmp/luci-indexcache.*
rm -rf /tmp/luci-modulecache/
/etc/init.d/rpcd reload 2>/dev/null
/etc/init.d/minigate enable 2>/dev/null
exit 0
endef

define Package/$(PKG_NAME)/prerm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
/etc/init.d/minigate stop 2>/dev/null
/etc/init.d/minigate disable 2>/dev/null
exit 0
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
