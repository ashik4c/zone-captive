// zone-captive: Device Manager
// Combines hostapd (ubus), dnsmasq/odhcpd leases, and kernel rtnl neighbor tables
// to reliably map MAC <-> IPv4/IPv6 without depending solely on DHCP leases.

import * as fs from 'fs';
import * as ubus from 'ubus';
import * as rtnl from 'rtnl';
import * as te from 'token_engine';

const NUD_FAILED = 0x20;
const AF_INET = 2;
const AF_INET6 = 10;

function read_dnsmasq_leases(path) {
	path = path || '/tmp/dhcp.leases';
	let out = {};
	let raw = fs.readfile(path);
	if (!raw) return out;
	for (let line in split(raw, '\n')) {
		let cols = split(trim(line), /\s+/);
		if (length(cols) >= 4) {
			let mac = te.normalize_mac(cols[1]);
			let ip = cols[2];
			let host = (cols[3] && cols[3] != '*') ? cols[3] : null;
			if (mac && ip) {
				if (!out[mac]) out[mac] = { ips: [], hostname: null };
				push(out[mac].ips, ip);
				if (host) out[mac].hostname = host;
			}
		}
	}
	return out;
}

function read_neighbors(lan_dev) {
	let by_mac = {};
	let by_ip = {};
	let neighs = rtnl.request(rtnl.const.RTM_GETNEIGH, rtnl.const.NLM_F_DUMP, {});
	if (type(neighs) != 'array')
		return { by_mac, by_ip };

	for (let n in neighs) {
		if (lan_dev && n.dev != lan_dev)
			continue;
		if ((n.state & NUD_FAILED) != 0)
			continue;
		let mac = te.normalize_mac(n.lladdr);
		let ip = n.dst;
		if (!mac || !ip)
			continue;

		if (!by_mac[mac])
			by_mac[mac] = { ipv4: [], ipv6: [] };
		if (n.family == AF_INET) {
			if (!(ip in by_mac[mac].ipv4))
				push(by_mac[mac].ipv4, ip);
			by_ip[ip] = mac;
		} else if (n.family == AF_INET6) {
			if (!(ip in by_mac[mac].ipv6))
				push(by_mac[mac].ipv6, ip);
			by_ip[ip] = mac;
		}
	}
	return { by_mac, by_ip };
}

export function discover_hostapd_ifaces(conn, configured_ifaces) {
	if (type(configured_ifaces) == 'array' && length(configured_ifaces) > 0)
		return configured_ifaces;
	let objs = conn.list();
	let ifaces = [];
	for (let o in objs) {
		let m = match(o, /^hostapd\.(.+)$/);
		if (m)
			push(ifaces, m[1]);
	}
	return ifaces;
};

// Returns full reconciled snapshot of connected/known LAN & Wi-Fi devices.
// opts: { lan_dev: 'br-lan', wireless_ifaces: ['phy0-ap0', ...], dhcp_leases: '/tmp/dhcp.leases' }
export function scan_devices(opts) {
	opts = opts || {};
	let lan_dev = opts.lan_dev || 'br-lan';
	let now_ts = time();

	let conn = ubus.connect();
	let wifi_clients = {};
	let hostapd_ifaces = [];

	if (conn) {
		hostapd_ifaces = discover_hostapd_ifaces(conn, opts.wireless_ifaces);
		for (let iface in hostapd_ifaces) {
			let res = conn.call('hostapd.' + iface, 'get_clients', {});
			if (res && type(res.clients) == 'object') {
				for (let raw_mac, info in res.clients) {
					let mac = te.normalize_mac(raw_mac);
					if (!mac) continue;
					wifi_clients[mac] = {
						iface: iface,
						auth: !!info.auth,
						assoc: !!info.assoc,
						authorized: !!info.authorized,
						signal: info.signal
					};
				}
			}
		}
		conn.disconnect();
	}

	let leases = read_dnsmasq_leases(opts.dhcp_leases);
	let neigh = read_neighbors(lan_dev);

	let devices = {};
	let ip_to_mac = {};

	// Merge all MACs seen in hostapd, neighbor table, and DHCP leases
	let all_macs = {};
	for (let m in keys(wifi_clients)) all_macs[m] = true;
	for (let m in keys(neigh.by_mac)) all_macs[m] = true;
	for (let m in keys(leases)) all_macs[m] = true;

	for (let mac in keys(all_macs)) {
		let w = wifi_clients[mac];
		let nb = neigh.by_mac[mac];
		let dl = leases[mac];

		let ipv4 = nb ? [ ...nb.ipv4 ] : [];
		let ipv6 = nb ? [ ...nb.ipv6 ] : [];

		if (dl) {
			for (let lip in dl.ips) {
				if (index(lip, ':') >= 0) {
					if (!(lip in ipv6)) push(ipv6, lip);
				} else {
					if (!(lip in ipv4)) push(ipv4, lip);
				}
			}
		}

		for (let ip in ipv4) ip_to_mac[ip] = mac;
		for (let ip in ipv6) ip_to_mac[ip] = mac;

		let status = 'LAN_OR_CACHED';
		if (w) {
			status = (length(ipv4) > 0 || length(ipv6) > 0) ? 'ONLINE' : 'ASSOCIATED_NO_IP';
		}

		devices[mac] = {
			mac: mac,
			wifi_iface: w ? w.iface : null,
			wifi_associated: w ? w.assoc : false,
			wifi_authorized: w ? w.authorized : false,
			signal: w ? w.signal : null,
			ipv4: ipv4,
			ipv6: ipv6,
			hostname: dl ? dl.hostname : null,
			status: status,
			last_seen: now_ts
		};
	}

	// Prefer live neighbor table mapping over stale DHCP lease mapping for ip_to_mac
	for (let ip, mac in neigh.by_ip) {
		ip_to_mac[ip] = mac;
	}

	return {
		ok: true,
		timestamp: now_ts,
		hostapd_ifaces: hostapd_ifaces,
		devices: devices,
		ip_to_mac: ip_to_mac
	};
};

// Securely resolve a client IP (from HTTP REMOTE_ADDR) to its router-verified MAC address.
// Strips IPv6 zone index or IPv4-mapped IPv6 prefix (::ffff:192.168.1.x) if present.
export function resolve_mac_by_ip(ip_raw, opts) {
	if (type(ip_raw) != 'string')
		return null;
	let ip = trim(ip_raw);
	let m_v4mapped = match(ip, /^::ffff:(\d+\.\d+\.\d+\.\d+)$/i);
	if (m_v4mapped)
		ip = m_v4mapped[1];
	ip = replace(ip, /%.*$/, '');

	// Fast path: check live kernel neighbor table first
	let lan_dev = (opts && opts.lan_dev) ? opts.lan_dev : 'br-lan';
	let neigh = read_neighbors(lan_dev);
	if (neigh.by_ip[ip])
		return neigh.by_ip[ip];

	// Fallback: check dnsmasq leases
	let leases = read_dnsmasq_leases(opts ? opts.dhcp_leases : null);
	for (let mac, info in leases) {
		if (ip in info.ips)
			return mac;
	}
	return null;
};
