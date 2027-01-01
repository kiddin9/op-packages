/* KWall Static View Bundle: rule_rule_version_0 (browser-cached, named context) */
var __KWL_C_rule_rule_version_0 = (window.kwlPopCtx ? window.kwlPopCtx('rule_rule_version_0') : ((window.__KWL_Q && window.__KWL_Q.rule_rule_version_0 && window.__KWL_Q.rule_rule_version_0.shift()) || { V: {}, R: {} }));
var _kwlT = window._kwlT || function(k) { return (window._KWL_I18N && window._KWL_I18N[k] != null) ? window._KWL_I18N[k] : k; };
(function() {
		var TXT_AUTO_OFF = (__KWL_C_rule_rule_version_0.R.i18n_auto_update_disabled);
		var TXT_AUTO_EMPTY = (__KWL_C_rule_rule_version_0.R.i18n_auto_update_enabled_no);
		var TXT_AUTO_DAILY = (__KWL_C_rule_rule_version_0.R.i18n_daily);
		var TXT_AUTO_WEEKLY = (__KWL_C_rule_rule_version_0.R.i18n_every_monday);
		var TXT_AUTO_EVERY = (__KWL_C_rule_rule_version_0.R.i18n_every_s_hours);
		var TXT_AUTO_PREFIX = (__KWL_C_rule_rule_version_0.R.i18n_auto_update);
		var TXT_AUTO_ITEMS = (__KWL_C_rule_rule_version_0.R.i18n_d_selected);

		window.pwRefreshAutoUpdateBadge = function() {
			var badge = document.getElementById("pw_rule_auto_badge");
			if (!badge) return;
			var weekEl = document.querySelector('select[name$=".update_week_mode"], input[type="hidden"][name$=".update_week_mode"]');
			var timeEl = document.querySelector('input[name$=".update_time_mode"]:not([type="hidden"]), select[name$=".update_time_mode"], input[type="hidden"][name$=".update_time_mode"]');
			var ivEl = document.querySelector('select[name$=".update_interval_mode"], input[type="hidden"][name$=".update_interval_mode"]');
			var w = weekEl ? String(weekEl.value || "") : (__KWL_C_rule_rule_version_0.R.cur_week);
			var timeRow = document.querySelector('div.cbi-value[id$="-update_time_mode"]');
			var ivRow = document.querySelector('div.cbi-value[id$="-update_interval_mode"]');
			if (timeRow) {
				var nextTimeDisp = (w === "7" || w === "1") ? "" : "none";
				if (timeRow.style.display !== nextTimeDisp) timeRow.style.display = nextTimeDisp;
			}
			if (ivRow) {
				var nextIvDisp = (w === "8") ? "" : "none";
				if (ivRow.style.display !== nextIvDisp) ivRow.style.display = nextIvDisp;
			}

			var boxes = document.querySelectorAll('#_rule_div .cbi-input-checkbox');
			var checkedCnt = 0;
			for (var i = 0; i < boxes.length; i++) {
				if (boxes[i].checked) checkedCnt++;
			}

			var nextCls = "pw-rule-auto-badge";
			var nextTxt = "";
			if (!w) {
				nextTxt = "○ " + TXT_AUTO_OFF;
			} else if (checkedCnt === 0) {
				nextCls += " is-warn";
				nextTxt = "● " + TXT_AUTO_EMPTY;
			} else {
				var sched = "";
				var tm = (timeEl && timeEl.value) ? timeEl.value : (__KWL_C_rule_rule_version_0.R.cur_time);
				if (w === "8") {
					var iv = (ivEl && ivEl.value) ? ivEl.value : (__KWL_C_rule_rule_version_0.R.cur_iv);
					sched = TXT_AUTO_EVERY.replace("%s", iv);
				} else if (w === "7") {
					sched = TXT_AUTO_DAILY + " " + tm;
				} else {
					sched = TXT_AUTO_WEEKLY + " " + tm;
				}
				nextCls += " is-on";
				nextTxt = "● " + TXT_AUTO_PREFIX + " " + sched + " (" + TXT_AUTO_ITEMS.replace("%d", String(checkedCnt)) + ")";
			}
			if (badge.className !== nextCls) badge.className = nextCls;
			if (badge.textContent !== nextTxt) badge.textContent = nextTxt;
		};

		window.pwSelectAllRules = function(state) {
			var boxes = document.querySelectorAll('#_rule_div .cbi-input-checkbox');
			for (var i = 0; i < boxes.length; i++) {
				if (boxes[i].checked !== !!state) {
					boxes[i].checked = !!state;
					boxes[i].dispatchEvent(new Event('change', { bubbles: true }));
				}
			}
			window.pwRefreshAutoUpdateBadge();
			return false;
		};

		var matchSchedTarget = function(el) {
			if (!el) return false;
			var ident = String((el.name || "") + " " + (el.id || ""));
			return ident.indexOf(".update_week_mode") !== -1
				|| ident.indexOf(".update_time_mode") !== -1
				|| ident.indexOf(".update_interval_mode") !== -1;
		};
		['change', 'cbi-dropdown-change', 'widget-change'].forEach(function(evName) {
			document.addEventListener(evName, function(ev) {
				if (ev && matchSchedTarget(ev.target)) {
					setTimeout(window.pwRefreshAutoUpdateBadge, 20);
				}
			});
		});

		document.addEventListener('DOMContentLoaded', window.pwRefreshAutoUpdateBadge);
		document.addEventListener('luci-loaded', window.pwRefreshAutoUpdateBadge);
	})();

	function run_rule_update_request(btn, targetListStr) {
		var origIsInput = (btn.tagName === "INPUT");
		var origText = origIsInput ? btn.value : btn.textContent;
		var allBtns = document.querySelectorAll('#_rule_div .pw-rule-single-btn, #update_rules_btn');
		allBtns.forEach(function(b) { b.disabled = true; });
		if (origIsInput) btn.value = '' + _kwlT("Updating...") + ''; else btn.textContent = '' + _kwlT("Updating...") + '';

		var restoreBtns = function() {
			allBtns.forEach(function(b) { b.disabled = false; });
			if (origIsInput) btn.value = origText; else btn.textContent = origText;
		};

		XHR.get('' + __KWL_C_rule_rule_version_0.V.url_update_rules + '', {
				update: targetListStr
			},
			function(x, data) {
				if (x && x.status == 200 && (!data || data.code !== 0)) {
					if (window.pwOpenSubscribeModal) {
						window.pwOpenSubscribeModal({
							title: "" + _kwlT("Rule Update Log") + "",
							statusUrl: '' + __KWL_C_rule_rule_version_0.V.url_rule_update_status + '',
							runningText: "" + _kwlT("Downloading and verifying selected rule files, please wait...") + "",
							doneText: "" + _kwlT("Rule update completed.") + "",
							warnText: "" + _kwlT("Rule update finished with warnings.") + "",
							errMsg: "" + _kwlT("Rule update failed. Please check the log below.") + "",
							autoRedirect: false,
							onClose: function(done) {
								restoreBtns();
								if (done) {
									window.location.reload();
								}
							}
						});
					} else {
						restoreBtns();
						window.location.reload();
					}
				} else {
					if (window.pwToast) window.pwToast((data && data.message) || "" + _kwlT("Error") + "", "info"); else alert((data && data.message) || "" + _kwlT("Error") + "");
					restoreBtns();
				}
			}
		);
	}

	function update_single_rule(ev, btn, ruleKey) {
		if (ev) {
			if (ev.preventDefault) ev.preventDefault();
			if (ev.stopPropagation) ev.stopPropagation();
		}
		if (!btn || btn.disabled || !ruleKey) return false;
		run_rule_update_request(btn, ruleKey);
		return false;
	}

	function update_rules(btn) {
		var div = document.getElementById('_rule_div');
		var domList = div ? div.querySelectorAll('.cbi-input-checkbox') : [];
		var checkBoxList = [];
		for (var i = 0; i < domList.length; i++) {
			var dom = domList[i];
			if (dom.type === 'checkbox' && dom.checked) {
				checkBoxList.push(dom.getAttribute('data-rule-key') || dom.name);
			}
		}
		if (checkBoxList.length === 0) {
			if (window.pwToast) window.pwToast("" + _kwlT("Please select at least one rule item to update.") + "", "info"); else alert("" + _kwlT("Please select at least one rule item to update.") + "");
			return;
		}
		run_rule_update_request(btn, checkBoxList.join(","));
	}


	(function() {
		function escRs(s) {
			return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
		}
		function fmtBytesRs(b) {
			var n = Number(b) || 0;
			if (n >= 1048576) return (n / 1048576).toFixed(1) + " MB";
			if (n >= 1024) return Math.round(n / 1024) + " KB";
			return n + " B";
		}
		window.pwLoadExternalRulesets = function(manualBtn) {
			var wrap = document.getElementById("pw_ext_rulesets_wrap");
			var body = document.getElementById("pw_ext_rulesets_body");
			var cntEl = document.getElementById("pw_ext_rs_cnt");
			var cleanBtn = document.getElementById("pw_ext_rs_clean_btn");
			if (!body) return;
			var origBtnTxt = "";
			if (manualBtn) {
				origBtnTxt = manualBtn.dataset.origText || manualBtn.textContent;
				manualBtn.dataset.origText = origBtnTxt;
				manualBtn.disabled = true;
				manualBtn.textContent = "" + _kwlT("Check...") + "";
			}
			XHR.get('' + __KWL_C_rule_rule_version_0.V.url_external_rulesets_action + '', { act: "list" }, function(x, res) {
				if (manualBtn) {
					manualBtn.disabled = false;
					manualBtn.textContent = origBtnTxt;
				}
				if (!res || !res.ok) {
					body.textContent = "" + _kwlT("Failed to inspect external rule-set caches.") + "";
					if (manualBtn && window.pwToast) window.pwToast("" + _kwlT("Failed to inspect external rule-set caches.") + "", "warn");
					return;
				}
				var items = res.items || [];
				var orphanCnt = Number(res.orphan_count) || 0;
				if (wrap) {
					wrap.style.display = (items.length > 0 || orphanCnt > 0) ? "block" : "none";
				}
				if (cntEl) cntEl.textContent = String(items.length);
				if (cleanBtn) {
					if (orphanCnt > 0) {
						cleanBtn.style.display = "inline-flex";
						cleanBtn.textContent = "🧹 " + _kwlT("Clean Orphan Caches") + " (" + orphanCnt + " · " + fmtBytesRs(res.orphan_bytes) + ")";
					} else {
						cleanBtn.style.display = "none";
					}
				}
				if (manualBtn && window.pwToast) {
					window.pwToast("" + _kwlT("Remote Rule-Set Cache") + ": " + items.length, "ok");
				}
				if (!items.length) {
					body.innerHTML = '<span style="opacity:0.75;">' + _kwlT("No external custom rule-set URLs referenced in Simple Shunt rules. Built-in SRS rule-sets are verified automatically.") + '</span>';
					return;
				}
				var h = '<div style="display:flex;flex-direction:column;gap:6px;">';
				items.forEach(function(it) {
					var stPill = it.valid
						? ('<span class="pw-pill pw-pill-green" style="font-size:10.5px;">✓ ' + escRs(it.integrity || it.format) + '</span>')
						: (it.cached ? '<span class="pw-pill pw-pill-amber" style="font-size:10.5px;">⚠ ' + _kwlT("Corrupt / Unverified") + '</span>' : '<span class="pw-pill pw-pill-slate" style="font-size:10.5px;">' + _kwlT("Not Cached") + '</span>');
					var meta = [];
					if (it.size > 0) meta.push(fmtBytesRs(it.size));
					if (it.updated_str) meta.push(it.updated_str);
					if (it.rules && it.rules.length) {
						meta.push(it.rules.map(function(r) { return r.remarks; }).join(", "));
					}
					h += '<div class="pw-rule-item" style="padding:7px 10px;">'
						+ '<div style="min-width:0;flex:1 1 240px;">'
						+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;"><code style="font-size:11.5px;word-break:break-all;">' + escRs(it.url) + '</code>' + stPill + '</div>'
						+ (meta.length ? ('<div style="font-size:11px;opacity:0.74;margin-top:2px;">' + escRs(meta.join(" · ")) + '</div>') : '')
						+ '</div>'
						+ '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:2px 8px;font-size:11.5px;" data-u="' + escRs(it.url) + '" onclick="window.pwRefreshSingleExtRuleset(this.getAttribute(\'data-u\'), this)">↻ ' + _kwlT("Update") + '</button>'
						+ '</div>';
				});
				h += '</div>';
				body.innerHTML = h;
			});
		};
		window.pwRefreshSingleExtRuleset = function(url, btn) {
			if (!url || (btn && btn.disabled)) return;
			if (btn) btn.disabled = true;
			var fd = new FormData();
			fd.append("act", "refresh_one");
			fd.append("url", url);
			fetch('' + __KWL_C_rule_rule_version_0.V.url_external_rulesets_action + '', { method: "POST", body: fd }).then(function(r) { return r.json(); }).then(function(res) {
				if (btn) btn.disabled = false;
				if (res && res.ok) {
					if (window.pwToast) window.pwToast("✓ " + _kwlT("External rule-set verified & updated") + "", "ok");
				} else {
					if (window.pwToast) window.pwToast("⚠ " + _kwlT("Upstream rule-set invalid or unreachable; previous valid cache kept safe.") + "", "warn");
				}
				window.pwLoadExternalRulesets();
			}).catch(function() { if (btn) btn.disabled = false; });
		};
		window.pwCleanOrphanExternalRulesets = function(btn) {
			if (btn) btn.disabled = true;
			var fd = new FormData();
			fd.append("action", "clean_orphans");
			fetch('' + __KWL_C_rule_rule_version_0.V.url_srs_inspector + '', { method: "POST", body: fd }).then(function(r) { return r.json(); }).then(function(res) {
				if (btn) btn.disabled = false;
				if (res && res.ok && window.pwToast) {
					window.pwToast("✓ " + _kwlT("Cleaned unreferenced rule-set caches") + "", "ok");
				}
				window.pwLoadExternalRulesets();
			}).catch(function() { if (btn) btn.disabled = false; });
		};
		document.addEventListener("DOMContentLoaded", function() { setTimeout(function() { window.pwLoadExternalRulesets(); }, 120); });
	})();

	function rollback_rules(btn, type) {
		var ori_val = btn.value;
		btn.disabled = true;
		btn.value = '' + _kwlT("Rollbacking...") + '';
		XHR.get('' + __KWL_C_rule_rule_version_0.V.url_rollback_rules + '', {
			type: type
			},
			function(x, data) {
				if (x && x.status == 200 && data && data.code == 1) {
					if (window.pwToast) window.pwToast("" + _kwlT("Success") + "", "info"); else alert("" + _kwlT("Success") + "");
					window.location.reload();
				} else {
					if (window.pwToast) window.pwToast("" + _kwlT("Error") + "", "info"); else alert("" + _kwlT("Error") + "");
					btn.disabled = false;
					btn.value = ori_val;
				}
			}
		);
	}
