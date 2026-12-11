# SPDX-License-Identifier: MIT

include $(TOPDIR)/rules.mk

PKG_NAME:=meow
PKG_VERSION:=0.31.1
PKG_RELEASE:=28

ifeq ($(ARCH),x86_64)
  MEOW_SOURCE_TYPE:=ipk
  MEOW_IPK_ARCH:=x86_64
else ifeq ($(ARCH),aarch64)
  MEOW_SOURCE_TYPE:=ipk
  ifneq ($(filter $(ARCH_PACKAGES),aarch64_cortex-a53 aarch64_cortex-a72 aarch64_cortex-a76 aarch64_generic),)
    MEOW_IPK_ARCH:=$(ARCH_PACKAGES)
  else
    MEOW_IPK_ARCH:=aarch64_generic
  endif
else ifeq ($(ARCH),arm)
  MEOW_SOURCE_TYPE:=tar
  MEOW_RUST_TARGET:=armv7-unknown-linux-musleabihf
else ifeq ($(ARCH),riscv64)
  MEOW_SOURCE_TYPE:=tar
  MEOW_RUST_TARGET:=riscv64gc-unknown-linux-musl
endif

ifeq ($(MEOW_SOURCE_TYPE),ipk)
  PKG_SOURCE:=meow_$(PKG_VERSION)-1_$(MEOW_IPK_ARCH).ipk
else ifeq ($(MEOW_SOURCE_TYPE),tar)
  PKG_SOURCE:=meow-v$(PKG_VERSION)-$(MEOW_RUST_TARGET).tar.gz
endif

ifneq ($(PKG_SOURCE),)
  PKG_SOURCE_URL:=https://github.com/meow-rs/meow-rs/releases/download/v$(PKG_VERSION)/
  PKG_HASH:=skip
endif

PKG_MAINTAINER:=Max Lv <max.c.lv@gmail.com>
PKG_LICENSE:=MIT

include $(INCLUDE_DIR)/package.mk

define Package/meow
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=Web Servers/Proxies
  TITLE:=meow high-performance rule-based proxy core
  URL:=https://github.com/meow-rs/meow-rs
  DEPENDS:=@(aarch64||riscv64||x86_64||(arm&&HAS_FPU)) +kmod-nft-socket +kmod-nft-tproxy
  MENU:=1
endef

define Package/meow/description
  A high-performance, rule-based tunneling proxy kernel in Rust, compatible
  with mihomo (Clash Meta). Configuration lives in /etc/meow/config.yaml,
  service settings in /etc/config/meow. Transparent-proxy / gateway mode uses
  kmod-nft-socket and kmod-nft-tproxy.
endef

define Package/meow/conffiles
/etc/config/meow
/etc/meow/config.yaml
endef

define Build/Prepare/ipk
	if $(TAR) -tzf $(DL_DIR)/$(PKG_SOURCE) >/dev/null 2>&1; then \
		$(TAR) -xzf $(DL_DIR)/$(PKG_SOURCE) -C $(PKG_BUILD_DIR)/unpack; \
	else \
		cd $(PKG_BUILD_DIR)/unpack && ar x $(DL_DIR)/$(PKG_SOURCE); \
	fi
	$(TAR) -xzf $(PKG_BUILD_DIR)/unpack/data.tar.gz -C $(PKG_BUILD_DIR)/unpack
	$(CP) $(PKG_BUILD_DIR)/unpack/usr/bin/meow $(PKG_BUILD_DIR)/usr/bin/meow
endef

define Build/Prepare/tar
	$(TAR) -xzf $(DL_DIR)/$(PKG_SOURCE) -C $(PKG_BUILD_DIR)/unpack
	find $(PKG_BUILD_DIR)/unpack -type f -name meow -exec $(CP) {} $(PKG_BUILD_DIR)/usr/bin/meow \;
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)/unpack $(PKG_BUILD_DIR)/usr/bin
	$(Build/Prepare/$(MEOW_SOURCE_TYPE))
	test -f $(PKG_BUILD_DIR)/usr/bin/meow
	rm -rf $(PKG_BUILD_DIR)/unpack
endef

define Build/Configure
endef

define Build/Compile
endef

define Package/meow/install
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/usr/bin/meow $(1)/usr/bin/meow

	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./files/meow.init $(1)/etc/init.d/meow
	$(INSTALL_BIN) ./files/meow-arp.init $(1)/etc/init.d/meow-arp

	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_DATA) ./files/meow.config $(1)/etc/config/meow

	$(INSTALL_DIR) $(1)/etc/meow
	$(INSTALL_DATA) ./files/config.yaml $(1)/etc/meow/config.yaml

	$(INSTALL_DIR) $(1)/usr/share/meow
	$(INSTALL_BIN) ./files/gateway.sh $(1)/usr/share/meow/gateway.sh
	$(INSTALL_BIN) ./files/arp-hijack.sh $(1)/usr/share/meow/arp-hijack.sh

	$(INSTALL_DIR) $(1)/etc/uci-defaults
	$(INSTALL_BIN) ./files/meow.uci-defaults $(1)/etc/uci-defaults/80_meow
endef

define Package/meow/prerm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
/etc/init.d/meow-arp stop 2>/dev/null || true
/etc/init.d/meow-arp disable 2>/dev/null || true
/etc/init.d/meow stop 2>/dev/null || true
/etc/init.d/meow disable 2>/dev/null || true
exit 0
endef

$(eval $(call BuildPackage,meow))
