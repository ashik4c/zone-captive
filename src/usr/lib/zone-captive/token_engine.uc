// zone-captive: Token generation, validation, activation, and calendar-day expiration engine

import * as fs from 'fs';
import * as digest from 'digest';
import * as db from 'db';

const DEFAULT_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const DEFAULT_LENGTH = 10;

export function normalize_mac(mac) {
	if (type(mac) != 'string')
		return null;
	let m = lc(trim(mac));
	if (!match(m, /^([0-9a-f]{2}:){5}[0-9a-f]{2}$/))
		return null;
	return m;
};

export function normalize_token(secret) {
	if (type(secret) != 'string')
		return null;
	let s = uc(trim(secret));
	s = replace(s, /[\s-]+/g, '');
	if (length(s) < 6 || length(s) > 64)
		return null;
	return s;
};

export function sanitize_name(name) {
	if (type(name) != 'string')
		return null;
	let s = trim(replace(name, /[\r\n\t]+/g, ' '));
	if (length(s) < 1 || length(s) > 64)
		return null;
	return s;
};

export function hash_token(secret) {
	return digest.sha256(secret);
};

// Rejection-sampled CSPRNG from /dev/urandom to avoid modulo bias
export function generate_secret(len, alphabet) {
	len = len || DEFAULT_LENGTH;
	alphabet = alphabet || DEFAULT_ALPHABET;
	let alen = length(alphabet);
	if (alen < 2 || alen > 256)
		return null;

	let limit = 256 - (256 % alen);
	let fp = fs.open('/dev/urandom', 'r');
	if (!fp)
		return null;

	let out = '';
	while (length(out) < len) {
		let chunk = fp.read(64);
		if (chunk == null || length(chunk) == 0) {
			fp.close();
			return null;
		}
		for (let i = 0; i < length(chunk) && length(out) < len; i++) {
			let b = ord(chunk, i);
			if (b < limit) {
				out += substr(alphabet, b % alen, 1);
			}
		}
	}
	fp.close();
	return out;
};

function generate_token_id() {
	let rnd = generate_secret(12, '0123456789abcdefghijklmnopqrstuvwxyz');
	return 'tok_' + (rnd || sprintf('%d', time()));
}

export function format_date(tm) {
	return sprintf('%04d-%02d-%02d', tm.year, tm.mon, tm.mday);
};

// Calendar-day expiration math in router's local timezone.
// If base_date_str ('YYYY-MM-DD') is null, starts from today's local date.
// Returns { expires_at_date: 'YYYY-MM-DD', expires_at_ts: <epoch at 00:00:00 local> }
export function calc_expiry(now_ts, days, base_date_str) {
	let base_tm;
	if (base_date_str) {
		let m = match(base_date_str, /^(\d{4})-(\d{2})-(\d{2})$/);
		if (!m) return null;
		base_tm = {
			year: int(m[1]),
			mon: int(m[2]),
			mday: int(m[3]),
			hour: 12,
			min: 0,
			sec: 0
		};
	} else {
		let cur = localtime(now_ts || time());
		base_tm = {
			year: cur.year,
			mon: cur.mon,
			mday: cur.mday,
			hour: 12,
			min: 0,
			sec: 0
		};
	}

	// Step forward by `days` calendar days at noon to avoid DST edge cases, then snap to 00:00:00
	let noon_target = timelocal({
		year: base_tm.year,
		mon: base_tm.mon,
		mday: base_tm.mday + days,
		hour: 12,
		min: 0,
		sec: 0
	});
	let target_tm = localtime(noon_target);
	let midnight_ts = timelocal({
		year: target_tm.year,
		mon: target_tm.mon,
		mday: target_tm.mday,
		hour: 0,
		min: 0,
		sec: 0
	});

	return {
		expires_at_date: format_date(target_tm),
		expires_at_ts: midnight_ts
	};
};

