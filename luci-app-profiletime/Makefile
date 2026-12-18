# SPDX-License-Identifier: GPL-3.0-or-later

include $(TOPDIR)/rules.mk

PKG_VERSION:=0.5.7
PKG_RELEASE:=1
PKG_LICENSE:=GPL-3.0-or-later

LUCI_TITLE:=ProfileTime parental control
LUCI_DESCRIPTION:=LuCI interface for the ProfileTime parental control service
LUCI_DEPENDS:=+luci-base +profiletime
LUCI_EXTRA_DEPENDS:=profiletime (>=0.5.7)
LUCI_PKGARCH:=all
LUCI_URL:=https://github.com/owrtpc/core
LUCI_MAINTAINER:=Fabrizio Pellegrini <desmofab@gmail.com>

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
