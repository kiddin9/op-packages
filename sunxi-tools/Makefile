include $(TOPDIR)/rules.mk

PKG_NAME:=sunxi-tools
PKG_VERSION:=2026.11.05
PKG_RELEASE:=1

PKG_SOURCE_PROTO:=git
PKG_SOURCE_URL:=https://github.com/linux-sunxi/sunxi-tools.git
PKG_SOURCE_DATE:=2026-11-05
PKG_SOURCE_VERSION:=114b51c9b0a34b8bbe70edbb4fc0791a28639810
PKG_SOURCE:=$(PKG_NAME)-$(PKG_VERSION).tar.xz
PKG_MIRROR_HASH:=skip

PKG_LICENSE:=GPL-2.0-or-later
PKG_LICENSE_FILES:=LICENSE.md
PKG_BUILD_PARALLEL:=1

include $(INCLUDE_DIR)/package.mk

define Package/sunxi-tools
  SECTION:=utils
  CATEGORY:=Utilities
  TITLE:=Tools for Allwinner SoCs
  URL:=https://github.com/linux-sunxi/sunxi-tools
  DEPENDS:=+libusb-1.0 +zlib +libfdt
endef

define Package/sunxi-tools/description
  Utilities for Allwinner SoCs, including FEL USB communication,
  FEX conversion, boot image inspection, NAND partition management,
  GPIO access and DRAM information.
endef

MAKE_FLAGS += \
	CROSS_COMPILE="$(TARGET_CROSS)" \
	TARGET_CFLAGS="$(TARGET_CFLAGS) $(TARGET_CPPFLAGS) $(TARGET_LDFLAGS)" \
	LIBUSB_CFLAGS="-I$(STAGING_DIR)/usr/include/libusb-1.0" \
	LIBUSB_LIBS="-lusb-1.0" \
	ZLIB_CFLAGS="-I$(STAGING_DIR)/usr/include" \
	ZLIB_LIBS="-lz" \
	LIBFDT_CFLAGS="-I$(STAGING_DIR)/usr/include" \
	LIBFDT_LIBS="-lfdt"

define Build/Configure
	printf '%s\n' '#define VERSION "$(PKG_VERSION)"' > $(PKG_BUILD_DIR)/version.h
endef

define Build/Compile
	$(call Build/Compile/Default,all)
endef

define Package/sunxi-tools/install
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/sunxi-fel $(1)/usr/bin/
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/sunxi-fexc $(1)/usr/bin/
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/sunxi-bootinfo $(1)/usr/bin/
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/sunxi-nand-part $(1)/usr/bin/
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/sunxi-pio $(1)/usr/bin/
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/sunxi-meminfo $(1)/usr/bin/
	$(LN) sunxi-fexc $(1)/usr/bin/bin2fex
	$(LN) sunxi-fexc $(1)/usr/bin/fex2bin
endef

$(eval $(call BuildPackage,sunxi-tools))
