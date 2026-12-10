// zone-captive: rpcd ucode backend for LuCI Admin Panel
// Exposes ubus object: luci.zone-captive

'use strict';

import { popen } from 'fs';

function shellquote(s) {
	return `'${replace('' + s, /'/g, "'\\''")}'`;
}

function run_zc_ucode(expr, env_map) {
	let env_prefix = '';
	if (env_map) {
		for (let k, v in env_map) {
			env_prefix += k + '=' + shellquote(v) + ' ';
		}
	}
	let cmd = env_prefix + 'ucode -L/usr/lib/zone-captive -e ' + shellquote(expr) + ' 2>/dev/null';
	let fd = popen(cmd, 'r');
	if (!fd) return { ok: false, error: 'popen_failed' };
	let raw = fd.read('all');
	fd.close();
	try {
		return json(raw) || { ok: false, error: 'empty_json' };
	} catch (e) {
		return { ok: false, error: 'invalid_json' };
	}
}

const methods = {
	status: {
		call: function() {
			return run_zc_ucode(`
				import * as db from 'db';
				import * as te from 'token_engine';
				import * as cm from 'config_manager';
				import * as dm from 'device_manager';
				import * as em from 'expiration_manager';

				let cfg = cm.load_config();
				let clk = em.check_clock_sanity(cfg);
				let live = db.load_live();
				let staged = db.load_staged_or_live();
				let has_st = db.has_staged();
				let scan = dm.scan_devices({ lan_dev: cfg.lan_device, wireless_ifaces: cfg.wireless_ifaces });
				let tokens_list = te.list_tokens();

				let counts = { ACTIVE: 0, EXPIRED: 0, REVOKED: 0 };
				let devs = [];
				if (staged && staged.devices && staged.devices.devices) {
					for (let m, d in staged.devices.devices) {
						if (exists(counts, d.state)) counts[d.state]++;
						push(devs, d);
					}
				}

				printf('%J', {
					ok: true,
					enabled: cfg.enabled,
					portal_name: cfg.portal_name,
					portal_port: cfg.portal_port,
					bypass_macs: cfg.bypass_macs || [],
					clock_sanity: clk,
					has_staged: !!has_st,
					unused_tokens: staged ? length(keys(staged.tokens.tokens)) : 0,
					live_unused_tokens: live ? length(keys(live.tokens.tokens)) : 0,
					counts: counts,
					devices: devs,
					tokens: tokens_list,
					live_clients: scan.ok ? values(scan.devices) : []
				});
			`);
		}
	},

	generate_tokens: {
		args: { specs: [] },
		call: function(req) {
			let specs_json = sprintf('%J', req.args.specs || []);
			return run_zc_ucode(`
				import * as te from 'token_engine';
				let specs = json(getenv('ZC_SPECS'));
				let res = te.generate_batch(specs, { stage: true });
				if (!res || !res.ok) {
					printf('%J', res || { ok: false, error: 'failed' });
					exit(0);
				}
				let csv = "token_id,token_secret,days,batch_id,created_at\\n";
				for (let t in res.tokens) {
					csv += sprintf("%s,%s,%d,%s,%d\\n", t.id, t.secret, t.days, t.batch_id, t.created_at);
				}
				res.csv = csv;
				printf('%J', res);
			`, { ZC_SPECS: specs_json });
		}
	},

	stage_action: {
		args: { action: '', mac: '', days: 0, name: '' },
		call: function(req) {
			return run_zc_ucode(`
				import * as te from 'token_engine';
				let act = getenv('ZC_ACT');
				let mac = getenv('ZC_MAC');
				let days = int(getenv('ZC_DAYS') || 0);
				let name = getenv('ZC_NAME') || '';
				let res;
				if (act == 'revoke') res = te.revoke_device(mac, time(), true);
				else if (act == 'extend') res = te.extend_device(mac, days, time(), true);
				else if (act == 'reduce') res = te.reduce_device(mac, days, time(), true);
				else if (act == 'rename') res = te.rename_device(mac, name, time(), true);
				else if (act == 'grant') res = te.grant_device(mac, name, days, time(), true);
				else if (act == 'delete_token') res = te.delete_token(name, true);
				else if (act == 'delete_batch') res = te.delete_batch(name, true);
				else res = { ok: false, error: 'unknown_action' };
				printf('%J', res);
			`, {
				ZC_ACT: req.args.action || '',
				ZC_MAC: req.args.mac || '',
				ZC_DAYS: sprintf('%d', req.args.days || 0),
				ZC_NAME: req.args.name || ''
			});
		}
	},

	apply: {
		call: function() {
			return run_zc_ucode(`
				import * as db from 'db';
				import * as cm from 'config_manager';
				import * as ac from 'access_controller';
				let cfg = cm.load_config();
				let v = cm.validate_config(cfg);
				if (!v.ok) {
					printf('%J', { ok: false, error: join(', ', v.errors) });
					exit(0);
				}
				let res = db.with_lock(function(p) { return db.apply_staged(p); });
				if (!res.ok) {
					printf('%J', res);
					exit(0);
				}
				let fw = ac.reconcile_firewall(cfg);
				printf('%J', { ok: true, changed: res.changed, fw_ok: fw.ok });
			`);
		}
	},

	discard: {
		call: function() {
			return run_zc_ucode(`
				import * as db from 'db';
				let res = db.discard_staged();
				printf('%J', res);
			`);
		}
	},

	bypass_mac: {
		args: { action: '', mac: '' },
		call: function(req) {
			return run_zc_ucode(`
				import * as uci from 'uci';
				import * as te from 'token_engine';
				import * as cm from 'config_manager';
				import * as ac from 'access_controller';

				let act = getenv('ZC_ACT');
				let mac = te.normalize_mac(getenv('ZC_MAC'));
				if (!mac) {
					printf('%J', { ok: false, error: 'invalid_mac' });
					exit(0);
				}
				let ctx = uci.cursor();
				let cur = ctx.get('zone-captive', 'main', 'bypass_macs');
				let list = (type(cur) == 'array') ? cur : [];
				let next = [];
				for (let m in list) {
					let nm = te.normalize_mac(m);
					if (nm && nm != mac) push(next, nm);
				}
				if (act == 'add') push(next, mac);
				ctx.set('zone-captive', 'main', 'bypass_macs', next);
				ctx.commit('zone-captive');

				let cfg = cm.load_config();
				let fw = ac.reconcile_firewall(cfg);
				printf('%J', { ok: true, bypass_macs: next, fw_ok: fw.ok });
			`, {
				ZC_ACT: req.args.action || '',
				ZC_MAC: req.args.mac || ''
			});
		}
	}
};

return { 'luci.zone-captive': methods };
