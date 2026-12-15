(function() {
	if (window.pwSyncThemeTokens) return;

	var parseColor = (function() {
		var canvas = document.createElement("canvas");
		canvas.width = canvas.height = 1;
		var ctx = canvas.getContext && canvas.getContext("2d", { willReadFrequently: true });
		return function(str) {
			if (!str || !ctx) return null;
			ctx.clearRect(0, 0, 1, 1);
			ctx.fillStyle = "rgba(0,0,0,0)";
			ctx.fillStyle = str;
			ctx.fillRect(0, 0, 1, 1);
			var d = ctx.getImageData(0, 0, 1, 1).data;
			return [d[0], d[1], d[2], d[3] / 255];
		};
	})();

	function compositeCardSurface(el) {
		var rgb = [0, 0, 0];
		var rem = 1;
		function blend(c) {
			var p = parseColor(c);
			if (!p || p[3] <= 0) return;
			var a = p[3];
			for (var i = 0; i < 3; i++) rgb[i] += p[i] * a * rem;
			rem *= (1 - a);
		}
		for (var cur = el; cur && rem > 0.01; cur = cur.parentElement) {
			blend(getComputedStyle(cur).backgroundColor);
		}
		if (rem > 0.01 && document.body) {
			var probe = document.createElement("div");
			probe.style.cssText = "display:none;background-color:Canvas;";
			document.body.appendChild(probe);
			blend(getComputedStyle(probe).backgroundColor);
			probe.remove();
		}
		if (rem > 0.01) {
			var isAttrDark = document.documentElement.getAttribute("data-darkmode") === "true";
			var base = isAttrDark ? 24 : 255;
			for (var j = 0; j < 3; j++) rgb[j] += base * rem;
		}
		return [Math.round(rgb[0]), Math.round(rgb[1]), Math.round(rgb[2])];
	}

	function isChromatic(rgba) {
		if (!rgba || rgba[3] < 0.15) return false;
		var mx = Math.max(rgba[0], rgba[1], rgba[2]);
		var mn = Math.min(rgba[0], rgba[1], rgba[2]);
		return (mx - mn) >= 22;
	}

	function refreshCustomNodePickers() {
		document.querySelectorAll(".lv-dropdown-display[id$='.display']").forEach(function(el) {
			if (typeof window.lv_adaptiveStyle === "function") window.lv_adaptiveStyle(el.id.slice(0, -8));
		});
		document.querySelectorAll(".dl-dropdown-display[id$='.display']").forEach(function(el) {
			if (typeof window.dl_adaptiveStyle === "function") window.dl_adaptiveStyle(el.id.slice(0, -8));
		});
		document.querySelectorAll(".v-dropdown-display[id$='.display']").forEach(function(el) {
			if (typeof window.v_adaptiveStyle === "function") window.v_adaptiveStyle(el.id.slice(0, -8));
		});
		document.querySelectorAll(".mv-container[id]").forEach(function(el) {
			if (typeof window.mv_adaptiveStyle === "function") window.mv_adaptiveStyle(el.id);
		});
	}

	window.pwSyncThemeTokens = function() {
		if (!document.body) return;
		var root = document.documentElement;

		var tempWrap = document.createElement("div");
		tempWrap.style.cssText = "position:absolute;left:-9999px;top:-9999px;visibility:hidden;pointer-events:none;";
		tempWrap.innerHTML =
			'<div class="cbi-section"><button type="button" class="btn cbi-button cbi-button-apply">A</button>' +
			'<button type="button" class="btn cbi-button cbi-button-action">B</button></div>';
		document.body.appendChild(tempWrap);

		try {
			var realSec = document.querySelector(".cbi-map .cbi-section, fieldset.cbi-section, div.cbi-section") || tempWrap.firstChild;
			var secStyle = getComputedStyle(realSec);
			var cardRgb = compositeCardSurface(realSec);
			var lum = 0.299 * cardRgb[0] + 0.587 * cardRgb[1] + 0.114 * cardRgb[2];

			root.style.setProperty("--pw-probed-card", "rgb(" + cardRgb.join(", ") + ")");
			if (secStyle.color) {
				root.style.setProperty("--pw-probed-text", secStyle.color);
			}
			var bCol = parseColor(secStyle.borderTopColor);
			if (bCol && bCol[3] > 0.04) {
				root.style.setProperty("--pw-probed-line", secStyle.borderTopColor);
			}
			var rad = parseFloat(secStyle.borderTopLeftRadius);
			if (!isNaN(rad) && rad >= 0) {
				var rSm = Math.max(4, Math.min(10, Math.round(rad * 0.75 || 6)));
				var rLg = Math.max(4, Math.min(14, Math.round(rad || 8)));
				root.style.setProperty("--pw-probed-radius", rSm + "px");
				root.style.setProperty("--pw-probed-radius-lg", rLg + "px");
			}

			var explicitDark = root.getAttribute("data-darkmode");
			if (explicitDark === "true") {
				root.removeAttribute("data-pw-dark");
			} else if (explicitDark === "false") {
				root.removeAttribute("data-pw-dark");
			} else if (lum < 128) {
				root.setAttribute("data-pw-dark", "1");
			} else {
				root.removeAttribute("data-pw-dark");
			}

			var btns = tempWrap.querySelectorAll("button");
			var foundAccent = null;
			for (var i = 0; i < btns.length && !foundAccent; i++) {
				var bs = getComputedStyle(btns[i]);
				var cands = [bs.backgroundColor, bs.borderTopColor, bs.color];
				for (var k = 0; k < cands.length; k++) {
					var rgba = parseColor(cands[k]);
					if (isChromatic(rgba)) {
						foundAccent = "rgb(" + rgba[0] + ", " + rgba[1] + ", " + rgba[2] + ")";
						break;
					}
				}
			}
			if (foundAccent) {
				root.style.setProperty("--pw-probed-accent", foundAccent);
			}
		} catch (e) {
		} finally {
			tempWrap.remove();
		}
	};

	if (document.body) {
		window.pwSyncThemeTokens();
	} else {
		document.addEventListener("DOMContentLoaded", window.pwSyncThemeTokens);
	}

	var syncTimer = null;
	function scheduleSync() {
		if (syncTimer) clearTimeout(syncTimer);
		syncTimer = setTimeout(function() {
			window.pwSyncThemeTokens();
			refreshCustomNodePickers();
		}, 20);
	}

	if (typeof MutationObserver !== "undefined") {
		var obs = new MutationObserver(scheduleSync);
		obs.observe(document.documentElement, {
			attributes: true,
			attributeFilter: ["data-darkmode", "data-theme", "data-argon-mode", "class"]
		});
		document.addEventListener("DOMContentLoaded", function() {
			window.pwSyncThemeTokens();
			if (document.body) {
				obs.observe(document.body, {
					attributes: true,
					attributeFilter: ["data-theme", "class"]
				});
			}
		});
	}
	if (window.matchMedia) {
		try {
			var mq = window.matchMedia("(prefers-color-scheme: dark)");
			if (mq && mq.addEventListener) mq.addEventListener("change", scheduleSync);
		} catch (e) {}
	}
})();
