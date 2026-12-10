# zone-captive — Data Model & Token Lifecycle (Phase 1)

## 1. Storage Format Choice

Because `sqlite3` is not installed in `/rom` on the target router and UBIFS flash wear must be minimized:
- **Format**: Versioned JSON files (`tokens.json`, `devices.json`, `meta.json`) managed exclusively by `db.uc`.
- **Concurrency & Power-Loss Safety**:
  - Exclusive `flock` on `/var/run/zone-captive/db.lock`.
  - Atomic write protocol: serialize to `<file>.tmp` → `fsync()` → `rename()` over target file.
- **Flash-Wear Optimization**:
  - Admin mutations (token batch generation, revocations, extensions, name edits) are staged in `/var/run/zone-captive/staged/` (`tmpfs`) and written to `/etc/zone-captive/db/` in **one atomic commit** on `zone-captive apply`.

---

## 2. Database Files & Schemas (`/etc/zone-captive/db/`)

### `meta.json`
```json
{
  "schema_version": 1,
  "last_expiration_date": "2026-12-08",
  "updated_at": 1796706000
}
```

### `tokens.json` (Unused `GENERATED` Tokens Only)
Plaintext token secrets are **never** stored on flash; only the SHA-256 hash (`ucode-mod-digest`) is stored.
```json
{
  "schema_version": 1,
  "tokens": {
    "<sha256_hex>": {
      "id": "tok_01J...",
      "days": 15,
      "created_at": 1796706000,
      "batch_id": "batch_20261208_1100"
    }
  }
}
```
- **Instant Deletion Policy**: Upon successful activation by any MAC, the entry `<sha256_hex>` is **immediately deleted** from `tokens.json` so it can never be reused.

### `devices.json` (Persistent Device Access & Audit Records)
```json
{
  "schema_version": 1,
  "devices": {
    "aa:bb:cc:dd:ee:ff": {
      "mac": "aa:bb:cc:dd:ee:ff",
      "name": "Guest Phone",
      "state": "ACTIVE",
      "activated_at": 1796706100,
      "expires_at_date": "2026-12-23",
      "expires_at_ts": 1797962400,
      "total_days_granted": 15,
      "last_token_id": "tok_01J...",
      "updated_at": 1796706100
    }
  }
}
```

---

## 3. Token & Device Lifecycle

### Token States
1. **`GENERATED`**: Exists in `tokens.json` (hashed). Has **no** running expiration clock.
2. **Consumed (Deleted)**: Immediately removed from `tokens.json` upon first valid activation.

### Device States
1. **Unregistered** (MAC not in `devices.json`):
   - Portal shows **Case A**: `Name` + `Token` required.
   - Blocked from internet.
2. **`ACTIVE`**:
   - Has `expires_at_date` > today (or `now < expires_at_ts` in router local timezone).
   - Included in `nftables` `@allowed_macs` set.
   - **Extension Rule**: If an `ACTIVE` device submits another valid `GENERATED` token of `D` days, `expires_at_date` is extended by `D` calendar days (`expires_at_date + D days`, `expires_at_ts` recalculated to `00:00` local time of the new expiry date), and the token is immediately deleted.
3. **`EXPIRED`**:
   - Set when `now >= expires_at_ts` (00:00 local router time of `expires_at_date`).
   - Removed from `@allowed_macs`; record remains in `devices.json` for audit & Case B UX.
   - Portal shows **Case B**: `Token` only (Name is preserved).
4. **`REVOKED`**:
   - Set by admin (`zone-captive revoke <mac>`).
   - Immediately removed from `@allowed_macs`; record remains in `devices.json`.
   - Portal shows **Case B** (or admin can delete/unblock as needed).

---

## 4. Calendar-Day Expiration Math (Local Timezone)

- Uses router local timezone (`/etc/TZ`, e.g., `<+06>-6` for `Asia/Dhaka`).
- **Formula**:
  - Activation on local calendar date `Y-M-D` with duration `N` days:
  - Validity days: `N` calendar days starting `Y-M-D` (inclusive).
  - Expiration timestamp: `00:00:00` local time on `(Y-M-D) + N days`.
  - Example: `N = 5`, activated `Dec 10` → valid `Dec 10–14` → expires `Dec 15 00:00:00` local time.
- **Extension Formula** (when `ACTIVE` device redeems a second token of `M` days):
  - New expiration date = `current expires_at_date + M days` at `00:00:00` local time.
- **Clock Sanity Gate**:
  - Before running expiration, `expiration_manager` checks:
    1. `/etc/TZ` is non-empty and matches UCI `system.@system[0].timezone`.
    2. System clock is plausible (e.g., year >= build/anchor year and NTP synced or monotonic check against `meta.json` `updated_at`).
  - If invalid/unsynced, expiration is **paused** and a warning is logged (`syslog` + Admin UI banner) rather than falsely expiring tokens.

---

## 5. Schema Migration & Versioned Backup Format

- **Migrations**: `zone-captive db migrate` checks `meta.json` `schema_version` on package upgrade and transforms JSON structures in-place atomically if `schema_version < CURRENT_VERSION`.
- **Backup Archive**: `zone-captive-backup-<hostname>-<YYYYMMDD-HHMMSS>.tar.gz` containing:
  - `manifest.json` (`backup_version`, `package_version`, `schema_version`, `sha256` checksums of all included files)
  - `etc/config/zone-captive`
  - `etc/zone-captive/db/meta.json`, `tokens.json`, `devices.json`
