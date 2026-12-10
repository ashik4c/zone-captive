// Phase 4 dry-run test: validates config_manager and runs `nft -c -f` (no live firewall changes)
import * as cm from 'config_manager';
import * as fw from 'fw_manager';

let cfg = cm.load_config();
let v = cm.validate_config(cfg);
if (!v.ok) {
	warn("Config validation failed: " + join(", ", v.errors) + "\n");
	exit(1);
}
printf("Config loaded: lan_dev=%s lan_ip=%s port=%d\n", cfg.lan_device, cfg.lan_ip, cfg.portal_port);

let chk = fw.check_ruleset(cfg, ['aa:bb:cc:dd:ee:01', 'aa:bb:cc:dd:ee:02']);
if (!chk.ok) {
	warn("nft -c -f failed: " + chk.output + "\n");
	exit(1);
}
printf("nftables dry-run check (nft -c -f): PASS\n");
