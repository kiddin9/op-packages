# SPDX-License-Identifier: Apache-2.0
# This hook is shipped in the fwlive feed and omitted from the LuCI cut.
include $(INCLUDE_DIR)/version.mk

FWLIVE_LEGACY_SERIES:=$(filter 23.05 24.10,$(basename $(VERSION_NUMBER)))

ifneq ($(FWLIVE_LEGACY_SERIES),)
  LUCI_DEPENDS += +ucode-mod-uci

  define Fwlive/PrepareLegacyPoll
	$(INSTALL_DATA) ./legacy/fwlive-poll-legacy.uc $(PKG_BUILD_DIR)/root/usr/libexec/
	$(if $(filter 24.10,$(FWLIVE_LEGACY_SERIES)),$(INSTALL_DATA) ./legacy/fwlive-log-file.uc $(PKG_BUILD_DIR)/root/usr/libexec/)
	sed -i 's/^LEGACY_POLL_SERIES=/LEGACY_POLL_SERIES=$(FWLIVE_LEGACY_SERIES)/' $(PKG_BUILD_DIR)/root/usr/libexec/rpcd/fwlive
  endef

  Hooks/Prepare/Post += Fwlive/PrepareLegacyPoll
endif
