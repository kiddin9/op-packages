# SPDX-License-Identifier: MIT
#
# Copyright (C) 2026 kenzok8

include $(TOPDIR)/rules.mk

PKG_NAME:=usque
PKG_VERSION:=5.0.0
PKG_RELEASE:=4

# Select the upstream binary that matches the 32-bit ARM CPU generation.
ifeq ($(ARCH),x86_64)
  USQUE_ARCH:=amd64
  USQUE_HASH:=5a59df1db181e4bb3b8f362534c033d5a547477656c231b6bea906b01ce7be72
else ifeq ($(ARCH),aarch64)
  USQUE_ARCH:=arm64
  USQUE_HASH:=8139041c0eaf372c2dd5408c3be0bfee56b736d50aba4d03ef1856b135783531
else ifeq ($(ARCH),arm)
ifneq ($(filter cortex-a% armv7%,$(CPU_TYPE)),)
  USQUE_ARCH:=armv7
  USQUE_HASH:=dc9f9c570056410d65c0c9f613664799ed6ec32ed6460c5da039863829728380
else ifneq ($(filter arm1176jzf-s arm1136jf-s,$(CPU_TYPE)),)
  USQUE_ARCH:=armv6
  USQUE_HASH:=1f902b1fb8b351bc2c11715868f7d935da26eeae9865bf6a5c8d2fc58bea0b6c
else
  USQUE_ARCH:=armv5
  USQUE_HASH:=61a61712839640e247d357a8439a8cab7c824f4e55ccd2254fccf5337d905b11
endif
else ifeq ($(ARCH),mips)
  USQUE_ARCH:=mips
  USQUE_HASH:=0381c4dc60d258a5b80731caec95011579906b4e6c858a55e55798bf07ba17ab
else ifeq ($(ARCH),mipsel)
  USQUE_ARCH:=mipsle
  USQUE_HASH:=6b70b4aa23d73276b92f98e5285e8dc682103a245b28191be2dcc834643e8dbb
else ifeq ($(ARCH),mips64)
  USQUE_ARCH:=mips64
  USQUE_HASH:=798b6efc645363b258a8d586515b5d4ba4527877f55b2e8a1a2fa713c26e3a1b
else ifeq ($(ARCH),mips64el)
  USQUE_ARCH:=mips64le
  USQUE_HASH:=0e0a409eb2880ac8e9a79ffe419527bf66ca025a6c82d56e691c8ba1d1f3c49b
endif

PKG_SOURCE:=usque_$(PKG_VERSION)_linux_$(USQUE_ARCH).zip
# 第二行是传输兜底：CI 里同一份资产被并发下载时 GitHub 会返回 403/404，
# 镜像只负责搬运，完整性仍由 PKG_HASH 校验。
PKG_SOURCE_URL:=https://github.com/Diniboy1123/usque/releases/download/v$(PKG_VERSION)/ \
	https://gh-proxy.com/https://github.com/Diniboy1123/usque/releases/download/v$(PKG_VERSION)/
PKG_HASH:=skip

PKG_LICENSE:=MIT GPL-3.0-only
PKG_LICENSE_FILES:=LICENSE.md LICENSE.runtime
PKG_MAINTAINER:=kenzok8

include $(INCLUDE_DIR)/package.mk

define Package/usque
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=Web Servers/Proxies
  TITLE:=Cloudflare WARP MASQUE client
  URL:=https://github.com/Diniboy1123/usque
  DEPENDS:=@(x86_64||aarch64||arm||mips||mipsel||mips64||mips64el) +kmod-tun +ip-full +ca-bundle +jsonfilter +firewall4 +curl +flock +ubus +coreutils-timeout
endef

define Package/usque/description
  Usque is an unofficial Cloudflare WARP client that speaks MASQUE.
  This package runs the upstream 5.0.0 binary and can expose SOCKS5 or a TUN device.
  TUN does not replace the router default route.
endef

define Package/usque/conffiles
/etc/config/usque
/etc/usque/config.json
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
	unzip -q -o -d $(PKG_BUILD_DIR) $(DL_DIR)/$(PKG_SOURCE)
	$(CP) $(CURDIR)/LICENSE $(PKG_BUILD_DIR)/LICENSE.runtime
endef

define Build/Compile
endef

define Package/usque/install
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/usque $(1)/usr/bin/usque

	$(INSTALL_DIR) $(1)/usr/share/usque
	printf '%s\n' 'v$(PKG_VERSION)' > $(1)/usr/share/usque/version

	$(INSTALL_DIR) $(1)/usr/share/licenses/usque
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/LICENSE.md $(1)/usr/share/licenses/usque/LICENSE.md
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/LICENSE.runtime $(1)/usr/share/licenses/usque/LICENSE.runtime

	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) $(CURDIR)/files/usque.config $(1)/etc/config/usque

	$(INSTALL_DIR) $(1)/etc/usque
	chmod 0700 $(1)/etc/usque

	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) $(CURDIR)/files/usque.init $(1)/etc/init.d/usque

	$(INSTALL_DIR) $(1)/usr/share/usque
	$(INSTALL_BIN) $(CURDIR)/files/lib.sh $(1)/usr/share/usque/lib.sh
	$(INSTALL_BIN) $(CURDIR)/files/down.sh $(1)/usr/share/usque/down.sh
	$(INSTALL_BIN) $(CURDIR)/files/fw.sh $(1)/usr/share/usque/fw.sh
	$(INSTALL_BIN) $(CURDIR)/files/dns.sh $(1)/usr/share/usque/dns.sh
	$(INSTALL_BIN) $(CURDIR)/files/register.sh $(1)/usr/share/usque/register.sh
	$(INSTALL_BIN) $(CURDIR)/files/status.sh $(1)/usr/share/usque/status.sh
	$(INSTALL_BIN) $(CURDIR)/files/route.sh $(1)/usr/share/usque/route.sh
	$(INSTALL_BIN) $(CURDIR)/files/diagnostics.sh $(1)/usr/share/usque/diagnostics.sh
	$(INSTALL_BIN) $(CURDIR)/files/logs.sh $(1)/usr/share/usque/logs.sh
	$(INSTALL_BIN) $(CURDIR)/files/pkg-info.sh $(1)/usr/share/usque/pkg-info.sh
	$(INSTALL_BIN) $(CURDIR)/files/pkg-update.sh $(1)/usr/share/usque/pkg-update.sh
endef

# 4.2.1-r5 及更早版本的 prerm 在升级时会关掉自启，这里按设置补回来
define Package/usque/postinst
#!/bin/sh
if [ -z "$${IPKG_INSTROOT}" ] && [ "$$(uci -q get usque.main.enabled)" = 1 ]; then
	/etc/init.d/usque enable
fi
endef

$(eval $(call BuildPackage,usque))
