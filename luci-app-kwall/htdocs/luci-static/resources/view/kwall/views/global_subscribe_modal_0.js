/* KWall Static View Bundle: global_subscribe_modal_0 (browser-cached, named context) */
var __KWL_C_global_subscribe_modal_0 = (window.kwlPopCtx ? window.kwlPopCtx('global_subscribe_modal_0') : ((window.__KWL_Q && window.__KWL_Q.global_subscribe_modal_0 && window.__KWL_Q.global_subscribe_modal_0.shift()) || { V: {}, R: {} }));
var _kwlT = window._kwlT || function(k) { return (window._KWL_I18N && window._KWL_I18N[k] != null) ? window._KWL_I18N[k] : k; };
(function() {
	if (window.pwOpenSubscribeModal) return;

	var I18N = {
		title: "" + __KWL_C_global_subscribe_modal_0.V.i18n_subscription_log + "",
		close: "" + __KWL_C_global_subscribe_modal_0.V.i18n_close + "",
		goSettings: "" + __KWL_C_global_subscribe_modal_0.V.i18n_go_to_basic_settings + "",
		running: "" + __KWL_C_global_subscribe_modal_0.V.i18n_fetching_and_parsing_subscription + "",
		doneTpl: "" + __KWL_C_global_subscribe_modal_0.V.i18n_subscription_completed_redirecting_to + "",
		warnTpl: "" + __KWL_C_global_subscribe_modal_0.V.i18n_subscription_finished_with_warnings + "",
		errMsg: "" + __KWL_C_global_subscribe_modal_0.V.i18n_subscription_failed_auto_redirect + "",
		pausedMsg: "" + __KWL_C_global_subscribe_modal_0.V.i18n_auto_redirect_paused + "",
		pauseBtn: "" + __KWL_C_global_subscribe_modal_0.V.i18n_pause + ""
	};

	var STATUS_URL = '' + __KWL_C_global_subscribe_modal_0.V.url_subscribe_status + '';
	var SETTINGS_URL = '' + __KWL_C_global_subscribe_modal_0.V.url_settings + '';

	var dom = null;
	var pollTimer = null;
	var countdownTimer = null;
	var activeOpts = null;
	var isFinished = false;
	var lastFinalStatus = "";
	var lastFinishRes = null;
	var lastRawLog = null;

	function escapeHtml(s) {
		return String(s)
			.replace(/&/g, "&amp;")
			.replace(/</g, "&lt;")
			.replace(/>/g, "&gt;")
			.replace(/"/g, "&quot;");
	}

	function classifyMsg(msg) {
		if (/失败|发生错误|异常中断|无法|未获取到可用|请求跳过|校验不一致/.test(msg)) return "pw-sub-msg-err";
		if (/没有变化|无需更新|版本一致/.test(msg)) return "pw-sub-msg-muted";
		if (/丢弃|跳过|内容为空/.test(msg)) return "pw-sub-msg-warn";
		if (/订阅完毕|规则更新完毕|更新成功|下载成功|成功解析|已自动开启|智能择优|更新【|刷新订阅/.test(msg)) return "pw-sub-msg-ok";
		return "pw-sub-msg-info";
	}

	function renderLogLines(raw) {
		if (!raw) return "";
		var lines = raw.replace(/\r\n|\r/g, "\n").split("\n");
		var out = [];
		for (var i = 0; i < lines.length; i++) {
			var line = lines[i];
			if (!line) continue;
			var m = line.match(/^(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2}):?\s*(.*)$/);
			if (m) {
				var cls = classifyMsg(m[2]);
				out.push('<span class="pw-sub-line"><span class="pw-sub-ts">' + escapeHtml(m[1]) + '</span><span class="' + cls + '">' + escapeHtml(m[2]) + '</span></span>');
			} else {
				var cls2 = classifyMsg(line);
				out.push('<span class="pw-sub-line ' + cls2 + '">' + escapeHtml(line) + '</span>');
			}
		}
		return out.join("");
	}

	function stopTimers() {
		if (pollTimer) {
			clearTimeout(pollTimer);
			pollTimer = null;
		}
		if (countdownTimer) {
			clearInterval(countdownTimer);
			countdownTimer = null;
		}
	}

	function ensureDom() {
		if (dom) return dom;
		var mask = document.createElement("div");
		mask.className = "pw-modal-mask pw-sub-modal-mask";
		mask.innerHTML =
			'<div class="cbi-section pw-modal-card pw-sub-modal-card" role="dialog" aria-modal="true">' +
				'<div class="cbi-section-node pw-pad-node">' +
					'<div class="pw-sub-modal-head">' +
						'<div class="pw-sub-modal-title-wrap">' +
							'<span class="pw-sub-spinner" id="pw_sub_spinner"></span>' +
							'<h3 class="pw-sub-modal-title" id="pw_sub_title_txt">' + escapeHtml(I18N.title) + '</h3>' +
						'</div>' +
						'<div class="pw-sub-modal-actions">' +
							'<button type="button" class="btn cbi-button cbi-button-action important cbi-button-apply" id="pw_sub_go_btn" style="display:none;">' + escapeHtml(I18N.goSettings) + '</button>' +
							'<button type="button" class="btn cbi-button cbi-button-neutral" id="pw_sub_close_btn">' + escapeHtml(I18N.close) + '</button>' +
						'</div>' +
					'</div>' +
					'<div class="pw-sub-status-bar">' +
						'<span class="pw-sub-status-text is-running" id="pw_sub_status_txt"></span>' +
						'<button type="button" class="btn cbi-button cbi-button-neutral" id="pw_sub_pause_btn" style="display:none;">' + escapeHtml(I18N.pauseBtn) + '</button>' +
					'</div>' +
					'<div class="pw-sub-terminal" id="pw_sub_log_box"></div>' +
				'</div>' +
			'</div>';
		document.body.appendChild(mask);

		dom = {
			mask: mask,
			card: mask.querySelector(".pw-sub-modal-card"),
			titleTxt: mask.querySelector("#pw_sub_title_txt"),
			spinner: mask.querySelector("#pw_sub_spinner"),
			goBtn: mask.querySelector("#pw_sub_go_btn"),
			closeBtn: mask.querySelector("#pw_sub_close_btn"),
			statusTxt: mask.querySelector("#pw_sub_status_txt"),
			pauseBtn: mask.querySelector("#pw_sub_pause_btn"),
			logBox: mask.querySelector("#pw_sub_log_box")
		};

		dom.closeBtn.addEventListener("click", function() {
			closeModal();
		});
		dom.goBtn.addEventListener("click", function() {
			stopTimers();
			if (activeOpts && typeof activeOpts.onGoClick === "function") {
				if (activeOpts.onGoClick(lastFinishRes, closeModal) === true) return;
			}
			var target = (activeOpts && activeOpts.redirectUrl) || SETTINGS_URL;
			window.location.href = target;
		});
		dom.pauseBtn.addEventListener("click", function() {
			if (countdownTimer) {
				clearInterval(countdownTimer);
				countdownTimer = null;
			}
			dom.pauseBtn.style.display = "none";
			dom.statusTxt.textContent = I18N.pausedMsg;
		});
		document.addEventListener("keydown", function(ev) {
			if (ev.key === "Escape" && dom && dom.mask.classList.contains("is-open")) {
				closeModal();
			}
		});
		return dom;
	}

	function closeModal() {
		stopTimers();
		if (dom) {
			dom.mask.classList.remove("is-open");
		}
		document.body.style.overflow = "";
		var cb = activeOpts && activeOpts.onClose;
		var done = isFinished;
		var finalStatus = lastFinalStatus;
		activeOpts = null;
		if (typeof cb === "function") {
			cb(done, finalStatus);
		}
	}

	function updateLogContent(raw, forceBottom) {
		if (!dom || raw === lastRawLog) return;
		var box = dom.logBox;
		var nearBottom = forceBottom || (box.scrollHeight - box.scrollTop - box.clientHeight < 48);
		lastRawLog = raw;
		box.innerHTML = renderLogLines(raw);
		if (nearBottom) {
			box.scrollTop = box.scrollHeight;
		}
	}

	function startCountdown(statusKind) {
		var cls = (statusKind === "warn") ? "is-warn" : "is-ok";
		if (activeOpts && activeOpts.autoRedirect === false) {
			dom.statusTxt.className = "pw-sub-status-text " + cls;
			dom.statusTxt.textContent = (statusKind === "warn")
				? (activeOpts.warnText || I18N.warnTpl.replace("%s", "0"))
				: (activeOpts.doneText || I18N.doneTpl.replace("%s", "0"));
			dom.pauseBtn.style.display = "none";
			return;
		}
		var target = (activeOpts && activeOpts.redirectUrl) || SETTINGS_URL;
		var remain = (activeOpts && activeOpts.countdownSec) || 4;
		var tpl = (statusKind === "warn")
			? ((activeOpts && activeOpts.warnTpl) || I18N.warnTpl)
			: ((activeOpts && activeOpts.doneTpl) || I18N.doneTpl);

		dom.statusTxt.className = "pw-sub-status-text " + cls;
		dom.statusTxt.textContent = tpl.replace("%s", remain);
		dom.pauseBtn.style.display = "inline-block";

		countdownTimer = setInterval(function() {
			remain--;
			if (remain <= 0) {
				stopTimers();
				if (activeOpts && typeof activeOpts.onCountdownDone === "function") {
					if (activeOpts.onCountdownDone(lastFinishRes, closeModal) === true) return;
				}
				var latestTarget = (activeOpts && activeOpts.redirectUrl) || target;
				window.location.href = latestTarget;
				return;
			}
			dom.statusTxt.textContent = tpl.replace("%s", remain);
		}, 1000);
	}

	function pollStatus() {
		if (!dom || !dom.mask.classList.contains("is-open")) return;
		var pollUrl = (activeOpts && activeOpts.statusUrl) || STATUS_URL;
		fetch(pollUrl + "?_t=" + Date.now(), {
			method: "GET",
			cache: "no-store",
			credentials: "same-origin"
		})
		.then(function(r) { return r.json(); })
		.then(function(res) {
			if (!dom || !dom.mask.classList.contains("is-open")) return;
			if (res && typeof res.log === "string") {
				updateLogContent(res.log, false);
			}
			if (res && res.running === false && res.status !== "idle") {
				isFinished = true;
				lastFinalStatus = res.status || "";
				lastFinishRes = res;
				if (typeof window.pwBumpStateRev === "function") {
					window.pwBumpStateRev();
				}
				if (res.quickstart && res.quickstart.node) {
					try { sessionStorage.setItem("kwall_qs_toast", JSON.stringify(res.quickstart)); } catch (e) {}
				}
				if (activeOpts && typeof activeOpts.onFinish === "function") {
					try { activeOpts.onFinish(res, activeOpts); } catch (e) {}
				}
				dom.spinner.style.display = "none";
				if (res.status === "error") {
					dom.goBtn.style.display = (activeOpts && (activeOpts.autoRedirect === false || activeOpts.hideGoOnError)) ? "none" : "inline-block";
					dom.statusTxt.className = "pw-sub-status-text is-error";
					dom.statusTxt.textContent = (activeOpts && activeOpts.errMsg) || I18N.errMsg;
					dom.pauseBtn.style.display = "none";
				} else {
					dom.goBtn.style.display = (activeOpts && activeOpts.autoRedirect === false && !activeOpts.showGoBtn) ? "none" : "inline-block";
					startCountdown(res.status === "warn" ? "warn" : "ok");
				}
				return;
			}
			pollTimer = setTimeout(pollStatus, 800);
		})
		.catch(function() {
			if (!dom || !dom.mask.classList.contains("is-open")) return;
			pollTimer = setTimeout(pollStatus, 1200);
		});
	}

	window.pwOpenSubscribeModal = function(opts) {
		stopTimers();
		if (typeof window.pwSyncNativeTheme === "function") {
			window.pwSyncNativeTheme();
		}
		ensureDom();
		activeOpts = opts || {};
		isFinished = false;
		lastFinalStatus = "";
		lastFinishRes = null;
		lastRawLog = null;

		if (dom.titleTxt) dom.titleTxt.textContent = activeOpts.title || I18N.title;
		if (dom.goBtn) dom.goBtn.textContent = activeOpts.goText || I18N.goSettings;
		dom.spinner.style.display = "inline-block";
		dom.goBtn.style.display = "none";
		dom.pauseBtn.style.display = "none";
		dom.statusTxt.className = "pw-sub-status-text is-running";
		dom.statusTxt.textContent = activeOpts.runningText || I18N.running;
		dom.logBox.innerHTML = "";

		dom.mask.classList.add("is-open");
		document.body.style.overflow = "hidden";
		pollStatus();
	};
})();
