#
# OpenWrt package recipe for RMS IoT device management agent.
#

include $(TOPDIR)/rules.mk

PKG_NAME:=rms
PKG_VERSION:=1.0.1
PKG_RELEASE:=3

PKG_SOURCE_PROTO:=git
PKG_SOURCE_URL:=git@gitlab.corp.teleofis.ru:stargate-v1/stargate-agent.git
PKG_SOURCE_VERSION:=bd0b5353b2d6109211041090840d5d714ba1ed98
PKG_SOURCE_DATE:=2026-12-22
PKG_SOURCE:=$(PKG_NAME)-$(PKG_VERSION)-$(PKG_SOURCE_VERSION).tar.gz
PKG_MIRROR_HASH:=skip

PKG_BUILD_DIR:=$(BUILD_DIR)/$(PKG_NAME)-$(PKG_VERSION)
PKG_LICENSE:=Proprietary
PKG_MAINTAINER:=RMS

include $(INCLUDE_DIR)/package.mk

define Package/rms
  SECTION:=net
  CATEGORY:=Network
  TITLE:=RMS device management agent
  URL:=$(PKG_SOURCE_URL)
  DEPENDS:=+libmosquitto-ssl +libjson-c +libopenssl +libuuid +libcurl
endef

define Package/rms/description
  RMS provides remote management of devices via MQTT/TLS
endef

define Build/Compile
	$(MAKE) -C $(PKG_BUILD_DIR) \
		CC="$(TARGET_CC)" \
		CFLAGS="$(TARGET_CFLAGS) -I$(STAGING_DIR)/usr/include -I$(PKG_BUILD_DIR)/include" \
		LDFLAGS="$(TARGET_LDFLAGS) -L$(STAGING_DIR)/usr/lib"
endef

define Package/rms/conffiles
/etc/config/rms
/etc/rms/blacklist.txt
/etc/rms/deferred.conf
/etc/rms/device_id
/etc/rms/pending_task
/etc/rms/certs/*-*.crt
/etc/rms/certs/*-*.key
/etc/rms/certs/selfhosted/
/etc/rms/certs/selfhosted-private/
endef

define Package/rms/install
	$(INSTALL_DIR) $(1)/usr/sbin
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/rms-agent     $(1)/usr/sbin/rms-agent
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/rms-telemetry $(1)/usr/sbin/rms-telemetry
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/rms-tunnel    $(1)/usr/sbin/rms-tunnel

	$(INSTALL_DIR) $(1)/etc/rms
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/config/blacklist.txt $(1)/etc/rms/
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/config/deferred.conf $(1)/etc/rms/
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/config/payload.*.csv   $(1)/etc/rms/
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/config/metrics.csv   $(1)/etc/rms/
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/config/metrics.*.csv $(1)/etc/rms/
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/config/apply_config.sh  $(1)/etc/rms/
	$(INSTALL_BIN)  $(PKG_BUILD_DIR)/config/storage_classify.sh $(1)/etc/rms/
	$(INSTALL_BIN)  $(PKG_BUILD_DIR)/config/route_snapshot.sh $(1)/etc/rms/
	$(INSTALL_BIN)  $(PKG_BUILD_DIR)/config/device_id.sh $(1)/etc/rms/

	$(INSTALL_DIR) $(1)/etc/hotplug.d/iolines
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/config/hotplug/iolines/50-rms $(1)/etc/hotplug.d/iolines/50-rms

	$(INSTALL_DIR) $(1)/etc/hotplug.d/ntp
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/config/hotplug/ntp/50-rms $(1)/etc/hotplug.d/ntp/50-rms

	$(INSTALL_DIR) $(1)/etc/rms/certs
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/config/bootstrap/ca.crt        $(1)/etc/rms/certs/
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/config/bootstrap/bootstrap.crt $(1)/etc/rms/certs/
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/config/bootstrap/bootstrap.key $(1)/etc/rms/certs/

	$(INSTALL_DIR) $(1)/etc/rms/certs/selfhosted
	$(INSTALL_DIR) $(1)/etc/rms/certs/selfhosted-private
	chmod 0700 $(1)/etc/rms/certs/selfhosted-private

	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/config/openwrt/rms-agent.init     $(1)/etc/init.d/rms-agent
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/config/openwrt/rms-telemetry.init $(1)/etc/init.d/rms-telemetry
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/config/openwrt/rms-tunnel.init    $(1)/etc/init.d/rms-tunnel

	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) $(PKG_BUILD_DIR)/config/rms.config $(1)/etc/config/rms

	$(INSTALL_DIR) $(1)/etc/uci-defaults
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/config/uci-defaults/99-rms-migrate $(1)/etc/uci-defaults/99-rms-migrate
endef

$(eval $(call BuildPackage,rms))
