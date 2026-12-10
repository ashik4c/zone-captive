# zone-captive

A modular, flash-wear-conscious, token-based Captive Portal for **OpenWrt 25.12+** (`firewall4` / `nftables`, `ucode`, `uhttpd`, `apk-tools 3`).

Built as a pure **`noarch` (`PKGARCH:=all`)** package—zero compiled C binaries—so the same `.apk` runs across **all OpenWrt 25.12+ architectures** (`aarch64`, `arm`, `x86_64`, `mips`, `mipsel`, `riscv64`, etc.).

---

## Platform Compatibility

| Platform / Firmware | Supported | Notes |
| :--- | :---: | :--- |
| **OpenWrt 25.12+** (`aarch64`, `x86_64`, `arm`, `mips*`, `riscv64`) | Yes | Uses `apk-tools 3`, `firewall4`, `nftables`, `ucode`, `uhttpd` |
| **OpenWrt ≤ 24.10** (`opkg` / `fw3` / `iptables`) | No | Requires `apk` and `firewall4` (`nftables`) |
| **MikroTik RouterOS / Stock Vendor Firmware** | No | Only supported if flashed with OpenWrt 25.12+ |

- **Network & Radio Agnostic**: Works with single or multiple Wi-Fi interfaces (`phy0-ap0`, `phy1-ap0`, guest VLAN/bridges) and wired LAN ports via `/etc/config/zone-captive`.

---

## Key Features

- **Pre-generated Token Batches**: Generate mixed-duration batches (e.g. `10:5 20:15 50:30`) using `/dev/urandom` CSPRNG. Unused tokens have **no** running expiration clock.
- **Instant Token Deletion**: 1 token = 1 use by any MAC. Upon activation, the token secret is deleted immediately while the device record retains its access & audit history.
- **Case A / Case B Portal UX**:
  - New MAC → asks for **Name + Token**.
  - Returning/expired MAC → asks for **Token only** (Name is preserved; admin-editable).
  - Active non-expired MAC submitting a new token → **extends** its expiration date.
- **Calendar-Day Expiration**: Validity is counted in local calendar days and expires at `00:00` local router time (e.g., 5 days activated Dec 10 → expires Dec 15 at `00:00`), with clock/NTP sanity checks.
- **Flash-Wear Protection**: Admin changes are staged in RAM (`/var/run/zone-captive/staged/`) and committed to flash in **one atomic write** on `zone-captive apply`.
- **Modern OpenWrt Firewall (`fw4`)**: Isolated `inet zone_captive` `nftables` table (`priority filter - 5`) blocking both IPv4 & IPv6 for unauthorized devices and compatible with `flow_offloading='1'`.
- **LuCI Admin Panel (`Network → Zone Captive`)**: Generate token batches with in-browser CSV download, directly grant/extend/reduce/rename/revoke devices (all staged in RAM until **Apply to Flash**), view live & cached clients, and manage permanent `Allow Bypass` MACs.

---

## Project Structure

```text
.
├── README.md                                  # This guide
├── build_apk.sh                               # Reproducible OpenWrt SDK .apk build script
├── dist/                                      # Built APK repo & public signing key
│   ├── public-key.pem
│   └── repo/
│       ├── zone-captive-1.0.0-r9.apk
│       ├── packages.adb
│       └── index.json
├── docs/                                      # Architecture, data model, CLI, recovery docs
│   ├── ARCHITECTURE.md
│   ├── DATA_MODEL.md
│   ├── CLI_AND_CONFIG.md
│   └── RECOVERY_AND_BUILD.md
├── packaging/openwrt/zone-captive/Makefile    # OpenWrt 25.12 APK package definition
├── src/
│   ├── etc/config/zone-captive                # UCI config (preserved on upgrades)
│   ├── etc/init.d/zone-captive                # procd service script
│   ├── etc/hotplug.d/firewall/90-zone-captive # Re-syncs nftables on fw4 reload
│   ├── usr/bin/token_gen.sh                   # Batch token generator CLI
│   ├── usr/bin/zone-captive                   # Main management CLI
│   ├── usr/lib/zone-captive/*.uc              # Core ucode modules
│   ├── usr/share/luci/menu.d/                 # LuCI menu integration
│   ├── usr/share/nftables.d/ruleset-post/     # fw4 nftables include
│   ├── usr/share/rpcd/                        # rpcd ucode backend & ACLs
│   ├── www/luci-static/resources/view/        # LuCI Admin Panel JS view
│   └── www/zone-captive/cgi-bin/portal        # Captive Portal web UI & CGI
├── LICENSE                                    # MIT License
└── tests/                                     # Automated ucode test suites
```

