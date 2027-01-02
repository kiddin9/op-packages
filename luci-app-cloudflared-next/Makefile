# This is free software, licensed under the Apache License, Version 2.0
#
# Copyright (C) 2024 Hilman Maulana <hilman0.0maulana@gmail.com>

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-cloudflared-next

LUCI_TITLE:=LuCI support for Cloudflare Tunnel
LUCI_DEPENDS:=+cloudflared-next +luci-base +ucode +ucode-mod-fs +ucode-mod-ubus +ucode-mod-uci
LUCI_PKGARCH:=all
LUCI_DESCRIPTION:=LuCI support for Cloudflare Tunnel

PKG_MAINTAINER:=Hilman Maulana <hilman0.0maulana@gmail.com>, Sergey Ponomarev <stokito@gmail.com>
PKG_LICENSE:=Apache-2.0

define Package/$(PKG_NAME)/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || {
	chmod 0755 /etc/init.d/cloudflared 2>/dev/null || true
	chmod 0600 /etc/config/cloudflared 2>/dev/null || true
	if [ -f /etc/config/ucitrack ]; then
		uci -q get ucitrack.@cloudflared[0] >/dev/null || {
			uci add ucitrack cloudflared >/dev/null
			uci set ucitrack.@cloudflared[-1].init='cloudflared'
			uci commit ucitrack
		}
	fi
	/etc/init.d/cloudflared enable >/dev/null 2>&1 || true
	/etc/init.d/cloudflared start >/dev/null 2>&1 || true
	/etc/init.d/rpcd restart >/dev/null 2>&1 || true
}
exit 0
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
