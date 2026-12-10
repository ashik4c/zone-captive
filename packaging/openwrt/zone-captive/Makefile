include $(TOPDIR)/rules.mk

PKG_NAME:=zone-captive
PKG_VERSION:=1.0.0
PKG_RELEASE:=10

PKG_MAINTAINER:=zone-captive
PKG_LICENSE:=MIT

include $(INCLUDE_DIR)/package.mk

define Package/zone-captive
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=Captive Portals
  TITLE:=Token-based Captive Portal for OpenWrt (fw4/nftables)
  PKGARCH:=all
  DEPENDS:=+ucode +ucode-mod-fs +ucode-mod-ubus +ucode-mod-uci \
    +ucode-mod-digest +ucode-mod-html +ucode-mod-log +ucode-mod-math \
    +ucode-mod-rtnl +ucode-mod-uloop +uhttpd +firewall4 +nftables-json
endef

define Package/zone-captive/description
  Modular, flash-wear-conscious token-based Captive Portal for OpenWrt 25.12+.
  Uses RAM staging with atomic flash commits, ubus/hostapd + rtnl device
  detection, and isolated firewall4/nftables enforcement.
endef

define Package/zone-captive/conffiles
/etc/config/zone-captive
endef

define Build/Compile
endef

define Package/zone-captive/install
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) $(CURDIR)/src/usr/bin/token_gen.sh $(1)/usr/bin/token_gen.sh
	$(INSTALL_BIN) $(CURDIR)/src/usr/bin/zone-captive $(1)/usr/bin/zone-captive

	$(INSTALL_DIR) $(1)/usr/lib/zone-captive
	$(INSTALL_DATA) $(CURDIR)/src/usr/lib/zone-captive/*.uc $(1)/usr/lib/zone-captive/

	$(INSTALL_DIR) $(1)/www/zone-captive/cgi-bin
	$(INSTALL_BIN) $(CURDIR)/src/www/zone-captive/cgi-bin/portal $(1)/www/zone-captive/cgi-bin/portal

	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) $(CURDIR)/src/etc/config/zone-captive $(1)/etc/config/zone-captive

	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) $(CURDIR)/src/etc/init.d/zone-captive $(1)/etc/init.d/zone-captive

	$(INSTALL_DIR) $(1)/etc/hotplug.d/firewall
	$(INSTALL_BIN) $(CURDIR)/src/etc/hotplug.d/firewall/90-zone-captive $(1)/etc/hotplug.d/firewall/90-zone-captive

	$(INSTALL_DIR) $(1)/usr/share/nftables.d/ruleset-post
	$(INSTALL_DATA) $(CURDIR)/src/usr/share/nftables.d/ruleset-post/90-zone-captive.nft $(1)/usr/share/nftables.d/ruleset-post/90-zone-captive.nft

	$(INSTALL_DIR) $(1)/usr/share/rpcd/ucode
	$(INSTALL_DATA) $(CURDIR)/src/usr/share/rpcd/ucode/zone-captive.uc $(1)/usr/share/rpcd/ucode/zone-captive.uc

	$(INSTALL_DIR) $(1)/usr/share/rpcd/acl.d
	$(INSTALL_DATA) $(CURDIR)/src/usr/share/rpcd/acl.d/luci-app-zone-captive.json $(1)/usr/share/rpcd/acl.d/luci-app-zone-captive.json

	$(INSTALL_DIR) $(1)/usr/share/luci/menu.d
	$(INSTALL_DATA) $(CURDIR)/src/usr/share/luci/menu.d/luci-app-zone-captive.json $(1)/usr/share/luci/menu.d/luci-app-zone-captive.json

	$(INSTALL_DIR) $(1)/www/luci-static/resources/view/zone-captive
	$(INSTALL_DATA) $(CURDIR)/src/www/luci-static/resources/view/zone-captive/main.js $(1)/www/luci-static/resources/view/zone-captive/main.js
endef

define Package/zone-captive/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
mkdir -p /etc/zone-captive/db /etc/zone-captive/backups /var/run/zone-captive/staged
/usr/bin/zone-captive db-migrate >/dev/null 2>&1 || true
if ! grep -q "zone-captive expire-run" /etc/crontabs/root 2>/dev/null; then
	echo "0 0 * * * /usr/bin/zone-captive expire-run" >> /etc/crontabs/root
	/etc/init.d/cron restart >/dev/null 2>&1 || true
fi
/etc/init.d/zone-captive enable >/dev/null 2>&1 || true
/etc/init.d/rpcd restart >/dev/null 2>&1 || true
rm -rf /tmp/luci-indexcache /tmp/luci-modulecache >/dev/null 2>&1 || true
exit 0
endef

define Package/zone-captive/prerm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
/etc/init.d/zone-captive stop >/dev/null 2>&1 || true
exit 0
endef

$(eval $(call BuildPackage,zone-captive))
