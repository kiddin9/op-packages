local api = require "luci.kwall.api"
local http = require "luci.http"
local simple_util = require "luci.kwall.util_simple_shunt"
local has_singbox = api.finded_com("sing-box")

if simple_util then
	if has_singbox and simple_util.ensure_singleton_shunt then
		pcall(simple_util.ensure_singleton_shunt)
	elseif simple_util.ensure_user_rule_files_migrated then
		pcall(simple_util.ensure_user_rule_files_migrated, false)
	end
end

local _req_tab = http.formvalue("tab") or ""
local _is_submit = http.formvalue("cbi.submit")
if _is_submit and _req_tab ~= "srs_view" and _req_tab ~= "rule_update" then
	_req_tab = "rule_update"
elseif _req_tab ~= "srs_view" and _req_tab ~= "rule_update" then
	_req_tab = "srs_view"
end

api.set_default_cbi()

local s, o
local m = Map()
m:appendTemplate("/cbi/workspace_tabs", { ws_domain = "shunt", ws_active = "rule" })

s = m:section(NamedSection, "@global_rules[0]", "global_rules")
s:tab("srs_view", translate("Rule-Set Inspector"))
s:tab("rule_update", translate("Rule Library & Update"))
s.selected_tab = (_req_tab == "rule_update") and "rule_update" or "srs_view"

local cur_gnode_id = m:get("@global[0]", "node") or ""
local cur_gnode_sec = (cur_gnode_id ~= "") and m:get(cur_gnode_id) or nil
local is_simple_takeover_active = (cur_gnode_sec and cur_gnode_sec.protocol == "_shunt" and cur_gnode_sec.simple_takeover ~= "0")

