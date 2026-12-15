#
# Copyright 2025-2026 Rafał Wabik - IceG - From eko.one.pl forum
#
# MIT License
#

include $(TOPDIR)/rules.mk

LUCI_TITLE:=Visual Scheduled Tasks (Crontab) replacement for LuCI JS
LUCI_DESCRIPTION:=Visual scheduled tasks manager with keyless AI & natural language generator replacing stock system/crontab.
LUCI_DEPENDS:=+luci-mod-system

define Package/$(PKG_NAME)/conffiles
/etc/config/crontab_wizard
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