---

## Installation on OpenWrt 25.12+

### 1. Copy the signing key and repo to the router (from your PC)
```sh
scp -O dist/public-key.pem root@192.168.1.1:/etc/apk/keys/zone-captive.pem
scp -O -r dist/repo root@192.168.1.1:/tmp/zc-repo
```

### 2. Install on the router
```sh
apk add --repository /tmp/zc-repo/packages.adb zone-captive
rm -rf /tmp/zc-repo
```

---

## Daily Usage & Admin Workflow

### Generate tokens (RAM-staged → single flash write)
```sh
# Generate 10×5-day, 20×15-day, 50×30-day tokens staged in RAM + export CSV
token_gen.sh --stage --csv /tmp/tokens.csv 10:5 20:15 50:30

# Commit staged changes to flash in one atomic write
zone-captive apply
```
*(Copy `/tmp/tokens.csv` off the router before rebooting, as `/tmp` is in RAM.)*

### Start / Stop the Captive Portal
```sh
/etc/init.d/zone-captive start
/etc/init.d/zone-captive stop
```

### Common Management Commands
```sh
zone-captive status                  # Service, clock sanity, token & device counts
zone-captive devices [active|expired|revoked]
zone-captive live-scan               # Live Wi-Fi (hostapd) + DHCP + neighbor table
zone-captive revoke <mac> --now      # Immediately revoke & disconnect a device
zone-captive extend <mac> <days>     # Stage extending a device's expiry
zone-captive reduce <mac> <days>     # Stage reducing a device's expiry
zone-captive rename <mac> "New Name" # Stage renaming a device (admin-only)
zone-captive apply                   # Commit staged RAM changes + sync firewall
zone-captive discard                 # Discard staged RAM changes
```

---

## How to Update `zone-captive`

1. Edit source files under `src/`.
2. Bump `PKG_VERSION` or `PKG_RELEASE` in `packaging/openwrt/zone-captive/Makefile`.
3. Rebuild the signed `.apk` using **any** OpenWrt 25.12+ SDK (outputs `arch: noarch`):
   ```sh
   rm -f dist/repo/zone-captive-*.apk
   ./build_apk.sh /path/to/openwrt-sdk
   ```
4. Copy `dist/repo` to the router and upgrade (your `/etc/config/zone-captive` and `/etc/zone-captive/db/` are preserved):
   ```sh
   scp -O -r dist/repo root@192.168.1.1:/tmp/zc-repo
   ssh root@192.168.1.1 "apk add --upgrade --repository /tmp/zc-repo/packages.adb zone-captive && rm -rf /tmp/zc-repo"
   ```

---

## Backup & Firmware-Upgrade Recovery

**Before flashing new firmware:**
```sh
zone-captive backup /tmp/zc-backup.tar.gz
```
Copy `/tmp/zc-backup.tar.gz` to your PC.

**After flashing new firmware:**
1. Reinstall `zone-captive` `.apk` (and `zone-captive.pem`).
2. Restore backup: `zone-captive restore /tmp/zc-backup.tar.gz`
3. Sync firewall & start: `zone-captive fw-sync && /etc/init.d/zone-captive start`
4. Verify: `zone-captive status`

---

## Troubleshooting

- **`Clock Sanity: WARNING`** — Your router's clock is unsynced or behind the last DB write. Midnight expiration is paused safely until `ntpd` syncs or the system date is corrected.
- **`UNTRUSTED signature` on `apk add`** — Ensure `dist/public-key.pem` is copied to `/etc/apk/keys/zone-captive.pem` and install via `--repository /tmp/zc-repo/packages.adb`.
- **Inspect live firewall rules**: `nft list table inet zone_captive`
- **Full cleanup (destructive)**: `zone-captive purge --confirm`
