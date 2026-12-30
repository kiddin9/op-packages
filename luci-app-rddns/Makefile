# SPDX-License-Identifier: Apache-2.0
#
# Copyright (C) 2026 Dante <dante@seckv.com>

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-rddns
PKG_MAINTAINER:=Dante <dante@seckv.com>
PKG_LICENSE:=Apache-2.0

LUCI_TITLE:=LuCI support for RDDNS event-driven dynamic DNS daemon
LUCI_DEPENDS:=+luci-base +ucode +ucode-mod-fs +ucode-mod-uci +ucode-mod-ubus +rddns
LUCI_PKGARCH:=all

define Package/$(PKG_NAME)/conffiles
/etc/config/rddns
endef

define Package/$(PKG_NAME)/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || {
	chmod 0755 /etc/init.d/rddns /usr/libexec/rddns-render-config 2>/dev/null || true
	chmod 0600 /etc/config/rddns 2>/dev/null || true
	if [ -f /etc/config/ucitrack ]; then
		uci -q get ucitrack.@rddns[0] >/dev/null || {
			uci add ucitrack rddns >/dev/null
			uci set ucitrack.@rddns[-1].init='rddns'
			uci commit ucitrack
		}
	fi
	/etc/init.d/rddns enable >/dev/null 2>&1 || true
	/etc/init.d/rddns start >/dev/null 2>&1 || true
	/etc/init.d/rpcd restart >/dev/null 2>&1 || true
}
exit 0
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
