// Automated unit tests for zone-captive db.uc & token_engine.uc
// Uses isolated temp directories via ZC_DB_DIR / ZC_STAGE_DIR / ZC_LOCK_FILE.

import * as fs from 'fs';
import * as db from 'db';
import * as te from 'token_engine';

let passed = 0;
let failed = 0;

function assert(cond, msg) {
	if (cond) {
		passed++;
	} else {
		failed++;
		warn("FAIL: " + msg + "\n");
	}
}

function assert_eq(a, b, msg) {
	if (a === b) {
		passed++;
	} else {
		failed++;
		warn(sprintf("FAIL: %s (expected %J, got %J)\n", msg, b, a));
	}
}

// 1. Single & mixed-duration batch generation (staged in RAM)
let b1 = te.generate_batch([{ qty: 1, days: 5 }], { stage: true });
assert(b1 && b1.ok, "single token generation succeeds");
assert_eq(b1.count, 1, "single token count == 1");
assert(db.has_staged(), "staged files exist after --stage");

let b2 = te.generate_batch([{ qty: 10, days: 5 }, { qty: 20, days: 15 }, { qty: 50, days: 30 }], { stage: true });
assert(b2 && b2.ok, "mixed batch generation succeeds");
assert_eq(b2.count, 80, "mixed batch count == 80");

// Check uniqueness across all 81 tokens
let seen = {};
for (let t in b1.tokens) seen[t.secret] = true;
for (let t in b2.tokens) seen[t.secret] = true;
assert_eq(length(keys(seen)), 81, "all 81 generated secrets are unique");

// Before apply, live DB has 0 tokens
let live_before = db.load_live();
assert_eq(length(keys(live_before.tokens.tokens)), 0, "live DB untouched while staged");

// Apply staged -> live
let app = db.apply_staged();
assert(app.ok && app.changed, "apply_staged commits cleanly");
assert(!db.has_staged(), "staged cleared after apply");

let live_after = db.load_live();
assert_eq(length(keys(live_after.tokens.tokens)), 81, "live DB now has 81 unused tokens");

// 2. Discard staged test
let b3 = te.generate_batch([{ qty: 2, days: 5 }], { stage: true });
assert(b3.ok && db.has_staged(), "b3 staged");
db.discard_staged();
assert(!db.has_staged(), "discard_staged removes staged files");
assert_eq(length(keys(db.load_live().tokens.tokens)), 81, "live DB still has 81 tokens after discard");

// 3. Case A activation & instant token deletion
let dec10_1430 = timelocal({ year: 2026, mon: 12, mday: 10, hour: 14, min: 30, sec: 0 });
let tok5 = b1.tokens[0].secret;
let mac1 = "AA:BB:CC:DD:EE:01";

let no_name = te.activate_token(mac1, tok5, "", dec10_1430);
assert(!no_name.ok && no_name.error == "name_required", "Case A requires non-empty name");

let act1 = te.activate_token(mac1, tok5, "Guest Phone", dec10_1430);
assert(act1.ok, "Case A activation succeeds");
assert_eq(act1.mac, "aa:bb:cc:dd:ee:01", "MAC normalized to lowercase");
assert_eq(act1.expires_at_date, "2026-12-15", "5 days from Dec 10 expires Dec 15 00:00");
assert_eq(act1.extended, false, "first activation is not an extension");

// Token must be deleted immediately
assert_eq(length(keys(db.load_live().tokens.tokens)), 80, "token deleted immediately on activation");

// Repeated activation attempt with same token must fail
let reuse = te.activate_token("AA:BB:CC:DD:EE:02", tok5, "Other", dec10_1430);
assert(!reuse.ok && reuse.error == "invalid_token", "reused token rejected");

// Invalid token rejected
let bad = te.activate_token("AA:BB:CC:DD:EE:02", "INVALIDTOKEN99", "Other", dec10_1430);
assert(!bad.ok && bad.error == "invalid_token", "unknown token rejected");

// 4. Active non-expired device submits another token -> extends expiration
let tok15 = b2.tokens[10].secret; // 15-day token
let ext1 = te.activate_token(mac1, tok15, null, dec10_1430 + 3600);
assert(ext1.ok && ext1.extended == true, "active device token extends expiry");
assert_eq(ext1.expires_at_date, "2026-12-30", "Dec 15 + 15 days = Dec 30");
assert_eq(ext1.name, "Guest Phone", "existing device name preserved");
assert_eq(length(keys(db.load_live().tokens.tokens)), 79, "extension token also deleted immediately");

