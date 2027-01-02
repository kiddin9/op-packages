/* KWall Static View Bundle: global_status_0 (browser-cached, named context) */
var __KWL_C_global_status_0 = (window.kwlPopCtx ? window.kwlPopCtx('global_status_0') : ((window.__KWL_Q && window.__KWL_Q.global_status_0 && window.__KWL_Q.global_status_0.shift()) || { V: {}, R: {} }));
var _kwlT = window._kwlT || function(k) { return (window._KWL_I18N && window._KWL_I18N[k] != null) ? window._KWL_I18N[k] : k; };
(function() {
			var APPNAME = '' + __KWL_C_global_status_0.V.map_config + '';
			var _ASSETS = '/luci-static/kwall/';
			var CHECK_IP_URL = '' + __KWL_C_global_status_0.V.url_ip + '';
			var SIMPLE_SHUNT_BASE = '' + __KWL_C_global_status_0.V.url_simple_shunt + '?tab=rules';
			var FAILOVER_URL = '' + __KWL_C_global_status_0.V.url_failover + '';
			var NODE_LIST_URL = '' + __KWL_C_global_status_0.V.url_node_list + '';
			var LIVE_SWITCH_DATA_URL = '' + __KWL_C_global_status_0.V.url_live_switch_data + '';
			var LIVE_SWITCH_OUT_URL = '' + __KWL_C_global_status_0.V.url_live_switch_outbound + '';
			var DISMISS_CFG_REJECTED_URL = '' + __KWL_C_global_status_0.V.url_dismiss_config_rejected + '';
			var QUICK_MODE_URL = '' + __KWL_C_global_status_0.V.url_quick_switch_route_mode + '';
			var SYNC_CLOCK_URL = '' + __KWL_C_global_status_0.V.url_sync_router_clock + '';
			var sparkBuf = [];
			var latestModeState = { active_key: "", override_active: false, has_shunt: false, is_rh: false };
			var modeSwitchBusy = false;

			function buildSparklineSvg(rates) {
				if (!rates || rates.length < 2) return "";
				var maxV = 1024;
				for (var i = 0; i < rates.length; i++) {
					if (rates[i] > maxV) maxV = rates[i];
				}
				var w = 30, h = 13, n = rates.length;
				var pts = [];
				for (var j = 0; j < n; j++) {
					var x = ((j / (n - 1)) * w).toFixed(1);
					var y = (h - 1.5 - (Math.min(1, rates[j] / maxV) * (h - 3))).toFixed(1);
					pts.push(x + "," + y);
				}
				return '<svg width="30" height="13" viewBox="0 0 30 13" style="vertical-align:middle;overflow:visible;opacity:0.9;" aria-hidden="true">'
					+ '<polyline fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" points="' + pts.join(" ") + '"></polyline>'
					+ '</svg>';
			}

			function renderClockSkewStrip(cs) {
				var box = document.getElementById("pw_clock_skew_strip");
				var body = document.getElementById("pw_clock_skew_body");
				if (!box || !body) return;
				if (!cs || !cs.skewed || window._pwClockSkewDismissed) {
					if (cs && !cs.skewed) box.style.display = "none";
					return;
				}
				var sec = Math.max(91, Math.round(Number(cs.skew_sec) || 0));
				var offStr = sec >= 86400 ? (Math.floor(sec / 86400) + "d") : (sec >= 3600 ? (Math.floor(sec / 3600) + "h") : (sec + "s"));
				body.innerHTML = '<b>⏱ ' + _kwlT("Router System Clock Out of Sync") + ' (' + escHtml(offStr) + ')</b> · '
					+ '<span style="opacity:0.9;">' + _kwlT("Large clock skew causes TLS, Reality, VMess, and DoH handshakes to fail across all nodes. Sync router time directly via WAN to restore connectivity.") + '</span>';
				box.style.display = "block";
			}

			window.pwSyncRouterClockNow = function(btn) {
				if (!btn || btn.disabled) return;
				var orig = btn.textContent;
				btn.disabled = true;
				btn.textContent = "⏳ " + _kwlT("Syncing...") + "";
				fetch(SYNC_CLOCK_URL, { method: "POST" }).then(function(r) { return r.json(); }).then(function(res) {
					btn.disabled = false;
					btn.textContent = orig;
					if (res && res.ok) {
						var box = document.getElementById("pw_clock_skew_strip");
						if (box) box.style.display = "none";
						if (window.pwToast) window.pwToast("✓ " + _kwlT("Router clock synchronized") + " (" + (res.now_str || "") + ")", "ok");
						pwRefreshIp(true);
						scheduleLazyProbes(300);
					} else {
						var msg = (res && res.message) || "" + _kwlT("Direct time synchronization failed; please check physical WAN connectivity.") + "";
						if (window.pwToast) window.pwToast(msg, "warn"); else alert(msg);
					}
				}).catch(function() {
					btn.disabled = false;
					btn.textContent = orig;
				});
			};

			function applyQuickRouteMode(modeKey, persistFlag) {
				if (modeSwitchBusy) return;
				modeSwitchBusy = true;
				window._pwReloadGraceUntil = Date.now() + 9000;
				window._pwReloadPrevCore = latestCoreInstance || "";
				var fd = new FormData();
				fd.append("mode", modeKey);
				if (persistFlag) fd.append("persist", "1");
				if (typeof window.pwBumpStateRev === "function") window.pwBumpStateRev(); if (typeof window.pwNotifyStatusMutation === "function") window.pwNotifyStatusMutation(); fetch(QUICK_MODE_URL, { method: "POST", body: fd }).then(function(r) { return r.json(); }).then(function(res) {
					modeSwitchBusy = false;
					if (!res || !res.ok) {
						var msg = (res && res.message) || "" + _kwlT("Error") + "";
						if (window.pwToast) window.pwToast(msg, "warn"); else alert(msg);
						return;
					}
					if (typeof res.uci_changes_count === "number" && window.L && L.ui && L.ui.changes && L.ui.changes.setIndicator) {
						try { L.ui.changes.setIndicator(res.uci_changes_count); } catch (e) {}
					}
					if (window.pwToast) {
						window.pwToast("⚡ " + _kwlT("Routing mode switched") + "", "ok");
					}
					setTimeout(function() {
						pwRunIndexStatusPoll(true);
						pwRefreshIp(true);
					}, 900);
				}).catch(function() {
					modeSwitchBusy = false;
				});
			}

			window.pwOpenRouteModeMenu = function(anchorEl, ev) {
				if (latestModeState.is_rh || typeof window.pwOpenFloatingMenu !== "function") {
					window.pwJumpRoutingMode();
					return;
				}
				var cur = latestModeState.active_key || "chnroute";
				var ovOn = !!latestModeState.override_active;
				var items = [];
				if (ovOn) {
					items.push({
						icon: "↺",
						label: "" + _kwlT("Restore Saved Routing Mode") + "",
						onClick: function() { applyQuickRouteMode("restore", false); }
					});
					items.push({ divider: true });
				}
				if (latestModeState.has_shunt) {
					items.push({
						icon: (cur === "shunt" && !ovOn) ? "●" : "○",
						label: "" + _kwlT("Rule Shunt") + " (Simple Shunt)",
						onClick: function() {
							if (ovOn) applyQuickRouteMode("restore", false);
							else applyQuickRouteMode("shunt", true);
						}
					});
				}
				items.push({
					icon: cur === "chnroute" ? "●" : "○",
					label: "" + _kwlT("Bypass Mainland China") + " (" + _kwlT("Temp") + ")",
					onClick: function() { applyQuickRouteMode("chnroute", false); }
				});
				items.push({
					icon: cur === "gfwlist" ? "●" : "○",
					label: "" + _kwlT("GFW List Only") + " (" + _kwlT("Temp") + ")",
					onClick: function() { applyQuickRouteMode("gfwlist", false); }
				});
				items.push({
					icon: cur === "global" ? "●" : "○",
					label: "" + _kwlT("Global Proxy") + " (" + _kwlT("Troubleshoot") + ")",
					onClick: function() { applyQuickRouteMode("global", false); }
				});
				items.push({
					icon: cur === "direct" ? "●" : "⚡",
					label: "" + _kwlT("Global Direct") + " (" + _kwlT("Temp Bypass") + ")",
					onClick: function() { applyQuickRouteMode("direct", false); }
				});
				items.push({ divider: true });
				items.push({
					icon: "⚙",
					label: "" + _kwlT("Open Detailed Routing Settings") + " →",
					onClick: function() { window.pwJumpRoutingMode(); }
				});
				window.pwOpenFloatingMenu(anchorEl, "pw_route_mode_pop", items, ev);
			};
			var PROBE_TARGETS = [
				{ type: "aliyun", url: "https://dns.alidns.com/resolve?name=aliyun.com&type=1&short=1" },
				{ type: "google", url: "https://www.google.com/generate_204" },
				{ type: "github", url: "https://github.com" }
			];
			var IP_RETRY_DELAYS = [3000, 6000, 12000];
			var ipFetching = false;
			var ipTimer = null;
			var ipRetryCount = 0;
			var ipDeferredOnHidden = false;
			var ipDeferredOnStarting = false;
			var lazyProbeTimer = null;
			var lazyStaggerTimers = [];
			var lazyDeferredOnHidden = false;
			var lazyDeferredOnStarting = false;
			var lazyStartingDeadline = 0;
			var svcStarting = false;
			var lastSvcSig = null;
			var lastAutoProbeTs = 0;
			var activeSubAlertSigs = [];
			function readSubAlertSnoozeMap() {
				try {
					var raw = window.localStorage && localStorage.getItem("kwl_sub_alert_snooze");
					var obj = raw ? JSON.parse(raw) : null;
					return (obj && typeof obj === "object") ? obj : {};
				} catch (e) {
					return {};
				}
			}
			window.pwDismissSubQuotaStrip = function() {
				var strip = document.getElementById("pw_sub_quota_strip");
				if (strip) strip.style.display = "none";
				if (!activeSubAlertSigs.length) return;
				try {
					if (window.localStorage) {
						var map = readSubAlertSnoozeMap();
						var now = Date.now();
						Object.keys(map).forEach(function(k) {
							if (!map[k] || map[k] <= now) delete map[k];
						});
						var exp = now + 12 * 3600 * 1000;
						activeSubAlertSigs.forEach(function(sig) { map[sig] = exp; });
						localStorage.setItem("kwl_sub_alert_snooze", JSON.stringify(map));
					}
				} catch (e) {}
			};
			function escSubHtml(s) {
				return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) {
					return ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c];
				});
			}
			var SELF_HEAL_URL = '' + __KWL_C_global_status_0.V.url_self_heal_switch + '';
			var degradedDismissedSig = "";
			var degradedHoldTimer = null;
			var lastPathHealth = null;

			window.pwDismissPathDegradedStrip = function() {
				if (lastPathHealth && lastPathHealth.active_id) {
					degradedDismissedSig = String(lastPathHealth.active_id) + "|" + String(lastPathHealth.reason || "");
				}
				var strip = document.getElementById("pw_path_degraded_strip");
				if (strip) strip.style.display = "none";
			};

			window.pwSelfHealSwitchFastest = function(btn) {
				var targetId = btn && btn.getAttribute("data-tid");
				if (!targetId) return;
				btn.disabled = true;
				var fd = new FormData();
				fd.append("target_id", targetId);
				if (typeof window.pwBumpStateRev === "function") window.pwBumpStateRev(); if (typeof window.pwNotifyStatusMutation === "function") window.pwNotifyStatusMutation(); fetch(SELF_HEAL_URL, { method: "POST", body: fd })
					.then(function(r) { return r.json(); })
					.then(function(res) {
						if (res && res.ok) {
							degradedDismissedSig = "";
							var strip = document.getElementById("pw_path_degraded_strip");
							if (strip) strip.style.display = "none";
							if (window.pwToast) {
								window.pwToast((res.hot ? "⚡ " : "✓ ") + "" + _kwlT("Switched to fastest healthy node") + ": " + (res.remark || targetId), "ok");
							}
							setTimeout(pwRunIndexStatusPoll, 350);
							scheduleIpRefresh(600, true);
							scheduleLazyProbes(700);
							var vUrl = __KWL_C_global_status_0.V.url_verify_hot_switch;
							if (res.hot && vUrl && res.prev_id && res.prev_id !== targetId) {
								setTimeout(function() {
									var vFd = new FormData();
									vFd.append("target_id", targetId);
									vFd.append("prev_id", res.prev_id);
									fetch(vUrl, { method: "POST", body: vFd })
										.then(function(r) { return r.json(); })
										.then(function(vr) {
											if (vr && vr.rolled_back) {
												if (window.pwToast) {
													window.pwToast("↩ " + _kwlT("Post-switch 204 check timed out; auto-reverted to") + ": " + (vr.restored_remark || res.prev_remark || res.prev_id), "warn");
												}
												setTimeout(pwRunIndexStatusPoll, 300);
												scheduleIpRefresh(500, true);
											}
										}).catch(function() {});
								}, 1250);
							}
						} else if (window.pwToast) {
							window.pwToast((res && res.message) || "" + _kwlT("Switch failed") + "", "warn");
						}
					})
					.catch(function() {})
					.finally(function() { btn.disabled = false; });
			};

			function applyPathHealthDom(ph) {
				var strip = document.getElementById("pw_path_degraded_strip");
				var body = document.getElementById("pw_path_degraded_body");
				var healBtn = document.getElementById("pw_self_heal_btn");
				if (!strip || !body) return;
				if (!ph || !ph.degraded) {
					strip.style.display = "none";
					return;
				}
				var sig = String(ph.active_id || "") + "|" + String(ph.reason || "");
				if (degradedDismissedSig && degradedDismissedSig === sig) {
					strip.style.display = "none";
					return;
				}
				var steps = Array.isArray(ph.steps) ? ph.steps : [];
				var rail = ['<span class="pw-pill pw-pill-slate" style="font-size:11px;">🏠 ' + _kwlT("LAN") + '</span>'];
				steps.forEach(function(st) {
					var cls = st.state === "ok" ? "pw-pill-green" : (st.state === "failed" ? "pw-pill-red" : "pw-pill-slate");
					var ico = st.state === "ok" ? "✓ " : (st.state === "failed" ? "✕ " : (st.state === "blocked" ? "⏸ " : "• "));
					var rolePrefix = st.role === "unblocker" ? "" + _kwlT("Preproxy") + ": " : (st.role === "landing" ? "" + _kwlT("Landing") + ": " : "");
					var extra = (st.state === "ok" && st.ms) ? (" (" + st.ms + "ms)") : (st.state === "failed" ? " (" + _kwlT("Unreachable") + ")" : (st.state === "blocked" ? " (" + _kwlT("Blocked") + ")" : ""));
					rail.push('<span style="opacity:0.6;font-weight:700;">➔</span>');
					rail.push('<span class="pw-pill ' + cls + '" style="font-size:11px;">' + ico + escSubHtml(rolePrefix + (st.remark || st.id || "") + extra) + '</span>');
				});
				body.innerHTML = '<div><b>⚠ ' + _kwlT("Core Running · Outbound Degraded") + '</b>：' + escSubHtml(ph.reason || "" + _kwlT("Current outbound failed connectivity probe") + "") + '</div>'
					+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:5px;">' + rail.join(" ") + '</div>';
				if (ph.fastest_alt && ph.fastest_alt.region_changed && ph.fastest_alt.from_region && ph.fastest_alt.to_region) {
					body.insertAdjacentHTML("beforeend", '<div><span class="pw-pill pw-pill-amber" style="font-size:11px;">🌐 ' + _kwlT("Exit Region Change") + ': ' + escSubHtml(ph.fastest_alt.from_region + ' → ' + ph.fastest_alt.to_region) + '</span></div>');
				} else if (ph.fastest_alt && ph.fastest_alt.same_region && ph.fastest_alt.to_region) {
					body.insertAdjacentHTML("beforeend", '<div><span class="pw-pill pw-pill-green" style="font-size:11px;">✓ ' + _kwlT("Same-Region Standby Matched") + ' (' + escSubHtml(ph.fastest_alt.to_region) + ')</span></div>');
				}
				if (healBtn) {
					if (ph.fastest_alt && ph.fastest_alt.id) {
						healBtn.setAttribute("data-tid", ph.fastest_alt.id);
						healBtn.textContent = "⚡ " + _kwlT("Switch to Fastest") + " (" + (ph.fastest_alt.remark || ph.fastest_alt.id) + " · " + ph.fastest_alt.ms + "ms)";
						healBtn.style.display = "inline-flex";
					} else {
						healBtn.style.display = "none";
					}
				}
				strip.style.display = "block";
			}

			function renderPathHealthStrip(ph, isStarting) {
				lastPathHealth = (!isStarting && ph) ? ph : null;
				if (degradedHoldTimer) {
					clearTimeout(degradedHoldTimer);
					degradedHoldTimer = null;
				}
				if (isStarting || !ph || !ph.degraded) {
					// 1500ms visual anti-flicker hold only when clearing an already-shown strip vs immediate clear on stop
					var strip = document.getElementById("pw_path_degraded_strip");
					if (!window._pwGlobalEnabled || isStarting) {
						if (strip) strip.style.display = "none";
					} else if (strip && strip.style.display !== "none") {
						degradedHoldTimer = setTimeout(function() { applyPathHealthDom(lastPathHealth); }, 400);
					}
					return;
				}
				degradedHoldTimer = setTimeout(function() {
					applyPathHealthDom(lastPathHealth);
				}, 1500);
			}

			function renderSubQuotaCapsules(list) {
				var wrap = document.getElementById("pw_sub_quota_capsules");
				if (!wrap) return;
				if (!Array.isArray(list) || !list.length) {
					wrap.style.display = "none";
					return;
				}
				var html = '<span style="font-weight:700;opacity:0.78;font-size:11.5px;">📡 ' + _kwlT("Subscriptions") + ':</span>';
				list.slice(0, 6).forEach(function(s) {
					var hasPct = (typeof s.used_pct === "number" && isFinite(s.used_pct));
					var pct = hasPct ? Math.max(0, Math.min(100, Math.round(s.used_pct))) : null;
					var barCol = (pct !== null && pct >= 92) ? "#dc2626" : ((pct !== null && pct >= 80) ? "#d97706" : "#16a34a");
					var barHtml = (pct !== null)
						? ('<span style="display:inline-block;width:44px;height:5px;border-radius:999px;background:rgba(127,127,127,0.22);overflow:hidden;vertical-align:middle;"><span style="display:block;height:100%;width:' + pct + '%;background:' + barCol + ';border-radius:999px;"></span></span>')
						: '';
					var quotaTxt = s.rem_traffic
						? (escSubHtml(s.rem_traffic) + (s.total_traffic ? (" / " + escSubHtml(s.total_traffic)) : ""))
						: (pct !== null ? ((100 - pct) + "%") : "");
					var dayTxt = "";
					if (typeof s.days_left === "number") {
						var dCol = s.days_left < 0 ? "pw-pill-red" : (s.days_left <= 7 ? "pw-pill-amber" : "pw-pill-slate");
						dayTxt = ' <span class="pw-pill ' + dCol + '" style="font-size:10.5px;padding:0 5px;">'
							+ (s.days_left < 0 ? "" + _kwlT("Expired") + "" : (s.days_left + "d")) + '</span>';
					}
					var portalLink = s.portal_url
						? (' <a href="' + escSubHtml(s.portal_url) + '" target="_blank" rel="noopener noreferrer" style="text-decoration:none;font-size:11px;opacity:0.88;" title="' + _kwlT("Provider Portal / Official Website") + '">🌐↗</a>')
						: '';
					html += '<span style="display:inline-flex;align-items:center;gap:6px;padding:2px 9px;border-radius:999px;border:1px solid rgba(127,127,127,0.22);background:rgba(127,127,127,0.06);font-size:11.5px;">'
						+ '<a href="' + __KWL_C_global_status_0.V.url_node_list + '?tab=overview" style="color:inherit;text-decoration:none;font-weight:700;">' + escSubHtml(s.remark) + '</a>'
						+ barHtml
						+ (quotaTxt ? ('<span style="opacity:0.86;">' + quotaTxt + '</span>') : '')
						+ dayTxt
						+ portalLink
						+ '</span>';
				});
				wrap.innerHTML = html;
				wrap.style.display = "flex";
			}

			function renderSubQuotaAlerts(list) {
				var strip = document.getElementById("pw_sub_quota_strip");
				var box = document.getElementById("pw_sub_quota_items");
				if (!strip || !box) return;
				if (!Array.isArray(list) || !list.length) {
					activeSubAlertSigs = [];
					strip.style.display = "none";
					return;
				}
				var snooze = readSubAlertSnoozeMap();
				var now = Date.now();
				var visible = list.filter(function(it) {
					var sig = it && it.sig;
					return sig && !(snooze[sig] && snooze[sig] > now);
				});
				if (!visible.length) {
					activeSubAlertSigs = [];
					strip.style.display = "none";
					return;
				}
				activeSubAlertSigs = visible.map(function(it) { return it.sig; });
				var hasDanger = visible.some(function(it) { return it.level === "danger"; });
				strip.className = "alert-message " + (hasDanger ? "danger" : "warning") + " pw-inline-alert";
				var html = '<span style="font-weight:700;">' + (hasDanger ? "⛔ " : "⚠ ") + '' + _kwlT("Subscription Quota Alert") + ':</span>';
				visible.forEach(function(it) {
					var reasons = [];
					if (it.expired) {
						reasons.push("" + _kwlT("Expired") + "" + (it.expired_date ? (" (" + escSubHtml(it.expired_date) + ")") : ""));
					} else if (it.expiring) {
						var d = Number(it.days_left || 0);
						reasons.push(d <= 0 ? "" + _kwlT("Expires today") + "" : ("" + _kwlT("Expires in") + " " + d + " " + _kwlT("days") + ""));
					}
					if (it.exhausted) {
						reasons.push("" + _kwlT("Traffic exhausted") + "");
					} else if (it.low_quota) {
						var rp = (it.rem_pct != null) ? (it.rem_pct + "%") : "";
						var rt = it.rem_traffic ? (rp ? (rp + " / " + escSubHtml(it.rem_traffic)) : escSubHtml(it.rem_traffic)) : rp;
						reasons.push("" + _kwlT("Traffic remaining") + " " + rt);
					}
					var pillCls = (it.level === "danger") ? "pw-pill pw-pill-red" : "pw-pill pw-pill-amber";
					html += '<span class="' + pillCls + '" style="font-size:12px;padding:2px 9px;"><b>' + escSubHtml(it.remark) + '</b> · ' + reasons.join(" / ") + '</span>';
				});
				box.innerHTML = html;
				strip.style.display = "block";
			}

			var latestCoreInstance = "";
			var prevTelemetry = { instance: "", ts: 0, up: 0, down: 0 };
			var latestBackendFault = null;
			var latestConflictAlert = null;
			var latestTunDegraded = null;
			var latestServiceRunning = true;
			var latestLogbookIssues = 0;
			var _pwStartWaitSince = 0;
			var tunDegradedDismissedSig = "";
			var isReturnHomeActive = false;
			var probeStates = { aliyun: null, google: null, github: null };
			var lastRouterExit = null;

			function syncPrivacyMaskUI() {
				var masked = false;
				try { masked = (window.localStorage && localStorage.getItem("kwl_privacy_mask") === "1"); } catch (e) {}
				if (masked) document.documentElement.setAttribute("data-kwl-privacy", "1");
				else document.documentElement.removeAttribute("data-kwl-privacy");
				var btn = document.getElementById("pw_privacy_eye_btn");
				var ico = document.getElementById("pw_privacy_eye_ico");
				if (btn) btn.classList.toggle("is-masked", masked);
				if (ico) ico.textContent = masked ? "🙈" : "👁";
			}
			syncPrivacyMaskUI();

			window.pwTogglePrivacyMask = function() {
				var cur = document.documentElement.getAttribute("data-kwl-privacy") === "1";
				var next = !cur;
				try { if (window.localStorage) localStorage.setItem("kwl_privacy_mask", next ? "1" : "0"); } catch (e) {}
				syncPrivacyMaskUI();
				if (window.pwToast) {
					window.pwToast(next ? "" + _kwlT("Privacy mask enabled (IPs & addresses blurred; hover to peek)") + "" : "" + _kwlT("Privacy mask disabled") + "", "ok");
				}
			};

			function isManualProbeOnly() {
				try { return !!(window.localStorage && localStorage.getItem("kwl_manual_ext_probe") === "1"); } catch (e) { return false; }
			}

			function syncManualProbeUI() {
				var manualOnly = isManualProbeOnly();
				var btn = document.getElementById("pw_manual_probe_btn");
				var ico = document.getElementById("pw_manual_probe_ico");
				if (btn) btn.classList.toggle("is-masked", manualOnly);
				if (ico) ico.textContent = manualOnly ? "⏸" : "⚡";
				if (manualOnly) {
					var ipAddr = document.getElementById("pw_ip_addr");
					var flagImg = document.getElementById("pw_flag_img");
					var flagTxt = document.getElementById("pw_flag_txt");
					if (ipAddr && ipAddr.textContent === "" + _kwlT("Fetching exit IP...") + "") {
						ipAddr.textContent = "" + _kwlT("Click to probe exit IP") + "";
						if (flagImg && String(flagImg.getAttribute("src") || "").indexOf("loading.svg") !== -1) {
							flagImg.style.display = "none";
							if (flagTxt && !flagTxt.textContent) { flagTxt.textContent = "🌐"; flagTxt.style.display = "inline"; }
						}
					}
				}
			}
			syncManualProbeUI();

			window.pwToggleManualProbeMode = function() {
				var next = !isManualProbeOnly();
				try { if (window.localStorage) localStorage.setItem("kwl_manual_ext_probe", next ? "1" : "0"); } catch (e) {}
				if (next) {
					if (ipTimer) { clearTimeout(ipTimer); ipTimer = null; }
					clearLazyProbeTimers();
				}
				syncManualProbeUI();
				if (!next) {
					window.pwRefreshIp(true);
					runProbesStaggered();
				}
				if (window.pwToast) {
					window.pwToast(next
						? "" + _kwlT("Manual probe mode enabled (auto external GeoIP & latency probes paused on page load)") + ""
						: "" + _kwlT("Auto external probe mode restored") + "", "ok");
				}
			};
			var probeAlertDismissedSig = "";
			var lsData = null;
			var lsBusy = false;
			var lsToastTimer = null;


			var IP_PURITY_URL = '' + __KWL_C_global_status_0.V.url_ip_quality_probe + '';
			var purityBusy = false;

			function syncPurityMiniBadge(d) {
				var mini = document.getElementById("pw_ip_purity_mini");
				if (!mini) return;
				if (!d || typeof d.score !== "number") {
					mini.style.display = "none";
					mini.innerHTML = "";
					return;
				}
				var cls = d.level === "good" ? "pw-pill-green" : (d.level === "normal" ? "pw-pill-amber" : "pw-pill-red");
				mini.className = "pw-bare-btn pw-pill " + cls;
				var shortType = d.type_label || "";
				var warnMis = d.ip_mismatch ? " · ⚠ " + _kwlT("Split Exit") + "" : "";
				mini.textContent = "🛡 " + d.score + " · " + shortType + warnMis;
				mini.style.display = "inline-flex";
			}

			window.pwTogglePurityStrip = function() {
				var strip = document.getElementById("pw_purity_strip");
				if (!strip) return;
				if (strip.style.display !== "none") {
					strip.style.display = "none";
					return;
				}
				strip.style.display = "flex";
				window.pwRunPurityProbe(false);
			};

			window.pwRunPurityProbe = function(force) {
				if (purityBusy) return;
				var box = document.getElementById("pw_purity_items");
				var rbtn = document.getElementById("pw_purity_refresh_btn");
				if (!box) return;
				if (!window._pwGlobalEnabled) {
					var offMsg = "" + _kwlT("Turn on KWall main switch first to evaluate outbound IP purity.") + "";
					box.innerHTML = '<span style="opacity:0.78;">⚠ ' + escHtml(offMsg) + '</span>';
					if (window.pwToast) window.pwToast(offMsg, "warn");
					return;
				}
				purityBusy = true;
				if (rbtn) rbtn.disabled = true;
				box.innerHTML = '<span style="opacity:0.78;">🛡 ' + _kwlT("Evaluating outbound IP purity, network type & multi-source risk flags...") + '</span>';
				XHR.get(IP_PURITY_URL, force ? { force: "1" } : null, function(x, res) {
					purityBusy = false;
					if (rbtn) rbtn.disabled = false;
					if (!x || x.status !== 200 || !res || !res.ok || !res.data) {
						box.innerHTML = '<span class="pw-text-danger">⚠ ' + escHtml((res && res.message) || "" + _kwlT("Outbound IP purity lookup timed out or proxy tunnel is unreachable.") + "") + '</span>';
						return;
					}
					var d = res.data;
					syncPurityMiniBadge(d);
					var lvlCls = d.level === "good" ? "pw-pill-green" : (d.level === "normal" ? "pw-pill-amber" : "pw-pill-red");
					var typeCls = (d.ip_type === "residential" || d.ip_type === "mobile") ? "pw-pill-green" : (d.ip_type === "business" ? "pw-pill-blue" : "pw-pill-amber");
					var typeIco = d.ip_type === "residential" ? "🏠 " : (d.ip_type === "mobile" ? "📱 " : (d.ip_type === "business" ? "🏢 " : "🖥 "));
					var parts = [
						'<span style="font-weight:700;margin-right:2px;">🛡 ' + _kwlT("IP Purity") + ':</span>',
						'<span class="pw-pill ' + lvlCls + '" style="font-size:11.5px;font-weight:700;">' + escHtml(String(d.score)) + ' / 100 · ' + escHtml(d.level_label || "") + '</span>',
						'<span class="pw-pill ' + typeCls + '" style="font-size:11.5px;">' + typeIco + '<b>' + escHtml(d.type_label || "") + '</b></span>'
					];
					if (Array.isArray(d.flag_labels) && d.flag_labels.length > 0) {
						d.flag_labels.forEach(function(fl) {
							if (!fl || fl.key === "hosting") return;
							var fCls = fl.danger ? "pw-pill-red" : (fl.key === "warp" ? "pw-pill-blue" : "pw-pill-amber");
							parts.push('<span class="pw-pill ' + fCls + '" style="font-size:11.5px;">' + (fl.danger ? "⛔ " : "⚠ ") + escHtml(fl.label) + '</span>');
						});
					} else {
						parts.push('<span class="pw-pill pw-pill-green" style="font-size:11.5px;">✓ ' + _kwlT("Zero Abuse / Proxy Blacklist Flags") + '</span>');
					}
					if (d.ip_mismatch) {
						var cfNote = d.cf_ip ? (' (' + _kwlT("CF Edge") + ': <span class="pw-priv-blur">' + escHtml(d.cf_ip) + '</span>' + (d.cf_warp ? " · WARP" : "") + ')') : "";
						parts.push('<span class="pw-pill pw-pill-amber" style="font-size:11.5px;" title="' + _kwlT("Different target endpoints observe different outbound exit IPs (common with Cloudflare WARP or split-egress nodes)") + '">⚡ ' + _kwlT("Outbound IP Mismatch") + '' + cfNote + '</span>');
					}
					var asnMeta = [];
					if (d.ip) asnMeta.push(d.ip);
					if (d.asn) asnMeta.push(d.asn);
					if (d.org) asnMeta.push(d.org);
					if (asnMeta.length) {
						parts.push('<span style="font-size:11.5px;opacity:0.78;">(<span class="pw-priv-blur">' + escHtml(asnMeta.join(" · ")) + '</span>)</span>');
					}
					box.innerHTML = parts.join(" ");
				});
			};

			var UNLOCK_PROBE_URL = '' + __KWL_C_global_status_0.V.url_unlock_probe + '';
			var DIAG_EXPORT_URL = '' + __KWL_C_global_status_0.V.url_export_diagnostics + '';
			var unlockBusy = false;

			window.pwDownloadDiagFromBanner = function(btn) {
				if (btn) btn.disabled = true;
				fetch(DIAG_EXPORT_URL, { method: "POST" })
					.then(function(r) {
						if (!r.ok) throw new Error("" + _kwlT("Failed to generate diagnostics package!") + "");
						var fn = r.headers.get("X-Backup-Filename") || "kwall-diagnostics.tar.gz";
						return r.blob().then(function(b) { return { blob: b, fn: fn }; });
					})
					.then(function(res) {
						var u = window.URL.createObjectURL(res.blob);
						var a = document.createElement("a");
						a.href = u;
						a.download = res.fn;
						document.body.appendChild(a);
						a.click();
						a.remove();
						window.URL.revokeObjectURL(u);
					})
					.catch(function(e) { if (window.pwToast) window.pwToast(e.message, "warn"); else alert(e.message); })
					.finally(function() { if (btn) btn.disabled = false; });
			};

			window.pwToggleUnlockStrip = function() {
				var strip = document.getElementById("pw_unlock_strip");
				if (!strip) return;
				if (strip.style.display !== "none") {
					strip.style.display = "none";
					return;
				}
				strip.style.display = "flex";
				window.pwRunUnlockProbe(false);
			};

			var _purityRevalTimer = null;
			var _unlockRevalTimer = null;

			function pwInvalidateExitDependentStrips(delayMs) {
				var waitMs = (typeof delayMs === "number" && delayMs >= 800) ? delayMs : 1200;
				if (_purityRevalTimer) { clearTimeout(_purityRevalTimer); _purityRevalTimer = null; }
				if (_unlockRevalTimer) { clearTimeout(_unlockRevalTimer); _unlockRevalTimer = null; }
				syncPurityMiniBadge(null);

				var purStrip = document.getElementById("pw_purity_strip");
				var purItems = document.getElementById("pw_purity_items");
				if (purStrip && purStrip.style.display !== "none") {
					if (purItems) {
						purItems.style.opacity = "0.62";
						purItems.innerHTML = '<span>↻ ' + _kwlT("Outbound node switched · re-verifying IP purity...") + '</span>';
					}
					_purityRevalTimer = setTimeout(function() {
						_purityRevalTimer = null;
						if (purItems) purItems.style.opacity = "1";
						window.pwRunPurityProbe(true);
					}, waitMs);
				} else if (purItems) {
					purItems.innerHTML = "";
				}

				var ulStrip = document.getElementById("pw_unlock_strip");
				var ulItems = document.getElementById("pw_unlock_items");
				if (ulStrip && ulStrip.style.display !== "none") {
					if (ulItems) {
						ulItems.style.opacity = "0.62";
						ulItems.innerHTML = '<span>↻ ' + _kwlT("Outbound node switched · re-probing media & AI unlock...") + '</span>';
					}
					_unlockRevalTimer = setTimeout(function() {
						_unlockRevalTimer = null;
						if (ulItems) ulItems.style.opacity = "1";
						window.pwRunUnlockProbe(true);
					}, waitMs);
				} else if (ulItems) {
					ulItems.innerHTML = "";
				}
			}

			window.pwRunUnlockProbe = function(force, onlyServiceId) {
				if (unlockBusy) return;
				var box = document.getElementById("pw_unlock_items");
				var rbtn = document.getElementById("pw_unlock_refresh_btn");
				if (!box) return;
				box.style.opacity = "1";
				if (!window._pwGlobalEnabled) {
					var offMsg = "" + _kwlT("Turn on KWall main switch first to check streaming & AI unlock status.") + "";
					box.innerHTML = '<span style="opacity:0.78;">⚠ ' + escHtml(offMsg) + '</span>';
					if (force && window.pwToast) window.pwToast(offMsg, "warn");
					return;
				}
				unlockBusy = true;
				if (rbtn) rbtn.disabled = true;
				var singleId = (typeof onlyServiceId === "string" && onlyServiceId) ? onlyServiceId : "";
				if (singleId) {
					var targetBtn = box.querySelector('[data-ul-id="' + singleId + '"]');
					if (targetBtn) {
						targetBtn.style.opacity = "0.55";
						targetBtn.innerHTML = "<b>" + escHtml(targetBtn.getAttribute("data-ul-name") || singleId) + "</b> · ↻ " + _kwlT("Retesting...") + "";
					}
				} else {
					box.innerHTML = '<span style="opacity:0.78;">🎬 ' + _kwlT("Probing streaming & AI regional unlock status...") + '</span>';
				}
				var params = null;
				if (singleId) {
					params = { force: "1", only: singleId };
				} else if (force) {
					params = { force: "1" };
				}
				XHR.get(UNLOCK_PROBE_URL, params, function(x, res) {
					unlockBusy = false;
					if (rbtn) rbtn.disabled = false;
					if (!x || x.status !== 200 || !res || !res.ok || !Array.isArray(res.items)) {
						box.innerHTML = '<span class="pw-text-danger">' + escHtml((res && res.message) || "" + _kwlT("Unlock check failed") + "") + '</span>';
						return;
					}
					var chips = ['<span style="font-weight:700;margin-right:2px;">🎬 ' + _kwlT("Media & AI Unlock") + ':</span>'];
					res.items.forEach(function(it) {
						var cls = it.state === "yes" ? "pw-pill-green" : (it.state === "partial" ? "pw-pill-amber" : (it.state === "no" ? "pw-pill-red" : "pw-pill-slate"));
						var msNum = (typeof it.ms === "number" && it.ms > 0) ? Math.round(it.ms) : 0;
						var tipParts = [];
						if (it.tip) tipParts.push(it.tip);
						if (msNum > 0) tipParts.push("" + _kwlT("HTTP request latency, for reference only") + ": " + msNum + " ms");
						tipParts.push("" + _kwlT("Click to retest this single service") + "");
						var tipStr = tipParts.join("\n");
						var msHtml = msNum > 0 ? (' <span style="opacity:0.76;font-weight:500;font-variant-numeric:tabular-nums;">· ' + msNum + 'ms</span>') : '';
						var sid = String(it.id || "");
						chips.push('<button type="button" class="pw-bare-btn pw-pill pw-ul-pill-btn ' + cls + '" data-ul-id="' + escHtml(sid) + '" data-ul-name="' + escHtml(it.name || sid) + '" onclick="pwRunUnlockProbe(true, this.getAttribute(\'data-ul-id\'))" title="' + escHtml(tipStr) + '" style="font-size:11.5px;"><b>' + escHtml(it.name) + '</b> · ' + escHtml(it.label) + msHtml + '</button>');
					});
					box.innerHTML = chips.join(" ");
				});
			};

			var CHAIN_INFO_URL = '' + __KWL_C_global_status_0.V.url_entry_exit_chain_info + '';
			var LOG_DIAG_TRACE_URL = '' + __KWL_C_global_status_0.V.url_log + '?type=diag&autorun=entry_trace';
			var _lastChainSnapshotText = "";

			window.pwCopyChainText = function(val, label, btn) {
				var txt = String(val || "").trim();
				if (!txt) return;
				var done = function() {
					if (window.pwToast) window.pwToast("📋 " + _kwlT("Copied") + ": " + (label || txt), "ok");
					if (btn && !btn._pwCopyTimer) {
						var orig = btn.textContent;
						btn.textContent = "✓ " + _kwlT("Copied") + "";
						btn._pwCopyTimer = setTimeout(function() {
							btn.textContent = orig;
							btn._pwCopyTimer = null;
						}, 1400);
					}
				};
				var fallbackCopy = function() {
					var ta = document.createElement("textarea");
					ta.value = txt;
					ta.setAttribute("readonly", "");
					ta.style.cssText = "position:fixed;top:0;left:-9999px;opacity:0;";
					document.body.appendChild(ta);
					ta.focus();
					ta.select();
					try { ta.setSelectionRange(0, ta.value.length); } catch (e) {}
					var ok = false;
					try { ok = document.execCommand("copy"); } catch (e) {}
					ta.remove();
					if (ok) done();
				};
				if (navigator.clipboard && navigator.clipboard.writeText) {
					navigator.clipboard.writeText(txt).then(done).catch(fallbackCopy);
				} else {
					fallbackCopy();
				}
			};

			window.pwCopyChainSummary = function(btn) {
				window.pwCopyChainText(_lastChainSnapshotText, "" + _kwlT("Copy Summary") + "", btn);
			};

			window.pwCloseIpChainModal = function() {
				var m = document.getElementById("pw_ip_chain_modal");
				if (m) m.style.display = "none";
			};

			document.addEventListener("keydown", function(ev) {
				if (ev.key === "Escape") {
					var m = document.getElementById("pw_ip_chain_modal");
					if (m && m.style.display === "flex") pwCloseIpChainModal();
				}
			});

			
			window.pwSetGeoProviderPref = function(prov) {
				prov = prov || "auto";
				try { if (window.localStorage) localStorage.setItem("kwl_geo_provider", prov); } catch (e) {}
				window.pwLoadDualStackExitMatrix(prov);
				window.pwRefreshIp(true);
			};

			window.pwLoadDualStackExitMatrix = function(provOverride) {
				var mount = document.getElementById("pw_dualstack_matrix_mount");
				var dsUrl = __KWL_C_global_status_0.V.url_dual_stack_exit_probe;
				if (!mount || !dsUrl) return;
				var prov = provOverride || "auto";
				try { if (!provOverride && window.localStorage) prov = localStorage.getItem("kwl_geo_provider") || "auto"; } catch (e) {}
				var provs = [
					{ k: "auto", lbl: "Auto" },
					{ k: "ipsb", lbl: "ip.sb" },
					{ k: "cf", lbl: "Cloudflare" },
					{ k: "ipwho", lbl: "ipwho.is" },
					{ k: "ipapi", lbl: "ip-api" }
				];
				var pBar = provs.map(function(p) {
					var on = (prov === p.k);
					return '<button type="button" class="pw-bare-btn pw-pill ' + (on ? 'pw-pill-blue' : 'pw-pill-slate') + '" style="font-size:10.5px;cursor:pointer;padding:1px 7px;" onclick="pwSetGeoProviderPref(\'' + p.k + '\')">' + p.lbl + '</button>';
				}).join(" ");
				mount.innerHTML = '<div style="margin-top:12px;padding-top:10px;border-top:1px dashed var(--pw-sub-border,rgba(127,127,127,0.24));">'
					+ '<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:6px;margin-bottom:8px;">'
					+ '<span style="font-weight:700;font-size:12.5px;">⚖ ' + _kwlT("Physical WAN ↔ Proxy Dual-Stack (IPv4 / IPv6) Matrix") + '</span>'
					+ '<span style="display:inline-flex;flex-wrap:wrap;gap:4px;">' + pBar + '</span></div>'
					+ '<div style="padding:8px 4px;opacity:0.75;font-size:12px;">⏳ ' + _kwlT("Probing dual-stack direct WAN & proxy exit in parallel...") + '</div></div>';

				XHR.get(dsUrl, { provider: prov, t: String(Date.now()) }, function(x, d) {
					if (!document.getElementById("pw_dualstack_matrix_mount")) return;
					if (!x || x.status !== 200 || !d || !d.ok) {
						mount.innerHTML = '';
						return;
					}
					function fmtCell(title, rec, emptyHint) {
						rec = rec || {};
						var ip = rec.ip || "";
						var loc = [rec.country, rec.isp].filter(Boolean).join(" · ");
						var fl = (rec.has_flag && rec.flag) ? ('<img src="' + _ASSETS + 'flags/' + escHtml(rec.flag) + '.svg" style="width:15px;height:11px;border-radius:2px;vertical-align:-1px;margin-right:4px;" alt="" />') : '';
						var provTag = rec.provider ? (' <span style="font-size:10px;opacity:0.62;">(' + escHtml(rec.provider) + ')</span>') : '';
						return '<div style="padding:8px 10px;border-radius:7px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.22));background:var(--pw-sub-surface,rgba(127,127,127,0.04));">'
							+ '<div style="font-size:11px;opacity:0.74;margin-bottom:3px;">' + escHtml(title) + provTag + '</div>'
							+ (ip
								? ('<div style="font-weight:700;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:12px;word-break:break-all;" class="pw-priv-blur">' + escHtml(ip) + '</div>'
									+ '<div style="font-size:11px;opacity:0.84;margin-top:2px;">' + fl + escHtml(loc || rec.cc || "-") + '</div>')
								: ('<div style="font-size:11.5px;opacity:0.66;">' + escHtml(emptyHint) + '</div>'))
							+ '</div>';
					}
					var v6Badge = "";
					if (d.ipv6_verdict === "direct_bypass") {
						v6Badge = '<span class="pw-pill pw-pill-red" style="font-size:11px;">⛔ ' + _kwlT("IPv6 Direct Bypass Detected (Matches Physical WAN IPv6)") + '</span>';
					} else if (d.ipv6_verdict === "proxied") {
						v6Badge = '<span class="pw-pill pw-pill-green" style="font-size:11px;">✓ ' + _kwlT("Dual-Stack Protected (IPv6 Routed via Proxy)") + '</span>';
					} else if (d.ipv6_verdict === "blocked_safe") {
						v6Badge = '<span class="pw-pill pw-pill-green" style="font-size:11px;">🛡 ' + _kwlT("Proxy IPv6 Blocked · Safe IPv4 Tunnel Fallback (Zero Leak)") + '</span>';
					} else {
						v6Badge = '<span class="pw-pill pw-pill-slate" style="font-size:11px;">• ' + _kwlT("No Global IPv6 Assigned on WAN (Zero IPv6 Leak Risk)") + '</span>';
					}
					mount.innerHTML = '<div style="margin-top:12px;padding-top:10px;border-top:1px dashed var(--pw-sub-border,rgba(127,127,127,0.24));">'
						+ '<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:6px;margin-bottom:7px;">'
						+ '<span style="font-weight:700;font-size:12.5px;">⚖ ' + _kwlT("Physical WAN ↔ Proxy Dual-Stack (IPv4 / IPv6) Matrix") + '</span>'
						+ '<span style="display:inline-flex;flex-wrap:wrap;gap:4px;">' + pBar + '</span></div>'
						+ '<div style="margin-bottom:7px;">' + v6Badge + '</div>'
						+ '<div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(210px,1fr));gap:8px;">'
						+ fmtCell("🏠 " + _kwlT("Physical WAN IPv4"), d.direct_v4, _kwlT("Unreachable"))
						+ fmtCell("🚀 " + _kwlT("Proxy Exit IPv4"), d.proxy_v4, d.service_running ? _kwlT("Unreachable") : _kwlT("Proxy Stopped"))
						+ fmtCell("🏠 " + _kwlT("Physical WAN IPv6"), d.direct_v6, d.has_global_ipv6 ? _kwlT("No IPv6 Connectivity") : _kwlT("WAN IPv6 Not Enabled"))
						+ fmtCell("🚀 " + _kwlT("Proxy Exit IPv6"), d.proxy_v6, d.service_running ? _kwlT("IPv6 Disabled on Outbound (Safe)") : _kwlT("Proxy Stopped"))
						+ '</div></div>';
				});
			};

			window.pwRepairDegradedRulesets = function(btn) {
				var u = __KWL_C_global_status_0.V.url_repair_degraded_rulesets;
				if (!u) return;
				if (btn) btn.disabled = true;
				fetch(u, { method: "POST" })
					.then(function(r) { return r.json(); })
					.then(function(res) {
						if (btn) btn.disabled = false;
						if (res && res.ok) {
							if (window.pwToast) window.pwToast("🔄 " + (res.message || _kwlT("Rule-sets refreshed")), "ok");
							var st = document.getElementById("pw_ruleset_degraded_strip");
							if (st && res.remaining_failed === 0) st.style.display = "none";
							setTimeout(pwRunIndexStatusPoll, 1800);
						}
					})
					.catch(function() { if (btn) btn.disabled = false; });
			};

			window.pwOpenIpChainModal = function(ev, forceRefresh) {
				if (ev && ev.stopPropagation) ev.stopPropagation();
				var modal = document.getElementById("pw_ip_chain_modal");
				var body = document.getElementById("pw_chain_modal_body");
				var archPill = document.getElementById("pw_chain_arch_pill");
				if (!modal || !body) return;
				modal.style.display = "flex";
				if (archPill) archPill.style.display = "none";
				body.innerHTML = '<div style="padding:14px 4px;opacity:0.78;">⏳ ' + _kwlT("Resolving first-hop physical entry IP (via direct domestic DNS) and live outbound exit IP...") + '</div>';
				XHR.get(CHAIN_INFO_URL, forceRefresh ? { t: String(Date.now()) } : null, function(x, res) {
					if (!x || x.status !== 200 || !res || !res.ok) {
						body.innerHTML = '<div class="alert-message warning pw-inline-alert"><div class="pw-alert-body">⚠ ' + _kwlT("Failed to inspect entry/exit chain.") + '</div></div>';
						return;
					}
					if (archPill) {
						var aCls = res.arch_mode === "chain" ? "pw-pill-purple" : (res.arch_mode === "relay" ? "pw-pill-green" : (res.arch_mode === "single" ? "pw-pill-blue" : "pw-pill-slate"));
						archPill.className = "pw-pill " + aCls;
						archPill.textContent = res.arch_label || "";
						archPill.style.display = res.arch_label ? "inline-flex" : "none";
					}
					var hops = Array.isArray(res.hops) ? res.hops : [];
					var entry = res.entry || {};
					var eGeo = entry.geo || {};
					var xGeo = res.exit || {};

					// Visual Hop Flow Pipeline
					var pipeParts = ['<span class="pw-pill pw-pill-slate" style="font-size:11.5px;">🏠 ' + _kwlT("Router WAN") + '</span>'];
					if (Array.isArray(res.via_groups) && res.via_groups.length > 0) {
						pipeParts.push('<span style="opacity:0.5;">→</span><span class="pw-pill pw-pill-slate" style="font-size:11px;">' + escHtml(res.via_groups.join(" › ")) + '</span>');
					}
					hops.forEach(function(h, idx) {
						var hCls = (idx === 0) ? "pw-pill-blue" : "pw-pill-purple";
						pipeParts.push('<span style="opacity:0.5;">→</span><span class="pw-pill ' + hCls + '" style="font-size:11.5px;"><b>' + escHtml(h.remarks || h.id) + '</b> · ' + escHtml(h.protocol || "") + '</span>');
					});
					if (xGeo && xGeo.ip) {
						pipeParts.push('<span style="opacity:0.5;">→</span><span class="pw-pill pw-pill-green" style="font-size:11.5px;">🌐 ' + _kwlT("Target Websites") + '</span>');
					}
					var html = '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;padding:9px 11px;border-radius:8px;background:var(--pw-sub-surface,rgba(127,127,127,0.06));border:1px dashed var(--pw-sub-border,rgba(127,127,127,0.24));">' + pipeParts.join("") + '</div>';

					var eLoc = [eGeo.country, eGeo.region || eGeo.city].filter(function(v) { return v && v !== "Unknown"; }).join(" · ") || "--";
					var eIsp = [eGeo.asn, eGeo.isp].filter(Boolean).join(" · ") || "--";
					var eHostPort = entry.host ? (entry.host + (entry.port ? (":" + entry.port) : "")) : "--";
					var eFlagHtml = (eGeo.has_flag && eGeo.flag) ? ('<img src="' + _ASSETS + 'flags/' + escHtml(eGeo.flag) + '.svg" style="width:16px;height:12px;border-radius:2px;vertical-align:-1px;margin-right:5px;" alt="" />') : '';

					var xLoc = (xGeo && xGeo.country && xGeo.country !== "Unknown") ? xGeo.country : "--";
					var xIsp = (xGeo && xGeo.isp) ? xGeo.isp : "--";
					var xIp = (xGeo && xGeo.ip) ? xGeo.ip : "";
					var xFlagHtml = (xGeo && xGeo.has_flag && xGeo.flag) ? ('<img src="' + _ASSETS + 'flags/' + escHtml(xGeo.flag) + '.svg" style="width:16px;height:12px;border-radius:2px;vertical-align:-1px;margin-right:5px;" alt="" />') : '';

					html += '<div class="pw-chain-grid">';
					// Card 1: Physical First-Hop Entry
					html += '<div class="pw-chain-hop-box">'
						+ '<div style="display:flex;align-items:center;justify-content:space-between;gap:6px;">'
						+ '<span style="font-weight:700;font-size:13px;">📡 ' + _kwlT("First-Hop Entry Server") + '</span>'
						+ '<span class="pw-pill pw-pill-blue" style="font-size:10.5px;">' + escHtml(entry.dns_mode === "direct_dns" ? "" + _kwlT("Direct DNS Resolved") + "" : "" + _kwlT("Direct IP") + "") + '</span>'
						+ '</div>'
						+ '<div class="pw-chain-kv"><span class="pw-chain-kv-lbl">' + _kwlT("Entry Node") + '</span><span class="pw-chain-kv-val" style="font-family:inherit;font-weight:600;">' + escHtml(entry.remarks || "--") + (entry.protocol ? (' <span style="opacity:0.68;">(' + escHtml(entry.protocol) + ')</span>') : '') + '</span></div>'
						+ '<div class="pw-chain-kv"><span class="pw-chain-kv-lbl">' + _kwlT("Server Host") + '</span><span class="pw-chain-kv-val"><span class="pw-chain-copy-wrap"><span class="pw-priv-blur" title="' + escHtml(eHostPort) + '">' + escHtml(eHostPort) + '</span>' + (entry.host ? ('<button type="button" class="pw-bare-btn" style="cursor:pointer;opacity:0.75;padding:0 3px;" data-cp="' + escHtml(eHostPort) + '" onclick="pwCopyChainText(this.getAttribute(\'data-cp\'), \'Entry Host\')" title="' + _kwlT("Copy") + '">📋</button>') : '') + '</span></span></div>'
						+ '<div class="pw-chain-kv"><span class="pw-chain-kv-lbl">' + _kwlT("Entry IP") + '</span><span class="pw-chain-kv-val" style="font-weight:700;">' + (entry.ip ? ('<span class="pw-chain-copy-wrap"><span class="pw-priv-blur">' + escHtml(entry.ip) + '</span><button type="button" class="pw-bare-btn" style="cursor:pointer;opacity:0.75;padding:0 3px;" data-cp="' + escHtml(entry.ip) + '" onclick="pwCopyChainText(this.getAttribute(\'data-cp\'), \'Entry IP\')" title="' + _kwlT("Copy") + '">📋</button></span>') : '--') + '</span></div>'
						+ '<div class="pw-chain-kv"><span class="pw-chain-kv-lbl">' + _kwlT("Entry Region") + '</span><span class="pw-chain-kv-val" style="font-family:inherit;">' + eFlagHtml + escHtml(eLoc) + '</span></div>'
						+ '<div class="pw-chain-kv"><span class="pw-chain-kv-lbl">' + _kwlT("Entry ASN / ISP") + '</span><span class="pw-chain-kv-val" style="font-family:inherit;"><span class="pw-priv-blur">' + escHtml(eIsp) + '</span></span></div>'
						+ (entry.iface ? ('<div class="pw-chain-kv"><span class="pw-chain-kv-lbl">' + _kwlT("Bound Interface") + '</span><span class="pw-chain-kv-val">' + escHtml(entry.iface) + '</span></div>') : '')
						+ '</div>';

					// Card 2: Final Public Exit
					html += '<div class="pw-chain-hop-box">'
						+ '<div style="display:flex;align-items:center;justify-content:space-between;gap:6px;">'
						+ '<span style="font-weight:700;font-size:13px;">🌍 ' + _kwlT("Final Public Exit") + '</span>'
						+ '<span class="pw-pill ' + (xIp ? 'pw-pill-green' : 'pw-pill-slate') + '" style="font-size:10.5px;">' + escHtml(xIp ? "" + _kwlT("Live Tunnel Verified") + "" : "" + _kwlT("Service Stopped") + "") + '</span>'
						+ '</div>'
						+ '<div class="pw-chain-kv"><span class="pw-chain-kv-lbl">' + _kwlT("Landing Hop") + '</span><span class="pw-chain-kv-val" style="font-family:inherit;font-weight:600;">' + escHtml(hops.length ? (hops[hops.length - 1].remarks || "--") : "--") + '</span></div>'
						+ '<div class="pw-chain-kv"><span class="pw-chain-kv-lbl">' + _kwlT("Public Exit IP") + '</span><span class="pw-chain-kv-val" style="font-weight:700;">' + (xIp ? ('<span class="pw-chain-copy-wrap"><span class="pw-priv-blur">' + escHtml(xIp) + '</span><button type="button" class="pw-bare-btn" style="cursor:pointer;opacity:0.75;padding:0 3px;" data-cp="' + escHtml(xIp) + '" onclick="pwCopyChainText(this.getAttribute(\'data-cp\'), \'Exit IP\')" title="' + _kwlT("Copy") + '">📋</button></span>') : '--') + '</span></div>'
						+ '<div class="pw-chain-kv"><span class="pw-chain-kv-lbl">' + _kwlT("Exit Country") + '</span><span class="pw-chain-kv-val" style="font-family:inherit;">' + xFlagHtml + escHtml(xLoc) + '</span></div>'
						+ '<div class="pw-chain-kv"><span class="pw-chain-kv-lbl">' + _kwlT("Exit ISP") + '</span><span class="pw-chain-kv-val" style="font-family:inherit;"><span class="pw-priv-blur">' + escHtml(xIsp) + '</span></span></div>'
						+ '<div class="pw-chain-kv"><span class="pw-chain-kv-lbl">' + _kwlT("Topology") + '</span><span class="pw-chain-kv-val" style="font-family:inherit;">' + escHtml(res.arch_label || "--") + '</span></div>'
						+ '</div>';
					html += '</div>';

					_lastChainSnapshotText = [
						"Topology: " + (res.arch_label || "--"),
						"Entry: " + (entry.remarks || "--") + " (" + (entry.ip || "--") + " · " + eLoc + " · " + eIsp + ")",
						"Exit: " + (hops.length ? hops[hops.length - 1].remarks : "--") + " (" + (xIp || "--") + " · " + xLoc + " · " + xIsp + ")"
					].join(" | ");
					window._lastChainSnapshotText = _lastChainSnapshotText;

					html += '<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px;margin-top:13px;padding-top:10px;border-top:1px dashed var(--pw-sub-border,rgba(127,127,127,0.22));">'
						+ '<div style="display:inline-flex;flex-wrap:wrap;gap:6px;">'
						+ '<a class="btn cbi-button cbi-button-action" style="margin:0 !important;text-decoration:none;font-size:12px;padding:3px 11px;" href="' + LOG_DIAG_TRACE_URL + '">🛣 ' + _kwlT("Trace Entry Route (MTR Snapshot)") + ' →</a>'
						+ '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;font-size:12px;padding:3px 10px;" onclick="pwCopyChainSummary(this)">📋 ' + _kwlT("Copy Summary") + '</button>'
						+ '</div>'
						+ '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;font-size:12px;padding:3px 10px;" onclick="pwOpenIpChainModal(event, true)">↻ ' + _kwlT("Refresh") + '</button>'
						+ '</div>';
					html = html.replace('<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px;margin-top:13px;', '<div id="pw_dualstack_matrix_mount"></div><div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px;margin-top:13px;');
					body.innerHTML = html;
					window.pwLoadDualStackExitMatrix();
				});
			};

			function syncFaultBanner() {
				var box = document.getElementById("pw_fault_alert_box");
				if (!box) return;
				var tEl = document.getElementById("pw_fault_alert_title");
				var aEl = document.getElementById("pw_fault_alert_advice");
				var swBtn = document.getElementById("pw_fault_switch_btn");
				var lbBtn = document.getElementById("pw_fault_logbook_btn");
				var dgBtn = document.getElementById("pw_fault_diag_btn");
				var exBtn = document.getElementById("pw_fault_export_btn");
				var dmBtn = document.getElementById("pw_fault_dismiss_btn");
				if (box) box.className = "alert-message warning pw-inline-alert";
				if (lbBtn) lbBtn.style.display = (latestLogbookIssues > 0) ? "" : "none";
				if (dgBtn) dgBtn.style.display = "";
				if (svcStarting || !window._pwGlobalEnabled) {
					box.style.display = "none";
					return;
				}
				if (latestBackendFault && latestBackendFault.code) {
					var isCfgRej = (latestBackendFault.code === "KW-CFG-REJECTED");
					if (tEl) tEl.textContent = "[" + latestBackendFault.code + "] " + (latestBackendFault.title || "");
					if (aEl) aEl.textContent = latestBackendFault.advice || "";
					if (swBtn) swBtn.style.display = isCfgRej ? "" : "none";
					if (lbBtn) lbBtn.style.display = "";
					if (exBtn) exBtn.style.display = "";
					if (dmBtn) {
						dmBtn.style.display = isCfgRej ? "" : "none";
						if (isCfgRej) dmBtn.setAttribute("data-kind", "cfg_rejected");
						else dmBtn.removeAttribute("data-kind");
					}
					box.style.display = "";
					return;
				}
				if (!latestServiceRunning) {
					if (tEl) tEl.textContent = "⚠ " + _kwlT("Main Switch Enabled · Core Service Not Running") + "";
					if (aEl) aEl.textContent = (window.pwDecodePcdata || String)("" + _kwlT("Global proxy switch is ON, but Sing-Box is not running (stopped manually, rejected config, or missing valid node). Open Event Logbook or Click Save & Apply to restart.") + "");
					if (swBtn) swBtn.style.display = "";
					if (lbBtn) lbBtn.style.display = "";
					if (exBtn) exBtn.style.display = "";
					if (dmBtn) dmBtn.style.display = "none";
					box.style.display = "";
					return;
				}
				if (latestConflictAlert && latestConflictAlert.plugin) {
					box.className = "alert-message warning pw-inline-alert";
					if (tEl) tEl.textContent = "[KW-CONF-CONFLICT] " + (latestConflictAlert.title || ("" + _kwlT("Concurrent Proxy Conflict Detected") + ": " + latestConflictAlert.plugin));
					if (aEl) aEl.textContent = latestConflictAlert.advice || "";
					if (swBtn) swBtn.style.display = "none";
					if (exBtn) exBtn.style.display = "none";
					if (dmBtn) dmBtn.style.display = "none";
					box.style.display = "";
					return;
				}
				var anyBusy = (probeStates.aliyun === "busy" || probeStates.google === "busy" || probeStates.github === "busy");
				if (anyBusy || !probeStates.aliyun || !probeStates.google || !probeStates.github) {
					if (probeStates.google === "ok" || probeStates.github === "ok") {
						if (!latestTunDegraded) {
							box.style.display = "none";
						}
					}
					return;
				}
				var curSig = (lastSvcSig || "") + "|" + probeStates.aliyun + "|" + probeStates.google + "|" + probeStates.github;
				if (probeStates.aliyun === "ok" && probeStates.google === "timeout" && probeStates.github === "timeout" && !isReturnHomeActive) {
					if (probeAlertDismissedSig === curSig) { box.style.display = "none"; return; }
					if (tEl) tEl.textContent = "" + _kwlT("Domestic Direct OK · Overseas Proxy Timed Out") + "";
					if (aEl) aEl.textContent = (window.pwDecodePcdata || String)("" + _kwlT("Broadband & domestic routing are healthy, but both Google and GitHub probes timed out through the current proxy outbound. Switch active node or run 1-click self-check.") + "");
					if (swBtn) swBtn.style.display = "";
					if (exBtn) exBtn.style.display = "none";
					if (dmBtn) dmBtn.style.display = "";
					box.style.display = "";
					return;
				}
				if (probeStates.aliyun === "timeout" && probeStates.google === "timeout" && probeStates.github === "timeout") {
					if (probeAlertDismissedSig === curSig) { box.style.display = "none"; return; }
					if (tEl) tEl.textContent = (window.pwDecodePcdata || String)("" + _kwlT("Both Domestic & Overseas Connectivity Timed Out") + "");
					if (aEl) aEl.textContent = "" + _kwlT("All HTTP probes timed out. Check upstream WAN / PPPoE broadband connectivity or local DNS port conflicts first.") + "";
					if (swBtn) swBtn.style.display = "none";
					if (exBtn) exBtn.style.display = "";
					if (dmBtn) dmBtn.style.display = "";
					box.className = "alert-message warning pw-inline-alert";
					box.style.display = "";
					return;
				}
				if (latestTunDegraded && latestTunDegraded.reason) {
					var tunSig = (latestTunDegraded.configured || "tun") + "|" + latestTunDegraded.reason;
					if (tunDegradedDismissedSig !== tunSig) {
						box.className = "alert-message notice pw-inline-alert";
						if (tEl) tEl.textContent = "ℹ " + _kwlT("TUN Engine Degraded to Standard Redirect/TProxy Mode") + "";
						if (aEl) {
							aEl.textContent = (latestTunDegraded.reason === "missing_tun")
								? "" + _kwlT("TUN mode is configured, but /dev/net/tun is missing on this system (install kmod-tun). KWall automatically fell back to Standard nftables mode so internet access continues uninterrupted.") + ""
								: (window.pwDecodePcdata || String)("" + _kwlT("TUN mode requires a Sing-Box active core (>= 1.14.0). KWall automatically fell back to Standard nftables mode for the current outbound node.") + "");
						}
						if (swBtn) swBtn.style.display = "none";
						if (dgBtn) dgBtn.style.display = "none";
						if (exBtn) exBtn.style.display = "none";
						if (dmBtn) {
							dmBtn.style.display = "";
							dmBtn.setAttribute("data-kind", "tun");
						}
						box.style.display = "";
						return;
					}
				}
				if (dmBtn) dmBtn.removeAttribute("data-kind");
				box.className = "alert-message warning pw-inline-alert";
				box.style.display = "none";
			}

			window.pwDismissProbeAlert = function() {
				var dmBtn = document.getElementById("pw_fault_dismiss_btn");
				if (dmBtn && dmBtn.getAttribute("data-kind") === "cfg_rejected") {
					latestBackendFault = null;
					dmBtn.removeAttribute("data-kind");
					fetch(DISMISS_CFG_REJECTED_URL, { method: "POST" }).catch(function() {});
				} else if (dmBtn && dmBtn.getAttribute("data-kind") === "tun" && latestTunDegraded) {
					tunDegradedDismissedSig = (latestTunDegraded.configured || "tun") + "|" + (latestTunDegraded.reason || "");
				} else {
					probeAlertDismissedSig = (lastSvcSig || "") + "|" + probeStates.aliyun + "|" + probeStates.google + "|" + probeStates.github;
				}
				syncFaultBanner();
			};

			window.pwOpenLiveSwitchFromAlert = function() {
				var lsBox = document.getElementById("_pw_liveswitch_box");
				if (lsBox && lsBox.style.display === "none" && typeof window.pwToggleLiveSwitch === "function") {
					window.pwToggleLiveSwitch();
				}
				if (lsBox) {
					try { lsBox.scrollIntoView({ behavior: "smooth", block: "nearest" }); } catch(e) {}
				}
			};

			function renderFaultAlert(alertObj, isStarting) {
				latestBackendFault = (!isStarting && alertObj && alertObj.code) ? alertObj : null;
				syncFaultBanner();
			}

			window._pwGlobalEnabled = (__KWL_C_global_status_0.R.init_enabled);

			var escHtml = window.kwlEscHtml || function(str) { return String(str == null ? "" : str).replace(/[&<>"']/g, function(c) { return ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]; }); };

			window.pwSyncNodeListValue = function(cbid, newKey, newLabel) {
				if (!cbid) return;
				var sel = document.getElementById(cbid);
				if (sel) {
					sel.innerHTML = "";
					var opt = document.createElement("option");
					opt.value = newKey || "";
					opt.selected = true;
					opt.textContent = "placeholder";
					sel.appendChild(opt);
					sel.value = newKey || "";
				}
				var dd = window.lv_dropdown_data && window.lv_dropdown_data[cbid];
				var resolvedLabel = newLabel || "";
				if (dd) {
					if (!resolvedLabel) {
						(dd.ungrouped || []).forEach(function(it) {
							if (it.key === newKey) resolvedLabel = it.label;
						});
						if (!resolvedLabel && window.lv_groups_pool && window.lv_groups_pool[dd.appname]) {
							var pool = window.lv_groups_pool[dd.appname];
							(dd.group_refs || []).forEach(function(ref) {
								(pool[ref] || []).forEach(function(it) {
									if (it.key === newKey) resolvedLabel = it.label;
								});
							});
						}
					}
					dd.current_key = newKey;
					if (resolvedLabel) dd.current_label = resolvedLabel;
				}
				var lbl = document.getElementById(cbid + ".label");
				if (lbl && resolvedLabel) {
					lbl.title = resolvedLabel;
					lbl.textContent = (typeof lv_ellipsisByWidth === "function") ? lv_ellipsisByWidth(cbid, resolvedLabel) : resolvedLabel;
				}
				var listBox = document.getElementById(cbid + ".list");
				if (listBox) {
					listBox.querySelectorAll("li[data-key]").forEach(function(li) {
						li.classList.toggle("is-selected", li.getAttribute("data-key") === newKey);
					});
				}
				if (sel) {
					try {
						sel._pwSyncing = true;
						sel.dispatchEvent(new Event("change", { bubbles: true }));
					} catch (e) {}
					sel._pwSyncing = false;
				}
			};

			function syncLuciUnsavedIndicator(res) {
				if (res && typeof res.uci_changes_count === "number" && window.L && L.ui && L.ui.changes && typeof L.ui.changes.setIndicator === "function") {
					try { L.ui.changes.setIndicator(res.uci_changes_count); } catch (e) {}
				}
			}

			function syncGlobalNodeDropdownInDom(newKey, newLabel) {
				var cands = document.querySelectorAll('select[id^="cbid.' + APPNAME + '."][id$=".node"]');
				for (var i = 0; i < cands.length; i++) {
					var id = cands[i].id;
					if (id.indexOf(".@global[0].node") !== -1 || id === "cbid." + APPNAME + ".global.node" || /^cbid\.[^.]+\.cfg[0-9a-f]+\.node$/i.test(id)) {
						var secBox = cands[i].closest(".cbi-section-node");
						if (!secBox || (secBox.id && secBox.id.indexOf("socks") === -1 && secBox.id.indexOf("simple_shunt_rule") === -1)) {
							window.pwSyncNodeListValue(id, newKey, newLabel);
							break;
						}
					}
				}
			}

			function showLsToast(msg, isWarn) {
				var t = document.getElementById("pw_ls_toast");
				if (!t) return;
				t.textContent = msg;
				t.style.display = "inline-flex";
				t.style.background = isWarn ? "rgba(217, 119, 6, 0.16)" : "";
				t.style.color = isWarn ? "#b45309" : "";
				if (lsToastTimer) clearTimeout(lsToastTimer);
				lsToastTimer = setTimeout(function() {
					t.style.display = "none";
				}, 3600);
			}

			window.pwToggleLiveSwitch = function() {
				var box = document.getElementById("_pw_liveswitch_box");
				var pill = document.getElementById("pw_liveswitch_toggle");
				if (!box) return;
				var opening = (box.style.display === "none");
				box.style.display = opening ? "" : "none";
				if (pill) pill.classList.toggle("is-open", opening);
				if (opening) {
					window.pwLoadLiveSwitch(false);
				}
			};

			window.pwLoadLiveSwitch = function(manual) {
				var body = document.getElementById("pw_ls_body");
				if (manual && body && !lsData) {
					body.innerHTML = '<div style="opacity:0.72;padding:6px 0;">' + _kwlT("Loading...") + '</div>';
				}
				XHR.get(LIVE_SWITCH_DATA_URL, null, function(x, data) {
					if (x && x.status === 200 && data && data.ok) {
						lsData = data;
						window.pwRenderLiveSwitch();
					} else if (body) {
						body.innerHTML = '<div class="pw-text-danger">' + _kwlT("Failed to load live switchboard data.") + '</div>';
					}
				});
			};

			window.pwRenderLiveSwitch = function() {
				var body = document.getElementById("pw_ls_body");
				var badge = document.getElementById("pw_ls_engine_badge");
				if (!body || !lsData) return;

				if (badge) {
					if (lsData.clash_api_ready) {
						badge.className = "pw-pill pw-pill-green";
						badge.textContent = "" + _kwlT("Clash API Zero-Drop Ready") + "";
					} else if (lsData.enabled) {
						badge.className = "pw-pill pw-pill-amber";
						badge.textContent = "" + _kwlT("Background Reload Mode") + "";
					} else {
						badge.className = "pw-pill pw-pill-slate";
						badge.textContent = "" + _kwlT("Service Paused (Saves Config)") + "";
					}
				}
				var hideTmoOn = (window.pwReadLsHideTmoPref ? window.pwReadLsHideTmoPref() : false);
				var kw = (document.getElementById("pw_ls_filter")?.value || "").trim().toLowerCase();
				var activeTargetPre = lsData.is_shunt ? (lsData.shunt_default_node || "") : (lsData.run_node || lsData.global_node || "");
				var pinnedRuleTargets = {};
				if (activeTargetPre) pinnedRuleTargets[activeTargetPre] = true;
				(lsData.rules || []).forEach(function(r) { if (r && r.node) pinnedRuleTargets[r.node] = true; });
				var hiddenTmoCnt = 0;
				var nodes = (lsData.nodes || []).filter(function(n) {
					var isKnownTmo = !!n.timed_out;
					if (!isKnownTmo && window.pwLookupCachedNodeMeta) {
						var cm = window.pwLookupCachedNodeMeta(n.id);
						if (cm && cm.failed) isKnownTmo = true;
					}
					n._isKnownTmo = isKnownTmo;
					if (hideTmoOn && isKnownTmo && !pinnedRuleTargets[n.id]) {
						hiddenTmoCnt++;
						return false;
					}
					return true;
				}).sort(function(a, b) {
					var ra = a.rtt > 0 ? a.rtt : 999999;
					var rb = b.rtt > 0 ? b.rtt : 999999;
					if (ra !== rb) return ra - rb;
					return 0;
				});
				var tmoBtn = document.getElementById("pw_ls_hidetmo_btn");
				if (tmoBtn) {
					tmoBtn.className = "pw-bare-btn pw-pill " + (hideTmoOn ? "pw-pill-amber" : "pw-pill-slate");
					tmoBtn.textContent = "👁 " + _kwlT("Hide Timeout") + "" + ((hideTmoOn && hiddenTmoCnt > 0) ? (" (" + hiddenTmoCnt + ")") : "");
				}

				if (!nodes.length) {
					body.innerHTML = '<div style="opacity:0.8;padding:4px 0;">' + _kwlT("No proxy nodes yet - click Quick Import above to paste a subscription URL or node link.") + '</div>';
					return;
				}

				var html = "";
				var activeTarget = lsData.is_shunt ? (lsData.shunt_default_node || "") : (lsData.run_node || lsData.global_node || "");
				var nodeScope = lsData.is_shunt ? "shunt_default" : "global";

				var hasSubSections = !!(lsData.is_shunt || (Array.isArray(lsData.urltest_groups) && lsData.urltest_groups.length > 0));
				if (lsData.is_shunt) {
					html += '<div class="pw-ls-sec-lbl" style="margin-top:0;">'
						+ '<span>' + _kwlT("Simple Shunt") + ' · ' + _kwlT("Default Outbound") + '</span>'
						+ '<span style="display:inline-flex;gap:8px;font-weight:500;">'
						+ '<a href="' + escHtml(SIMPLE_SHUNT_BASE) + '" style="text-decoration:underline;">' + _kwlT("Open Simple Shunt") + ' →</a>'
						+ '</span></div>';
				} else if (hasSubSections) {
					html += '<div class="pw-ls-sec-lbl" style="margin-top:0;"><span>' + _kwlT("Global Active Node") + '</span></div>';
				}

				var matchedNodes = nodes.filter(function(n) {
					if (!kw) return true;
					var regExtra = (typeof window.pwDetectRegionAliases === "function") ? window.pwDetectRegionAliases(n.full_remark || n.remark || "") : "";
					var hay = ((n.remark || "") + " " + (n.full_remark || "") + " " + regExtra + " " + (n.group || "") + " " + (n.protocol || "")).toLowerCase();
					var toks = kw.split(/\s+/);
					for (var ti = 0; ti < toks.length; ti++) {
						if (toks[ti] && hay.indexOf(toks[ti]) === -1) return false;
					}
					return true;
				});

				html += '<div class="pw-ls-node-grid">';
				if (lsData.is_shunt && (!kw || "direct".indexOf(kw) !== -1)) {
					var isDirAct = (activeTarget === "_direct");
					html += '<button type="button" class="pw-bare-btn pw-ls-tile' + (isDirAct ? ' is-active' : '') + '" onclick="pwApplyLiveSwitch(\'shunt_default\', \'_direct\', \'\')">'
						+ '<span class="pw-ls-tile-main"><span class="pw-ls-tile-name">' + _kwlT("Direct Connection") + '</span><span class="pw-ls-tile-sub">Direct</span></span>'
						+ '</button>';
				}
				matchedNodes.forEach(function(n) {
					var isAct = (n.id === activeTarget);
					var effRtt = n.rtt || 0;
					if (!effRtt && window.pwLookupCachedNodeMeta) {
						var cm = window.pwLookupCachedNodeMeta(n.id);
						if (cm && cm.ms > 0) effRtt = cm.ms;
					}
					var rttHtml = "";
					if (effRtt > 0) {
						var rCls = effRtt < 180 ? "is-fast" : (effRtt < 450 ? "is-mid" : "");
						rttHtml = '<span class="pw-ls-rtt ' + rCls + '">' + effRtt + 'ms</span>';
					}
					var ulArr = Array.isArray(n.unlock_badges) ? n.unlock_badges.slice(0, 3).map(function(b) { return b.text; }) : [];
					var subTxt = (n.group ? (n.group + " · ") : "") + (n.protocol || n.type || "").toUpperCase() + (ulArr.length ? (" · " + ulArr.join(" ")) : "");
					var dispTileName = window.pwMidEllipsis ? window.pwMidEllipsis(n.remark, 24, 14, 7) : n.remark;
					html += '<button type="button" class="pw-bare-btn pw-ls-tile' + (isAct ? ' is-active' : '') + '" title="' + escHtml(n.full_remark || n.remark) + '" data-scope="' + escHtml(nodeScope) + '" data-nid="' + escHtml(n.id) + '" onclick="pwApplyLiveSwitch(this.getAttribute(\'data-scope\'), this.getAttribute(\'data-nid\'), \'\')">'
						+ '<span class="pw-ls-tile-main"><span class="pw-ls-tile-name">' + escHtml(dispTileName) + '</span><span class="pw-ls-tile-sub">' + escHtml(subTxt) + '</span></span>'
						+ rttHtml
						+ '</button>';
				});
				html += '</div>';

				if (lsData.is_shunt && lsData.rules && lsData.rules.length > 0) {
					var matchedRules = lsData.rules.filter(function(r) {
						if (!kw) return true;
						return (r.remarks || "").toLowerCase().indexOf(kw) !== -1
							|| (r.summary || "").toLowerCase().indexOf(kw) !== -1;
					});
					if (matchedRules.length > 0) {
						html += '<div class="pw-ls-sec-lbl" style="margin-top:12px;">'
							+ '<span>' + _kwlT("Channel Live Routing") + ' (' + matchedRules.length + ')</span>'
							+ '<span style="font-weight:400;opacity:0.75;">' + _kwlT("Instant per-channel outbound & DNS detour switch") + '</span>'
							+ '</div>';
						html += '<div class="pw-ls-rule-grid">';
						matchedRules.forEach(function(r) {
							var curRVal = r.node || "_default";
							var canResetDef = (curRVal !== "_default" && curRVal !== "_direct" && curRVal !== "_blackhole");
							html += '<div class="pw-ls-rule-card">'
								+ '<div class="pw-ls-rule-top">'
								+ '<span class="pw-ls-rule-name" title="' + escHtml(r.remarks) + '">' + escHtml(r.remarks) + '</span>'
								+ '<span style="display:inline-flex;align-items:center;gap:4px;flex-shrink:0;">'
								+ (canResetDef ? ('<button type="button" class="pw-bare-btn pw-pill pw-pill-amber" style="font-size:10.5px;padding:0 6px;cursor:pointer;" title="' + _kwlT("Reset to Follow Default Outbound") + '" data-rule-id="' + escHtml(r.id) + '" onclick="pwApplyLiveSwitch(\'shunt_rule\', \'_default\', this.getAttribute(\'data-rule-id\'))">↺ ' + _kwlT("Default") + '</button>') : '')
								+ (r.hot_ready ? '<span class="pw-pill pw-pill-green" style="font-size:10.5px;padding:0 6px;">⚡ ' + _kwlT("Instant") + '</span>' : '')
								+ '</span></div>'
								+ '<div class="pw-ls-rule-sum" title="' + escHtml(r.summary || "") + '">' + escHtml(r.summary || "") + '</div>'
								+ '<select class="cbi-input-select" data-rule-id="' + escHtml(r.id) + '" onchange="pwApplyLiveSwitch(\'shunt_rule\', this.value, this.getAttribute(\'data-rule-id\'))">';

							var curVal = r.node || "_default";
							var baseOpts = [
								{ k: "_default", l: "" + _kwlT("Use default outbound node") + "" },
								{ k: "_direct", l: "" + _kwlT("Direct Connection") + "" },
								{ k: "_blackhole", l: "" + _kwlT("Blackhole (Block)") + "" }
							];
							baseOpts.forEach(function(bo) {
								html += '<option value="' + escHtml(bo.k) + '"' + (curVal === bo.k ? ' selected="selected"' : '') + '>' + escHtml(bo.l) + '</option>';
							});
							if (lsData.pools && lsData.pools.length > 0) {
								html += '<optgroup label="' + _kwlT("Dynamic Auto-Optimal Pools") + '">';
								lsData.pools.forEach(function(p) {
									html += '<option value="' + escHtml(p.key) + '"' + (curVal === p.key ? ' selected="selected"' : '') + '>'
										+ escHtml(p.label + " (" + p.count + ")") + '</option>';
								});
								if (curVal === "_auto_keyword") {
									html += '<option value="_auto_keyword" selected="selected">' + _kwlT("Auto Best · Custom Keyword") + ' (' + escHtml(r.auto_keyword || "") + ')</option>';
								}
								html += '</optgroup>';
							}
							var byGrp = {};
							var grpOrder = [];
							nodes.forEach(function(n) {
								var g = n.group || "default";
								if (!byGrp[g]) { byGrp[g] = []; grpOrder.push(g); }
								byGrp[g].push(n);
							});
							grpOrder.forEach(function(g) {
								html += '<optgroup label="' + escHtml(g) + '">';
								byGrp[g].forEach(function(n) {
									var lbl = n.remark + (n.rtt > 0 ? (" [" + n.rtt + "ms]") : "");
									html += '<option value="' + escHtml(n.id) + '"' + (curVal === n.id ? ' selected="selected"' : '') + '>' + escHtml(lbl) + '</option>';
								});
								html += '</optgroup>';
							});
							html += '</select></div>';
						});
						html += '</div>';
					}
				}

				if (Array.isArray(lsData.urltest_groups) && lsData.urltest_groups.length > 0) {
					html += '<div class="pw-ls-sec-lbl" style="margin-top:12px;">'
						+ '<span>🎯 ' + _kwlT("Auto-Select Policy Groups") + ' (' + lsData.urltest_groups.length + ')</span>'
						+ '<span style="font-weight:400;opacity:0.75;">' + _kwlT("Inspect member health or 0ms Clash API Pin / Release") + '</span>'
						+ '</div><div class="pw-ls-rule-grid">';
					lsData.urltest_groups.forEach(function(ug) {
						var pinBadge = ug.is_pinned
							? '<span class="pw-pill pw-pill-amber" style="font-size:10.5px;">📌 ' + _kwlT("Pinned") + '</span>'
							: '<span class="pw-pill pw-pill-green" style="font-size:10.5px;">⚡ ' + _kwlT("Auto") + '</span>';
						var tierBadge = ug.priority_filter ? (' <span class="pw-pill pw-pill-blue" style="font-size:10.5px;">Tier: ' + escHtml(ug.priority_filter) + '</span>') : '';
						html += '<div class="pw-ls-rule-card" style="grid-column:span 1;">'
							+ '<div class="pw-ls-rule-top"><span class="pw-ls-rule-name">' + escHtml(ug.remarks) + ' (' + (ug.count || 0) + ')</span><span>' + pinBadge + tierBadge + '</span></div>'
							+ '<div style="display:flex;align-items:center;justify-content:space-between;gap:6px;font-size:12px;">'
							+ '<span style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap;opacity:0.88;">' + _kwlT("Current") + ': <b>' + escHtml(ug.active_remark || "-") + '</b></span>'
							+ '<span style="display:inline-flex;gap:4px;flex-shrink:0;">'
							+ (ug.is_pinned ? ('<button type="button" class="pw-bare-btn pw-pill pw-pill-amber" style="font-size:11px;cursor:pointer;" data-ugid="' + escHtml(ug.id) + '" onclick="window.pwPinUrltestMember(this.getAttribute(\'data-ugid\'), \'release\', \'\')">↺ ' + _kwlT("Auto") + '</button>') : '')
							+ '<button type="button" class="pw-bare-btn pw-pill pw-pill-slate" style="font-size:11px;cursor:pointer;" data-ugid="' + escHtml(ug.id) + '" onclick="window.pwInspectUrltestGroup(this.getAttribute(\'data-ugid\'))">🔍 ' + _kwlT("Inspect / Pin") + ' ▾</button>'
							+ '</span></div>'
							+ '<div id="pw_ug_insp_' + escHtml(ug.id) + '" style="display:none;margin-top:6px;padding-top:6px;border-top:1px dashed rgba(127,127,127,0.25);max-height:190px;overflow-y:auto;font-size:11.5px;"></div>'
							+ '</div>';
					});
					html += '</div>';
				}

				body.innerHTML = html;
			};

			window.pwRenderUrltestInspectorBox = function(gid, res) {
				var box = document.getElementById("pw_ug_insp_" + gid);
				if (!box || !res || !res.ok) return;
				box.style.display = "block";
				var rows = (res.members || []).map(function(m) {
					var stPill = m.state === "stalled"
						? '<span class="pw-pill pw-pill-red" style="font-size:10px;">⚠ ' + _kwlT("Stalled") + '</span>'
						: (m.ms > 0 ? ('<span class="pw-pill pw-pill-green" style="font-size:10px;">' + m.ms + 'ms</span>')
							: (m.state === "failed" ? '<span class="pw-pill pw-pill-red" style="font-size:10px;">' + _kwlT("Timeout") + '</span>' : '<span class="pw-pill pw-pill-slate" style="font-size:10px;">-</span>'));
					var tPill = res.priority_filter ? ('<span class="pw-pill ' + (m.tier === 1 ? 'pw-pill-blue' : 'pw-pill-slate') + '" style="font-size:10px;">T' + m.tier + '</span> ') : '';
					var actBtn = "";
					if (m.is_pinned) {
						actBtn = '<button type="button" class="pw-bare-btn pw-pill pw-pill-amber" style="font-size:10.5px;cursor:pointer;" data-ug="' + escHtml(gid) + '" onclick="window.pwPinUrltestMember(this.getAttribute(\'data-ug\'), \'release\', \'\')">↺ ' + _kwlT("Release") + '</button>';
					} else if (m.can_pin) {
						actBtn = '<button type="button" class="pw-bare-btn pw-pill ' + (m.is_active ? 'pw-pill-blue' : 'pw-pill-slate') + '" style="font-size:10.5px;cursor:pointer;" data-ug="' + escHtml(gid) + '" data-mid="' + escHtml(m.id) + '" onclick="window.pwPinUrltestMember(this.getAttribute(\'data-ug\'), \'pin\', this.getAttribute(\'data-mid\'))">📌 ' + _kwlT("Pin") + '</button>';
					}
					return '<div style="display:flex;align-items:center;justify-content:space-between;gap:6px;padding:3px 2px;border-bottom:1px dotted rgba(127,127,127,0.16);">'
						+ '<span style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap;">' + tPill + (m.is_active ? "<b>● " + escHtml(m.remark) + "</b>" : escHtml(m.remark)) + '</span>'
						+ '<span style="display:inline-flex;align-items:center;gap:4px;flex-shrink:0;">' + stPill + actBtn + '</span></div>';
				}).join("");
				var basisHdr = res.hold_basis
					? ('<div style="font-size:11px;opacity:0.84;padding:3px 6px;margin-bottom:4px;border-radius:5px;background:rgba(127,127,127,0.08);">🧭 ' + escHtml(res.hold_basis) + '</div>')
					: '';
				box.innerHTML = basisHdr + (rows || '<div style="opacity:0.7;">' + _kwlT("No members matched.") + '</div>');
			};

			window.pwInspectUrltestGroup = function(gid) {
				var box = document.getElementById("pw_ug_insp_" + gid);
				if (!box) return;
				if (box.style.display === "block") { box.style.display = "none"; return; }
				box.style.display = "block";
				box.innerHTML = '<span style="opacity:0.7;">⏳ ' + _kwlT("Loading...") + '</span>';
				XHR.get('' + __KWL_C_global_status_0.V.url_urltest_runtime_action + '', { act: "inspect", id: gid }, function(x, res) {
					if (x && x.status === 200 && res && res.ok) window.pwRenderUrltestInspectorBox(gid, res);
					else box.innerHTML = '<span class="pw-text-danger">' + escHtml((res && res.message) || "" + _kwlT("Error") + "") + '</span>';
				});
			};

			window.pwPinUrltestMember = function(gid, act, memberId) {
				var fd = new FormData();
				fd.append("id", gid);
				fd.append("act", act);
				if (memberId) fd.append("member", memberId);
				fetch('' + __KWL_C_global_status_0.V.url_urltest_runtime_action + '', { method: "POST", body: fd })
					.then(function(r) { return r.json(); })
					.then(function(res) {
						if (!res || !res.ok) {
							if (window.pwToast) window.pwToast((res && res.message) || "" + _kwlT("Error") + "", "warn");
							return;
						}
						var mTxt = (act === "pin") ? "" + _kwlT("Pinned member via Clash API (0ms zero-drop)") + "" : "" + _kwlT("Restored automatic URLTest selection") + "";
						if (window.pwToast) window.pwToast(window.pwFormatReloadTierMsg ? window.pwFormatReloadTierMsg("hot", mTxt) : ("⚡ " + mTxt), "ok");
						window.pwLoadLiveSwitch(false);
						setTimeout(function() { window.pwRenderUrltestInspectorBox(gid, res); }, 180);
					});
			};

			window.pwReadLsHideTmoPref = function() {
				try { return (window.localStorage && localStorage.getItem("kwl_ls_hide_tmo")) === "1"; } catch (e) { return false; }
			};
			window.pwToggleLsHideTmoPref = function() {
				var next = !window.pwReadLsHideTmoPref();
				try { if (window.localStorage) localStorage.setItem("kwl_ls_hide_tmo", next ? "1" : "0"); } catch (e) {}
				window.pwRenderLiveSwitch();
			};

			window.pwApplyLiveSwitch = function(scope, target, ruleId) {
				if (lsBusy || !target) return;
				lsBusy = true;
				var fd = new FormData();
				fd.append("scope", scope);
				fd.append("target", target);
				if (ruleId) fd.append("rule_id", ruleId);
				fetch(LIVE_SWITCH_OUT_URL, { method: "POST", body: fd })
					.then(function(r) { return r.json(); })
					.then(function(res) {
						lsBusy = false;
						if (!res || !res.ok) {
							var failMsg = "" + _kwlT("Switch failed, restored previous selection.") + "" + ((res && res.message) ? (" (" + res.message + ")") : "");
							if (window.pwToast) window.pwToast(failMsg, "err"); else alert(failMsg);
							window.pwLoadLiveSwitch(false);
							return;
						}
						syncLuciUnsavedIndicator(res);
						var isInstant = (res.mode === "hot" || res.mode === "fast_core");
						if (res.mode === "hot") {
							var drNote = (Number(res.drained_connections) > 0)
								? (" · " + "" + _kwlT("Drained %d old conns") + "".replace("%d", String(res.drained_connections)))
								: "";
							showLsToast("⚡ " + _kwlT("Zero-reload switched (<10ms)") + ": " + (res.target_remark || target) + drNote, false);
						} else if (res.mode === "fast_core") {
							showLsToast("⚡ " + _kwlT("Fast Hot-Reloaded") + ": " + (res.target_remark || target), false);
						} else if (res.mode === "reload") {
							showLsToast("↻ " + _kwlT("Topology updated, reloading in background") + ": " + (res.target_remark || target), true);
						} else {
							showLsToast("✓ " + _kwlT("Saved") + ": " + (res.target_remark || target), false);
						}
						if ((res.node_label || res.target_remark) && scope !== "shunt_rule") {
							var routeTxt = document.getElementById("pw_active_route_txt");
							var nmEl = routeTxt && routeTxt.querySelector(".pw-ob-name");
							var cleanRmk = String(res.target_remark || res.node_label || "")
								.replace(/^.*?[：:]\s*\[(.*)\]\s*$/, "$1")
								.replace(/^.*?\s*→\s*/, "");
							if (nmEl && cleanRmk) {
								nmEl.textContent = cleanRmk;
							}
							var pickedNode = null;
							if (lsData && Array.isArray(lsData.nodes)) {
								for (var ni = 0; ni < lsData.nodes.length; ni++) {
									if (lsData.nodes[ni] && lsData.nodes[ni].id === target) {
										pickedNode = lsData.nodes[ni];
										break;
									}
								}
							}
							var prEl = routeTxt && routeTxt.querySelector(".pw-ob-proto");
							if (prEl && pickedNode && pickedNode.protocol) {
								prEl.textContent = pickedNode.protocol;
							}
							var rtEl = routeTxt && routeTxt.querySelector(".pw-ob-rtt");
							var nextMs = pickedNode ? Number(pickedNode.rtt || 0) : 0;
							if (rtEl) {
								if (nextMs > 0) {
									rtEl.style.display = "";
									rtEl.className = "pw-ob-rtt" + (nextMs > 280 ? " is-slow" : (nextMs >= 130 ? " is-mid" : ""));
									rtEl.textContent = nextMs + " ms";
								} else {
									rtEl.style.display = "none";
								}
							}
						}
						if (scope === "global") {
							syncGlobalNodeDropdownInDom(target, res.target_remark || "");
						} else if (scope === "shunt_default" && lsData) {
							window.pwSyncNodeListValue("cbid." + APPNAME + "." + lsData.shunt_id + ".default_node", target, res.target_remark || "");
						} else if (scope === "shunt_rule" && ruleId) {
							window.pwSyncNodeListValue("cbid." + APPNAME + "." + ruleId + ".node", target, res.target_remark || "");
						}
						if (typeof window.pwBumpStateRev === "function") window.pwBumpStateRev(); if (typeof window.pwNotifyStatusMutation === "function") window.pwNotifyStatusMutation();
						window.pwLoadLiveSwitch(false);
						var isPrimaryExitChange = (scope !== "shunt_rule");
						if (isPrimaryExitChange) {
							scheduleIpRefresh(isInstant ? 680 : 2200);
							scheduleLazyProbes(isInstant ? 880 : 2500);
						}
						pwInvalidateExitDependentStrips(isInstant ? 1200 : 2600);
					})
					.catch(function() {
						lsBusy = false;
						window.pwLoadLiveSwitch(false);
						var netFailMsg = "" + _kwlT("Switch failed, restored previous selection.") + "" + " (" + _kwlT("Network Error") + ")";
						if (window.pwToast) window.pwToast(netFailMsg, "err"); else alert(netFailMsg);
					});
			};

			function setDaemonBadge(id, name, running, globalOn, starting) {
				var el = document.getElementById(id);
				if (!el) return;
				var stateCls, stateTxt;
				if (running) {
					stateCls = "is-on";
					stateTxt = "" + _kwlT("RUNNING") + "";
				} else if (!globalOn) {
					stateCls = "is-idle";
					stateTxt = "" + _kwlT("NOT RUNNING") + "";
				} else if (starting) {
					stateCls = "is-wait";
					stateTxt = "" + _kwlT("Starting / Standby") + "";
				} else {
					stateCls = "is-off";
					stateTxt = "" + _kwlT("NOT RUNNING") + "";
				}
				el.className = "pw-daemon " + stateCls;
				el.title = name + ": " + stateTxt;
			}

			function showFlagText(flagImg, flagTxt, label, tip) {
				if (flagImg) {
					flagImg.onload = null;
					flagImg.onerror = null;
					flagImg.removeAttribute("data-flag");
					flagImg.removeAttribute("src");
					flagImg.style.display = "none";
				}
				if (flagTxt) {
					flagTxt.textContent = label;
					flagTxt.title = tip || label;
					flagTxt.style.display = "inline-flex";
				}
			}

			var PW_STATUS_SWR_KEY = "kwl_swr_status";
			var PW_IP_SWR_KEY = "kwl_swr_ip";
			var PW_SWR_TTL_MS = 45000;

			function pwWriteSwrItem(key, payload) {
				try {
					if (!window.sessionStorage || !payload) return;
					var rev = (typeof window.pwGetStateRev === "function") ? window.pwGetStateRev() : "1";
					sessionStorage.setItem(key, JSON.stringify({ rev: rev, ts: Date.now(), data: payload }));
				} catch (e) {}
			}

			function pwReadSwrItem(key) {
				try {
					if (!window.sessionStorage) return null;
					var raw = sessionStorage.getItem(key);
					if (!raw) return null;
					var obj = JSON.parse(raw);
					var rev = (typeof window.pwGetStateRev === "function") ? window.pwGetStateRev() : "1";
					if (!obj || obj.rev !== rev || !obj.data || (Date.now() - (obj.ts || 0)) > PW_SWR_TTL_MS) return null;
					return obj.data;
				} catch (e) {
					return null;
				}
			}

			function renderIpStatus(data, fromSwrCache) {
				var capsule = document.getElementById("pw_ip_capsule");
				var flagImg = document.getElementById("pw_flag_img");
				var flagTxt = document.getElementById("pw_flag_txt");
				var ipAddr = document.getElementById("pw_ip_addr");
				var ipGeo = document.getElementById("pw_ip_geo");

				if (!data || !data.ip) {
					showFlagText(flagImg, flagTxt, "--", "");
					if (ipAddr) ipAddr.textContent = "" + _kwlT("Failed to fetch exit IP") + "";
					if (ipGeo) ipGeo.textContent = "";
					if (capsule) capsule.title = "" + _kwlT("Click to refresh exit IP") + "";
					return;
				}

				var rawFlag = /^[a-z0-9_-]+$/i.test(data.flag || "") ? String(data.flag).toLowerCase() : "un";
				var code = /^[a-z0-9_-]+$/i.test(data.flag_code || "")
					? String(data.flag_code).toUpperCase()
					: (rawFlag !== "un" ? rawFlag.toUpperCase() : "");
				var fallbackText = code || (data.country && data.country !== "Unknown" ? String(data.country).slice(0, 2) : "--");
				var tipCountry = (data.country && data.country !== "Unknown")
					? (code ? (data.country + " (" + code + ")") : String(data.country))
					: (code || "");

				if (rawFlag === "un" || data.has_flag === false) {
					showFlagText(flagImg, flagTxt, fallbackText, tipCountry);
				} else if (flagImg) {
					if (flagTxt) flagTxt.style.display = "none";
					flagImg.title = tipCountry;
					flagImg.alt = fallbackText;
					flagImg.onload = function() {
						if (flagTxt) flagTxt.style.display = "none";
						flagImg.style.display = "block";
					};
					flagImg.onerror = function() {
						showFlagText(flagImg, flagTxt, fallbackText, tipCountry);
					};
					flagImg.style.display = "block";
					if (flagImg.getAttribute("data-flag") !== rawFlag) {
						flagImg.setAttribute("data-flag", rawFlag);
						flagImg.src = _ASSETS + "flags/" + rawFlag + ".svg";
					}
				}

				if (ipAddr) ipAddr.textContent = data.ip;
				var geoParts = [];
				if (data.country && data.country !== "Unknown") geoParts.push(data.country);
				if (data.isp) geoParts.push(data.isp);
				var geoStr = geoParts.join(" · ");
				if (ipGeo) ipGeo.textContent = geoStr;
				if (capsule) {
					capsule.title = data.ip + (geoStr ? (" · " + geoStr) : "") + "\n" + _kwlT("Click to refresh exit IP") + "";
				}
				if (!fromSwrCache) {
					pwWriteSwrItem(PW_IP_SWR_KEY, data);
					lastRouterExit = { ip: data.ip || "", cc: (data.cc || data.flag_code || "").toUpperCase() };
					probeBrowserPerspective(lastRouterExit);
				}
			}

			function probeBrowserPerspective(routerInfo) {
				var pill = document.getElementById("pw_browser_view_pill");
				if (!pill) return;
				if (!routerInfo || !routerInfo.ip || !window._pwGlobalEnabled || isReturnHomeActive) {
					pill.style.display = "none";
					return;
				}
				var ctrl = (typeof AbortController !== "undefined") ? new AbortController() : null;
				var tid = ctrl ? setTimeout(function() { try { ctrl.abort(); } catch (e) {} }, 3800) : null;
				fetch("https://www.cloudflare.com/cdn-cgi/trace", { cache: "no-store", signal: ctrl ? ctrl.signal : undefined })
					.then(function(r) { return r.ok ? r.text() : ""; })
					.then(function(txt) {
						if (tid) clearTimeout(tid);
						if (!txt) { pill.style.display = "none"; return; }
						var mIp = txt.match(/(?:^|\n)ip=([^\r\n]+)/);
						var mLoc = txt.match(/(?:^|\n)loc=([A-Za-z]{2})/);
						var bIp = mIp ? mIp[1].trim() : "";
						var bCc = mLoc ? mLoc[1].trim().toUpperCase() : "";
						if (!bIp || !bCc) { pill.style.display = "none"; return; }
						var rCc = routerInfo.cc || "";
						var isTempDirect = (latestModeState && latestModeState.active_key === "direct");
						if (!isTempDirect && rCc && rCc !== "CN" && bCc === "CN") {
							pill.className = "pw-pill pw-pill-amber";
							var dohFixHtml = (!routerInfo.block_browser_doh)
								? (' <button type="button" class="pw-bare-btn" style="margin-left:5px;padding:0 5px;border-radius:4px;border:1px solid currentColor;font-size:10.5px;font-weight:700;cursor:pointer;color:inherit;" onclick="pwQuickEnableBlockBrowserDoh(this, event)" title="' + _kwlT("Reject LAN browser private DoH (443/853) with fast TCP RST so browsers immediately fall back to router FakeIP/shunted DNS") + '">🛡 ' + _kwlT("Block Browser DoH") + '</button>')
								: '';
							pill.innerHTML = '⚠ ' + _kwlT("Browser Direct") + ' (<span class="pw-priv-blur">' + escHtml(bCc + " · " + bIp) + '</span>)' + dohFixHtml;
							pill.title = "" + _kwlT("Router proxy exit is overseas") + " (" + rCc + "), " + _kwlT("but your current browser exited directly from Mainland China") + " (" + bIp + "). " + _kwlT("Check if browser Secure DNS (DoH), local system proxy conflict, or device bypass rule skipped router transparent hijacking.") + "";
							pill.style.display = "inline-flex";
						} else {
							pill.className = "pw-pill pw-pill-green";
							pill.innerHTML = '🖥 ' + _kwlT("Browser Synced") + ' · ' + escHtml(bCc);
							pill.title = "" + _kwlT("Browser real exit matches router proxy path") + " (" + bCc + " · " + bIp + ")";
							pill.style.display = "inline-flex";
						}
					})
					.catch(function() {
						if (tid) clearTimeout(tid);
						pill.style.display = "none";
					});
			}

			window.pwQuickEnableBlockBrowserDoh = function(btn, ev) {
				if (ev) { ev.preventDefault(); ev.stopPropagation(); }
				if (!btn || btn.disabled) return;
				btn.disabled = true;
				btn.textContent = "⏳ " + _kwlT("Enabling...") + "";
				fetch('' + __KWL_C_global_status_0.V.url_quick_enable_block_browser_doh + '', { method: "POST" })
					.then(function(r) { return r.json(); })
					.then(function(res) {
						if (res && res.ok) {
							if (typeof window.pwBumpStateRev === "function") window.pwBumpStateRev(); if (typeof window.pwNotifyStatusMutation === "function") window.pwNotifyStatusMutation();
							if (window.pwToast) window.pwToast("🛡 " + _kwlT("LAN Browser Private-DoH rejection enabled; router core hot-reloading...") + "", "ok");
							btn.textContent = "✓ " + _kwlT("Enabled") + "";
							setTimeout(function() { window.pwRefreshIp(true); }, 1800);
						} else {
							btn.disabled = false;
							btn.textContent = "🛡 " + _kwlT("Block Browser DoH") + "";
						}
					})
					.catch(function() {
						btn.disabled = false;
						btn.textContent = "🛡 " + _kwlT("Block Browser DoH") + "";
					});
			};

			window.pwRefreshIp = function(manual) {
				if (manual) {
					if (ipTimer) {
						clearTimeout(ipTimer);
						ipTimer = null;
					}
					ipRetryCount = 0;
					ipDeferredOnHidden = false;
					ipDeferredOnStarting = false;
				}
				if (ipFetching) return;
				ipFetching = true;
				var capsule = document.getElementById("pw_ip_capsule");
				var ipAddr = document.getElementById("pw_ip_addr");
				if (capsule) capsule.classList.add("is-loading");
				if (manual && ipAddr && (!ipAddr.textContent || ipAddr.textContent === "" + _kwlT("Failed to fetch exit IP") + "")) {
					ipAddr.textContent = "" + _kwlT("Fetching exit IP...") + "";
				}
				var _prefGeoProv = "auto"; try { _prefGeoProv = (window.localStorage && localStorage.getItem("kwl_geo_provider")) || "auto"; } catch (e) {}
				XHR.get(CHECK_IP_URL, (_prefGeoProv && _prefGeoProv !== "auto") ? { provider: _prefGeoProv } : null, function(x, data) {
					ipFetching = false;
					if (data && data.clock_skew) renderClockSkewStrip(data.clock_skew);
					if (capsule) capsule.classList.remove("is-loading");
					if (x && x.status === 200 && data && data.ip) {
						ipRetryCount = 0;
						ipDeferredOnHidden = false;
						ipDeferredOnStarting = false;
						renderIpStatus(data);
					} else {
						renderIpStatus(null);
						if (ipRetryCount < IP_RETRY_DELAYS.length) {
							var retryDelay = IP_RETRY_DELAYS[ipRetryCount++];
							scheduleIpRefresh(retryDelay, false);
						}
					}
				});
			};

			function scheduleIpRefresh(delayMs, resetRetry) {
				if (isManualProbeOnly()) return;
				if (resetRetry !== false) {
					ipRetryCount = 0;
				}
				if (ipTimer) {
					clearTimeout(ipTimer);
					ipTimer = null;
				}
				ipTimer = setTimeout(function() {
					ipTimer = null;
					if (document.hidden) {
						ipDeferredOnHidden = true;
						return;
					}
					if (svcStarting && Date.now() < lazyStartingDeadline) {
						ipDeferredOnStarting = true;
						scheduleIpRefresh(650, false);
						return;
					}
					window.pwRefreshIp(false);
				}, typeof delayMs === "number" ? delayMs : 1200);
			}

			function clearLazyProbeTimers() {
				if (lazyProbeTimer) {
					clearTimeout(lazyProbeTimer);
					lazyProbeTimer = null;
				}
				while (lazyStaggerTimers.length > 0) {
					clearTimeout(lazyStaggerTimers.pop());
				}
				lazyDeferredOnHidden = false;
				lazyDeferredOnStarting = false;
			}

			function runIdle(fn) {
				if (typeof window.requestIdleCallback === "function") {
					window.requestIdleCallback(fn, { timeout: 1200 });
				} else {
					setTimeout(fn, 60);
				}
			}

			var _lastBatchProbeSig = "";
			var _lastBatchProbeDoneTs = 0;
			var _batchProbeBusy = false;

			function runProbesStaggered() {
				clearLazyProbeTimers();
				if (_batchProbeBusy) return;
				_batchProbeBusy = true;
				PROBE_TARGETS.forEach(function(item) {
					var s = document.getElementById("_" + item.type + "_status");
					if (!s) return;
					var chip = s.closest(".pw-probe-chip");
					if (chip) {
						chip.setAttribute("data-busy", "1");
						chip.title = "" + _kwlT("HTTP request latency, for reference only") + "";
					}
					if (Object.prototype.hasOwnProperty.call(probeStates, item.type)) probeStates[item.type] = "busy";
					s.className = "pw-probe-val is-busy";
					s.textContent = "···";
				});
				XHR.get('' + __KWL_C_global_status_0.V.url_connect_status + '', { batch: "1", targets: JSON.stringify(PROBE_TARGETS) }, function(x, payload) {
					_batchProbeBusy = false;
					_lastBatchProbeDoneTs = Date.now();
					_lastBatchProbeSig = lastSvcSig || "";
					var map = (payload && payload.results) || {};
					PROBE_TARGETS.forEach(function(item) {
						window._pwApplyProbeResult(item.type, map[item.type] || null);
					});
				});
			}

			function scheduleLazyProbes(delayMs, force) {
				if (isManualProbeOnly()) return;
				if (!force && _lastBatchProbeDoneTs > 0 && lastSvcSig && _lastBatchProbeSig === lastSvcSig && (Date.now() - _lastBatchProbeDoneTs < 18000)) {
					return;
				}
				lastAutoProbeTs = Date.now();
				if (lazyProbeTimer) {
					clearTimeout(lazyProbeTimer);
					lazyProbeTimer = null;
				}
				lazyProbeTimer = setTimeout(function() {
					lazyProbeTimer = null;
					if (document.hidden) {
						lazyDeferredOnHidden = true;
						return;
					}
					if (svcStarting && Date.now() < lazyStartingDeadline) {
						lazyDeferredOnStarting = true;
						scheduleLazyProbes(700, force);
						return;
					}
					lastAutoProbeTs = Date.now();
					runIdle(function() {
						runProbesStaggered();
					});
				}, typeof delayMs === "number" ? delayMs : 550);
			}

			var _pwIdxPolling = false;
			var _pwIdxMutGen = 0;
			window.pwNotifyStatusMutation = function() {
				_pwIdxMutGen++;
				_lastBatchProbeSig = "";
			};
			function pwRunIndexStatusPoll(forceNow) {
				if (document.hidden) return;
				if (_pwIdxPolling && !forceNow) return;
				_pwIdxPolling = true;
				var reqGen = _pwIdxMutGen;
				XHR.get('' + __KWL_C_global_status_0.V.url_index_status + '', null, function(x, data) {
					_pwIdxPolling = false;
					if (reqGen !== _pwIdxMutGen) return;
					pwHandleIndexStatus(x, data);
				});
			}

			var _onStatusVisible = function() {
				pwRunIndexStatusPoll();
				if (ipDeferredOnHidden) {
					ipDeferredOnHidden = false;
					scheduleIpRefresh(220, false);
				}
				if (lazyDeferredOnHidden) {
					lazyDeferredOnHidden = false;
					scheduleLazyProbes(300, false);
				}
			};
			if (typeof window.kwlOnVisible === "function") {
				window.kwlOnVisible(_onStatusVisible, 160);
			} else {
				document.addEventListener("visibilitychange", function() { if (!document.hidden) _onStatusVisible(); });
			}
			(function hydrateOverviewSwrFirstPaint() {
				syncPrivacyMaskUI();
				var cachedSt = pwReadSwrItem(PW_STATUS_SWR_KEY);
				if (cachedSt) {
					pwHandleIndexStatus(null, cachedSt, true);
				}
				var cachedIp = pwReadSwrItem(PW_IP_SWR_KEY);
				if (cachedIp && cachedIp.ip) {
					renderIpStatus(cachedIp, true);
				}
				syncManualProbeUI();
			})();
			setTimeout(pwRunIndexStatusPoll, 40);
			var _pwIdxTimer = setInterval(pwRunIndexStatusPoll, 5000);
			window.addEventListener("pagehide", function() {
				if (_pwIdxTimer) { clearInterval(_pwIdxTimer); _pwIdxTimer = null; }
			});
			function formatByteRate(bps) {
				var n = Number(bps) || 0;
				if (n < 1024) return Math.round(n) + " B/s";
				if (n < 1048576) return (n < 10240 ? (n / 1024).toFixed(1) : Math.round(n / 1024)) + " KB/s";
				return (n / 1048576).toFixed(1) + " MB/s";
			}

			function updateLiveMetricsPill(data) {
				var pill = document.getElementById("pw_live_metrics_pill");
				if (!pill) return;
				if (!data || !data.service_running) {
					pill.style.display = "none";
					prevTelemetry = { instance: "", ts: 0, up: 0, down: 0 };
					return;
				}
				var inst = data.core_instance || (data.core_pid ? String(data.core_pid) : "live");
				var hasCounters = (typeof data.down_total === "number" && typeof data.up_total === "number");
				var monoTs = Number(data.mono_ts) || (Date.now() / 1000);
				var dlRate = 0, ulRate = 0, hasRate = false;
				if (hasCounters) {
					if (prevTelemetry.instance === inst && prevTelemetry.ts > 0 && monoTs > prevTelemetry.ts && data.down_total >= prevTelemetry.down && data.up_total >= prevTelemetry.up) {
						var dt = monoTs - prevTelemetry.ts;
						if (dt >= 0.4 && dt <= 60) {
							dlRate = (data.down_total - prevTelemetry.down) / dt;
							ulRate = (data.up_total - prevTelemetry.up) / dt;
							hasRate = true;
						}
					}
					prevTelemetry = { instance: inst, ts: monoTs, up: data.up_total, down: data.down_total };
				}
				if (hasCounters && document.visibilityState !== "hidden") {
					sparkBuf.push(hasRate ? (dlRate + ulRate) : 0);
					if (sparkBuf.length > 18) sparkBuf.shift();
				}
				var parts = [];
				if (hasCounters) {
					var spkSvg = buildSparklineSvg(sparkBuf);
					if (spkSvg) parts.push('<span class="pw-m-dl" style="display:inline-flex;align-items:center;">' + spkSvg + '</span>');
					parts.push('<span class="pw-m-dl">↓ ' + escHtml(hasRate ? formatByteRate(dlRate) : "0 B/s") + '</span>');
					parts.push('<span class="pw-m-ul">↑ ' + escHtml(hasRate ? formatByteRate(ulRate) : "0 B/s") + '</span>');
					if (typeof data.active_conns === "number") {
						parts.push('<span>' + data.active_conns + ' ' + _kwlT("Conns") + '</span>');
					}
				}
				var rssKb = Number(data.core_rss_kb) || 0;
				if (rssKb > 0) {
					var mbStr = (rssKb >= 102400) ? Math.round(rssKb / 1024) + " MB" : (rssKb / 1024).toFixed(1) + " MB";
					parts.push('<span>' + escHtml(mbStr) + '</span>');
				}
				if (!parts.length) {
					pill.style.display = "none";
					return;
				}
				pill.innerHTML = parts.join('<span style="opacity:0.35;">·</span>');
				pill.classList.toggle("is-idle", (dlRate + ulRate) < 1024);
				var tipLines = ["" + _kwlT("Live throughput, active connections & core memory (click to inspect connections)") + ""];
				if (data.core_pid) tipLines.push("PID: " + data.core_pid + (rssKb > 0 ? (" · RSS: " + (rssKb / 1024).toFixed(1) + " MB") : ""));
				pill.title = tipLines.join("\n");
				pill.style.display = "inline-flex";
			}

			function pwHandleIndexStatus(x, data, fromSwrCache) {
				if (!data) return;
				if (!fromSwrCache) {
					pwWriteSwrItem(PW_STATUS_SWR_KEY, data);
				}
				var globalOn = !!data.global_enabled;
				var tcpOn = !!data.tcp_status;
				var udpOn = !!data.udp_status;
				var dnsOn = !!data.dns_mode_status;
				var curInst = data.core_instance || (data.core_pid ? String(data.core_pid) : "");
				latestCoreInstance = curInst;
				var nowMs = Date.now();
				if (nowMs >= (window._pwReloadGraceUntil || 0)) {
					window._pwReloadPrevCore = "";
				}
				var pidConfirmed = !window._pwReloadPrevCore || (curInst !== "" && curInst !== window._pwReloadPrevCore);
				if (globalOn && tcpOn && dnsOn && pidConfirmed) {
					window._pwReloadGraceUntil = 0;
					window._pwReloadPrevCore = "";
				}
				var inReloadGrace = Date.now() < (window._pwReloadGraceUntil || 0);
				var allDown = (globalOn && !tcpOn && !udpOn && !dnsOn);
				var hasHardFault = !!(data.fault_alert && data.fault_alert.code);
				if (allDown && !hasHardFault) {
					if (_pwStartWaitSince === 0) _pwStartWaitSince = nowMs;
				} else {
					_pwStartWaitSince = 0;
				}
				var withinBootWait = (allDown && !hasHardFault && (nowMs - _pwStartWaitSince) < 12000);
				var starting = withinBootWait
					|| (globalOn && !hasHardFault && inReloadGrace && (!tcpOn || !dnsOn || !pidConfirmed));
				latestServiceRunning = !!(data.service_running || tcpOn || udpOn);
				latestLogbookIssues = Number(data.logbook_issues || 0);
				var wasStarting = svcStarting;
				svcStarting = starting;
				var justFinishedStarting = false;
				if (starting && lazyStartingDeadline === 0) {
					lazyStartingDeadline = Date.now() + 4500;
				} else if (!starting) {
					lazyStartingDeadline = 0;
					if (wasStarting) {
						justFinishedStarting = true;
						ipDeferredOnStarting = false;
						lazyDeferredOnStarting = false;
						scheduleIpRefresh(220, true);
						if (data.service_running) {
							scheduleLazyProbes(320, true);
						}
					}
				}

				window._pwGlobalEnabled = globalOn;
				isReturnHomeActive = !!data.is_returnhome;
				setDaemonBadge("status_tcp", "TCP", tcpOn, globalOn, starting);
				setDaemonBadge("status_udp", "UDP", udpOn, globalOn, starting);
				setDaemonBadge("status_dns", "DNS", dnsOn, globalOn, starting);
				updateLiveMetricsPill(data);
				latestConflictAlert = data.conflict_alert || null;
				latestTunDegraded = data.tun_degraded || null;
				renderSubQuotaCapsules(data.sub_quotas);
				renderSubQuotaAlerts(data.sub_quota_alerts);
				var ovStrip = document.getElementById("pw_override_bypass_strip");
				if (ovStrip) ovStrip.style.display = data.override_bypassed ? "block" : "none";
				var rsStrip = document.getElementById("pw_ruleset_degraded_strip");
				var rsBody = document.getElementById("pw_ruleset_degraded_body");
				if (rsStrip && rsBody) {
					var dg = data.degraded_rulesets;
					if (dg && Array.isArray(dg.items) && dg.items.length > 0 && !starting) {
						var names = dg.items.slice(0, 4).map(function(it) { return escSubHtml(it.name || it.tag || "rule-set"); }).join(", ");
						if (dg.items.length > 4) names += " (+" + (dg.items.length - 4) + ")";
						rsBody.innerHTML = "<b>📦 " + _kwlT("Rule-Set Empty Stub Guard Active") + " (" + dg.items.length + "):</b> "
							+ _kwlT("Corrupt or uncached rule-set file(s) were isolated to an empty stub so Sing-Box booted without dropping LAN:") + " <code>" + names + "</code>";
						rsStrip.style.display = "block";
					} else {
						rsStrip.style.display = "none";
					}
				}
				renderPathHealthStrip(data.path_health, starting);
				renderFaultAlert(data.fault_alert, starting);

				var routeTxt = document.getElementById("pw_active_route_txt");
				if (routeTxt) {
					routeTxt.textContent = "";
					var a = document.createElement("a");
					if (data.is_failover) {
						a.href = FAILOVER_URL;
						a.title = "" + _kwlT("Smart Optimal") + "";
					} else if (data.is_shunt) {
						a.href = SIMPLE_SHUNT_BASE;
						a.title = "" + _kwlT("Open Simple Shunt") + "";
					} else {
						a.href = NODE_LIST_URL;
						a.title = "" + _kwlT("Node Manage") + "";
					}
					a.className = "pw-outbound-link";
					var obPrefix = (typeof data.outbound_prefix === "string") ? data.outbound_prefix : "";
					var obName = (typeof data.outbound_name === "string" && data.outbound_name !== "")
						? data.outbound_name
						: (data.node_label || "" + _kwlT("Not Set") + "");
					var obProto = (typeof data.outbound_proto === "string") ? data.outbound_proto : "";
					var obRtt = Number(data.outbound_rtt || 0);
					if (obPrefix) {
						var spPref = document.createElement("span");
						spPref.className = "pw-ob-prefix";
						spPref.textContent = obPrefix;
						a.appendChild(spPref);
						var spSep = document.createElement("span");
						spSep.className = "pw-ob-sep";
						spSep.textContent = "›";
						a.appendChild(spSep);
					}
					var spNm = document.createElement("span");
					spNm.className = "pw-ob-name";
					spNm.textContent = obName;
					a.appendChild(spNm);
					if (obProto) {
						var spPr = document.createElement("span");
						spPr.className = "pw-ob-proto";
						spPr.textContent = obProto;
						a.appendChild(spPr);
					}
					if (obRtt > 0) {
						var spRt = document.createElement("span");
						spRt.className = "pw-ob-rtt" + (obRtt > 280 ? " is-slow" : (obRtt >= 130 ? " is-mid" : ""));
						spRt.textContent = obRtt + " ms";
						a.appendChild(spRt);
					}
					routeTxt.appendChild(a);
					routeTxt.title = data.node_label || obName;
				}
				latestModeState = {
					active_key: data.active_mode_key || "",
					override_active: !!(data.mode_override && data.mode_override.active),
					has_shunt: !!data.has_shunt_node,
					is_rh: !!data.is_returnhome
				};
				if (data.clock_skew && data.clock_skew.skewed) renderClockSkewStrip(data.clock_skew);
				var modeBadge = document.getElementById("pw_route_mode_badge");
				if (modeBadge) {
					var mTxt = data.mode_badge || "";
					modeBadge.style.display = mTxt ? "inline-flex" : "none";
					modeBadge.textContent = mTxt ? (mTxt + (data.is_returnhome ? "" : " ▾")) : "";
					modeBadge.className = "pw-mode-badge" + (data.is_returnhome ? " is-rh" : "");
					modeBadge.setAttribute("data-shunt", data.is_shunt ? "1" : "0");
				}
				var warpBadge = document.getElementById("pw_warp_guard_badge");
				if (warpBadge) {
					warpBadge.style.display = data.warp_clean_exit ? "inline-flex" : "none";
				}
				var foBadge = document.getElementById("pw_fo_guard_badge");
				if (foBadge) {
					foBadge.style.display = (data.failover_active && !data.is_failover) ? "inline-flex" : "none";
					foBadge.textContent = "" + _kwlT("Smart Optimal") + "" + (data.failover_rtt ? (" · " + data.failover_rtt + "ms") : "");
				}

				var toggleBtn = document.getElementById("pw_quick_toggle_btn");
				if (toggleBtn && !toggleBtn.disabled) {
					toggleBtn.className = "btn cbi-button " + (globalOn ? "cbi-button-remove" : "cbi-button-apply");
					toggleBtn.value = globalOn ? "" + _kwlT("Pause Service") + "" : "" + _kwlT("Start Now") + "";
				}
				var restartBtn = document.getElementById("pw_quick_restart_btn");
				if (restartBtn) {
					restartBtn.style.display = globalOn ? "" : "none";
				}

				var stableNodeId = (typeof data.effective_node_id === "string")
					? data.effective_node_id
					: String(data.node_label || "").replace(/\s*\(\d+\s*ms\)\s*$/i, "");
				var stableModeKey = data.active_mode_key || data.mode_badge || "";
				var sig = (data.service_running ? "1" : "0") + "|" + stableNodeId + "|" + stableModeKey + "|" + (data.is_returnhome ? "rh" : "ob");
				if (lastSvcSig === null || justFinishedStarting) {
					lastSvcSig = sig;
				} else if (sig !== lastSvcSig) {
					lastSvcSig = sig;
					if (!fromSwrCache) {
						pwInvalidateExitDependentStrips(1400);
					}
					if (!starting && (Date.now() - lastAutoProbeTs > 5000)) {
						scheduleIpRefresh(1200);
						if (data.service_running) {
							scheduleLazyProbes(1400, true);
						}
					}
					var lsBox = document.getElementById("_pw_liveswitch_box");
					if (lsBox && lsBox.style.display !== "none") {
						window.pwLoadLiveSwitch(false);
					}
				}
			}

			function consumeQuickstartToast() {
				try {
					var rawQs = sessionStorage.getItem("kwall_qs_toast");
					if (!rawQs) return;
					sessionStorage.removeItem("kwall_qs_toast");
					var qs = JSON.parse(rawQs);
					if (!qs || !qs.node) return;
					window._pwGlobalEnabled = true;
					window.pwMarkServiceReloading(6);
					var rttPart = (qs.rtt && qs.rtt > 0) ? (" (" + qs.rtt + "ms)") : "";
					var cntPart = (qs.total && qs.total > 1) ? (" · " + qs.total + " " + _kwlT("nodes") + "") : "";
					var msg = "⚡ " + _kwlT("Optimal node selected") + ": " + qs.node + rttPart + cntPart;
					setTimeout(function() {
						if (window.pwToast) window.pwToast(msg, "ok");
					}, 180);
				} catch (e) {}
			}

			function consumeApplyReloadToast() {
				try {
					var rawAp = sessionStorage.getItem("kwall_apply_toast");
					if (!rawAp) return;
					sessionStorage.removeItem("kwall_apply_toast");
					var ap = JSON.parse(rawAp);
					if (!ap || (Date.now() - (Number(ap.ts) || 0) > 12000)) return;
					var msg = "";
					if (ap.mode === "hot_switch" || ap.mode === "hot_kernel") {
						msg = "⚡ " + _kwlT("Zero-drop hot-switched") + "";
					} else if (ap.mode === "fast_core") {
						msg = "⚡ " + _kwlT("Fast core hot-reloaded (zero firewall interruption, DNS/FakeIP refreshed)") + "";
					} else if (ap.mode === "full_reload") {
						msg = "✓ " + _kwlT("Configuration applied & service reloaded") + "";
					}
					if (msg && window.pwToast) {
						setTimeout(function() { window.pwToast(msg, "ok"); }, 140);
					}
				} catch (e) {}
			}

			function initLazyNetworkProbes() {
				consumeQuickstartToast();
				consumeApplyReloadToast();
				runIdle(function() {
					scheduleIpRefresh(200);
					scheduleLazyProbes(550);
				});
			}
			if (document.readyState === "complete") {
				initLazyNetworkProbes();
			} else {
				window.addEventListener("load", initLazyNetworkProbes, { once: true });
			}

			window.pwJumpRoutingMode = function() {
				var badge = document.getElementById("pw_route_mode_badge");
				if (badge && badge.getAttribute("data-shunt") === "1") {
					window.location.href = SIMPLE_SHUNT_BASE;
					return;
				}
				var targets = [
					document.querySelector('[id$="-_returnhome_preset"]'),
					document.querySelector('[id$="-_proxy_preset"]'),
					document.querySelector('[id$="-network_mode"]')
				];
				for (var i = 0; i < targets.length; i++) {
					var el = targets[i];
					if (el && el.offsetParent !== null) {
						el.scrollIntoView({ behavior: "smooth", block: "center" });
						var ctrl = el.querySelector("select, input");
						if (ctrl) ctrl.focus();
						return;
					}
				}
			};

			window.pwOpenQuickSetup = function() {
				var box = document.getElementById("_pw_quickstart_box");
				if (box) {
					box.style.display = "";
					try { box.scrollIntoView({ behavior: "smooth", block: "nearest" }); } catch (e) {}
					var ta = document.getElementById("pw_qs_input");
					if (ta) ta.focus();
				} else {
					window.location.href = '' + __KWL_C_global_status_0.V.url_node_list + '?tab=list&open_import=1';
				}
			};

			window.pwToggleQuickSetup = function() {
				var box = document.getElementById("_pw_quickstart_box");
				if (!box) {
					window.pwOpenQuickSetup();
					return;
				}
				var isHidden = (box.style.display === "none") || (typeof window.getComputedStyle === "function" && window.getComputedStyle(box).display === "none");
				if (isHidden) {
					window.pwOpenQuickSetup();
				} else {
					box.style.display = "none";
				}
			};

			window.pwCheckAllSites = function() {
				probeAlertDismissedSig = "";
				clearLazyProbeTimers();
				PROBE_TARGETS.forEach(function(item) {
					window.check_connect(item.type, item.url);
				});
				window.pwRefreshIp(true);
			};

			window.pwMarkServiceReloading = function(sec, expectNewPid) {
				window._pwReloadGraceUntil = Date.now() + ((sec || 6) * 1000);
				window._pwReloadPrevCore = (expectNewPid && latestCoreInstance) ? latestCoreInstance : "";
				if (window._pwGlobalEnabled) {
					setDaemonBadge("status_tcp", "TCP", false, true, true);
					setDaemonBadge("status_udp", "UDP", false, true, true);
					setDaemonBadge("status_dns", "DNS", false, true, true);
				}
			};

			var qsPreviewTimer = null;
			var qsUnwrappedUrl = "";
			window.pwLoadQuickStartQr = function(file) {
				if (!file || typeof window.pwDecodeQrImageFile !== "function") return;
				window.pwDecodeQrImageFile(file, function(ok, text) {
					if (!ok || !text) {
						if (window.pwToast) window.pwToast("" + _kwlT("No QR code detected in this image; please try a clearer screenshot.") + "", "warn");
						return;
					}
					var inp = document.getElementById("pw_qs_input");
					if (inp) {
						inp.value = (inp.value.trim() ? (inp.value.trim() + "\n") : "") + text;
						if (window.pwScheduleQsPreview) window.pwScheduleQsPreview();
						if (window.pwToast) window.pwToast("📷 " + _kwlT("QR code decoded successfully") + "", "ok");
					}
				});
			};
			(function() {
				var qLbl = document.getElementById("pw_qs_qr_lbl");
				if (qLbl && window.pwHasNativeQrDecoder && window.pwHasNativeQrDecoder()) qLbl.style.display = "inline";
				var qInp = document.getElementById("pw_qs_input");
				if (qInp && !qInp.dataset.qrPasteBound) {
					qInp.dataset.qrPasteBound = "1";
					qInp.addEventListener("paste", function(ev) {
						var items = ev.clipboardData && ev.clipboardData.items;
						if (!items) return;
						for (var i = 0; i < items.length; i++) {
							if (items[i].type && items[i].type.indexOf("image/") === 0) {
								var b = items[i].getAsFile();
								if (b) { ev.preventDefault(); window.pwLoadQuickStartQr(b); return; }
							}
						}
					});
				}
			})();
			window.pwLoadQuickStartFile = function(file) {
				if (!file) return;
				if (file.type && file.type.indexOf("image/") === 0) {
					window.pwLoadQuickStartQr(file);
					return;
				}
				var reader = new FileReader();
				reader.onload = function(ev) {
					var ta = document.getElementById("pw_qs_input");
					if (ta) {
						ta.value = String(ev.target.result || "");
						window.pwScheduleQsPreview();
					}
				};
				reader.readAsText(file);
			};

			window.pwScheduleQsPreview = function() {
				if (qsPreviewTimer) clearTimeout(qsPreviewTimer);
				qsPreviewTimer = setTimeout(function() {
					var ta = document.getElementById("pw_qs_input");
					var bar = document.getElementById("pw_qs_preview_bar");
					if (!ta || !bar) return;
					var txt = ta.value.trim();
					qsUnwrappedUrl = "";
					if (!txt) { bar.style.display = "none"; return; }
					var fd = new FormData();
					fd.append("mode", "preview");
					fd.append("content", txt);
					fetch('' + __KWL_C_global_status_0.V.url_smart_import + '', { method: "POST", body: fd })
						.then(function(r) { return r.json(); })
						.then(function(res) {
							bar.style.display = "block";
							if (res && res.ok && res.kind === "subscription") {
								var subCnt = Number(res.count || 1);
								qsUnwrappedUrl = (subCnt === 1) ? (res.url || "") : "";
								bar.innerHTML = '<span class="pw-pill pw-pill-blue">📡 ' + _kwlT("Detected Subscription URL") + '' + (subCnt > 1 ? (' ×' + subCnt) : '') + (res.unwrapped ? ' (' + _kwlT("Protocol Unwrapped") + ')' : '') + '</span> <code style="font-size:11.5px;word-break:break-all;">' + escHtml(res.url) + (subCnt > 1 ? ' …' : '') + '</code>';
								var gInp = document.getElementById("pw_qs_group");
								if (gInp && !gInp.value && subCnt === 1 && res.name) gInp.value = res.name;
							} else if (res && res.ok && res.kind === "nodes") {
								var ex = (res.provider_count > 0) ? (' + ' + res.provider_count + ' proxy-providers') : '';
								bar.innerHTML = '<span class="pw-pill pw-pill-green">🧩 ' + escHtml(res.format || "Nodes") + ' · ' + (res.count || 0) + ' ' + _kwlT("nodes") + '' + escHtml(ex) + '</span>';
							} else {
								bar.innerHTML = '<span class="pw-pill pw-pill-amber">' + escHtml((res && res.message) || "" + _kwlT("Unrecognized format") + "") + '</span>';
							}
						}).catch(function() {});
				}, 220);
			};

			window.pwQuickToggle = function() {
				var btn = document.getElementById("pw_quick_toggle_btn");
				if (!btn || btn.disabled) return;
				var act = window._pwGlobalEnabled ? "stop" : "start";
				btn.disabled = true;
				btn.value = "" + _kwlT("Processing, please wait…") + "";
				if (act === "start") window.pwMarkServiceReloading(7);
				window.pwNotifyStatusMutation(); XHR.get('' + __KWL_C_global_status_0.V.url_quick_toggle + '', { act: act }, function(x, res) {
					btn.disabled = false;
					if (x && x.status == 200 && res && res.code == 1) {
						window._pwGlobalEnabled = (act === "start");
						var mainChk = document.querySelector('input[type="checkbox"][name$=".enabled"]');
						if (mainChk) mainChk.checked = window._pwGlobalEnabled;
						btn.className = "btn cbi-button " + (window._pwGlobalEnabled ? "cbi-button-remove" : "cbi-button-apply");
						btn.value = window._pwGlobalEnabled ? "" + _kwlT("Pause Service") + "" : "" + _kwlT("Start Now") + "";
						var rBtn = document.getElementById("pw_quick_restart_btn");
						if (rBtn) rBtn.style.display = window._pwGlobalEnabled ? "" : "none";
						setDaemonBadge("status_tcp", "TCP", false, window._pwGlobalEnabled, window._pwGlobalEnabled);
						setDaemonBadge("status_udp", "UDP", false, window._pwGlobalEnabled, window._pwGlobalEnabled);
						setDaemonBadge("status_dns", "DNS", false, window._pwGlobalEnabled, window._pwGlobalEnabled);
						if (window.pwToast) window.pwToast(window._pwGlobalEnabled ? "" + _kwlT("KWall starting in background…") + "" : "" + _kwlT("KWall paused.") + "", "ok");
						if (!window._pwGlobalEnabled) {
							clearLazyProbeTimers();
							scheduleIpRefresh(2200);
						}
					} else {
						window._pwReloadGraceUntil = 0;
						btn.value = window._pwGlobalEnabled ? "" + _kwlT("Pause Service") + "" : "" + _kwlT("Start Now") + "";
						var errMsg = (res && res.data && res.data.message) ? res.data.message : "" + _kwlT("Error") + "";
						if (window.pwToast) window.pwToast(errMsg, "err"); else alert(errMsg);
						if (act === "start") window.pwOpenQuickSetup();
					}
				});
			};

			window.pwQuickRestart = function(btn) {
				if (!btn || btn.disabled) return;
				var orig = btn.value;
				btn.disabled = true;
				btn.value = "" + _kwlT("Processing, please wait…") + "";
				window.pwMarkServiceReloading(8, true);
				window.pwNotifyStatusMutation(); XHR.get('' + __KWL_C_global_status_0.V.url_quick_toggle + '', { act: "restart" }, function() {
					if (window.pwToast) window.pwToast("" + _kwlT("Reloading KWall core smoothly…") + "", "info");
					setTimeout(pwRunIndexStatusPoll, 900);
					setTimeout(pwRunIndexStatusPoll, 2100);
					setTimeout(function() {
						btn.disabled = false;
						btn.value = orig;
					}, 1600);
				});
			};

			window.pwSubmitQuickSetup = function(btn, autoStart) {
				var isAutoStart = (autoStart !== false);
				var ta = document.getElementById("pw_qs_input");
				var raw = ta ? ta.value.replace(/\r\n|\r/g, "\n").trim() : "";
				if (qsUnwrappedUrl && !raw.includes("\n")) raw = qsUnwrappedUrl;
				if (!raw) {
					if (ta) ta.focus();
					return;
				}
				if (typeof decodeIfBase64 === "function" && raw.charAt(0) !== "{" && raw.charAt(0) !== "[" && raw.indexOf("://") === -1 && raw.indexOf("proxies:") === -1 && raw.indexOf("proxy-providers:") === -1 && !/(?:^|\n)\s*\[Proxy\]/i.test(raw)) {
					raw = decodeIfBase64(raw);
				}
				var group = (document.getElementById("pw_qs_group")?.value || "").trim();
				var origTxt = btn.value;
				var busyTxt = isAutoStart ? "" + _kwlT("Importing & selecting optimal node…") + "" : "" + _kwlT("Processing, please wait…") + "";
				var sibBtn1 = document.getElementById("pw_qs_submit_btn");
				var sibBtn2 = document.getElementById("pw_qs_import_only_btn");
				function setQsDisabled(dis) {
					if (btn) btn.disabled = dis;
					if (sibBtn1) sibBtn1.disabled = dis;
					if (sibBtn2) sibBtn2.disabled = dis;
				}
				setQsDisabled(true);
				btn.value = busyTxt;

				var chunkSize = 32768;
				var totalChunks = Math.max(1, Math.ceil(raw.length / chunkSize));
				var uploadId = Date.now().toString(36) + "_" + Math.random().toString(36).slice(2, 9);
				var idx = 0;
				function sendChunk() {
					if (totalChunks > 1) {
						btn.value = busyTxt + " (" + (idx + 1) + "/" + totalChunks + ")";
					}
					var fd = new FormData();
					fd.append("upload_id", uploadId);
					fd.append("chunk", raw.substring(idx * chunkSize, (idx + 1) * chunkSize));
					fd.append("chunk_index", idx);
					fd.append("total_chunks", totalChunks);
					fd.append("group", group);
					fd.append("auto_start", isAutoStart ? "1" : "0");
					fetch('' + __KWL_C_global_status_0.V.url_quick_setup + '', { method: "POST", body: fd })
						.then(function(r) { return r.json(); })
						.then(function(res) {
							if (!res || res.code !== 1) {
								setQsDisabled(false);
								btn.value = origTxt;
								var em = (res && res.data && res.data.message) ? res.data.message : "" + _kwlT("Error") + ""; if (window.pwToast) window.pwToast(em, "err"); else alert(em);
								return;
							}
							idx++;
							if (idx < totalChunks) {
								sendChunk();
							} else {
								if (res.data && res.data.mode === "subscribe" && window.pwOpenSubscribeModal) {
									var targetRedir = (res.data && res.data.redirect) ? res.data.redirect : (isAutoStart ? '' + __KWL_C_global_status_0.V.url_settings + '' : '' + __KWL_C_global_status_0.V.url_node_list + '');
									var modalOpts = isAutoStart ? {
										hideGoOnError: true,
										onClose: function(done, finalStatus) {
											setQsDisabled(false);
											btn.value = origTxt;
											if (done && finalStatus !== "error") {
												window.location.href = '' + __KWL_C_global_status_0.V.url_settings + '';
											}
										}
									} : {
										hideGoOnError: true,
										redirectUrl: targetRedir,
										goText: "" + _kwlT("View Node List") + "",
										doneTpl: "" + _kwlT("Subscription completed, opening Node List in %s seconds...") + "",
										warnTpl: "" + _kwlT("Subscription finished with warnings, opening Node List in %s seconds...") + "",
									onClose: function(done, finalStatus) {
											setQsDisabled(false);
											btn.value = origTxt;
											if (done && finalStatus !== "error") {
												window.location.href = targetRedir;
											}
										}
									};
									window.pwOpenSubscribeModal(modalOpts);
								} else {
									if (isAutoStart && res.data && res.data.selected_node) {
										try {
											sessionStorage.setItem("kwall_qs_toast", JSON.stringify({
												node: res.data.selected_node,
												rtt: res.data.selected_rtt || 0,
												total: res.data.imported_count || res.data.total_pool || 1
											}));
										} catch (e) {}
									}
									if (isAutoStart) {
										var mainChk = document.querySelector('input[type="checkbox"][name$=".enabled"]');
										if (mainChk) mainChk.checked = true;
									}
									window.location.href = (res.data && res.data.redirect) ? res.data.redirect : (isAutoStart ? '' + __KWL_C_global_status_0.V.url_settings + '' : '' + __KWL_C_global_status_0.V.url_node_list + '');
								}
							}
						})
						.catch(function() {
							setQsDisabled(false);
							btn.value = origTxt;
							if (window.pwToast) window.pwToast("" + _kwlT("Network Error") + "", "err"); else alert("" + _kwlT("Network Error") + "");
						});
				}
				sendChunk();
			};

			window._pwApplyProbeResult = function(type, rv) {
				var s = document.getElementById("_" + type + "_status");
				if (!s) return;
				var chip = s.closest(".pw-probe-chip");
				if (chip) chip.removeAttribute("data-busy");
					var probeOk = false;
					if (rv && rv.ping_type === "curl") {
						probeOk = true;
						var msNum = parseFloat(rv.use_time);
						var msLabel = (!isNaN(msNum) ? Math.max(1, Math.round(msNum)) : rv.use_time) + " ms";
						var latencyTip = "" + _kwlT("HTTP request latency, for reference only") + ": " + rv.use_time + " ms\n" + _kwlT("Initial handshake time") + ": " + rv.handshake_time + " ms";
						if (rv.region_blocked) {
							s.className = "pw-probe-val is-warn";
							s.textContent = "" + _kwlT("Region Restricted") + " · " + msLabel;
							if (chip) {
								chip.title = "" + _kwlT("Exit node region is not supported by this service (HTTP 403)") + "\n" + latencyTip;
							}
						} else if (rv.access_denied) {
							s.className = "pw-probe-val is-warn";
							s.textContent = "" + _kwlT("Restricted") + " · " + msLabel;
							if (chip) {
								chip.title = "" + _kwlT("Connected, but exit IP was denied by target (HTTP 403)") + "\n" + latencyTip;
							}
						} else {
							if (!isNaN(msNum)) {
								s.className = "pw-probe-val " + (msNum < 1000 ? "is-ok" : (msNum < 2000 ? "is-warn" : "is-err"));
							} else {
								s.className = "pw-probe-val is-ok";
							}
							s.textContent = msLabel;
							if (chip) {
								chip.title = latencyTip;
							}
						}
					} else if (rv && rv.status) {
						probeOk = true;
						s.className = "pw-probe-val is-ok";
						s.textContent = "OK";
					} else {
						s.className = "pw-probe-val is-err";
						s.textContent = "" + _kwlT("Timeout") + "";
						if (chip) chip.title = "" + _kwlT("Problem detected!") + "";
					}
				if (Object.prototype.hasOwnProperty.call(probeStates, type)) {
					probeStates[type] = probeOk ? "ok" : "timeout";
					syncFaultBanner();
				}
			};

			window.check_connect = function(type, url) {
				var s = document.getElementById("_" + type + "_status");
				if (!s) return false;
				var chip = s.closest(".pw-probe-chip");
				if (chip && chip.getAttribute("data-busy") === "1") return false;
				if (chip) {
					chip.setAttribute("data-busy", "1");
					chip.title = "" + _kwlT("HTTP request latency, for reference only") + "";
				}
				if (Object.prototype.hasOwnProperty.call(probeStates, type)) probeStates[type] = "busy";
				s.className = "pw-probe-val is-busy";
				s.textContent = "···";
				XHR.get('' + __KWL_C_global_status_0.V.url_connect_status + '', { type: type, url: url }, function(x, rv) {
					window._pwApplyProbeResult(type, rv);
				});
				return false;
			};
		})();
