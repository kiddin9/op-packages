# LuCI menu entry for lookout (plan 11.1; owner's decision 18.1 #11: a menu link and a shared
# login, no settings inside LuCI). Status → lookout asks rpcd for a one-time sign-in code
# (`lookout _handoff`, root) and opens the dashboard with it, so a LuCI admin needs no access
# key. While setup is not finished it opens the setup wizard with the setup code instead.
# A plain package (not luci.mk), so it builds from the lookout feed alone.
include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-lookout
PKG_VERSION:=$(strip $(shell cat $(CURDIR)/../../VERSION 2>/dev/null || echo 0.0.0))
PKG_RELEASE:=1

PKG_MAINTAINER:=TheRohit <26402685+TheRohit@users.noreply.github.com>
PKG_LICENSE:=MIT

include $(INCLUDE_DIR)/package.mk

define Package/luci-app-lookout
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=3. Applications
  TITLE:=LuCI link and shared login for the lookout dashboard
  URL:=https://github.com/TheRohit/lookout
  PKGARCH:=all
  DEPENDS:=+lookout +luci-base +rpcd
endef

define Package/luci-app-lookout/description
  Adds Status → lookout to LuCI. It opens lookout's dashboard already signed in
  (a one-time code, valid for 60 seconds), or the setup wizard on first run.
  lookout's settings stay in its own dashboard.
endef

define Build/Prepare
	rm -rf $(PKG_BUILD_DIR)
	mkdir -p $(PKG_BUILD_DIR)
	$(CP) $(CURDIR)/files/. $(PKG_BUILD_DIR)/
endef

define Build/Compile
endef

define Package/luci-app-lookout/install
	$(INSTALL_DIR) $(1)/usr/share/luci/menu.d $(1)/usr/share/rpcd/acl.d $(1)/usr/libexec/rpcd
	$(INSTALL_DIR) $(1)/www/luci-static/resources/view/lookout
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/menu.json $(1)/usr/share/luci/menu.d/luci-app-lookout.json
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/acl.json $(1)/usr/share/rpcd/acl.d/luci-app-lookout.json
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/rpcd-lookout $(1)/usr/libexec/rpcd/lookout
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/dashboard.js $(1)/www/luci-static/resources/view/lookout/dashboard.js
endef

# rpcd loads plugins and ACL files at start; LuCI caches its menu
define Package/luci-app-lookout/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
rm -f /tmp/luci-indexcache* /tmp/luci-modulecache/* 2>/dev/null
/etc/init.d/rpcd reload 2>/dev/null
exit 0
endef

define Package/luci-app-lookout/postrm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
rm -f /tmp/luci-indexcache* /tmp/luci-modulecache/* 2>/dev/null
/etc/init.d/rpcd reload 2>/dev/null
exit 0
endef

$(eval $(call BuildPackage,luci-app-lookout))