// 5. Midnight expiration worker (idempotent)
let dec29_2359 = timelocal({ year: 2026, mon: 12, mday: 29, hour: 23, min: 59, sec: 59 });
let exp_early = te.expire_due_devices(dec29_2359);
assert(exp_early.ok && exp_early.count == 0, "not expired before midnight");

let dec30_0000 = timelocal({ year: 2026, mon: 12, mday: 30, hour: 0, min: 0, sec: 0 });
let exp_now = te.expire_due_devices(dec30_0000);
assert(exp_now.ok && exp_now.count == 1 && exp_now.expired[0] == "aa:bb:cc:dd:ee:01", "expires at Dec 30 00:00");

let exp_idem = te.expire_due_devices(dec30_0000 + 60);
assert(exp_idem.ok && exp_idem.count == 0, "expiration is idempotent");

// 6. Expired device Case B reactivation (no Name required)
let tok5_2 = b2.tokens[0].secret; // 5-day token
let react = te.activate_token(mac1, tok5_2, null, dec30_0000 + 3600);
assert(react.ok && react.extended == false, "expired device reactivates via Case B without name");
assert_eq(react.name, "Guest Phone", "Case B keeps original name");
assert_eq(react.expires_at_date, "2027-01-04", "Dec 30 + 5 days = Jan 4 2027");

// 7. Admin rename, extend, revoke (staged -> applied)
let r_ren = te.rename_device(mac1, "VIP Guest", dec30_0000 + 4000, true);
assert(r_ren.ok && r_ren.staged, "admin rename staged");
let r_ext = te.extend_device(mac1, 10, dec30_0000 + 4000, true);
assert(r_ext.ok && r_ext.expires_at_date == "2027-01-14", "admin extend staged (+10 days -> Jan 14)");
let r_rev = te.revoke_device(mac1, dec30_0000 + 4000, true);
assert(r_rev.ok && r_rev.state == "REVOKED", "admin revoke staged");

let app2 = db.apply_staged();
assert(app2.ok && app2.changed, "admin staged changes applied");
let dev_final = db.load_live().devices.devices[te.normalize_mac(mac1)];
assert_eq(dev_final.name, "VIP Guest", "renamed persisted");
assert_eq(dev_final.state, "REVOKED", "revoked persisted");

// 8. Admin direct grant (no token) and reduce_device
let mac2 = "AA:BB:CC:DD:EE:02";
let g1 = te.grant_device(mac2, "Direct Tablet", 10, dec30_0000, true);
assert(g1.ok && g1.staged && g1.expires_at_date == "2027-01-09", "direct grant staged (+10 days -> Jan 9)");

let red1 = te.reduce_device(mac2, 3, dec30_0000, true);
assert(red1.ok && red1.state == "ACTIVE" && red1.expires_at_date == "2027-01-06", "reduce 3 days -> Jan 6 ACTIVE");

let red2 = te.reduce_device(mac2, 10, dec30_0000, true);
assert(red2.ok && red2.state == "EXPIRED", "reduce past today marks EXPIRED");

let app3 = db.apply_staged();
assert(app3.ok && app3.changed, "direct grant + reduce applied cleanly");
assert_eq(db.load_live().devices.devices[te.normalize_mac(mac2)].state, "EXPIRED", "reduced device persisted as EXPIRED");

// 9. Token management: list_tokens, delete_token, delete_batch
let listed = te.list_tokens();
assert_eq(length(listed), 79, "list_tokens shows 79 remaining unused tokens");

let del1 = te.delete_token(listed[0].id, true);
assert(del1.ok && del1.staged, "delete_token staged");
assert_eq(length(te.list_tokens()), 78, "78 tokens remain after staged delete_token");

let batch_id = listed[1].batch_id;
let del_b = te.delete_batch(batch_id, true);
assert(del_b.ok && del_b.removed == 78, "delete_batch staged all remaining tokens in batch");
assert_eq(length(te.list_tokens()), 0, "0 tokens remain after staged delete_batch");

let app4 = db.apply_staged();
assert(app4.ok && app4.changed, "token deletions committed cleanly");
assert_eq(length(keys(db.load_live().tokens.tokens)), 0, "live DB now has 0 unused tokens");

printf("Tests finished: %d passed, %d failed\n", passed, failed);
exit(failed > 0 ? 1 : 0);
