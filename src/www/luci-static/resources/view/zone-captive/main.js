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
	activeTab: 'overview',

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

	renderStyles: function() {
		return E('style', {}, `
			.zc-wrap { max-width: 1120px; line-height: 1.5; }
			.zc-header { margin-bottom: 14px; }
			.zc-sub { opacity: 0.78; font-size: 0.92em; margin-top: 4px; }
			.zc-banner { display:flex; align-items:center; justify-content:space-between; gap:12px; padding:12px 16px; border-radius:8px; margin-bottom:14px; border:1px solid rgba(59,130,246,0.35); background:rgba(59,130,246,0.08); }
			.zc-warn { padding:12px 16px; border-radius:8px; margin-bottom:14px; border:1px solid rgba(234,179,8,0.4); background:rgba(234,179,8,0.08); }
			.zc-tabs { display:flex; flex-wrap:wrap; gap:6px; border-bottom:1px solid rgba(148,163,184,0.28); margin-bottom:18px; padding-bottom:8px; }
			.zc-tab { padding:8px 16px; border-radius:7px; border:1px solid transparent; background:transparent; cursor:pointer; font-weight:500; font-size:0.95em; opacity:0.75; transition:all 0.15s ease; }
			.zc-tab:hover { opacity:1; background:rgba(148,163,184,0.12); }
			.zc-tab.active { opacity:1; border-color:rgba(59,130,246,0.45); background:rgba(59,130,246,0.12); font-weight:600; }
			.zc-stats { display:grid; grid-template-columns:repeat(auto-fit, minmax(150px, 1fr)); gap:12px; margin-bottom:20px; }
			.zc-stat { padding:14px 16px; border-radius:8px; border:1px solid rgba(148,163,184,0.25); background:rgba(148,163,184,0.05); }
			.zc-stat-label { font-size:0.82em; opacity:0.75; margin-bottom:4px; }
			.zc-stat-val { font-size:1.45em; font-weight:600; }
			.zc-card { padding:16px 18px; border-radius:8px; border:1px solid rgba(148,163,184,0.25); background:rgba(148,163,184,0.03); margin-bottom:18px; }
			.zc-card h3 { margin-top:0; margin-bottom:10px; font-size:1.08em; }
			.zc-pill { display:inline-block; padding:2px 9px; border-radius:999px; font-size:0.82em; font-weight:600; }
			.zc-pill-ok { background:rgba(34,197,94,0.14); color:#16a34a; }
			.zc-pill-warn { background:rgba(234,179,8,0.16); color:#ca8a04; }
			.zc-pill-bad { background:rgba(239,68,68,0.14); color:#dc2626; }
			.zc-pill-muted { background:rgba(148,163,184,0.18); opacity:0.85; }
			.zc-actions { display:flex; flex-wrap:wrap; gap:6px; }
		`);
	},

	stateBadge: function(state) {
		var cls = 'zc-pill zc-pill-muted';
		if (state === 'ACTIVE' || state === 'ONLINE') cls = 'zc-pill zc-pill-ok';
		else if (state === 'EXPIRED' || state === 'ASSOCIATED_NO_IP') cls = 'zc-pill zc-pill-warn';
		else if (state === 'REVOKED') cls = 'zc-pill zc-pill-bad';
		return E('span', { 'class': cls }, state);
	},

	renderContent: function(st, root) {
		var self = this;
		var wrap = E('div', { 'class': 'cbi-map zc-wrap' }, [
			this.renderStyles(),
			E('div', { 'class': 'zc-header' }, [
				E('h2', { 'style': 'margin-bottom:2px;' }, _('Zone Captive Portal')),
				E('div', { 'class': 'zc-sub' },
					_('Changes are staged in RAM to protect router flash. Click "Apply to Flash" when ready to commit.'))
			])
		]);

		// Clock warning
		if (st.clock_sanity && !st.clock_sanity.ok) {
			wrap.appendChild(E('div', { 'class': 'zc-warn' }, [
				E('strong', {}, _('Clock Sanity Warning: ')),
				_('Router clock is unsynced or behind last DB write (' + st.clock_sanity.reason + '). Midnight expiration is paused until NTP syncs.')
			]));
		}

		// Staged RAM banner
		if (st.has_staged) {
			wrap.appendChild(E('div', { 'class': 'zc-banner' }, [
				E('span', {}, [
					E('strong', {}, _('Pending RAM Changes: ')),
					_('Uncommitted edits are waiting in RAM.')
				]),
				E('span', { 'class': 'zc-actions' }, [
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

		// Tab Bar
		var counts = st.counts || { ACTIVE: 0, EXPIRED: 0, REVOKED: 0 };
		var tabs = [
			{ id: 'overview', label: _('Overview & Clients') },
			{ id: 'devices', label: _('Devices (' + (st.devices || []).length + ')') },
			{ id: 'generate', label: _('Generate Tokens') },
			{ id: 'tokens', label: _('Token Management (' + (st.unused_tokens || 0) + ')') }
		];

		var tabBar = E('div', { 'class': 'zc-tabs' });
		var tabBody = E('div');

		function switchTab(id) {
			self.activeTab = id;
			tabBar.querySelectorAll('.zc-tab').forEach(function(btn) {
				btn.classList.toggle('active', btn.dataset.tab === id);
			});
			tabBody.innerHTML = '';
			if (id === 'overview') tabBody.appendChild(renderOverviewTab());
			else if (id === 'devices') tabBody.appendChild(renderDevicesTab());
			else if (id === 'generate') tabBody.appendChild(renderGenerateTab());
			else if (id === 'tokens') tabBody.appendChild(renderTokensTab());
		}

		tabs.forEach(function(t) {
			var btn = E('button', {
				'class': 'zc-tab' + (self.activeTab === t.id ? ' active' : ''),
				'data-tab': t.id,
				'click': function() { switchTab(t.id); }
			}, t.label);
			tabBar.appendChild(btn);
		});

		wrap.appendChild(tabBar);
		wrap.appendChild(tabBody);

		// Lookup map for live clients
		var liveMap = {};
		(st.live_clients || []).forEach(function(c) { liveMap[c.mac] = c; });

		function renderOverviewTab() {
			var box = E('div');

			box.appendChild(E('div', { 'class': 'zc-stats' }, [
				E('div', { 'class': 'zc-stat' }, [E('div', { 'class': 'zc-stat-label' }, _('Unused Tokens')), E('div', { 'class': 'zc-stat-val' }, String(st.unused_tokens || 0))]),
				E('div', { 'class': 'zc-stat' }, [E('div', { 'class': 'zc-stat-label' }, _('Active Devices')), E('div', { 'class': 'zc-stat-val' }, String(counts.ACTIVE || 0))]),
				E('div', { 'class': 'zc-stat' }, [E('div', { 'class': 'zc-stat-label' }, _('Expired Devices')), E('div', { 'class': 'zc-stat-val' }, String(counts.EXPIRED || 0))]),
				E('div', { 'class': 'zc-stat' }, [E('div', { 'class': 'zc-stat-label' }, _('Revoked Devices')), E('div', { 'class': 'zc-stat-val' }, String(counts.REVOKED || 0))]),
				E('div', { 'class': 'zc-stat' }, [E('div', { 'class': 'zc-stat-label' }, _('Portal Port')), E('div', { 'class': 'zc-stat-val' }, String(st.portal_port || 8080))])
			]));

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
				var statusLabel = (c.status === 'LAN_OR_CACHED') ? 'CACHED' : c.status;
				liveTable.appendChild(E('tr', { 'class': 'tr' }, [
					E('td', { 'class': 'td' }, E('code', {}, c.mac)),
					E('td', { 'class': 'td' }, (c.ipv4 || []).join(', ') || '-'),
					E('td', { 'class': 'td' }, c.wifi_iface || 'LAN'),
					E('td', { 'class': 'td' }, self.stateBadge(statusLabel)),
					E('td', { 'class': 'td' }, E('div', { 'class': 'zc-actions' }, [
						E('button', {
							'class': 'cbi-button cbi-button-action',
							'click': function() {
								var name = prompt(_('Device Name:'), c.hostname || '');
								if (!name) return;
								var days = parseInt(prompt(_('Grant access for how many days?'), '15'), 10);
								if (days > 0) callStageAction('grant', c.mac, days, name).then(function() {
									ui.addNotification(null, E('p', _('Grant staged in RAM. Click "Apply to Flash" to commit.')), 'info');
									self.refreshView(root);
								});
							}
						}, _('Grant Days')),
						E('button', {
							'class': isBypass ? 'cbi-button cbi-button-remove' : 'cbi-button cbi-button-positive',
							'click': function() {
								callBypassMac(isBypass ? 'remove' : 'add', c.mac).then(function() { self.refreshView(root); });
							}
						}, isBypass ? _('Remove Bypass') : _('Allow Bypass'))
					]))
				]));
			});

			box.appendChild(E('div', { 'class': 'zc-card' }, [
				E('h3', {}, _('Live & Cached Connected Clients')),
				liveTable
			]));
			return box;
		}

		function renderDevicesTab() {
			var box = E('div');
			var gMac = E('input', { 'type': 'text', 'placeholder': 'aa:bb:cc:dd:ee:ff', 'class': 'cbi-input-text', 'style': 'width:165px;' });
			var gName = E('input', { 'type': 'text', 'placeholder': 'Device Name', 'class': 'cbi-input-text', 'style': 'width:165px;' });
			var gDays = E('input', { 'type': 'number', 'min': '1', 'value': '15', 'class': 'cbi-input-text', 'style': 'width:85px;' });

			box.appendChild(E('div', { 'class': 'zc-card' }, [
				E('h3', {}, _('Direct Grant Device (No Token, Staged in RAM)')),
				E('div', { 'class': 'zc-actions', 'style': 'align-items:center;' }, [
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
					E('td', { 'class': 'td' }, self.stateBadge(d.state)),
					E('td', { 'class': 'td' }, d.expires_at_date || '-'),
					E('td', { 'class': 'td' }, E('div', { 'class': 'zc-actions' }, [
						E('button', {
							'class': 'cbi-button cbi-button-action',
							'click': function() {
								var days = parseInt(prompt(_('Extend by how many days?'), '5'), 10);
								if (days > 0) callStageAction('extend', d.mac, days, '').then(function() {
									ui.addNotification(null, E('p', _('Extension staged in RAM. Click "Apply to Flash" to commit.')), 'info');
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
									ui.addNotification(null, E('p', _('Rename staged in RAM. Click "Apply to Flash" to commit.')), 'info');
									self.refreshView(root);
								});
							}
						}, _('Rename')),
						E('button', {
							'class': 'cbi-button cbi-button-remove',
							'click': function() {
								callStageAction('revoke', d.mac, 0, '').then(function() {
									ui.addNotification(null, E('p', _('Revocation staged in RAM. Click "Apply to Flash" to disconnect the device.')), 'info');
									self.refreshView(root);
								});
							}
						}, _('Revoke'))
					]))
				]));
			});

			box.appendChild(E('div', { 'class': 'zc-card' }, [
				E('h3', {}, _('Registered Devices (Live & Cached)')),
				devTable
			]));
			return box;
		}

		function renderGenerateTab() {
			var box = E('div');
			var rowsBox = E('div', { 'style': 'display:flex;flex-direction:column;gap:8px;margin-bottom:12px;' });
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

			var genOut = E('div', { 'style': 'margin-top:14px;' });

			box.appendChild(E('div', { 'class': 'zc-card' }, [
				E('h3', {}, _('Generate Token Batch (Staged in RAM)')),
				rowsBox,
				E('div', { 'class': 'zc-actions' }, [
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
								genOut.appendChild(E('div', { 'style': 'display:flex;justify-content:space-between;align-items:center;margin-bottom:10px;' }, [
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
			return box;
		}

		function renderTokensTab() {
			var box = E('div');
			var batches = {};
			(st.tokens || []).forEach(function(t) {
				var bid = t.batch_id || 'unknown';
				if (!batches[bid]) batches[bid] = { count: 0, days: {}, in_flash: true };
				batches[bid].count++;
				batches[bid].days[t.days] = (batches[bid].days[t.days] || 0) + 1;
				if (!t.in_flash) batches[bid].in_flash = false;
			});

			var batchTable = E('table', { 'class': 'table', 'style': 'margin-bottom:16px;' }, [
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

			box.appendChild(E('div', { 'class': 'zc-card' }, [
				E('h3', {}, _('Unused Token Batches')),
				E('div', { 'class': 'cbi-section-descr', 'style': 'margin-bottom:10px;' }, _('Token secrets are hashed on the router and cannot be viewed after generation. You can inspect or delete unused tokens and batches here (staged in RAM).')),
				batchTable
			]));
			box.appendChild(E('div', { 'class': 'zc-card' }, [
				E('h3', {}, _('Unused Tokens (Latest 100)')),
				tokTable
			]));
			return box;
		}

		switchTab(this.activeTab);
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
