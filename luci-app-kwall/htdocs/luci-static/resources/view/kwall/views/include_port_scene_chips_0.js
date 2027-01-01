/* KWall Static View Bundle: include_port_scene_chips_0 (browser-cached, named context) */
var __KWL_C_include_port_scene_chips_0 = (window.kwlPopCtx ? window.kwlPopCtx('include_port_scene_chips_0') : ((window.__KWL_Q && window.__KWL_Q.include_port_scene_chips_0 && window.__KWL_Q.include_port_scene_chips_0.shift()) || { V: {}, R: {} }));
var _kwlT = window._kwlT || function(k) { return (window._KWL_I18N && window._KWL_I18N[k] != null) ? window._KWL_I18N[k] : k; };
(function() {
	if (window._pwPortScenesMounted) return;
	window._pwPortScenesMounted = true;
	var T = (__KWL_C_include_port_scene_chips_0.R.ps_i18n);
	var COMMON_TCP = "22,25,53,80,143,443,853,873,5222,8080,8443,9418";
	var allSyncFns = [];

	var TARGET_SPECS = [
		{
			suffix: "tcp_redir_ports",
			baseOnAll: COMMON_TCP,
			scenes: [
				{ label: "📱 " + T.fcm, ports: "5228:5230" },
				{ label: "✉️ " + T.mail, ports: "465,587,993,995" },
				{ label: "🎮 " + T.steam_dl, ports: "27015:27050" },
				{ label: "🛡 " + T.common_base, ports: COMMON_TCP, hidePorts: true }
			]
		},
		{
			suffix: "udp_redir_ports",
			baseOnAll: "53,443,8443",
			scenes: [
				{ label: "🎯 " + T.stun_rtc, ports: "3478,5349,19302" },
				{ label: "🎮 " + T.steam_p2p, ports: "4379:4380,27000:27100" },
				{ label: "⚡ " + T.quic_web, ports: "80,443,8443" }
			]
		},
		{
			suffix: "tcp_no_redir_ports",
			baseOnAll: "",
			scenes: [
				{ label: "🚫 " + T.bt_p2p, ports: "6881:6889,51413" },
				{ label: "🌐 " + T.plain_http, ports: "80", hidePorts: true }
			]
		},
		{
			suffix: "udp_no_redir_ports",
			baseOnAll: "",
			scenes: [
				{ label: "🚫 " + T.bt_p2p, ports: "6881:6889,51413" },
				{ label: "⚡ " + T.bypass_quic, ports: "443", hidePorts: true }
			]
		}
	];

	function cleanPortInputString(str) {
		return String(str || "")
			.replace(/[\u200B-\u200D\uFEFF\u2060]/g, "")
			.replace(/[\uFF10-\uFF19]/g, function(c) { return String.fromCharCode(c.charCodeAt(0) - 0xFEE0); })
			.replace(/[，、；;]/g, ",")
			.replace(/[：—–－～~\-]/g, ":")
			.replace(/\s+/g, "")
			.replace(/,+/g, ",")
			.replace(/^,|,$/g, "");
	}

	function normalizeTokens(str) {
		var raw = cleanPortInputString(str);
		if (!raw || raw === "disable") return [];
		var out = [], seen = {};
		raw.split(",").forEach(function(tok) {
			if (tok && !seen[tok]) {
				seen[tok] = true;
				out.push(tok);
			}
		});
		return out;
	}

	function parseRange(tok) {
		var m = String(tok).match(/^(\d+):(\d+)$/);
		if (m) return [Number(m[1]), Number(m[2])];
		if (/^\d+$/.test(tok)) { var n = Number(tok); return [n, n]; }
		return null;
	}

	function tokensCoverToken(activeTokens, targetTok) {
		var tr = parseRange(targetTok);
		if (!tr) return activeTokens.indexOf(targetTok) !== -1;
		for (var i = 0; i < activeTokens.length; i++) {
			var ar = parseRange(activeTokens[i]);
			if (ar && ar[0] <= tr[0] && ar[1] >= tr[1]) return true;
		}
		return false;
	}

	function canonicalizeTokens(tokens, spec) {
		if (!tokens || !tokens.length || !spec || !spec.baseOnAll) return tokens || [];
		var base = normalizeTokens(spec.baseOnAll);
		if (!base.length) return tokens;
		var hasAllBase = base.every(function(bt) { return tokens.indexOf(bt) !== -1; });
		if (!hasAllBase) return tokens;
		var baseMap = {};
		base.forEach(function(bt) { baseMap[bt] = true; });
		var extras = tokens.filter(function(t) { return !baseMap[t]; });
		return base.concat(extras);
	}

	function isSceneActive(valStr, scenePorts, isReplace) {
		var clean = String(valStr || "").trim().replace(/-/g, ":");
		if (!clean || clean === "disable" || clean === "1:65535") {
			return false;
		}
		if (isReplace) {
			return clean === scenePorts;
		}
		var cur = normalizeTokens(clean);
		var req = normalizeTokens(scenePorts);
		if (!req.length) return false;
		return req.every(function(rt) { return tokensCoverToken(cur, rt); });
	}

	// Read & write OpenWrt 25.12 L.ui.Combobox (.cbi-dropdown), legacy LuCI cbi.combobox (<select>+<input>), or plain <input>
	function findDropdownInstance(dd) {
		if (!dd || !window.L || !L.dom || typeof L.dom.findClassInstance !== "function") return null;
		try {
			return L.dom.findClassInstance(dd);
		} catch (e) {
			return null;
		}
	}

	function resolveControl(sfx) {
		var field = document.querySelector('.cbi-value[id$="-' + sfx + '"] .cbi-value-field');
		if (!field) {
			var anyInp = document.querySelector('[name$=".' + sfx + '"], [id$=".' + sfx + '"]');
			if (anyInp) field = anyInp.closest(".cbi-value-field") || anyInp.parentNode;
		}
		if (!field) return null;
		return {
			field: field,
			getVal: function() {
				var dd = field.querySelector(".cbi-dropdown");
				if (dd) {
					var ddInst = findDropdownInstance(dd);
					if (ddInst && typeof ddInst.getValue === "function") {
						var v = ddInst.getValue();
						if (Array.isArray(v)) v = v[0];
						return String(v == null ? "" : v).trim();
					}
					var ddHidden = dd.querySelector('input[type="hidden"][name]');
					if (ddHidden) return String(ddHidden.value || "").trim();
				}
				var wNode = field.querySelector("[data-ui-widget]");
				if (wNode) {
					try {
						var wArgs = JSON.parse(wNode.getAttribute("data-ui-widget") || "[]");
						if (wArgs.length > 1 && wArgs[1] != null) {
							var wv = Array.isArray(wArgs[1]) ? wArgs[1][0] : wArgs[1];
							return String(wv == null ? "" : wv).trim();
						}
					} catch (e) {}
				}
				var named = field.querySelector('[name$=".' + sfx + '"]');
				if (named) return String(named.value || "").trim();
				var inp = field.querySelector('input[type="text"]');
				var sel = field.querySelector("select");
				if (inp && inp.style.display !== "none") return String(inp.value || "").trim();
				if (sel) return String(sel.value || "").trim();
				return "";
			},
			setVal: function(newVal) {
				var dd = field.querySelector(".cbi-dropdown");
				var ddInst = findDropdownInstance(dd);
				if (dd && ddInst && typeof ddInst.setValue === "function") {
					ddInst.setValue(newVal);
					var ul = dd.querySelector("ul");
					if (ul) {
						var selLi = ul.querySelector("li[selected]");
						if (selLi && !selLi.hasAttribute("created")) {
							ul.querySelectorAll("li[created]").forEach(function(li) {
								if (!li.hasAttribute("selected") && li.parentNode) {
									li.parentNode.removeChild(li);
								}
							});
						}
						if (!dd.hasAttribute("open")) {
							ul.querySelectorAll("li").forEach(function(li) {
								li.removeAttribute("tabindex");
								li.classList.remove("focus");
							});
						}
					}
					dd.dispatchEvent(new Event("widget-change", { bubbles: true }));
					dd.dispatchEvent(new Event("change", { bubbles: true }));
					return;
				}
				var sel = field.querySelector("select");
				var inp = field.querySelector('input[type="text"]');
				if (sel && inp) {
					// LuCI cbi.combobox: check if an exact <option> exists
					var matchedOpt = null;
					Array.from(sel.options).forEach(function(o) {
						if (o.value === newVal) matchedOpt = o;
					});
					if (matchedOpt) {
						sel.value = newVal;
						sel.dispatchEvent(new Event("change", { bubbles: true }));
					} else {
						// Switch combobox to custom input mode (last option with empty value in cbi.combobox)
						var customOpt = Array.from(sel.options).find(function(o) { return o.value === ""; });
						if (customOpt) {
							sel.value = "";
							sel.dispatchEvent(new Event("change", { bubbles: true }));
						}
						// Re-query input after cbi.combobox swaps DOM attributes
						var liveInp = field.querySelector('input[type="text"]') || inp;
						liveInp.value = newVal;
						liveInp.dispatchEvent(new Event("input", { bubbles: true }));
						liveInp.dispatchEvent(new Event("change", { bubbles: true }));
					}
				} else {
					var target = field.querySelector('[name$=".' + sfx + '"]') || inp || sel;
					if (target) {
						target.value = newVal;
						target.dispatchEvent(new Event("input", { bubbles: true }));
						target.dispatchEvent(new Event("change", { bubbles: true }));
					}
				}
			}
		};
	}

	function mountSpec(spec) {
		var ctrl = resolveControl(spec.suffix);
		if (!ctrl || ctrl.field.querySelector(".pw-port-scenes")) return;

		var bar = document.createElement("div");
		bar.className = "pw-port-scenes";

		var lbl = document.createElement("span");
		lbl.className = "pw-port-scene-lbl";
		lbl.textContent = T.scene_label;
		bar.appendChild(lbl);

		var chips = [];
		var hintEl = document.createElement("div");
		hintEl.className = "pw-port-all-hint";
		hintEl.style.display = "none";

		function syncChips() {
			var curVal = ctrl.getVal().replace(/-/g, ":");
			if (curVal === "1:65535") {
				hintEl.textContent = "💡 " + T.all_covered;
				hintEl.style.display = "block";
			} else if (curVal === "disable" || curVal === "") {
				hintEl.textContent = "💡 " + T.disabled_tip;
				hintEl.style.display = "block";
			} else {
				hintEl.style.display = "none";
			}
			chips.forEach(function(c) {
				var act = isSceneActive(curVal, c.scene.ports, c.scene.replace);
				c.btn.classList.toggle("is-active", act);
			});
		}

		spec.scenes.forEach(function(sc) {
			var btn = document.createElement("button");
			btn.type = "button";
			btn.className = "pw-bare-btn pw-port-chip";
			var shortPorts = (sc.replace || sc.hidePorts) ? "" : ('<span class="pw-port-sub">(' + sc.ports + ')</span>');
			btn.innerHTML = '<span>' + sc.label + '</span>' + shortPorts;
			btn.addEventListener("click", function() {
				var curVal = ctrl.getVal().replace(/-/g, ":");
				if (sc.replace) {
					ctrl.setVal(sc.ports);
					syncChips();
					return;
				}
				var req = normalizeTokens(sc.ports);
				var nextTokens;
				if (curVal === "1:65535") {
					nextTokens = normalizeTokens(spec.baseOnAll);
					req.forEach(function(rt) {
						if (!tokensCoverToken(nextTokens, rt)) nextTokens.push(rt);
					});
				} else if (curVal === "disable" || curVal === "") {
					nextTokens = req.slice();
				} else if (isSceneActive(curVal, sc.ports, false)) {
					var reqMap = {};
					req.forEach(function(rt) { reqMap[rt] = true; });
					nextTokens = normalizeTokens(curVal).filter(function(t) { return !reqMap[t]; });
				} else {
					nextTokens = normalizeTokens(curVal);
					req.forEach(function(rt) {
						if (!tokensCoverToken(nextTokens, rt)) nextTokens.push(rt);
					});
				}
				nextTokens = canonicalizeTokens(nextTokens, spec);
				ctrl.setVal(nextTokens.length ? nextTokens.join(",") : "disable");
				syncChips();
			});
			bar.appendChild(btn);
			chips.push({ btn: btn, scene: sc });
		});

		bar.appendChild(hintEl);
		ctrl.field.appendChild(bar);
		ctrl.field.addEventListener("cbi-dropdown-change", function() { setTimeout(syncChips, 0); });
		ctrl.field.addEventListener("cbi-dropdown-close", function() { setTimeout(syncChips, 0); });
		ctrl.field.addEventListener("widget-change", function() { setTimeout(syncChips, 0); });
		ctrl.field.addEventListener("change", function() { setTimeout(syncChips, 20); });
		ctrl.field.addEventListener("input", syncChips);
		allSyncFns.push(syncChips);
		syncChips();
	}

	function initAll() {
		TARGET_SPECS.forEach(mountSpec);
		allSyncFns.forEach(function(fn) { try { fn(); } catch (e) {} });
	}

	document.addEventListener("luci-loaded", function() { setTimeout(initAll, 0); });
	if (document.readyState === "loading") {
		document.addEventListener("DOMContentLoaded", function() { initAll(); setTimeout(initAll, 250); });
	} else {
		initAll();
		setTimeout(initAll, 250);
	}
})();
