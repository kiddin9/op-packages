#
# qfenix: Qualcomm modem tool over EDL, DIAG and AT — a fork of linux-msm/qdl
# by iamromulan. The feed ships it for one job above all: reading and writing a
# modem's EFS over its DIAG port where the maker offers no AT command for it,
# which is how `wwandctl rsim MODEM enable --reset` reaches the UIM Remote
# switch on such a modem (wwand-rsim ctl/rsim.uc set_switch_diag), and for an
# EFS backup before any such write (`qfenix efsbackup -S <port>`).
#
# Every qfenix EFS command switches the modem offline first (diag.c
# diag_offline) and online again at the end, but the modem then stays without
# service until it is reset (RG502Q and RG650E, 2026-12-08): reset it after any
# qfenix EFS session.
#
# Item files (/nv/item_files/...) are read with EFS2 GET; efspush writes one of
# up to 2 KiB with PUT (larger ones go through open/write). Quectel RG502Q and
# RG650E firmware answers GET and PUT with DIAG_BAD_CMD_F, so their UIM Remote
# switch (1 byte) is reachable over AT+QNVFR/QNVFW only; patch 100 makes qfenix
# report that refusal instead of a false success.
#
# Source: https://github.com/iamromulan/qfenix (BSD-3-Clause). No release tag
# fits apk's version rules (v2.5.10-qfenix-0.1.0), so PKG_VERSION is qfenix's
# own number with _pN for the commits after that tag.
#

include $(TOPDIR)/rules.mk

PKG_NAME:=qfenix
PKG_VERSION:=2.5.10-qfenix-0.1.0
PKG_RELEASE:=1

PKG_SOURCE_PROTO:=git
PKG_SOURCE_URL:=https://github.com/iamromulan/qfenix.git
PKG_SOURCE_VERSION:=ed552b1ed22b45da27834b8e9577e9149d187615
PKG_MIRROR_HASH:=skip

PKG_LICENSE:=BSD-3-Clause
PKG_LICENSE_FILES:=LICENSE
PKG_MAINTAINER:=André Valentin <a.valentin@ddimension.net>

include $(INCLUDE_DIR)/package.mk

define Package/qfenix
  SECTION:=utils
  CATEGORY:=Utilities
  SUBMENU:=Telephony
  TITLE:=Qualcomm modem EDL/DIAG/AT tool (EFS, NV, firmware)
  URL:=https://github.com/iamromulan/qfenix
  DEPENDS:=+libusb-1.0 +libxml2
endef

define Package/qfenix/description
 qfenix talks to Qualcomm modems over EDL (Sahara/Firehose), DIAG and AT:
 flash firmware, read and write NV items, list, pull, push and back up the
 modem's EFS (XQCN or tar), an AT console, SMS and USSD. Used by wwand-rsim
 to reach the UIM Remote switch over DIAG on modems without an AT command
 for it. Every EFS command takes the modem offline until it is reset.
endef

# CFLAGS/LDFLAGS go in through the environment: qfenix's Makefile appends the
# pkg-config flags for libxml2 and libusb with +=, which a command-line
# CFLAGS= would replace. VERSION replaces its `git describe` (no .git here).
define Build/Compile
	$(MAKE_VARS) $(MAKE) -C $(PKG_BUILD_DIR) \
		CC="$(TARGET_CC)" \
		PKG_CONFIG="$(STAGING_DIR_HOST)/bin/pkg-config" \
		VERSION="$(PKG_VERSION)" \
		qfenix
endef

define Package/qfenix/install
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/qfenix $(1)/usr/bin/
endef

$(eval $(call BuildPackage,qfenix))
