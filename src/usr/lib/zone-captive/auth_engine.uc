// zone-captive: Authentication Engine
// Handles rate limiting (in tmpfs), Case A / Case B detection, and token activation.

import * as fs from 'fs';
import * as db from 'db';
import * as te from 'token_engine';
import * as dm from 'device_manager';
import * as ac from 'access_controller';

function get_rl_path() {
	return getenv('ZC_RATELIMIT_FILE') || '/var/run/zone-captive/ratelimit.json';
}

function check_and_record_ratelimit(key, limit, window_sec, now_ts) {
	let path = get_rl_path();
	let data = {};
	let raw = fs.readfile(path);
	if (raw) {
		try { data = json(raw) || {}; } catch (e) { data = {}; }
	}
	let cutoff = now_ts - window_sec;
	let arr = [];
	if (type(data[key]) == 'array') {
		for (let ts in data[key]) {
			if (ts >= cutoff) push(arr, ts);
		}
	}
	if (length(arr) >= limit) {
		data[key] = arr;
		fs.writefile(path, sprintf('%J', data));
		return false;
	}
	push(arr, now_ts);
	data[key] = arr;
	fs.writefile(path, sprintf('%J', data));
	return true;
}

function clear_ratelimit(key) {
	let path = get_rl_path();
	let raw = fs.readfile(path);
	if (!raw) return;
	try {
		let data = json(raw);
		if (type(data) == 'object' && exists(data, key)) {
			delete data[key];
			fs.writefile(path, sprintf('%J', data));
		}
	} catch (e) {}
}

// Inspect client state from REMOTE_ADDR without trusting client-supplied MACs
export function get_client_context(remote_ip, cfg) {
	let mac = dm.resolve_mac_by_ip(remote_ip, { lan_dev: cfg.lan_device });
	if (!mac)
		return { ok: false, error: 'client_not_found' };

	let status = ac.is_mac_authorized(mac);
	return {
		ok: true,
		mac: mac,
		known: status.known,
		authorized: status.authorized,
		name: status.name,
		state: status.state,
		expires_at_date: status.expires_at_date
	};
};

// Authenticate a client submission from REMOTE_ADDR
export function authenticate(remote_ip, token_raw, name_raw, cfg, now_ts) {
	now_ts = now_ts || time();
	let mac = dm.resolve_mac_by_ip(remote_ip, { lan_dev: cfg.lan_device });
	if (!mac)
		return { ok: false, error: 'device_unverified', message: 'Unable to verify your device on the network. Please reconnect to Wi-Fi and try again.' };

	let limit = cfg.auth_rate_limit || 5;
	let win = cfg.auth_rate_window || 60;
	if (!check_and_record_ratelimit(mac, limit, win, now_ts)) {
		return { ok: false, error: 'rate_limited', message: 'Too many attempts. Please wait a minute and try again.' };
	}

	let res = te.activate_token(mac, token_raw, name_raw, now_ts);
	if (!res.ok) {
		if (res.error == 'name_required')
			return { ok: false, error: 'name_required', message: 'Please enter your name and access token.' };
		return { ok: false, error: 'invalid_token', message: 'Invalid or already used access token.' };
	}

	clear_ratelimit(mac);
	ac.grant_mac(mac);

	return {
		ok: true,
		mac: mac,
		name: res.name,
		extended: res.extended,
		days_added: res.days_added,
		expires_at_date: res.expires_at_date
	};
};
