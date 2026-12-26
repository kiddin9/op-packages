# SPDX-License-Identifier: Apache-2.0

include $(TOPDIR)/rules.mk

PKG_NAME:=doti-kids-router
PKG_VERSION:=2.5.1
PKG_RELEASE:=10

UPDATER_VERSION:=2.1.1

PKG_SOURCE:=$(PKG_NAME)-$(PKG_VERSION).tar.gz
PKG_SOURCE_URL:=https://codeload.github.com/xautlx/doti-kids-router/tar.gz/v$(PKG_VERSION)?
PKG_HASH:=skip

PKG_LICENSE:=Apache-2.0
PKG_LICENSE_FILES:=LICENSE NOTICE
PKG_MAINTAINER:=Doti <https://github.com/xautlx/doti-kids-router>
PKG_BUILD_PARALLEL:=1

include $(INCLUDE_DIR)/package.mk

define Package/doti-kids-router/Default
  SECTION:=net
  CATEGORY:=Network
  URL:=https://github.com/xautlx/doti-kids-router
  PKGARCH:=all
endef

define Package/doti-kids-router
  $(call Package/doti-kids-router/Default)
  TITLE:=Doti Kids Router parental time control
  DEPENDS:= \
	+ucode \
	+ucode-mod-fs \
	+ucode-mod-socket \
	\
	+nftables-json \
	+firewall4 \
	+uclient-fetch \
	+ca-bundle \
	+mosquitto-client-nossl \
	+doti-kids-router-updater
endef

define Package/doti-kids-router/description
  一点守护·孩子上网时间管理：孩子网络用一会儿、慢一会儿，到点只限速不断网。家长在微信小程序「一点守护」里管理。
endef

define Package/doti-kids-router-updater
  $(call Package/doti-kids-router/Default)
  VERSION:=$(subst $(PKG_VERSION),$(UPDATER_VERSION),$(VERSION))
  TITLE:=Doti Kids Router online updater and watchdog
  DEPENDS:= \
	+ucode \
	+ucode-mod-fs \
	+uclient-fetch \
	+ca-bundle \
	+usign
endef

define Package/doti-kids-router-updater/description
  一点守护升级程序：每日报到、在线升级（验签、体检、回滚）。
endef

define Build/Configure
endef