-- [[ Tab 2: Zero-Dependency .srs Rule-Set Inspector & Bidirectional Reverse Lookup ]] --
local o_srs_view = s:taboption("srs_view", DummyValue, "_srs_inspector_panel", "")
o_srs_view.template = m:template_path("/cbi/fullwidth_html")
o_srs_view.rawhtml = true
o_srs_view.write = function() end
o_srs_view.remove = function() end
o_srs_view.cfgvalue = function()
	local i18n_tbl = {
		url = api.url("srs_inspector"),
		shunt_url = api.url("simple_shunt") .. "?tab=rules",
		cached_srs = translate("Cached .srs"),
		base_files = translate("Base Rule Files"),
		cached_grp = translate("Cached Sing-Box .srs Rule-Sets"),
		uncached_grp = translate("Available Catalog .srs (Fetch on Demand)"),
		not_cached = translate("Not cached"),
		add_shunt = translate("Add to Shunt"),
		exists = translate("Exists"),
		added = translate("Added"),
		scanning = translate("Scanning rule lists and decompiling cached .srs files..."),
		matches = translate("Matches"),
		scanned_cnt = translate("Scanned cached .srs"),
		no_match = translate("No match found in Custom/Built-in lists, Stock lists, or locally cached .srs files."),
		sec_custom = translate("Custom & Built-in Baseline Lists"),
		sec_shunt = translate("Simple Shunt Inline Rules"),
		sec_stock = translate("Base Rule Libraries"),
		sec_srs = translate("Matched Sing-Box .srs Rule-Sets"),
		dl_decomp = translate("Downloading & decompiling .srs..."),
		decomp = translate("Decompiling rule-set..."),
		fetch_inspect = translate("Fetch & Inspect"),
		total = translate("Total"),
		filtered = translate("Filtered"),
		trunc_tip = translate("Showing first 500 entries; enter a filter keyword above to narrow down."),
		clean_orphans = translate("Clean Orphan Cache"),
		orphans_cleaned = translate("Cleaned orphan cache files:"),
	}
	local cfg_json = (api.jsonc.stringify(i18n_tbl) or "{}"):gsub("</", "<\\/")
	return table.concat({
		[===[<style>
			.pw-sri-wrap { display: flex; flex-direction: column; gap: 12px; margin-bottom: 6px; }
			.pw-sri-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(300px, 1fr)); gap: 12px; }
			.pw-sri-card { padding: 13px 15px; border-radius: 10px; border: 1px solid var(--pw-sub-border, rgba(127,127,127,0.24)); background: var(--pw-sub-surface, rgba(127,127,127,0.04)); }
			.pw-sri-title { font-weight: 700; font-size: 13.5px; margin-bottom: 4px; display: flex; align-items: center; justify-content: space-between; gap: 8px; }
			.pw-sri-desc { font-size: 12px; opacity: 0.78; margin-bottom: 10px; line-height: 1.45; }
			.pw-sri-row { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; }
			.pw-sri-res { padding: 13px 15px; border-radius: 10px; border: 1px solid var(--pw-sub-border, rgba(127,127,127,0.24)); background: var(--pw-card-bg, rgba(127,127,127,0.03)); }
			.pw-sri-hit-sec { margin-top: 10px; }
			.pw-sri-hit-hdr { font-size: 12px; font-weight: 700; opacity: 0.78; margin-bottom: 6px; }
			.pw-sri-hit-list { display: flex; flex-wrap: wrap; gap: 6px; }
			.pw-sri-hit { display: inline-flex; flex-wrap: wrap; align-items: center; gap: 6px; padding: 5px 10px; border-radius: 8px; border: 1px solid rgba(127,127,127,0.26); background: rgba(127,127,127,0.05); font-size: 12px; }
			.pw-sri-pre { width: 100%; box-sizing: border-box; margin-top: 8px; padding: 10px 12px; border-radius: 8px; border: 1px solid rgba(127,127,127,0.26); background: rgba(15,23,42,0.04); color: inherit; font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; font-size: 12px; line-height: 1.5; max-height: 420px; overflow: auto; white-space: pre; }
			html[data-darkmode="true"] .pw-sri-pre, html[data-pw-dark="1"] .pw-sri-pre { background: rgba(15,23,42,0.55); }
		</style>
		<div class="pw-sri-wrap">
			<div class="pw-sri-grid">
				<div class="pw-sri-card">
					<div class="pw-sri-title"><span>🔍 ]===], api.pcdata(translate("Reverse Lookup (Domain / IP → Rule-Sets)")), [===[</span><span style="display:inline-flex;align-items:center;gap:6px;"><span id="pw_sri_cat_badge" class="pw-pill pw-pill-slate" style="font-size:11px;"></span><button type="button" id="pw_sri_clean_btn" class="btn cbi-button cbi-button-neutral" style="display:none;margin:0 !important;padding:1px 8px;font-size:11px;" onclick="window.pwSriCleanOrphans(this)"></button></span></div>
					<div class="pw-sri-desc">]===], api.pcdata(translate("Enter any domain or IPv4/IPv6 address to check which Custom/Built-in lists, Stock lists, locally cached .srs rule-sets, and Simple Shunt rules contain it.")), [===[</div>
					<div class="pw-sri-row">
						<input type="search" id="pw_sri_lookup_inp" class="cbi-input-text" style="flex:1 1 190px;min-width:160px;margin:0 !important;" placeholder="api.openai.com / 91.108.56.1 / ip-api.com" />
						<button type="button" id="pw_sri_lookup_btn" class="btn cbi-button cbi-button-apply" style="margin:0 !important;" onclick="window.pwSriLookup()">]===], api.pcdata(translate("Lookup")), [===[</button>
					</div>
				</div>
				<div class="pw-sri-card">
					<div class="pw-sri-title"><span>📦 ]===], api.pcdata(translate("Decompile & Preview (.srs / Stock List)")), [===[</span></div>
					<div class="pw-sri-desc">]===], api.pcdata(translate("Select a cached .srs rule-set or stock list (or download an uncached .srs on demand) to inspect its exact compiled domains and CIDRs via Sing-Box.")), [===[</div>
					<div class="pw-sri-row">
						<select id="pw_sri_target_sel" class="cbi-input-select" style="flex:1.4 1 180px;min-width:160px;margin:0 !important;"><option value="">]===], api.pcdata(translate("Loading rule-sets...")), [===[</option></select>
						<input type="search" id="pw_sri_filter_inp" class="cbi-input-text" style="flex:1 1 120px;min-width:110px;margin:0 !important;" placeholder="]===], api.pcdata(translate("Filter entries...")), [===[" />
						<button type="button" id="pw_sri_extract_btn" class="btn cbi-button cbi-button-action" style="margin:0 !important;" onclick="window.pwSriExtract(false)">]===], api.pcdata(translate("Inspect")), [===[</button>
					</div>
				</div>
			</div>
			<div id="pw_sri_output" class="pw-sri-res" style="display:none;"></div>
		</div>
		<script type="text/javascript">(function(){
			var T = ]===], cfg_json, [===[;
			var SRI_URL = T.url;
			var SHUNT_HREF = T.shunt_url;
			var sriCatalog = { items: [], stocks: [], shunt_rules: [], loaded: false };
			function esc(s) {
				return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) {
					return ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", "\"": "&quot;", "'": "&#39;" })[c];
				});
			}
			function fmtKB(b) {
				b = Number(b) || 0;
				if (b <= 0) return "";
				return b >= 1048576 ? ((b / 1048576).toFixed(1) + " MB") : (Math.max(1, Math.round(b / 1024)) + " KB");
			}
			function loadCatalog() {
				fetch(SRI_URL + "?action=catalog").then(function(r) { return r.json(); }).then(function(res) {
					if (!res || !res.ok) return;
					sriCatalog = res;
					sriCatalog.loaded = true;
					var cachedCnt = 0;
					(res.items || []).forEach(function(it) { if (it.cached) cachedCnt++; });
					var bdg = document.getElementById("pw_sri_cat_badge");
					if (bdg) bdg.textContent = T.cached_srs + ": " + cachedCnt;
					var cbtn = document.getElementById("pw_sri_clean_btn");
					if (cbtn) {
						var oc = Number(res.orphan_count) || 0;
						if (oc > 0) {
							cbtn.style.display = "inline-block";
							cbtn.textContent = "🧹 " + T.clean_orphans + " (" + oc + (res.orphan_bytes ? (" · " + fmtKB(res.orphan_bytes)) : "") + ")";
						} else {
							cbtn.style.display = "none";
						}
					}
					var sel = document.getElementById("pw_sri_target_sel");
					if (!sel) return;
					var html = "";
					if (res.stocks && res.stocks.length) {
						html += '<optgroup label="' + esc(T.base_files) + '">';
						res.stocks.forEach(function(st) {
							html += '<option value="' + esc(st.key) + '">📄 ' + esc(st.label) + ' (' + fmtKB(st.size) + ')</option>';
						});
						html += '</optgroup>';
					}
					var cachedHtml = "", uncachedHtml = "";
					(res.items || []).forEach(function(it) {
						var refTag = (it.refs && it.refs.length) ? " ★" : "";
						if (it.cached) {
							cachedHtml += '<option value="' + esc(it.key) + '">✓ ' + esc(it.label) + ' (' + fmtKB(it.size) + ')' + refTag + '</option>';
						} else {
							uncachedHtml += '<option value="' + esc(it.key) + '">⬇ ' + esc(it.label) + ' [' + esc(T.not_cached) + ']' + refTag + '</option>';
						}
					});
					if (cachedHtml) html += '<optgroup label="' + esc(T.cached_grp) + '">' + cachedHtml + '</optgroup>';
					if (uncachedHtml) html += '<optgroup label="' + esc(T.uncached_grp) + '">' + uncachedHtml + '</optgroup>';
					sel.innerHTML = html;
				}).catch(function() {});
			}
			function buildBindSelectHtml(rsKey) {
				var rules = sriCatalog.shunt_rules || [];
				if (!rules.length || !rsKey || rsKey.indexOf("geo") !== 0) return "";
				var opts = rules.map(function(r) {
					return '<option value="' + esc(r.id) + '">' + esc(r.remarks) + '</option>';
				}).join("");
				return '<span style="display:inline-flex;align-items:center;gap:4px;margin-left:4px;">'
					+ '<select class="cbi-input-select" style="width:auto!important;min-width:110px;padding-top:1px;padding-bottom:1px;padding-left:6px;font-size:11.5px;margin:0!important;">' + opts + '</select>'
					+ '<button type="button" class="btn cbi-button cbi-button-add" style="margin:0!important;padding:1px 8px;font-size:11.5px;" data-rs="' + esc(rsKey) + '" onclick="window.pwSriBindRule(this)">+ ' + esc(T.add_shunt) + '</button></span>';
			}
			window.pwSriCleanOrphans = function(btn) {
				if (!btn) return;
				btn.disabled = true;
				var fd = new FormData();
				fd.append("action", "clean_orphans");
				fetch(SRI_URL, { method: "POST", body: fd }).then(function(r) { return r.json(); }).then(function(res) {
					btn.disabled = false;
					if (!res || !res.ok) return;
					var msg = T.orphans_cleaned + " " + (res.deleted_count || 0) + (res.freed_bytes ? (" (" + fmtKB(res.freed_bytes) + ")") : "");
					if (window.pwToast) window.pwToast(msg, "ok");
					loadCatalog();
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
				fetch(SRI_URL, { method: "POST", body: fd }).then(function(r) { return r.json(); }).then(function(res) {
					btn.disabled = false;
					if (!res || !res.ok) { alert((res && res.message) || "Error"); return; }
					btn.textContent = "✓ " + (res.already ? T.exists : T.added);
					loadCatalog();
				}).catch(function() { btn.disabled = false; });
			};
			window.pwSriLookup = function() {
				var inp = document.getElementById("pw_sri_lookup_inp");
				var btn = document.getElementById("pw_sri_lookup_btn");
				var out = document.getElementById("pw_sri_output");
				if (!inp || !out) return;
				var v = (inp.value || "").trim();
				if (!v) { inp.focus(); return; }
				btn.disabled = true;
				out.style.display = "block";
				out.innerHTML = '<span style="opacity:0.75;font-size:12.5px;">⏳ ' + esc(T.scanning) + '</span>';
				fetch(SRI_URL + "?action=lookup&value=" + encodeURIComponent(v)).then(function(r) { return r.json(); }).then(function(res) {
					btn.disabled = false;
					if (!res || !res.ok) {
						out.innerHTML = '<span style="color:#dc2626;font-weight:600;">' + esc((res && res.message) || "Error") + '</span>';
						return;
					}
					if (res.shunt_rules) sriCatalog.shunt_rules = res.shunt_rules;
					var totalHits = (res.hits_custom || []).length + (res.hits_shunt || []).length + (res.hits_stock || []).length + (res.hits_srs || []).length;
					var h = '<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px;">'
						+ '<div><b>🔎 ' + esc(res.query) + '</b> <span class="pw-pill pw-pill-blue" style="font-size:11px;">' + esc(res.query_type) + '</span> '
						+ '<span class="pw-pill ' + (totalHits > 0 ? 'pw-pill-green' : 'pw-pill-slate') + '" style="font-size:11px;">' + esc(T.matches) + ': ' + totalHits + '</span></div>'
						+ '<span style="font-size:11.5px;opacity:0.72;">' + esc(T.scanned_cnt) + ': ' + (res.scanned_srs || 0) + '</span></div>';
					if (totalHits === 0) {
						h += '<div style="margin-top:10px;font-size:12.5px;opacity:0.8;">' + esc(T.no_match) + '</div>';
					}
					if (res.hits_custom && res.hits_custom.length) {
						h += '<div class="pw-sri-hit-sec"><div class="pw-sri-hit-hdr">1. ' + esc(T.sec_custom) + '</div><div class="pw-sri-hit-list">';
						res.hits_custom.forEach(function(it) {
							h += '<div class="pw-sri-hit"><b>' + esc(it.source) + '</b><code>' + esc(it.matched) + '</code></div>';
						});
						h += '</div></div>';
					}
					if (res.hits_shunt && res.hits_shunt.length) {
						h += '<div class="pw-sri-hit-sec"><div class="pw-sri-hit-hdr">2. ' + esc(T.sec_shunt) + '</div><div class="pw-sri-hit-list">';
						res.hits_shunt.forEach(function(it) {
							h += '<div class="pw-sri-hit"><a href="' + SHUNT_HREF + '" style="font-weight:700;">🔀 ' + esc(it.remarks) + '</a><code>' + esc(it.matched) + '</code></div>';
						});
						h += '</div></div>';
					}
					if (res.hits_stock && res.hits_stock.length) {
						h += '<div class="pw-sri-hit-sec"><div class="pw-sri-hit-hdr">3. ' + esc(T.sec_stock) + '</div><div class="pw-sri-hit-list">';
						res.hits_stock.forEach(function(it) {
							h += '<div class="pw-sri-hit"><b>📄 ' + esc(it.source) + '</b><code>' + esc(it.matched) + '</code></div>';
						});
						h += '</div></div>';
					}
					if (res.hits_srs && res.hits_srs.length) {
						h += '<div class="pw-sri-hit-sec"><div class="pw-sri-hit-hdr">4. ' + esc(T.sec_srs) + '</div><div class="pw-sri-hit-list">';
						res.hits_srs.forEach(function(it) {
							var refBadges = (it.refs || []).map(function(rf) {
								return '<a href="' + SHUNT_HREF + '" class="pw-pill pw-pill-purple" style="font-size:11px;text-decoration:none;">✓ ' + esc(rf.remarks) + '</a>';
							}).join(" ");
							h += '<div class="pw-sri-hit">'
								+ '<a href="javascript:void(0)" style="font-weight:700;" data-k="' + esc(it.key) + '" onclick="window.pwSriJumpExtract(this.getAttribute(\'data-k\'))">📦 ' + esc(it.key) + '</a>'
								+ '<code>' + esc(it.matched) + '</code> ' + refBadges + buildBindSelectHtml(it.key) + '</div>';
						});
						h += '</div></div>';
					}
					out.innerHTML = h;
				}).catch(function() { btn.disabled = false; out.innerHTML = '<span style="color:#dc2626;">Network Error</span>'; });
			};
			window.pwSriJumpExtract = function(key) {
				var sel = document.getElementById("pw_sri_target_sel");
				if (sel && key) sel.value = key;
				window.pwSriExtract(false);
			};
			window.pwSriExtract = function(allowDl) {
				var sel = document.getElementById("pw_sri_target_sel");
				var flt = document.getElementById("pw_sri_filter_inp");
				var btn = document.getElementById("pw_sri_extract_btn");
				var out = document.getElementById("pw_sri_output");
				if (!sel || !sel.value || !out) return;
				var target = sel.value;
				var kw = (flt && flt.value || "").trim();
				btn.disabled = true;
				out.style.display = "block";
				out.innerHTML = '<span style="opacity:0.75;font-size:12.5px;">⏳ ' + esc(allowDl ? T.dl_decomp : T.decomp) + '</span>';
				fetch(SRI_URL + "?action=extract&target=" + encodeURIComponent(target) + "&filter=" + encodeURIComponent(kw) + (allowDl ? "&download=1" : ""))
					.then(function(r) { return r.json(); }).then(function(res) {
						btn.disabled = false;
						if (!res || !res.ok) {
							if (res && res.need_download) {
								out.innerHTML = '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:10px;"><span>' + esc(res.message) + '</span>'
									+ '<button type="button" class="btn cbi-button cbi-button-apply" style="margin:0!important;" onclick="window.pwSriExtract(true)">⬇ ' + esc(T.fetch_inspect) + '</button></div>';
								return;
							}
							out.innerHTML = '<span style="color:#dc2626;font-weight:600;">' + esc((res && res.message) || "Error") + '</span>';
							return;
						}
						if (allowDl) loadCatalog();
						var tc = res.type_counts || {};
						var pills = [];
						["domain", "domain_suffix", "domain_keyword", "domain_regex", "ip_cidr"].forEach(function(k) {
							if (tc[k] > 0) pills.push('<span class="pw-pill pw-pill-slate" style="font-size:11px;">' + k + ': ' + tc[k] + '</span>');
						});
						var refBadges = (res.refs || []).map(function(rf) {
							return '<a href="' + SHUNT_HREF + '" class="pw-pill pw-pill-purple" style="font-size:11px;text-decoration:none;">✓ ' + esc(rf.remarks) + '</a>';
						}).join(" ");
						var h = '<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px;">'
							+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;"><b>📦 ' + esc(res.target) + '</b> '
							+ '<span class="pw-pill pw-pill-green" style="font-size:11px;">' + esc(T.total) + ': ' + (res.total || 0) + '</span> '
							+ (kw ? ('<span class="pw-pill pw-pill-blue" style="font-size:11px;">' + esc(T.filtered) + ': ' + (res.matched || 0) + '</span> ') : '')
							+ pills.join(" ") + ' ' + refBadges + '</div>' + buildBindSelectHtml(res.target) + '</div>';
						if (res.truncated) {
							h += '<div style="margin-top:6px;font-size:11.5px;opacity:0.74;">' + esc(T.trunc_tip) + '</div>';
						}
						h += '<pre class="pw-sri-pre">' + esc((res.entries || []).join("\n") || "(empty)") + '</pre>';
						out.innerHTML = h;
					}).catch(function() { btn.disabled = false; out.innerHTML = '<span style="color:#dc2626;">Network Error</span>'; });
			};
			function initSriPanel() {
				loadCatalog();
				var li = document.getElementById("pw_sri_lookup_inp");
				if (li) {
					li.addEventListener("keydown", function(e) { if (e.key === "Enter") { e.preventDefault(); e.stopPropagation(); window.pwSriLookup(); } });
					try {
						var initQ = new URLSearchParams(window.location.search).get("q") || "";
						if (initQ.trim()) {
							li.value = initQ.trim();
							setTimeout(function() { window.pwSriLookup(); }, 40);
						}
					} catch (e) {}
				}
				var fi = document.getElementById("pw_sri_filter_inp");
				if (fi) fi.addEventListener("keydown", function(e) { if (e.key === "Enter") { e.preventDefault(); e.stopPropagation(); window.pwSriExtract(false); } });
			}
			if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", initSriPanel);
			else initSriPanel();
		})();</script>]===]
	})
