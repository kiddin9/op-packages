/* Copyright (C) 2026 kiddin9 — KWall Shared Static Frontend Runtime & UX Core */
(function(win, doc) {
	"use strict";
	if (win.__KWL_CORE_READY) return;
	win.__KWL_CORE_READY = true;

	var ESC_MAP = { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" };
	win.kwlEscHtml = function(str) {
		if (str == null) return "";
		return String(str).replace(/[&<>"']/g, function(c) { return ESC_MAP[c]; });
	};

	win._KWL_I18N = win._KWL_I18N || {};
	win._kwlT = function(key) {
		var dict = win._KWL_I18N;
		return (dict && Object.prototype.hasOwnProperty.call(dict, key) && dict[key] != null)
			? String(dict[key])
			: String(key == null ? "" : key);
	};

	win.kwlPushCtx = function(slug, payload) {
		var q = (win.__KWL_Q = win.__KWL_Q || {});
		if (!q[slug]) q[slug] = [];
		q[slug].push(payload || { V: {}, R: {} });
	};

	win.kwlPopCtx = function(slug) {
		var q = win.__KWL_Q;
		if (q && Array.isArray(q[slug]) && q[slug].length > 0) {
			return q[slug].shift();
		}
		return { V: {}, R: {} };
	};

	/* Debounced visibilitychange resume helper — prevents CGI XHR thundering herd on rapid tab switching */
	win.kwlOnVisible = function(fn, delayMs) {
		if (typeof fn !== "function") return;
		var timer = null;
		var wait = (typeof delayMs === "number" && delayMs >= 0) ? delayMs : 160;
		doc.addEventListener("visibilitychange", function() {
			if (timer) {
				clearTimeout(timer);
				timer = null;
			}
			if (!doc.hidden) {
				timer = setTimeout(function() {
					timer = null;
					if (!doc.hidden) fn();
				}, wait);
			}
		});
	};

	/* Global Escape key UX: cleanly dismiss open floating popovers / inline paste bars */
	doc.addEventListener("keydown", function(ev) {
		if (!ev || ev.key !== "Escape" || ev.defaultPrevented) return;
		var pop = doc.querySelector(".pw-floating-pop, .pw-cmdk-backdrop.is-open");
		if (pop && typeof win.pwCloseFloatingMenus === "function") {
			win.pwCloseFloatingMenus();
			return;
		}
		var pasteBars = doc.querySelectorAll(".kwl-lsm-paste-bar");
		for (var i = 0; i < pasteBars.length; i++) {
			if (pasteBars[i].style.display !== "none" && typeof win.kwlToggleSharePaste === "function") {
				win.kwlToggleSharePaste(false);
				return;
			}
		}
	});
})(window, document);
