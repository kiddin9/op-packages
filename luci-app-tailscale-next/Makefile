include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-tailscale-next

LUCI_TITLE:=LuCI support for Tailscale Next
LUCI_URL:=https://github.com/tokisaki-galaxy/luci-app-tailscale-community
PKG_DESCRIPTION:=Provides a LuCI Web management interface for Tailscale, allowing viewing status, configuring nodes and daemons.
PKG_MAINTAINER:=Tokisaki-Galaxy <moebest@outlook.jp>
LUCI_DEPENDS:=+tailscale-next +luci-base +ucode +ucode-mod-fs +ucode-mod-uci +ucode-mod-ubus
LUCI_PKGARCH:=all

define Package/luci-app-tailscale-next/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || {
	rm -f /tmp/luci-indexcache.* /tmp/luci-modulecache/* 2>/dev/null || true
	chmod 0755 /etc/init.d/tailscale /etc/init.d/tailscale-settings /etc/hotplug.d/iface/99-tailscale-routes 2>/dev/null || true
	chmod 0600 /etc/config/tailscale 2>/dev/null || true
	if [ -f /etc/config/ucitrack ]; then
		uci -q get ucitrack.@tailscale[0] >/dev/null || {
			uci add ucitrack tailscale >/dev/null
			uci set ucitrack.@tailscale[-1].init='tailscale-settings'
			uci commit ucitrack
		}
	fi
	/etc/init.d/tailscale-settings enable >/dev/null 2>&1 || true
	/etc/init.d/tailscale-settings start >/dev/null 2>&1 || true
	/etc/init.d/rpcd restart >/dev/null 2>&1 || true
}
exit 0
endef

define Package/luci-app-tailscale-next/prerm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || {
	/etc/init.d/tailscale-settings clean_firewall 2>/dev/null || true
}
exit 0
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
