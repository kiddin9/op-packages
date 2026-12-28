/* KWall Unified Node Picker Engine (ListValue, DynamicList, MultiValue) */
(function() {
	"use strict";
	if (window._kwNodePickerLoaded) return;
	window._kwNodePickerLoaded = true;

	var NP_LS_RECENT_KEY = "kwl_np_recent_nodes";
	var NP_LS_HIDE_TMO_KEY = "kwl_np_hide_timeout";
	var NP_RECENT_MAX = 5;

	function npCanStarKey(nid) {
		return !!(nid && window.pw_lv_node_meta && Object.prototype.hasOwnProperty.call(window.pw_lv_node_meta, nid));
	}

	function npIsFavNode(nid) {
		return !!(npCanStarKey(nid) && window.pw_lv_node_meta[nid].f === 1);
	}

	function npReadRecentNodes() {
		try {
			var raw = window.localStorage && localStorage.getItem(NP_LS_RECENT_KEY);
			var arr = raw ? JSON.parse(raw) : [];
			if (!Array.isArray(arr)) return [];
			return arr.filter(function(k) { return typeof k === "string" && k !== ""; }).slice(0, NP_RECENT_MAX);
		} catch (e) {
			return [];
		}
	}

	window.pwRecordRecentNode = function(nid) {
		if (!nid || typeof nid !== "string" || nid.charAt(0) === "_" || nid === "nil" || nid === "default") return;
		if (window.pw_lv_node_meta && !npCanStarKey(nid)) return;
		try {
			if (!window.localStorage) return;
			var list = npReadRecentNodes().filter(function(x) { return x !== nid; });
			list.unshift(nid);
			if (list.length > NP_RECENT_MAX) list = list.slice(0, NP_RECENT_MAX);
			localStorage.setItem(NP_LS_RECENT_KEY, JSON.stringify(list));
		} catch (e) {}
	};

	function npReadHideTimeout() {
		try {
			return !!(window.localStorage && localStorage.getItem(NP_LS_HIDE_TMO_KEY) === "1");
		} catch (e) {
			return false;
		}
	}

	function npWriteHideTimeout(on) {
		try {
			if (window.localStorage) localStorage.setItem(NP_LS_HIDE_TMO_KEY, on ? "1" : "0");
		} catch (e) {}
	}

	function npStarSvgHtml(isFav) {
		return '<svg width="13" height="13" viewBox="0 0 24 24" fill="' + (isFav ? 'currentColor' : 'none') + '" stroke="currentColor" stroke-width="2" stroke-linejoin="round" aria-hidden="true"><polygon points="12 2 15.09 8.26 22 9.27 17 14.14 18.18 21.02 12 17.77 5.82 21.02 7 14.14 2 9.27 8.91 8.26 12 2"/></svg>';
	}

	function npBuildStarBtnHtml(nid) {
		if (!npCanStarKey(nid)) return "";
		var fav = npIsFavNode(nid);
		return '<button type="button" class="pw-np-star-btn' + (fav ? ' is-fav' : '') + '" data-star-nid="' + npEscapeHtml(nid) + '" title="' + npEscapeHtml(npI18n("starToggleHint", "Star / Unstar favorite node")) + '">' + npStarSvgHtml(fav) + '</button>';
	}

	function npBuildCandidateItemHtml(item, idx, clsName, indentNoStar) {
		var k = String(item.key);
		var mb = lv_buildMetaBadgesHtml(k);
		var starHtml = npBuildStarBtnHtml(k);
		var padStyle = (!starHtml && indentNoStar) ? ' style="margin-left:12px;"' : '';
		return '<li data-key="' + npEscapeHtml(k) + '" data-orig-idx="' + idx + '" data-lat-ms="' + mb.sortMs + '"' + (mb.isTimeout ? ' data-is-tmo="1"' : '') + ' data-node-name="' + npEscapeHtml(String(item.label || "").toLowerCase()) + '" class="' + clsName + '">'
			+ '<span class="lv-item-main">' + starHtml + '<span class="lv-item-label"' + padStyle + ' title="' + npEscapeHtml(item.label) + '">' + npEscapeHtml(item.label) + '</span></span>'
			+ mb.html + '</li>';
	}

	function npI18n(key, fallback) {
		var d = window.KW_NP_I18N;
		return (d && d[key]) ? d[key] : fallback;
	}

	function npEscapeHtml(s) {
		return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) {
			return ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c];
		});
	}

	function npIdSafe(id) {
		return String(id || "").trim().replace(/\s+/g, "-").replace(/[\x00-\x1F\x7F]/g, "");
	}

	function npCamelToKebab(str) {
		return str.replace(/([a-z0-9]|(?=[A-Z]))([A-Z])/g, "$1-$2").toLowerCase();
	}

	function npStyle2Css(styleDeclaration, properties) {
		return properties.map(function(prop) {
			var v = styleDeclaration[prop];
			return v ? (npCamelToKebab(prop) + ": " + v + ";") : "";
		}).filter(Boolean).join(" ");
	}

	var npParseColorToRgba = (function() {
		var canvas = document.createElement("canvas");
		canvas.width = 1;
		canvas.height = 1;
		var ctx = canvas.getContext("2d", { willReadFrequently: true });
		return function(colorStr) {
			if (!colorStr || !ctx) return null;
			ctx.clearRect(0, 0, 1, 1);
			ctx.fillStyle = colorStr;
			ctx.fillRect(0, 0, 1, 1);
			var d = ctx.getImageData(0, 0, 1, 1).data;
			return { r: d[0], g: d[1], b: d[2], a: Math.round((d[3] / 255) * 1000) / 1000 };
		};
	})();

	function npRgbToHex(r, g, b) {
		function toHex(n) {
			var h = Math.max(0, Math.min(255, Math.round(n))).toString(16);
			return h.length === 1 ? ("0" + h) : h;
		}
		return "#" + toHex(r) + toHex(g) + toHex(b);
	}

	function npGetColorSchema(color) {
		var rgb = npParseColorToRgba(color);
		if (!rgb) return "unknown";
		var brightness = ((rgb.r * 299) + (rgb.g * 587) + (rgb.b * 114)) / 1000;
		return brightness > 128 ? "light" : "dark";
	}

	function npLighter(color, amount) {
		var rgb = npParseColorToRgba(color);
		return rgb ? npRgbToHex(rgb.r + amount, rgb.g + amount, rgb.b + amount) : color;
	}

	function npDarker(color, amount) {
		var rgb = npParseColorToRgba(color);
		return rgb ? npRgbToHex(rgb.r - amount, rgb.g - amount, rgb.b - amount) : color;
	}

	function npGetNodeSelectorColors(select, withSelected) {
		var selectedIndex = select.selectedIndex;
		var probe = document.createElement("option");
		var backgroundColor, color;
		var selectedBackground = "Highlight", selectedColor = "HighlightText";
		select.appendChild(probe);
		try {
			var style = getComputedStyle(probe);
			backgroundColor = style.backgroundColor;
			color = style.color;
			if (withSelected) {
				var selectedOption = select.options[selectedIndex];
				if (selectedOption) {
					var selectedStyle = getComputedStyle(selectedOption);
					if (selectedStyle.background !== style.background || selectedStyle.color !== color) {
						selectedBackground = selectedStyle.background;
						selectedColor = selectedStyle.color;
					}
				}
			}
		} finally {
			probe.remove();
			if (select.selectedIndex !== selectedIndex) select.selectedIndex = selectedIndex;
		}

		var ctx = npGetNodeSelectorColors._ctx;
		if (!ctx) {
			var canvas = document.createElement("canvas");
			canvas.width = canvas.height = 1;
			ctx = npGetNodeSelectorColors._ctx = canvas.getContext("2d", { willReadFrequently: true });
		}
		var rgb = [0, 0, 0];
		var remaining = 1;
		function composite(val) {
			if (!ctx) return;
			ctx.clearRect(0, 0, 1, 1);
			ctx.fillStyle = val;
			ctx.fillRect(0, 0, 1, 1);
			var px = ctx.getImageData(0, 0, 1, 1).data;
			var alpha = px[3] / 255;
			for (var i = 0; i < 3; i++) rgb[i] += px[i] * alpha * remaining;
			remaining *= 1 - alpha;
		}
		composite(backgroundColor);
		for (var el = select; el && remaining > 0; el = el.parentElement) {
			composite(getComputedStyle(el).backgroundColor);
		}
		if (remaining > 0 && select.parentElement) {
			var canvasColor = document.createElement("span");
			canvasColor.style.cssText = "display:none; background-color:Canvas;";
			select.parentElement.appendChild(canvasColor);
			try {
				composite(getComputedStyle(canvasColor).backgroundColor);
			} finally {
				canvasColor.remove();
			}
		}
		return {
			backgroundColor: "rgb(" + rgb.map(Math.round).join(", ") + ")",
			color: color,
			selectedBackground: selectedBackground,
			selectedColor: selectedColor
		};
	}

	function npIsExplicitSize(v) {
		return !!v && v !== "auto" && v !== "none" && v !== "0" && v !== "0px"
			&& !/^(fit-content|-moz-fit-content|min-content|max-content|-webkit-fill-available|-moz-available|stretch|calc-size\()/i.test(v);
	}

	function npResolveFormBoxWidthRules(styleSelect, inTableRow) {
		var rawW = String(styleSelect.width || "").trim();
		var rawMinW = String(styleSelect.minWidth || "").trim();
		var rawMaxW = String(styleSelect.maxWidth || "").trim();
		var hasExplicitMaxW = npIsExplicitSize(rawMaxW) && rawMaxW !== "100%" && rawMaxW.indexOf("%") === -1;

		if (inTableRow) {
			return {
				main: ["max-width: 100%;"],
				box: ["width: 100%;", "min-width: 150px;", "max-width: 100%;"]
			};
		}

		// Extract concrete px length if theme uses pure px or CSS min(100%, Npx) / clamp(..., Npx)
		var targetPx = 0;
		if (/^\d+(\.\d+)?px$/i.test(rawW)) {
			targetPx = Math.round(parseFloat(rawW));
		} else if (rawW.indexOf("%") !== -1) {
			var pxMatches = rawW.match(/(\d+(?:\.\d+)?)px/gi);
			if (pxMatches && pxMatches.length > 0) {
				var lastPx = parseFloat(pxMatches[pxMatches.length - 1]);
				if (!isNaN(lastPx) && lastPx > 0) targetPx = Math.round(lastPx);
			}
			if (!targetPx) targetPx = 320;
		}

		var floorPx = 240;
		if (/^\d+(\.\d+)?px$/i.test(rawMinW)) {
			var parsedMin = Math.round(parseFloat(rawMinW));
			if (parsedMin > floorPx && parsedMin <= 420) floorPx = parsedMin;
		}

		var capRule = hasExplicitMaxW ? ("max-width: " + rawMaxW + ";") : "max-width: 380px;";
		if (targetPx > 0) {
			var clampedPx = Math.max(floorPx, Math.min(targetPx, 420));
			return {
				main: ["max-width: 100%;"],
				box: ["width: " + clampedPx + "px;", "min-width: " + floorPx + "px;", "max-width: 100%;"]
			};
		}
		return {
			main: ["max-width: 100%;"],
			box: ["width: auto;", "min-width: " + floorPx + "px;", capRule]
		};
	}

	function npRepositionPanel(panel, display) {
		if (!panel || !display || panel.style.display === "none") return;
		var rect = display.getBoundingClientRect();
		var vh = window.innerHeight || document.documentElement.clientHeight;
		panel.style.visibility = "hidden";
		panel.style.display = "flex";
		panel.style.minHeight = "100px";
		panel.style.maxHeight = Math.min(0.5 * vh, 550) + "px";
		var ph = panel.offsetHeight;
		var spaceBelow = vh - rect.bottom;
		var spaceAbove = rect.top;
		var top;
		if (spaceBelow >= ph) top = rect.bottom + 2;
		else if (spaceAbove >= ph) top = rect.top - ph - 2;
		else if (spaceBelow >= spaceAbove) top = Math.max(rect.bottom - 2, vh - ph - 2);
		else top = Math.min(rect.top - ph + 2, 2);
		panel.style.left = rect.left + "px";
		panel.style.top = top + "px";
		var panelRect = panel.getBoundingClientRect();
		var dw = rect.width;
		var remW = window.innerWidth - panelRect.left - 12;
		panel.style.maxWidth = Math.max(dw, Math.floor(remW)) + "px";
		panel.style.minWidth = dw + "px";
		panel.style.width = "auto";
		panel.style.visibility = "";
	}

	function npBindWheelTrap(panel, listContainer) {
		panel.addEventListener("wheel", function(e) {
			if (!listContainer.contains(e.target)) {
				e.preventDefault();
				e.stopPropagation();
				return;
			}
			var dy = e.deltaY;
			var st = listContainer.scrollTop;
			var sh = listContainer.scrollHeight;
			var ch = listContainer.clientHeight;
			if ((dy < 0 && st <= 0) || (dy > 0 && Math.ceil(st + ch) >= sh)) {
				e.preventDefault();
				return;
			}
			e.stopPropagation();
		}, { passive: false });
	}

	window.pwLookupCachedNodeMeta = function(nid) {
		var m = window.pw_lv_node_meta && window.pw_lv_node_meta[nid];
		if (!m) return null;
		var ms = m.r || 0;
		var timeout = false;
		try {
			if (window.localStorage && m.a) {
				var pPart = (m.p || "").split(",")[0].split("-")[0].split(":")[0];
				var raw = pPart ? localStorage.getItem("tcping:" + m.a + ":" + pPart) : null;
				if (!raw) raw = localStorage.getItem("icmp:" + m.a);
				if (raw) {
					var obj = JSON.parse(raw);
					if (obj && (!obj.savetime || (Date.now() - (obj.timestamp || 0)) < obj.savetime)) {
						var n = parseInt(obj.val || obj.value || obj.ms || "", 10);
						if (!isNaN(n) && n > 0) ms = n;
						else if (String(obj.val || "").toLowerCase().indexOf("time") !== -1 || obj.val === "---") timeout = true;
					}
				}
			}
		} catch (e) {}
		return { cc: m.c || "", ms: ms, timeout: timeout };
	};

	function lv_buildMetaBadgesHtml(nid) {
		var info = window.pwLookupCachedNodeMeta(nid);
		if (!info || (!info.cc && !info.ms && !info.timeout)) return { html: "", sortMs: 999998, isTimeout: false };
		var parts = [];
		if (info.cc) parts.push('<span class="pw-lv-cc">' + npEscapeHtml(info.cc) + '</span>');
		var sortMs = 999998;
		var isTmo = false;
		if (info.ms > 0) {
			sortMs = info.ms;
			var cls = info.ms < 180 ? "is-fast" : (info.ms < 450 ? "is-mid" : "is-bad");
			parts.push('<span class="pw-lv-ms ' + cls + '">' + info.ms + 'ms</span>');
		} else if (info.timeout) {
			sortMs = 999999;
			isTmo = true;
			parts.push('<span class="pw-lv-ms is-bad">✕</span>');
		}
		return { html: '<span class="pw-lv-badges">' + parts.join("") + '</span>', sortMs: sortMs, isTimeout: isTmo };
	}

	/* ==================== 1. ListValue (lv_*) ==================== */
	function lv_adaptiveStyle(cbid) {
		var main = document.getElementById(cbid + ".main");
		var display = document.getElementById(cbid + ".display");
		var hiddenSelect = document.getElementById(cbid);
		if (!hiddenSelect || !display) return;
		var elOption = hiddenSelect.getElementsByTagName("option")[0];
		if (!elOption) return;
		var styleSelect = window.getComputedStyle(hiddenSelect);
		var styleOption = window.getComputedStyle(elOption);
		var inTableRow = !!(main && main.closest(".cbi-section-table-row"));
		var styleNode = document.head.querySelector('style[data-lv-adaptive="' + CSS.escape(cbid) + '"]');
		if (!styleNode) {
			styleNode = document.createElement("style");
			styleNode.setAttribute("data-lv-adaptive", cbid);
			document.head.appendChild(styleNode);
		}
		var styleNames = ["color", "height", "padding", "margin", "lineHeight", "border", "borderRadius", "minHeight"];
		if (styleSelect.borderBottomStyle !== "none") styleNames.push("borderBottomWidth", "borderBottomStyle", "borderBottomColor");
		var optionStyleNames = ["color", "padding", "lineHeight"];
		var resolved = npResolveFormBoxWidthRules(styleSelect, inTableRow);
		var mainRules = resolved.main;
		var widthRules = resolved.box;
		var colors = npGetNodeSelectorColors(hiddenSelect, true);
		var panelRadius = styleSelect.borderRadius;
		var panelBorderColor = (styleSelect.borderTopStyle !== "none" && styleSelect.borderTopColor) ? styleSelect.borderTopColor : "rgba(127, 127, 127, 0.35)";
		var optionColor = colors.backgroundColor;
		var titleColor = npGetColorSchema(optionColor) === "light" ? npDarker(optionColor, 30) : npLighter(optionColor, 30);
		var mainStyleCSS = mainRules.length ? ["#" + CSS.escape(cbid + ".main") + " {", mainRules.join(" "), "}"] : [];
		var selectStyleCSS = ["#" + CSS.escape(cbid + ".display") + " {", npStyle2Css(styleSelect, styleNames), widthRules.join(" "), npStyle2Css(styleSelect, ["backgroundColor"]), "padding-right: " + styleSelect.paddingLeft + " !important;", "}"];
		var optionStyleCSS = ["#" + CSS.escape(cbid + ".panel") + " {", npStyle2Css(styleOption, optionStyleNames), "background-color: " + optionColor + ";", "color: " + colors.color + ";", "border-color: " + panelBorderColor + ";", "border-radius: " + panelRadius + ";", "color-scheme: " + styleSelect.colorScheme + ";", "--lv-selected-background: " + colors.selectedBackground + ";", "--lv-selected-color: " + colors.selectedColor + ";", "--lv-hover-background: " + titleColor + ";", "}", "#" + CSS.escape(cbid + ".panel") + " .lv-dropdown-search { border-color: " + panelBorderColor + "; }"];
		var titleStyleCSS = ["#" + CSS.escape(cbid + ".panel") + " .lv-group-title {", "background-color: " + titleColor + " !important;", "color: " + colors.color + ";", "}"];
		styleNode.textContent = [].concat(mainStyleCSS, selectStyleCSS, optionStyleCSS, titleStyleCSS).join("\n");
	}

	function lv_highlightSelectedItem(listContainer, hiddenSelect) {
		var currentKey = hiddenSelect.options[0] ? hiddenSelect.options[0].value : "";
		listContainer.querySelectorAll("li[data-key]").forEach(function(item) {
			item.classList.toggle("is-selected", item.getAttribute("data-key") === currentKey);
		});
	}

	function lv_updateGroupCounts(cbid, listContainer, hiddenSelect, searchInput) {
		var currentKey = hiddenSelect.options[0] ? hiddenSelect.options[0].value : "";
		var isSearching = (searchInput && searchInput.value.trim() !== "");
		var hideTmo = npReadHideTimeout();
		listContainer.querySelectorAll(".lv-group").forEach(function(group) {
			var gname = group.getAttribute("data-group");
			var isVirt = (group.getAttribute("data-virtual") === "1");
			var items = group.querySelectorAll("li[data-key]");
			if (isVirt && items.length === 0) {
				group.style.display = "none";
				return;
			}
			var span = document.getElementById("group-count-" + cbid + "-" + gname);
			if (!span) return;
			if (isSearching || hideTmo) {
				var matchCount = 0;
				items.forEach(function(li) { if (li.style.display !== "none") matchCount++; });
				span.textContent = isSearching ? ("(" + matchCount + "/" + items.length + ")") : ("(" + matchCount + ")");
				span.style.color = isSearching ? (matchCount > 0 ? "#28a745" : "#dc3545") : "";
				span.style.fontWeight = matchCount > 0 ? "600" : "normal";
			} else {
				var selCount = 0;
				items.forEach(function(li) { if (li.getAttribute("data-key") === currentKey) selCount = 1; });
				span.textContent = isVirt ? ("(" + items.length + ")") : ("(" + selCount + "/" + items.length + ")");
				span.style.color = "";
				span.style.fontWeight = selCount > 0 ? "600" : "normal";
			}
		});
	}

	function lv_filterList(keyword, cbid, listContainer, hiddenSelect, searchInput, preserveCollapse) {
		keyword = (keyword || "").toLowerCase().trim();
		var hideTmo = npReadHideTimeout();
		var curKey = (hiddenSelect && hiddenSelect.options[0]) ? hiddenSelect.options[0].value : "";
		function itemMatches(li) {
			var k = li.getAttribute("data-key") || "";
			if (hideTmo && li.getAttribute("data-is-tmo") === "1" && k !== curKey) return false;
			var rawName = li.getAttribute("data-node-name") || "";
			return window.pwMatchNodeName ? window.pwMatchNodeName(rawName, keyword) : (!keyword || rawName.toLowerCase().indexOf(keyword) !== -1);
		}
		listContainer.querySelectorAll(":scope > ul li[data-key]").forEach(function(li) {
			li.style.display = itemMatches(li) ? "" : "none";
		});
		listContainer.querySelectorAll(".lv-group").forEach(function(group) {
			var isVirt = (group.getAttribute("data-virtual") === "1");
			var items = group.querySelectorAll("li[data-key]");
			if (isVirt && items.length === 0) {
				group.style.display = "none";
				return;
			}
			var matchCount = 0;
			items.forEach(function(li) {
				var ok = itemMatches(li);
				li.style.display = ok ? "" : "none";
				if (ok) matchCount++;
			});
			group.style.display = (matchCount === 0 && (keyword !== "" || isVirt || hideTmo)) ? "none" : "block";
			if (!preserveCollapse) {
				var ul = group.querySelector(".lv-group-list");
				var arrow = document.getElementById("arrow-" + cbid + "-" + group.getAttribute("data-group"));
				if (keyword) {
					if (ul) ul.style.display = matchCount > 0 ? "block" : "none";
					if (arrow) arrow.className = matchCount > 0 ? "lv-arrow-down-small" : "lv-arrow-right";
				} else {
					if (ul) ul.style.display = "none";
					if (arrow) arrow.className = "lv-arrow-right";
				}
			}
		});
		lv_updateGroupCounts(cbid, listContainer, hiddenSelect, searchInput);
		lv_highlightSelectedItem(listContainer, hiddenSelect);
	}

	function lv_toggleGroup(listContainer, cbid, g) {
		g = npIdSafe(g);
		var group = listContainer.querySelector(".lv-group[data-group='" + g + "']");
		if (!group) return;
		var ul = group.querySelector(".lv-group-list");
		var arrow = document.getElementById("arrow-" + cbid + "-" + g);
		if (!ul) return;
		var searchInput = document.getElementById(cbid + ".search");
		var isSearching = (searchInput && searchInput.value.trim() !== "");
		if (ul.style.display !== "none") {
			ul.style.display = "none";
			if (arrow) arrow.className = "lv-arrow-right";
		} else {
			ul.style.display = "block";
			if (arrow) arrow.className = "lv-arrow-down-small";
			if (!isSearching) {
				listContainer.querySelectorAll(".lv-group").forEach(function(og) {
					if (og !== group) {
						var oul = og.querySelector(".lv-group-list");
						var oar = document.getElementById("arrow-" + cbid + "-" + og.getAttribute("data-group"));
						if (oul) oul.style.display = "none";
						if (oar) oar.className = "lv-arrow-right";
					}
				});
			}
		}
	}

	function lv_expandGroupOfCurrent(cbid, listContainer, hiddenSelect) {
		var key = hiddenSelect.options[0] ? hiddenSelect.options[0].value : "";
		if (!key) return;
		var targetLi = listContainer.querySelector(".lv-group:not([data-virtual='1']) li[data-key='" + CSS.escape(key) + "']")
			|| listContainer.querySelector("li[data-key='" + CSS.escape(key) + "']");
		if (!targetLi) return;
		var parentGroup = targetLi.closest(".lv-group");
		listContainer.querySelectorAll(".lv-group").forEach(function(gp) {
			var gul = gp.querySelector(".lv-group-list");
			var gar = document.getElementById("arrow-" + cbid + "-" + gp.getAttribute("data-group"));
			if (parentGroup && gp === parentGroup) {
				if (gul) gul.style.display = "block";
				if (gar) gar.className = "lv-arrow-down-small";
			} else {
				if (gul) gul.style.display = "none";
				if (gar) gar.className = "lv-arrow-right";
			}
		});
		requestAnimationFrame(function() { targetLi.scrollIntoView({ block: "nearest" }); });
	}

	function npCloseAllOpenPanels(exceptPanel) {
		document.querySelectorAll(".lv-dropdown-panel, .dl-dropdown-panel").forEach(function(p) {
			if (p === exceptPanel || p.style.display === "none") return;
			if (typeof p._closeFn === "function") p._closeFn();
			else p.style.display = "none";
		});
	}

	function lv_openPanel(cbid, display, panel, listContainer, hiddenSelect, searchInput) {
		npCloseAllOpenPanels(panel);
		lv_adaptiveStyle(cbid);
		if (panel._docClickHandler) { document.removeEventListener("click", panel._docClickHandler); panel._docClickHandler = null; }
		if (panel._repositionHandler) {
			window.removeEventListener("scroll", panel._repositionHandler, true);
			window.removeEventListener("resize", panel._repositionHandler);
			panel._repositionHandler = null;
		}
		if (!panel._moved) { document.body.appendChild(panel); panel._moved = true; }
		panel._closeFn = function() {
			lv_closePanel(cbid, panel, listContainer, hiddenSelect, searchInput);
		};
		lv_expandGroupOfCurrent(cbid, listContainer, hiddenSelect);
		lv_highlightSelectedItem(listContainer, hiddenSelect);
		panel.style.display = "flex";
		var schema = npGetColorSchema(window.getComputedStyle(panel).backgroundColor);
		if (schema === "dark" || schema === "light") panel.style.colorScheme = schema;
		npRepositionPanel(panel, display);
		panel._docClickHandler = function(e) {
			if (panel.style.display !== "none" && !panel.contains(e.target) && !display.contains(e.target)) {
				lv_closePanel(cbid, panel, listContainer, hiddenSelect, searchInput);
			}
		};
		document.addEventListener("click", panel._docClickHandler);
		var ticking = false;
		panel._repositionHandler = function(e) {
			if (e && e.type === "scroll" && panel.contains(e.target)) return;
			if (ticking) return;
			ticking = true;
			requestAnimationFrame(function() { ticking = false; npRepositionPanel(panel, display); });
		};
		window.addEventListener("scroll", panel._repositionHandler, true);
		window.addEventListener("resize", panel._repositionHandler);
	}

	function lv_closePanel(cbid, panel, listContainer, hiddenSelect, searchInput) {
		panel.style.display = "none";
		if (searchInput) searchInput.value = "";
		if (listContainer && hiddenSelect && searchInput) {
			lv_filterList("", cbid, listContainer, hiddenSelect, searchInput);
			listContainer.scrollTop = 0;
		}
		if (panel._docClickHandler) { document.removeEventListener("click", panel._docClickHandler); panel._docClickHandler = null; }
		if (panel._repositionHandler) {
			window.removeEventListener("scroll", panel._repositionHandler, true);
			window.removeEventListener("resize", panel._repositionHandler);
			panel._repositionHandler = null;
		}
	}

	function lv_ellipsisByWidth(cbid, text) {
		return text ? text.trim() : text;
	}

	var lv_picker_registry = Object.create(null);

	function lv_collectCandidateMap(data) {
		var map = Object.create(null);
		var order = [];
		if (data.ungrouped) {
			data.ungrouped.forEach(function(it) {
				var k = String(it.key);
				if (npCanStarKey(k) && !map[k]) { map[k] = it.label; order.push(k); }
			});
		}
		var groupPool = window.lv_groups_pool && window.lv_groups_pool[data.appname];
		(data.group_order || []).forEach(function(gname, index) {
			var items = data.groups ? data.groups[gname] : (groupPool && groupPool[data.group_refs[index]]);
			if (!Array.isArray(items)) return;
			items.forEach(function(it) {
				var k = String(it.key);
				if (npCanStarKey(k) && !map[k]) { map[k] = it.label; order.push(k); }
			});
		});
		return { map: map, order: order };
	}

	function lv_populateVirtualListsForPicker(reg) {
		if (!reg || !reg.listContainer || !reg.candInfo) return;
		var cmap = reg.candInfo.map;
		var corder = reg.candInfo.order;
		var favUl = document.getElementById("group-" + reg.cbid + "-__kw_fav__");
		var recUl = document.getElementById("group-" + reg.cbid + "-__kw_recent__");
		if (favUl) {
			var favItems = [];
			corder.forEach(function(k) {
				if (npIsFavNode(k)) favItems.push({ key: k, label: cmap[k] });
			});
			favUl.innerHTML = favItems.map(function(it, i) { return npBuildCandidateItemHtml(it, i, "lv-group-item", false); }).join("");
		}
		if (recUl) {
			var recItems = [];
			npReadRecentNodes().forEach(function(k) {
				if (cmap[k]) recItems.push({ key: k, label: cmap[k] });
			});
			recUl.innerHTML = recItems.map(function(it, i) { return npBuildCandidateItemHtml(it, i, "lv-group-item", false); }).join("");
		}
		var kw = reg.searchInput ? reg.searchInput.value : "";
		lv_filterList(kw, reg.cbid, reg.listContainer, reg.hiddenSelect, reg.searchInput, true);
	}

	function lv_refreshAllVirtualGroups() {
		Object.keys(lv_picker_registry).forEach(function(id) {
			lv_populateVirtualListsForPicker(lv_picker_registry[id]);
		});
	}

	function npSyncAllStarButtons(nid, isFav) {
		document.querySelectorAll(".pw-np-star-btn").forEach(function(btn) {
			if (btn.getAttribute("data-star-nid") === nid) {
				btn.classList.toggle("is-fav", isFav);
				btn.innerHTML = npStarSvgHtml(isFav);
			}
		});
	}

	function npHandleInlineStarClick(nid, activeReg) {
		if (!npCanStarKey(nid)) return;
		var nextFav = !npIsFavNode(nid);
		window.pw_lv_node_meta[nid].f = nextFav ? 1 : 0;
		npSyncAllStarButtons(nid, nextFav);
		lv_refreshAllVirtualGroups();
		if (activeReg && activeReg.panel && activeReg.display && activeReg.panel.style.display !== "none") {
			npRepositionPanel(activeReg.panel, activeReg.display);
		}
		var url = npI18n("toggleFavUrl", "");
		if (!url || !window.fetch) return;
		var fd = new FormData();
		fd.append("id", nid);
		fd.append("fav", nextFav ? "1" : "0");
		fetch(url, { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (!res || !res.ok) {
					window.pw_lv_node_meta[nid].f = nextFav ? 0 : 1;
					npSyncAllStarButtons(nid, !nextFav);
					lv_refreshAllVirtualGroups();
				}
			})
			.catch(function() {});
	}

	function lv_change(cbid, listContainer, hiddenSelect, labelSpan, searchInput, new_key, new_text) {
		hiddenSelect.options[0].value = new_key;
		hiddenSelect.options[0].text = new_key;
		hiddenSelect.value = new_key;
		labelSpan.textContent = lv_ellipsisByWidth(cbid, new_text);
		labelSpan.title = new_text;
		if (npCanStarKey(new_key)) {
			window.pwRecordRecentNode(new_key);
			lv_refreshAllVirtualGroups();
		}
		lv_highlightSelectedItem(listContainer, hiddenSelect);
		lv_updateGroupCounts(cbid, listContainer, hiddenSelect, searchInput);
	}

	window.lv_dropdown_rendered = window.lv_dropdown_rendered || {};
	function lv_render_dropdown_list(cbid, panel, listContainer, hiddenSelect, labelSpan, searchInput, display) {
		if (window.lv_dropdown_rendered[cbid]) {
			if (lv_picker_registry[cbid]) lv_populateVirtualListsForPicker(lv_picker_registry[cbid]);
			return;
		}
		var data = window.lv_dropdown_data && window.lv_dropdown_data[cbid];
		if (!data || !listContainer) return;
		var candInfo = lv_collectCandidateMap(data);
		var html = "";
		if (data.ungrouped && data.ungrouped.length > 0) {
			html += '<ul style="list-style:none;padding:0;margin:0 0 8px 0;">';
			data.ungrouped.forEach(function(item, uIdx) {
				html += npBuildCandidateItemHtml(item, uIdx, "list-item", true);
			});
			html += '</ul>';
		}
		if (candInfo.order.length > 0) {
			html += '<div class="lv-group is-virtual-group is-virtual-fav" data-group="__kw_fav__" data-virtual="1" style="margin-bottom:8px;display:none;">'
				+ '<div class="lv-group-title" data-group-name="__kw_fav__">'
				+ '<span class="lv-arrow-right" id="arrow-' + cbid + '-__kw_fav__"></span>'
				+ '<b style="margin-left:6px;">★ ' + npEscapeHtml(npI18n("myFavorites", "My Favorites")) + '</b>'
				+ '<span id="group-count-' + cbid + '-__kw_fav__" style="margin-left:8px;">(0)</span>'
				+ '</div><ul id="group-' + cbid + '-__kw_fav__" class="lv-group-list" style="display:none"></ul></div>';
			html += '<div class="lv-group is-virtual-group is-virtual-recent" data-group="__kw_recent__" data-virtual="1" style="margin-bottom:8px;display:none;">'
				+ '<div class="lv-group-title" data-group-name="__kw_recent__">'
				+ '<span class="lv-arrow-right" id="arrow-' + cbid + '-__kw_recent__"></span>'
				+ '<b style="margin-left:6px;">🕒 ' + npEscapeHtml(npI18n("recentUsed", "Recently Used")) + '</b>'
				+ '<span id="group-count-' + cbid + '-__kw_recent__" style="margin-left:8px;">(0)</span>'
				+ '</div><ul id="group-' + cbid + '-__kw_recent__" class="lv-group-list" style="display:none"></ul></div>';
		}
		var groupPool = window.lv_groups_pool && window.lv_groups_pool[data.appname];
		(data.group_order || []).forEach(function(gname, index) {
			var items = data.groups ? data.groups[gname] : (groupPool && groupPool[data.group_refs[index]]);
			if (!Array.isArray(items)) return;
			var gid = npIdSafe(gname);
			html += '<div class="lv-group" data-group="' + gid + '" style="margin-bottom:8px;">'
				+ '<div class="lv-group-title" data-group-name="' + gid + '">'
				+ '<span class="lv-arrow-right" id="arrow-' + cbid + '-' + gid + '"></span>'
				+ '<b style="margin-left:6px;">' + npEscapeHtml(gname) + '</b>'
				+ '<span id="group-count-' + cbid + '-' + gid + '" style="margin-left:8px;">(0/' + items.length + ')</span>'
				+ '</div><ul id="group-' + cbid + '-' + gid + '" class="lv-group-list" style="display:none">';
			items.forEach(function(item, gIdx) {
				html += npBuildCandidateItemHtml(item, gIdx, "lv-group-item", false);
			});
			html += '</ul></div>';
		});
		listContainer.innerHTML = html;
		window.lv_dropdown_rendered[cbid] = true;
		var regEntry = {
			cbid: cbid,
			panel: panel,
			display: display,
			listContainer: listContainer,
			hiddenSelect: hiddenSelect,
			searchInput: searchInput,
			candInfo: candInfo
		};
		lv_picker_registry[cbid] = regEntry;
		lv_adaptiveStyle(cbid);
		lv_populateVirtualListsForPicker(regEntry);

		listContainer.addEventListener("click", function(e) {
			var starBtn = e.target && e.target.closest ? e.target.closest(".pw-np-star-btn") : null;
			if (starBtn && listContainer.contains(starBtn)) {
				e.stopPropagation();
				e.preventDefault();
				npHandleInlineStarClick(starBtn.getAttribute("data-star-nid") || "", regEntry);
				return;
			}
			var li = e.target;
			while (li && li !== listContainer && !li.hasAttribute("data-key")) li = li.parentNode;
			if (!li || li === listContainer) return;
			var key = li.getAttribute("data-key") || "";
			var lblEl = li.querySelector(".lv-item-label");
			var text = (lblEl ? lblEl.textContent : li.textContent) || key;
			var changed = key !== hiddenSelect.value;
			if (changed) lv_change(cbid, listContainer, hiddenSelect, labelSpan, searchInput, key, text);
			else if (npCanStarKey(key)) { window.pwRecordRecentNode(key); lv_refreshAllVirtualGroups(); }
			lv_closePanel(cbid, panel, listContainer, hiddenSelect, searchInput);
			if (changed) {
				setTimeout(function() { hiddenSelect.dispatchEvent(new Event("change", { bubbles: true })); }, 0);
			}
		});

		var latSortBtn = document.getElementById(cbid + ".latsort");
		if (latSortBtn && !latSortBtn._pwBound) {
			latSortBtn._pwBound = true;
			latSortBtn.addEventListener("click", function(ev) {
				ev.stopPropagation();
				var active = this.getAttribute("data-on") !== "1";
				this.setAttribute("data-on", active ? "1" : "0");
				this.className = "pw-bare-btn pw-pill " + (active ? "pw-pill-blue" : "pw-pill-slate");
				listContainer.querySelectorAll("ul").forEach(function(ul) {
					var lis = Array.from(ul.querySelectorAll(":scope > li[data-key]"));
					if (lis.length < 2) return;
					lis.sort(function(a, b) {
						if (!active) return parseInt(a.getAttribute("data-orig-idx") || "0", 10) - parseInt(b.getAttribute("data-orig-idx") || "0", 10);
						var ma = parseInt(a.getAttribute("data-lat-ms") || "999998", 10);
						var mb = parseInt(b.getAttribute("data-lat-ms") || "999998", 10);
						if (ma !== mb) return ma - mb;
						return parseInt(a.getAttribute("data-orig-idx") || "0", 10) - parseInt(b.getAttribute("data-orig-idx") || "0", 10);
					});
					lis.forEach(function(li) { ul.appendChild(li); });
				});
			});
		}

		var hideTmoBtn = document.getElementById(cbid + ".hidetmo");
		if (hideTmoBtn && !hideTmoBtn._pwBound) {
			hideTmoBtn._pwBound = true;
			var syncTmoBtnUi = function(btn, on) {
				btn.setAttribute("data-on", on ? "1" : "0");
				btn.className = "pw-bare-btn pw-pill " + (on ? "pw-pill-blue" : "pw-pill-slate");
			};
			syncTmoBtnUi(hideTmoBtn, npReadHideTimeout());
			hideTmoBtn.addEventListener("click", function(ev) {
				ev.stopPropagation();
				var nextOn = !npReadHideTimeout();
				npWriteHideTimeout(nextOn);
				Object.keys(lv_picker_registry).forEach(function(id) {
					var r = lv_picker_registry[id];
					var b = document.getElementById(id + ".hidetmo");
					if (b) syncTmoBtnUi(b, nextOn);
					if (r) {
						lv_filterList(r.searchInput ? r.searchInput.value : "", r.cbid, r.listContainer, r.hiddenSelect, r.searchInput, true);
					}
				});
				npRepositionPanel(panel, display);
			});
		}

		searchInput.addEventListener("input", function() {
			lv_filterList(this.value, cbid, listContainer, hiddenSelect, searchInput);
			listContainer.scrollTop = 0;
			npRepositionPanel(panel, display);
		});
		searchInput.addEventListener("keydown", function(e) {
			if (e.key === "Enter" || e.keyCode === 13) { e.stopPropagation(); e.preventDefault(); searchInput.blur(); }
		});
		listContainer.querySelectorAll(".lv-group-title").forEach(function(title) {
			title.addEventListener("click", function() {
				var g = this.closest(".lv-group");
				var gn = g && g.getAttribute("data-group");
				if (gn) { lv_toggleGroup(listContainer, cbid, gn); npRepositionPanel(panel, display); }
			});
		});
		npBindWheelTrap(panel, listContainer);
	}

	/* ==================== 2. DynamicList (dl_*) ==================== */
	function dl_adaptiveStyle(cbid) {
		var main = document.getElementById(cbid + ".main");
		var display = document.getElementById(cbid + ".display");
		var hiddenRef = document.getElementById(cbid + ".ref");
		if (!hiddenRef || !display) return;
		var elOption = hiddenRef.getElementsByTagName("option")[0];
		if (!elOption) return;
		var styleSelect = window.getComputedStyle(hiddenRef);
		var styleOption = window.getComputedStyle(elOption);
		var inTableRow = !!(main && main.closest(".cbi-section-table-row"));
		var styleNode = document.head.querySelector('style[data-dl-adaptive="' + CSS.escape(cbid) + '"]');
		if (!styleNode) {
			styleNode = document.createElement("style");
			styleNode.setAttribute("data-dl-adaptive", cbid);
			document.head.appendChild(styleNode);
		}
		var styleNames = ["color", "height", "padding", "margin", "lineHeight", "border", "borderRadius", "minHeight"];
		if (styleSelect.borderBottomStyle !== "none") styleNames.push("borderBottomWidth", "borderBottomStyle", "borderBottomColor");
		var optionStyleNames = ["color", "padding", "lineHeight"];
		var resolved = npResolveFormBoxWidthRules(styleSelect, inTableRow);
		var mainRules = resolved.main;
		var widthRules = resolved.box;

		var colors = npGetNodeSelectorColors(hiddenRef, false);
		var panelRadius = styleSelect.borderRadius;
		var panelBorderColor = (styleSelect.borderTopStyle !== "none" && styleSelect.borderTopColor) ? styleSelect.borderTopColor : "rgba(127, 127, 127, 0.35)";
		var optionColor = colors.backgroundColor;
		var titleColor = npGetColorSchema(optionColor) === "light" ? npDarker(optionColor, 30) : npLighter(optionColor, 30);
		var mainStyleCSS = mainRules.length ? ["#" + CSS.escape(cbid + ".main") + " {", mainRules.join(" "), "}"] : [];
		var selectStyleCSS = ["#" + CSS.escape(cbid + ".display") + ", #" + CSS.escape(cbid + ".selected") + " .dl-selected-item {", npStyle2Css(styleSelect, styleNames), widthRules.join(" "), npStyle2Css(styleSelect, ["backgroundColor"]), "padding-right: " + styleSelect.paddingLeft + " !important;", "}"];
		var optionStyleCSS = ["#" + CSS.escape(cbid + ".panel") + " {", npStyle2Css(styleOption, optionStyleNames), "background-color: " + optionColor + ";", "color: " + colors.color + ";", "border-color: " + panelBorderColor + ";", "border-radius: " + panelRadius + ";", "}", "#" + CSS.escape(cbid + ".panel") + " .dl-dropdown-search { border-color: " + panelBorderColor + "; }"];
		var titleStyleCSS = ["#" + CSS.escape(cbid + ".panel") + " .dl-group-title {", "background-color: " + titleColor + " !important;", "color: " + colors.color + ";", "}"];
		styleNode.textContent = [].concat(mainStyleCSS, selectStyleCSS, optionStyleCSS, titleStyleCSS).join("\n");
	}

	function dl_updateGroupCounts(cbid, listContainer, searchInput) {
		var isSearching = searchInput.value.trim() !== "";
		listContainer.querySelectorAll(".dl-group").forEach(function(group) {
			var gname = group.getAttribute("data-group");
			var items = group.querySelectorAll("li[data-key]");
			var span = document.getElementById("group-count-" + cbid + "-" + gname);
			if (!span) return;
			if (isSearching) {
				var matchCount = 0;
				items.forEach(function(li) { if (li.style.display !== "none") matchCount++; });
				span.textContent = "(" + matchCount + "/" + items.length + ")";
				span.style.color = matchCount > 0 ? "#28a745" : "#dc3545";
				span.style.fontWeight = matchCount > 0 ? "600" : "normal";
			} else {
				span.textContent = "(" + items.length + ")";
				span.style.color = "";
				span.style.fontWeight = "normal";
			}
		});
	}

	function dl_filterList(keyword, cbid, listContainer, searchInput) {
		keyword = (keyword || "").toLowerCase().trim();
		listContainer.querySelectorAll("ul li[data-key]").forEach(function(li) {
			var rawName = li.getAttribute("data-node-name") || "";
			var matched = window.pwMatchNodeName ? window.pwMatchNodeName(rawName, keyword) : (!keyword || rawName.toLowerCase().indexOf(keyword) !== -1);
			li.style.display = matched ? "block" : "none";
		});
		listContainer.querySelectorAll(".dl-group").forEach(function(group) {
			var items = group.querySelectorAll("li[data-key]");
			var matchCount = 0;
			items.forEach(function(li) {
				var rawName = li.getAttribute("data-node-name") || "";
				var matched = window.pwMatchNodeName ? window.pwMatchNodeName(rawName, keyword) : (!keyword || rawName.toLowerCase().indexOf(keyword) !== -1);
				li.style.display = matched ? "block" : "none";
				if (matched) matchCount++;
			});
			group.style.display = (matchCount === 0 && keyword !== "") ? "none" : "block";
			var ul = group.querySelector(".dl-group-list");
			var arrow = document.getElementById("arrow-" + cbid + "-" + group.getAttribute("data-group"));
			if (keyword) {
				if (ul) ul.style.display = matchCount > 0 ? "block" : "none";
				if (arrow) arrow.className = matchCount > 0 ? "dl-arrow-down-small" : "dl-arrow-right";
			} else {
				if (ul) ul.style.display = "none";
				if (arrow) arrow.className = "dl-arrow-right";
			}
		});
		dl_updateGroupCounts(cbid, listContainer, searchInput);
	}

	function dl_toggleGroup(listContainer, cbid, g) {
		g = npIdSafe(g);
		var group = listContainer.querySelector(".dl-group[data-group='" + g + "']");
		if (!group) return;
		var ul = group.querySelector(".dl-group-list");
		var arrow = document.getElementById("arrow-" + cbid + "-" + g);
		if (!ul) return;
		var searchInput = document.getElementById(cbid + ".search");
		var isSearching = (searchInput && searchInput.value.trim() !== "");
		if (ul.style.display !== "none") {
			ul.style.display = "none";
			if (arrow) arrow.className = "dl-arrow-right";
		} else {
			ul.style.display = "block";
			if (arrow) arrow.className = "dl-arrow-down-small";
			if (!isSearching) {
				listContainer.querySelectorAll(".dl-group").forEach(function(og) {
					if (og !== group) {
						var oul = og.querySelector(".dl-group-list");
						var oar = document.getElementById("arrow-" + cbid + "-" + og.getAttribute("data-group"));
						if (oul) oul.style.display = "none";
						if (oar) oar.className = "dl-arrow-right";
					}
				});
			}
		}
	}

	function dl_syncActiveItem(cbid, listContainer, activeKey) {
		if (!listContainer) return;
		var targetLi = null;
		listContainer.querySelectorAll("li[data-key]").forEach(function(li) {
			if (activeKey && li.getAttribute("data-key") === activeKey) {
				li.classList.add("is-selected");
				targetLi = li;
			} else {
				li.classList.remove("is-selected");
			}
		});
		if (targetLi) {
			var parentGroup = targetLi.closest(".dl-group");
			listContainer.querySelectorAll(".dl-group").forEach(function(gp) {
				var gul = gp.querySelector(".dl-group-list");
				var gar = document.getElementById("arrow-" + cbid + "-" + gp.getAttribute("data-group"));
				if (gp === parentGroup) {
					if (gul) gul.style.display = "block";
					if (gar) gar.className = "dl-arrow-down-small";
				} else {
					if (gul) gul.style.display = "none";
					if (gar) gar.className = "dl-arrow-right";
				}
			});
			requestAnimationFrame(function() { targetLi.scrollIntoView({ block: "nearest" }); });
		}
	}

	function dl_openPanel(cbid, display, panel, listContainer, searchInput) {
		npCloseAllOpenPanels(panel);
		dl_adaptiveStyle(cbid);
		if (panel._docClickHandler) { document.removeEventListener("click", panel._docClickHandler); panel._docClickHandler = null; }
		if (panel._repositionHandler) {
			window.removeEventListener("scroll", panel._repositionHandler, true);
			window.removeEventListener("resize", panel._repositionHandler);
			panel._repositionHandler = null;
		}
		if (!panel._moved) { document.body.appendChild(panel); panel._moved = true; }
		panel._closeFn = function() {
			dl_closePanel(cbid, panel, listContainer, searchInput);
		};
		panel._anchorEl = display;
		var activeKey = (panel._replaceItem && panel._replaceItem.isConnected) ? panel._replaceItem.getAttribute("data-key") : "";
		dl_syncActiveItem(cbid, listContainer, activeKey);
		panel.style.display = "flex";
		var schema = npGetColorSchema(window.getComputedStyle(panel).backgroundColor);
		if (schema === "dark" || schema === "light") panel.style.colorScheme = schema;
		npRepositionPanel(panel, display);
		panel._docClickHandler = function(e) {
			if (panel.style.display !== "none" && !panel.contains(e.target) && !display.contains(e.target)) {
				dl_closePanel(cbid, panel, listContainer, searchInput);
			}
		};
		document.addEventListener("click", panel._docClickHandler);
		var ticking = false;
		panel._repositionHandler = function(e) {
			if (e && e.type === "scroll" && panel.contains(e.target)) return;
			if (ticking) return;
			ticking = true;
			requestAnimationFrame(function() { ticking = false; npRepositionPanel(panel, panel._anchorEl || display); });
		};
		window.addEventListener("scroll", panel._repositionHandler, true);
		window.addEventListener("resize", panel._repositionHandler);
	}

	function dl_closePanel(cbid, panel, listContainer, searchInput) {
		panel.style.display = "none";
		panel._replaceItem = null;
		panel._anchorEl = null;
		if (searchInput) searchInput.value = "";
		if (listContainer && searchInput) {
			dl_filterList("", cbid, listContainer, searchInput);
			listContainer.scrollTop = 0;
			listContainer.querySelectorAll("li[data-key].is-selected").forEach(function(li) { li.classList.remove("is-selected"); });
		}
		if (panel._docClickHandler) { document.removeEventListener("click", panel._docClickHandler); panel._docClickHandler = null; }
		if (panel._repositionHandler) {
			window.removeEventListener("scroll", panel._repositionHandler, true);
			window.removeEventListener("resize", panel._repositionHandler);
			panel._repositionHandler = null;
		}
	}

	function dl_find_selected_item(container, key) {
		return Array.from(container.querySelectorAll(".dl-selected-item")).find(function(el) { return el.getAttribute("data-key") === key; });
	}

	function dl_update_hidden(cbid) {
		var main = document.getElementById(cbid + ".main");
		var container = document.getElementById(cbid + ".selected");
		if (!main || !container) return;
		main.querySelectorAll('input[type="hidden"][name="' + cbid + '"]').forEach(function(el) { el.remove(); });
		container.querySelectorAll(".dl-selected-item").forEach(function(el) {
			var input = document.createElement("input");
			input.type = "hidden";
			input.name = cbid;
			input.value = el.getAttribute("data-key");
			main.insertBefore(input, container);
		});
	}

	function dl_replace_item(cbid, targetItem, newKey, newLabel) {
		var container = document.getElementById(cbid + ".selected");
		if (!container || !targetItem) return;
		var oldKey = targetItem.getAttribute("data-key") || "";
		newLabel = (newLabel || newKey).trim();
		if (oldKey === newKey) return;
		var dup = dl_find_selected_item(container, newKey);
		if (dup && dup !== targetItem) {
			var oldLblEl = targetItem.querySelector(".dl-selected-label");
			var oldLabel = oldLblEl ? oldLblEl.textContent : oldKey;
			dup.setAttribute("data-key", oldKey);
			var dupLbl = dup.querySelector(".dl-selected-label");
			if (dupLbl) { dupLbl.textContent = oldLabel; dupLbl.title = oldLabel; }
		}
		targetItem.setAttribute("data-key", newKey);
		var lbl = targetItem.querySelector(".dl-selected-label");
		if (lbl) { lbl.textContent = newLabel; lbl.title = newLabel; }
		dl_update_hidden(cbid);
	}

	function dl_add_item(cbid, key, label) {
		var container = document.getElementById(cbid + ".selected");
		if (!container) return;
		label = (label || key).trim();
		if (dl_find_selected_item(container, key)) return;
		var item = document.createElement("div");
		item.className = "cbi-input-value cbi-input-select dl-dropdown-display dl-selected-item";
		item.setAttribute("data-key", key);
		var safeLabel = npEscapeHtml(label);
		item.innerHTML = '<span class="dl-selected-label" style="cursor:pointer;text-overflow:ellipsis;" title="' + safeLabel + '">' + safeLabel + '</span>'
			+ '<span class="dl-arrow-down" style="flex-shrink:0;"></span>'
			+ '<span class="dl-remove" style="flex-shrink:0;">×</span>';
		item.querySelector(".dl-remove").addEventListener("click", function(e) {
			e.stopPropagation();
			var panel = document.getElementById(cbid + ".panel");
			var listContainer = document.getElementById(cbid + ".list");
			var searchInput = document.getElementById(cbid + ".search");
			if (panel && panel._replaceItem === item) dl_closePanel(cbid, panel, listContainer, searchInput);
			item.remove();
			dl_update_hidden(cbid);
		});
		item.addEventListener("click", function(e) {
			e.stopPropagation();
			if (container._dragging) return;
			var panel = document.getElementById(cbid + ".panel");
			var display = document.getElementById(cbid + ".display");
			var labelSpan = document.getElementById(cbid + ".label");
			var searchInput = document.getElementById(cbid + ".search");
			var listContainer = document.getElementById(cbid + ".list");
			if (!panel || !listContainer || !searchInput) return;
			dl_render_dropdown_list(cbid, panel, listContainer, labelSpan, searchInput, display);
			document.querySelectorAll(".cbi-dynamiclist-panel").forEach(function(p) { if (p !== panel) p.style.display = "none"; });
			if (panel.style.display !== "none" && panel._anchorEl === item) {
				dl_closePanel(cbid, panel, listContainer, searchInput);
			} else {
				if (panel.style.display !== "none") dl_closePanel(cbid, panel, listContainer, searchInput);
				panel._replaceItem = item;
				dl_openPanel(cbid, item, panel, listContainer, searchInput);
			}
		});
		container.appendChild(item);
		dl_update_hidden(cbid);
	}

	window.dl_dropdown_rendered = window.dl_dropdown_rendered || {};
	function dl_render_dropdown_list(cbid, panel, listContainer, labelSpan, searchInput, display) {
		if (window.dl_dropdown_rendered[cbid]) return;
		var data = window.dl_dropdown_data && window.dl_dropdown_data[cbid];
		if (!data || !listContainer) return;
		var html = "";
		if (data.ungrouped && data.ungrouped.length > 0) {
			html += '<ul style="list-style:none;padding:0;margin:0 0 8px 0;">';
			data.ungrouped.forEach(function(item) {
				html += '<li data-key="' + npEscapeHtml(String(item.key)) + '" data-node-name="' + npEscapeHtml(item.label.toLowerCase()) + '" class="list-item">'
					+ '<span class="dl-item-label" style="margin-left:12px;">' + npEscapeHtml(item.label) + '</span></li>';
			});
			html += '</ul>';
		}
		(Array.isArray(data.group_order) ? data.group_order : []).forEach(function(gname) {
			var items = data.groups && data.groups[gname];
			if (!Array.isArray(items)) return;
			var gid = npIdSafe(gname);
			html += '<div class="dl-group" data-group="' + gid + '" style="margin-bottom:8px;">'
				+ '<div class="dl-group-title" data-group-name="' + gid + '">'
				+ '<span class="dl-arrow-right" id="arrow-' + cbid + '-' + gid + '"></span>'
				+ '<b style="margin-left:6px;">' + npEscapeHtml(gname) + '</b>'
				+ '<span id="group-count-' + cbid + '-' + gid + '" style="margin-left:8px;">(' + items.length + ')</span>'
				+ '</div><ul id="group-' + cbid + '-' + gid + '" class="dl-group-list" style="display:none">';
			items.forEach(function(item) {
				html += '<li data-key="' + npEscapeHtml(String(item.key)) + '" data-node-name="' + npEscapeHtml(item.label.toLowerCase()) + '" class="dl-group-item">'
					+ '<span class="dl-item-label" title="' + npEscapeHtml(item.label) + '">' + npEscapeHtml(item.label) + '</span></li>';
			});
			html += '</ul></div>';
		});
		listContainer.innerHTML = html;
		window.dl_dropdown_rendered[cbid] = true;
		dl_adaptiveStyle(cbid);

		listContainer.addEventListener("click", function(e) {
			var li = e.target;
			while (li && li !== listContainer && !li.hasAttribute("data-key")) li = li.parentNode;
			if (!li || li === listContainer) return;
			var key = li.getAttribute("data-key") || "";
			var lblEl = li.querySelector(".dl-item-label");
			var text = ((lblEl ? lblEl.textContent : li.textContent) || key).trim();
			if (panel._replaceItem && panel._replaceItem.isConnected) dl_replace_item(cbid, panel._replaceItem, key, text);
			else dl_add_item(cbid, key, text);
			if (labelSpan) labelSpan.innerText = npI18n("pleaseChoose", "-- Please choose --");
			dl_closePanel(cbid, panel, listContainer, searchInput);
		});
		searchInput.addEventListener("input", function() {
			dl_filterList(this.value, cbid, listContainer, searchInput);
			listContainer.scrollTop = 0;
			npRepositionPanel(panel, panel._anchorEl || display);
		});
		searchInput.addEventListener("keydown", function(e) {
			if (e.key === "Enter" || e.keyCode === 13) { e.stopPropagation(); e.preventDefault(); searchInput.blur(); }
		});
		listContainer.querySelectorAll(".dl-group-title").forEach(function(title) {
			title.addEventListener("click", function() {
				var g = this.closest(".dl-group");
				var gn = g && g.getAttribute("data-group");
				if (gn) { dl_toggleGroup(listContainer, cbid, gn); npRepositionPanel(panel, panel._anchorEl || display); }
			});
		});
		npBindWheelTrap(panel, listContainer);
	}

	if (!window.pwFailoverBatchKey) {
		window.pwFailoverBatchKey = function(cbid, mode) {
			var container = document.getElementById(cbid + ".selected");
			var data = window.dl_dropdown_data && window.dl_dropdown_data[cbid];
			if (!container || !data) return;
			if (mode === "clear") {
				var items = Array.from(container.querySelectorAll(".dl-selected-item"));
				if (!items.length) return;
				if (!confirm(npI18n("clearBackupConfirm", "Clear all nodes in the manual backup list?"))) return;
				items.forEach(function(el) { el.remove(); });
				dl_update_hidden(cbid);
				return;
			}
			var kw = prompt(npI18n("enterKeyword", "Please enter the node keyword, pay attention to distinguish between spaces, uppercase and lowercase."), "");
			if (!kw) return;
			if (mode === "add") {
				var ungrouped = Array.isArray(data.ungrouped) ? data.ungrouped : [];
				var groups = (data.groups && typeof data.groups === "object" && !Array.isArray(data.groups)) ? Object.values(data.groups) : [];
				var allItems = ungrouped.concat.apply(ungrouped, groups);
				allItems.forEach(function(item) {
					if (item && item.key && item.label && item.label.indexOf(kw) !== -1) dl_add_item(cbid, item.key, item.label);
				});
			} else if (mode === "remove") {
				Array.from(container.querySelectorAll(".dl-selected-item")).forEach(function(el) {
					var lbl = el.querySelector(".dl-selected-label");
					if ((lbl ? lbl.textContent : "").indexOf(kw) !== -1) el.remove();
				});
				dl_update_hidden(cbid);
			}
		};
	}

	/* ==================== 3. MultiValue (mv_*) ==================== */
	function mv_adaptiveStyle(cbid) {
		var mainDiv = document.getElementById(cbid);
		var hiddenRef = document.getElementById(cbid + ".ref");
		if (!hiddenRef || !mainDiv) return;
		var elOption = hiddenRef.getElementsByTagName("option")[0];
		if (!elOption) return;
		var styleMain = window.getComputedStyle(mainDiv);
		var styleSelect = window.getComputedStyle(hiddenRef);
		var styleOption = window.getComputedStyle(elOption);
		var hasExplicitW = npIsExplicitSize(styleSelect.width);
		var isPercentW = hasExplicitW && styleSelect.width.endsWith("%");
		var hasExplicitMinW = npIsExplicitSize(styleSelect.minWidth);
		var hasExplicitMaxW = npIsExplicitSize(styleSelect.maxWidth) && styleSelect.maxWidth !== "100%";
		var resolvedMaxW = hasExplicitMaxW ? ("min(100%, " + styleSelect.maxWidth + ")") : "100%";

		var styleNode = document.head.querySelector('style[data-mv-adaptive="' + CSS.escape(cbid) + '"]');
		if (!styleNode) {
			styleNode = document.createElement("style");
			styleNode.setAttribute("data-mv-adaptive", cbid);
			document.head.appendChild(styleNode);
		}
		var containerStyleNames = ["color", "margin", "lineHeight", "border", "borderRadius"];
		if (styleSelect.borderBottomStyle !== "none") containerStyleNames.push("borderBottomWidth", "borderBottomStyle", "borderBottomColor");
		var inTableRow = !!mainDiv.closest(".cbi-section-table-row");
		var widthRules = ["height: auto !important;", "min-height: 0 !important;", "max-width: 100%;", inTableRow ? "min-width: 150px;" : "min-width: 240px;", "width: auto !important;"];

		var colors = npGetNodeSelectorColors(hiddenRef, false);
		var panelRadius = styleSelect.borderRadius;
		var panelBorderColor = (styleSelect.borderTopStyle !== "none" && styleSelect.borderTopColor) ? styleSelect.borderTopColor : "rgba(127, 127, 127, 0.35)";
		var optionColor = colors.backgroundColor;
		var titleColor = npGetColorSchema(optionColor) === "light" ? npDarker(optionColor, 30) : npLighter(optionColor, 30);
		var selectStyleCSS = ["#" + CSS.escape(cbid) + " {", npStyle2Css(styleSelect, containerStyleNames), npStyle2Css(styleSelect, ["backgroundColor"]), widthRules.join(" "), "padding-right: " + styleMain.paddingLeft + " !important;", "}", "#" + CSS.escape(cbid + ".search") + " { border-color: " + panelBorderColor + "; }"];
		var optionStyleCSS = ["#" + CSS.escape(cbid + ".panel") + " {", npStyle2Css(styleOption, ["color", "lineHeight"]), "background-color: " + optionColor + ";", "color: " + colors.color + ";", "border-radius: " + panelRadius + ";", "}"];
		var titleStyleCSS = ["#" + CSS.escape(cbid + ".panel") + " .group-title {", "background-color: " + titleColor + " !important;", "color: " + colors.color + ";", "}"];
		styleNode.textContent = [].concat(selectStyleCSS, optionStyleCSS, titleStyleCSS).join("\n");
	}

	function mv_toggleGroup(opt, nodeList, searchInput, g) {
		g = npIdSafe(g);
		var ul = document.getElementById("group-" + opt + "-" + g);
		var arrow = document.getElementById("arrow-" + opt + "-" + g);
		if (!ul) return;
		var isSearching = searchInput.value.trim().length > 0;
		if (isSearching) {
			ul.style.display = ul.style.display === "none" ? "block" : "none";
			if (arrow) arrow.className = ul.style.display === "none" ? "mv-arrow-right" : "mv-arrow-down-small";
			return;
		}
		nodeList.querySelectorAll(".group-block").forEach(function(group) {
			var gname = group.getAttribute("data-group");
			if (gname !== g) {
				var gul = document.getElementById("group-" + opt + "-" + gname);
				var gar = document.getElementById("arrow-" + opt + "-" + gname);
				if (gul) gul.style.display = "none";
				if (gar) gar.className = "mv-arrow-right";
			}
		});
		if (nodeList.parentNode) nodeList.parentNode.scrollTop = 0;
		ul.style.display = ul.style.display === "none" ? "block" : "none";
		if (arrow) arrow.className = ul.style.display === "none" ? "mv-arrow-right" : "mv-arrow-down-small";
	}

	function mv_updateCount(opt, nodeList, searchInput) {
		var isSearching = searchInput.value.trim().length > 0;
		var cbs = isSearching
			? Array.from(nodeList.querySelectorAll("input[type=checkbox]")).filter(function(cb) { return cb.closest("li").style.display !== "none"; })
			: nodeList.querySelectorAll("input[type=checkbox]");
		var checked = 0;
		cbs.forEach(function(cb) { if (cb.checked) checked++; });
		var totalSpan = document.getElementById("count-" + opt);
		if (totalSpan) {
			totalSpan.innerHTML = npEscapeHtml(npI18n("selectedLabel", "Selected:")) + " <strong class='pw-text-accent'>" + checked + "/" + cbs.length + "</strong>";
		}
		nodeList.querySelectorAll(".group-block").forEach(function(group) {
			var gname = group.getAttribute("data-group");
			var groupChecked = 0, totalCount = 0;
			group.querySelectorAll("li[data-node-name] input[type=checkbox]").forEach(function(cb) {
				var li = cb.closest("li");
				if (!isSearching || li.style.display !== "none") {
					totalCount++;
					if (cb.checked) groupChecked++;
				}
			});
			var span = document.getElementById("group-count-" + opt + "-" + gname);
			if (span) span.textContent = "(" + groupChecked + "/" + totalCount + ")";
		});
	}

	function mv_collapseAllGroups(opt, nodeList) {
		nodeList.querySelectorAll(".group-block").forEach(function(group) {
			var gname = group.getAttribute("data-group");
			var ul = document.getElementById("group-" + opt + "-" + gname);
			var arrow = document.getElementById("arrow-" + opt + "-" + gname);
			if (ul) ul.style.display = "none";
			if (arrow) arrow.className = "mv-arrow-right";
		});
	}

	function mv_filterGroups(searchInput, opt, nodeList) {
		var keyword = searchInput.value.trim().toLowerCase();
		nodeList.querySelectorAll(".group-block").forEach(function(group) {
			var matchCount = 0;
			group.querySelectorAll("li[data-node-name]").forEach(function(li) {
				var name = li.getAttribute("data-node-name") || "";
				if (!keyword || name.indexOf(keyword) !== -1) { li.style.display = ""; matchCount++; }
				else { li.style.display = "none"; }
			});
			var gname = group.getAttribute("data-group");
			var ul = document.getElementById("group-" + opt + "-" + gname);
			var arrow = document.getElementById("arrow-" + opt + "-" + gname);
			if (matchCount === 0 && keyword !== "") {
				group.style.display = "none";
			} else {
				group.style.display = "";
				if (keyword && ul && arrow) { ul.style.display = ""; arrow.className = "mv-arrow-down-small"; }
			}
		});
		mv_updateCount(opt, nodeList, searchInput);
		if (!keyword) mv_collapseAllGroups(opt, nodeList);
	}

	var mvOrderState = {};
	var mvLabelsMap = {};

	function mv_initOrderState(cbid, opt, nodeList, searchInput) {
		if (mvOrderState[cbid]) return;
		var root = document.getElementById(cbid);
		if (!root) return;
		try {
			mvOrderState[cbid] = JSON.parse(root.dataset.ordered || "[]");
			mvLabelsMap[cbid] = JSON.parse(root.dataset.labels || "{}");
		} catch (e) {
			mvOrderState[cbid] = [];
			mvLabelsMap[cbid] = {};
		}
		mv_syncOrderDOM(cbid, opt, nodeList, searchInput);
		var listEl = document.getElementById(cbid + ".order_list");
		if (listEl && window.Sortable && !listEl.dataset.sortableInit) {
			listEl.dataset.sortableInit = "1";
			window.Sortable.create(listEl, {
				animation: 140,
				filter: ".mv-order-rm",
				preventOnFilter: false,
				onEnd: function() {
					var next = [];
					listEl.querySelectorAll(".mv-order-chip[data-key]").forEach(function(ch) {
						var k = ch.getAttribute("data-key");
						if (k) next.push(k);
					});
					mvOrderState[cbid] = next;
					mv_syncOrderDOM(cbid, opt, nodeList, searchInput);
				}
			});
		}
	}

	function mv_syncOrderDOM(cbid, opt, nodeList, searchInput) {
		var arr = mvOrderState[cbid] || [];
		var labels = mvLabelsMap[cbid] || {};
		var hq = document.getElementById(cbid + ".hidden_queue");
		if (hq) {
			hq.innerHTML = "";
			arr.forEach(function(k) {
				var inp = document.createElement("input");
				inp.type = "hidden";
				inp.name = cbid;
				inp.value = k;
				hq.appendChild(inp);
			});
		}
		var wrap = document.getElementById(cbid + ".order_wrap");
		var listEl = document.getElementById(cbid + ".order_list");
		if (wrap && listEl) {
			wrap.style.display = arr.length > 0 ? "block" : "none";
			listEl.innerHTML = "";
			arr.forEach(function(k, idx) {
				var chip = document.createElement("span");
				chip.className = "mv-order-chip" + (idx === 0 ? " is-primary" : "");
				chip.setAttribute("data-key", k);
				var fullLbl = labels[k] || k;
				chip.title = "#" + (idx + 1) + " " + fullLbl;
				var badgeTxt = (idx === 0) ? ("1 · " + npI18n("primaryBadge", "Primary")) : String(idx + 1);
				var idxEl = document.createElement("span");
				idxEl.className = "mv-order-idx";
				idxEl.textContent = badgeTxt;
				var txtEl = document.createElement("span");
				txtEl.className = "mv-order-txt";
				txtEl.textContent = fullLbl;
				var rmEl = document.createElement("i");
				rmEl.className = "mv-order-rm";
				rmEl.title = "Remove";
				rmEl.textContent = "×";
				chip.appendChild(idxEl);
				chip.appendChild(txtEl);
				chip.appendChild(rmEl);
				rmEl.addEventListener("click", function(ev) {
					ev.stopPropagation();
					mvOrderState[cbid] = (mvOrderState[cbid] || []).filter(function(x) { return x !== k; });
					var cb = document.getElementById(cbid + "." + k);
					if (cb) cb.checked = false;
					mv_syncOrderDOM(cbid, opt, nodeList, searchInput);
					if (window.mv_nodeitem_rendered && window.mv_nodeitem_rendered[cbid] && nodeList && searchInput) {
						mv_updateCount(opt, nodeList, searchInput);
					} else {
						var totalSpan = document.getElementById("count-" + opt);
						var totalKeys = Object.keys(labels).length;
						if (totalSpan) {
							totalSpan.innerHTML = npEscapeHtml(npI18n("selectedLabel", "Selected:")) + " <strong class='pw-text-accent'>" + mvOrderState[cbid].length + "/" + totalKeys + "</strong>";
						}
					}
				});
				listEl.appendChild(chip);
			});
		}
	}

	window.mv_nodeitem_rendered = window.mv_nodeitem_rendered || {};
	function mv_render_multivalue_list(cbid, opt, nodeList, searchInput) {
		if (window.mv_nodeitem_rendered[cbid]) return;
		var root = document.getElementById(cbid);
		if (!root) return;
		mv_initOrderState(cbid, opt, nodeList, searchInput);
		var curSelectedMap = {};
		(mvOrderState[cbid] || []).forEach(function(k) { curSelectedMap[k] = true; });
		root.querySelectorAll(".group-items").forEach(function(ul) {
			var items = JSON.parse(ul.dataset.items || "[]");
			ul.innerHTML = "";
			items.forEach(function(item) {
				var li = document.createElement("li");
				li.className = "node-item";
				li.setAttribute("data-node-name", item.label.toLowerCase());
				li.title = item.label;
				var row = document.createElement("div");
				row.className = "mv-node-row";
				var checkboxId = cbid + "." + item.key;
				var checkbox = document.createElement("input");
				checkbox.type = "checkbox";
				checkbox.className = "cbi-input-checkbox mv-node-checkbox";
				checkbox.id = checkboxId;
				// Note: no checkbox.name = cbid here! Submission is strictly driven by ordered #<cbid>.hidden_queue
				checkbox.value = item.key;
				checkbox.dataset.key = item.key;
				if (curSelectedMap[item.key]) checkbox.checked = true;
				var label = document.createElement("label");
				label.className = "mv-node-label";
				label.htmlFor = checkboxId;
				label.textContent = item.label;
				row.appendChild(checkbox);
				row.appendChild(label);
				li.appendChild(row);
				ul.appendChild(li);
			});
		});
		window.mv_nodeitem_rendered[cbid] = true;
		searchInput.addEventListener("input", function() { mv_filterGroups(searchInput, opt, nodeList); });
		searchInput.addEventListener("keydown", function(e) {
			if (e.key === "Enter" || e.keyCode === 13) { e.stopPropagation(); e.preventDefault(); searchInput.blur(); }
		});
		nodeList.addEventListener("change", function(ev) {
			var cb = ev.target;
			if (cb && cb.type === "checkbox") {
				var k = cb.dataset.key || cb.value;
				var arr = mvOrderState[cbid] || [];
				var pos = arr.indexOf(k);
				if (cb.checked && pos === -1) {
					arr.push(k);
				} else if (!cb.checked && pos !== -1) {
					arr.splice(pos, 1);
				}
				mvOrderState[cbid] = arr;
				mv_syncOrderDOM(cbid, opt, nodeList, searchInput);
			}
			mv_updateCount(opt, nodeList, searchInput);
		});
	}

	function mv_selectAll(cbid, opt, flag) {
		var nodeList = document.getElementById(cbid + ".node_list");
		var searchInput = document.getElementById(cbid + ".search");
		if (!nodeList || !searchInput) return;
		if (!window.mv_nodeitem_rendered[cbid]) {
			mv_render_multivalue_list(cbid, opt, nodeList, searchInput);
		}
		var arr = (mvOrderState[cbid] || []).slice();
		var inArr = {};
		arr.forEach(function(k) { inArr[k] = true; });
		var anyVisibleGroup = Array.from(nodeList.querySelectorAll(".group-items")).some(function(u) { return u.style.display !== "none"; });
		nodeList.querySelectorAll("input[type=checkbox]").forEach(function(cb) {
			var li = cb.closest("li");
			var eligible = anyVisibleGroup ? (cb.offsetParent !== null) : (!li || li.style.display !== "none");
			if (eligible) {
				cb.checked = flag;
				var k = cb.dataset.key || cb.value;
				if (flag && !inArr[k]) {
					arr.push(k);
					inArr[k] = true;
				} else if (!flag && inArr[k]) {
					inArr[k] = false;
				}
			}
		});
		if (!flag) {
			arr = arr.filter(function(k) { return inArr[k] !== false; });
		}
		mvOrderState[cbid] = arr;
		mv_syncOrderDOM(cbid, opt, nodeList, searchInput);
		mv_updateCount(opt, nodeList, searchInput);
	}

	function mv_onControlVisible(cbid, cb) {
		var root = document.getElementById(cbid);
		if (!root) return;
		var container = root.closest(".cbi-value");
		if (!container) return;
		if (container.offsetParent !== null) { cb(); return; }
		var observer = new MutationObserver(function() {
			if (container.offsetParent !== null) { observer.disconnect(); cb(); }
		});
		observer.observe(container, { attributes: true, attributeFilter: ["style", "class"] });
	}

	/* ==================== Unified Adaptive Resize Registry ==================== */
	var lvSet = new Set(), dlSet = new Set(), mvSet = new Set();
	function lv_registerAdaptive(cbid) { lvSet.add(cbid); lv_adaptiveStyle(cbid); }
	function dl_registerAdaptive(cbid) { dlSet.add(cbid); dl_adaptiveStyle(cbid); }
	function mv_registerAdaptive(cbid) { mvSet.add(cbid); mv_adaptiveStyle(cbid); }
	function mv_multivalue_init(cbid, opt, nodeList, searchInput) {
		mv_initOrderState(cbid, opt, nodeList, searchInput);
		mv_onControlVisible(cbid, function() {
			var root = document.getElementById(cbid);
			if (!root || root.dataset.rendered) return;
			root.dataset.rendered = "1";
			mv_render_multivalue_list(cbid, opt, nodeList, searchInput);
		});
		mv_registerAdaptive(cbid);
	}

	function refreshAllAdaptiveStyles() {
		lvSet.forEach(function(cbid) {
			lv_adaptiveStyle(cbid);
			var el = document.getElementById(cbid + ".label");
			if (el && el.title && el.textContent !== el.title.trim()) el.textContent = el.title.trim();
		});
		dlSet.forEach(dl_adaptiveStyle);
		mvSet.forEach(mv_adaptiveStyle);
	}

	var resizeTicking = false;
	window.addEventListener("resize", function() {
		if (resizeTicking) return;
		resizeTicking = true;
		requestAnimationFrame(function() {
			refreshAllAdaptiveStyles();
			resizeTicking = false;
		});
	});

	document.addEventListener("keydown", function(e) {
		if (e.key === "Escape" || e.keyCode === 27) {
			var hadOpen = false;
			document.querySelectorAll(".lv-dropdown-panel, .dl-dropdown-panel").forEach(function(p) {
				if (p.style.display !== "none") {
					hadOpen = true;
					if (typeof p._closeFn === "function") p._closeFn();
					else p.style.display = "none";
				}
			});
			if (hadOpen) {
				e.stopPropagation();
			}
		}
	});

	try {
		var themeTicking = false;
		var onThemeMutate = function() {
			if (themeTicking) return;
			themeTicking = true;
			requestAnimationFrame(function() {
				themeTicking = false;
				refreshAllAdaptiveStyles();
				setTimeout(refreshAllAdaptiveStyles, 60);
			});
		};
		var npThemeObs = new MutationObserver(onThemeMutate);
		npThemeObs.observe(document.documentElement, {
			attributes: true,
			attributeFilter: ["data-argon-mode", "data-darkmode", "data-pw-dark", "data-theme", "class"]
		});
		if (window.matchMedia) {
			var npMq = window.matchMedia("(prefers-color-scheme: dark)");
			if (npMq.addEventListener) npMq.addEventListener("change", onThemeMutate);
			else if (npMq.addListener) npMq.addListener(onThemeMutate);
		}
	} catch (e) {}

	/* Export public global APIs for CBI widget templates & external callers */
	Object.assign(window, {
		npRefreshAllAdaptive: refreshAllAdaptiveStyles,
		npCloseAllOpenPanels: npCloseAllOpenPanels,
		lv_adaptiveStyle: lv_adaptiveStyle,
		lv_registerAdaptive: lv_registerAdaptive,
		lv_ellipsisByWidth: lv_ellipsisByWidth,
		lv_render_dropdown_list: lv_render_dropdown_list,
		lv_openPanel: lv_openPanel,
		lv_closePanel: lv_closePanel,
		lv_change: lv_change,
		lv_filterList: lv_filterList,
		lv_toggleGroup: lv_toggleGroup,
		lv_highlightSelectedItem: lv_highlightSelectedItem,
		lv_updateGroupCounts: lv_updateGroupCounts,
		lv_repositionPanel: npRepositionPanel,
		lv_escape_html: npEscapeHtml,
		lv_idSafe: npIdSafe,
		dl_adaptiveStyle: dl_adaptiveStyle,
		dl_registerAdaptive: dl_registerAdaptive,
		dl_render_dropdown_list: dl_render_dropdown_list,
		dl_openPanel: dl_openPanel,
		dl_closePanel: dl_closePanel,
		dl_add_item: dl_add_item,
		dl_replace_item: dl_replace_item,
		dl_update_hidden: dl_update_hidden,
		dl_filterList: dl_filterList,
		dl_toggleGroup: dl_toggleGroup,
		dl_repositionPanel: npRepositionPanel,
		dl_escape_html: npEscapeHtml,
		dl_idSafe: npIdSafe,
		mv_adaptiveStyle: mv_adaptiveStyle,
		mv_registerAdaptive: mv_registerAdaptive,
		mv_multivalue_init: mv_multivalue_init,
		mv_render_multivalue_list: mv_render_multivalue_list,
		mv_toggleGroup: mv_toggleGroup,
		mv_selectAll: mv_selectAll,
		mv_updateCount: mv_updateCount,
		mv_filterGroups: mv_filterGroups,
		mv_collapseAllGroups: mv_collapseAllGroups,
		mv_idSafe: npIdSafe
	});
})();