define Build/Compile
	rm -rf $(PKG_BUILD_DIR)/staged-main $(PKG_BUILD_DIR)/staged-updater
	mkdir -p $(PKG_BUILD_DIR)/staged-main $(PKG_BUILD_DIR)/staged-updater
	$(CP) $(PKG_BUILD_DIR)/files/* $(PKG_BUILD_DIR)/staged-main/
	$(CP) $(PKG_BUILD_DIR)/updater/files/* $(PKG_BUILD_DIR)/staged-updater/

	# 24.10+ 原生依赖 ucode-mod-socket，移除 22.03/23.05 的 Lua 降级脚本
	rm -f $(PKG_BUILD_DIR)/staged-main/usr/sbin/doti-udp-lua

	# 适配固件预装首次启动（S10boot 期间 netifd 未就绪时不后台抢跑 reload）并分离 CGI 管道
	if [ -f $(PKG_BUILD_DIR)/staged-main/etc/uci-defaults/80-doti ]; then \
		mv $(PKG_BUILD_DIR)/staged-main/etc/uci-defaults/80-doti \
			$(PKG_BUILD_DIR)/staged-main/etc/uci-defaults/99_doti; \
		sed -i -z -E \
			-e 's#/etc/init\.d/system reload\n#/etc/init.d/system reload 2>/dev/null || true\n#' \
			-e 's#\n\(\n(\tsleep 3\n[^)]*\n)\) >/dev/null 2>&1 &#\n/etc/init.d/doti enable 2>/dev/null || true\nif ubus list network.interface >/dev/null 2>\&1; then\n(\n\1) </dev/null >/dev/null 2>\&1 \&\nfi#' \
			$(PKG_BUILD_DIR)/staged-main/etc/uci-defaults/99_doti; \
	fi

	# 兼容 OpenWrt 24.10+ opkg 的 -r1 版本后缀识别（用 \x24 避免 Build/DefaultTargets 二次展开问题）
	$(SED) 's|/-\[0-9\]+\x24/|/-r?[0-9]+\x24/|' \
		$(PKG_BUILD_DIR)/staged-updater/usr/share/doti-updater/doti-update.uc

	# 调用上游脚本编译 dnsmasq 屏蔽名单与 manifest.json
	mkdir -p $(PKG_BUILD_DIR)/staged-main/usr/share/doti/blocklist
	python3 $(PKG_BUILD_DIR)/blocklist.py \
		$(PKG_BUILD_DIR)/staged-main/usr/share/doti/blocklist

	# 写入版本、CHANGELOG 发布日期与云端/门铃地址元数据（全程不使用 shell 变量与命令替换）
	printf '%s\n' "$(PKG_VERSION)" > $(PKG_BUILD_DIR)/staged-main/usr/share/doti/version
	if [ -f $(PKG_BUILD_DIR)/CHANGELOG.md ]; then \
		sed -nE 's/^## \[[^]]+\] - ([0-9]{4}-[0-9]{2}-[0-9]{2}).*/\1/p' \
			$(PKG_BUILD_DIR)/CHANGELOG.md | head -n1 \
			> $(PKG_BUILD_DIR)/staged-main/usr/share/doti/released; \
		[ -s $(PKG_BUILD_DIR)/staged-main/usr/share/doti/released ] || \
			rm -f $(PKG_BUILD_DIR)/staged-main/usr/share/doti/released; \
	fi
	[ ! -s $(PKG_BUILD_DIR)/cloud.url ] || \
		sed -nE 's/^[[:space:]]*([^[:space:]]+).*/\1/p' $(PKG_BUILD_DIR)/cloud.url | head -n1 \
		> $(PKG_BUILD_DIR)/staged-main/usr/share/doti/cloud
	[ ! -s $(PKG_BUILD_DIR)/bell.host ] || \
		sed -nE 's/^[[:space:]]*([^[:space:]]+).*/\1/p' $(PKG_BUILD_DIR)/bell.host | head -n1 \
		> $(PKG_BUILD_DIR)/staged-main/usr/share/doti/bell
	[ ! -s $(PKG_BUILD_DIR)/cloud-backup.url ] || \
		sed -nE 's/^[[:space:]]*([^[:space:]]+).*/\1/p' $(PKG_BUILD_DIR)/cloud-backup.url | head -n1 \
		> $(PKG_BUILD_DIR)/staged-main/usr/share/doti/cloud-backup

	# 从 cgi 动态提取 PUB / ADMIN 接口表并建立 /www-doti 软链
	mkdir -p $(PKG_BUILD_DIR)/staged-main/www-doti/pub/doti \
		$(PKG_BUILD_DIR)/staged-main/www-doti/admin/doti
	awk '/^const PUB = \{/,/\};/' $(PKG_BUILD_DIR)/staged-main/usr/libexec/doti/cgi | \
		grep -oE '[A-Za-z0-9_]+:' | tr -d ':' | \
		xargs -r -I{} ln -sf /usr/libexec/doti/cgi $(PKG_BUILD_DIR)/staged-main/www-doti/pub/doti/{}
	awk '/^const ADMIN = \{/,/\};/' $(PKG_BUILD_DIR)/staged-main/usr/libexec/doti/cgi | \
		grep -oE '[A-Za-z0-9_]+:' | tr -d ':' | \
		xargs -r -I{} ln -sf /usr/libexec/doti/cgi $(PKG_BUILD_DIR)/staged-main/www-doti/admin/doti/{}

	# 统一修正目录与可执行脚本权限
	find $(PKG_BUILD_DIR)/staged-main $(PKG_BUILD_DIR)/staged-updater -type d -exec chmod 0755 {} +
	find $(PKG_BUILD_DIR)/staged-main $(PKG_BUILD_DIR)/staged-updater -type f -exec chmod 0644 {} +
	chmod 0755 \
		$(PKG_BUILD_DIR)/staged-main/usr/sbin/* \
		$(PKG_BUILD_DIR)/staged-main/usr/libexec/doti/* \
		$(PKG_BUILD_DIR)/staged-main/etc/init.d/* \
		$(PKG_BUILD_DIR)/staged-main/etc/uci-defaults/* \
		$(PKG_BUILD_DIR)/staged-updater/usr/sbin/* \
		$(PKG_BUILD_DIR)/staged-updater/etc/init.d/*
endef

define Package/doti-kids-router-updater/install
	$(CP) $(PKG_BUILD_DIR)/staged-updater/* $(1)/
endef

define Package/doti-kids-router-updater/postinst
#!/bin/sh
if [ -z "$${IPKG_INSTROOT}" ]; then
	rm -rf /etc/doti-updater/slot-a /etc/doti-updater/slot-b /etc/doti-updater/active /etc/doti-updater/bad-slot /etc/doti-updater/fails
	if [ "$${PKG_UPGRADE}" = "1" ] && [ -x /etc/init.d/doti-updater ]; then
		/etc/init.d/doti-updater enable 2>/dev/null || true
		/etc/init.d/doti-updater stop 2>/dev/null || true
		/etc/init.d/doti-updater start 2>/dev/null || true
	fi
fi
endef

define Package/doti-kids-router/install
	$(CP) $(PKG_BUILD_DIR)/staged-main/* $(1)/
endef

define Package/doti-kids-router/postinst
#!/bin/sh
if [ -z "$${IPKG_INSTROOT}" ]; then
	rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache 2>/dev/null || true
	/etc/init.d/rpcd reload 2>/dev/null || true
	if [ "$${PKG_UPGRADE}" = "1" ] && [ -x /etc/init.d/doti ]; then
		/etc/init.d/doti restart 2>/dev/null || true
	fi
fi
endef

define Package/doti-kids-router/prerm
#!/bin/sh
if [ -z "$${IPKG_INSTROOT}" ]; then
	if [ "$$1" != "upgrade" ] && [ "$${PKG_UPGRADE}" != "1" ] && [ -x /usr/sbin/doti ]; then
		/usr/sbin/doti bye >/dev/null 2>&1 & p=$$!
		( sleep 3; kill $$p 2>/dev/null ) </dev/null >/dev/null 2>&1 & w=$$!
		wait $$p 2>/dev/null; kill $$w 2>/dev/null
	fi
	/etc/init.d/doti stop 2>/dev/null || true
	for t in doti doti_limit doti_dns; do nft delete table inet $$t 2>/dev/null || true; done
fi
endef

$(eval $(call BuildPackage,doti-kids-router-updater))
$(eval $(call BuildPackage,doti-kids-router))