// Generate mixed-duration token batches.
// specs: [ { qty: 10, days: 5 }, ... ]
// opts: { stage: true|false, length: 10, alphabet: '...', now_ts: ... }
export function generate_batch(specs, opts) {
	opts = opts || {};
	let stage_only = (opts.stage !== false);
	let tok_len = opts.length || DEFAULT_LENGTH;
	let alphabet = opts.alphabet || DEFAULT_ALPHABET;
	let now_ts = opts.now_ts || time();

	if (type(specs) != 'array' || length(specs) == 0)
		return { ok: false, error: 'empty_specs' };

	for (let s in specs) {
		if (!s.qty || s.qty < 1 || !s.days || s.days < 1)
			return { ok: false, error: 'invalid_spec' };
	}

	let tm = localtime(now_ts);
	let batch_id = sprintf('batch_%04d%02d%02d_%02d%02d%02d',
		tm.year, tm.mon, tm.mday, tm.hour, tm.min, tm.sec);

	return db.with_lock(function(p) {
		let data = stage_only ? db.load_staged_or_live(p) : db.load_live(p);
		if (!data)
			return { ok: false, error: 'db_load_failed' };

		let created = [];
		for (let s in specs) {
			for (let i = 0; i < s.qty; i++) {
				let secret = null;
				let h = null;
				let tries = 0;
				while (tries < 10) {
					secret = generate_secret(tok_len, alphabet);
					if (!secret)
						return { ok: false, error: 'csprng_failed' };
					h = hash_token(secret);
					if (!exists(data.tokens.tokens, h))
						break;
					tries++;
				}
				if (exists(data.tokens.tokens, h))
					return { ok: false, error: 'collision_retry_exceeded' };

				let tok_id = generate_token_id();
				data.tokens.tokens[h] = {
					id: tok_id,
					days: s.days,
					created_at: now_ts,
					batch_id: batch_id
				};
				push(created, {
					id: tok_id,
					secret: secret,
					days: s.days,
					batch_id: batch_id,
					created_at: now_ts
				});
			}
		}

		let save_res = stage_only ? db.save_staged(data, p) : db.commit_live(data, p);
		if (!save_res.ok)
			return save_res;

		return {
			ok: true,
			batch_id: batch_id,
			staged: stage_only,
			count: length(created),
			tokens: created
		};
	});
};

// Activate a token for a MAC address.
// Policy:
// - 1 token = 1 use by any MAC; token is deleted immediately upon activation.
// - Unregistered MAC (Case A): requires `name`.
// - Existing MAC (Case B): keeps existing `name`; if ACTIVE and non-expired, extends expiry by token days.
export function activate_token(mac_raw, secret_raw, name_raw, now_ts) {
	now_ts = now_ts || time();
	let mac = normalize_mac(mac_raw);
	if (!mac)
		return { ok: false, error: 'invalid_mac' };

	let secret = normalize_token(secret_raw);
	if (!secret)
		return { ok: false, error: 'invalid_token' };

	let h = hash_token(secret);

	return db.with_lock(function(p) {
		let data = db.load_live(p);
		if (!data)
			return { ok: false, error: 'db_load_failed' };

		let tok = data.tokens.tokens[h];
		if (!tok)
			return { ok: false, error: 'invalid_token' };

		let dev = data.devices.devices[mac];
		let extended = false;
		let exp;
		let dev_name;

		if (!dev) {
			dev_name = sanitize_name(name_raw);
			if (!dev_name)
				return { ok: false, error: 'name_required' };
			exp = calc_expiry(now_ts, tok.days, null);
		} else {
			dev_name = dev.name;
			if (dev.state == 'ACTIVE' && dev.expires_at_ts && now_ts < dev.expires_at_ts) {
				// Non-expired active device: extend existing expiration date
				exp = calc_expiry(now_ts, tok.days, dev.expires_at_date);
				extended = true;
			} else {
				exp = calc_expiry(now_ts, tok.days, null);
			}
		}

		if (!exp)
			return { ok: false, error: 'expiry_calc_failed' };

		// Delete token immediately so it can never be reused
		delete data.tokens.tokens[h];

		data.devices.devices[mac] = {
			mac: mac,
			name: dev_name,
			state: 'ACTIVE',
			activated_at: dev ? (dev.activated_at || now_ts) : now_ts,
			expires_at_date: exp.expires_at_date,
			expires_at_ts: exp.expires_at_ts,
			total_days_granted: (dev ? (dev.total_days_granted || 0) : 0) + tok.days,
			last_token_id: tok.id,
			updated_at: now_ts
		};

		let res = db.commit_live(data, p);
		if (!res.ok)
			return res;

		// Keep staged view consistent if admin has staged changes pending
		if (db.has_staged(p)) {
			let staged = db.load_staged_or_live(p);
			if (staged) {
				delete staged.tokens.tokens[h];
				staged.devices.devices[mac] = data.devices.devices[mac];
				db.save_staged(staged, p);
			}
		}

		return {
			ok: true,
			mac: mac,
			name: dev_name,
			state: 'ACTIVE',
			extended: extended,
			days_added: tok.days,
			expires_at_date: exp.expires_at_date,
			expires_at_ts: exp.expires_at_ts
		};
	});
};

