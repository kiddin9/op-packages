#
# A modem's SIM as an authentication token for another host, for wwand: the
# ubus object wwand.simauth (identity + AKA) for a remote IMS/VoWiFi UE. A
# wwand PLUGIN, kept out of the wwand sources on purpose: it is not meant
# for upstream.
#
# Sources live in https://github.com/ddimension/wwand-simauth. Pin a new
# commit with `scripts/bump-source.sh wwand-simauth <tag|commit>`.
#

include $(TOPDIR)/rules.mk

PKG_NAME:=wwand-simauth
PKG_VERSION:=0.1.0
PKG_RELEASE:=2

PKG_SOURCE_PROTO:=git
PKG_SOURCE_URL:=https://github.com/ddimension/wwand-simauth.git
PKG_SOURCE_VERSION:=48695864f57613ccc6bcbbc6bc57c7bc471c072a
PKG_MIRROR_HASH:=skip

PKG_LICENSE:=GPL-2.0-only
PKG_LICENSE_FILES:=LICENSE
PKG_MAINTAINER:=

include $(INCLUDE_DIR)/package.mk

UCDIR:=/usr/share/ucode/wwand

define Package/wwand-simauth
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=WWAN
  TITLE:=SIM identity and AKA over ubus for a remote IMS UE (wwand plugin)
  # wwand >= the plugin ubus-object hook (wwand main 1d90cfc, db7898a);
  # rpcd: the ACL group it ships
  DEPENDS:=+wwand +rpcd
  PKGARCH:=all
endef

define Package/wwand-simauth/description
 The ubus object wwand.simauth: a modem's card identity (IMSI, ICCID, MNC
 length, IMEI) and the USIM AKA run (RES/CK/IK or AUTS) for an IMS UE that
 runs on another host, such as an Asterisk host doing VoWiFi, over HTTPS
 through uhttpd and rpcd. No raw APDU access; a per-modem allowlist of rpcd
 logins (list simauth_user), a `changed` event on card changes, and an rpcd
 ACL group that grants this object and nothing else of wwand.
endef

define Build/Compile
endef

define Package/wwand-simauth/install
	$(INSTALL_DIR) $(1)$(UCDIR)/plugins $(1)/usr/share/rpcd/acl.d
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/plugins/simauth.uc $(1)$(UCDIR)/plugins/
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/files/wwand-simauth.acl.json $(1)/usr/share/rpcd/acl.d/wwand-simauth.json
endef

# ONE restart of a running wwand after the package transaction, so the daemon
# loads this plugin's new code (wwand: files/wwand-upgrade-restart; a restart
# in the middle of an upgrade kept the old plugin, ddimension/wwand-rsim#4).
# Harmless with a wwand too old to ship the helper.
define WWAND_RESTART_POSTINST
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
[ -x /usr/libexec/wwand/upgrade-restart ] && /usr/libexec/wwand/upgrade-restart
exit 0
endef

Package/wwand-simauth/postinst = $(WWAND_RESTART_POSTINST)

$(eval $(call BuildPackage,wwand-simauth))
