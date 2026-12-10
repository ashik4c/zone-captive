// zone-captive: Backup & Restore Manager
// Creates versioned, SHA-256 checksummed .tar.gz archives and validates before restoring.

import * as fs from 'fs';
import * as digest from 'digest';
import * as db from 'db';

const BACKUP_VERSION = 1;

function shell_quote(s) {
	return "'" + replace('' + s, /'/g, "'\\''") + "'";
}

export function create_backup(out_path, cfg) {
	let db_dir = getenv('ZC_DB_DIR') || '/etc/zone-captive/db';
	let cfg_file = getenv('ZC_CONFIG_FILE') || '/etc/config/zone-captive';
	let backup_dir = (cfg && cfg.backup_dir) ? cfg.backup_dir : '/etc/zone-captive/backups';

	let now = time();
	let tm = localtime(now);
	if (!out_path) {
		fs.mkdir(backup_dir, 0700);
		out_path = sprintf('%s/zone-captive-backup-%04d%02d%02d-%02d%02d%02d.tar.gz',
			backup_dir, tm.year, tm.mon, tm.mday, tm.hour, tm.min, tm.sec);
	}

	let stage = sprintf('/tmp/zc_bkp_%d', now);
	fs.mkdir(stage, 0700);
	fs.mkdir(stage + '/db', 0700);

	let files = {};
	for (let f in ['meta.json', 'tokens.json', 'devices.json']) {
		let src = db_dir + '/' + f;
		let content = fs.readfile(src);
		if (content != null) {
			fs.writefile(stage + '/db/' + f, content);
			files['db/' + f] = digest.sha256(content);
		}
	}

	let cfg_content = fs.readfile(cfg_file);
	if (cfg_content != null) {
		fs.writefile(stage + '/zone-captive.uci', cfg_content);
		files['zone-captive.uci'] = digest.sha256(cfg_content);
	}

	let manifest = {
		backup_version: BACKUP_VERSION,
		created_at: now,
		files: files
	};
	fs.writefile(stage + '/manifest.json', sprintf('%.2J\n', manifest));

	let cmd = sprintf('tar -czf %s -C %s . 2>&1', shell_quote(out_path), shell_quote(stage));
	let p = fs.popen(cmd, 'r');
	let out = p ? p.read('all') : '';
	let rc = p ? p.close() : 1;

	let cl = fs.popen('rm -rf ' + shell_quote(stage), 'r');
	if (cl) cl.close();

	if (rc != 0)
		return { ok: false, error: 'tar_failed: ' + trim(out || '') };

	return { ok: true, path: out_path, files: keys(files) };
};

export function restore_backup(archive_path) {
	if (!fs.access(archive_path, 'r'))
		return { ok: false, error: 'archive_not_found' };

	let db_dir = getenv('ZC_DB_DIR') || '/etc/zone-captive/db';
	let cfg_file = getenv('ZC_CONFIG_FILE') || '/etc/config/zone-captive';
	let stage = sprintf('/tmp/zc_rst_%d', time());
	fs.mkdir(stage, 0700);

	let cmd = sprintf('tar -xzf %s -C %s 2>&1', shell_quote(archive_path), shell_quote(stage));
	let p = fs.popen(cmd, 'r');
	let out = p ? p.read('all') : '';
	let rc = p ? p.close() : 1;
	if (rc != 0) {
		let cl = fs.popen('rm -rf ' + shell_quote(stage), 'r');
		if (cl) cl.close();
		return { ok: false, error: 'untar_failed: ' + trim(out || '') };
	}

	let man_raw = fs.readfile(stage + '/manifest.json');
	let manifest = null;
	try { manifest = json(man_raw); } catch (e) {}
	if (!manifest || !manifest.files || (manifest.backup_version || 0) > BACKUP_VERSION) {
		let cl = fs.popen('rm -rf ' + shell_quote(stage), 'r');
		if (cl) cl.close();
		return { ok: false, error: 'invalid_manifest' };
	}

	// Verify all SHA-256 checksums before touching live files
	for (let rel, expected_hash in manifest.files) {
		let content = fs.readfile(stage + '/' + rel);
		if (content == null || digest.sha256(content) != expected_hash) {
			let cl = fs.popen('rm -rf ' + shell_quote(stage), 'r');
			if (cl) cl.close();
			return { ok: false, error: 'checksum_mismatch: ' + rel };
		}
	}

	let res = db.with_lock(function(p) {
		for (let f in ['meta.json', 'tokens.json', 'devices.json']) {
			let c = fs.readfile(stage + '/db/' + f);
			if (c != null)
				fs.writefile(db_dir + '/' + f, c);
		}
		let uci_c = fs.readfile(stage + '/zone-captive.uci');
		if (uci_c != null)
			fs.writefile(cfg_file, uci_c);
		db.discard_staged(p);
		return db.migrate_if_needed(p);
	});

	let cl = fs.popen('rm -rf ' + shell_quote(stage), 'r');
	if (cl) cl.close();

	return res;
};
