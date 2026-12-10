# zone-captive — APK Build, Repository & Firmware Recovery Guide

## 1. Building the OpenWrt `.apk` Package

Target environment: **OpenWrt 25.12.6 (`mediatek/filogic`, `aarch64_cortex-a53`, `apk-tools 3.0.5`)**.

1. Download and extract the official OpenWrt SDK for `25.12.6` (`mediatek/filogic`):
   ```sh
   tar -xf openwrt-sdk-25.12.6-mediatek-filogic_*.tar.zst
   cd openwrt-sdk-25.12.6-mediatek-filogic_*
   ```
2. Copy the `zone-captive` package directory into `package/zone-captive/` (and place `src/` inside `package/zone-captive/src/`).
3. Update feeds and build the `.apk`:
   ```sh
   ./scripts/feeds update -a
   make defconfig
   make package/zone-captive/compile V=s
   ```
4. The signed `.apk` package and repository index (`packages.adb`) will be generated under `bin/packages/aarch64_cortex-a53/base/`.

---

## 2. Custom Signed APK Repository

To deploy updates via `apk upgrade` without `--allow-untrusted`:
1. Host `bin/packages/aarch64_cortex-a53/base/` on an HTTP/HTTPS server.
2. Copy your SDK public signing key to `/etc/apk/keys/` on the router.
3. Add the repository URL to `/etc/apk/repositories.d/customfeeds.list`.
4. Install or upgrade:
   ```sh
   apk update
   apk add zone-captive
   # Future updates:
   apk upgrade zone-captive
   ```
`apk upgrade` and `apk del` **never** delete `/etc/config/zone-captive` or `/etc/zone-captive/`. Use `zone-captive purge --confirm` only for intentional full cleanup.

---

## 3. Firmware-Upgrade Recovery Procedure

Before upgrading firmware, create and download a backup:
```sh
zone-captive backup /tmp/zc-backup.tar.gz
```
Copy `/tmp/zc-backup.tar.gz` off the router.

After flashing the new OpenWrt firmware:
1. **Install the compatible `zone-captive` `.apk`**:
   ```sh
   apk add zone-captive
   ```
2. **Restore the backup** (validates SHA-256 checksums & schema):
   ```sh
   zone-captive restore /tmp/zc-backup.tar.gz
   ```
3. **Validate & synchronize firewall**:
   ```sh
   zone-captive fw-sync
   ```
4. **Start the service**:
   ```sh
   /etc/init.d/zone-captive start
   ```
5. **Verify**:
   ```sh
   zone-captive status
   zone-captive live-scan
   ```