end

-- [[ Tab 2: Rule Library Status, Auto Update & Collapsible Custom Source URLs ]] --
if is_simple_takeover_active then
	local spl_rs_url = api.url("simple_shunt") .. "?tab=params"
	local o_ru_tip = s:taboption("rule_update", DummyValue, "_rule_update_simple_tip", "")
	o_ru_tip.template = m:template_path("/cbi/fullwidth_html")
	o_ru_tip.rawhtml = true
	o_ru_tip.cfgvalue = function()
		return string.format([[
			<div class="alert-message notice pw-inline-alert">
				<div class="pw-alert-body"><b>%s</b>：%s
				<a href="%s" style="margin-left:6px;font-weight:600;text-decoration:underline;white-space:nowrap;">%s →</a></div>
			</div>
		]],
		translate("Simple Shunt Rule Sets"),
		translate("Sing-Box Simple Shunt automatically downloads and refreshes .srs rule sets according to Shunt Parameters; the GFW/China/Geosite files below serve normal node presets, hybrid shunting, and geosite: tag expansion."),
		spl_rs_url,
		translate("Shunt Parameters"))
	end
end

o = s:taboption("rule_update", DummyValue, "_rule_version_panel")
o.template = m:template_path("/rule/rule_version")
o.parse = function(self, section, novld)
	if novld or self.map:formvalue("pw_rule_flags_present") ~= "1" then
		return
	end
	for _, k in ipairs({ "gfwlist", "chnroute", "chnroute6", "chnlist", "geosite" }) do
		local opt = k .. "_update"
		local def_chk = (k == "geosite") and "0" or "1"
		local fval = (self.map:formvalue("cbid." .. self.config .. "." .. section .. "." .. opt) == "1") and "1" or "0"
		local cur = tostring(self.map:get(section, opt) or def_chk)
		if fval ~= cur then
			self.map:set(section, opt, fval)
			self.section.changed = true
			self.map.changed = true
		end
	end
