// zone-captive: Atomic JSON database & RAM-staging manager
// Exclusive owner of /etc/zone-captive/db/ and /var/run/zone-captive/staged/

import * as fs from 'fs';

const SCHEMA_VERSION = 1;

function get_paths() {
	let db_dir = getenv('ZC_DB_DIR') || '/etc/zone-captive/db';
	let stage_dir = getenv('ZC_STAGE_DIR') || '/var/run/zone-captive/staged';
	let lock_file = getenv('ZC_LOCK_FILE') || '/var/run/zone-captive/db.lock';
	return { db_dir, stage_dir, lock_file };
}

function mkdir_p(path) {
	if (fs.access(path, 'f'))
		return true;
	let parts = split(path, '/');
	let cur = (substr(path, 0, 1) == '/') ? '' : '.';
	for (let p in parts) {
		if (p == '') continue;
		cur = cur + '/' + p;
		if (!fs.access(cur, 'f')) {
			fs.mkdir(cur, 0700);
		}
	}
	return fs.access(path, 'f');
}

function empty_meta(now_ts) {
	return {
		schema_version: SCHEMA_VERSION,
		last_expiration_date: null,
		updated_at: now_ts || time()
	};
}

function empty_tokens() {
	return {
		schema_version: SCHEMA_VERSION,
		tokens: {}
	};
}

function empty_devices() {
	return {
		schema_version: SCHEMA_VERSION,
		devices: {}
	};
}

function read_json_file(path, fallback) {
	let raw = fs.readfile(path);
	if (raw == null)
		return fallback;
	let parsed = null;
	try {
		parsed = json(raw);
	} catch (e) {
		return null;
	}
	if (type(parsed) != 'object')
		return null;
	return parsed;
}

function atomic_write_json(path, obj, mode) {
	let tmp = path + '.tmp.' + sprintf('%d', time());
	let fp = fs.open(tmp, 'w', mode || 0600);
	if (!fp)
		return { ok: false, error: 'open_failed: ' + (fs.error() || path) };

	let payload = sprintf('%.2J\n', obj);
	let n = fp.write(payload);
	let fl = fp.flush();
	fp.close();

	if (n == null || !fl) {
		fs.unlink(tmp);
		return { ok: false, error: 'write_failed' };
	}
	if (!fs.rename(tmp, path)) {
		fs.unlink(tmp);
		return { ok: false, error: 'rename_failed: ' + (fs.error() || path) };
	}
	return { ok: true };
}

export function ensure_dirs() {
	let p = get_paths();
	mkdir_p(p.db_dir);
	mkdir_p(p.stage_dir);
	let lock_parent = fs.dirname(p.lock_file);
	mkdir_p(lock_parent);
	return p;
};

export function with_lock(fn) {
	let p = ensure_dirs();
	let fp = fs.open(p.lock_file, 'w', 0600);
	if (!fp)
		return { ok: false, error: 'lock_open_failed' };
	if (!fp.lock('x')) {
		fp.close();
		return { ok: false, error: 'flock_failed' };
	}
	let res = null;
	let err = null;
	try {
		res = fn(p);
	} catch (e) {
		err = e;
	}
	fp.lock('u');
	fp.close();
	if (err != null)
		return { ok: false, error: sprintf('exception: %s', err) };
	return res;
};

export function load_live(p) {
	if (!p) p = ensure_dirs();
	let meta = read_json_file(p.db_dir + '/meta.json', empty_meta());
	let tokens = read_json_file(p.db_dir + '/tokens.json', empty_tokens());
	let devices = read_json_file(p.db_dir + '/devices.json', empty_devices());
	if (!meta || !tokens || !devices)
		return null;
	return { meta, tokens, devices };
};

export function has_staged(p) {
	if (!p) p = get_paths();
	return fs.access(p.stage_dir + '/tokens.json', 'f') ||
	       fs.access(p.stage_dir + '/devices.json', 'f') ||
	       fs.access(p.stage_dir + '/meta.json', 'f');
};

export function load_staged_or_live(p) {
	if (!p) p = ensure_dirs();
	let live = load_live(p);
	if (!live) return null;

	let meta = fs.access(p.stage_dir + '/meta.json', 'f')
		? read_json_file(p.stage_dir + '/meta.json', live.meta)
		: live.meta;
	let tokens = fs.access(p.stage_dir + '/tokens.json', 'f')
		? read_json_file(p.stage_dir + '/tokens.json', live.tokens)
		: live.tokens;
	let devices = fs.access(p.stage_dir + '/devices.json', 'f')
		? read_json_file(p.stage_dir + '/devices.json', live.devices)
		: live.devices;

	if (!meta || !tokens || !devices)
		return null;
	return { meta, tokens, devices };
};

export function save_staged(data, p) {
	if (!p) p = ensure_dirs();
	let r1 = atomic_write_json(p.stage_dir + '/meta.json', data.meta, 0600);
	if (!r1.ok) return r1;
	let r2 = atomic_write_json(p.stage_dir + '/tokens.json', data.tokens, 0600);
	if (!r2.ok) return r2;
	let r3 = atomic_write_json(p.stage_dir + '/devices.json', data.devices, 0600);
	return r3;
};

export function discard_staged(p) {
	if (!p) p = get_paths();
	for (let f in ['meta.json', 'tokens.json', 'devices.json']) {
		let fp = p.stage_dir + '/' + f;
		if (fs.access(fp, 'f'))
			fs.unlink(fp);
	}
	return { ok: true };
};

export function commit_live(data, p) {
	if (!p) p = ensure_dirs();
	data.meta.updated_at = time();
	let r1 = atomic_write_json(p.db_dir + '/meta.json', data.meta, 0600);
	if (!r1.ok) return r1;
	let r2 = atomic_write_json(p.db_dir + '/tokens.json', data.tokens, 0600);
	if (!r2.ok) return r2;
	let r3 = atomic_write_json(p.db_dir + '/devices.json', data.devices, 0600);
	return r3;
};

export function apply_staged(p) {
	if (!p) p = ensure_dirs();
	if (!has_staged(p))
		return { ok: true, changed: false };
	let staged = load_staged_or_live(p);
	if (!staged)
		return { ok: false, error: 'corrupt_staged_data' };
	let res = commit_live(staged, p);
	if (!res.ok)
		return res;
	discard_staged(p);
	return { ok: true, changed: true };
};

export function migrate_if_needed(p) {
	if (!p) p = ensure_dirs();
	let live = load_live(p);
	if (!live)
		return { ok: false, error: 'corrupt_db' };
	if ((live.meta.schema_version || 0) < SCHEMA_VERSION) {
		live.meta.schema_version = SCHEMA_VERSION;
		live.tokens.schema_version = SCHEMA_VERSION;
		live.devices.schema_version = SCHEMA_VERSION;
		return commit_live(live, p);
	}
	return { ok: true, migrated: false };
};
