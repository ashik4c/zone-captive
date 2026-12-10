# zone-captive — System Architecture (Phase 1)

## 1. Target Platform & Runtime Stack

Verified against target router (`cudy,wr3000s-v1`, `mediatek/filogic`, `aarch64_cortex-a53`):
- **Firmware**: OpenWrt `25.12.6` (Kernel `6.12.112`)
- **Package Manager**: `apk-tools 3.0.5` (`aarch64`)
- **Runtime**: `ucode` (with `fs`, `ubus`, `uci`, `digest`, `html`, `log`, `math`, `nl80211`, `rtnl`, `uloop`) + POSIX `ash`
- **Web Server**: Dedicated `uhttpd` instance (isolated port, e.g., `8080`, separate from LuCI on `80`/`443`)
- **Firewall**: `firewall4` (`fw4`) + `nftables-json 1.1.6`
- **Storage**: UBIFS `/overlay` (28.7 MB free), `tmpfs` `/tmp` & `/var/run` (117 MB)

---

## 2. Filesystem Layout & Data Separation

| Category | Path | Storage Type | Upgrade / `apk del` Behavior |
| :--- | :--- | :--- | :--- |
| **Executables & CLI** | `/usr/bin/token_gen.sh`, `/usr/bin/zone-captive` | Flash (`/overlay`) | Replaced on upgrade; removed on `apk del` |
| **Core Modules** | `/usr/lib/zone-captive/*.uc` | Flash (`/overlay`) | Replaced on upgrade; removed on `apk del` |
| **Portal Web UI & CGI** | `/www/zone-captive/` | Flash (`/overlay`) | Replaced on upgrade; removed on `apk del` |
| **Firewall Include** | `/usr/share/nftables.d/ruleset-post/90-zone-captive.nft` | Flash (`/overlay`) | Replaced on upgrade; removed on `apk del` |
| **Service & Cron** | `/etc/init.d/zone-captive`, `/etc/hotplug.d/` | Flash (`/overlay`) | Replaced on upgrade; removed on `apk del` |
| **User Configuration** | `/etc/config/zone-captive` | Flash (`/overlay`) | Marked `conffile`; **preserved** on upgrade & `apk del` |
| **Persistent Database** | `/etc/zone-captive/db/` | Flash (`/overlay`) | **Never** touched by APK upgrade or `apk del` |
| **Backups** | `/etc/zone-captive/backups/` | Flash (`/overlay`) | **Never** touched by APK upgrade or `apk del` |
| **RAM Working & Staging** | `/var/run/zone-captive/` | `tmpfs` (RAM) | Ephemeral; rebuilt on boot from `/etc/zone-captive/db/` |

Destructive cleanup requires an explicit `zone-captive purge` command.

---

## 3. RAM-Staged Flash-Wear Reduction Model

To minimize UBIFS erase/write cycles:
1. **Working State in RAM**: On startup, `zone-captive` loads persistent DB files into `/var/run/zone-captive/live/` (`tmpfs`).
2. **Admin Staging**: All admin actions (batch token generation, revocations, extensions, device name edits, config edits) modify `/var/run/zone-captive/staged/` in RAM only.
3. **Single Atomic Commit on Apply**: When the admin runs `zone-captive apply` (or clicks **Apply** in the Admin UI):
   - Staged data is validated.
   - A single `flock`-protected write serializes the updated DB files to `/etc/zone-captive/db/*.tmp`, calls `fsync()`, and atomically `rename()`s them into place.
   - `fw_manager` updates live `nftables` sets.
4. **Client Activations**: When a user activates a token on the portal, the token is deleted from the active token pool and the device's `ACTIVE` record is persisted atomically in one transaction so power loss cannot resurrect a spent token or lose an activation.
5. **Ephemeral Telemetry**: `hostapd` client lists, IP↔MAC neighbor mappings, and portal rate-limit counters live exclusively in `/var/run/zone-captive/` (`tmpfs`) and are never written to flash.

---

## 4. Module Boundaries & Ownership

```
                    +-----------------------+
                    |   CLI / Admin UI      |
                    | token_gen.sh          |
                    | zone-captive (CLI)    |
                    +-----------+-----------+
                                |
          +---------------------+---------------------+
          |                     |                     |
          v                     v                     v
+-------------------+ +-------------------+ +-------------------+
|  config_manager   | |   token_engine    | |  backup_manager   |
| (UCI validation)  | | (CSPRNG, hash,    | | (tar+sha256,      |
+---------+---------+ |  lifecycle, days) | |  versioned)       |
          |           +---------+---------+ +-------------------+
          |                     |
          |                     v
          |           +-------------------+
          |           |        db         | <--- Exclusive owner of
          |           | (flock + atomic   |      /etc/zone-captive/db/
          |           |  JSON store)      |      & staged RAM state
          |           +---------+---------+
          |                     ^
          v                     |
+-------------------+ +---------+---------+ +-------------------+
|  device_manager   | |   auth_engine     | | expiration_mgr    |
| (ubus hostapd +   | | (rate limit,      | | (00:00 cron +     |
|  dnsmasq + neigh) | |  Case A / Case B) | |  boot reconcile)  |
+---------+---------+ +---------+---------+ +---------+---------+
          |                     |                     |
          +---------------------+---------------------+
                                |
                                v
                    +-----------------------+
                    |   access_controller   |
                    +-----------+-----------+
                                |
                                v
                    +-----------------------+
                    |      fw_manager       |
                    | (nftables inet table  |
                    |  & dynamic MAC sets)  |
                    +-----------------------+
```

