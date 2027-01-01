/* KWall Static View Bundle: global_lan_devices_0 (browser-cached, named context) */
var __KWL_C_global_lan_devices_0 = (window.kwlPopCtx ? window.kwlPopCtx('global_lan_devices_0') : ((window.__KWL_Q && window.__KWL_Q.global_lan_devices_0 && window.__KWL_Q.global_lan_devices_0.shift()) || { V: {}, R: {} }));
var _kwlT = window._kwlT || function(k) { return (window._KWL_I18N && window._KWL_I18N[k] != null) ? window._KWL_I18N[k] : k; };
(function() {
		var LIST_URL = '' + __KWL_C_global_lan_devices_0.V.url_lan_devices_list + '';
		var MODE_URL = '' + __KWL_C_global_lan_devices_0.V.url_lan_access_mode_save + '';
		var IFACE_URL = '' + __KWL_C_global_lan_devices_0.V.url_lan_ifaces_save + '';
		var SAVE_URL = '' + __KWL_C_global_lan_devices_0.V.url_lan_device_save + '';
		var SHUNT_URL = '' + __KWL_C_global_lan_devices_0.V.url_simple_shunt + '?tab=rules';

		var kwState = {
			mode: "default",
			lan_ifaces: [],
			avail_lan_ifaces: [],
			has_shunt_core: (__KWL_C_global_lan_devices_0.R.has_shunt_core),
			is_shunt_active: false,
			global_enabled: false,
			fakedns_enabled: false,
			udp_core_disabled: false,
			devices: [],
			node_options: [],
			filter: "all"
		};
		var kwToastTimer = null;

		function sanitizeNetStr(s, isPorts) {
			var v = String(s == null ? "" : s)
				.replace(/[\u200B-\u200D\uFEFF\u2060]/g, "")
				.replace(/\u3000/g, " ")
				.replace(/[\uFF10-\uFF19]/g, function(c) { return String.fromCharCode(c.charCodeAt(0) - 0xFEE0); })
				.replace(/[，、]/g, ",")
				.replace(/[。．]/g, ".")
				.replace(/：/g, ":")
				.replace(/；/g, ";")
				.replace(/／/g, "/");
			if (isPorts) {
				v = v.replace(/[—–－～~\-]/g, ":").replace(/;/g, ",").replace(/\s+/g, "").replace(/,+/g, ",").replace(/^,|,$/g, "");
			} else {
				v = v.trim().replace(/\s+/g, "");
			}
			return v;
		}

		function esc(s) {
			return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) {
				return ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c];
			});
		}

		function showToast(msg, isWarn) {
			var el = document.getElementById("kw_dev_toast");
			if (!el) return;
			el.textContent = msg;
			el.className = "pw-pill " + (isWarn ? "pw-pill-amber" : "pw-pill-green");
			el.style.display = "inline-flex";
			if (kwToastTimer) clearTimeout(kwToastTimer);
			kwToastTimer = setTimeout(function() { el.style.display = "none"; }, 3800);
		}

		function syncUnsaved(res) {
			if (res && typeof res.uci_changes_count === "number" && window.L && L.ui && L.ui.changes && typeof L.ui.changes.setIndicator === "function") {
				try { L.ui.changes.setIndicator(res.uci_changes_count); } catch (e) {}
			}
		}

		function buildPolicyOptionsHtml(selectedVal) {
			var html = "";
			if (kwState.mode === "whitelist") {
				html += '<option value="default"' + (selectedVal === "default" ? ' selected="selected"' : '') + '>⚡ ' + _kwlT("Not Whitelisted (Kernel Direct)") + '</option>';
				html += '<option value="kernel_whitelist"' + (selectedVal === "kernel_whitelist" ? ' selected="selected"' : '') + '>✓ ' + _kwlT("Allow Proxy (Follow Global / Shunt)") + '</option>';
				html += '<option value="kernel_game_mode"' + (selectedVal === "kernel_game_mode" ? ' selected="selected"' : '') + '>🚀 ' + _kwlT("Game Console Accel (Full-Port 1:65535 + Real DNS)") + '</option>';
				html += '<option value="kernel_port_exempt"' + (selectedVal === "kernel_port_exempt" ? ' selected="selected"' : '') + '>🎮 ' + _kwlT("Allow Web (80,443) · High Ports Direct (NAT1)") + '</option>';
			} else {
				html += '<option value="default"' + (selectedVal === "default" ? ' selected="selected"' : '') + '>🌐 ' + _kwlT("Follow Global / Default Shunt") + '</option>';
				html += '<option value="kernel_game_mode"' + (selectedVal === "kernel_game_mode" ? ' selected="selected"' : '') + '>🚀 ' + _kwlT("Game Console Accel (Full-Port 1:65535 + Real DNS)") + '</option>';
				html += '<option value="kernel_bypass"' + (selectedVal === "kernel_bypass" ? ' selected="selected"' : '') + '>⚡ ' + _kwlT("Kernel Direct Bypass (NAS / PT / IoT)") + '</option>';
				html += '<option value="kernel_port_exempt"' + (selectedVal === "kernel_port_exempt" ? ' selected="selected"' : '') + '>🎮 ' + _kwlT("Gaming Port Bypass (Proxy 80,443 · UDP Direct)") + '</option>';
			}

			if (kwState.has_shunt_core && kwState.node_options.length > 0) {
				var baseItems = [];
				var byGrp = {};
				var grpOrder = [];
				kwState.node_options.forEach(function(it) {
					var val = "shunt:" + it.key;
					var entry = { val: val, label: it.label, group: it.group || "" };
					if (!entry.group) {
						baseItems.push(entry);
					} else {
						if (!byGrp[entry.group]) { byGrp[entry.group] = []; grpOrder.push(entry.group); }
						byGrp[entry.group].push(entry);
					}
				});
				var grpTitle = (kwState.mode === "whitelist")
					? "" + _kwlT("Whitelist + Pin Simple Shunt Outbound") + ""
					: "" + _kwlT("Simple Shunt Device Outbound (Zero Extra RAM)") + "";
				html += '<optgroup label="' + esc(grpTitle) + '">';
				baseItems.forEach(function(e) {
					html += '<option value="' + esc(e.val) + '"' + (selectedVal === e.val ? ' selected="selected"' : '') + '>🔀 ' + esc(e.label) + '</option>';
				});
				html += '</optgroup>';
				grpOrder.forEach(function(g) {
					html += '<optgroup label="🔀 ' + esc(g) + '">';
					byGrp[g].forEach(function(e) {
						html += '<option value="' + esc(e.val) + '"' + (selectedVal === e.val ? ' selected="selected"' : '') + '>' + esc(e.label) + '</option>';
					});
					html += '</optgroup>';
				});
			}
			return html;
		}

		function deriveCurrentSelectValue(d) {
			if (d.shunt_node && d.kernel_policy !== "bypass") {
				if (kwState.mode !== "whitelist" || d.kernel_policy === "whitelist" || d.kernel_policy === "port_exempt" || d.kernel_policy === "game_mode" || d.game_mode) {
					return "shunt:" + d.shunt_node;
				}
			}
			if (d.kernel_policy === "port_exempt") return "kernel_port_exempt";
			if (d.kernel_policy === "game_mode" || d.game_mode) return "kernel_game_mode";
			if (kwState.mode === "whitelist") {
				if (d.kernel_policy !== "whitelist") return "default";
				return "kernel_whitelist";
			} else {
				if (d.kernel_policy === "bypass") return "kernel_bypass";
				return "default";
			}
		}

		function renderEffectivePathHtml(d) {
			var parts = [];
			var isGame = (d.kernel_policy === "game_mode" || !!d.game_mode);
			if (isGame) {
				var gmTip = "" + _kwlT("Escalates non-CN TCP & UDP to full 1:65535 ports in kernel (even when global ports are restricted to common web ports) while keeping Mainland China & LAN traffic 100% direct") + "";
				parts.push('<span class="pw-pill pw-pill-blue" title="' + esc(gmTip) + '">🚀 ' + _kwlT("Full-Port 1:65535") + ' (' + (kwState.udp_core_disabled ? 'TCP' : 'TCP+UDP') + ')</span>');
				if (kwState.udp_core_disabled) {
					parts.push('<span class="pw-pill pw-pill-amber" title="' + _kwlT("Global UDP Proxy is currently disabled or current node does not support UDP") + '">⚠ ' + _kwlT("UDP Proxy Off") + '</span>');
				}
				if (d.shunt_node_label) {
					var clsG = d.shunt_node === "_direct" ? "pw-pill-green" : (d.shunt_node === "_blackhole" ? "pw-pill-red" : "pw-pill-purple");
					parts.push('<span style="opacity:0.65;">→</span> <span class="pw-pill ' + clsG + '">🔀 ' + esc(d.shunt_node_label) + '</span>');
				} else {
					parts.push('<span style="opacity:0.65;">→</span> <span class="pw-pill pw-pill-slate">' + _kwlT("Default Shunt / Global") + '</span>');
				}
			} else if (kwState.mode === "whitelist") {
				if (d.kernel_policy === "port_exempt") {
					var tp = d.tcp_ports || "80,443";
					var up = (!d.udp_ports || d.udp_ports === "disable") ? "" + _kwlT("Direct") + "" : d.udp_ports;
					parts.push('<span class="pw-pill pw-pill-amber">🎮 ' + _kwlT("Whitelisted") + ' (TCP ' + esc(tp) + ' / UDP ' + esc(up) + ')</span>');
					if (d.shunt_node_label) {
						parts.push('<span style="opacity:0.65;">→</span> <span class="pw-pill pw-pill-blue">🔀 ' + esc(d.shunt_node_label) + '</span>');
					}
				} else if (d.kernel_policy === "whitelist") {
					parts.push('<span class="pw-pill pw-pill-green">✓ ' + _kwlT("Whitelisted") + '</span>');
					if (d.shunt_node_label) {
						var cls = d.shunt_node === "_direct" ? "pw-pill-slate" : (d.shunt_node === "_blackhole" ? "pw-pill-red" : "pw-pill-blue");
						parts.push('<span style="opacity:0.65;">→</span> <span class="pw-pill ' + cls + '">🔀 ' + esc(d.shunt_node_label) + '</span>');
					} else {
						parts.push('<span style="opacity:0.65;">→</span> <span class="pw-pill pw-pill-slate">' + _kwlT("Default Shunt / Global") + '</span>');
					}
				} else {
					parts.push('<span class="pw-pill pw-pill-slate">⚡ ' + _kwlT("Kernel Direct (Unwhitelisted)") + '</span>');
				}
			} else {
				if (d.kernel_policy === "bypass") {
					parts.push('<span class="pw-pill pw-pill-green">⚡ ' + _kwlT("Kernel Direct Bypass (FlowOffload / NAT1)") + '</span>');
				} else if (d.kernel_policy === "port_exempt") {
					var tp2 = d.tcp_ports || "80,443";
					var up2 = (!d.udp_ports || d.udp_ports === "disable") ? "" + _kwlT("Direct") + "" : d.udp_ports;
					parts.push('<span class="pw-pill pw-pill-amber">🎮 TCP ' + esc(tp2) + ' / UDP ' + esc(up2) + '</span>');
					if (d.shunt_node_label) {
						parts.push('<span style="opacity:0.65;">→</span> <span class="pw-pill pw-pill-blue">🔀 ' + esc(d.shunt_node_label) + '</span>');
					} else {
						parts.push('<span style="opacity:0.65;">→</span> <span class="pw-pill pw-pill-slate">' + _kwlT("Default Shunt") + '</span>');
					}
				} else if (d.shunt_node_label) {
					var cls2 = d.shunt_node === "_direct" ? "pw-pill-green" : (d.shunt_node === "_blackhole" ? "pw-pill-red" : "pw-pill-blue");
					parts.push('<span class="pw-pill ' + cls2 + '">🔀 ' + esc(d.shunt_node_label) + '</span>');
					if (!kwState.is_shunt_active && kwState.has_shunt_core) {
						parts.push('<a href="' + SHUNT_URL + '" class="pw-pill pw-pill-amber" style="text-decoration:none;" title="' + _kwlT("Simple Shunt is not currently selected as the active global node") + '">⚠ ' + _kwlT("Enable Simple Shunt") + ' →</a>');
					}
				} else {
					parts.push('<span class="pw-pill pw-pill-slate">🌐 ' + _kwlT("Follow Global / Default Shunt") + '</span>');
				}
			}

			if (Array.isArray(d.other_shunt_rules) && d.other_shunt_rules.length > 0) {
				var names = d.other_shunt_rules.join(", ");
				if (d.effective_kernel_blocked) {
					parts.push('<a href="' + SHUNT_URL + '" class="pw-pill pw-pill-amber" style="text-decoration:none;" title="' + _kwlT("Kernel bypass takes precedence before traffic reaches this Simple Shunt rule") + '">⚠ ' + _kwlT("Shunt Rule Shadowed") + ': ' + esc(names) + '</a>');
				} else {
					parts.push('<a href="' + SHUNT_URL + '" class="pw-pill pw-pill-purple" style="text-decoration:none;">📌 ' + esc(names) + '</a>');
				}
			}
			if (d.no_fakeip && !d.effective_kernel_blocked) {
				parts.push('<span class="pw-pill pw-pill-amber" title="' + _kwlT("Skips 198.18.x.x FakeIP and returns real DNS IPs directly (ideal for PS5/Switch/Xbox; reconnect Wi-Fi once after toggling)") + '">🛡 ' + _kwlT("Real DNS (No FakeIP)") + '</span>');
			}
			return '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:5px;">' + parts.join("") + '</div>';
		}

		function syncModeCardsAndStats() {
			var isWl = (kwState.mode === "whitelist");
			var cDef = document.getElementById("kw_mode_card_default");
			var cWl = document.getElementById("kw_mode_card_whitelist");
			var bDef = document.getElementById("kw_mode_badge_default");
			var bWl = document.getElementById("kw_mode_badge_whitelist");
			if (cDef) cDef.classList.toggle("is-active", !isWl);
			if (cWl) cWl.classList.toggle("is-active", isWl);
			if (bDef) bDef.style.display = !isWl ? "inline-flex" : "none";
			if (bWl) {
				bWl.style.display = isWl ? "inline-flex" : "none";
				bWl.className = "pw-pill pw-pill-green";
			}

			var onlineCnt = 0, bypassCnt = 0, wlCnt = 0, gameCnt = 0, portCnt = 0, shuntCnt = 0, noFakeCnt = 0;
			kwState.devices.forEach(function(d) {
				if (d.online) onlineCnt++;
				if (d.kernel_policy === "bypass") bypassCnt++;
				if (d.kernel_policy === "whitelist") wlCnt++;
				if (d.kernel_policy === "game_mode" || d.game_mode) { gameCnt++; wlCnt++; }
				if (d.kernel_policy === "port_exempt") { portCnt++; wlCnt++; }
				if (d.shunt_node) shuntCnt++;
				if (d.no_fakeip && !d.effective_kernel_blocked) noFakeCnt++;
			});

			var pills = [];
			pills.push('<span class="pw-pill pw-pill-blue">' + _kwlT("LAN Devices") + ': ' + onlineCnt + '</span>');
			if (isWl) {
				pills.push('<span class="pw-pill pw-pill-green">✓ ' + _kwlT("Whitelisted") + ': ' + wlCnt + '</span>');
			} else {
				pills.push('<span class="pw-pill pw-pill-green">⚡ ' + _kwlT("Kernel Direct Bypass") + ': ' + bypassCnt + '</span>');
			}
			if (gameCnt > 0) {
				pills.push('<span class="pw-pill pw-pill-blue">🚀 ' + _kwlT("Game Accel") + ': ' + gameCnt + '</span>');
			}
			if (portCnt > 0) {
				pills.push('<span class="pw-pill pw-pill-amber">🎮 ' + _kwlT("Port Exempt") + ': ' + portCnt + '</span>');
			}
			if (noFakeCnt > 0) {
				pills.push('<span class="pw-pill pw-pill-amber">🛡 ' + _kwlT("No FakeIP") + ': ' + noFakeCnt + '</span>');
			}
			if (kwState.has_shunt_core) {
				pills.push('<span class="pw-pill pw-pill-purple">🔀 ' + _kwlT("Shunt Device Rules") + ': ' + shuntCnt + '</span>');
			}
			var statBox = document.getElementById("kw_dev_stat_pills");
			if (statBox) statBox.innerHTML = pills.join(" ");

			var addSel = document.getElementById("kw_add_policy");
			if (addSel) {
				var defAdd = isWl ? "kernel_whitelist" : "kernel_bypass";
				addSel.innerHTML = buildPolicyOptionsHtml(defAdd);
			}
		}

		window.kwSetFilter = function(flt) {
			kwState.filter = flt || "all";
			document.querySelectorAll(".kw-filter-chip").forEach(function(btn) {
				btn.classList.toggle("is-on", btn.getAttribute("data-flt") === kwState.filter);
			});
			window.kwRenderDeviceTable();
		};

		window.kwRenderDeviceTable = function() {
			var tbody = document.getElementById("kw_dev_tbody");
			if (!tbody) return;
			var q = (document.getElementById("kw_dev_search")?.value || "").trim().toLowerCase();
			var rows = kwState.devices.filter(function(d) {
				var hasCfg = (d.kernel_policy && d.kernel_policy !== "none") || !!d.no_fakeip || !!d.shunt_node || (d.other_shunt_rules && d.other_shunt_rules.length > 0);
				if (kwState.filter === "configured" && !hasCfg) return false;
				if (kwState.filter === "kernel" && (!d.kernel_policy || d.kernel_policy === "none")) return false;
				if (kwState.filter === "shunt" && !d.shunt_node && !(d.other_shunt_rules && d.other_shunt_rules.length > 0)) return false;
				if (q) {
					var hay = ((d.name || "") + " " + (d.ip || "") + " " + (d.mac || "") + " " + (d.source || "") + " " + (d.shunt_node_label || "")).toLowerCase();
					if (hay.indexOf(q) === -1) return false;
				}
				return true;
			});

			if (!rows.length) {
				tbody.innerHTML = '<tr class="tr placeholder"><td class="td" colspan="4" style="text-align:center;padding:18px;opacity:0.7;">' + _kwlT("No matching LAN devices found.") + '</td></tr>';
				return;
			}

			tbody.innerHTML = rows.map(function(d, idx) {
				var curVal = deriveCurrentSelectValue(d);
				var dotColor = d.online ? "#16a34a" : "#94a3b8";
				var dotTitle = d.online ? "" + _kwlT("Online in DHCP/ARP") + "" : "" + _kwlT("Configured Offline Rule") + "";
				var titleTxt = d.name || d.ip || d.source;
				var idParts = [];
				if (d.ip) idParts.push('<code style="font-size:12px;">' + esc(d.ip) + '</code>');
				if (d.mac) idParts.push('<span style="font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:11.5px;opacity:0.8;">' + esc(d.mac) + '</span>');
				if (!d.ip && !d.mac && d.source) idParts.push('<code style="font-size:12px;">' + esc(d.source) + '</code>');
				if (d.rule_by_dynamic_ip) {
					var rebindBtn = d.mac
						? (' <button type="button" class="btn cbi-button cbi-button-action" style="margin:0 !important;padding:0 6px;font-size:10.5px;line-height:1.5;" data-mac="' + esc(d.mac) + '" data-name="' + esc(d.name || "") + '" data-pol="' + esc(curVal) + '" data-tp="' + esc(d.tcp_ports || "80,443") + '" data-up="' + esc(d.udp_ports || "disable") + '" onclick="kwRebindDeviceToMac(this)">' + _kwlT("Bind MAC") + '</button>')
						: '';
					idParts.push('<div style="margin-top:2px;display:flex;flex-wrap:wrap;align-items:center;gap:4px;"><span class="pw-pill pw-pill-amber" style="font-size:10.5px;" title="' + _kwlT("This policy matches a non-static DHCP IPv4 address and may drift after lease renewal. Bind by MAC or add a Static DHCP Lease.") + '">⚠ ' + _kwlT("Dynamic IP") + '</span>' + rebindBtn + '</div>');
				}

				var devIdx = kwState.devices.indexOf(d);
				var hasAdvTune = (d.kernel_policy === "port_exempt") || (d.kernel_policy === "game_mode" || !!d.game_mode) || !!d.no_fakeip || !!d.rule_by_dynamic_ip || !!(d.custom_remarks && d.custom_remarks !== d.dhcp_name);
				var tuneBtnCls = hasAdvTune ? "btn cbi-button cbi-button-action" : "btn cbi-button cbi-button-neutral";
				var tuneBtn = '<button type="button" class="' + tuneBtnCls + '" style="margin:0 !important;padding:2px 9px;font-size:12px;flex-shrink:0;white-space:nowrap;" title="' + _kwlT("Device Policy Fine-Tuning") + '" onclick="kwOpenDeviceDrawer(' + devIdx + ')">⚙ ' + _kwlT("Tune") + '</button>';
				var delBtn = (!d.online && ((d.kernel_policy && d.kernel_policy !== "none") || d.no_fakeip || d.shunt_node))
					? ('<button type="button" class="btn cbi-button cbi-button-remove" style="margin:0 !important;padding:2px 8px;font-size:12px;flex-shrink:0;" title="' + _kwlT("Remove") + '" data-src="' + esc(d.source) + '" onclick="kwRemoveOfflineDevice(this)">×</button>')
					: '';

				return '<tr class="tr cbi-section-table-row cbi-rowstyle-' + (idx % 2 + 1) + '">'
					+ '<td class="td cbi-value-field" data-title="' + _kwlT("Device / Hostname") + '" style="text-align:left;">'
					+ '<div style="display:flex;align-items:center;gap:7px;">'
					+ '<span style="display:inline-block;width:8px;height:8px;border-radius:50%;background:' + dotColor + ';flex-shrink:0;" title="' + esc(dotTitle) + '"></span>'
					+ '<b style="font-size:13px;cursor:pointer;" onclick="kwOpenDeviceDrawer(' + devIdx + ')">' + esc(titleTxt) + '</b>'
					+ '</div></td>'
					+ '<td class="td cbi-value-field" data-title="' + _kwlT("IP / MAC Identifier") + '" style="text-align:left;">'
					+ '<div style="display:flex;flex-direction:column;gap:2px;">' + idParts.join("") + '</div></td>'
					+ '<td class="td cbi-value-field" data-title="' + _kwlT("Effective Kernel → Shunt Path") + '" style="text-align:left;cursor:pointer;" onclick="kwOpenDeviceDrawer(' + devIdx + ')">'
					+ renderEffectivePathHtml(d) + '</td>'
					+ '<td class="td cbi-value-field" data-title="' + _kwlT("Unified Policy") + '" style="text-align:left;">'
					+ '<div style="display:flex;align-items:center;gap:6px;">'
					+ '<select class="cbi-input-select" style="flex:1 1 auto;width:100% !important;min-width:155px;max-width:215px;margin:0 !important;font-size:12.5px;" data-src="' + esc(d.source) + '" data-name="' + esc(d.name || "") + '" onchange="kwOnPolicyChange(this)">'
					+ buildPolicyOptionsHtml(curVal)
					+ '</select>' + tuneBtn + delBtn + '</div>'
					+ '</td></tr>';
			}).join("");
		};

		window.kwToggleGameMode = function(btn) {
			if (!btn) return;
			var src = btn.getAttribute('data-src') || '';
			var name = btn.getAttribute('data-name') || '';
			var wantGm = btn.getAttribute('data-gm') || '0';
			if (!src) return;
			btn.disabled = true;
			var fd = new FormData();
			fd.append('action', 'toggle_gamemode');
			fd.append('source', src);
			fd.append('remarks', name);
			fd.append('game_mode', wantGm);
			fetch(SAVE_URL, { method: 'POST', body: fd })
				.then(function(r) { return r.json(); })
				.then(function(res) {
					btn.disabled = false;
					if (!res || !res.ok) {
						showToast((res && res.message) || '' + _kwlT("Error") + '', true);
						return;
					}
					syncUnsaved(res);
					showToast((res.hot ? '⚡ ' : '↻ ') + (res.summary || '' + _kwlT("Saved") + ''), false);
					window.kwLoadDevices(false);
				})
				.catch(function() {
					btn.disabled = false;
					showToast('' + _kwlT("Network Error") + '', true);
				});
		};

		window.kwToggleNoFakeIp = function(btn) {
			if (!btn) return;
			var src = btn.getAttribute('data-src') || '';
			var name = btn.getAttribute('data-name') || '';
			var wantNf = btn.getAttribute('data-nf') || '0';
			if (!src) return;
			btn.disabled = true;
			var fd = new FormData();
			fd.append('action', 'toggle_nofakeip');
			fd.append('source', src);
			fd.append('remarks', name);
			fd.append('no_fakeip', wantNf);
			fetch(SAVE_URL, { method: 'POST', body: fd })
				.then(function(r) { return r.json(); })
				.then(function(res) {
					btn.disabled = false;
					if (!res || !res.ok) {
						showToast((res && res.message) || '' + _kwlT("Error") + '', true);
						return;
					}
					syncUnsaved(res);
					showToast((res.hot ? '⚡ ' : '↻ ') + (res.summary || '' + _kwlT("Saved") + ''), false);
					window.kwLoadDevices(false);
				})
				.catch(function() {
					btn.disabled = false;
					showToast('' + _kwlT("Network Error") + '', true);
				});
		};

		window.kwSwitchAccessMode = function(newMode) {
			if (newMode !== "default" && newMode !== "whitelist") return;
			if (newMode === kwState.mode) return;
			var fd = new FormData();
			fd.append("mode", newMode);
			fetch(MODE_URL, { method: "POST", body: fd })
				.then(function(r) { return r.json(); })
				.then(function(res) {
					if (!res || !res.ok) {
						showToast((res && res.message) || "" + _kwlT("Error") + "", true);
						return;
					}
					syncUnsaved(res);
					showToast("⚡ " + (res.message || "" + _kwlT("Access mode updated") + ""), false);
					window.kwLoadDevices(false);
				});
		};

		function postDevicePolicy(source, name, policy, tcpPorts, udpPorts, cb, clearAll) {
			var fd = new FormData();
			fd.append("source", source);
			fd.append("remarks", name || "");
			fd.append("policy", policy);
			if (clearAll) fd.append("clear_all", "1");
			if (tcpPorts != null) fd.append("tcp_ports", tcpPorts);
			if (udpPorts != null) fd.append("udp_ports", udpPorts);
			fetch(SAVE_URL, { method: "POST", body: fd })
				.then(function(r) { return r.json(); })
				.then(function(res) {
					if (!res || !res.ok) {
						showToast((res && res.message) || "" + _kwlT("Error") + "", true);
						if (cb) cb(false);
						return;
					}
					syncUnsaved(res);
					showToast((res.hot ? "⚡ " : "↻ ") + (res.summary || "" + _kwlT("Saved") + ""), !res.hot && res.reloaded);
					window.kwLoadDevices(false);
					if (cb) cb(true);
				})
				.catch(function() {
					showToast("" + _kwlT("Network Error") + "", true);
					if (cb) cb(false);
				});
		}

		window.kwRebindDeviceToMac = function(btn) {
			if (!btn) return;
			var mac = btn.getAttribute("data-mac") || "";
			if (!mac) return;
			var name = btn.getAttribute("data-name") || "";
			var pol = btn.getAttribute("data-pol") || "default";
			var tp = (pol === "kernel_port_exempt") ? (btn.getAttribute("data-tp") || "80,443") : null;
			var up = (pol === "kernel_port_exempt") ? (btn.getAttribute("data-up") || "disable") : null;
			btn.disabled = true;
			postDevicePolicy(mac, name, pol, tp, up, function() {
				btn.disabled = false;
			});
		};

		window.kwOnPolicyChange = function(sel) {
			if (!sel) return;
			var src = sel.getAttribute("data-src") || "";
			var name = sel.getAttribute("data-name") || "";
			var pol = sel.value || "default";
			sel.disabled = true;
			postDevicePolicy(src, name, pol, (pol === "kernel_port_exempt" ? "80,443" : null), (pol === "kernel_port_exempt" ? "disable" : null), function() {
				sel.disabled = false;
			});
		};

		window.kwSavePortExempt = function(btn) {
			if (!btn) return;
			var box = btn.closest(".kw-port-box");
			if (!box) return;
			var tpInp = box.querySelector(".kw-tp-inp");
			var upInp = box.querySelector(".kw-up-inp");
			var tp = sanitizeNetStr(tpInp ? tpInp.value : "", true) || "disable";
			var up = sanitizeNetStr(upInp ? upInp.value : "", true) || "disable";
			if (tpInp && tp !== "disable") tpInp.value = tp;
			if (upInp && up !== "disable") upInp.value = up;
			btn.disabled = true;
			postDevicePolicy(btn.getAttribute("data-src") || "", btn.getAttribute("data-name") || "", "kernel_port_exempt", tp, up, function() {
				btn.disabled = false;
			});
		};

		window.kwRemoveOfflineDevice = function(btn) {
			if (!btn) return;
			var src = btn.getAttribute("data-src") || "";
			if (!src) return;
			btn.disabled = true;
			postDevicePolicy(src, "", "default", null, null, function() {
				btn.disabled = false;
			}, true);
		};

		function isValidLanDevSource(src) {
			if (!src) return false;
			var s = src.replace(/-/g, ":");
			if (window.pwIsValidMac && window.pwIsValidMac(s)) return true;
			if (window.pwIsValidCidrOrIp && window.pwIsValidCidrOrIp(src)) return true;
			return /^[0-9a-fA-F]{2}(:[0-9a-fA-F]{2}){5}$/.test(s) || /^(\d{1,3}\.){3}\d{1,3}(\/\d{1,2})?$/.test(src) || (src.indexOf(":") !== -1 && /^[0-9a-fA-F:.\/]+$/.test(src));
		}

		window.kwAddCustomDevice = function(btn) {
			var srcInp = document.getElementById("kw_add_source");
			var rmkInp = document.getElementById("kw_add_remarks");
			var polSel = document.getElementById("kw_add_policy");
			var src = sanitizeNetStr(srcInp ? srcInp.value : "", false);
			if (srcInp && src) srcInp.value = src;
			if (!src || !isValidLanDevSource(src)) {
				var msg = _kwlT("Please enter a valid MAC address, IPv4/IPv6 address, or CIDR subnet.");
				if (srcInp && window.pwFocusFieldError) window.pwFocusFieldError(srcInp, msg, { noToast: true });
				else if (srcInp) srcInp.focus();
				showToast("⚠ " + msg, true);
				return;
			}
			var pol = polSel ? polSel.value : "kernel_bypass";
			if (btn) btn.disabled = true;
			postDevicePolicy(src, (rmkInp?.value || "").trim(), pol, (pol === "kernel_port_exempt" ? "80,443" : null), (pol === "kernel_port_exempt" ? "disable" : null), function(ok) {
				if (btn) btn.disabled = false;
				if (ok) {
					if (srcInp) srcInp.value = "";
					if (rmkInp) rmkInp.value = "";
				}
			});
		};


		function renderIfacePills() {
			var box = document.getElementById("kw_iface_pills");
			if (!box) return;
			var sel = Array.isArray(kwState.lan_ifaces) ? kwState.lan_ifaces : [];
			var avail = Array.isArray(kwState.avail_lan_ifaces) ? kwState.avail_lan_ifaces : [];
			var seen = {};
			var items = [];
			avail.forEach(function(it) {
				if (it && it.name && !seen[it.name]) {
					seen[it.name] = true;
					items.push({ name: it.name, label: it.label || it.name });
				}
			});
			sel.forEach(function(nm) {
				if (nm && !seen[nm]) {
					seen[nm] = true;
					items.push({ name: nm, label: nm });
				}
			});
			var isAll = sel.length === 0;
			var html = '<button type="button" class="pw-bare-btn kw-iface-pill' + (isAll ? ' is-on' : '') + '" onclick="kwToggleLanIface(\'\')">'
				+ (isAll ? '✓ ' : '') + '' + _kwlT("All LAN Interfaces (Default)") + '</button>';
			items.forEach(function(it) {
				var on = !isAll && sel.indexOf(it.name) !== -1;
				html += '<button type="button" class="pw-bare-btn kw-iface-pill' + (on ? ' is-on' : '') + '" data-ifname="' + esc(it.name) + '" onclick="kwToggleLanIface(this.getAttribute(\'data-ifname\'))">'
					+ (on ? '✓ ' : '') + esc(it.label) + '</button>';
			});
			box.innerHTML = html;
		}

		window.kwToggleLanIface = function(ifname) {
			var cur = Array.isArray(kwState.lan_ifaces) ? kwState.lan_ifaces.slice() : [];
			if (!ifname) {
				if (cur.length === 0) return;
				cur = [];
			} else {
				var idx = cur.indexOf(ifname);
				if (idx !== -1) {
					cur.splice(idx, 1);
				} else {
					cur.push(ifname);
				}
			}
			var fd = new FormData();
			fd.append("ifaces", cur.join(" "));
			fetch(IFACE_URL, { method: "POST", body: fd })
				.then(function(r) { return r.json(); })
				.then(function(res) {
					if (!res || !res.ok) {
						showToast((res && res.message) || "" + _kwlT("Failed to update LAN interface scope") + "", true);
						return;
					}
					kwState.lan_ifaces = Array.isArray(res.lan_ifaces) ? res.lan_ifaces : [];
					renderIfacePills();
					syncUnsaved(res);
					showToast("✓ " + (res.message || "" + _kwlT("Updated") + ""), false);
				})
				.catch(function() {
					showToast("" + _kwlT("Network Error") + "", true);
				});
		};


		/* ================================================================
		 * Per-Device Fine-Tuning Zero-Residue Side Drawer
		 * ================================================================ */
		var kwActiveDrawerDev = null;
		var kwDrawerEscBound = false;

		function buildDrawerFlowOptionsHtml(selectedVal) {
			var html = "";
			if (kwState.mode === "whitelist") {
				html += '<option value="default"' + (selectedVal === "default" ? ' selected="selected"' : '') + '>⚡ ' + _kwlT("Not Whitelisted (Kernel Direct)") + '</option>';
				html += '<option value="kernel_whitelist"' + (selectedVal === "kernel_whitelist" ? ' selected="selected"' : '') + '>✓ ' + _kwlT("Allow Proxy (Follow Global / Shunt)") + '</option>';
			} else {
				html += '<option value="default"' + (selectedVal === "default" ? ' selected="selected"' : '') + '>🌐 ' + _kwlT("Follow Global / Default Shunt") + '</option>';
				html += '<option value="kernel_bypass"' + (selectedVal === "kernel_bypass" ? ' selected="selected"' : '') + '>⚡ ' + _kwlT("Kernel Direct Bypass (NAS / PT / IoT)") + '</option>';
			}
			if (kwState.has_shunt_core && kwState.node_options.length > 0) {
				var baseItems = [], byGrp = {}, grpOrder = [];
				kwState.node_options.forEach(function(it) {
					var val = "shunt:" + it.key;
					var entry = { val: val, label: it.label, group: it.group || "" };
					if (!entry.group) baseItems.push(entry);
					else {
						if (!byGrp[entry.group]) { byGrp[entry.group] = []; grpOrder.push(entry.group); }
						byGrp[entry.group].push(entry);
					}
				});
				var grpTitle = (kwState.mode === "whitelist")
					? "" + _kwlT("Whitelist + Pin Simple Shunt Outbound") + ""
					: "" + _kwlT("Simple Shunt Device Outbound (Zero Extra RAM)") + "";
				html += '<optgroup label="' + esc(grpTitle) + '">';
				baseItems.forEach(function(e) {
					html += '<option value="' + esc(e.val) + '"' + (selectedVal === e.val ? ' selected="selected"' : '') + '>🔀 ' + esc(e.label) + '</option>';
				});
				html += '</optgroup>';
				grpOrder.forEach(function(g) {
					html += '<optgroup label="🔀 ' + esc(g) + '">';
					byGrp[g].forEach(function(e) {
						html += '<option value="' + esc(e.val) + '"' + (selectedVal === e.val ? ' selected="selected"' : '') + '>' + esc(e.label) + '</option>';
					});
					html += '</optgroup>';
				});
			}
			return html;
		}

		function showDeviceDrawerErr(msg) {
			var el = document.getElementById("kw_dtd_err");
			if (!el) return;
			if (!msg) { el.style.display = "none"; el.textContent = ""; return; }
			el.textContent = "⚠ " + msg;
			el.style.display = "block";
		}

		function bindDeviceDrawerKeysOnce() {
			if (kwDrawerEscBound) return;
			kwDrawerEscBound = true;
			document.addEventListener("keydown", function(ev) {
				var mask = document.getElementById("kw_dev_tune_drawer_mask");
				if (!mask || !mask.classList.contains("is-open")) return;
				if (ev.key === "Escape") {
					ev.preventDefault();
					ev.stopPropagation();
					window.kwCloseDeviceDrawer();
				} else if (ev.key === "Enter" && ev.target && ev.target.tagName === "INPUT" && ev.target.type !== "checkbox" && ev.target.type !== "button") {
					ev.preventDefault();
					window.kwSaveDeviceDrawer();
				}
			}, true);
		}

		window.kwSetDtdPortPreset = function(field, val) {
			var inp = document.getElementById(field === "tp" ? "kw_dtd_tp" : "kw_dtd_up");
			if (inp) {
				inp.value = val;
				window.kwSyncDeviceDrawerUi();
			}
		};

		window.kwSyncDeviceDrawerUi = function() {
			showDeviceDrawerErr("");
			var flowSel = document.getElementById("kw_dtd_flow_pol");
			var scopeSel = document.getElementById("kw_dtd_port_scope");
			var portSec = document.getElementById("kw_dtd_port_sec");
			var customPorts = document.getElementById("kw_dtd_custom_ports_wrap");
			var dnsSec = document.getElementById("kw_dtd_dns_sec");
			var nfChk = document.getElementById("kw_dtd_nofake");
			var preview = document.getElementById("kw_dtd_preview_bar");
			if (!flowSel || !scopeSel) return;

			var flowVal = flowSel.value || "default";
			var isBypassed = (flowVal === "kernel_bypass") || (kwState.mode === "whitelist" && flowVal === "default");
			if (portSec) portSec.style.display = isBypassed ? "none" : "flex";
			if (dnsSec) dnsSec.style.display = isBypassed ? "none" : "flex";
			var pScope = scopeSel.value || "follow";
			if (customPorts) customPorts.style.display = (!isBypassed && pScope === "port_exempt") ? "flex" : "none";
			if (window.pwSetReqStar) {
				var srcWrapEl = document.getElementById("kw_dtd_src_inp_wrap");
				window.pwSetReqStar("kw_dtd_src_inp", !!(srcWrapEl && srcWrapEl.style.display !== "none"), _kwlT("Required field"));
			}

			if (preview) {
				var d = kwActiveDrawerDev;
				var pills = [];
				if (d) {
					pills.push('<span class="pw-pill ' + (d.online ? 'pw-pill-green' : 'pw-pill-slate') + '">' + (d.online ? '● ' + _kwlT("Online in DHCP/ARP") : '○ ' + _kwlT("Configured Offline Rule")) + '</span>');
					if (d.is_static_lease) {
						pills.push('<span class="pw-pill pw-pill-blue">' + _kwlT("Static DHCP Lease") + '</span>');
					}
				}
				if (isBypassed) {
					pills.push('<span class="pw-pill pw-pill-green">⚡ ' + (kwState.mode === "whitelist" ? _kwlT("Kernel Direct (Unwhitelisted)") : _kwlT("Kernel Direct Bypass (FlowOffload / NAT1)")) + '</span>');
				} else {
					if (pScope === "game_mode") {
						pills.push('<span class="pw-pill pw-pill-blue">🚀 ' + _kwlT("Full-Port 1:65535") + '</span>');
					} else if (pScope === "port_exempt") {
						var tp = sanitizeNetStr((document.getElementById("kw_dtd_tp") || {}).value || "", true) || "disable";
						var up = sanitizeNetStr((document.getElementById("kw_dtd_up") || {}).value || "", true) || _kwlT("Direct");
						pills.push('<span class="pw-pill pw-pill-amber">🎮 TCP ' + esc(tp) + ' / UDP ' + esc(up) + '</span>');
					}
					var selFlowOpt = (flowSel.options && flowSel.selectedIndex >= 0) ? flowSel.options[flowSel.selectedIndex] : null;
					var fTxt = (selFlowOpt && selFlowOpt.text) ? selFlowOpt.text : flowVal;
					pills.push('<span class="pw-pill pw-pill-purple">' + esc(fTxt) + '</span>');
					if (nfChk && nfChk.checked) {
						pills.push('<span class="pw-pill pw-pill-amber">🛡 ' + _kwlT("Real DNS (No FakeIP)") + '</span>');
					}
				}
				preview.innerHTML = pills.join("");
			}
		};

		window.kwOpenDeviceDrawer = function(devIdx) {
			var mask = document.getElementById("kw_dev_tune_drawer_mask");
			if (!mask) return;
			if (mask.parentNode !== document.body) document.body.appendChild(mask);
			if (typeof window.pwSyncNativeTheme === "function") window.pwSyncNativeTheme();
			bindDeviceDrawerKeysOnce();

			var d = (typeof devIdx === "number" && devIdx >= 0 && kwState.devices[devIdx]) ? kwState.devices[devIdx] : null;
			kwActiveDrawerDev = d;

			var ttl = document.getElementById("kw_dtd_title");
			if (ttl) ttl.textContent = d ? (_kwlT("Device Policy Fine-Tuning") + " · " + (d.name || d.ip || d.source)) : _kwlT("Add Offline Device / Subnet Rule");

			document.getElementById("kw_dtd_old_src").value = d ? (d.source || "") : "";
			var bindWrap = document.getElementById("kw_dtd_bind_sel_wrap");
			var bindSel = document.getElementById("kw_dtd_bind_sel");
			var srcWrap = document.getElementById("kw_dtd_src_inp_wrap");
			var srcInp = document.getElementById("kw_dtd_src_inp");

			if (d && d.mac && d.ip) {
				bindWrap.style.display = "";
				srcWrap.style.display = "none";
				var macUp = d.mac.toUpperCase();
				var curIsIp = (String(d.source || "").toLowerCase() === String(d.ip).toLowerCase());
				var selSrc = (curIsIp && !d.rule_by_dynamic_ip) ? d.ip : macUp;
				bindSel.innerHTML = '<option value="' + esc(macUp) + '"' + (selSrc === macUp ? ' selected="selected"' : '') + '>' + esc(macUp) + ' — ' + esc(_kwlT("Bind by MAC Address (Recommended, survives DHCP IP changes)")) + '</option>'
					+ '<option value="' + esc(d.ip) + '"' + (selSrc === d.ip ? ' selected="selected"' : '') + '>' + esc(d.ip) + ' — ' + esc(_kwlT("Match by IP Address")) + '</option>';
			} else {
				bindWrap.style.display = "none";
				srcWrap.style.display = "";
				var initSrc = d ? (d.source || d.mac || d.ip || "") : ((document.getElementById("kw_add_source") || {}).value || "").trim();
				srcInp.value = initSrc;
			}

			var initRmk = d ? (d.custom_remarks || d.name || "") : ((document.getElementById("kw_add_remarks") || {}).value || "").trim();
			document.getElementById("kw_dtd_remarks").value = initRmk;

			var flowVal = "default";
			var pScope = "follow";
			if (d) {
				if (d.kernel_policy === "bypass") {
					flowVal = "kernel_bypass";
				} else if (d.shunt_node) {
					flowVal = "shunt:" + d.shunt_node;
				} else if (kwState.mode === "whitelist" && (d.kernel_policy === "whitelist" || d.kernel_policy === "game_mode" || d.game_mode || d.kernel_policy === "port_exempt")) {
					flowVal = "kernel_whitelist";
				} else {
					flowVal = "default";
				}
				if (d.kernel_policy === "game_mode" || d.game_mode) pScope = "game_mode";
				else if (d.kernel_policy === "port_exempt") pScope = "port_exempt";
			} else {
				flowVal = (kwState.mode === "whitelist") ? "kernel_whitelist" : "kernel_bypass";
			}

			var flowSel = document.getElementById("kw_dtd_flow_pol");
			flowSel.innerHTML = buildDrawerFlowOptionsHtml(flowVal);
			flowSel.value = flowVal;
			if (!flowSel.value) flowSel.value = "default";

			document.getElementById("kw_dtd_port_scope").value = pScope;
			document.getElementById("kw_dtd_tp").value = (d && d.tcp_ports) ? d.tcp_ports : "80,443";
			document.getElementById("kw_dtd_up").value = (d && d.udp_ports && d.udp_ports !== "disable") ? d.udp_ports : "";
			document.getElementById("kw_dtd_nofake").checked = d ? (!!d.no_fakeip || (pScope === "game_mode" && d.no_fakeip !== false)) : false;

			var otherBox = document.getElementById("kw_dtd_other_rules");
			if (otherBox) {
				if (d && Array.isArray(d.other_shunt_rules) && d.other_shunt_rules.length > 0) {
					otherBox.innerHTML = '📌 <a href="' + SHUNT_URL + '" style="font-weight:600;text-decoration:underline;">' + esc(d.other_shunt_rules.join(", ")) + ' →</a>';
					otherBox.style.display = "block";
				} else {
					otherBox.style.display = "none";
				}
			}

			var hasExistingRule = !!(d && ((d.kernel_policy && d.kernel_policy !== "none") || d.no_fakeip || d.shunt_node || d.custom_remarks));
			var rstBtn = document.getElementById("kw_dtd_reset_btn");
			if (rstBtn) rstBtn.style.display = hasExistingRule ? "" : "none";
			if (window.pwClearScopeErrors) window.pwClearScopeErrors(mask, "kw_dtd_err");

			window.kwSyncDeviceDrawerUi();
			mask.classList.add("is-open");
			if (!d) {
				setTimeout(function() { if (srcInp) srcInp.focus(); }, 40);
			}
		};

		window.kwCloseDeviceDrawer = function() {
			var mask = document.getElementById("kw_dev_tune_drawer_mask");
			if (mask) mask.classList.remove("is-open");
			showDeviceDrawerErr("");
		};

		window.kwResetDeviceDrawer = function() {
			if (!kwActiveDrawerDev || !kwActiveDrawerDev.source) return;
			var rstBtn = document.getElementById("kw_dtd_reset_btn");
			if (rstBtn) rstBtn.disabled = true;
			postDevicePolicy(kwActiveDrawerDev.source, "", "default", null, null, function(ok) {
				if (rstBtn) rstBtn.disabled = false;
				if (ok) window.kwCloseDeviceDrawer();
			}, true);
		};

		window.kwSaveDeviceDrawer = function() {
			var mask = document.getElementById("kw_dev_tune_drawer_mask");
			if (window.pwClearScopeErrors) window.pwClearScopeErrors(mask, "kw_dtd_err");
			else showDeviceDrawerErr("");
			var bindWrap = document.getElementById("kw_dtd_bind_sel_wrap");
			var useBindSel = !!(bindWrap && bindWrap.style.display !== "none");
			var srcInpEl = document.getElementById("kw_dtd_src_inp");
			var rawSrc = useBindSel
				? ((document.getElementById("kw_dtd_bind_sel") || {}).value || "")
				: ((srcInpEl || {}).value || "");
			var src = sanitizeNetStr(rawSrc, false);
			if (!useBindSel && srcInpEl && src) srcInpEl.value = src;
			if (!src || !isValidLanDevSource(src)) {
				var srcMsg = _kwlT("Please enter a valid MAC address, IPv4/IPv6 address, or CIDR subnet.");
				if (!useBindSel && window.pwFocusFieldError) window.pwFocusFieldError("kw_dtd_src_inp", srcMsg, { bannerId: "kw_dtd_err" });
				else showDeviceDrawerErr(srcMsg);
				return;
			}

			var flowVal = (document.getElementById("kw_dtd_flow_pol") || {}).value || "default";
			var pScope = (document.getElementById("kw_dtd_port_scope") || {}).value || "follow";
			var isBypassed = (flowVal === "kernel_bypass") || (kwState.mode === "whitelist" && flowVal === "default");
			var tpEl = document.getElementById("kw_dtd_tp");
			var upEl = document.getElementById("kw_dtd_up");
			var tpClean = sanitizeNetStr((tpEl || {}).value || "", true);
			var upClean = sanitizeNetStr((upEl || {}).value || "", true);
			if (tpEl && tpClean && tpClean !== "disable") tpEl.value = tpClean;
			if (upEl && upClean && upClean !== "disable") upEl.value = upClean;
			var tp = tpClean || "disable";
			var up = upClean || "disable";

			if (!isBypassed && pScope === "port_exempt") {
				var checkP = function(v) { return window.pwIsValidPortSpec ? window.pwIsValidPortSpec(v) : /^(\d+(:\d+)?)(,\d+(:\d+)?)*$/.test(v); };
				var badTp = (tp !== "disable" && !checkP(tp));
				var badUp = (up !== "disable" && !checkP(up));
				if (badTp || badUp || (tp === "disable" && up === "disable")) {
					var pMsg = _kwlT("Invalid port or port range (e.g. 80,443,1000:2000)");
					var badEl = badUp ? "kw_dtd_up" : "kw_dtd_tp";
					if (window.pwFocusFieldError) window.pwFocusFieldError(badEl, pMsg, { bannerId: "kw_dtd_err" });
					else showDeviceDrawerErr(pMsg);
					return;
				}
			}

			var customRmk = ((document.getElementById("kw_dtd_remarks") || {}).value || "").trim();
			if (kwActiveDrawerDev && customRmk === (kwActiveDrawerDev.dhcp_name || "") && !kwActiveDrawerDev.custom_remarks) {
				customRmk = "";
			}

			var saveBtn = document.getElementById("kw_dtd_save_btn");
			var origTxt = saveBtn ? saveBtn.textContent : "";
			if (saveBtn) {
				saveBtn.disabled = true;
				saveBtn.textContent = "⏳ " + _kwlT("Saving...");
			}

			var fd = new FormData();
			fd.append("action", "save_tune");
			fd.append("source", src);
			fd.append("old_source", (document.getElementById("kw_dtd_old_src") || {}).value || "");
			fd.append("remarks", (kwActiveDrawerDev && kwActiveDrawerDev.dhcp_name) || "");
			fd.append("custom_remarks", customRmk);
			fd.append("flow_policy", flowVal);
			fd.append("port_scope", isBypassed ? "follow" : pScope);
			if (!isBypassed && pScope === "port_exempt") {
				fd.append("tcp_ports", tp);
				fd.append("udp_ports", up);
			}
			fd.append("no_fakeip", (!isBypassed && document.getElementById("kw_dtd_nofake").checked) ? "1" : "0");

			fetch(SAVE_URL, { method: "POST", body: fd, credentials: "same-origin" })
				.then(function(r) { return r.json(); })
				.then(function(res) {
					if (saveBtn) { saveBtn.disabled = false; saveBtn.textContent = origTxt; }
					if (!res || !res.ok) {
						showDeviceDrawerErr((res && res.message) || _kwlT("Error"));
						return;
					}
					window.kwCloseDeviceDrawer();
					syncUnsaved(res);
					showToast((res.hot ? "⚡ " : "↻ ") + (res.summary || _kwlT("Saved")), !res.hot && res.reloaded);
					if (!kwActiveDrawerDev) {
						var qSrc = document.getElementById("kw_add_source");
						var qRmk = document.getElementById("kw_add_remarks");
						if (qSrc) qSrc.value = "";
						if (qRmk) qRmk.value = "";
					}
					window.kwLoadDevices(false);
				})
				.catch(function() {
					if (saveBtn) { saveBtn.disabled = false; saveBtn.textContent = origTxt; }
					showDeviceDrawerErr(_kwlT("Network Error"));
				});
		};

		window.kwLoadDevices = function(manualToast) {
			XHR.get(LIST_URL, { full: "1" }, function(x, data) {
				if (!x || x.status !== 200 || !data || !data.ok) {
					showToast("" + _kwlT("Failed to load LAN devices") + "", true);
					return;
				}
				kwState.mode = data.lan_access_mode || "default";
				kwState.lan_ifaces = Array.isArray(data.lan_ifaces) ? data.lan_ifaces : [];
				kwState.avail_lan_ifaces = Array.isArray(data.avail_lan_ifaces) ? data.avail_lan_ifaces : [];
				kwState.has_shunt_core = !!data.has_shunt_core;
				kwState.is_shunt_active = !!data.is_shunt_active;
				kwState.global_enabled = !!data.global_enabled;
				kwState.fakedns_enabled = !!data.fakedns_enabled;
				kwState.udp_core_disabled = !!data.udp_core_disabled;
				kwState.devices = Array.isArray(data.devices) ? data.devices : [];
				kwState.node_options = Array.isArray(data.node_options) ? data.node_options : [];
				syncModeCardsAndStats();
				renderIfacePills();
				window.kwRenderDeviceTable();
				if (manualToast) showToast("✓ " + _kwlT("LAN device list refreshed") + "", false);
			});
		};

		document.addEventListener("DOMContentLoaded", function() {
			window.kwLoadDevices(false);
		});
	})();