// Idempotent expiration sweep: marks ACTIVE devices with now_ts >= expires_at_ts as EXPIRED.
export function expire_due_devices(now_ts) {
	now_ts = now_ts || time();
	return db.with_lock(function(p) {
		let data = db.load_live(p);
		if (!data)
			return { ok: false, error: 'db_load_failed' };

		let expired_macs = [];
		for (let mac, dev in data.devices.devices) {
			if (dev.state == 'ACTIVE' && dev.expires_at_ts != null && now_ts >= dev.expires_at_ts) {
				dev.state = 'EXPIRED';
				dev.updated_at = now_ts;
				push(expired_macs, mac);
			}
		}

		if (length(expired_macs) > 0) {
			data.meta.last_expiration_date = format_date(localtime(now_ts));
			let res = db.commit_live(data, p);
			if (!res.ok) return res;

			if (db.has_staged(p)) {
				let staged = db.load_staged_or_live(p);
				if (staged) {
					for (let m in expired_macs) {
						if (staged.devices.devices[m])
							staged.devices.devices[m] = data.devices.devices[m];
					}
					db.save_staged(staged, p);
				}
			}
		}

		return { ok: true, expired: expired_macs, count: length(expired_macs) };
	});
};

export function revoke_device(mac_raw, now_ts, stage_only) {
	now_ts = now_ts || time();
	stage_only = (stage_only !== false);
	let mac = normalize_mac(mac_raw);
	if (!mac) return { ok: false, error: 'invalid_mac' };

	return db.with_lock(function(p) {
		let data = stage_only ? db.load_staged_or_live(p) : db.load_live(p);
		if (!data) return { ok: false, error: 'db_load_failed' };
		let dev = data.devices.devices[mac];
		if (!dev) return { ok: false, error: 'device_not_found' };

		dev.state = 'REVOKED';
		dev.updated_at = now_ts;
		let res = stage_only ? db.save_staged(data, p) : db.commit_live(data, p);
		if (!res.ok) return res;
		return { ok: true, mac: mac, state: 'REVOKED', staged: stage_only };
	});
};

