# SPDX-License-Identifier: GPL-2.0-only
#
# Copyright (C) 2023 ImmortalWrt.org
# Copyright (C) 2026 QiuSimons <https://github.com/QiuSimons>

include $(TOPDIR)/rules.mk

PKG_NAME:=dae
PKG_VERSION:=2026.12.02~7b62ec4
PKG_RELEASE:=69

DAE_SRC_URL:=https://github.com/olicesx/dae.git
DAE_SRC_VERSION:=7b62ec451f114a564a2c44b451e9b7aaf91e944c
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
  kdae (olicesx/dae, kdae branch) is an eBPF transparent proxy engine with native API support.
  Firmware kernels need CONFIG_KERNEL_CGROUP_BPF=y, CONFIG_KERNEL_BPF_EVENTS=y,
  CONFIG_KERNEL_KPROBES=y, CONFIG_KERNEL_KPROBE_EVENTS=y and CONFIG_KERNEL_DEBUG_INFO_BTF=y
  (or select DAE_USE_VMLINUX_BTF). The package installs the prebuilt core built by
  dae/build_dae_core.sh.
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

# dae/build_dae_core.sh reuses files/dae.bin when it is present (CI and
# release) and otherwise builds it on the host. No OpenWrt BPF toolchain is
# involved, so selecting dae leaves the firmware's LLVM config untouched.
define Build/Compile
	@[ -f "$(CURDIR)/files/dae.bin" ] || echo "NOTE: $(CURDIR)/files/dae.bin is missing; build_dae_core.sh will build it from source (needs go, clang, llvm-strip, git and network)." >&2
	"$(CURDIR)/build_dae_core.sh" --if-needed "$(ARCH)" "$(CURDIR)/files/dae.bin"
	$(INSTALL_DIR) "$(PKG_INSTALL_DIR)/bin"
	$(INSTALL_BIN) "$(CURDIR)/files/dae.bin" "$(PKG_INSTALL_DIR)/bin/dae"
endef

define Package/dae/install
	$(INSTALL_DIR) "$(1)/usr/bin"
	$(INSTALL_BIN) "$(PKG_INSTALL_DIR)/bin/dae" "$(1)/usr/bin/dae"
endef

$(eval $(call BuildPackage,dae))
