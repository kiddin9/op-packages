include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-flowproxy
PKG_VERSION:=1.0.3
PKG_RELEASE:=11

LUCI_TITLE:=LuCI Support for FlowProxy Traffic Diversion
LUCI_DEPENDS:=+luci-base +nftables +ip-full +iputils-arping +ucode +ucode-mod-fs +ucode-mod-uci +ucode-mod-ubus
LUCI_PKGARCH:=all

define Package/$(PKG_NAME)/conffiles
/etc/config/flowproxy
endef

define Package/$(PKG_NAME)/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || {
	rm -f /tmp/luci-indexcache.* /tmp/luci-modulecache/* 2>/dev/null
	chmod 0755 /etc/init.d/flowproxy /usr/share/flowproxy/generate_nft.sh /usr/share/flowproxy/watchdog.sh /usr/share/flowproxy/update_chnroute.sh /etc/hotplug.d/iface/99-flowproxy 2>/dev/null || true
	uci -q get ucitrack.@flowproxy[0] >/dev/null || {
		uci add ucitrack flowproxy >/dev/null
		uci set ucitrack.@flowproxy[-1].init='flowproxy'
		uci commit ucitrack
	}
	/etc/init.d/rpcd restart >/dev/null 2>&1 || true
	/etc/init.d/flowproxy enable >/dev/null 2>&1 || true
	/etc/init.d/flowproxy start >/dev/null 2>&1 || true
}
exit 0
endef

define Package/$(PKG_NAME)/prerm
#!/bin/sh
if [ -z "$${IPKG_INSTROOT}" ]; then
	/etc/init.d/flowproxy stop
	/etc/init.d/flowproxy disable
fi
exit 0
endef

define Package/$(PKG_NAME)/postrm
#!/bin/sh
if [ -z "$${IPKG_INSTROOT}" ]; then
	rm -rf /tmp/flowproxy
	rm -rf /usr/share/flowproxy
	rm -f /var/log/flowproxy.log*
	rm -f /var/run/flowproxy.*
fi
exit 0
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