export function extend_device(mac_raw, days, now_ts, stage_only) {
	now_ts = now_ts || time();
	stage_only = (stage_only !== false);
	let mac = normalize_mac(mac_raw);
	if (!mac) return { ok: false, error: 'invalid_mac' };
	if (!days || days < 1) return { ok: false, error: 'invalid_days' };

	return db.with_lock(function(p) {
		let data = stage_only ? db.load_staged_or_live(p) : db.load_live(p);
		if (!data) return { ok: false, error: 'db_load_failed' };
		let dev = data.devices.devices[mac];
		if (!dev) return { ok: false, error: 'device_not_found' };

		let base = (dev.state == 'ACTIVE' && dev.expires_at_ts && now_ts < dev.expires_at_ts)
			? dev.expires_at_date
			: null;
		let exp = calc_expiry(now_ts, days, base);
		if (!exp) return { ok: false, error: 'expiry_calc_failed' };

		dev.state = 'ACTIVE';
		dev.expires_at_date = exp.expires_at_date;
		dev.expires_at_ts = exp.expires_at_ts;
		dev.total_days_granted = (dev.total_days_granted || 0) + days;
		dev.updated_at = now_ts;

		let res = stage_only ? db.save_staged(data, p) : db.commit_live(data, p);
		if (!res.ok) return res;
		return {
			ok: true,
			mac: mac,
			state: 'ACTIVE',
			expires_at_date: exp.expires_at_date,
			staged: stage_only
		};
	});
};

// Admin reduce days from an active device (expires immediately if <= now_ts)
export function reduce_device(mac_raw, days, now_ts, stage_only) {
	now_ts = now_ts || time();
	stage_only = (stage_only !== false);
	let mac = normalize_mac(mac_raw);
	if (!mac) return { ok: false, error: 'invalid_mac' };
	if (!days || days < 1) return { ok: false, error: 'invalid_days' };

	return db.with_lock(function(p) {
		let data = stage_only ? db.load_staged_or_live(p) : db.load_live(p);
		if (!data) return { ok: false, error: 'db_load_failed' };
		let dev = data.devices.devices[mac];
		if (!dev) return { ok: false, error: 'device_not_found' };
		if (dev.state != 'ACTIVE' || !dev.expires_at_date)
			return { ok: false, error: 'device_not_active' };

		let exp = calc_expiry(now_ts, -days, dev.expires_at_date);
		if (!exp) return { ok: false, error: 'expiry_calc_failed' };

		dev.expires_at_date = exp.expires_at_date;
		dev.expires_at_ts = exp.expires_at_ts;
		dev.total_days_granted = max(0, (dev.total_days_granted || 0) - days);
		dev.state = (now_ts >= exp.expires_at_ts) ? 'EXPIRED' : 'ACTIVE';
		dev.updated_at = now_ts;

		let res = stage_only ? db.save_staged(data, p) : db.commit_live(data, p);
		if (!res.ok) return res;
		return {
			ok: true,
			mac: mac,
			state: dev.state,
			expires_at_date: exp.expires_at_date,
			staged: stage_only
		};
	});
};

// Admin direct grant without a token (staged in RAM by default)
export function grant_device(mac_raw, name_raw, days, now_ts, stage_only) {
	now_ts = now_ts || time();
	stage_only = (stage_only !== false);
	let mac = normalize_mac(mac_raw);
	if (!mac) return { ok: false, error: 'invalid_mac' };
	let name = sanitize_name(name_raw);
	if (!name) return { ok: false, error: 'name_required' };
	if (!days || days < 1) return { ok: false, error: 'invalid_days' };

	return db.with_lock(function(p) {
		let data = stage_only ? db.load_staged_or_live(p) : db.load_live(p);
		if (!data) return { ok: false, error: 'db_load_failed' };

		let dev = data.devices.devices[mac];
		let base = (dev && dev.state == 'ACTIVE' && dev.expires_at_ts && now_ts < dev.expires_at_ts)
			? dev.expires_at_date
			: null;
		let exp = calc_expiry(now_ts, days, base);
		if (!exp) return { ok: false, error: 'expiry_calc_failed' };

		data.devices.devices[mac] = {
			mac: mac,
			name: name,
			state: 'ACTIVE',
			activated_at: dev ? (dev.activated_at || now_ts) : now_ts,
			expires_at_date: exp.expires_at_date,
			expires_at_ts: exp.expires_at_ts,
			total_days_granted: (dev ? (dev.total_days_granted || 0) : 0) + days,
			last_token_id: 'admin_direct',
			updated_at: now_ts
		};

		let res = stage_only ? db.save_staged(data, p) : db.commit_live(data, p);
		if (!res.ok) return res;
		return {
			ok: true,
			mac: mac,
			name: name,
			state: 'ACTIVE',
			expires_at_date: exp.expires_at_date,
			staged: stage_only
		};
	});
};

