'use strict';
'require view';
'require rpc';
'require ui';

var callStatus = rpc.declare({
	object: 'luci.zone-captive',
	method: 'status',
	expect: {}
});

var callGenerateTokens = rpc.declare({
	object: 'luci.zone-captive',
	method: 'generate_tokens',
	params: ['specs'],
	expect: {}
});

var callStageAction = rpc.declare({
	object: 'luci.zone-captive',
	method: 'stage_action',
	params: ['action', 'mac', 'days', 'name'],
	expect: {}
});

var callApply = rpc.declare({
	object: 'luci.zone-captive',
	method: 'apply',
	expect: {}
});

var callDiscard = rpc.declare({
	object: 'luci.zone-captive',
	method: 'discard',
	expect: {}
});

var callBypassMac = rpc.declare({
	object: 'luci.zone-captive',
	method: 'bypass_mac',
	params: ['action', 'mac'],
	expect: {}
});

return view.extend({
	load: function() {
		return callStatus();
	},

	refreshView: function(container) {
		return callStatus().then(L.bind(function(data) {
			container.innerHTML = '';
			container.appendChild(this.renderContent(data, container));
		}, this));
	},

	downloadCsv: function(filename, csvText) {
		var blob = new Blob([csvText], { type: 'text/csv;charset=utf-8;' });
		var url = URL.createObjectURL(blob);
		var a = document.createElement('a');
		a.href = url;
		a.download = filename;
		document.body.appendChild(a);
		a.click();
		document.body.removeChild(a);
		URL.revokeObjectURL(url);
	},

	renderContent: function(st, root) {
		var self = this;
		var wrap = E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, _('Zone Captive Portal')),
			E('div', { 'class': 'cbi-map-descr' },
				_('All admin changes are staged in RAM first. Click "Apply to Flash" to commit in one atomic write and update the firewall.'))
		]);

		// Clock warning
		if (st.clock_sanity && !st.clock_sanity.ok) {
			wrap.appendChild(E('div', { 'class': 'alert-message warning' },
				E('strong', {}, _('Clock Sanity Warning: ')),
				_('Router clock is unsynced or behind last DB write (' + st.clock_sanity.reason + '). Midnight expiration is paused until NTP syncs.')));
		}

		// Staged RAM banner
		if (st.has_staged) {
			wrap.appendChild(E('div', { 'class': 'alert-message info', 'style': 'display:flex;align-items:center;justify-content:space-between;gap:12px;' }, [
				E('span', {}, [
					E('strong', {}, _('Pending RAM Changes: ')),
					_('You have uncommitted changes in RAM. Apply to save to flash and update firewall.')
				]),
				E('span', { 'style': 'display:flex;gap:8px;' }, [
					E('button', {
						'class': 'cbi-button cbi-button-apply',
						'click': function() {
							callApply().then(function(res) {
								if (res && res.ok) {
									ui.addNotification(null, E('p', _('Committed staged changes to flash and updated firewall.')), 'info');
									self.refreshView(root);
								} else {
									ui.addNotification(null, E('p', _('Apply failed: ' + (res ? res.error : 'unknown'))), 'error');
								}
							});
						}
					}, _('Apply to Flash')),
					E('button', {
						'class': 'cbi-button cbi-button-reset',
						'click': function() {
							callDiscard().then(function() {
								ui.addNotification(null, E('p', _('Discarded RAM-staged changes.')), 'info');
								self.refreshView(root);
							});
						}
					}, _('Discard'))
				])
			]));
		}

		// Summary bar
		var counts = st.counts || { ACTIVE: 0, EXPIRED: 0, REVOKED: 0 };
		wrap.appendChild(E('div', { 'class': 'cbi-section' }, [
			E('h3', {}, _('Status Overview')),
			E('table', { 'class': 'table' }, [
				E('tr', { 'class': 'tr' }, [
					E('td', { 'class': 'td' }, [E('strong', {}, _('Unused Tokens: ')), String(st.unused_tokens || 0)]),
					E('td', { 'class': 'td' }, [E('strong', {}, _('Active Devices: ')), String(counts.ACTIVE || 0)]),
					E('td', { 'class': 'td' }, [E('strong', {}, _('Expired: ')), String(counts.EXPIRED || 0)]),
					E('td', { 'class': 'td' }, [E('strong', {}, _('Revoked: ')), String(counts.REVOKED || 0)]),
					E('td', { 'class': 'td' }, [E('strong', {}, _('Portal Port: ')), String(st.portal_port || 8080)])
				])
			])
		]));

		// Token Batch Generator
		var rowsBox = E('div', { 'style': 'display:flex;flex-direction:column;gap:8px;margin-bottom:10px;' });
		function addBatchRow(qty, days) {
			var row = E('div', { 'style': 'display:flex;gap:8px;align-items:center;' }, [
				E('span', {}, _('Qty:')),
				E('input', { 'type': 'number', 'min': '1', 'value': String(qty || 10), 'class': 'cbi-input-text zc-qty', 'style': 'width:90px;' }),
				E('span', {}, _('Days:')),
				E('input', { 'type': 'number', 'min': '1', 'value': String(days || 5), 'class': 'cbi-input-text zc-days', 'style': 'width:90px;' }),
				E('button', { 'class': 'cbi-button cbi-button-remove', 'click': function() { row.remove(); } }, '×')
			]);
			rowsBox.appendChild(row);
		}
		addBatchRow(10, 5);
		addBatchRow(20, 15);
		addBatchRow(50, 30);

		var genOut = E('div', { 'style': 'margin-top:12px;' });

		wrap.appendChild(E('div', { 'class': 'cbi-section' }, [
			E('h3', {}, _('Generate Token Batch (Staged in RAM)')),
			rowsBox,
			E('div', { 'style': 'display:flex;gap:8px;' }, [
				E('button', { 'class': 'cbi-button cbi-button-add', 'click': function() { addBatchRow(10, 7); } }, _('+ Add Group')),
				E('button', {
					'class': 'cbi-button cbi-button-action',
					'click': function() {
						var specs = [];
						var qtys = rowsBox.querySelectorAll('.zc-qty');
						var days = rowsBox.querySelectorAll('.zc-days');
						for (var i = 0; i < qtys.length; i++) {
							var q = parseInt(qtys[i].value, 10);
							var d = parseInt(days[i].value, 10);
							if (q > 0 && d > 0) specs.push({ qty: q, days: d });
						}
						if (!specs.length) return;
						callGenerateTokens(specs).then(function(res) {
							if (!res || !res.ok) {
								ui.addNotification(null, E('p', _('Generation failed: ' + (res ? res.error : 'unknown'))), 'error');
								return;
							}
							genOut.innerHTML = '';
							genOut.appendChild(E('div', { 'style': 'display:flex;justify-content:space-between;align-items:center;margin-bottom:8px;' }, [
								E('strong', {}, _('Generated ' + res.count + ' tokens (Batch: ' + res.batch_id + ') — staged in RAM!')),
								E('button', {
									'class': 'cbi-button cbi-button-positive',
									'click': function() { self.downloadCsv(res.batch_id + '.csv', res.csv); }
								}, _('Download CSV'))
							]));
							var tbl = E('table', { 'class': 'table' }, [
								E('tr', { 'class': 'tr table-titles' }, [
									E('th', { 'class': 'th' }, _('Token ID')),
									E('th', { 'class': 'th' }, _('Secret')),
									E('th', { 'class': 'th' }, _('Days'))
								])
							]);
							(res.tokens || []).slice(0, 100).forEach(function(t) {
								tbl.appendChild(E('tr', { 'class': 'tr' }, [
									E('td', { 'class': 'td' }, t.id),
									E('td', { 'class': 'td' }, E('code', {}, t.secret)),
									E('td', { 'class': 'td' }, String(t.days))
								]));
							});
							genOut.appendChild(tbl);
							ui.addNotification(null, E('p', _('Tokens staged in RAM. Click "Apply to Flash" above when ready.')), 'info');
						});
					}
				}, _('Generate (Stage in RAM)'))
			]),
			genOut
		]));

		// Build live client lookup map
		var liveMap = {};
		(st.live_clients || []).forEach(function(c) { liveMap[c.mac] = c; });

		// Direct Grant Device (No Token, Staged in RAM)
		var gMac = E('input', { 'type': 'text', 'placeholder': 'aa:bb:cc:dd:ee:ff', 'class': 'cbi-input-text', 'style': 'width:160px;' });
		var gName = E('input', { 'type': 'text', 'placeholder': 'Device Name', 'class': 'cbi-input-text', 'style': 'width:160px;' });
		var gDays = E('input', { 'type': 'number', 'min': '1', 'value': '15', 'class': 'cbi-input-text', 'style': 'width:80px;' });
		wrap.appendChild(E('div', { 'class': 'cbi-section' }, [
			E('h3', {}, _('Direct Grant Device (No Token, Staged in RAM)')),
			E('div', { 'style': 'display:flex;flex-wrap:wrap;gap:8px;align-items:center;' }, [
				E('span', {}, _('MAC:')), gMac,
				E('span', {}, _('Name:')), gName,
				E('span', {}, _('Days:')), gDays,
				E('button', {
					'class': 'cbi-button cbi-button-action',
					'click': function() {
						var mac = gMac.value.trim();
						var name = gName.value.trim();
						var days = parseInt(gDays.value, 10);
						if (!mac || !name || !(days > 0)) {
							ui.addNotification(null, E('p', _('Please enter valid MAC, Name, and Days.')), 'error');
							return;
						}
						callStageAction('grant', mac, days, name).then(function(res) {
							if (res && res.ok) {
								ui.addNotification(null, E('p', _('Staged direct grant for ' + res.name + ' (' + res.mac + '). Click "Apply to Flash" to commit.')), 'info');
								self.refreshView(root);
							} else {
								ui.addNotification(null, E('p', _('Grant failed: ' + (res ? res.error : 'unknown'))), 'error');
							}
						});
					}
				}, _('Stage Grant'))
			])
		]));

		// Registered Devices Table (Live first, then Cached/Offline)
		var devTable = E('table', { 'class': 'table' }, [
			E('tr', { 'class': 'tr table-titles' }, [
				E('th', { 'class': 'th' }, _('Name')),
				E('th', { 'class': 'th' }, _('MAC')),
				E('th', { 'class': 'th' }, _('Network')),
				E('th', { 'class': 'th' }, _('State')),
				E('th', { 'class': 'th' }, _('Expires')),
				E('th', { 'class': 'th' }, _('Actions (Staged)'))
			])
		]);
		var sortedDevs = (st.devices || []).slice().sort(function(a, b) {
			var la = liveMap[a.mac] ? (liveMap[a.mac].wifi_associated ? 0 : 1) : 2;
			var lb = liveMap[b.mac] ? (liveMap[b.mac].wifi_associated ? 0 : 1) : 2;
			if (la !== lb) return la - lb;
			return (a.name || '').localeCompare(b.name || '');
		});
		sortedDevs.forEach(function(d) {
			var lc = liveMap[d.mac];
			var netBadge = lc ? (lc.wifi_associated ? ('Live (' + lc.wifi_iface + ')') : 'Cached') : 'Offline';
			devTable.appendChild(E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td' }, d.name || '-'),
				E('td', { 'class': 'td' }, E('code', {}, d.mac)),
				E('td', { 'class': 'td' }, netBadge),
				E('td', { 'class': 'td' }, d.state),
				E('td', { 'class': 'td' }, d.expires_at_date || '-'),
				E('td', { 'class': 'td', 'style': 'display:flex;gap:6px;' }, [
					E('button', {
						'class': 'cbi-button cbi-button-action',
						'click': function() {
							var days = parseInt(prompt(_('Extend by how many days?'), '5'), 10);
							if (days > 0) callStageAction('extend', d.mac, days, '').then(function() {
								ui.addNotification(null, E('p', _('Extension staged in RAM. Click "Apply to Flash" at the top to commit.')), 'info');
								self.refreshView(root);
							});
						}
					}, _('Extend')),
					E('button', {
						'class': 'cbi-button',
						'click': function() {
							var days = parseInt(prompt(_('Reduce by how many days?'), '1'), 10);
							if (days > 0) callStageAction('reduce', d.mac, days, '').then(function(res) {
								if (res && res.ok) {
									ui.addNotification(null, E('p', _('Reduction staged in RAM (' + res.state + ' / ' + res.expires_at_date + '). Click "Apply to Flash" to commit.')), 'info');
									self.refreshView(root);
								} else {
									ui.addNotification(null, E('p', _('Reduce failed: ' + (res ? res.error : 'unknown'))), 'error');
								}
							});
						}
					}, _('Reduce')),
					E('button', {
						'class': 'cbi-button',
						'click': function() {
							var name = prompt(_('New device name:'), d.name || '');
							if (name) callStageAction('rename', d.mac, 0, name).then(function() {
								ui.addNotification(null, E('p', _('Rename staged in RAM. Click "Apply to Flash" at the top to commit.')), 'info');
								self.refreshView(root);
							});
						}
					}, _('Rename')),
					E('button', {
						'class': 'cbi-button cbi-button-remove',
						'click': function() {
							callStageAction('revoke', d.mac, 0, '').then(function() {
								ui.addNotification(null, E('p', _('Revocation staged in RAM. Click "Apply to Flash" at the top to disconnect the device.')), 'info');
								self.refreshView(root);
							});
						}
					}, _('Revoke'))
				])
			]));
		});
		wrap.appendChild(E('div', { 'class': 'cbi-section' }, [
			E('h3', {}, _('Registered Devices (Live & Cached)')),
			devTable
		]));

		// Live & Cached Connected Clients & Bypass MACs (Live first, then Cached)
		var bypassSet = {};
		(st.bypass_macs || []).forEach(function(m) { bypassSet[m.toLowerCase()] = true; });
		var liveTable = E('table', { 'class': 'table' }, [
			E('tr', { 'class': 'tr table-titles' }, [
				E('th', { 'class': 'th' }, _('MAC')),
				E('th', { 'class': 'th' }, _('IPv4')),
				E('th', { 'class': 'th' }, _('Interface')),
				E('th', { 'class': 'th' }, _('Status')),
				E('th', { 'class': 'th' }, _('Manage'))
			])
		]);
		var sortedLive = (st.live_clients || []).slice().sort(function(a, b) {
			var ra = (a.status === 'ONLINE' || a.status === 'ASSOCIATED_NO_IP') ? 0 : 1;
			var rb = (b.status === 'ONLINE' || b.status === 'ASSOCIATED_NO_IP') ? 0 : 1;
			return ra - rb;
		});
		sortedLive.forEach(function(c) {
			var isBypass = !!bypassSet[c.mac];
			liveTable.appendChild(E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td' }, E('code', {}, c.mac)),
				E('td', { 'class': 'td' }, (c.ipv4 || []).join(', ') || '-'),
				E('td', { 'class': 'td' }, c.wifi_iface || 'LAN'),
				E('td', { 'class': 'td' }, c.status === 'LAN_OR_CACHED' ? 'CACHED' : c.status),
				E('td', { 'class': 'td', 'style': 'display:flex;gap:6px;' }, [
					E('button', {
						'class': 'cbi-button cbi-button-action',
						'click': function() {
							var name = prompt(_('Device Name:'), c.hostname || '');
							if (!name) return;
							var days = parseInt(prompt(_('Grant access for how many days?'), '15'), 10);
							if (days > 0) callStageAction('grant', c.mac, days, name).then(function() { self.refreshView(root); });
						}
					}, _('Grant Days')),
					E('button', {
						'class': isBypass ? 'cbi-button cbi-button-remove' : 'cbi-button cbi-button-positive',
						'click': function() {
							callBypassMac(isBypass ? 'remove' : 'add', c.mac).then(function() { self.refreshView(root); });
						}
					}, isBypass ? _('Remove Bypass') : _('Allow Bypass'))
				])
			]));
		});
		wrap.appendChild(E('div', { 'class': 'cbi-section' }, [
			E('h3', {}, _('Live & Cached Connected Clients')),
			liveTable
		]));

		// Token Management (Unused Tokens & Batches)
		var batches = {};
		(st.tokens || []).forEach(function(t) {
			var bid = t.batch_id || 'unknown';
			if (!batches[bid]) batches[bid] = { count: 0, days: {}, in_flash: true };
			batches[bid].count++;
			batches[bid].days[t.days] = (batches[bid].days[t.days] || 0) + 1;
			if (!t.in_flash) batches[bid].in_flash = false;
		});

		var batchTable = E('table', { 'class': 'table', 'style': 'margin-bottom:14px;' }, [
			E('tr', { 'class': 'tr table-titles' }, [
				E('th', { 'class': 'th' }, _('Batch ID')),
				E('th', { 'class': 'th' }, _('Unused Count')),
				E('th', { 'class': 'th' }, _('Breakdown')),
				E('th', { 'class': 'th' }, _('Storage')),
				E('th', { 'class': 'th' }, _('Action (Staged)'))
			])
		]);
		Object.keys(batches).sort().reverse().forEach(function(bid) {
			var b = batches[bid];
			var breakdown = Object.keys(b.days).sort(function(a, c) { return a - c; })
				.map(function(d) { return b.days[d] + '×' + d + 'd'; }).join(', ');
			batchTable.appendChild(E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td' }, E('code', {}, bid)),
				E('td', { 'class': 'td' }, String(b.count)),
				E('td', { 'class': 'td' }, breakdown),
				E('td', { 'class': 'td' }, b.in_flash ? _('Flash') : _('RAM Staged')),
				E('td', { 'class': 'td' }, E('button', {
					'class': 'cbi-button cbi-button-remove',
					'click': function() {
						callStageAction('delete_batch', '', 0, bid).then(function(res) {
							if (res && res.ok) {
								ui.addNotification(null, E('p', _('Batch deletion staged in RAM (' + res.removed + ' tokens). Click "Apply to Flash" to commit.')), 'info');
								self.refreshView(root);
							}
						});
					}
				}, _('Delete Batch')))
			]));
		});

		var tokTable = E('table', { 'class': 'table' }, [
			E('tr', { 'class': 'tr table-titles' }, [
				E('th', { 'class': 'th' }, _('Token ID')),
				E('th', { 'class': 'th' }, _('Days')),
				E('th', { 'class': 'th' }, _('Batch')),
				E('th', { 'class': 'th' }, _('Storage')),
				E('th', { 'class': 'th' }, _('Action (Staged)'))
			])
		]);
		(st.tokens || []).slice().sort(function(a, b) {
			return (b.created_at || 0) - (a.created_at || 0);
		}).slice(0, 100).forEach(function(t) {
			tokTable.appendChild(E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td' }, E('code', {}, t.id)),
				E('td', { 'class': 'td' }, String(t.days)),
				E('td', { 'class': 'td' }, t.batch_id || '-'),
				E('td', { 'class': 'td' }, t.in_flash ? _('Flash') : _('RAM Staged')),
				E('td', { 'class': 'td' }, E('button', {
					'class': 'cbi-button cbi-button-remove',
					'click': function() {
						callStageAction('delete_token', '', 0, t.id).then(function(res) {
							if (res && res.ok) {
								ui.addNotification(null, E('p', _('Token ' + t.id + ' deletion staged in RAM. Click "Apply to Flash" to commit.')), 'info');
								self.refreshView(root);
							}
						});
					}
				}, _('Delete')))
			]));
		});

		wrap.appendChild(E('div', { 'class': 'cbi-section' }, [
			E('h3', {}, _('Token Management (Unused Tokens)')),
			E('div', { 'class': 'cbi-section-descr' }, _('Token secrets are hashed on the router and cannot be viewed after generation. You can inspect or delete unused tokens and batches here (staged in RAM).')),
			batchTable,
			tokTable
		]));

		return wrap;
	},

	render: function(st) {
		var container = E('div');
		container.appendChild(this.renderContent(st, container));
		return container;
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
