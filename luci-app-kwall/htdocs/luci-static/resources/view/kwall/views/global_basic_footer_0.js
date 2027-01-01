/* KWall Static View Bundle: global_basic_footer_0 (browser-cached, named context) */
var __KWL_C_global_basic_footer_0 = (window.kwlPopCtx ? window.kwlPopCtx('global_basic_footer_0') : ((window.__KWL_Q && window.__KWL_Q.global_basic_footer_0 && window.__KWL_Q.global_basic_footer_0.shift()) || { V: {}, R: {} }));
var _kwlT = window._kwlT || function(k) { return (window._KWL_I18N && window._KWL_I18N[k] != null) ? window._KWL_I18N[k] : k; };
(function() {
		const APP = "kwall";
		const SID = "" + __KWL_C_global_basic_footer_0.V.sid + "";
		const SIMPLE_NODES = (__KWL_C_global_basic_footer_0.R.simple_json);
		const NODE_CFG_BASE = '' + __KWL_C_global_basic_footer_0.V.url_node_config + '';
		const SOCKS_CFG_BASE = '' + __KWL_C_global_basic_footer_0.V.url_socks_config + '';
		const SIMPLE_BASE = '' + __KWL_C_global_basic_footer_0.V.url_simple_shunt + '?tab=rules';
		const FAILOVER_BASE = '' + __KWL_C_global_basic_footer_0.V.url_failover + '';
		const ADV_DNS_URL = '' + __KWL_C_global_basic_footer_0.V.url_other + '?tab=adv';
		const LOG_URL = '' + __KWL_C_global_basic_footer_0.V.url_log + '?type=node';
		const DNS_AUTOTUNE_URL = '' + __KWL_C_global_basic_footer_0.V.url_dns_auto_tune + '';
		let userExpandedUnderlay = false;
		let underlayChangeBound = false;
		let autoTuneBusy = false;
		let lastAutoTuneRes = null;
		let selectedRemoteDnsId = null;
		let selectedDirectDnsId = null;

		try {
			const h = (window.location.hash || "").toLowerCase();
			const exp = new URLSearchParams(window.location.search || "").get("expand") || "";
			if (h === "#dns" || h === "#ports" || exp === "dns" || exp === "ports" || exp === "underlay") {
				userExpandedUnderlay = true;
			}
		} catch (e) {}

		function escHtml(s) {
			return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) {
				return ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c];
			});
		}

		const COMMON_TCP_STR = "22,25,53,80,143,443,853,873,5222,8080,8443,9418";

		function findDropdownInst(el) {
			if (!el || !window.L || !L.dom || typeof L.dom.findClassInstance !== "function") return null;
			try { return L.dom.findClassInstance(el); } catch (e) { return null; }
		}

		function getCbiFieldValue(optName) {
			const baseId = "cbid." + APP + "." + SID + "." + optName;
			let el = document.getElementById(baseId);
			if (el && el.classList && el.classList.contains("cbi-dropdown")) {
				const inst = findDropdownInst(el);
				if (inst && typeof inst.getValue === "function") {
					let v = inst.getValue();
					if (Array.isArray(v)) v = v[0];
					return String(v == null ? "" : v).trim();
				}
			}
			if (el && el.hasAttribute && el.hasAttribute("data-ui-widget")) {
				try {
					const wArgs = JSON.parse(el.getAttribute("data-ui-widget") || "[]");
					if (wArgs.length > 1 && wArgs[1] != null) {
						const wv = Array.isArray(wArgs[1]) ? wArgs[1][0] : wArgs[1];
						return String(wv == null ? "" : wv).trim();
					}
				} catch (e) {}
			}
			const named = document.querySelector('[name="' + baseId + '"]');
			if (named) el = named;
			if (!el) return "";
			if (el.type === "checkbox") return el.checked ? (el.value || "1") : "0";
			return (el.value || "").trim();
		}

		function setCbiFieldValue(optName, newVal) {
			if (newVal == null) return;
			const baseId = "cbid." + APP + "." + SID + "." + optName;
			const el = document.getElementById(baseId) || document.querySelector('[name="' + baseId + '"]');
			if (!el) return;
			if (el.classList && el.classList.contains("cbi-dropdown")) {
				const inst = findDropdownInst(el);
				if (inst && typeof inst.setValue === "function") {
					inst.setValue(newVal);
					el.dispatchEvent(new Event("widget-change", { bubbles: true }));
					el.dispatchEvent(new Event("change", { bubbles: true }));
					return;
				}
			}
			if (el.tagName === "SELECT") {
				let found = false;
				for (let i = 0; i < el.options.length; i++) {
					if (el.options[i].value === newVal) {
						found = true;
						break;
					}
				}
				if (!found && el.classList && el.classList.contains("cbi-input-select")) {
					const opt = document.createElement("option");
					opt.value = newVal;
					opt.textContent = newVal;
					el.appendChild(opt);
				}
				el.value = newVal;
			} else if (el.type === "checkbox") {
				el.checked = (newVal === "1" || newVal === true);
			} else {
				el.value = newVal;
			}
			// Sync CBI Value+dropdown combo widget if present
			const customInp = document.getElementById(baseId + ".custom") || (el.parentElement && el.parentElement.querySelector('input[type="text"]'));
			if (customInp && customInp !== el && el.tagName === "SELECT" && el.value !== newVal) {
				customInp.value = newVal;
			}
			try {
				el.dispatchEvent(new Event("change", { bubbles: true }));
				el.dispatchEvent(new Event("input", { bubbles: true }));
			} catch (e) {}
		}

		function summarizePortVal(v, isUdp) {
			if (!v) return isUdp ? "" + _kwlT("All") + "" : "" + _kwlT("Common Use") + "";
			if (v === "disable") return "" + _kwlT("Disabled") + "";
			if (v === "1:65535") return "" + _kwlT("All") + "";
			if (v === "80,443") return "80,443";
			if (v === COMMON_TCP_STR) return "" + _kwlT("Common Use") + "";
			if (v.indexOf(COMMON_TCP_STR + ",") === 0) {
				const extra = v.slice(COMMON_TCP_STR.length + 1);
				return "" + _kwlT("Common Use") + "+" + (extra.length > 16 ? (extra.slice(0, 15) + "…") : extra);
			}
			return v.length > 24 ? (v.slice(0, 22) + "…") : v;
		}

		function shortEndpointHost(raw) {
			if (!raw) return "";
			let s = String(raw).split(",")[0].trim();
			s = s.replace(/^https?:\/\//i, "").replace(/\/dns-query.*$/i, "");
			return s.length > 26 ? (s.slice(0, 24) + "…") : s;
		}

		function buildUnderlayLiveSummary() {
			const scen = getCbiFieldValue("network_mode") || "outbound";
			const isRh = (scen === "returnhome");
			const rProto = (getCbiFieldValue("v2ray_dns_mode") || "doh").toUpperCase();
			let rHost = "";
			if (rProto === "DOH") {
				rHost = shortEndpointHost(getCbiFieldValue(isRh ? "_remote_doh_rh" : "_remote_doh_ob"));
			} else if (rProto === "HTTP3") {
				rHost = shortEndpointHost(getCbiFieldValue(isRh ? "_remote_doh3_rh" : "_remote_doh3_ob"));
			} else if (rProto === "TLS") {
				rHost = shortEndpointHost(getCbiFieldValue(isRh ? "_remote_dns_rh_tls" : "_remote_dns_ob_tls"));
			} else if (rProto === "QUIC") {
				rHost = shortEndpointHost(getCbiFieldValue(isRh ? "_remote_dns_rh_quic" : "_remote_dns_ob_quic"));
			} else {
				rHost = shortEndpointHost(getCbiFieldValue(isRh ? "_remote_dns_rh_l4" : "_remote_dns_ob_l4"));
			}
			const dMode = getCbiFieldValue("direct_dns_mode") || "";
			let dText = "" + _kwlT("Auto") + "";
			if (dMode === "doh") {
				dText = "DoH (" + (shortEndpointHost(getCbiFieldValue(isRh ? "_direct_doh_rh" : "_direct_doh_ob")) || "DoH") + ")";
			} else if (dMode === "http3") {
				dText = "DoH3 (" + (shortEndpointHost(getCbiFieldValue(isRh ? "_direct_doh3_rh" : "_direct_doh3_ob")) || "H3") + ")";
			} else if (dMode === "udp" || dMode === "tcp") {
				dText = dMode.toUpperCase() + " (" + (shortEndpointHost(getCbiFieldValue(isRh ? "_direct_dns_rh_l4" : "_direct_dns_ob_l4")) || "53") + ")";
			}
			const rLabel = (rProto === "HTTP3" ? "DoH3" : rProto) + (rHost ? (" (" + rHost + ")") : "");
			return "" + _kwlT("Remote DNS") + ": " + rLabel + " · " + _kwlT("Direct DNS") + ": " + dText;
		}

		function getUnderlayRows() {
			const rawBar = document.querySelector('div.cbi-value[id$="-_underlay_bar"]') || document.getElementById("pw_simple_underlay_bar");
			const anchor = rawBar ? (rawBar.classList.contains("cbi-value") ? rawBar : (rawBar.closest(".cbi-value") || rawBar)) : null;
			if (!anchor || !anchor.parentElement) return { fwdDiv: null, rows: [] };
			const rows = [];
			let cur = anchor.nextElementSibling;
			while (cur) {
				if (cur.nodeType === 1 && cur.classList && cur.classList.contains("cbi-value") && cur.id !== "pw_simple_underlay_bar" && !/-_underlay_bar$/.test(cur.id || "")) {
					rows.push(cur);
				}
				cur = cur.nextElementSibling;
			}
			return { fwdDiv: anchor, rows: rows };
		}

		function ensureUnderlayBar(fwdDiv) {
			let bar = document.querySelector('div.cbi-value[id$="-_underlay_bar"]') || document.getElementById("pw_simple_underlay_bar");
			if (bar) {
				return bar.classList.contains("cbi-value") ? bar : (bar.closest(".cbi-value") || bar);
			}
			bar = document.createElement("div");
			bar.id = "pw_simple_underlay_bar";
			bar.className = "cbi-value";
			const fwdIdx = parseInt(fwdDiv.getAttribute("data-index") || "", 10);
			if (!isNaN(fwdIdx)) {
				bar.setAttribute("data-index", String(fwdIdx));
			}
			bar.innerHTML = '<div style="width:100%;box-sizing:border-box;padding:10px 14px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.24));background:var(--pw-sub-surface,rgba(127,127,127,0.045));display:flex;flex-direction:column;gap:8px;font-size:12.5px;">'
				+ '<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px 12px;width:100%;">'
				+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:8px;min-width:0;flex:1 1 280px;">'
				+ '<span id="pw_underlay_mode_pill" class="pw-pill pw-pill-green"></span>'
				+ '<span id="pw_underlay_summary_txt" style="opacity:0.86;line-height:1.45;"></span>'
				+ '</div>'
				+ '<div style="display:inline-flex;flex-wrap:wrap;align-items:center;gap:7px;">'
				+ '<button type="button" id="pw_dns_autotune_btn" class="btn cbi-button cbi-button-action" style="margin:0 !important;padding:2px 10px;font-size:12px;" onclick="window.pwOpenDnsAutoTune && window.pwOpenDnsAutoTune()">⚡ ' + _kwlT("Auto-Tune DNS") + '</button>'
				+ '<a id="pw_underlay_shunt_link" class="btn cbi-button cbi-button-apply" style="margin:0 !important;padding:2px 10px;font-size:12px;text-decoration:none;display:none;" href="' + SIMPLE_BASE + '">' + _kwlT("Configure Shunt Rules") + ' →</a>'
				+ '<a class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:2px 10px;font-size:12px;text-decoration:none;" href="' + ADV_DNS_URL + '">' + _kwlT("Advanced DNS") + '</a>'
				+ '</div></div>'
				+ '<div id="pw_dns_autotune_panel" style="display:none;width:100%;padding-top:8px;border-top:1px dashed var(--pw-sub-border,rgba(127,127,127,0.24));"></div>'
				+ '</div>';
			fwdDiv.parentElement.insertBefore(bar, fwdDiv);
			return bar;
		}

		function syncUnderlayCollapse(val) {
			const isSimple = !!(val && SIMPLE_NODES[val]);
			const info = getUnderlayRows();
			if (!info.fwdDiv) return;
			const hasErr = info.rows.some(function(r) {
				return r.classList.contains("cbi-value-error") || r.querySelector(".cbi-value-error") !== null;
			});
			if (hasErr) userExpandedUnderlay = true;

			const bar = ensureUnderlayBar(info.fwdDiv);
			bar.style.display = "";

			const pill = document.getElementById("pw_underlay_mode_pill");
			const sumTxt = document.getElementById("pw_underlay_summary_txt");
			const shuntLink = document.getElementById("pw_underlay_shunt_link");
			if (pill) {
				if (isSimple) {
					pill.className = "pw-pill pw-pill-green";
					pill.textContent = "✓ " + _kwlT("Simple Shunt Unified Takeover") + "";
				} else {
					pill.className = "pw-pill pw-pill-blue";
					pill.textContent = "⚙ " + _kwlT("Base DNS") + "";
				}
			}
			if (sumTxt) {
				sumTxt.textContent = buildUnderlayLiveSummary(isSimple);
			}
			if (shuntLink) {
				shuntLink.style.display = isSimple ? "" : "none";
			}

			info.rows.forEach(function(r) {
				r.classList.remove("pw-adv-hidden");
			});

			if (!underlayChangeBound && info.fwdDiv.parentElement) {
				underlayChangeBound = true;
				const refreshUnderlaySummary = function(ev) {
					if (ev && ev.target && ev.target.id !== ("cbid." + APP + "." + SID + ".node")) {
						syncUnderlayCollapse(getCurrentSelectedNode());
						setTimeout(function() {
							syncUnderlayCollapse(getCurrentSelectedNode());
						}, 0);
					}
				};
				info.fwdDiv.parentElement.addEventListener("change", refreshUnderlaySummary);
				info.fwdDiv.parentElement.addEventListener("cbi-dropdown-change", refreshUnderlaySummary);
			}
		}

		function getCurrentSelectedNode() {
			const cbid = "cbid." + APP + "." + SID + ".node";
			const hiddenSel = document.getElementById(cbid);
			return (hiddenSel && hiddenSel.options && hiddenSel.options[0]) ? hiddenSel.options[0].value : (hiddenSel ? hiddenSel.value : "");
		}

		window.pwToggleBasicUnderlay = function() {
			userExpandedUnderlay = !userExpandedUnderlay;
			syncUnderlayCollapse(getCurrentSelectedNode());
		};

		window.pwOpenDnsAutoTune = function(forceRetest) {
			const panel = document.getElementById("pw_dns_autotune_panel");
			const btn = document.getElementById("pw_dns_autotune_btn");
			if (!panel) return;
			if (!forceRetest && panel.style.display !== "none" && !autoTuneBusy && lastAutoTuneRes) {
				panel.style.display = "none";
				return;
			}
			if (autoTuneBusy) return;
			autoTuneBusy = true;
			panel.style.display = "block";
			if (btn) btn.disabled = true;
			panel.innerHTML = '<div style="display:flex;align-items:center;gap:8px;opacity:0.86;">'
				+ '<span>⚡ ' + _kwlT("Benchmarking domestic Direct DNS & overseas Proxy DoH/DoH3 resolvers in parallel...") + '</span>'
				+ '</div>';
			const scen = getCbiFieldValue("network_mode") || "";
			const fd = new FormData();
			fd.append("act", "probe");
			if (scen) fd.append("scenario", scen);
			fetch(DNS_AUTOTUNE_URL, { method: "POST", body: fd })
				.then(function(r) { return r.json(); })
				.then(function(res) {
					autoTuneBusy = false;
					if (btn) btn.disabled = false;
					if (!res || !res.ok) {
						panel.innerHTML = '<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px;">'
							+ '<span class="pw-pill pw-pill-red">⚠ ' + escHtml((res && res.message) || "" + _kwlT("DNS benchmark failed.") + "") + '</span>'
							+ '<a href="javascript:void(0)" style="font-size:12px;opacity:0.75;" onclick="document.getElementById(\'pw_dns_autotune_panel\').style.display=\'none\'">' + _kwlT("Hide") + '</a>'
							+ '</div>';
						return;
					}
					lastAutoTuneRes = res;
					initDnsAutoTuneSelection(res);
					renderDnsAutoTuneResult(panel, res);
				})
				.catch(function() {
					autoTuneBusy = false;
					if (btn) btn.disabled = false;
					panel.innerHTML = '<div style="display:flex;align-items:center;justify-content:space-between;gap:8px;">'
						+ '<span class="pw-pill pw-pill-red">⚠ ' + _kwlT("Network Error") + '</span>'
						+ '<a href="javascript:void(0)" style="font-size:12px;opacity:0.75;" onclick="document.getElementById(\'pw_dns_autotune_panel\').style.display=\'none\'">' + _kwlT("Hide") + '</a>'
						+ '</div>';
				});
		};

		function pickDefaultCandidateId(list) {
			if (!Array.isArray(list)) return null;
			for (let i = 0; i < list.length; i++) {
				if (list[i] && list[i].winner && list[i].ok && list[i].ms > 0) return list[i].id;
			}
			for (let i = 0; i < list.length; i++) {
				if (list[i] && list[i].ok && list[i].ms > 0) return list[i].id;
			}
			return null;
		}

		function initDnsAutoTuneSelection(res) {
			selectedRemoteDnsId = pickDefaultCandidateId(res && res.remote_candidates);
			selectedDirectDnsId = pickDefaultCandidateId(res && res.direct_candidates);
		}

		function findCandidateById(list, id) {
			if (!id || !Array.isArray(list)) return null;
			for (let i = 0; i < list.length; i++) {
				if (list[i] && list[i].id === id && list[i].ok && list[i].ms > 0) return list[i];
			}
			return null;
		}

		function buildSelectedDnsCombo(res) {
			const baseRec = (res && res.recommended) || {};
			const rCand = findCandidateById(res && res.remote_candidates, selectedRemoteDnsId);
			const dCand = findCandidateById(res && res.direct_candidates, selectedDirectDnsId);
			const combo = {
				scenario: baseRec.scenario || (res && res.scenario) || "outbound",
				can_apply: !!(rCand || dCand || baseRec.can_apply),
				is_custom_pick: !!((rCand && !rCand.winner) || (dCand && !dCand.winner))
			};
			const sumParts = [];
			if (rCand) {
				combo.v2ray_dns_mode = rCand.proto;
				if (rCand.proto === "doh" || rCand.proto === "http3") {
					combo.remote_dns_doh = rCand.endpoint;
					combo.remote_dns = rCand.plain_ip;
				} else {
					combo.remote_dns = rCand.endpoint;
				}
				sumParts.push("" + _kwlT("Remote DNS") + ": " + rCand.name + " " + String(rCand.proto || "").toUpperCase() + " (" + rCand.ms + "ms)");
			} else {
				if (baseRec.v2ray_dns_mode != null) combo.v2ray_dns_mode = baseRec.v2ray_dns_mode;
				if (baseRec.remote_dns_doh) combo.remote_dns_doh = baseRec.remote_dns_doh;
				if (baseRec.remote_dns) combo.remote_dns = baseRec.remote_dns;
			}

			if (dCand) {
				if (dCand.is_isp && dCand.can_auto) {
					combo.direct_dns_mode = "";
					sumParts.push("" + _kwlT("Direct DNS") + ": " + _kwlT("Auto") + " · " + dCand.name + " (" + dCand.endpoint + ", " + dCand.ms + "ms)");
				} else {
					combo.direct_dns_mode = dCand.proto;
					if (dCand.proto === "doh" || dCand.proto === "http3") {
						combo.direct_dns_doh = dCand.endpoint;
						combo.direct_dns = dCand.plain_ip;
					} else {
						combo.direct_dns = dCand.endpoint;
					}
					const pLbl = dCand.is_isp ? (String(dCand.proto || "").toUpperCase() + " " + dCand.endpoint) : String(dCand.proto || "").toUpperCase();
					sumParts.push("" + _kwlT("Direct DNS") + ": " + dCand.name + " " + pLbl + " (" + dCand.ms + "ms)");
				}
			} else {
				if (baseRec.direct_dns_mode != null) combo.direct_dns_mode = baseRec.direct_dns_mode;
				if (baseRec.direct_dns_doh) combo.direct_dns_doh = baseRec.direct_dns_doh;
				if (baseRec.direct_dns) combo.direct_dns = baseRec.direct_dns;
			}
			combo.summary = sumParts.length ? sumParts.join("  |  ") : (baseRec.summary || "");
			return combo;
		}

		window.pwSelectDnsCandidate = function(channel, id) {
			if (!lastAutoTuneRes || !id) return;
			if (channel === "remote") {
				if (!findCandidateById(lastAutoTuneRes.remote_candidates, id)) return;
				selectedRemoteDnsId = id;
			} else if (channel === "direct") {
				if (!findCandidateById(lastAutoTuneRes.direct_candidates, id)) return;
				selectedDirectDnsId = id;
			}
			const panel = document.getElementById("pw_dns_autotune_panel");
			if (panel) renderDnsAutoTuneResult(panel, lastAutoTuneRes);
		};

		function renderCandidateChips(list, channel, selectedId) {
			if (!Array.isArray(list) || !list.length) return '<span style="opacity:0.65;">--</span>';
			return list.map(function(it) {
				const ok = it.ok && typeof it.ms === "number" && it.ms > 0;
				const isSel = ok && (it.id === selectedId);
				const prefix = isSel ? (it.winner ? "★ " : "✓ ") : (it.winner ? "★ " : "");
				const tag = prefix + it.name + (it.proto ? (" [" + it.proto.toUpperCase() + "]") : "");
				const msTxt = ok ? (it.ms + " ms") : "" + _kwlT("Timeout") + "";
				if (!ok) {
					return '<span class="pw-pill pw-pill-red" style="font-size:11.5px;font-variant-numeric:tabular-nums;opacity:0.75;" title="' + escHtml(it.endpoint || "") + '">'
						+ escHtml(tag) + ' · <b>' + escHtml(msTxt) + '</b></span>';
				}
				const cls = isSel ? "pw-pill-green is-selected" : "pw-pill-slate";
				return '<button type="button" class="pw-bare-btn pw-pill ' + cls + ' pw-dns-cand-btn" style="font-size:11.5px;font-variant-numeric:tabular-nums;" data-ch="' + escHtml(channel) + '" data-cid="' + escHtml(it.id || "") + '" title="' + escHtml(it.endpoint || "") + '" onclick="window.pwSelectDnsCandidate(this.getAttribute(\'data-ch\'), this.getAttribute(\'data-cid\'))">'
					+ escHtml(tag) + ' · <b>' + escHtml(msTxt) + '</b></button>';
			}).join(" ");
		}

		function renderDnsAutoTuneResult(panel, res) {
			const combo = buildSelectedDnsCombo(res);
			const viaBadge = res.proxy_tested
				? '<span class="pw-pill pw-pill-green" style="font-size:11px;">✓ ' + _kwlT("Remote DNS Verified Through Active Proxy") + '</span>'
				: '<span class="pw-pill pw-pill-amber" style="font-size:11px;">ℹ ' + _kwlT("Service Stopped · Tested Direct Reachability Only") + '</span>';
			const customWarn = res.has_custom_private_dns
				? '<div style="margin-top:6px;font-size:11.5px;color:#b45309;">⚠ ' + _kwlT("Detected custom private DNS endpoint (e.g. NextDNS / AdGuard Private); applying will replace it with the benchmark winner.") + '</div>'
				: '';
			const applyLbl = combo.is_custom_pick ? "" + _kwlT("Apply Selected Combination") + "" : "" + _kwlT("Apply Optimal Combination") + "";
			const sumTitle = combo.is_custom_pick ? "" + _kwlT("Selected Combination") + "" : "" + _kwlT("Recommended") + "";
			const switchHint = '<span style="opacity:0.64;margin-left:6px;font-size:11.5px;">（' + _kwlT("Click any reachable DNS above to switch selection") + '）</span>';
			panel.innerHTML = '<div style="display:flex;flex-direction:column;gap:7px;">'
				+ '<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:6px 10px;">'
				+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;">'
				+ '<b>⚡ ' + _kwlT("Real-Path DNS Benchmark Results") + '</b> ' + viaBadge
				+ '</div>'
				+ '<div style="display:inline-flex;flex-wrap:wrap;align-items:center;gap:6px;">'
				+ (combo.can_apply ? ('<button type="button" class="btn cbi-button cbi-button-apply" style="margin:0 !important;padding:2px 10px;font-size:12px;" onclick="window.pwApplyDnsAutoTune(this)">✓ ' + applyLbl + '</button>') : '')
				+ '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:2px 9px;font-size:11.5px;" onclick="window.pwOpenDnsAutoTune(true)">↻ ' + _kwlT("Retest") + '</button>'
				+ '<a href="javascript:void(0)" style="font-size:12px;opacity:0.75;" onclick="document.getElementById(\'pw_dns_autotune_panel\').style.display=\'none\'">' + _kwlT("Hide") + '</a>'
				+ '</div></div>'
				+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:5px 6px;"><span style="opacity:0.76;min-width:74px;">' + _kwlT("Remote DNS") + ':</span>' + renderCandidateChips(res.remote_candidates, "remote", selectedRemoteDnsId) + '</div>'
				+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:5px 6px;"><span style="opacity:0.76;min-width:74px;">' + _kwlT("Direct DNS") + ':</span>' + renderCandidateChips(res.direct_candidates, "direct", selectedDirectDnsId) + '</div>'
				+ (combo.summary ? ('<div style="font-size:12px;opacity:0.88;">💡 <b>' + sumTitle + ':</b> ' + escHtml(combo.summary) + switchHint + '</div>') : '')
				+ customWarn
				+ '</div>';
		}

		window.pwApplyDnsAutoTune = function(btn) {
			if (!lastAutoTuneRes || !lastAutoTuneRes.recommended) return;
			if (lastAutoTuneRes.has_custom_private_dns) {
				if (!window.confirm("" + _kwlT("Replace your current custom DNS endpoint with the benchmarked optimal combination?") + "")) {
					return;
				}
			}
			const rec = buildSelectedDnsCombo(lastAutoTuneRes);
			if (btn) btn.disabled = true;
			const fd = new FormData();
			fd.append("act", "apply");
			if (rec.scenario) fd.append("scenario", rec.scenario);
			if (rec.v2ray_dns_mode != null) fd.append("v2ray_dns_mode", rec.v2ray_dns_mode);
			if (rec.remote_dns_doh) fd.append("remote_dns_doh", rec.remote_dns_doh);
			if (rec.remote_dns) fd.append("remote_dns", rec.remote_dns);
			if (rec.direct_dns_mode != null) fd.append("direct_dns_mode", rec.direct_dns_mode);
			if (rec.direct_dns_doh) fd.append("direct_dns_doh", rec.direct_dns_doh);
			if (rec.direct_dns) fd.append("direct_dns", rec.direct_dns);
			fetch(DNS_AUTOTUNE_URL, { method: "POST", body: fd })
				.then(function(r) { return r.json(); })
				.then(function(res) {
					if (btn) btn.disabled = false;
					if (!res || !res.ok) {
						if (window.pwToast) window.pwToast((res && res.message) || "" + _kwlT("Error") + "", "err");
						return;
					}
					const isRh = (rec.scenario === "returnhome");
					if (rec.v2ray_dns_mode) setCbiFieldValue("v2ray_dns_mode", rec.v2ray_dns_mode);
					if (rec.v2ray_dns_mode === "doh" && rec.remote_dns_doh) {
						setCbiFieldValue(isRh ? "_remote_doh_rh" : "_remote_doh_ob", rec.remote_dns_doh);
					} else if (rec.v2ray_dns_mode === "http3" && rec.remote_dns_doh) {
						setCbiFieldValue(isRh ? "_remote_doh3_rh" : "_remote_doh3_ob", rec.remote_dns_doh);
					} else if (rec.remote_dns) {
						setCbiFieldValue(isRh ? "_remote_dns_rh_l4" : "_remote_dns_ob_l4", rec.remote_dns);
					}
					if (rec.direct_dns_mode != null) setCbiFieldValue("direct_dns_mode", rec.direct_dns_mode);
					if (rec.direct_dns_mode === "doh" && rec.direct_dns_doh) {
						setCbiFieldValue(isRh ? "_direct_doh_rh" : "_direct_doh_ob", rec.direct_dns_doh);
					} else if (rec.direct_dns_mode === "http3" && rec.direct_dns_doh) {
						setCbiFieldValue(isRh ? "_direct_doh3_rh" : "_direct_doh3_ob", rec.direct_dns_doh);
					} else if (rec.direct_dns) {
						setCbiFieldValue(isRh ? "_direct_dns_rh_l4" : "_direct_dns_ob_l4", rec.direct_dns);
					}
					syncUnderlayCollapse(getCurrentSelectedNode());
					if (res.reloaded && window.pwMarkServiceReloading) {
						window.pwMarkServiceReloading(5, false);
					}
					if (window.pwToast) {
						window.pwToast("⚡ " + (res.message || "" + _kwlT("Optimal DNS combination applied!") + ""), "ok");
					}
				})
				.catch(function() {
					if (btn) btn.disabled = false;
					if (window.pwToast) window.pwToast("" + _kwlT("Network Error") + "", "err");
				});
		};

		function refreshGlobalNodeActions() {
			const cbid = "cbid." + APP + "." + SID + ".node";
			const mainEl = document.getElementById(cbid + ".main");
			const hiddenSel = document.getElementById(cbid);
			if (!mainEl || !hiddenSel || !mainEl.parentElement) return;

			let actWrap = mainEl.parentElement.querySelector(".pw-basic-node-actions");
			const val = (hiddenSel.options && hiddenSel.options[0]) ? hiddenSel.options[0].value : hiddenSel.value;
			syncUnderlayCollapse(val);

			if (!val || val === "" || val === "nil" || val.indexOf("_default") === 0 || val.indexOf("_direct") === 0 || val.indexOf("_blackhole") === 0) {
				if (actWrap) actWrap.innerHTML = "";
				return;
			}

			let editUrl = NODE_CFG_BASE + "/" + encodeURIComponent(val);
			let editText = "" + _kwlT("Edit") + "";
			if (SIMPLE_NODES[val]) {
				editUrl = SIMPLE_BASE;
				editText = "" + _kwlT("Configure Shunt") + "";
			} else if (val === "socks_failover") {
				editUrl = FAILOVER_BASE;
				editText = "" + _kwlT("Smart Optimal") + "";
			} else if (val.indexOf("socks_") === 0) {
				editUrl = SOCKS_CFG_BASE + "/" + encodeURIComponent(val);
			}

			const html = '<a href="' + editUrl + '" style="font-weight:600;">' + editText + '</a>'
				+ '<a href="' + LOG_URL + '">' + _kwlT("Log") + '</a>';

			if (!actWrap) {
				actWrap = document.createElement("div");
				actWrap.className = "node-actions pw-basic-node-actions";
				actWrap.style.cssText = "display:inline-flex; align-items:center; gap:8px; flex-wrap:wrap; margin-left:8px; font-size:12.5px;";
				mainEl.insertAdjacentElement("afterend", actWrap);
			}
			actWrap.innerHTML = html;
		}

		function checkDnsProtoCompat() {
			const nm = getCbiFieldValue("network_mode") || "outbound";
			const isRh = (nm === "returnhome");
			const rMode = getCbiFieldValue("v2ray_dns_mode") || "doh";
			const dMode = getCbiFieldValue("direct_dns_mode") || "";
			let anchorRow = null;
			const warns = [];

			function isNonDoqHost(v) {
				const low = String(v || "").toLowerCase();
				const h = low.split(",")[0].split(":")[0].split("#")[0].trim();
				if (!h) return false;
				return /^(1\.1\.1\.|1\.0\.0\.|8\.8\.|9\.9\.9\.9|149\.112\.|208\.67\.|146\.112\.|1\.12\.12\.12|120\.53\.53\.53|119\.2[89]\.|114\.114\.|180\.184\.|101\.226\.)/.test(h)
					|| /cloudflare|one\.one\.one|dns\.google|quad9|opendns|libredns|dot\.pub|doh\.pub|360\.cn/.test(low);
			}
			function isNonH3Url(v) {
				const low = String(v || "").toLowerCase();
				if (!low) return false;
				return /9\.9\.9\.9|149\.112\.|quad9|208\.67\.|146\.112\.|opendns|libredns|1\.12\.12\.12|120\.53\.53\.53|doh\.pub|dot\.pub|360\.cn|101\.226\./.test(low);
			}

			if (rMode === "quic") {
				const fName = isRh ? "_remote_dns_rh_quic" : "_remote_dns_ob_quic";
				const val = getCbiFieldValue(fName);
				const el = document.getElementById("cbi-" + APP + "-" + SID + "-" + fName)
					|| (document.getElementById("cbid." + APP + "." + SID + "." + fName) || {}).closest?.(".cbi-value");
				if (el && el.offsetParent !== null && isNonDoqHost(val)) {
					anchorRow = el;
					const recVal = isRh ? "dns.alidns.com,223.5.5.5" : "dns.adguard-dns.com,94.140.14.14";
					const recLbl = isRh ? "AliDNS DoQ" : "AdGuard DoQ";
					warns.push({
						msg: "" + _kwlT("Current upstream may not support RFC 9250 DoQ (UDP 853); KWall keeps your input as-is without silent replacement.") + "",
						fillField: fName, fillVal: recVal, fillLbl: "" + _kwlT("Use Recommended") + " (" + recLbl + ")",
						protoField: "v2ray_dns_mode", protoVal: "doh", protoLbl: "" + _kwlT("Switch to DoH") + ""
					});
				}
			} else if (rMode === "http3") {
				const fName = isRh ? "_remote_doh3_rh" : "_remote_doh3_ob";
				const val = getCbiFieldValue(fName);
				const el = document.getElementById("cbi-" + APP + "-" + SID + "-" + fName)
					|| (document.getElementById("cbid." + APP + "." + SID + "." + fName) || {}).closest?.(".cbi-value");
				if (el && el.offsetParent !== null && isNonH3Url(val)) {
					anchorRow = el;
					const recVal = isRh ? "https://223.5.5.5/dns-query" : "https://cloudflare-dns.com/dns-query,1.1.1.1";
					const recLbl = isRh ? "AliDNS H3" : "Cloudflare H3";
					warns.push({
						msg: "" + _kwlT("Current DoH upstream may not enable QUIC HTTP/3 (UDP 443); KWall keeps your input as-is.") + "",
						fillField: fName, fillVal: recVal, fillLbl: "" + _kwlT("Use Recommended") + " (" + recLbl + ")",
						protoField: "v2ray_dns_mode", protoVal: "doh", protoLbl: "" + _kwlT("Switch to Standard DoH") + ""
					});
				}
			}

			if (dMode === "http3") {
				const fName = isRh ? "_direct_doh3_rh" : "_direct_doh3_ob";
				const val = getCbiFieldValue(fName);
				const el = document.getElementById("cbi-" + APP + "-" + SID + "-" + fName)
					|| (document.getElementById("cbid." + APP + "." + SID + "." + fName) || {}).closest?.(".cbi-value");
				if (el && el.offsetParent !== null && isNonH3Url(val)) {
					if (!anchorRow) anchorRow = el;
					const recVal = isRh ? "https://1.1.1.1/dns-query" : "https://223.5.5.5/dns-query";
					const recLbl = isRh ? "Cloudflare H3" : "AliDNS H3";
					warns.push({
						msg: "" + _kwlT("Current Direct DoH upstream may not enable QUIC HTTP/3 (UDP 443); KWall keeps your input as-is.") + "",
						fillField: fName, fillVal: recVal, fillLbl: "" + _kwlT("Use Recommended") + " (" + recLbl + ")",
						protoField: "direct_dns_mode", protoVal: "doh", protoLbl: "" + _kwlT("Switch to Standard DoH") + ""
					});
				}
			}

			let box = document.getElementById("pw_dns_compat_hint");
			if (!warns.length || !anchorRow || !anchorRow.parentNode) {
				if (box) box.style.display = "none";
				return;
			}
			if (!box) {
				box = document.createElement("div");
				box.id = "pw_dns_compat_hint";
				box.style.cssText = "margin:4px 0 10px 0;padding:8px 12px;border-radius:8px;border:1px solid rgba(217,119,6,0.36);background:rgba(245,158,11,0.08);font-size:12px;display:flex;flex-direction:column;gap:6px;";
			}
			if (anchorRow.nextSibling !== box) {
				anchorRow.parentNode.insertBefore(box, anchorRow.nextSibling);
			}
			box.innerHTML = warns.map(function(w) {
				return '<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:6px 10px;">'
					+ '<span>⚠ ' + escHtml(w.msg) + '</span>'
					+ '<span style="display:inline-flex;flex-wrap:wrap;gap:6px;">'
					+ '<button type="button" class="btn cbi-button cbi-button-apply" style="margin:0 !important;padding:1px 9px;font-size:11.5px;" data-f="' + escHtml(w.fillField) + '" data-v="' + escHtml(w.fillVal) + '" onclick="window.pwApplyDnsCompatFix(this)">⚡ ' + escHtml(w.fillLbl) + '</button>'
					+ '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:1px 9px;font-size:11.5px;" data-f="' + escHtml(w.protoField) + '" data-v="' + escHtml(w.protoVal) + '" onclick="window.pwApplyDnsCompatFix(this)">' + escHtml(w.protoLbl) + '</button>'
					+ '</span></div>';
			}).join("");
			box.style.display = "flex";
		}

		window.pwApplyDnsCompatFix = function(btn) {
			if (!btn) return;
			setCbiFieldValue(btn.getAttribute("data-f"), btn.getAttribute("data-v"));
			setTimeout(checkDnsProtoCompat, 30);
		};

		function bindWhenReady() {
			const cbid = "cbid." + APP + "." + SID + ".node";
			const hiddenSel = document.getElementById(cbid);
			const mainEl = document.getElementById(cbid + ".main");
			if (!hiddenSel || !mainEl) return false;
			refreshGlobalNodeActions();
			checkDnsProtoCompat();
			if (!hiddenSel._pwBasicBound) {
				hiddenSel._pwBasicBound = true;
				hiddenSel.addEventListener("change", refreshGlobalNodeActions);
				mainEl.addEventListener("widget-change", refreshGlobalNodeActions);
				if (window.MutationObserver) {
					const obs = new MutationObserver(refreshGlobalNodeActions);
					obs.observe(hiddenSel, { childList: true });
				}
			}
			if (userExpandedUnderlay) {
				const targetDiv = document.getElementById("pw_simple_underlay_bar")
					|| document.querySelector('div.cbi-value[id$="-_underlay_bar"]');
				if (targetDiv) {
					setTimeout(function() {
						try { targetDiv.scrollIntoView({ behavior: "smooth", block: "start" }); } catch (e) {}
					}, 120);
				}
			}
			return true;
		}

		function initBasicFooter() {
			if (!bindWhenReady()) {
				syncUnderlayCollapse(getCurrentSelectedNode());
			}
			checkDnsProtoCompat();
		}

		document.addEventListener("change", function() { setTimeout(checkDnsProtoCompat, 20); });
		document.addEventListener("input", function(ev) {
			const nm = (ev && ev.target && (ev.target.name || ev.target.id)) || "";
			if (nm.indexOf("_dns_") !== -1 || nm.indexOf("_doh") !== -1) checkDnsProtoCompat();
		});
		document.addEventListener("luci-loaded", initBasicFooter);
		if (document.readyState === "loading") {
			document.addEventListener("DOMContentLoaded", initBasicFooter);
		} else {
			initBasicFooter();
		}
	})();
