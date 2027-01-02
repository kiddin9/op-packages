/* KWall Static View Bundle: log_log_0 (browser-cached, named context) */
var __KWL_C_log_log_0 = (window.kwlPopCtx ? window.kwlPopCtx('log_log_0') : ((window.__KWL_Q && window.__KWL_Q.log_log_0 && window.__KWL_Q.log_log_0.shift()) || { V: {}, R: {} }));
var _kwlT = window._kwlT || function(k) { return (window._KWL_I18N && window._KWL_I18N[k] != null) ? window._KWL_I18N[k] : k; };
try { if (window.localStorage && localStorage.getItem("kwl_privacy_mask") === "1") document.documentElement.setAttribute("data-kwl-privacy", "1"); } catch (e) {}
	function pwDefaultInitialTab() {
		return (__KWL_C_log_log_0.V.has_singbox === "0") ? "main" : "conns";
	}
	var pwLastLogStreamSource = "main";
	var pwCurLogType = pwDefaultInitialTab();
	setTimeout(function() { XHR.get('' + __KWL_C_log_log_0.V.url_trace_session_action + '', { act: "status" }, function(x, r) { if (r && r.ok && window.pwSyncTraceSessionBanner) window.pwSyncTraceSessionBanner(r.trace_session); }); }, 150);
	var pwFirstLoadDone = false;
	var pwRawContent = "";
	var pwLastRendered = null;
	var pwToggling = false;
	var pwShuntRulesList = [];
	var pwPinToastTimer = null;

	function pwGetQueryTab() {
		try {
			var sp = new URLSearchParams(window.location.search);
			var t = sp.get("type") || sp.get("tab");
			if (t === "conn") return "conns";
			if (t === "logs") return pwLastLogStreamSource || "main";
			if (t === "main" || t === "node" || t === "dns" || t === "failover" || t === "conns" || t === "diag" || t === "runtime_cfg" || t === "logbook") return t;
			if (sp.get("mode") || sp.get("autorun") || sp.get("target") || sp.get("extract")) return "diag";
		} catch (e) {}
		try {
			var saved = window.sessionStorage && sessionStorage.getItem("kwl_log_last_type");
			if (saved === "main" || saved === "node" || saved === "dns" || saved === "failover" || saved === "conns" || saved === "diag" || saved === "runtime_cfg" || saved === "logbook") {
				return saved;
			}
		} catch (e) {}
		return pwDefaultInitialTab();
	}

	var pwConnPaused = false;
	var pwConnCache = [];
	var pwConnCanClose = false;
	var pwFilteredRows = [];

	function pwEsc(s) {
		return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) {
			return {"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c];
		});
	}

	function pwFmtBytes(b) {
		b = Number(b) || 0;
		var u = ["B", "KB", "MB", "GB", "TB"], i = 0;
		while (b >= 1024 && i < u.length - 1) { b /= 1024; i++; }
		return (i === 0 ? b : b.toFixed(b >= 100 ? 0 : 1)) + " " + u[i];
	}

	var MULTI_PART_TLDS = {
		"com.cn":1, "net.cn":1, "org.cn":1, "gov.cn":1, "edu.cn":1, "ac.cn":1,
		"com.hk":1, "org.hk":1, "net.hk":1, "edu.hk":1, "gov.hk":1,
		"com.tw":1, "org.tw":1, "net.tw":1, "edu.tw":1, "gov.tw":1,
		"co.jp":1, "ne.jp":1, "or.jp":1, "ac.jp":1, "go.jp":1,
		"co.kr":1, "or.kr":1, "ne.kr":1, "go.kr":1,
		"co.uk":1, "org.uk":1, "me.uk":1, "ac.uk":1, "gov.uk":1,
		"com.sg":1, "edu.sg":1, "gov.sg":1, "com.au":1, "net.au":1, "org.au":1,
		"com.my":1, "co.th":1, "com.vn":1, "com.ph":1, "co.id":1, "com.br":1, "com.tr":1,
		"com.hk":1, "org.hk":1, "edu.hk":1, "gov.hk":1, "net.hk":1,
		"com.cn":1, "org.cn":1, "gov.cn":1, "edu.cn":1, "net.cn":1, "ac.cn":1
	};
	var SHARED_PAAS_SUFFIXES = {
		"github.io":1, "githubusercontent.com":1, "pages.dev":1, "workers.dev":1, "r2.dev":1,
		"vercel.app":1, "netlify.app":1, "cloudfront.net":1, "herokuapp.com":1, "appspot.com":1,
		"azurewebsites.net":1, "web.app":1, "firebaseapp.com":1, "fly.dev":1, "onrender.com":1,
		"railway.app":1, "supabase.co":1, "myqcloud.com":1, "aliyuncs.com":1, "duckdns.org":1,
		"synology.me":1, "ddns.net":1, "eu.org":1
	};

	function pwIsIpLiteral(s) {
		return /^(\d{1,3}\.){3}\d{1,3}$/.test(s) || s.indexOf(":") !== -1;
	}

	function pwIsProtectedPublicSuffix(dom) {
		var d = String(dom || "").toLowerCase().replace(/^\.+|\.+$/g, "");
		if (!d || d.indexOf(".") === -1) return true;
		return !!(MULTI_PART_TLDS[d] || SHARED_PAAS_SUFFIXES[d]);
	}

	function pwExtractRootDomain(host) {
		var h = String(host || "").toLowerCase().replace(/^\.+|\.+$/g, "");
		if (!h || pwIsIpLiteral(h)) return h;
		var parts = h.split(".");
		if (parts.length <= 2) return h;
		var last2 = parts[parts.length - 2] + "." + parts[parts.length - 1];
		if ((MULTI_PART_TLDS[last2] || SHARED_PAAS_SUFFIXES[last2]) && parts.length >= 3) {
			return parts.slice(parts.length - 3).join(".");
		}
		return last2;
	}

	function pwBuildSafeDomainLadder(host) {
		var h = String(host || "").toLowerCase().replace(/^\.+|\.+$/g, "");
		if (!h) return [];
		if (pwIsIpLiteral(h) || h.indexOf(".") === -1) {
			return [{ val: h, mode: "suffix", kind: "literal" }];
		}
		if (pwIsProtectedPublicSuffix(h)) {
			return [{ val: h, mode: "full", kind: "exact" }];
		}
		var rootDom = pwExtractRootDomain(h);
		var parts = h.split(".");
		var rootPartsCount = rootDom ? rootDom.split(".").length : 2;
		var out = [];
		var seen = {};
		if (rootDom && !pwIsProtectedPublicSuffix(rootDom)) {
			seen["suffix:" + rootDom] = true;
			out.push({ val: rootDom, mode: "suffix", kind: "root" });
		}
		for (var len = rootPartsCount + 1; len < parts.length; len++) {
			var sub = parts.slice(parts.length - len).join(".");
			if (!pwIsProtectedPublicSuffix(sub) && !seen["suffix:" + sub]) {
				seen["suffix:" + sub] = true;
				out.push({ val: sub, mode: "suffix", kind: "sub" });
			}
		}
		if (parts.length > rootPartsCount && !seen["suffix:" + h]) {
			out.push({ val: h, mode: "suffix", kind: "host_suffix" });
		}
		out.push({ val: h, mode: "full", kind: "exact" });
		return out;
	}

	var pwConnSeenMap = {};
	var pwConnClosedSteps = {};
	var pwConnClosedProxyBytes = 0;
	var PW_SEG_COLORS = ["var(--pw-probed-accent,#3b82f6)", "#6366f1", "#0ea5e9", "#8b5cf6", "#64748b"];

	var PW_HOT_HOST_LRU_MAX = 200;
	var PW_HOT_DEV_LRU_MAX = 64;
	var pwHotSortMode = "bytes";
	try {
		var savedHotSort = window.localStorage && localStorage.getItem("kwl_conn_hot_sort");
		if (savedHotSort === "conns" || savedHotSort === "bytes") pwHotSortMode = savedHotSort;
	} catch (e) {}
	var PW_HOT_RULE_LRU_MAX = 32;
	var pwHotLiveConns = {};
	var pwHotClosedDevices = {};
	var pwHotClosedDomains = {};
	var pwHotClosedRules = {};
	var pwHotClosedDirectBytes = 0;
	var pwFacetDeviceIp = "";
	var pwFacetDeviceLabel = "";
	var pwFacetHost = "";
	var pwFacetHostExclude = false;
	var pwFacetRule = "";

	function pwPruneLruMap(mapObj, maxKeys) {
		var keys = Object.keys(mapObj);
		if (keys.length <= maxKeys) return;
		keys.sort(function(a, b) { return (mapObj[a].ts || 0) - (mapObj[b].ts || 0); });
		var dropCnt = keys.length - maxKeys;
		for (var i = 0; i < dropCnt; i++) {
			delete mapObj[keys[i]];
		}
	}

	window.pwSetHotSortMode = function(mode) {
		pwHotSortMode = (mode === "conns") ? "conns" : "bytes";
		try { if (window.localStorage) localStorage.setItem("kwl_conn_hot_sort", pwHotSortMode); } catch (e) {}
		var bBtn = document.getElementById("pw_hot_mode_bytes");
		var cBtn = document.getElementById("pw_hot_mode_conns");
		if (bBtn) bBtn.classList.toggle("is-on", pwHotSortMode === "bytes");
		if (cBtn) cBtn.classList.toggle("is-on", pwHotSortMode === "conns");
		pwUpdateHotspotPanel(pwConnCache, pwConnBackend);
	};

	window.pwResetHotspotStats = function() {
		pwHotLiveConns = {};
		pwHotClosedDevices = {};
		pwHotClosedDomains = {};
		pwHotClosedRules = {};
		pwHotClosedDirectBytes = 0;
		pwConnSeenMap = {};
		pwConnClosedSteps = {};
		pwConnClosedProxyBytes = 0;
		pwUpdateSessionRouteBreakdown(pwConnCache, pwConnBackend);
	};

	window.pwToggleDeviceFacet = function(srcIp, srcLabel) {
		if (!srcIp || srcIp === "-") return;
		if (pwFacetDeviceIp === srcIp) {
			pwFacetDeviceIp = "";
			pwFacetDeviceLabel = "";
		} else {
			pwFacetDeviceIp = srcIp;
			pwFacetDeviceLabel = srcLabel || srcIp;
		}
		pwSyncFacetBar();
		pwUpdateHotspotPanel(pwConnCache, pwConnBackend);
		pwRenderConnections();
	};

	window.pwToggleHostFacet = function(host, excludeMode) {
		if (!host) return;
		var clean = String(host).toLowerCase();
		if (pwFacetHost === clean && !!pwFacetHostExclude === !!excludeMode) {
			pwFacetHost = "";
			pwFacetHostExclude = false;
		} else {
			pwFacetHost = clean;
			pwFacetHostExclude = !!excludeMode;
		}
		pwSyncFacetBar();
		pwUpdateHotspotPanel(pwConnCache, pwConnBackend);
		pwRenderConnections();
	};

	window.pwFlipHostFacetExclude = function() {
		if (!pwFacetHost) return;
		pwFacetHostExclude = !pwFacetHostExclude;
		pwSyncFacetBar();
		pwUpdateHotspotPanel(pwConnCache, pwConnBackend);
		pwRenderConnections();
	};

	window.pwToggleRuleFacet = function(ruleLabel) {
		var clean = String(ruleLabel || "").trim();
		if (!clean) return;
		pwFacetRule = (pwFacetRule === clean) ? "" : clean;
		pwSyncFacetBar();
		pwUpdateHotspotPanel(pwConnCache, pwConnBackend);
		pwRenderConnections();
	};

	window.pwClearAllConnFacets = function() {
		pwFacetDeviceIp = "";
		pwFacetDeviceLabel = "";
		pwFacetHost = "";
		pwFacetHostExclude = false;
		pwFacetRule = "";
		var inp = document.getElementById("pw_conn_filter_inp");
		if (inp) inp.value = "";
		pwSyncFacetBar();
		pwUpdateHotspotPanel(pwConnCache, pwConnBackend);
		pwRenderConnections();
	};

	function pwSyncFacetBar() {
		var bar = document.getElementById("pw_conn_facet_bar");
		if (!bar) return;
		if (!pwFacetDeviceIp && !pwFacetHost && !pwFacetRule) {
			bar.style.display = "none";
			bar.innerHTML = "";
			return;
		}
		var chips = ['<span style="font-weight:700;">🔍 ' + _kwlT("Active Filter") + ':</span>'];
		if (pwFacetDeviceIp) {
			chips.push('<button type="button" class="pw-bare-btn pw-pill pw-pill-blue" style="cursor:pointer;font-size:11.5px;" data-ip="' + pwEsc(pwFacetDeviceIp) + '" onclick="pwToggleDeviceFacet(this.getAttribute(\'data-ip\'), \'\')">📱 ' + pwEsc(pwFacetDeviceLabel || pwFacetDeviceIp) + ' ×</button>');
		}
		if (pwFacetHost) {
			var hCls = pwFacetHostExclude ? "pw-pill-red" : "pw-pill-blue";
			var hPfx = pwFacetHostExclude ? "🚫 " + _kwlT("Hide Host") + ": " : "🌐 " + _kwlT("Only Host") + ": ";
			chips.push('<button type="button" class="pw-bare-btn pw-pill ' + hCls + '" style="cursor:pointer;font-size:11.5px;" data-h="' + pwEsc(pwFacetHost) + '" onclick="pwToggleHostFacet(this.getAttribute(\'data-h\'), ' + (pwFacetHostExclude ? 'true' : 'false') + ')">' + hPfx + '<b>' + pwEsc(pwFacetHost) + '</b> ×</button>');
			chips.push('<button type="button" class="pw-bare-btn pw-pill pw-pill-slate" style="cursor:pointer;font-size:11px;" onclick="pwFlipHostFacetExclude()">⇄ ' + (pwFacetHostExclude ? '' + _kwlT("Switch to Only This Host") + '' : '' + _kwlT("Switch to Hide This Host") + '') + '</button>');
		}
		if (pwFacetRule) {
			chips.push('<button type="button" class="pw-bare-btn pw-pill pw-pill-purple" style="cursor:pointer;font-size:11.5px;" data-rl="' + pwEsc(pwFacetRule) + '" onclick="pwToggleRuleFacet(this.getAttribute(\'data-rl\'))">🔀 ' + _kwlT("Shunt Channel") + ': <b>' + pwEsc(pwFacetRule) + '</b> ×</button>');
		}
		chips.push('<a href="javascript:void(0)" style="font-size:11.5px;margin-left:auto;opacity:0.8;" onclick="pwClearAllConnFacets()">' + _kwlT("Clear Filters") + '</a>');
		bar.innerHTML = chips.join(" ");
		bar.style.display = "flex";
	}

	function pwUpdateHotspotPanel(conns, backend) {
		var wrap = document.getElementById("pw_conn_hot_wrap");
		if (!wrap) return;
		if (backend !== "clash_api") {
			wrap.style.display = "none";
			return;
		}
		wrap.style.display = "block";
		var bBtn = document.getElementById("pw_hot_mode_bytes");
		var cBtn = document.getElementById("pw_hot_mode_conns");
		if (bBtn) bBtn.classList.toggle("is-on", pwHotSortMode === "bytes");
		if (cBtn) cBtn.classList.toggle("is-on", pwHotSortMode === "conns");

		var nowTs = Date.now();
		var activeIds = {};
		var liveDirectBytes = 0;
		var liveProxyBytes = 0;

		for (var i = 0; i < conns.length; i++) {
			var c = conns[i];
			if (!c || !c.id) continue;
			activeIds[c.id] = true;
			var b = (Number(c.upload) || 0) + (Number(c.download) || 0);
			var verd = c.verdict || "proxy";
			if (verd === "direct") liveDirectBytes += b;
			else if (verd !== "block") liveProxyBytes += b;
			var sip = c.src_ip || "";
			var sname = c.src_name || "";
			var host = pwExtractCleanHost(c.host || c.dst || c.dip || "").toLowerCase();
			var ruleLbl = String(c.step_label || c.rule || "Final").trim() || "Final";
			pwHotLiveConns[c.id] = {
				sip: sip,
				sname: sname,
				host: host,
				ruleLbl: ruleLbl,
				verdict: verd,
				bytes: b,
				bps: (Number(c._dnBps) || 0) + (Number(c._upBps) || 0)
			};
		}

		for (var cid in pwHotLiveConns) {
			if (!Object.prototype.hasOwnProperty.call(pwHotLiveConns, cid)) continue;
			if (!activeIds[cid]) {
				var old = pwHotLiveConns[cid];
				if (old.verdict === "direct" && old.bytes > 0) {
					pwHotClosedDirectBytes += old.bytes;
				}
				if (old.sip) {
					var cd = pwHotClosedDevices[old.sip] || { sip: old.sip, sname: old.sname, bytes: 0, closedConns: 0, ts: nowTs };
					if (old.sname) cd.sname = old.sname;
					cd.bytes += old.bytes;
					cd.closedConns += 1;
					cd.ts = nowTs;
					pwHotClosedDevices[old.sip] = cd;
				}
				if (old.host) {
					var ch = pwHotClosedDomains[old.host] || { host: old.host, verdict: old.verdict, bytes: 0, closedConns: 0, ts: nowTs };
					ch.verdict = old.verdict;
					ch.bytes += old.bytes;
					ch.closedConns += 1;
					ch.ts = nowTs;
					pwHotClosedDomains[old.host] = ch;
				}
				if (old.ruleLbl) {
					var cr = pwHotClosedRules[old.ruleLbl] || { rule: old.ruleLbl, verdict: old.verdict, bytes: 0, closedConns: 0, ts: nowTs };
					cr.verdict = old.verdict;
					cr.bytes += old.bytes;
					cr.closedConns += 1;
					cr.ts = nowTs;
					pwHotClosedRules[old.ruleLbl] = cr;
				}
				delete pwHotLiveConns[cid];
			}
		}
		pwPruneLruMap(pwHotClosedDevices, PW_HOT_DEV_LRU_MAX);
		pwPruneLruMap(pwHotClosedDomains, PW_HOT_HOST_LRU_MAX);
		pwPruneLruMap(pwHotClosedRules, PW_HOT_RULE_LRU_MAX);

		var devMap = {};
		Object.keys(pwHotClosedDevices).forEach(function(sip) {
			var d = pwHotClosedDevices[sip];
			devMap[sip] = { sip: sip, sname: d.sname || "", bytes: d.bytes, activeConns: 0, totalConns: d.closedConns, bps: 0 };
		});
		var domMap = {};
		Object.keys(pwHotClosedDomains).forEach(function(h) {
			var m = pwHotClosedDomains[h];
			domMap[h] = { host: h, verdict: m.verdict, bytes: m.bytes, activeConns: 0, totalConns: m.closedConns, bps: 0 };
		});
		var ruleMap = {};
		Object.keys(pwHotClosedRules).forEach(function(rk) {
			var rm = pwHotClosedRules[rk];
			ruleMap[rk] = { rule: rk, verdict: rm.verdict, bytes: rm.bytes, activeConns: 0, totalConns: rm.closedConns, bps: 0 };
		});

		Object.keys(pwHotLiveConns).forEach(function(cid) {
			var lv = pwHotLiveConns[cid];
			if (lv.sip) {
				var dm = devMap[lv.sip] || (devMap[lv.sip] = { sip: lv.sip, sname: lv.sname || "", bytes: 0, activeConns: 0, totalConns: 0, bps: 0 });
				if (lv.sname) dm.sname = lv.sname;
				dm.bytes += lv.bytes;
				dm.activeConns += 1;
				dm.totalConns += 1;
				dm.bps += lv.bps;
			}
			if (lv.host) {
				var hm = domMap[lv.host] || (domMap[lv.host] = { host: lv.host, verdict: lv.verdict, bytes: 0, activeConns: 0, totalConns: 0, bps: 0 });
				hm.verdict = lv.verdict;
				hm.bytes += lv.bytes;
				hm.activeConns += 1;
				hm.totalConns += 1;
				hm.bps += lv.bps;
			}
			if (lv.ruleLbl) {
				var rlm = ruleMap[lv.ruleLbl] || (ruleMap[lv.ruleLbl] = { rule: lv.ruleLbl, verdict: lv.verdict, bytes: 0, activeConns: 0, totalConns: 0, bps: 0 });
				rlm.verdict = lv.verdict;
				rlm.bytes += lv.bytes;
				rlm.activeConns += 1;
				rlm.totalConns += 1;
				rlm.bps += lv.bps;
			}
		});

		function cmpRank(a, b) {
			if (pwHotSortMode === "conns") {
				if (b.activeConns !== a.activeConns) return b.activeConns - a.activeConns;
				if (b.totalConns !== a.totalConns) return b.totalConns - a.totalConns;
				return b.bytes - a.bytes;
			}
			if (b.bytes !== a.bytes) return b.bytes - a.bytes;
			return b.activeConns - a.activeConns;
		}

		var devList = Object.keys(devMap).map(function(k) { return devMap[k]; }).filter(function(x) { return x.bytes > 0 || x.activeConns > 0; }).sort(cmpRank).slice(0, 5);
		var domList = Object.keys(domMap).map(function(k) { return domMap[k]; }).filter(function(x) { return x.bytes > 0 || x.activeConns > 0; }).sort(cmpRank).slice(0, 6);
		var ruleList = Object.keys(ruleMap).map(function(k) { return ruleMap[k]; }).filter(function(x) { return x.bytes > 0 || x.activeConns > 0; }).sort(cmpRank).slice(0, 6);

		var devRow = document.getElementById("pw_hot_devices_row");
		if (devRow) {
			if (!devList.length) {
				devRow.innerHTML = '<span class="pw-hot-lbl">📱 ' + _kwlT("Active Devices") + ':</span><span style="opacity:0.65;padding-top:2px;">--</span>';
			} else {
				var dHtml = [];
				devList.forEach(function(d) {
					var lbl = d.sname ? (d.sname + " (" + d.sip + ")") : d.sip;
					var shortLbl = d.sname || d.sip;
					var metric = (pwHotSortMode === "conns")
						? (d.activeConns + " " + _kwlT("active") + "" + (d.bytes > 0 ? (" · " + pwFmtBytes(d.bytes)) : ""))
						: (pwFmtBytes(d.bytes) + (d.activeConns > 0 ? (" · " + d.activeConns) : ""));
					var isAct = (pwFacetDeviceIp === d.sip);
					dHtml.push('<button type="button" class="pw-bare-btn pw-hot-chip' + (isAct ? ' is-active' : '') + '" title="' + pwEsc(lbl + " — " + _kwlT("Click to filter by this device") + "") + '" data-sip="' + pwEsc(d.sip) + '" data-slbl="' + pwEsc(lbl) + '" onclick="pwToggleDeviceFacet(this.getAttribute(\'data-sip\'), this.getAttribute(\'data-slbl\'))">'
						+ '<span style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap;">' + pwEsc(shortLbl) + '</span>'
						+ '<span style="opacity:0.76;font-variant-numeric:tabular-nums;white-space:nowrap;">· ' + pwEsc(metric) + '</span></button>');
				});
				devRow.innerHTML = '<span class="pw-hot-lbl">📱 ' + _kwlT("Active Devices") + ':</span><span class="pw-hot-chip-list">' + dHtml.join("") + '</span>';
			}
		}

		var domRow = document.getElementById("pw_hot_domains_row");
		if (domRow) {
			if (!domList.length) {
				domRow.innerHTML = '<span class="pw-hot-lbl">🌐 ' + _kwlT("Hot Domains") + ':</span><span style="opacity:0.65;padding-top:2px;">--</span>';
			} else {
				var hHtml = [];
				domList.forEach(function(m) {
					var vColor = m.verdict === "direct" ? "#16a34a" : (m.verdict === "block" ? "#dc2626" : "#2563eb");
					var metric = (pwHotSortMode === "conns")
						? (m.activeConns + " " + _kwlT("active") + "" + (m.bytes > 0 ? (" · " + pwFmtBytes(m.bytes)) : ""))
						: (pwFmtBytes(m.bytes) + (m.activeConns > 0 ? (" · " + m.activeConns) : ""));
					var isFoc = (pwFacetHost === m.host && !pwFacetHostExclude);
					var isExc = (pwFacetHost === m.host && pwFacetHostExclude);
					var cls = isFoc ? " is-active" : (isExc ? " is-excluded" : "");
					hHtml.push('<button type="button" class="pw-bare-btn pw-hot-chip' + cls + '" title="' + pwEsc(m.host + " — " + _kwlT("Click to focus this domain (Shift+Click to hide)") + "") + '" data-h="' + pwEsc(m.host) + '" onclick="pwToggleHostFacet(this.getAttribute(\'data-h\'), event.shiftKey)">'
						+ '<i style="display:inline-block;width:6px;height:6px;border-radius:50%;background:' + vColor + ';flex-shrink:0;"></i>'
						+ '<span style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap;">' + pwEsc(m.host) + '</span>'
						+ '<span style="opacity:0.76;font-variant-numeric:tabular-nums;white-space:nowrap;">· ' + pwEsc(metric) + '</span></button>');
				});
				domRow.innerHTML = '<span class="pw-hot-lbl">🌐 ' + _kwlT("Hot Domains") + ':</span><span class="pw-hot-chip-list">' + hHtml.join("") + '</span>';
			}
		}

		var ruleRow = document.getElementById("pw_hot_rules_row");
		if (ruleRow) {
			if (!ruleList.length) {
				ruleRow.innerHTML = '<span class="pw-hot-lbl">🔀 ' + _kwlT("Shunt Channels") + ':</span><span style="opacity:0.65;padding-top:2px;">--</span>';
			} else {
				var rHtml = [];
				ruleList.forEach(function(rm) {
					var vColor = rm.verdict === "direct" ? "#16a34a" : (rm.verdict === "block" ? "#dc2626" : "#2563eb");
					var metric = (pwHotSortMode === "conns")
						? (rm.activeConns + " " + _kwlT("active") + "" + (rm.bytes > 0 ? (" · " + pwFmtBytes(rm.bytes)) : ""))
						: (pwFmtBytes(rm.bytes) + (rm.activeConns > 0 ? (" · " + rm.activeConns) : ""));
					var isAct = (pwFacetRule === rm.rule);
					rHtml.push('<button type="button" class="pw-bare-btn pw-hot-chip' + (isAct ? ' is-active' : '') + '" title="' + pwEsc(rm.rule + " — " + _kwlT("Click to filter connections by this shunt channel") + "") + '" data-rl="' + pwEsc(rm.rule) + '" onclick="pwToggleRuleFacet(this.getAttribute(\'data-rl\'))">'
						+ '<i style="display:inline-block;width:6px;height:6px;border-radius:50%;background:' + vColor + ';flex-shrink:0;"></i>'
						+ '<span style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap;">' + pwEsc(rm.rule) + '</span>'
						+ '<span style="opacity:0.76;font-variant-numeric:tabular-nums;white-space:nowrap;">· ' + pwEsc(metric) + '</span></button>');
				});
				ruleRow.innerHTML = '<span class="pw-hot-lbl">🔀 ' + _kwlT("Shunt Channels") + ':</span><span class="pw-hot-chip-list">' + rHtml.join("") + '</span>';
			}
		}
	}

	function pwUpdateSessionRouteBreakdown(conns, backend) {
		var bar = document.getElementById("pw_conn_route_bar");
		if (!bar) return;
		if (backend !== "clash_api") {
			bar.style.display = "none";
			return;
		}
		var nowIds = {};
		for (var i = 0; i < conns.length; i++) {
			var c = conns[i];
			if (!c.id || c.verdict === "direct" || c.verdict === "block") continue;
			nowIds[c.id] = true;
			var sl = c.step_label || c.rule || "Final";
			var out = c.outbound || "-";
			pwConnSeenMap[c.id] = {
				key: sl + "\u0001" + out,
				step: sl,
				exit: out,
				bytes: (Number(c.upload) || 0) + (Number(c.download) || 0)
			};
		}
		for (var oldId in pwConnSeenMap) {
			if (!Object.prototype.hasOwnProperty.call(pwConnSeenMap, oldId)) continue;
			if (!nowIds[oldId]) {
				var st = pwConnSeenMap[oldId];
				if (st.bytes > 0) {
					pwConnClosedProxyBytes += st.bytes;
					if (!pwConnClosedSteps[st.key]) {
						pwConnClosedSteps[st.key] = { step: st.step, exit: st.exit, bytes: 0 };
					}
					pwConnClosedSteps[st.key].bytes += st.bytes;
				}
				delete pwConnSeenMap[oldId];
			}
		}

		var proxyB = pwConnClosedProxyBytes;
		var merged = {};
		for (var ck in pwConnClosedSteps) {
			if (Object.prototype.hasOwnProperty.call(pwConnClosedSteps, ck)) {
				var cs = pwConnClosedSteps[ck];
				merged[ck] = { step: cs.step, exit: cs.exit, bytes: cs.bytes };
			}
		}
		for (var aid in pwConnSeenMap) {
			if (Object.prototype.hasOwnProperty.call(pwConnSeenMap, aid)) {
				var as = pwConnSeenMap[aid];
				proxyB += as.bytes;
				if (!merged[as.key]) merged[as.key] = { step: as.step, exit: as.exit, bytes: 0 };
				merged[as.key].bytes += as.bytes;
			}
		}

		bar.style.display = "block";
		var pbEl = document.getElementById("pw_route_proxy_bytes");
		if (pbEl) pbEl.textContent = pwFmtBytes(proxyB);

		var topArr = Object.keys(merged).map(function(k) { return merged[k]; }).filter(function(x) { return x.bytes > 0; });
		topArr.sort(function(a, b) { return b.bytes - a.bytes; });

		var segBar = document.getElementById("pw_route_seg_bar");
		if (segBar) {
			if (!topArr.length || proxyB <= 0) {
				segBar.innerHTML = "";
			} else {
				var shown = topArr.slice(0, 4);
				var shownSum = 0;
				var segs = shown.map(function(x, idx) {
					shownSum += x.bytes;
					var w = Math.max(1.5, (x.bytes / proxyB) * 100);
					return '<div style="width:' + w.toFixed(2) + '%;height:100%;background:' + PW_SEG_COLORS[idx % PW_SEG_COLORS.length] + ';transition:width 0.3s ease;" title="' + pwEsc(x.step + ' → ' + x.exit + ': ' + pwFmtBytes(x.bytes)) + '"></div>';
				});
				if (proxyB > shownSum) {
					var remW = Math.max(0.5, ((proxyB - shownSum) / proxyB) * 100);
					segs.push('<div style="width:' + remW.toFixed(2) + '%;height:100%;background:' + PW_SEG_COLORS[4] + ';transition:width 0.3s ease;"></div>');
				}
				segBar.innerHTML = segs.join("");
			}
		}

		var stepsEl = document.getElementById("pw_route_top_steps");
		if (stepsEl) {
			if (!topArr.length) {
				stepsEl.innerHTML = '<span style="opacity:0.68;">' + _kwlT("Traffic breakdown will populate automatically as connections flow through the core.") + '</span>';
			} else {
				stepsEl.innerHTML = topArr.slice(0, 4).map(function(x, idx) {
					var sharePct = proxyB > 0 ? Math.round((x.bytes / proxyB) * 100) : 0;
					var dot = '<i style="display:inline-block;width:7px;height:7px;border-radius:50%;background:' + PW_SEG_COLORS[idx % 4] + ';margin-right:5px;flex-shrink:0;"></i>';
					return '<button type="button" class="pw-bare-btn pw-pill pw-pill-blue" style="cursor:pointer;font-size:11.5px;max-width:100%;overflow:hidden;text-overflow:ellipsis;" title="' + _kwlT("Click to filter connections by this step") + '" data-st="' + pwEsc(x.step) + '" onclick="pwFilterByStep(this.getAttribute(\'data-st\'))">'
						+ dot + '<span style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap;">' + pwEsc(x.step) + ' → ' + pwEsc(x.exit) + ' · <b>' + pwFmtBytes(x.bytes) + '</b> (' + sharePct + '%)</span></button>';
				}).join(" ");
			}
		}
		pwUpdateHotspotPanel(conns, backend);
	}


	var pwTraceUntilTs = 0;
	var pwTraceTickTimer = null;

	function pwFormatTraceMmSs(sec) {
		sec = Math.max(0, Math.floor(Number(sec) || 0));
		var m = Math.floor(sec / 60);
		var s = sec % 60;
		return (m < 10 ? "0" + m : String(m)) + ":" + (s < 10 ? "0" + s : String(s));
	}

	window.pwSyncTraceSessionBanner = function(tsObj) {
		var b = document.getElementById("pw_trace_session_banner");
		var startBtn = document.getElementById("pw_start_trace_toolbar_btn");
		var tabBadge = document.getElementById("pw_logs_trace_badge");
		if (!tsObj || !tsObj.active) {
			pwTraceUntilTs = 0;
			if (pwTraceTickTimer) { clearInterval(pwTraceTickTimer); pwTraceTickTimer = null; }
			if (b) b.style.display = "none";
			if (startBtn) startBtn.style.display = "";
			if (tabBadge) tabBadge.style.display = "none";
			return;
		}
		var left = Number(tsObj.left_sec) || 0;
		pwTraceUntilTs = Math.floor(Date.now() / 1000) + left;
		if (b) b.style.display = "flex";
		if (startBtn) startBtn.style.display = "none";
		if (tabBadge) {
			tabBadge.textContent = "⏺ " + pwFormatTraceMmSs(left);
			tabBadge.style.display = "inline-flex";
		}
		var txt = document.getElementById("pw_trace_countdown_txt");
		if (txt) txt.textContent = pwFormatTraceMmSs(left);
		if (!pwTraceTickTimer) {
			pwTraceTickTimer = setInterval(function() {
				var rem = pwTraceUntilTs - Math.floor(Date.now() / 1000);
				if (document.hidden && rem > 1) return;
				if (rem <= 0) {
					clearInterval(pwTraceTickTimer);
					pwTraceTickTimer = null;
					if (b) b.style.display = "none";
					if (startBtn) startBtn.style.display = "";
					if (tabBadge) tabBadge.style.display = "none";
					setTimeout(function() { pwFetchLog(false); }, 1200);
					return;
				}
				var mmss = pwFormatTraceMmSs(rem);
				var tEl = document.getElementById("pw_trace_countdown_txt");
				if (tEl) tEl.textContent = mmss;
				var tbEl = document.getElementById("pw_logs_trace_badge");
				if (tbEl) tbEl.textContent = "⏺ " + mmss;
			}, 1000);
		}
	};

	window.pwStartTraceSessionNow = function(btn) {
		if (btn) btn.disabled = true;
		var fd = new FormData();
		fd.append("act", "start");
		fd.append("duration", "600");
		fetch('' + __KWL_C_log_log_0.V.url_trace_session_action + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (res && res.ok) {
					window.pwSyncTraceSessionBanner(res.trace_session);
					if (window.pwToast) window.pwToast("⏺ " + _kwlT("10-minute Debug capture started via Clash API (zero connection drop).") + "", "ok");
					if (pwCurLogType !== "node" && pwCurLogType !== "main") {
						pwSwitchLogTab("node");
					} else {
						setTimeout(function() { pwFetchLog(true); }, 1800);
					}
				}
			})
			.catch(function() {})
			.finally(function() { if (btn) btn.disabled = false; });
	};

	window.pwStopTraceSessionNow = function(btn) {
		if (btn) btn.disabled = true;
		var fd = new FormData();
		fd.append("act", "stop");
		fetch('' + __KWL_C_log_log_0.V.url_trace_session_action + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function() {
				window.pwSyncTraceSessionBanner({ active: false });
				if (window.pwToast) window.pwToast("✓ " + _kwlT("Debug capture stopped; restored default Warn level.") + "", "ok");
				setTimeout(function() { pwFetchLog(false); }, 1600);
			})
			.catch(function() {})
			.finally(function() { if (btn) btn.disabled = false; });
	};

	window.pwExportDiagAndEndTrace = function() {
		window.location.href = '' + __KWL_C_log_log_0.V.url_export_diagnostics + '';
		setTimeout(function() {
			window.pwSyncTraceSessionBanner({ active: false });
			if (window.pwToast) window.pwToast("📦 " + _kwlT("Exported redacted diagnostics; Debug capture ended automatically.") + "", "ok");
		}, 1800);
	};

	// Top 8A: Real Live Route & DNS Diagnosis inside Live Connections without leaving tab
	window.pwRunInlineConnRouteTest = function() {
		var box = document.getElementById("pw_conn_inline_dryrun");
		var inp = document.getElementById("pw_conn_filter_inp");
		if (!box) return;
		var q = (inp ? inp.value : "").trim().replace(/^-\S+\s*/, "").trim();
		if (!q) {
			if (inp) inp.focus();
			if (window.pwToast) window.pwToast("" + _kwlT("Please enter a domain name, URL, or IP address.") + "", "warn");
			return;
		}
		box.style.display = "block";
		box.innerHTML = '<span style="opacity:0.78;">🧭 ' + _kwlT("Verifying live DNS & routing path for") + ' <b>' + pwEsc(q) + '</b>...</span>';
		XHR.get('' + __KWL_C_log_log_0.V.url_diag_domain + '', { target: q, client_probed: "0" }, function(x, res) {
			if (!x || x.status !== 200 || !res || !res.ok) {
				box.innerHTML = '<div style="display:flex;justify-content:space-between;align-items:center;"><span class="pw-text-danger">⚠ ' + pwEsc((res && res.message) || "" + _kwlT("Error") + "") + '</span><a href="javascript:void(0)" onclick="document.getElementById(\'pw_conn_inline_dryrun\').style.display=\'none\'">✕</a></div>';
				return;
			}
			var vCls = res.verdict === "direct" ? "pw-pill-green" : (res.verdict === "block" ? "pw-pill-red" : "pw-pill-blue");
			var outDet = (res.pipeline && res.pipeline.outbound && res.pipeline.outbound.detail) || (res.verdict === "direct" ? "" + _kwlT("Direct Connection") + "" : (res.verdict === "block" ? "" + _kwlT("Blackhole (Block)") + "" : "" + _kwlT("Proxy") + ""));
			box.innerHTML = '<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px;">'
				+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;">'
				+ '<b>🧭 ' + pwEsc(res.target || q) + '</b>'
				+ '<span style="opacity:0.55;">➔</span>'
				+ '<span class="pw-pill pw-pill-slate" style="font-size:11.5px;">' + _kwlT("Matched Rule") + ': ' + pwEsc(res.matched_rule || "-") + '</span>'
				+ (res.dns_channel ? ('<span style="opacity:0.55;">➔</span><span class="pw-pill pw-pill-purple" style="font-size:11.5px;">DNS: ' + pwEsc(res.dns_channel) + '</span>') : '')
				+ '<span style="opacity:0.55;">➔</span>'
				+ '<span class="pw-pill ' + vCls + '" style="font-size:11.5px;"><b>' + pwEsc(outDet) + '</b></span>'
				+ '</div>'
				+ '<div style="display:inline-flex;align-items:center;gap:8px;">'
				+ '<a href="javascript:void(0)" style="font-size:12px;text-decoration:underline;" data-qt="' + pwEsc(res.target || q) + '" onclick="pwQuickDiag(this.getAttribute(\'data-qt\'))">' + _kwlT("Full Waterfall Diagnosis") + ' →</a>'
				+ '<a href="javascript:void(0)" style="font-size:13px;opacity:0.7;" onclick="document.getElementById(\'pw_conn_inline_dryrun\').style.display=\'none\'">✕</a>'
				+ '</div></div>';
		});
	};

	// Top 3: Privacy Leak Shield Multi-Vector Real Traffic Audit
	window.pwRunLeakShieldTest = function(btn) {
		var box = document.getElementById("pw_diag_result");
		if (!box) return;
		if (btn) btn.disabled = true;
		box.style.display = "block";
		box.innerHTML = '<div style="padding:12px;border-radius:8px;border:1px solid rgba(127,127,127,0.24);background:rgba(127,127,127,0.05);font-size:13px;">🛡 ' + _kwlT("Running 5-vector Privacy Leak Shield audit (comparing physical WAN ASN, proxy IPv4/IPv6 dual-stack exits & uncached random-subdomain recursive DNS)...") + '</div>';
		XHR.get('' + __KWL_C_log_log_0.V.url_leak_shield_test + '', null, function(x, res) {
			if (btn) btn.disabled = false;
			if (!x || x.status !== 200 || !res || !res.ok || !res.data) {
				box.innerHTML = '<div class="alert-message warning pw-inline-alert"><div class="pw-alert-body">⚠ ' + pwEsc((res && res.message) || "" + _kwlT("Privacy Leak Shield test failed.") + "") + '</div></div>';
				return;
			}
			var d = res.data;
			var ovCls = d.overall === "safe" ? "pw-pill-green" : (d.overall === "leak" ? "pw-pill-red" : "pw-pill-amber");
			var ovTxt = d.overall === "safe" ? "🛡 " + _kwlT("Zero Leak Detected (Protected)") + "" : (d.overall === "leak" ? "⛔ " + _kwlT("Exposure Risk Detected") + "" : "⚠ " + _kwlT("Partial / Check Recommended") + "");
			function vPill(v) {
				if (v === "safe") return '<span class="pw-pill pw-pill-green" style="font-size:11px;">✓ ' + _kwlT("Safe") + '</span>';
				if (v === "leak") return '<span class="pw-pill pw-pill-red" style="font-size:11px;">⛔ ' + _kwlT("Leak") + '</span>';
				return '<span class="pw-pill pw-pill-amber" style="font-size:11px;">• ' + _kwlT("Check") + '</span>';
			}
			var wanTxt = (d.real_wan && d.real_wan.ip) ? (d.real_wan.ip + " · " + (d.real_wan.country || d.real_wan.cc || "") + " " + (d.real_wan.isp || "")) : "" + _kwlT("Unavailable") + "";
			var prx4Txt = (d.proxy_v4 && d.proxy_v4.ip) ? (d.proxy_v4.ip + " · " + (d.proxy_v4.country || d.proxy_v4.cc || "") + " " + (d.proxy_v4.isp || "")) : "" + _kwlT("Unreachable") + "";
			var dnsTxt = d.dns_ip ? (d.dns_ip + (d.dns_geo ? (" · " + d.dns_geo) : "")) : (d.fakedns_on ? "" + _kwlT("Protected via Remote FakeDNS / Encrypted DoH") + "" : "" + _kwlT("No external DNS leak observed") + "");
			box.innerHTML = '<div style="padding:13px 15px;border-radius:9px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.24));background:var(--pw-sub-surface,rgba(127,127,127,0.05));">'
				+ '<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px;margin-bottom:10px;">'
				+ '<div style="font-size:14px;font-weight:700;">🛡 ' + _kwlT("Privacy Leak Shield Report") + '</div>'
				+ '<span class="pw-pill ' + ovCls + '" style="font-size:12px;font-weight:700;">' + ovTxt + '</span>'
				+ '</div>'
				+ '<div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(260px,1fr));gap:8px;font-size:12.5px;">'
				+ '<div style="padding:9px 11px;border-radius:7px;border:1px solid rgba(127,127,127,0.2);"><div style="opacity:0.72;font-size:11.5px;margin-bottom:3px;">' + _kwlT("Physical WAN Baseline (routing_mark=255)") + '</div><div class="pw-priv-blur" style="font-weight:600;">' + pwEsc(wanTxt) + '</div></div>'
				+ '<div style="padding:9px 11px;border-radius:7px;border:1px solid rgba(127,127,127,0.2);"><div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:3px;"><span style="opacity:0.72;font-size:11.5px;">' + _kwlT("Proxy IPv4 Exit") + '</span>' + vPill(d.v4_verdict) + '</div><div class="pw-priv-blur" style="font-weight:600;">' + pwEsc(prx4Txt) + '</div></div>'
				+ '<div style="padding:9px 11px;border-radius:7px;border:1px solid rgba(127,127,127,0.2);"><div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:3px;"><span style="opacity:0.72;font-size:11.5px;">' + _kwlT("Recursive DNS Exit (Uncached Nonce)") + '</span>' + vPill(d.dns_verdict) + '</div><div class="pw-priv-blur" style="font-weight:600;">' + pwEsc(dnsTxt) + '</div></div>'
				+ '<div style="padding:9px 11px;border-radius:7px;border:1px solid rgba(127,127,127,0.2);"><div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:3px;"><span style="opacity:0.72;font-size:11.5px;">' + _kwlT("Dual-Stack IPv6 & WebRTC Shield") + '</span>' + vPill(d.v6_verdict) + '</div><div style="font-weight:600;">' + pwEsc(d.v6_detail || "") + (d.webrtc_guard_on ? ' · <span class="pw-pill pw-pill-green" style="font-size:10.5px;">WebRTC Guard ON</span>' : '') + '</div></div>'
				+ '</div></div>';
		});
	};

	// Top 7: Zero-Disconnect Underlay Physical WAN Censorship Probe & Prescription Card
	window.pwQuickEnableBlockQuic = function(btn) {
		if (btn) btn.disabled = true;
		fetch('' + __KWL_C_log_log_0.V.url_quick_enable_block_quic + '', { method: "POST" })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (res && res.ok) {
					if (window.pwToast) window.pwToast("⚡ " + _kwlT("Enabled 'Disable Proxy QUIC (UDP 443)' and applied firewall rule!") + "", "ok");
					if (btn) { btn.textContent = "✓ " + _kwlT("Disable Proxy QUIC Enabled") + ""; }
				}
			})
			.catch(function() { if (btn) btn.disabled = false; });
	};


	// [[ r53 Top 2: RFC 3492 Punycode IDN Dual-Display Decoder + Target Region Filter + Hover Freeze ]]
	var pwConnRegionFilter = "all";
	var pwConnActionHover = false;

	function pwDecodePunycodeLabel(input) {
		var base = 36, tMin = 1, tMax = 26, skew = 38, damp = 700, initialBias = 72, initialN = 128;
		var output = [];
		var basic = input.lastIndexOf("-");
		if (basic > 0) {
			for (var j = 0; j < basic; j++) {
				var cc = input.charCodeAt(j);
				if (cc >= 0x80) return null;
				output.push(cc);
			}
		}
		var n = initialN, i = 0, bias = initialBias;
		var idx = basic > 0 ? basic + 1 : 0;
		function adapt(delta, numPoints, firstTime) {
			delta = firstTime ? Math.floor(delta / damp) : (delta >> 1);
			delta += Math.floor(delta / numPoints);
			var k = 0;
			while (delta > (((base - tMin) * tMax) >> 1)) {
				delta = Math.floor(delta / (base - tMin));
				k += base;
			}
			return Math.floor(k + (((base - tMin + 1) * delta) / (delta + skew)));
		}
		while (idx < input.length) {
			var oldi = i, w = 1;
			for (var k = base; ; k += base) {
				if (idx >= input.length) return null;
				var cp = input.charCodeAt(idx++);
				var digit = (cp - 48 < 10) ? cp - 22 : ((cp - 65 < 26) ? cp - 65 : ((cp - 97 < 26) ? cp - 97 : base));
				if (digit >= base) return null;
				i += digit * w;
				var t = (k <= bias) ? tMin : ((k >= bias + tMax) ? tMax : (k - bias));
				if (digit < t) break;
				w *= (base - t);
			}
			var outLen = output.length + 1;
			bias = adapt(i - oldi, outLen, oldi === 0);
			n += Math.floor(i / outLen);
			i %= outLen;
			output.splice(i++, 0, n);
		}
		try {
			return String.fromCodePoint.apply(null, output);
		} catch (e) {
			return null;
		}
	}

	function pwFormatIdnHostDisplay(dstStr) {
		var s = String(dstStr || "");
		if (s.toLowerCase().indexOf("xn--") === -1) return { decoded: null, raw: s };
		var changed = false;
		var parts = s.split(/([.:/\[\]])/);
		for (var i = 0; i < parts.length; i++) {
			var p = parts[i];
			if (p && p.toLowerCase().indexOf("xn--") === 0 && p.length > 4) {
				var dec = pwDecodePunycodeLabel(p.slice(4).toLowerCase());
				if (dec && dec !== p) {
					parts[i] = dec;
					changed = true;
				}
			}
		}
		return changed ? { decoded: parts.join(""), raw: s } : { decoded: null, raw: s };
	}

	window.pwSetConnRegionFilter = function(reg) {
		pwConnRegionFilter = reg || "all";
		pwRenderConnections();
	};

	function pwUpdateRegionFilterBar(allRows) {
		var bar = document.getElementById("pw_conn_region_pills");
		if (!bar) return;
		var counts = { all: 0, Global: 0, CN: 0, LAN: 0 };
		var extras = {};
		for (var i = 0; i < allRows.length; i++) {
			var rg = allRows[i].dst_region || "";
			counts.all++;
			if (rg === "CN") counts.CN++;
			else if (rg === "LAN") counts.LAN++;
			else if (rg === "Global" || rg === "FakeIP" || rg === "Anycast") counts.Global++;
			else if (rg) {
				counts.Global++;
				extras[rg] = (extras[rg] || 0) + 1;
			}
		}
		var pills = [
			{ k: "all", lbl: "" + _kwlT("All Regions") + "" },
			{ k: "Global", lbl: "🌍 " + _kwlT("Overseas") + "" + (counts.Global ? (" " + counts.Global) : "") },
			{ k: "CN", lbl: "🇨🇳 CN" + (counts.CN ? (" " + counts.CN) : "") }
		];
		if (counts.LAN > 0) pills.push({ k: "LAN", lbl: "🏠 LAN " + counts.LAN });
		Object.keys(extras).sort(function(a, b) { return extras[b] - extras[a]; }).slice(0, 4).forEach(function(cc) {
			pills.push({ k: cc, lbl: cc + " " + extras[cc] });
		});
		var h = "";
		pills.forEach(function(p) {
			var act = (pwConnRegionFilter === p.k);
			h += '<button type="button" class="pw-bare-btn pw-pill ' + (act ? 'pw-pill-purple' : 'pw-pill-slate') + '" style="font-size:11px;padding:1px 7px;" data-rf="' + pwEsc(p.k) + '" onclick="pwSetConnRegionFilter(this.getAttribute(\'data-rf\'))">' + pwEsc(p.lbl) + '</button>';
		});
		bar.innerHTML = h;
	}

	// [[ r53 Top 5: Google Area / CN-Marked ("送中") Availability Check ]]
	window.pwRunGoogleAreaCheck = function(btn) {
		var outBox = document.getElementById("pw_diag_result");
		if (!outBox || (btn && btn.disabled)) return;
		var orig = btn ? btn.textContent : "";
		if (btn) { btn.disabled = true; btn.textContent = "⏳ " + _kwlT("Checking Google Area...") + ""; }
		outBox.style.display = "block";
		outBox.innerHTML = '<div style="padding:12px;font-size:13px;">⏳ ' + _kwlT("Probing Google & YouTube region recognition through active outbound (<16KB)...") + '</div>';
		XHR.get('' + __KWL_C_log_log_0.V.url_google_area_check + '', null, function(x, res) {
			if (btn) { btn.disabled = false; btn.textContent = orig; }
			if (!res || (!res.ok && !res.reachable)) {
				outBox.innerHTML = '<div class="pw-diag-card" style="border-left:4px solid #dc2626;padding:12px 14px;">'
					+ '<div style="font-weight:700;font-size:13.5px;">✕ ' + _kwlT("Google API Availability Check") + '</div>'
					+ '<div style="margin-top:4px;font-size:12.5px;">' + pwEsc((res && res.message) || "" + _kwlT("Cannot reach Google through current outbound; check active proxy node first.") + "") + '</div>'
					+ '</div>';
				return;
			}
			var bCol = res.cn_marked ? "#dc2626" : (res.status === "restricted" ? "#d97706" : "#16a34a");
			var pillCls = res.cn_marked ? "pw-pill-red" : (res.status === "restricted" ? "pw-pill-amber" : "pw-pill-green");
			var warpBtn = "";
			if (res.warp_supported && (res.cn_marked || res.status === "restricted" || res.warp_active)) {
				warpBtn = '<div style="margin-top:4px;"><button type="button" class="btn cbi-button ' + (res.warp_active ? 'cbi-button-neutral' : 'cbi-button-apply') + '" style="margin:0 !important;padding:3px 11px;font-size:12px;" onclick="window.pwToggleGlobalWarpFromDiag(this, ' + (res.warp_active ? '0' : '1') + ')">'
					+ (res.warp_active ? '☁ ' + _kwlT("Disable Global WARP Clean Exit") + '' : '☁ ' + _kwlT("Wrap with Free Cloudflare WARP Clean Exit (1-Click Fix)") + '') + '</button></div>';
			}
			outBox.innerHTML = '<div class="pw-diag-card" style="border-left:4px solid ' + bCol + ';padding:12px 14px;display:flex;flex-direction:column;gap:6px;">'
				+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:8px;">'
				+ '<span style="font-weight:700;font-size:13.5px;">🌍 ' + _kwlT("Google API Availability Check") + '</span>'
				+ '<span class="pw-pill ' + pillCls + '" style="font-size:11.5px;">Region: ' + pwEsc(res.region || "Global") + '</span>'
				+ (res.warp_active ? '<span class="pw-pill pw-pill-green" style="font-size:11px;">☁ ' + _kwlT("WARP Exit Active") + '</span>' : '')
				+ (res.rtt_ms ? ('<span class="pw-pill pw-pill-slate" style="font-size:11.5px;">' + res.rtt_ms + ' ms</span>') : '')
				+ '</div>'
				+ '<div style="font-size:12.5px;line-height:1.5;">' + pwEsc(res.verdict || "") + '</div>'
				+ warpBtn
				+ '</div>';
		});
	};

	// [[ r53 Top 8A/8B: Wireshark Native SSHDump Guide + Controlled 3-Fuse PCAP Micro-Capture ]]
	var pwPcapPollTimer = null;
	window.pwOpenPacketCapturePanel = function() {
		var outBox = document.getElementById("pw_diag_result");
		if (!outBox) return;
		outBox.style.display = "block";
		pwRefreshPacketCaptureCard("", "");
	};

	window.pwRefreshPacketCaptureCard = function(ipVal, portVal) {
		var outBox = document.getElementById("pw_diag_result");
		if (!outBox) return;
		var curIp = (ipVal != null) ? ipVal : ((document.getElementById("pw_pcap_ip_inp") && document.getElementById("pw_pcap_ip_inp").value) || "");
		var curPort = (portVal != null) ? portVal : ((document.getElementById("pw_pcap_port_inp") && document.getElementById("pw_pcap_port_inp").value) || "");
		XHR.get('' + __KWL_C_log_log_0.V.url_pcap_capture_action + '', { act: "status", ip: curIp, port: curPort }, function(x, res) {
			if (!res || !res.ok || !res.cap) return;
			var cap = res.cap;
			var st = cap.state || {};
			if (pwPcapPollTimer) { clearTimeout(pwPcapPollTimer); pwPcapPollTimer = null; }
			if (st.running) {
				pwPcapPollTimer = setTimeout(function() { pwRefreshPacketCaptureCard(curIp, curPort); }, 1500);
			}
			var microHtml = "";
			if (cap.has_tcpdump) {
				var stBtns = "";
				if (st.running) {
					stBtns = '<span class="pw-pill pw-pill-amber">⏺ ' + _kwlT("Capturing...") + ' (' + (st.left_sec || 1) + 's)</span> '
						+ '<button type="button" class="btn cbi-button cbi-button-remove" style="margin:0 !important;padding:2px 10px;font-size:12px;" onclick="pwStopPcapMicroCapture()">' + _kwlT("Stop Now") + '</button>';
				} else {
					stBtns = '<button type="button" class="btn cbi-button cbi-button-apply" style="margin:0 !important;padding:2px 10px;font-size:12px;" onclick="pwStartPcapMicroCapture(this)">⏺ ' + _kwlT("12s Header Micro-Capture (<=2MB)") + '</button>';
					if (st.ready && st.bytes > 0) {
						var kb = Math.max(1, Math.round(st.bytes / 1024));
						stBtns += ' <button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:2px 10px;font-size:12px;" onclick="pwPreviewPcapPackets(this)">🔍 ' + _kwlT("Preview 50 Packets") + '</button>'
							+ ' <a class="btn cbi-button cbi-button-action" style="margin:0 !important;padding:2px 10px;font-size:12px;text-decoration:none;" href="' + __KWL_C_log_log_0.V.url_pcap_capture_action + '?act=download" onclick="setTimeout(function(){pwRefreshPacketCaptureCard();},1200);">⬇ ' + _kwlT("Download & Burn .pcap") + ' (' + kb + ' KB)</a>'
							+ ' <button type="button" class="btn cbi-button cbi-button-remove" style="margin:0 !important;padding:2px 10px;font-size:12px;" onclick="pwBurnPcapCapture()">🗑 ' + _kwlT("Burn Now") + '</button>';
					}
				}
				microHtml = '<div style="margin-top:8px;padding-top:8px;border-top:1px solid rgba(127,127,127,0.18);display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px;">'
					+ '<div style="font-size:12px;opacity:0.86;"><b>' + _kwlT("Router Local Micro-Capture") + ':</b> 160B L2-L4/SNI headers only · max 1,500 packets / 15s · /tmp free ' + (cap.tmp_free_mb || 0) + ' MB</div>'
					+ '<div style="display:inline-flex;flex-wrap:wrap;align-items:center;gap:6px;">' + stBtns + '</div>'
					+ '</div>'
					+ '<div id="pw_pcap_preview_box" style="display:none;"></div>';
			} else {
				microHtml = '<div style="margin-top:6px;font-size:11.5px;opacity:0.75;">💡 ' + _kwlT("Install tcpdump-mini if you want in-browser .pcap export, or connect Wireshark directly via SSH below (zero extra packages needed if tcpdump is on host).") + '</div>';
			}
			outBox.innerHTML = '<div class="pw-diag-card" style="padding:12px 14px;display:flex;flex-direction:column;gap:8px;">'
				+ '<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px;">'
				+ '<div style="font-weight:700;font-size:13.5px;">🦈 ' + _kwlT("Controlled LAN Packet Capture (Wireshark SSHDump / Micro-PCAP)") + '</div>'
				+ '<span class="pw-pill pw-pill-green" style="font-size:11px;">🛡 ' + _kwlT("SSH Auth Protected · Anti-Loop") + ' (not port ' + cap.ssh_port + ')</span>'
				+ '</div>'
				+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:8px;font-size:12px;">'
				+ '<label>' + _kwlT("Filter LAN Device IP") + ': <input id="pw_pcap_ip_inp" class="cbi-input-text" style="width:140px !important;margin:0 !important;" type="text" value="' + pwEsc(curIp) + '" placeholder="192.168.1.x" /></label>'
				+ '<label>' + _kwlT("Port") + ': <input id="pw_pcap_port_inp" class="cbi-input-text" style="width:82px !important;margin:0 !important;" type="text" value="' + pwEsc(curPort) + '" placeholder="53 / 443" /></label>'
				+ '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:2px 9px;font-size:12px;" onclick="pwRefreshPacketCaptureCard()">' + _kwlT("Apply Filter") + '</button>'
				+ '</div>'
				+ '<div style="padding:8px 10px;border-radius:6px;background:rgba(127,127,127,0.08);font-size:12px;display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:6px;">'
				+ '<div style="min-width:0;word-break:break-all;"><b>Wireshark SSH Remote Capture</b> → Host: <code>' + pwEsc(cap.lan_ip) + ':' + cap.ssh_port + '</code> · Remote capture command: <code id="pw_ws_cmd_code">' + pwEsc(cap.wireshark_cmd) + '</code></div>'
				+ '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:1px 8px;font-size:11.5px;" data-cmd="' + pwEsc(cap.wireshark_cmd) + '" onclick="pwCopyConnMeta(this.getAttribute(\'data-cmd\'))">📋 ' + _kwlT("Copy Command") + '</button>'
				+ '</div>'
				+ microHtml
				+ '</div>';
		});
	};

	window.pwStartPcapMicroCapture = function(btn) {
		var ipV = (document.getElementById("pw_pcap_ip_inp") && document.getElementById("pw_pcap_ip_inp").value) || "";
		var ptV = (document.getElementById("pw_pcap_port_inp") && document.getElementById("pw_pcap_port_inp").value) || "";
		if (btn) btn.disabled = true;
		var fd = new FormData();
		fd.append("act", "start");
		fd.append("ip", ipV);
		fd.append("port", ptV);
		fd.append("duration", "12");
		fetch('' + __KWL_C_log_log_0.V.url_pcap_capture_action + '', { method: "POST", body: fd }).then(function(r) { return r.json(); }).then(function(res) {
			if (!res || !res.ok) {
				if (window.pwToast) window.pwToast((res && res.message) || "" + _kwlT("Error") + "", "warn");
			}
			pwRefreshPacketCaptureCard(ipV, ptV);
		}).catch(function() { if (btn) btn.disabled = false; });
	};

	window.pwStopPcapMicroCapture = function() {
		var fd = new FormData();
		fd.append("act", "stop");
		fetch('' + __KWL_C_log_log_0.V.url_pcap_capture_action + '', { method: "POST", body: fd }).then(function() {
			pwRefreshPacketCaptureCard();
		});
	};

	window.pwBurnPcapCapture = function() {
		var fd = new FormData();
		fd.append("act", "burn");
		fetch('' + __KWL_C_log_log_0.V.url_pcap_capture_action + '', { method: "POST", body: fd }).then(function() {
			if (window.pwToast) window.pwToast("🗑 " + _kwlT("RAM packet capture burned") + "", "ok");
			pwRefreshPacketCaptureCard();
		});
	};

	window.pwPreviewPcapPackets = function(btn) {
		var box = document.getElementById("pw_pcap_preview_box");
		if (!box) return;
		if (btn) btn.disabled = true;
		box.style.display = "block";
		box.innerHTML = '<div class="pw-pcap-pre" style="opacity:0.78;">⏳ ' + _kwlT("Parsing top 50 packet headers in /tmp RAM (-nn zero reverse-DNS)...") + '</div>';
		XHR.get('' + __KWL_C_log_log_0.V.url_pcap_capture_action + '', { act: "preview" }, function(x, res) {
			if (btn) btn.disabled = false;
			if (!x || x.status !== 200 || !res || !res.ok) {
				box.innerHTML = '<div class="alert-message warning pw-inline-alert" style="margin-top:6px;"><div class="pw-alert-body">⚠ ' + pwEsc((res && res.message) || "" + _kwlT("Packet preview unavailable") + "") + '</div></div>';
				return;
			}
			var pkts = Array.isArray(res.packets) ? res.packets : [];
			if (!pkts.length) {
				box.innerHTML = '<div class="pw-pcap-pre">' + _kwlT("Capture file contains 0 matching packets.") + '</div>';
				return;
			}
			var rowsHtml = '<div style="display:flex;align-items:center;justify-content:space-between;margin-top:6px;font-size:11.5px;opacity:0.82;">'
				+ '<span><b>' + _kwlT("First 50 Packet Handshake Summary") + '</b> (' + pkts.length + ' ' + _kwlT("shown · auto-burns after 5 min idle") + ')</span>'
				+ '<a href="javascript:void(0)" onclick="document.getElementById(\'pw_pcap_preview_box\').style.display=\'none\'">' + _kwlT("Hide") + '</a>'
				+ '</div><div class="pw-pcap-pre">';
			pkts.forEach(function(p, idx) {
				var tg = String(p.tag || "PKT");
				var pCls = (tg === "RST") ? "pw-pill-red" : ((tg === "SYN" || tg === "SYN-ACK") ? "pw-pill-blue" : ((tg === "DNS") ? "pw-pill-purple" : ((tg === "ICMP") ? "pw-pill-amber" : "pw-pill-slate")));
				rowsHtml += '<div class="pw-pcap-row">'
					+ '<span style="opacity:0.5;min-width:22px;font-variant-numeric:tabular-nums;">#' + (idx + 1) + '</span>'
					+ '<span class="pw-pill ' + pCls + '" style="font-size:10px;padding:0 5px;flex-shrink:0;">' + pwEsc(tg) + '</span>'
					+ '<span style="word-break:break-all;">' + pwEsc(p.summary || "") + '</span>'
					+ '</div>';
			});
			rowsHtml += '</div>';
			box.innerHTML = rowsHtml;
		});
	};



	var _lastEntryTraceReport = "";
	window.pwCopyEntryTraceReport = function() {
		if (!_lastEntryTraceReport) return;
		if (navigator.clipboard && navigator.clipboard.writeText) {
			navigator.clipboard.writeText(_lastEntryTraceReport).then(function() {
				if (window.pwToast) window.pwToast("📋 " + _kwlT("Route trace report copied to clipboard") + "", "ok");
			}).catch(function() {});
		} else {
			var ta = document.createElement("textarea");
			ta.value = _lastEntryTraceReport;
			document.body.appendChild(ta);
			ta.select();
			try {
				document.execCommand("copy");
				if (window.pwToast) window.pwToast("📋 " + _kwlT("Route trace report copied to clipboard") + "", "ok");
			} catch (e) {}
			ta.remove();
		}
	};

	window.pwRunEntryRouteTrace = function(modeOrTarget, btn, targetSubBoxId) {
		if (!targetSubBoxId && typeof window.pwSyncDiagModeUI === "function") window.pwSyncDiagModeUI("trace");
		var box = document.getElementById(targetSubBoxId || "pw_diag_result");
		if (!box) return;
		var targetArg = String(modeOrTarget || "entry").trim();
		if (targetArg === "input") {
			var inpVal = (document.getElementById("pw_diag_inp")?.value || "").trim();
			if (!inpVal) {
				if (window.pwToast) window.pwToast("" + _kwlT("Enter a target hostname or IPv4 address in the input box above first.") + "", "warn");
				return;
			}
			targetArg = inpVal;
		}
		if (btn) btn.disabled = true;
		box.style.display = "block";
		box.innerHTML = '<div style="padding:12px;border-radius:8px;border:1px solid rgba(127,127,127,0.24);background:rgba(127,127,127,0.05);font-size:13px;">🛣 ' + _kwlT("Tracing physical WAN hops to entry server in parallel (bounded <= 2.5s, bypassing proxy tunnel)...") + '</div>';
		XHR.get('' + __KWL_C_log_log_0.V.url_entry_route_trace + '', { target: targetArg }, function(x, res) {
			if (btn) btn.disabled = false;
			if (!x || x.status !== 200 || !res || !res.ok) {
				box.innerHTML = '<div class="alert-message warning pw-inline-alert"><div class="pw-alert-body">⚠ ' + pwEsc((res && res.message) || "" + _kwlT("Entry route trace failed.") + "") + '</div></div>';
				return;
			}
			var hops = Array.isArray(res.hops) ? res.hops : [];
			var maxMs = 1;
			hops.forEach(function(h) {
				if (typeof h.rtt_ms === "number" && h.rtt_ms > maxMs) maxMs = h.rtt_ms;
			});
			var reportLines = [
				"KWall Physical-WAN Entry Route Trace",
				"Target: " + (res.target_label || res.target_host || "") + " [" + (res.target_ip || "") + "]",
				"Physical WAN: " + (res.wan_dev || "auto") + (res.wan_gw ? (" (via " + res.wan_gw + ")") : "") + " · Elapsed: " + (res.elapsed_ms || 0) + "ms",
				"------------------------------------------------------------"
			];
			var rowsHtml = "";
			hops.forEach(function(h, idx) {
				var isTimeout = (h.ip === "*");
				var rttTxt = (typeof h.rtt_ms === "number") ? (h.rtt_ms + " ms") : "*";
				reportLines.push(
					"#" + (h.ttl < 10 ? (" " + h.ttl) : h.ttl) + "  "
					+ (isTimeout ? "*" : h.ip) + "  "
					+ rttTxt + "  [" + (h.kind_label || "") + "]"
				);
				var pillCls = h.reached ? "pw-pill-green" : (h.kind === "cgnat" ? "pw-pill-amber" : (h.kind === "gateway" || h.kind === "lan" ? "pw-pill-blue" : (isTimeout ? "pw-pill-slate" : "pw-pill-purple")));
				var rttCls = isTimeout ? "opacity:0.5;" : (h.rtt_ms < 50 ? "color:#16a34a;font-weight:700;" : (h.rtt_ms < 150 ? "color:#2563eb;font-weight:600;" : "color:#d97706;font-weight:700;"));
				var barPct = (!isTimeout && typeof h.rtt_ms === "number") ? Math.max(6, Math.min(100, Math.round((h.rtt_ms / maxMs) * 100))) : 0;
				var barCol = (h.rtt_ms < 50) ? "#16a34a" : (h.rtt_ms < 150 ? "#2563eb" : "#d97706");
				var ipCell = isTimeout
					? '<span style="opacity:0.48;">* * *</span>'
					: ('<span class="' + ((h.kind === "lan" || h.kind === "gateway") ? '' : 'pw-priv-blur') + '" style="font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-weight:' + (h.reached ? '700' : '500') + ';">' + pwEsc(h.ip) + '</span>');
				rowsHtml += '<tr class="tr cbi-section-table-row cbi-rowstyle-' + (idx % 2 + 1) + '">'
					+ '<td class="td" style="width:54px;font-variant-numeric:tabular-nums;opacity:0.75;">#' + h.ttl + '</td>'
					+ '<td class="td" style="text-align:left;">' + ipCell + '</td>'
					+ '<td class="td" style="text-align:left;"><span class="pw-pill ' + pillCls + '" style="font-size:11px;">' + pwEsc(h.kind_label || "") + '</span></td>'
					+ '<td class="td" style="text-align:right;white-space:nowrap;font-variant-numeric:tabular-nums;' + rttCls + '">' + pwEsc(rttTxt) + '</td>'
					+ '<td class="td" style="width:130px;vertical-align:middle;">'
					+ (barPct > 0 ? ('<div style="height:6px;border-radius:999px;background:rgba(127,127,127,0.16);overflow:hidden;"><div style="width:' + barPct + '%;height:100%;border-radius:999px;background:' + barCol + ';"></div></div>') : '')
					+ '</td></tr>';
			});
			_lastEntryTraceReport = reportLines.join("\n");
			var statusPill = res.reached
				? ('<span class="pw-pill pw-pill-green" style="font-size:11.5px;font-weight:700;">✓ ' + _kwlT("Reached Entry in") + ' ' + res.reached_hop + ' ' + _kwlT("Hops") + '</span>')
				: '<span class="pw-pill pw-pill-amber" style="font-size:11.5px;">⚠ ' + _kwlT("Target End-Hop Filters ICMP (Intermediate ISP Path Captured)") + '</span>';
			var wanInfo = (res.wan_dev ? (res.wan_dev + (res.wan_gw ? (" · GW " + res.wan_gw) : "")) : "" + _kwlT("Main Routing Table") + "");
			var inpHasVal = !!((document.getElementById("pw_diag_inp")?.value || "").trim());

			box.innerHTML = '<div style="padding:13px 15px;border-radius:9px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.24));background:var(--pw-sub-surface,rgba(127,127,127,0.05));">'
				+ '<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px;margin-bottom:9px;">'
				+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:7px;">'
				+ '<span style="font-size:14px;font-weight:700;">🛣 ' + _kwlT("Physical-WAN Entry Route Trace") + '</span>'
				+ statusPill
				+ '<span class="pw-pill pw-pill-slate" style="font-size:11px;font-variant-numeric:tabular-nums;">⏱ ' + (res.elapsed_ms || 0) + ' ms</span>'
				+ '</div>'
				+ '<div style="display:inline-flex;flex-wrap:wrap;align-items:center;gap:6px;">'
				+ '<button type="button" class="pw-bare-btn pw-pill ' + (res.target_mode === "entry" ? "pw-pill-blue" : "pw-pill-slate") + '" style="cursor:pointer;font-size:11.5px;" onclick="pwRunEntryRouteTrace(\'entry\')">📡 ' + _kwlT("Active Node Entry") + '</button>'
				+ (inpHasVal ? '<button type="button" class="pw-bare-btn pw-pill ' + (res.target_mode === "custom" ? "pw-pill-blue" : "pw-pill-slate") + '" style="cursor:pointer;font-size:11.5px;" onclick="pwRunEntryRouteTrace(\'input\')">🎯 ' + _kwlT("Input Box Target") + '</button>' : '')
				+ '<button type="button" class="pw-bare-btn pw-pill ' + (res.target_mode === "wan_ref" ? "pw-pill-blue" : "pw-pill-slate") + '" style="cursor:pointer;font-size:11.5px;" onclick="pwRunEntryRouteTrace(\'wan_ref\')">🏠 223.5.5.5</button>'
				+ '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:1px 9px;font-size:11.5px;" onclick="pwCopyEntryTraceReport()">📋 ' + _kwlT("Copy Report") + '</button>'
				+ '</div></div>'
				+ '<div style="font-size:12px;opacity:0.84;margin-bottom:9px;display:flex;flex-wrap:wrap;gap:6px 14px;">'
				+ '<span><b>' + _kwlT("Target") + ':</b> <span class="pw-priv-blur">' + pwEsc(res.target_label || "") + '</span> → <code class="pw-priv-blur">' + pwEsc(res.target_ip || "") + '</code></span>'
				+ '<span><b>' + _kwlT("Physical Outbound") + ':</b> <code>' + pwEsc(wanInfo) + '</code></span>'
				+ '</div>'
				+ (res.underlay_warning ? ('<div style="margin-bottom:10px;padding:9px 12px;border-radius:8px;border:1px solid rgba(217,119,6,0.38);background:rgba(245,158,11,0.09);font-size:12px;line-height:1.55;">'
					+ '<div style="margin-bottom:6px;">⚠ ' + pwEsc(res.underlay_warning) + '</div>'
					+ '<div style="display:flex;flex-wrap:wrap;gap:6px;">'
					+ '<button type="button" class="pw-bare-btn pw-pill pw-pill-blue" style="cursor:pointer;font-size:11.5px;" onclick="pwQuickEntryTrace(\'entry\')">📡 ' + _kwlT("Trace Active Node Entry") + '</button>'
					+ '<button type="button" class="pw-bare-btn pw-pill pw-pill-slate" style="cursor:pointer;font-size:11.5px;" onclick="pwSwitchDiagUnifiedMode(\'domain\')">🧭 ' + _kwlT("Diagnose via Domain Shunt") + '</button>'
					+ '</div></div>') : '')
				+ '<div style="overflow-x:auto;"><table class="table cbi-section-table" style="width:100%;font-size:12px;margin:0 !important;">'
				+ '<thead><tr class="tr table-titles"><th class="th" style="width:54px;">TTL</th><th class="th" style="text-align:left;">' + _kwlT("Hop IP") + '</th><th class="th" style="text-align:left;">' + _kwlT("Segment") + '</th><th class="th" style="text-align:right;">RTT</th><th class="th" style="width:130px;"></th></tr></thead>'
				+ '<tbody>' + rowsHtml + '</tbody></table></div>'
				+ '</div>';
		});
	};

	window.pwRunUnderlayWanCheck = function(btn) {
		var box = document.getElementById("pw_diag_result");
		if (!box) return;
		if (btn) btn.disabled = true;
		box.style.display = "block";
		box.innerHTML = '<div style="padding:12px;border-radius:8px;border:1px solid rgba(127,127,127,0.24);background:rgba(127,127,127,0.05);font-size:13px;">🌐 ' + _kwlT("Probing physical broadband transport directly via routing_mark=255 without interrupting active proxy connections...") + '</div>';
		XHR.get('' + __KWL_C_log_log_0.V.url_underlay_wan_check + '', null, function(x, res) {
			if (btn) btn.disabled = false;
			if (!x || x.status !== 200 || !res || !res.ok || !res.data) {
				box.innerHTML = '<div class="alert-message warning pw-inline-alert"><div class="pw-alert-body">⚠ ' + pwEsc((res && res.message) || "" + _kwlT("Underlay WAN check failed.") + "") + '</div></div>';
				return;
			}
			var d = res.data;
			var headCls = d.level === "ok" ? "pw-pill-green" : (d.level === "err" ? "pw-pill-red" : "pw-pill-amber");
			var cards = (d.items || []).map(function(it) {
				var pCls = it.ok ? "pw-pill-green" : "pw-pill-red";
				var val = it.ok ? ("✓ " + (it.ms ? (it.ms + " ms") : "OK")) : ("✕ " + (it.detail || "" + _kwlT("Blocked") + ""));
				return '<div style="display:flex;align-items:center;justify-content:space-between;gap:8px;padding:8px 11px;border-radius:7px;border:1px solid rgba(127,127,127,0.2);">'
					+ '<span style="font-weight:600;">' + pwEsc(it.label) + '</span>'
					+ '<span class="pw-pill ' + pCls + '" style="font-size:11px;">' + pwEsc(val) + '</span></div>';
			}).join("");
			var fixBtn = d.offer_block_quic
				? ("<div style=\"margin-top:10px;\"><button type=\"button\" class=\"btn cbi-button cbi-button-apply\" style=\"margin:0 !important;\" onclick=\"pwQuickEnableBlockQuic(this)\">⚡ " + _kwlT("Enable 'Disable Proxy QUIC (UDP 443)' Now") + "</button></div>")
				: '';
			box.innerHTML = '<div style="padding:13px 15px;border-radius:9px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.24));background:var(--pw-sub-surface,rgba(127,127,127,0.05));">'
				+ '<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px;margin-bottom:8px;">'
				+ '<div style="font-size:14px;font-weight:700;">🌐 ' + _kwlT("Zero-Disconnect Physical WAN Censorship Profile") + '</div>'
				+ '<span class="pw-pill ' + headCls + '" style="font-size:12px;font-weight:700;">' + pwEsc(d.title || "") + '</span>'
				+ '</div>'
				+ '<div style="font-size:12.5px;opacity:0.88;margin-bottom:10px;line-height:1.5;">💡 ' + pwEsc(d.advice || "") + fixBtn + '</div>'
				+ '<div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(240px,1fr));gap:7px;font-size:12.5px;">' + cards + '</div>'
				+ '</div>';
		});
	};

	window.pwFilterByStep = function(stepName) {
		var inp = document.getElementById("pw_conn_filter_inp");
		if (!inp) return;
		inp.value = (inp.value === stepName) ? "" : stepName;
		pwRenderConnections();
	};

	window.pwFlushDnsCaches = function(btn) {
		if (btn) btn.disabled = true;
		XHR.get('' + __KWL_C_log_log_0.V.url_flush_set + '', { ajax: "1", reload: "1" }, function(x, res) {
			if (btn) btn.disabled = false;
			if (x && x.status === 200 && res && res.ok) {
				var msg = (res.mode === "hot")
					? "🧹 " + _kwlT("DNS, FakeIP & dynamic routing caches flushed instantly.") + ""
					: "🧹 " + _kwlT("DNS & FakeIP cache clear queued; reloading service...") + "";
				if (window.pwToast) window.pwToast(msg, "ok");
				if (pwCurLogType === "diag" && pwDiagUnifiedMode === "domain" && (document.getElementById("pw_diag_inp")?.value || "").trim()) {
					setTimeout(function() { if (pwCurLogType === "diag" && pwDiagUnifiedMode === "domain") pwRunDiag(true); }, res.mode === "hot" ? 200 : 2000);
				} else if (pwCurLogType === "conns") {
					setTimeout(pwFetchConnections, 250);
				}
			} else {
				if (window.pwToast) window.pwToast("" + _kwlT("Error") + "", "warn");
			}
		});
	};

	function pwResolvePostPinDelay(reloadMode) {
		if (reloadMode === "hot_kernel" || reloadMode === "hot_switch" || reloadMode === "saved") return 280;
		if (reloadMode === "fast_core") return 560;
		return 2200;
	}

	window.pwUndoQuickPin = function(token, fromDiag) {
		if (!token) return;
		var fd = new FormData();
		fd.append("token", token);
		fetch('' + __KWL_C_log_log_0.V.url_undo_quick_pin + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (!res || !res.ok) {
					if (window.pwToast) window.pwToast((res && res.message) ? res.message : "" + _kwlT("Error") + "", "warn"); else alert((res && res.message) ? res.message : "" + _kwlT("Error") + "");
					return;
				}
				if (typeof res.uci_changes_count === "number" && window.L && L.ui && L.ui.changes && typeof L.ui.changes.setIndicator === "function") {
					try { L.ui.changes.setIndicator(res.uci_changes_count); } catch (e) {}
				}
				var waitMs = pwResolvePostPinDelay(res.reload_mode);
				if (fromDiag) {
					var fb = document.getElementById("pw_diag_pin_feedback");
					if (fb) { fb.textContent = "↩ " + (res.message || "" + _kwlT("Undone") + ""); fb.style.display = "inline-flex"; }
					setTimeout(function() { pwRunDiag(true); }, waitMs);
				} else {
					pwShowPinToast(res.message || "" + _kwlT("Undone") + "", "");
					setTimeout(pwFetchConnections, waitMs);
				}
			});
	};

	window._pwLastShadowPromote = null;
	window.pwPromoteShadowedPin = function() {
		var p = window._pwLastShadowPromote;
		if (!p) return;
		window._pwLastShadowPromote = null;
		window.pwExecQuickPin(p.kind, p.val, p.topPolicy, p.devName, p.fromDiag, p.matchMode, false, p.devToken);
	};

	function pwShowPinToast(msg, undoToken, shadowHtml) {
		if (typeof window.pwBumpStateRev === 'function') window.pwBumpStateRev();
		var el = document.getElementById("pw_conn_pin_toast");
		if (!el) return;
		var undoHtml = undoToken
			? (' <a href="javascript:void(0)" style="margin-left:6px;text-decoration:underline;font-weight:700;color:inherit;" onclick="pwUndoQuickPin(\'' + pwEsc(undoToken) + '\', false)">' + _kwlT("Undo") + '</a>')
			: "";
		el.innerHTML = "✓ " + pwEsc(msg) + (shadowHtml || "") + undoHtml;
		el.style.display = "inline-flex";
		if (pwPinToastTimer) clearTimeout(pwPinToastTimer);
		pwPinToastTimer = setTimeout(function() {
			el.style.display = "none";
		}, shadowHtml ? 12000 : (undoToken ? 8000 : 4200));
	}

	function pwLoadShuntChannelsOnce() {
		XHR.get('' + __KWL_C_log_log_0.V.url_live_switch_data + '', null, function(x, data) {
			if (x && x.status === 200 && data && data.ok && Array.isArray(data.rules)) {
				pwShuntRulesList = data.rules;
			}
		});
	}

	function pwClosePinPopover() {
		var pop = document.getElementById("pw_pin_popover");
		if (pop) pop.style.display = "none";
	}

	var pwPinStageMode = false;
	var pwStagedPinQueue = [];

	function pwDescribePinPolicy(policy) {
		if (policy === "direct") return "" + _kwlT("Direct") + "";
		if (policy === "block") return "" + _kwlT("Block") + "";
		if (policy === "kernel_bypass") return "⚡ " + _kwlT("Kernel Direct") + "";
		if (policy && policy.indexOf("rule:") === 0) {
			var rid = policy.slice(5);
			for (var i = 0; i < pwShuntRulesList.length; i++) {
				if (pwShuntRulesList[i].id === rid) return pwShuntRulesList[i].remarks || rid;
			}
			return rid;
		}
		return "" + _kwlT("Proxy") + "";
	}

	window.pwRenderPinBatchBar = function() {
		var bar = document.getElementById("pw_pin_batch_bar");
		if (!bar) return;
		if (!pwStagedPinQueue.length) {
			bar.style.display = "none";
			bar.innerHTML = "";
			return;
		}
		var chips = pwStagedPinQueue.map(function(it, idx) {
			var dispVal = (it.kind === "device" && it.device_name) ? it.device_name : ((it.match_mode === "full" ? "full:" : "") + it.value);
			var pCls = (it.policy === "direct" || it.policy === "kernel_bypass") ? "pw-pill-green" : (it.policy === "block" ? "pw-pill-red" : "pw-pill-blue");
			return '<span class="pw-pill ' + pCls + '" style="font-size:11px;display:inline-flex;align-items:center;gap:5px;">'
				+ '<span>' + pwEsc(dispVal) + ' → <b>' + pwEsc(pwDescribePinPolicy(it.policy)) + '</b></span>'
				+ '<button type="button" class="pw-bare-btn" style="font-size:12px;line-height:1;opacity:0.75;cursor:pointer;padding:0 2px;" onclick="pwRemoveStagedPin(' + idx + ')" title="' + _kwlT("Remove") + '">×</button>'
				+ '</span>';
		}).join("");
		bar.innerHTML = '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;min-width:0;flex:1;">'
			+ '<span style="font-weight:700;white-space:nowrap;">🛒 ' + _kwlT("Staged Shunt Queue") + ' (' + pwStagedPinQueue.length + '):</span>'
			+ chips
			+ '</div>'
			+ '<div style="display:inline-flex;align-items:center;gap:6px;flex-shrink:0;">'
			+ '<button type="button" class="btn cbi-button cbi-button-apply" style="margin:0 !important;padding:2px 10px !important;font-size:12px;" onclick="pwCommitStagedPins(this)">⚡ ' + _kwlT("Apply All (Single Reload)") + '</button>'
			+ '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:2px 8px !important;font-size:12px;" onclick="pwClearStagedPins()">' + _kwlT("Clear") + '</button>'
			+ '</div>';
		bar.style.display = "flex";
	};

	window.pwTogglePinStageMode = function(btn, ev) {
		if (ev) ev.stopPropagation();
		pwPinStageMode = !pwPinStageMode;
		if (btn) {
			btn.className = "pw-bare-btn pw-pill " + (pwPinStageMode ? "pw-pill-amber" : "pw-pill-slate");
			btn.innerHTML = "🛒 " + _kwlT("Batch Hold") + ": " + (pwPinStageMode ? "" + _kwlT("ON") + "" : "" + _kwlT("OFF") + "") + (pwStagedPinQueue.length > 0 ? (" (" + pwStagedPinQueue.length + ")") : "");
		}
	};

	window.pwRemoveStagedPin = function(idx) {
		if (idx >= 0 && idx < pwStagedPinQueue.length) {
			pwStagedPinQueue.splice(idx, 1);
			window.pwRenderPinBatchBar();
		}
	};

	window.pwClearStagedPins = function() {
		pwStagedPinQueue = [];
		window.pwRenderPinBatchBar();
	};

	window.pwCommitStagedPins = function(btn) {
		if (!pwStagedPinQueue.length) return;
		if (btn) btn.disabled = true;
		var fd = new FormData();
		fd.append("items", JSON.stringify(pwStagedPinQueue));
		fetch('' + __KWL_C_log_log_0.V.url_batch_quick_pin_rules + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (btn) btn.disabled = false;
				if (!res || !res.ok) {
					if (window.pwToast) window.pwToast((res && res.message) ? res.message : "" + _kwlT("Error") + "", "warn"); else alert((res && res.message) ? res.message : "" + _kwlT("Error") + "");
					return;
				}
				pwStagedPinQueue = [];
				window.pwRenderPinBatchBar();
				if (typeof res.uci_changes_count === "number" && window.L && L.ui && L.ui.changes && typeof L.ui.changes.setIndicator === "function") {
					try { L.ui.changes.setIndicator(res.uci_changes_count); } catch (e) {}
				}
				var isFastMode = (res.reload_mode === "fast_core" || res.reload_mode === "hot_switch" || res.reload_mode === "hot_kernel");
				var modeNote = isFastMode ? " · ⚡ " + _kwlT("Fast Hot-Reloaded") + "" : "";
				var waitMs = pwResolvePostPinDelay(res.reload_mode);
				pwShowPinToast((res.summary || "" + _kwlT("Rule pinned") + "") + modeNote, res.undo_token || "");
				setTimeout(pwFetchConnections, waitMs);
			})
			.catch(function() {
				if (btn) btn.disabled = false;
				if (window.pwToast) window.pwToast("" + _kwlT("Network Error") + "", "warn");
			});
	};

	window.pwExecQuickPin = function(kind, val, policy, devName, fromDiag, matchMode, alreadyPinned, devToken) {
		if (!val || !policy) return;
		pwClosePinPopover();
		if (alreadyPinned && !fromDiag) {
			if (window.pwToast) window.pwToast("✓ " + _kwlT("Already pinned to this policy (skipped redundant reload)") + "", "ok");
			return;
		}
		if (pwPinStageMode && !fromDiag) {
			var normKey = String(kind || "domain") + ":" + String(devToken || "").toLowerCase() + ":" + String(matchMode || "suffix") + ":" + String(val).toLowerCase();
			var stagedEntry = { _key: normKey, kind: kind, value: val, policy: policy, device_name: devName || "", device_token: devToken || "", match_mode: matchMode || "suffix" };
			var replaced = false;
			for (var qi = 0; qi < pwStagedPinQueue.length; qi++) {
				if (pwStagedPinQueue[qi]._key === normKey) {
					pwStagedPinQueue[qi] = stagedEntry;
					replaced = true;
					break;
				}
			}
			if (!replaced) {
				pwStagedPinQueue.push(stagedEntry);
			}
			window.pwRenderPinBatchBar();
			if (window.pwToast) window.pwToast("🛒 " + _kwlT("Added to staged queue") + " (" + pwStagedPinQueue.length + ")", "ok");
			return;
		}
		var fd = new FormData();
		fd.append("kind", kind);
		fd.append("value", val);
		fd.append("policy", policy);
		if (matchMode) fd.append("match_mode", matchMode);
		if (devName) fd.append("device_name", devName);
		if (devToken) fd.append("device_token", devToken);
		fetch('' + __KWL_C_log_log_0.V.url_quick_pin_rule + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (!res || !res.ok) {
					if (window.pwToast) window.pwToast((res && res.message) ? res.message : "" + _kwlT("Error") + "", "warn"); else alert((res && res.message) ? res.message : "" + _kwlT("Error") + "");
					return;
				}
				if (typeof res.uci_changes_count === "number" && window.L && L.ui && L.ui.changes && typeof L.ui.changes.setIndicator === "function") {
					try { L.ui.changes.setIndicator(res.uci_changes_count); } catch (e) {}
				}
				var isFastMode = (res.reload_mode === "fast_core" || res.reload_mode === "hot_switch" || res.reload_mode === "hot_kernel");
				var modeNote = isFastMode ? " · ⚡ " + _kwlT("Fast Hot-Reloaded") + "" : "";
				var waitMs = pwResolvePostPinDelay(res.reload_mode);
				var shadowHtml = "";
				if (res.shadowed_by && res.shadowed_by.remarks) {
					var sb = res.shadowed_by;
					window._pwLastShadowPromote = {
						kind: kind,
						val: val,
						topPolicy: sb.suggested_top_policy || "proxy",
						devName: devName,
						fromDiag: fromDiag,
						matchMode: matchMode,
						devToken: devToken
					};
					var whySuffix = sb.reason ? (" [" + sb.reason + "]") : "";
					shadowHtml = ' · <span style="color:#d97706;font-weight:700;">⚠ ' + _kwlT("Shadowed by higher-priority rule") + ' #' + (sb.priority_idx || "?") + ' 「' + pwEsc(sb.remarks + whySuffix) + '」</span>'
						+ ' <a href="javascript:void(0)" style="margin-left:5px;text-decoration:underline;font-weight:700;color:#2563eb;" onclick="pwPromoteShadowedPin()">⚡ ' + _kwlT("Pin to Top Priority Instead") + '</a>';
				}
				if (fromDiag) {
					var fb = document.getElementById("pw_diag_pin_feedback");
					if (fb) {
						var uLink = res.undo_token
							? (' <a href="javascript:void(0)" style="margin-left:6px;text-decoration:underline;font-weight:700;color:inherit;" onclick="pwUndoQuickPin(\'' + pwEsc(res.undo_token) + '\', true)">' + _kwlT("Undo") + '</a>')
							: '';
						fb.innerHTML = "✓ " + pwEsc((res.summary || "" + _kwlT("Saved") + "") + modeNote) + shadowHtml + uLink;
						fb.style.display = "inline-flex";
					}
					setTimeout(function() { pwRunDiag(true); }, waitMs);
				} else {
					pwShowPinToast((res.summary || "" + _kwlT("Rule pinned") + "") + modeNote, res.undo_token || "", shadowHtml);
					setTimeout(pwFetchConnections, waitMs);
				}
			})
			.catch(function() {
				if (window.pwToast) window.pwToast("" + _kwlT("Network Error") + "", "warn"); else alert("" + _kwlT("Network Error") + "");
			});
	};

	window.pwOnPopScopeChange = function(sel) {
		var pop = document.getElementById("pw_pin_popover");
		if (!pop || !sel) return;
		var opt = sel.options[sel.selectedIndex];
		var val = sel.value;
		var mode = opt ? (opt.getAttribute("data-mode") || "suffix") : "suffix";
		var isRootOpt = opt ? (opt.getAttribute("data-is-root") === "1") : false;
		pop.querySelectorAll("[data-pin-dom='1']").forEach(function(el) {
			el.setAttribute("data-val", val);
			el.setAttribute("data-mode", mode);
			el.setAttribute("data-already-pinned", isRootOpt ? (el.getAttribute("data-orig-pinned") || "0") : "0");
		});
		pop.querySelectorAll("[data-pin-devdom='1']").forEach(function(el) {
			el.setAttribute("data-val", val);
			el.setAttribute("data-mode", mode);
		});
	};

	window.pwOpenConnPinMenu = function(btn, rowIdx, ev) {
		if (ev) ev.stopPropagation();
		var r = pwFilteredRows[rowIdx];
		var pop = document.getElementById("pw_pin_popover");
		if (!r || !pop || !btn) return;

		var refSec = document.querySelector(".cbi-section");
		if (refSec) {
			var cs = window.getComputedStyle(refSec);
			if (cs && cs.backgroundColor && cs.backgroundColor !== "rgba(0, 0, 0, 0)" && cs.backgroundColor !== "transparent") {
				pop.style.backgroundColor = cs.backgroundColor;
				pop.style.color = cs.color || "";
			}
		}

		var targetVal = pwExtractCleanHost(r.host || r.dip || r.dst || "");
		var ladder = pwBuildSafeDomainLadder(targetVal);
		var hasLadder = ladder.length > 1;
		var defEntry = ladder.length > 0 ? ladder[0] : { val: targetVal, mode: "suffix", kind: "literal" };
		var defVal = defEntry.val;
		var defMode = defEntry.mode || "suffix";
		var curVerdict = String(r.verdict || "").toLowerCase();
		var curRuleTxt = String(r.step_label || r.rule || "");
		var isAlreadyPinnedDir = (curVerdict === "direct" && /spl_pin_direct|Pinned Direct|固定直连|direct_host|direct_ip/i.test(curRuleTxt));
		var isAlreadyPinnedPrx = (curVerdict === "proxy" && /spl_pin_proxy|Pinned Proxy|固定代理|proxy_host|proxy_ip/i.test(curRuleTxt));
		var isAlreadyPinnedBlk = (curVerdict === "block" && /spl_pin_block|Pinned Block|固定屏蔽|block_host|block_ip/i.test(curRuleTxt));
		var devTok = r.src_mac || r.src_ip || "";
		var hasLanDev = !!(devTok && devTok !== "127.0.0.1" && devTok !== "::1");
		var devLabel = hasLanDev ? (r.src_name || r.src_ip || devTok) : "";

		var html = '<div style="display:flex;align-items:center;justify-content:space-between;gap:8px;padding-bottom:5px;margin-bottom:2px;border-bottom:1px solid rgba(127,127,127,0.18);font-size:11px;">'
			+ '<span style="font-weight:700;opacity:0.78;">' + _kwlT("Quick Shunt") + '</span>'
			+ '<button type="button" class="pw-bare-btn pw-pill ' + (pwPinStageMode ? 'pw-pill-amber' : 'pw-pill-slate') + '" style="font-size:10.5px;cursor:pointer;" onclick="pwTogglePinStageMode(this, event)" title="' + _kwlT("Queue multiple rules first and apply them in a single reload") + '">🛒 ' + _kwlT("Batch Hold") + ': ' + (pwPinStageMode ? '' + _kwlT("ON") + '' : '' + _kwlT("OFF") + '') + (pwStagedPinQueue.length > 0 ? (' (' + pwStagedPinQueue.length + ')') : '') + '</button>'
			+ '</div>';
		if (targetVal) {
			html += '<div class="pw-pin-sec-title">' + _kwlT("Pin Destination") + '</div>';
			if (hasLadder) {
				html += '<select class="cbi-input-select" style="width:100% !important;margin:0 0 5px 0 !important;font-size:12px;" onchange="pwOnPopScopeChange(this)">';
				ladder.forEach(function(it, lIdx) {
					var lbl = it.val;
					if (it.kind === "root") lbl = it.val + " (" + _kwlT("root & subdomains") + ")";
					else if (it.kind === "sub" || it.kind === "host_suffix") lbl = "*." + it.val + " (" + _kwlT("subdomain suffix") + ")";
					else if (it.kind === "exact") lbl = "" + _kwlT("Exact") + ": " + it.val;
					html += '<option value="' + pwEsc(it.val) + '" data-mode="' + pwEsc(it.mode) + '" data-is-root="' + (lIdx === 0 && it.kind === "root" ? "1" : "0") + '">' + pwEsc(lbl) + '</option>';
				});
				html += '</select>';
			} else {
				html += '<div style="font-size:11.5px;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;margin-bottom:4px;opacity:0.85;">' + pwEsc(targetVal) + '</div>';
			}
			var dirCurMark = (curVerdict === "direct") ? " (✓ " + _kwlT("Current") + ")" : "";
			var prxCurMark = (curVerdict === "proxy") ? " (✓ " + _kwlT("Current") + ")" : "";
			var blkCurMark = (curVerdict === "block") ? " (✓ " + _kwlT("Current") + ")" : "";
			html += '<div class="pw-pin-btns">'
				+ '<button type="button" class="pw-bare-btn pw-pin-chip" style="' + (curVerdict === "direct" ? "opacity:0.74;border-style:dashed;" : "") + '" data-pin-dom="1" data-kind="domain" data-val="' + pwEsc(defVal) + '" data-mode="' + pwEsc(defMode) + '" data-pol="direct" data-already-pinned="' + (isAlreadyPinnedDir ? "1" : "0") + '" data-orig-pinned="' + (isAlreadyPinnedDir ? "1" : "0") + '" onclick="pwExecQuickPinEl(this, false)">→ ' + _kwlT("Direct") + '' + dirCurMark + '</button>'
				+ '<button type="button" class="pw-bare-btn pw-pin-chip" style="' + (curVerdict === "proxy" ? "opacity:0.74;border-style:dashed;" : "") + '" data-pin-dom="1" data-kind="domain" data-val="' + pwEsc(defVal) + '" data-mode="' + pwEsc(defMode) + '" data-pol="proxy" data-already-pinned="' + (isAlreadyPinnedPrx ? "1" : "0") + '" data-orig-pinned="' + (isAlreadyPinnedPrx ? "1" : "0") + '" onclick="pwExecQuickPinEl(this, false)">→ ' + _kwlT("Proxy") + '' + prxCurMark + '</button>'
				+ '<button type="button" class="pw-bare-btn pw-pin-chip" style="' + (curVerdict === "block" ? "opacity:0.74;border-style:dashed;" : "") + '" data-pin-dom="1" data-kind="domain" data-val="' + pwEsc(defVal) + '" data-mode="' + pwEsc(defMode) + '" data-pol="block" data-already-pinned="' + (isAlreadyPinnedBlk ? "1" : "0") + '" data-orig-pinned="' + (isAlreadyPinnedBlk ? "1" : "0") + '" onclick="pwExecQuickPinEl(this, false)">🚫 ' + _kwlT("Block") + '' + blkCurMark + '</button>'
				+ '</div>';
			if (pwShuntRulesList.length > 0) {
				html += '<select class="cbi-input-select" data-pin-dom="1" style="width:100% !important;margin:0 !important;font-size:12px;" data-kind="domain" data-val="' + pwEsc(defVal) + '" data-mode="' + pwEsc(defMode) + '" onchange="if(this.value){var selOpt=this.options[this.selectedIndex];this.setAttribute(\'data-pol\',this.value);this.setAttribute(\'data-already-pinned\',selOpt&&selOpt.getAttribute(\'data-cur\')===\'1\'?\'1\':\'0\');pwExecQuickPinEl(this, false);}">'
					+ '<option value="">' + _kwlT("Add to Shunt Channel...") + '</option>';
				pwShuntRulesList.forEach(function(sr, srIdx) {
					var isCurSr = (curRuleTxt && sr.remarks && curRuleTxt.indexOf(sr.remarks) !== -1);
					var pIdx = sr.priority_idx || (srIdx + 1);
					if (sr.append_ok === false) {
						var whyTxt = sr.incompatible_reason ? (" · ⛔ " + sr.incompatible_reason) : "";
						html += '<option value="" disabled="disabled">#' + pIdx + ' ' + pwEsc(sr.remarks + whyTxt) + '</option>';
					} else {
						html += '<option value="rule:' + pwEsc(sr.id) + '" data-cur="' + (isCurSr ? "1" : "0") + '">#' + pIdx + ' → ' + pwEsc(sr.remarks) + (isCurSr ? ' (✓ ' + _kwlT("Current") + ')' : '') + '</option>';
					}
				});
				html += '</select>';
			}
		}

		if (targetVal && hasLanDev) {
			html += '<div class="pw-pin-sec-title" style="margin-top:4px;padding-top:6px;border-top:1px dashed rgba(127,127,127,0.24);">🎯 ' + _kwlT("This Device + Target") + ' (' + pwEsc(devLabel) + ')</div>'
				+ '<div class="pw-pin-btns">'
				+ '<button type="button" class="pw-bare-btn pw-pin-chip" data-pin-devdom="1" data-kind="device_domain" data-dev-tok="' + pwEsc(devTok) + '" data-dev="' + pwEsc(devLabel) + '" data-val="' + pwEsc(defVal) + '" data-mode="' + pwEsc(defMode) + '" data-pol="direct" onclick="pwExecQuickPinEl(this, false)">→ ' + _kwlT("Direct") + '</button>'
				+ '<button type="button" class="pw-bare-btn pw-pin-chip" data-pin-devdom="1" data-kind="device_domain" data-dev-tok="' + pwEsc(devTok) + '" data-dev="' + pwEsc(devLabel) + '" data-val="' + pwEsc(defVal) + '" data-mode="' + pwEsc(defMode) + '" data-pol="proxy" onclick="pwExecQuickPinEl(this, false)">→ ' + _kwlT("Proxy") + '</button>'
				+ '<button type="button" class="pw-bare-btn pw-pin-chip" data-pin-devdom="1" data-kind="device_domain" data-dev-tok="' + pwEsc(devTok) + '" data-dev="' + pwEsc(devLabel) + '" data-val="' + pwEsc(defVal) + '" data-mode="' + pwEsc(defMode) + '" data-pol="block" onclick="pwExecQuickPinEl(this, false)">🚫 ' + _kwlT("Block") + '</button>'
				+ '</div>';
		}

		if (hasLanDev) {
			html += '<div class="pw-pin-sec-title" style="margin-top:4px;padding-top:6px;border-top:1px dashed rgba(127,127,127,0.24);">' + _kwlT("Pin Source Device") + ': ' + pwEsc(devLabel) + '</div>'
				+ '<div class="pw-pin-btns">'
				+ '<button type="button" class="pw-bare-btn pw-pin-chip" data-kind="device" data-val="' + pwEsc(devTok) + '" data-pol="kernel_bypass" data-dev="' + pwEsc(devLabel) + '" onclick="pwExecQuickPinEl(this, false)">⚡ ' + _kwlT("Kernel Direct") + '</button>'
				+ '<button type="button" class="pw-bare-btn pw-pin-chip" data-kind="device" data-val="' + pwEsc(devTok) + '" data-pol="direct" data-dev="' + pwEsc(devLabel) + '" onclick="pwExecQuickPinEl(this, false)">🖥 ' + _kwlT("Device Direct") + '</button>'
				+ '<button type="button" class="pw-bare-btn pw-pin-chip" data-kind="device" data-val="' + pwEsc(devTok) + '" data-pol="proxy" data-dev="' + pwEsc(devLabel) + '" onclick="pwExecQuickPinEl(this, false)">🖥 ' + _kwlT("Device Proxy") + '</button>'
				+ '</div>';
		}

		if (pop.parentElement !== document.body) {
			document.body.appendChild(pop);
		}
		pop.innerHTML = html;
		pop.style.maxHeight = "";
		pop.style.overflowY = "auto";
		pop.style.display = "flex";
		var rect = btn.getBoundingClientRect();
		var vh = window.innerHeight || document.documentElement.clientHeight;
		var vw = window.innerWidth || document.documentElement.clientWidth;
		var popW = pop.offsetWidth || 260;
		var popH = pop.offsetHeight || 150;
		var left = Math.min(rect.right - popW, vw - popW - 10);
		if (left < 10) left = 10;
		var spaceBelow = vh - rect.bottom - 10;
		var routeBar = document.getElementById("pw_conn_route_bar");
		var topFloor = 10;
		if (routeBar && routeBar.offsetParent !== null) {
			var rbRect = routeBar.getBoundingClientRect();
			if (rbRect.bottom > 0 && rbRect.bottom < rect.top) {
				topFloor = Math.max(10, Math.round(rbRect.bottom + 4));
			}
		}
		var spaceAbove = rect.top - topFloor - 4;
		var top;
		if (spaceBelow >= popH) {
			top = rect.bottom + 4;
		} else if (spaceAbove >= popH) {
			top = rect.top - popH - 4;
		} else {
			var maxAvail = Math.max(120, vh - topFloor - 12);
			if (popH > maxAvail) {
				pop.style.maxHeight = Math.floor(maxAvail) + "px";
				popH = maxAvail;
			}
			top = Math.max(topFloor, Math.min(rect.bottom + 4, vh - popH - 8));
		}
		pop.style.left = left + "px";
		pop.style.top = top + "px";
	};

	function pwExtractCleanHost(raw) {
		var s = String(raw == null ? "" : raw).trim();
		if (!s) return "";
		if (s.charAt(0) === "[") {
			var m = s.match(/^\[([^\]]+)\]/);
			return m ? m[1] : s;
		}
		var firstColon = s.indexOf(":");
		if (firstColon !== -1 && s.indexOf(":", firstColon + 1) === -1) {
			return s.replace(/:\d+$/, "");
		}
		return s;
	}

	window.pwExecQuickPinEl = function(el, fromDiag) {
		if (!el) return;
		window.pwExecQuickPin(
			el.getAttribute("data-kind") || "domain",
			el.getAttribute("data-val") || "",
			el.getAttribute("data-pol") || "proxy",
			el.getAttribute("data-dev") || "",
			!!fromDiag,
			el.getAttribute("data-mode") || "suffix",
			el.getAttribute("data-already-pinned") === "1",
			el.getAttribute("data-dev-tok") || ""
		);
	};

	var pwDiagSimState = { proto: "tcp", port: 443, src: "" };
	var pwKnownLanDevices = {};

	function pwClassifyTargetIpKind(rawVal) {
		var s = String(rawVal || "").trim().replace(/^\[|\]$/g, "").toLowerCase();
		if (!s) return null;
		if (/^198\.1[89]\.\d+\.\d+$/.test(s) || s.indexOf("2001:2:") === 0 || /^f[cd][0-9a-f]{2}:/.test(s)) {
			return "fakeip";
		}
		if (/^10\.\d+\.\d+\.\d+$/.test(s) || /^127\.\d+\.\d+\.\d+$/.test(s) || /^192\.168\.\d+\.\d+$/.test(s) || /^169\.254\.\d+\.\d+$/.test(s) || s === "::1" || s.indexOf("fe80:") === 0) {
			return "private";
		}
		var m172 = s.match(/^172\.(\d+)\.\d+\.\d+$/);
		if (m172 && Number(m172[1]) >= 16 && Number(m172[1]) <= 31) return "private";
		var m100 = s.match(/^100\.(\d+)\.\d+\.\d+$/);
		if (m100 && Number(m100[1]) >= 64 && Number(m100[1]) <= 127) return "cgnat";
		return null;
	}

	window.pwSyncDiagLanCandidates = function(list) {
		if (Array.isArray(list)) {
			list.forEach(function(it) {
				if (!it) return;
				var ip = String(it.ip || it.src_ip || "").trim();
				if (!ip) return;
				var nm = String(it.name || it.src_name || "").trim();
				if (!pwKnownLanDevices[ip] || (nm && nm !== ip)) {
					pwKnownLanDevices[ip] = { ip: ip, name: nm, tag: String(it.tag || "") };
				}
			});
		}
		var sel = document.getElementById("pw_dsim_src");
		if (!sel) return;
		var cur = pwDiagSimState.src || sel.value || "";
		var ips = Object.keys(pwKnownLanDevices).sort(function(a, b) {
			var na = pwKnownLanDevices[a].name || "";
			var nb = pwKnownLanDevices[b].name || "";
			if (na && !nb) return -1;
			if (!na && nb) return 1;
			return a.localeCompare(b, undefined, { numeric: true });
		});
		if (cur && !pwKnownLanDevices[cur]) {
			ips.unshift(cur);
		}
		var html = '<option value="">' + pwEsc(_kwlT("All LAN Devices (Router View)")) + '</option>';
		ips.forEach(function(ip) {
			var rec = pwKnownLanDevices[ip] || { ip: ip, name: "" };
			var lbl = (rec.name && rec.name !== ip) ? (rec.name + " (" + ip + ")") : ip;
			if (rec.tag === "acl") lbl += " · ACL";
			html += '<option value="' + pwEsc(ip) + '"' + (ip === cur ? ' selected="selected"' : '') + '>' + pwEsc(lbl) + '</option>';
		});
		sel.innerHTML = html;
		sel.value = cur;
	};

	window.pwSyncDiagSimBarUI = function() {
		var p = (pwDiagSimState.proto === "udp") ? "udp" : "tcp";
		pwDiagSimState.proto = p;
		var portNum = parseInt(pwDiagSimState.port, 10);
		if (!portNum || portNum < 1 || portNum > 65535) portNum = 443;
		pwDiagSimState.port = portNum;
		var bTcp = document.getElementById("pw_dsim_tcp");
		var bUdp = document.getElementById("pw_dsim_udp");
		var pInp = document.getElementById("pw_dsim_port");
		var qBtn = document.getElementById("pw_dsim_quic_btn");
		var sSel = document.getElementById("pw_dsim_src");
		var rBtn = document.getElementById("pw_dsim_reset");
		if (bTcp) bTcp.classList.toggle("is-on", p === "tcp");
		if (bUdp) bUdp.classList.toggle("is-on", p === "udp");
		if (pInp && Number(pInp.value) !== portNum) pInp.value = String(portNum);
		if (qBtn) qBtn.classList.toggle("is-active", p === "udp" && portNum === 443);
		if (sSel) {
			if (pwDiagSimState.src && !pwKnownLanDevices[pwDiagSimState.src]) {
				pwKnownLanDevices[pwDiagSimState.src] = { ip: pwDiagSimState.src, name: "" };
				window.pwSyncDiagLanCandidates();
			}
			sSel.value = pwDiagSimState.src || "";
		}
		var isNonDef = (p !== "tcp" || portNum !== 443 || !!(pwDiagSimState.src));
		if (rBtn) rBtn.style.display = isNonDef ? "inline-flex" : "none";
	};

	window.pwSetDiagSimProto = function(proto) {
		pwDiagSimState.proto = (String(proto || "").toLowerCase() === "udp") ? "udp" : "tcp";
		window.pwSyncDiagSimBarUI();
		var q = (document.getElementById("pw_diag_inp")?.value || "").trim();
		if (q && pwDiagUnifiedMode === "domain") pwRunDiag();
	};

	window.pwApplyDiagQuicPreset = function() {
		if (pwDiagSimState.proto === "udp" && pwDiagSimState.port === 443) {
			pwDiagSimState.proto = "tcp";
			pwDiagSimState.port = 443;
		} else {
			pwDiagSimState.proto = "udp";
			pwDiagSimState.port = 443;
		}
		window.pwSyncDiagSimBarUI();
		var q = (document.getElementById("pw_diag_inp")?.value || "").trim();
		if (q && pwDiagUnifiedMode === "domain") pwRunDiag();
	};

	window.pwOnDiagSimContextChange = function(autoRun) {
		var pInp = document.getElementById("pw_dsim_port");
		var sSel = document.getElementById("pw_dsim_src");
		if (pInp) {
			var pv = parseInt(pInp.value, 10);
			pwDiagSimState.port = (pv >= 1 && pv <= 65535) ? pv : 443;
		}
		if (sSel) {
			pwDiagSimState.src = String(sSel.value || "").trim();
		}
		window.pwSyncDiagSimBarUI();
		var q = (document.getElementById("pw_diag_inp")?.value || "").trim();
		if (autoRun && q && pwDiagUnifiedMode === "domain") pwRunDiag();
	};

	window.pwResetDiagSimContext = function() {
		pwDiagSimState.proto = "tcp";
		pwDiagSimState.port = 443;
		pwDiagSimState.src = "";
		window.pwSyncDiagSimBarUI();
		var q = (document.getElementById("pw_diag_inp")?.value || "").trim();
		if (q && pwDiagUnifiedMode === "domain") pwRunDiag();
	};

	window.pwJumpDiagTarget = function(target, ctx) {
		if (!target) return;
		var ipKind = pwClassifyTargetIpKind(target);
		if (ipKind === "fakeip") {
			if (window.pwToast) {
				window.pwToast("⚠ " + _kwlT("Target is a synthetic FakeIP (198.18.0.0/15 / fc00::/7) without a sniffed domain; diagnose by real domain name for accurate rule matching."), "warn", 4200);
			}
			if (ctx && ctx.blockFakeIpOnly) return;
		}
		if (ctx && typeof ctx === "object") {
			if (ctx.src_ip) {
				window.pwSyncDiagLanCandidates([{ ip: ctx.src_ip, name: ctx.src_name || "" }]);
				pwDiagSimState.src = String(ctx.src_ip).trim();
			}
			if (ctx.proto) {
				pwDiagSimState.proto = (String(ctx.proto).toLowerCase().indexOf("udp") !== -1) ? "udp" : "tcp";
			}
			if (ctx.dport) {
				var dp = parseInt(ctx.dport, 10);
				if (dp >= 1 && dp <= 65535) pwDiagSimState.port = dp;
			}
			window.pwSyncDiagSimBarUI();
		}
		pwSwitchLogTab("diag", true);
		pwQuickDiag(target);
	};

	window.pwJumpDiagConnBtn = function(btn, ev) {
		if (ev && typeof ev.stopPropagation === "function") ev.stopPropagation();
		if (!btn) return;
		var dt = btn.getAttribute("data-dt") || "";
		window.pwJumpDiagTarget(dt, {
			proto: btn.getAttribute("data-proto") || "",
			dport: btn.getAttribute("data-dport") || "",
			src_ip: btn.getAttribute("data-sip") || "",
			src_name: btn.getAttribute("data-sname") || "",
			blockFakeIpOnly: btn.getAttribute("data-iponly") === "1"
		});
	};

	window.pwJumpSrsTarget = function(target, ev) {
		if (ev && typeof ev.stopPropagation === "function") ev.stopPropagation();
		if (!target) return;
		var ipKind = pwClassifyTargetIpKind(target);
		if (ipKind === "fakeip") {
			if (window.pwToast) {
				window.pwToast("⚠ " + _kwlT("FakeIP addresses (198.18.0.0/15 / fc00::/7) are ephemeral virtual placeholders and never exist in .srs rule-sets — look up the sniffed domain instead."), "warn", 4200);
			}
			return;
		}
		pwSwitchLogTab("diag", true);
		var inp = document.getElementById("pw_diag_inp");
		if (inp) inp.value = target;
		window.pwSyncDiagModeUI("srs");
		window.pwSriLookup();
	};

	function pwToggleConnPause() {
		pwConnPaused = !pwConnPaused;
		var btn = document.getElementById("pw_conn_pause_btn");
		if (btn) btn.value = pwConnPaused ? "" + _kwlT("Resume") + "" : "" + _kwlT("Pause") + "";
		if (!pwConnPaused) pwFetchConnections();
	}

	var pwScopedMatchedConnIds = [];
	var pwIsScopedConnFilterActive = false;

	function pwCloseConnection(cid) {
		XHR.get('' + __KWL_C_log_log_0.V.url_connections_close + '', { id: cid }, function() {
			setTimeout(pwFetchConnections, 250);
		});
	}

	window.pwHandleCloseConnectionsBtn = function() {
		if (pwIsScopedConnFilterActive) {
			if (!pwScopedMatchedConnIds.length) return;
			var fd = new FormData();
			fd.append("ids", pwScopedMatchedConnIds.slice(0, 500).join(","));
			fetch('' + __KWL_C_log_log_0.V.url_connections_close + '', { method: "POST", body: fd })
				.then(function(r) { return r.json(); })
				.then(function(res) {
					var cnt = (res && typeof res.closed === "number" && res.closed > 0) ? res.closed : pwScopedMatchedConnIds.length;
					if (window.pwToast) {
						window.pwToast("✓ " + "" + _kwlT("Closed %d filtered connections") + "".replace("%d", String(cnt)), "ok");
					}
					setTimeout(pwFetchConnections, 220);
				})
				.catch(function() { setTimeout(pwFetchConnections, 250); });
			return;
		}
		pwCloseConnection("all");
	};

	var pwConnBackend = "clash_api";
	var pwConnVerdictFilter = "all";
	var pwCaptureDirectOn = false;
	var pwCanCaptureDirect = false;
	var pwCaptureBusy = false;
	var pwPausedHbTick = 0;
	var pwConnSortKey = "time";
	var pwConnSortDesc = true;
	var pwConnAccessMap = {};
	var pwConnTrackerSeeded = false;
	var pwServerRefNowMs = 0;
	var pwConnSpeedMap = {};
	var pwCollapseConnOn = false;
	var pwConnRegexOn = false;
	var pwLogRegexOn = false;
	var pwExpandedConnKey = "";
	try { pwCollapseConnOn = (window.localStorage && localStorage.getItem("kwall_collapse_conn") === "1"); } catch (e) {}

	window.pwToggleConnRegex = function() {
		pwConnRegexOn = !pwConnRegexOn;
		var btn = document.getElementById("pw_conn_regex_btn");
		if (btn) btn.classList.toggle("is-on", pwConnRegexOn);
		pwRenderConnections();
	};

	window.pwToggleLogRegex = function() {
		pwLogRegexOn = !pwLogRegexOn;
		var btn = document.getElementById("pw_log_regex_btn");
		if (btn) btn.classList.toggle("is-on", pwLogRegexOn);
		pwApplyLogFilter();
	};

	var pwRadarModeOn = (function() {
		try { return window.localStorage && localStorage.getItem("kwall_radar_conn") === "1"; } catch (e) { return false; }
	})();
	var pwRadarDim = (function() {
		try { return (window.localStorage && localStorage.getItem("kwall_radar_dim")) || "domain"; } catch (e) { return "domain"; }
	})();
	var pwInspectorState = { open: false, mode: "flow", key: "" };
	var pwRadarGroupsMap = {};
	var pwWorkbenchROBound = false;

	function pwEnsureWorkbenchObserver() {
		if (pwWorkbenchROBound) return;
		var wb = document.getElementById("pw_conn_workbench");
		if (!wb) return;
		pwWorkbenchROBound = true;
		var syncWidth = function() {
			var w = wb.getBoundingClientRect().width || wb.clientWidth || 0;
			wb.classList.toggle("is-wide-dock", w >= 1060);
		};
		syncWidth();
		if (typeof window.ResizeObserver === "function") {
			try {
				var ro = new ResizeObserver(function() { syncWidth(); });
				ro.observe(wb);
			} catch (e) {}
		} else {
			window.addEventListener("resize", syncWidth);
		}
	}

	window.pwCloseConnInspector = function() {
		pwInspectorState.open = false;
		pwInspectorState.key = "";
		pwExpandedConnKey = "";
		var insp = document.getElementById("pw_conn_inspector");
		var wb = document.getElementById("pw_conn_workbench");
		if (insp) { insp.style.display = "none"; insp.removeAttribute("data-insp-sig"); }
		if (wb) wb.classList.remove("has-inspector");
		document.querySelectorAll(".pw-conn-main-row.is-inspected, .pw-radar-row.is-inspected").forEach(function(el) {
			el.classList.remove("is-inspected");
		});
	};

	window.pwToggleConnRowDetail = function(rowKey, ev) {
		if (ev && ev.target && ev.target.closest) {
			if (ev.target.closest("button, input, a, .pw-cell-filter-hit")) return;
		}
		if (!rowKey) return;
		pwEnsureWorkbenchObserver();
		if (pwInspectorState.open && pwInspectorState.mode === "flow" && pwInspectorState.key === rowKey) {
			window.pwCloseConnInspector();
			return;
		}
		pwInspectorState = { open: true, mode: "flow", key: rowKey };
		pwExpandedConnKey = "";
		pwRenderConnections();
	};

	window.pwSelectRadarGroup = function(grpKey, ev) {
		if (ev && ev.target && ev.target.closest) {
			if (ev.target.closest("button, input, a")) return;
		}
		if (!grpKey) return;
		pwEnsureWorkbenchObserver();
		if (pwInspectorState.open && pwInspectorState.mode === "group" && pwInspectorState.key === grpKey) {
			window.pwCloseConnInspector();
			return;
		}
		pwInspectorState = { open: true, mode: "group", key: grpKey };
		pwRenderConnections();
	};

	window.pwCopyConnMeta = function(val) {
		if (!val) return;
		if (window.pwCopyTextFallback) {
			window.pwCopyTextFallback(val, function(ok) {
				if (ok && window.pwToast) window.pwToast("" + _kwlT("Copied to clipboard") + ": " + val, "ok");
			});
		}
	};

	var PW_CLOSED_RING_MAX = 120;
	var PW_CLOSED_RING_TTL_MS = 20000;
	var pwClosedConnRing = [];
	var pwPrevLiveSnapMap = {};
	var pwTreeByDeviceOn = (function() {
		try { return window.localStorage && localStorage.getItem("kwall_tree_dev_conn") === "1"; } catch (e) { return false; }
	})();
	var pwExpandedTreeDevices = {};

	window.pwToggleGlobalWarpFromDiag = function(btn, enableVal) {
		if (btn) btn.disabled = true;
		var fd = new FormData();
		fd.append("scope", "global");
		fd.append("enable", String(enableVal));
		fetch('' + __KWL_C_log_log_0.V.url_toggle_warp_clean_exit + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (res && res.ok) {
					var baseMsg = res.warp_active ? "" + _kwlT("Enabled Global WARP Clean Exit; reloading core...") + "" : "" + _kwlT("Disabled Global WARP Clean Exit") + "";
					var fmtMsg = window.pwFormatReloadTierMsg ? window.pwFormatReloadTierMsg(res.reload_tier || "core", baseMsg) : ("☁ " + baseMsg);
					if (window.pwToast) window.pwToast(fmtMsg, "ok");
					setTimeout(function() { window.pwRunGoogleAreaCheck(); }, 2200);
				} else if (btn) {
					btn.disabled = false;
				}
			}).catch(function() { if (btn) btn.disabled = false; });
	};

	function pwIngestClosedConnRing(liveList, nowMs) {
		var ts = (nowMs > 0) ? nowMs : Date.now();
		var curIds = {};
		for (var i = 0; i < liveList.length; i++) {
			var c = liveList[i];
			var cid = c.id || (c.src_ip + "|" + c.dst + "|" + c.proto + "|" + (c.start || i));
			curIds[cid] = c;
		}
		Object.keys(pwPrevLiveSnapMap).forEach(function(oldId) {
			if (!curIds[oldId]) {
				var snap = Object.assign({}, pwPrevLiveSnapMap[oldId]);
				snap._is_closed = true;
				snap._closed_at_ms = ts;
				var openedMs = snap._start_ms || snap.start_ms || ts;
				snap._lifetime_ms = Math.max(100, ts - openedMs);
				snap._dnBps = 0;
				snap._upBps = 0;
				snap.id = "";
				pwClosedConnRing.unshift(snap);
			}
		});
		pwPrevLiveSnapMap = curIds;
		pwClosedConnRing = pwClosedConnRing.filter(function(item) {
			return (ts - (item._closed_at_ms || 0)) <= PW_CLOSED_RING_TTL_MS;
		});
		if (pwClosedConnRing.length > PW_CLOSED_RING_MAX) {
			pwClosedConnRing.length = PW_CLOSED_RING_MAX;
		}
		var bCls = document.getElementById("pw_cvf_closed");
		if (bCls) bCls.textContent = "🕒 " + _kwlT("Short-Lived") + " (" + pwClosedConnRing.length + ")";
	}

	function pwSyncCollapseBtnUI() {
		var rBtn = document.getElementById("pw_radar_conn_btn");
		if (rBtn) rBtn.className = "pw-bare-btn pw-pill " + (pwRadarModeOn ? "pw-pill-blue" : "pw-pill-slate");
		var rSeg = document.getElementById("pw_radar_dim_seg");
		if (rSeg) {
			rSeg.style.display = pwRadarModeOn ? "inline-flex" : "none";
			rSeg.querySelectorAll("button[data-rdim]").forEach(function(b) {
				b.classList.toggle("is-on", b.getAttribute("data-rdim") === pwRadarDim);
			});
		}
		var btn = document.getElementById("pw_collapse_conn_btn");
		if (btn) {
			btn.style.display = pwRadarModeOn ? "none" : "";
			btn.className = "pw-bare-btn pw-pill " + (pwCollapseConnOn ? "pw-pill-blue" : "pw-pill-slate");
		}
		var tBtn = document.getElementById("pw_tree_dev_btn");
		if (tBtn) {
			tBtn.style.display = pwRadarModeOn ? "none" : "";
			tBtn.className = "pw-bare-btn pw-pill " + (pwTreeByDeviceOn ? "pw-pill-blue" : "pw-pill-slate");
		}
	}
	window.pwToggleRadarMode = function() {
		pwRadarModeOn = !pwRadarModeOn;
		try { if (window.localStorage) localStorage.setItem("kwall_radar_conn", pwRadarModeOn ? "1" : "0"); } catch (e) {}
		if (!pwRadarModeOn && pwInspectorState.mode === "group") {
			window.pwCloseConnInspector();
		}
		pwSyncCollapseBtnUI();
		pwRenderConnections();
	};
	window.pwSetRadarDim = function(dim) {
		pwRadarDim = (dim === "outbound" || dim === "device") ? dim : "domain";
		try { if (window.localStorage) localStorage.setItem("kwall_radar_dim", pwRadarDim); } catch (e) {}
		if (pwInspectorState.mode === "group") window.pwCloseConnInspector();
		pwSyncCollapseBtnUI();
		pwRenderConnections();
	};
	window.pwToggleCollapseConn = function() {
		pwCollapseConnOn = !pwCollapseConnOn;
		try { if (window.localStorage) localStorage.setItem("kwall_collapse_conn", pwCollapseConnOn ? "1" : "0"); } catch (e) {}
		pwSyncCollapseBtnUI();
		pwRenderConnections();
	};
	window.pwToggleDeviceTreeMode = function() {
		pwTreeByDeviceOn = !pwTreeByDeviceOn;
		try { if (window.localStorage) localStorage.setItem("kwall_tree_dev_conn", pwTreeByDeviceOn ? "1" : "0"); } catch (e) {}
		pwSyncCollapseBtnUI();
		pwRenderConnections();
	};
	window.pwToggleTreeDeviceExpand = function(devKey, ev) {
		if (ev) { ev.preventDefault(); ev.stopPropagation(); }
		if (!devKey) return;
		pwExpandedTreeDevices[devKey] = !pwExpandedTreeDevices[devKey];
		pwRenderConnections();
	};

	function pwParseConnQuery(q) {
		var out = [];
		var s = String(q || "").toLowerCase();
		var i = 0, n = s.length;
		while (i < n) {
			while (i < n && (s.charAt(i) === " " || s.charAt(i) === "\t")) i++;
			if (i >= n) break;
			var isNot = false;
			if (s.charAt(i) === "-" && i + 1 < n && s.charAt(i + 1) !== " ") {
				isNot = true;
				i++;
			}
			var w = "";
			if (i < n && s.charAt(i) === '"') {
				i++;
				while (i < n && s.charAt(i) !== '"') { w += s.charAt(i); i++; }
				if (i < n && s.charAt(i) === '"') i++;
			} else {
				while (i < n && s.charAt(i) !== " " && s.charAt(i) !== "\t") { w += s.charAt(i); i++; }
			}
			w = w.trim();
			if (w) out.push({ text: w, not: isNot });
		}
		return out;
	}

	function pwTrackConnSpeeds(conns, nowMs) {
		var ts = (nowMs > 0) ? nowMs : Date.now();
		var seen = {};
		for (var i = 0; i < conns.length; i++) {
			var c = conns[i];
			var cid = c.id || "";
			if (!cid) continue;
			seen[cid] = true;
			var up = Number(c.upload) || 0;
			var dn = Number(c.download) || 0;
			var e = pwConnSpeedMap[cid];
			if (!e) {
				var initUpBps = 0, initDnBps = 0, rated = false;
				var stMs = Number(c.start_ms) || 0;
				if (stMs > 0 && (ts - stMs) >= 500 && (ts - stMs) <= 15000) {
					var dt0 = (ts - stMs) / 1000;
					initUpBps = up / dt0;
					initDnBps = dn / dt0;
					rated = true;
				}
				pwConnSpeedMap[cid] = { up: up, dn: dn, ts: ts, upBps: initUpBps, dnBps: initDnBps, rated: rated };
				c._upBps = rated ? Math.round(initUpBps) : 0;
				c._dnBps = rated ? Math.round(initDnBps) : 0;
				continue;
			}
			var dt = (ts - e.ts) / 1000;
			if (dt >= 0.45) {
				var instUp = Math.max(0, up - e.up) / dt;
				var instDn = Math.max(0, dn - e.dn) / dt;
				e.upBps = e.rated ? (0.5 * instUp + 0.5 * e.upBps) : instUp;
				e.dnBps = e.rated ? (0.5 * instDn + 0.5 * e.dnBps) : instDn;
				e.rated = true;
				e.up = up;
				e.dn = dn;
				e.ts = ts;
			}
			c._upBps = e.rated ? Math.round(e.upBps) : 0;
			c._dnBps = e.rated ? Math.round(e.dnBps) : 0;
		}
		Object.keys(pwConnSpeedMap).forEach(function(k) {
			if (!seen[k]) delete pwConnSpeedMap[k];
		});
	}

	function pwFmtSpeedShort(bps) {
		bps = Number(bps) || 0;
		if (bps < 512) return "";
		return pwFmtBytes(bps) + "/s";
	}

	function pwPad2(n) {
		return n < 10 ? ("0" + n) : String(n);
	}

	function pwFmtClock(ms) {
		if (!ms || ms <= 0) return "-";
		var d = new Date(ms);
		if (isNaN(d.getTime())) return "-";
		return pwPad2(d.getHours()) + ":" + pwPad2(d.getMinutes()) + ":" + pwPad2(d.getSeconds());
	}

	function pwFmtFullDateTime(ms) {
		if (!ms || ms <= 0) return "";
		var d = new Date(ms);
		if (isNaN(d.getTime())) return "";
		return d.getFullYear() + "-" + pwPad2(d.getMonth() + 1) + "-" + pwPad2(d.getDate()) + " " + pwFmtClock(ms);
	}

	function pwFmtAge(ageSec) {
		if (ageSec < 3) return "" + _kwlT("Just now") + "";
		if (ageSec < 60) return ageSec + " " + _kwlT("sec ago") + "";
		if (ageSec < 3600) return Math.floor(ageSec / 60) + " " + _kwlT("min ago") + "";
		return Math.floor(ageSec / 3600) + " " + _kwlT("hr ago") + "";
	}

	function pwSyncSortIndicators() {
		var tEl = document.getElementById("pw_sort_ind_time");
		var bEl = document.getElementById("pw_sort_ind_traffic");
		var sEl = document.getElementById("pw_sort_ind_speed");
		if (tEl) tEl.textContent = (pwConnSortKey === "time") ? (pwConnSortDesc ? "▼" : "▲") : "";
		if (bEl) bEl.textContent = (pwConnSortKey === "traffic") ? (pwConnSortDesc ? "▼" : "▲") : "";
		if (sEl) sEl.textContent = (pwConnSortKey === "speed") ? (pwConnSortDesc ? "▼" : "▲") : "";
	}

	window.pwToggleConnSort = function(key) {
		if (pwConnSortKey === key) {
			pwConnSortDesc = !pwConnSortDesc;
		} else {
			pwConnSortKey = key;
			pwConnSortDesc = true;
		}
		pwSyncSortIndicators();
		pwRenderConnections();
	};

	function pwTrackConnectionAccessTimes(list, srvNowMs) {
		var maxStart = srvNowMs || 0;
		for (var i = 0; i < list.length; i++) {
			var r = list[i];
			var sms = (typeof r.start_ms === "number" && r.start_ms > 0) ? r.start_ms : (Date.parse(r.start || "") || 0);
			r._parsed_start_ms = sms;
			if (sms > maxStart) maxStart = sms;
		}
		var refNow = maxStart > 0 ? maxStart : Date.now();
		pwServerRefNowMs = refNow;
		var nextMap = {};
		for (var j = 0; j < list.length; j++) {
			var c = list[j];
			var cid = c.id || (c.src_ip + "|" + c.dst + "|" + c.proto + "|" + (c.start || j));
			var baseMs = c._parsed_start_ms > 0 ? c._parsed_start_ms : refNow;
			var up = Number(c.upload) || 0;
			var down = Number(c.download) || 0;
			var prev = pwConnAccessMap[cid];
			if (!pwConnTrackerSeeded || !prev) {
				nextMap[cid] = {
					up: up,
					down: down,
					idleTicks: 0,
					startMs: baseMs,
					accessMs: baseMs
				};
			} else {
				var delta = Math.max(0, down - prev.down) + Math.max(0, up - prev.up);
				var accMs = prev.accessMs || baseMs;
				var idle = prev.idleTicks || 0;
				if (delta >= 1024) {
					if (idle >= 1 && refNow > accMs) {
						accMs = refNow;
					}
					idle = 0;
				} else {
					idle = idle + 1;
				}
				nextMap[cid] = {
					up: up,
					down: down,
					idleTicks: idle,
					startMs: prev.startMs || baseMs,
					accessMs: accMs
				};
			}
			c._start_ms = nextMap[cid].startMs;
			c._access_ms = nextMap[cid].accessMs;
		}
		pwConnAccessMap = nextMap;
		pwConnTrackerSeeded = true;
	}

	function pwSyncCaptureDirectUI() {
		var btn = document.getElementById("pw_capture_direct_btn");
		var banner = document.getElementById("pw_capture_banner");
		if (btn) {
			if (!pwCanCaptureDirect || pwConnBackend !== "clash_api") {
				btn.style.display = "none";
			} else {
				btn.style.display = "inline-flex";
				btn.disabled = pwCaptureBusy;
				if (pwCaptureDirectOn) {
					btn.className = "pw-bare-btn pw-pill pw-cap-pill is-on";
					btn.innerHTML = '<span class="pw-cap-dot"></span><span>' + _kwlT("Capturing Direct") + '</span>';
				} else {
					btn.className = "pw-bare-btn pw-pill pw-pill-slate pw-cap-pill";
					btn.innerHTML = '<span>👁 ' + _kwlT("Capture Direct") + '</span>';
				}
			}
		}
		if (banner) {
			banner.style.display = (pwCanCaptureDirect && pwCaptureDirectOn && pwConnBackend === "clash_api") ? "flex" : "none";
		}
	}

	window.pwToggleCaptureDirect = function(forceState) {
		if (pwCaptureBusy) return;
		var targetOn = (typeof forceState === "boolean") ? forceState : !pwCaptureDirectOn;
		pwCaptureBusy = true;
		pwSyncCaptureDirectUI();
		XHR.get('' + __KWL_C_log_log_0.V.url_connections_capture + '', { enable: targetOn ? "1" : "0" }, function(x, res) {
			pwCaptureBusy = false;
			if (x && x.status === 200 && res && res.ok) {
				pwCaptureDirectOn = !!res.capture_direct;
				if (typeof res.can_capture_direct === "boolean") pwCanCaptureDirect = res.can_capture_direct;
				if (pwCaptureDirectOn) {
					if (pwConnVerdictFilter === "proxy") {
						pwSetConnVerdictFilter("all");
					}
					if (pwConnPaused) {
						pwConnPaused = false;
						var pBtn = document.getElementById("pw_conn_pause_btn");
						if (pBtn) pBtn.value = "" + _kwlT("Pause") + "";
					}
					pwShowPinToast("" + _kwlT("Direct domain capture enabled (refresh target webpage or app to inspect)") + "", "");
				} else {
					pwShowPinToast("" + _kwlT("Restored mainland IP kernel direct acceleration") + "", "");
				}
			}
			pwSyncCaptureDirectUI();
			pwRenderConnections();
			if (!pwConnPaused) pwFetchConnections();
		});
	};

	window.pwSetConnVerdictFilter = function(mode) {
		pwConnVerdictFilter = mode || "all";
		var wrap = document.getElementById("pw_conn_verdict_pills");
		if (wrap) {
			wrap.querySelectorAll("button[data-vf]").forEach(function(b) {
				var active = b.getAttribute("data-vf") === pwConnVerdictFilter;
				b.className = "pw-bare-btn pw-pill " + (active ? "pw-pill-blue" : "pw-pill-slate");
			});
		}
		pwRenderConnections();
	};

	function pwRenderConnections() {
		var tbody = document.getElementById("pw_conn_tbody");
		if (!tbody) return;
		if (pwConnBackend === "unavailable") {
			pwFilteredRows = [];
			tbody.innerHTML = '<tr class="tr"><td class="td" colspan="8" style="text-align:center;padding:18px;opacity:0.75;">' + _kwlT("Live proxy connection inspection requires Sing-Box with Clash API enabled.") + '</td></tr>';
			return;
		}
		var cInp = document.getElementById("pw_conn_filter_inp");
		var rawKw = (cInp?.value || "").trim();
		var kw = rawKw.toLowerCase();
		var connRe = null;
		var connReErr = "";
		if (rawKw && typeof window.pwBuildSmartRegExp === "function") {
			var smartCRx = window.pwBuildSmartRegExp(rawKw, pwConnRegexOn);
			if (smartCRx && smartCRx.isRegex && smartCRx.re) {
				connRe = smartCRx.re;
				if (smartCRx.fallbackLiteral) connReErr = smartCRx.hint || "Literal fallback";
			}
		} else if (pwConnRegexOn && rawKw) {
			var cRx = window.pwCompileSafeRegex ? window.pwCompileSafeRegex(rawKw) : { ok: false, re: null, error: "Regex unavailable" };
			if (cRx.ok) connRe = cRx.re;
			else connReErr = cRx.error || "Invalid regex";
		}
		if (cInp) {
			cInp.classList.toggle("pw-regex-invalid", !!connReErr);
			cInp.title = connReErr
				? ("" + _kwlT("Invalid regular expression") + ": " + connReErr)
				: (window.pwDecodePcdata || String)("" + _kwlT("Supports multiple space-separated words, 'exact phrases', and -word to exclude noise") + "");
		}
		var rows = (pwConnVerdictFilter === "closed") ? pwClosedConnRing.slice() : pwConnCache.slice();
		if (pwConnVerdictFilter === "proxy") {
			rows = rows.filter(function(r) { return (r.verdict || "proxy") === "proxy"; });
		} else if (pwConnVerdictFilter === "direct") {
			rows = rows.filter(function(r) { return r.verdict === "direct"; });
		}
		if (pwConnRegionFilter && pwConnRegionFilter !== "all") {
			rows = rows.filter(function(r) {
				var rg = r.dst_region || "";
				if (pwConnRegionFilter === "Global") {
					return rg !== "" && rg !== "CN" && rg !== "LAN";
				}
				return rg === pwConnRegionFilter;
			});
		}
		if (pwFacetDeviceIp) {
			rows = rows.filter(function(r) { return (r.src_ip || "") === pwFacetDeviceIp; });
		}
		if (pwFacetHost) {
			rows = rows.filter(function(r) {
				var rh = pwExtractCleanHost(r.host || r.dst || r.dip || "").toLowerCase();
				var hit = (rh === pwFacetHost || (rh.length > pwFacetHost.length && rh.slice(-(pwFacetHost.length + 1)) === ("." + pwFacetHost)));
				return pwFacetHostExclude ? !hit : hit;
			});
		}
		if (pwFacetRule) {
			rows = rows.filter(function(r) {
				var rl = String(r.step_label || r.rule || "Final").trim() || "Final";
				return rl === pwFacetRule;
			});
		}
		if (rawKw) {
			if (connRe) {
				rows = rows.filter(function(r) {
					var tStr = pwFmtClock(r._access_ms || r.start_ms || 0);
					var hay = tStr + " " + (r.proto || "") + " " + (r.inbound || "") + " " + (r.src_ip || "") + " " + (r.src_name || "") + " " + (r.dst || "") + " " + (r.dip || "") + " " + (r.step_label || "") + " " + (r.rule || "") + " " + (r.chains_full || r.outbound || "");
					return window.pwTestSafeRegex ? window.pwTestSafeRegex(connRe, hay) : connRe.test(hay.slice(0, 512));
				});
			} else {
				var qTerms = pwParseConnQuery(kw);
				if (qTerms.length > 0) {
					rows = rows.filter(function(r) {
						var tStr = pwFmtClock(r._access_ms || r.start_ms || 0);
						var hay = (tStr + " " + (r.proto || "") + " " + (r.inbound || "") + " " + (r.src_ip || "") + " " + (r.src_name || "") + " " + (r.dst || "") + " " + (r.dip || "") + " " + (r.step_label || "") + " " + (r.rule || "") + " " + (r.chains_full || r.outbound || "")).toLowerCase();
						for (var ti = 0; ti < qTerms.length; ti++) {
							var qt = qTerms[ti];
							var hit = hay.indexOf(qt.text) !== -1;
							if (qt.not ? hit : !hit) return false;
						}
						return true;
					});
				}
			}
		}
		rows.sort(function(a, b) {
			var ta = a._access_ms || a.start_ms || 0;
			var tb = b._access_ms || b.start_ms || 0;
			var ba = (Number(a.download) || 0) + (Number(a.upload) || 0);
			var bb = (Number(b.download) || 0) + (Number(b.upload) || 0);
			var sa = (Number(a._dnBps) || 0) + (Number(a._upBps) || 0);
			var sb = (Number(b._dnBps) || 0) + (Number(b._upBps) || 0);
			if (pwConnSortKey === "speed") {
				if (sa !== sb) return pwConnSortDesc ? (sb - sa) : (sa - sb);
				if (ba !== bb) return bb - ba;
				if (ta !== tb) return tb - ta;
			} else if (pwConnSortKey === "traffic") {
				if (ba !== bb) return pwConnSortDesc ? (bb - ba) : (ba - bb);
				if (ta !== tb) return tb - ta;
			} else {
				if (ta !== tb) return pwConnSortDesc ? (tb - ta) : (ta - tb);
				if (ba !== bb) return bb - ba;
			}
			return String(b.id || "").localeCompare(String(a.id || ""));
		});
		pwIsScopedConnFilterActive = !!(
			rawKw
			|| (pwConnVerdictFilter && pwConnVerdictFilter !== "all" && pwConnVerdictFilter !== "closed")
			|| (pwConnRegionFilter && pwConnRegionFilter !== "all")
			|| pwFacetDeviceIp
			|| pwFacetHost
			|| pwFacetRule
		);
		pwScopedMatchedConnIds = [];
		if (pwConnVerdictFilter !== "closed") {
			for (var mi = 0; mi < rows.length; mi++) {
				if (rows[mi] && rows[mi].id) pwScopedMatchedConnIds.push(String(rows[mi].id));
			}
		}
		var closeBtnEl = document.getElementById("pw_conn_closeall_btn");
		if (closeBtnEl) {
			if (!pwConnCanClose || pwConnVerdictFilter === "closed") {
				closeBtnEl.style.display = "none";
			} else {
				closeBtnEl.style.display = "";
				if (pwIsScopedConnFilterActive) {
					closeBtnEl.value = "" + _kwlT("Close Filtered") + " (" + pwScopedMatchedConnIds.length + ")";
					closeBtnEl.disabled = (pwScopedMatchedConnIds.length === 0);
					closeBtnEl.title = "" + _kwlT("Close only connections matching the active filter without affecting other LAN devices") + "";
				} else {
					closeBtnEl.value = "" + _kwlT("Close All") + "";
					closeBtnEl.disabled = false;
					closeBtnEl.title = "";
				}
			}
		}
		if (pwCollapseConnOn && rows.length > 1) {
			var folded = [];
			for (var fi = 0; fi < rows.length; fi++) {
				var cur = rows[fi];
				var rKey = [cur.src_ip || "", cur.host || cur.dip || cur.dst || "", cur.proto || "", cur.verdict || "", cur.outbound || ""].join("|");
				var prev = folded.length ? folded[folded.length - 1] : null;
				if (prev && prev._repeatKey === rKey) {
					prev._repeatCount = (prev._repeatCount || 1) + 1;
					prev.download = (Number(prev.download) || 0) + (Number(cur.download) || 0);
					prev.upload = (Number(prev.upload) || 0) + (Number(cur.upload) || 0);
					prev._dnBps = (Number(prev._dnBps) || 0) + (Number(cur._dnBps) || 0);
					prev._upBps = (Number(prev._upBps) || 0) + (Number(cur._upBps) || 0);
				} else {
					var copy = Object.assign({}, cur);
					copy._repeatKey = rKey;
					copy._repeatCount = 1;
					folded.push(copy);
				}
			}
			rows = folded;
		}
		pwFilteredRows = rows;
		if (!rows.length) {
			if (!kw && pwConnVerdictFilter === "direct" && pwCanCaptureDirect && !pwCaptureDirectOn) {
				tbody.innerHTML = '<tr class="tr"><td class="td" colspan="8" style="text-align:center;padding:20px 14px;">'
					+ '<div class="pw-cap-empty">'
					+ '<div style="font-weight:700;font-size:13px;">⚡ ' + _kwlT("Mainland IP Kernel Acceleration is active") + '</div>'
					+ '<div style="font-size:12px;opacity:0.76;">' + _kwlT("Domestic direct traffic forwards directly in the firewall kernel for hardware offload and zero CPU overhead, bypassing Sing-Box by default.") + '</div>'
					+ '<div style="margin-top:4px;"><button type="button" class="btn cbi-button cbi-button-action" style="margin:0 !important;" onclick="pwToggleCaptureDirect(true)">👁 ' + _kwlT("Temporarily Capture Direct Domains") + '</button></div>'
					+ '</div></td></tr>';
				return;
			}
			if (!kw && pwCaptureDirectOn && (pwConnVerdictFilter === "direct" || pwConnVerdictFilter === "all")) {
				tbody.innerHTML = '<tr class="tr"><td class="td" colspan="8" style="text-align:center;padding:20px 14px;">'
					+ '<div class="pw-cap-empty">'
					+ '<div style="font-weight:700;font-size:13px;display:inline-flex;align-items:center;gap:6px;"><span class="pw-cap-dot" style="color:#16a34a;"></span><span>' + _kwlT("Waiting for new direct connections...") + '</span></div>'
					+ '<div style="font-size:12px;opacity:0.76;">' + _kwlT("Refresh the target webpage or reopen the app on your device; newly initiated direct domains will appear here immediately.") + '</div>'
					+ '</div></td></tr>';
				return;
			}
			tbody.innerHTML = '<tr class="tr"><td class="td" colspan="8" style="text-align:center;padding:18px;opacity:0.7;">' + _kwlT("No active connections matched.") + '</td></tr>';
			return;
		}
		var refNow = pwServerRefNowMs > 0 ? pwServerRefNowMs : Date.now();
		var html = "";
		var renderOrder = [];
		if (pwTreeByDeviceOn && rows.length > 0) {
			var devGroups = {};
			var devList = [];
			for (var gi = 0; gi < rows.length; gi++) {
				var gr = rows[gi];
				var dk = gr.src_ip || "unknown";
				var dg = devGroups[dk];
				if (!dg) {
					dg = { key: dk, name: gr.src_name || "", ip: gr.src_ip || "-", items: [], dl: 0, ul: 0, dnBps: 0, upBps: 0, count: 0 };
					devGroups[dk] = dg;
					devList.push(dg);
				}
				dg.items.push({ row: gr, flatIdx: gi });
				dg.count += (gr._repeatCount || 1);
				dg.dl += (Number(gr.download) || 0);
				dg.ul += (Number(gr.upload) || 0);
				dg.dnBps += (Number(gr._dnBps) || 0);
				dg.upBps += (Number(gr._upBps) || 0);
			}
			devList.sort(function(a, b) {
				if (pwConnSortKey === "speed") return ((b.dnBps + b.upBps) - (a.dnBps + a.upBps)) || ((b.dl + b.ul) - (a.dl + a.ul));
				return ((b.dl + b.ul) - (a.dl + a.ul)) || (b.count - a.count);
			});
			if (Object.keys(pwExpandedTreeDevices).length === 0 && devList.length > 0) {
				pwExpandedTreeDevices[devList[0].key] = true;
			}
			devList.forEach(function(dg) {
				var open = !!pwExpandedTreeDevices[dg.key];
				var dTitle = dg.name ? (dg.name + " (" + dg.ip + ")") : dg.ip;
				var spdSummary = [];
				if (pwFmtSpeedShort(dg.dnBps)) spdSummary.push("↓ " + pwFmtSpeedShort(dg.dnBps));
				if (pwFmtSpeedShort(dg.upBps)) spdSummary.push("↑ " + pwFmtSpeedShort(dg.upBps));
				html += '<tr class="tr cbi-section-table-row" style="cursor:pointer;background:rgba(37,99,235,0.06);font-weight:600;" data-dk="' + pwEsc(dg.key) + '" onclick="pwToggleTreeDeviceExpand(this.getAttribute(&quot;data-dk&quot;), event)">'
					+ '<td class="td" colspan="6" style="text-align:left;padding:7px 10px;">'
					+ '<span style="display:inline-block;width:14px;">' + (open ? "▾" : "▸") + '</span> 📱 <b>' + pwEsc(dTitle) + '</b> '
					+ '<span class="pw-pill pw-pill-blue" style="font-size:11px;margin-left:6px;">' + dg.count + ' ' + _kwlT("Conns") + '</span>'
					+ (spdSummary.length ? (' <span class="pw-pill pw-pill-green" style="font-size:11px;">' + pwEsc(spdSummary.join(" · ")) + '</span>') : '')
					+ '</td>'
					+ '<td class="td" style="white-space:nowrap;font-variant-numeric:tabular-nums;font-size:11.5px;">↓ ' + pwFmtBytes(dg.dl) + ' · ↑ ' + pwFmtBytes(dg.ul) + '</td>'
					+ '<td class="td" style="text-align:right;"><button type="button" class="pw-bare-btn pw-pill pw-pill-slate" style="font-size:11px;cursor:pointer;" data-sip="' + pwEsc(dg.ip) + '" data-slbl="' + pwEsc(dTitle) + '" onclick="event.stopPropagation();pwToggleDeviceFacet(this.getAttribute(&quot;data-sip&quot;), this.getAttribute(&quot;data-slbl&quot;))">🔍 ' + _kwlT("Focus") + '</button></td></tr>';
				if (open) {
					dg.items.forEach(function(it) { renderOrder.push(it); });
				}
			});
		} else {
			for (var ri = 0; ri < rows.length; ri++) renderOrder.push({ row: rows[ri], flatIdx: ri });
		}
		for (var oi = 0; oi < renderOrder.length; oi++) {
			var i = renderOrder[oi].flatIdx;
			var r = renderOrder[oi].row;
			var accMs = r._closed_at_ms || r._access_ms || r.start_ms || 0;
			var initMs = r._start_ms || r.start_ms || accMs;
			var ageSec = accMs > 0 ? Math.max(0, Math.floor((refNow - accMs) / 1000)) : 0;
			var isFresh = (!r._is_closed && accMs > 0 && ageSec < 5);
			var isReused = (!r._is_closed && accMs > 0 && initMs > 0 && (accMs - initMs) >= 2500);
			var clockTxt = pwFmtClock(accMs);
			var fullTip = pwFmtFullDateTime(accMs);
			if (isReused) {
				fullTip += " (" + _kwlT("Opened at") + ": " + pwFmtClock(initMs) + ")";
			}
			var subAge = r._is_closed
				? ("" + _kwlT("Closed") + " · " + ((r._lifetime_ms || 0) < 1000 ? ((r._lifetime_ms || 100) + "ms") : (((r._lifetime_ms || 1000) / 1000).toFixed(1) + "s")))
				: (accMs > 0 ? (pwFmtAge(ageSec) + (isReused ? " · " + _kwlT("Reused") + "" : "")) : "");
			var timeHtml = '<span class="pw-conn-time-wrap"><span style="font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-variant-numeric:tabular-nums;font-weight:600;white-space:nowrap;" title="' + pwEsc(fullTip) + '">'
				+ (isFresh ? '<span class="pw-time-fresh"></span>' : '') + pwEsc(clockTxt) + '</span>'
				+ (subAge ? ('<div class="pw-conn-time-sub" style="font-size:11px;opacity:0.68;white-space:nowrap;">' + pwEsc(subAge) + '</div>') : '') + '</span>';
			var devFullLbl = r.src_name ? (r.src_name + " (" + (r.src_ip || "") + ")") : (r.src_ip || "");
			var srcInner = r.src_name ? ('<b>' + pwEsc(r.src_name) + '</b><div class="pw-conn-src-sub" style="font-size:11px;opacity:0.7;font-weight:400;">' + pwEsc(r.src_ip) + '</div>') : pwEsc(r.src_ip || "-");
			var srcHtml = r.src_ip ? ('<span class="pw-cell-filter-hit" title="' + _kwlT("Click to filter by this device") + '" data-sip="' + pwEsc(r.src_ip) + '" data-slbl="' + pwEsc(devFullLbl) + '" onclick="pwToggleDeviceFacet(this.getAttribute(&quot;data-sip&quot;), this.getAttribute(&quot;data-slbl&quot;))">' + srcInner + '</span>') : srcInner;
			var repBadge = (r._repeatCount && r._repeatCount > 1) ? (' <span class="pw-pill pw-pill-amber" style="font-size:10.5px;padding:0 6px;">×' + r._repeatCount + '</span>') : '';
			var cleanRowHost = pwExtractCleanHost(r.host || r.dst || r.dip || "");
			var idnInfo = pwFormatIdnHostDisplay(r.dst || "");
			var dispDstTxt = idnInfo.decoded ? (idnInfo.decoded + " (" + idnInfo.raw + ")") : (r.dst || "");
			var dstInner = cleanRowHost ? ('<span class="pw-cell-filter-hit" title="' + pwEsc((r.dst || "") + " — " + _kwlT("Click to focus this domain (Shift+Click to hide)") + "") + '" data-h="' + pwEsc(cleanRowHost) + '" onclick="pwToggleHostFacet(this.getAttribute(&quot;data-h&quot;), event.shiftKey)">' + pwEsc(dispDstTxt) + '</span>') : pwEsc(dispDstTxt);
			var regPill = (r.dst_region && r.dst_region !== "FakeIP") ? (' <span class="pw-pill pw-pill-slate" style="font-size:10px;padding:0 5px;cursor:pointer;" data-rf="' + pwEsc(r.dst_region) + '" onclick="event.stopPropagation();pwSetConnRegionFilter(this.getAttribute(&quot;data-rf&quot;))">' + pwEsc(r.dst_region) + '</span>') : '';
			var dstHtml = '<div class="pw-conn-dst">' + dstInner + repBadge + regPill + '</div>';
			if (r.dip && r.dst.indexOf(r.dip) === -1) {
				dstHtml += '<div class="pw-conn-dip-sub" style="font-size:11px;opacity:0.66;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;">' + pwEsc(r.dip) + '</div>';
			}
			var diagTarget = pwExtractCleanHost(r.host || r.dip || r.dst || "");
			var actBtns = '<div style="display:inline-flex;align-items:center;gap:4px;white-space:nowrap;">';
			if (diagTarget) {
				actBtns += '<button type="button" class="btn cbi-button cbi-button-neutral pw-conn-act-btn" title="' + _kwlT("Diagnose with this connection's device, protocol & port") + '" data-dt="' + pwEsc(diagTarget) + '" data-proto="' + pwEsc(r.proto || "") + '" data-dport="' + pwEsc(r.dport || "") + '" data-sip="' + pwEsc(r.src_ip || "") + '" data-sname="' + pwEsc(r.src_name || "") + '" onclick="pwJumpDiagConnBtn(this, event)">' + _kwlT("Diagnose") + '</button>';
				actBtns += '<button type="button" class="btn cbi-button cbi-button-action pw-conn-act-btn" onclick="pwOpenConnPinMenu(this, ' + i + ', event)">' + _kwlT("Pin Rule") + '</button>';
			}
			if (pwConnCanClose && r.id) {
				actBtns += '<button type="button" class="btn cbi-button cbi-button-remove pw-conn-close-btn" data-cid="' + pwEsc(r.id) + '" onclick="pwCloseConnection(this.getAttribute(&quot;data-cid&quot;))" title="' + _kwlT("Disconnect") + '">×</button>';
			}
			actBtns += '</div>';
			var rowKey = String(r._repeatKey || r.id || ("row_" + i));
			var isExp = false;
			var isInsp = (pwInspectorState.open && pwInspectorState.mode === "flow" && pwInspectorState.key === rowKey);
			html += '<tr class="tr cbi-section-table-row pw-conn-main-row' + (isInsp ? ' is-inspected' : '') + ' cbi-rowstyle-' + (i % 2 + 1) + '" data-rk="' + pwEsc(rowKey) + '" title="' + _kwlT("Click row to inspect full connection metadata in workbench panel") + '" onclick="pwToggleConnRowDetail(this.getAttribute(&quot;data-rk&quot;), event)">'
				+ '<td class="td" style="text-align:left;white-space:nowrap;">' + timeHtml + '</td>'
				+ '<td class="td pw-conn-ellipsis" style="text-align:left;" title="' + pwEsc((r.src_name ? (r.src_name + " ") : "") + (r.src_ip || "")) + '">' + srcHtml + '</td>'
				+ '<td class="td" style="text-align:left;">' + dstHtml + '</td>'
				+ '<td class="td"><span class="pw-proto-tag">' + pwEsc(r.proto) + '</span></td>'
				+ '<td class="td pw-conn-ellipsis" style="text-align:left;font-size:12px;" title="' + pwEsc(r.step_label || r.rule || "") + '">' + (r.step_label && r.step_label !== r.rule ? ('<span class="pw-pill pw-pill-slate" style="font-size:11px;max-width:92px;overflow:hidden;text-overflow:ellipsis;">' + pwEsc(r.step_label) + '</span>') : pwEsc(r.rule)) + '</td>'
				+ '<td class="td" style="text-align:left;" title="' + pwEsc(r.chains_full || r.outbound || "") + '">'
				+ (function() {
					var pCls = (r.verdict === "direct" ? "pw-pill-green" : (r.verdict === "block" ? "pw-pill-red" : "pw-pill-blue"));
					var leafTxt = r.outbound_leaf || r.outbound || "-";
					var grpTxt = (r.outbound_group && r.outbound_group !== leafTxt) ? r.outbound_group : "";
					var shortLeaf = window.pwMidEllipsis ? window.pwMidEllipsis(leafTxt, 20, 12, 6) : leafTxt;
					var outCell = '<span class="pw-pill ' + pCls + '" style="font-size:11px;max-width:142px;overflow:hidden;text-overflow:ellipsis;">' + pwEsc(shortLeaf) + '</span>';
					if (grpTxt) {
						var shortGrp = window.pwMidEllipsis ? window.pwMidEllipsis(grpTxt, 18, 11, 5) : grpTxt;
						outCell += '<div class="pw-conn-out-sub" style="font-size:10.5px;opacity:0.68;margin-top:1px;white-space:nowrap;">via ' + pwEsc(shortGrp) + '</div>';
					}
					return outCell;
				})() + '</td>'
				+ '<td class="td" style="white-space:nowrap;font-variant-numeric:tabular-nums;line-height:1.32;font-size:11.5px;"><div>↓ ' + pwFmtBytes(r.download) + (pwFmtSpeedShort(r._dnBps) ? (' <span class="pw-text-ok" style="font-size:10.5px;font-weight:600;">(' + pwFmtSpeedShort(r._dnBps) + ')</span>') : '') + '</div><div style="opacity:0.75;">↑ ' + pwFmtBytes(r.upload) + (pwFmtSpeedShort(r._upBps) ? (' <span style="font-size:10.5px;">(' + pwFmtSpeedShort(r._upBps) + ')</span>') : '') + '</div></td>'
				+ '<td class="td" style="text-align:right;white-space:nowrap;" onmouseenter="pwConnActionHover=true" onmouseleave="pwConnActionHover=false">' + actBtns + '</td></tr>';
			if (isExp) {
				var sniffHost = (r.host && r.host !== r.dip) ? r.host : (cleanRowHost && cleanRowHost !== r.dip ? cleanRowHost : "-");
				var dipPort = (r.dip || "-") + (r.dport ? (":" + r.dport) : "");
				var srcEp = (r.src_ip || "-") + (r.sport ? (":" + r.sport) : "") + (r.src_mac ? (" (" + r.src_mac + ")") : "");
				var inbProto = (r.inbound ? (r.inbound + " · ") : "") + (r.proto || "TCP");
				var openedFull = initMs > 0 ? (pwFmtFullDateTime(initMs) + " (" + pwFmtAge(Math.max(0, Math.floor((refNow - initMs) / 1000))) + ")") : "-";
				var dBtns = '';
				var dipStr = String(r.dip || "");
				var dipKind = pwClassifyTargetIpKind(dipStr);
				var isFakeDip = (dipKind === "fakeip");
				var verifyTarget = (sniffHost && sniffHost !== "-") ? sniffHost : (r.dip || "");
				if (verifyTarget && verifyTarget !== "-") {
					dBtns += '<button type="button" class="btn cbi-button cbi-button-action" style="margin:0 !important;padding:1px 9px;font-size:11.5px;" data-vt="' + pwEsc(verifyTarget) + '" data-proto="' + pwEsc(r.proto || "") + '" data-dport="' + pwEsc(r.dport || "") + '" data-sip="' + pwEsc(r.src_ip || "") + '" data-sname="' + pwEsc(r.src_name || "") + '" data-verd="' + pwEsc(r.verdict || "") + '" data-out="' + pwEsc(r.outbound_leaf || r.outbound || "") + '" onclick="pwVerifyConnRouteInline(this)">🔍 ' + _kwlT("Verify Current Shunt Rule") + '</button>';
					dBtns += '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:1px 9px;font-size:11.5px;" data-dt="' + pwEsc(verifyTarget) + '" data-proto="' + pwEsc(r.proto || "") + '" data-dport="' + pwEsc(r.dport || "") + '" data-sip="' + pwEsc(r.src_ip || "") + '" data-sname="' + pwEsc(r.src_name || "") + '" onclick="pwJumpDiagConnBtn(this, event)">🧭 ' + _kwlT("Full Waterfall Diagnosis") + '</button>';
					dBtns += '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:1px 9px;font-size:11.5px;" data-st="' + pwEsc(verifyTarget) + '" onclick="pwJumpSrsTarget(this.getAttribute(&quot;data-st&quot;), event)">📦 ' + _kwlT("Lookup Rule-Sets") + '</button>';
				}
				if (sniffHost && sniffHost !== "-") {
					dBtns += '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:1px 8px;font-size:11.5px;" data-cp="' + pwEsc(sniffHost) + '" onclick="pwCopyConnMeta(this.getAttribute(&quot;data-cp&quot;))">📋 ' + _kwlT("Copy Domain") + '</button>';
				}
				if (r.dip) {
					dBtns += '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:1px 8px;font-size:11.5px;" data-cp="' + pwEsc(r.dip) + '" onclick="pwCopyConnMeta(this.getAttribute(&quot;data-cp&quot;))">📋 ' + _kwlT("Copy Target IP") + '</button>';
					if (!isFakeDip && dipKind !== "private" && dipKind !== "cgnat" && sniffHost && sniffHost !== "-") {
						dBtns += '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:1px 8px;font-size:11.5px;" data-dt="' + pwEsc(r.dip) + '" data-proto="' + pwEsc(r.proto || "") + '" data-dport="' + pwEsc(r.dport || "") + '" data-sip="' + pwEsc(r.src_ip || "") + '" data-sname="' + pwEsc(r.src_name || "") + '" data-iponly="1" onclick="pwJumpDiagConnBtn(this, event)">🌐 ' + _kwlT("Diagnose Target IP") + '</button>';
					}
				}
				var step2Mode = (sniffHost && sniffHost !== "-") ? (isFakeDip ? "" + _kwlT("FakeIP + Sniffed Host") + "" : "" + _kwlT("TLS/HTTP Sniffed Host") + "") : "" + _kwlT("Direct IP Target (No SNI)") + "";
				var step2Main = (sniffHost && sniffHost !== "-") ? sniffHost : dipPort;
				var step2Sub = (sniffHost && sniffHost !== "-") ? ("IP: " + dipPort) : ("" + _kwlT("Port") + ": " + (r.dport || "-"));
				var matchedRuleTxt = (r.step_label && r.step_label !== r.rule) ? (r.step_label + " · " + r.rule) : (r.rule || "final");
				var verdBadgeCls = (r.verdict === "direct" ? "pw-pill-green" : (r.verdict === "block" ? "pw-pill-red" : "pw-pill-blue"));
				var verdLbl = (r.verdict === "direct" ? "" + _kwlT("Direct") + "" : (r.verdict === "block" ? "" + _kwlT("Block") + "" : "" + _kwlT("Proxy") + ""));
				var lifecycleHtml = '<div class="pw-cd-lifecycle">'
					+ '<div class="pw-cd-step"><div class="pw-cd-step-hd">① ' + _kwlT("Ingress Capture") + '</div><div class="pw-cd-step-val">' + pwEsc(inbProto) + '</div><div class="pw-cd-step-sub">' + pwEsc((r.src_name ? (r.src_name + " · ") : "") + (r.src_ip || "-")) + '</div></div>'
					+ '<div class="pw-cd-step"><div class="pw-cd-step-hd">② ' + _kwlT("DNS & Sniffing") + '</div><div class="pw-cd-step-val">' + pwEsc(step2Main) + '</div><div class="pw-cd-step-sub">' + pwEsc(step2Mode + " · " + step2Sub) + '</div></div>'
					+ '<div class="pw-cd-step"><div class="pw-cd-step-hd">③ ' + _kwlT("Rule Decision") + '</div><div class="pw-cd-step-val">' + pwEsc(matchedRuleTxt) + '</div><div class="pw-cd-step-sub">' + _kwlT("Opened") + ': ' + pwEsc(openedFull) + '</div></div>'
					+ '<div class="pw-cd-step"><div class="pw-cd-step-hd">④ ' + _kwlT("Egress Outbound") + ' <span class="pw-pill ' + verdBadgeCls + '" style="font-size:10px;padding:0 5px;">' + verdLbl + '</span></div><div class="pw-cd-step-val">' + pwEsc(r.chains_full || r.outbound || "-") + '</div><div class="pw-cd-step-sub">↓ ' + pwFmtBytes(r.download) + ' · ↑ ' + pwFmtBytes(r.upload) + '</div></div>'
					+ '</div>';
				html += '<tr class="tr pw-conn-detail-row"><td class="td" colspan="8">'
					+ lifecycleHtml
					+ '<div class="pw-cd-grid">'
					+ '<div class="pw-cd-kv"><span class="pw-cd-k">' + _kwlT("Inbound / Listener") + '</span><span class="pw-cd-v">' + pwEsc(inbProto) + '</span></div>'
					+ '<div class="pw-cd-kv"><span class="pw-cd-k">' + _kwlT("Source Endpoint") + '</span><span class="pw-cd-v">' + pwEsc((r.src_name ? (r.src_name + " · ") : "") + srcEp) + '</span></div>'
					+ '<div class="pw-cd-kv"><span class="pw-cd-k">' + _kwlT("Sniffed Domain") + '</span><span class="pw-cd-v">' + pwEsc(sniffHost) + '</span></div>'
					+ '<div class="pw-cd-kv"><span class="pw-cd-k">' + _kwlT("Target IP:Port") + '</span><span class="pw-cd-v">' + pwEsc(dipPort) + (isFakeDip ? ' <span class="pw-pill pw-pill-amber" style="font-size:10px;padding:0 5px;" title="' + pwEsc(_kwlT("Virtual FakeIP placeholder mapped inside Sing-Box; not a real public server IP")) + '">FakeIP</span>' : (dipKind ? ' <span class="pw-pill pw-pill-slate" style="font-size:10px;padding:0 5px;">LAN/Overlay</span>' : '')) + '</span></div>'
					+ '<div class="pw-cd-kv"><span class="pw-cd-k">' + _kwlT("Matched Rule") + '</span><span class="pw-cd-v">' + pwEsc(matchedRuleTxt) + '</span></div>'
					+ '<div class="pw-cd-kv"><span class="pw-cd-k">' + _kwlT("Full Routing Chain") + '</span><span class="pw-cd-v">' + pwEsc(r.chains_full || r.outbound || "-") + '</span></div>'
					+ '<div class="pw-cd-kv"><span class="pw-cd-k">' + _kwlT("Opened Time") + '</span><span class="pw-cd-v">' + pwEsc(openedFull) + '</span></div>'
					+ '</div>'
					+ (dBtns ? ('<div class="pw-cd-actions">' + dBtns + '</div><div class="pw-cd-verify-res" style="display:none;margin-top:7px;"></div>') : '')
					+ '</td></tr>';
			}
		}
		tbody.innerHTML = html;
		pwRenderRadarAndInspector(rows, refNow);
	}

	window.pwCloseGroupFlows = function(grpKey) {
		var g = pwRadarGroupsMap[grpKey];
		if (!g || !Array.isArray(g.flowIds) || !g.flowIds.length) return;
		var ids = g.flowIds.slice(0, 120);
		var fd = new FormData();
		fd.append("ids", ids.join(","));
		fetch('' + __KWL_C_log_log_0.V.url_connections_close + '', { method: "POST", body: fd })
			.then(function() {
				if (window.pwToast) window.pwToast("✓ " + _kwlT("Closed selected flow group") + " (" + ids.length + ")", "ok");
				setTimeout(pwFetchConnections, 260);
			});
	};

	function pwRenderRadarAndInspector(rows, refNow) {
		pwEnsureWorkbenchObserver();
		var radarBox = document.getElementById("pw_conn_radar_box");
		var tblScroll = document.getElementById("pw_conn_table_scroll");
		var wb = document.getElementById("pw_conn_workbench");
		var insp = document.getElementById("pw_conn_inspector");

		if (radarBox && tblScroll) {
			if (pwRadarModeOn) {
				tblScroll.style.display = "none";
				radarBox.style.display = "flex";
				pwRadarGroupsMap = {};
				var gList = [];
				var totalBps = 0;
				var totalBytes = 0;
				for (var i = 0; i < rows.length; i++) {
					var r = rows[i];
					var cleanH = pwExtractCleanHost(r.host || r.dst || r.dip || "") || r.dip || r.dst || "unknown";
					var gk = cleanH;
					var gTitle = cleanH;
					var gSub = "";
					if (pwRadarDim === "outbound") {
						gk = r.outbound_leaf || r.outbound || "direct";
						gTitle = gk;
						gSub = r.outbound_group && r.outbound_group !== gk ? ("via " + r.outbound_group) : (r.verdict || "proxy");
					} else if (pwRadarDim === "device") {
						gk = r.src_ip || "unknown";
						gTitle = r.src_name ? (r.src_name + " (" + gk + ")") : gk;
						gSub = r.src_mac || "";
					} else {
						var rootD = pwExtractRootDomain(cleanH);
						gk = (rootD && !/^\d+\.\d+\.\d+\.\d+$/.test(cleanH) && cleanH.indexOf(":") === -1) ? rootD : cleanH;
						gTitle = gk;
						gSub = (r.step_label || r.rule || "final") + " → " + (r.outbound_leaf || r.outbound || "-");
					}
					var dn = Number(r._dnBps) || 0;
					var up = Number(r._upBps) || 0;
					var dlB = Number(r.download) || 0;
					var ulB = Number(r.upload) || 0;
					totalBps += (dn + up);
					totalBytes += (dlB + ulB);
					var g = pwRadarGroupsMap[gk];
					if (!g) {
						g = {
							key: gk, title: gTitle, sub: gSub, verdict: r.verdict || "proxy",
							dnBps: 0, upBps: 0, dl: 0, ul: 0, count: 0,
							sampleRow: r, flows: [], flowIds: []
						};
						pwRadarGroupsMap[gk] = g;
						gList.push(g);
					}
					g.dnBps += dn;
					g.upBps += up;
					g.dl += dlB;
					g.ul += ulB;
					g.count += (r._repeatCount || 1);
					if (g.flows.length < 8) g.flows.push(r);
					if (r.id) g.flowIds.push(String(r.id));
				}
				var useSpeedShare = (totalBps > 0);
				gList.sort(function(a, b) {
					if (useSpeedShare) {
						var ds = (b.dnBps + b.upBps) - (a.dnBps + a.upBps);
						if (ds !== 0) return ds;
					}
					return ((b.dl + b.ul) - (a.dl + a.ul)) || (b.count - a.count);
				});
				if (!gList.length) {
					radarBox.innerHTML = '<div style="text-align:center;padding:18px;opacity:0.72;">' + _kwlT("No active connections matched.") + '</div>';
				} else {
					var cap = 50;
					var rHtml = "";
					var shown = Math.min(cap, gList.length);
					for (var ri = 0; ri < shown; ri++) {
						var grp = gList[ri];
						var metricVal = useSpeedShare ? (grp.dnBps + grp.upBps) : (grp.dl + grp.ul);
						var denom = useSpeedShare ? totalBps : Math.max(1, totalBytes);
						var shareRatio = Math.max(0, Math.min(1, metricVal / denom));
						var sharePct = (shareRatio * 100).toFixed(shareRatio >= 0.1 ? 0 : 1) + "%";
						var vTone = grp.verdict === "direct" ? " is-direct" : (grp.verdict === "block" ? " is-block" : "");
						var isSel = (pwInspectorState.open && pwInspectorState.mode === "group" && pwInspectorState.key === grp.key);
						var spdTxt = (grp.dnBps + grp.upBps) > 0
							? ("↓ " + (pwFmtSpeedShort(grp.dnBps) || "0 B/s") + (grp.upBps > 0 ? (" · ↑ " + pwFmtSpeedShort(grp.upBps)) : ""))
							: ("Σ " + pwFmtBytes(grp.dl + grp.ul));
						rHtml += '<div class="pw-radar-row' + (isSel ? ' is-inspected' : '') + '" data-gk="' + pwEsc(grp.key) + '" onclick="pwSelectRadarGroup(this.getAttribute(\'data-gk\'), event)">'
							+ '<span class="pw-radar-rail' + vTone + '"></span>'
							+ '<div style="min-width:0;">'
							+ '<div style="display:flex;align-items:center;gap:6px;min-width:0;"><b style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap;">' + pwEsc(grp.title) + '</b>'
							+ '<span class="pw-pill pw-pill-slate" style="font-size:10.5px;padding:0 6px;flex-shrink:0;">' + grp.count + ' ' + _kwlT("Conns") + '</span></div>'
							+ '<div style="font-size:11px;opacity:0.7;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;">' + pwEsc(grp.sub) + '</div>'
							+ '</div>'
							+ '<div class="pw-radar-mid" style="min-width:0;">'
							+ '<div style="display:flex;justify-content:space-between;font-size:11px;font-variant-numeric:tabular-nums;">'
							+ '<span>' + pwEsc(spdTxt) + '</span><b style="opacity:0.86;">' + sharePct + '</b></div>'
							+ '<div class="pw-radar-bar-track"><div class="pw-radar-bar-fill' + vTone + '" style="transform:scaleX(' + Math.max(0.02, shareRatio).toFixed(3) + ');"></div></div>'
							+ '</div>'
							+ '<div style="text-align:right;white-space:nowrap;font-size:11px;font-variant-numeric:tabular-nums;opacity:0.82;">↓ ' + pwFmtBytes(grp.dl) + '<br/>↑ ' + pwFmtBytes(grp.ul) + '</div>'
							+ '</div>';
					}
					if (gList.length > cap) {
						rHtml += '<div style="text-align:center;font-size:11.5px;opacity:0.68;padding:6px;">+ ' + (gList.length - cap) + ' ' + _kwlT("additional low-rate groups folded") + '</div>';
					}
					radarBox.innerHTML = rHtml;
				}
			} else {
				radarBox.style.display = "none";
				tblScroll.style.display = "";
			}
		}

		if (!insp || !wb) return;
		if (!pwInspectorState.open || !pwInspectorState.key) {
			insp.style.display = "none";
			wb.classList.remove("has-inspector");
			return;
		}

		if (pwInspectorState.mode === "group") {
			var tg = pwRadarGroupsMap[pwInspectorState.key];
			if (!tg) {
				window.pwCloseConnInspector();
				return;
			}
			wb.classList.add("has-inspector");
			insp.style.display = "block";
			var gSig = "group|" + pwRadarDim + "|" + tg.key;
			if (insp.getAttribute("data-insp-sig") !== gSig) {
				insp.setAttribute("data-insp-sig", gSig);
				var vCls = tg.verdict === "direct" ? "pw-pill-green" : (tg.verdict === "block" ? "pw-pill-red" : "pw-pill-blue");
				var vLbl = tg.verdict === "direct" ? _kwlT("Direct") : (tg.verdict === "block" ? _kwlT("Block") : _kwlT("Proxy"));
				var sr = tg.sampleRow || {};
				var pinTarget = (pwRadarDim === "domain") ? tg.key : pwExtractCleanHost(sr.host || sr.dst || sr.dip || "");
				var actHtml = '<div style="display:flex;flex-wrap:wrap;gap:5px;margin-top:9px;">';
				if (pinTarget) {
					actHtml += '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:2px 8px;font-size:11.5px;" data-dt="' + pwEsc(pinTarget) + '" data-proto="' + pwEsc((sr.proto || "tcp").toLowerCase()) + '" data-dport="' + pwEsc(String(sr.dport || 443)) + '" data-sip="' + pwEsc(sr.src_ip || "") + '">🧭 ' + _kwlT("Diagnose") + '</button>';
					if (pwRadarDim === "domain") {
						actHtml += '<button type="button" class="btn cbi-button cbi-button-apply" style="margin:0 !important;padding:2px 8px;font-size:11.5px;" data-pt="' + pwEsc(pinTarget) + '" onclick="pwExecQuickPin(&quot;domain&quot;,this.getAttribute(&quot;data-pt&quot;),&quot;proxy&quot;,&quot;&quot;,false,&quot;suffix&quot;,false,&quot;&quot;)">🚀 ' + _kwlT("Pin Proxy") + '</button>';
						actHtml += '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:2px 8px;font-size:11.5px;" data-pt="' + pwEsc(pinTarget) + '" onclick="pwExecQuickPin(&quot;domain&quot;,this.getAttribute(&quot;data-pt&quot;),&quot;direct&quot;,&quot;&quot;,false,&quot;suffix&quot;,false,&quot;&quot;)">🏠 ' + _kwlT("Pin Direct") + '</button>';
					}
				}
				if (pwConnCanClose && tg.flowIds.length) {
					actHtml += '<button type="button" class="btn cbi-button cbi-button-remove" style="margin:0 !important;padding:2px 8px;font-size:11.5px;" data-cgk="' + pwEsc(tg.key) + '" onclick="pwCloseGroupFlows(this.getAttribute(\'data-cgk\'))">✕ ' + _kwlT("Close Group") + '</button>';
				}
				actHtml += '</div>';
				insp.innerHTML = '<div style="display:flex;align-items:center;justify-content:space-between;gap:6px;">'
					+ '<div style="min-width:0;display:flex;align-items:center;gap:5px;"><span class="pw-pill ' + vCls + '" style="font-size:10.5px;">' + pwEsc(vLbl) + '</span>'
					+ '<b style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap;">' + pwEsc(tg.title) + '</b></div>'
					+ '<button type="button" class="pw-bare-btn" style="font-size:16px;line-height:1;cursor:pointer;opacity:0.7;" onclick="pwCloseConnInspector()">×</button></div>'
					+ '<div class="pw-insp-metrics">'
					+ '<div class="pw-insp-mcell"><div class="pw-insp-mlbl">' + _kwlT("Live Download") + '</div><div class="pw-insp-mval" data-il="dl">-</div></div>'
					+ '<div class="pw-insp-mcell"><div class="pw-insp-mlbl">' + _kwlT("Live Upload") + '</div><div class="pw-insp-mval" data-il="ul">-</div></div>'
					+ '<div class="pw-insp-mcell"><div class="pw-insp-mlbl">' + _kwlT("Group Traffic") + '</div><div class="pw-insp-mval" data-il="bytes">-</div></div>'
					+ '<div class="pw-insp-mcell"><div class="pw-insp-mlbl">' + _kwlT("Active Flows") + '</div><div class="pw-insp-mval" data-il="cnt">-</div></div>'
					+ '</div>'
					+ '<div style="font-size:11px;font-weight:600;opacity:0.76;margin:6px 0 4px;">' + _kwlT("Top Active Member Flows") + '</div>'
					+ '<div data-il="flows" style="display:flex;flex-direction:column;gap:4px;font-size:11px;"></div>'
					+ actHtml;
			}
			var elDl = insp.querySelector('[data-il="dl"]');
			var elUl = insp.querySelector('[data-il="ul"]');
			var elBy = insp.querySelector('[data-il="bytes"]');
			var elCn = insp.querySelector('[data-il="cnt"]');
			var elFl = insp.querySelector('[data-il="flows"]');
			if (elDl) elDl.textContent = "↓ " + (pwFmtSpeedShort(tg.dnBps) || "0 B/s");
			if (elUl) elUl.textContent = "↑ " + (pwFmtSpeedShort(tg.upBps) || "0 B/s");
			if (elBy) elBy.textContent = pwFmtBytes(tg.dl + tg.ul);
			if (elCn) elCn.textContent = String(tg.count);
			if (elFl) {
				elFl.innerHTML = tg.flows.slice(0, 6).map(function(f) {
					var fDst = pwExtractCleanHost(f.host || f.dst || f.dip || "") || f.dip || "-";
					var fSrc = f.src_name || f.src_ip || "-";
					return '<div style="display:flex;justify-content:space-between;gap:6px;padding:3px 6px;border-radius:5px;background:rgba(127,127,127,0.06);">'
						+ '<span style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap;">' + pwEsc(fSrc + " → " + fDst) + '</span>'
						+ '<span style="white-space:nowrap;font-variant-numeric:tabular-nums;opacity:0.8;">' + pwFmtBytes((Number(f.download)||0)+(Number(f.upload)||0)) + '</span></div>';
				}).join("");
			}
			return;
		}

		// Single Flow Inspector Mode (Zero Table Reflow!)
		var targetFlow = null;
		var targetIdx = -1;
		for (var fi = 0; fi < rows.length; fi++) {
			var rk = String(rows[fi]._repeatKey || rows[fi].id || ("row_" + fi));
			if (rk === pwInspectorState.key) {
				targetFlow = rows[fi];
				targetIdx = fi;
				break;
			}
		}
		if (!targetFlow) {
			window.pwCloseConnInspector();
			return;
		}
		wb.classList.add("has-inspector");
		insp.style.display = "block";
		var fSig = "flow|" + pwInspectorState.key;
		var r = targetFlow;
		var cleanHost = pwExtractCleanHost(r.host || r.dst || r.dip || "");
		var sniffHost = (r.host && r.host !== r.dip) ? r.host : (cleanHost && cleanHost !== r.dip ? cleanHost : "-");
		var dipPort = (r.dip || "-") + (r.dport ? (":" + r.dport) : "");
		var initMs = r._start_ms || r.start_ms || r._access_ms || 0;
		if (insp.getAttribute("data-insp-sig") !== fSig) {
			insp.setAttribute("data-insp-sig", fSig);
			var dipKind = pwClassifyTargetIpKind(String(r.dip || ""));
			var isFakeDip = (dipKind === "fakeip");
			var verifyTarget = (sniffHost && sniffHost !== "-") ? sniffHost : (r.dip || "");
			var fvCls = r.verdict === "direct" ? "pw-pill-green" : (r.verdict === "block" ? "pw-pill-red" : "pw-pill-blue");
			var fvLbl = r.verdict === "direct" ? _kwlT("Direct") : (r.verdict === "block" ? _kwlT("Block") : _kwlT("Proxy"));
			var matchedRuleTxt = (r.step_label && r.step_label !== r.rule) ? (r.step_label + " · " + r.rule) : (r.rule || "final");
			var btns = '<div style="display:flex;flex-wrap:wrap;gap:5px;margin-top:9px;">';
			if (verifyTarget && verifyTarget !== "-") {
				btns += '<button type="button" class="btn cbi-button cbi-button-action" style="margin:0 !important;padding:2px 8px;font-size:11.5px;" data-vt="' + pwEsc(verifyTarget) + '" data-proto="' + pwEsc((r.proto || "tcp").toLowerCase()) + '" data-dport="' + pwEsc(String(r.dport || 443)) + '" data-sip="' + pwEsc(r.src_ip || "") + '" data-sname="' + pwEsc(r.src_name || "") + '" data-verd="' + pwEsc(r.verdict || "proxy") + '" onclick="pwVerifyConnRouteInline(this)">✓ ' + _kwlT("Verify Current Shunt Rule") + '</button>';
				btns += '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:2px 8px;font-size:11.5px;" data-dt="' + pwEsc(verifyTarget) + '" data-proto="' + pwEsc((r.proto || "tcp").toLowerCase()) + '" data-dport="' + pwEsc(String(r.dport || 443)) + '" data-sip="' + pwEsc(r.src_ip || "") + '">🧭 ' + _kwlT("Diagnose") + '</button>';
				btns += '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:2px 8px;font-size:11.5px;" data-st="' + pwEsc(verifyTarget) + '">📦 ' + _kwlT("Lookup Rule-Sets") + '</button>';
			}
			if (targetIdx >= 0 && cleanHost) {
				btns += '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:2px 8px;font-size:11.5px;" onclick="pwOpenConnPinMenu(this, ' + targetIdx + ', event)">📌 ' + _kwlT("Pin Rule") + '</button>';
			}
			if (pwConnCanClose && r.id) {
				btns += '<button type="button" class="btn cbi-button cbi-button-remove" style="margin:0 !important;padding:2px 8px;font-size:11.5px;" data-cid="' + pwEsc(r.id) + '" onclick="pwCloseConnection(this.getAttribute(\'data-cid\'));pwCloseConnInspector();">✕ ' + _kwlT("Close") + '</button>';
			}
			btns += '</div>';

			insp.innerHTML = '<div style="display:flex;align-items:center;justify-content:space-between;gap:6px;">'
				+ '<div style="min-width:0;display:flex;align-items:center;gap:5px;"><span class="pw-pill ' + fvCls + '" style="font-size:10.5px;">' + pwEsc(fvLbl) + '</span>'
				+ '<b style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap;">' + pwEsc(cleanHost || dipPort) + '</b></div>'
				+ '<button type="button" class="pw-bare-btn" style="font-size:16px;line-height:1;cursor:pointer;opacity:0.7;" onclick="pwCloseConnInspector()">×</button></div>'
				+ '<div class="pw-insp-metrics">'
				+ '<div class="pw-insp-mcell"><div class="pw-insp-mlbl">' + _kwlT("Live Speed") + '</div><div class="pw-insp-mval" data-il="spd">-</div></div>'
				+ '<div class="pw-insp-mcell"><div class="pw-insp-mlbl">' + _kwlT("Total Bytes") + '</div><div class="pw-insp-mval" data-il="bytes">-</div></div>'
				+ '</div>'
				+ '<div class="pw-insp-kv"><span class="pw-insp-k">' + _kwlT("Source Endpoint") + '</span><span class="pw-insp-v">' + pwEsc((r.src_name ? (r.src_name + " · ") : "") + (r.src_ip || "-") + (r.sport ? (":" + r.sport) : "")) + '</span></div>'
				+ '<div class="pw-insp-kv"><span class="pw-insp-k">' + _kwlT("Sniffed Domain") + '</span><span class="pw-insp-v">' + pwEsc(sniffHost) + '</span></div>'
				+ '<div class="pw-insp-kv"><span class="pw-insp-k">' + _kwlT("Target IP:Port") + '</span><span class="pw-insp-v">' + pwEsc(dipPort) + (isFakeDip ? ' <span class="pw-pill pw-pill-blue" style="font-size:10px;padding:0 4px;">FakeIP</span>' : '') + '</span></div>'
				+ '<div class="pw-insp-kv"><span class="pw-insp-k">' + _kwlT("Inbound / Listener") + '</span><span class="pw-insp-v">' + pwEsc((r.inbound ? (r.inbound + " · ") : "") + (r.proto || "TCP")) + '</span></div>'
				+ '<div class="pw-insp-kv"><span class="pw-insp-k">' + _kwlT("Matched Rule") + '</span><span class="pw-insp-v">' + pwEsc(matchedRuleTxt) + '</span></div>'
				+ '<div class="pw-insp-kv"><span class="pw-insp-k">' + _kwlT("Full Routing Chain") + '</span><span class="pw-insp-v">' + pwEsc(r.chains_full || r.outbound || "-") + '</span></div>'
				+ '<div class="pw-insp-kv"><span class="pw-insp-k">' + _kwlT("Duration") + '</span><span class="pw-insp-v" data-il="age">-</span></div>'
				+ '<div class="pw-insp-actions-host">' + btns + '<div class="pw-cd-verify-res" style="display:none;margin-top:7px;"></div></div>';
		}
		var fSpd = insp.querySelector('[data-il="spd"]');
		var fByt = insp.querySelector('[data-il="bytes"]');
		var fAge = insp.querySelector('[data-il="age"]');
		if (fSpd) fSpd.textContent = "↓ " + (pwFmtSpeedShort(r._dnBps) || "0 B/s") + " · ↑ " + (pwFmtSpeedShort(r._upBps) || "0 B/s");
		if (fByt) fByt.textContent = "↓ " + pwFmtBytes(r.download) + " · ↑ " + pwFmtBytes(r.upload);
		if (fAge) fAge.textContent = initMs > 0 ? pwFmtAge(Math.max(0, Math.floor((refNow - initMs) / 1000))) : "-";
	}

	var pwConnInFlight = false;
	var pwConnInFlightTs = 0;

	function pwFetchConnections() {
		if (pwCurLogType !== "conns" || document.visibilityState === "hidden" || pwConnActionHover) return;
		if (pwConnPaused) {
			if (pwCaptureDirectOn && pwCanCaptureDirect) {
				pwPausedHbTick = (pwPausedHbTick + 1) % 8;
				if (pwPausedHbTick === 0) {
					XHR.get('' + __KWL_C_log_log_0.V.url_connections_capture + '', { act: "hb" }, function(x, res) {
						if (x && x.status === 200 && res && res.ok) {
							pwCaptureDirectOn = !!res.capture_direct;
							pwSyncCaptureDirectUI();
						}
					});
				}
			}
			return;
		}
		var pop = document.getElementById("pw_pin_popover");
		if (pop && pop.style.display !== "none") {
			if (pwCaptureDirectOn && pwCanCaptureDirect) {
				pwPausedHbTick = (pwPausedHbTick + 1) % 8;
				if (pwPausedHbTick === 0) {
					XHR.get('' + __KWL_C_log_log_0.V.url_connections_capture + '', { act: "hb" }, function() {});
				}
			}
			return;
		}
		var nowMs = Date.now();
		if (pwConnInFlight && (nowMs - pwConnInFlightTs) < 8000) return;
		pwConnInFlight = true;
		pwConnInFlightTs = nowMs;
		var reqParams = pwCaptureDirectOn ? { capture_hb: "1" } : null;
		XHR.get('' + __KWL_C_log_log_0.V.url_connections_data + '', reqParams, function(x, data) {
			pwConnInFlight = false;
			if (!x || x.status !== 200 || !data || pwCurLogType !== "conns") return;
			pwConnBackend = data.backend || "clash_api";
			pwConnCache = Array.isArray(data.connections) ? data.connections : [];
			if (pwConnCache.length && typeof window.pwSyncDiagLanCandidates === "function") {
				window.pwSyncDiagLanCandidates(pwConnCache);
			}
			pwTrackConnectionAccessTimes(pwConnCache, Number(data.server_now_ms) || 0);
			pwTrackConnSpeeds(pwConnCache, Number(data.server_now_ms) || Date.now());
			pwIngestClosedConnRing(pwConnCache, Number(data.server_now_ms) || Date.now());
			pwConnCanClose = !!data.can_close;
			pwCanCaptureDirect = !!data.can_capture_direct;
			pwCaptureDirectOn = !!data.capture_direct;
			pwSyncCaptureDirectUI();
			pwUpdateRegionFilterBar(pwConnCache);
			pwUpdateSessionRouteBreakdown(pwConnCache, pwConnBackend);
			var cntEl = document.getElementById("pw_conn_cnt_pill");
			var dlEl = document.getElementById("pw_conn_dl_pill");
			var ulEl = document.getElementById("pw_conn_ul_pill");
			var memEl = document.getElementById("pw_conn_mem_pill");
			var closeAllBtn = document.getElementById("pw_conn_closeall_btn");
			var pCnt = data.active_count || 0;
			var dCnt = data.direct_count || 0;
			var tCnt = (typeof data.total_count === "number") ? data.total_count : (pCnt + dCnt);
			var connsTabPill = document.getElementById("pw_conns_tab_cnt");
			if (connsTabPill) {
				if (tCnt > 0) {
					connsTabPill.textContent = String(tCnt);
					connsTabPill.style.display = "inline-flex";
				} else {
					connsTabPill.style.display = "none";
				}
			}
			if (cntEl) cntEl.textContent = "" + _kwlT("Active Proxy") + ": " + pCnt + (dCnt > 0 ? (" · " + _kwlT("Direct Connection") + ": " + dCnt) : "");
			var bAll = document.getElementById("pw_cvf_all");
			var bPrx = document.getElementById("pw_cvf_proxy");
			var bDir = document.getElementById("pw_cvf_direct");
			if (bAll) bAll.textContent = "" + _kwlT("All") + " (" + tCnt + ")";
			if (bPrx) bPrx.textContent = "" + _kwlT("Proxy") + " (" + pCnt + ")";
			if (bDir) bDir.textContent = "" + _kwlT("Direct Connection") + " (" + dCnt + ")";
			if (dlEl) dlEl.textContent = "↓ " + pwFmtBytes(data.download_total || 0);
			if (ulEl) ulEl.textContent = "↑ " + pwFmtBytes(data.upload_total || 0);
			if (memEl) {
				if (data.core_memory && data.core_memory > 0) {
					memEl.textContent = "RAM " + pwFmtBytes(data.core_memory);
					memEl.style.display = "inline-flex";
				} else {
					memEl.style.display = "none";
				}
			}
			if (closeAllBtn) closeAllBtn.style.display = pwConnCanClose ? "" : "none";
			pwRenderConnections();
		});
	}


	window.pwExportDiagFromLog = function(btn) {
		if (btn) btn.disabled = true;
		fetch('' + __KWL_C_log_log_0.V.url_export_diagnostics + '', { method: "POST" })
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

	function pwRenderFaultChecksHtml(res) {
		if (!res || !res.ok) {
			return '<div class="alert-message warning pw-inline-alert"><div class="pw-alert-body">' + _kwlT("Fault attribution check failed.") + '</div></div>';
		}
		var alertCls = res.verdict === "healthy" ? "notice" : "warning";
		var hasDnsIssue = false;
		var cards = (res.checks || []).map(function(c) {
			if (c.state !== "ok" && /dns/i.test(String(c.key || c.label || ""))) hasDnsIssue = true;
			var pCls = c.state === "ok" ? "pw-pill-green" : (c.state === "warn" ? "pw-pill-amber" : "pw-pill-red");
			var icon = c.state === "ok" ? "✓" : (c.state === "warn" ? "!" : "✕");
			return '<div style="padding:10px 12px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.22));background:var(--pw-sub-surface,rgba(127,127,127,0.05));display:flex;align-items:center;justify-content:space-between;gap:8px;">'
				+ '<span style="font-weight:600;font-size:12.5px;">' + pwEsc(c.label) + '</span>'
				+ '<span class="pw-pill ' + pCls + '" style="font-size:11.5px;">' + icon + ' ' + pwEsc(c.detail) + '</span></div>';
		}).join("");
		var dnsFixBtn = hasDnsIssue
			? '<div class="pw-alert-actions"><button class="btn cbi-button cbi-button-action" type="button" style="margin:0 !important;" onclick="pwFixDnsmasqHealth(this)">🩺 ' + _kwlT("Repair Dnsmasq") + '</button></div>'
			: '';
		return '<div class="alert-message ' + alertCls + ' pw-inline-alert" style="margin-bottom:10px;">'
			+ '<div class="pw-alert-body"><div style="font-weight:700;font-size:13.5px;">' + pwEsc(res.headline || "") + '</div>'
			+ '<div style="font-size:12.5px;opacity:0.9;margin-top:3px;">' + pwEsc(res.advice || "") + '</div></div>' + dnsFixBtn + '</div>'
			+ (cards ? ('<div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(240px,1fr));gap:8px;">' + cards + '</div>') : '');
	}

	window.pwRunFaultSelfCheck = function(targetSubBoxId) {
		var btn = document.getElementById("pw_selfcheck_btn");
		var box = document.getElementById(targetSubBoxId || "pw_diag_result");
		if (!box) return;
		if (!targetSubBoxId && btn) btn.disabled = true;
		box.style.display = "block";
		box.innerHTML = '<div style="padding:12px;opacity:0.78;">⚡ ' + _kwlT("Running 6-dimension parallel fault attribution (WAN / Core / DNS / Firewall / Node / Overseas Proxy)...") + '</div>';
		XHR.get('' + __KWL_C_log_log_0.V.url_fault_selfcheck + '', null, function(x, res) {
			if (!targetSubBoxId && btn) btn.disabled = false;
			box.innerHTML = pwRenderFaultChecksHtml((x && x.status === 200) ? res : null);
		});
	};

	window.pwRunUnifiedHealthCheck = function() {
		var mySeq = ++pwDiagReqSeq;
		var btn = document.getElementById("pw_selfcheck_btn");
		var box = document.getElementById("pw_diag_result");
		if (!box) return;
		if (btn) btn.disabled = true;
		box.style.display = "block";
		box.innerHTML = '<div id="pw_uhc_fault_sec" style="margin-bottom:14px;"><div style="padding:12px;opacity:0.78;">⚡ ' + _kwlT("Running 6-dimension parallel fault attribution (WAN / Core / DNS / Firewall / Node / Overseas Proxy)...") + '</div></div>'
			+ '<div id="pw_uhc_matrix_sec"><div style="padding:14px;border-radius:8px;border:1px solid rgba(127,127,127,0.22);background:rgba(127,127,127,0.04);font-size:13px;">🧭 ' + _kwlT("Probing 7 representative domestic, global & AI endpoints through live proxy and verifying actual vs predicted shunt routes...") + '</div></div>';
		var pending = 2;
		var doneOne = function() {
			pending--;
			if (pending <= 0 && btn) btn.disabled = false;
		};
		XHR.get('' + __KWL_C_log_log_0.V.url_fault_selfcheck + '', null, function(x, res) {
			if (mySeq !== pwDiagReqSeq) { doneOne(); return; }
			var fBox = document.getElementById("pw_uhc_fault_sec");
			if (fBox) fBox.innerHTML = pwRenderFaultChecksHtml((x && x.status === 200) ? res : null);
			doneOne();
		});
		if (typeof window.pwRunMatrixSelfCheck === "function") {
			window.pwRunMatrixSelfCheck("pw_uhc_matrix_sec", doneOne, mySeq);
		} else {
			doneOne();
		}
	};

	var pwDiagUnifiedMode = "domain";
	var pwDiagReqSeq = 0;
	var pwSriCatalog = { items: [], stocks: [], shunt_rules: [], loaded: false, loading: false };

	function pwFmtSriKB(b) {
		b = Number(b) || 0;
		if (b <= 0) return "";
		return b >= 1048576 ? ((b / 1048576).toFixed(1) + " MB") : (Math.max(1, Math.round(b / 1024)) + " KB");
	}

	function pwBuildSriBindSelectHtml(rsKey) {
		var rules = (pwSriCatalog.shunt_rules && pwSriCatalog.shunt_rules.length) ? pwSriCatalog.shunt_rules : (pwShuntRulesList || []);
		if (!rules.length || !rsKey || rsKey.indexOf("geo") !== 0) return "";
		var opts = rules.map(function(r) {
			return '<option value="' + pwEsc(r.id) + '">' + pwEsc(r.remarks) + '</option>';
		}).join("");
		return '<span style="display:inline-flex;align-items:center;gap:4px;margin-left:4px;">'
			+ '<select class="cbi-input-select" style="width:auto!important;min-width:110px;padding-top:1px;padding-bottom:1px;padding-left:6px;font-size:11.5px;margin:0!important;">' + opts + '</select>'
			+ '<button type="button" class="btn cbi-button cbi-button-add" style="margin:0!important;padding:1px 8px;font-size:11.5px;" data-rs="' + pwEsc(rsKey) + '" onclick="window.pwSriBindRule(this)">+ ' + pwEsc(_kwlT("Add to Shunt")) + '</button></span>';
	}

	window.pwSriLoadCatalog = function(onDone) {
		var sriUrl = '' + __KWL_C_log_log_0.V.url_srs_inspector + '';
		if (!sriUrl) { if (typeof onDone === "function") onDone(); return; }
		pwSriCatalog.loading = true;
		fetch(sriUrl + "?action=catalog").then(function(r) { return r.json(); }).then(function(res) {
			pwSriCatalog.loading = false;
			if (!res || !res.ok) { if (typeof onDone === "function") onDone(); return; }
			pwSriCatalog = res;
			pwSriCatalog.loaded = true;
			pwSriCatalog.loading = false;
			if (Array.isArray(res.shunt_rules) && res.shunt_rules.length) {
				pwShuntRulesList = res.shunt_rules;
			}
			var cachedCnt = 0;
			(res.items || []).forEach(function(it) { if (it.cached) cachedCnt++; });
			var bdg = document.getElementById("pw_sri_cat_badge");
			if (bdg) bdg.textContent = "" + _kwlT("Cached .srs") + ": " + cachedCnt;
			var cbtn = document.getElementById("pw_sri_clean_btn");
			if (cbtn) {
				var oc = Number(res.orphan_count) || 0;
				if (oc > 0) {
					cbtn.style.display = "inline-flex";
					cbtn.textContent = "🧹 " + _kwlT("Clean Orphan Cache") + " (" + oc + (res.orphan_bytes ? (" · " + pwFmtSriKB(res.orphan_bytes)) : "") + ")";
				} else {
					cbtn.style.display = "none";
				}
			}
			var sel = document.getElementById("pw_sri_target_sel");
			if (sel) {
				var prevVal = sel.value || "";
				var html = "";
				if (res.stocks && res.stocks.length) {
					html += '<optgroup label="' + pwEsc(_kwlT("Base Rule Files")) + '">';
					res.stocks.forEach(function(st) {
						html += '<option value="' + pwEsc(st.key) + '">📄 ' + pwEsc(st.label) + ' (' + pwFmtSriKB(st.size) + ')</option>';
					});
					html += '</optgroup>';
				}
				var cachedHtml = "", uncachedHtml = "";
				(res.items || []).forEach(function(it) {
					var refTag = (it.refs && it.refs.length) ? " ★" : "";
					if (it.cached) {
						cachedHtml += '<option value="' + pwEsc(it.key) + '">✓ ' + pwEsc(it.label) + ' (' + pwFmtSriKB(it.size) + ')' + refTag + '</option>';
					} else {
						uncachedHtml += '<option value="' + pwEsc(it.key) + '">⬇ ' + pwEsc(it.label) + ' [' + pwEsc(_kwlT("Not cached")) + ']' + refTag + '</option>';
					}
				});
				if (cachedHtml) html += '<optgroup label="' + pwEsc(_kwlT("Cached Sing-Box .srs Rule-Sets")) + '">' + cachedHtml + '</optgroup>';
				if (uncachedHtml) html += '<optgroup label="' + pwEsc(_kwlT("Available Catalog .srs (Fetch on Demand)")) + '">' + uncachedHtml + '</optgroup>';
				sel.innerHTML = html;
				if (prevVal) sel.value = prevVal;
			}
			if (typeof onDone === "function") onDone();
		}).catch(function() {
			pwSriCatalog.loading = false;
			if (typeof onDone === "function") onDone();
		});
	};

	window.pwSriEnsureCatalog = function(onDone) {
		if (pwSriCatalog.loaded) {
			if (typeof onDone === "function") onDone();
			return;
		}
		window.pwSriLoadCatalog(onDone);
	};

	window.pwSriShowIdleGuide = function() {
		var out = document.getElementById("pw_diag_result");
		if (!out) return;
		if (out.getAttribute("data-sri-view") === "extract" && out.style.display !== "none") return;
		out.setAttribute("data-sri-view", "guide");
		out.style.display = "block";
		out.innerHTML = '<div class="pw-sri-res" style="font-size:12.5px;opacity:0.86;">📦 '
			+ pwEsc(_kwlT("Enter a domain or IP above (or click a quick target) to reverse-lookup matching rule-sets, or pick a .srs / base rule file in the toolbar to decompile and preview."))
			+ '</div>';
	};

	window.pwSriCleanOrphans = function(btn) {
		if (!btn) return;
		btn.disabled = true;
		var fd = new FormData();
		fd.append("action", "clean_orphans");
		fetch('' + __KWL_C_log_log_0.V.url_srs_inspector + '', { method: "POST", body: fd }).then(function(r) { return r.json(); }).then(function(res) {
			btn.disabled = false;
			if (!res || !res.ok) return;
			var msg = "" + _kwlT("Cleaned orphan cache files:") + " " + (res.deleted_count || 0) + (res.freed_bytes ? (" (" + pwFmtSriKB(res.freed_bytes) + ")") : "");
			if (window.pwToast) window.pwToast(msg, "ok");
			window.pwSriLoadCatalog();
		}).catch(function() { btn.disabled = false; });
	};

	window.pwSriBindRule = function(btn) {
		if (!btn) return;
		var rsKey = btn.getAttribute("data-rs") || "";
		var wrap = btn.parentNode;
		var sel = wrap && wrap.querySelector("select");
		if (!sel || !sel.value || !rsKey) return;
		btn.disabled = true;
		var fd = new FormData();
		fd.append("action", "bind_rule");
		fd.append("rule_id", sel.value);
		fd.append("rs_key", rsKey);
		fetch('' + __KWL_C_log_log_0.V.url_srs_inspector + '', { method: "POST", body: fd }).then(function(r) { return r.json(); }).then(function(res) {
			btn.disabled = false;
			if (!res || !res.ok) {
				var em = (res && res.message) || "" + _kwlT("Error") + "";
				if (window.pwToast) window.pwToast(em, "warn"); else alert(em);
				return;
			}
			btn.textContent = "✓ " + (res.already ? _kwlT("Exists") : _kwlT("Added"));
			window.pwSriLoadCatalog();
		}).catch(function() { btn.disabled = false; });
	};

	window.pwSriLookup = function() {
		window.pwSyncDiagModeUI("srs");
		var inp = document.getElementById("pw_diag_inp");
		var btn = document.getElementById("pw_diag_btn");
		var out = document.getElementById("pw_diag_result");
		if (!inp || !out) return;
		var v = (inp.value || "").trim();
		if (!v) { inp.focus(); return; }
		var mySeq = ++pwDiagReqSeq;
		if (btn) { btn.disabled = true; btn.value = "" + _kwlT("Check...") + ""; }
		out.setAttribute("data-sri-view", "lookup");
		out.style.display = "block";
		out.innerHTML = '<div class="pw-sri-res"><span style="opacity:0.75;font-size:12.5px;">⏳ ' + pwEsc(_kwlT("Scanning rule lists and decompiling cached .srs files...")) + '</span></div>';
		var shuntHref = '' + __KWL_C_log_log_0.V.url_simple_shunt + '?tab=rules';
		fetch('' + __KWL_C_log_log_0.V.url_srs_inspector + '?action=lookup&value=' + encodeURIComponent(v)).then(function(r) { return r.json(); }).then(function(res) {
			if (mySeq !== pwDiagReqSeq) return;
			if (btn) { btn.disabled = false; window.pwSyncDiagModeUI(pwDiagUnifiedMode); }
			if (!res || !res.ok) {
				out.innerHTML = '<div class="alert-message warning pw-inline-alert"><div class="pw-alert-body">' + pwEsc((res && res.message) || "" + _kwlT("Error") + "") + '</div></div>';
				return;
			}
			if (Array.isArray(res.shunt_rules) && res.shunt_rules.length) {
				pwSriCatalog.shunt_rules = res.shunt_rules;
				pwShuntRulesList = res.shunt_rules;
			}
			var totalHits = (res.hits_custom || []).length + (res.hits_shunt || []).length + (res.hits_stock || []).length + (res.hits_srs || []).length;
			var h = '<div class="pw-sri-res">'
				+ '<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px;">'
				+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;"><b>🔎 ' + pwEsc(res.query) + '</b> '
				+ '<span class="pw-pill pw-pill-blue" style="font-size:11px;">' + pwEsc(res.query_type) + '</span> '
				+ '<span class="pw-pill ' + (totalHits > 0 ? 'pw-pill-green' : 'pw-pill-slate') + '" style="font-size:11px;">' + pwEsc(_kwlT("Matches")) + ': ' + totalHits + '</span></div>'
				+ '<div style="display:inline-flex;flex-wrap:wrap;align-items:center;gap:8px;">'
				+ '<span style="font-size:11.5px;opacity:0.72;">' + pwEsc(_kwlT("Scanned cached .srs")) + ': ' + (res.scanned_srs || 0) + '</span>'
				+ '<button type="button" class="btn cbi-button cbi-button-action pw-diag-tbtn" onclick="pwSwitchDiagUnifiedMode(\'domain\')">🧭 ' + pwEsc(_kwlT("Diagnose via Domain Shunt")) + '</button>'
				+ '</div></div>';
			if (totalHits === 0) {
				h += '<div style="margin-top:10px;font-size:12.5px;opacity:0.8;">' + pwEsc(_kwlT("No match found in Custom/Built-in lists, Stock lists, or locally cached .srs files.")) + '</div>';
			}
			if (res.hits_custom && res.hits_custom.length) {
				h += '<div class="pw-sri-hit-sec"><div class="pw-sri-hit-hdr">1. ' + pwEsc(_kwlT("Custom & Built-in Baseline Lists")) + '</div><div class="pw-sri-hit-list">';
				res.hits_custom.forEach(function(it) {
					h += '<div class="pw-sri-hit"><b>' + pwEsc(it.source) + '</b><code>' + pwEsc(it.matched) + '</code></div>';
				});
				h += '</div></div>';
			}
			if (res.hits_shunt && res.hits_shunt.length) {
				h += '<div class="pw-sri-hit-sec"><div class="pw-sri-hit-hdr">2. ' + pwEsc(_kwlT("Simple Shunt Inline Rules")) + '</div><div class="pw-sri-hit-list">';
				res.hits_shunt.forEach(function(it) {
					h += '<div class="pw-sri-hit"><a href="' + shuntHref + '" style="font-weight:700;">🔀 ' + pwEsc(it.remarks) + '</a><code>' + pwEsc(it.matched) + '</code></div>';
				});
				h += '</div></div>';
			}
			if (res.hits_stock && res.hits_stock.length) {
				h += '<div class="pw-sri-hit-sec"><div class="pw-sri-hit-hdr">3. ' + pwEsc(_kwlT("Base Rule Libraries")) + '</div><div class="pw-sri-hit-list">';
				res.hits_stock.forEach(function(it) {
					h += '<div class="pw-sri-hit"><b>📄 ' + pwEsc(it.source) + '</b><code>' + pwEsc(it.matched) + '</code></div>';
				});
				h += '</div></div>';
			}
			if (res.hits_srs && res.hits_srs.length) {
				h += '<div class="pw-sri-hit-sec"><div class="pw-sri-hit-hdr">4. ' + pwEsc(_kwlT("Matched Sing-Box .srs Rule-Sets")) + '</div><div class="pw-sri-hit-list">';
				res.hits_srs.forEach(function(it) {
					var refBadges = (it.refs || []).map(function(rf) {
						return '<a href="' + shuntHref + '" class="pw-pill pw-pill-purple" style="font-size:11px;text-decoration:none;">✓ ' + pwEsc(rf.remarks) + '</a>';
					}).join(" ");
					h += '<div class="pw-sri-hit">'
						+ '<a href="javascript:void(0)" style="font-weight:700;" data-k="' + pwEsc(it.key) + '" onclick="window.pwSriJumpExtract(this.getAttribute(\'data-k\'))">📦 ' + pwEsc(it.key) + '</a>'
						+ '<code>' + pwEsc(it.matched) + '</code> ' + refBadges + pwBuildSriBindSelectHtml(it.key) + '</div>';
				});
				h += '</div></div>';
			}
			h += '</div>';
			out.innerHTML = h;
		}).catch(function() {
			if (mySeq !== pwDiagReqSeq) return;
			if (btn) { btn.disabled = false; window.pwSyncDiagModeUI(pwDiagUnifiedMode); }
			out.innerHTML = '<div class="alert-message warning pw-inline-alert"><div class="pw-alert-body">' + pwEsc(_kwlT("Network Error")) + '</div></div>';
		});
	};

	window.pwSriJumpExtract = function(key) {
		window.pwSyncDiagModeUI("srs");
		window.pwSriEnsureCatalog(function() {
			var sel = document.getElementById("pw_sri_target_sel");
			if (sel && key) sel.value = key;
			window.pwSriExtract(false);
		});
	};

	window.pwSriExtract = function(allowDl) {
		window.pwSyncDiagModeUI("srs");
		var sel = document.getElementById("pw_sri_target_sel");
		var flt = document.getElementById("pw_sri_filter_inp");
		var btn = document.getElementById("pw_sri_extract_btn");
		var out = document.getElementById("pw_diag_result");
		if (!sel || !sel.value || !out) return;
		var target = sel.value;
		var kw = (flt && flt.value || "").trim();
		var mySeq = ++pwDiagReqSeq;
		if (btn) btn.disabled = true;
		out.setAttribute("data-sri-view", "extract");
		out.style.display = "block";
		out.innerHTML = '<div class="pw-sri-res"><span style="opacity:0.75;font-size:12.5px;">⏳ ' + pwEsc(allowDl ? _kwlT("Downloading & decompiling .srs...") : _kwlT("Decompiling rule-set...")) + '</span></div>';
		var shuntHref = '' + __KWL_C_log_log_0.V.url_simple_shunt + '?tab=rules';
		fetch('' + __KWL_C_log_log_0.V.url_srs_inspector + '?action=extract&target=' + encodeURIComponent(target) + '&filter=' + encodeURIComponent(kw) + (allowDl ? '&download=1' : ''))
			.then(function(r) { return r.json(); }).then(function(res) {
				if (mySeq !== pwDiagReqSeq) return;
				if (btn) btn.disabled = false;
				if (!res || !res.ok) {
					if (res && res.need_download) {
						out.innerHTML = '<div class="pw-sri-res" style="display:flex;flex-wrap:wrap;align-items:center;gap:10px;"><span>' + pwEsc(res.message) + '</span>'
							+ '<button type="button" class="btn cbi-button cbi-button-apply" style="margin:0!important;" onclick="window.pwSriExtract(true)">⬇ ' + pwEsc(_kwlT("Fetch & Inspect")) + '</button></div>';
						return;
					}
					out.innerHTML = '<div class="alert-message warning pw-inline-alert"><div class="pw-alert-body">' + pwEsc((res && res.message) || "" + _kwlT("Error") + "") + '</div></div>';
					return;
				}
				if (allowDl) window.pwSriLoadCatalog();
				var tc = res.type_counts || {};
				var pills = [];
				["domain", "domain_suffix", "domain_keyword", "domain_regex", "ip_cidr"].forEach(function(k) {
					if (tc[k] > 0) pills.push('<span class="pw-pill pw-pill-slate" style="font-size:11px;">' + k + ': ' + tc[k] + '</span>');
				});
				var refBadges = (res.refs || []).map(function(rf) {
					return '<a href="' + shuntHref + '" class="pw-pill pw-pill-purple" style="font-size:11px;text-decoration:none;">✓ ' + pwEsc(rf.remarks) + '</a>';
				}).join(" ");
				var h = '<div class="pw-sri-res"><div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px;">'
					+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;"><b>📦 ' + pwEsc(res.target) + '</b> '
					+ '<span class="pw-pill pw-pill-green" style="font-size:11px;">' + pwEsc(_kwlT("Total")) + ': ' + (res.total || 0) + '</span> '
					+ (kw ? ('<span class="pw-pill pw-pill-blue" style="font-size:11px;">' + pwEsc(_kwlT("Filtered")) + ': ' + (res.matched || 0) + '</span> ') : '')
					+ pills.join(" ") + ' ' + refBadges + '</div>' + pwBuildSriBindSelectHtml(res.target) + '</div>';
				if (res.truncated) {
					h += '<div style="margin-top:6px;font-size:11.5px;opacity:0.74;">' + pwEsc(_kwlT("Showing first 500 entries; enter a filter keyword above to narrow down.")) + '</div>';
				}
				h += '<pre class="pw-sri-pre">' + pwEsc((res.entries || []).join("\n") || "(empty)") + '</pre></div>';
				out.innerHTML = h;
			}).catch(function() {
				if (mySeq !== pwDiagReqSeq) return;
				if (btn) btn.disabled = false;
				out.innerHTML = '<div class="alert-message warning pw-inline-alert"><div class="pw-alert-body">' + pwEsc(_kwlT("Network Error")) + '</div></div>';
			});
	};

	window.pwSyncDiagModeUI = function(mode) {
		pwDiagUnifiedMode = mode || "domain";
		["domain", "srs", "matrix", "trace"].forEach(function(k) {
			var el = document.getElementById("pw_dmode_" + k);
			if (el) el.classList.toggle("is-on", k === pwDiagUnifiedMode);
		});
		var isTrace = (pwDiagUnifiedMode === "trace");
		var isSrs = (pwDiagUnifiedMode === "srs");
		var isDomain = (pwDiagUnifiedMode === "domain");
		var qDom = document.getElementById("pw_diag_quick_domain");
		var qTr = document.getElementById("pw_diag_quick_trace");
		var srsBar = document.getElementById("pw_diag_srs_subbar");
		var simBar = document.getElementById("pw_diag_sim_bar");
		if (qDom) qDom.style.display = isTrace ? "none" : "flex";
		if (qTr) qTr.style.display = isTrace ? "flex" : "none";
		if (srsBar) srsBar.style.display = isSrs ? "flex" : "none";
		if (simBar) simBar.style.display = isDomain ? "flex" : "none";
		if (isDomain && typeof window.pwSyncDiagSimBarUI === "function") window.pwSyncDiagSimBarUI();
		if (isSrs && !pwSriCatalog.loaded && !pwSriCatalog.loading) {
			window.pwSriEnsureCatalog();
		}
		var inp = document.getElementById("pw_diag_inp");
		if (inp) {
			inp.placeholder = isTrace
				? "" + _kwlT("Leave blank to trace active proxy node entry, or enter an entry server IP / hostname") + ""
				: (isSrs
					? "" + _kwlT("Enter domain or IP to reverse-lookup across Custom/Built-in lists, Simple Shunt rules & cached .srs rule-sets (e.g. api.openai.com / 91.108.56.1)") + ""
					: "" + _kwlT("Enter domain or IP to diagnose / trace (leave blank in Entry Trace mode to trace active first-hop entry)") + "");
		}
		var btn = document.getElementById("pw_diag_btn");
		if (btn) {
			if (isTrace) btn.value = "" + _kwlT("Trace Route") + "";
			else if (isSrs) btn.value = "" + _kwlT("Lookup Rule-Sets") + "";
			else if (pwDiagUnifiedMode === "matrix") btn.value = "" + _kwlT("Run Route Matrix") + "";
			else btn.value = "" + _kwlT("Diagnose Now") + "";
		}
	};

	window.pwQuickEntryTrace = function(targetKey) {
		window.pwSyncDiagModeUI("trace");
		var inp = document.getElementById("pw_diag_inp");
		var btn = document.getElementById("pw_diag_btn");
		if (targetKey === "entry" || targetKey === "wan_ref") {
			if (inp && targetKey === "entry") inp.value = "";
			window.pwRunEntryRouteTrace(targetKey, btn);
		} else {
			if (inp) inp.value = targetKey;
			window.pwRunEntryRouteTrace("input", btn);
		}
	};

	window.pwSwitchDiagUnifiedMode = function(mode) {
		pwDiagReqSeq++;
		if (mode === "health") {
			window.pwSyncDiagModeUI("matrix");
			window.pwRunUnifiedHealthCheck();
			return;
		}
		window.pwSyncDiagModeUI(mode);
		if (mode === "matrix") {
			window.pwRunMatrixSelfCheck();
		} else if (mode === "trace") {
			window.pwRunEntryRouteTrace("entry", document.getElementById("pw_diag_btn"));
		} else if (mode === "srs") {
			var qs = (document.getElementById("pw_diag_inp")?.value || "").trim();
			if (qs) window.pwSriLookup();
			else window.pwSriShowIdleGuide();
		} else {
			var qd = (document.getElementById("pw_diag_inp")?.value || "").trim();
			if (qd) pwRunDiag();
		}
	};

	window.pwRunUnifiedPrimaryAction = function() {
		if (pwDiagUnifiedMode === "trace") {
			var q = (document.getElementById("pw_diag_inp")?.value || "").trim();
			window.pwRunEntryRouteTrace(q ? "input" : "entry", document.getElementById("pw_diag_btn"));
		} else if (pwDiagUnifiedMode === "srs") {
			window.pwSriLookup();
		} else if (pwDiagUnifiedMode === "matrix") {
			var qm = (document.getElementById("pw_diag_inp")?.value || "").trim();
			if (qm) {
				window.pwSyncDiagModeUI("domain");
				pwRunDiag();
			} else {
				window.pwRunMatrixSelfCheck();
			}
		} else {
			pwRunDiag();
		}
	};

	window.pwOpenDiagSpecialMenu = function(btn, ev) {
		if (!btn || typeof window.pwOpenFloatingMenu !== "function") return;
		window.pwOpenFloatingMenu(btn, "pw_diag_special_menu", [
			{ icon: "🛡", label: "" + _kwlT("DNS / IPv6 / WebRTC Leak Test") + "", onClick: function() { pwDiagReqSeq++; pwRunLeakShieldTest(); } },
			{ icon: "🌐", label: "" + _kwlT("ISP WAN & MTU Check") + "", onClick: function() { pwDiagReqSeq++; pwRunUnderlayWanCheck(btn); } },
			{ icon: "🎮", label: "" + _kwlT("FullCone / NAT Type Check") + "", onClick: function() { pwDiagReqSeq++; pwRunNatSelfCheck(); } },
			{ icon: "🔍", label: "" + _kwlT("Google Region / CN-Redirect Check") + "", onClick: function() { pwDiagReqSeq++; pwRunGoogleAreaCheck(btn); } },
			{ divider: true },
			{ icon: "📡", label: "" + _kwlT("Packet Capture (SSHDump / PCAP)") + "", onClick: function() { pwDiagReqSeq++; pwOpenPacketCapturePanel(); } }
		], ev);
	};

	window.pwOpenDiagMaintMenu = function(btn, ev) {
		if (!btn || typeof window.pwOpenFloatingMenu !== "function") return;
		window.pwOpenFloatingMenu(btn, "pw_diag_maint_menu", [
			{ icon: "🧹", label: "" + _kwlT("Flush DNS & FakeIP") + "", onClick: function() { pwFlushDnsCaches(btn); } },
			{ icon: "🩺", label: "" + _kwlT("Repair Dnsmasq") + "", onClick: function() { pwFixDnsmasqHealth(btn); } },
			{ divider: true },
			{ icon: "📦", label: "" + _kwlT("Export Redacted Diagnostics") + "", onClick: function() { pwExportDiagFromLog(btn); } }
		], ev);
	};

	function pwQuickDiag(host) {
		var inp = document.getElementById("pw_diag_inp");
		if (inp) {
			inp.value = host;
			if (pwDiagUnifiedMode === "trace") {
				window.pwRunEntryRouteTrace("input", document.getElementById("pw_diag_btn"));
			} else if (pwDiagUnifiedMode === "srs") {
				window.pwSriLookup();
			} else {
				window.pwSyncDiagModeUI("domain");
				pwRunDiag();
			}
		}
	}

	window.pwFixDnsmasqHealth = function(btn) {
		if (btn) btn.disabled = true;
		XHR.get('' + __KWL_C_log_log_0.V.url_fix_dnsmasq + '', null, function(x, res) {
			if (btn) btn.disabled = false;
			if (x && x.status === 200 && res && res.ok) {
				if (window.pwToast) window.pwToast("🩺 " + (res.message || ""), "ok");
				else alert(res.message || "OK");
			} else {
				var em = (res && res.message) || "" + _kwlT("Error") + "";
				if (window.pwToast) window.pwToast(em, "warn");
				else alert(em);
			}
		});
	};

	function pwTriggerBrowserProbe(rawInput) {
		return new Promise(function(resolve) {
			var h = String(rawInput || "").replace(/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//, "").split(/[/?#]/)[0].trim();
			if (!h || /^\d+\.\d+\.\d+\.\d+$/.test(h) || h.indexOf(":") !== -1 || typeof window.fetch !== "function") {
				resolve(false);
				return;
			}
			var done = false;
			var finish = function(triggered) { if (!done) { done = true; resolve(triggered); } };
			var timer = setTimeout(function() { finish(true); }, 550);
			try {
				fetch("https://" + h + "/favicon.ico?_kwl_diag=" + Date.now(), { mode: "no-cors", cache: "no-store" })
					.then(function() { clearTimeout(timer); setTimeout(function() { finish(true); }, 120); })
					.catch(function() { clearTimeout(timer); setTimeout(function() { finish(true); }, 120); });
			} catch (e) {
				clearTimeout(timer);
				finish(false);
			}
		});
	}

	function pwRunDiag(allowReloadRetry) {
		var inp = document.getElementById("pw_diag_inp");
		var btn = document.getElementById("pw_diag_btn");
		var box = document.getElementById("pw_diag_result");
		if (!inp || !box) return;
		var q = inp.value.trim();
		if (!q) { inp.focus(); return; }
		if (typeof window.pwOnDiagSimContextChange === "function") window.pwOnDiagSimContextChange(false);
		var simProto = pwDiagSimState.proto || "tcp";
		var simPort = Number(pwDiagSimState.port) || 443;
		var simSrc = String(pwDiagSimState.src || "").trim();
		var canBrowserProbe = (simProto === "tcp" && simPort === 443 && !simSrc);
		var mySeq = ++pwDiagReqSeq;
		if (btn) { btn.disabled = true; btn.value = "" + _kwlT("Check...") + ""; }
		box.removeAttribute("data-sri-view");
		box.style.display = "block";
		box.innerHTML = '<div style="padding:12px;opacity:0.75;">' + _kwlT("Triggering real browser probe, correlating /connections trace, and verifying DNS & outbound routing...") + '</div>';
		(canBrowserProbe ? pwTriggerBrowserProbe(q) : Promise.resolve(false)).then(function(clientProbed) {
		if (mySeq !== pwDiagReqSeq) return;
		XHR.get('' + __KWL_C_log_log_0.V.url_diag_domain + '', {
			target: q,
			proto: simProto,
			dport: String(simPort),
			src: simSrc,
			client_probed: clientProbed ? "1" : "0"
		}, function(x, res) {
			if (mySeq !== pwDiagReqSeq) return;
			if (allowReloadRetry && x && x.status === 200 && res && res.ok && res.running === false && res.verdict !== "block") {
				setTimeout(function() { if (mySeq === pwDiagReqSeq) pwRunDiag(false); }, 1250);
				return;
			}
			if (btn) { btn.disabled = false; window.pwSyncDiagModeUI(pwDiagUnifiedMode); }
			if (!x || x.status !== 200 || !res || !res.ok) {
				box.innerHTML = '<div class="alert-message warning pw-inline-alert"><div class="pw-alert-body">' + pwEsc((res && res.message) || "" + _kwlT("Error") + "") + '</div></div>';
				return;
			}
			if (Array.isArray(res.lan_candidates) && res.lan_candidates.length && typeof window.pwSyncDiagLanCandidates === "function") {
				window.pwSyncDiagLanCandidates(res.lan_candidates);
			}
			if (Array.isArray(res.shunt_rules) && res.shunt_rules.length) {
				pwShuntRulesList = res.shunt_rules;
			}
			var vPill = res.verdict === "direct"
				? '<span class="pw-pill pw-pill-green">' + _kwlT("Direct Connection") + '</span>'
				: (res.verdict === "block" ? '<span class="pw-pill pw-pill-red">' + _kwlT("Blackhole (Block)") + '</span>' : '<span class="pw-pill pw-pill-blue">' + _kwlT("Proxy") + '</span>');
			var ipsTxt = (res.resolved_ips && res.resolved_ips.length) ? res.resolved_ips.join(", ") : "" + _kwlT("No DNS record / Service stopped") + "";
			var kpHtml = res.kernel_fastpath ? ' <span class="pw-pill pw-pill-green">' + _kwlT("Mainland IP Accel") + '</span>' : '';
			var probeTxt = "-";
			if (res.http_code) {
				probeTxt = "HTTP " + res.http_code + (res.handshake_ms ? (" · " + res.handshake_ms + " ms") : "");
			} else if (res.pipeline && res.pipeline.outbound && res.pipeline.outbound.detail) {
				probeTxt = res.pipeline.outbound.detail;
			} else if (res.running && res.verdict !== "block") {
				probeTxt = "" + _kwlT("Timeout / Non-HTTPS Port") + "";
			}

			var ctxPills = [];
			var sCtx = res.sim_context || {};
			var effProto = String(sCtx.proto || simProto || "tcp").toUpperCase();
			var effPort = Number(sCtx.dport || simPort || 443);
			ctxPills.push('<span class="pw-pill ' + (effProto === "UDP" ? "pw-pill-amber" : "pw-pill-blue") + '" style="font-size:11px;">' + pwEsc(effProto + " :" + effPort) + '</span>');
			if (sCtx.src_label || simSrc) {
				ctxPills.push('<span class="pw-pill pw-pill-slate" style="font-size:11px;">📱 ' + pwEsc(sCtx.src_label || simSrc) + '</span>');
			} else {
				ctxPills.push('<span class="pw-pill pw-pill-slate" style="font-size:11px;">🌐 ' + pwEsc(_kwlT("All LAN Devices (Router View)")) + '</span>');
			}
			if (res.quic_drop_blocked) {
				ctxPills.push('<span class="pw-pill pw-pill-amber" style="font-size:11px;">⚡ ' + pwEsc(_kwlT("QUIC Fast-Reject -> HTTPS TCP :443 Fallback")) + '</span>');
			}
			if (res.outbound_udp_unsupported) {
				ctxPills.push('<span class="pw-pill pw-pill-red" style="font-size:11px;">⚠ ' + pwEsc(_kwlT("Target Outbound Disables UDP Relay")) + '</span>');
			}
			var overrideAct = "";
			if (res.custom_override_active) {
				overrideAct = '<button type="button" class="pw-bare-btn pw-pill pw-pill-amber" style="font-size:11px;cursor:pointer;" onclick="pwSwitchLogTab(\'runtime_cfg\', true)" title="' + pwEsc(_kwlT("Custom Sing-Box JSON Merge-Patch is enabled; click to inspect final merged runtime configuration")) + '">⚙ ' + pwEsc(_kwlT("Custom JSON Override Active")) + ' →</button>';
			}
			var ctxStripHtml = '<div class="pw-diag-ctx-strip"><div style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;"><span style="font-weight:600;opacity:0.8;">' + pwEsc(_kwlT("Simulation Path")) + ':</span>' + ctxPills.join("") + '</div>' + overrideAct + '</div>';

			var waterfallHtml = "";
			if (res.pipeline) {
				var stages = res.pipeline.ingress ? [
					{ num: "1", label: "" + _kwlT("1. WAN Link") + "", node: res.pipeline.wan },
					{ num: "2", label: "" + _kwlT("2. Ingress & ACL") + "", node: res.pipeline.ingress },
					{ num: "3", label: "" + _kwlT("3. DNS & FakeIP") + "", node: res.pipeline.dns },
					{ num: "4", label: "" + _kwlT("4. Route Match") + "", node: res.pipeline.route },
					{ num: "5", label: "" + _kwlT("5. Outbound Handshake") + "", node: res.pipeline.outbound }
				] : [
					{ num: "1", label: "" + _kwlT("1. WAN Link") + "", node: res.pipeline.wan },
					{ num: "2", label: "" + _kwlT("2. DNS Lookup") + "", node: res.pipeline.dns },
					{ num: "3", label: "" + _kwlT("3. Route Match") + "", node: res.pipeline.route },
					{ num: "4", label: "" + _kwlT("4. Outbound Handshake") + "", node: res.pipeline.outbound }
				];
				waterfallHtml = ctxStripHtml + '<div class="pw-diag-waterfall">';
				stages.forEach(function(st) {
					var nd = st.node || {};
					var stKey = nd.state || "skip";
					var ico = stKey === "ok" ? "✓" : (stKey === "fail" ? "✕" : (stKey === "warn" ? "!" : "–"));
					var det = nd.detail || "-";
					waterfallHtml += '<div class="pw-dw-step is-' + pwEsc(stKey) + '" title="' + pwEsc(st.label + ": " + det) + '">'
						+ '<span class="pw-dw-ico">' + ico + '</span>'
						+ '<div class="pw-dw-body">'
						+ '<div class="pw-dw-title">' + pwEsc(st.label) + '</div>'
						+ '<div class="pw-dw-sub">' + pwEsc(det) + '</div>'
						+ '</div></div>';
				});
				waterfallHtml += '</div>';
			}

			var chSelectHtml = "";
			var rulesArr = res.shunt_rules || pwShuntRulesList || [];
			if (rulesArr.length > 0) {
				chSelectHtml = '<select class="cbi-input-select" style="width:auto !important;min-width:170px;margin:0 !important;font-size:12px;" data-kind="domain" data-val="' + pwEsc(res.target) + '" onchange="if(this.value){this.setAttribute(\'data-pol\',this.value);pwExecQuickPinEl(this, true);}">'
					+ '<option value="">' + _kwlT("Pin to Shunt Channel...") + '</option>';
				rulesArr.forEach(function(sr) {
					chSelectHtml += '<option value="rule:' + pwEsc(sr.id) + '">→ ' + pwEsc(sr.remarks) + '</option>';
				});
				chSelectHtml += '</select>';
			}

			box.innerHTML = waterfallHtml + '<div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(230px,1fr));gap:10px;">'
				+ '<div style="padding:12px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.22));background:var(--pw-sub-surface,rgba(127,127,127,0.05));">'
				+ '<div style="font-size:11.5px;opacity:0.7;margin-bottom:4px;">' + _kwlT("Matched Rule") + '</div>'
				+ '<div style="font-weight:600;display:flex;flex-wrap:wrap;align-items:center;gap:6px;">' + pwEsc(res.matched_rule) + ' ' + vPill + '</div>'
				+ (res.matched_detail ? ('<div style="font-size:11.5px;opacity:0.72;margin-top:3px;">' + pwEsc(res.matched_detail) + '</div>') : '')
				+ '</div>'
				+ '<div style="padding:12px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.22));background:var(--pw-sub-surface,rgba(127,127,127,0.05));">'
				+ '<div style="font-size:11.5px;opacity:0.7;margin-bottom:4px;">' + _kwlT("DNS Resolution") + ' (127.0.0.1:' + pwEsc(res.dns_port) + ')</div>'
				+ '<div style="font-weight:600;">' + pwEsc(res.dns_channel) + '</div>'
				+ '<div style="font-size:11.5px;opacity:0.82;margin-top:3px;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;word-break:break-all;">' + pwEsc(ipsTxt) + '</div>'
				+ '</div>'
				+ '<div style="padding:12px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.22));background:var(--pw-sub-surface,rgba(127,127,127,0.05));">'
				+ '<div style="font-size:11.5px;opacity:0.7;margin-bottom:4px;">' + _kwlT("IP Classification") + '</div>'
				+ '<div style="font-weight:600;display:flex;flex-wrap:wrap;align-items:center;gap:6px;">' + pwEsc(res.ip_tag) + kpHtml + '</div>'
				+ '</div>'
				+ '<div style="padding:12px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.22));background:var(--pw-sub-surface,rgba(127,127,127,0.05));">'
				+ '<div style="font-size:11.5px;opacity:0.7;margin-bottom:4px;">' + _kwlT("Target Outbound & TLS Handshake") + '</div>'
				+ '<div style="font-weight:600;">' + pwEsc(res.outbound) + '</div>'
				+ '<div style="font-size:12px;opacity:0.85;margin-top:3px;">' + pwEsc(probeTxt) + '</div>'
				+ '</div></div>'
				+ (function() {
					var dRoot = pwExtractRootDomain(res.target);
					var dual = (!res.is_ip && dRoot && dRoot !== res.target);
					var initV = dual ? dRoot : res.target;
					var scopeSel = dual
						? ('<select class="cbi-input-select" style="width:auto !important;margin:0 !important;font-size:12px;" onchange="var v=this.value,m=this.options[this.selectedIndex].getAttribute(\'data-mode\');document.querySelectorAll(\'#pw_diag_result [data-diag-dom]\').forEach(function(e){e.setAttribute(\'data-val\',v);e.setAttribute(\'data-mode\',m);});">'
							+ '<option value="' + pwEsc(dRoot) + '" data-mode="suffix">' + pwEsc(dRoot) + ' (' + _kwlT("root & subdomains") + ')</option>'
							+ '<option value="' + pwEsc(res.target) + '" data-mode="full">' + _kwlT("Exact") + ': ' + pwEsc(res.target) + '</option></select>')
						: ('<span>(' + pwEsc(res.target) + ')</span>');
					var adjChSel = chSelectHtml.replace('data-kind="domain" data-val="' + pwEsc(res.target) + '"', 'data-diag-dom="1" data-kind="domain" data-val="' + pwEsc(initV) + '" data-mode="suffix"');
					return '<div class="pw-diag-pin-bar">'
						+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:8px;">'
						+ '<span style="font-weight:600;">📌 ' + _kwlT("One-Click Route Override") + ':</span> ' + scopeSel
						+ '<span id="pw_diag_pin_feedback" class="pw-pill pw-pill-green" style="display:none;"></span>'
						+ '</div>'
						+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;">'
						actHtml += '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:2px 8px;font-size:11.5px;" data-pt="' + pwEsc(pinTarget) + '" onclick="pwExecQuickPin(&quot;domain&quot;,this.getAttribute(&quot;data-pt&quot;),&quot;direct&quot;,&quot;&quot;,false,&quot;suffix&quot;,false,&quot;&quot;)">🏠 ' + _kwlT("Pin Direct") + '</button>';
						actHtml += '<button type="button" class="btn cbi-button cbi-button-apply" style="margin:0 !important;padding:2px 8px;font-size:11.5px;" data-pt="' + pwEsc(pinTarget) + '" onclick="pwExecQuickPin(&quot;domain&quot;,this.getAttribute(&quot;data-pt&quot;),&quot;proxy&quot;,&quot;&quot;,false,&quot;suffix&quot;,false,&quot;&quot;)">🚀 ' + _kwlT("Pin Proxy") + '</button>';
						+ '<button type="button" class="btn cbi-button cbi-button-remove" style="margin:0 !important;" data-diag-dom="1" data-kind="domain" data-val="' + pwEsc(initV) + '" data-mode="suffix" data-pol="block" onclick="pwExecQuickPinEl(this, true)">🚫 ' + _kwlT("Pin Block") + '</button>'
						+ adjChSel
						+ '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;" onclick="pwSwitchDiagUnifiedMode(\'srs\')">📦 ' + _kwlT("Rule-Set Inspector") + '</button>'
						+ '<button type="button" class="btn cbi-button cbi-button-action" style="margin:0 !important;" onclick="pwRunEntryRouteTrace(\'entry\', this, \'pw_diag_inline_trace_box\')">🛣 ' + _kwlT("Entry Route Trace") + '</button>'
						+ '</div></div><div id="pw_diag_inline_trace_box" style="display:none;margin-top:10px;"></div>';
				})();
			if (res.live_trace) {
				var lt = res.live_trace;
				var ltHtml = "";
				if (lt.matched) {
					var fipBadge = lt.is_fakeip
						? '<span class="pw-pill pw-pill-blue" style="font-size:11px;">FakeIP</span>'
						: '<span class="pw-pill pw-pill-slate" style="font-size:11px;">Real-IP</span>';
					var sniffBadge = lt.sniff_host
						? ('<span class="pw-pill pw-pill-green" style="font-size:11px;">Sniffer: ' + pwEsc(lt.sniff_host) + '</span>')
						: '<span class="pw-pill pw-pill-amber" style="font-size:11px;">' + _kwlT("Pure IP (No Sniffed Host)") + '</span>';
					ltHtml = '<div style="margin-top:10px;padding:11px 12px;border-radius:8px;border:1px solid rgba(22,163,74,0.32);background:rgba(22,163,74,0.06);font-size:12px;">'
						+ '<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:6px;">'
						+ '<b>🔗 ' + _kwlT("Real Browser Flow Verified in Sing-Box (/connections)") + '</b>'
						+ '<span style="display:inline-flex;flex-wrap:wrap;gap:5px;">' + sniffBadge + ' ' + fipBadge + '</span></div>'
						+ '<div style="margin-top:5px;opacity:0.9;">'
						+ '' + _kwlT("Client") + ': <code class="pw-priv-blur">' + pwEsc(lt.src_ip || "-") + '</code> → <code class="pw-priv-blur">' + pwEsc((lt.dst_ip || "-") + (lt.dst_port ? (":" + lt.dst_port) : "")) + '</code> (' + pwEsc(lt.proto || "TCP") + ') · '
						+ '' + _kwlT("Actual Rule") + ': <b>' + pwEsc(lt.actual_rule || "-") + '</b> · ' + _kwlT("Actual Outbound") + ': <b>' + pwEsc(lt.actual_outbound || "-") + '</b>'
						+ '</div></div>';
				} else if (lt.hint_code === "doh_or_bypass") {
					ltHtml = '<div style="margin-top:10px;padding:11px 12px;border-radius:8px;border:1px solid rgba(217,119,6,0.38);background:rgba(217,119,6,0.08);font-size:12px;">'
						+ '<b>⚠ ' + _kwlT("No Matching Browser Flow Captured in Sing-Box") + '</b>'
						+ '<div style="margin-top:4px;opacity:0.9;">' + _kwlT("Static routing expects Proxy, but your browser probe did not enter Sing-Box. Most common causes: browser built-in Secure DNS (DoH) bypassed port-53 DNS hijacking, active browser proxy extension conflict, or this device is in Kernel Direct Bypass.") + '</div>'
						+ '</div>';
				} else if (lt.hint_code === "kernel_fastpath") {
					ltHtml = '<div style="margin-top:10px;padding:10px 12px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.22));background:var(--pw-sub-surface,rgba(127,127,127,0.04));font-size:12px;opacity:0.88;">'
						+ '⚡ <b>' + _kwlT("Kernel Direct Fast-Path") + '</b>: ' + _kwlT("Mainland direct traffic bypassed user-space Sing-Box directly in nftables with zero CPU overhead.") + ''
						+ '</div>';
				}
				if (ltHtml) box.insertAdjacentHTML("beforeend", ltHtml);
			}
			if (Array.isArray(res.rule_steps) && res.rule_steps.length > 0) {
				var hitCount = 0, skipCount = 0;
				res.rule_steps.forEach(function(st) { if (st.status === "hit") hitCount++; else skipCount++; });
				var stepRows = res.rule_steps.map(function(st, idx) {
					var isHit = (st.status === "hit");
					var badge = isHit
						? '<span class="pw-pill pw-pill-green" style="font-size:10.5px;padding:0 6px;">✓ ' + pwEsc(_kwlT("Matched")) + '</span>'
						: '<span class="pw-pill pw-pill-slate" style="font-size:10.5px;padding:0 6px;">↷ ' + pwEsc(_kwlT("Skipped")) + '</span>';
					return '<div class="pw-diag-step-item' + (isHit ? ' is-hit' : '') + '">'
						+ '<span style="opacity:0.6;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;">#' + (idx + 1) + '</span>'
						+ badge
						+ '<b>' + pwEsc(st.rule || "-") + '</b>'
						+ (st.reason ? ('<span style="opacity:0.78;">· ' + pwEsc(st.reason) + '</span>') : '')
						+ (st.outbound ? ('<span style="margin-left:auto;font-weight:600;">➔ ' + pwEsc(st.outbound) + '</span>') : '')
						+ '</div>';
				}).join("");
				var openAttr = (skipCount > 0 && skipCount <= 8) ? ' open="open"' : '';
				var traceHtml = '<details class="pw-diag-step-trace"' + openAttr + '>'
					+ '<summary><span>🪜 ' + pwEsc(_kwlT("Rule Evaluation Step Trace")) + '</span>'
					+ '<span class="pw-pill pw-pill-slate" style="font-size:10.5px;">' + res.rule_steps.length + ' ' + pwEsc(_kwlT("steps")) + (skipCount > 0 ? (' · ' + skipCount + ' ' + pwEsc(_kwlT("skipped"))) : '') + '</span></summary>'
					+ '<div class="pw-diag-step-list">' + stepRows + '</div></details>';
				box.insertAdjacentHTML("beforeend", traceHtml);
			}
		});
		});
	}

	function pwScrollBottom() {
		var ta = document.getElementById("log_textarea");
		if (ta) ta.scrollTop = ta.scrollHeight;
	}

	var pwRcfgRedacted = true;
	var pwRcfgSection = "all";
	var pwRcfgRawText = "";
	var pwRcfgViewMode = "rules";
	var pwRcfgCompiledRules = [];
	var pwRcfgCatFilter = "all";

	window.pwSetRcfgViewMode = function(mode) {
		pwRcfgViewMode = (mode === "json") ? "json" : "rules";
		var seg = document.getElementById("pw_rcfg_view_seg");
		if (seg) {
			seg.querySelectorAll("button[data-rv]").forEach(function(b) {
				b.classList.toggle("is-on", b.getAttribute("data-rv") === pwRcfgViewMode);
			});
		}
		var rView = document.getElementById("pw_rcfg_rules_view");
		var secPills = document.getElementById("pw_rcfg_sec_pills");
		var ta = document.getElementById("pw_rcfg_textarea");
		if (rView) rView.style.display = (pwRcfgViewMode === "rules") ? "block" : "none";
		if (secPills) secPills.style.display = (pwRcfgViewMode === "json") ? "flex" : "none";
		if (ta) ta.style.display = (pwRcfgViewMode === "json" && pwRcfgRawText) ? "" : "none";
		pwRenderRuntimeConfig();
	};

	window.pwSetRcfgCatFilter = function(cat) {
		pwRcfgCatFilter = (pwRcfgCatFilter === cat) ? "all" : (cat || "all");
		pwRenderRuntimeConfig();
	};

	function pwRenderCompiledRulesTable(q) {
		var tbody = document.getElementById("pw_rcfg_rules_tbody");
		var specWrap = document.getElementById("pw_rcfg_spectrum_wrap");
		if (!tbody) return;
		var all = Array.isArray(pwRcfgCompiledRules) ? pwRcfgCompiledRules : [];
		var counts = { bypass: 0, proxy: 0, direct: 0, block: 0, protocol: 0 };
		all.forEach(function(r) {
			var c = r.category || "proxy";
			if (counts[c] !== undefined) counts[c]++;
		});
		if (specWrap) {
			var total = Math.max(1, all.length);
			var cats = [
				{ k: "bypass", lbl: _kwlT("Kernel Bypass"), col: "#0d9488", cls: "pw-pill-green" },
				{ k: "proxy", lbl: _kwlT("Proxy"), col: "#0284c7", cls: "pw-pill-blue" },
				{ k: "direct", lbl: _kwlT("Direct"), col: "#16a34a", cls: "pw-pill-green" },
				{ k: "block", lbl: _kwlT("Block / Reject"), col: "#dc2626", cls: "pw-pill-red" },
				{ k: "protocol", lbl: _kwlT("Sniff / DNS"), col: "#64748b", cls: "pw-pill-slate" }
			];
			var segs = "";
			var pills = '<button type="button" class="pw-bare-btn pw-pill ' + (pwRcfgCatFilter === "all" ? "pw-pill-blue" : "pw-pill-slate") + '" style="font-size:11px;cursor:pointer;" onclick="pwSetRcfgCatFilter(\'all\')">' + _kwlT("All") + ' (' + all.length + ')</button>';
			cats.forEach(function(ct) {
				var n = counts[ct.k] || 0;
				if (n <= 0) return;
				var pct = ((n / total) * 100).toFixed(1);
				segs += '<div class="pw-spec-seg" style="width:' + pct + '%;background:' + ct.col + ';" title="' + pwEsc(ct.lbl + ": " + n) + '" onclick="pwSetRcfgCatFilter(\'' + ct.k + '\')"></div>';
				var on = (pwRcfgCatFilter === ct.k);
				pills += ' <button type="button" class="pw-bare-btn pw-pill ' + (on ? ct.cls : "pw-pill-slate") + '" style="font-size:11px;cursor:pointer;" onclick="pwSetRcfgCatFilter(\'' + ct.k + '\')">' + pwEsc(ct.lbl) + ' (' + n + ')</button>';
			});
			specWrap.innerHTML = '<div class="pw-spec-rail">' + segs + '</div><div style="display:flex;flex-wrap:wrap;gap:5px;margin-top:7px;">' + pills + '</div>';
		}
		var list = all.filter(function(r) {
			if (pwRcfgCatFilter !== "all" && r.category !== pwRcfgCatFilter) return false;
			if (q) {
				var hay = ((r.seq || "") + " " + (r.matcher || "") + " " + (r.detail || "") + " " + (r.target || "") + " " + (r.source_label || "")).toLowerCase();
				if (hay.indexOf(q) === -1) return false;
			}
			return true;
		});
		if (!list.length) {
			tbody.innerHTML = '<tr class="tr placeholder"><td class="td" colspan="5" style="text-align:center;padding:16px;opacity:0.7;">' + _kwlT("No matching rules found.") + '</td></tr>';
			return;
		}
		tbody.innerHTML = list.map(function(r, idx) {
			var isK = (r.layer === "kernel");
			var plPill = isK
				? '<span class="pw-pill pw-pill-amber" style="font-size:10.5px;">⚡ L0 nftables</span>'
				: '<span class="pw-pill pw-pill-slate" style="font-size:10.5px;">📦 L1 Sing-Box</span>';
			var tCls = (r.category === "direct" || r.category === "bypass") ? "pw-pill-green" : (r.category === "block" ? "pw-pill-red" : (r.category === "protocol" ? "pw-pill-slate" : "pw-pill-blue"));
			return '<tr class="tr cbi-section-table-row cbi-rowstyle-' + (idx % 2 + 1) + '">'
				+ '<td class="td" style="text-align:left;white-space:nowrap;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-weight:700;">' + pwEsc(r.seq || "") + '</td>'
				+ '<td class="td" style="text-align:left;white-space:nowrap;">' + plPill + '</td>'
				+ '<td class="td" style="text-align:left;"><code>' + pwEsc(r.matcher || "-") + '</code>' + (r.detail ? ('<div style="font-size:11px;opacity:0.72;margin-top:2px;">' + pwEsc(r.detail) + '</div>') : '') + '</td>'
				+ '<td class="td" style="text-align:left;"><span class="pw-pill ' + tCls + '" style="font-size:11px;">' + pwEsc(r.target || "-") + '</span></td>'
				+ '<td class="td" style="text-align:right;white-space:nowrap;">' + (r.jump_url ? ('<a href="' + pwEsc(r.jump_url) + '" class="pw-pill pw-pill-slate" style="font-size:11px;text-decoration:none;">' + pwEsc(r.source_label || _kwlT("Edit")) + ' →</a>') : pwEsc(r.source_label || "-")) + '</td>'
				+ '</tr>';
		}).join("");
	}

	function pwSelectRuntimeSection(sec) {
		pwRcfgSection = sec || "all";
		var wrap = document.getElementById("pw_rcfg_sec_pills");
		if (wrap) {
			wrap.querySelectorAll("button[data-sec]").forEach(function(b) {
				var on = b.getAttribute("data-sec") === pwRcfgSection;
				b.className = "pw-bare-btn pw-pill " + (on ? "pw-pill-blue" : "pw-pill-slate");
			});
		}
		pwFetchRuntimeConfig(false);
	}

	function pwToggleRuntimeConfigRedact() {
		pwRcfgRedacted = !pwRcfgRedacted;
		var btn = document.getElementById("pw_rcfg_redact_btn");
		if (btn) {
			btn.className = "pw-bare-btn pw-pill " + (pwRcfgRedacted ? "pw-pill-green" : "pw-pill-amber");
			btn.textContent = pwRcfgRedacted ? "🔒 " + _kwlT("AST Redacted (Safe to Share)") + "" : "👁 " + _kwlT("Plaintext Shown (Do Not Share)") + "";
		}
		pwFetchRuntimeConfig(false);
	}

	function pwRenderRuntimeConfig() {
		var inp = document.getElementById("pw_rcfg_filter_inp");
		var q = inp ? String(inp.value || "").trim().toLowerCase() : "";
		if (pwRcfgViewMode === "rules") {
			pwRenderCompiledRulesTable(q);
			return;
		}
		var ta = document.getElementById("pw_rcfg_textarea");
		if (!ta) return;
		if (!q || !pwRcfgRawText) {
			ta.value = pwRcfgRawText || "";
			return;
		}
		var lines = pwRcfgRawText.split("\n");
		var keep = {};
		var hits = 0;
		for (var i = 0; i < lines.length; i++) {
			if (lines[i].toLowerCase().indexOf(q) !== -1) {
				hits++;
				var from = Math.max(0, i - 3);
				var to = Math.min(lines.length - 1, i + 3);
				for (var k = from; k <= to; k++) keep[k] = true;
			}
		}
		if (hits === 0) {
			ta.value = "// " + _kwlT("No matching lines found") + ": " + q;
			return;
		}
		var out = ["// " + _kwlT("Matched lines") + ": " + hits];
		var prev = -2;
		for (var j = 0; j < lines.length; j++) {
			if (keep[j]) {
				if (prev >= 0 && j > prev + 1) out.push("  // ...");
				out.push((j + 1) + ": " + lines[j]);
				prev = j;
			}
		}
		ta.value = out.join("\n");
	}

	function pwFetchRuntimeConfig(showToast) {
		XHR.get('' + __KWL_C_log_log_0.V.url_runtime_config_data + '', {
			redact: pwRcfgRedacted ? "1" : "0",
			section: pwRcfgSection
		}, function(x, res) {
			if (!res || !res.ok) return;
			var pEl = document.getElementById("pw_rcfg_path_txt");
			if (pEl && res.path) pEl.textContent = res.path;
			var emptyEl = document.getElementById("pw_rcfg_empty_notice");
			var ta = document.getElementById("pw_rcfg_textarea");
			var badge = document.getElementById("pw_rcfg_meta_badge");
			var rView = document.getElementById("pw_rcfg_rules_view");
			if (!res.running) {
				if (emptyEl) emptyEl.style.display = "";
				if (ta) ta.style.display = "none";
				if (rView) rView.style.display = "none";
				if (badge) badge.textContent = "0 B";
				pwRcfgRawText = "";
				pwRcfgCompiledRules = [];
				return;
			}
			if (emptyEl) emptyEl.style.display = "none";
			if (rView) rView.style.display = (pwRcfgViewMode === "rules") ? "block" : "none";
			if (ta) ta.style.display = (pwRcfgViewMode === "json") ? "" : "none";
			pwRcfgCompiledRules = Array.isArray(res.compiled_rules) ? res.compiled_rules : [];
			if (badge) badge.textContent = pwFmtBytes(res.size || 0);
			var c = res.counts || {};
			var wrap = document.getElementById("pw_rcfg_sec_pills");
			if (wrap) {
				var mapCnt = {
					dns: (c.dns_servers || 0) + "/" + (c.dns_rules || 0),
					inbounds: c.inbounds || 0,
					outbounds: c.outbounds || 0,
					route: (c.route_rules || 0) + " (" + (c.rule_sets || 0) + " srs)"
				};
				wrap.querySelectorAll("button[data-sec]").forEach(function(b) {
					var sc = b.getAttribute("data-sec");
					if (mapCnt[sc] !== undefined) {
						b.textContent = sc + " · " + mapCnt[sc];
					}
				});
			}
			pwRcfgRawText = res.content || "";
			pwRenderRuntimeConfig();
			if (showToast && window.pwToast) {
				window.pwToast("✓ " + _kwlT("Runtime configuration refreshed") + "", "ok");
			}
		});
	}

	function pwCopyRuntimeConfig() {
		var ta = document.getElementById("pw_rcfg_textarea");
		var txt = ta ? ta.value : pwRcfgRawText;
		if (!txt) return;
		if (navigator.clipboard && navigator.clipboard.writeText) {
			navigator.clipboard.writeText(txt).then(function() {
				if (window.pwToast) window.pwToast("✓ " + _kwlT("Copied to clipboard") + "", "ok");
			}).catch(function() {});
		} else if (ta) {
			ta.select();
			document.execCommand("copy");
			if (window.pwToast) window.pwToast("✓ " + _kwlT("Copied to clipboard") + "", "ok");
		}
	}

	function pwSwitchLogTab(type, isUserClick) {
		pwClosePinPopover();
		if (type === "conn") type = "conns";
		if (type === "logs") type = pwLastLogStreamSource || "main";
		if ((type === "conns" || type === "runtime_cfg") && __KWL_C_log_log_0.V.has_singbox === "0") {
			type = "main";
		}
		if (type === "dns" && (__KWL_C_log_log_0.V.simple_dns_takeover === "1" || !document.getElementById("pw_lsrc_dns"))) {
			type = "node";
			if (window.pwToast) {
				window.pwToast("ℹ " + _kwlT("DNS shunting runs natively inside Sing-Box under Simple Shunt; switched to Core Log."), "info");
			}
		}
		var isLog = (type === "main" || type === "node" || type === "dns" || type === "failover");
		if (isLog) {
			pwLastLogStreamSource = type;
			["main", "node", "failover", "dns"].forEach(function(k) {
				var btn = document.getElementById("pw_lsrc_" + k);
				if (btn) btn.classList.toggle("is-on", k === type);
			});
		}
		pwCurLogType = type;
		pwFirstLoadDone = false;
		pwRawContent = "";
		pwLastRendered = null;
		var topTab = isLog ? "logs" : type;
		document.querySelectorAll("#pw_log_tabs > li[data-log-type]").forEach(function(li) {
			li.className = (li.getAttribute("data-log-type") === topTab) ? "cbi-tab" : "cbi-tab-disabled";
		});
		try {
			if (window.sessionStorage) sessionStorage.setItem("kwl_log_last_type", type);
		} catch (e) {}
		var logToolbar = document.getElementById("pw_main_log_toolbar");
		var logTa = document.getElementById("log_textarea");
		var connsP = document.getElementById("pw_conns_panel");
		var diagP = document.getElementById("pw_diag_panel");
		var rcfgP = document.getElementById("pw_rcfg_panel");
		var lbP = document.getElementById("pw_logbook_panel");
		var sbBanner = document.getElementById("pw_log_simple_dns_banner");
		var disBanner = document.getElementById("pw_log_disabled_banner");
		if (logToolbar) logToolbar.style.display = isLog ? "flex" : "none";
		if (logTa) logTa.style.display = isLog ? "block" : "none";
		if (!isLog) {
			if (sbBanner) sbBanner.style.display = "none";
			if (disBanner) disBanner.style.display = "none";
		}
		if (connsP) connsP.style.display = (type === "conns") ? "block" : "none";
		if (diagP) diagP.style.display = (type === "diag") ? "block" : "none";
		if (rcfgP) rcfgP.style.display = (type === "runtime_cfg") ? "block" : "none";
		if (lbP) lbP.style.display = (type === "logbook") ? "block" : "none";
		if (window.history && window.history.replaceState) {
			try {
				var u = new URL(window.location.href);
				u.searchParams.delete("tab");
				if (isUserClick) {
					["mode", "extract", "target", "autorun", "q", "sort"].forEach(function(pk) { u.searchParams.delete(pk); });
				}
				if (type === pwDefaultInitialTab()) u.searchParams.delete("type");
				else u.searchParams.set("type", type);
				window.history.replaceState(null, "", u.pathname + (u.search ? u.search.replace(/\+/g, "%20") : ""));
			} catch (e) {}
		}
		if (type === "conns") {
			pwFetchConnections();
		} else if (type === "runtime_cfg") {
			pwFetchRuntimeConfig(false);
		} else if (type === "logbook") {
			pwFetchLogbook(false);
		} else if (isLog) {
			pwFetchLog(true);
		}
	}

	var pwViewClearMarkers = {};
	var pwLastRenderedPlain = "";

	function pwClearLog() {
		XHR.get('' + __KWL_C_log_log_0.V.url_clear_log + '', { type: pwCurLogType }, function(x) {
			if (x && x.status == 200) {
				delete pwViewClearMarkers[pwCurLogType];
				pwRawContent = "";
				pwRenderFilteredLog(true);
				if (window.pwToast) window.pwToast("✓ " + _kwlT("Disk log file cleared") + "", "ok");
			}
		});
	}

	function pwSplitCleanLines(raw) {
		var arr = raw ? String(raw).replace(/\r\n|\r/g, "\n").split("\n") : [];
		while (arr.length > 0 && arr[arr.length - 1] === "") arr.pop();
		return arr;
	}

	function pwClearLogView() {
		var lines = pwSplitCleanLines(pwRawContent);
		if (!lines.length) return;
		var tailAnchor = lines.slice(Math.max(0, lines.length - 3)).join("\n");
		pwViewClearMarkers[pwCurLogType] = {
			count: lines.length,
			anchor: tailAnchor
		};
		pwLastRendered = null;
		pwRenderFilteredLog(true);
		if (window.pwToast) window.pwToast("🧹 " + _kwlT("Screen cleared (log file kept on disk; new lines will appear live)") + "", "info");
	}

	function pwRestoreLogView() {
		delete pwViewClearMarkers[pwCurLogType];
		pwLastRendered = null;
		pwRenderFilteredLog(false);
	}

	function pwDownloadLog() {
		var txt = pwLastRenderedPlain || pwRawContent || "";
		if (!txt) {
			if (window.pwToast) window.pwToast("" + _kwlT("Log is currently empty") + "", "warn");
			return;
		}
		var d = new Date();
		var pad = function(n) { return n < 10 ? ("0" + n) : String(n); };
		var stamp = d.getFullYear() + pad(d.getMonth() + 1) + pad(d.getDate()) + "-" + pad(d.getHours()) + pad(d.getMinutes()) + pad(d.getSeconds());
		var fn = "kwall-" + (pwCurLogType || "main") + "-" + stamp + ".log";
		var blob = new Blob([txt + "\n"], { type: "text/plain;charset=utf-8" });
		var url = window.URL.createObjectURL(blob);
		var a = document.createElement("a");
		a.href = url;
		a.download = fn;
		document.body.appendChild(a);
		a.click();
		a.remove();
		window.URL.revokeObjectURL(url);
	}

	var pwLogShowRaw = false;
	window.pwToggleLogMask = function() {
		pwLogShowRaw = !pwLogShowRaw;
		var btn = document.getElementById("pw_log_mask_btn");
		if (btn) {
			btn.className = "pw-bare-btn pw-pill " + (pwLogShowRaw ? "pw-pill-amber" : "pw-pill-green");
			btn.textContent = pwLogShowRaw ? "👁 " + _kwlT("Showing Raw Secrets") + "" : "🛡 " + _kwlT("Credentials Masked") + "";
		}
		pwRawContent = "";
		pwLastRendered = null;
		pwFetchLog(true);
	};

	window.pwVerifyConnRouteInline = function(btn) {
		if (!btn) return;
		var q = btn.getAttribute("data-vt") || "";
		var vProto = btn.getAttribute("data-proto") || "tcp";
		var vDport = btn.getAttribute("data-dport") || "443";
		var vSip = btn.getAttribute("data-sip") || "";
		var vSname = btn.getAttribute("data-sname") || "";
		var liveVerdict = btn.getAttribute("data-verd") || "";
		var hostBox = btn.closest("td, .pw-insp-actions-host, .pw-conn-inspector");
		var box = hostBox ? hostBox.querySelector(".pw-cd-verify-res") : null;
		if (!q || !box) return;
		pwConnActionHover = true;
		btn.disabled = true;
		box.style.display = "block";
		box.innerHTML = '<span style="font-size:12px;opacity:0.78;">🧭 ' + _kwlT("Verifying live DNS & routing path for") + ' <b>' + pwEsc(q) + '</b>...</span>';
		XHR.get('' + __KWL_C_log_log_0.V.url_diag_domain + '', { target: q, proto: vProto, dport: vDport, src: vSip, client_probed: "0" }, function(x, res) {
			btn.disabled = false;
			setTimeout(function() { pwConnActionHover = false; }, 1200);
			if (!x || x.status !== 200 || !res || !res.ok) {
				box.innerHTML = '<span class="pw-text-danger" style="font-size:12px;">⚠ ' + pwEsc((res && res.message) || "" + _kwlT("Error") + "") + '</span>';
				return;
			}
			var curVerdict = res.verdict || "proxy";
			var sameVerdict = (!liveVerdict || liveVerdict === curVerdict);
			var parityPill = sameVerdict
				? '<span class="pw-pill pw-pill-green" style="font-size:11px;">✓ ' + _kwlT("Consistent with Current Rules") + '</span>'
				: '<span class="pw-pill pw-pill-amber" style="font-size:11px;">⚠ ' + _kwlT("Rule Changed Since Connection Opened") + '</span>';
			var outDet = (res.pipeline && res.pipeline.outbound && res.pipeline.outbound.detail) || curVerdict;
			box.innerHTML = '<div style="padding:7px 10px;border-radius:7px;border:1px solid rgba(127,127,127,0.22);background:rgba(127,127,127,0.06);display:flex;flex-wrap:wrap;align-items:center;gap:6px;font-size:12px;">'
				+ parityPill
				+ '<span>' + _kwlT("Matched Rule") + ': <b>' + pwEsc(res.matched_rule || "final") + '</b></span>'
				+ '<span style="opacity:0.55;">➔</span>'
				+ '<span>' + _kwlT("Target Outbound") + ': <b>' + pwEsc(outDet) + '</b></span>'
				+ (res.dns_channel ? ('<span style="opacity:0.55;">·</span><span>DNS: <code>' + pwEsc(res.dns_channel) + '</code></span>') : '')
				+ '<a href="javascript:void(0)" style="margin-left:auto;text-decoration:underline;" data-dt="' + pwEsc(res.target || q) + '" data-proto="' + pwEsc(vProto) + '" data-dport="' + pwEsc(vDport) + '" data-sip="' + pwEsc(vSip) + '" data-sname="' + pwEsc(vSname) + '" onclick="pwJumpDiagConnBtn(this, event)">' + _kwlT("Full Waterfall Diagnosis") + ' →</a>'
				+ '</div>';
		});
	};

	var pwLogbookEntries = [];
	var pwLogbookLvl = "all";
	var PW_LB_CAT_LABELS = {
		engine: "" + _kwlT("Core Lifecycle & Power") + "",
		config: "" + _kwlT("Config Validation") + "",
		daemon: "" + _kwlT("Daemon Watchdog") + "",
		sub: "" + _kwlT("Subscription Sync") + "",
		rule: "" + _kwlT("Ruleset Update") + ""
	};

	function pwSyncLogbookTabBadge(warnCnt, errCnt) {
		var pill = document.getElementById("pw_logbook_tab_cnt");
		if (!pill) return;
		var total = (Number(warnCnt) || 0) + (Number(errCnt) || 0);
		if (total <= 0) {
			pill.style.display = "none";
			return;
		}
		pill.textContent = "⚠ " + String(total);
		pill.className = "pw-pill " + ((Number(errCnt) || 0) > 0 ? "pw-pill-red" : "pw-pill-amber");
		pill.style.display = "inline-flex";
	}

	window.pwSetLogbookLevel = function(lv) {
		pwLogbookLvl = lv || "all";
		document.querySelectorAll("#pw_lb_lvl_pills > button[data-lv]").forEach(function(b) {
			b.className = "pw-bare-btn pw-pill " + (b.getAttribute("data-lv") === pwLogbookLvl ? "pw-pill-blue" : "pw-pill-slate");
		});
		pwRenderLogbook();
	};

	window.pwRenderLogbook = function() {
		var tbody = document.getElementById("pw_lb_tbody");
		var cntEl = document.getElementById("pw_lb_count_badge");
		if (!tbody) return;
		var catSel = document.getElementById("pw_lb_cat_sel");
		var catFilter = (catSel && catSel.value) || "all";
		var filtered = pwLogbookEntries.filter(function(e) {
			if (!e) return false;
			var lv = String(e.level || "info");
			if (pwLogbookLvl === "error" && lv !== "error") return false;
			if (pwLogbookLvl === "warn" && lv !== "warn" && lv !== "error") return false;
			var kindFull = String(e.kind || e.category || "");
			var cat = kindFull.split(".")[0];
			if (catFilter !== "all" && cat !== catFilter) return false;
			return true;
		});
		if (cntEl) {
			cntEl.textContent = (filtered.length !== pwLogbookEntries.length)
				? (filtered.length + " / " + pwLogbookEntries.length)
				: String(pwLogbookEntries.length);
		}
		if (!filtered.length) {
			tbody.innerHTML = '<tr class="tr placeholder"><td class="td" colspan="5" style="text-align:center;padding:18px;opacity:0.72;">' + _kwlT("No abnormal lifecycle, watchdog, or update faults recorded.") + '</td></tr>';
			return;
		}
		var html = "";
		filtered.forEach(function(e, idx) {
			var lastMs = (Number(e.last_ts) || 0) * 1000;
			var firstMs = (Number(e.first_ts) || 0) * 1000;
			var recTs = Number(e.recovered_ts) || 0;
			var isRecovered = (recTs > 0 && recTs >= (Number(e.last_ts) || 0));
			var timeTxt = lastMs > 0 ? pwFmtFullDateTime(lastMs) : "-";
			var spanSub = "";
			if ((Number(e.count) || 1) > 1 && firstMs > 0 && firstMs < lastMs) {
				spanSub = '<div style="font-size:11px;opacity:0.66;">' + _kwlT("First") + ': ' + pwEsc(pwFmtFullDateTime(firstMs)) + '</div>';
			}
			var lv = String(e.level || "info");
			var lvCls = (lv === "error") ? "pw-pill-red" : ((lv === "warn") ? "pw-pill-amber" : "pw-pill-blue");
			var lvLbl = lv.toUpperCase();
			var recHtml = isRecovered
				? (' <span class="pw-pill pw-pill-green" style="font-size:10.5px;" title="' + pwEsc(pwFmtFullDateTime(recTs * 1000)) + '">✓ ' + _kwlT("Recovered") + '</span>')
				: '';
			var kindFull = String(e.kind || e.category || "engine.event");
			var catPrefix = kindFull.split(".")[0];
			var catHuman = PW_LB_CAT_LABELS[catPrefix] || catPrefix;
			var subjTxt = String(e.subject || e.title || "");
			var msgTxt = String(e.msg || e.detail || "");
			var cntNum = Math.max(1, Number(e.count) || 1);
			var cntPillCls = (cntNum > 3 && !isRecovered && lv !== "info") ? "pw-pill-amber" : "pw-pill-slate";
			html += '<tr class="tr cbi-section-table-row cbi-rowstyle-' + (idx % 2 + 1) + '">'
				+ '<td class="td" style="text-align:left;white-space:nowrap;font-size:12px;font-variant-numeric:tabular-nums;">' + pwEsc(timeTxt) + spanSub + '</td>'
				+ '<td class="td" style="text-align:left;white-space:nowrap;"><span class="pw-pill ' + lvCls + '" style="font-size:11px;">' + pwEsc(lvLbl) + '</span>' + recHtml + '</td>'
				+ '<td class="td" style="text-align:left;font-size:12px;"><div style="font-weight:600;">' + pwEsc(catHuman) + '</div><div style="font-size:11px;opacity:0.65;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;">' + pwEsc(kindFull) + '</div></td>'
				+ '<td class="td" style="text-align:left;font-size:12.5px;">'
				+ (subjTxt ? ('<span class="pw-pill pw-pill-slate" style="font-size:10.5px;margin-right:5px;">' + pwEsc(subjTxt) + '</span>') : '')
				+ '<span style="font-weight:500;word-break:break-all;">' + pwEsc(msgTxt) + '</span>'
				+ '</td>'
				+ '<td class="td" style="text-align:right;white-space:nowrap;"><span class="pw-pill ' + cntPillCls + '" style="font-size:11.5px;font-variant-numeric:tabular-nums;">×' + cntNum + '</span></td>'
				+ '</tr>';
		});
		tbody.innerHTML = html;
	};

	var pwCronLedgerEntries = [];
	var pwCronLedgerFilter = "all";

	window.pwSetCronLedgerFilter = function(ct) {
		pwCronLedgerFilter = ct || "all";
		var wrap = document.getElementById("pw_cron_filter_pills");
		if (wrap) {
			wrap.querySelectorAll("button[data-ct]").forEach(function(b) {
				var active = (b.getAttribute("data-ct") === pwCronLedgerFilter);
				b.className = "pw-bare-btn pw-pill " + (active ? "pw-pill-blue" : "pw-pill-slate");
			});
		}
		window.pwRenderCronLedger();
	};

	function pwFmtDateTime(ms) {
		var dt = new Date(ms);
		if (isNaN(dt.getTime())) return "-";
		var pad = function(n) { return n < 10 ? ("0" + n) : String(n); };
		return dt.getFullYear() + "-" + pad(dt.getMonth() + 1) + "-" + pad(dt.getDate())
			+ " " + pad(dt.getHours()) + ":" + pad(dt.getMinutes()) + ":" + pad(dt.getSeconds());
	}

	window.pwRenderCronLedger = function() {
		var tbody = document.getElementById("pw_cron_ledger_tbody");
		if (!tbody) return;
		var list = pwCronLedgerEntries.filter(function(it) {
			if (!it || typeof it !== "object") return false;
			if (pwCronLedgerFilter !== "all" && String(it.task || "") !== pwCronLedgerFilter) return false;
			return true;
		});
		if (!list.length) {
			tbody.innerHTML = '<tr class="tr placeholder"><td class="td" colspan="5" style="text-align:center;padding:16px;opacity:0.72;">' + _kwlT("No subscription or ruleset update runs recorded in this boot session yet.") + '</td></tr>';
			return;
		}
		var html = "";
		list.forEach(function(it, idx) {
			var tsNum = Number(it.ts) || 0;
			var timeStr = tsNum > 946684800 ? pwFmtDateTime(tsNum * 1000) : "-";
			var isRule = (String(it.task) === "rule");
			var taskLbl = isRule ? "" + _kwlT("Ruleset Update") + "" : "" + _kwlT("Subscription Sync") + "";
			var trig = String(it.trigger || "cron");
			var trigLbl = (trig === "manual" || trig === "quickstart") ? "" + _kwlT("Manual") + "" : "" + _kwlT("Scheduled") + "";
			var durMs = Math.max(0, Number(it.duration_ms) || 0);
			var durStr = durMs >= 1000 ? ((durMs / 1000).toFixed(2) + " s") : (durMs + " ms");
			var st = String(it.status || "ok");
			var stCls = "pw-pill-green";
			var stLbl = "" + _kwlT("Success") + "";
			if (st === "unchanged") { stCls = "pw-pill-slate"; stLbl = "304 / " + _kwlT("Unchanged") + ""; }
			else if (st === "warn") { stCls = "pw-pill-amber"; stLbl = "" + _kwlT("Partial") + ""; }
			else if (st === "error") { stCls = "pw-pill-red"; stLbl = "" + _kwlT("Failed") + ""; }
			var tgt = String(it.target || "");
			var sum = String(it.summary || "");
			html += '<tr class="tr cbi-section-table-row cbi-rowstyle-' + (idx % 2 + 1) + '">'
				+ '<td class="td" style="text-align:left;white-space:nowrap;font-size:12px;font-variant-numeric:tabular-nums;">' + pwEsc(timeStr) + '</td>'
				+ '<td class="td" style="text-align:left;white-space:nowrap;font-size:12px;"><b>' + pwEsc(taskLbl) + '</b> <span class="pw-pill pw-pill-slate" style="font-size:10.5px;">' + pwEsc(trigLbl) + '</span></td>'
				+ '<td class="td" style="text-align:left;white-space:nowrap;font-size:12px;font-variant-numeric:tabular-nums;"><code>' + pwEsc(durStr) + '</code></td>'
				+ '<td class="td" style="text-align:left;white-space:nowrap;"><span class="pw-pill ' + stCls + '" style="font-size:11px;">' + pwEsc(stLbl) + '</span></td>'
				+ '<td class="td" style="text-align:left;font-size:12.5px;">'
				+ (tgt ? ('<span class="pw-pill pw-pill-slate" style="font-size:10.5px;margin-right:5px;">' + pwEsc(tgt) + '</span>') : '')
				+ '<span>' + pwEsc(sum) + '</span></td>'
				+ '</tr>';
		});
		tbody.innerHTML = html;
	};

	window.pwClearCronLedger = function() {
		var fd = new FormData();
		fd.append("act", "clear_cron");
		fetch('' + __KWL_C_log_log_0.V.url_logbook_action + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (res && res.ok) {
					pwCronLedgerEntries = [];
					window.pwRenderCronLedger();
					if (window.pwToast) window.pwToast("🧹 " + _kwlT("Update execution ledger cleared") + "", "ok");
				}
			});
	};

	
	window.pwFetchOutboundLedger = function() {
		var tb = document.getElementById("pw_outbound_ledger_tbody");
		var u = __KWL_C_log_log_0.V.url_outbound_ledger_data;
		if (!tb || !u) return;
		var manualOverview = false;
		try { manualOverview = !!(window.localStorage && localStorage.getItem("kwl_manual_ext_probe") === "1"); } catch (e) {}
		XHR.get(u, null, function(x, res) {
			if (!x || x.status !== 200 || !res || !res.ok || !Array.isArray(res.items)) return;
			tb.innerHTML = res.items.map(function(it, idx) {
				var st = it.state || "manual";
				if (it.id === "overview_probe" && manualOverview) st = "manual";
				var stPill = st === "active"
					? '<span class="pw-pill pw-pill-green" style="font-size:10.5px;">● ' + _kwlT("Active") + '</span>'
					: (st === "on_open"
						? '<span class="pw-pill pw-pill-blue" style="font-size:10.5px;">⚡ ' + _kwlT("On Page Open") + '</span>'
						: (st === "manual"
							? '<span class="pw-pill pw-pill-slate" style="font-size:10.5px;">⏸ ' + _kwlT("Manual Only") + '</span>'
							: '<span class="pw-pill pw-pill-slate" style="font-size:10.5px;">○ ' + _kwlT("Off") + '</span>'));
				var ep = it.exit_path || "proxy_tunnel";
				var epPill = ep === "direct_wan"
					? '<span class="pw-pill pw-pill-amber" style="font-size:10.5px;">🏠 ' + _kwlT("Physical WAN Direct") + '</span>'
					: (ep === "proxy_tunnel"
						? '<span class="pw-pill pw-pill-blue" style="font-size:10.5px;">🚀 ' + _kwlT("Proxy Tunnel") + '</span>'
						: '<span class="pw-pill pw-pill-slate" style="font-size:10.5px;">⇄ ' + _kwlT("Per-Feed / Hybrid") + '</span>');
				var trigTxt = (it.id === "overview_probe" && manualOverview) ? _kwlT("Paused on Load (Manual Click Only)") : (it.trigger || "-");
				return '<tr class="tr cbi-section-table-row cbi-rowstyle-' + (idx % 2 + 1) + '">'
					+ '<td class="td" style="text-align:left;"><div><b>' + pwEsc(it.title || "") + '</b> ' + stPill + '</div>'
					+ (it.note ? ('<div style="font-size:11px;opacity:0.72;margin-top:2px;">' + pwEsc(it.note) + '</div>') : '') + '</td>'
					+ '<td class="td" style="text-align:left;font-size:12px;">' + pwEsc(trigTxt) + '</td>'
					+ '<td class="td" style="text-align:left;white-space:nowrap;">' + epPill + '</td>'
					+ '<td class="td" style="text-align:left;font-size:11.5px;"><code>' + pwEsc(it.targets || "-") + '</code></td>'
					+ '<td class="td" style="text-align:right;white-space:nowrap;">' + (it.jump_url ? ('<a href="' + pwEsc(it.jump_url) + '" class="pw-pill pw-pill-slate" style="font-size:11px;text-decoration:none;">' + _kwlT("Configure") + ' →</a>') : '-') + '</td>'
					+ '</tr>';
			}).join("");
		});
	};

	window.pwFetchLogbook = function(showToast) {
		XHR.get('' + __KWL_C_log_log_0.V.url_logbook_action + '', { act: "list" }, function(x, res) {
			if (!x || x.status !== 200 || !res || !res.ok) return;
			pwLogbookEntries = Array.isArray(res.entries) ? res.entries : [];
			pwCronLedgerEntries = Array.isArray(res.cron_ledger) ? res.cron_ledger : [];
			pwSyncLogbookTabBadge(res.warn_count, res.error_count);
			pwRenderLogbook();
			window.pwRenderCronLedger();
			window.pwFetchOutboundLedger();
			if (showToast && window.pwToast) window.pwToast("✓ " + _kwlT("Event Logbook refreshed") + "", "ok");
		});
	};

	window.pwClearLogbook = function() {
		var fd = new FormData();
		fd.append("act", "clear");
		fetch('' + __KWL_C_log_log_0.V.url_logbook_action + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (res && res.ok) {
					pwLogbookEntries = [];
					pwSyncLogbookTabBadge(0, 0);
					pwRenderLogbook();
					if (window.pwToast) window.pwToast("🧹 " + _kwlT("Event Logbook cleared") + "", "ok");
				}
			});
	};

	var pwLogFilterLvl = "all";
	var pwLogFrozen = false;
	var pwLogMouseDown = false;
	var pwPendingContent = null;
	var pwFrozenBaseLines = 0;

	function pwClassifyLogLine(line) {
		var l = String(line || "");
		if (/\b(ERROR|FATAL|PANIC)\b/i.test(l) || /失败|错误|异常|熔断/.test(l)) return "error";
		if (/\bWARN(ING)?\b/i.test(l) || /警告|跳过|丢弃|回退/.test(l)) return "warn";
		return "info";
	}

	function pwFormatLocalPad(n) {
		return n < 10 ? ("0" + n) : String(n);
	}

	var pwLogNodeMap = {};

	window.pwProbeNodeFromLog = function(nid, btn) {
		if (!nid || !btn) return;
		var u = __KWL_C_log_log_0.V.url_urltest_node;
		if (!u) return;
		btn.disabled = true;
		var orig = btn.textContent;
		btn.textContent = "⏳ " + _kwlT("Check...") + "";
		XHR.get(u, { id: nid }, function(x, res) {
			btn.disabled = false;
			if (x && x.status === 200 && res && res.use_time != null && String(res.use_time).trim() !== "") {
				btn.textContent = "✓ " + parseInt(res.use_time, 10) + " ms";
				if (window.pwToast) window.pwToast("⚡ " + (pwLogNodeMap[nid] || nid) + ": " + parseInt(res.use_time, 10) + " ms", "ok");
			} else {
				var errTxt = (res && res.error_label) ? res.error_label : _kwlT("Timeout");
				btn.textContent = "✕ " + errTxt;
				if (window.pwToast) window.pwToast("⚠ " + (pwLogNodeMap[nid] || nid) + ": " + errTxt, "warn");
			}
		});
	};

	window.pwDiagnoseHostFromLog = function(host) {
		if (!host) return;
		pwSwitchLogTab("diag", true);
		var inp = document.getElementById("pw_diag_inp");
		if (inp) {
			inp.value = host;
			pwRunDiag(true);
		}
	};

	window.pwToggleLogLineAttr = function(el) {
		if (!el) return;
		if (window.getSelection && String(window.getSelection().toString() || "").length > 0) return;
		var nxt = el.nextElementSibling;
		if (nxt && nxt.classList && nxt.classList.contains("pw-log-attr-bar")) {
			nxt.remove();
			return;
		}
		var raw = el.getAttribute("data-raw") || el.textContent || "";
		var hitNid = "";
		var mTag = raw.match(/\[(?:spl-|kwl-live-|urltest-|fallback-|ut-auto-)?([A-Za-z0-9_]{4,32})\]/);
		if (mTag && pwLogNodeMap[mTag[1]]) {
			hitNid = mTag[1];
		} else {
			var keys = Object.keys(pwLogNodeMap);
			for (var ki = 0; ki < keys.length; ki++) {
				if (raw.indexOf(keys[ki]) !== -1) { hitNid = keys[ki]; break; }
			}
		}
		var hitHost = "";
		var mDom = raw.match(/(?:for|to|dial\s+(?:tcp|udp)4?6?|host[=:\s]+)\s*([a-zA-Z0-9][a-zA-Z0-9._-]*\.[a-zA-Z]{2,24})(?::\d+)?/i)
			|| raw.match(/\b([a-zA-Z0-9][a-zA-Z0-9-]{1,62}(?:\.[a-zA-Z0-9-]{1,62})+)(?::\d+)?\b/);
		if (mDom && mDom[1] && !/\.(lua|sh|json|srs|log)$/i.test(mDom[1])) {
			hitHost = mDom[1];
		}
		if (!hitNid && !hitHost) return;

		var bar = document.createElement("div");
		bar.className = "pw-log-attr-bar";
		var parts = ['<span style="font-weight:600;opacity:0.82;">🔎 ' + _kwlT("Quick Attribution") + ':</span>'];
		if (hitNid) {
			parts.push('<span class="pw-pill pw-pill-blue" style="font-size:11px;">' + pwEsc(pwLogNodeMap[hitNid] || hitNid) + '</span>');
			parts.push('<button type="button" class="btn cbi-button cbi-button-action" style="margin:0 !important;padding:1px 8px;font-size:11px;" data-nid="' + pwEsc(hitNid) + '" onclick="pwProbeNodeFromLog(this.getAttribute(&quot;data-nid&quot;), this)">⚡ ' + _kwlT("Test This Node") + '</button>');
		}
		if (hitHost) {
			parts.push('<code>' + pwEsc(hitHost) + '</code>');
			parts.push('<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:1px 8px;font-size:11px;" data-dh="' + pwEsc(hitHost) + '" onclick="pwDiagnoseHostFromLog(this.getAttribute(&quot;data-dh&quot;))">🧭 ' + _kwlT("Diagnose Target") + '</button>');
		}
		bar.innerHTML = parts.join(" ");
		el.insertAdjacentElement("afterend", bar);
	};

	function pwFormatSemanticLogLineHtml(line) {
		var s = String(line || "");
		if (/^===\s*\[.*\]\s*===$/.test(s)) {
			return '<div class="pw-log-ln is-sec">' + pwEsc(s) + '</div>';
		}
		var lv = pwClassifyLogLine(s);
		var rowCls = "pw-log-ln" + (lv === "error" ? " is-err" : (lv === "warn" ? " is-warn" : ""));
		var tsDisp = "";
		var rest = s;

		// 1. ISO-8601 timestamp (e.g. 2026-04-12T03:21:09Z or 2026-04-12T11:21:09+08:00) -> convert to browser local timezone
		var mIso = s.match(/^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:?\d{2}))\s+(.*)$/);
		if (mIso) {
			var dt = new Date(mIso[1]);
			if (!isNaN(dt.getTime())) {
				tsDisp = pwFormatLocalPad(dt.getMonth() + 1) + "-" + pwFormatLocalPad(dt.getDate())
					+ " " + pwFormatLocalPad(dt.getHours()) + ":" + pwFormatLocalPad(dt.getMinutes()) + ":" + pwFormatLocalPad(dt.getSeconds());
				rest = mIso[2];
			}
		}
		// 2. Sing-Box offset prefix (e.g. +0800 2026-04-12 11:21:09 INFO ...)
		if (!tsDisp) {
			var mSb = s.match(/^([+-]\d{4})\s+(\d{4})-(\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2})\s+(.*)$/);
			if (mSb) {
				tsDisp = mSb[3];
				rest = mSb[4];
			}
		}
		// 3. KWall script timestamp (e.g. 2026-04-12 11:21:09: ...)
		if (!tsDisp) {
			var mKw = s.match(/^\d{4}-(\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2}):?\s+(.*)$/);
			if (mKw) {
				tsDisp = mKw[1];
				rest = mKw[2];
			}
		}

		var bodyHtml = pwEsc(rest)
			.replace(/\b(FATAL|PANIC|ERROR)\b/g, '<span class="pw-log-tag-err">$1</span>')
			.replace(/\b(WARN(?:ING)?)\b/g, '<span class="pw-log-tag-warn">$1</span>')
			.replace(/\b(INFO)\b/g, '<span class="pw-log-tag-info">$1</span>');
		if (Object.keys(pwLogNodeMap).length > 0 && bodyHtml.indexOf("[") !== -1) {
			bodyHtml = bodyHtml.replace(/\[((?:spl-|kwl-live-|urltest-|fallback-|ut-auto-)?([A-Za-z0-9_]{4,32}))\]/g, function(full, rawTag, nid) {
				var rmk = pwLogNodeMap[nid];
				return rmk ? ('[' + rawTag + ']<span class="pw-log-node-hint">⟨' + pwEsc(rmk) + '⟩</span>') : full;
			});
		}
		var tsHtml = tsDisp ? ('<span class="pw-log-ts">' + pwEsc(tsDisp) + '</span>') : '';
		var clickAttr = (lv === "error" || lv === "warn")
			? (' data-raw="' + pwEsc(rest.slice(0, 360)) + '" onclick="pwToggleLogLineAttr(this)" title="' + pwEsc(_kwlT("Click to extract outbound node / domain actions")) + '"')
			: '';
		return '<div class="' + rowCls + '"' + clickAttr + '>' + tsHtml + bodyHtml + '</div>';
	}

	function pwSetLogFilterLevel(lv) {
		pwLogFilterLvl = lv || "all";
		var wrap = document.getElementById("pw_log_lvl_pills");
		if (wrap) {
			wrap.querySelectorAll("button[data-lv]").forEach(function(b) {
				var on = b.getAttribute("data-lv") === pwLogFilterLvl;
				b.className = "pw-bare-btn pw-pill " + (on ? "pw-pill-blue" : "pw-pill-slate");
			});
		}
		pwRenderFilteredLog(false);
	}

	function pwGetSelectedLogText() {
		var ta = document.getElementById("log_textarea");
		if (!ta || !window.getSelection) return "";
		var sel = window.getSelection();
		if (!sel || sel.rangeCount === 0 || sel.isCollapsed) return "";
		if (!ta.contains(sel.anchorNode) && !ta.contains(sel.focusNode)) return "";
		return String(sel.toString() || "");
	}

	function pwCopyFilteredLog(btn) {
		var sel = pwGetSelectedLogText() || pwLastRenderedPlain;
		if (!sel) return;
		var orig = btn.textContent;
		var done = function() {
			btn.textContent = "✓ " + _kwlT("Copied!") + "";
			setTimeout(function() { btn.textContent = orig; }, 1200);
		};
		if (navigator.clipboard && navigator.clipboard.writeText) {
			navigator.clipboard.writeText(sel).then(done);
		} else {
			var tmp = document.createElement("textarea");
			tmp.value = sel;
			document.body.appendChild(tmp);
			tmp.select();
			try { document.execCommand("copy"); done(); } catch (e) {}
			tmp.remove();
		}
	}

	function pwHasLogSelection() {
		var ta = document.getElementById("log_textarea");
		if (!ta || ta.style.display === "none") return false;
		if (pwLogMouseDown) return true;
		return pwGetSelectedLogText().length > 0;
	}

	function pwUpdateFreezeIndicator() {
		var pill = document.getElementById("pw_log_freeze_pill");
		if (!pill) return;
		if (!pwLogFrozen) {
			pill.style.display = "none";
			return;
		}
		var newCnt = 0;
		if (typeof pwPendingContent === "string") {
			var nl = pwPendingContent ? pwPendingContent.replace(/\r\n|\r/g, "\n").split("\n").length : 0;
			newCnt = Math.max(0, nl - pwFrozenBaseLines);
		}
		pill.style.display = "inline-flex";
		pill.textContent = "⏸ " + _kwlT("Selection Paused") + "" + (newCnt > 0 ? (" · +" + newCnt + " " + _kwlT("queued") + " [" + _kwlT("Resume") + "]") : " [" + _kwlT("Resume") + "]");
	}

	function pwResumeFrozenLog() {
		pwLogFrozen = false;
		pwLogMouseDown = false;
		if (window.getSelection) {
			try {
				var sel = window.getSelection();
				if (sel && !sel.isCollapsed) sel.removeAllRanges();
			} catch (e) {}
		}
		if (typeof pwPendingContent === "string") {
			pwRawContent = pwPendingContent;
			pwPendingContent = null;
			pwRenderFilteredLog(true);
		}
		pwUpdateFreezeIndicator();
	}

	function pwApplyLogFilter() {
		pwRenderFilteredLog(false);
	}

	function pwApplyViewWatermark(allLines) {
		var mk = pwViewClearMarkers[pwCurLogType];
		var restorePill = document.getElementById("pw_log_restore_view_pill");
		if (!mk || !allLines.length) {
			if (restorePill) restorePill.style.display = "none";
			return { lines: allLines, hiddenCount: 0 };
		}
		var cutIdx = 0;
		if (mk.anchor) {
			var joined = allLines.join("\n");
			var pos = joined.lastIndexOf(mk.anchor);
			if (pos !== -1) {
				var afterPos = pos + mk.anchor.length;
				var prefix = joined.slice(0, afterPos);
				cutIdx = prefix ? prefix.split("\n").length : 0;
			} else if (allLines.length >= mk.count) {
				cutIdx = mk.count;
			}
		}
		if (cutIdx <= 0) {
			if (restorePill) restorePill.style.display = "none";
			return { lines: allLines, hiddenCount: 0 };
		}
		if (restorePill) {
			restorePill.style.display = "inline-flex";
			restorePill.textContent = "↺ " + _kwlT("Hidden") + " " + cutIdx;
		}
		return { lines: allLines.slice(cutIdx), hiddenCount: cutIdx };
	}

	var PW_LOG_DOM_TAIL_CAP = 600;
	function pwRenderFilteredLog(forceScroll) {
		var ta = document.getElementById("log_textarea");
		if (!ta) return;
		var inp = document.getElementById("pw_log_filter_inp");
		var rawKw = inp ? inp.value.trim() : "";
		var kw = rawKw.toLowerCase();
		var logRe = null;
		var logReErr = "";
		if (pwLogRegexOn && rawKw) {
			var lRx = window.pwCompileSafeRegex ? window.pwCompileSafeRegex(rawKw) : { ok: false, re: null, error: "Regex unavailable" };
			if (lRx.ok) logRe = lRx.re;
			else logReErr = lRx.error || "Invalid regex";
		}
		if (inp) {
			inp.classList.toggle("pw-regex-invalid", !!logReErr);
			inp.title = logReErr ? ("" + _kwlT("Invalid regular expression") + ": " + logReErr) : "";
		}
		var rawLines = pwSplitCleanLines(pwRawContent);
		var wm = pwApplyViewWatermark(rawLines);
		var allLines = wm.lines;
		var cntAll = 0, cntWarnPlus = 0, cntErr = 0;
		var outLines = allLines.filter(function(line) {
			var kwOk = true;
			if (rawKw && !logReErr) {
				if (pwLogRegexOn && logRe) {
					kwOk = window.pwTestSafeRegex ? window.pwTestSafeRegex(logRe, line) : logRe.test(String(line || "").slice(0, 512));
				} else {
					kwOk = line.toLowerCase().indexOf(kw) !== -1;
				}
			}
			if (!kwOk) return false;
			cntAll++;
			var lv = pwClassifyLogLine(line);
			if (lv === "error") { cntErr++; cntWarnPlus++; }
			else if (lv === "warn") { cntWarnPlus++; }
			if (pwLogFilterLvl === "error" && lv !== "error") return false;
			if (pwLogFilterLvl === "warn" && lv !== "warn" && lv !== "error") return false;
			return true;
		});
		var lvlWrap = document.getElementById("pw_log_lvl_pills");
		if (lvlWrap) {
			lvlWrap.querySelectorAll("button[data-lv]").forEach(function(b) {
				var k = b.getAttribute("data-lv");
				if (k === "all") b.textContent = _kwlT("All") + " (" + cntAll + ")";
				else if (k === "warn") b.textContent = "WARN+ (" + cntWarnPlus + ")";
				else if (k === "error") b.textContent = "ERROR (" + cntErr + ")";
			});
		}
		var badge = document.getElementById("pw_log_lines_badge");
		if (badge) {
			badge.textContent = (kw || pwLogFilterLvl !== "all") ? (outLines.length + " / " + allLines.length) : String(allLines.length);
		}
		var rendered = outLines.join("\n");
		pwLastRenderedPlain = rendered;
		var renderSig = rendered + "|" + wm.hiddenCount;
		if (renderSig === pwLastRendered && !forceScroll) return;
		var autoChk = document.getElementById("pw_autoscroll_chk");
		var autoOn = !autoChk || autoChk.checked;
		var wasBottom = (ta.scrollTop + ta.clientHeight >= ta.scrollHeight - 28);
		pwLastRendered = renderSig;

		var sliceStart = Math.max(0, outLines.length - PW_LOG_DOM_TAIL_CAP);
		var domParts = [];
		if (sliceStart > 0) {
			domParts.push('<div class="pw-log-ln" style="opacity:0.62;font-style:italic;">… ' + _kwlT("Showing latest") + ' ' + PW_LOG_DOM_TAIL_CAP + ' / ' + outLines.length + ' ' + _kwlT("lines (use Filter, Copy, or Download for full history)") + '</div>');
		}
		for (var i = sliceStart; i < outLines.length; i++) {
			domParts.push(pwFormatSemanticLogLineHtml(outLines[i]));
		}
		if (domParts.length) {
			ta.innerHTML = domParts.join("");
		} else if (pwCurLogType === "failover" && __KWL_C_log_log_0.V.fo_on === "0") {
			ta.innerHTML = '<div class="pw-log-ln" style="opacity:0.78;">' + pwEsc(_kwlT("Smart Optimal is currently disabled; no probe or failover logs have been generated yet."))
				+ (__KWL_C_log_log_0.V.url_failover ? (' <a href="' + pwEsc(__KWL_C_log_log_0.V.url_failover) + '" style="font-weight:600;text-decoration:underline;">' + pwEsc(_kwlT("Configure Smart Optimal")) + ' →</a>') : '')
				+ '</div>';
		} else {
			ta.innerHTML = '<div class="pw-log-ln" style="opacity:0.55;">' + _kwlT("No log entries to display.") + '</div>';
		}

		if (!pwFirstLoadDone) {
			pwFirstLoadDone = true;
			if (autoOn) pwScrollBottom();
		} else if (autoOn && (forceScroll || wasBottom)) {
			pwScrollBottom();
		}
	}

	function pwToggleCurrentLog(enable) {
		if (pwCurLogType === "main" || pwCurLogType === "failover" || pwToggling) return;
		pwToggling = true;
		var btn = document.getElementById(enable ? "pw_enable_log_btn" : "pw_disable_log_btn");
		if (btn) btn.disabled = true;
		var lvlSel = document.getElementById("pw_loglevel_sel");
		XHR.get('' + __KWL_C_log_log_0.V.url_log_center_toggle + '', {
			type: pwCurLogType,
			enable: enable ? "1" : "0",
			loglevel: (pwCurLogType === "node" && lvlSel) ? lvlSel.value : ""
		}, function() {
			pwToggling = false;
			if (btn) btn.disabled = false;
			setTimeout(function() { pwFetchLog(true); }, 900);
		});
	}

	function pwChangeLogLevel(lvl) {
		if (pwCurLogType !== "node" || pwToggling) return;
		XHR.get('' + __KWL_C_log_log_0.V.url_log_center_toggle + '', {
			type: "node",
			enable: "1",
			loglevel: lvl
		}, function() {
			setTimeout(function() { pwFetchLog(true); }, 900);
		});
	}

	var pwLogInFlight = false;
	var pwLogInFlightTs = 0;

	function pwFetchLog(forceScroll) {
		if (!forceScroll && document.visibilityState === "hidden") return;
		var nowMs = Date.now();
		if (!forceScroll && pwLogInFlight && (nowMs - pwLogInFlightTs) < 10000) return;
		pwLogInFlight = true;
		pwLogInFlightTs = nowMs;
		var reqType = pwCurLogType;
		XHR.get('' + __KWL_C_log_log_0.V.url_log_center_data + '', { type: reqType, raw: pwLogShowRaw ? "1" : "0" }, function(x, data) {
			pwLogInFlight = false;
			if (!x || x.status !== 200 || !data || reqType !== pwCurLogType) return;
			if (data.node_map && typeof data.node_map === "object") pwLogNodeMap = data.node_map;
			var dotNode = document.getElementById("pw_dot_node");
			var dotDns = document.getElementById("pw_dot_dns");
			if (dotNode && typeof data.node_enabled === "boolean") {
				dotNode.classList.toggle("is-on", data.node_enabled);
			}
			if (dotDns && typeof data.dns_enabled === "boolean") {
				dotDns.classList.toggle("is-on", data.dns_enabled);
			}
			if (typeof window.pwSyncTraceSessionBanner === "function") window.pwSyncTraceSessionBanner(data.trace_session);
			var pathEl = document.getElementById("pw_log_path_txt");
			if (pathEl && data.path) pathEl.textContent = data.path;

			var simpleBanner = document.getElementById("pw_log_simple_dns_banner");
			var banner = document.getElementById("pw_log_disabled_banner");
			var toggleWrap = document.getElementById("pw_log_toggle_wrap");
			var lvlSel = document.getElementById("pw_loglevel_sel");
			if (reqType === "main" || reqType === "failover") {
				if (simpleBanner) simpleBanner.style.display = "none";
				if (banner) banner.style.display = "none";
				if (toggleWrap) toggleWrap.style.display = "none";
			} else if (reqType === "dns" && data.simple_dns_takeover) {
				if (simpleBanner) simpleBanner.style.display = "flex";
				if (banner) banner.style.display = "none";
				if (toggleWrap) toggleWrap.style.display = "none";
			} else {
				if (simpleBanner) simpleBanner.style.display = "none";
				var isOn = !!data.enabled;
				if (banner) banner.style.display = isOn ? "none" : "flex";
				if (toggleWrap) toggleWrap.style.display = isOn ? "inline-flex" : "none";
				if (lvlSel) {
					lvlSel.style.display = (reqType === "node" && isOn) ? "inline-block" : "none";
					if (data.loglevel) lvlSel.value = data.loglevel;
				}
			}

			var content = typeof data.content === "string" ? data.content.replace(/\x1b\[[0-9;?]*[A-Za-z]/g, "") : "";
			if (!forceScroll && pwFirstLoadDone && pwHasLogSelection()) {
				if (!pwLogFrozen) {
					pwLogFrozen = true;
					pwFrozenBaseLines = pwRawContent ? pwRawContent.replace(/\r\n|\r/g, "\n").split("\n").length : 0;
				}
				pwPendingContent = content;
				pwUpdateFreezeIndicator();
				return;
			}
			if (pwLogFrozen && !pwHasLogSelection()) {
				pwLogFrozen = false;
				pwPendingContent = null;
				pwUpdateFreezeIndicator();
			}
			if (content === pwRawContent && !forceScroll && pwFirstLoadDone) return;
			pwRawContent = content;
			pwRenderFilteredLog(forceScroll);
		});
	}

	document.addEventListener("DOMContentLoaded", function() {
		pwSyncCollapseBtnUI();
		try {
			var spInit = new URLSearchParams(window.location.search);
			if (spInit.get("sort") === "speed") {
				pwConnSortKey = "speed";
				pwConnSortDesc = true;
				pwSyncSortIndicators();
				setTimeout(function() { if (!pwConnPaused) pwFetchConnections(); }, 850);
			}
		} catch (e) {}
		var logTaEl = document.getElementById("log_textarea");
		if (logTaEl) {
			logTaEl.addEventListener("mousedown", function() { pwLogMouseDown = true; });
			document.addEventListener("mouseup", function() {
				if (!pwLogMouseDown) return;
				pwLogMouseDown = false;
				setTimeout(function() {
					if (pwHasLogSelection()) {
						if (!pwLogFrozen) {
							pwLogFrozen = true;
							pwFrozenBaseLines = pwRawContent ? pwRawContent.replace(/\r\n|\r/g, "\n").split("\n").length : 0;
						}
						pwUpdateFreezeIndicator();
					} else if (pwLogFrozen) {
						pwResumeFrozenLog();
					}
				}, 30);
			});
			document.addEventListener("selectionchange", function() {
				if (pwLogFrozen && !pwLogMouseDown && !pwHasLogSelection()) {
					pwResumeFrozenLog();
				}
			});
		}
		document.addEventListener("click", function(ev) {
			var pop = document.getElementById("pw_pin_popover");
			if (pop && pop.style.display !== "none" && !pop.contains(ev.target)) {
				pwClosePinPopover();
			}
		});
		document.addEventListener("keydown", function(ev) {
			if (ev.key === "Escape" || ev.keyCode === 27) {
				var pop = document.getElementById("pw_pin_popover");
				if (pop && pop.style.display !== "none") {
					pwClosePinPopover();
					ev.stopPropagation();
				}
			}
		});
		window.pwRunNatSelfCheck = function() {
			var btn = document.getElementById("pw_nat_chk_btn");
			var box = document.getElementById("pw_diag_result");
			if (!box) return;
			if (btn) btn.disabled = true;
			box.style.display = "block";
			box.innerHTML = '<div style="padding:14px;border-radius:8px;border:1px solid rgba(127,127,127,0.22);background:rgba(127,127,127,0.04);font-size:13px;">🎮 ' + _kwlT("Probing Physical WAN & Proxy UDP NAT Mapping / Filtering via RFC 5780 STUN...") + '</div>';
			XHR.get('' + __KWL_C_log_log_0.V.url_nat_probe + '', null, function(x, res) {
				if (btn) btn.disabled = false;
				if (!x || x.status !== 200 || !res || !res.ok) {
					var em = (res && res.message) || "" + _kwlT("NAT STUN probe failed.") + "";
					box.innerHTML = '<div class="alert-message warning pw-inline-alert"><div class="pw-alert-body">⚠ ' + pwEsc(em) + '</div></div>';
					return;
				}
				function tonePill(t) {
					if (t === "green") return "pw-pill-green";
					if (t === "teal") return "pw-pill-blue";
					if (t === "amber") return "pw-pill-amber";
					if (t === "red") return "pw-pill-red";
					return "pw-pill-slate";
				}
				var pName = "" + _kwlT("Proxy Outbound") + "" + (res.active_node_remark ? (" (" + res.active_node_remark + ")") : "");
				var rows = [
					{ title: "🌐 " + _kwlT("Physical WAN") + " (DIRECT_GID)", data: res.direct },
					{ title: "🚀 " + pName + " (SOCKS5 UDP)", data: res.proxy }
				];
				var advice = "";
				if (res.proxy && res.proxy.nat_code === "nat4") {
					advice = '<div class="alert-message warning pw-inline-alert" style="margin-bottom:10px;"><div class="pw-alert-body">💡 ' + _kwlT("Current proxy exit allocates Symmetric NAT (NAT4). For console/Steam P2P hole-punching, switch to a FullCone-capable UDP node (e.g. VLESS/Hysteria2/TUIC/SS with Cone NAT) or add STUN ports (3478,5349,19302) to UDP Redir Ports.") + '</div></div>';
				} else if (res.proxy && (res.proxy.nat_code === "nat1" || res.proxy.nat_code === "open" || res.proxy.nat_code === "cone")) {
					advice = '<div class="alert-message notice pw-inline-alert" style="margin-bottom:10px;"><div class="pw-alert-body">✓ ' + _kwlT("Proxy UDP path achieves Endpoint-Independent Mapping (Cone / FullCone), ready for low-latency console & P2P gaming!") + '</div>'
						+ '<div class="pw-alert-actions"><button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:2px 10px;font-size:12px;" onclick="window.pwRunNatSelfCheck()">↻ ' + _kwlT("Recheck") + '</button></div></div>';
				}
				var html = advice + '<div style="overflow-x:auto;"><table class="table cbi-section-table" style="width:100%;font-size:12.5px;">'
					+ '<thead><tr class="tr table-titles cbi-section-table-titles">'
					+ '<th class="th cbi-section-table-cell" style="text-align:left;">' + _kwlT("Test Path") + '</th>'
					+ '<th class="th cbi-section-table-cell" style="text-align:left;">' + _kwlT("NAT Type & Gaming Grade") + '</th>'
					+ '<th class="th cbi-section-table-cell" style="text-align:left;">' + _kwlT("RFC 5780 Mapping & Filtering") + '</th>'
					+ '<th class="th cbi-section-table-cell" style="text-align:left;">' + _kwlT("Mapped Public Endpoint & STUN") + '</th>'
					+ '</tr></thead><tbody>';
				rows.forEach(function(r) {
					var d = r.data || {};
					var addrTxt = d.public_addr ? (pwEsc(d.public_addr) + (d.rtt_ms ? (" · " + d.rtt_ms + " ms") : "")) : "--";
					var stunTxt = d.stun_server ? ('<div style="font-size:11px;opacity:0.72;margin-top:2px;">STUN: ' + pwEsc(d.stun_server) + '</div>') : '';
					html += '<tr class="tr cbi-section-table-row">'
						+ '<td class="td cbi-section-table-cell" style="font-weight:600;">' + pwEsc(r.title) + '</td>'
						+ '<td class="td cbi-section-table-cell"><span class="pw-pill ' + tonePill(d.badge_tone) + '" style="font-weight:700;">' + pwEsc(d.label || "--") + '</span><div style="font-size:11.5px;opacity:0.82;margin-top:3px;">' + pwEsc(d.grade_text || "--") + '</div></td>'
						+ '<td class="td cbi-section-table-cell"><div><b>Mapping:</b> ' + pwEsc(d.mapping_text || "--") + '</div><div style="font-size:11.5px;opacity:0.82;margin-top:2px;"><b>Filtering:</b> ' + pwEsc(d.filtering_text || "--") + '</div></td>'
						+ '<td class="td cbi-section-table-cell" style="font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;">' + addrTxt + stunTxt + '</td>'
						+ '</tr>';
				});
				html += '</tbody></table></div>';
				box.innerHTML = html;
			});
		};
		window.pwRunMatrixSelfCheck = function(targetSubBoxId, onDoneCb, parentSeq) {
			var mySeq = (typeof parentSeq === "number") ? parentSeq : (++pwDiagReqSeq);
			var box = document.getElementById(targetSubBoxId || "pw_diag_result");
			if (!box) { if (typeof onDoneCb === "function") onDoneCb(); return; }
			box.style.display = "block";
			box.innerHTML = '<div style="padding:14px;border-radius:8px;border:1px solid rgba(127,127,127,0.22);background:rgba(127,127,127,0.04);font-size:13px;">🧭 ' + _kwlT("Probing 7 representative domestic, global & AI endpoints through live proxy and verifying actual vs predicted shunt routes...") + '</div>';
			XHR.get('' + __KWL_C_log_log_0.V.url_route_matrix_check + '', null, function(x, res) {
				if (typeof onDoneCb === "function") onDoneCb();
				if (mySeq !== pwDiagReqSeq) return;
				if (!x || x.status !== 200 || !res || !res.ok) {
					var em = (res && res.message) || "" + _kwlT("Shunt Matrix Check failed") + "";
					box.innerHTML = '<div class="alert-message warning pw-inline-alert"><div class="pw-alert-body">⚠ ' + pwEsc(em) + '</div></div>';
					return;
				}
				var allOk = (res.warn_count === 0 && res.fail_count === 0);
				var bannerCls = (res.fail_count > 0) ? "danger" : (res.warn_count > 0 ? "warning" : "notice");
				var sumTitle = allOk
					? ("✓ " + _kwlT("All 7 domestic, global & AI routes match expected shunt directions") + "")
					: ("⚠ " + "" + _kwlT("Passed") + ": " + res.pass_count + " / " + res.total + (res.warn_count > 0 ? (" · " + _kwlT("Route Warnings") + ": " + res.warn_count) : "") + (res.fail_count > 0 ? (" · " + _kwlT("Unreachable") + ": " + res.fail_count) : ""));
				var driftAct = res.has_drift
					? '<button type="button" class="btn cbi-button cbi-button-apply" style="margin:0 !important;padding:2px 10px;font-size:12px;" onclick="pwFlushDnsCaches(this);setTimeout(window.pwRunMatrixSelfCheck,900);">🧹 ' + _kwlT("Flush DNS & Recheck") + '</button>'
					: '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:2px 10px;font-size:12px;" onclick="window.pwRunMatrixSelfCheck()">↻ ' + _kwlT("Recheck") + '</button>';

				var dnsWarnHtml = "";
				if (Array.isArray(res.dns_warnings) && res.dns_warnings.length > 0) {
					dnsWarnHtml = res.dns_warnings.map(function(dw) {
						var cls = (dw.level === "error") ? "danger" : "warning";
						return '<div class="alert-message ' + cls + ' pw-inline-alert" style="margin-bottom:8px;"><div class="pw-alert-body">🛡 <b>DNS:</b> ' + pwEsc(dw.message || "") + '</div></div>';
					}).join("");
				}
				var html = dnsWarnHtml + '<div class="alert-message ' + bannerCls + ' pw-inline-alert" style="margin-bottom:10px;">'
					+ '<div class="pw-alert-body"><b>' + pwEsc(sumTitle) + '</b></div>'
					+ '<div class="pw-alert-actions">' + driftAct + '</div></div>';

				html += '<div style="overflow-x:auto;"><table class="table cbi-section-table" style="width:100%;font-size:12.5px;">'
					+ '<thead><tr class="tr table-titles cbi-section-table-titles">'
					+ '<th class="th cbi-section-table-cell" style="text-align:left;">' + _kwlT("Target Site") + '</th>'
					+ '<th class="th cbi-section-table-cell" style="text-align:left;">' + _kwlT("Reachability & Latency") + '</th>'
					+ '<th class="th cbi-section-table-cell" style="text-align:left;">' + _kwlT("Actual Matched Rule → Outbound") + '</th>'
					+ '<th class="th cbi-section-table-cell" style="text-align:left;">' + _kwlT("Verdict & Quick Fix") + '</th>'
					+ '</tr></thead><tbody>';

				(res.results || []).forEach(function(r, idx) {
					var catLbl = r.category === "domestic" ? "" + _kwlT("Domestic") + "" : (r.category === "ai" ? "AI" : "" + _kwlT("Global") + "");
					var catCls = r.category === "domestic" ? "pw-pill-green" : (r.category === "ai" ? "pw-pill-purple" : "pw-pill-blue");
					var latPill = r.reached
						? ('<span class="pw-pill ' + (r.latency_ms < 400 ? 'pw-pill-green' : 'pw-pill-amber') + '" style="font-size:11.5px;font-variant-numeric:tabular-nums;">✓ ' + r.latency_ms + ' ms</span>')
						: ('<span class="pw-pill pw-pill-red" style="font-size:11.5px;">✕ ' + pwEsc(r.error_label || "" + _kwlT("Unreachable") + "") + '</span>');
					var outCls = r.live_verdict === "direct" ? "pw-pill-green" : (r.live_verdict === "block" ? "pw-pill-red" : "pw-pill-blue");
					var shortOut = window.pwMidEllipsis ? window.pwMidEllipsis(r.live_outbound || "-", 24, 14, 7) : (r.live_outbound || "-");
					var diffNote = (r.live_captured && r.pred_verdict !== r.live_verdict)
						? ('<div style="font-size:11px;opacity:0.76;margin-top:2px;">' + _kwlT("Static prediction") + ': ' + pwEsc(r.pred_rule || "") + ' → ' + pwEsc(r.pred_outbound || "") + '</div>')
						: '';
					var stPillCls = r.status === "ok" ? "pw-pill-green" : (r.status === "warn" ? "pw-pill-amber" : "pw-pill-red");
					var fixBtn = "";
					var rootDom = pwExtractRootDomain(r.host) || r.host;
					if (r.fix_action === "flush_dns") {
						fixBtn = ' <button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:1px 8px;font-size:11px;" onclick="pwFlushDnsCaches(this)">🧹 ' + _kwlT("Flush DNS & FakeIP") + '</button>';
					} else if (r.fix_action === "pin_direct") {
						actHtml += '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:2px 8px;font-size:11.5px;" data-pt="' + pwEsc(pinTarget) + '" onclick="pwExecQuickPin(&quot;domain&quot;,this.getAttribute(&quot;data-pt&quot;),&quot;direct&quot;,&quot;&quot;,false,&quot;suffix&quot;,false,&quot;&quot;)">🏠 ' + _kwlT("Pin Direct") + '</button>';
					} else if (r.fix_action === "pin_proxy") {
						actHtml += '<button type="button" class="btn cbi-button cbi-button-apply" style="margin:0 !important;padding:2px 8px;font-size:11.5px;" data-pt="' + pwEsc(pinTarget) + '" onclick="pwExecQuickPin(&quot;domain&quot;,this.getAttribute(&quot;data-pt&quot;),&quot;proxy&quot;,&quot;&quot;,false,&quot;suffix&quot;,false,&quot;&quot;)">🚀 ' + _kwlT("Pin Proxy") + '</button>';
					} else if (r.fix_action === "open_shunt") {
						fixBtn = ' <a class="btn cbi-button cbi-button-action" href="' + __KWL_C_log_log_0.V.url_simple_shunt + '?tab=rules" style="margin:0 !important;padding:1px 8px;font-size:11px;text-decoration:none;">⚡ ' + _kwlT("Open Simple Shunt") + '</a>';
					}

					html += '<tr class="tr cbi-section-table-row cbi-rowstyle-' + (idx % 2 + 1) + '">'
						+ '<td class="td" style="text-align:left;white-space:nowrap;"><span class="pw-pill ' + catCls + '" style="font-size:10.5px;margin-right:5px;">' + pwEsc(catLbl) + '</span><b>' + pwEsc(r.name) + '</b><div style="font-size:11px;opacity:0.68;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;">' + pwEsc(r.host) + '</div></td>'
						+ '<td class="td" style="text-align:left;white-space:nowrap;">' + latPill + '</td>'
						+ '<td class="td" style="text-align:left;"><div style="display:flex;flex-wrap:wrap;align-items:center;gap:5px;"><span class="pw-pill pw-pill-slate" style="font-size:11px;">' + pwEsc(r.live_rule || "Final") + '</span><span style="opacity:0.6;">→</span><span class="pw-pill ' + outCls + '" style="font-size:11px;" title="' + pwEsc(r.live_outbound || "") + '">' + pwEsc(shortOut) + '</span></div>' + diffNote + '</td>'
						+ '<td class="td" style="text-align:left;"><div style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;"><span class="pw-pill ' + stPillCls + '" style="font-size:11.5px;">' + pwEsc(r.hint) + '</span>' + fixBtn + '</div></td>'
						+ '</tr>';
				});
				html += '</tbody></table></div>';
				box.innerHTML = html;
			});
		};

		pwSyncCollapseBtnUI();
		pwLoadShuntChannelsOnce();
		pwCurLogType = pwGetQueryTab();
		pwSwitchLogTab(pwCurLogType);
		try {
			var spInit = new URLSearchParams(window.location.search);
			var qTarget = spInit.get("target");
			var qAutorun = spInit.get("autorun");
			var qFilter = spInit.get("q");
			if (pwCurLogType === "conns" && qFilter) {
				var cInp = document.getElementById("pw_conn_filter_inp");
				if (cInp) cInp.value = qFilter;
			}
			if (pwCurLogType === "diag") {
				var qMode = spInit.get("mode") || "";
				var qExtract = spInit.get("extract") || "";
				if (qMode === "srs" || qAutorun === "srs") {
					window.pwSyncDiagModeUI("srs");
					if (qExtract) {
						window.pwSriJumpExtract(qExtract);
					} else if (qTarget || qFilter) {
						var sInp = document.getElementById("pw_diag_inp");
						if (sInp) sInp.value = (qTarget || qFilter).trim();
						window.pwSriLookup();
					} else {
						window.pwSriShowIdleGuide();
					}
				} else if (qAutorun === "matrix" || qMode === "matrix") {
					window.pwSyncDiagModeUI("matrix");
					window.pwRunMatrixSelfCheck();
				} else if (qAutorun === "google_area") {
					setTimeout(function() { window.pwRunGoogleAreaCheck(); }, 180);
				} else if (qAutorun === "entry_trace" || qMode === "trace") {
					window.pwSyncDiagModeUI("trace");
					setTimeout(function() { window.pwRunEntryRouteTrace("entry"); }, 120);
				} else if (qTarget) {
					var qProto = spInit.get("proto") || "";
					var qDport = spInit.get("dport") || "";
					var qSrc = spInit.get("src") || "";
					if (qProto) pwDiagSimState.proto = (qProto.toLowerCase() === "udp") ? "udp" : "tcp";
					if (qDport) { var qdp = parseInt(qDport, 10); if (qdp >= 1 && qdp <= 65535) pwDiagSimState.port = qdp; }
					if (qSrc) { pwDiagSimState.src = qSrc.trim(); window.pwSyncDiagLanCandidates([{ ip: pwDiagSimState.src }]); }
					window.pwSyncDiagSimBarUI();
					pwQuickDiag(qTarget);
				}
			}
		} catch (e) {}
		if (pwCurLogType !== "logbook") {
			setTimeout(function() {
				XHR.get('' + __KWL_C_log_log_0.V.url_logbook_action + '', { act: "list" }, function(x, res) {
					if (res && res.ok) pwSyncLogbookTabBadge(res.warn_count, res.error_count);
				});
			}, 380);
		}
		document.addEventListener("visibilitychange", function() {
			if (!document.hidden) {
				if (pwCurLogType === "conns") pwFetchConnections();
				else if (pwCurLogType === "logbook") pwFetchLogbook(false);
				else if (pwCurLogType !== "diag" && pwCurLogType !== "runtime_cfg") pwFetchLog(false);
			}
		});
		var pwPollTick = 0;
		setInterval(function() {
			if (document.hidden) return;
			pwPollTick = (pwPollTick + 1) % 2;
			if (pwCurLogType === "conns") {
				if (pwPollTick === 0 || pwConnVerdictFilter === "closed") pwFetchConnections();
			} else if (pwPollTick === 0 && pwCurLogType !== "diag" && pwCurLogType !== "runtime_cfg" && pwCurLogType !== "logbook") {
				pwFetchLog(false);
			}
		}, 1000);
	});
