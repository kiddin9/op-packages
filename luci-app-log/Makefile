# SPDX-License-Identifier: Apache-2.0
#
# Copyright (C) 2026 OpenWrt / Kwrt Community
#

include $(TOPDIR)/rules.mk

LUCI_TITLE:=LuCI Enhanced System & Kernel Log Viewer
LUCI_DESCRIPTION:=Interactive log viewer and debugger replacing stock status/logs with unified timeline, scenario presets, regex search, app/crash log reader, and privacy masking.
LUCI_DEPENDS:=+luci-base +rpcd-mod-ucode +ucode +ucode-mod-fs +ucode-mod-uci +ucode-mod-log
LUCI_PKGARCH:=all
LUCI_MINIFY_CSS:=0

PKG_LICENSE:=Apache-2.0

define Package/luci-app-log/prerm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || {
	/usr/libexec/luci-app-log-setup restore >/dev/null 2>&1 || true
	exit 0
}
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
