#!/bin/sh
# zone-captive: One-line installer / upgrader for OpenWrt 25.12+
set -eu

REPO_RAW="https://raw.githubusercontent.com/ashik4c/zone-captive/main"
TMP_DIR="/tmp/zc-repo"

echo "==> Checking OpenWrt environment..."
command -v apk >/dev/null 2>&1 || { echo "Error: apk not found (OpenWrt 25.12+ required)." >&2; exit 1; }
command -v fw4 >/dev/null 2>&1 || { echo "Error: firewall4 (fw4) not found." >&2; exit 1; }

rm -rf "$TMP_DIR"
mkdir -p "$TMP_DIR" /etc/apk/keys

echo "==> Downloading signing key and package index..."
wget -qO /etc/apk/keys/zone-captive.pem "$REPO_RAW/dist/public-key.pem"
wget -qO "$TMP_DIR/packages.adb" "$REPO_RAW/dist/repo/packages.adb"
wget -qO "$TMP_DIR/index.json" "$REPO_RAW/dist/repo/index.json"
wget -qO "$TMP_DIR/sha256sums" "$REPO_RAW/dist/sha256sums"

APK_FILE="$(sed -n 's/.*\*base\/\(zone-captive-[^ ]*\.apk\)/\1/p' "$TMP_DIR/sha256sums" | head -n 1)"
[ -n "$APK_FILE" ] || { echo "Error: could not determine APK filename." >&2; exit 1; }

echo "==> Downloading $APK_FILE..."
wget -qO "$TMP_DIR/$APK_FILE" "$REPO_RAW/dist/repo/$APK_FILE"

echo "==> Installing / upgrading zone-captive..."
apk add --upgrade --repository "$TMP_DIR/packages.adb" zone-captive
rm -rf "$TMP_DIR"

# Auto-whitelist current SSH client MAC if bypass_macs is not yet configured
if [ -n "${SSH_CLIENT:-}" ] && [ -z "$(uci -q get zone-captive.main.bypass_macs || true)" ]; then
	CLIENT_IP="${SSH_CLIENT%% *}"
	CLIENT_MAC="$(ZC_IP="$CLIENT_IP" ucode -L/usr/lib/zone-captive -e '
		import * as dm from "device_manager";
		import * as cm from "config_manager";
		let cfg = cm.load_config();
		let m = dm.resolve_mac_by_ip(getenv("ZC_IP"), { lan_dev: cfg.lan_device });
		if (m) print(m);
	' 2>/dev/null || true)"
	if [ -n "$CLIENT_MAC" ]; then
		echo "==> Adding your admin PC ($CLIENT_MAC) to bypass_macs..."
		uci add_list zone-captive.main.bypass_macs="$CLIENT_MAC"
		uci commit zone-captive
	fi
fi

echo "==> Enabling and starting zone-captive..."
/etc/init.d/zone-captive enable
/etc/init.d/zone-captive restart

echo ""
echo "Installation complete!"
zone-captive status
echo ""
echo "LuCI Admin Panel : http://$(uci -q get network.lan.ipaddr | cut -d/ -f1 || echo 192.168.1.1) -> Network -> Zone Captive"
echo "Guest Portal     : http://$(uci -q get network.lan.ipaddr | cut -d/ -f1 || echo 192.168.1.1):8080/cgi-bin/portal"
