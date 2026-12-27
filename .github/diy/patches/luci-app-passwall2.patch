--- a/luci-app-passwall2/root/etc/init.d/passwall2
+++ b/luci-app-passwall2/root/etc/init.d/passwall2
@@ -3,9 +3,11 @@
 START=99
 STOP=15
 
-. $IPKG_INSTROOT/usr/share/passwall2/utils.sh
+if [ -z "$IPKG_INSTROOT" ]; then
+. /usr/share/passwall2/utils.sh
 APP_FILE=${APP_PATH}/app.sh
 LOCK_FILE=${LOCK_PATH}/${CONFIG}.lock
+fi
 
 set_lock() {
 	[ ! -d "$LOCK_PATH" ] && mkdir -p $LOCK_PATH

--- a/luci-app-passwall2/Makefile
+++ b/luci-app-passwall2/Makefile
@@ -31,7 +31,26 @@ LUCI_PKGARCH:=all
 LUCI_DEPENDS:=+coreutils +coreutils-base64 +coreutils-nohup +curl \
 	+ip-full +libuci-lua +lua +luci-compat +luci-lib-jsonc +lyaml +resolveip +tcping \
 	+geoview +v2ray-geoip +v2ray-geosite \
-	+unzip +ucode +ucode-mod-fs
+	+unzip +ucode +ucode-mod-fs \
+	+PACKAGE_$(PKG_NAME)_Basic_Core_Xray:xray-core \
+	+PACKAGE_$(PKG_NAME)_Basic_Core_SingBox:sing-box \
+	+PACKAGE_$(PKG_NAME)_Basic_Core_All:xray-core \
+	+PACKAGE_$(PKG_NAME)_Basic_Core_All:sing-box \
+	+PACKAGE_$(PKG_NAME)_INCLUDE_Haproxy:haproxy \
+	+PACKAGE_$(PKG_NAME)_INCLUDE_Hysteria:hysteria \
+	+PACKAGE_$(PKG_NAME)_INCLUDE_NaiveProxy:naiveproxy \
+	+PACKAGE_$(PKG_NAME)_INCLUDE_Shadowsocks_Libev_Client:shadowsocks-libev-ss-local \
+	+PACKAGE_$(PKG_NAME)_INCLUDE_Shadowsocks_Libev_Client:shadowsocks-libev-ss-redir \
+	+PACKAGE_$(PKG_NAME)_INCLUDE_Shadowsocks_Libev_Server:shadowsocks-libev-ss-server \
+	+PACKAGE_$(PKG_NAME)_INCLUDE_Shadowsocks_Rust_Client:shadowsocks-rust-sslocal \
+	+PACKAGE_$(PKG_NAME)_INCLUDE_Shadowsocks_Rust_Server:shadowsocks-rust-ssserver \
+	+PACKAGE_$(PKG_NAME)_INCLUDE_passwall2_Libev_Client:passwall2-libev-ssr-local \
+	+PACKAGE_$(PKG_NAME)_INCLUDE_passwall2_Libev_Client:passwall2-libev-ssr-redir \
+	+PACKAGE_$(PKG_NAME)_INCLUDE_passwall2_Libev_Server:passwall2-libev-ssr-server \
+	+PACKAGE_$(PKG_NAME)_INCLUDE_Simple_Obfs:simple-obfs-client \
+	+PACKAGE_$(PKG_NAME)_INCLUDE_SingBox:sing-box \
+	+PACKAGE_$(PKG_NAME)_INCLUDE_tuic_client:tuic-client \
+	+PACKAGE_$(PKG_NAME)_INCLUDE_V2ray_Plugin:v2ray-plugin \
 
 define Package/$(PKG_NAME)/config
 menu "Configuration"
@@ -39,7 +58,7 @@ menu "Configuration"
 
 choice
 	prompt "Basic Core"
-	default PACKAGE_$(PKG_NAME)_Basic_Core_All if aarch64||arm||i386||x86_64
+	default PACKAGE_$(PKG_NAME)_Basic_Core_All if aarch64||i386||x86_64
 	default PACKAGE_$(PKG_NAME)_Basic_Core_Xray
 
 	config PACKAGE_$(PKG_NAME)_Basic_Core_Xray
