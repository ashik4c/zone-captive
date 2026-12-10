# zone-captive — Configuration & CLI Specification (Phase 1)

## 1. UCI Configuration (`/etc/config/zone-captive`)

```text
config global 'main'
	option enabled '1'
	option portal_name 'Zone Captive Wi-Fi'
	option portal_port '8080'
	option lan_interface 'lan'
	list wireless_ifaces 'phy0-ap0'
	list wireless_ifaces 'phy1-ap0'
	option token_length '10'
	option token_alphabet 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'
	option allowed_durations '5 15 30'
	option auth_rate_limit '5'
	option auth_rate_window '60'
	option require_ntp_sync '1'
	option log_level 'info'
	option backup_dir '/etc/zone-captive/backups'
```

- Every change to `/etc/config/zone-captive` is validated by `config_manager` before `fw_manager` or `uhttpd` reloads. Invalid config aborts safely without leaving an open or broken firewall state.

---

## 2. `token_gen.sh` CLI Specification

Generates cryptographically random tokens from `/dev/urandom`, stages them in RAM (`/var/run/zone-captive/staged/`), and exports CSV + summary table.

### Syntax
```sh
token_gen.sh [--stage | --commit] [--csv <path>] [--prefix <str>] <qty>:<days> [<qty>:<days> ...]
```

### Examples
Generate 10×5-day, 20×15-day, and 50×30-day tokens in one operation (staged in RAM, then committed with `zone-captive apply` or `--commit`):
```sh
token_gen.sh --stage --csv /tmp/batch_dec08.csv 10:5 20:15 50:30
zone-captive apply
```
Or stage + commit in one atomic flash write at the end:
```sh
token_gen.sh --commit --csv /tmp/batch_dec08.csv 10:5 20:15 50:30
```

### Output
- Terminal summary table (batch ID, counts per duration, CSV path, staged vs committed status).
- CSV columns: `token_id,token_secret,days,batch_id,created_at`
- Token secrets are **never** written to `syslog` or `zone-captive` log files.

---

## 3. `zone-captive` Management CLI

| Command | Description |
| :--- | :--- |
| `zone-captive status` | Show service state, clock/TZ validity, staged changes count, active/expired/revoked device counts, and unused token count. |
| `zone-captive stage-list` | Inspect pending RAM-staged changes (tokens, revocations, extensions, name edits). |
| `zone-captive apply` | Validate and atomically commit all RAM-staged changes to flash + update `nftables`. |
| `zone-captive discard` | Discard RAM-staged changes without touching flash. |
| `zone-captive devices [active\|expired\|revoked]` | List device records (MAC, Name, state, expiry date). |
| `zone-captive revoke <mac>` | Stage device revocation (or `--now` to apply immediately) and drop from `nftables`. |
| `zone-captive extend <mac> <days>` | Stage extending a device's expiration by `<days>` calendar days. |
| `zone-captive rename <mac> "<name>"` | Admin-only rename of a device's stored Name. |
| `zone-captive expire-run` | Run idempotent expiration check (used by `00:00` cron and boot reconciliation). |
| `zone-captive backup [path]` | Create a versioned, checksummed backup archive. |
| `zone-captive restore <archive>` | Validate checksums/version and restore config + DB safely. |
| `zone-captive purge --confirm` | Explicit destructive removal of persistent DB, backups, and config. |
