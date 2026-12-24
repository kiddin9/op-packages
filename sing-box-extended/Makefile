# SPDX-License-Identifier: GPL-3.0-only
#
# Copyright (C) 2022-2023 ImmortalWrt.org

include $(TOPDIR)/rules.mk

PKG_NAME:=sing-box-extended
PKG_VERSION:=1.14.10-extended-2.7.6
PKG_RELEASE:=3

PKG_SOURCE:=sing-box-extended-$(PKG_VERSION).tar.gz
PKG_SOURCE_URL:=https://codeload.github.com/shtorm-7/sing-box-extended/tar.gz/v$(PKG_VERSION)?
PKG_HASH:=skip
PKG_BUILD_DIR:=$(BUILD_DIR)/sing-box-extended-$(PKG_VERSION)

PKG_LICENSE:=GPL-3.0-or-later
PKG_LICENSE_FILES:=LICENSE
PKG_MAINTAINER:=Tianling Shen <cnsztl@immortalwrt.org>

PKG_CONFIG_DEPENDS:= \
	CONFIG_SING_BOX_EXTENDED_BUILD_ACME \
	CONFIG_SING_BOX_EXTENDED_BUILD_CLASH_API \
	CONFIG_SING_BOX_EXTENDED_BUILD_DHCP \
	CONFIG_SING_BOX_EXTENDED_BUILD_EMBEDDED_TOR \
	CONFIG_SING_BOX_EXTENDED_BUILD_GRPC \
	CONFIG_SING_BOX_EXTENDED_BUILD_GVISOR \
	CONFIG_SING_BOX_EXTENDED_BUILD_QUIC \
	CONFIG_SING_BOX_EXTENDED_BUILD_TAILSCALE \
	CONFIG_SING_BOX_EXTENDED_BUILD_UTLS \
	CONFIG_SING_BOX_EXTENDED_BUILD_V2RAY_API \
	CONFIG_SING_BOX_EXTENDED_BUILD_WIREGUARD

PKG_BUILD_DEPENDS:=golang/host
PKG_BUILD_PARALLEL:=1
PKG_BUILD_FLAGS:=no-mips16

GO_PKG:=github.com/sagernet/sing-box
GO_PKG_BUILD_PKG:=$(GO_PKG)/cmd/sing-box
GO_PKG_LDFLAGS:=-checklinkname=0
GO_PKG_LDFLAGS_X:= \
	$(GO_PKG)/constant.Version=$(PKG_VERSION) \
	internal/godebug.defaultGODEBUG=multipathtcp=0

include $(INCLUDE_DIR)/package.mk
include $(TOPDIR)/feeds/packages/lang/golang/golang-package.mk

define Package/sing-box-extended
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=Web Servers/Proxies
  TITLE:=The universal proxy platform (extended lite)
  URL:=https://github.com/shtorm-7/sing-box-extended
  DEPENDS:=$(GO_ARCH_DEPENDS) \
    +ca-bundle \
    +kmod-inet-diag \
    +kmod-netlink-diag \
    +kmod-tun
  USERID:=sing-box=5566:sing-box=5566
  PROVIDES:=sing-box
  CONFLICTS:=sing-box
endef

define Package/sing-box-extended/description
  Sing-box-extended (router lite build) is a universal proxy platform supporting
  XHTTP, mKCP, VLESS Encryption, REALITY, Hysteria2, TUIC, Trojan, VMess,
  Shadowsocks, ShadowTLS, WireGuard/AmneziaWG and more.
endef

define Package/sing-box-extended/config
  if PACKAGE_sing-box-extended
    config SING_BOX_EXTENDED_BUILD_ACME
    bool "Build with ACME TLS certificate issuer support"
    default n

    config SING_BOX_EXTENDED_BUILD_CLASH_API
    bool "Build with Clash API support"
    default y

    config SING_BOX_EXTENDED_BUILD_DHCP
    bool "Build with DHCP support"
    default n

    config SING_BOX_EXTENDED_BUILD_EMBEDDED_TOR
    bool "Build with embedded Tor support"
    depends on BROKEN

    config SING_BOX_EXTENDED_BUILD_GRPC
    bool "Build with standard gRPC support"
    default n
    help
      Standard gRPC has good compatibility but poor performance.
      Built-in lightweight grpc-lite works without enabling this option.

    config SING_BOX_EXTENDED_BUILD_GVISOR
    bool "Build with gVisor support"
    default y

    config SING_BOX_EXTENDED_BUILD_QUIC
    bool "Build with QUIC support"
    default y
    help
      Required by HTTP3 DNS transports, XHTTP over H3/QUIC, Naive inbound,
      Hysteria/Hysteria2, TUIC, and V2Ray QUIC transport.

    config SING_BOX_EXTENDED_BUILD_TAILSCALE
    bool "Build with Tailscale support"
    default n

    config SING_BOX_EXTENDED_BUILD_UTLS
    bool "Build with uTLS support"
    default y

    config SING_BOX_EXTENDED_BUILD_V2RAY_API
    bool "Build with V2Ray API support"
    default n

    config SING_BOX_EXTENDED_BUILD_WIREGUARD
    bool "Build with WireGuard / AmneziaWG support"
    default y
  endif
endef

GO_PKG_TAGS:=$(subst $(space),$(comma),$(strip \
	badlinkname \
	tfogo_checklinkname0 \
	$(if $(CONFIG_SING_BOX_EXTENDED_BUILD_ACME),with_acme) \
	$(if $(CONFIG_SING_BOX_EXTENDED_BUILD_CLASH_API),with_clash_api) \
	$(if $(CONFIG_SING_BOX_EXTENDED_BUILD_DHCP),with_dhcp) \
	$(if $(CONFIG_SING_BOX_EXTENDED_BUILD_EMBEDDED_TOR),with_embedded_tor) \
	$(if $(CONFIG_SING_BOX_EXTENDED_BUILD_GRPC),with_grpc) \
	$(if $(CONFIG_SING_BOX_EXTENDED_BUILD_GVISOR),with_gvisor) \
	$(if $(CONFIG_SING_BOX_EXTENDED_BUILD_QUIC),with_quic) \
	$(if $(CONFIG_SING_BOX_EXTENDED_BUILD_TAILSCALE),with_tailscale) \
	$(if $(CONFIG_SING_BOX_EXTENDED_BUILD_UTLS),with_utls) \
	$(if $(CONFIG_SING_BOX_EXTENDED_BUILD_V2RAY_API),with_v2ray_api) \
	$(if $(CONFIG_SING_BOX_EXTENDED_BUILD_WIREGUARD),with_wireguard) \
))

define Package/sing-box-extended/conffiles
endef

define Package/sing-box-extended/install
	$(call GoPackage/Package/Install/Bin,$(1))
endef

$(eval $(call GoBinPackage,sing-box-extended))
$(eval $(call BuildPackage,sing-box-extended))