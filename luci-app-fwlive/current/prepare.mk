# SPDX-License-Identifier: Apache-2.0
include $(INCLUDE_DIR)/version.mk
FWLIVE_CURRENT_SERIES:=$(filter 25.12,$(basename $(VERSION_NUMBER)))
ifneq ($(FWLIVE_CURRENT_SERIES),)
  define Fwlive/PrepareCurrentPoll
	sh ./current/prepare.sh $(PKG_BUILD_DIR)/root
  endef
  Hooks/Prepare/Post += Fwlive/PrepareCurrentPoll
endif
