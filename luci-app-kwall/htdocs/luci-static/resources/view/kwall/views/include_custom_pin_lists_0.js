/* KWall Static View Bundle: include_custom_pin_lists_0 (browser-cached, named context) */
var __KWL_C_include_custom_pin_lists_0 = (window.kwlPopCtx ? window.kwlPopCtx('include_custom_pin_lists_0') : ((window.__KWL_Q && window.__KWL_Q.include_custom_pin_lists_0 && window.__KWL_Q.include_custom_pin_lists_0.shift()) || { V: {}, R: {} }));
var _kwlT = window._kwlT || function(k) { return (window._KWL_I18N && window._KWL_I18N[k] != null) ? window._KWL_I18N[k] : k; };
(function() {
		const IS_SHUNT_SELECTED = (__KWL_C_include_custom_pin_lists_0.R.is_shunt_selected);
		const IS_SERVICE_ENABLED = (__KWL_C_include_custom_pin_lists_0.R.is_service_enabled);
		const CONFIG_NAME = "" + __KWL_C_include_custom_pin_lists_0.V.config + "";
		const CL_DATA_URL = "" + __KWL_C_include_custom_pin_lists_0.V.url_pin_lists_data + "";
		const CL_SAVE_URL = "" + __KWL_C_include_custom_pin_lists_0.V.url_pin_lists_save + "";
		const INIT_EDITOR = (__KWL_C_include_custom_pin_lists_0.R.init_editor);
		const BOX_KEYS = ["block", "direct", "proxy"];
		const PIN_RIDS = { block: "spl_pin_block", direct: "spl_pin_direct", proxy: "spl_pin_proxy" };
		const KNOWN_PFX = { full: 1, domain: 1, keyword: 1, regexp: 1, geosite: 1 };

		let clState = INIT_EDITOR || {};
		let clSearchHits = [];
		let clSearchCursor = 0;

		function escHtml(s) {
			return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) {
				return ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c];
			});
		}

		function isValidIpv4(ip) {
			const m = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(ip);
			if (!m) return false;
			for (let i = 1; i <= 4; i++) {
				const n = Number(m[i]);
				if (n < 0 || n > 255 || (m[i].length > 1 && m[i][0] === "0")) return false;
			}
			return true;
		}

		function isValidIpv6(ip) {
			if (!ip || ip.indexOf(":") === -1 || /[^0-9a-fA-F:.]/.test(ip)) return false;
			if ((ip.match(/::/g) || []).length > 1) return false;
			if (/:::/.test(ip)) return false;
			const parts = ip.split("::");
			const left = parts[0] ? parts[0].split(":") : [];
			const right = (parts.length > 1 && parts[1]) ? parts[1].split(":") : [];
			let groups = 0;
			const checkSegs = function(arr, allowV4Tail) {
				for (let i = 0; i < arr.length; i++) {
					const seg = arr[i];
					if (allowV4Tail && i === arr.length - 1 && seg.indexOf(".") !== -1) {
						if (!isValidIpv4(seg)) return false;
						groups += 2;
					} else {
						if (!/^[0-9a-fA-F]{1,4}$/.test(seg)) return false;
						groups += 1;
					}
				}
				return true;
			};
			if (!checkSegs(left, parts.length === 1)) return false;
			if (parts.length > 1 && !checkSegs(right, true)) return false;
			return parts.length > 1 ? (groups < 8) : (groups === 8);
		}

		function canonIpTokenJs(s) {
			const slash = s.indexOf("/");
			if (slash !== -1) {
				const ip = s.slice(0, slash);
				const maskStr = s.slice(slash + 1);
				if (!/^\d+$/.test(maskStr)) return null;
				const m = Number(maskStr);
				if (isValidIpv4(ip) && m >= 0 && m <= 32) {
					return { cidr: s, key: (m === 32 ? ip.toLowerCase() : (ip.toLowerCase() + "/" + m)) };
				}
				if (isValidIpv6(ip) && m >= 0 && m <= 128) {
					return { cidr: s, key: (m === 128 ? ip.toLowerCase() : (ip.toLowerCase() + "/" + m)) };
				}
				return null;
			}
			if (isValidIpv4(s)) return { cidr: s + "/32", key: s.toLowerCase() };
			if (isValidIpv6(s)) return { cidr: s + "/128", key: s.toLowerCase() };
			return null;
		}

		function isValidHostnameJs(h) {
			if (!h || h.length > 253 || h.indexOf("..") !== -1) return false;
			const labels = h.split(".");
			for (let i = 0; i < labels.length; i++) {
				const lb = labels[i];
				if (!lb || lb.length > 63 || !/^[a-z0-9_](?:[a-z0-9_-]*[a-z0-9_])?$/i.test(lb)) return false;
			}
			return !/^\d+$/.test(labels[labels.length - 1]);
		}

		function parseMixedBoxJs(rawText) {
			const domains = [], domSeen = Object.create(null);
			const ips = [], ipSeen = Object.create(null);
			const normLines = [];
			const invalid = [];

			function handleToken(rawTok, lineNo) {
				let t = String(rawTok || "").trim();
				if (!t || t[0] === "#" || t[0] === ";" || t.slice(0, 2) === "//") return;
				if (/^regexp:/i.test(t)) {
					const pat = t.slice(7).trim();
					if (!pat) {
						invalid.push({ line: lineNo, token: rawTok, reason: "" + _kwlT("Empty regexp pattern") + "" });
						return;
					}
					const entry = "regexp:" + pat;
					const k = entry.toLowerCase();
					if (!domSeen[k]) { domSeen[k] = 1; domains.push(entry); normLines.push(entry); }
					return;
				}
				if (t.indexOf("://") !== -1) {
					t = t.replace(/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//, "").replace(/[/?#].*$/, "").replace(/^[^@]+@/, "").trim();
				}
				if (/^geoip[/:]/i.test(t)) {
					invalid.push({ line: lineNo, token: rawTok, reason: "" + _kwlT("GeoIP sets belong in Built-in Rule-Sets (.srs) below") + "" });
					return;
				}
				if (t[0] === "[") {
					const bm = /^\[([^\]]+)\](.*)$/.exec(t);
					if (bm) {
						const rest = (bm[2] || "").trim();
						if (!rest || /^:\d+$/.test(rest)) t = bm[1];
						else if (/^\/\d+$/.test(rest)) t = bm[1] + rest;
					}
				}
				if (/^geosite\//i.test(t)) t = "geosite:" + t.slice(8);

				const cm = /^([a-zA-Z0-9_.-]+):(.+)$/.exec(t);
				if (cm && cm[2].indexOf(":") === -1) {
					const plow = cm[1].toLowerCase();
					if (!KNOWN_PFX[plow] && /^\d+$/.test(cm[2])) {
						t = cm[1];
					} else if (plow === "full" || plow === "domain") {
						t = plow + ":" + cm[2].replace(/[/?#].*$/, "").replace(/:\d+$/, "");
					}
				}

				const ipRes = canonIpTokenJs(t);
				if (ipRes) {
					if (!ipSeen[ipRes.key]) { ipSeen[ipRes.key] = 1; ips.push(ipRes.cidr); normLines.push(ipRes.cidr); }
					return;
				}
				if (/^\d+\.\d+\.\d+\.\d+/.test(t) || (t.indexOf(":") !== -1 && !cm) || t.indexOf("/") !== -1) {
					invalid.push({ line: lineNo, token: rawTok, reason: "" + _kwlT("Invalid IP address or CIDR mask") + "" });
					return;
				}

				const pm = /^([a-zA-Z]+):(.+)$/.exec(t);
				if (pm) {
					const pfx = pm[1].toLowerCase();
					const body = pm[2].trim();
					if (!KNOWN_PFX[pfx]) {
						invalid.push({ line: lineNo, token: rawTok, reason: "" + _kwlT("Unsupported prefix (use full:, domain:, keyword:, regexp:, or geosite:)") + "" });
						return;
					}
					if (pfx === "keyword") {
						const kw = body.toLowerCase();
						if (!kw || /\s/.test(kw)) {
							invalid.push({ line: lineNo, token: rawTok, reason: "" + _kwlT("Invalid keyword token") + "" });
							return;
						}
						const entry = "keyword:" + kw;
						if (!domSeen[entry]) { domSeen[entry] = 1; domains.push(entry); normLines.push(entry); }
						return;
					}
					if (pfx === "geosite") {
						const gs = body.toLowerCase();
						if (!/^[a-z0-9_!@.-]+$/.test(gs)) {
							invalid.push({ line: lineNo, token: rawTok, reason: "" + _kwlT("Invalid geosite tag name") + "" });
							return;
						}
						const entry = "geosite:" + gs;
						if (!domSeen[entry]) { domSeen[entry] = 1; domains.push(entry); normLines.push(entry); }
						return;
					}
					const host = body.toLowerCase().replace(/[/?#].*$/, "").replace(/:\d+$/, "").replace(/^\*\./, "").replace(/^\.+/, "").replace(/\.+$/, "");
					if (!host || !isValidHostnameJs(host) || (pfx === "domain" && host.indexOf(".") === -1)) {
						invalid.push({ line: lineNo, token: rawTok, reason: "" + _kwlT("Invalid domain name") + "" });
						return;
					}
					const entry = (pfx === "full") ? ("full:" + host) : host;
					if (!domSeen[entry]) { domSeen[entry] = 1; domains.push(entry); normLines.push(entry); }
					return;
				}

				const bare = t.toLowerCase().replace(/^\*\./, "").replace(/^\.+/, "").replace(/\.+$/, "").replace(/[/?#].*$/, "");
				if (bare === "localhost") {
					if (!domSeen["full:localhost"]) { domSeen["full:localhost"] = 1; domains.push("full:localhost"); normLines.push("full:localhost"); }
					return;
				}
				if (!bare || !isValidHostnameJs(bare)) {
					invalid.push({ line: lineNo, token: rawTok, reason: "" + _kwlT("Invalid domain or IP format") + "" });
					return;
				}
				if (bare.indexOf(".") === -1) {
					invalid.push({ line: lineNo, token: rawTok, reason: "" + _kwlT("Missing domain TLD (use keyword: for keyword match or full: for single LAN hostname)") + "" });
					return;
				}
				if (!domSeen[bare]) { domSeen[bare] = 1; domains.push(bare); normLines.push(bare); }
			}

			const rawLines = String(rawText || "").replace(/\r\n/g, "\n").split("\n");
			for (let i = 0; i < rawLines.length; i++) {
				let ln = rawLines[i].replace(/\s+#.*$/, "").replace(/^\s*#.*$/, "").replace(/\s+\/\/.*$/, "").replace(/^\s*\/\/.*$/, "").trim();
				if (!ln || ln[0] === ";") continue;
				if (/^regexp:/i.test(ln)) {
					handleToken(ln, i + 1);
				} else {
					ln.split(/[,;\s]+/).forEach(function(tk) {
						if (tk) handleToken(tk, i + 1);
					});
				}
			}
			return { domains: domains, ip_cidrs: ips, normLines: normLines, invalid: invalid };
		}

		function collectCurrentPayload(applyNow) {
			return {
				block_text: (document.getElementById("pw_cl_ta_block") && document.getElementById("pw_cl_ta_block").value) || "",
				direct_text: (document.getElementById("pw_cl_ta_direct") && document.getElementById("pw_cl_ta_direct").value) || "",
				proxy_text: (document.getElementById("pw_cl_ta_proxy") && document.getElementById("pw_cl_ta_proxy").value) || "",
				block_enabled: !!(document.getElementById("pw_cl_en_block") && document.getElementById("pw_cl_en_block").checked),
				direct_enabled: !!(document.getElementById("pw_cl_en_direct") && document.getElementById("pw_cl_en_direct").checked),
				proxy_enabled: !!(document.getElementById("pw_cl_en_proxy") && document.getElementById("pw_cl_en_proxy").checked),
				apply: !!applyNow
			};
		}

		function syncHiddenFormPayload(isDirty) {
			const dEl = document.getElementById("pw_pin_lists_dirty");
			const pEl = document.getElementById("pw_pin_lists_payload");
			const pill = document.getElementById("pw_cl_dirty_pill");
			if (dEl) dEl.value = isDirty ? "1" : "0";
			if (pEl) pEl.value = isDirty ? JSON.stringify(collectCurrentPayload(false)) : "";
			if (pill) pill.style.display = isDirty ? "inline-flex" : "none";
		}

		function syncFlatTabBadge(totalPinCount) {
			const bdg = document.getElementById("pw_sft_pin_badge");
			if (!bdg) return;
			const n = Number(totalPinCount) || 0;
			bdg.textContent = String(n);
			bdg.style.display = n > 0 ? "" : "none";
		}

		function formatCountText(domCnt, ipCnt) {
			if (domCnt === 0 && ipCnt === 0) return "0";
			const parts = [];
			if (domCnt > 0) parts.push(domCnt + " " + _kwlT("domains") + "");
			if (ipCnt > 0) parts.push(ipCnt + " IP");
			return parts.join(" · ");
		}

		function renderInheritedFootnotes(editorObj) {
			BOX_KEYS.forEach(function(k) {
				const box = document.getElementById("pw_cl_inh_" + k);
				if (!box) return;
				const info = editorObj && editorObj[k];
				const inh = (info && Array.isArray(info.inherited)) ? info.inherited : [];
				if (!inh.length) {
					box.style.display = "none";
					box.innerHTML = "";
					return;
				}
				const preview = inh.slice(0, 8).map(function(it) {
					return "<code>" + escHtml(it.value) + "</code> <span style='opacity:0.7;'>(" + escHtml(it.rule) + ")</span>";
				}).join(", ") + (inh.length > 8 ? (" ... +" + (inh.length - 8)) : "");
				box.innerHTML = "<div>🔗 <b>+" + inh.length + "</b> " + _kwlT("additional custom entries synced from other shunt rules") + " "
					+ "<button type='button' class='pw-bare-btn' style='text-decoration:underline;cursor:pointer;font-size:11px;' onclick='var n=this.parentNode.nextSibling;if(n)n.style.display=(n.style.display===\"none\"?\"block\":\"none\");'>" + _kwlT("View") + "</button></div>"
					+ "<div style='display:none;margin-top:4px;word-break:break-all;'>" + preview + "</div>";
				box.style.display = "block";
			});
		}

		function evaluateAndRenderLint() {
			const parsed = {};
			const seenDom = Object.create(null);
			const seenIp = Object.create(null);
			const crossDups = [];

			BOX_KEYS.forEach(function(k) {
				const ta = document.getElementById("pw_cl_ta_" + k);
				const en = !!(document.getElementById("pw_cl_en_" + k) && document.getElementById("pw_cl_en_" + k).checked);
				const card = document.getElementById("pw_cl_card_" + k);
				if (card) card.classList.toggle("is-paused", !en);
				const p = parseMixedBoxJs(ta ? ta.value : "");
				p.enabled = en;
				parsed[k] = p;

				const cntEl = document.getElementById("pw_cl_cnt_" + k);
				if (cntEl) cntEl.textContent = formatCountText(p.domains.length, p.ip_cidrs.length);

				const lintEl = document.getElementById("pw_cl_lint_" + k);
				if (lintEl) {
					if (p.invalid.length > 0) {
						const items = p.invalid.slice(0, 3).map(function(iv) {
							return "<li><code>" + escHtml(iv.token) + "</code> — " + escHtml(iv.reason) + "</li>";
						}).join("");
						lintEl.className = "pw-cl-lint is-err";
						lintEl.innerHTML = "<b>⚠ " + _kwlT("Format issue") + " (" + p.invalid.length + ")</b><ul style='margin:3px 0 0 16px;padding:0;'>" + items + "</ul>";
						lintEl.style.display = "block";
					} else {
						lintEl.style.display = "none";
						lintEl.innerHTML = "";
					}
				}

				p.domains.forEach(function(d) {
					const dk = d.toLowerCase();
					if (seenDom[dk]) crossDups.push(d);
					else if (en) seenDom[dk] = k;
				});
				p.ip_cidrs.forEach(function(c) {
					const ik = (canonIpTokenJs(c) || { key: c.toLowerCase() }).key;
					if (seenIp[ik]) crossDups.push(c);
					else if (en) seenIp[ik] = k;
				});
			});

			const sumDir = document.getElementById("pw_cl_sum_direct");
			const sumPrx = document.getElementById("pw_cl_sum_proxy");
			const sumBlk = document.getElementById("pw_cl_sum_block");
			const inhDir = (clState.direct && clState.direct.inherited_count) || 0;
			const inhPrx = (clState.proxy && clState.proxy.inherited_count) || 0;
			const inhBlk = (clState.block && clState.block.inherited_count) || 0;
			const cDir = parsed.direct.domains.length + parsed.direct.ip_cidrs.length;
			const cPrx = parsed.proxy.domains.length + parsed.proxy.ip_cidrs.length;
			const cBlk = parsed.block.domains.length + parsed.block.ip_cidrs.length;
			if (sumDir) sumDir.textContent = "" + _kwlT("Direct") + " " + (cDir + inhDir);
			if (sumPrx) sumPrx.textContent = "" + _kwlT("Proxy") + " " + (cPrx + inhPrx);
			if (sumBlk) sumBlk.textContent = "" + _kwlT("Block") + " " + (cBlk + inhBlk);

			const crossEl = document.getElementById("pw_cl_cross_alert");
			if (crossEl) {
				if (crossDups.length > 0) {
					const sample = crossDups.slice(0, 4).map(function(x) { return "<code>" + escHtml(x) + "</code>"; }).join(", ");
					crossEl.innerHTML = "⚠ <b>" + _kwlT("Duplicate entries across lists") + " (" + crossDups.length + "):</b> " + sample
						+ (crossDups.length > 4 ? " ..." : "")
						+ " — " + _kwlT("Priority order is Block > Direct > Proxy.") + " "
						+ "<button type='button' class='pw-bare-btn' style='font-weight:700;text-decoration:underline;cursor:pointer;' onclick='window.pwFormatAndDedupeCustomLists(true)'>" + _kwlT("Dedupe Now") + "</button>";
					crossEl.style.display = "block";
				} else {
					crossEl.style.display = "none";
					crossEl.innerHTML = "";
				}
			}
			return parsed;
		}

		function populateFromEditorState(ed, resetDirty) {
			clState = ed || {};
			BOX_KEYS.forEach(function(k) {
				const info = clState[k] || {};
				const ta = document.getElementById("pw_cl_ta_" + k);
				const chk = document.getElementById("pw_cl_en_" + k);
				if (ta) ta.value = info.text || "";
				if (chk) chk.checked = (info.enabled !== false);
			});
			renderInheritedFootnotes(clState);
			evaluateAndRenderLint();
			if (typeof clState.total_pin === "number") {
				syncFlatTabBadge(clState.total_pin);
			}
			if (resetDirty) syncHiddenFormPayload(false);
		}

		window.pwOnCustomListEdit = function() {
			evaluateAndRenderLint();
			syncHiddenFormPayload(true);
			const q = document.getElementById("pw_cl_search_inp");
			if (q && q.value) window.pwFilterCustomLists(q.value);
		};

		window.pwFormatAndDedupeCustomLists = function(markDirty) {
			const seenDom = Object.create(null);
			const seenIp = Object.create(null);
			let hasInvalid = false;
			BOX_KEYS.forEach(function(k) {
				const ta = document.getElementById("pw_cl_ta_" + k);
				const en = !!(document.getElementById("pw_cl_en_" + k) && document.getElementById("pw_cl_en_" + k).checked);
				if (!ta) return;
				const p = parseMixedBoxJs(ta.value);
				if (p.invalid.length > 0) {
					hasInvalid = true;
					return;
				}
				const outLines = [];
				p.domains.forEach(function(d) {
					const dk = d.toLowerCase();
					if (!seenDom[dk]) {
						if (en) seenDom[dk] = k;
						outLines.push(d);
					}
				});
				p.ip_cidrs.forEach(function(c) {
					const ik = (canonIpTokenJs(c) || { key: c.toLowerCase() }).key;
					if (!seenIp[ik]) {
						if (en) seenIp[ik] = k;
						outLines.push(c);
					}
				});
				ta.value = outLines.join("\n");
			});
			evaluateAndRenderLint();
			if (hasInvalid) {
				if (window.pwToast) window.pwToast("" + _kwlT("Please fix highlighted invalid lines first.") + "", "warn");
				return false;
			}
			if (markDirty) syncHiddenFormPayload(true);
			return true;
		};

		window.pwInsertCustomListToken = function(boxKey, token, isSuffix) {
			const ta = document.getElementById("pw_cl_ta_" + boxKey);
			if (!ta) return;
			const start = ta.selectionStart || 0;
			const val = ta.value || "";
			const lineStart = val.lastIndexOf("\n", Math.max(0, start - 1)) + 1;
			let lineEnd = val.indexOf("\n", start);
			if (lineEnd === -1) lineEnd = val.length;
			const curLine = val.slice(lineStart, lineEnd).trim();
			let replacement;
			if (!curLine) {
				replacement = isSuffix ? ("192.168.1.0" + token) : (token + "example.com");
			} else if (isSuffix) {
				replacement = curLine.replace(/\/\d+$/, "") + token;
			} else {
				replacement = curLine.replace(/^(full:|domain:|keyword:|regexp:)/i, "");
				replacement = token + replacement;
			}
			ta.value = val.slice(0, lineStart) + replacement + val.slice(lineEnd);
			ta.focus();
			const pos = lineStart + replacement.length;
			try { ta.setSelectionRange(pos, pos); } catch (e) {}
			window.pwOnCustomListEdit();
		};

		window.pwClearCustomListBox = function(boxKey) {
			const ta = document.getElementById("pw_cl_ta_" + boxKey);
			if (!ta || !ta.value.trim()) return;
			ta.value = "";
			window.pwOnCustomListEdit();
		};

		window.pwFilterCustomLists = function(query) {
			const q = String(query || "").trim().toLowerCase();
			const statEl = document.getElementById("pw_cl_search_stat");
			clSearchHits = [];
			clSearchCursor = 0;
			["direct", "proxy", "block"].forEach(function(k) {
				const card = document.getElementById("pw_cl_card_" + k);
				const ta = document.getElementById("pw_cl_ta_" + k);
				if (!card || !ta) return;
				if (!q) {
					card.classList.remove("is-hit-ring");
					return;
				}
				const val = ta.value || "";
				const low = val.toLowerCase();
				let idx = low.indexOf(q);
				let hitOnCard = false;
				while (idx !== -1) {
					hitOnCard = true;
					clSearchHits.push({ key: k, start: idx, end: idx + q.length });
					idx = low.indexOf(q, idx + q.length);
				}
				card.classList.toggle("is-hit-ring", hitOnCard);
			});
			if (!statEl) return;
			if (!q) {
				statEl.textContent = "";
			} else if (!clSearchHits.length) {
				statEl.textContent = "" + _kwlT("No matches") + "";
			} else {
				statEl.textContent = clSearchHits.length + " " + _kwlT("matches (press Enter to jump)") + "";
			}
		};

		window.pwJumpNextCustomListMatch = function() {
			if (!clSearchHits.length) return;
			const hit = clSearchHits[clSearchCursor % clSearchHits.length];
			clSearchCursor = (clSearchCursor + 1) % clSearchHits.length;
			const ta = document.getElementById("pw_cl_ta_" + hit.key);
			if (ta) {
				ta.focus();
				try { ta.setSelectionRange(hit.start, hit.end); } catch (e) {}
			}
		};

		window.pwFocusCustomListsPanel = function() {
			if (window.pwOpenPinListsTab) {
				window.pwOpenPinListsTab();
			}
			const wrap = document.getElementById("pw_pin_lists_panel");
			if (wrap) wrap.scrollIntoView({ behavior: "smooth", block: "start" });
		};

		window.pwReloadCustomListsFromServer = function() {
			fetch(CL_DATA_URL)
				.then(function(r) { return r.json(); })
				.then(function(res) {
					if (res && res.ok && res.editor) {
						populateFromEditorState(res.editor, true);
					}
				})
				.catch(function() {});
		};

		window.pwSaveCustomLists = function(applyNow, btn) {
			const parsed = evaluateAndRenderLint();
			for (let i = 0; i < BOX_KEYS.length; i++) {
				const k = BOX_KEYS[i];
				if (parsed[k].invalid.length > 0) {
					const ta = document.getElementById("pw_cl_ta_" + k);
					if (ta) ta.focus();
					if (window.pwToast) window.pwToast("" + _kwlT("Please fix highlighted invalid lines before saving.") + "", "warn");
					return;
				}
			}
			const payload = collectCurrentPayload(applyNow);
			if (btn) btn.disabled = true;
			const fd = new FormData();
			fd.append("data", JSON.stringify(payload));
			fetch(CL_SAVE_URL, { method: "POST", body: fd })
				.then(function(r) { return r.json(); })
				.then(function(res) {
					if (btn) btn.disabled = false;
					if (!res || !res.ok) {
						if (window.pwToast) window.pwToast((res && res.message) || "" + _kwlT("Save failed") + "", "warn");
						else alert((res && res.message) || "" + _kwlT("Save failed") + "");
						return;
					}
					if (typeof res.uci_changes_count === "number" && window.L && L.ui && L.ui.changes && typeof L.ui.changes.setIndicator === "function") {
						try { L.ui.changes.setIndicator(res.uci_changes_count); } catch (e) {}
					}
					if (res.editor) {
						populateFromEditorState(res.editor, true);
					} else {
						syncHiddenFormPayload(false);
					}

					if (res.summaries) {
						Object.keys(PIN_RIDS).forEach(function(k) {
							const rid = PIN_RIDS[k];
							const tr = document.getElementById("cbi-" + CONFIG_NAME + "-" + rid);
							if (tr && res.summaries[rid]) {
								const sumEl = tr.querySelector(".pw-shunt-rule-sum");
								if (sumEl) sumEl.textContent = res.summaries[rid];
								const enChk = document.getElementById("cbid." + CONFIG_NAME + "." + rid + ".enabled");
								if (enChk && res.editor && res.editor[k]) enChk.checked = !!res.editor[k].enabled;
							}
						});
					}

					const rowTopologyChanged = ((res.created_rids && res.created_rids.length > 0) || (res.deleted_rids && res.deleted_rids.length > 0));

					let msg = applyNow
						? (IS_SERVICE_ENABLED ? ("✓ " + _kwlT("Custom lists saved & applied") + "") : ("✓ " + _kwlT("Custom lists saved") + ""))
						: ("✓ " + _kwlT("Draft saved") + "");
					if (res.reloaded && (res.reload_mode === "fast_core" || res.reload_mode === "hot_switch")) {
						msg += " · ⚡ " + _kwlT("Fast Hot-Reloaded") + "";
					}
					if (res.cross_deduped && res.cross_deduped.length > 0) {
						msg += " (" + res.cross_deduped.length + " " + _kwlT("cross-list duplicates cleaned") + ")";
					}
					if (res.large_list_advisory) {
						msg += " · ⚠ " + _kwlT("Over 1,000 pinned items saved; consider .srs rule-sets for bulk lists to keep UCI fast.") + "";
					}
					if (window.pwToast) window.pwToast(msg, res.large_list_advisory ? "warn" : "ok");

					const tryInp = document.getElementById("pw_spl_try_inp");
					if (tryInp && tryInp.value && typeof window.pwRunShuntTry === "function") {
						window.pwRunShuntTry();
					}

					if (rowTopologyChanged && IS_SHUNT_SELECTED) {
						setTimeout(function() {
							if (window.pwReloadKeepingTab) window.pwReloadKeepingTab("pin_lists");
							else window.location.reload();
						}, 320);
					}
				})
				.catch(function() {
					if (btn) btn.disabled = false;
					if (window.pwToast) window.pwToast("" + _kwlT("Network Error") + "", "warn");
				});
		};

		document.addEventListener("DOMContentLoaded", function() {
			populateFromEditorState(INIT_EDITOR, true);

			const panel = document.getElementById("pw_pin_lists_panel");
			if (panel) {
				panel.addEventListener("keydown", function(ev) {
					if ((ev.ctrlKey || ev.metaKey) && (ev.key === "s" || ev.key === "S")) {
						if (ev.target && ev.target.tagName === "TEXTAREA") {
							ev.preventDefault();
							window.pwSaveCustomLists(true, document.getElementById("pw_cl_apply_btn"));
						}
					}
				});
			}
		});
	})();
