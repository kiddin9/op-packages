include $(TOPDIR)/rules.mk

PKG_LICENSE:=MIT
PKG_NAME:=luci-app-iptvhelper

LUCI_TITLE:=Liaoning IPTV platform and publisher
LUCI_DEPENDS:=+luci-base +rpcd +python3-light +python3-openssl +python3-codecs +python3-sqlite3 +python3-urllib +python3-xml +openssl-util +ip-full +luci-app-rtp2httpd
LUCI_PKGARCH:=all

define Build/Prepare/luci-app-iptvhelper
	chmod 755 \
		$(PKG_BUILD_DIR)/root/etc/init.d/iptvhelper-relay \
		$(PKG_BUILD_DIR)/root/etc/init.d/iptvhelper-app \
		$(PKG_BUILD_DIR)/root/etc/init.d/iptvhelper-policy \
		$(PKG_BUILD_DIR)/root/usr/libexec/rpcd/iptvhelper
endef

define Package/$(PKG_NAME)/conffiles
/etc/config/iptvhelper
endef

define Package/$(PKG_NAME)/postinst
#!/bin/sh
[ -n "$$IPKG_INSTROOT" ] && exit 0
exec /usr/bin/python3 /usr/lib/iptvhelper-app/lifecycle.py install
endef

define Package/$(PKG_NAME)/prerm
#!/bin/sh
[ -n "$$IPKG_INSTROOT" ] && exit 0
if [ "$$PKG_UPGRADE" = 1 ] || [ "$$1" = upgrade ]; then
	exec /usr/bin/python3 /usr/lib/iptvhelper-app/lifecycle.py upgrade
fi
exec /usr/bin/python3 /usr/lib/iptvhelper-app/lifecycle.py remove
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
