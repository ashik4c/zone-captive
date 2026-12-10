// Phase 5-7 Integration Test (runs in /tmp RAM, zero flash writes, zero live fw changes)
import * as fs from 'fs';
import * as db from 'db';
import * as te from 'token_engine';
import * as cm from 'config_manager';
import * as em from 'expiration_manager';
import * as bm from 'backup_manager';

let passed = 0;
let failed = 0;
function assert(cond, msg) {
	if (cond) passed++;
	else { failed++; warn("FAIL: " + msg + "\n"); }
}

let cfg = cm.load_config();
let now = time();

// 1. Generate and commit a token
let b = te.generate_batch([{ qty: 1, days: 5 }], { stage: false, now_ts: now });
assert(b.ok && b.count == 1, "token generated");
let secret = b.tokens[0].secret;

// 2. Activate token for a device
let expected_exp = te.calc_expiry(now, 5, null).expires_at_date;
let act = te.activate_token('11:22:33:44:55:66', secret, 'Laptop', now);
assert(act.ok && act.expires_at_date == expected_exp, "activated for 5 calendar days");

// 3. Clock sanity check (simulate backward clock relative to DB updated_at)
let bad_clk = em.check_clock_sanity(cfg, time() - 10000);
assert(!bad_clk.ok && bad_clk.reason == 'clock_behind_last_db_write', "clock sanity catches backward clock");

let good_clk = em.check_clock_sanity(cfg, now + 60);
assert(good_clk.ok, "clock sanity passes for valid forward clock");

// 4. Backup & Restore with SHA-256 verification
let bkp_path = '/tmp/zc_test/test_bkp.tar.gz';
let bkp = bm.create_backup(bkp_path, cfg);
assert(bkp.ok && fs.access(bkp_path, 'r'), "backup archive created");

// Wipe DB and restore
let p = db.ensure_dirs();
fs.unlink(p.db_dir + '/devices.json');
assert(length(keys(db.load_live().devices.devices)) == 0, "DB wiped before restore");

let rst = bm.restore_backup(bkp_path);
assert(rst.ok, "backup restored cleanly");
let restored_dev = db.load_live().devices.devices['11:22:33:44:55:66'];
assert(restored_dev && restored_dev.name == 'Laptop' && restored_dev.state == 'ACTIVE', "restored device matches original");

printf("Integration tests finished: %d passed, %d failed\n", passed, failed);
exit(failed > 0 ? 1 : 0);
