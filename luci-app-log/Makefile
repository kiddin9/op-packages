# SPDX-License-Identifier: Apache-2.0
#
# Copyright (C) 2026 OpenWrt / Kwrt Community
#

include $(TOPDIR)/rules.mk


LUCI_TITLE:=LuCI Enhanced System & Kernel Log Viewer
LUCI_DESCRIPTION:=Interactive log viewer and debugger replacing stock status/logs with self-contained Vantage-style UI, scenario presets, regex search, app/crash log reader, and privacy masking.
LUCI_DEPENDS:=+luci-base +rpcd-mod-ucode +ucode +ucode-mod-fs +ucode-mod-uci

PKG_LICENSE:=Apache-2.0

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
