/* KWall Static View Bundle: node_list_tab_header_0 (browser-cached, named context) */
var __KWL_C_node_list_tab_header_0 = (window.kwlPopCtx ? window.kwlPopCtx('node_list_tab_header_0') : ((window.__KWL_Q && window.__KWL_Q.node_list_tab_header_0 && window.__KWL_Q.node_list_tab_header_0.shift()) || { V: {}, R: {} }));
var _kwlT = window._kwlT || function(k) { return (window._KWL_I18N && window._KWL_I18N[k] != null) ? window._KWL_I18N[k] : k; };
window.pwNodeMgrActiveTab = "" + __KWL_C_node_list_tab_header_0.V.init_tab + "";
	var pwOvLoaded = false;

	function pwOvEsc(s) {
		return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) {
			return ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c];
		});
	}

	var PW_OV_SWR_KEY = "kwl_swr_node_ov";
	var PW_OV_SWR_TTL_MS = 45000;
	window._pwOpenSubDiffIds = window._pwOpenSubDiffIds || {};
	window.pwToggleSubDiffBox = function(btn) {
		if (!btn) return;
		var boxId = btn.getAttribute("data-diff-id");
		var sid = btn.getAttribute("data-sid") || "";
		var el = boxId ? document.getElementById(boxId) : null;
		if (!el) return;
		var nextOpen = (el.style.display === "none");
		el.style.display = nextOpen ? "block" : "none";
		if (sid) {
			if (nextOpen) window._pwOpenSubDiffIds[sid] = true;
			else delete window._pwOpenSubDiffIds[sid];
		}
	};

	function pwReadNodeOvSwr() {
		try {
			if (!window.sessionStorage) return null;
			var raw = sessionStorage.getItem(PW_OV_SWR_KEY);
			if (!raw) return null;
			var obj = JSON.parse(raw);
			var curRev = (typeof window.pwGetStateRev === "function") ? window.pwGetStateRev() : "1";
			if (!obj || obj.rev !== curRev || !obj.data || (Date.now() - (obj.ts || 0)) > PW_OV_SWR_TTL_MS) {
				return null;
			}
			return obj.data;
		} catch (e) {
			return null;
		}
	}

	function pwWriteNodeOvSwr(data) {
		try {
			if (!window.sessionStorage || !data || !data.ok) return;
			var curRev = (typeof window.pwGetStateRev === "function") ? window.pwGetStateRev() : "1";
			sessionStorage.setItem(PW_OV_SWR_KEY, JSON.stringify({
				rev: curRev,
				ts: Date.now(),
				data: data
			}));
		} catch (e) {}
	}

	window.pwLoadNodeOverview = function(force) {
		if (pwOvLoaded && !force) return;
		var box = document.getElementById("pw_nm_overview_body");
		if (!box) return;
		var swrPainted = false;
		if (!force && !pwOvLoaded) {
			var cachedOv = pwReadNodeOvSwr();
			if (cachedOv) {
				swrPainted = true;
				pwApplyNodeOverviewPayload(box, cachedOv);
			}
		}
		if (force && !swrPainted) {
			box.innerHTML = '<div style="padding:10px 0;opacity:0.72;font-size:13px;">' + _kwlT("Loading subscription health & regional pool matrix...") + '</div>';
		}
		XHR.get('' + __KWL_C_node_list_tab_header_0.V.url_node_overview_data + '', null, function(x, data) {
			if (!x || x.status !== 200 || !data || !data.ok) {
				if (!swrPainted) {
					box.innerHTML = '<div class="pw-text-danger">' + _kwlT("Failed to load node overview data.") + '</div>';
				}
				return;
			}
			pwWriteNodeOvSwr(data);
			pwApplyNodeOverviewPayload(box, data);
		});
	};

	function pwApplyNodeOverviewPayload(box, data) {
			pwOvLoaded = true;
			window._pwNodeOverviewMeta = {
				delays: data.delays_cache || {},
				detects: data.detect_cache || {},
				udps: data.udp_cache || {},
				speeds: data.speed_cache || {},
				stalls: data.stall_cache || {},
				no_udps: data.no_udp_nodes || {},
				security: data.security_flags || {},
				loc: data.loc_detail || {},
				locked: data.locked_nodes || {},
				unlocks: data.unlock_cache || {},
				now: Number(data.server_now) || Math.floor(Date.now() / 1000)
			};
			if (typeof window.pwHydrateNodeMetaBadges === "function") {
				setTimeout(function() { window.pwHydrateNodeMetaBadges(); }, 20);
			}
			var protoChips = [];
			var protos = data.protocols || {};
			Object.keys(protos).sort(function(a, b) { return (protos[b] || 0) - (protos[a] || 0); }).forEach(function(k) {
				protoChips.push('<span class="pw-pill pw-pill-slate" style="font-size:11.5px;">' + pwOvEsc(k) + ': ' + protos[k] + '</span>');
			});

			var html = '<div class="pw-ov-head">'
				+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:7px;">'
				+ '<span class="pw-pill pw-pill-blue">' + _kwlT("Total Nodes") + ': ' + (data.total_nodes || 0) + '</span>'
				+ '<span class="pw-pill pw-pill-green">' + _kwlT("Tested Reachable") + ': ' + (data.tested_ok || 0) + '</span>'
				+ protoChips.join(" ")
				+ '</div>'
				+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;">'
				+ '<button type="button" class="btn cbi-button cbi-button-add" style="margin:0 !important;" onclick="window.pwOpenSubDrawer(\'__new__\')">+ ' + _kwlT("Add Subscription") + '</button>'
				+ ((data.subscriptions && data.subscriptions.length > 0) ? '<button type="button" class="btn cbi-button cbi-button-apply" style="margin:0 !important;" onclick="if(typeof ManualSubscribeAll===\'function\')ManualSubscribeAll(this)">↻ ' + _kwlT("Update All Subscriptions") + '</button><button type="button" class="btn cbi-button cbi-button-remove" style="margin:0 !important;" onclick="if(typeof confirmDeleteAll===\'function\')confirmDeleteAll()">' + _kwlT("Delete All Subscribe Node") + '</button>' : '')
				+ '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;" onclick="if(window.pwEnsureNodeListLoaded)window.pwEnsureNodeListLoaded();if(window.pwOpenOmniboxImport)window.pwOpenOmniboxImport();">📥 ' + _kwlT("Smart Import") + '</button>'
				+ '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;" onclick="pwSwitchNodeMgrTab(\'list\')">' + _kwlT("Open Full Node Table") + ' →</button>'
				+ '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;" onclick="pwLoadNodeOverview(true)">↻</button>'
				+ '</div></div>';


			// r53 Top 7: Zero Dangling Node Reference Inspection & 1-Click Repair Banner
			var dref = data.dangling_refs;
			if (dref && dref.count > 0 && Array.isArray(dref.items)) {
				var candOpts = '<option value="">' + _kwlT("Auto Fallback / Follow Default") + '</option>';
				(dref.candidates || []).slice(0, 80).forEach(function(c) {
					candOpts += '<option value="' + pwOvEsc(c.id) + '">' + pwOvEsc((c.group ? ("[" + c.group + "] ") : "") + c.remarks) + '</option>';
				});
				var sampleLabels = dref.items.slice(0, 4).map(function(it) { return pwOvEsc(it.label); }).join(" · ");
				if (dref.items.length > 4) sampleLabels += " (+" + (dref.items.length - 4) + ")";
				html += '<div class="alert-message warning pw-inline-alert" style="margin-bottom:12px;">'
					+ '<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px 12px;width:100%;">'
					+ '<div style="font-size:12.5px;line-height:1.45;"><b>⚠ ' + _kwlT("Dangling Node References Detected") + ' (' + dref.count + ')</b> · '
					+ '<span style="opacity:0.9;">' + _kwlT("Rules or policy groups point to deleted node IDs") + ': ' + sampleLabels + '</span></div>'
					+ '<div style="display:inline-flex;flex-wrap:wrap;align-items:center;gap:6px;">'
					+ '<select id="pw_dangling_rep_sel" class="cbi-input-select" style="width:auto !important;max-width:210px;margin:0 !important;">' + candOpts + '</select>'
					+ '<button type="button" class="btn cbi-button cbi-button-apply" style="margin:0 !important;padding:2px 10px;font-size:12px;" onclick="window.pwRepairDanglingRefs(this)">🔧 ' + _kwlT("Repair All References") + '</button>'
					+ '</div></div></div>';
			}

			// 1. Subscription Health Cards
			var subs = data.subscriptions || [];
			window._pwOvSubsCache = subs;
			window._pwGlobalPostWf = data.global_post_update_workflow || "1";
			window._pwOvServiceRunning = !!data.service_running;
			html += '<div class="pw-ov-sec-title" style="margin-top:0;">'
				+ '<span>📡 ' + _kwlT("Subscription Health Cards") + ' (' + subs.length + ')</span>'
				+ '</div>';
			if (!subs.length) {
				html += '<div class="pw-ov-card" style="flex-direction:row;align-items:center;justify-content:space-between;flex-wrap:wrap;">'
					+ '<span style="font-size:12.5px;opacity:0.82;">' + _kwlT("No airport subscriptions configured yet. Add a subscription URL for automatic traffic, expiry, and zero-drop updates.") + '</span>'
					+ '<button type="button" class="btn cbi-button cbi-button-add" style="margin:0 !important;" onclick="window.pwOpenSubDrawer(\'__new__\')">+ ' + _kwlT("Add Subscription") + '</button>'
					+ '</div>';
			} else {
				html += '<div class="pw-ov-sub-grid">';
				window._pwOvSubsCache = subs;
				subs.forEach(function(s, idx) {
					var expBadge = "";
					if (s.expired_date) {
						var eCls = "pw-pill-slate";
						var eTxt = s.expired_date;
						if (typeof s.days_left === "number") {
							if (s.days_left < 0) { eCls = "pw-pill-red"; eTxt += " (" + _kwlT("Expired") + ")"; }
							else if (s.days_left <= 7) { eCls = "pw-pill-red"; eTxt += " (" + "" + _kwlT("%d days left") + "".replace("%d", s.days_left) + ")"; }
							else if (s.days_left <= 15) { eCls = "pw-pill-amber"; eTxt += " (" + "" + _kwlT("%d days left") + "".replace("%d", s.days_left) + ")"; }
						}
						expBadge = '<span class="pw-pill ' + eCls + '" style="font-size:11px;">' + pwOvEsc(eTxt) + '</span>';
					}

					var quotaHtml = "";
					if (typeof s.used_pct === "number" && s.total_traffic) {
						var pct = Math.max(0, Math.min(100, s.used_pct));
						var col = pct >= 95 ? "#dc2626" : (pct >= 85 ? "#d97706" : "#16a34a");
						quotaHtml = '<div>'
							+ '<div style="display:flex;justify-content:space-between;font-size:11.5px;margin-bottom:3px;opacity:0.86;">'
							+ '<span>' + _kwlT("Remaining") + ': <b>' + pwOvEsc(s.rem_traffic || "-") + '</b> / ' + pwOvEsc(s.total_traffic) + '</span>'
							+ '<span>' + pct + '%</span>'
							+ '</div>'
							+ '<div class="pw-ov-bar-track"><div class="pw-ov-bar-fill" style="width:' + pct + '%;background:' + col + ';"></div></div>'
							+ '</div>';
					} else if (s.rem_traffic) {
						quotaHtml = '<div style="font-size:12px;">' + _kwlT("Remaining") + ': <b>' + pwOvEsc(s.rem_traffic) + '</b></div>';
					}

					var bestHtml = s.best_rtt > 0
						? ('<div style="font-size:11.5px;opacity:0.82;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;">⚡ ' + pwOvEsc(s.best_remark) + ' · <b class="pw-text-ok">' + s.best_rtt + ' ms</b></div>')
						: '<div style="font-size:11.5px;opacity:0.62;">' + _kwlT("Latency untested or smart probe idle") + '</div>';

					html += '<div class="pw-ov-card">'
						+ '<div style="display:flex;align-items:flex-start;justify-content:space-between;gap:8px;">'
						+ '<div style="min-width:0;">'
						+ '<div style="font-weight:700;font-size:14px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;">' + pwOvEsc(s.remark) + '</div>'
						+ (s.host ? '<div style="font-size:11px;opacity:0.62;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;">' + pwOvEsc(s.host) + '</div>' : '')
						+ '</div>'
						+ expBadge
						+ '</div>'
						+ '<div style="display:flex;flex-wrap:wrap;gap:5px;">'
						+ '<span class="pw-pill pw-pill-blue" style="font-size:11.5px;">' + _kwlT("Node num") + ': ' + (s.node_count || 0) + '</span>'
						+ (s.tested_ok > 0 ? '<span class="pw-pill pw-pill-green" style="font-size:11.5px;">' + _kwlT("Online") + ': ' + s.tested_ok + '</span>' : '')
						+ (s.failed > 0 ? '<span class="pw-pill pw-pill-amber" style="font-size:11.5px;">' + _kwlT("Timeout") + ': ' + s.failed + '</span>' : '')
						+ (s.sub_dns ? '<span class="pw-pill pw-pill-purple" style="font-size:11px;" title="' + _kwlT("Subscription Exclusive DNS") + ': ' + pwOvEsc(s.sub_dns) + '">DNS · ' + _kwlT("Exclusive") + '</span>' : '')
						+ (((s.eff_post_update_workflow || s.post_update_workflow) === '1' || (s.eff_post_update_workflow || s.post_update_workflow) === '2') ? '<span class="pw-pill pw-pill-green" style="font-size:11px;" title="' + _kwlT("Post-Update Automated Workflow") + '">⚡ ' + _kwlT("Auto Test & Sort") + '</span>' : '')
						+ (s.suggest_interval ? '<span class="pw-pill pw-pill-slate" style="font-size:11px;" title="' + _kwlT("Provider recommended update interval") + '">⏱ ' + pwOvEsc(s.suggest_interval) + 'h</span>' : '')
						+ (s.web_page_url ? '<a class="pw-pill pw-pill-blue" style="font-size:11px;text-decoration:none;" href="' + pwOvEsc(s.web_page_url) + '" target="_blank" rel="noopener noreferrer">🌐 ' + _kwlT("Official Site") + ' ↗</a>' : '')
						+ (s.support_url ? '<a class="pw-pill pw-pill-slate" style="font-size:11px;text-decoration:none;" href="' + pwOvEsc(s.support_url) + '" target="_blank" rel="noopener noreferrer">💬 ' + _kwlT("Support") + ' ↗</a>' : '')
						+ (s.chain_proxy === "warp" ? '<span class="pw-pill pw-pill-green" style="font-size:11px;">☁ WARP ' + _kwlT("Clean Exit") + '</span>' : (s.chain_proxy === "1" ? '<span class="pw-pill pw-pill-blue" style="font-size:11px;">🔗 ' + _kwlT("Group Preproxy") + '</span>' : (s.chain_proxy === "2" ? '<span class="pw-pill pw-pill-purple" style="font-size:11px;">🛡 ' + _kwlT("Group Landing") + '</span>' : '')))
						+ (s.country_filter ? ('<span class="pw-pill pw-pill-slate" style="font-size:11px;">🌍 ' + pwOvEsc(s.country_filter) + '</span>') : '')
						+ (function() {
							var df = s.sub_diff;
							if (!df) return "";
							var ac = Number(df.added_count) || 0, uc = Number(df.updated_count) || 0, rc = Number(df.removed_count) || 0;
							if ((ac + uc + rc) === 0) return '<span class="pw-pill pw-pill-slate" style="font-size:11px;" title="' + _kwlT("No node changes in last sync") + '">Δ 0</span>';
							return '<button type="button" class="pw-bare-btn pw-pill pw-pill-blue" style="font-size:11px;cursor:pointer;" data-diff-id="pw_sub_diff_box_' + idx + '" data-sid="' + pwOvEsc(s.id || "") + '" onclick="window.pwToggleSubDiffBox(this)">Δ +' + ac + ' / ~' + uc + ' / -' + rc + ' ▾</button>';
						})()
						+ ((s.skipped && s.skipped.count > 0) ? '<button type="button" class="pw-bare-btn pw-pill pw-pill-amber" style="font-size:11px;cursor:pointer;" data-sub-idx="' + idx + '" onclick="window.pwOpenSubSkippedModal(this.getAttribute(\'data-sub-idx\'))">' + _kwlT("Skipped") + ': ' + s.skipped.count + ' ▸</button>' : '')
						+ '</div>'
						+ (function() {
							var df = s.sub_diff;
							if (!df) return "";
							var ac = Number(df.added_count) || 0, uc = Number(df.updated_count) || 0, rc = Number(df.removed_count) || 0;
							if ((ac + uc + rc) === 0) return "";
							var fmtDiffItems = function(arr, total) {
								var list = Array.isArray(arr) ? arr : [];
								var txt = list.map(pwOvEsc).join(" · ");
								if (total > list.length && list.length > 0) {
									txt += ' <span style="opacity:0.72;">… (+' + (total - list.length) + ')</span>';
								}
								return txt;
							};
							var parts = [];
							if (ac > 0) parts.push('<div style="color:#16a34a;"><b>+ ' + _kwlT("Added") + ' (' + ac + '):</b> ' + fmtDiffItems(df.added, ac) + '</div>');
							if (uc > 0) parts.push('<div style="color:#2563eb;"><b>~ ' + _kwlT("Updated") + ' (' + uc + '):</b> ' + fmtDiffItems(df.updated, uc) + '</div>');
							if (rc > 0) parts.push('<div style="color:#dc2626;"><b>- ' + _kwlT("Removed") + ' (' + rc + '):</b> ' + fmtDiffItems(df.removed, rc) + '</div>');
							var isOpen = !!(window._pwOpenSubDiffIds && s.id && window._pwOpenSubDiffIds[s.id]);
							return '<div id="pw_sub_diff_box_' + idx + '" style="display:' + (isOpen ? 'block' : 'none') + ';padding:7px 9px;border-radius:6px;border:1px dashed rgba(127,127,127,0.3);background:rgba(127,127,127,0.05);font-size:11.5px;line-height:1.45;">' + parts.join("") + '</div>';
						})()
						+ (function() {
							var fdg = s.fail_diag;
							if (!fdg || !fdg.title) return "";
							var stg = Number(fdg.stage);
							var s0 = (stg === 0) ? "pw-pill-red" : "pw-pill-green";
							var s1 = (stg === 1) ? "pw-pill-red" : (stg > 1 ? "pw-pill-green" : "pw-pill-slate");
							var s2 = (stg === 2) ? "pw-pill-red" : "pw-pill-slate";
							var retryBtn = fdg.can_proxy_retry
								? ('<div style="margin-top:6px;"><button type="button" class="btn cbi-button cbi-button-apply" style="margin:0 !important;padding:2px 9px;font-size:11.5px;" data-sid="' + pwOvEsc(s.id) + '" onclick="window.pwRetrySubViaProxy(this.getAttribute(\'data-sid\'), this)">⚡ ' + _kwlT("Switch to Proxy & Retry") + '</button></div>')
								: (fdg.can_direct_retry
									? ('<div style="margin-top:6px;"><button type="button" class="btn cbi-button cbi-button-apply" style="margin:0 !important;padding:2px 9px;font-size:11.5px;" data-sid="' + pwOvEsc(s.id) + '" onclick="window.pwRetrySubOnceDirect(this.getAttribute(\'data-sid\'), this)">⚡ ' + _kwlT("Temporary Direct Retry (Once)") + '</button></div>')
									: '');
							return '<div style="padding:8px 10px;border-radius:7px;border:1px solid rgba(220,38,38,0.32);background:rgba(220,38,38,0.06);font-size:11.5px;line-height:1.45;">'
								+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:4px;margin-bottom:4px;">'
								+ '<span class="pw-pill ' + s0 + '" style="font-size:10.5px;">' + (stg === 0 ? '✕ ' : '✓ ') + '' + _kwlT("Router") + '</span><span style="opacity:0.5;">➔</span>'
								+ '<span class="pw-pill ' + s1 + '" style="font-size:10.5px;">' + (stg === 1 ? '✕ ' : (stg > 1 ? '✓ ' : '')) + '' + _kwlT("Network Path") + '</span><span style="opacity:0.5;">➔</span>'
								+ '<span class="pw-pill ' + s2 + '" style="font-size:10.5px;">' + (stg === 2 ? '✕ ' : '') + '' + _kwlT("Provider") + '</span>'
								+ (fdg.code ? ('<span class="pw-pill pw-pill-amber" style="font-size:10.5px;margin-left:auto;">' + pwOvEsc(fdg.code) + '</span>') : '')
								+ '</div>'
								+ '<div style="font-weight:700;">' + pwOvEsc(fdg.title) + '</div>'
								+ (fdg.tip ? ('<div style="opacity:0.84;margin-top:2px;">💡 ' + pwOvEsc(fdg.tip) + '</div>') : '')
								+ retryBtn
								+ '</div>';
						})()
						+ (s.panel_text ? ('<div style="padding:6px 9px;border-radius:6px;border:1px solid rgba(37,99,235,0.25);background:rgba(37,99,235,0.06);font-size:11.5px;line-height:1.4;">📋 ' + pwOvEsc(s.panel_text) + '</div>') : '')
						+ quotaHtml
						+ bestHtml
						+ '<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:6px;margin-top:auto;padding-top:6px;border-top:1px solid rgba(127,127,127,0.14);">'
						+ '<div style="display:inline-flex;flex-wrap:wrap;align-items:center;gap:5px;">'
						+ '<button type="button" class="btn cbi-button cbi-button-apply" style="margin:0 !important;padding:2px 9px;font-size:12px;" data-sid="' + pwOvEsc(s.id) + '" onclick="if(typeof ManualSubscribe===\'function\')ManualSubscribe(this.getAttribute(\'data-sid\'), this)">↻ ' + _kwlT("Update") + '</button>'
						+ '<button type="button" class="btn cbi-button cbi-button-edit" style="margin:0 !important;padding:2px 9px;font-size:12px;" data-sid="' + pwOvEsc(s.id) + '" onclick="window.pwOpenSubDrawer(this.getAttribute(\'data-sid\'))">' + _kwlT("Edit") + '</button>'
						+ '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:2px 8px;font-size:12px;" data-sub-idx="' + idx + '" onclick="window.pwOpenSubShareQrModal(this.getAttribute(\'data-sub-idx\'))" title="' + _kwlT("Share subscription QR code to mobile clients") + '">📱</button>'
						+ '<button type="button" class="btn cbi-button cbi-button-remove" style="margin:0 !important;padding:2px 8px;font-size:12px;" data-sid="' + pwOvEsc(s.id) + '" onclick="window.pwConfirmDeleteSub(this.getAttribute(\'data-sid\'))">×</button>'
						+ '</div>'
						+ '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:2px 9px;font-size:12px;" data-grp="' + pwOvEsc(s.remark) + '" onclick="pwSwitchNodeMgrTab(\'list\', this.getAttribute(\'data-grp\'))">' + _kwlT("View Nodes") + ' →</button>'
						+ '</div></div>';
				});
				html += '</div>';
			}

			// 2. Dynamic Regional & AI Pool Live Matrix
			var pools = data.pools || [];
			if (pools.length > 0) {
				html += '<div class="pw-ov-sec-title" style="margin-top:16px;">'
					+ '<span>🌐 ' + _kwlT("Dynamic Regional & AI Pool Matrix") + '</span>'
					+ '<span style="display:inline-flex;align-items:center;gap:10px;flex-wrap:wrap;">'
					+ '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:2px 9px;font-size:11.5px;" onclick="window.pwVerifyAiPoolExits && window.pwVerifyAiPoolExits(this)" title="' + _kwlT("Probes real exit IPs of top AI pool candidates and automatically evicts mislabeled HK/CN nodes") + '">🛡 ' + _kwlT("Verify AI Pool Exits") + '</button>'
					+ '<a href="' + __KWL_C_node_list_tab_header_0.V.url_simple_shunt + '?tab=rules" style="font-size:12px;font-weight:600;text-decoration:underline;">' + _kwlT("Open Shunt Pipeline") + ' →</a>'
					+ '</span></div>'
					+ '<div class="pw-ov-pool-grid">';
				pools.forEach(function(p) {
					var hasCands = p.count > 0;
					var statusPill = !hasCands
						? '<span class="pw-pill pw-pill-slate" style="font-size:11px;">0</span>'
						: (p.is_live
							? '<span class="pw-pill pw-pill-green" style="font-size:11px;">● ' + _kwlT("Active") + ' · ' + p.count + '</span>'
							: '<span class="pw-pill pw-pill-blue" style="font-size:11px;">' + p.count + ' ' + _kwlT("candidates") + '</span>');
					var shortPoolRmk = (hasCands && window.pwMidEllipsis) ? window.pwMidEllipsis(p.active_remark || "-", 26, 15, 8) : (p.active_remark || "-");
					var activeTxt = hasCands
						? ('<span title="' + pwOvEsc(p.active_remark || "") + '">' + pwOvEsc(shortPoolRmk) + '</span>')
						: '<span style="opacity:0.6;">' + _kwlT("No matching nodes (auto-fallback Default)") + '</span>';
					var metaBadges = [];
					if (p.rtt > 0) metaBadges.push('<span class="pw-pill pw-pill-green" style="font-size:11px;">' + p.rtt + ' ms</span>');
					if (p.verified_cc) metaBadges.push('<span class="pw-pill pw-pill-purple" style="font-size:11px;" title="' + _kwlT("Verified Exit Geo") + '">Geo: ' + pwOvEsc(p.verified_cc) + '</span>');
					html += '<div class="pw-ov-card" style="gap:6px;">'
						+ '<div style="display:flex;align-items:center;justify-content:space-between;gap:6px;">'
						+ '<span style="font-weight:700;font-size:13px;">' + pwOvEsc(p.label) + '</span>'
						+ statusPill
						+ '</div>'
						+ '<div style="font-size:12.5px;font-weight:600;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;">' + activeTxt + '</div>'
						+ (metaBadges.length ? ('<div style="display:flex;flex-wrap:wrap;gap:5px;">' + metaBadges.join("") + '</div>') : '')
						+ '</div>';
				});
				html += '</div>';
			}

			box.innerHTML = html;
			var sb = document.getElementById('pw_nm_sub_badge'); if (sb) sb.textContent = String(subs.length);
			var nb = document.getElementById('pw_nm_node_badge'); if (nb && typeof data.total_nodes === 'number') nb.textContent = String(data.total_nodes);
	}


	window.pwRepairDanglingRefs = function(btn) {
		if (btn && btn.disabled) return;
		var sel = document.getElementById('pw_dangling_rep_sel');
		var target = sel ? sel.value : '';
		if (btn) btn.disabled = true;
		var fd = new FormData();
		fd.append('act', 'repair');
		fd.append('target', target);
		fetch('' + __KWL_C_node_list_tab_header_0.V.url_dangling_refs_action + '', { method: 'POST', body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (btn) btn.disabled = false;
				if (res && res.ok) {
					if (window.pwToast) window.pwToast('✓ ' + _kwlT("Repaired dangling node references") + ': ' + (res.repaired || 0), 'ok');
					if (typeof window.pwBumpStateRev === "function") window.pwBumpStateRev(); window.pwLoadNodeOverview(true);
				}
			})
			.catch(function() { if (btn) btn.disabled = false; });
	};

	window.pwVerifyAiPoolExits = function(btn) {
		if (!btn || btn.disabled) return;
		var origTxt = btn.textContent;
		btn.disabled = true;
		btn.textContent = "⏳ " + _kwlT("Verifying real exit regions...") + "";
		var fd = new FormData();
		fd.append("scope", "ai_pool");
		fetch('' + __KWL_C_node_list_tab_header_0.V.url_verify_node_region + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (!res || !res.ok) {
					var em = (res && res.message) || "" + _kwlT("Verification failed") + "";
					if (window.pwToast) window.pwToast(em, "warn"); else alert(em);
					return;
				}
				var msg = "";
				if (res.evicted_ai_restricted > 0) {
					msg = "⚠ " + "" + _kwlT("Detected & evicted %d mislabeled restricted-exit node(s) from AI pool!") + "".replace("%d", res.evicted_ai_restricted);
					if (window.pwToast) window.pwToast(msg, "warn");
				} else {
					msg = "✓ " + "" + _kwlT("Verified %d AI candidate node(s): all exits are clean supported regions.") + "".replace("%d", res.checked_count || 0);
					if (window.pwToast) window.pwToast(msg, "ok");
				}
				if (typeof window.pwBumpStateRev === "function") window.pwBumpStateRev(); window.pwLoadNodeOverview(true);
			})
			.catch(function() {
				if (window.pwToast) window.pwToast("" + _kwlT("Network Error") + "", "err");
			})
			.finally(function() {
				btn.disabled = false;
				btn.textContent = origTxt;
			});
	};

	window.pwTagNodeMgrSections = function() {
		function tagCard(innerId, cls) {
			var el = document.getElementById(innerId);
			if (!el) return;
			var card = (el.closest && el.closest(".cbi-section")) || el;
			card.classList.add(cls);
		}
		tagCard("cbi-kwall-@global_subscribe[0]", "pw-nm-prefs-card");
		tagCard("cbi-kwall-subscribe_list", "pw-nm-sub-card");
	};

	window.pwSwitchNodeMgrTab = function(mode, targetGroup, skipUrlSync) {
		if (mode === "subscribe" || mode === "prefs") mode = "overview";
		if (mode !== "overview") mode = "list";
		if (typeof window.pwEvaluatePureActionTab === "function") setTimeout(window.pwEvaluatePureActionTab, 20);
		window.pwNodeMgrActiveTab = mode;
		window.pwTagNodeMgrSections();

		var hid = document.getElementById("pw_nm_active_tab");
		if (hid) hid.value = mode;

		["overview", "list"].forEach(function(k) {
			var li = document.getElementById("pw_nm_tab_" + k);
			if (li) li.className = (mode === k) ? "cbi-tab" : "cbi-tab-disabled";
		});

		var st = document.getElementById("pw_nm_view_style");
		if (st) {
			if (mode === "overview") {
				st.textContent = '#pw_nodelist_toolbar, #node_list { display: none !important; }';
			} else {
				st.textContent = [
					'#pw_nm_overview_panel, .pw-nm-prefs-card,',
					'.cbi-section[id="cbi-kwall-@global_subscribe[0]"],',
					'.cbi-section:has(> [id="cbi-kwall-@global_subscribe[0]"]) { display: none !important; }'
				].join(" ");
			}
		}

		if (window.history && window.history.replaceState) {
			try {
				var u = new URL(window.location.href);
				if (mode === "subscribe" || mode === "prefs" || mode === "list") {
					u.searchParams.set("tab", mode);
					if (mode !== "list") {
						u.searchParams.delete("group");
					} else if (targetGroup) {
						u.searchParams.set("group", targetGroup);
					}
				} else {
					u.searchParams.delete("tab");
					u.searchParams.delete("group");
				}
				var nextUrl = u.pathname + (u.search ? u.search.replace(/\+/g, "%20") : "") + (u.hash || "");
				if (!skipUrlSync) {
					window.history.replaceState(null, "", nextUrl);
				}
				var cbiForm = document.querySelector('form[name="cbi"]');
				if (cbiForm) {
					cbiForm.setAttribute("action", nextUrl);
				}
			} catch (e) {}
		}

		if (mode === "overview") {
			window.pwLoadNodeOverview(false);
		} else if (mode === "list") {
			if (typeof window.pwEnsureNodeListLoaded === "function") {
				window.pwEnsureNodeListLoaded(targetGroup);
			}
		}
		if (typeof window.pwEvaluatePureActionTab === "function") {
			setTimeout(window.pwEvaluatePureActionTab, 10);
		}
		try { window.dispatchEvent(new Event("resize")); } catch (e) {}
		return false;
	};

	document.addEventListener("DOMContentLoaded", function() {
		window.pwTagNodeMgrSections();
		var cbiForm = document.querySelector('form[name="cbi"]');
		if (cbiForm) {
			cbiForm.addEventListener("submit", function() {
				try {
					sessionStorage.setItem("kwl_nm_saved_tab", JSON.stringify({ tab: window.pwNodeMgrActiveTab || "list", ts: Date.now() }));
				} catch (e) {}
			});
		}
		var target = "";
		try {
			var sp = new URLSearchParams(window.location.search);
			var qt = sp.get("tab");
			if (qt === "overview" || qt === "list" || qt === "subscribe" || qt === "prefs") {
				target = qt;
			} else if (sp.get("group")) {
				target = "list";
			} else if (window.location.hash === "#subscribe" || window.location.hash === "#prefs" || window.location.hash === "#list") {
				target = window.location.hash.slice(1);
			} else {
				var savedRaw = sessionStorage.getItem("kwl_nm_saved_tab");
				if (savedRaw) {
					var savedObj = JSON.parse(savedRaw);
					if (savedObj && (Date.now() - (savedObj.ts || 0) < 15000) && (savedObj.tab === "overview" || savedObj.tab === "list" || savedObj.tab === "subscribe" || savedObj.tab === "prefs")) {
						target = savedObj.tab;
					}
					sessionStorage.removeItem("kwl_nm_saved_tab");
				}
			}
		} catch (e) {}
		if (document.querySelector('#cbi-kwall-subscribe_list .cbi-input-invalid, #cbi-kwall-subscribe_list .cbi-value-error')) {
			target = "subscribe";
		} else if (document.querySelector('[id="cbi-kwall-@global_subscribe[0]"] .cbi-input-invalid')) {
			target = "prefs";
		}
		if (target && window.pwNodeMgrActiveTab !== target) {
			window.pwSwitchNodeMgrTab(target, null, true);
		} else if (window.pwNodeMgrActiveTab === "overview") {
			window.pwLoadNodeOverview(false);
		}
	});
