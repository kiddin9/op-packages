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
		if (typeof window.pwValidateNodeConfigForm === "function" && !window.pwValidateNodeConfigForm(true)) {
			return;
		}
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

	(function() {
	var _pwCfgName = "" + __KWL_C_node_config_footer_0.V.config + "";
	var _pwSid = "" + __KWL_C_node_config_footer_0.V.sid + "";
	var _pwIsSbExt = ("" + __KWL_C_node_config_footer_0.V.is_sb_extended + "") === "1";
	var _pwIsDraft = ("" + __KWL_C_node_config_footer_0.V.is_draft + "") === "1" || _pwSid.indexOf("new_") === 0;

	var _PW_DEFAULT_PROTO_LABELS = {
		socks: "SOCKS5", http: "HTTP", shadowsocks: "Shadowsocks", vmess: "VMess", vless: "VLESS",
		trojan: "Trojan", hysteria2: "Hysteria2", tuic: "TUIC", anytls: "AnyTLS", wireguard: "WireGuard",
		warp: "Cloudflare WARP", masque: "Cloudflare MASQUE", ssh: "SSH", naive: "NaiveProxy",
		_urltest: "URLTest", _iface: "Custom Interface", custom_json: "Custom Outbound JSON"
	};
	var _PW_AUTO_REMARK_SET = {
		"SOCKS5": 1, "Socks": 1, "HTTP": 1, "Shadowsocks": 1, "VMess": 1, "Vmess": 1, "VLESS": 1,
		"Trojan": 1, "Hysteria2": 1, "TUIC": 1, "AnyTLS": 1, "WireGuard": 1, "Cloudflare WARP": 1,
		"Cloudflare MASQUE": 1, "MASQUE": 1, "SSH": 1, "NaiveProxy": 1, "NaïveProxy": 1,
		"URLTest": 1, "Custom Interface": 1, "Custom Outbound JSON": 1
	};

	function pwNormNetStr(raw, mode) {
		return (typeof window.pwNormNetStr === "function") ? window.pwNormNetStr(raw, mode) : String(raw == null ? "" : raw).trim();
	}
	function pwIsValidHostOrIp(v) {
		return (typeof window.pwIsValidHostOrIp === "function") ? window.pwIsValidHostOrIp(v) : !!v;
	}
	function pwIsIpOnly(v) {
		return (typeof window.pwIsIpLiteral === "function") ? window.pwIsIpLiteral(v) : !!v;
	}
	function pwB64ByteLen(s) {
		return (typeof window.pwB64ByteLen === "function") ? window.pwB64ByteLen(s) : -1;
	}

	function pwIsRowVisible(row) {
		if (!row || !document.body.contains(row)) return false;
		if (row.classList.contains("pw-hidden")) return false;
		var cur = row;
		while (cur && cur !== document.body) {
			if (cur.style && cur.style.display === "none") return false;
			var cs = window.getComputedStyle ? window.getComputedStyle(cur) : null;
			if (cs && cs.display === "none") return false;
			cur = cur.parentElement;
		}
		return true;
	}

	function pwFindField(optKey) {
		var names = [
			"cbid." + _pwCfgName + "." + _pwSid + ".singbox_" + optKey,
			"cbid." + _pwCfgName + "." + _pwSid + "." + optKey
		];
		for (var ni = 0; ni < names.length; ni++) {
			var cbid = names[ni];
			var rowId = "cbi-" + cbid.replace(/\./g, "-");
			var row = document.getElementById(rowId);
			var byName = document.getElementsByName(cbid);
			if (!row && byName && byName.length > 0) {
				row = byName[0].closest ? byName[0].closest(".cbi-value") : null;
			}
			var byId = document.getElementById(cbid);
			if (!row && byId) {
				row = byId.closest ? byId.closest(".cbi-value") : null;
			}
			if (!row && (!byName || !byName.length) && !byId) continue;

			var visible = pwIsRowVisible(row);
			var focusEl = null;
			var borderEl = null;
			var lvDisp = document.getElementById(cbid + ".display");
			var mvBox = (byId && byId.classList && byId.classList.contains("mv-container")) ? byId : null;

			if (lvDisp) {
				focusEl = lvDisp;
				borderEl = lvDisp;
			} else if (mvBox) {
				focusEl = document.getElementById(cbid + ".search") || mvBox;
				borderEl = mvBox.querySelector(".mv_list_container") || mvBox;
			} else if (byName && byName.length > 0) {
				for (var i = 0; i < byName.length; i++) {
					if (byName[i].type !== "hidden") {
						focusEl = byName[i];
						break;
					}
				}
				if (!focusEl) focusEl = byName[0];
				if (focusEl && row) {
					var combo = document.getElementById("cbi.combobox." + cbid);
					if (combo && combo.style.display !== "none") focusEl = combo;
				}
				borderEl = focusEl;
			} else if (byId) {
				focusEl = byId.querySelector ? (byId.querySelector("input:not([type='hidden']):not([type='button']), select, textarea") || byId) : byId;
				borderEl = focusEl;
			}

			var val = "";
			var listVals = [];
			if (mvBox) {
				var qInputs = document.querySelectorAll('input[name="' + cbid + '"]');
				qInputs.forEach(function(inp) {
					if ((inp.type === "hidden" || inp.checked) && inp.value && inp.value.trim() !== "") {
						listVals.push(inp.value.trim());
					}
				});
				val = listVals.join(" ");
			} else if (row && row.querySelector(".cbi-dynlist, [name='" + cbid + "']") && byName && byName.length > 1) {
				for (var di = 0; di < byName.length; di++) {
					var el = byName[di];
					if (el.type === "checkbox" || el.type === "radio") {
						if (el.checked && el.value) listVals.push(el.value.trim());
					} else if (el.value && el.value.trim() !== "") {
						listVals.push(el.value.trim());
					}
				}
				val = listVals.join(" ");
			} else if (byName && byName.length > 0) {
				var ctrl = byName[0];
				if (ctrl.type === "checkbox") {
					val = ctrl.checked ? "1" : "0";
				} else {
					val = (ctrl.value == null) ? "" : String(ctrl.value);
					if (val.trim() !== "") listVals.push(val.trim());
				}
			} else if (focusEl && "value" in focusEl) {
				val = String(focusEl.value || "");
				if (val.trim() !== "") listVals.push(val.trim());
			}
			if (row && listVals.length === 0) {
				var extraDraftInp = row.querySelector("input.cbi-input-text:not([name])");
				if (extraDraftInp && extraDraftInp.value && extraDraftInp.value.trim() !== "") {
					listVals.push(extraDraftInp.value.trim());
					if (!val) val = extraDraftInp.value.trim();
				}
			}

			var labelEl = row ? row.querySelector(".cbi-value-title") : null;
			var labelText = "";
			if (labelEl) {
				labelText = (labelEl.getAttribute("data-pw-orig-title") || labelEl.textContent || "").replace(/\s*\*\s*$/, "").trim();
				if (!labelEl.hasAttribute("data-pw-orig-title") && labelText) {
					labelEl.setAttribute("data-pw-orig-title", labelText);
				}
			}
			return {
				key: optKey,
				cbid: cbid,
				row: row,
				visible: visible,
				focusEl: focusEl,
				borderEl: borderEl,
				labelEl: labelEl,
				label: labelText || optKey,
				value: val,
				list: listVals
			};
		}
		return null;
	}

	function pwClearAllFieldErrors() {
		var root = document.getElementById("cbi-" + _pwCfgName) || document;
		if (window.pwClearScopeErrors) window.pwClearScopeErrors(root);
	}

	function pwMarkFieldError(f, msg) {
		if (!f) return;
		var el = f.borderEl || f.focusEl || f.row;
		if (el && window.pwMarkFieldError) {
			window.pwMarkFieldError(el, "⚠ " + msg);
		}
	}

	function pwSetReqStar(optKey, isReq) {
		var f = pwFindField(optKey);
		if (!f || !f.labelEl || !window.pwSetReqStar) return;
		window.pwSetReqStar(f.labelEl, !!(isReq && f.visible), _kwlT("Required field"));
	}

	function pwSyncNodeFormUX() {
		var fProto = pwFindField("protocol");
		var proto = fProto ? fProto.value.trim() : "";
		var isZeroEp = _pwIsSbExt && (proto === "warp" || proto === "masque");
		var fHop = pwFindField("hysteria2_hop");
		var hasHop = (proto === "hysteria2" && fHop && fHop.visible && fHop.value.trim() !== "");
		var fSsMethod = pwFindField("ss_method");
		var ssMethod = (fSsMethod && fSsMethod.value.trim()) || "none";
		var fTls = pwFindField("tls");
		var tlsOn = (fTls && fTls.visible && fTls.value === "1") || proto === "hysteria2" || proto === "tuic" || proto === "naive" || proto === "masque";
		var fReality = pwFindField("reality");
		var realityOn = !!(tlsOn && fReality && fReality.visible && fReality.value === "1");
		var fObfs = pwFindField("hysteria2_obfs_type");
		var isSalamander = (proto === "hysteria2" && fObfs && fObfs.visible && fObfs.value === "salamander");
		var fUser = pwFindField("username");
		var fPass = pwFindField("password");
		var fSshKey = pwFindField("ssh_priv_key");
		var hasUser = !!(fUser && fUser.visible && fUser.value.trim() !== "");
		var hasPass = !!(fPass && fPass.visible && fPass.value.trim() !== "");
		var hasSshKey = !!(fSshKey && fSshKey.visible && fSshKey.value.trim() !== "");
		var fAddMode = pwFindField("node_add_mode");
		var isBatchUt = (proto === "_urltest" && fAddMode && fAddMode.value === "batch");
		var fChain = pwFindField("chain_proxy");
		var chainVal = fChain ? fChain.value : "";

		pwSetReqStar("remarks", true);
		pwSetReqStar("custom_outbound_json", proto === "custom_json");
		pwSetReqStar("iface", proto === "_iface");
		pwSetReqStar("urltest_node", proto === "_urltest" && !isBatchUt);

		var isNormal = (proto !== "" && proto.charAt(0) !== "_" && proto !== "custom_json");
		pwSetReqStar("address", isNormal && !isZeroEp);
		pwSetReqStar("port", isNormal && !isZeroEp && !hasHop);
		pwSetReqStar("uuid", proto === "vmess" || proto === "vless" || proto === "tuic");
		pwSetReqStar("username", proto === "naive" || ((proto === "socks" || proto === "http") && hasPass));
		pwSetReqStar("password",
			proto === "trojan" || proto === "anytls" || proto === "naive"
			|| (proto === "shadowsocks" && ssMethod !== "none")
			|| ((proto === "socks" || proto === "http") && hasUser)
			|| (proto === "ssh" && !hasSshKey)
		);
		pwSetReqStar("hysteria2_auth_password", proto === "hysteria2");
		pwSetReqStar("hysteria2_obfs_password", isSalamander);
		pwSetReqStar("tls_serverName", realityOn);
		pwSetReqStar("reality_publicKey", realityOn);
		pwSetReqStar("wireguard_public_key", proto === "wireguard");
		pwSetReqStar("wireguard_secret_key", proto === "wireguard");
		pwSetReqStar("wireguard_local_address", proto === "wireguard");

		var fTlsCert = pwFindField("tls_certificate");
		pwSetReqStar("tls_certificate_pem", !!(fTlsCert && fTlsCert.visible && fTlsCert.value === "1"));
		var fXExtra = pwFindField("use_xhttp_extra");
		pwSetReqStar("xhttp_extra", !!(fXExtra && fXExtra.visible && fXExtra.value === "1"));
		var fStls = pwFindField("shadowtls");
		var stlsOn = !!(fStls && fStls.visible && fStls.value === "1");
		pwSetReqStar("shadowtls_password", stlsOn);
		pwSetReqStar("shadowtls_serverName", stlsOn);
		var fDr = pwFindField("domain_resolver");
		var drVal = (fDr && fDr.visible) ? fDr.value : "";
		pwSetReqStar("domain_resolver_dns", drVal === "tcp" || drVal === "udp");
		pwSetReqStar("domain_resolver_dns_https", drVal === "https");
		pwSetReqStar("preproxy_node", chainVal === "1");
		pwSetReqStar("to_node", chainVal === "2");
		pwSetReqStar("outbound_iface", chainVal === "3");

		var fAddr = pwFindField("address");
		if (fAddr && fAddr.focusEl && fAddr.focusEl.tagName === "INPUT") {
			fAddr.focusEl.placeholder = isZeroEp ? _kwlT("Auto-selected if blank") : "example.com / 1.2.3.4";
		}
		var fPort = pwFindField("port");
		if (fPort && fPort.focusEl && fPort.focusEl.tagName === "INPUT") {
			fPort.focusEl.placeholder = isZeroEp ? _kwlT("Auto-selected if blank") : (hasHop ? _kwlT("Optional when Port Hopping is set") : "1-65535");
		}
	}

	window.pwValidateNodeConfigForm = function(forLiveTest) {
		pwClearAllFieldErrors();
		var errs = [];
		function fail(f, msg) {
			if (!f) return;
			pwMarkFieldError(f, msg);
			errs.push({ field: f, msg: msg });
		}

		var fRmk = pwFindField("remarks");
		if (!forLiveTest && fRmk && fRmk.visible && fRmk.value.trim() === "") {
			fail(fRmk, _kwlT("Remark cannot be empty."));
		}

		var fProto = pwFindField("protocol");
		var proto = fProto ? fProto.value.trim() : "";

		if (proto === "custom_json") {
			var fCj = pwFindField("custom_outbound_json");
			if (fCj && fCj.visible) {
				var rawCj = fCj.value.trim();
				if (!rawCj) {
					fail(fCj, _kwlT("Paste a JSON object first."));
				} else if (!is_json(rawCj)) {
					fail(fCj, _kwlT("Must be JSON text!"));
				}
			}
		} else if (proto === "_iface") {
			var fIf = pwFindField("iface");
			if (fIf && fIf.visible) {
				var iv = fIf.value.trim();
				if (!iv || !/^[A-Za-z0-9._:-]+$/.test(iv)) {
					fail(fIf, _kwlT("Select or enter a valid outbound interface name."));
				}
			}
		} else if (proto === "_urltest") {
			var fAm = pwFindField("node_add_mode");
			var am = (fAm && fAm.value) || "manual";
			if (am === "manual") {
				var fUt = pwFindField("urltest_node");
				if (fUt && fUt.visible && fUt.list.length === 0) {
					fail(fUt, _kwlT("Select at least one member node for Manual policy group, or switch Node Addition Method to Batch."));
				}
			} else if (am === "batch") {
				var fRule = pwFindField("node_match_rule");
				var fGrp = pwFindField("node_group");
				var fSafe = pwFindField("urltest_safe_only");
				var fTop = pwFindField("urltest_keep_top");
				var hasGrp = !!(fGrp && fGrp.list.length > 0);
				var hasRule = !!(fRule && fRule.value.trim() !== "");
				var hasSafe = !!(fSafe && fSafe.value === "1");
				var hasTop = !!(fTop && (parseInt(fTop.value, 10) || 0) > 0);
				if (fRule && fRule.visible && !hasRule && !hasGrp && !hasSafe && !hasTop) {
					fail(fRule, _kwlT("In Batch mode, enter a Node Matching Rule or select at least one Group above."));
				}
			}
		} else if (proto !== "" && proto.charAt(0) !== "_") {
			var isZeroEp = _pwIsSbExt && (proto === "warp" || proto === "masque");
			var fAddr = pwFindField("address");
			var cleanAddr = "";
			if (fAddr && fAddr.visible) {
				cleanAddr = pwNormNetStr(fAddr.value, "nospace").replace(/^\[|\]$/g, "");
				if (cleanAddr !== fAddr.value && fAddr.focusEl && "value" in fAddr.focusEl && cleanAddr !== "") {
					fAddr.focusEl.value = cleanAddr;
				}
				if (!cleanAddr) {
					if (!isZeroEp) fail(fAddr, _kwlT("Server address cannot be empty."));
				} else if (!pwIsValidHostOrIp(cleanAddr)) {
					fail(fAddr, _kwlT("Enter a valid Server Address (IP or domain)."));
				} else if (_pwIsSbExt && proto === "masque" && !pwIsIpOnly(cleanAddr)) {
					fail(fAddr, _kwlT("Cloudflare MASQUE endpoint address must be an IPv4/IPv6 address (or leave blank for auto endpoint)."));
				}
			}

			var fHop = pwFindField("hysteria2_hop");
			var cleanHop = "";
			if (proto === "hysteria2" && fHop && fHop.visible && fHop.value.trim() !== "") {
				cleanHop = pwNormNetStr(fHop.value, "ports");
				var hopOk = true;
				cleanHop.split(",").forEach(function(seg) {
					var m = seg.match(/^(\d+)(?::(\d+))?$/);
					if (!m) { hopOk = false; return; }
					var a = Number(m[1]), b = m[2] ? Number(m[2]) : a;
					if (a < 1 || b > 65535 || a > b) hopOk = false;
				});
				if (!hopOk) {
					fail(fHop, _kwlT("Invalid port hopping range (use 1000-2000 or 1000:2000, 1-65535)."));
				}
			}

			var fPort = pwFindField("port");
			if (fPort && fPort.visible) {
				var cleanPort = pwNormNetStr(fPort.value, "nospace");
				if (cleanPort !== fPort.value && fPort.focusEl && "value" in fPort.focusEl && cleanPort !== "") {
					fPort.focusEl.value = cleanPort;
				}
				if (!cleanPort) {
					if (!isZeroEp && !(proto === "hysteria2" && cleanHop !== "")) {
						fail(fPort, proto === "hysteria2"
							? _kwlT("Port cannot be empty (or configure Port hopping range below).")
							: _kwlT("Port must be between 1 and 65535."));
					}
				} else {
					var pn = Number(cleanPort);
					if (!/^\d+$/.test(cleanPort) || pn < 1 || pn > 65535) {
						fail(fPort, _kwlT("Invalid port number."));
					}
				}
			}

			var fUuid = pwFindField("uuid");
			if (fUuid && fUuid.visible && (proto === "vmess" || proto === "vless" || proto === "tuic")) {
				var uv = fUuid.value.trim();
				if (!uv) {
					fail(fUuid, _kwlT("UUID cannot be empty."));
				} else if (/\s/.test(uv)) {
					fail(fUuid, _kwlT("UUID cannot contain spaces or control characters."));
				} else if (proto === "tuic" && !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(uv)) {
					fail(fUuid, _kwlT("TUIC requires a standard 36-character UUID (e.g. 00000000-0000-0000-0000-000000000000)."));
				}
			}

			var fUser = pwFindField("username");
			var fPass = pwFindField("password");
			var usrVal = (fUser && fUser.visible) ? fUser.value.trim() : "";
			var passVal = (fPass && fPass.visible) ? fPass.value.trim() : "";

			if (fUser && fUser.visible) {
				if (!usrVal) {
					if (proto === "naive") fail(fUser, _kwlT("Username cannot be empty."));
					else if ((proto === "socks" || proto === "http") && passVal !== "") {
						fail(fUser, _kwlT("Username cannot be empty when Password is set."));
					}
				}
			}

			if (fPass && fPass.visible) {
				if (!passVal) {
					if (proto === "trojan" || proto === "anytls" || proto === "naive") {
						fail(fPass, _kwlT("Password cannot be empty."));
					} else if (proto === "shadowsocks") {
						var fSm = pwFindField("ss_method");
						var sm = (fSm && fSm.value.trim()) || "none";
						if (sm !== "none") fail(fPass, _kwlT("Password cannot be empty."));
					} else if ((proto === "socks" || proto === "http") && usrVal !== "") {
						fail(fPass, _kwlT("Password cannot be empty when Username is set."));
					} else if (proto === "ssh") {
						var fSk = pwFindField("ssh_priv_key");
						if (!fSk || !fSk.visible || fSk.value.trim() === "") {
							fail(fPass, _kwlT("SSH requires either a Password or a Private Key below."));
						}
					}
				} else if (proto === "shadowsocks") {
					var fSm2 = pwFindField("ss_method");
					var sm2 = (fSm2 && fSm2.value.trim()) || "";
					if (sm2.indexOf("2022-blake3-") === 0) {
						var needB = sm2.indexOf("128") !== -1 ? 16 : 32;
						var badKey = passVal.split(":").some(function(part) { return pwB64ByteLen(part.trim()) !== needB; });
						if (badKey) {
							var tpl = _kwlT("Shadowsocks 2022 (%s) requires a valid %d-byte Base64 key.");
							fail(fPass, tpl.replace("%s", sm2).replace("%d", String(needB)));
						}
					}
				}
			}

			if (proto === "vless") {
				var fFlow = pwFindField("flow");
				if (fFlow && fFlow.visible && fFlow.value === "xtls-rprx-vision") {
					var fTr = pwFindField("transport");
					var trV = (fTr && fTr.visible && fTr.value) ? fTr.value : "tcp";
					var fTlsV = pwFindField("tls");
					var tlsV = (fTlsV && fTlsV.visible && fTlsV.value === "1");
					var fEnc = pwFindField("encryption");
					var encV = (fEnc && fEnc.visible) ? fEnc.value.trim() : "none";
					var hasEnc = _pwIsSbExt && encV !== "" && encV !== "none";
					if ((trV !== "" && trV !== "tcp") || (!tlsV && !hasEnc)) {
						fail(fFlow, _kwlT("VLESS XTLS-Vision requires TCP transport with TLS / REALITY (or VLESS Encryption) enabled."));
					}
				}
			}

			if (proto === "hysteria2") {
				var fHyPw = pwFindField("hysteria2_auth_password");
				if (fHyPw && fHyPw.visible && fHyPw.value.trim() === "") {
					fail(fHyPw, _kwlT("Password cannot be empty."));
				}
				var fHyOb = pwFindField("hysteria2_obfs_type");
				var fHyObPw = pwFindField("hysteria2_obfs_password");
				if (fHyOb && fHyOb.visible && fHyOb.value === "salamander" && fHyObPw && fHyObPw.visible && fHyObPw.value.trim() === "") {
					fail(fHyObPw, _kwlT("Obfs Password cannot be empty when Salamander obfuscation is enabled."));
				}
			}

			if (proto === "wireguard") {
				var fWgPub = pwFindField("wireguard_public_key");
				if (fWgPub && fWgPub.visible) {
					var wpv = fWgPub.value.trim();
					if (!wpv) fail(fWgPub, _kwlT("WireGuard Public Key cannot be empty."));
					else if (pwB64ByteLen(wpv) !== 32) fail(fWgPub, _kwlT("Invalid WireGuard Public Key (must be a 32-byte Base64 key)."));
				}
				var fWgSec = pwFindField("wireguard_secret_key");
				if (fWgSec && fWgSec.visible) {
					var wsv = fWgSec.value.trim();
					if (!wsv) fail(fWgSec, _kwlT("WireGuard Private Key cannot be empty."));
					else if (pwB64ByteLen(wsv) !== 32) fail(fWgSec, _kwlT("Invalid WireGuard Private Key (must be a 32-byte Base64 key)."));
				}
				var fWgPsk = pwFindField("wireguard_preSharedKey");
				if (fWgPsk && fWgPsk.visible && fWgPsk.value.trim() !== "" && pwB64ByteLen(fWgPsk.value.trim()) !== 32) {
					fail(fWgPsk, _kwlT("Invalid WireGuard Pre-shared Key (must be a 32-byte Base64 key)."));
				}
				var fWgLoc = pwFindField("wireguard_local_address");
				if (fWgLoc && fWgLoc.visible && fWgLoc.list.length === 0) {
					fail(fWgLoc, _kwlT("WireGuard Local Address cannot be empty (e.g. 172.16.0.2/32)."));
				}
			}

			var fTls = pwFindField("tls");
			var tlsOn = (fTls && fTls.visible && fTls.value === "1") || proto === "hysteria2" || proto === "tuic" || proto === "naive" || proto === "masque";
			var fReality = pwFindField("reality");
			var realityOn = !!(tlsOn && fReality && fReality.visible && fReality.value === "1");
			var fSni = pwFindField("tls_serverName");
			var sniVal = (fSni && fSni.visible) ? pwNormNetStr(fSni.value, "nospace").replace(/^\[|\]$/g, "") : "";

			if (fSni && fSni.visible) {
				if (!sniVal && realityOn) {
					fail(fSni, _kwlT("SNI Domain cannot be empty when REALITY is enabled."));
				} else if (sniVal && !pwIsValidHostOrIp(sniVal)) {
					fail(fSni, _kwlT("Enter a valid SNI domain name."));
				}
			}
			if (realityOn) {
				var fRpk = pwFindField("reality_publicKey");
				if (fRpk && fRpk.visible) {
					var rpk = fRpk.value.trim();
					if (!rpk) fail(fRpk, _kwlT("REALITY Public Key cannot be empty."));
					else if (!/^[A-Za-z0-9+/_-]+={0,2}$/.test(rpk)) fail(fRpk, _kwlT("Invalid REALITY Public Key format (must be Base64 / Base64URL)."));
				}
				var fRsid = pwFindField("reality_shortId");
				if (fRsid && fRsid.visible && fRsid.value.trim() !== "") {
					var rsid = fRsid.value.trim();
					if (rsid.length > 16 || !/^[0-9a-fA-F]+$/.test(rsid)) {
						fail(fRsid, _kwlT("REALITY Short Id must be 1-16 hexadecimal characters (0-9, a-f)."));
					}
				}
			}

			var fTlsCert = pwFindField("tls_certificate");
			if (tlsOn && fTlsCert && fTlsCert.visible && fTlsCert.value === "1") {
				var fPem = pwFindField("tls_certificate_pem");
				if (fPem && fPem.visible && fPem.value.trim() === "") {
					fail(fPem, _kwlT("TLS Certificate (PEM) content cannot be empty when enabled."));
				}
			}

			var fEch = pwFindField("ech");
			if (tlsOn && fEch && fEch.visible && fEch.value === "1") {
				var fEchCfg = pwFindField("ech_config");
				var fEchQ = pwFindField("ech_query_server_name");
				var echHasDom = (cleanAddr !== "" && !pwIsIpOnly(cleanAddr) && pwIsValidHostOrIp(cleanAddr));
				if (fEchCfg && fEchCfg.visible && fEchCfg.value.trim() === "" && (!fEchQ || fEchQ.value.trim() === "") && sniVal === "" && !echHasDom) {
					fail(fEchCfg, _kwlT("ECH requires either an ECH Config, an ECH Query Domain, or a domain name in SNI / Server Address."));
				}
			}

			var fXExtra = pwFindField("use_xhttp_extra");
			if (fXExtra && fXExtra.visible && fXExtra.value === "1") {
				var fXe = pwFindField("xhttp_extra");
				if (fXe && fXe.visible) {
					var xev = fXe.value.trim();
					if (!xev || !is_json(xev)) {
						fail(fXe, "XHTTP Extra " + _kwlT("Must be JSON text!"));
					}
				}
			}

			var fStls = pwFindField("shadowtls");
			if (fStls && fStls.visible && fStls.value === "1") {
				var fStlsPw = pwFindField("shadowtls_password");
				if (fStlsPw && fStlsPw.visible && fStlsPw.value.trim() === "") {
					fail(fStlsPw, _kwlT("ShadowTLS Password cannot be empty."));
				}
				var fStlsSni = pwFindField("shadowtls_serverName");
				if (fStlsSni && fStlsSni.visible) {
					var stSni = pwNormNetStr(fStlsSni.value, "nospace");
					if (!stSni) fail(fStlsSni, _kwlT("ShadowTLS Domain cannot be empty."));
					else if (!pwIsValidHostOrIp(stSni)) fail(fStlsSni, _kwlT("Enter a valid SNI domain name."));
				}
			}

			var fDr = pwFindField("domain_resolver");
			if (fDr && fDr.visible) {
				if (fDr.value === "tcp" || fDr.value === "udp") {
					var fDrIp = pwFindField("domain_resolver_dns");
					if (fDrIp && fDrIp.visible && fDrIp.value.trim() === "") {
						fail(fDrIp, _kwlT("DNS server address cannot be empty."));
					}
				} else if (fDr.value === "https") {
					var fDrDoh = pwFindField("domain_resolver_dns_https");
					if (fDrDoh && fDrDoh.visible && !/^https:\/\/\S+$/i.test(fDrDoh.value.trim())) {
						fail(fDrDoh, _kwlT("Enter a valid DoH URL starting with https://."));
					}
				}
			}
		}

		var fChain = pwFindField("chain_proxy");
		if (fChain && fChain.visible) {
			if (fChain.value === "1") {
				var fPre = pwFindField("preproxy_node");
				if (fPre && fPre.visible && (!fPre.value || fPre.value.trim() === "")) {
					fail(fPre, _kwlT("Please select a valid target node for Chain Proxy."));
				}
			} else if (fChain.value === "2") {
				var fTo = pwFindField("to_node");
				if (fTo && fTo.visible && (!fTo.value || fTo.value.trim() === "")) {
					fail(fTo, _kwlT("Please select a valid target node for Chain Proxy."));
				}
			} else if (fChain.value === "3") {
				var fOutIf = pwFindField("outbound_iface");
				if (fOutIf && fOutIf.visible) {
					var oiv = fOutIf.value.trim();
					if (!oiv || !/^[A-Za-z0-9._:-]+$/.test(oiv)) {
						fail(fOutIf, _kwlT("Select or enter a valid outbound interface name."));
					}
				}
			}
		}

		if (errs.length > 0) {
			var first = errs[0];
			if (first.field.row && first.field.row.scrollIntoView) {
				try { first.field.row.scrollIntoView({ behavior: "smooth", block: "center" }); } catch (e) { first.field.row.scrollIntoView(); }
			}
			if (first.field.focusEl && typeof first.field.focusEl.focus === "function") {
				setTimeout(function() {
					try { first.field.focusEl.focus({ preventScroll: true }); } catch (e) { try { first.field.focusEl.focus(); } catch (e2) {} }
				}, 160);
			}
			var prefixMsg = forLiveTest ? _kwlT("Please complete required fields before testing:") : _kwlT("Please complete required fields before saving:");
			var toastTxt = prefixMsg + " [" + first.field.label + "] " + first.msg;
			if (typeof window.pwToast === "function") {
				window.pwToast(toastTxt, "err");
			}
			return false;
		}
		return true;
	};

	document.addEventListener("DOMContentLoaded", function () {
		document.addEventListener("input", function(ev) {
			schedulePreviewRefresh();
			var row = ev && ev.target && ev.target.closest ? ev.target.closest(".cbi-value") : null;
			if (row) {
				row.querySelectorAll(".pw-input-invalid").forEach(function(n) { n.classList.remove("pw-input-invalid"); });
				row.querySelectorAll(".pw-field-err-msg").forEach(function(n) { n.remove(); });
			}
			setTimeout(pwSyncNodeFormUX, 20);
		});
		document.addEventListener("change", function(ev) {
			schedulePreviewRefresh();
			var row = ev && ev.target && ev.target.closest ? ev.target.closest(".cbi-value") : null;
			if (row) {
				row.querySelectorAll(".pw-input-invalid").forEach(function(n) { n.classList.remove("pw-input-invalid"); });
				row.querySelectorAll(".pw-field-err-msg").forEach(function(n) { n.remove(); });
			}
			setTimeout(pwSyncNodeFormUX, 30);
		});

		var cbiForm = document.querySelector('form[name="cbi"]') || (document.getElementById("cbi-" + _pwCfgName) && document.getElementById("cbi-" + _pwCfgName).closest("form"));
		if (cbiForm) {
			cbiForm.setAttribute("data-pw-custom-vld", "1");
			cbiForm.addEventListener("submit", function(ev) {
				var sub = ev.submitter;
				if (sub && sub.name && sub.name.indexOf("cbi.rts.") === 0) return;
				if (!window.pwValidateNodeConfigForm(false)) {
					ev.preventDefault();
					ev.stopImmediatePropagation();
					return false;
				}
			}, true);
		}

		setTimeout(pwSyncNodeFormUX, 90);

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
				var nextProto = el.value;
				if (_pwIsDraft) {
					var rElCur = getOption(_pwCfgName, _pwSid, "remarks");
					if (rElCur) {
						var curR = (rElCur.value || "").trim();
						if (curR === "" || _PW_AUTO_REMARK_SET[curR]) {
							rElCur.value = _PW_DEFAULT_PROTO_LABELS[nextProto] || nextProto.toUpperCase();
						}
					}
					if (nextProto === "trojan" || nextProto === "anytls") {
						setTimeout(function() {
							var fTlsChk = pwFindField("tls");
							if (fTlsChk && fTlsChk.focusEl && fTlsChk.focusEl.type === "checkbox" && !fTlsChk.focusEl.checked) {
								fTlsChk.focusEl.checked = true;
								try {
									fTlsChk.focusEl.dispatchEvent(new Event("change", { bubbles: true }));
									if (typeof cbi_d_update === "function") cbi_d_update();
								} catch (e) {}
							}
							pwSyncNodeFormUX();
						}, 35);
					}
				}
				if (o_val !== nextProto && (isLayoutSplitProto(nextProto) || isLayoutSplitProto(o_val))) {
					try {
						const rEl = getOption("" + __KWL_C_node_config_footer_0.V.config + "", "" + __KWL_C_node_config_footer_0.V.sid + "", "remarks");
						const gEl = getOption("" + __KWL_C_node_config_footer_0.V.config + "", "" + __KWL_C_node_config_footer_0.V.sid + "", "group");
						sessionStorage.setItem(draftMetaKey, JSON.stringify({
							remarks: rEl ? rEl.value : undefined,
							group: gEl ? gEl.value : undefined,
							timestamp: Date.now()
						}));
					} catch (e) {}
					pwPreview({ protocol: nextProto });
					return;
				}
				o_val = nextProto;
				setTimeout(pwSyncNodeFormUX, 40);
			});
		});
	});
	})();
