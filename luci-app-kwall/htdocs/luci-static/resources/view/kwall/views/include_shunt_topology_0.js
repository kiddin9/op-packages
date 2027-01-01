/* KWall Static View Bundle: include_shunt_topology_0 (browser-cached, named context) */
var __KWL_C_include_shunt_topology_0 = (window.kwlPopCtx ? window.kwlPopCtx('include_shunt_topology_0') : ((window.__KWL_Q && window.__KWL_Q.include_shunt_topology_0 && window.__KWL_Q.include_shunt_topology_0.shift()) || { V: {}, R: {} }));
var _kwlT = window._kwlT || function(k) { return (window._KWL_I18N && window._KWL_I18N[k] != null) ? window._KWL_I18N[k] : k; };
(function() {
	var TOPO_URL = '' + __KWL_C_include_shunt_topology_0.V.url_topology_data + '';
	var SWITCH_URL = '' + __KWL_C_include_shunt_topology_0.V.url_live_switch_outbound + '';
	var topoData = null;
	var lockedFocus = null;
	var hoverFocus = null;
	var pickerPop = null;
	var topoPaused = false;

	function esc(s) {
		return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) {
			return ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c];
		});
	}

	function isTopoVisible() {
		var root = document.getElementById("pw_topo_root");
		if (!root) return false;
		return root.offsetParent !== null && document.visibilityState === "visible";
	}

	function bezierPath(x1, y1, x2, y2) {
		var dx = Math.max(28, Math.abs(x2 - x1) * 0.46);
		return "M " + x1.toFixed(1) + " " + y1.toFixed(1)
			+ " C " + (x1 + dx).toFixed(1) + " " + y1.toFixed(1)
			+ ", " + (x2 - dx).toFixed(1) + " " + y2.toFixed(1)
			+ ", " + x2.toFixed(1) + " " + y2.toFixed(1);
	}

	function drawDirectEdges() {
		var stage = document.getElementById("pw_tp_direct_stage");
		var svg = document.getElementById("pw_tp_direct_svg");
		if (!stage || !svg || stage.offsetParent === null) return;
		var sRect = stage.getBoundingClientRect();
		if (sRect.width < 100) return;
		svg.setAttribute("viewBox", "0 0 " + sRect.width + " " + sRect.height);
		var paths = [];
		stage.querySelectorAll("[data-tp-dsrc]").forEach(function(srcEl) {
			var tgtKind = srcEl.getAttribute("data-tp-dtgt") || "direct";
			var tgtEl = stage.querySelector('[data-tp-dtarget="' + tgtKind + '"]');
			if (!tgtEl) return;
			var r1 = srcEl.getBoundingClientRect();
			var r2 = tgtEl.getBoundingClientRect();
			var d = bezierPath(r1.right - sRect.left, r1.top + r1.height / 2 - sRect.top, r2.left - sRect.left, r2.top + r2.height / 2 - sRect.top);
			paths.push('<path class="pw-tp-edge" data-dsrc="' + esc(srcEl.getAttribute("data-tp-dsrc")) + '" data-dtgt="' + esc(tgtKind) + '" d="' + d + '"></path>');
		});
		svg.innerHTML = paths.join("");
	}

	function drawProxyEdges() {
		var stage = document.getElementById("pw_tp_proxy_stage");
		var svg = document.getElementById("pw_tp_proxy_svg");
		if (!stage || !svg || stage.offsetParent === null) return;
		var sRect = stage.getBoundingClientRect();
		if (sRect.width < 100) return;
		svg.setAttribute("viewBox", "0 0 " + sRect.width + " " + sRect.height);
		var paths = [];
		(topoData && topoData.clients || []).forEach(function(cl) {
			var cEl = stage.querySelector('[data-tp-client="' + cl.id + '"]');
			if (!cEl) return;
			var bc = cEl.getBoundingClientRect();
			(cl.lane_ids || []).forEach(function(lid) {
				var rEl = stage.querySelector('[data-tp-rule="' + lid + '"]');
				if (!rEl) return;
				var br = rEl.getBoundingClientRect();
				paths.push('<path class="pw-tp-edge" data-client="' + esc(cl.id) + '" data-lane="' + esc(lid) + '" d="'
					+ bezierPath(bc.right - sRect.left, bc.top + bc.height / 2 - sRect.top, br.left - sRect.left, br.top + br.height / 2 - sRect.top) + '"></path>');
			});
		});
		(topoData && topoData.proxy_lanes || []).forEach(function(ln) {
			var rEl = stage.querySelector('[data-tp-rule="' + ln.id + '"]');
			var gEl = stage.querySelector('[data-tp-grp="' + ln.id + '"]');
			var lEl = stage.querySelector('[data-tp-leaf="' + ln.leaf_id + '"]');
			if (rEl && gEl) {
				var b1 = rEl.getBoundingClientRect();
				var b2 = gEl.getBoundingClientRect();
				paths.push('<path class="pw-tp-edge" data-lane="' + esc(ln.id) + '" data-leaf="' + esc(ln.leaf_id) + '" d="'
					+ bezierPath(b1.right - sRect.left, b1.top + b1.height / 2 - sRect.top, b2.left - sRect.left, b2.top + b2.height / 2 - sRect.top) + '"></path>');
			}
			if (gEl && lEl) {
				var b3 = gEl.getBoundingClientRect();
				var b4 = lEl.getBoundingClientRect();
				paths.push('<path class="pw-tp-edge" data-lane="' + esc(ln.id) + '" data-leaf="' + esc(ln.leaf_id) + '" d="'
					+ bezierPath(b3.right - sRect.left, b3.top + b3.height / 2 - sRect.top, b4.left - sRect.left, b4.top + b4.height / 2 - sRect.top) + '"></path>');
			}
		});
		svg.innerHTML = paths.join("");
		applyHighlight();
	}

	function applyHighlight() {
		var act = hoverFocus || lockedFocus;
		var stage = document.getElementById("pw_tp_proxy_stage");
		if (!stage) return;
		var allCards = stage.querySelectorAll(".pw-tp-node");
		var allEdges = stage.querySelectorAll(".pw-tp-edge");
		if (!act) {
			allCards.forEach(function(el) { el.classList.remove("is-hot", "is-dim"); });
			allEdges.forEach(function(el) { el.classList.remove("is-hot", "is-hot-green", "is-dim"); });
			return;
		}
		var hotClients = {};
		var hotLanes = {};
		var hotLeaves = {};
		if (act.type === "client") {
			hotClients[act.id] = true;
			(topoData && topoData.clients || []).forEach(function(cl) {
				if (cl.id === act.id) {
					(cl.lane_ids || []).forEach(function(lid) { hotLanes[lid] = true; });
				}
			});
			(topoData && topoData.proxy_lanes || []).forEach(function(ln) {
				if (hotLanes[ln.id]) hotLeaves[ln.leaf_id] = true;
			});
		} else {
			(topoData && topoData.proxy_lanes || []).forEach(function(ln) {
				if ((act.type === "lane" && ln.id === act.id) || (act.type === "leaf" && ln.leaf_id === act.id)) {
					hotLanes[ln.id] = true;
					hotLeaves[ln.leaf_id] = true;
				}
			});
			(topoData && topoData.clients || []).forEach(function(cl) {
				for (var i = 0; i < (cl.lane_ids || []).length; i++) {
					if (hotLanes[cl.lane_ids[i]]) { hotClients[cl.id] = true; break; }
				}
			});
		}
		allCards.forEach(function(el) {
			var cid = el.getAttribute("data-tp-client");
			var lid = el.getAttribute("data-tp-rule") || el.getAttribute("data-tp-grp");
			var leafId = el.getAttribute("data-tp-leaf");
			var isMatch = (cid && hotClients[cid]) || (lid && hotLanes[lid]) || (leafId && hotLeaves[leafId]);
			el.classList.toggle("is-hot", !!isMatch);
			el.classList.toggle("is-dim", !isMatch);
		});
		allEdges.forEach(function(el) {
			var eCid = el.getAttribute("data-client");
			var lid = el.getAttribute("data-lane");
			var isMatch = false;
			if (eCid) {
				isMatch = !!(hotClients[eCid] && lid && hotLanes[lid]);
			} else {
				isMatch = !!(lid && hotLanes[lid]);
			}
			el.classList.toggle("is-hot", isMatch && act.type !== "leaf");
			el.classList.toggle("is-hot-green", isMatch && act.type === "leaf");
			el.classList.toggle("is-dim", !isMatch);
		});
	}

	function closePicker() {
		if (pickerPop && pickerPop.parentNode) pickerPop.parentNode.removeChild(pickerPop);
		pickerPop = null;
	}

	function openChannelPicker(btn, lane) {
		closePicker();
		if (!topoData) return;
		var pop = document.createElement("div");
		pop.style.cssText = "position:fixed;z-index:10050;width:300px;max-width:92vw;max-height:360px;display:flex;flex-direction:column;border-radius:10px;border:1px solid rgba(128,128,128,0.32);background:var(--pw-card-bg,#fff);color:inherit;box-shadow:0 12px 32px rgba(0,0,0,0.22);overflow:hidden;font-size:12.5px;";
		if (document.documentElement.getAttribute("data-darkmode") === "true" || document.documentElement.getAttribute("data-pw-dark") === "1") {
			pop.style.background = "#1e242e";
			pop.style.color = "#e5e7eb";
		}
		var hd = document.createElement("div");
		hd.style.cssText = "padding:9px 11px;border-bottom:1px solid rgba(128,128,128,0.2);display:flex;flex-direction:column;gap:6px;";
		hd.innerHTML = '<div style="font-weight:700;display:flex;justify-content:space-between;align-items:center;"><span>🔀 ' + esc(lane.group_title) + '</span><span style="cursor:pointer;opacity:0.7;padding:0 4px;" id="pw_tp_pop_x">✕</span></div>'
			+ '<input type="search" id="pw_tp_pop_q" class="cbi-input-text" style="width:100%!important;margin:0!important;height:28px!important;min-height:28px!important;padding:2px 8px!important;font-size:12px;" placeholder="' + _kwlT("Search exit or node...") + '" />';
		var list = document.createElement("div");
		list.style.cssText = "overflow-y:auto;padding:6px;display:flex;flex-direction:column;gap:3px;max-height:280px;";
		pop.appendChild(hd);
		pop.appendChild(list);
		document.body.appendChild(pop);
		pickerPop = pop;

		var r = btn.getBoundingClientRect();
		var top = Math.min(window.innerHeight - 370, Math.max(10, r.bottom + 6));
		var left = Math.min(window.innerWidth - 312, Math.max(10, r.left - 120));
		pop.style.top = top + "px";
		pop.style.left = left + "px";

		function chooseTarget(targetVal) {
			closePicker();
			btn.disabled = true;
			btn.textContent = "⏳";
			var fd = new FormData();
			fd.append("scope", lane.scope);
			if (lane.rule_id) fd.append("rule_id", lane.rule_id);
			fd.append("target", targetVal);
			fetch(SWITCH_URL, { method: "POST", body: fd })
				.then(function(resp) { return resp.json(); })
				.then(function(res) {
					btn.disabled = false;
					if (res && res.ok) {
						if (window.pwToast) window.pwToast("⚡ " + lane.group_title + " → " + (res.target_label || targetVal), "ok");
						window.pwTopoRefresh(true);
					} else {
						btn.textContent = "" + _kwlT("Selector") + " ▾";
						alert((res && res.message) || "Switch failed");
					}
				})
				.catch(function() { btn.disabled = false; btn.textContent = "" + _kwlT("Selector") + " ▾"; });
		}

		function renderOpts(kw) {
			kw = (kw || "").toLowerCase();
			var items = [];
			if (lane.scope === "rule") {
				items.push({ val: "_default", lbl: "🔄 " + _kwlT("Follow Default Outbound") + "", meta: "" });
			}
			if (lane.scope !== "global") {
				(topoData.pools || []).forEach(function(pl) {
					if (pl.count > 0) items.push({ val: pl.key, lbl: "🧠 " + pl.label, meta: pl.count + "" });
				});
				items.push({ val: "_direct", lbl: "⚡ " + _kwlT("Direct Connection") + "", meta: "DIRECT" });
				items.push({ val: "_blackhole", lbl: "🚫 " + _kwlT("Blackhole (Block)") + "", meta: "BLOCK" });
			}
			(topoData.nodes || []).forEach(function(nd) {
				var m = [];
				if (nd.score > 0) m.push("★" + nd.score);
				if (nd.rtt > 0) m.push(nd.rtt + "ms");
				items.push({ val: nd.id, lbl: "[" + nd.group + "] " + nd.remark, meta: m.join(" · ") });
			});
			list.innerHTML = "";
			items.forEach(function(it) {
				if (kw && it.lbl.toLowerCase().indexOf(kw) < 0) return;
				var row = document.createElement("button");
				row.type = "button";
				row.className = "pw-bare-btn";
				var isCur = (it.val === lane.raw_target) || (it.val === lane.leaf_id && (!lane.raw_target || lane.raw_target === it.val));
				row.style.cssText = "display:flex;align-items:center;justify-content:space-between;gap:8px;width:100%;text-align:left;padding:6px 8px;border-radius:6px;cursor:pointer;border:none;background:" + (isCur ? "rgba(43,91,215,0.14)" : "transparent") + ";color:inherit;font-weight:" + (isCur ? "700" : "500") + ";";
				row.innerHTML = '<span style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap;">' + esc(it.lbl) + '</span>'
					+ '<span style="font-size:11px;opacity:0.75;flex-shrink:0;">' + esc(it.meta) + '</span>';
				row.onclick = function(ev) { ev.stopPropagation(); chooseTarget(it.val); };
				list.appendChild(row);
			});
		}
		renderOpts("");
		var qInp = pop.querySelector("#pw_tp_pop_q");
		if (qInp) {
			qInp.oninput = function() { renderOpts(qInp.value); };
			setTimeout(function() { qInp.focus(); }, 20);
		}
		var xBtn = pop.querySelector("#pw_tp_pop_x");
		if (xBtn) xBtn.onclick = closePicker;
	}

	function fmtTopoBytes(b) {
		b = Number(b) || 0;
		if (b <= 0) return "";
		var u = ["B", "KB", "MB", "GB", "TB"], i = 0;
		while (b >= 1024 && i < u.length - 1) { b /= 1024; i++; }
		return (i === 0 ? b : b.toFixed(b >= 100 ? 0 : 1)) + " " + u[i];
	}

	window.pwTopoJumpConns = function(kw, ev) {
		if (ev) { ev.stopPropagation(); ev.preventDefault(); }
		var url = '' + __KWL_C_include_shunt_topology_0.V.url_log + '?type=conns' + (kw ? ('&q=' + encodeURIComponent(kw)) : '');
		window.location.href = url;
	};

	function buildTopoHeatBadge(cnt, bytes, filterKw) {
		cnt = Number(cnt) || 0;
		if (cnt <= 0) return "";
		var bStr = fmtTopoBytes(bytes);
		var txt = "🔥 " + cnt + (bStr ? (" · " + bStr) : "");
		return '<button type="button" class="pw-bare-btn pw-tp-chip tone-amber" style="cursor:pointer;flex-shrink:0;" data-kw="' + esc(filterKw || "") + '" onclick="window.pwTopoJumpConns(this.getAttribute(\'data-kw\'), event)" title="' + _kwlT("Click to inspect matching live connections") + '">' + esc(txt) + '</button>';
	}

	function renderTopology(res) {
		topoData = res;
		var dot = document.getElementById("pw_tp_dot");
		var sum = document.getElementById("pw_tp_summary");
		if (dot) {
			dot.style.background = res.running ? "var(--tp-green)" : "#94a3b8";
		}
		var pLanes = res.proxy_lanes || [];
		var leaves = res.leaves || [];
		if (sum) {
			var modeTxt = res.running
				? (res.is_shunt ? "" + _kwlT("Running · Simple Shunt") + "" : "" + _kwlT("Running · Global Node") + "")
				: "" + _kwlT("Standby · Saved Preview") + "";
			var actTail = (Number(res.total_active_conns) > 0) ? (" · 🔥 " + res.total_active_conns + " " + _kwlT("active conns") + "") : "";
			sum.textContent = modeTxt + " · " + pLanes.length + " " + _kwlT("channels") + " → " + leaves.length + " " + _kwlT("exit nodes") + "" + actTail;
		}

		// 1) Direct & Block Panel
		var dLeft = document.getElementById("pw_tp_direct_left");
		var dRight = document.getElementById("pw_tp_direct_right");
		var dLanes = res.direct_lanes || [];
		var hasDir = false, hasBlk = false;
		dLeft.innerHTML = dLanes.map(function(dl) {
			if (dl.target === "block") hasBlk = true; else hasDir = true;
			var heat = buildTopoHeatBadge(dl.active_conns, dl.active_bytes, dl.filter_kw || dl.title);
			return '<div class="pw-tp-node" data-tp-dsrc="' + esc(dl.id) + '" data-tp-dtgt="' + esc(dl.target) + '" style="cursor:default;">'
				+ '<div style="min-width:0;flex:1;"><div class="pw-tp-title">' + esc(dl.title) + '</div><div class="pw-tp-mono">' + esc(dl.expr) + '</div></div>'
				+ heat + '</div>';
		}).join("");
		var drHtml = "";
		if (hasDir) {
			drHtml += '<div class="pw-tp-node is-direct-target" data-tp-dtarget="direct" style="cursor:default;">'
				+ '<div style="display:flex;align-items:center;gap:9px;"><span style="width:8px;height:8px;border-radius:50%;background:var(--tp-blue);display:inline-block;"></span>'
				+ '<div><div class="pw-tp-title">' + _kwlT("Direct Connection") + '</div><div class="pw-tp-mono">' + _kwlT("Bypass proxy") + '</div></div></div></div>';
		}
		if (hasBlk) {
			drHtml += '<div class="pw-tp-node is-block-target" data-tp-dtarget="block" style="cursor:default;">'
				+ '<div style="display:flex;align-items:center;gap:9px;"><span style="width:8px;height:8px;border-radius:50%;background:var(--tp-red);display:inline-block;"></span>'
				+ '<div><div class="pw-tp-title">' + _kwlT("Blackhole (Block)") + '</div><div class="pw-tp-mono">' + _kwlT("Drop / Reject") + '</div></div></div></div>';
		}
		dRight.innerHTML = drHtml;

		// 2) Adaptive 4-Column (with Top-6 LAN Clients) / 3-Column Proxy Canvas
		var clients = Array.isArray(res.clients) ? res.clients : [];
		var hasClients = clients.length > 0;
		var pHead = document.getElementById("pw_tp_proxy_head");
		var pGrid = document.getElementById("pw_tp_proxy_grid");
		var hClients = document.getElementById("pw_tp_head_clients");
		var cClients = document.getElementById("pw_tp_col_clients");
		if (pHead) pHead.classList.toggle("has-clients", hasClients);
		if (pGrid) pGrid.classList.toggle("has-clients", hasClients);
		if (hClients) hClients.style.display = hasClients ? "" : "none";
		if (cClients) {
			cClients.style.display = hasClients ? "" : "none";
			cClients.innerHTML = hasClients ? clients.map(function(cl) {
				var heat = buildTopoHeatBadge(cl.active_conns, cl.active_bytes, cl.filter_kw || "");
				var ico = cl.is_others ? "🖧 " : "💻 ";
				return '<div class="pw-tp-node" data-tp-client="' + esc(cl.id) + '">'
					+ '<div style="min-width:0;flex:1;"><div class="pw-tp-title" title="' + esc(cl.title) + '">' + ico + esc(cl.title) + '</div>'
					+ '<div class="pw-tp-mono">' + esc(cl.sub || "") + '</div></div>'
					+ heat + '</div>';
			}).join("") : "";
		}
		var cRules = document.getElementById("pw_tp_col_rules");
		var cGroups = document.getElementById("pw_tp_col_groups");
		var cLeaves = document.getElementById("pw_tp_col_leaves");
		var mList = document.getElementById("pw_tp_mobile_list");

		cRules.innerHTML = pLanes.map(function(ln) {
			var heat = buildTopoHeatBadge(ln.active_conns, ln.active_bytes, ln.filter_kw || ln.rule_title);
			return '<div class="pw-tp-node" data-tp-rule="' + esc(ln.id) + '">'
				+ '<div style="min-width:0;flex:1;"><div class="pw-tp-title">' + esc(ln.rule_title) + '</div>'
				+ '<div class="pw-tp-mono" title="' + esc(ln.rule_expr) + '">' + esc(ln.rule_expr) + '</div></div>'
				+ heat + '</div>';
		}).join("");

		cGroups.innerHTML = "";
		pLanes.forEach(function(ln) {
			var card = document.createElement("div");
			card.className = "pw-tp-node";
			card.setAttribute("data-tp-grp", ln.id);
			var subTxt = ln.group_sub ? (' <span style="opacity:0.65;font-weight:500;">› ' + esc(ln.group_sub) + '</span>') : "";
			card.innerHTML = '<div style="min-width:0;flex:1;"><div class="pw-tp-title">' + esc(ln.group_title) + subTxt + '</div>'
				+ '<div style="margin-top:3px;"><span class="pw-tp-chip tone-' + esc(ln.badge_tone || "blue") + '">' + esc(ln.badge) + '</span></div></div>';
			if (ln.can_switch) {
				var sw = document.createElement("button");
				sw.type = "button";
				sw.className = "pw-bare-btn pw-tp-sw-btn";
				sw.textContent = "" + _kwlT("Selector") + " ▾";
				sw.onclick = function(ev) {
					ev.stopPropagation();
					openChannelPicker(sw, ln);
				};
				card.appendChild(sw);
			}
			cGroups.appendChild(card);
		});

		var leafMap = {};
		cLeaves.innerHTML = leaves.map(function(lf) {
			leafMap[lf.id] = lf;
			var metaBits = [];
			if (lf.protocol) metaBits.push(lf.protocol);
			if (lf.rtt > 0) metaBits.push(lf.rtt + " ms");
			if (lf.score > 0) metaBits.push("★ " + lf.score);
			var grpTag = lf.group ? ('<div class="pw-tp-mono" style="font-size:10px;opacity:0.7;">[' + esc(lf.group) + ']</div>') : '';
			var leafCls = (lf.kind === "direct") ? "is-direct-target" : ((lf.kind === "block") ? "is-block-target" : "is-leaf");
			var leafHeat = buildTopoHeatBadge(lf.active_conns, lf.active_bytes, lf.filter_kw || lf.remark);
			return '<div class="pw-tp-node ' + leafCls + '" data-tp-leaf="' + esc(lf.id) + '">'
				+ '<div style="display:flex;align-items:center;gap:9px;min-width:0;flex:1;">'
				+ '<span style="width:8px;height:8px;border-radius:50%;background:var(--tp-green);flex-shrink:0;"></span>'
				+ '<div style="min-width:0;flex:1;">' + grpTag
				+ '<div class="pw-tp-title" title="' + esc(lf.remark) + '">' + esc(lf.remark) + '</div>'
				+ '<div class="pw-tp-mono">' + esc(metaBits.join(" · ") || "" + _kwlT("Current selection") + "") + '</div></div></div>'
				+ '<span style="display:inline-flex;align-items:center;gap:5px;flex-shrink:0;">' + leafHeat + '<span class="pw-tp-chip tone-green">' + (lf.lane_count || 1) + ' ' + _kwlT("ch") + '</span></span></div>';
		}).join("");

		// Mobile stacked cards (<860px)
		if (mList) {
			mList.innerHTML = pLanes.map(function(ln) {
				var lf = leafMap[ln.leaf_id] || {};
				var lfName = (lf.group ? ("[" + lf.group + "] ") : "") + (lf.remark || ln.leaf_id);
				var mHeat = buildTopoHeatBadge(ln.active_conns, ln.active_bytes, ln.filter_kw || ln.rule_title);
				return '<div class="pw-tp-node" style="flex-direction:column;align-items:stretch;cursor:default;">'
					+ '<div style="display:flex;justify-content:space-between;align-items:center;gap:8px;">'
					+ '<span class="pw-tp-title">' + esc(ln.rule_title) + '</span>'
					+ '<span style="display:inline-flex;align-items:center;gap:5px;">' + mHeat + '<span class="pw-tp-chip tone-' + esc(ln.badge_tone || "blue") + '">' + esc(ln.badge) + '</span></span></div>'
					+ '<div class="pw-tp-mono">' + esc(ln.rule_expr) + '</div>'
					+ '<div style="margin-top:4px;padding-top:5px;border-top:1px dashed var(--tp-border);font-size:12px;font-weight:600;color:var(--tp-green);">➔ '
					+ esc(lfName) + (lf.rtt > 0 ? (" · " + lf.rtt + " ms") : "") + '</div></div>';
			}).join("");
		}

		// Attach hover & click highlight listeners
		document.querySelectorAll("#pw_tp_proxy_stage .pw-tp-node").forEach(function(el) {
			var cid = el.getAttribute("data-tp-client");
			var lid = el.getAttribute("data-tp-rule") || el.getAttribute("data-tp-grp");
			var leafId = el.getAttribute("data-tp-leaf");
			var fObj = cid ? { type: "client", id: cid } : (lid ? { type: "lane", id: lid } : (leafId ? { type: "leaf", id: leafId } : null));
			if (!fObj) return;
			el.onmouseenter = function() { hoverFocus = fObj; applyHighlight(); };
			el.onmouseleave = function() { hoverFocus = null; applyHighlight(); };
			el.onclick = function() {
				if (lockedFocus && lockedFocus.type === fObj.type && lockedFocus.id === fObj.id) {
					lockedFocus = null;
				} else {
					lockedFocus = fObj;
				}
				applyHighlight();
			};
		});

		requestAnimationFrame(function() {
			drawDirectEdges();
			drawProxyEdges();
		});
	}

	var topoBusy = false;
	window.pwTopoTogglePause = function() {
		topoPaused = !topoPaused;
		var pBtn = document.getElementById("pw_tp_pause_btn");
		var dot = document.getElementById("pw_tp_dot");
		if (pBtn) {
			pBtn.textContent = topoPaused ? "▶ " + _kwlT("Resume") + "" : "⏸ " + _kwlT("Freeze") + "";
			pBtn.className = topoPaused ? "btn cbi-button cbi-button-apply" : "btn cbi-button cbi-button-neutral";
		}
		if (dot && topoPaused) {
			dot.style.background = "var(--tp-amber)";
		}
		if (!topoPaused) {
			window.pwTopoRefresh(true);
		}
	};

	window.pwTopoRefresh = function(force) {
		if (!force && (topoPaused || topoBusy || !isTopoVisible())) return;
		topoBusy = true;
		XHR.get(TOPO_URL, null, function(x, res) {
			topoBusy = false;
			if (x && x.status === 200 && res && res.ok) {
				renderTopology(res);
				if (topoPaused) {
					var dot = document.getElementById("pw_tp_dot");
					if (dot) dot.style.background = "var(--tp-amber)";
				}
			}
		});
	};

	document.addEventListener("click", function(ev) {
		if (pickerPop && !pickerPop.contains(ev.target)) closePicker();
	});
	document.addEventListener("keydown", function(ev) {
		if (ev.key === "Escape") {
			closePicker();
			if (lockedFocus) { lockedFocus = null; applyHighlight(); }
		}
	});
	window.addEventListener("resize", function() {
		if (topoData && isTopoVisible()) {
			drawDirectEdges();
			drawProxyEdges();
		}
	});

	document.addEventListener("DOMContentLoaded", function() {
		setTimeout(function() { if (isTopoVisible()) window.pwTopoRefresh(true); }, 60);
		var _pwTopoTimer = setInterval(function() {
			if (!document.hidden && isTopoVisible()) window.pwTopoRefresh(false);
		}, 5000);
		window.addEventListener("pagehide", function() {
			if (_pwTopoTimer) { clearInterval(_pwTopoTimer); _pwTopoTimer = null; }
		});
		document.addEventListener("visibilitychange", function() {
			if (!document.hidden && isTopoVisible()) window.pwTopoRefresh(true);
		});
		document.addEventListener("click", function(ev) {
			var li = ev.target && ev.target.closest && ev.target.closest("#pw_shunt_flat_tabs > li, ul.cbi-tabmenu > li");
			if (li) {
				setTimeout(function() {
					if (isTopoVisible()) {
						window.pwTopoRefresh(true);
					}
				}, 65);
			}
		});
	});
})();
