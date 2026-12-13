# This program is free software; you can redistribute it and/or
# modify it under the terms of the GNU General Public License
# as published by the Free Software Foundation; either version 3
# of the License, or (at your option) any later version.

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-smartsafehub
PKG_VERSION:=0.2.38
PKG_RELEASE:=18

PKG_MAINTAINER:=Beomjun Kang <kals323@gmail.com>
PKG_LICENSE:=GPL-3.0-or-later
PKG_LICENSE_FILES:=LICENSE

LUCI_TITLE:=SmartSafeHub
LUCI_URL:=https://github.com/Junatum/luci-app-smartsafehub
LUCI_DESCRIPTION:=A modern, user-friendly OpenWrt management platform with Wi-Fi control, device management, system monitoring, and SafeShield DNS protection.
LUCI_DEPENDS:=+luci-base +rpcd-mod-ucode +ucode +ucode-mod-ubus +ucode-mod-fs +ucode-mod-uci +procd +curl +uclient-fetch +jsonfilter +igmpproxy +safeshield +conntrack
LUCI_EXTRA_DEPENDS:=safeshield (>=0.3.28)
LUCI_PKGARCH:=all

define Package/luci-app-smartsafehub/conffiles
/etc/config/smartsafehub
/etc/smartsafehub/device-credential.json
/etc/smartsafehub/recommended-rules.state
endef

define Package/luci-app-smartsafehub/preinst
#!/bin/sh
if [ -z "$${IPKG_INSTROOT}" ]; then
	# SmartSafeHub Reset Policy v1 requires the firmware build to remove the
	# stock OpenWrt /etc/rc.button/reset before this package owns that path.
	# Refuse live upgrades on older firmware rather than risking a package file
	# collision or showing 5-9 second recovery guidance while OpenWrt still
	# interprets the same hold as an immediate factory reset.
	if [ -f /etc/rc.button/reset ] && ! grep -Fq "SMARTSAFEHUB_RESET_POLICY='smartsafehub-v1'" /etc/rc.button/reset 2>/dev/null; then
		echo "luci-app-smartsafehub: firmware update required for SmartSafeHub Reset Policy v1" >&2
		exit 1
	fi
fi
exit 0
endef

define Package/luci-app-smartsafehub/postinst
#!/bin/sh
if [ -z "$${IPKG_INSTROOT}" ]; then
	mkdir -p /tmp/smartsafehub
	# Retire r15's local icon cache; do not touch other app or user files.
	if [ -d /etc/smartsafehub/apps-launcher-icons ] && [ ! -L /etc/smartsafehub/apps-launcher-icons ]; then
		for icon in /etc/smartsafehub/apps-launcher-icons/*.png; do
			key="$${icon##*/}"; key="$${key%.png}"
			case "$$key" in ''|*[!a-f0-9]*) continue;; esac
			[ "$${#key}" -eq 32 ] && rm -f "$$icon" || true
		done
		rmdir /etc/smartsafehub/apps-launcher-icons 2>/dev/null || true
	fi
	# Drop the temporary diagnostic created by older Apps size queries.
	rm -f /tmp/smartsafehub/apps-size-diagnostics.tsv
	uci -q delete smartsafehub.firmware.check_enabled >/dev/null 2>&1 || true
	# Existing conffiles are retained during upgrades: add the new section safely.
	if ! uci -q get smartsafehub.netwatch >/dev/null 2>&1; then
		uci -q set smartsafehub.netwatch=netwatch >/dev/null 2>&1 || true
		uci -q set smartsafehub.netwatch.enabled=1 >/dev/null 2>&1 || true
	fi
	uci -q commit smartsafehub >/dev/null 2>&1 || true
	if [ -x /etc/init.d/smartsafehub-events ]; then
		/etc/init.d/smartsafehub-events enable
		/etc/init.d/smartsafehub-events restart >/dev/null 2>&1 || true
	fi
	if [ -x /etc/init.d/smartsafehub-activity-sync ]; then
		/etc/init.d/smartsafehub-activity-sync enable
		/etc/init.d/smartsafehub-activity-sync restart >/dev/null 2>&1 || true
	fi
	if [ -x /etc/init.d/smartsafehub-updater ]; then
		/etc/init.d/smartsafehub-updater enable
	fi
	if [ -x /etc/init.d/smartsafehub-regulatory ]; then
		/etc/init.d/smartsafehub-regulatory enable
	fi
	if [ -x /etc/init.d/smartsafehub-firmware ]; then
		/etc/init.d/smartsafehub-firmware enable
	fi
	if [ -x /usr/libexec/smartsafehub-firmware ]; then
		/usr/libexec/smartsafehub-firmware sync-identity >/dev/null 2>&1 || true
	fi
	if [ -x /etc/init.d/smartsafehub-maintenance ]; then
		/etc/init.d/smartsafehub-maintenance enable
	fi
	if [ -x /etc/init.d/smartsafehub-password-recovery ]; then
		/etc/init.d/smartsafehub-password-recovery enable
		/etc/init.d/smartsafehub-password-recovery start >/dev/null 2>&1 || true
	fi
	if [ -x /etc/init.d/smartsafehub-health ]; then
		/etc/init.d/smartsafehub-health enable
		/etc/init.d/smartsafehub-health restart >/dev/null 2>&1 || true
	fi
	if [ -x /etc/init.d/smartsafehub-device ]; then
		/etc/init.d/smartsafehub-device enable
		/etc/init.d/smartsafehub-device restart >/dev/null 2>&1 || true
	fi
	if [ -x /etc/init.d/igmpproxy ]; then
		if [ "$$(uci -q get smartsafehub.iptv.enabled 2>/dev/null)" = "1" ]; then
			/etc/init.d/igmpproxy enable >/dev/null 2>&1 || true
		else
			/etc/init.d/igmpproxy stop >/dev/null 2>&1 || true
			/etc/init.d/igmpproxy disable >/dev/null 2>&1 || true
		fi
	fi
	if [ -f /usr/libexec/smartsafehub-root-entry ]; then
		/bin/sh /usr/libexec/smartsafehub-root-entry --install --reconcile --refresh
	fi
	if [ -x /usr/libexec/smartsafehub-apps-dns ]; then
		/usr/libexec/smartsafehub-apps-dns --install --reload || true
	fi
	if [ -x /usr/libexec/smartsafehub-apps-manager ]; then
		/usr/libexec/smartsafehub-apps-manager launcher-cache >/dev/null 2>&1 || true
	fi
	rm -f /tmp/luci-indexcache
	if [ -f /usr/libexec/smartsafehub-rpcd-reconcile ]; then
		/bin/sh /usr/libexec/smartsafehub-rpcd-reconcile >/dev/null 2>&1 || true
	fi
fi
exit 0
endef

define Package/luci-app-smartsafehub/prerm
#!/bin/sh
if [ -z "$${IPKG_INSTROOT}" ]; then
	if [ -f /usr/libexec/smartsafehub-root-entry ]; then
		/bin/sh /usr/libexec/smartsafehub-root-entry --remove --reconcile
	fi
	if [ -x /usr/libexec/smartsafehub-apps-dns ]; then
		/usr/libexec/smartsafehub-apps-dns --remove --reload || true
	fi
fi
exit 0
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
