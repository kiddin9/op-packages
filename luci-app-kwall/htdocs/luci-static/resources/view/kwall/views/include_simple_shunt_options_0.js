/* KWall Static View Bundle: include_simple_shunt_options_0 (browser-cached, named context) */
var __KWL_C_include_simple_shunt_options_0 = (window.kwlPopCtx ? window.kwlPopCtx('include_simple_shunt_options_0') : ((window.__KWL_Q && window.__KWL_Q.include_simple_shunt_options_0 && window.__KWL_Q.include_simple_shunt_options_0.shift()) || { V: {}, R: {} }));
var _kwlT = window._kwlT || function(k) { return (window._KWL_I18N && window._KWL_I18N[k] != null) ? window._KWL_I18N[k] : k; };
const shunt = {
		tab() {
			if ((__KWL_C_include_simple_shunt_options_0.R.tab_name)) {
			const shunt_taboption = document.getElementById("container." + __KWL_C_include_simple_shunt_options_0.V.config + "." + __KWL_C_include_simple_shunt_options_0.V.section_id + "." + __KWL_C_include_simple_shunt_options_0.V.tab_name + "")
				|| document.querySelector('[id^="container.' + __KWL_C_include_simple_shunt_options_0.V.config + '."][id$=".' + __KWL_C_include_simple_shunt_options_0.V.tab_name + '"]')
				|| document.querySelector('.cbi-tabcontainer[data-tab="' + __KWL_C_include_simple_shunt_options_0.V.tab_name + '"]');
			const shunt_inner = document.getElementById("cbi-" + __KWL_C_include_simple_shunt_options_0.V.config + "-" + __KWL_C_include_simple_shunt_options_0.V.section_type + "");
			if (shunt_inner) {
				const cand = (shunt_inner.closest && shunt_inner.closest(".cbi-section")) || shunt_inner;
				const shunt_card = (cand !== shunt_inner && cand.querySelector && cand.querySelector(".cbi-tabcontainer")) ? shunt_inner : cand;
				if (shunt_taboption && shunt_card.parentElement !== shunt_taboption && !shunt_card.contains(shunt_taboption)) {
					shunt_taboption.appendChild(shunt_card);
				}
				shunt_inner.classList.add("pw-shunt-mounted");
				shunt_card.classList.add("pw-shunt-mounted");
			}
			}
		}
	};

	shunt.tab();

	(function() {
		const INIT_CORE_TYPE = "" + __KWL_C_include_simple_shunt_options_0.V.v_pcdata_init_core_type + "";
		const COPY_RULE_URL = "" + __KWL_C_include_simple_shunt_options_0.V.copy_rule_url + "";
		const EXTEDIT_BASE = "" + __KWL_C_include_simple_shunt_options_0.V.extedit_base + "";
		const FROM_QUERY = "" + __KWL_C_include_simple_shunt_options_0.V.from_query + "";
		const IS_ACTIVE_SHUNT = (__KWL_C_include_simple_shunt_options_0.R.is_active_shunt);
		const RULE_DETAIL_URL = "" + __KWL_C_include_simple_shunt_options_0.V.url_shunt_rule_detail + "";
		const RULE_SAVE_URL = "" + __KWL_C_include_simple_shunt_options_0.V.url_shunt_rule_save + "";
		const RULE_DEL_URL = "" + __KWL_C_include_simple_shunt_options_0.V.url_shunt_rule_delete + "";
		const LAN_DEV_URL = "" + __KWL_C_include_simple_shunt_options_0.V.url_lan_devices_list + "";
		const DRAWER_NODE_OPTS = (__KWL_C_include_simple_shunt_options_0.R.drawer_node_opts);
		const DRAWER_FB_OPTS = (__KWL_C_include_simple_shunt_options_0.R.drawer_fb_opts);
		const RULE_SHADOW_META = (__KWL_C_include_simple_shunt_options_0.R.r_json_stringify_rule_shadow_meta_or);

		let drCurrentId = "";
		let drCurrentRev = "";
		let drInsertBeforeId = "";
		let drInsertBeforeName = "";
		let drCatalog = [];
		let drSelectedRs = new Set();
		let drFallbackIds = [];
		let drLanDevices = [];

		function escHtml(s) {
			return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) {
				return ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c];
			});
		}

		function syncLuciUnsavedIndicator(res) {
			if (res && typeof res.uci_changes_count === "number" && window.L && L.ui && L.ui.changes && typeof L.ui.changes.setIndicator === "function") {
				try { L.ui.changes.setIndicator(res.uci_changes_count); } catch (e) {}
			}
		}

		function populateDrawerNodeSelect(selectedKey) {
			const sel = document.getElementById("pw_dr_node");
			if (!sel) return;
			let html = "";
			const byGrp = {};
			const grpOrder = [];
			DRAWER_NODE_OPTS.forEach(function(item) {
				if (!item.group) {
					html += '<option value="' + escHtml(item.key) + '">' + escHtml(item.label) + '</option>';
				} else {
					if (!byGrp[item.group]) { byGrp[item.group] = []; grpOrder.push(item.group); }
					byGrp[item.group].push(item);
				}
			});
			grpOrder.forEach(function(g) {
				html += '<optgroup label="' + escHtml(g) + '">';
				byGrp[g].forEach(function(item) {
					html += '<option value="' + escHtml(item.key) + '">' + escHtml(item.label) + '</option>';
				});
				html += '</optgroup>';
			});
			sel.innerHTML = html;
			sel.value = selectedKey || "_default";
			if (!sel.value) sel.value = "_default";
			window.pwSyncDrawerOutboundUi();
		}

		function findFbNodeLabel(nid) {
			for (let i = 0; i < DRAWER_FB_OPTS.length; i++) {
				if (DRAWER_FB_OPTS[i].key === nid) return DRAWER_FB_OPTS[i].label || nid;
			}
			for (let i = 0; i < DRAWER_NODE_OPTS.length; i++) {
				if (DRAWER_NODE_OPTS[i].key === nid) return DRAWER_NODE_OPTS[i].label || nid;
			}
			return nid;
		}

		window.pwRenderDrawerFallbacks = function() {
			const sel = document.getElementById("pw_dr_node");
			const primary = (sel && sel.value) || "_default";
			drFallbackIds = (drFallbackIds || []).filter(function(id, idx, arr) {
				return id && id !== primary && id.indexOf("_") !== 0 && arr.indexOf(id) === idx;
			});
			const chipsBox = document.getElementById("pw_dr_fb_chips");
			if (chipsBox) {
				if (!drFallbackIds.length) {
					chipsBox.innerHTML = '<span style="font-size:12px;opacity:0.65;">' + _kwlT("No dedicated fallback nodes added yet (optional).") + '</span>';
				} else {
					chipsBox.innerHTML = drFallbackIds.map(function(nid, idx) {
						const upBtn = idx > 0
							? '<button type="button" class="pw-bare-btn" style="cursor:pointer;opacity:0.78;padding:0 2px;" title="↑" onclick="window.pwMoveDrawerFallback(' + idx + ',-1)">↑</button>'
							: '';
						const dnBtn = idx < drFallbackIds.length - 1
							? '<button type="button" class="pw-bare-btn" style="cursor:pointer;opacity:0.78;padding:0 2px;" title="↓" onclick="window.pwMoveDrawerFallback(' + idx + ',1)">↓</button>'
							: '';
						return '<span class="pw-dr-chip is-on" style="cursor:default;gap:5px;">'
							+ '<span style="opacity:0.72;font-size:11px;">#' + (idx + 1) + '</span> '
							+ escHtml(findFbNodeLabel(nid)) + ' ' + upBtn + dnBtn
							+ '<button type="button" class="pw-bare-btn" style="cursor:pointer;font-weight:700;opacity:0.85;padding:0 2px;" onclick="window.pwRemoveDrawerFallback(' + idx + ')">×</button>'
							+ '</span>';
					}).join("");
				}
			}
			const addSel = document.getElementById("pw_dr_fb_add");
			if (addSel) {
				const chosen = new Set(drFallbackIds);
				chosen.add(primary);
				let html = '<option value="">' + _kwlT("+ Add fallback node...") + '</option>';
				const byGrp = {};
				const grpOrder = [];
				DRAWER_FB_OPTS.forEach(function(item) {
					if (!item || !item.key || chosen.has(item.key)) return;
					const g = item.group || "";
					if (!g) {
						html += '<option value="' + escHtml(item.key) + '">' + escHtml(item.label) + '</option>';
					} else {
						if (!byGrp[g]) { byGrp[g] = []; grpOrder.push(g); }
						byGrp[g].push(item);
					}
				});
				grpOrder.forEach(function(g) {
					html += '<optgroup label="' + escHtml(g) + '">';
					byGrp[g].forEach(function(item) {
						html += '<option value="' + escHtml(item.key) + '">' + escHtml(item.label) + '</option>';
					});
					html += '</optgroup>';
				});
				addSel.innerHTML = html;
				addSel.value = "";
			}
		};

		window.pwAddDrawerFallback = function(nid) {
			if (!nid) return;
			if (drFallbackIds.indexOf(nid) === -1) drFallbackIds.push(nid);
			window.pwRenderDrawerFallbacks();
		};

		window.pwMoveDrawerFallback = function(idx, delta) {
			const dst = idx + delta;
			if (idx < 0 || idx >= drFallbackIds.length || dst < 0 || dst >= drFallbackIds.length) return;
			const tmp = drFallbackIds[idx];
			drFallbackIds[idx] = drFallbackIds[dst];
			drFallbackIds[dst] = tmp;
			window.pwRenderDrawerFallbacks();
		};

		window.pwRemoveDrawerFallback = function(idx) {
			if (idx < 0 || idx >= drFallbackIds.length) return;
			drFallbackIds.splice(idx, 1);
			window.pwRenderDrawerFallbacks();
		};

		window.pwSyncDrawerOutboundUi = function() {
			const sel = document.getElementById("pw_dr_node");
			const val = (sel && sel.value) || "_default";
			const kwWrap = document.getElementById("pw_dr_kw_wrap");
			if (kwWrap) {
				kwWrap.style.display = (val === "_auto_keyword") ? "" : "none";
			}
			if (window.pwSetReqStar) {
				window.pwSetReqStar("pw_dr_remarks", true, _kwlT("Required field"));
				window.pwSetReqStar("pw_dr_auto_kw", val === "_auto_keyword", _kwlT("Required field"));
			}
			const isSpecial = isSpecialShuntTarget(val, false);
			const fbWrap = document.getElementById("pw_dr_fb_wrap");
			const fbHint = document.getElementById("pw_dr_fb_hint");
			if (fbWrap) {
				fbWrap.style.display = isSpecial ? "none" : "";
			}
			if (!isSpecial) {
				window.pwRenderDrawerFallbacks();
				if (fbHint) fbHint.style.display = "none";
			} else if (fbHint) {
				if (val === "_default") {
					fbHint.textContent = "💡 " + _kwlT("Follows Default Outbound & its fallback nodes; select a specific proxy node above to configure dedicated rule fallbacks.") + "";
					fbHint.style.display = "";
				} else if (val === "_ai_sticky" || val.indexOf("_auto_") === 0) {
					fbHint.textContent = "⚡ " + _kwlT("Dynamic pool automatically fails over across matching nodes without manual fallback setup.") + "";
					fbHint.style.display = "";
				} else {
					fbHint.style.display = "none";
				}
			}
		};

		function syncDrawerThemeSurface() {
			const panel = document.getElementById("pw_shunt_drawer_panel");
			const refSec = document.querySelector(".cbi-section");
			if (!panel || !refSec) return;
			const cs = window.getComputedStyle(refSec);
			if (cs && cs.backgroundColor && cs.backgroundColor !== "rgba(0, 0, 0, 0)" && cs.backgroundColor !== "transparent") {
				panel.style.backgroundColor = cs.backgroundColor;
				panel.style.color = cs.color || "";
			}
		}

		window.pwRenderRuleSetChips = function() {
			const box = document.getElementById("pw_dr_rs_chips");
			const cnt = document.getElementById("pw_dr_rs_cnt");
			if (cnt) cnt.textContent = String(drSelectedRs.size);
			if (!box) return;
			const kw = (document.getElementById("pw_dr_rs_search")?.value || "").trim().toLowerCase();
			const items = drCatalog.slice().sort(function(a, b) {
				const aOn = drSelectedRs.has(a.key) ? 0 : 1;
				const bOn = drSelectedRs.has(b.key) ? 0 : 1;
				if (aOn !== bOn) return aOn - bOn;
				return 0;
			}).filter(function(it) {
				if (!kw) return true;
				return it.key.toLowerCase().indexOf(kw) !== -1
					|| (it.label || "").toLowerCase().indexOf(kw) !== -1
					|| (it.group || "").toLowerCase().indexOf(kw) !== -1;
			});
			if (!items.length) {
				box.innerHTML = '<span style="font-size:12px;opacity:0.68;">' + _kwlT("No matching rule sets") + '</span>';
				return;
			}
			box.innerHTML = items.map(function(it) {
				const on = drSelectedRs.has(it.key);
				return '<button type="button" class="pw-bare-btn pw-dr-chip' + (on ? ' is-on' : '') + '" data-rs="' + escHtml(it.key) + '" title="' + escHtml(it.key) + '" onclick="pwToggleRuleSetChip(this.getAttribute(\'data-rs\'))">'
					+ (on ? '✓ ' : '') + escHtml(it.label)
					+ '<span style="opacity:0.6;font-size:10.5px;">' + escHtml(it.group || "") + '</span>'
					+ '</button>';
			}).join("");
		};

		window.pwToggleRuleSetChip = function(key) {
			if (!key) return;
			if (drSelectedRs.has(key)) drSelectedRs.delete(key);
			else drSelectedRs.add(key);
			window.pwRenderRuleSetChips();
		};

		window.pwRefreshDeviceChipHighlights = function() {
			const box = document.getElementById("pw_dr_dev_chips");
			const ta = document.getElementById("pw_dr_sources");
			if (!box) return;
			if (!drLanDevices.length) {
				box.innerHTML = '<span style="font-size:12px;opacity:0.7;">' + _kwlT("No active LAN DHCP/ARP devices detected; enter IP, MAC, or hostname manually below.") + '</span>';
				return;
			}
			const curLow = (ta ? ta.value : "").toLowerCase();
			let anySelectedBlocked = false;
			box.innerHTML = drLanDevices.map(function(d, idx) {
				const hasMac = d.mac && curLow.indexOf(d.mac.toLowerCase()) !== -1;
				const hasIp = d.ip && curLow.indexOf(d.ip.toLowerCase()) !== -1;
				const hasName = d.name && curLow.indexOf(d.name.toLowerCase()) !== -1;
				const isOn = hasMac || hasIp || hasName;
				if (isOn && d.effective_kernel_blocked) anySelectedBlocked = true;
				const label = (d.name ? (d.name + " · ") : "") + (d.ip || d.mac || d.source);
				const kTag = d.effective_kernel_blocked ? ' <span style="color:#d97706;font-size:10.5px;">⚡' + _kwlT("Kernel Bypassed") + '</span>' : '';
				return '<button type="button" class="pw-bare-btn pw-dr-chip' + (isOn ? ' is-on' : '') + '" title="' + escHtml((d.name || "") + " " + (d.ip || "") + " " + (d.mac || "")) + '" onclick="pwToggleLanDevice(' + idx + ')">'
					+ (isOn ? '✓ ' : '+ ') + escHtml(label) + kTag
					+ '</button>';
			}).join("");
			const recBox = document.getElementById("pw_dr_kernel_reconcile_box");
			if (recBox) recBox.style.display = anySelectedBlocked ? "block" : "none";
		};

		window.pwToggleLanDevice = function(idx) {
			const d = drLanDevices[idx];
			const ta = document.getElementById("pw_dr_sources");
			const mode = document.getElementById("pw_dr_dev_mode")?.value || "mac";
			if (!d || !ta) return;
			let tok = "";
			if (mode === "hostname") tok = d.name || d.mac || d.ip;
			else if (mode === "ip") tok = d.ip || d.mac;
			else tok = d.mac || d.ip;
			if (!tok) return;

			const lines = ta.value.split(/\r?\n/).map(function(s) { return s.trim(); }).filter(Boolean);
			const candsLow = [d.mac, d.ip, d.name].filter(Boolean).map(function(x) { return x.toLowerCase(); });
			let removed = false;
			const next = [];
			lines.forEach(function(ln) {
				if (candsLow.indexOf(ln.toLowerCase()) !== -1 || ln.toLowerCase() === tok.toLowerCase()) {
					removed = true;
				} else {
					next.push(ln);
				}
			});
			if (!removed) next.push(tok);
			ta.value = next.join("\n");
			window.pwRefreshDeviceChipHighlights();
			if (!removed && !drCurrentId) {
				const topChk = document.getElementById("pw_dr_place_top");
				if (topChk) topChk.checked = true;
			}
			const rmkInp = document.getElementById("pw_dr_remarks");
			if (!removed && rmkInp && !rmkInp.value.trim()) {
				rmkInp.value = "" + _kwlT("Device Policy") + ": " + (d.name || tok);
			}
		};

		function syncDrawerInsertSlotUi() {
			const topWrap = document.getElementById("pw_dr_top_wrap");
			const slotPill = document.getElementById("pw_dr_insert_slot_pill");
			const slotTxt = document.getElementById("pw_dr_insert_slot_txt");
			if (drCurrentId) {
				if (topWrap) topWrap.style.display = "none";
				if (slotPill) slotPill.style.display = "none";
				return;
			}
			if (drInsertBeforeId) {
				if (topWrap) topWrap.style.display = "none";
				document.getElementById("pw_dr_place_top").checked = false;
				if (slotTxt) slotTxt.textContent = "📍 " + _kwlT("Insert above") + ": 「" + (drInsertBeforeName || drInsertBeforeId) + "」";
				if (slotPill) slotPill.style.display = "inline-flex";
			} else {
				if (slotPill) slotPill.style.display = "none";
				if (topWrap) topWrap.style.display = "inline-flex";
			}
		}

		window.pwClearDrawerInsertSlot = function() {
			drInsertBeforeId = "";
			drInsertBeforeName = "";
			document.getElementById("pw_dr_place_top").checked = true;
			syncDrawerInsertSlotUi();
		};

		window.pwOpenShuntDrawer = function(rid, focusDevice, opts) {
			const mask = document.getElementById("pw_shunt_drawer_mask");
			if (!mask) return;
			syncDrawerThemeSurface();
			drCurrentId = (rid && rid !== "__new__") ? rid : "";
			drInsertBeforeId = (!drCurrentId && opts && opts.insertBeforeId) ? String(opts.insertBeforeId) : "";
			drInsertBeforeName = (!drCurrentId && opts && opts.insertBeforeName) ? String(opts.insertBeforeName) : "";
			window._pwDrFocusDevice = !!focusDevice;
			if (window.pwClearScopeErrors) window.pwClearScopeErrors(mask);
			mask.classList.add("is-open");

			document.getElementById("pw_dr_title").textContent = drCurrentId
				? "" + _kwlT("Edit Shunt Rule") + ""
				: (focusDevice ? "" + _kwlT("New LAN Device Policy") + "" : "" + _kwlT("New Shunt Rule") + "");
			document.getElementById("pw_dr_subtitle").textContent = focusDevice
				? "" + _kwlT("Device policies are placed at the top of the pipeline so specified LAN clients match first") + ""
				: "" + _kwlT("Configure built-in rule sets, domains, IPs, or source devices without leaving the pipeline") + "";

			const delBtn = document.getElementById("pw_dr_del_btn");
			if (delBtn) delBtn.style.display = drCurrentId ? "" : "none";
			document.getElementById("pw_dr_place_top").checked = (!drCurrentId && !drInsertBeforeId);
			syncDrawerInsertSlotUi();
			const rsSearchInp = document.getElementById("pw_dr_rs_search");
			if (rsSearchInp) rsSearchInp.value = "";
			const dLintBox = document.getElementById("pw_dr_domains_lint");
			if (dLintBox) { dLintBox.innerHTML = ""; dLintBox.style.display = "none"; }
			const iLintBox = document.getElementById("pw_dr_ips_lint");
			if (iLintBox) { iLintBox.innerHTML = ""; iLintBox.style.display = "none"; }

			const fullLink = document.getElementById("pw_dr_full_link");
			if (fullLink) {
				fullLink.style.display = "";
				if (drCurrentId) {
					fullLink.href = EXTEDIT_BASE + "/" + encodeURIComponent(drCurrentId) + (FROM_QUERY ? ("?" + FROM_QUERY) : "");
					fullLink.onclick = null;
				} else {
					fullLink.href = "#";
					fullLink.onclick = function(ev) {
						if (ev) ev.preventDefault();
						const rand6 = Math.random().toString(36).slice(2, 8).padEnd(6, "a");
						const draftId = "spl_new_" + rand6;
						const qp = new URLSearchParams(FROM_QUERY || "");
						const rmkVal = (document.getElementById("pw_dr_remarks")?.value || "").trim();
						const nodeVal = document.getElementById("pw_dr_node")?.value || "_default";
						if (rmkVal) qp.set("remarks", rmkVal);
						if (nodeVal) qp.set("node", nodeVal);
						if (drInsertBeforeId) qp.set("before", drInsertBeforeId);
						try {
							if (window.sessionStorage) {
								sessionStorage.setItem("kwl_seed_" + draftId, JSON.stringify({
									ts: Date.now(),
									fields: {
										domains: document.getElementById("pw_dr_domains")?.value || "",
										ip_cidrs: document.getElementById("pw_dr_ips")?.value || "",
										port: (document.getElementById("pw_dr_port")?.value || "").trim(),
										auto_keyword: (document.getElementById("pw_dr_auto_kw")?.value || "").trim()
									}
								}));
							}
						} catch (e) {}
						const qs = qp.toString().replace(/\+/g, "%20");
						window.location.href = EXTEDIT_BASE + "/" + encodeURIComponent(draftId) + (qs ? ("?" + qs) : "");
					};
				}
			}

			drCurrentRev = "";
			XHR.get(RULE_DETAIL_URL, { id: drCurrentId || "__new__" }, function(x, data) {
				if (!x || x.status !== 200 || !data || !data.ok) {
					if (window.pwToast) window.pwToast("" + _kwlT("Failed to load rule details.") + "", "warn"); else alert("" + _kwlT("Failed to load rule details.") + "");
					window.pwCloseShuntDrawer();
					return;
				}
				drCatalog = data.catalog || [];
				const r = data.rule || {};
				drCurrentRev = r.rev || "";
				drSelectedRs = new Set(r.rule_sets || []);
				document.getElementById("pw_dr_remarks").value = r.remarks || "";
				document.getElementById("pw_dr_enabled").checked = (r.enabled !== "0");
				document.getElementById("pw_dr_invert").checked = (r.invert === "1");
				var wChk = document.getElementById("pw_dr_warp_exit"); if (wChk) wChk.checked = (r.warp_exit === "1");
				var cHint = document.getElementById("pw_dr_clean_hint"); if (cHint) cHint.style.display = "none";
				document.getElementById("pw_dr_auto_kw").value = r.auto_keyword || "";
				document.getElementById("pw_dr_domains").value = r.domains || "";
				document.getElementById("pw_dr_ips").value = r.ip_cidrs || "";
				document.getElementById("pw_dr_sources").value = r.sources || "";
				document.getElementById("pw_dr_rs_urls").value = (r.rule_set_urls || []).join("\n");
				document.getElementById("pw_dr_port").value = r.port || "";
				document.getElementById("pw_dr_network").value = r.network || "tcp,udp";
				drFallbackIds = Array.isArray(r.fallback_nodes) ? r.fallback_nodes.slice() : [];
				populateDrawerNodeSelect(r.node || (focusDevice ? "_direct" : "_default"));
				window.pwRenderRuleSetChips();
				window.pwRefreshDeviceChipHighlights();
				if (focusDevice) {
					document.getElementById("pw_dr_sources").focus();
				} else if (!drCurrentId) {
					document.getElementById("pw_dr_remarks").focus();
				}
			});

			XHR.get(LAN_DEV_URL, null, function(x, data) {
				if (x && x.status === 200 && data && data.ok) {
					drLanDevices = data.devices || [];
					window.pwRefreshDeviceChipHighlights();
				}
			});
		};

		window.pwCloseShuntDrawer = function() {
			const mask = document.getElementById("pw_shunt_drawer_mask");
			if (mask) mask.classList.remove("is-open");
		};

		window.pwSmartCleanDrawerRules = function() {
			var dTa = document.getElementById("pw_dr_domains");
			var iTa = document.getElementById("pw_dr_ips");
			var hint = document.getElementById("pw_dr_clean_hint");
			if (!dTa || !iTa) return;
			var domOut = [], domSeen = {}, ipOut = [], ipSeen = {}, movedIp = 0, skipped = 0;
			function pushDom(v) { if (v && !domSeen[v]) { domSeen[v] = 1; domOut.push(v); } }
			function pushIp(v) { if (v && !ipSeen[v]) { ipSeen[v] = 1; ipOut.push(v); } }
			function parseLine(raw, fromIpBox) {
				var s = String(raw || "").replace(/\s+#.*$/, "").trim();
				if (!s || s.indexOf("#") === 0 || s.indexOf("//") === 0 || s.indexOf(";") === 0) return;
				s = s.replace(/^[-+]\s+/, "").replace(/^['"]|['"]$/g, "").trim();
				var cm = /^(DOMAIN-SUFFIX|HOST-SUFFIX|DOMAIN|HOST|DOMAIN-KEYWORD|HOST-KEYWORD|IP-CIDR|IP-CIDR6)\s*,\s*([^,]+)(?:,.*)?$/i.exec(s);
				if (cm) {
					var kind = cm[1].toUpperCase(), val = cm[2].trim();
					if (kind === "IP-CIDR" || kind === "IP-CIDR6") { pushIp(val); if (!fromIpBox) movedIp++; return; }
					if (kind === "DOMAIN" || kind === "HOST") { pushDom("full:" + val.toLowerCase()); return; }
					if (kind === "DOMAIN-KEYWORD" || kind === "HOST-KEYWORD") { pushDom("keyword:" + val.toLowerCase()); return; }
					pushDom(val.replace(/^\.+/, "").toLowerCase()); return;
				}
				var hm = /^(?:0\.0\.0\.0|127\.0\.0\.1|::1|::)\s+([A-Za-z0-9._-]+)$/.exec(s);
				if (hm) {
					var hh = hm[1].toLowerCase();
					if (hh !== "localhost" && hh.indexOf(".") > 0) pushDom("full:" + hh);
					else skipped++;
					return;
				}
				if (/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//.test(s)) {
					var uh = s.replace(/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//, "").split(/[/?#:]/)[0].toLowerCase();
					if (uh && uh.indexOf(".") > 0) { pushDom("full:" + uh); return; }
				}
				if (/^(?:\d{1,3}\.){3}\d{1,3}(?:\/\d{1,2})?$/.test(s) || (/^[0-9a-fA-F:]+(?:\/\d{1,3})?$/.test(s) && s.indexOf(":") >= 0 && s.indexOf("full:") !== 0 && s.indexOf("domain:") !== 0 && s.indexOf("geosite:") !== 0 && s.indexOf("geoip:") !== 0 && s.indexOf("regexp:") !== 0 && s.indexOf("keyword:") !== 0)) {
					pushIp(s.indexOf("/") < 0 && s.indexOf(":") < 0 ? (s + "/32") : s);
					if (!fromIpBox) movedIp++;
					return;
				}
				if (s.indexOf("+.") === 0 || s.indexOf("*.") === 0) s = s.slice(2);
				else if (s.charAt(0) === ".") s = s.slice(1);
				if (/^(full:|domain:|keyword:|regexp:|geosite:)/i.test(s) || /^[A-Za-z0-9._-]+\.[A-Za-z0-9._-]+$/.test(s)) {
					pushDom(s);
				} else if (fromIpBox && /^geoip:/i.test(s)) {
					pushIp(s.toLowerCase());
				} else {
					skipped++;
				}
			}
			(dTa.value || "").split(/\r?\n/).forEach(function(l) { parseLine(l, false); });
			(iTa.value || "").split(/\r?\n/).forEach(function(l) { parseLine(l, true); });
			dTa.value = domOut.join("\n");
			iTa.value = ipOut.join("\n");
			if (hint) {
				hint.style.display = "inline-flex";
				hint.className = "pw-pill " + (skipped > 0 ? "pw-pill-amber" : "pw-pill-green");
				hint.textContent = "✓ " + (domOut.length + ipOut.length) + " " + _kwlT("cleaned") + "" + (movedIp > 0 ? (" · " + movedIp + " IP→CIDR") : "") + (skipped > 0 ? (" · ⚠ " + skipped + " " + _kwlT("skipped") + "") : "");
			}
		};

		window.pwToggleShuntRowWarp = function(rid, btn, ev) {
			if (ev) { ev.preventDefault(); ev.stopPropagation(); }
			if (!rid) return;
			var fd = new FormData();
			fd.append("scope", "rule:" + rid);
			fetch("" + __KWL_C_include_simple_shunt_options_0.V.url_toggle_warp_clean_exit + "", { method: "POST", body: fd })
				.then(function(r) { return r.json(); })
				.then(function(res) {
					if (res && res.ok) {
						if (!res.warp_active && btn && btn.parentNode) btn.parentNode.removeChild(btn);
						var m = res.warp_active ? "" + _kwlT("Enabled channel WARP Clean Exit") + "" : "" + _kwlT("Disabled channel WARP Clean Exit") + "";
						if (window.pwToast) window.pwToast(window.pwFormatReloadTierMsg ? window.pwFormatReloadTierMsg(res.reload_tier || "core", m) : m, "ok");
					}
				});
		};

		window.pwInsertDrawerPrefix = function(taId, pfx, isSuffix) {
			const ta = document.getElementById(taId);
			if (!ta) return;
			const val = ta.value || "";
			const s = ta.selectionStart || 0;
			const e = ta.selectionEnd || 0;
			const ls = val.lastIndexOf("\n", Math.max(0, s - 1)) + 1;
			let le = val.indexOf("\n", e);
			if (le === -1) le = val.length;
			const chunk = val.slice(ls, le);
			const next = !chunk.trim() ? pfx : chunk.split("\n").map(function(ln) {
				const t = ln.trim();
				if (!t || t.charAt(0) === "#") return ln;
				return isSuffix ? (t.replace(/\/\d+$/, "") + pfx) : (pfx + t.replace(/^(full:|domain:|keyword:|regexp:|geosite:)/i, ""));
			}).join("\n");
			ta.value = val.slice(0, ls) + next + val.slice(le);
			ta.focus();
			ta.setSelectionRange(ls + next.length, ls + next.length);
			window.pwScheduleDrawerLint();
		};

		let drLintTimer = null;
		window.pwScheduleDrawerLint = function() {
			if (drLintTimer) clearTimeout(drLintTimer);
			drLintTimer = setTimeout(function() {
				const dTa = document.getElementById("pw_dr_domains");
				const dBox = document.getElementById("pw_dr_domains_lint");
				if (dTa && dBox) {
					const dErrs = [];
					String(dTa.value || "").split(/\r?\n/).forEach(function(ln, idx) {
						const t = ln.trim();
						if (!t || t.charAt(0) === "#") return;
						if (/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//.test(t) || (!/^regexp:/i.test(t) && /[/?]/.test(t))) {
							dErrs.push("⚠ " + _kwlT("Line") + " " + (idx + 1) + ": " + _kwlT("contains URL scheme/path (click Smart Clean Rules)") + "");
						}
					});
					dBox.innerHTML = dErrs.slice(0, 3).map(escHtml).join("<br/>");
					dBox.style.display = dErrs.length ? "block" : "none";
				}
				const iTa = document.getElementById("pw_dr_ips");
				const iBox = document.getElementById("pw_dr_ips_lint");
				if (iTa && iBox) {
					const iErrs = [];
					String(iTa.value || "").split(/\r?\n/).forEach(function(ln, idx) {
						const t = ln.replace(/#.*$/, "").trim();
						if (!t || /^geoip:/i.test(t)) return;
						const m = t.match(/^([^/]+)\/(\d+)$/);
						if (m) {
							const p = parseInt(m[2], 10);
							const is6 = m[1].indexOf(":") !== -1;
							if ((!is6 && p > 32) || (is6 && p > 128)) iErrs.push("⚠ " + _kwlT("Line") + " " + (idx + 1) + ": " + _kwlT("invalid IP or CIDR prefix length") + "");
						} else if (/[a-zA-Z]/.test(t) && t.indexOf(":") === -1) {
							iErrs.push("⚠ " + _kwlT("Line") + " " + (idx + 1) + ": " + _kwlT("invalid IP or CIDR prefix length") + "");
						}
					});
					iBox.innerHTML = iErrs.slice(0, 3).map(escHtml).join("<br/>");
					iBox.style.display = iErrs.length ? "block" : "none";
				}
			}, 200);
		};

		window.pwSaveDrawerRule = function(applyNow, btn) {
			const mask = document.getElementById("pw_shunt_drawer_mask");
			if (window.pwClearScopeErrors) window.pwClearScopeErrors(mask);
			const portInp = document.getElementById("pw_dr_port");
			const normPort = window.pwNormNetStr ? window.pwNormNetStr(portInp ? portInp.value : "", "ports") : (portInp ? portInp.value.trim() : "");
			if (portInp && portInp.value !== normPort) portInp.value = normPort;

			const payload = {
				id: drCurrentId,
				expected_rev: drCurrentRev,
				remarks: (document.getElementById("pw_dr_remarks").value || "").trim(),
				node: document.getElementById("pw_dr_node").value || "_default",
				auto_keyword: (document.getElementById("pw_dr_auto_kw").value || "").trim(),
				fallback_nodes: isSpecialShuntTarget(document.getElementById("pw_dr_node").value || "_default", false) ? [] : drFallbackIds.slice(),
				enabled: document.getElementById("pw_dr_enabled").checked ? "1" : "0",
				invert: document.getElementById("pw_dr_invert").checked ? "1" : "0",
				warp_exit: document.getElementById("pw_dr_warp_exit")?.checked ? "1" : "0",
				place_top: document.getElementById("pw_dr_place_top").checked,
				insert_before_rid: drCurrentId ? "" : drInsertBeforeId,
				rule_sets: Array.from(drSelectedRs),
				rule_set_urls: document.getElementById("pw_dr_rs_urls").value || "",
				domains: document.getElementById("pw_dr_domains").value || "",
				ip_cidrs: document.getElementById("pw_dr_ips").value || "",
				sources: document.getElementById("pw_dr_sources").value || "",
				port: normPort,
				network: document.getElementById("pw_dr_network").value || "tcp,udp",
				auto_unblock_kernel: !!(document.getElementById("pw_dr_auto_unblock_kernel")?.checked),
				apply: !!applyNow
			};
			if (!payload.remarks) {
				if (window.pwFocusFieldError) window.pwFocusFieldError("pw_dr_remarks", _kwlT("Remark cannot be empty."), { toast: true });
				else { document.getElementById("pw_dr_remarks").focus(); if (window.pwToast) window.pwToast(_kwlT("Remark cannot be empty."), "warn"); }
				return;
			}
			if (payload.node === "_auto_keyword" && !payload.auto_keyword) {
				if (window.pwFocusFieldError) window.pwFocusFieldError("pw_dr_auto_kw", _kwlT("Dynamic Match Keywords cannot be empty when Custom Keyword Auto-Pool is selected."), { toast: true });
				return;
			}
			if (payload.port && window.pwIsValidPortSpec && !window.pwIsValidPortSpec(payload.port)) {
				if (window.pwFocusFieldError) window.pwFocusFieldError("pw_dr_port", _kwlT("Invalid port or port range (e.g. 80,443,1000:2000)"), { toast: true });
				return;
			}
			const rsuLines = String(payload.rule_set_urls || "").split(/\r?\n/).map(function(s) { return s.trim(); }).filter(function(s) { return s && s.charAt(0) !== "#"; });
			for (let ri = 0; ri < rsuLines.length; ri++) {
				const rv = rsuLines[ri];
				const okRsu = /^https?:\/\/\S+$/i.test(rv) || /^local:\/\S+$/.test(rv) || /^\/\S+$/.test(rv)
					|| /^(geosite[/:])?[A-Za-z0-9!@._-]+$/i.test(rv) || /^geoip[/:][A-Za-z0-9!@._-]+$/i.test(rv);
				if (!okRsu) {
					if (window.pwFocusFieldError) window.pwFocusFieldError("pw_dr_rs_urls", rv + " " + _kwlT("Not true format, please re-enter!"), { toast: true });
					return;
				}
			}
			if (!drCurrentId) {
				const hasNonComment = function(txt) {
					return String(txt || "").split(/\r?\n/).some(function(l) { const t = l.trim(); return t !== "" && t.charAt(0) !== "#"; });
				};
				if (payload.rule_sets.length === 0 && rsuLines.length === 0 && !hasNonComment(payload.domains) && !hasNonComment(payload.ip_cidrs) && !hasNonComment(payload.sources) && !payload.port) {
					const condEl = window._pwDrFocusDevice ? "pw_dr_sources" : "pw_dr_domains";
					if (window.pwFocusFieldError) window.pwFocusFieldError(condEl, _kwlT("Please configure at least one matching condition (rule sets, domains, IP/CIDR, source devices, inbound, protocol, or port)."), { toast: true });
					return;
				}
			}
			if (btn) btn.disabled = true;
			const fd = new FormData();
			fd.append("data", JSON.stringify(payload));
			fetch(RULE_SAVE_URL, { method: "POST", body: fd })
				.then(function(r) { return r.json(); })
				.then(function(res) {
					if (btn) btn.disabled = false;
					if (!res || !res.ok) {
						if (window.pwToast) window.pwToast((res && res.message) ? res.message : "" + _kwlT("Error") + "", "warn"); else alert((res && res.message) ? res.message : "" + _kwlT("Error") + "");
						return;
					}
					syncLuciUnsavedIndicator(res);
					if (res.reloaded && res.reload_mode) {
						try {
							sessionStorage.setItem("kwall_apply_toast", JSON.stringify({
								mode: res.reload_mode,
								ts: Date.now()
							}));
						} catch (e) {}
					}
					window.pwCloseShuntDrawer();
					if (window.pwReloadKeepingTab) window.pwReloadKeepingTab("rules");
					else window.location.reload();
				})
				.catch(function() {
					if (btn) btn.disabled = false;
					if (window.pwToast) window.pwToast("" + _kwlT("Network Error") + "", "warn"); else alert("" + _kwlT("Network Error") + "");
				});
		};

		window.pwDeleteDrawerRule = function() {
			if (!drCurrentId) return;
			const rmk = (document.getElementById("pw_dr_remarks") && document.getElementById("pw_dr_remarks").value || "").trim() || drCurrentId;
			const execDelRule = function() {
				const fd = new FormData();
				fd.append("id", drCurrentId);
				fd.append("apply", IS_ACTIVE_SHUNT ? "1" : "0");
				fetch(RULE_DEL_URL, { method: "POST", body: fd })
					.then(function(r) { return r.json(); })
					.then(function(res) {
						if (res && res.ok) {
							syncLuciUnsavedIndicator(res);
							if (res.reloaded && res.reload_mode) {
								try {
									sessionStorage.setItem("kwall_apply_toast", JSON.stringify({
										mode: res.reload_mode,
										ts: Date.now()
									}));
								} catch (e) {}
							}
							window.pwCloseShuntDrawer();
							if (window.pwReloadKeepingTab) window.pwReloadKeepingTab("rules");
							else window.location.reload();
						}
					});
			};
			if (typeof window.pwConfirmModal === "function") {
				window.pwConfirmModal({
					title: "" + _kwlT("Delete this shunt rule?") + "",
					message: rmk,
					confirmText: "" + _kwlT("Delete") + "",
					cancelText: "" + _kwlT("Cancel") + "",
					danger: true,
					onConfirm: execDelRule
				});
				return;
			}
			if (!window.confirm("" + _kwlT("Delete this shunt rule?") + " (" + rmk + ")")) return;
			execDelRule();
		};

		function isSpecialShuntTarget(val, allowDefault) {
			if (!val || val === "" || val === "_direct" || val === "_blackhole") return true;
			if (!allowDefault && (val === "_default" || val === "_ai_sticky" || val.indexOf("_auto_") === 0)) return true;
			return false;
		}

		const ADV_OPTS = [
			"type", "simple_kernel_bypass",
			"domainStrategy", "domainMatcher",
			"health_check_interval", "failback_tolerance",
			"_div_spl_rs", "ruleset_url_base", "ruleset_update_interval"
		];

		const SINGBOX_ONLY_OPTS = {
			failback_tolerance: true,
			_div_spl_rs: true,
			ruleset_url_base: true,
			ruleset_update_interval: true
		};

		function resolveCbiControl(section, opt) {
			const cbid = "cbid." + __KWL_C_include_simple_shunt_options_0.V.config + "." + section + "." + opt;
			const byName = document.getElementsByName(cbid);
			if (byName && byName.length > 0) {
				for (let i = 0; i < byName.length; i++) {
					if (byName[i].type !== "hidden") return byName[i];
				}
				return byName[0];
			}
			const byWidgetId = document.getElementById("widget." + cbid);
			if (byWidgetId) return byWidgetId;
			const byId = document.getElementById(cbid);
			if (byId) {
				if (byId.tagName === "INPUT" || byId.tagName === "SELECT" || byId.tagName === "TEXTAREA") {
					return byId;
				}
				if (byId.querySelector) {
					const inner = byId.querySelector('input:not([type="hidden"]), select, textarea, input[type="hidden"]');
					if (inner) return inner;
				}
				return byId;
			}
			return null;
		}

		function readPreHydratedUiWidget(section, opt) {
			const row = document.getElementById("cbi-" + __KWL_C_include_simple_shunt_options_0.V.config + "-" + section + "-" + opt);
			if (!row || !row.querySelector) return undefined;
			const holder = row.querySelector("[data-ui-widget]");
			if (!holder) return undefined;
			try {
				const args = JSON.parse(holder.getAttribute("data-ui-widget") || "[]");
				if (Array.isArray(args) && args.length >= 2) {
					return args[1];
				}
			} catch (e) {}
			return undefined;
		}

		function readCbiChecked(section, opt, defaultChecked) {
			const cbid = "cbid." + __KWL_C_include_simple_shunt_options_0.V.config + "." + section + "." + opt;
			const wrapper = document.getElementById(cbid);
			if (wrapper && window.L && L.dom && typeof L.dom.findClassInstance === "function") {
				try {
					const inst = L.dom.findClassInstance(wrapper);
					if (inst && typeof inst.isChecked === "function") {
						return !!inst.isChecked();
					}
				} catch (e) {}
			}
			const ctrl = resolveCbiControl(section, opt);
			if (ctrl) {
				if (ctrl.tagName === "INPUT" && (ctrl.type === "checkbox" || ctrl.type === "radio")) {
					return !!ctrl.checked;
				}
				if (ctrl.querySelector) {
					const cb = ctrl.querySelector('input[type="checkbox"]');
					if (cb) return !!cb.checked;
				}
			}
			const preVal = readPreHydratedUiWidget(section, opt);
			if (preVal !== undefined) {
				return String(preVal) === "1" || preVal === true;
			}
			return !!defaultChecked;
		}

		function readCbiValue(section, opt, fallbackVal) {
			const cbid = "cbid." + __KWL_C_include_simple_shunt_options_0.V.config + "." + section + "." + opt;
			const wrapper = document.getElementById(cbid);
			if (wrapper && window.L && L.dom && typeof L.dom.findClassInstance === "function") {
				try {
					const inst = L.dom.findClassInstance(wrapper);
					if (inst && typeof inst.getValue === "function") {
						const v = inst.getValue();
						if (Array.isArray(v)) return v[0] || "";
						return (v !== undefined && v !== null) ? String(v) : "";
					}
				} catch (e) {}
			}
			const ctrl = resolveCbiControl(section, opt);
			if (ctrl && typeof ctrl.value === "string") {
				return ctrl.value;
			}
			const preVal = readPreHydratedUiWidget(section, opt);
			if (preVal !== undefined && preVal !== null) {
				return Array.isArray(preVal) ? String(preVal[0] || "") : String(preVal);
			}
			return fallbackVal;
		}

		function findSimpleRow(opt) {
			const direct = document.getElementById("cbi-" + __KWL_C_include_simple_shunt_options_0.V.config + "-" + __KWL_C_include_simple_shunt_options_0.V.section_id + "-" + opt);
			if (direct) return direct;
			const ctrl = resolveCbiControl("" + __KWL_C_include_simple_shunt_options_0.V.section_id + "", opt);
			if (ctrl && ctrl.closest) {
				const row = ctrl.closest(".cbi-value");
				if (row) return row;
			}
			if (typeof getOption === "function") {
				const inp = getOption("" + __KWL_C_include_simple_shunt_options_0.V.config + "", "" + __KWL_C_include_simple_shunt_options_0.V.section_id + "", opt);
				if (inp && inp.closest) {
					const row = inp.closest(".cbi-value");
					if (row) return row;
				}
			}
			return null;
		}

		function syncSimpleHeaderDepends() {
			const defVal = readCbiValue("" + __KWL_C_include_simple_shunt_options_0.V.section_id + "", "default_node", "_direct") || "_direct";
			const isProxyDef = !isSpecialShuntTarget(defVal, false);

			const fbRow = findSimpleRow("default_fallback_nodes");
			if (fbRow) {
				fbRow.classList.toggle("shunt_hidden", !isProxyDef);
				fbRow.style.display = isProxyDef ? "" : "none";
			}
			const preRow = findSimpleRow("default_proxy_tag");
			if (preRow) {
				preRow.classList.toggle("shunt_hidden", !isProxyDef);
				preRow.style.display = isProxyDef ? "" : "none";
			}

			const rsBaseVal = readCbiValue("" + __KWL_C_include_simple_shunt_options_0.V.section_id + "", "ruleset_url_base", "");
			const isLocalRs = (rsBaseVal === "local");

			ADV_OPTS.forEach(function(opt) {
				const row = findSimpleRow(opt);
				if (!row) return;
				let hide = false;
				if (opt === "ruleset_update_interval") {
					hide = isLocalRs;
				}
				row.classList.toggle("shunt_hidden", hide);
				row.style.display = hide ? "none" : "";
			});

			return false;
		}

		function syncSimpleRow(row, isFakeOn) {
			if (!row || !row.id) return;
			const sid = row.id.replace("cbi-" + __KWL_C_include_simple_shunt_options_0.V.config + "-", "");
			if (!sid) return;
			const val = readCbiValue(sid, "node", "");

			const fbMain = document.getElementById("cbid." + __KWL_C_include_simple_shunt_options_0.V.config + "." + sid + ".fallback_nodes.main");
			if (fbMain) {
				const hideFb = isSpecialShuntTarget(val, false);
				const fbTd = fbMain.closest && fbMain.closest(".td, td");
				const fbWrap = (fbMain.parentElement && fbMain.parentElement !== fbTd) ? fbMain.parentElement : fbMain;
				fbMain.classList.toggle("shunt_hidden", hideFb);
				fbWrap.classList.toggle("shunt_hidden", hideFb);
				if (fbTd) {
					fbTd.classList.toggle("pw-cell-na", hideFb);
					let naHint = fbTd.querySelector(".pw-fb-na-hint");
					if (hideFb) {
						if (!naHint) {
							naHint = document.createElement("div");
							naHint.className = "pw-fb-na-hint";
							fbTd.appendChild(naHint);
						}
						const kind = (val === "_default") ? "def" : ((val === "_ai_sticky" || val.indexOf("_auto_") === 0) ? "pool" : "na");
						if (naHint.getAttribute("data-kind") !== kind) {
							naHint.setAttribute("data-kind", kind);
							if (kind === "def") {
								naHint.innerHTML = '<button type="button" class="pw-bare-btn pw-pill pw-pill-slate" style="font-size:11.5px;opacity:0.86;cursor:pointer;" title="' + _kwlT("Inherits Default Outbound & Default Fallback Nodes above (select a specific proxy node on the left to configure dedicated rule fallbacks)") + '" onclick="if(window.pwScrollToDefaultOutbound)window.pwScrollToDefaultOutbound()">↑ ' + _kwlT("Follows Default Fallbacks") + '</button>';
							} else if (kind === "pool") {
								naHint.innerHTML = '<span class="pw-pill pw-pill-blue" style="font-size:11.5px;opacity:0.88;" title="' + _kwlT("Dynamic pool automatically benchmarks and fails over across matching nodes (select a specific proxy node on the left for manual fallback order)") + '">⚡ ' + _kwlT("Auto-Pool Failover") + '</span>';
							} else {
								naHint.innerHTML = '<span style="font-size:12px;opacity:0.52;" title="' + _kwlT("Select a specific proxy node on the left to configure fallback nodes") + '">— ' + _kwlT("Select proxy node to set") + '</span>';
							}
						}
						naHint.style.display = "inline-flex";
					} else if (naHint) {
						naHint.style.display = "none";
					}
				}
			}


		}

		function injectRuleActionButtons(tbl) {
			if (!tbl) return;
			const headRow = tbl.querySelector("tr.cbi-section-table-titles");
			const firstBodyRow = tbl.querySelector("tr.cbi-section-table-row");
			if (headRow && firstBodyRow && headRow.children.length < firstBodyRow.children.length) {
				const actTh = document.createElement(headRow.children[0] ? headRow.children[0].tagName : "th");
				actTh.className = "th cbi-section-table-cell cbi-section-actions";
				headRow.appendChild(actTh);
			}
			const secRoot = (tbl.closest && tbl.closest(".cbi-section")) || tbl;
			const createWrap = tbl.querySelector(".cbi-section-create") || (secRoot && secRoot.querySelector && secRoot.querySelector(".cbi-section-create"));
			if (createWrap) {
				const addBtn = createWrap.querySelector('.cbi-button-add, input[name^="cbi.cts."], button[name^="cbi.cts."]');
				if (addBtn && addBtn.getAttribute("data-pw-drawer-bound") !== "1") {
					addBtn.setAttribute("data-pw-drawer-bound", "1");
					if (addBtn.tagName === "INPUT") addBtn.type = "button";
					addBtn.title = "" + _kwlT("Open the in-place drawer to add a shunt rule without leaving this page") + "";
					addBtn.addEventListener("click", function(ev) {
						if (ev) { ev.preventDefault(); ev.stopPropagation(); }
						window.pwOpenShuntDrawer("__new__", false);
					});
				}
			}
			tbl.querySelectorAll("tr.cbi-section-table-row").forEach(function(row) {
				if (!row.id) return;
				const sid = row.id.replace("cbi-" + __KWL_C_include_simple_shunt_options_0.V.config + "-", "");
				if (!sid) return;
				const rmkCell = row.querySelector('.td[data-name="remarks"], td.cbi-value-field:nth-child(2)');
				if (rmkCell && !rmkCell.querySelector(".pw-row-gap-slot")) {
					const metaRmk = (RULE_SHADOW_META[sid] && RULE_SHADOW_META[sid].remarks) || sid;
					const slot = document.createElement("div");
					slot.className = "pw-row-gap-slot";
					const insBtn = document.createElement("button");
					insBtn.type = "button";
					insBtn.className = "pw-bare-btn pw-row-insert-btn";
					insBtn.textContent = "+ " + _kwlT("Insert rule here") + "";
					insBtn.title = "" + _kwlT("Insert above") + ": " + metaRmk;
					insBtn.addEventListener("click", function(ev) {
						ev.preventDefault();
						ev.stopPropagation();
						window.pwOpenShuntDrawer("__new__", false, { insertBeforeId: sid, insertBeforeName: metaRmk });
					});
					slot.appendChild(insBtn);
					rmkCell.insertBefore(slot, rmkCell.firstChild);
				}
				const editBtn = row.querySelector(".cbi-section-actions .cbi-button-edit, td.cbi-section-actions input.cbi-button-edit");
				const rmBtn = row.querySelector(".cbi-section-actions .cbi-button-remove");
				const anchor = editBtn || rmBtn;
				if (!anchor || !anchor.parentNode) return;

				if (!row.querySelector(".pw-inline-edit-shunt")) {
					const qBtn = document.createElement("button");
					qBtn.type = "button";
					qBtn.className = "btn cbi-button cbi-button-action pw-inline-edit-shunt";
					qBtn.textContent = "" + _kwlT("Quick Edit") + "";
					qBtn.addEventListener("click", function() {
						window.pwOpenShuntDrawer(sid, false);
					});
					anchor.parentNode.insertBefore(qBtn, anchor);
				}

				if (!row.querySelector(".pw-shunt-more-btn")) {
					const moreBtn = document.createElement("button");
					moreBtn.type = "button";
					moreBtn.className = "btn cbi-button cbi-button-neutral pw-shunt-more-btn";
					moreBtn.textContent = "⋯";
					moreBtn.title = "" + _kwlT("More Actions") + "";
					moreBtn.addEventListener("click", function(ev) {
						const rmkName = (RULE_SHADOW_META[sid] && RULE_SHADOW_META[sid].remarks) || sid;
						const menuItems = [];
						if (COPY_RULE_URL) {
							menuItems.push({
								icon: "📄",
								label: "" + _kwlT("Copy") + "",
								onClick: function() {
									const cpUrl = COPY_RULE_URL + "?id=" + encodeURIComponent(sid) + (FROM_QUERY ? ("&" + FROM_QUERY) : "") + "&ajax=1";
									fetch(cpUrl, { method: "POST" })
										.then(function(r) { return r.json(); })
										.then(function(res) {
											if (res && res.ok) {
												if (window.pwToast) window.pwToast("" + _kwlT("Copied") + ": " + (res.remarks || rmkName), "ok");
												if (window.pwReloadKeepingTab) window.pwReloadKeepingTab("rules");
												else window.location.reload();
											} else {
												window.location.href = COPY_RULE_URL + "?id=" + encodeURIComponent(sid) + (FROM_QUERY ? ("&" + FROM_QUERY) : "");
											}
										})
										.catch(function() {
											window.location.href = COPY_RULE_URL + "?id=" + encodeURIComponent(sid) + (FROM_QUERY ? ("&" + FROM_QUERY) : "");
										});
								}
							});
						}
						menuItems.push({
							icon: "⚙",
							label: "" + _kwlT("Advanced Full Page (Preproxy / Fallbacks)") + "",
							onClick: function() {
								window.location.href = EXTEDIT_BASE + "/" + encodeURIComponent(sid) + (FROM_QUERY ? ("?" + FROM_QUERY) : "");
							}
						});
						menuItems.push({ divider: true });
						menuItems.push({
							icon: "🗑",
							label: "" + _kwlT("Delete") + "",
							danger: true,
							onClick: function() {
								const doDel = function() {
									const fd = new FormData();
									fd.append("id", sid);
									fd.append("apply", IS_ACTIVE_SHUNT ? "1" : "0");
									fetch(RULE_DEL_URL, { method: "POST", body: fd })
										.then(function(r) { return r.json(); })
										.then(function(res) {
											if (res && res.ok) {
												syncLuciUnsavedIndicator(res);
												row.remove();
												delete RULE_SHADOW_META[sid];
												auditRuleOrderShadowing(tbl);
												if (window.pwToast) window.pwToast("" + _kwlT("Deleted") + ": " + rmkName, "ok");
											}
										});
								};
								if (typeof window.pwConfirmModal === "function") {
									window.pwConfirmModal({
										title: "" + _kwlT("Delete this shunt rule?") + "",
										message: rmkName,
										confirmText: "" + _kwlT("Delete") + "",
										cancelText: "" + _kwlT("Cancel") + "",
										danger: true,
										onConfirm: doDel
									});
								} else if (window.confirm("" + _kwlT("Delete this shunt rule?") + " (" + rmkName + ")")) {
									doDel();
								}
							}
						});
						if (typeof window.pwOpenFloatingMenu === "function") {
							window.pwOpenFloatingMenu(moreBtn, "pw_shunt_row_menu", menuItems, ev);
						}
					});
					anchor.parentNode.insertBefore(moreBtn, anchor);
				}
			});
		}

		const BROAD_NONCN_SETS = { "geosite/geolocation-!cn": 1, "geosite/gfw": 1 };
		const PURE_DOMESTIC_SETS = {
			"geosite/cn": 1, "geoip/cn": 1, "geosite/private": 1, "geoip/private": 1,
			"geosite/apple-cn": 1, "geosite/icloud": 1, "geosite/microsoft@cn": 1,
			"geosite/steam@cn": 1, "geosite/category-games@cn": 1, "geosite/bilibili": 1
		};

		function isArrSubset(subArr, supArr) {
			if (!Array.isArray(supArr) || supArr.length === 0) return true;
			if (!Array.isArray(subArr) || subArr.length === 0) return false;
			const supSet = new Set(supArr);
			for (let i = 0; i < subArr.length; i++) {
				if (!supSet.has(subArr[i])) return false;
			}
			return true;
		}

		function checkRulePairShadow(upper, lower) {
			if (!upper || !lower || upper.invert || lower.invert) return null;
			if (!isArrSubset(lower.sources, upper.sources)) return null;
			if (!isArrSubset(lower.inbound, upper.inbound)) return null;
			if (!isArrSubset(lower.protocol, upper.protocol)) return null;
			if (!isArrSubset(lower.network, upper.network)) return null;
			if (!isArrSubset(lower.ports, upper.ports)) return null;

			const uTargets = upper.targets || [];
			const lTargets = lower.targets || [];
			if (uTargets.length === 0 || (lTargets.length > 0 && isArrSubset(lTargets, uTargets))) {
				return { kind: "strict" };
			}
			if (upper.effOut !== lower.effOut && uTargets.length === 1 && BROAD_NONCN_SETS[upper.rule_sets && upper.rule_sets[0]]) {
				const lRs = lower.rule_sets || [];
				if (lRs.length > 0 && lRs.every(function(s) { return !PURE_DOMESTIC_SETS[s] && !BROAD_NONCN_SETS[s] && s.indexOf("geoip/") !== 0; })) {
					return { kind: "broad_noncn" };
				}
			}
			return null;
		}

		function auditRuleOrderShadowing(secEl) {
			if (!secEl) return;
			let banner = document.getElementById("pw_shunt_shadow_alert");
			if (!banner) {
				banner = document.createElement("div");
				banner.id = "pw_shunt_shadow_alert";
				banner.className = "alert-message warning pw-inline-alert";
				banner.style.display = "none";
				banner.style.marginBottom = "10px";
				const tblNode = secEl.querySelector(".cbi-section-node") || secEl.querySelector("table");
				if (tblNode && tblNode.parentNode) {
					tblNode.parentNode.insertBefore(banner, tblNode);
				} else {
					secEl.insertBefore(banner, secEl.firstChild);
				}
			}

			const rows = Array.from(secEl.querySelectorAll("tr.cbi-section-table-row"));
			const activeRules = [];
			rows.forEach(function(row) {
				const oldBadge = row.querySelector(".pw-shadow-warn-pill");
				if (oldBadge) oldBadge.remove();
				if (!row.id) return;
				const sid = row.id.replace("cbi-" + __KWL_C_include_simple_shunt_options_0.V.config + "-", "");
				const meta = RULE_SHADOW_META[sid];
				if (!meta) return;
				const isEn = readCbiChecked(sid, "enabled", true);
				const nodeVal = readCbiValue(sid, "node", "_default");
				if (!isEn || !nodeVal) return;
				activeRules.push({
					sid: sid,
					row: row,
					remarks: meta.remarks || sid,
					invert: !!meta.invert,
					effOut: nodeVal + (meta.warp_exit ? "+warp" : "") + (meta.proxy_tag ? ("+" + meta.proxy_tag) : ""),
					sources: meta.sources || [],
					inbound: meta.inbound || [],
					protocol: meta.protocol || [],
					network: meta.network || [],
					ports: meta.ports || [],
					targets: meta.targets || [],
					rule_sets: meta.rule_sets || []
				});
			});

			const conflicts = [];
			for (let j = 1; j < activeRules.length; j++) {
				const lower = activeRules[j];
				for (let i = 0; i < j; i++) {
					const upper = activeRules[i];
					const hit = checkRulePairShadow(upper, lower);
					if (hit) {
						conflicts.push({ upper: upper, lower: lower, kind: hit.kind });
						const linkWrap = lower.row.querySelector(".pw-shunt-rule-link");
						if (linkWrap && linkWrap.parentNode) {
							const pill = document.createElement("span");
							pill.className = "pw-pill pw-pill-amber pw-shadow-warn-pill";
							pill.style.fontSize = "11px";
							pill.style.padding = "1px 6px";
							pill.textContent = "⚠ " + _kwlT("Shadowed by") + " " + upper.remarks;
							pill.title = "" + _kwlT("Traffic matching this rule is intercepted earlier by") + ": " + upper.remarks;
							linkWrap.parentNode.appendChild(pill);
						}
						break;
					}
				}
			}

			if (!conflicts.length) {
				banner.style.display = "none";
				banner.innerHTML = "";
				secEl._pwShadowConflicts = [];
				return;
			}
			secEl._pwShadowConflicts = conflicts;
			const lines = conflicts.slice(0, 3).map(function(c) {
				return '<li><b>「' + escHtml(c.lower.remarks) + '」</b> '
					+ (c.kind === "strict"
						? '' + _kwlT("is completely shadowed by earlier rule") + ''
						: '' + _kwlT("is placed below broad catch-all rule") + '')
					+ ' <b>「' + escHtml(c.upper.remarks) + '」</b></li>';
			});
			if (conflicts.length > 3) {
				lines.push('<li>... +' + (conflicts.length - 3) + ' ' + _kwlT("more shadowed rules") + '</li>');
			}
			banner.innerHTML = '<div class="pw-alert-body" style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px 12px;width:100%;">'
				+ '<div style="min-width:0;flex:1 1 280px;font-size:12.5px;line-height:1.45;">'
				+ '<div style="font-weight:700;">⚠ ' + _kwlT("Rule Order Shadowing Detected (Top-Down First-Match)") + '</div>'
				+ '<ul style="margin:4px 0 0 18px;padding:0;">' + lines.join("") + '</ul>'
				+ '</div>'
				+ '<div style="display:inline-flex;align-items:center;gap:6px;flex-shrink:0;">'
				+ '<button type="button" class="btn cbi-button cbi-button-apply" style="margin:0 !important;padding:2px 10px;font-size:12px;" onclick="window.pwAutoFixRuleShadowing()">↑ ' + _kwlT("Auto-Move Above to Fix") + '</button>'
				+ '</div></div>';
			banner.style.display = "flex";
		}

		window.pwAutoFixRuleShadowing = function() {
			const secEl = document.getElementById("cbi-" + __KWL_C_include_simple_shunt_options_0.V.config + "-" + __KWL_C_include_simple_shunt_options_0.V.section_type + "");
			if (!secEl || !Array.isArray(secEl._pwShadowConflicts) || !secEl._pwShadowConflicts.length) return;
			let guard = 0;
			while (secEl._pwShadowConflicts && secEl._pwShadowConflicts.length > 0 && guard < 24) {
				guard++;
				const c = secEl._pwShadowConflicts[0];
				if (!c || !c.upper.row || !c.lower.row || c.upper.row.parentNode !== c.lower.row.parentNode) break;
				c.upper.row.parentNode.insertBefore(c.lower.row, c.upper.row);
				auditRuleOrderShadowing(secEl);
			}
			if (typeof secEl._pwSyncSortableOrder === "function") {
				secEl._pwSyncSortableOrder();
			} else {
				const table = secEl.getElementsByTagName("table")[0];
				const root = table && (table.tBodies[0] || table);
				const hiddenInput = secEl.querySelector('input[type="hidden"][id^="cbi.sts."]');
				if (root && hiddenInput) {
					const order = Array.from(root.querySelectorAll("tr.cbi-section-table-row")).map(function(tr) {
						return (tr.id || "").replace("cbi-" + __KWL_C_include_simple_shunt_options_0.V.config + "-", "");
					});
					hiddenInput.value = order.join(" ");
				}
			}
			auditRuleOrderShadowing(secEl);
			if (window.pwToast) {
				window.pwToast("✓ " + _kwlT("Reordered shadowed rules above catch-all rules. Click Save & Apply below to commit.") + "", "ok");
			}
		};

		function ensureSystemGuardAnchors(secEl, isFakeOn) {
			if (!secEl) return;
			const tableEl = secEl.querySelector("table.cbi-section-table");
			if (!tableEl || !tableEl.parentNode) return;
			let preBar = secEl.querySelector(".pw-shunt-sys-anchor.is-pre");
			if (!preBar) {
				preBar = document.createElement("div");
				preBar.className = "pw-shunt-sys-anchor is-pre";
				tableEl.parentNode.insertBefore(preBar, tableEl);
			}
			const hasDohGuard = (__KWL_C_include_simple_shunt_options_0.R.block_browser_doh);
			const isRhMode = (__KWL_C_include_simple_shunt_options_0.R.is_returnhome);
			let preGuards = '<span class="pw-pill pw-pill-slate" style="font-size:11px;">① ' + _kwlT("Protocol Sniffing (TLS/HTTP/QUIC)") + '</span>'
				+ ' <span style="opacity:0.55;">➔</span> <span class="pw-pill pw-pill-slate" style="font-size:11px;">② ' + _kwlT("DNS Hijack & Leak Guard") + '</span>';
			if (hasDohGuard) {
				preGuards += ' <span style="opacity:0.55;">➔</span> <span class="pw-pill pw-pill-blue" style="font-size:11px;">③ ' + _kwlT("LAN Private DoH Anti-Bypass") + '</span>';
			}
			if (isFakeOn) {
				preGuards += ' <span class="pw-pill pw-pill-amber" style="font-size:11px;">⚡ FakeIP</span>';
			}
			preBar.innerHTML = '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:5px;">'
				+ '<b>🛡 ' + _kwlT("System Pre-Guards") + ':</b> ' + preGuards + '</div>'
				+ '<span style="font-size:11.5px;opacity:0.78;">⬇ ' + _kwlT("Custom shunt channels below match top-to-bottom") + '</span>';

			let postBar = secEl.querySelector(".pw-shunt-sys-anchor.is-post");
			if (!postBar) {
				postBar = document.createElement("div");
				postBar.className = "pw-shunt-sys-anchor is-post";
				if (tableEl.nextSibling) {
					tableEl.parentNode.insertBefore(postBar, tableEl.nextSibling);
				} else {
					tableEl.parentNode.appendChild(postBar);
				}
			}
			const postFlow = isRhMode
				? '' + _kwlT("LAN Private Direct") + ' ➔ ' + _kwlT("Overseas Local Direct / Default Outbound Fallback") + ''
				: '' + _kwlT("LAN Private Direct") + ' ➔ ' + _kwlT("Default Outbound Final Fallback") + '';
			postBar.innerHTML = '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;">'
				+ '<b>⚓ ' + _kwlT("System Post-Fallback") + ':</b> <span style="opacity:0.86;">' + postFlow + '</span></div>'
				+ '<button type="button" class="pw-bare-btn pw-pill pw-pill-blue" style="font-size:11px;cursor:pointer;" onclick="if(window.pwScrollToDefaultOutbound)window.pwScrollToDefaultOutbound()">↑ ' + _kwlT("Locate Default Outbound") + '</button>';
		}

		function refreshAllSimple() {
			const isFakeOn = syncSimpleHeaderDepends();
			const tbl = document.getElementById("cbi-" + __KWL_C_include_simple_shunt_options_0.V.config + "-" + __KWL_C_include_simple_shunt_options_0.V.section_type + "");
			if (!tbl) return;
			ensureSystemGuardAnchors(tbl, isFakeOn);
			injectRuleActionButtons(tbl);
			tbl.querySelectorAll("tr.cbi-section-table-row").forEach(row => {
				syncSimpleRow(row, isFakeOn);
			});
			auditRuleOrderShadowing(tbl);
		}

		document.addEventListener("DOMContentLoaded", function() {
			const drawerMask = document.getElementById("pw_shunt_drawer_mask");
			if (drawerMask && drawerMask.parentElement !== document.body) {
				document.body.appendChild(drawerMask);
			}
			document.addEventListener("keydown", function(ev) {
				if (ev.key === "Escape") window.pwCloseShuntDrawer();
			});

			/* ?tab=rules|params is coordinated centrally by workspace_tabs.htm & cbi/footer.htm */

			shunt.tab();
			refreshAllSimple();

			document.addEventListener("luci-loaded", function() {
				shunt.tab();
				refreshAllSimple();
			});

			document.addEventListener("click", function(ev) {
				const li = ev.target && ev.target.closest && ev.target.closest("ul.cbi-tabmenu > li");
				if (li) {
					setTimeout(refreshAllSimple, 20);
				}
			});

			document.addEventListener("change", function(ev) {
				if (!ev.target) return;
				refreshAllSimple();
			});

			["widget-change", "cbi-dropdown-change", "dependency-update", "kwall-sortable-changed"].forEach(function(evtName) {
				document.addEventListener(evtName, function() {
					setTimeout(refreshAllSimple, 0);
				});
			});

			setTimeout(refreshAllSimple, 120);
			setTimeout(refreshAllSimple, 400);
		});
	})();