end

o = s:taboption("rule_update", ListValue, "update_week_mode", translate("Auto Update Mode"),
	translate("Automatically syncs checked rules in the background after cold boot if never synced online or past the scheduled interval."))
o:value("", translate("Disable"))
o:value("7", translate("Daily (Recommended)"))
o:value("1", translate("Weekly (Every Monday)"))
o:value("8", translate("Fixed Interval"))
o.default = "7"
o.forcewrite = true
o.cfgvalue = function(self, section)
	local v = self.map:get(section, self.option)
	return (v == "7" or v == "1" or v == "8") and v or ""
end

o = s:taboption("rule_update", Value, "update_time_mode", translate("Update Time"),
	translate("Recommended after 06:00 when upstream daily rule builds complete."))
o:value("06:30", "06:30 (" .. translate("Recommended") .. ")")
o:value("05:30", "05:30")
o:value("07:30", "07:30")
o:value("04:30", "04:30")
o:value("03:30", "03:30")
o:value("12:30", "12:30")
o:value("23:30", "23:30")
o.default = "06:30"
o.placeholder = "06:30"
o.datatype = "timehhmm"
o.forcewrite = true
o:depends("update_week_mode", "7")
o:depends("update_week_mode", "1")
api.preserve_when_hidden(o, "update_week_mode", { "7", "1" })
o.cfgvalue = function(self, section)
	local v = api.trim(tostring(self.map:get(section, self.option) or ""))
	return (v ~= "") and v or "06:30"
end

o = s:taboption("rule_update", ListValue, "update_interval_mode", translate("Update Interval"))
o:value("6", translate("Every 6 hours"))
o:value("12", translate("Every 12 hours"))
o.default = "12"
o.forcewrite = true
o:depends("update_week_mode", "8")
api.preserve_when_hidden(o, "update_week_mode", "8")
o.cfgvalue = function(self, section)
	local v = tostring(self.map:get(section, self.option) or "")
	return (v == "6" or v == "12") and v or "12"
end


return api.return_map(m)
