// zone-captive: Expiration Manager
// Handles 00:00 daily expiration and boot-time missed-expiration reconciliation
// with clock/timezone sanity verification.

import * as fs from 'fs';
import * as log from 'log';
import * as db from 'db';
import * as te from 'token_engine';
import * as ac from 'access_controller';

const MIN_PLAUSIBLE_YEAR = 2026;

export function check_clock_sanity(cfg, now_ts) {
	now_ts = now_ts || time();
	let tz = trim(fs.readfile('/etc/TZ') || '');
	if (tz == '')
		return { ok: false, reason: 'missing_tz' };

	let tm = localtime(now_ts);
	if (!tm || tm.year < MIN_PLAUSIBLE_YEAR)
		return { ok: false, reason: 'clock_pre_epoch_or_old' };

	let live = db.load_live();
	if (live && live.meta && live.meta.updated_at && now_ts < live.meta.updated_at - 300) {
		// System clock is behind last known persisted timestamp by > 5 minutes (likely unsynced RTC)
		return { ok: false, reason: 'clock_behind_last_db_write' };
	}

	return { ok: true, tz: tz, local_date: te.format_date(tm) };
};

// Idempotent expiration check. Safe to call at 00:00 cron and on service startup.
export function run_expiration(cfg, now_ts, force) {
	now_ts = now_ts || time();
	if (!force) {
		let clk = check_clock_sanity(cfg, now_ts);
		if (!clk.ok) {
			log.syslog(log.LOG_WARNING, sprintf('zone-captive: pausing expiration check (%s)', clk.reason));
			return { ok: false, paused: true, reason: clk.reason };
		}
	}

	let res = te.expire_due_devices(now_ts);
	if (!res.ok)
		return res;

	for (let mac in res.expired) {
		ac.revoke_mac(mac);
		log.syslog(log.LOG_INFO, sprintf('zone-captive: expired and revoked %s', mac));
	}

	return res;
};
