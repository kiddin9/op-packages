include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-sidestore-loopback
PKG_VERSION:=1.1.0
PKG_RELEASE:=4
PKG_LICENSE:=Apache-2.0

LUCI_TITLE:=LuCI support for SideStore / LocalDevVPN Loopback
LUCI_DEPENDS:=+luci-base +nftables
LUCI_PKGARCH:=all

define Package/$(PKG_NAME)/conffiles
/etc/config/sidestore_loopback
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