export function rename_device(mac_raw, new_name_raw, now_ts, stage_only) {
	now_ts = now_ts || time();
	stage_only = (stage_only !== false);
	let mac = normalize_mac(mac_raw);
	if (!mac) return { ok: false, error: 'invalid_mac' };
	let name = sanitize_name(new_name_raw);
	if (!name) return { ok: false, error: 'invalid_name' };

	return db.with_lock(function(p) {
		let data = stage_only ? db.load_staged_or_live(p) : db.load_live(p);
		if (!data) return { ok: false, error: 'db_load_failed' };
		let dev = data.devices.devices[mac];
		if (!dev) return { ok: false, error: 'device_not_found' };

		dev.name = name;
		dev.updated_at = now_ts;
		let res = stage_only ? db.save_staged(data, p) : db.commit_live(data, p);
		if (!res.ok) return res;
		return { ok: true, mac: mac, name: name, staged: stage_only };
	});
};

// List all unused GENERATED tokens (comparing live vs staged)
export function list_tokens() {
	let live = db.load_live();
	let staged = db.load_staged_or_live();
	if (!staged || !staged.tokens || !staged.tokens.tokens)
		return [];
	let live_toks = (live && live.tokens && live.tokens.tokens) ? live.tokens.tokens : {};
	let out = [];
	for (let h, t in staged.tokens.tokens) {
		push(out, {
			id: t.id,
			days: t.days,
			batch_id: t.batch_id,
			created_at: t.created_at,
			in_flash: exists(live_toks, h)
		});
	}
	return out;
};

// Delete a single unused token by token ID (staged in RAM by default)
export function delete_token(tok_id, stage_only) {
	stage_only = (stage_only !== false);
	if (!tok_id || tok_id == '') return { ok: false, error: 'invalid_token_id' };

	return db.with_lock(function(p) {
		let data = stage_only ? db.load_staged_or_live(p) : db.load_live(p);
		if (!data) return { ok: false, error: 'db_load_failed' };

		let target_hash = null;
		for (let h, t in data.tokens.tokens) {
			if (t.id == tok_id) {
				target_hash = h;
				break;
			}
		}
		if (!target_hash) return { ok: false, error: 'token_not_found' };

		delete data.tokens.tokens[target_hash];
		let res = stage_only ? db.save_staged(data, p) : db.commit_live(data, p);
		if (!res.ok) return res;
		return { ok: true, id: tok_id, staged: stage_only };
	});
};

// Delete all unused tokens in a batch by batch_id (staged in RAM by default)
export function delete_batch(batch_id, stage_only) {
	stage_only = (stage_only !== false);
	if (!batch_id || batch_id == '') return { ok: false, error: 'invalid_batch_id' };

	return db.with_lock(function(p) {
		let data = stage_only ? db.load_staged_or_live(p) : db.load_live(p);
		if (!data) return { ok: false, error: 'db_load_failed' };

		let removed = 0;
		for (let h in keys(data.tokens.tokens)) {
			if (data.tokens.tokens[h].batch_id == batch_id) {
				delete data.tokens.tokens[h];
				removed++;
			}
		}
		if (removed == 0) return { ok: false, error: 'batch_not_found' };

		let res = stage_only ? db.save_staged(data, p) : db.commit_live(data, p);
		if (!res.ok) return res;
		return { ok: true, batch_id: batch_id, removed: removed, staged: stage_only };
	});
};