**Single-Writer Rule**: Only `db.uc` reads/writes `/etc/zone-captive/db/` under an exclusive `flock` on `/var/run/zone-captive/db.lock`. No other module writes DB files directly.

---

## 5. Device Detection Strategy

1. **Event-Driven (`ubus` + `dhcp-script`)**:
   - `zone-captive` daemon (`procd` + `ucode` `uloop`) subscribes to `hostapd.phy0-ap0` and `hostapd.phy1-ap0` `ubus` events (`sta-authorized`, `disassoc`, `deauth`).
   - Optional `dnsmasq` `dhcp-script` / `hotplug.d/dhcp` notifies on IPv4 lease `add`/`old`/`del`.
2. **Multi-Source Reconciliation**:
   - On startup, Wi-Fi restart, or `fw4` reload, `device_manager` queries:
     - `ubus call hostapd.<iface> get_clients` (authoritative L2 Wi-Fi association list)
     - `/tmp/dhcp.leases` and `/tmp/odhcpd.leases`
     - `ip -4 neigh` / `ip -6 neigh` (via `ucode-mod-rtnl`)
   - A client associated in `hostapd` without an IP yet is tracked as `ASSOCIATED_NO_IP` and remains blocked until authenticated and IP-resolved.
   - Absence from ARP/NDP alone does **not** mark a client offline if `hostapd` still reports `authorized: true`.

---

## 6. Firewall4 & `nftables` Integration (with `flow_offloading='1'`)

Target router has `firewall.@defaults[0].flow_offloading='1'`.

1. **Isolated Table**: `inet zone_captive` (created via `/usr/share/nftables.d/ruleset-post/90-zone-captive.nft`), never touching `fw4` base rules or flushing `inet fw4`.
2. **Dynamic Sets**:
   - `allowed_macs` (`type ether_addr`) — populated from `ACTIVE` non-expired devices in `db`.
3. **Priority & Flow-Offloading Bypass Prevention**:
   - `chain forward_filter` hooks `filter` at `priority filter - 5` (runs **before** `fw4`'s `forward` chain and `flow offload @ft`).
   - For traffic entering from captive LAN/bridge interfaces (`iifname "br-lan"`) and not destined to local router:
     - If `ether saddr @allowed_macs`: `accept` (allows normal `fw4` forwarding & offloading).
     - Otherwise: `drop` (blocks both IPv4 and IPv6, including any already-established or previously offloaded flows, because `priority filter - 5` evaluates before `flow offload` / `ct state established,related`).
   - Additionally, `chain prerouting_portal` (`type nat hook prerouting priority dstnat - 5`) redirects unauthorized HTTP port `80` traffic (`ether saddr != @allowed_macs tcp dport 80`) to the local Captive Portal `uhttpd` port (e.g., `192.168.1.1:8080`), while leaving router admin (`192.168.1.1:80/443`) and DNS (`port 53` to `192.168.1.1` / AdGuardHome `#91`) untouched.
4. **Reload Resilience**: Because the ruleset lives in `/usr/share/nftables.d/ruleset-post/`, `fw4 reload` / `fw4 restart` automatically recreates `inet zone_captive`, and a `hotplug.d` / `procd` trigger immediately repopulates `@allowed_macs` from `db`.

---

## 7. APK Package Structure

Built with the **OpenWrt 25.12 SDK** (`mediatek/filogic`, `aarch64_cortex-a53`) as a signed `.apk`:
- `Package: zone-captive`
- `Depends: +ucode +ucode-mod-fs +ucode-mod-ubus +ucode-mod-uci +ucode-mod-digest +ucode-mod-html +ucode-mod-log +ucode-mod-math +ucode-mod-rtnl +ucode-mod-uloop +uhttpd +firewall4 +nftables-json`
- `conffiles`: `/etc/config/zone-captive`
- Upgrade/Removal scripts:
  - `postinst`: Run `zone-captive db migrate`, reload `fw4` & `zone-captive` service.
  - `prerm`: Stop `zone-captive` service; **preserve** `/etc/config/zone-captive` and `/etc/zone-captive/`.
