// zone-captive: Configuration Manager (UCI /etc/config/zone-captive)

import * as uci from 'uci';
import * as fs from 'fs';

const DEFAULTS = {
	enabled: true,
	portal_name: 'Zone Captive Wi-Fi',
	portal_port: 8080,
	lan_interface: 'lan',
	lan_device: 'br-lan',
	lan_ip: '192.168.1.1',
	wireless_ifaces: [],
	bypass_macs: [],
	token_length: 10,
	token_alphabet: 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789',
	allowed_durations: [5, 15, 30],
	auth_rate_limit: 5,
	auth_rate_window: 60,
	require_ntp_sync: true,
	log_level: 'info',
	backup_dir: '/etc/zone-captive/backups'
};

export function load_config(uci_dir) {
	let ctx = uci.cursor(uci_dir);
	let cfg = { ...DEFAULTS };

	let sec = ctx.get_all('zone-captive', 'main');
	if (type(sec) == 'object') {
		if (sec.enabled != null) cfg.enabled = (sec.enabled == '1' || sec.enabled == true);
		if (sec.portal_name) cfg.portal_name = '' + sec.portal_name;
		if (sec.portal_port) cfg.portal_port = int(sec.portal_port);
		if (sec.lan_interface) cfg.lan_interface = '' + sec.lan_interface;
		if (sec.lan_device) cfg.lan_device = '' + sec.lan_device;
		if (sec.lan_ip) cfg.lan_ip = '' + sec.lan_ip;
		if (type(sec.wireless_ifaces) == 'array') cfg.wireless_ifaces = sec.wireless_ifaces;
		if (type(sec.bypass_macs) == 'array') cfg.bypass_macs = sec.bypass_macs;
		if (sec.token_length) cfg.token_length = int(sec.token_length);
		if (sec.token_alphabet) cfg.token_alphabet = '' + sec.token_alphabet;
		if (sec.auth_rate_limit) cfg.auth_rate_limit = int(sec.auth_rate_limit);
		if (sec.auth_rate_window) cfg.auth_rate_window = int(sec.auth_rate_window);
		if (sec.require_ntp_sync != null) cfg.require_ntp_sync = (sec.require_ntp_sync == '1' || sec.require_ntp_sync == true);
		if (sec.log_level) cfg.log_level = '' + sec.log_level;
		if (sec.backup_dir) cfg.backup_dir = '' + sec.backup_dir;
		if (sec.allowed_durations) {
			let parts = split(trim('' + sec.allowed_durations), /\s+/);
			let durs = [];
			for (let p in parts) {
				let n = int(p);
				if (n > 0) push(durs, n);
			}
			if (length(durs) > 0) cfg.allowed_durations = durs;
		}
	}

	// Resolve LAN device & IP from network UCI if not overridden
	let net_dev = ctx.get('network', cfg.lan_interface, 'device');
	if (net_dev) cfg.lan_device = '' + net_dev;
	let net_ip = ctx.get('network', cfg.lan_interface, 'ipaddr');
	if (net_ip) {
		let ip_only = replace('' + net_ip, /\/.*$/, '');
		if (match(ip_only, /^\d+\.\d+\.\d+\.\d+$/))
			cfg.lan_ip = ip_only;
	}

	return cfg;
};

export function validate_config(cfg) {
	let errors = [];
	if (!cfg.portal_port || cfg.portal_port < 1024 || cfg.portal_port > 65535)
		push(errors, 'portal_port must be between 1024 and 65535');
	if (!cfg.lan_device || !match(cfg.lan_device, /^[a-zA-Z0-9._-]+$/))
		push(errors, 'invalid lan_device');
	if (!cfg.lan_ip || !match(cfg.lan_ip, /^\d+\.\d+\.\d+\.\d+$/))
		push(errors, 'invalid lan_ip');
	if (!cfg.token_length || cfg.token_length < 6 || cfg.token_length > 32)
		push(errors, 'token_length must be between 6 and 32');
	if (!cfg.token_alphabet || length(cfg.token_alphabet) < 16)
		push(errors, 'token_alphabet must have at least 16 characters');
	if (!cfg.auth_rate_limit || cfg.auth_rate_limit < 1)
		push(errors, 'auth_rate_limit must be >= 1');
	if (!cfg.auth_rate_window || cfg.auth_rate_window < 10)
		push(errors, 'auth_rate_window must be >= 10');

	return {
		ok: length(errors) == 0,
		errors: errors
	};
};
