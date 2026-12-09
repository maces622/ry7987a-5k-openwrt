#
# Board specific defaults for the RY7987A-5K (MT7987A + MT7991AV) board.
#
# This package only ships runtime defaults (no code is compiled), it is pulled
# in through DEVICE_PACKAGES in target/linux/mediatek/image/filogic.mk.
#
include $(TOPDIR)/rules.mk

PKG_NAME:=ry7987a-5k
PKG_RELEASE:=2

PKG_LICENSE:=GPL-2.0-only
PKG_MAINTAINER:=OpenWrt

PKG_BUILD_DIR := $(BUILD_DIR)/$(PKG_NAME)
PKG_FLAGS := nonshared

include $(INCLUDE_DIR)/package.mk

define Package/ry7987a-5k
  SECTION:=base
  CATEGORY:=Base system
  TITLE:=RY7987A-5K board defaults
  PKGARCH:=all
endef

define Package/ry7987a-5k/description
 First boot defaults and documentation for the RY7987A-5K board
 (MediaTek MT7987A + MT7991AV Wi-Fi 7 module).
endef

define Build/Compile
endef

define Package/ry7987a-5k/install
	$(INSTALL_DIR) $(1)/etc/uci-defaults
	$(INSTALL_BIN) ./files/50-ry7987a $(1)/etc/uci-defaults/50-ry7987a
	$(INSTALL_BIN) ./files/51-ry7987a-leds $(1)/etc/uci-defaults/51-ry7987a-leds
	$(INSTALL_BIN) ./files/52-ry7987a-doh $(1)/etc/uci-defaults/52-ry7987a-doh
	$(INSTALL_DIR) $(1)/etc
	$(INSTALL_DATA) ./files/README.board $(1)/etc/README.board
	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./files/qmodem-apn.init $(1)/etc/init.d/qmodem-apn
	$(INSTALL_BIN) ./files/disable-port-leds.init $(1)/etc/init.d/disable-port-leds
endef

$(eval $(call BuildPackage,ry7987a-5k))
