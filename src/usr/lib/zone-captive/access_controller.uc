// zone-captive: Access Controller
// Coordinates DB state, Device Manager, and Firewall Manager.

import * as db from 'db';
import * as fw from 'fw_manager';
import * as te from 'token_engine';

export function get_active_macs(now_ts) {
	now_ts = now_ts || time();
	let data = db.load_live();
	if (!data) return [];
	let macs = [];
	for (let mac, dev in data.devices.devices) {
		if (dev.state == 'ACTIVE' && dev.expires_at_ts && now_ts < dev.expires_at_ts) {
			push(macs, mac);
		}
	}
	return macs;
};

export function reconcile_firewall(cfg, now_ts) {
	if (!cfg.enabled) {
		return fw.teardown();
	}
	now_ts = now_ts || time();
	let data = db.load_live();
	let macs = get_active_macs(now_ts);
	if (type(cfg.bypass_macs) == 'array') {
		for (let bm in cfg.bypass_macs) {
			let nbm = te.normalize_mac(bm);
			if (nbm && !(nbm in macs))
				push(macs, nbm);
		}
	}
	let res = fw.apply_ruleset(cfg, macs);
	// Deauth any non-active (revoked/expired) Wi-Fi clients so offloaded/established sockets drop immediately
	if (data && data.devices && data.devices.devices) {
		for (let mac, dev in data.devices.devices) {
			if (!(mac in macs)) {
				fw.deauth_wifi_client(mac);
			}
		}
	}
	return res;
};

export function grant_mac(mac_raw) {
	return fw.add_mac(mac_raw);
};

export function revoke_mac(mac_raw) {
	return fw.remove_mac(mac_raw);
};

export function is_mac_authorized(mac_raw, now_ts) {
	now_ts = now_ts || time();
	let mac = te.normalize_mac(mac_raw);
	if (!mac) return { authorized: false, known: false };
	let data = db.load_live();
	if (!data) return { authorized: false, known: false };
	let dev = data.devices.devices[mac];
	if (!dev) return { authorized: false, known: false };
	let active = (dev.state == 'ACTIVE' && dev.expires_at_ts && now_ts < dev.expires_at_ts);
	return {
		authorized: active,
		known: true,
		name: dev.name,
		state: dev.state,
		expires_at_date: dev.expires_at_date
	};
};
