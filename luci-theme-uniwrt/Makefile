#
# Copyright (C) 2025-2026 ox1d3x3 <https://github.com/ox1d3x3>
#
# UniWRT Portal — a network-controller-style standalone LuCI theme.
# This is free software, licensed under the Apache License 2.0.
#

include $(TOPDIR)/rules.mk

LUCI_TITLE:=UniWRT Portal - a modern controller-style LuCI theme
LUCI_DEPENDS:=+luci-base
LUCI_PKGARCH:=all

PKG_NAME:=luci-theme-uniwrt
PKG_VERSION:=$(shell cat $(CURDIR)/ucode/template/themes/uniwrt/version | tr -d '[:space:]')
# CI may pass THEME_RELEASE (e.g. the run number) for unique nightly builds;
# falls back to 1 for normal/local builds.
PKG_RELEASE:=19
PKG_LICENSE:=Apache-2.0
PKG_MAINTAINER:=ox1d3x3 <https://github.com/ox1d3x3>

# csstidy is a CSS2-era minifier that mangles modern CSS (backdrop-filter,
# multi-stop gradients, custom properties). Disable it so our committed,
# pre-built CSS reaches the device byte-for-byte.
CONFIG_LUCI_CSSTIDY:=

define Package/luci-theme-uniwrt/conffiles
/etc/config/uniwrt
endef

define Package/luci-theme-uniwrt/prerm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || [ "$${PKG_UPGRADE}" = 1 ] || {
	/usr/libexec/uniwrt-ota cron off 2>/dev/null
	# a guest or smart-home Wi-Fi without its rules must not stay behind
	/etc/init.d/unisense-guest purge >/dev/null 2>&1
	# the account made for a UniSense firewall
	uci -q delete rpcd.unisense && uci -q commit rpcd
	rm -rf /tmp/unisense
}
exit 0
endef

define Package/luci-theme-uniwrt/postrm
#!/bin/sh
# opkg runs this for an update too, where the theme stays
[ -n "$${IPKG_INSTROOT}" ] || [ "$${PKG_UPGRADE}" = 1 ] || {
	uci -q delete luci.themes.UniWRT
	[ "$$(uci -q get luci.main.mediaurlbase)" != /luci-static/uniwrt ] || uci -q set luci.main.mediaurlbase=/luci-static/bootstrap
	uci -q commit luci
	rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache 2>/dev/null
}
exit 0
endef

# luci.mk builds the package at its very end: everything the package should have
# must be defined above this line, or it is silently left out
# (scripts/check-packages.py makes sure of it).
include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
