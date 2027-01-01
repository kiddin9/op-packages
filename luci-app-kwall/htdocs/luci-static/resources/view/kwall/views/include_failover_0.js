/* KWall Static View Bundle: include_failover_0 (browser-cached, named context) */
var __KWL_C_include_failover_0 = (window.kwlPopCtx ? window.kwlPopCtx('include_failover_0') : ((window.__KWL_Q && window.__KWL_Q.include_failover_0 && window.__KWL_Q.include_failover_0.shift()) || { V: {}, R: {} }));
var _kwlT = window._kwlT || function(k) { return (window._KWL_I18N && window._KWL_I18N[k] != null) ? window._KWL_I18N[k] : k; };
(function() {
	const statusUrl = '' + __KWL_C_include_failover_0.V.url_failover_status + '';
	const actionUrl = '' + __KWL_C_include_failover_0.V.url_failover_action + '';
	const nodeCfgUrl = '' + __KWL_C_include_failover_0.V.url_node_config + '';
	let previewOpen = false;
	let userToggledPreview = false;
	let viewMode = "table";
	try {
		const savedMode = window.localStorage && localStorage.getItem("kwl_fo_view_mode");
		if (savedMode === "table" || savedMode === "chips") {
			viewMode = savedMode;
		}
	} catch (e) {}

	function syncViewModeUI() {
		const isTable = (viewMode !== "chips");
		const btnTable = document.getElementById("pw-fo-vbtn-table");
		const btnChips = document.getElementById("pw-fo-vbtn-chips");
		const tableWrap = document.getElementById("pw-fo-table-wrap");
		const chipsEl = document.getElementById("pw-fo-chips");
		if (btnTable) btnTable.classList.toggle("is-on", isTable);
		if (btnChips) btnChips.classList.toggle("is-on", !isTable);
		if (tableWrap) tableWrap.style.display = isTable ? "" : "none";
		if (chipsEl) chipsEl.style.display = isTable ? "none" : "";
	}

	function scoreTierClass(sc) {
		const n = Number(sc || 0);
		if (n >= 80) return "tier-good";
		if (n >= 60) return "tier-warn";
		return "tier-bad";
	}
	let logOpen = false;
	let lastStatus = null;
	let busyTimers = [];

	function escHtml(s) {
		return String(s == null ? "" : s)
			.replace(/&/g, "&amp;")
			.replace(/</g, "&lt;")
			.replace(/>/g, "&gt;")
			.replace(/"/g, "&quot;")
			.replace(/'/g, "&#39;");
	}

	function escJsAttr(s) {
		return escHtml(String(s == null ? "" : s).replace(/\\/g, "\\\\").replace(/'/g, "\\'"));
	}

	function renderNodeLink(id, remark) {
		if (!id) return escHtml(remark || "" + _kwlT("Not configured") + "");
		return '<a href="' + nodeCfgUrl + '/' + encodeURIComponent(id) + '">' + escHtml(remark || id) + '</a>';
	}

	function rttClass(ms, stage) {
		if (stage === "fail") return "is-slow";
		const n = Number(ms || 0);
		if (n <= 0) return "";
		if (n < 130) return "is-fast";
		if (n <= 280) return "is-mid";
		return "is-slow";
	}

	function fmtDuration(sec) {
		const n = Number(sec || 0);
		if (n >= 60 && n % 60 === 0) return (n / 60) + "m";
		return n + "s";
	}

	function isFailoverTabVisible() {
		const panel = document.getElementById("pw-failover-panel");
		if (!panel) return false;
		return panel.offsetParent !== null && document.visibilityState === "visible";
	}

	function updatePanel(res) {
		if (!res) return;
		lastStatus = res;
		const isOptimal = (res.strategy === "optimal");
		const pill = document.getElementById("pw-fo-pill");
		const stateText = document.getElementById("pw-fo-state-text");
		const meta = document.getElementById("pw-fo-meta");
		const btnEnable = document.getElementById("pw-fo-btn-enable");
		const btnProbe = document.getElementById("pw-fo-btn-probe");
		const btnRestore = document.getElementById("pw-fo-btn-restore");
		const primaryTitle = document.getElementById("pw-fo-primary-title");
		const mainNodeEl = document.getElementById("pw-fo-main-node");
		const targetTag = document.getElementById("pw-fo-target-tag");
		const activeNodeEl = document.getElementById("pw-fo-active-node");
		const activeRttEl = document.getElementById("pw-fo-active-rtt");
		const activeTag = document.getElementById("pw-fo-active-tag");
		const poolSummary = document.getElementById("pw-fo-pool-summary");
		const btnPreview = document.getElementById("pw-fo-btn-preview");
		const lastLogEl = document.getElementById("pw-fo-lastlog");

		if (primaryTitle) {
			primaryTitle.textContent = isOptimal ? "" + _kwlT("Initial Seed Node") + "" : "" + _kwlT("Primary Node") + "";
		}

		pill.className = "pw-fo-pill";
		if (res.running) {
			if (res.last_result === "2" || res.wan_offline) {
				pill.classList.add("is-switched");
				stateText.textContent = (window.pwDecodePcdata || String)("" + _kwlT("WAN Offline · Penalties & Switching Frozen") + "");
			} else if (isOptimal) {
				pill.classList.add(res.is_switched ? "is-optimal" : "is-guarding");
				stateText.textContent = res.is_switched
					? "" + _kwlT("Smart Optimal Active · Switched to Better Node") + ""
					: "" + _kwlT("Smart Optimal Active · Optimal Node Online") + "";
			} else if (res.is_switched) {
				pill.classList.add("is-switched");
				stateText.textContent = "" + _kwlT("Failover Active · Backup Takeover") + "";
			} else {
				pill.classList.add("is-guarding");
				stateText.textContent = "" + _kwlT("Guarding · Primary Online") + "";
			}
		} else {
			stateText.textContent = res.standby_reason || "" + _kwlT("Not Running") + "";
		}

		const metaParts = [];
		if (res.strategy_label) {
			metaParts.push(res.strategy_label);
		}
		if (res.hot_switch) {
			metaParts.push("" + _kwlT("Zero-Drop Hot Switch") + "");
		}
		if (res.running && res.interval) {
			metaParts.push("" + _kwlT("Health") + ": " + fmtDuration(res.interval));
		}
		if (res.running && isOptimal && res.opt_interval) {
			metaParts.push("" + _kwlT("Optimal") + ": " + fmtDuration(res.opt_interval));
		}
		if (res.last_check) {
			metaParts.push("" + _kwlT("Last Check") + ": " + res.last_check);
		}
		meta.textContent = metaParts.join(" · ");
		const basisEl = document.getElementById("pw-fo-basis");
		if (basisEl) {
			if (res.running && res.decision_basis) {
				basisEl.textContent = "🧭 " + _kwlT("Decision Basis") + ": " + res.decision_basis;
				basisEl.style.display = "block";
			} else {
				basisEl.style.display = "none";
				basisEl.textContent = "";
			}
		}

		if (btnProbe && !btnProbe.disabled) {
			btnProbe.value = isOptimal ? "" + _kwlT("Optimize Now") + "" : "" + _kwlT("Check Now") + "";
		}
		if (btnEnable) {
			const canOneClick = !res.running && (!res.enabled || !res.global_running) && Number(res.backup_count || 0) > 0;
			btnEnable.style.display = canOneClick ? "" : "none";
		}
		btnProbe.style.display = res.running ? "" : "none";
		btnRestore.style.display = (res.running && res.is_switched && res.main_node_id) ? "" : "none";
		if (!userToggledPreview && res.running && Array.isArray(res.backup_preview) && res.backup_preview.length > 0) {
			previewOpen = true;
		}

		if (res.main_node_id) {
			mainNodeEl.innerHTML = renderNodeLink(res.main_node_id, res.main_node_remark);
		} else if (res.main_node_hint && res.main_node_hint_url) {
			mainNodeEl.innerHTML = '<a class="pw-fo-link-btn" href="' + escHtml(res.main_node_hint_url) + '">' + escHtml(res.main_node_hint) + ' →</a>';
		} else {
			mainNodeEl.textContent = res.main_node_hint || "" + _kwlT("None selected") + "";
		}

		if (res.target_label) {
			targetTag.textContent = res.target_label;
			targetTag.style.display = "";
		} else {
			targetTag.style.display = "none";
		}

		const activeScoreEl = document.getElementById("pw-fo-active-score");
		const actRtt = Number(res.active_rtt || 0);
		const actScore = Number(res.active_score || 0);
		if (activeScoreEl) {
			if (res.running && actScore > 0) {
				activeScoreEl.className = "pw-fo-score-pill " + scoreTierClass(actScore);
				activeScoreEl.textContent = "★ " + actScore + ((res.active_degraded || Number(res.active_biz_fails || 0) > 0) ? " ⚠" : "");
				activeScoreEl.title = "" + _kwlT("Overall Score") + ": " + actScore + " / 100" + (res.active_ema ? (" · EMA " + res.active_ema + " ms") : "");
				activeScoreEl.style.display = "";
			} else {
				activeScoreEl.style.display = "none";
			}
		}
		if (res.running && actRtt > 0) {
			activeRttEl.className = "pw-fo-rtt " + rttClass(actRtt, "http");
			activeRttEl.textContent = actRtt + " ms";
			activeRttEl.style.display = "";
		} else {
			activeRttEl.style.display = "none";
		}

		if (res.running && res.active_node_id) {
			activeNodeEl.innerHTML = renderNodeLink(res.active_node_id, res.active_node_remark);
			activeTag.style.display = "";
			if (isOptimal) {
				activeTag.textContent = res.is_switched ? "" + _kwlT("Optimal Switched") + "" : "" + _kwlT("Active Optimal") + "";
			} else {
				activeTag.textContent = res.is_switched ? "" + _kwlT("Backup Node") + "" : "" + _kwlT("Primary Node") + "";
			}
		} else if (res.global_running && res.main_node_id) {
			activeNodeEl.innerHTML = renderNodeLink(res.main_node_id, res.main_node_remark);
			activeTag.style.display = "none";
		} else {
			activeNodeEl.textContent = "" + _kwlT("Not active") + "";
			activeTag.style.display = "none";
		}

		const count = Number(res.backup_count || 0);
		poolSummary.textContent = count + " " + _kwlT("candidate nodes") + "" + (res.mode_label ? " · " + res.mode_label : "") + (res.fav_first ? " · ★ " + _kwlT("Favorites First") + "" : "");
		btnPreview.style.display = count > 0 ? "" : "none";
		btnPreview.textContent = previewOpen ? "" + _kwlT("Hide Pool") + "" : "" + _kwlT("Preview Pool") + "";

		if (res.last_log) {
			lastLogEl.textContent = res.last_log;
			lastLogEl.title = res.last_log;
			lastLogEl.style.display = "";
		} else {
			lastLogEl.style.display = "none";
		}

		renderPreviewChips(res);
	}

	function renderPreviewChips(res) {
		const drawer = document.getElementById("pw-fo-preview-drawer");
		const tableWrap = document.getElementById("pw-fo-table-wrap");
		const chipsEl = document.getElementById("pw-fo-chips");
		const hintEl = document.getElementById("pw-fo-preview-hint");
		if (!previewOpen || !res || !Array.isArray(res.backup_preview) || res.backup_preview.length === 0) {
			drawer.style.display = "none";
			return;
		}
		drawer.style.display = "";
		syncViewModeUI();
		if (res.running) {
			hintEl.textContent = (viewMode !== "chips")
				? "" + _kwlT("Ranked by multi-dimensional Smart Score (log-latency + EMA stability + passive core error attribution). Click any row to zero-drop hot-switch:") + ""
				: "" + _kwlT("Ranked by latest probe latency when available. Click any candidate node below to hot-switch immediately without restarting service:") + "";
		} else {
			hintEl.textContent = "" + _kwlT("Candidate node pool based on saved configuration:") + "";
		}

		let chipHtml = "";
		let tblRows = "";
		const roStyle = res.running ? "" : ' style="cursor:default;"';

		res.backup_preview.forEach(function(item, idx) {
			const isActive = res.running && item.id === res.active_node_id;
			const clickAttr = res.running
				? ' onclick="pwFoSwitchNode(\'' + escJsAttr(item.id) + '\', \'' + escJsAttr(item.remark) + '\')"'
				: '';
			const ms = Number(item.rtt || 0);
			const ema = Number(item.ema_rtt || 0);
			const sc = Number(item.score || 0);
			const loss = Number(item.loss_pct || 0);
			const biz = Number(item.biz_fails || 0);
			const isFail = (item.rtt_stage === "fail");

			let rttBadge = "";
			if (ms > 0) {
				const stgSuffix = (item.rtt_stage === "tcp") ? " ms · TCP" : " ms";
				rttBadge = '<span class="pw-fo-rtt ' + rttClass(ms, item.rtt_stage) + '">' + ms + stgSuffix + '</span>';
			} else if (isFail) {
				rttBadge = '<span class="pw-fo-rtt is-slow">' + _kwlT("Timeout") + '</span>';
			}

			let locBadge = "";
			if (item.loc_cc) {
				const locCls = item.loc_mismatch ? "pw-fo-rtt is-mid" : "pw-fo-tag";
				const locTitle = item.loc_mismatch
					? ("" + _kwlT("Verified exit region differs from node name") + ": " + item.loc_cc)
					: ("" + _kwlT("Verified exit region") + ": " + item.loc_cc);
				locBadge = '<span class="' + locCls + '" title="' + escHtml(locTitle) + '">'
					+ (item.loc_mismatch ? "⚠ " : "") + escHtml(item.loc_cc) + '</span>';
			}

			const favMark = item.is_fav ? '<span style="color:#f59e0b;flex-shrink:0;" title="' + _kwlT("Starred Favorite") + '">★</span>' : '';
			const chipCls = "pw-fo-chip" + (isActive ? " is-active" : "");
			chipHtml += '<span class="' + chipCls + '"' + roStyle + clickAttr + ' title="' + escHtml(item.remark) + '">'
				+ '<span class="pw-fo-chip-idx">#' + (idx + 1) + '</span>'
				+ favMark
				+ '<span>' + escHtml(item.remark) + '</span>'
				+ locBadge
				+ rttBadge
				+ '</span>';

			let scCell = '<span style="opacity:0.45;">-</span>';
			if (isFail) {
				scCell = '<div class="pw-fo-sc-cell">'
					+ '<span class="pw-fo-sc-num tier-bad">0</span>'
					+ '<span class="pw-fo-sc-bar"><span class="pw-fo-sc-fill tier-bad" style="width:0%;"></span></span>'
					+ '</div>';
			} else if (sc > 0) {
				const tier = scoreTierClass(sc);
				const barW = Math.min(100, Math.max(4, sc));
				scCell = '<div class="pw-fo-sc-cell">'
					+ '<span class="pw-fo-sc-num ' + tier + '">' + sc + '</span>'
					+ '<span class="pw-fo-sc-bar"><span class="pw-fo-sc-fill ' + tier + '" style="width:' + barW + '%;"></span></span>'
					+ '</div>';
			}

			let rttCell = '<span style="opacity:0.45;">-</span>';
			if (ms > 0) {
				const stgTag = (item.rtt_stage === "tcp") ? ' <span style="opacity:0.65;font-size:10px;">TCP</span>' : '';
				rttCell = '<span class="pw-fo-rtt ' + rttClass(ms, item.rtt_stage) + '">' + ms + ' ms' + stgTag + '</span>';
			} else if (isFail) {
				rttCell = '<span class="pw-fo-rtt is-slow">' + _kwlT("Timeout") + '</span>';
			}

			const emaCell = (ema > 0)
				? ('<span style="opacity:0.88;">' + ema + ' ms</span>')
				: '<span style="opacity:0.45;">-</span>';

			let lossBizCell = '<span style="opacity:0.45;">-</span>';
			if (isFail || ms > 0 || sc > 0 || loss > 0 || biz > 0) {
				const lossPart = (loss > 0)
					? ('<span class="pw-fo-rtt ' + (loss >= 20 ? 'is-slow' : 'is-mid') + '">' + loss + '%</span>')
					: '<span style="opacity:0.72;">0%</span>';
				const bizPart = (biz > 0)
					? (' <span class="pw-fo-rtt is-mid" title="' + _kwlT("Passive core outbound failures detected in runtime logs") + '">⚠ ' + biz + '</span>')
					: '<span style="opacity:0.45;"> / 0</span>';
				lossBizCell = lossPart + bizPart;
			}

			let stateCell = '<span style="opacity:0.45;">-</span>';
			if (isFail) {
				stateCell = '<span class="pw-fo-rtt is-slow">' + _kwlT("Timeout") + '</span>';
			} else if (item.degraded || biz > 0) {
				stateCell = '<span class="pw-fo-rtt is-mid"'
					+ (biz > 0 ? ' title="' + _kwlT("Passive core outbound failures detected in runtime logs") + '"' : '')
					+ '>' + _kwlT("Degraded") + '</span>';
			} else if (ms > 0) {
				stateCell = '<span class="pw-fo-rtt is-fast">' + _kwlT("Healthy") + '</span>';
			}

			const trCls = isActive ? ' class="is-active"' : '';
			tblRows += '<tr' + trCls + roStyle + clickAttr + ' title="' + escHtml(item.remark) + '">'
				+ '<td class="col-hide-sm" style="opacity:0.65;">#' + (idx + 1) + '</td>'
				+ '<td class="col-nm"><div style="display:flex;align-items:center;gap:6px;min-width:0;">'
					+ favMark
					+ '<span style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap;min-width:0;">' + escHtml(item.remark) + '</span>'
					+ (locBadge ? '<span style="flex-shrink:0;display:inline-flex;">' + locBadge + '</span>' : '')
					+ (isActive ? '<span class="pw-fo-rtt is-fast" style="flex-shrink:0;">' + _kwlT("Current") + '</span>' : '')
				+ '</div></td>'
				+ '<td>' + scCell + '</td>'
				+ '<td>' + rttCell + '</td>'
				+ '<td class="col-hide-sm">' + emaCell + '</td>'
				+ '<td class="col-hide-sm">' + lossBizCell + '</td>'
				+ '<td>' + stateCell + '</td>'
				+ '</tr>';
		});

		if (res.backup_count > res.backup_preview.length) {
			const restCnt = res.backup_count - res.backup_preview.length;
			chipHtml += '<span class="pw-fo-chip" style="cursor:default;opacity:0.7;">+' + restCnt + '...</span>';
			tblRows += '<tr style="cursor:default;"><td colspan="7" style="opacity:0.68;font-size:12px;">+' + restCnt + '...</td></tr>';
		}

		if (chipsEl) {
			chipsEl.innerHTML = chipHtml;
		}
		if (tableWrap) {
			const prevScroll = tableWrap.scrollTop;
			tableWrap.innerHTML = '<table class="pw-fo-score-tbl">'
				+ '<colgroup>'
					+ '<col class="col-hide-sm" style="width:46px;" />'
					+ '<col />'
					+ '<col class="col-w-sc" style="width:94px;" />'
					+ '<col class="col-w-rtt" style="width:92px;" />'
					+ '<col class="col-hide-sm" style="width:90px;" />'
					+ '<col class="col-hide-sm" style="width:116px;" />'
					+ '<col class="col-w-st" style="width:86px;" />'
				+ '</colgroup>'
				+ '<thead><tr>'
					+ '<th class="col-hide-sm">#</th>'
					+ '<th class="col-nm">' + _kwlT("Node") + '</th>'
					+ '<th>' + _kwlT("Overall Score") + '</th>'
					+ '<th>' + _kwlT("Delay (ms)") + '</th>'
					+ '<th class="col-hide-sm">' + _kwlT("EMA Base") + '</th>'
					+ '<th class="col-hide-sm">' + _kwlT("Loss / Biz Err") + '</th>'
					+ '<th>' + _kwlT("State") + '</th>'
				+ '</tr></thead>'
				+ '<tbody>' + tblRows + '</tbody>'
				+ '</table>';
			tableWrap.scrollTop = prevScroll;
		}
	}

	let pollBusy = false;
	function pollStatus() {
		if (pollBusy) return;
		pollBusy = true;
		XHR.get(statusUrl, null, function(x, res) {
			pollBusy = false;
			if (x && x.status === 200 && res) {
				updatePanel(res);
			}
		});
	}

	window.pwFoEnableNow = function(btn) {
		const hid = document.getElementById("pw_apply_smart_optimal");
		if (hid) hid.value = "1";
		const chk = document.querySelector('input[type="checkbox"][name$=".failover_enable"]');
		if (chk) chk.checked = true;
		const pageApply = document.querySelector('.cbi-page-actions .cbi-button-apply, .cbi-page-actions input[name="cbi.apply"], .cbi-page-actions button[name="cbi.apply"]');
		if (pageApply && pageApply !== btn) {
			pageApply.click();
			return false;
		}
		return true;
	};

	window.pwFoSetViewMode = function(mode) {
		viewMode = (mode === "chips") ? "chips" : "table";
		try {
			if (window.localStorage) localStorage.setItem("kwl_fo_view_mode", viewMode);
		} catch (e) {}
		syncViewModeUI();
		if (lastStatus) renderPreviewChips(lastStatus);
	};

	window.pwFoTogglePreview = function() {
		userToggledPreview = true;
		previewOpen = !previewOpen;
		if (lastStatus) updatePanel(lastStatus);
	};

	window.pwFoLoadLog = function() {
		const box = document.getElementById("pw-fo-log-content");
		XHR.get(actionUrl, { act: "log" }, function(x, res) {
			if (x && x.status === 200 && res) {
				box.textContent = (res.log && res.log.trim() !== "") ? res.log : "" + _kwlT("No Smart Optimal events recorded yet.") + "";
				box.scrollTop = box.scrollHeight;
			}
		});
	};

	window.pwFoToggleLog = function() {
		logOpen = !logOpen;
		const drawer = document.getElementById("pw-fo-log-drawer");
		const btn = document.getElementById("pw-fo-btn-log");
		if (drawer) drawer.style.display = logOpen ? "" : "none";
		if (btn) {
			btn.classList.toggle("cbi-button-action", logOpen);
			btn.classList.toggle("cbi-button-neutral", !logOpen);
		}
		if (logOpen) {
			window.pwFoLoadLog();
			if (drawer && typeof drawer.scrollIntoView === "function") {
				setTimeout(function() {
					try { drawer.scrollIntoView({ behavior: "smooth", block: "nearest" }); } catch (e) { drawer.scrollIntoView(); }
				}, 40);
			}
		}
	};

	window.pwFoAction = function(act) {
		const btnProbe = document.getElementById("pw-fo-btn-probe");
		const btnRestore = document.getElementById("pw-fo-btn-restore");
		const targetBtn = act === "restore" ? btnRestore : btnProbe;
		if (targetBtn) {
			targetBtn.disabled = true;
			targetBtn.value = "" + _kwlT("Processing...") + "";
		}
		XHR.get(actionUrl, { act: act }, function() {
			busyTimers.forEach(clearTimeout);
			busyTimers = [];
			const delays = act === "probe" ? [2000, 4200, 6800] : [2500];
			delays.forEach(function(ms, i) {
				busyTimers.push(setTimeout(function() {
					if (i === delays.length - 1 && targetBtn) {
						targetBtn.disabled = false;
						const isOptimal = lastStatus && lastStatus.strategy === "optimal";
						targetBtn.value = act === "restore"
							? "" + _kwlT("Switch to Primary") + ""
							: (isOptimal ? "" + _kwlT("Optimize Now") + "" : "" + _kwlT("Check Now") + "");
					}
					pollStatus();
					if (logOpen) window.pwFoLoadLog();
				}, ms));
			});
		});
	};

	window.pwFoSwitchNode = function(nodeId, remark) {
		if (!nodeId || !lastStatus || !lastStatus.running) return;
		if (!confirm("" + _kwlT("Switch current active node immediately to:") + "\n" + remark)) return;
		if (typeof window.pwBumpStateRev === "function") window.pwBumpStateRev();
		if (typeof window.pwToast === "function") window.pwToast("⚡ " + remark, "info", 2200);
		XHR.get(actionUrl, { act: "switch", node: nodeId }, function() {
			setTimeout(function() {
				pollStatus();
				if (logOpen) window.pwFoLoadLog();
			}, 1800);
		});
	};

	document.addEventListener("DOMContentLoaded", function() {
		syncViewModeUI();
		pollStatus();
		var _pwFoTimer = setInterval(function() {
			if (document.visibilityState !== "hidden" && isFailoverTabVisible()) {
				pollStatus();
			}
		}, 5000);
		if (typeof window.kwlOnVisible === "function") {
			window.kwlOnVisible(function() { if (isFailoverTabVisible()) pollStatus(); }, 180);
		}
		window.addEventListener("pagehide", function() {
			if (_pwFoTimer) { clearInterval(_pwFoTimer); _pwFoTimer = null; }
		});
		document.addEventListener("click", function(e) {
			const li = e.target && e.target.closest && e.target.closest(".cbi-tab, .cbi-tab-disabled");
			if (li) {
				setTimeout(function() {
					if (isFailoverTabVisible()) pollStatus();
				}, 80);
			}
		});
	});
})();
