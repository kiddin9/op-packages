/* KWall Static View Bundle: node_list_tab_header_2 (browser-cached, named context) */
var __KWL_C_node_list_tab_header_2 = (window.kwlPopCtx ? window.kwlPopCtx('node_list_tab_header_2') : ((window.__KWL_Q && window.__KWL_Q.node_list_tab_header_2 && window.__KWL_Q.node_list_tab_header_2.shift()) || { V: {}, R: {} }));
var _kwlT = window._kwlT || function(k) { return (window._KWL_I18N && window._KWL_I18N[k] != null) ? window._KWL_I18N[k] : k; };
window.pwSyncSubSchedFields = function() {
		var wm = document.getElementById("pw_sd_sub_week").value;
		var isTimed = (wm === "7" || wm === "1");
		document.getElementById("pw_sd_sub_time_wrap").style.display = isTimed ? "" : "none";
		document.getElementById("pw_sd_sub_iv_wrap").style.display = (wm === "8") ? "" : "none";
		var sid = (document.getElementById("pw_sd_sub_id") || {}).value || "__new__";
		var isNew = (!sid || sid === "__new__");
		var reqTip = _kwlT("Required field");
		if (window.pwSetReqStar) {
			window.pwSetReqStar("pw_sd_sub_remark", !isNew, reqTip);
			window.pwSetReqStar("pw_sd_sub_url", true, reqTip);
			window.pwSetReqStar("pw_sd_sub_time", isTimed, reqTip);
		}
	};

	function pwValidateSubDrawer(onlyUrl) {
		var mask = document.getElementById("pw_sub_drawer_mask");
		if (window.pwClearScopeErrors) window.pwClearScopeErrors(mask);
		var sid = (document.getElementById("pw_sd_sub_id") || {}).value || "__new__";
		var isNew = (!sid || sid === "__new__");
		var errs = [];
		var addErr = function(id, msg) {
			var el = document.getElementById(id);
			if (el) errs.push({ el: el, msg: msg });
		};

		var uEl = document.getElementById("pw_sd_sub_url");
		var rawUrl = (uEl && uEl.value || "").trim().replace(/\s+/g, "");
		if (uEl && uEl.value.trim() !== rawUrl && rawUrl) uEl.value = rawUrl;
		if (!rawUrl) {
			addErr("pw_sd_sub_url", _kwlT("Subscribe URL cannot be empty."));
		} else if (!/^(https?|clash|sing-box):\/\/\S+$/i.test(rawUrl)) {
			addErr("pw_sd_sub_url", _kwlT("Subscribe URL must start with http:// or https://."));
		}

		if (!onlyUrl) {
			var rEl = document.getElementById("pw_sd_sub_remark");
			var rmk = (rEl && rEl.value || "").trim();
			if (!isNew && !rmk) {
				addErr("pw_sd_sub_remark", _kwlT("Remark cannot be empty."));
			} else if (rmk) {
				var rLow = rmk.toLowerCase();
				var dup = (rLow === "default");
				if (!dup && Array.isArray(window._pwOvSubsCache)) {
					for (var i = 0; i < window._pwOvSubsCache.length; i++) {
						var it = window._pwOvSubsCache[i];
						if (it && it.id !== sid && String(it.remark || "").toLowerCase() === rLow) {
							dup = true;
							break;
						}
					}
				}
				if (dup) addErr("pw_sd_sub_remark", _kwlT("This remark already exists, please change a new remark."));
			}

			var hpEl = document.getElementById("pw_sd_sub_homepage");
			var hpVal = (hpEl && hpEl.value || "").trim();
			if (hpVal && !/^https?:\/\/\S+$/i.test(hpVal)) {
				addErr("pw_sd_sub_homepage", _kwlT("Must be a valid HTTP(S) URL."));
			}

			var wm = (document.getElementById("pw_sd_sub_week") || {}).value || "";
			if (wm === "7" || wm === "1") {
				var tmEl = document.getElementById("pw_sd_sub_time");
				var tmRaw = window.pwNormNetStr ? window.pwNormNetStr(tmEl ? tmEl.value : "", "nospace") : (tmEl ? tmEl.value.trim() : "");
				var tmM = tmRaw.match(/^(\d{1,2}):(\d{2})$/);
				if (!tmM || parseInt(tmM[1], 10) > 23 || parseInt(tmM[2], 10) > 59) {
					addErr("pw_sd_sub_time", _kwlT("Invalid Update Time (expected HH:MM, e.g. 04:30)."));
				} else if (tmEl) {
					tmEl.value = (tmM[1].length === 1 ? ("0" + tmM[1]) : tmM[1]) + ":" + tmM[2];
				}
			}

			var cfEl = document.getElementById("pw_sd_sub_cfilter");
			var cfRaw = window.pwNormNetStr ? window.pwNormNetStr(cfEl ? cfEl.value : "", "nospace").toUpperCase() : (cfEl ? cfEl.value.trim().toUpperCase() : "");
			if (cfRaw) {
				var cfParts = cfRaw.split(/[,;|]+/).filter(Boolean);
				var badCf = false;
				var normParts = [];
				for (var ci = 0; ci < cfParts.length; ci++) {
					var tok = cfParts[ci];
					var pfx = (tok.charAt(0) === "!" || tok.charAt(0) === "-") ? "!" : "";
					var cc = pfx ? tok.slice(1) : tok;
					if (!/^[A-Z]{2}$/.test(cc)) { badCf = true; break; }
					normParts.push(pfx + cc);
				}
				if (badCf) {
					addErr("pw_sd_sub_cfilter", _kwlT("Region filter must use 2-letter ISO codes separated by commas (e.g. HK,JP,!RU)."));
				} else if (cfEl) {
					cfEl.value = normParts.join(",");
				}
			}
		}

		if (errs.length > 0) {
			for (var ei = 1; ei < errs.length; ei++) {
				if (window.pwMarkFieldError) window.pwMarkFieldError(errs[ei].el, errs[ei].msg);
			}
			if (window.pwFocusFieldError) window.pwFocusFieldError(errs[0].el, errs[0].msg, { toast: true });
			return false;
		}
		return true;
	}

	window.pwOpenSubDrawer = function(sid) {
		if (typeof window.pwSyncNativeTheme === "function") window.pwSyncNativeTheme();
		var isNew = (!sid || sid === "__new__");
		var sub = null;
		if (!isNew && Array.isArray(window._pwOvSubsCache)) {
			for (var i = 0; i < window._pwOvSubsCache.length; i++) {
				if (window._pwOvSubsCache[i].id === sid) { sub = window._pwOvSubsCache[i]; break; }
			}
		}
		document.getElementById("pw_sd_sub_id").value = isNew ? "__new__" : sid;
		document.getElementById("pw_sd_sub_title").textContent = isNew ? "" + _kwlT("Add Subscription") + "" : ("" + _kwlT("Edit Subscription") + " · " + ((sub && sub.remark) || sid));
		document.getElementById("pw_sd_sub_remark").value = sub ? (sub.remark || "") : "";
		document.getElementById("pw_sd_sub_url").value = sub ? (sub.url || "") : "";
		var amSel = document.getElementById("pw_sd_sub_access_mode");
		if (amSel) amSel.value = (sub && (sub.access_mode === "direct" || sub.access_mode === "proxy")) ? sub.access_mode : "";
		var pBox = document.getElementById("pw_sd_sub_preview_box");
		if (pBox) { pBox.style.display = "none"; pBox.innerHTML = ""; }
		document.getElementById("pw_sd_sub_homepage").value = sub ? (sub.homepage_url || sub.web_page_url || "") : "";
		document.getElementById("pw_sd_sub_week").value = sub ? (sub.update_week_mode || "") : "7";
		document.getElementById("pw_sd_sub_time").value = sub ? (sub.update_time_mode || "04:30") : "04:30";
		document.getElementById("pw_sd_sub_iv").value = sub ? (sub.update_interval_mode || "12") : "12";
		document.getElementById("pw_sd_sub_dns").value = (sub && sub.sub_auto_dns === "0") ? "0" : "1";
		document.getElementById("pw_sd_sub_workflow").value = (sub && sub.post_update_workflow) ? sub.post_update_workflow : "global";
		document.getElementById("pw_sd_sub_cfilter").value = (sub && sub.country_filter) ? sub.country_filter : "";
		var subChainEl = document.getElementById("pw_sd_sub_chain");
		if (subChainEl) {
			var existOther = subChainEl.querySelector('option[data-dyn="1"]');
			if (existOther) existOther.remove();
			if (sub && (sub.chain_proxy === "1" || sub.chain_proxy === "2" || sub.chain_proxy === "3")) {
				var optDyn = document.createElement("option");
				optDyn.value = sub.chain_proxy;
				optDyn.setAttribute("data-dyn", "1");
				optDyn.textContent = sub.chain_proxy === "1" ? "🔗 " + _kwlT("Group Preproxy") + " (" + _kwlT("Configured in Advanced") + ")" : "🛡 " + _kwlT("Group Landing") + " (" + _kwlT("Configured in Advanced") + ")";
				subChainEl.appendChild(optDyn);
				subChainEl.value = sub.chain_proxy;
			} else {
				subChainEl.value = (sub && sub.chain_proxy === "warp") ? "warp" : "";
			}
		}
		document.getElementById("pw_sd_sub_discard").value = (sub && Array.isArray(sub.filter_discard_list)) ? sub.filter_discard_list.join("\n") : "";
		document.getElementById("pw_sd_sub_keep").value = (sub && Array.isArray(sub.filter_keep_list)) ? sub.filter_keep_list.join("\n") : "";
		var fullLink = document.getElementById("pw_sd_sub_full_link");
		if (fullLink) {
			fullLink.style.display = isNew ? "none" : "";
			fullLink.href = '' + __KWL_C_node_list_tab_header_2.V.url_node_subscribe_config + '/' + encodeURIComponent(sid || "");
		}
		if (window.pwClearScopeErrors) window.pwClearScopeErrors("pw_sub_drawer_mask");
		var rEl = document.getElementById("pw_sd_sub_remark");
		if (rEl) rEl.placeholder = isNew ? _kwlT("e.g. Main Airport (leave blank to auto-extract)") : "";
		window.pwSyncSubSchedFields();
		document.getElementById("pw_sub_drawer_mask").classList.add("is-open");
		setTimeout(function() {
			document.getElementById(isNew ? "pw_sd_sub_url" : "pw_sd_sub_remark").focus();
		}, 40);
	};

	window.pwCloseSubDrawer = function() {
		var m = document.getElementById("pw_sub_drawer_mask");
		if (m) m.classList.remove("is-open");
	};

	window.pwPreviewSubDrawerUrl = function(forceMode, btn) {
		var uEl = document.getElementById("pw_sd_sub_url");
		var amEl = document.getElementById("pw_sd_sub_access_mode");
		var box = document.getElementById("pw_sd_sub_preview_box");
		var tBtn = btn || document.getElementById("pw_sd_sub_test_btn");
		if (!uEl || !box) return;
		if (!pwValidateSubDrawer(true)) return;
		var rawUrl = uEl.value.trim();
		if (forceMode === "proxy" && amEl) {
			amEl.value = "proxy";
		}
		var useMode = forceMode || (amEl ? amEl.value : "");
		if (tBtn) tBtn.disabled = true;
		box.style.display = "block";
		box.innerHTML = '<span style="opacity:0.78;">⏳ ' + _kwlT("Testing subscription fetch & parsing in memory (zero config changes)...") + '</span>';
		var fd = new FormData();
		fd.append("url", rawUrl);
		fd.append("access_mode", useMode);
		fetch('' + __KWL_C_node_list_tab_header_2.V.url_preview_subscribe_url + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (!res || !res.ok) {
					var msg = (res && res.message) || "" + _kwlT("Subscription fetch failed.") + "";
					var adv = (res && res.advice) ? ('<div style="opacity:0.82;margin-top:3px;">💡 ' + pwOvEsc(res.advice) + '</div>') : '';
					var proxyBtn = (res && res.suggest_proxy)
						? ('<div style="margin-top:6px;"><button type="button" class="btn cbi-button cbi-button-apply" style="margin:0 !important;padding:1px 9px;font-size:11.5px;" onclick="window.pwPreviewSubDrawerUrl(\'proxy\', this)">⚡ ' + _kwlT("Switch to Via-Proxy & Retest") + '</button></div>')
						: '';
					box.innerHTML = '<div style="color:#c5221f;font-weight:600;">✕ ' + pwOvEsc(msg) + '</div>' + adv + proxyBtn;
					return;
				}
				if (res.normalized_url && res.normalized_url !== rawUrl) {
					uEl.value = res.normalized_url;
				}
				var rInp = document.getElementById("pw_sd_sub_remark");
				if (rInp && !rInp.value.trim() && res.suggested_name) {
					rInp.value = res.suggested_name;
				}
				var pills = [
					'<span class="pw-pill pw-pill-green">✓ ' + (res.count || 0) + ' ' + _kwlT("Nodes") + '</span>',
					'<span class="pw-pill pw-pill-blue">' + pwOvEsc(res.format || "URI") + '</span>'
				];
				if (res.quota_summary) {
					pills.push('<span class="pw-pill pw-pill-slate">📊 ' + pwOvEsc(res.quota_summary) + '</span>');
				}
				var protoTxt = (Array.isArray(res.protocols) && res.protocols.length)
					? ('<div style="margin-top:5px;opacity:0.88;"><b>' + _kwlT("Protocols") + ':</b> ' + pwOvEsc(res.protocols.join(" · ")) + '</div>')
					: '';
				var sampleTxt = (Array.isArray(res.samples) && res.samples.length)
					? ('<div style="margin-top:3px;opacity:0.78;word-break:break-all;"><b>' + _kwlT("Sample Nodes") + ':</b> ' + pwOvEsc(res.samples.join(" / ")) + '</div>')
					: '';
				box.innerHTML = '<div style="display:flex;flex-wrap:wrap;gap:5px;align-items:center;">' + pills.join(" ") + '</div>' + protoTxt + sampleTxt;
			})
			.catch(function() {
				box.innerHTML = '<span style="color:#c5221f;font-weight:600;">✕ ' + _kwlT("Network Error") + '</span>';
			})
			.finally(function() { if (tBtn) tBtn.disabled = false; });
	};

	window.pwSaveSubDrawer = function(fetchNow, btn) {
		if (!pwValidateSubDrawer(false)) return;
		var fd = new FormData();
		fd.append("id", document.getElementById("pw_sd_sub_id").value);
		fd.append("remark", document.getElementById("pw_sd_sub_remark").value.trim());
		fd.append("url", document.getElementById("pw_sd_sub_url").value.trim());
		var amEl = document.getElementById("pw_sd_sub_access_mode");
		if (amEl) fd.append("access_mode", amEl.value);
		fd.append("homepage_url", document.getElementById("pw_sd_sub_homepage").value.trim());
		fd.append("update_week_mode", document.getElementById("pw_sd_sub_week").value);
		fd.append("update_time_mode", document.getElementById("pw_sd_sub_time").value.trim());
		fd.append("update_interval_mode", document.getElementById("pw_sd_sub_iv").value);
		fd.append("sub_auto_dns", document.getElementById("pw_sd_sub_dns").value);
		fd.append("post_update_workflow", document.getElementById("pw_sd_sub_workflow").value);
		fd.append("country_filter", document.getElementById("pw_sd_sub_cfilter").value.trim());
		fd.append("chain_proxy", document.getElementById("pw_sd_sub_chain").value);
		fd.append("filter_discard_list", document.getElementById("pw_sd_sub_discard").value);
		fd.append("filter_keep_list", document.getElementById("pw_sd_sub_keep").value);
		if (btn) btn.disabled = true;
		fetch('' + __KWL_C_node_list_tab_header_2.V.url_save_subscribe_quick + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (!res || !res.ok) {
					var msg = (res && res.message) || "" + _kwlT("Error") + "";
					if (window.pwToast) window.pwToast(msg, "err"); else alert(msg);
					return;
				}
				if (typeof res.uci_changes_count === "number" && window.L && L.ui && L.ui.changes && L.ui.changes.setIndicator) {
					try { L.ui.changes.setIndicator(res.uci_changes_count); } catch (e) {}
				}
				window.pwCloseSubDrawer();
				if (window.pwToast) window.pwToast("" + _kwlT("Subscription saved.") + "", "ok");
				// Update cache immediately so ManualSubscribe & quick-drawer reflect latest settings without waiting for reload
				var savedWeek = document.getElementById("pw_sd_sub_week").value;
				var savedTime = document.getElementById("pw_sd_sub_time").value.trim();
				var savedIv = document.getElementById("pw_sd_sub_iv").value;
				var savedDns = document.getElementById("pw_sd_sub_dns").value;
				var savedWf = document.getElementById("pw_sd_sub_workflow").value;
				var savedDiscard = document.getElementById("pw_sd_sub_discard").value.split(/\r?\n/).map(function(s){ return s.trim(); }).filter(Boolean);
				var savedKeep = document.getElementById("pw_sd_sub_keep").value.split(/\r?\n/).map(function(s){ return s.trim(); }).filter(Boolean);
				window._pwOvSubsCache = window._pwOvSubsCache || [];
				var hit = false;
				for (var i = 0; i < window._pwOvSubsCache.length; i++) {
					if (window._pwOvSubsCache[i].id === res.id) {
						window._pwOvSubsCache[i].remark = res.remark;
						window._pwOvSubsCache[i].url = res.url;
						var savedAmEl = document.getElementById("pw_sd_sub_access_mode");
						if (savedAmEl) window._pwOvSubsCache[i].access_mode = savedAmEl.value;
						var hpv = document.getElementById("pw_sd_sub_homepage").value.trim();
						window._pwOvSubsCache[i].homepage_url = hpv;
						if (hpv) window._pwOvSubsCache[i].web_page_url = hpv;
						window._pwOvSubsCache[i].update_week_mode = savedWeek;
						window._pwOvSubsCache[i].update_time_mode = savedTime;
						window._pwOvSubsCache[i].update_interval_mode = savedIv;
						window._pwOvSubsCache[i].sub_auto_dns = savedDns;
						window._pwOvSubsCache[i].post_update_workflow = savedWf;
						window._pwOvSubsCache[i].eff_post_update_workflow = (!savedWf || savedWf === "global") ? (window._pwGlobalPostWf || "1") : savedWf;
						window._pwOvSubsCache[i].country_filter = document.getElementById("pw_sd_sub_cfilter").value.trim().toUpperCase();
						window._pwOvSubsCache[i].chain_proxy = document.getElementById("pw_sd_sub_chain").value;
						window._pwOvSubsCache[i].filter_discard_list = savedDiscard;
						window._pwOvSubsCache[i].filter_keep_list = savedKeep;
						hit = true;
						break;
					}
				}
				if (!hit) {
					window._pwOvSubsCache.push({
						id: res.id,
						remark: res.remark,
						url: res.url,
						update_week_mode: savedWeek,
						update_time_mode: savedTime,
						update_interval_mode: savedIv,
						sub_auto_dns: savedDns,
						post_update_workflow: savedWf,
						eff_post_update_workflow: (!savedWf || savedWf === "global") ? (window._pwGlobalPostWf || "1") : savedWf,
						filter_discard_list: savedDiscard,
						filter_keep_list: savedKeep
					});
				}
				if (typeof window.pwBumpStateRev === "function") window.pwBumpStateRev(); window.pwLoadNodeOverview(true);
				if (window._pwNodeListLoaded && typeof window.pwRefreshNodeListInPlace === "function") {
					window.pwRefreshNodeListInPlace();
				}
				if (fetchNow && typeof window.ManualSubscribe === "function") {
					window.ManualSubscribe(res.id);
				}
			})
			.catch(function() {
				if (window.pwToast) window.pwToast("" + _kwlT("Network Error") + "", "err");
			})
			.finally(function() { if (btn) btn.disabled = false; });
	};

	window.pwConfirmDeleteSub = function(sid) {
		var sub = null;
		if (Array.isArray(window._pwOvSubsCache)) {
			for (var i = 0; i < window._pwOvSubsCache.length; i++) {
				if (window._pwOvSubsCache[i].id === sid) { sub = window._pwOvSubsCache[i]; break; }
			}
		}
		var rmk = (sub && sub.remark) || sid;
		var nCnt = (sub && sub.node_count) || 0;
		if (typeof window.pwConfirmModal === "function") {
			window.pwConfirmModal({
				title: "" + _kwlT("Delete Subscription") + " · " + rmk,
				message: nCnt > 0
					? ("" + _kwlT("Delete this subscription configuration and its subscribed nodes") + " (" + nCnt + ")?")
					: "" + _kwlT("Delete this subscription configuration?") + "",
				confirmText: "" + _kwlT("Delete") + "",
				cancelText: "" + _kwlT("Cancel") + "",
				danger: true,
				onConfirm: function() {
					var fd = new FormData();
					fd.append("id", sid);
					fd.append("delete_nodes", "1");
					fetch('' + __KWL_C_node_list_tab_header_2.V.url_delete_subscribe_quick + '', { method: "POST", body: fd })
						.then(function(r) { return r.json(); })
						.then(function(res) {
							if (res && res.ok) {
								if (Array.isArray(window._pwOvSubsCache)) {
									window._pwOvSubsCache = window._pwOvSubsCache.filter(function(item) { return item && item.id !== sid; });
									var sbNow = document.getElementById("pw_nm_sub_badge");
									if (sbNow) sbNow.textContent = String(window._pwOvSubsCache.length);
								}
								if (window.pwToast) window.pwToast("" + _kwlT("Subscription deleted.") + "", "ok");
								if (typeof window.pwBumpStateRev === "function") window.pwBumpStateRev(); window.pwLoadNodeOverview(true);
								if (window._pwNodeListLoaded && typeof window.pwRefreshNodeListInPlace === "function") {
									window.pwRefreshNodeListInPlace();
								}
							} else if (window.pwToast) {
								window.pwToast((res && res.message) || "" + _kwlT("Error") + "", "err");
							}
						});
				}
			});
		}
	};

	document.addEventListener("keydown", function(ev) {
		if (ev.key === "Escape") {
			window.pwCloseSubDrawer();
		}
	});
