include $(TOPDIR)/rules.mk

PKG_LICENSE:=GPL-3.0-or-later

LUCI_TITLE:=Quick Actions & Setup Wizard
LUCI_DESCRIPTION:=All-in-one Setup Wizard and Quick Actions Dashboard for OpenWrt 25.12.
LUCI_DEPENDS:=+luci-base +rpcd-mod-ucode +rpcd-mod-file +rpcd-mod-luci +ucode-mod-fs +ucode-mod-uci
LUCI_PKGARCH:=all

define Package/luci-app-quickactions/conffiles
/etc/config/guestwifi
/etc/config/hotplug
/etc/config/quickactions
/etc/config/taskplan
/etc/config/wizard
endef

define Build/Prepare/luci-app-quickactions
	chmod 0755 \
		$(PKG_BUILD_DIR)/root/etc/init.d/quickactions-* \
		$(PKG_BUILD_DIR)/root/usr/bin/*
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
