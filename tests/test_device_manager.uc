// Phase 3 live read-only verification on router
import * as dm from 'device_manager';

let snap = dm.scan_devices({ lan_dev: 'br-lan' });
if (!snap || !snap.ok) {
	warn("scan_devices failed\n");
	exit(1);
}

printf("Hostapd interfaces: %J\n", snap.hostapd_ifaces);
printf("Total discovered devices: %d\n", length(keys(snap.devices)));

let wifi_count = 0;
let no_ip_count = 0;
for (let mac, d in snap.devices) {
	if (d.wifi_associated) wifi_count++;
	if (d.status == 'ASSOCIATED_NO_IP') no_ip_count++;
}
printf("Wi-Fi associated: %d (without IP: %d)\n", wifi_count, no_ip_count);

// Verify resolve_mac_by_ip on first device with IPv4
let tested_resolve = false;
for (let mac, d in snap.devices) {
	if (length(d.ipv4) > 0) {
		let resolved = dm.resolve_mac_by_ip(d.ipv4[0], { lan_dev: 'br-lan' });
		printf("IP %s -> resolved MAC %s (expected %s): %s\n",
			d.ipv4[0], resolved, mac, (resolved == mac ? "PASS" : "FAIL"));
		if (resolved != mac) exit(1);
		tested_resolve = true;
		break;
	}
}
if (!tested_resolve) {
	warn("No IPv4 device found to test resolve_mac_by_ip\n");
	exit(1);
}
printf("Phase 3 live device detection: PASS\n");
