# SPDX-License-Identifier: GPL-2.0-only
#
# Copyright (C) 2023 ImmortalWrt.org
# Copyright (C) 2026 QiuSimons <https://github.com/QiuSimons>

include $(TOPDIR)/rules.mk

PKG_NAME:=dae
PKG_VERSION:=2026.11.29~485e30e
PKG_RELEASE:=64

DAE_SRC_URL:=https://github.com/olicesx/dae.git
DAE_SRC_VERSION:=485e30eb4ed3ba85f46811d050d803cabdd9e981
DAE_SHORT_VERSION:=$(shell printf '%.7s' "$(DAE_SRC_VERSION)")

PKG_LICENSE:=AGPL-3.0-only
PKG_LICENSE_FILES:=LICENSE
PKG_MAINTAINER:=QiuSimons <https://github.com/QiuSimons>

DAE_ARCH_DEPENDS:=@(aarch64||x86_64)

include $(INCLUDE_DIR)/package.mk

define Package/dae
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=Web Servers/Proxies
  TITLE:=dae - eBPF transparent proxy engine (kdae branch)
  URL:=https://github.com/olicesx/dae
  DEPENDS:=$(DAE_ARCH_DEPENDS) \
    +ca-bundle +kmod-sched-core +kmod-sched-bpf \
    +kmod-veth +v2ray-geoip +v2ray-geosite \
    +DAE_USE_VMLINUX_BTF:vmlinux-btf
endef

define Package/dae/description
  kdae (olicesx/dae kdae branch) is an eBPF transparent proxy engine with native API support.
  Kernel requirements when building firmware: CONFIG_KERNEL_CGROUP_BPF=y,
  CONFIG_KERNEL_BPF_EVENTS=y, CONFIG_KERNEL_KPROBES=y, CONFIG_KERNEL_KPROBE_EVENTS=y,
  and CONFIG_KERNEL_DEBUG_INFO_BTF=y (or select DAE_USE_VMLINUX_BTF).
  AF_XDP (KERNEL_XDP_SOCKETS) is not used.
  The installed core is the prebuilt binary from dae/build_dae_core.sh, as in the
  release packages; see "dae/files/dae.bin" in the README.
endef

define Package/dae/config
	choice
		prompt "BTF source for CO-RE"
		default DAE_USE_KERNEL_BTF
		depends on PACKAGE_dae

	config DAE_USE_KERNEL_BTF
		bool "Use kernel BTF (integrated)"
		depends on KERNEL_DEBUG_INFO_BTF

	config DAE_USE_VMLINUX_BTF
		bool "Use vmlinux-btf package"
	endchoice
endef

define Build/Prepare
	mkdir -p "$(PKG_BUILD_DIR)"
endef

# The core is a host-built, static Go binary: dae/build_dae_core.sh reuses
# files/dae.bin when it is present (CI and release builds) and otherwise
# compiles it from source on the build host. Nothing here needs the OpenWrt
# BPF toolchain (bpf-headers/LLVM), so selecting dae does not change the
# firmware's BPF configuration.
define Build/Compile
	@[ -f "$(CURDIR)/files/dae.bin" ] || echo "NOTE: $(CURDIR)/files/dae.bin is missing; build_dae_core.sh builds it from source, which needs go, clang, llvm-strip, git and network access (or install the release .ipk/.apk)." >&2
	"$(CURDIR)/build_dae_core.sh" --if-needed "$(ARCH)" "$(CURDIR)/files/dae.bin"
	$(INSTALL_DIR) "$(PKG_INSTALL_DIR)/bin"
	$(INSTALL_BIN) "$(CURDIR)/files/dae.bin" "$(PKG_INSTALL_DIR)/bin/dae"
endef

define Package/dae/install
	$(INSTALL_DIR) "$(1)/usr/bin"
	$(INSTALL_BIN) "$(PKG_INSTALL_DIR)/bin/dae" "$(1)/usr/bin/dae"
endef

$(eval $(call BuildPackage,dae))
