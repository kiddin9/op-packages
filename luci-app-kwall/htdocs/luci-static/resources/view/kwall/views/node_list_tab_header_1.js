/* KWall Static View Bundle: node_list_tab_header_1 (browser-cached, named context) */
var __KWL_C_node_list_tab_header_1 = (window.kwlPopCtx ? window.kwlPopCtx('node_list_tab_header_1') : ((window.__KWL_Q && window.__KWL_Q.node_list_tab_header_1 && window.__KWL_Q.node_list_tab_header_1.shift()) || { V: {}, R: {} }));
var _kwlT = window._kwlT || function(k) { return (window._KWL_I18N && window._KWL_I18N[k] != null) ? window._KWL_I18N[k] : k; };
window._pwSubQrItem = null;
	window._pwSubQrMode = "sub";
	window._pwSubQrReveal = false;

	function pwRedactSubUrl(u) {
		var s = String(u || "");
		if (s.length <= 28) return s.slice(0, 10) + "••••••••";
		return s.slice(0, 22) + "••••••••••••" + s.slice(-6);
	}

	function pwEncodeSubUri(rawUrl, remark) {
		var b64 = window.btoa(unescape(encodeURIComponent(rawUrl)));
		return "sub://" + b64 + (remark ? ("#" + encodeURIComponent(remark)) : "");
	}

	function pwRenderSubQrModalContent() {
		var s = window._pwSubQrItem;
		if (!s || !s.url) return;
		var qrBox = document.getElementById("pw_sub_qr_canvas");
		var inp = document.getElementById("pw_sub_qr_url_inp");
		var bSub = document.getElementById("pw_sub_qr_mode_sub");
		var bRaw = document.getElementById("pw_sub_qr_mode_raw");
		if (bSub) bSub.className = "pw-bare-btn pw-pill " + (window._pwSubQrMode === "sub" ? "pw-pill-blue" : "pw-pill-slate");
		if (bRaw) bRaw.className = "pw-bare-btn pw-pill " + (window._pwSubQrMode === "raw" ? "pw-pill-blue" : "pw-pill-slate");
		var payload = (window._pwSubQrMode === "sub") ? pwEncodeSubUri(s.url, s.remark) : s.url;
		if (inp) inp.value = window._pwSubQrReveal ? s.url : pwRedactSubUrl(s.url);
		if (qrBox) {
			qrBox.innerHTML = "";
			if (typeof window.QRCode === "function") {
				new window.QRCode(qrBox, { text: payload, width: 210, height: 210, correctLevel: window.QRCode.CorrectLevel ? window.QRCode.CorrectLevel.M : 0 });
			} else {
				qrBox.textContent = payload;
			}
		}
	}

	window.pwOpenSubShareQrModal = function(idx) {
		var s = (window._pwOvSubsCache || [])[Number(idx)];
		if (!s || !s.url) return;
		window._pwSubQrItem = s;
		window._pwSubQrReveal = false;
		var ttl = document.getElementById("pw_sub_qr_title");
		if (ttl) ttl.textContent = "" + _kwlT("Share Subscription QR Code") + " · " + (s.remark || "");
		if (typeof window.pwSyncNativeTheme === "function") window.pwSyncNativeTheme();
		var m = document.getElementById("pw_sub_qr_modal");
		if (m && m.parentNode !== document.body) document.body.appendChild(m);
		pwRenderSubQrModalContent();
		if (m) m.classList.add("is-open");
	};

	window.pwSetSubQrMode = function(m) {
		window._pwSubQrMode = m;
		pwRenderSubQrModalContent();
	};

	window.pwToggleSubQrUrlReveal = function() {
		window._pwSubQrReveal = !window._pwSubQrReveal;
		pwRenderSubQrModalContent();
	};

	window.pwCopySubQrUrl = function() {
		var s = window._pwSubQrItem;
		if (!s || !s.url) return;
		var target = (window._pwSubQrMode === "sub") ? pwEncodeSubUri(s.url, s.remark) : s.url;
		if (window.pwCopyTextFallback) {
			window.pwCopyTextFallback(target, function(ok) {
				if (ok && window.pwToast) window.pwToast("✓ " + _kwlT("Copied subscription link to clipboard") + "", "ok");
			});
		}
	};

	window.pwRetrySubOnceDirect = function(sid, btn) {
		if (!sid || (btn && btn.disabled)) return;
		var doFetch = function() {
			if (btn) btn.disabled = true;
			var fd = new FormData();
			fd.append("section", sid);
			fetch('' + __KWL_C_node_list_tab_header_1.V.url_sub_retry_once_direct + '', { method: "POST", body: fd })
				.then(function(r) { return r.json(); })
				.then(function(res) {
					if (res && res.ok) {
						if (window.pwToast) window.pwToast("⚡ " + _kwlT("Triggered one-time direct emergency fetch (saved proxy policy unchanged)...") + "", "ok");
						if (typeof window.pwOpenSubscribeModal === "function") {
							var refreshed = false;
							window.pwOpenSubscribeModal({
								doneTpl: "" + _kwlT("Subscription completed, refreshing Subscription Overview in %s seconds...") + "",
								warnTpl: "" + _kwlT("Subscription finished with warnings, refreshing Subscription Overview in %s seconds...") + "",
								goText: "" + _kwlT("View Node List") + "",
								onFinish: function() {
									refreshed = true;
									window.pwLoadNodeOverview(true);
									if (window._pwNodeListLoaded && typeof window.pwRefreshNodeListInPlace === "function") window.pwRefreshNodeListInPlace();
								},
								onGoClick: function(r, closeFn) {
									closeFn();
									var rmk = r && r.sub_remarks && r.sub_remarks[sid];
									window.pwSwitchNodeMgrTab("list", rmk || undefined);
									return true;
								},
								onCountdownDone: function(r, closeFn) { closeFn(); return true; },
								onClose: function(done) { if (done && !refreshed) window.pwLoadNodeOverview(true); }
							});
						} else {
							setTimeout(function() { if (typeof window.pwBumpStateRev === "function") window.pwBumpStateRev(); window.pwLoadNodeOverview(true); }, 3500);
						}
					}
				})
				.catch(function() {})
				.finally(function() { if (btn) btn.disabled = false; });
		};
		if (typeof window.pwConfirmModal === "function") {
			window.pwConfirmModal({
				title: "⚡ " + _kwlT("Temporary Direct Retry (Once)") + "",
				message: "" + _kwlT("Bypass proxy for this single fetch to recover subscription nodes? Your saved 'Via Proxy' setting will remain intact.") + "",
				confirmText: "" + _kwlT("Fetch Directly Once") + "",
				cancelText: "" + _kwlT("Cancel") + "",
				onConfirm: doFetch
			});
		} else if (window.confirm("" + _kwlT("Bypass proxy for this single fetch?") + "")) {
			doFetch();
		}
	};

	window.pwRetrySubViaProxy = function(sid, btn) {
		if (!sid || (btn && btn.disabled)) return;
		if (btn) btn.disabled = true;
		var fd = new FormData();
		fd.append("section", sid);
		fetch('' + __KWL_C_node_list_tab_header_1.V.url_sub_retry_via_proxy + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (res && res.ok) {
					if (window.pwToast) window.pwToast("⚡ " + _kwlT("Switched subscription to fetch via proxy; updating now...") + "", "ok");
					if (typeof window.pwOpenSubscribeModal === "function") {
						var refreshed2 = false;
						window.pwOpenSubscribeModal({
							doneTpl: "" + _kwlT("Subscription completed, refreshing Subscription Overview in %s seconds...") + "",
							warnTpl: "" + _kwlT("Subscription finished with warnings, refreshing Subscription Overview in %s seconds...") + "",
							goText: "" + _kwlT("View Node List") + "",
							onFinish: function() {
								refreshed2 = true;
								window.pwLoadNodeOverview(true);
								if (window._pwNodeListLoaded && typeof window.pwRefreshNodeListInPlace === "function") window.pwRefreshNodeListInPlace();
							},
							onGoClick: function(r, closeFn) {
								closeFn();
								var rmk = r && r.sub_remarks && r.sub_remarks[sid];
								window.pwSwitchNodeMgrTab("list", rmk || undefined);
								return true;
							},
							onCountdownDone: function(r, closeFn) { closeFn(); return true; },
							onClose: function(done) { if (done && !refreshed2) window.pwLoadNodeOverview(true); }
						});
					} else {
						setTimeout(function() { if (typeof window.pwBumpStateRev === "function") window.pwBumpStateRev(); window.pwLoadNodeOverview(true); }, 3500);
					}
				}
			})
			.catch(function() {})
			.finally(function() { if (btn) btn.disabled = false; });
	};

	window._pwCurrentSkippedReportText = "";
	window.pwCopySkippedSubReport = function() {
		var txt = window._pwCurrentSkippedReportText || "";
		if (!txt) return;
		if (window.pwCopyTextFallback) {
			window.pwCopyTextFallback(txt, function(ok) {
				if (ok && window.pwToast) window.pwToast("" + _kwlT("Copied skipped entries report to clipboard") + "", "ok");
			});
		} else if (navigator.clipboard && navigator.clipboard.writeText) {
			navigator.clipboard.writeText(txt).then(function() {
				if (window.pwToast) window.pwToast("" + _kwlT("Copied skipped entries report to clipboard") + "", "ok");
			});
		}
	};

	window.pwOpenSubSkippedModal = function(idx) {
		var s = (window._pwOvSubsCache || [])[Number(idx)];
		if (s && s.skipped) {
			var lines = [s.remark + " - Skipped Entries (" + (s.skipped.count || 0) + ")"];
			(s.skipped.items || []).forEach(function(it, i) {
				lines.push("#" + (i + 1) + " " + (it.name || "-") + " -> " + (it.reason || ""));
			});
			window._pwCurrentSkippedReportText = lines.join("\n");
		}
		var modal = document.getElementById("pw_sub_skipped_modal");
		var title = document.getElementById("pw_sub_skipped_title");
		var body = document.getElementById("pw_sub_skipped_body");
		if (!s || !s.skipped || !modal || !body) return;
		if (typeof window.pwSyncNativeTheme === "function") window.pwSyncNativeTheme();
		if (title) title.textContent = s.remark + " · " + _kwlT("Skipped Entries") + " (" + (s.skipped.count || 0) + ")";
		var reasonsHtml = (s.skipped.reasons || []).map(function(r) {
			return '<span class="pw-pill pw-pill-amber" style="font-size:11.5px;">' + pwOvEsc(r.reason) + ': <b>' + r.count + '</b></span>';
		}).join(" ");
		var rowsHtml = (s.skipped.items || []).map(function(it) {
			return '<div style="display:flex;justify-content:space-between;gap:10px;padding:5px 8px;border-bottom:1px dashed rgba(127,127,127,0.18);font-size:12px;">'
				+ '<span style="font-weight:600;word-break:break-all;">' + pwOvEsc(it.name || "-") + '</span>'
				+ '<span style="opacity:0.78;white-space:nowrap;">' + pwOvEsc(it.reason || "") + '</span></div>';
		}).join("");
		body.innerHTML = '<div style="display:flex;flex-wrap:wrap;gap:6px;margin-bottom:10px;">' + reasonsHtml + '</div>'
			+ '<div style="max-height:280px;overflow-y:auto;border:1px solid rgba(127,127,127,0.2);border-radius:7px;">' + rowsHtml + '</div>';
		modal.classList.add("is-open");
	};
