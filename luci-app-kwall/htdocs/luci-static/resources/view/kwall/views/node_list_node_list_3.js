/* KWall Static View Bundle: node_list_node_list_3 (browser-cached, named context) */
var __KWL_C_node_list_node_list_3 = (window.kwlPopCtx ? window.kwlPopCtx('node_list_node_list_3') : ((window.__KWL_Q && window.__KWL_Q.node_list_node_list_3 && window.__KWL_Q.node_list_node_list_3.shift()) || { V: {}, R: {} }));
var _kwlT = window._kwlT || function(k) { return (window._KWL_I18N && window._KWL_I18N[k] != null) ? window._KWL_I18N[k] : k; };
window.pwCloseNodeJsonModal = function() {
		var m = document.getElementById("pw_node_json_modal_mask");
		if (m) m.classList.remove("is-open");
	};

	window.pwOpenNodeJsonModal = function(nid) {
		if (!nid) return;
		if (typeof window.pwSyncNativeTheme === "function") window.pwSyncNativeTheme();
		var obj = window._pwNodeByIdMap && window._pwNodeByIdMap[nid];
		var mask = document.getElementById("pw_node_json_modal_mask");
		var ttl = document.getElementById("pw_njson_title");
		var meta = document.getElementById("pw_njson_meta");
		var box = document.getElementById("pw_njson_box");
		if (!mask || !box) return;
		var label = (obj && (obj.remarks || obj.remark)) || nid;
		if (ttl) ttl.textContent = "" + _kwlT("Inspect Sing-Box Outbound JSON") + " · " + label;
		if (meta) meta.textContent = "⏳ " + _kwlT("Generating live Sing-Box outbound JSON on demand...") + "";
		box.value = "";
		mask.classList.add("is-open");
		var fd = new FormData();
		fd.append("id", nid);
		fetch('' + __KWL_C_node_list_node_list_3.V.url_preview_node_outbound + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (res && res.ok && res.json) {
					box.value = res.json;
					var advTxt = (res.chain_advisory && res.chain_advisory.summary) ? (" · " + res.chain_advisory.summary) : "";
					if (meta) meta.textContent = "✓ Sing-Box Outbound / Endpoint JSON" + advTxt;
				} else {
					box.value = (res && res.message) ? String(res.message) : "" + _kwlT("Incomplete node parameters for outbound generation.") + "";
					if (meta) meta.textContent = "⚠ " + _kwlT("Unable to compile outbound JSON for this node") + "";
				}
			})
			.catch(function() {
				box.value = "" + _kwlT("Network Error") + "";
				if (meta) meta.textContent = "✕ " + _kwlT("Network Error") + "";
			});
	};

	window.pwCopyNodeJsonModal = function() {
		var box = document.getElementById("pw_njson_box");
		if (!box || !box.value) return;
		if (window.pwCopyTextFallback) {
			window.pwCopyTextFallback(box.value, function(ok) {
				if (ok && window.pwToast) window.pwToast("✓ " + _kwlT("Copied Sing-Box outbound JSON to clipboard") + "", "ok");
			});
		}
	};

	window.pwCloseNodeShareModal = function() {
		var m = document.getElementById("pw_node_share_modal_mask");
		if (m) m.classList.remove("is-open");
	};

	window.pwCopyShareModalUri = function() {
		var ta = document.getElementById("pw_nshare_uri_box");
		if (!ta || !ta.value) return;
		var cnt = Number(ta.getAttribute("data-cnt") || "1") || 1;
		if (window.pwCopyTextFallback) {
			window.pwCopyTextFallback(ta.value, function(ok) {
				if (ok) {
					var msg = cnt > 1
						? "" + _kwlT("Copied %d node share links to clipboard") + "".replace("%d", String(cnt))
						: "" + _kwlT("Copied share link to clipboard") + "";
					if (window.pwToast) window.pwToast(msg, "ok");
				}
			});
		}
	};

	window.pwOpenNodeShareModal = function(nid) {
		var obj = window._pwNodeByIdMap && window._pwNodeByIdMap[nid];
		if (!obj || typeof window.pwBuildShareUrlFromNode !== "function") return;
		var uri = window.pwBuildShareUrlFromNode(obj);
		if (!uri) {
			if (window.pwToast) window.pwToast("" + _kwlT("This virtual or composite node cannot be exported as a standard share URI.") + "", "warn");
			return;
		}
		if (typeof window.pwSyncNativeTheme === "function") window.pwSyncNativeTheme();
		var mask = document.getElementById("pw_node_share_modal_mask");
		var ttl = document.getElementById("pw_nshare_title");
		var qrSec = document.getElementById("pw_nshare_qr_section");
		var qrBox = document.getElementById("pw_nshare_qr_box");
		var qrTip = document.getElementById("pw_nshare_qr_tip");
		var uriBox = document.getElementById("pw_nshare_uri_box");
		var cpBtn = document.getElementById("pw_nshare_copy_btn");
		if (ttl) ttl.textContent = (window.pwDecodePcdata || String)("" + _kwlT("Node Share & QR Code") + "") + " · " + (obj.remarks || nid);
		if (uriBox) {
			uriBox.value = uri;
			uriBox.rows = 3;
			uriBox.setAttribute("data-cnt", "1");
		}
		if (cpBtn) cpBtn.textContent = "" + _kwlT("Copy Share Link") + "";
		if (qrSec && qrBox) {
			qrSec.style.display = "flex";
			qrBox.innerHTML = "";
			var byteLen = window.TextEncoder ? new TextEncoder().encode(uri).length : uri.length;
			var qrCapOk = (byteLen + (byteLen !== uri.length ? 3 : 0)) <= 1273;
			if (qrCapOk && typeof window.QRCode === "function") {
				try {
					var qr = new QRCode(qrBox, {
						width: 176,
						height: 176,
						colorDark: "#000000",
						colorLight: "#ffffff",
						correctLevel: QRCode.CorrectLevel.M
					});
					qr.makeCode(uri);
					qrBox.style.display = "";
					if (qrTip) qrTip.textContent = "" + _kwlT("Scan with any mobile client (pure-white scan pad stays reliable in Dark Mode)") + "";
				} catch (e) {
					qrBox.style.display = "none";
					if (qrTip) qrTip.textContent = "" + _kwlT("QR payload exceeds capacity; please copy the share link below directly.") + "";
				}
			} else {
				qrBox.style.display = "none";
				if (qrTip) qrTip.textContent = "" + _kwlT("QR payload exceeds capacity; please copy the share link below directly.") + "";
			}
		}
		if (mask) mask.classList.add("is-open");
	};

	window.pwBatchExportSelectedLinks = function() {
		if (typeof window.pwBuildShareUrlFromNode !== "function") return;
		var cbs = document.querySelectorAll("#node_list input.nodes_select:checked");
		var uris = [];
		for (var i = 0; i < cbs.length; i++) {
			var nid = cbs[i].getAttribute("cbid") || "";
			var obj = nid && window._pwNodeByIdMap && window._pwNodeByIdMap[nid];
			if (!obj) continue;
			var u = window.pwBuildShareUrlFromNode(obj);
			if (u) uris.push(u);
		}
		if (!uris.length) {
			if (window.pwToast) window.pwToast("" + _kwlT("No shareable proxy nodes selected.") + "", "warn");
			return;
		}
		if (uris.length === 1) {
			var singleId = cbs[0].getAttribute("cbid") || "";
			if (singleId && window._pwNodeByIdMap && window._pwNodeByIdMap[singleId] && window.pwBuildShareUrlFromNode(window._pwNodeByIdMap[singleId])) {
				window.pwOpenNodeShareModal(singleId);
				window.pwCopyShareModalUri();
				return;
			}
		}
		var joined = uris.join("\n");
		if (typeof window.pwSyncNativeTheme === "function") window.pwSyncNativeTheme();
		var mask = document.getElementById("pw_node_share_modal_mask");
		var ttl = document.getElementById("pw_nshare_title");
		var qrSec = document.getElementById("pw_nshare_qr_section");
		var uriBox = document.getElementById("pw_nshare_uri_box");
		var cpBtn = document.getElementById("pw_nshare_copy_btn");
		if (ttl) ttl.textContent = "" + _kwlT("Batch Export Share Links") + " (" + uris.length + ")";
		if (qrSec) qrSec.style.display = "none";
		if (uriBox) {
			uriBox.value = joined;
			uriBox.rows = Math.min(10, Math.max(4, uris.length));
			uriBox.setAttribute("data-cnt", String(uris.length));
		}
		if (cpBtn) cpBtn.textContent = "" + _kwlT("Copy All Links") + "";
		if (mask) mask.classList.add("is-open");
		window.pwCopyShareModalUri();
	};

	window.pwSyncBatchFloatBar = function(cnt) {
		var bar = document.getElementById("pw_batch_float_bar");
		var num = document.getElementById("pw_batch_sel_cnt");
		if (!bar) return;
		var show = (cnt > 0) && (window.pwNodeMgrActiveTab === "list");
		bar.classList.toggle("is-visible", show);
		if (num) num.textContent = String(cnt || 0);
	};

	window.pwSaveNodeListReturnState = function(focusId) {
		try {
			var curTab = document.querySelector("#node_list .cbi-tabmenu > li.cbi-tab");
			var grp = curTab ? (curTab.getAttribute("group_name") || "") : "";
			var tbl = grp ? document.getElementById("cbi-kwall-nodes-" + grp + "-table") : null;
			var sInp = tbl && tbl.parentElement ? tbl.parentElement.querySelector(".pw-filter input[type='search'], .pw-filter input[type='text']") : null;
			sessionStorage.setItem("kwl_nl_return_state", JSON.stringify({
				ts: Date.now(),
				group: grp,
				filterKw: sInp ? sInp.value : "",
				scrollY: window.scrollY || window.pageYOffset || 0,
				focusId: focusId || ""
			}));
		} catch (e) {}
	};

	function pwAssessClientChainCompat(frontObj, landObj) {
		if (!frontObj || !landObj) return null;
		var fp = String(frontObj.protocol || frontObj.socks_protocol || "").toLowerCase();
		var ft = String(frontObj.transport || "").toLowerCase();
		var lp = String(landObj.protocol || landObj.socks_protocol || "").toLowerCase();
		var lt = String(landObj.transport || "").toLowerCase();
		var landUdp = (lp === "hysteria2" || lp === "tuic" || lp === "wireguard" || lp === "warp" || lp === "masque");
		if (fp === "http" && landUdp) {
			return { warn: true, msg: "" + _kwlT("Protocol Warning: Front hop uses HTTP proxy (TCP-only) and cannot carry UDP packets required by the landing QUIC/WireGuard protocol.") + "" };
		}
		if ((lp === "hysteria2" || lp === "tuic") && fp !== "_urltest") {
			return { warn: false, msg: "" + _kwlT("Protocol Tip: Landing hop uses QUIC (Hysteria2/TUIC); ensure the front transit node supports UDP relay to avoid QUIC-over-TCP head-of-line blocking.") + "" };
		}
		if (ft === "xhttp" || lt === "xhttp") {
			return { warn: false, msg: "" + _kwlT("Protocol Tip: XHTTP split-stream transport inside a multi-hop chain increases handshake RTT and may restrict inner UDP relay.") + "" };
		}
		return null;
	}

	window.pwRenderNqdChainTrack = function() {
		var box = document.getElementById("pw_nqd_chain_track");
		var cmEl = document.getElementById("pw_nqd_chain_mode");
		if (!box || !cmEl) return;
		var cm = cmEl.value;
		if (cm !== "1" && cm !== "2" && cm !== "3" && cm !== "warp") {
			box.style.display = "none";
			box.innerHTML = "";
			return;
		}
		var selfId = window._pwCurrentNqdId || "";
		var selfObj = (selfId && window._pwNodeByIdMap) ? window._pwNodeByIdMap[selfId] : null;
		var selfRmk = (document.getElementById("pw_nqd_remarks")?.value || "").trim() || "" + _kwlT("This Node") + "";
		var hopSel = document.getElementById("pw_nqd_hop_node");
		var hopId = hopSel ? (hopSel.value || "") : "";
		var hopObj = (hopId && window._pwNodeByIdMap) ? window._pwNodeByIdMap[hopId] : null;
		var hopTxt = (hopSel && hopSel.selectedIndex >= 0 && hopId) ? (hopSel.options[hopSel.selectedIndex].text || "") : "" + _kwlT("Select Hop") + "";
		hopTxt = hopTxt.replace(/^\[[^\]]+\]\s*/, "");
		var lan = '<span class="pw-pill pw-pill-slate" style="font-size:11px;">🏠 ' + _kwlT("LAN") + '</span>';
		var arr = '<span style="opacity:0.6;font-weight:700;">➔</span>';
		var flowHtml = "";
		var adv = null;
		if (cm === "1") {
			flowHtml = lan + arr
				+ '<span class="pw-pill pw-pill-amber" style="font-size:11px;">🟧 ' + _kwlT("Front Unblocker") + ': <b>' + escape_html(hopTxt) + '</b></span>' + arr
				+ '<span class="pw-pill pw-pill-green" style="font-size:11px;">🟩 ' + escape_html(selfRmk) + ' · ★ ' + _kwlT("Final Exit IP") + '</span>';
			adv = pwAssessClientChainCompat(hopObj, selfObj);
		} else if (cm === "2") {
			flowHtml = lan + arr
				+ '<span class="pw-pill pw-pill-blue" style="font-size:11px;">🟦 ' + escape_html(selfRmk) + '</span>' + arr
				+ '<span class="pw-pill pw-pill-green" style="font-size:11px;">🛡 ' + _kwlT("Landing Shield") + ': <b>' + escape_html(hopTxt) + '</b> · ★ ' + _kwlT("Final Exit IP") + '</span>';
			adv = pwAssessClientChainCompat(selfObj, hopObj);
		} else if (cm === "warp") {
			flowHtml = lan + arr
				+ '<span class="pw-pill pw-pill-blue" style="font-size:11px;">🟦 ' + escape_html(selfRmk) + '</span>' + arr
				+ '<span class="pw-pill pw-pill-green" style="font-size:11px;">☁ <b>Cloudflare WARP</b> · ★ ' + _kwlT("Clean Exit") + '</span>';
			adv = pwAssessClientChainCompat(selfObj, { protocol: "warp" });
		} else {
			var ifVal = (document.getElementById("pw_nqd_outbound_iface")?.value || "").trim();
			var opt3Txt = ifVal ? (_kwlT("Outbound Interface") + ": " + ifVal) : _kwlT("Outbound Interface");
			flowHtml = lan + arr
				+ '<span class="pw-pill pw-pill-slate" style="font-size:11px;">🔌 ' + escape_html(opt3Txt) + '</span>' + arr
				+ '<span class="pw-pill pw-pill-green" style="font-size:11px;">🟩 ' + escape_html(selfRmk) + ' · ★ ' + _kwlT("Final Exit IP") + '</span>';
		}
		var advHtml = "";
		if (adv && adv.msg) {
			var aStyle = adv.warn
				? "border:1px solid rgba(245,158,11,0.38);background:rgba(245,158,11,0.10);"
				: "border:1px solid rgba(59,130,246,0.28);background:rgba(59,130,246,0.07);";
			advHtml = '<div style="width:100%;margin-top:4px;padding:5px 8px;border-radius:6px;font-size:11.5px;line-height:1.4;' + aStyle + '">'
				+ (adv.warn ? "⚠ " : "💡 ") + escape_html(adv.msg) + '</div>';
		}
		box.innerHTML = flowHtml + advHtml;
		box.style.display = "flex";
	};

	window.pwSyncNqdChainMode = function() {
		var cm = document.getElementById("pw_nqd_chain_mode").value;
		var hf = document.getElementById("pw_nqd_hop_field");
		var hl = document.getElementById("pw_nqd_hop_lbl");
		var hopSel = document.getElementById("pw_nqd_hop_node");
		var iff = document.getElementById("pw_nqd_iface_field");
		if (iff) iff.style.display = (cm === "3") ? "" : "none";
		if (!hf || !hl) return;
		if (cm === "1" || cm === "2") {
			hf.style.display = "";
			hl.textContent = (cm === "1") ? "" + _kwlT("Preproxy Node") + "" : "" + _kwlT("Landing Node") + "";
			if (hopSel) {
				Array.prototype.forEach.call(hopSel.options, function(opt) {
					if (opt.getAttribute("data-is-ut") === "1") {
						var baseCycle = (opt.getAttribute("data-ut-cycle") === "1");
						if (cm === "2") {
							opt.disabled = true;
							opt.hidden = true;
							if (hopSel.value === opt.value) hopSel.value = "";
						} else {
							opt.hidden = false;
							opt.disabled = baseCycle;
						}
					}
				});
			}
		} else {
			hf.style.display = "none";
		}
		window.pwRenderNqdChainTrack();
	};

	function pwIsIpLiteral(host) {
		var h = String(host || "").trim().replace(/^\[|\]$/g, "");
		if (!h) return false;
		if (/^\d{1,3}(\.\d{1,3}){3}$/.test(h)) return true;
		return h.indexOf(":") !== -1;
	}

	function pwGetNqdCredSpec(proto) {
		var p = String(proto || "").toLowerCase();
		if (p === "vless" || p === "vmess") {
			return { mode: "1", secretField: "uuid", secretLabel: _kwlT("UUID") };
		}
		if (p === "trojan" || p === "shadowsocks" || p === "ss" || p === "anytls") {
			return { mode: "1", secretField: "password", secretLabel: _kwlT("Password") };
		}
		if (p === "hysteria2") {
			return { mode: "1", secretField: "hysteria2_auth_password", secretLabel: _kwlT("Password") };
		}
		if (p === "tuic") {
			return { mode: "2", userField: "uuid", userLabel: _kwlT("UUID"), secretField: "password", secretLabel: _kwlT("Password") };
		}
		if (p === "socks" || p === "http" || p === "ssh" || p === "naive") {
			return { mode: "2", userField: "username", userLabel: _kwlT("Username"), secretField: "password", secretLabel: _kwlT("Password") };
		}
		return null;
	}

	function pwGetNqdTlsSpec(obj, proto) {
		var p = String(proto || "").toLowerCase();
		var isReality = (String((obj && obj.reality) || "") === "1");
		var isTls = isReality || (String((obj && obj.tls) || "") === "1") || p === "hysteria2" || p === "tuic" || p === "naive" || p === "masque";
		return { isTls: isTls, isReality: isReality };
	}

	window.pwToggleNqdSecretEye = function(forceMask) {
		var inp = document.getElementById("pw_nqd_secret");
		var btn = document.getElementById("pw_nqd_secret_eye");
		if (!inp) return;
		if (forceMask === true) {
			inp.type = "password";
			if (btn) btn.textContent = "👁";
			return;
		}
		var show = (inp.type === "password");
		inp.type = show ? "text" : "password";
		if (btn) btn.textContent = show ? "🙈" : "👁";
	};

	window.pwOnNqdAddressInput = function() {
		var addrInp = document.getElementById("pw_nqd_address");
		var sniInp = document.getElementById("pw_nqd_sni");
		var tip = document.getElementById("pw_nqd_sni_auto_tip");
		if (!addrInp || !sniInp || !window._pwNqdTlsActive) return;
		var curAddr = addrInp.value.trim();
		var origDom = window._pwNqdOrigDomain || "";
		if (!origDom) {
			sniInp.placeholder = curAddr || _kwlT("Follows server address when blank");
			return;
		}
		if (curAddr && curAddr !== origDom && (!sniInp.value.trim() || window._pwNqdAutoSniFilled)) {
			sniInp.value = origDom;
			window._pwNqdAutoSniFilled = true;
			if (tip) tip.style.display = "inline";
		} else if (curAddr === origDom && window._pwNqdAutoSniFilled) {
			sniInp.value = "";
			window._pwNqdAutoSniFilled = false;
			if (tip) tip.style.display = "none";
		}
	};

	function pwPopulateNqdHopCandidates(excludeNid, curHop) {
		var hopSel = document.getElementById("pw_nqd_hop_node");
		if (!hopSel) return;
		var opts = ['<option value="">-- ' + _kwlT("Please choose") + ' --</option>'];
		var referencedAsHopBy = null;
		if (excludeNid) {
			Object.keys(window._pwNodeByIdMap || {}).forEach(function(oid) {
				if (oid === excludeNid) return;
				var on = window._pwNodeByIdMap[oid];
				if (!on) return;
				var oref = (on.chain_proxy === "1") ? on.preproxy_node : ((on.chain_proxy === "2") ? on.to_node : "");
				if (oref === excludeNid) referencedAsHopBy = on.remarks || oid;
			});
		}
		Object.keys(window._pwNodeByIdMap || {}).forEach(function(cid) {
			if (excludeNid && cid === excludeNid) return;
			var cn = window._pwNodeByIdMap[cid];
			if (!cn) return;
			var cnProto = String(cn.protocol || "");
			var isUt = (cnProto === "_urltest");
			if (cnProto.indexOf("_") === 0 && !isUt) return;
			if (!isUt && String(cn.type || "") !== "sing-box" && cid !== curHop) return;
			var gLbl = isUt ? "[URLTest] " : ((cn.group && cn.group !== "") ? ("[" + cn.group + "] ") : "");
			var cnHop = (cn.chain_proxy === "1") ? cn.preproxy_node : ((cn.chain_proxy === "2") ? cn.to_node : "");
			var utSelfCycle = false;
			var utMemberChained = false;
			if (isUt) {
				var mArr = Array.isArray(cn.urltest_node) ? cn.urltest_node : (cn.urltest_node ? String(cn.urltest_node).split(/\s+/) : []);
				for (var mi = 0; mi < mArr.length; mi++) {
					if (excludeNid && mArr[mi] === excludeNid) { utSelfCycle = true; break; }
					var mn = window._pwNodeByIdMap[mArr[mi]];
					if (mn && (mn.chain_proxy === "1" || mn.chain_proxy === "2")) utMemberChained = true;
				}
			}
			var isBlocked = utSelfCycle || utMemberChained || (cnHop && cnHop !== "") || (referencedAsHopBy !== null);
			var suffixWarn = "";
			if (utSelfCycle) suffixWarn = " (⚠ " + _kwlT("Cycle: Includes This Node") + ")";
			else if (utMemberChained) suffixWarn = " (⚠ " + _kwlT("Member Already Chained") + ")";
			else if (excludeNid && cnHop === excludeNid) suffixWarn = " (⚠ " + _kwlT("Cycle") + ")";
			else if (cnHop) suffixWarn = " (⚠ " + _kwlT("Already Chained") + ")";
			else if (referencedAsHopBy) suffixWarn = " (⚠ " + _kwlT("Used as Hop") + ")";
			var selAttr = (cid === curHop) ? ' selected="selected"' : '';
			var disAttr = (isBlocked && cid !== curHop) ? ' disabled="disabled"' : '';
			var extraUtAttr = isUt ? (' data-is-ut="1" data-ut-cycle="' + ((isBlocked && cid !== curHop) ? "1" : "0") + '"') : '';
			var shieldPfx = isUt ? '⚡ ' : ((cnProto === 'warp' || cnProto === 'masque') ? '🛡 ' : '');
			opts.push('<option value="' + escape_html(cid) + '"' + selAttr + disAttr + extraUtAttr + '>' + escape_html(shieldPfx + gLbl + (cn.remarks || cid) + suffixWarn) + '</option>');
		});
		hopSel.innerHTML = opts.join("");
	}

	function pwApplyNqdProtoFields(proto, obj, isCreate) {
		var p = String(proto || "").toLowerCase();
		window._pwNqdActiveProto = p;
		var ssRow = document.getElementById("pw_nqd_ss_method_row");
		var ssSel = document.getElementById("pw_nqd_ss_method");
		if (ssRow) {
			if (p === "shadowsocks" || p === "ss") {
				ssRow.style.display = "";
				if (ssSel) ssSel.value = (obj && obj.method) || "2022-blake3-aes-128-gcm";
			} else {
				ssRow.style.display = "none";
			}
		}
		var httpTlsWrap = document.getElementById("pw_nqd_http_tls_wrap");
		var httpTlsChk = document.getElementById("pw_nqd_http_tls");
		if (httpTlsWrap) {
			if (p === "http") {
				httpTlsWrap.style.display = "inline-flex";
				if (httpTlsChk) httpTlsChk.checked = (String((obj && obj.tls) || "") === "1");
			} else {
				httpTlsWrap.style.display = "none";
				if (httpTlsChk) httpTlsChk.checked = false;
			}
		}

		window.pwToggleNqdSecretEye(true);
		var credSpec = pwGetNqdCredSpec(p);
		window._pwNqdCredSpec = credSpec;
		var credRow = document.getElementById("pw_nqd_cred_row");
		var userWrap = document.getElementById("pw_nqd_user_wrap");
		var secWrap = document.getElementById("pw_nqd_secret_wrap");
		if (credRow && credSpec) {
			credRow.style.display = "grid";
			if (credSpec.mode === "2") {
				if (userWrap) userWrap.style.display = "";
				if (secWrap) secWrap.style.gridColumn = "auto";
				document.getElementById("pw_nqd_user_lbl").textContent = credSpec.userLabel;
				document.getElementById("pw_nqd_user").value = (obj && obj[credSpec.userField]) || "";
			} else {
				if (userWrap) userWrap.style.display = "none";
				if (secWrap) secWrap.style.gridColumn = "span 2";
				document.getElementById("pw_nqd_user").value = "";
			}
			document.getElementById("pw_nqd_secret_lbl").textContent = credSpec.secretLabel;
			document.getElementById("pw_nqd_secret").value = (obj && obj[credSpec.secretField]) || "";
		} else if (credRow) {
			credRow.style.display = "none";
			document.getElementById("pw_nqd_user").value = "";
			document.getElementById("pw_nqd_secret").value = "";
		}

		var effObj = obj || {};
		if (isCreate) {
			effObj = {
				tls: (p === "trojan" || p === "anytls" || (p === "http" && httpTlsChk && httpTlsChk.checked)) ? "1" : "0",
				reality: "0"
			};
		} else if (p === "http" && httpTlsChk) {
			effObj = Object.assign({}, obj, { tls: httpTlsChk.checked ? "1" : "0" });
		}
		var tlsSpec = pwGetNqdTlsSpec(effObj, p);
		window._pwNqdTlsActive = tlsSpec.isTls;
		window._pwNqdRealityActive = tlsSpec.isReality;
		var origAddr = String((obj && obj.address) || "").trim();
		window._pwNqdOrigDomain = (!isCreate && tlsSpec.isTls && origAddr && !pwIsIpLiteral(origAddr)) ? origAddr : "";
		window._pwNqdAutoSniFilled = false;
		var sniTip = document.getElementById("pw_nqd_sni_auto_tip");
		if (sniTip) sniTip.style.display = "none";
		var tlsRow = document.getElementById("pw_nqd_tls_row");
		var insecWrap = document.getElementById("pw_nqd_insecure_wrap");
		var sniInp = document.getElementById("pw_nqd_sni");
		var insecChk = document.getElementById("pw_nqd_insecure");
		if (tlsRow && tlsSpec.isTls) {
			tlsRow.style.display = "flex";
			if (sniInp) {
				sniInp.value = (obj && obj.tls_serverName) || "";
				sniInp.placeholder = tlsSpec.isReality ? "www.microsoft.com" : (origAddr || _kwlT("Follows server address when blank"));
			}
			if (insecWrap) insecWrap.style.display = tlsSpec.isReality ? "none" : "inline-flex";
			if (insecChk) insecChk.checked = (!tlsSpec.isReality && String((obj && obj.tls_allowInsecure) || "") === "1");
		} else if (tlsRow) {
			tlsRow.style.display = "none";
			if (sniInp) sniInp.value = "";
			if (insecChk) insecChk.checked = false;
		}
		if (typeof window.pwSyncNqdReqStars === "function") window.pwSyncNqdReqStars();
	}

	window.pwSyncNqdReqStars = function() {
		var isCreate = !!window._pwNqdCreateMode;
		var isFullTier = isCreate && window._pwNqdCreateTier === "full";
		var p = String(window._pwNqdActiveProto || "").toLowerCase();
		var isSbExt = !!(__KWL_C_node_list_node_list_3.R && __KWL_C_node_list_node_list_3.R.is_sb_ext);
		var curObj = (!isCreate && window._pwCurrentNqdId && window._pwNodeByIdMap) ? window._pwNodeByIdMap[window._pwCurrentNqdId] : null;
		var isZeroEp = (p === "warp") || (p === "masque" && !isSbExt);
		var hasHy2Hop = !!(p === "hysteria2" && curObj && String(curObj.hysteria2_hop || "").trim() !== "");
		var reqTip = _kwlT("Required field");

		var rmkInp = document.getElementById("pw_nqd_remarks");
		if (rmkInp) rmkInp.placeholder = isCreate ? _kwlT("Leave blank to auto-name") : "";
		if (window.pwSetReqStar) {
			window.pwSetReqStar("pw_nqd_remarks", !isCreate, reqTip);
			window.pwSetReqStar("pw_nqd_address", !isFullTier && !isZeroEp, reqTip);
			window.pwSetReqStar("pw_nqd_port", !isFullTier && !isZeroEp && !hasHy2Hop, reqTip);
		}
		var addrInp = document.getElementById("pw_nqd_address");
		var portInp = document.getElementById("pw_nqd_port");
		if (addrInp) {
			addrInp.placeholder = (p === "masque" && isSbExt) ? "162.159.198.1" : (p === "warp" ? "engage.cloudflareclient.com" : "example.com / 1.2.3.4");
		}
		if (portInp) {
			portInp.placeholder = (p === "socks") ? "1080" : (p === "http" ? "8080" : (p === "warp" ? "2408" : "443"));
		}

		var uVal = (document.getElementById("pw_nqd_user")?.value || "").trim();
		var sVal = (document.getElementById("pw_nqd_secret")?.value || "").trim();
		var ssMethod = (document.getElementById("pw_nqd_ss_method")?.value || "2022-blake3-aes-128-gcm").toLowerCase();
		var userReq = !isFullTier && (p === "tuic" || p === "naive" || ((p === "socks" || p === "http") && sVal !== ""));
		var secReq = !isFullTier && (
			p === "vless" || p === "vmess" || p === "trojan" || p === "anytls" || p === "hysteria2" || p === "naive"
			|| ((p === "shadowsocks" || p === "ss") && ssMethod !== "none")
			|| ((p === "socks" || p === "http") && uVal !== "")
		);
		var uInp = document.getElementById("pw_nqd_user");
		var sInp = document.getElementById("pw_nqd_secret");
		if (uInp) {
			uInp.placeholder = (p === "tuic") ? "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx" : ((p === "socks" || p === "http") ? _kwlT("Optional") : "");
		}
		if (sInp) {
			if (p === "vless" || p === "vmess") sInp.placeholder = "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx";
			else if ((p === "shadowsocks" || p === "ss") && ssMethod.indexOf("2022-blake3-") === 0) sInp.placeholder = (ssMethod.indexOf("aes-128") !== -1) ? "Base64 (16B)" : "Base64 (32B)";
			else if (p === "socks" || p === "http" || p === "tuic") sInp.placeholder = _kwlT("Optional");
			else sInp.placeholder = "";
		}
		var cm = (document.getElementById("pw_nqd_chain_mode")?.value || "");
		if (window.pwSetReqStar) {
			window.pwSetReqStar("pw_nqd_user", userReq, reqTip);
			window.pwSetReqStar("pw_nqd_secret", secReq, reqTip);
			window.pwSetReqStar("pw_nqd_sni", !isFullTier && !!window._pwNqdRealityActive, reqTip);
			window.pwSetReqStar("pw_nqd_hop_node", !isFullTier && (cm === "1" || cm === "2"), reqTip);
			window.pwSetReqStar("pw_nqd_outbound_iface", !isFullTier && (cm === "3"), reqTip);
		}
	};

	function pwValidateNodeQuickDrawer(forTest) {
		var mask = document.getElementById("pw_node_quick_drawer_mask");
		if (window.pwClearScopeErrors) window.pwClearScopeErrors(mask);
		var isCreate = !!window._pwNqdCreateMode;
		if (isCreate && window._pwNqdCreateTier === "full") return true;

		var p = String(window._pwNqdActiveProto || "").toLowerCase();
		var isSbExt = !!(__KWL_C_node_list_node_list_3.R && __KWL_C_node_list_node_list_3.R.is_sb_ext);
		var curObj = (!isCreate && window._pwCurrentNqdId && window._pwNodeByIdMap) ? window._pwNodeByIdMap[window._pwCurrentNqdId] : null;
		var isZeroEp = (p === "warp") || (p === "masque" && !isSbExt);
		var hasHy2Hop = !!(p === "hysteria2" && curObj && String(curObj.hysteria2_hop || "").trim() !== "");
		var errs = [];
		var addErr = function(id, msg) {
			var el = document.getElementById(id);
			if (el) errs.push({ el: el, msg: msg });
		};

		var rmkInp = document.getElementById("pw_nqd_remarks");
		if (!forTest && !isCreate && rmkInp && !rmkInp.value.trim()) {
			addErr("pw_nqd_remarks", _kwlT("Remark cannot be empty."));
		}

		var addrInp = document.getElementById("pw_nqd_address");
		var portInp = document.getElementById("pw_nqd_port");
		var addr = window.pwNormNetStr ? window.pwNormNetStr(addrInp ? addrInp.value : "", "nospace").replace(/^\[|\]$/g, "") : (addrInp ? addrInp.value.trim() : "");
		var port = window.pwNormNetStr ? window.pwNormNetStr(portInp ? portInp.value : "", "port") : (portInp ? portInp.value.trim() : "");
		if (addrInp && addrInp.value !== addr) addrInp.value = addr;
		if (portInp && portInp.value !== port) portInp.value = port;

		if (!addr && !isZeroEp) {
			addErr("pw_nqd_address", _kwlT("Server address cannot be empty."));
		} else if (addr) {
			if (p === "masque" && isSbExt && window.pwIsIpLiteral && !window.pwIsIpLiteral(addr)) {
				addErr("pw_nqd_address", _kwlT("MASQUE server address must be an IPv4 or IPv6 literal."));
			} else if (window.pwIsValidHostOrIp && !window.pwIsValidHostOrIp(addr)) {
				addErr("pw_nqd_address", _kwlT("Not valid domain name or IP, please re-enter!"));
			}
		}

		if (!port && !isZeroEp && !hasHy2Hop) {
			addErr("pw_nqd_port", _kwlT("Port is required (1-65535)."));
		} else if (port) {
			var pn = Number(port);
			if (!/^\d+$/.test(port) || pn < 1 || pn > 65535) {
				addErr("pw_nqd_port", _kwlT("Invalid port number."));
			}
		}

		var uInp = document.getElementById("pw_nqd_user");
		var sInp = document.getElementById("pw_nqd_secret");
		var uVal = (uInp && uInp.value || "").trim();
		var sVal = (sInp && sInp.value || "").trim();
		if (p === "vless" || p === "vmess") {
			if (!sVal) addErr("pw_nqd_secret", _kwlT("UUID cannot be empty."));
		} else if (p === "tuic") {
			if (!uVal) addErr("pw_nqd_user", _kwlT("UUID cannot be empty."));
			else if (!/^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/.test(uVal)) {
				addErr("pw_nqd_user", _kwlT("Invalid UUID format (expected 36-char standard UUID)."));
			}
		} else if (p === "trojan" || p === "anytls" || p === "hysteria2") {
			if (!sVal) addErr("pw_nqd_secret", _kwlT("Password cannot be empty."));
		} else if (p === "shadowsocks" || p === "ss") {
			var ssM = (document.getElementById("pw_nqd_ss_method")?.value || "2022-blake3-aes-128-gcm");
			if (ssM !== "none") {
				if (!sVal) {
					addErr("pw_nqd_secret", _kwlT("Password cannot be empty."));
				} else if (window.pwCheckSs2022Key) {
					var chk = window.pwCheckSs2022Key(ssM, sVal);
					if (!chk.ok) {
						addErr("pw_nqd_secret", _kwlT(chk.needBytes === 16 ? "SS-2022 key must be valid Base64 of 16 bytes." : "SS-2022 key must be valid Base64 of 32 bytes."));
					}
				}
			}
		} else if (p === "naive") {
			if (!uVal) addErr("pw_nqd_user", _kwlT("Username cannot be empty."));
			if (!sVal) addErr("pw_nqd_secret", _kwlT("Password cannot be empty."));
		} else if (p === "socks" || p === "http") {
			if ((uVal !== "") !== (sVal !== "")) {
				addErr(uVal === "" ? "pw_nqd_user" : "pw_nqd_secret", _kwlT("Username and Password must both be filled or both left empty."));
			}
		}

		var sniInp = document.getElementById("pw_nqd_sni");
		if (sniInp && window._pwNqdTlsActive) {
			var sniNorm = window.pwNormNetStr ? window.pwNormNetStr(sniInp.value, "nospace").replace(/^\[|\]$/g, "") : sniInp.value.trim();
			if (sniInp.value !== sniNorm) sniInp.value = sniNorm;
			if (window._pwNqdRealityActive && !sniNorm) {
				addErr("pw_nqd_sni", _kwlT("TLS Server Name (SNI) is required when REALITY is enabled."));
			} else if (sniNorm && window.pwIsValidHostOrIp && !window.pwIsValidHostOrIp(sniNorm)) {
				addErr("pw_nqd_sni", _kwlT("Not valid domain name or IP, please re-enter!"));
			}
		}

		var chainWrap = document.getElementById("pw_nqd_chain_wrap");
		if (chainWrap && chainWrap.style.display !== "none") {
			var cm = document.getElementById("pw_nqd_chain_mode")?.value || "";
			if (cm === "1" || cm === "2") {
				var hopVal = (document.getElementById("pw_nqd_hop_node")?.value || "").trim();
				if (!hopVal || (!isCreate && hopVal === window._pwCurrentNqdId)) {
					addErr("pw_nqd_hop_node", _kwlT(cm === "1" ? "Select a valid Preproxy Node (cannot point to itself)." : "Select a valid Landing Node (cannot point to itself)."));
				}
			} else if (cm === "3") {
				var ifVal = (document.getElementById("pw_nqd_outbound_iface")?.value || "").trim();
				if (!ifVal || !/^[A-Za-z0-9._:-]+$/.test(ifVal)) {
					addErr("pw_nqd_outbound_iface", _kwlT("Select or enter a valid outbound interface name."));
				}
			}
		}

		if (errs.length > 0) {
			for (var i = 1; i < errs.length; i++) {
				if (window.pwMarkFieldError) window.pwMarkFieldError(errs[i].el, errs[i].msg);
			}
			if (window.pwFocusFieldError) window.pwFocusFieldError(errs[0].el, errs[0].msg, { toast: true });
			return false;
		}
		return true;
	}

	window.pwOnNqdHttpTlsToggle = function() {
		var isCreate = !!window._pwNqdCreateMode;
		var obj = (!isCreate && window._pwCurrentNqdId && window._pwNodeByIdMap) ? window._pwNodeByIdMap[window._pwCurrentNqdId] : null;
		var chk = document.getElementById("pw_nqd_http_tls");
		var tlsRow = document.getElementById("pw_nqd_tls_row");
		var insecWrap = document.getElementById("pw_nqd_insecure_wrap");
		window._pwNqdTlsActive = !!(chk && chk.checked);
		window._pwNqdRealityActive = false;
		if (tlsRow) tlsRow.style.display = window._pwNqdTlsActive ? "flex" : "none";
		if (insecWrap) insecWrap.style.display = "inline-flex";
		if (!window._pwNqdTlsActive && obj === null) {
			var sniInp = document.getElementById("pw_nqd_sni");
			var insecChk = document.getElementById("pw_nqd_insecure");
			if (sniInp) sniInp.value = "";
			if (insecChk) insecChk.checked = false;
		}
	};

	window.pwSyncNqdCreateProto = function() {
		if (!window._pwNqdCreateMode) return;
		var sel = document.getElementById("pw_nqd_create_proto");
		if (!sel) return;
		var proto = sel.value || "socks";
		var selOpt = sel.options && sel.options[sel.selectedIndex];
		var tier = (selOpt && selOpt.getAttribute && selOpt.getAttribute("data-tier")) || ({"vless":1,"vmess":1,"tuic":1,"wireguard":1,"_urltest":1,"_iface":1,"custom_json":1}[proto] ? "full" : "quick");
		window._pwNqdCreateTier = tier;

		var epRow = document.getElementById("pw_nqd_endpoint_row");
		var chainWrap = document.getElementById("pw_nqd_chain_wrap");
		var fullTip = document.getElementById("pw_nqd_full_proto_tip");
		var createTools = document.getElementById("pw_nqd_create_tools");
		var saveBtn = document.getElementById("pw_nqd_save_btn");
		var addrInp = document.getElementById("pw_nqd_address");
		var portInp = document.getElementById("pw_nqd_port");
		var rmkInp = document.getElementById("pw_nqd_remarks");

		// Clean up previous zero-config defaults when switching away from warp/masque
		if (window._pwNqdAutoEndpointProto && window._pwNqdAutoEndpointProto !== proto) {
			if (addrInp && (addrInp.value === "engage.cloudflareclient.com" || addrInp.value === "162.159.198.1")) addrInp.value = "";
			if (portInp && (portInp.value === "2408" || portInp.value === "443")) portInp.value = "";
			if (rmkInp && (rmkInp.value === "Cloudflare WARP" || rmkInp.value === "Cloudflare MASQUE")) rmkInp.value = "";
			window._pwNqdAutoEndpointProto = "";
		}

		if (tier === "full") {
			if (epRow) epRow.style.display = "none";
			var ssR = document.getElementById("pw_nqd_ss_method_row"); if (ssR) ssR.style.display = "none";
			var htW = document.getElementById("pw_nqd_http_tls_wrap"); if (htW) htW.style.display = "none";
			var crR = document.getElementById("pw_nqd_cred_row"); if (crR) crR.style.display = "none";
			var tlR = document.getElementById("pw_nqd_tls_row"); if (tlR) tlR.style.display = "none";
			if (chainWrap) chainWrap.style.display = "none";
			if (fullTip) fullTip.style.display = "block";
			if (createTools) createTools.style.display = "none";
			if (saveBtn) saveBtn.textContent = _kwlT("Next: Full Protocol Settings →");
			window._pwNqdCredSpec = null;
			window._pwNqdTlsActive = false;
			if (typeof window.pwSyncNqdReqStars === "function") window.pwSyncNqdReqStars();
		} else {
			if (epRow) epRow.style.display = "grid";
			if (fullTip) fullTip.style.display = "none";
			if (chainWrap) chainWrap.style.display = "flex";
			if (createTools) createTools.style.display = "inline-flex";
			if (saveBtn) saveBtn.textContent = _kwlT("Create Node");
			if (proto === "warp") {
				if (addrInp && !addrInp.value.trim()) { addrInp.value = "engage.cloudflareclient.com"; window._pwNqdAutoEndpointProto = "warp"; }
				if (portInp && !portInp.value.trim()) portInp.value = "2408";
				if (rmkInp && !rmkInp.value.trim()) rmkInp.value = "Cloudflare WARP";
			} else if (proto === "masque") {
				if (addrInp && !addrInp.value.trim()) { addrInp.value = "162.159.198.1"; window._pwNqdAutoEndpointProto = "masque"; }
				if (portInp && !portInp.value.trim()) portInp.value = "443";
				if (rmkInp && !rmkInp.value.trim()) rmkInp.value = "Cloudflare MASQUE";
			}
			pwApplyNqdProtoFields(proto, null, true);
			window.pwRenderNqdChainTrack();
		}
	};

	window.pwOpenNodeCreateDrawer = function(defaultGroup) {
		if (typeof window.pwSyncNativeTheme === "function") window.pwSyncNativeTheme();
		window._pwNqdCreateMode = true;
		window._pwCurrentNqdId = "";
		window._pwNqdAutoEndpointProto = "";
		document.getElementById("pw_nqd_id").value = "";
		document.getElementById("pw_nqd_title").textContent = _kwlT("Add Node");
		document.getElementById("pw_nqd_proto_pill").style.display = "none";
		document.getElementById("pw_nqd_create_proto_row").style.display = "";
		var lockBar = document.getElementById("pw_nqd_lock_bar");
		if (lockBar) lockBar.style.display = "none";

		document.getElementById("pw_nqd_remarks").value = "";
		document.getElementById("pw_nqd_group").value = (defaultGroup && defaultGroup !== "default") ? defaultGroup : "default";
		document.getElementById("pw_nqd_address").value = "";
		document.getElementById("pw_nqd_port").value = "";
		document.getElementById("pw_nqd_test_res").style.display = "none";

		var dl = document.getElementById("pw_nqd_group_datalist");
		if (dl && window._pwNodeGroupsMap) {
			dl.innerHTML = Object.keys(window._pwNodeGroupsMap).map(function(g) {
				return '<option value="' + escape_html(g) + '"></option>';
			}).join("");
		}

		pwPopulateNqdHopCandidates("", "");
		var ifInp = document.getElementById("pw_nqd_outbound_iface");
		if (ifInp) ifInp.value = "";
		var cmSel = document.getElementById("pw_nqd_chain_mode");
		if (cmSel) cmSel.value = "";
		window.pwSyncNqdChainMode();

		var editTools = document.getElementById("pw_nqd_edit_tools");
		if (editTools) editTools.style.display = "none";

		var cSel = document.getElementById("pw_nqd_create_proto");
		if (cSel && !cSel.value) cSel.value = "socks";
		if (window.pwClearScopeErrors) window.pwClearScopeErrors("pw_node_quick_drawer_mask");
		window.pwSyncNqdCreateProto();

		document.getElementById("pw_node_quick_drawer_mask").classList.add("is-open");
		setTimeout(function() { document.getElementById("pw_nqd_address").focus(); }, 40);
	};

	window.pwSubmitNqdCreateToFull = function(btn) {
		var sel = document.getElementById("pw_nqd_create_proto");
		var proto = (sel && sel.value) || "vless";
		var rand8 = (Math.random().toString(36).slice(2, 10) + Math.random().toString(36).slice(2, 6)).slice(0, 8);
		var draftId = "new_" + rand8;
		var qp = new URLSearchParams();
		qp.set("protocol", proto);
		var rmk = (document.getElementById("pw_nqd_remarks")?.value || "").trim();
		var grp = (document.getElementById("pw_nqd_group")?.value || "").trim();
		if (rmk) qp.set("remarks", rmk);
		if (grp && grp.toLowerCase() !== "default") qp.set("group", grp);
		if (window._pwNqdCreateTier === "quick") {
			var addr = (document.getElementById("pw_nqd_address")?.value || "").trim();
			var port = (document.getElementById("pw_nqd_port")?.value || "").trim();
			if (addr) qp.set("address", addr);
			if (port) qp.set("port", port);
			var extra = {};
			pwAppendNqdExtraFields(extra, false);
			["method", "tls", "tls_serverName", "tls_allowInsecure"].forEach(function(k) {
				if (extra[k]) qp.set(k, String(extra[k]));
			});
			var secretFields = {};
			["username", "password", "uuid", "hysteria2_auth_password"].forEach(function(sk) {
				if (extra[sk]) secretFields[sk] = String(extra[sk]);
			});
			if (Object.keys(secretFields).length > 0 && window.sessionStorage) {
				try {
					sessionStorage.setItem("kwl_seed_" + draftId, JSON.stringify({ ts: Date.now(), fields: secretFields }));
				} catch (e) {}
			}
		}
		window.pwSaveNodeListReturnState && window.pwSaveNodeListReturnState(draftId);
		window.location.href = '' + __KWL_C_node_list_node_list_3.V.url_node_config + '/' + encodeURIComponent(draftId) + '?' + qp.toString().replace(/\+/g, '%20');
	};

	function pwAppendNqdExtraFields(target, isFormData) {
		var spec = window._pwNqdCredSpec;
		var p = String(window._pwNqdActiveProto || "");
		var put = function(k, v) {
			if (isFormData) target.append(k, v);
			else target[k] = v;
		};
		if (window._pwNqdCreateMode && p) {
			put("type", "sing-box");
			put("protocol", p);
			if (p === "trojan" || p === "anytls") put("tls", "1");
			else if (p === "masque") put("masque_network", "h3");
		}
		if (p === "shadowsocks" || p === "ss") {
			put("method", (document.getElementById("pw_nqd_ss_method")?.value || "2022-blake3-aes-128-gcm"));
		}
		if (p === "http") {
			put("tls", document.getElementById("pw_nqd_http_tls")?.checked ? "1" : "0");
		}
		if (spec) {
			if (spec.mode === "2" && spec.userField) {
				put(spec.userField, (document.getElementById("pw_nqd_user")?.value || "").trim());
			}
			if (spec.secretField) {
				put(spec.secretField, (document.getElementById("pw_nqd_secret")?.value || "").trim());
			}
		}
		if (window._pwNqdTlsActive) {
			var sniVal = (document.getElementById("pw_nqd_sni")?.value || "").trim();
			put("tls_serverName", sniVal);
			if (!window._pwNqdRealityActive) {
				put("tls_allowInsecure", document.getElementById("pw_nqd_insecure")?.checked ? "1" : "0");
			}
			// For live pre-save self-test draft: preserve original domain in WS/HTTPUpgrade/XHTTP Host if blank!
			if (!isFormData && window._pwNqdOrigDomain && sniVal === window._pwNqdOrigDomain) {
				var curObj = window._pwNodeByIdMap && window._pwNodeByIdMap[window._pwCurrentNqdId];
				var curAddr = (document.getElementById("pw_nqd_address")?.value || "").trim();
				if (curObj && curAddr && curAddr !== window._pwNqdOrigDomain) {
					var tr = String(curObj.transport || "");
					if (tr === "ws" && !curObj.ws_host) put("ws_host", window._pwNqdOrigDomain);
					else if (tr === "httpupgrade" && !curObj.httpupgrade_host) put("httpupgrade_host", window._pwNqdOrigDomain);
					else if (tr === "xhttp" && !curObj.xhttp_host) put("xhttp_host", window._pwNqdOrigDomain);
				}
			}
		}
	}

	window.pwOpenNodeQuickDrawer = function(nid) {
		var obj = window._pwNodeByIdMap && window._pwNodeByIdMap[nid];
		if (!obj) {
			window.pwSaveNodeListReturnState(nid);
			window.location.href = '' + __KWL_C_node_list_node_list_3.V.url_node_config + '/' + encodeURIComponent(nid);
			return;
		}
		var proto = String(obj.protocol || "");
		if (proto.indexOf("_") === 0) {
			// Virtual composite nodes (_shunt / _urltest / _iface) open full config directly with state memory
			window.pwSaveNodeListReturnState(nid);
			window.location.href = '' + __KWL_C_node_list_node_list_3.V.url_node_config + '/' + encodeURIComponent(nid);
			return;
		}
		if (typeof window.pwSyncNativeTheme === "function") window.pwSyncNativeTheme();
		window._pwNqdCreateMode = false;
		window._pwCurrentNqdId = nid;
		document.getElementById("pw_nqd_id").value = nid;
		document.getElementById("pw_nqd_create_proto_row").style.display = "none";
		document.getElementById("pw_nqd_full_proto_tip").style.display = "none";
		document.getElementById("pw_nqd_endpoint_row").style.display = "grid";
		var editTools = document.getElementById("pw_nqd_edit_tools");
		if (editTools) editTools.style.display = "inline-flex";
		var createTools = document.getElementById("pw_nqd_create_tools");
		if (createTools) createTools.style.display = "none";
		var saveBtn = document.getElementById("pw_nqd_save_btn");
		if (saveBtn) saveBtn.textContent = _kwlT("Save");
		if (typeof window.pwSaveNodeListReturnState === "function") {
			try { window.pwSaveNodeListReturnState(nid); } catch (e) {}
		}
		var fullLink = document.getElementById("pw_nqd_full_link");
		if (fullLink) fullLink.href = '' + __KWL_C_node_list_node_list_3.V.url_node_config + '/' + encodeURIComponent(nid);
		document.getElementById("pw_nqd_title").textContent = "" + _kwlT("Quick Edit Node") + " · " + (obj.remarks || nid);
		var pillEl = document.getElementById("pw_nqd_proto_pill");
		pillEl.style.display = "flex";
		pillEl.innerHTML = '<span class="pw-pill pw-pill-blue">' + escape_html((obj.type || "") + " · " + proto.toUpperCase()) + '</span>';
		var lockBar = document.getElementById("pw_nqd_lock_bar");
		var lockMeta = (window._pwNodeOverviewMeta && window._pwNodeOverviewMeta.locked && window._pwNodeOverviewMeta.locked[nid]) || obj.user_edited || "";
		if (lockBar) {
			if (String(obj.add_mode || "") === "2" && lockMeta) {
				document.getElementById("pw_nqd_lock_fields").textContent = "" + _kwlT("Protected across updates") + " (" + lockMeta + ")";
				lockBar.style.display = "flex";
			} else {
				lockBar.style.display = "none";
			}
		}
		document.getElementById("pw_nqd_remarks").value = obj.remarks || "";
		document.getElementById("pw_nqd_group").value = (obj.group && obj.group !== "default") ? obj.group : "default";
		document.getElementById("pw_nqd_address").value = obj.address || "";
		document.getElementById("pw_nqd_port").value = obj.port || "";
		document.getElementById("pw_nqd_test_res").style.display = "none";

		pwApplyNqdProtoFields(proto, obj, false);

		// Populate group datalist
		var dl = document.getElementById("pw_nqd_group_datalist");
		if (dl && window._pwNodeGroupsMap) {
			dl.innerHTML = Object.keys(window._pwNodeGroupsMap).map(function(g) {
				return '<option value="' + escape_html(g) + '"></option>';
			}).join("");
		}

		// Populate chain proxy hop candidate selector (Sing-Box normal nodes excluding self & chained loops)
		var coreType = String(obj.type || "");
		var chainWrap = document.getElementById("pw_nqd_chain_wrap");
		if (coreType === "sing-box") {
			chainWrap.style.display = "flex";
			var curHop = (obj.chain_proxy === "1") ? (obj.preproxy_node || "") : ((obj.chain_proxy === "2") ? (obj.to_node || "") : "");
			pwPopulateNqdHopCandidates(nid, curHop);
			var ifInp = document.getElementById("pw_nqd_outbound_iface");
			if (ifInp) ifInp.value = obj.outbound_iface || "";
			var cmSel = document.getElementById("pw_nqd_chain_mode");
			cmSel.value = (obj.chain_proxy === "1" || obj.chain_proxy === "2" || obj.chain_proxy === "3" || obj.chain_proxy === "warp") ? obj.chain_proxy : "";
			window.pwSyncNqdChainMode();
		} else {
			chainWrap.style.display = "none";
		}
		if (window.pwClearScopeErrors) window.pwClearScopeErrors("pw_node_quick_drawer_mask");
		if (typeof window.pwSyncNqdReqStars === "function") window.pwSyncNqdReqStars();

		document.getElementById("pw_node_quick_drawer_mask").classList.add("is-open");
		setTimeout(function() { document.getElementById("pw_nqd_remarks").focus(); }, 40);
	};

	window.pwCloseNodeQuickDrawer = function() {
		var m = document.getElementById("pw_node_quick_drawer_mask");
		if (m) m.classList.remove("is-open");
	};

	window.pwGoFullNodeConfig = function() {
		var inp = document.getElementById("pw_nqd_id");
		var nid = window._pwCurrentNqdId || (inp && inp.value) || "";
		if (!nid) return;
		if (typeof window.pwSaveNodeListReturnState === "function") {
			try { window.pwSaveNodeListReturnState(nid); } catch (e) {}
		}
		var fullLink = document.getElementById("pw_nqd_full_link");
		var targetUrl = '' + __KWL_C_node_list_node_list_3.V.url_node_config + '/' + encodeURIComponent(nid);
		if (fullLink && fullLink.getAttribute("href") !== targetUrl) {
			fullLink.setAttribute("href", targetUrl);
		}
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

	window.pwRunDrawerChainTest = function(btn) {
		var nid = document.getElementById("pw_nqd_id").value;
		var box = document.getElementById("pw_nqd_test_res");
		if ((!nid && !window._pwNqdCreateMode) || !box) return;
		if (!pwValidateNodeQuickDrawer(true)) return;
		if (btn) btn.disabled = true;
		box.style.display = "block";
		box.innerHTML = '<span style="opacity:0.8;">⏳ ' + _kwlT("Spinning up isolated test instance to verify Alone vs. Chain dual-hop matrix & exit IP...") + '</span>';
		var cm = document.getElementById("pw_nqd_chain_mode").value;
		var hop = document.getElementById("pw_nqd_hop_node").value;
		var outIf = (document.getElementById("pw_nqd_outbound_iface")?.value || "").trim();
		var draft = {
			remarks: document.getElementById("pw_nqd_remarks").value.trim(),
			address: document.getElementById("pw_nqd_address").value.trim(),
			port: document.getElementById("pw_nqd_port").value.trim(),
			chain_proxy: cm,
			preproxy_node: (cm === "1") ? hop : "",
			to_node: (cm === "2") ? hop : "",
			outbound_iface: (cm === "3") ? outIf : ""
		};
		pwAppendNqdExtraFields(draft, false);
		var fd = new FormData();
		fd.append("id", nid);
		fd.append("draft", JSON.stringify(draft));
		fetch('' + __KWL_C_node_list_node_list_3.V.url_test_chain_proxy + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				box.innerHTML = pwRenderChainMatrixBlock(res, escape_html, '' + __KWL_C_node_list_node_list_3.V.url_switch_group_to_fallback + '');
			})
			.catch(function() { box.innerHTML = '<span class="pw-text-danger">' + _kwlT("Network Error") + '</span>'; })
			.finally(function() { if (btn) btn.disabled = false; });
	};

	window.pwResetNodeOverridesDrawer = function(btn) {
		var nid = document.getElementById("pw_nqd_id").value;
		if (!nid) return;
		if (btn) btn.disabled = true;
		var fd = new FormData();
		fd.append("id", nid);
		fetch('' + __KWL_C_node_list_node_list_3.V.url_reset_node_overrides + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (!res || !res.ok) throw new Error((res && res.message) || "" + _kwlT("Error") + "");
				if (window._pwNodeOverviewMeta && window._pwNodeOverviewMeta.locked) {
					delete window._pwNodeOverviewMeta.locked[nid];
				}
				window.pwCloseNodeQuickDrawer();
				if (window.pwToast) window.pwToast("" + _kwlT("Restored subscription default parameters.") + "", "ok");
				window.pwRefreshNodeListInPlace();
				if (window.pwLoadNodeOverview) window.pwLoadNodeOverview(true);
			})
			.catch(function(e) {
				if (window.pwToast) window.pwToast(e.message || "" + _kwlT("Error") + "", "err");
			})
			.finally(function() { if (btn) btn.disabled = false; });
	};

	window.pwSaveNodeQuickDrawer = function(btn) {
		var isCreate = !!window._pwNqdCreateMode;
		if (isCreate && window._pwNqdCreateTier === "full") {
			window.pwSubmitNqdCreateToFull(btn);
			return;
		}
		var nid = document.getElementById("pw_nqd_id").value;
		if (!isCreate && !nid) return;
		if (!pwValidateNodeQuickDrawer(false)) return;
		var cm = document.getElementById("pw_nqd_chain_mode").value;
		var hop = document.getElementById("pw_nqd_hop_node").value;
		var fd = new FormData();
		if (isCreate) fd.append("create", "1");
		else fd.append("id", nid);
		fd.append("remarks", document.getElementById("pw_nqd_remarks").value.trim());
		fd.append("group", document.getElementById("pw_nqd_group").value.trim());
		fd.append("address", document.getElementById("pw_nqd_address").value.trim());
		fd.append("port", document.getElementById("pw_nqd_port").value.trim());
		fd.append("chain_proxy", cm);
		if (cm === "1") fd.append("preproxy_node", hop);
		if (cm === "2") fd.append("to_node", hop);
		if (cm === "3") fd.append("outbound_iface", (document.getElementById("pw_nqd_outbound_iface")?.value || "").trim());
		pwAppendNqdExtraFields(fd, true);
		if (btn) btn.disabled = true;
		fetch('' + __KWL_C_node_list_node_list_3.V.url_save_node_quick + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (!res || !res.ok) {
					var msg = (res && res.message) || "" + _kwlT("Error") + "";
					if (window.pwToast) window.pwToast(msg, "err"); else alert(msg);
					return;
				}
				if (res.user_edited && window._pwNodeOverviewMeta && window._pwNodeOverviewMeta.locked) {
					window._pwNodeOverviewMeta.locked[nid] = res.user_edited;
				}
				if (typeof res.uci_changes_count === "number" && window.L && L.ui && L.ui.changes && L.ui.changes.setIndicator) {
					try { L.ui.changes.setIndicator(res.uci_changes_count); } catch (e) {}
				}
				window.pwCloseNodeQuickDrawer();
				if (res.reloading && typeof window.pwMarkServiceReloading === "function") {
					window.pwMarkServiceReloading(6);
				}
				if (window.pwToast) {
					var tMsg = res.created ? ("" + _kwlT("Node created.") + "") : (res.reloading ? "" + _kwlT("Node updated & reloading active core smoothly…") + "" : "" + _kwlT("Node updated.") + "");
					window.pwToast(tMsg, "ok");
				}
				if (typeof window.pwBumpStateRev === "function") window.pwBumpStateRev();
				window.pwSaveNodeListReturnState(res.id || nid);
				window.pwRefreshNodeListInPlace(res.group);
				if (res.created && typeof window.pwLoadNodeOverview === "function") window.pwLoadNodeOverview(true);
			})
			.catch(function() { if (window.pwToast) window.pwToast("" + _kwlT("Network Error") + "", "err"); })
			.finally(function() { if (btn) btn.disabled = false; });
	};

	window.pwRunCompoundNodeCheck = urltest_visible_nodes;

	document.addEventListener("DOMContentLoaded", function() {
		try {
			var sp = new URLSearchParams(window.location.search || "");
			if (sp.get("open_import") === "1") {
				setTimeout(function() {
					if (window.pwOpenOmniboxImport) window.pwOpenOmniboxImport();
				}, 180);
			}
		} catch (e) {}
	});

	document.addEventListener("keydown", function(ev) {
		if (ev.key === "Escape") {
			window.pwCloseNodeQuickDrawer();
		}
	});
