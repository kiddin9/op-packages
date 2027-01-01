/* KWall Static View Bundle: node_config_footer_0 (browser-cached, named context) */
var __KWL_C_node_config_footer_0 = (window.kwlPopCtx ? window.kwlPopCtx('node_config_footer_0') : ((window.__KWL_Q && window.__KWL_Q.node_config_footer_0 && window.__KWL_Q.node_config_footer_0.shift()) || { V: {}, R: {} }));
var _kwlT = window._kwlT || function(k) { return (window._KWL_I18N && window._KWL_I18N[k] != null) ? window._KWL_I18N[k] : k; };
let node_id = "" + __KWL_C_node_config_footer_0.V.sid + "";
	let node_config_url = '' + __KWL_C_node_config_footer_0.V.url_node_config + '/' + node_id;
	let pwPreviewOpen = false;
	let pwPreviewTimer = null;

	function pwCollectNodeDraft() {
		const prefixBase = "cbid." + __KWL_C_node_config_footer_0.V.config + "." + node_id + ".";
		const curType = "sing-box";
		const optPrefix = "singbox_";
		const stripPrefix = true;

		const draft = { type: curType };
		const multiCounts = {};
		const root = document.getElementById("cbi-" + __KWL_C_node_config_footer_0.V.config + "") || document;
		const controls = root.querySelectorAll("input[name], select[name], textarea[name]");

		controls.forEach(function(el) {
			const nm = el.name || "";
			if (nm.indexOf(prefixBase) !== 0) return;
			if (el.type === "button" || el.type === "submit" || el.type === "reset") return;
			if (el.type === "hidden" && nm.indexOf(".cbi.") !== -1) return;

			const row = el.closest && el.closest(".cbi-value");
			if (row && (row.style.display === "none" || row.classList.contains("pw-hidden"))) return;

			let key = nm.slice(prefixBase.length);
			if (!key) return;
			if (optPrefix && key.indexOf(optPrefix) === 0 && stripPrefix) {
				key = key.slice(optPrefix.length);
			}
			if (key === "ss_method") key = "method";

			if (el.type === "checkbox") {
				draft[key] = el.checked ? "1" : "0";
				return;
			}
			if (el.type === "radio") {
				if (el.checked) draft[key] = el.value;
				return;
			}
			const val = (el.value == null) ? "" : String(el.value).trim();
			multiCounts[key] = (multiCounts[key] || 0) + 1;
			if (multiCounts[key] > 1) {
				if (!Array.isArray(draft[key])) {
					draft[key] = draft[key] ? [draft[key]] : [];
				}
				if (val !== "") draft[key].push(val);
			} else {
				draft[key] = val;
			}
		});
		return draft;
	}

	window.pwRefreshOutboundPreview = function() {
		if (!pwPreviewOpen) return;
		const pre = document.getElementById("pw_ob_json_pre");
		const badge = document.getElementById("pw_ob_core_badge");
		const copyBtn = document.getElementById("pw_ob_copy_btn");
		if (!pre) return;
		const draft = pwCollectNodeDraft();
		const fd = new FormData();
		fd.append("id", node_id);
		fd.append("draft", JSON.stringify(draft));
		fetch('' + __KWL_C_node_config_footer_0.V.url_preview_node_outbound + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (badge && res && res.core) {
					badge.textContent = res.core;
					badge.className = "pw-pill " + (res.ok ? "pw-pill-green" : "pw-pill-amber");
				}
				const advBox = document.getElementById("pw_ob_chain_adv");
				if (advBox) {
					if (res && res.chain_advisory && res.chain_advisory.message) {
						const isW = (res.chain_advisory.level === "warn");
						advBox.style.border = isW ? "1px solid rgba(245,158,11,0.40)" : "1px solid rgba(59,130,246,0.30)";
						advBox.style.background = isW ? "rgba(245,158,11,0.10)" : "rgba(59,130,246,0.07)";
						advBox.textContent = (isW ? "⚠ " : "💡 ") + res.chain_advisory.message;
						advBox.style.display = "block";
					} else {
						advBox.style.display = "none";
						advBox.textContent = "";
					}
				}
				if (res && res.ok && res.json) {
					pre.textContent = res.json;
					if (copyBtn) copyBtn.style.display = "";
				} else {
					pre.textContent = "// " + ((res && res.message) || "" + _kwlT("Incomplete node parameters for outbound generation.") + "");
					if (copyBtn) copyBtn.style.display = "none";
				}
			})
			.catch(function() {
				pre.textContent = "// " + _kwlT("Network Error") + "";
			});
	};


	function pwRenderChainMatrixBlock(res, escFn, switchUrl) {
		var parts = [];
		if (res && res.ok) {
			var land = [];
			if (res.country) land.push(escFn(res.country));
			if (res.ip) land.push(escFn(res.ip));
			if (res.isp) land.push(escFn(res.isp));
			parts.push('<div><span class="pw-pill pw-pill-green">✓ ' + (res.rtt_ms || 0) + ' ms</span> '
				+ '<b>' + escFn(res.chain || "") + '</b>'
				+ (land.length ? (' · <span style="opacity:0.86;">' + _kwlT("Landing Exit") + ': <code>' + land.join(" · ") + '</code></span>') : '')
				+ '</div>');
		} else {
			parts.push('<div><span class="pw-pill pw-pill-red">✕ ' + _kwlT("Failed") + '</span> '
				+ (res && res.chain ? ('<b>' + escFn(res.chain) + '</b> · ') : '')
				+ '<span class="pw-text-danger">' + escFn((res && res.message) || "" + _kwlT("Connection test failed.") + "") + '</span></div>');
		}
		if (res && res.self_target_fallback) {
			parts.push('<div style="margin-top:5px;font-size:11.5px;opacity:0.82;">🛡 ' + _kwlT("Probe URL matched landing address; auto-switched to generate_204 to prevent self-loop & DNS leak.") + '</div>');
		}
		var hm = (res && Array.isArray(res.hop_matrix)) ? res.hop_matrix : [];
		if (hm.length > 0) {
			var rows = '';
			hm.forEach(function(item) {
				var aTxt = (item.alone_ms != null) ? ('<span class="pw-pill pw-pill-green" style="font-size:10.5px;">' + item.alone_ms + ' ms</span>') : '<span class="pw-pill pw-pill-red" style="font-size:10.5px;">' + _kwlT("Timeout") + '</span>';
				var cTxt = (item.chain_ms != null) ? ('<span class="pw-pill pw-pill-blue" style="font-size:10.5px;">' + item.chain_ms + ' ms</span>') : '<span class="pw-pill pw-pill-red" style="font-size:10.5px;">' + _kwlT("Timeout") + '</span>';
				var vTxt = '';
				if (item.verdict === "ok") {
					var ovh = (item.alone_ms != null && item.chain_ms != null && item.chain_ms >= item.alone_ms) ? (' (+' + (item.chain_ms - item.alone_ms) + 'ms)') : '';
					vTxt = '<span class="pw-pill pw-pill-green" style="font-size:10.5px;">✓ ' + _kwlT("Relay OK") + '' + escFn(ovh) + '</span>';
				} else if (item.verdict === "hop_dead") {
					vTxt = '<span class="pw-pill pw-pill-red" style="font-size:10.5px;">⛔ ' + _kwlT("Front Hop Offline") + '</span>';
				} else {
					vTxt = '<span class="pw-pill pw-pill-amber" style="font-size:10.5px;" title="' + escFn(item.err || "") + '">⚠ ' + _kwlT("Front OK · Landing Port Blocked") + '</span>';
				}
				rows += '<tr style="border-top:1px solid rgba(127,127,127,0.16);">'
					+ '<td style="padding:4px 7px;text-align:left;font-weight:600;">' + escFn(item.remark || item.id || "-") + '</td>'
					+ '<td style="padding:4px 7px;text-align:right;white-space:nowrap;">' + aTxt + '</td>'
					+ '<td style="padding:4px 7px;text-align:right;white-space:nowrap;">' + cTxt + '</td>'
					+ '<td style="padding:4px 7px;text-align:left;">' + vTxt + '</td>'
					+ '</tr>';
			});
			parts.push('<div style="margin-top:7px;overflow-x:auto;border-radius:6px;border:1px solid rgba(127,127,127,0.2);background:rgba(127,127,127,0.04);">'
				+ '<table style="width:100%;border-collapse:collapse;font-size:11.5px;">'
				+ '<thead><tr style="opacity:0.75;background:rgba(127,127,127,0.06);">'
				+ '<th style="padding:4px 7px;text-align:left;">' + _kwlT("Front Transit Hop") + '</th>'
				+ '<th style="padding:4px 7px;text-align:right;">' + _kwlT("Front Alone") + '</th>'
				+ '<th style="padding:4px 7px;text-align:right;">' + _kwlT("Full Chain") + '</th>'
				+ '<th style="padding:4px 7px;text-align:left;">' + _kwlT("Attribution") + '</th>'
				+ '</tr></thead><tbody>' + rows + '</tbody></table></div>');
		}
		if (res && res.can_switch_fallback && res.hop_group_id) {
			parts.push('<div style="margin-top:7px;padding:6px 9px;border-radius:6px;border:1px solid rgba(245,158,11,0.35);background:rgba(245,158,11,0.08);display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:6px;font-size:11.5px;">'
				+ '<span>💡 ' + _kwlT("URLTest only probes generate_204 on the front hop and cannot sense landing-port blocks. Switch this preproxy group to Fallback passive circuit-breaking?") + '</span>'
				+ '<button type="button" class="btn cbi-button cbi-button-apply" style="margin:0 !important;padding:2px 9px;font-size:11.5px;" data-gid="' + escFn(res.hop_group_id) + '" data-url="' + escFn(switchUrl) + '" onclick="pwSwitchPreproxyToFallback(this)">⚡ ' + _kwlT("Switch Group to Fallback Auto-Bypass") + '</button>'
				+ '</div>');
		}
		return parts.join("");
	}

	window.pwSwitchPreproxyToFallback = function(btn) {
		if (!btn) return;
		var gid = btn.getAttribute("data-gid") || "";
		var url = btn.getAttribute("data-url") || "";
		if (!gid || !url) return;
		btn.disabled = true;
		var fd = new FormData();
		fd.append("group_id", gid);
		fetch(url, { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (res && res.ok) {
					btn.textContent = "✓ " + _kwlT("Switched to Fallback") + "";
					if (window.pwToast) window.pwToast("✓ " + (res.message || "" + _kwlT("Switched to Fallback") + ""), "ok");
				} else {
					btn.disabled = false;
					if (window.pwToast) window.pwToast((res && res.message) || "" + _kwlT("Error") + "", "warn");
				}
			})
			.catch(function() { btn.disabled = false; });
	};

	window.pwRunLiveChainTest = function(btn) {
		var box = document.getElementById("pw_chain_test_res");
		var topBox = document.getElementById("pw_top_chain_test_res");
		var b1 = document.getElementById("pw_chain_test_btn");
		var b2 = document.getElementById("pw_top_chain_test_btn");
		if (!box && !topBox) return;
		if (b1) b1.disabled = true;
		if (b2) b2.disabled = true;
		if (btn) btn.disabled = true;
		var setBoxes = function(html) {
			if (box) { box.style.display = "block"; box.innerHTML = html; }
			if (topBox) { topBox.style.display = "block"; topBox.innerHTML = html; }
		};
		setBoxes('<span style="opacity:0.8;">⏳ ' + _kwlT("Spinning up isolated test instance to verify Alone vs. Chain dual-hop matrix & exit IP...") + '</span>');
		var draft = pwCollectNodeDraft();
		var fd = new FormData();
		fd.append("id", node_id);
		fd.append("draft", JSON.stringify(draft));
		fetch('' + __KWL_C_node_config_footer_0.V.url_test_chain_proxy + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				var esc = function(s) { return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) { return ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"})[c]; }); };
				setBoxes(pwRenderChainMatrixBlock(res, esc, '' + __KWL_C_node_config_footer_0.V.url_switch_group_to_fallback + ''));
			})
			.catch(function() {
				setBoxes('<span class="pw-text-danger">' + _kwlT("Network Error") + '</span>');
			})
			.finally(function() {
				if (b1) b1.disabled = false;
				if (b2) b2.disabled = false;
				if (btn) btn.disabled = false;
			});
	};

	window.pwToggleOutboundPreview = function() {
		pwPreviewOpen = !pwPreviewOpen;
		const pre = document.getElementById("pw_ob_json_pre");
		const btn = document.getElementById("pw_ob_toggle_btn");
		const copyBtn = document.getElementById("pw_ob_copy_btn");
		if (pre) pre.style.display = pwPreviewOpen ? "block" : "none";
		if (btn) btn.textContent = pwPreviewOpen ? "" + _kwlT("Hide Preview") + "" : "" + _kwlT("Preview Outbound JSON") + "";
		if (!pwPreviewOpen && copyBtn) copyBtn.style.display = "none";
		if (pwPreviewOpen) window.pwRefreshOutboundPreview();
	};

	window.pwCopyOutboundJson = function(btn) {
		const pre = document.getElementById("pw_ob_json_pre");
		if (!pre || !pre.textContent) return;
		const orig = btn.textContent;
		const done = function() {
			btn.textContent = "✓ " + _kwlT("Copied!") + "";
			setTimeout(function() { btn.textContent = orig; }, 1400);
		};
		if (navigator.clipboard && navigator.clipboard.writeText) {
			navigator.clipboard.writeText(pre.textContent).then(done);
		} else {
			const ta = document.createElement("textarea");
			ta.value = pre.textContent;
			document.body.appendChild(ta);
			ta.select();
			try { document.execCommand("copy"); done(); } catch (e) {}
			ta.remove();
		}
	};

	function schedulePreviewRefresh() {
		if (!pwPreviewOpen) return;
		if (pwPreviewTimer) clearTimeout(pwPreviewTimer);
		pwPreviewTimer = setTimeout(window.pwRefreshOutboundPreview, 280);
	}

	document.addEventListener("DOMContentLoaded", function () {
		document.addEventListener("input", schedulePreviewRefresh);
		document.addEventListener("change", schedulePreviewRefresh);

		const draftMetaKey = "kwall:draftMeta:" + __KWL_C_node_config_footer_0.V.sid + "";
		try {
			const rawMeta = sessionStorage.getItem(draftMetaKey);
			if (rawMeta) {
				sessionStorage.removeItem(draftMetaKey);
				const meta = JSON.parse(rawMeta);
				if (meta && (Date.now() - (meta.timestamp || 0)) < 15000) {
					const rEl = getOption("" + __KWL_C_node_config_footer_0.V.config + "", "" + __KWL_C_node_config_footer_0.V.sid + "", "remarks");
					const gEl = getOption("" + __KWL_C_node_config_footer_0.V.config + "", "" + __KWL_C_node_config_footer_0.V.sid + "", "group");
					if (rEl && typeof meta.remarks === "string") rEl.value = meta.remarks;
					if (gEl && typeof meta.group === "string") {
						gEl.value = meta.group;
						if (gEl.combobox) gEl.combobox.value = meta.group;
					}
				}
			}
		} catch (e) {}

		const fromUrlKey = "kwall:fromUrl:" + __KWL_C_node_config_footer_0.V.sid + "";
		try {
			sessionStorage.removeItem("kwl_fromUrl");
			const cached = sessionStorage.getItem(fromUrlKey);
			if (cached) {
				sessionStorage.removeItem(fromUrlKey);
				const data = JSON.parse(cached);
				if (data && data.link && (Date.now() - (data.timestamp || 0)) < (data.savetime || 60000)) {
					if (typeof fromUrl === "function") {
						fromUrl(data.link, true);
						setTimeout(schedulePreviewRefresh, 350);
					}
				}
			}
		} catch (e) {}

		const isLayoutSplitProto = function(v) {
			return !!v && (v.startsWith("_") || v === "custom_json");
		};

		waitForElement('select[name*="' + __KWL_C_node_config_footer_0.V.config + '"][name$="_protocol"]', function(el) {
			let o_val = el.value;
			el.addEventListener("change", function() {
				el.blur();
				if (o_val !== el.value && (isLayoutSplitProto(el.value) || isLayoutSplitProto(o_val))) {
					try {
						const rEl = getOption("" + __KWL_C_node_config_footer_0.V.config + "", "" + __KWL_C_node_config_footer_0.V.sid + "", "remarks");
						const gEl = getOption("" + __KWL_C_node_config_footer_0.V.config + "", "" + __KWL_C_node_config_footer_0.V.sid + "", "group");
						sessionStorage.setItem(draftMetaKey, JSON.stringify({
							remarks: rEl ? rEl.value : undefined,
							group: gEl ? gEl.value : undefined,
							timestamp: Date.now()
						}));
					} catch (e) {}
					pwPreview({ protocol: el.value });
				}
			});
		});
	});
