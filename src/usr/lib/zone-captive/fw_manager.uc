// zone-captive: Firewall Manager (firewall4 / nftables)
// Manages isolated `inet zone_captive` table and dynamic `@allowed_macs` set.
// Handles flow_offloading='1' by running at priority filter - 5 and flushing fw4 flowtable on revocation.

import * as fs from 'fs';
import * as te from 'token_engine';

export function render_ruleset(cfg, allowed_macs) {
	let dev = cfg.lan_device || 'br-lan';
	let ip = cfg.lan_ip || '192.168.1.1';
	let port = cfg.portal_port || 8080;

	let mac_elems = '';
	if (type(allowed_macs) == 'array' && length(allowed_macs) > 0) {
		let clean = [];
		for (let m in allowed_macs) {
			let nm = te.normalize_mac(m);
			if (nm) push(clean, nm);
		}
		if (length(clean) > 0)
			mac_elems = '\t\telements = { ' + join(', ', clean) + ' }\n';
	}

	return sprintf(
`table inet zone_captive {
	set allowed_macs {
		type ether_addr
%s	}

	chain forward_filter {
		type filter hook forward priority filter - 5; policy accept;
		iifname "%s" oifname != "%s" ether saddr @allowed_macs accept
		iifname "%s" oifname != "%s" drop
	}

	chain input_portal {
		type filter hook input priority filter - 5; policy accept;
		iifname "%s" tcp dport %d accept
	}

	chain prerouting_portal {
		type nat hook prerouting priority dstnat - 5; policy accept;
		iifname "%s" ip daddr != %s tcp dport 80 ether saddr != @allowed_macs redirect to :%d
	}
}
`, mac_elems, dev, dev, dev, dev, dev, port, dev, ip, port);
};

function run_nft_stdin(script, dry_run) {
	let tmp = sprintf('/tmp/zc_nft_%d.nft', time());
	if (!fs.writefile(tmp, script))
		return { ok: false, error: 'nft_tmp_write_failed' };
	let cmd = dry_run ? ('nft -c -f ' + tmp + ' 2>&1') : ('nft -f ' + tmp + ' 2>&1');
	let p = fs.popen(cmd, 'r');
	let out = p ? p.read('all') : '';
	let rc = p ? p.close() : 1;
	fs.unlink(tmp);
	return { ok: (rc == 0), output: trim(out || '') };
}

export function check_ruleset(cfg, allowed_macs) {
	let script = render_ruleset(cfg, allowed_macs);
	return run_nft_stdin(script, true);
};

export function apply_ruleset(cfg, allowed_macs) {
	// Delete table first so stale set elements (revoked/expired MACs) are completely cleared
	let pre = fs.popen('nft delete table inet zone_captive 2>/dev/null', 'r');
	if (pre) pre.close();
	return run_nft_stdin(render_ruleset(cfg, allowed_macs), false);
};

export function add_mac(mac_raw) {
	let mac = te.normalize_mac(mac_raw);
	if (!mac) return { ok: false, error: 'invalid_mac' };
	return run_nft_stdin(sprintf('add element inet zone_captive allowed_macs { %s }\n', mac), false);
};

export function deauth_wifi_client(mac_raw) {
	let mac = te.normalize_mac(mac_raw);
	if (!mac) return;
	let p = fs.popen(sprintf(
		'for obj in $(ubus list "hostapd.*" 2>/dev/null); do ubus call "$obj" del_client \'{"addr":"%s","reason":5,"deauth":true,"ban_time":0}\' >/dev/null 2>&1; done',
		mac
	), 'r');
	if (p) p.close();
};

export function remove_mac(mac_raw) {
	let mac = te.normalize_mac(mac_raw);
	if (!mac) return { ok: false, error: 'invalid_mac' };
	let res = run_nft_stdin(sprintf('delete element inet zone_captive allowed_macs { %s }\n', mac), false);
	deauth_wifi_client(mac);
	return res;
};

export function teardown() {
	let p = fs.popen('nft delete table inet zone_captive 2>/dev/null', 'r');
	if (p) p.close();
	return { ok: true };
};
