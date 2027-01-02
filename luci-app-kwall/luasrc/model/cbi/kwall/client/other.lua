local api = require "luci.kwall.api"
local simple_util = require "luci.kwall.util_simple_shunt"
local datatypes = api.datatypes
local fs = api.fs
api.set_default_cbi()

local has_singbox = api.finded_com("sing-box")

local port_validate = function(self, value, t)
	value = api.normalize_net_token(value or "", "ports")
	if value == "" then
		return self.default or "disable"
	end
	if value == "disable" then
		return "disable"
	end
	for part in value:gmatch("[^,]+") do
		local p1, p2 = part:match("^(%d+):(%d+)$")
		if p1 and p2 then
			local n1, n2 = tonumber(p1), tonumber(p2)
			if not (n1 and n2 and n1 >= 1 and n2 <= 65535 and n1 <= n2) then
				return nil, translate("Invalid port or port range (e.g. 80,443,1000:2000)")
			end
		elseif part:match("^%d+$") then
			local n = tonumber(part)
			if not (n and n >= 1 and n <= 65535) then
				return nil, translate("Invalid port or port range (e.g. 80,443,1000:2000)")
			end
		else
			return nil, translate("Invalid port or port range (e.g. 80,443,1000:2000)")
		end
	end
	return value
end

api.ensure_singleton_sections()

local m = Map()
m:appendTemplate("/cbi/nodes_listvalue_com")

local nodes_table = {}
local normal_list = {}
local iface_list = {}
for _, e in ipairs(api.get_valid_nodes()) do
	nodes_table[#nodes_table + 1] = e
	if e.node_type == "normal" then
		normal_list[#normal_list + 1] = e
	end
	if e.protocol and e.protocol == "_iface" then
		iface_list[#iface_list + 1] = e
	end
end

-- [[ Unified System & Advanced Hub (2-Group Categorized Sub-Tabs + Live Guardrails) ]] --
local total_ram_mb = api.get_total_ram_mb() or 0
local active_socks_count = 0
m:foreach("socks", function(sk)
	if sk.enabled == "1" then
		active_socks_count = active_socks_count + 1
	end
end)
local has_active_socks = (active_socks_count > 0)

local socks_tab_title = translate("Socks Config") .. (active_socks_count > 0 and string.format(" (%d)", active_socks_count) or "")

local s_global, s, s_srv, s2, o
s_global = m:section(NamedSection, "@global[0]", "global")

-- High-frequency network & DNS tuning first; low-frequency maintenance & binary updates last
s_global:tab("adv", translate("Advanced DNS"))
s_global:tab("forwarding", translate("Forwarding Settings"))
if has_singbox then
	s_global:tab("core", translate("Core Settings"))
end
s_global:tab("Socks", socks_tab_title)
s_global:tab("maintain", translate("System & Maintain"))
local _req_other_tab = tostring(luci.http.formvalue("tab") or ""):lower()
if _req_other_tab == "app_update" or _req_other_tab == "maintain" then
	s_global.selected_tab = "maintain"
elseif _req_other_tab == "socks" then
	s_global.selected_tab = "Socks"
elseif _req_other_tab == "forwarding" then
	s_global.selected_tab = "forwarding"
elseif _req_other_tab == "core" and has_singbox then
	s_global.selected_tab = "core"
elseif _req_other_tab == "adv" then
	s_global.selected_tab = "adv"
end

-- 1. Sub-Tab: Advanced DNS (adv)

local cur_gnode_id = m:get("@global[0]", "node") or ""
local cur_gnode_sec = (cur_gnode_id ~= "") and m:get(cur_gnode_id) or nil
local is_simple_dns_takeover = (cur_gnode_sec and cur_gnode_sec.protocol == "_shunt")
if is_simple_dns_takeover then
	local spl_params_url = api.url("simple_shunt") .. "?tab=params"
	o = s_global:taboption("adv", DummyValue, "_simple_dns_notice", "")
	o.template = m:template_path("/cbi/fullwidth_html")
	o.rawhtml = true
	o.cfgvalue = function()
		local title_txt = translate("Simple Shunt DNS Takeover Active")
		local body_txt = translate("Domestic and overseas DNS shunting and fallback policies are currently handled directly inside the Simple Shunt core; DNS Redirect, Filter Proxy Host IPv6, EDNS, Browser DoH Blocking, and FakeDNS below remain effective.")
		return string.format([[
			<div class="alert-message notice pw-inline-alert">
				<div class="pw-alert-body"><b>%s</b>：%s
				<a href="%s" style="margin-left:6px;font-weight:600;text-decoration:underline;white-space:nowrap;">%s →</a></div>
			</div>
		]],
		title_txt,
		body_txt,
		spl_params_url,
		translate("Shunt Parameters"))
	end
end

local o_autotune_adv = s_global:taboption("adv", DummyValue, "_dns_autotune_hub", translate("Base DNS & Auto-Tune"))
o_autotune_adv.rawhtml = true
o_autotune_adv.cfgvalue = function()
	local base_dns_url = api.url("settings") .. "?expand=dns#dns"
	local tune_api_url = api.url("dns_auto_tune")
	return string.format([[
		<div style="display:flex;flex-wrap:wrap;align-items:center;gap:8px;">
			<button type="button" id="pw_adv_autotune_btn" class="btn cbi-button cbi-button-action" style="margin:0 !important;" onclick="window.pwAdvRunDnsAutoTune(false)">⚡ %s</button>
			<a class="btn cbi-button cbi-button-neutral" style="margin:0 !important;text-decoration:none;" href="%s">⚙ %s →</a>
		</div>
		<div class="cbi-value-description">%s</div>
		<div id="pw_adv_autotune_panel" style="display:none;margin-top:8px;padding:10px 12px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.24));background:var(--pw-sub-surface,rgba(127,127,127,0.045));font-size:12.5px;"></div>
		<script type="text/javascript">
			(function() {
				var TUNE_URL = %q;
				var busy = false, lastRes = null;
				function esc(s) {
					return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) {
						return ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c];
					});
				}
				function chips(arr) {
					if (!Array.isArray(arr) || !arr.length) return "--";
					return arr.map(function(it) {
						var ok = it.ok && it.ms > 0;
						var cls = it.winner ? "pw-pill-green" : (ok ? "pw-pill-slate" : "pw-pill-red");
						return '<span class="pw-pill ' + cls + '" style="font-size:11.5px;font-variant-numeric:tabular-nums;" title="' + esc(it.endpoint || "") + '">'
							+ esc((it.winner ? "★ " : "") + it.name + " [" + String(it.proto || "").toUpperCase() + "]") + " · <b>" + esc(ok ? (it.ms + " ms") : %q) + "</b></span>";
					}).join(" ");
				}
				window.pwAdvRunDnsAutoTune = function(force) {
					var panel = document.getElementById("pw_adv_autotune_panel");
					var btn = document.getElementById("pw_adv_autotune_btn");
					if (!panel || busy) return;
					if (!force && panel.style.display !== "none" && lastRes) { panel.style.display = "none"; return; }
					busy = true;
					if (btn) btn.disabled = true;
					panel.style.display = "block";
					panel.innerHTML = "⚡ " + esc(%q);
					var fd = new FormData();
					fd.append("act", "probe");
					fetch(TUNE_URL, { method: "POST", body: fd }).then(function(r) { return r.json(); }).then(function(res) {
						busy = false;
						if (btn) btn.disabled = false;
						if (!res || !res.ok) {
							panel.innerHTML = '<span class="pw-pill pw-pill-red">⚠ ' + esc((res && res.message) || %q) + '</span>';
							return;
						}
						lastRes = res;
						var rec = res.recommended || {};
						var via = res.proxy_tested
							? '<span class="pw-pill pw-pill-green" style="font-size:11px;">✓ ' + esc(%q) + '</span>'
							: '<span class="pw-pill pw-pill-amber" style="font-size:11px;">ℹ ' + esc(%q) + '</span>';
						panel.innerHTML = '<div style="display:flex;flex-direction:column;gap:7px;">'
							+ '<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:6px 10px;">'
							+ '<div><b>⚡ ' + esc(%q) + '</b> ' + via + '</div>'
							+ '<div style="display:inline-flex;gap:6px;align-items:center;">'
							+ (rec.can_apply ? '<button type="button" class="btn cbi-button cbi-button-apply" style="margin:0 !important;padding:2px 10px;font-size:12px;" onclick="window.pwAdvApplyDnsTune(this)">✓ ' + esc(%q) + '</button>' : '')
							+ '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:2px 9px;font-size:11.5px;" onclick="window.pwAdvRunDnsAutoTune(true)">↻ ' + esc(%q) + '</button>'
							+ '</div></div>'
							+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:5px 6px;"><span style="opacity:0.76;min-width:74px;">' + esc(%q) + ':</span>' + chips(res.remote_candidates) + '</div>'
							+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:5px 6px;"><span style="opacity:0.76;min-width:74px;">' + esc(%q) + ':</span>' + chips(res.direct_candidates) + '</div>'
							+ (rec.summary ? '<div style="font-size:12px;opacity:0.88;">💡 <b>' + esc(%q) + ':</b> ' + esc(rec.summary) + '</div>' : '')
							+ '</div>';
					}).catch(function() {
						busy = false;
						if (btn) btn.disabled = false;
						panel.innerHTML = '<span class="pw-pill pw-pill-red">⚠ ' + esc(%q) + '</span>';
					});
				};
				window.pwAdvApplyDnsTune = function(btn) {
					if (!lastRes || !lastRes.recommended) return;
					if (lastRes.has_custom_private_dns && !window.confirm(%q)) return;
					var rec = lastRes.recommended;
					if (btn) btn.disabled = true;
					var fd = new FormData();
					fd.append("act", "apply");
					if (rec.scenario) fd.append("scenario", rec.scenario);
					if (rec.v2ray_dns_mode != null) fd.append("v2ray_dns_mode", rec.v2ray_dns_mode);
					if (rec.remote_dns_doh) fd.append("remote_dns_doh", rec.remote_dns_doh);
					if (rec.remote_dns) fd.append("remote_dns", rec.remote_dns);
					if (rec.direct_dns_mode != null) fd.append("direct_dns_mode", rec.direct_dns_mode);
					if (rec.direct_dns_doh) fd.append("direct_dns_doh", rec.direct_dns_doh);
					if (rec.direct_dns) fd.append("direct_dns", rec.direct_dns);
					fetch(TUNE_URL, { method: "POST", body: fd }).then(function(r) { return r.json(); }).then(function(res) {
						if (btn) btn.disabled = false;
						if (res && res.ok) {
							if (window.pwToast) window.pwToast("⚡ " + (res.message || ""), "ok");
						} else if (window.pwToast) {
							window.pwToast((res && res.message) || "Error", "err");
						}
					}).catch(function() { if (btn) btn.disabled = false; });
				};
			})();
		</script>
	]],
	api.pcdata(translate("Auto-Tune DNS")),
	base_dns_url,
	api.pcdata(translate("Edit Base Remote / Direct DNS")),
	api.pcdata(translate("Benchmark domestic Direct DNS via WAN and overseas DoH resolvers through your active proxy path, then apply the fastest anti-hijacking combination in one click.")),
	tune_api_url,
	translate("Timeout"),
	translate("Benchmarking domestic Direct DNS & overseas Proxy DoH/DoH3 resolvers in parallel..."),
	translate("DNS benchmark failed."),
	translate("Remote DNS Verified Through Active Proxy"),
	translate("Service Stopped · Tested Direct Reachability Only"),
	translate("Real-Path DNS Benchmark Results"),
	translate("Apply Optimal Combination"),
	translate("Retest"),
	translate("Remote DNS"),
	translate("Direct DNS"),
	translate("Recommended"),
	translate("Network Error"),
	translate("Replace your current custom DNS endpoint with the benchmarked optimal combination?"))
end

o = s_global:taboption("adv", Flag, "filter_proxy_ipv6", translate("Filter Proxy Host IPv6"),
	translate("Filter AAAA (IPv6) records for proxied domains. Keep enabled when your proxy node has no IPv6 outbound (especially when IPv6 TProxy is on) to prevent connection blackholes."))
o.default = "1"
o.rmempty = false

if not is_simple_dns_takeover then
	o = s_global:taboption("adv", ListValue, "chinadns_ng_default_tag", translate("Default DNS"))
	o.default = "none"
	o.rmempty = false
	o:value("none", translate("Smart, Do not accept no-ip reply from Direct DNS"))
	o:value("none_noip", translate("Smart, Accept no-ip reply from Direct DNS"))
	o:value("gfw", translate("Remote DNS"))
	o:value("chn", translate("Direct DNS"))
	o.cfgvalue = function(self, section)
		local val = ListValue.cfgvalue(self, section)
		if not val or val == "" or val == "smart" then
			return "none"
		end
		return val
	end
	o.description = "<ul>"
		.. "<li>" .. translate("When not matching any domain name list:") .. "</li>"
		.. "<li>" .. translate("Remote DNS: Can avoid more DNS leaks, but some domestic domain names maybe to proxy!") .. "</li>"
		.. "<li>" .. translate("Direct DNS: Internet experience may be better, but DNS will be leaked!") .. "</li>"
		.. "<li>" .. translate("Smart: Forward to both direct and remote DNS, if the direct DNS resolution result is a mainland China IP, then use the direct result, otherwise use the remote result.") .. "</li>"
		.. "<li>" .. translate("In smart mode, no-ip reply from Direct DNS:") .. "</li>"
		.. "<li>" .. translate("Do not accept: Wait and use Remote DNS Reply.") .. "</li>"
		.. "<li>" .. translate("Accept: Trust the Reply, using this option can improve DNS resolution speeds for some mainland IPv4-only sites.") .. "</li>"
		.. "</ul>"
end

o = s_global:taboption("adv", Flag, "dns_redirect", translate("DNS Redirect"), translate("Force special DNS server to need proxy devices."))
o.default = "1"
o.rmempty = false

if has_singbox then
	o = s_global:taboption("adv", Flag, "block_browser_doh", translate("Block LAN Browser Private DoH (Anti-Bypass)"),
		translate("Reject LAN client browser Secure DNS (DoH/DoT on ports 443/853) with immediate TCP RST and Firefox canary NXDOMAIN so browsers fall back to router UDP 53 FakeIP/shunting without affecting router-own DoH upstreams."))
	o.default = "0"
	o.rmempty = false

	o = s_global:taboption("adv", DynamicList, "browser_doh_domains", translate("Blocked Browser DoH Domains"),
		translate("Exact or suffix domain list for LAN browser DoH rejection (leave default list or add custom DoH endpoints such as dns.nextdns.io)."))
	o:depends("block_browser_doh", "1")
	o.placeholder = "dns.nextdns.io"
	o.cfgvalue = function(self, section)
		local val = DynamicList.cfgvalue(self, section)
		if type(val) == "table" and #val > 0 then return val end
		if type(val) == "string" and api.trim(val) ~= "" then return { val } end
		return api.DEFAULT_BROWSER_DOH_SUFFIXES
	end
	o.validate = function(self, value)
		if type(value) == "table" then
			local out = {}
			for _, item in ipairs(value) do
				local c = api.sanitize_browser_doh_domain(item)
				if not c then
					return nil, translate("Not valid domain name, please re-enter!")
				end
				out[#out + 1] = c
			end
			return out
		end
		local c = api.sanitize_browser_doh_domain(value)
		if not c then
			return nil, translate("Not valid domain name, please re-enter!")
		end
		return c
	end
	api.preserve_when_hidden(o, "block_browser_doh", "1")
end

o = s_global:taboption("adv", Flag, "dns_coop_enable", translate("External DNS Co-op Mode (AdGuardHome / MosDNS)"),
	translate("Skip port-53 firewall hijacking and system Dnsmasq restarts, exposing KWall's clean shunted DNS on a fixed local port so AdGuardHome / MosDNS can listen on port 53 and keep real LAN client IPs."))
o.default = "0"
o.rmempty = false

local active_coop_p = api.get_cache_var("DNS_COOP_ACTIVE_PORT") or m:get("@global[0]", "dns_coop_port") or "1253"
o = s_global:taboption("adv", Value, "dns_coop_port", translate("Fixed Shunt DNS Port"),
	translate("Set this local address as the sole upstream DNS in AdGuardHome / MosDNS:") .. string.format(
		[[ <code style="padding:2px 6px;border-radius:4px;cursor:pointer;font-weight:600;" title="%s" onclick="navigator.clipboard&&navigator.clipboard.writeText('127.0.0.1:%s');this.textContent='✓ 127.0.0.1:%s';">127.0.0.1:%s</code>]],
		api.pcdata(translate("Click to copy")), api.pcdata(active_coop_p), api.pcdata(active_coop_p), api.pcdata(active_coop_p)))
o.datatype = "port"
o.default = "1253"
o.placeholder = "1253"
o:depends("dns_coop_enable", "1")
api.preserve_when_hidden(o, "dns_coop_enable", "1")

if has_singbox then
	o = s_global:taboption("adv", Value, "remote_dns_client_ip", translate("EDNS Client Subnet"))
	o.description = translate("Notify the DNS server when the DNS query is notified, the location of the client (cannot be a private IP address).") .. "<br />" ..
		translate("This feature requires the DNS server to support the Edns Client Subnet (RFC7871).")
	o.validate = function(self, value)
		local v = api.normalize_net_token(value or "", "nospace")
		if v == "" then return "" end
		if datatypes.ipaddr(v) or datatypes.ipmask4(v) or datatypes.ipmask6(v) then return v end
		return nil, translate("Not valid IP format, please re-enter!")
	end

end

if has_singbox then
	o = s_global:taboption("adv", Flag, "remote_fakedns", '<span style="color:#FF8C00;font-weight:600;">FakeDNS</span> ' .. translate("Main switch"),
		translate("Return virtual FakeIP (198.18.0.0/16) immediately for all proxied channels and proxy default outbound to eliminate remote DNS round-trip latency; direct rules and the scene presets below always resolve real IPs."))
	o.default = "0"
	o.rmempty = false
	o.cfgvalue = function(self, section)
		local v = m:get(section, "remote_fakedns")
		if v == "1" or v == "0" then return v end
		if m:get("simpleshunt") and m:get("simpleshunt", "fakedns") == "1" then
			return "1"
		end
		return self.default
	end
	o.write = function(self, section, value)
		local nv = (tostring(value or "0") == "1") and "1" or "0"
		Flag.write(self, section, nv)
		if m:get("simpleshunt") then
			m:set("simpleshunt", "fakedns", nv)
			m:del("simpleshunt", "default_fakedns")
		end
	end
	o.remove = function(self, section)
		Flag.write(self, section, "0")
		if m:get("simpleshunt") then
			m:set("simpleshunt", "fakedns", "0")
			m:del("simpleshunt", "default_fakedns")
		end
	end

	o = s_global:taboption("adv", MultiValue, "fakeip_bypass_presets", translate("Always-Real-IP Scene Presets (Bypass FakeIP)"),
		translate("Force real IP DNS answers for latency/STUN/certificate-sensitive services while keeping FakeIP fast routing for everything else (zero stock rule file modification)."))
	o.widget = "checkbox"
	o:depends("remote_fakedns", "1")
	api.preserve_when_hidden(o, "remote_fakedns", "1")
	o:value("game_console", "🎮 " .. translate("Console Gaming & STUN (Switch / PS5 / Xbox / Steam)"))
	o:value("voice_webrtc", "📞 " .. translate("Google Voice / WebRTC / Discord STUN"))
	o:value("apple_push", "🍎 " .. translate("Apple Push / Time / GS Activation"))
	o:value("cn_banking", "🏦 " .. translate("Domestic Banking / Payment / Gov Cert-Pinned Apps"))
end

local o_dns_ov_col = s_global:taboption("adv", DummyValue, "_dns_overrides_collapse", translate("Per-Domain DNS Overrides"))
o_dns_ov_col.rawhtml = true
o_dns_ov_col.cfgvalue = function(self, section)
	local raw_ov = m:get(section, "dns_overrides")
	local has_ov = false
	if type(raw_ov) == "table" then
		has_ov = (#raw_ov > 0)
	elseif type(raw_ov) == "string" then
		has_ov = (api.trim(raw_ov) ~= "")
	end
	return string.format([[
		<button type="button" class="btn cbi-button cbi-button-neutral pw-collapse-btn" id="pw_btn_dns_overrides"
			onclick='window.pwToggleCollapsible("pw_btn_dns_overrides", ["dns_overrides"])'
			data-show-text="%s" data-hide-text="%s">%s ▾</button>
		<div class="cbi-value-description">%s</div>
		<script type="text/javascript">
			document.addEventListener("DOMContentLoaded", function() {
				if (window.pwInitCollapsibleGroup) {
					window.pwInitCollapsibleGroup("pw_btn_dns_overrides", ["dns_overrides"], %s);
				}
			});
		</script>
	]],
	api.pcdata(translate("Configure Per-Domain DNS / Static Hosts")),
	api.pcdata(translate("Hide Per-Domain DNS Overrides")),
	api.pcdata(translate("Configure Per-Domain DNS / Static Hosts")),
	api.pcdata(translate("Route specific domains to a dedicated streaming-unlock DNS, enterprise split-DNS, or static LAN IP ahead of FakeIP (optional).")),
	has_ov and "false" or "true")
end

o = s_global:taboption("adv", TextValue, "dns_overrides", translate("DNS Override Rules"),
	translate("One rule per line: <code>domain target [direct|proxy]</code> or Surfboard <code>domain = server:dns / alias</code>. Matches ahead of FakeIP.<br />Examples: <code>netflix.com 154.12.x.x direct</code> · <code>*.dev = 192.168.1.10, fd00::10</code> (Multi-IP) · <code>app.home = nas.lan</code> (Local CNAME Alias) · <code>telemetry.example.com rcode://nxdomain</code>"))
o.rows = 5
o.wrap = "off"
o.cfgvalue = function(self, section)
	local v = m:get(section, self.option)
	if type(v) == "table" then return table.concat(v, "\n") end
	return v or ""
end
o.write = function(self, section, value)
	local lines = {}
	for ln in tostring(value or ""):gsub("\r\n", "\n"):gmatch("[^\n]+") do
		local cl = api.trim(ln)
		if cl ~= "" then lines[#lines + 1] = cl end
	end
	if #lines > 0 then
		m:set(section, self.option, table.concat(lines, "\n"))
	else
		m:del(section, self.option)
	end
end

local o_dnspath = s_global:taboption("adv", DummyValue, "_dns_query_path_preview", "")
o_dnspath.template = m:template_path("/cbi/fullwidth_html")
o_dnspath.rawhtml = true
o_dnspath.cfgvalue = function()
	local steps = simple_util.build_dns_query_path(m) or {}
	local rows_html = {}
	local pill_map = {
		direct = "pw-pill-green",
		proxy = "pw-pill-blue",
		fakeip = "pw-pill-purple",
		coop = "pw-pill-amber",
		list = "pw-pill-slate",
	}
	for idx, st in ipairs(steps) do
		local pcls = pill_map[st.kind] or "pw-pill-slate"
		local step_target = "@basic_dns"
		local b_raw = tostring(st.badge or "")
		if st.kind == "coop" then
			step_target = "dns_coop_enable"
		elseif b_raw == translate("DNS Override") or b_raw == "DNS Override" then
			step_target = "dns_overrides"
		elseif b_raw:find("Fake") or st.kind == "fakeip" then
			step_target = is_simple_dns_takeover and "@shunt" or "remote_fakedns"
		elseif b_raw == "Final" then
			step_target = is_simple_dns_takeover and "@shunt" or "chinadns_ng_default_tag"
		end
		rows_html[#rows_html + 1] = string.format([[
			<div onclick="window.pwJumpDnsPathStep && window.pwJumpDnsPathStep('%s')" title="%s" style="cursor:pointer;display:flex;flex-wrap:wrap;align-items:center;gap:8px 10px;padding:7px 10px;border-radius:7px;border:1px solid rgba(127,127,127,0.2);background:rgba(127,127,127,0.04);font-size:12.5px;transition:background 0.15s;">
				<span style="display:inline-flex;align-items:center;justify-content:center;width:20px;height:20px;border-radius:50%%;background:rgba(127,127,127,0.16);font-size:11.5px;font-weight:700;flex-shrink:0;">%d</span>
				<span class="pw-pill %s" style="font-size:11px;flex-shrink:0;">%s</span>
				<span style="font-weight:600;min-width:160px;flex:1 1 180px;">%s</span>
				<span style="font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;font-size:12px;opacity:0.92;">→ %s</span>
				<span style="font-size:11.5px;opacity:0.7;">(%s)</span>
			</div>
		]],
		api.pcdata(step_target),
		api.pcdata(translate("Click to locate related DNS setting")),
		idx,
		pcls,
		api.pcdata(st.badge or ""),
		api.pcdata(st.scope or ""),
		api.pcdata(st.server or ""),
		api.pcdata(st.note or ""))
	end
	return string.format([[
		<div style="margin-top:10px;padding:12px 14px;border-radius:9px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.24));background:var(--pw-sub-surface,rgba(127,127,127,0.05));">
			<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:6px;margin-bottom:8px;">
				<div style="font-weight:700;font-size:13.5px;">🧭 %s</div>
				<span style="font-size:11.5px;opacity:0.72;">%s</span>
			</div>
			<div style="display:flex;flex-direction:column;gap:6px;">%s</div>
		</div>
		<script type="text/javascript">
			window.pwJumpDnsPathStep = function(target) {
				if (target === "@basic_dns") {
					window.location.href = "%s";
					return;
				}
				if (target === "@shunt") {
					window.location.href = "%s";
					return;
				}
				if (target === "dns_overrides") {
					var colBtn = document.getElementById("pw_btn_dns_overrides");
					if (colBtn && colBtn.getAttribute("data-collapsed") !== "0") {
						colBtn.click();
					}
				}
				var row = document.querySelector('div.cbi-value[data-name="' + target + '"], div.cbi-value[id$="-' + target + '"]');
				if (row) {
					row.scrollIntoView({ behavior: "smooth", block: "center" });
					row.classList.remove("pw-focus-pulse");
					void row.offsetWidth;
					row.classList.add("pw-focus-pulse");
				}
			};
		</script>
	]],
	api.pcdata(translate("Live DNS Query Path")),
	api.pcdata(translate("Derived automatically in actual matching order from your active configuration (click any step to locate setting)")),
	table.concat(rows_html, ""),
	api.url("settings") .. "?expand=dns#dns",
	api.url("simple_shunt") .. "?tab=params")
end

-- 2. Sub-Tab: Port Forwarding & Transparent Proxy Scope (forwarding)

local o_fwd_div1 = s_global:taboption("forwarding", DummyValue, "_div_fwd_scope", "")
o_fwd_div1.template = m:template_path("/cbi/section_divider")
o_fwd_div1.divider_title = translate("Transparent Proxy Scope")
o_fwd_div1.divider_desc = translate("Control whether the router itself and LAN client devices use transparent proxy")
o_fwd_div1.is_first = true

local lan_mode_cur = m:get("@global[0]", "lan_access_mode") or "default"
local active_lan_acl_count = 0
m:foreach("lan_acl", function(r)
	if r.enabled ~= "0" then active_lan_acl_count = active_lan_acl_count + 1 end
end)
local fwd_acl_tip_html
if lan_mode_cur == "whitelist" then
	fwd_acl_tip_html = string.format(
		'<span class="pw-text-ok" style="font-weight:600;">🛡 %s (%d)</span> · <a style="font-weight:600;text-decoration:underline;" href="%s">%s →</a>',
		translate("Whitelist Proxy Mode"), active_lan_acl_count, api.url("devices"), translate("Device Access Control"))
elseif active_lan_acl_count > 0 then
	fwd_acl_tip_html = string.format(
		'<span class="pw-text-ok" style="font-weight:600;">⚡ %s (%d)</span> · <a style="font-weight:600;text-decoration:underline;" href="%s">%s →</a>',
		translate("Kernel Device Rules"), active_lan_acl_count, api.url("devices"), translate("Device Access Control"))
else
	fwd_acl_tip_html = string.format('<a style="font-weight:600;text-decoration:underline;" href="%s">%s →</a>',
		api.url("devices"), translate("Device Access Control"))
end

local has_tproxy_glob, has_ipv6_tproxy_glob = api.get_transparent_proxy_support()
if has_tproxy_glob then
	o = s_global:taboption("forwarding", Flag, "localhost_proxy", translate("Localhost Proxy"), translate("When selected, localhost can transparent proxy."))
	o.default = "1"
	o.rmempty = false

	local o_lbs_val = s_global:taboption("forwarding", Value, "local_bypass_svcs", translate("Local Direct-Bypass Daemons"))
	o_lbs_val:depends("localhost_proxy", "1")
	api.preserve_when_hidden(o_lbs_val, "localhost_proxy", "1")
	o_lbs_val.template = m:template_path("/cbi/fullwidth_html")
	o_lbs_val.rawhtml = true
	o_lbs_val.cfgvalue = function(self, section)
		local cands, eff_list = api.get_local_service_candidates()
		local stored_raw = m:get(section, "local_bypass_svcs")
		local eff_str = (#eff_list == 0) and "none" or table.concat(eff_list, " ")
		if stored_raw and api.trim(tostring(stored_raw)) ~= "" then
			eff_str = api.trim(tostring(stored_raw))
		end
		local cbid = "cbid." .. self.config .. "." .. section .. ".local_bypass_svcs"
		local pills = {}
		for _, item in ipairs(cands) do
			local dot_html = item.running
				and '<span style="display:inline-block;width:6px;height:6px;border-radius:50%;background:#22c55e;margin-right:5px;vertical-align:middle;" title="' .. api.pcdata(translate("Running")) .. '"></span>'
				or ""
			local cls = item.selected and "pw-pill pw-pill-green" or "pw-pill pw-pill-slate"
			pills[#pills + 1] = string.format(
				'<button type="button" class="pw-bare-btn %s kw-lbs-chip" data-svc="%s" data-on="%s" onclick="window.kwToggleLocalBypassSvc(this)" style="cursor:pointer;padding:3px 10px;font-size:12px;transition:all .15s ease;">%s<span>%s</span></button>',
				cls,
				api.pcdata(item.id),
				item.selected and "1" or "0",
				dot_html,
				api.pcdata(item.label)
			)
		end
		return string.format([[
			<div style="margin:2px 0 8px 0;padding:10px 13px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.22));background:var(--pw-sub-surface,rgba(127,127,127,0.04));">
				<input type="hidden" id="%s" name="%s" value="%s" />
				<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:6px;margin-bottom:7px;">
					<div style="font-weight:600;font-size:12.8px;">🛡 %s</div>
					<span style="font-size:11.5px;opacity:0.72;">%s</span>
				</div>
				<div id="kw_lbs_chip_wrap" style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;">%s</div>
				<div style="font-size:11.5px;opacity:0.72;margin-top:7px;">%s</div>
			</div>
			<script type="text/javascript">
				window.kwToggleLocalBypassSvc = function(btn) {
					if (!btn) return;
					var nextOn = btn.getAttribute("data-on") === "1" ? "0" : "1";
					btn.setAttribute("data-on", nextOn);
					btn.className = "pw-bare-btn " + (nextOn === "1" ? "pw-pill pw-pill-green" : "pw-pill pw-pill-slate") + " kw-lbs-chip";
					var wrap = document.getElementById("kw_lbs_chip_wrap");
					var sel = [];
					if (wrap) {
						wrap.querySelectorAll(".kw-lbs-chip").forEach(function(el) {
							if (el.getAttribute("data-on") === "1") sel.push(el.getAttribute("data-svc"));
						});
					}
					var valStr = sel.length ? sel.join(" ") : "none";
					var hid = document.getElementById(%s);
					if (hid) hid.value = valStr;
					var fd = new URLSearchParams();
					fd.set("svcs", valStr);
					fetch(%s, {
						method: "POST",
						headers: { "Content-Type": "application/x-www-form-urlencoded; charset=UTF-8" },
						body: fd.toString()
					}).then(function(r) { return r.json(); }).then(function(res) {
						if (res && res.ok && window.pwToast) {
							window.pwToast((res.hot ? "⚡ " : "✓ ") + (res.message || ""), "ok");
						}
					}).catch(function() {});
				};
			</script>
		]],
		api.pcdata(cbid), api.pcdata(cbid), api.pcdata(eff_str),
		api.pcdata(translate("Router Local Service Direct Bypass (cgroupv2 / UID)")),
		api.pcdata(translate("Green capsules bypass router self-proxy directly in kernel (click to hot-apply)")),
		table.concat(pills, ""),
		api.pcdata(translate("Prevents P2P overlay VPN NAT traversal (Tailscale / ZeroTier) and BT downloaders from being hijacked by localhost proxy. Core system services (dnsmasq / NTP / ubus) are always protected.")),
		api.jsonc.stringify(cbid),
		api.jsonc.stringify(api.url("local_bypass_save")))
	end
	o_lbs_val.write = function(self, section, value)
		local raw = api.trim(tostring(value or ""))
		if raw == "" then raw = "none" end
		local clean = api.get_effective_local_bypass_svcs(raw)
		local next_val = (#clean == 0) and "none" or table.concat(clean, " ")
		local cur_stored = self.map:get(section, "local_bypass_svcs")
		if cur_stored == nil then
			local _, def_list = api.get_local_service_candidates()
			local def_str = (#def_list == 0) and "none" or table.concat(def_list, " ")
			if next_val == def_str then return end
		elseif api.trim(tostring(cur_stored)) == next_val then
			return
		end
		self.map:set(section, "local_bypass_svcs", next_val)
	end
	o_lbs_val.remove = function() end

	local fwd_socks_jump_html = string.format(
		'<a href="#Socks" onclick="return window.pwSwitchOtherTab ? window.pwSwitchOtherTab(\'Socks\') : true;" style="font-weight:600;text-decoration:underline;white-space:nowrap;">%s →</a>',
		api.pcdata(translate("Socks Config")))
	o = s_global:taboption("forwarding", Flag, "client_proxy", translate("Client Proxy"),
		translate("Control whether LAN client devices enter transparent proxy. Uncheck to keep all LAN devices 100% native direct without DNS hijacking (ideal when serving only explicit Local Socks/HTTP ports or router localhost proxy); to proxy only selected LAN devices, keep enabled and use Whitelist Proxy Mode.")
		.. "<br />" .. fwd_acl_tip_html .. " · " .. fwd_socks_jump_html)
	o.default = "1"
	o.rmempty = false
else
	local missing_html = string.format([[<span class="cbi-checkbox"><input class="cbi-input-checkbox" type="checkbox" disabled="disabled" /><label></label></span><div class="cbi-value-description"><span class="pw-text-danger">%s</span></div>]], translate("Missing components, transparent proxy is unavailable."))
	o = s_global:taboption("forwarding", DummyValue, "localhost_proxy", translate("Localhost Proxy"))
	o.rawhtml = true
	o.cfgvalue = function() return missing_html end

	o = s_global:taboption("forwarding", DummyValue, "client_proxy", translate("Client Proxy"), fwd_acl_tip_html)
	o.rawhtml = true
	o.cfgvalue = function() return missing_html end
end

-- 3. Sub-Tab: Core Parameters (core)
if has_singbox then
	o = s_global:taboption("core", DummyValue, "_core_holder", "")
	o.template = m:template_path("/cbi/tab_holder")
end

-- 4. Sub-Tab: Local Socks (Socks)
local o_socks_div = s_global:taboption("Socks", DummyValue, "_div_socks_main", "")
o_socks_div.template = m:template_path("/cbi/section_divider")
o_socks_div.divider_title = translate("Local SOCKS5 / HTTP Proxy Server")
o_socks_div.divider_desc = translate("Expose independent local proxy ports on the router for browser extensions, LAN devices, or upstream chain-proxy detours")
o_socks_div.is_first = true

o = s_global:taboption("Socks", Flag, "socks_enabled", "Socks " .. translate("Main switch"),
	translate("Run independent local SOCKS5 / HTTP proxy ports on the router for browser extensions, LAN devices, or upstream chain-proxy detours."))
o.default = "0"
o.rmempty = false
if has_active_socks and m:get("@global[0]", "socks_enabled") ~= "1" then
	o.description = (o.description or "") .. "<br /><span class='pw-text-warn' style='font-weight:600;'>"
		.. translate("Enabled Socks instances exist below. Turn on the Socks Main switch and Save & Apply to activate them.")
		.. "</span>"
end

-- 5. Sub-Tab: System & Maintain (maintain: Component Status + Package Updates + Backup & Snapshots)
local com = require "luci.kwall.com"

o = s_global:taboption("maintain", DummyValue, "_app_version_embed")
o.template = m:template_path("/app_update/app_version")
o.com = com

o = s_global:taboption("maintain", DummyValue, "_backup_embed")
o.template = m:template_path("/global/backup")

-- [[ Mounted Sections for Categorized Sub-Tabs ]] --

-- A. Mounted into `forwarding` Tab: Forwarding Ports, Exemptions & Advanced Policy
s = m:section(NamedSection, "@global_forwarding[0]", "global_forwarding")

local COMMON_TCP_PORTS = "22,25,53,80,143,443,853,873,5222,8080,8443,9418"

local o_fwd_div2 = s:option(DummyValue, "_div_fwd_adv", "")
o_fwd_div2.template = m:template_path("/cbi/section_divider")
o_fwd_div2.divider_title = translate("Forwarding Ports & Advanced Policy")
o_fwd_div2.divider_desc = translate("Configure intercepted TCP/UDP destination ports, excluded ports, and QUIC fallback policy")
o_fwd_div2.is_first = false

o = s:option(Value, "tcp_redir_ports", translate("TCP Redir Ports"))
o.default = COMMON_TCP_PORTS
o.rmempty = false
o:value(COMMON_TCP_PORTS, translate("Common Use"))
o:value("1:65535", translate("All"))
o:value("80,443", translate("Only Web"))
o:value("disable", translate("Do Not Forward (Disable)"))
o.validate = port_validate

o = s:option(Value, "udp_redir_ports", translate("UDP Redir Ports"),
	translate("The port settings support single ports and ranges.<br>Separate multiple ports with commas (,).<br>Example: 21,80,443,1000:2000."))
o.default = "1:65535"
o.rmempty = false
o:value("1:65535", translate("All"))
o:value("disable", translate("Do Not Forward (Disable)"))
o:value("53", "DNS (53)")
o.validate = port_validate

local fwd_noredir_fields_js = '["tcp_no_redir_ports","udp_no_redir_ports"]'
local cur_tcp_nr = api.trim(tostring(m:get("@global_forwarding[0]", "tcp_no_redir_ports") or ""))
local cur_udp_nr = api.trim(tostring(m:get("@global_forwarding[0]", "udp_no_redir_ports") or ""))
local has_custom_noredir = (cur_tcp_nr ~= "" and cur_tcp_nr ~= "disable")
	or (cur_udp_nr ~= "" and cur_udp_nr ~= "disable")

o = s:option(DummyValue, "_fwd_no_redir_collapse", translate("Excluded No-Redir Ports"))
o.rawhtml = true
o.cfgvalue = function()
	local summary_pill = ""
	if has_custom_noredir then
		local parts = {}
		if cur_tcp_nr ~= "" and cur_tcp_nr ~= "disable" then parts[#parts + 1] = "TCP " .. api.pcdata(cur_tcp_nr) end
		if cur_udp_nr ~= "" and cur_udp_nr ~= "disable" then parts[#parts + 1] = "UDP " .. api.pcdata(cur_udp_nr) end
		summary_pill = string.format(' <span class="pw-pill pw-pill-amber" style="margin-left:6px;font-size:11.5px;">%s</span>', table.concat(parts, " · "))
	end
	return string.format([[
		<button type="button" class="btn cbi-button cbi-button-neutral pw-collapse-btn" id="pw_btn_fwd_noredir"
			onclick='window.pwToggleCollapsible("pw_btn_fwd_noredir", %s)'
			data-show-text="%s" data-hide-text="%s">%s ▾</button>%s
		<div class="cbi-value-description">%s</div>
		<script type="text/javascript">
			document.addEventListener("DOMContentLoaded", function() {
				if (window.pwInitCollapsibleGroup) {
					window.pwInitCollapsibleGroup("pw_btn_fwd_noredir", %s, %s);
				}
			});
		</script>
	]],
	fwd_noredir_fields_js,
	api.pcdata(translate("Configure Excluded TCP / UDP No-Redir Ports")),
	api.pcdata(translate("Hide Excluded TCP / UDP No-Redir Ports")),
	api.pcdata(has_custom_noredir and translate("Hide Excluded TCP / UDP No-Redir Ports") or translate("Configure Excluded TCP / UDP No-Redir Ports")),
	summary_pill,
	api.pcdata(translate("Global destination port exemptions bypassed directly in kernel before transparent proxy (prefer Per-Device Fine-Tuning or Local Service Direct Bypass for device/daemon rules).")),
	fwd_noredir_fields_js,
	has_custom_noredir and "false" or "true")
end

o = s:option(Value, "tcp_no_redir_ports", translate("TCP No Redir Ports"))
o.default = "disable"
o:value("disable", translate("No patterns are used"))
o:value("1:65535", translate("All"))
o.validate = port_validate

o = s:option(Value, "udp_no_redir_ports", translate("UDP No Redir Ports"),
	translate("Fill in the ports you don't want to be forwarded by the agent, with the highest priority."))
o.default = "disable"
o:value("disable", translate("No patterns are used"))
o:value("1:65535", translate("All"))
o.validate = port_validate

o = s:option(Flag, "udp_proxy_drop_ports", translate("Disable Proxy QUIC (UDP 443)"),
	translate("Block UDP 443 only on proxied destinations (domestic direct sites keep full-speed QUIC/HTTP3) so browsers fall back to TCP/TLS, avoiding ISP UDP QoS throttling. Turn off only when using Hysteria2/TUIC or services requiring native HTTP/3 / WebTransport."))
o.enabled = "443"
o.disabled = "disable"
o.default = "443"
o.rmempty = false
o.cfgvalue = function(self, section)
	local val = self.map:get(section, self.option)
	if val == nil then return self.default end
	return (val ~= "disable" and val ~= "" and val ~= "0") and "443" or "disable"
end

local is_rh_fwd = api.is_returnhome_mode()
local can_v6_tproxy = (has_tproxy_glob and has_ipv6_tproxy_glob) and true or false
local cur_v6_tp = tostring(m:get("@global_forwarding[0]", "ipv6_tproxy") or "")
local cur_v6_lg = tostring(m:get("@global_forwarding[0]", "ipv6_leak_guard") or "")
local cur_v6_mode
if cur_v6_tp == "1" then
	cur_v6_mode = "tproxy"
elseif is_rh_fwd or cur_v6_lg == "0" then
	cur_v6_mode = "passthrough"
else
	cur_v6_mode = "leak_guard"
end

o = s:option(ListValue, "_ipv6_policy", translate("IPv6 Traffic Policy"))
o.default = is_rh_fwd and "passthrough" or "leak_guard"
o.rmempty = false
if not is_rh_fwd then
	o:value("leak_guard", translate("Domestic IPv6 Direct · Block Overseas IPv6 Leaks (Recommended)"))
	if can_v6_tproxy or cur_v6_tp == "1" then
		o:value("tproxy", translate("Enable IPv6 Transparent Proxy (Dual-Stack TProxy / TUN)"))
	end
	o:value("passthrough", translate("Allow All IPv6 Direct (Disable Overseas Leak Guard · Pure IPv6 / PT)"))
else
	o:value("passthrough", translate("Disable IPv6 Proxy (Keep Local IPv6 Direct)"))
	if can_v6_tproxy or cur_v6_tp == "1" then
		o:value("tproxy", translate("Enable IPv6 Transparent Proxy (Dual-Stack TProxy / TUN)"))
	end
end
do
	local desc_parts = {}
	if not is_rh_fwd then
		desc_parts[#desc_parts + 1] = string.format(
			'<span id="pw_v6pol_desc_guard" style="display:%s;">%s</span>',
			(cur_v6_mode == "leak_guard") and "inline" or "none",
			api.pcdata(translate("Keep domestic IPv6 direct at full speed while rejecting unproxied overseas IPv6 so browsers fall back to proxied IPv4 in <1ms without leaking your real ISP location."))
		)
	end
	desc_parts[#desc_parts + 1] = string.format(
		'<span id="pw_v6pol_desc_tproxy" style="display:%s;">%s <a href="#adv" onclick="return window.pwJumpToFilterV6 ? window.pwJumpToFilterV6() : true;" style="font-weight:600;text-decoration:underline;white-space:nowrap;">%s →</a></span>',
		(cur_v6_mode == "tproxy") and "inline" or "none",
		api.pcdata(translate("Intercept LAN and router IPv6 traffic via TProxy/TUN. Ensure your active node supports IPv6 egress, or keep AAAA filtering enabled in Advanced DNS to prevent dual-stack timeouts:")),
		api.pcdata(translate("Filter Proxy Host IPv6"))
	)
	desc_parts[#desc_parts + 1] = string.format(
		'<span id="pw_v6pol_desc_passthrough" style="display:%s;">%s</span>',
		(cur_v6_mode == "passthrough") and "inline" or "none",
		api.pcdata(is_rh_fwd
			and translate("Keep local overseas IPv6 traffic direct without entering Return-Home proxy.")
			or translate("Do not proxy or block overseas IPv6 traffic. Use only on pure IPv6 dedicated lines, education networks, or overseas PT peers."))
	)
	if not can_v6_tproxy and cur_v6_tp ~= "1" then
		desc_parts[#desc_parts + 1] = string.format(
			'<div style="margin-top:3px;opacity:0.78;">ℹ %s</div>',
			api.pcdata(translate("IPv6 TProxy option is hidden because kernel module kmod-nft-tproxy (IPv6) is not installed."))
		)
	end
	o.description = table.concat(desc_parts, "")
end
o.cfgvalue = function(self, section)
	local tp = self.map:get(section, "ipv6_tproxy")
	if tp == "1" then
		return "tproxy"
	end
	if is_rh_fwd then
		return "passthrough"
	end
	if self.map:get(section, "ipv6_leak_guard") == "0" then
		return "passthrough"
	end
	return "leak_guard"
end
local function apply_ipv6_policy(map, section, mode)
	if mode == "tproxy" then
		if map:get(section, "ipv6_tproxy") ~= "1" then
			map:set(section, "ipv6_tproxy", "1")
		end
		if map:get(section, "ipv6_leak_guard") ~= nil then
			map:del(section, "ipv6_leak_guard")
		end
	elseif mode == "passthrough" then
		if map:get(section, "ipv6_tproxy") ~= nil then
			map:del(section, "ipv6_tproxy")
		end
		if is_rh_fwd then
			if map:get(section, "ipv6_leak_guard") ~= nil then
				map:del(section, "ipv6_leak_guard")
			end
		else
			if map:get(section, "ipv6_leak_guard") ~= "0" then
				map:set(section, "ipv6_leak_guard", "0")
			end
		end
	else
		if map:get(section, "ipv6_tproxy") ~= nil then
			map:del(section, "ipv6_tproxy")
		end
		if map:get(section, "ipv6_leak_guard") ~= nil then
			map:del(section, "ipv6_leak_guard")
		end
	end
end
o.write = function(self, section, value)
	apply_ipv6_policy(self.map, section, tostring(value or self.default))
end
o.remove = function(self, section)
	apply_ipv6_policy(self.map, section, self.default)
end

if not is_rh_fwd then
	o = s:option(Flag, "webrtc_leak_guard", translate("WebRTC Real-IP Leak Protection"),
		translate("Route public STUN probes (UDP 3478/5349) through proxy ahead of domestic IP bypass so overseas pages cannot harvest your real domestic WAN IP. Uncheck (or exempt specific gaming devices) if domestic multiplayer NAT checks, domestic P2P calls, or Moonlight/Parsec traversal become strict.")
		.. " · " .. string.format('<a style="font-weight:600;text-decoration:underline;white-space:nowrap;" href="%s">%s →</a>',
			api.url("devices"), api.pcdata(translate("Device Access Control"))))
	o.default = "1"
	o.rmempty = false
end

if has_singbox and fs.access("/dev/net/tun") then
	o = s:option(ListValue, "proxy_engine", translate("Transparent Proxy Engine"),
		translate("Standard Redirect/TProxy offers maximum throughput. Switch to Hybrid TUN for console/PC multiplayer games and overseas ICMP ping without interrupting Mainland IP Acceleration."))
	o:value("standard", translate("Standard Mode (TCP Redirect + UDP TProxy · Recommended)"))
	o:value("tun_hybrid", translate("Gaming Hybrid Mode (TCP Redirect + UDP/ICMP Sing-Box TUN)"))
	o:value("tun_full", translate("Full Virtual NIC Mode (TCP/UDP/ICMP Sing-Box TUN · No TProxy Module Needed)"))
	o.default = "standard"
	o.rmempty = false
end

local DSCP_NAME_MAP = {
	CS0 = 0, BE = 0, DF = 0, LE = 1,
	CS1 = 8, AF11 = 10, AF12 = 12, AF13 = 14,
	CS2 = 16, AF21 = 18, AF22 = 20, AF23 = 22,
	CS3 = 24, AF31 = 26, AF32 = 28, AF33 = 30,
	CS4 = 32, AF41 = 34, AF42 = 36, AF43 = 38,
	CS5 = 40, EF = 46, CS6 = 48, CS7 = 56,
}

local fwd_mark_fields_js = '["bypass_dscp","bypass_fwmark"]'
local cur_bdscp = api.trim(tostring(m:get("@global_forwarding[0]", "bypass_dscp") or ""))
local cur_bfwmark = api.trim(tostring(m:get("@global_forwarding[0]", "bypass_fwmark") or ""))
local has_custom_mark_bypass = (cur_bdscp ~= "" and cur_bdscp ~= "disable")
	or (cur_bfwmark ~= "" and cur_bfwmark ~= "disable")

o = s:option(DummyValue, "_fwd_mark_collapse", translate("Packet Mark & DSCP Exemptions"))
o.rawhtml = true
o.cfgvalue = function()
	local summary_pill = ""
	if has_custom_mark_bypass then
		local parts = {}
		if cur_bdscp ~= "" and cur_bdscp ~= "disable" then parts[#parts + 1] = "DSCP " .. api.pcdata(cur_bdscp) end
		if cur_bfwmark ~= "" and cur_bfwmark ~= "disable" then parts[#parts + 1] = "FWMark " .. api.pcdata(cur_bfwmark) end
		summary_pill = string.format(' <span class="pw-pill pw-pill-amber" style="margin-left:6px;font-size:11.5px;">%s</span>', table.concat(parts, " · "))
	end
	return string.format([[
		<button type="button" class="btn cbi-button cbi-button-neutral pw-collapse-btn" id="pw_btn_fwd_mark"
			onclick='window.pwToggleCollapsible("pw_btn_fwd_mark", %s)'
			data-show-text="%s" data-hide-text="%s">%s ▾</button>%s
		<div class="cbi-value-description">%s</div>
		<script type="text/javascript">
			document.addEventListener("DOMContentLoaded", function() {
				if (window.pwInitCollapsibleGroup) {
					window.pwInitCollapsibleGroup("pw_btn_fwd_mark", %s, %s);
				}
			});
		</script>
	]],
	fwd_mark_fields_js,
	api.pcdata(translate("Configure DSCP / External FWMark Direct Bypass")),
	api.pcdata(translate("Hide DSCP / FWMark Direct Bypass")),
	api.pcdata(has_custom_mark_bypass and translate("Hide DSCP / FWMark Direct Bypass") or translate("Configure DSCP / External FWMark Direct Bypass")),
	summary_pill,
	api.pcdata(translate("KWall uses bitmask 0xff0000ff (preserving 0x00ffff00 for mwan3 multi-WAN and Tailscale). Optionally exempt BT/NAS DSCP or custom fwmark traffic directly in kernel.")),
	fwd_mark_fields_js,
	has_custom_mark_bypass and "false" or "true")
end

o = s:option(Value, "bypass_dscp", translate("Bypass DSCP"),
	translate("Packets matching these DSCP classes (0-63 or CS1/LE/EF) bypass transparent proxy in kernel (non-FakeIP traffic). Ideal for qBittorrent / Transmission / NAS background transfers."))
o:value("", translate("Disable"))
o:value("8", "CS1 (8) · " .. translate("BT / Background Bulk Transfer"))
o:value("1", "LE (1) · " .. translate("Lower-Effort Background Scavenger"))
o:value("1,8", "LE + CS1 (1, 8) · " .. translate("Recommended BT / PT Direct Bypass"))
o:value("46", "EF (46) · " .. translate("Real-Time Voice / VoIP"))
o.placeholder = "1,8"
o.validate = function(self, value)
	local v = api.trim(tostring(value or ""))
	if v == "" or v == "disable" then return "" end
	local out, seen = {}, {}
	for tok in v:gmatch("[^%s,;|]+") do
		local up = tok:upper()
		local num = DSCP_NAME_MAP[up]
		if num == nil and up:match("^%d+$") then
			local n = tonumber(up)
			if n and n >= 0 and n <= 63 then num = n end
		end
		if num == nil then
			return nil, translate("Invalid DSCP value (enter 0-63 or standard class names such as CS1, LE, EF, AF11).")
		end
		if not seen[num] then
			seen[num] = true
			out[#out + 1] = tostring(num)
		end
	end
	return table.concat(out, ",")
end

o = s:option(Value, "bypass_fwmark", translate("Bypass FWMark"),
	translate("Packets matching mark or mark/mask (e.g. 0x100/0xff00) bypass transparent proxy in kernel. Comma-separated."))
o.placeholder = "0x100/0xff00"
o.validate = function(self, value)
	local v = api.normalize_net_token(value or "", "nospace")
	if v == "" or v == "disable" then return "" end
	local out = {}
	for tok in v:gmatch("[^%s,;]+") do
		local m_val, m_mask = tok:match("^([^/]+)/([^/]+)$")
		if not m_val then m_val, m_mask = tok, nil end
		local function ok_hex_or_dec(x)
			return x and (x:match("^0[xX]%x+$") ~= nil or x:match("^%d+$") ~= nil)
		end
		if not ok_hex_or_dec(m_val) or (m_mask and not ok_hex_or_dec(m_mask)) then
			return nil, translate("Invalid FWMark format (use hex or decimal mark or mark/mask, e.g. 0x100/0xff00).")
		end
		out[#out + 1] = m_mask and (m_val:lower() .. "/" .. m_mask:lower()) or m_val:lower()
	end
	return table.concat(out, ",")
end



-- B. Mounted into `core` Tab: Sing-Box Settings
if has_singbox then
	s = m:section(NamedSection, "@global_singbox[0]", "global_singbox", "Sing-Box " .. translate("Settings"),
		api.get_singbox_version_alert_html() or "")

	o = s:option(ListValue, "_tls_fragment_mode", translate("Anti-SNI Fragment Mode"),
		translate("Split TLS ClientHello handshake data to bypass SNI inspection. Record Fragment adds almost zero latency; TCP Segment is stronger but adds handshake latency. Automatically skipped on REALITY and QUIC (Hysteria2/TUIC) nodes."))
	o:value("off", translate("Standard (Off)"))
	o:value("record", translate("TLS Record Fragment (Recommended · Low Overhead)"))
	o:value("tcp", translate("TLS TCP Segment (Strong · Auto-Fallback)"))
	o.default = "off"
	o.rmempty = false
	o.cfgvalue = function(self, section)
		local tf = m:get(section, "fragment")
		local rf = m:get(section, "record_fragment")
		if tf == "1" then
			return "tcp"
		elseif rf == "1" then
			return "record"
		end
		return "off"
	end
	o.write = function(self, section, value)
		if value ~= self:cfgvalue(section) then
			self.map.changed = true
		end
		if value == "tcp" then
			m:set(section, "fragment", "1")
			m:set(section, "record_fragment", "0")
		elseif value == "record" then
			m:set(section, "record_fragment", "1")
			m:set(section, "fragment", "0")
		else
			m:set(section, "record_fragment", "0")
			m:set(section, "fragment", "0")
		end
	end
	o.remove = function(self, section)
		m:set(section, "record_fragment", "0")
		m:set(section, "fragment", "0")
	end

	o = s:option(Value, "fragment_fallback_delay", translate("TLS Fragment Fallback Delay"),
		translate("Maximum wait before falling back when intermediate routers cannot acknowledge split TCP segments (50ms–5000ms, e.g. 500ms). Prevents TLS handshake stalls."))
	o:depends("_tls_fragment_mode", "tcp")
	o.default = "500ms"
	o.placeholder = "500ms"
	o:value("", translate("Core Default"))
	o:value("300ms", "300ms (" .. translate("Low Latency") .. ")")
	o:value("500ms", "500ms (" .. translate("Recommended") .. ")")
	o:value("800ms", "800ms (" .. translate("Lossy Link") .. ")")
	o.validate = function(self, value)
		local norm = api.normalize_fragment_fallback_delay(value)
		if norm == nil then
			return nil, translate("Enter a valid fallback delay between 50ms and 5000ms (e.g. 500ms).")
		end
		return norm
	end

	local is_sb_ext = api.is_singbox_extended()
	o = s:option(Value, "tls_spoof", translate("TLS SNI Spoof"),
		is_sb_ext and translate("Inject a forged ClientHello carrying a whitelisted SNI domain before the real TLS handshake. Supports domain or domain#method (wrong-sequence, wrong-checksum, wrong-ack, wrong-md5, wrong-timestamp). Automatically skips REALITY, QUIC, IP-only, or chained proxy nodes. Leave empty to disable.")
		or translate("Inject a forged ClientHello carrying a whitelisted SNI domain before the real TLS handshake (e.g. www.bing.com). Automatically uses the optimal wrong-sequence method and skips REALITY, QUIC, IP-only, or chained proxy nodes. Leave empty to disable."))
	o.placeholder = is_sb_ext and "www.bing.com or www.bing.com#wrong-checksum" or "www.bing.com"
	if is_sb_ext then
		o:value("", translate("Disable"))
		o:value("www.bing.com", "www.bing.com (wrong-sequence)")
		o:value("www.bing.com#wrong-checksum", "www.bing.com#wrong-checksum")
		o:value("www.bing.com#wrong-timestamp", "www.bing.com#wrong-timestamp")
	end
	o.validate = function(self, value)
		value = api.trim(value or "")
		if value == "" then return "" end
		local util_sb = require "luci.kwall.util_sing-box"
		local dom, method = util_sb.parse_tls_spoof_spec(value)
		if not dom then
			return nil, translate("Format: domain or domain#method (wrong-sequence / wrong-checksum / wrong-ack / wrong-md5 / wrong-timestamp)")
		end
		if method and is_sb_ext then
			return dom .. "#" .. method
		end
		return dom
	end

	if is_sb_ext and (api.get_singbox_tags() or ""):find("with_wireguard", 1, true) then
		o = s:option(Flag, "_warp_clean_exit", translate("WARP Clean Exit"),
			translate("Wrap outbound proxy traffic with a zero-config Cloudflare WARP clean exit to cure Google region redirects & IP captchas"))
		o.default = "0"
		o.rmempty = false
		o.cfgvalue = function()
			return (m:get("@global[0]", "warp_clean_exit") == "1") and "1" or "0"
		end
		o.write = function(self, section, value)
			local on = (tostring(value or "0") == "1")
			local prev = (m:get("@global[0]", "warp_clean_exit") == "1")
			if on == prev then return end
			self.map.changed = true
			if on then
				m:set("@global[0]", "warp_clean_exit", "1")
			else
				m:del("@global[0]", "warp_clean_exit")
			end
		end
		o.remove = function(self)
			if m:get("@global[0]", "warp_clean_exit") == "1" then
				self.map.changed = true
			end
			m:del("@global[0]", "warp_clean_exit")
		end
	end

	o = s:option(Flag, "custom_override_enable", translate("Sing-Box Advanced JSON Merge-Patch Override"),
		translate("Apply an RFC 7396 JSON Merge-Patch onto the generated Sing-Box config while automatically protecting TPROXY/TUN inbounds, direct/block routing marks, and Clash API bindings. Automatically bypassed if sing-box check fails."))
	o.default = "0"
	o.rmempty = false

	o = s:option(ListValue, "custom_override_mode", translate("JSON Merge Priority Mode"),
		translate("Choose 'Mixin Wins' to override GUI-generated fields, or 'GUI Wins (Default-Fill)' to only supply fallback defaults for fields not set by KWall UI switches."))
	o.default = "override"
	o:value("override", translate("Mixin Wins (Override GUI Fields - Default)"))
	o:value("defaults", translate("GUI Wins (Fill Missing Defaults Only)"))
	o:depends("custom_override_enable", "1")
	api.preserve_when_hidden(o, "custom_override_enable", "1")

	local o_steps = s:option(Value, "custom_override_steps", translate("Modular Override Snippets"),
		translate("Toggleable named JSON Merge-Patch steps folded in top-to-bottom order. Unchecking a snippet keeps it saved without applying it."))
	o_steps:depends("custom_override_enable", "1")
	o_steps.rmempty = true
	api.preserve_when_hidden(o_steps, "custom_override_enable", "1")
	o_steps.validate = function(self, value)
		local v = api.trim(tostring(value or ""))
		if v == "" or v == "[]" then return "" end
		local jsonc = require "luci.jsonc"
		local arr = jsonc.parse(v)
		if type(arr) ~= "table" or v:sub(1, 1) ~= "[" then
			return nil, translate("Modular Override Snippets must serialize as a valid JSON array.")
		end
		for idx, st in ipairs(arr) do
			if type(st) == "table" and st.enabled ~= false and st.enabled ~= 0 and st.enabled ~= "0" then
				local jr = api.trim(tostring(st.json or ""))
				local jp = (jr ~= "" and jr:sub(1, 1) == "{") and jsonc.parse(jr) or nil
				if type(jp) ~= "table" or (#jp > 0) then
					return nil, string.format(translate("Snippet '%s' must be a valid JSON object ({ ... })."), tostring(st.name or idx))
				end
			end
		end
		return v
	end

	o = s:option(TextValue, "custom_override_json", translate("Base JSON Merge-Patch Object"),
		translate('Optional base JSON object applied after modular snippets (e.g. {"ntp":{"enabled":true,"server":"ntp.aliyun.com"}}). Outbounds/endpoints/rule_sets arrays merge cleanly by tag.'))
	o:depends("custom_override_enable", "1")
	o.rows = 7
	o.wrap = "off"
	api.preserve_when_hidden(o, "custom_override_enable", "1")
	o.validate = function(self, value)
		local v = api.trim(tostring(value or ""))
		if v == "" then return "" end
		local jsonc = require "luci.jsonc"
		local parsed = jsonc.parse(v)
		if type(parsed) ~= "table" or (#parsed > 0) or v:sub(1, 1) ~= "{" then
			return nil, translate("Custom Override JSON must be a valid JSON object ({ ... }).")
		end
		return v
	end

	local o_ov_chk = s:option(DummyValue, "_custom_override_validate_btn", " ")
	o_ov_chk:depends("custom_override_enable", "1")
	o_ov_chk.rawhtml = true
	o_ov_chk.cfgvalue = function()
		local _kj = require("luci.jsonc").stringify
		local i18n_json = _kj({
			validate_btn = translate("Validate with Sing-Box Core"),
			preview_btn = translate("Preview Merged Diff"),
			empty_warn = translate("Enable at least one override snippet or enter a JSON object to preview."),
			checking = translate("Checking with Sing-Box core..."),
			net_err = translate("Network Error"),
			add_step = translate("New Snippet"),
			tpl_ntp = translate("+ Domestic NTP Sync"),
			tpl_dns = translate("+ Strict DoH DNS Rule"),
			tpl_route = translate("+ Prepend Custom Route"),
			tpl_socks = translate("+ Extra SOCKS5 Outbound"),
			step_name_ph = translate("Snippet name"),
			enabled_lbl = translate("Active"),
			draft_lbl = translate("Paused (Saved)"),
			del_lbl = translate("Remove"),
			up_lbl = translate("Move Up"),
			dn_lbl = translate("Move Down"),
			modal_title = translate("Merged Sing-Box Config Diff Preview (/tmp Dry-Run · Secrets Redacted)"),
			no_diff = translate("Merged output is identical to GUI-generated config (0 effective line changes)."),
			changed_keys = translate("Modified Sections"),
			close_lbl = translate("Close"),
			truncated_note = translate("Showing first 240 context diff lines"),
		}) or "{}"
		return string.format([=[
			<style>
				#cbi-kwall-global_singbox-custom_override_steps .cbi-value-field > input.cbi-input-text { display: none !important; }
				.pw-ovs-workbench { display:flex;flex-direction:column;gap:8px;width:100%%;max-width:780px; }
				.pw-ovs-tpl-bar { display:flex;flex-wrap:wrap;align-items:center;gap:6px; }
				.pw-ovs-card { padding:9px 11px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.24));background:var(--pw-sub-surface,rgba(127,127,127,0.05));transition:opacity 0.15s; }
				.pw-ovs-card.is-off { opacity:0.68; }
				.pw-ovs-card-hd { display:flex;flex-wrap:wrap;align-items:center;gap:7px;margin-bottom:7px; }
				.pw-ovs-name { flex:1 1 160px;min-width:130px;font-size:12.5px !important;padding:3px 8px !important;height:28px !important; }
				.pw-ovs-ta { width:100%% !important;font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace !important;font-size:12px !important;line-height:1.45 !important;padding:6px 8px !important; }
				.pw-ovdiff-mask { position:fixed;inset:0;z-index:10050;background:rgba(15,23,42,0.52);display:none;align-items:center;justify-content:center;padding:16px; }
				.pw-ovdiff-box { width:min(880px,96vw);max-height:86vh;display:flex;flex-direction:column;border-radius:10px;border:1px solid rgba(127,127,127,0.3);background:var(--pw-modal-bg,#ffffff);color:inherit;box-shadow:0 18px 42px rgba(0,0,0,0.28);padding:14px 16px; }
				html[data-darkmode="true"] .pw-ovdiff-box, [data-cw-dark="1"] .pw-ovdiff-box { background:#181d26;color:#e2e8f0; }
				.pw-ovdiff-pre { margin:8px 0 0;padding:10px 12px;border-radius:7px;border:1px solid rgba(127,127,127,0.24);background:rgba(127,127,127,0.06);overflow:auto;max-height:58vh;font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;font-size:12px;line-height:1.5;white-space:pre; }
				.pw-df-add { color:#15803d;background:rgba(22,163,74,0.11);display:block;padding:0 4px; }
				.pw-df-del { color:#b91c1c;background:rgba(220,38,38,0.11);display:block;padding:0 4px; }
				.pw-df-hunk { color:#0284c7;font-weight:600;display:block;padding:2px 4px;opacity:0.88; }
				html[data-darkmode="true"] .pw-df-add, [data-cw-dark="1"] .pw-df-add { color:#4ade80;background:rgba(34,197,94,0.15); }
				html[data-darkmode="true"] .pw-df-del, [data-cw-dark="1"] .pw-df-del { color:#f87171;background:rgba(239,68,68,0.16); }
				html[data-darkmode="true"] .pw-df-hunk, [data-cw-dark="1"] .pw-df-hunk { color:#38bdf8; }
			</style>
			<div style="display:flex;flex-wrap:wrap;align-items:center;gap:8px;">
				<button type="button" class="btn cbi-button cbi-button-action" style="margin:0 !important;" onclick="pwValidateSingboxOverrideJson(this)">✓ <span id="pw_ovs_lbl_val"></span></button>
				<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;" onclick="pwPreviewSingboxOverrideDiff(this)">🔍 <span id="pw_ovs_lbl_prev"></span></button>
				<span id="pw_sb_ov_chk_res" style="font-size:12px;"></span>
			</div>
			<div id="pw_ovdiff_modal" class="pw-ovdiff-mask" onclick="if(event.target===this)this.style.display='none'">
				<div class="pw-ovdiff-box" role="dialog" aria-modal="true">
					<div style="display:flex;align-items:center;justify-content:space-between;gap:10px;">
						<b id="pw_ovdiff_title" style="font-size:14px;"></b>
						<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:2px 10px;font-size:12px;" onclick="document.getElementById('pw_ovdiff_modal').style.display='none'" id="pw_ovdiff_close_btn"></button>
					</div>
					<div id="pw_ovdiff_meta" style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;margin-top:8px;font-size:12px;"></div>
					<div id="pw_ovdiff_pre" class="pw-ovdiff-pre"></div>
				</div>
			</div>
			<script type="text/javascript">//<![CDATA[
			(function() {
				var T = %s;
				var VAL_URL = %q;
				var PREV_URL = %q;
				var TEMPLATES = {
					ntp: { name: "Domestic NTP Time Sync", json: '{
  "ntp": {
    "enabled": true,
    "server": "ntp.aliyun.com",
    "server_port": 123,
    "interval": "30m"
  }
}' },
					dns: { name: "Prepend Custom DNS Rule", json: '{
  "dns": {
    "prepend_rules": [
      {
        "domain_suffix": [ "corp.internal" ],
        "server": "direct"
      }
    ]
  }
}' },
					route: { name: "Prepend Priority Route Rule", json: '{
  "route": {
    "prepend_rules": [
      {
        "domain_suffix": [ "scholar.google.com" ],
        "action": "route",
        "outbound": "direct"
      }
    ]
  }
}' },
					socks: { name: "Extra Downstream SOCKS5 Outbound", json: '{
  "outbounds": [
    {
      "type": "socks",
      "tag": "lan-gateway-socks",
      "server": "192.168.1.2",
      "server_port": 1080
    }
  ]
}' }
				};
				var stepsState = [];
				function esc(s) { return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) { return ({ "&":"&amp;", "<":"&lt;", ">":"&gt;", '"':"&quot;", "'":"&#39;" })[c]; }); }
				function getStepsInp() { return document.querySelector('input[name$=".custom_override_steps"]'); }
				function getBaseTa() { return document.querySelector('textarea[name$=".custom_override_json"]'); }
				function getModeSel() { return document.querySelector('select[name$=".custom_override_mode"]'); }
				function syncToHidden() {
					var inp = getStepsInp();
					if (!inp) return;
					inp.value = stepsState.length ? JSON.stringify(stepsState) : "";
				}
				function renderStepsWorkbench() {
					var box = document.getElementById("pw_ovs_list_mount");
					if (!box) return;
					if (!stepsState.length) {
						box.innerHTML = "";
						return;
					}
					var html = "";
					stepsState.forEach(function(st, idx) {
						var isOn = st.enabled !== false;
						var badgeCls = isOn ? "pw-pill-green" : "pw-pill-slate";
						var badgeTxt = isOn ? T.enabled_lbl : T.draft_lbl;
						html += '<div class="pw-ovs-card' + (isOn ? '' : ' is-off') + '" data-idx="' + idx + '">'
							+ '<div class="pw-ovs-card-hd">'
							+ '<span class="cbi-checkbox"><input type="checkbox" class="cbi-input-checkbox" id="pw_ovs_chk_' + idx + '"' + (isOn ? ' checked="checked"' : '') + ' onchange="pwOvsToggle(' + idx + ',this.checked)" /><label for="pw_ovs_chk_' + idx + '"></label></span>'
							+ '<span class="pw-pill ' + badgeCls + '" style="font-size:11px;">#' + (idx + 1) + ' · ' + esc(badgeTxt) + '</span>'
							+ '<input type="text" class="cbi-input-text pw-ovs-name" value="' + esc(st.name || "") + '" placeholder="' + esc(T.step_name_ph) + '" oninput="pwOvsRename(' + idx + ',this.value)" />'
							+ '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:1px 7px;font-size:11.5px;" title="' + esc(T.up_lbl) + '"' + (idx === 0 ? ' disabled="disabled"' : '') + ' onclick="pwOvsMove(' + idx + ',-1)">↑</button>'
							+ '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:1px 7px;font-size:11.5px;" title="' + esc(T.dn_lbl) + '"' + (idx === stepsState.length - 1 ? ' disabled="disabled"' : '') + ' onclick="pwOvsMove(' + idx + ',1)">↓</button>'
							+ '<button type="button" class="btn cbi-button cbi-button-remove" style="margin:0 !important;padding:1px 8px;font-size:11.5px;" onclick="pwOvsDelete(' + idx + ')">' + esc(T.del_lbl) + '</button>'
							+ '</div>'
							+ '<textarea class="cbi-input-textarea pw-ovs-ta" rows="4" wrap="off" oninput="pwOvsEditJson(' + idx + ',this.value)">' + esc(st.json || "{}") + '</textarea>'
							+ '</div>';
					});
					box.innerHTML = html;
				}
				window.pwOvsAddTemplate = function(key) {
					var tpl = TEMPLATES[key] || { name: T.add_step + " #" + (stepsState.length + 1), json: "{
  
}" };
					stepsState.push({ id: "s" + Date.now() + "_" + stepsState.length, name: tpl.name, enabled: true, json: tpl.json });
					syncToHidden();
					renderStepsWorkbench();
				};
				window.pwOvsToggle = function(idx, on) {
					if (!stepsState[idx]) return;
					stepsState[idx].enabled = !!on;
					syncToHidden();
					renderStepsWorkbench();
				};
				window.pwOvsRename = function(idx, val) {
					if (!stepsState[idx]) return;
					stepsState[idx].name = val;
					syncToHidden();
				};
				window.pwOvsEditJson = function(idx, val) {
					if (!stepsState[idx]) return;
					stepsState[idx].json = val;
					syncToHidden();
				};
				window.pwOvsMove = function(idx, dir) {
					var nxt = idx + dir;
					if (nxt < 0 || nxt >= stepsState.length) return;
					var tmp = stepsState[idx];
					stepsState[idx] = stepsState[nxt];
					stepsState[nxt] = tmp;
					syncToHidden();
					renderStepsWorkbench();
				};
				window.pwOvsDelete = function(idx) {
					stepsState.splice(idx, 1);
					syncToHidden();
					renderStepsWorkbench();
				};
				function mountWorkbenchIfNeeded() {
					var vLbl = document.getElementById("pw_ovs_lbl_val");
					var pLbl = document.getElementById("pw_ovs_lbl_prev");
					var mTtl = document.getElementById("pw_ovdiff_title");
					var mCls = document.getElementById("pw_ovdiff_close_btn");
					if (vLbl) vLbl.textContent = T.validate_btn;
					if (pLbl) pLbl.textContent = T.preview_btn;
					if (mTtl) mTtl.textContent = "🔍 " + T.modal_title;
					if (mCls) mCls.textContent = T.close_lbl;
					var inp = getStepsInp();
					if (!inp || inp.dataset.ovsMounted === "1") return;
					inp.dataset.ovsMounted = "1";
					try {
						var parsed = inp.value ? JSON.parse(inp.value) : [];
						if (Array.isArray(parsed)) stepsState = parsed;
					} catch (e) { stepsState = []; }
					var wb = document.createElement("div");
					wb.className = "pw-ovs-workbench";
					wb.innerHTML = '<div class="pw-ovs-tpl-bar">'
						+ '<button type="button" class="btn cbi-button cbi-button-add" style="margin:0 !important;padding:2px 9px;font-size:12px;" onclick="pwOvsAddTemplate('blank')">+ ' + esc(T.add_step) + '</button>'
						+ '<button type="button" class="pw-bare-btn pw-pill pw-pill-slate" style="cursor:pointer;font-size:11.5px;" onclick="pwOvsAddTemplate('ntp')">' + esc(T.tpl_ntp) + '</button>'
						+ '<button type="button" class="pw-bare-btn pw-pill pw-pill-slate" style="cursor:pointer;font-size:11.5px;" onclick="pwOvsAddTemplate('dns')">' + esc(T.tpl_dns) + '</button>'
						+ '<button type="button" class="pw-bare-btn pw-pill pw-pill-slate" style="cursor:pointer;font-size:11.5px;" onclick="pwOvsAddTemplate('route')">' + esc(T.tpl_route) + '</button>'
						+ '<button type="button" class="pw-bare-btn pw-pill pw-pill-slate" style="cursor:pointer;font-size:11.5px;" onclick="pwOvsAddTemplate('socks')">' + esc(T.tpl_socks) + '</button>'
						+ '</div><div id="pw_ovs_list_mount" style="display:flex;flex-direction:column;gap:8px;"></div>';
					inp.parentNode.insertBefore(wb, inp);
					renderStepsWorkbench();
				}
				if (document.readyState === "loading") {
					document.addEventListener("DOMContentLoaded", mountWorkbenchIfNeeded);
				} else {
					mountWorkbenchIfNeeded();
				}
				document.addEventListener("luci-loaded", mountWorkbenchIfNeeded);

				window.pwValidateSingboxOverrideJson = function(btn) {
					mountWorkbenchIfNeeded();
					var ta = getBaseTa();
					var inp = getStepsInp();
					var resEl = document.getElementById("pw_sb_ov_chk_res");
					if (!resEl) return;
					var raw = ta ? ta.value.trim() : "";
					var rawSteps = inp ? inp.value.trim() : "";
					var anyStepOn = stepsState.some(function(s) { return s && s.enabled !== false && String(s.json || "").trim() !== ""; });
					if (!raw && !anyStepOn) {
						resEl.innerHTML = '<span class="pw-pill pw-pill-amber">⚠ ' + esc(T.empty_warn) + '</span>';
						return;
					}
					if (btn) btn.disabled = true;
					resEl.innerHTML = '<span style="opacity:0.75;">⏳ ' + esc(T.checking) + '</span>';
					var modeSel = getModeSel();
					var fd = new FormData();
					fd.append("kind", "override");
					fd.append("override_mode", (modeSel && modeSel.value) ? modeSel.value : "override");
					fd.append("content", raw);
					fd.append("steps", rawSteps);
					fetch(VAL_URL, { method: "POST", body: fd })
						.then(function(r) { return r.json(); })
						.then(function(d) {
							if (d && d.ok) {
								resEl.innerHTML = '<span class="pw-pill pw-pill-green">✓ ' + esc(d.message || "OK") + '</span>';
							} else {
								resEl.innerHTML = '<span class="pw-pill pw-pill-red">✕ ' + esc((d && d.message) || "Error") + '</span>';
							}
						})
						.catch(function() {
							resEl.innerHTML = '<span class="pw-pill pw-pill-red">✕ ' + esc(T.net_err) + '</span>';
						})
						.finally(function() { if (btn) btn.disabled = false; });
				};

				window.pwPreviewSingboxOverrideDiff = function(btn) {
					mountWorkbenchIfNeeded();
					var ta = getBaseTa();
					var inp = getStepsInp();
					var resEl = document.getElementById("pw_sb_ov_chk_res");
					var raw = ta ? ta.value.trim() : "";
					var rawSteps = inp ? inp.value.trim() : "";
					var anyStepOn = stepsState.some(function(s) { return s && s.enabled !== false && String(s.json || "").trim() !== ""; });
					if (!raw && !anyStepOn) {
						if (resEl) resEl.innerHTML = '<span class="pw-pill pw-pill-amber">⚠ ' + esc(T.empty_warn) + '</span>';
						return;
					}
					if (btn) btn.disabled = true;
					if (resEl) resEl.innerHTML = '<span style="opacity:0.75;">⏳ ' + esc(T.checking) + '</span>';
					var modeSel = getModeSel();
					var fd = new FormData();
					fd.append("override_mode", (modeSel && modeSel.value) ? modeSel.value : "override");
					fd.append("content", raw);
					fd.append("steps", rawSteps);
					fetch(PREV_URL, { method: "POST", body: fd })
						.then(function(r) { return r.json(); })
						.then(function(d) {
							if (!d) return;
							var modal = document.getElementById("pw_ovdiff_modal");
							var meta = document.getElementById("pw_ovdiff_meta");
							var pre = document.getElementById("pw_ovdiff_pre");
							if (resEl) {
								resEl.innerHTML = d.ok
									? '<span class="pw-pill pw-pill-green">✓ ' + esc(d.message || "OK") + '</span>'
									: '<span class="pw-pill pw-pill-red">✕ ' + esc(d.message || "Error") + '</span>';
							}
							if (!modal || !meta || !pre) return;
							if (!d.diff_text && !d.ok) return;
							var pills = [];
							pills.push('<span class="pw-pill ' + (d.ok ? 'pw-pill-green' : 'pw-pill-red') + '">' + (d.ok ? '✓ ' : '✕ ') + esc(d.message || "") + '</span>');
							pills.push('<span class="pw-pill pw-pill-green">+' + (Number(d.added_lines) || 0) + '</span>');
							pills.push('<span class="pw-pill pw-pill-red">-' + (Number(d.removed_lines) || 0) + '</span>');
							if (Array.isArray(d.changed_sections) && d.changed_sections.length) {
								pills.push('<span class="pw-pill pw-pill-blue">' + esc(T.changed_keys) + ': ' + esc(d.changed_sections.join(", ")) + '</span>');
							}
							if (d.truncated) {
								pills.push('<span class="pw-pill pw-pill-amber">' + esc(T.truncated_note) + '</span>');
							}
							meta.innerHTML = pills.join(" ");
							if (!d.diff_text) {
								pre.textContent = T.no_diff;
							} else {
								var lines = String(d.diff_text).split("
");
								pre.innerHTML = lines.map(function(ln) {
									if (ln.indexOf("@@ ") === 0) return '<span class="pw-df-hunk">' + esc(ln) + '</span>';
									if (ln.indexOf("+ ") === 0) return '<span class="pw-df-add">' + esc(ln) + '</span>';
									if (ln.indexOf("- ") === 0) return '<span class="pw-df-del">' + esc(ln) + '</span>';
									return esc(ln);
								}).join("
");
							}
							modal.style.display = "flex";
						})
						.catch(function() {
							if (resEl) resEl.innerHTML = '<span class="pw-pill pw-pill-red">✕ ' + esc(T.net_err) + '</span>';
						})
						.finally(function() { if (btn) btn.disabled = false; });
				};
			})();
			//]]></script>
		]=],
		i18n_json,
		api.url("validate_singbox_json"),
		api.url("preview_singbox_override"))
	end
end


-- C. Mounted into Top of `maintain` Tab: Server-Side Entry
s_srv = m:section(NamedSection, "@global_other[0]", "global_other", translate("Server-Side"))

o = s_srv:option(DummyValue, "_server_panel_entry", translate("Servers Manager"))
o.rawhtml = true
o.cfgvalue = function()
	local srv_on = (api.uci_get_s("global", "enable") == "1")
	local srv_cnt = 0
	api.uci_foreach_s("server", function(sv)
		if sv.enable == "1" then srv_cnt = srv_cnt + 1 end
	end)
	local badge_cls = srv_on and "pw-pill pw-pill-green" or "pw-pill pw-pill-slate"
	local badge_txt = srv_on and (translate("Enabled") .. string.format(" (%d)", srv_cnt)) or translate("Disabled")
	return string.format([[
		<div style="display:flex;flex-wrap:wrap;align-items:center;gap:10px;">
			<span class="%s" style="display:inline-flex;align-items:center;gap:5px;padding:2px 10px;">
				<span style="width:6px;height:6px;border-radius:50%%;background:currentColor;"></span>%s
			</span>
			<input type="button" class="btn cbi-button cbi-button-apply" onclick="location.href='%s'" value="%s →" />
		</div>
	]], badge_cls, badge_txt, api.url("server"), translate("Open Server-Side Panel"))
end

local orig_show_srv_menu = m:get("@global_other[0]", "show_server_menu") or "0"
o = s_srv:option(Flag, "show_server_menu", translate("Pin Server-Side to Top Menu"),
	translate("Server-Side appears in the top bar automatically while enabled; check this to keep it pinned even when disabled."))
o.default = "0"
o.rmempty = false
o.write = function(self, section, value)
	local nv = (tostring(value or "0") == "1") and "1" or "0"
	Flag.write(self, section, nv)
	if nv ~= orig_show_srv_menu then
		self.map.pw_menu_changed = true
	end
end

-- E. Mounted into `Socks` Tab: Socks Server Table
s2 = m:section(TypedSection, "socks", translate("Local Socks Instances"))
s2.description = translate("Each instance listens on its own local port (Mixed SOCKS5 + HTTP by default) and can bind to any proxy node, URLTest group, or Follow Current Main Node.")
s2.template = "cbi/tblsection"
s2.sortable = true
s2.anonymous = true
s2.addremove = true
s2.extedit = api.url("socks_config", "%s")
function s2.create(e, t)
	local uid = "socks_new_" .. api.gen_random_char(5)
	luci.http.redirect(e.extedit:format(uid))
end
function s2.remove(e, t)
	local map = e.map
	local function set_or_del_list(sec_name, opt, list)
		if list and #list > 0 then
			map:set(sec_name, opt, list)
		else
			map:del(sec_name, opt)
		end
	end

	local function filter_list(nodes)
		if not nodes then return nil, false end
		if type(nodes) ~= "table" then nodes = { nodes } end
		local remaining = {}
		for _, node in ipairs(nodes) do
			if node ~= t then
				remaining[#remaining + 1] = node
			end
		end
		return remaining, (#remaining < #nodes)
	end

	local function remove_from_list(s, option)
		local remaining, changed = filter_list(s[option])
		if changed then
			set_or_del_list(s[".name"], option, remaining)
		end
	end

	local fo_baks, fo_changed = filter_list(map:get("@global[0]", "failover_backup_nodes"))
	if fo_changed then
		set_or_del_list("@global[0]", "failover_backup_nodes", fo_baks)
	end
	if map:get("@global[0]", "node") == t then
		local first_norm = api.get_first_normal_node()
		local first_node = first_norm or map:get("@nodes[0]")
		if first_node and first_node[".name"] then
			map:set("@global[0]", "node", first_node[".name"])
		else
			map:del("@global[0]", "node")
		end
	end
	if map:get("@global[0]", "udp_node") == t then
		map:del("@global[0]", "udp_node")
	end
	map:foreach("lan_acl", function(la)
		if la.node == t then map:del(la[".name"], "node") end
	end)
	map:foreach("subscribe_list", function(sb)
		local sbid = sb[".name"]
		if sb.preproxy_node == t then
			map:del(sbid, "preproxy_node")
			map:del(sbid, "chain_proxy")
		end
		if sb.to_node == t then
			map:del(sbid, "to_node")
			map:del(sbid, "chain_proxy")
		end
	end)
	map:foreach("nodes", function(s)
		local sname = s[".name"]
		remove_from_list(s, "urltest_node")
		if s.ruleset_download_detour == t then
			map:del(sname, "ruleset_download_detour")
		end
		if s.default_proxy_tag == t then
			map:del(sname, "default_proxy_tag")
		end
		if s.preproxy_node == t then
			map:del(sname, "preproxy_node")
			map:del(sname, "chain_proxy")
		end
		if s.to_node == t then
			map:del(sname, "to_node")
			map:del(sname, "chain_proxy")
		end
		local new_dfbs, dfb_changed = filter_list(s.default_fallback_nodes)
		new_dfbs = new_dfbs or {}
		if s.default_node == t then
			if #new_dfbs > 0 then
				local promoted = table.remove(new_dfbs, 1)
				map:set(sname, "default_node", promoted)
				dfb_changed = true
			else
				map:del(sname, "default_node")
			end
		end
		if dfb_changed then
			set_or_del_list(sname, "default_fallback_nodes", new_dfbs)
		end
	end)
	map:foreach("simple_shunt_rule", function(r)
		local rname = r[".name"]
		if r.proxy_tag == t then
			map:del(rname, "proxy_tag")
		end
		local new_fbs, fb_changed = filter_list(r.fallback_nodes)
		new_fbs = new_fbs or {}
		if r.node == t then
			if #new_fbs > 0 then
				local promoted = table.remove(new_fbs, 1)
				map:set(rname, "node", promoted)
				fb_changed = true
			else
				map:set(rname, "node", "_default")
			end
		end
		if fb_changed then
			set_or_del_list(rname, "fallback_nodes", new_fbs)
		end
	end)
	TypedSection.remove(e, t)
end

o = s2:option(Flag, "enabled", translate("Enable"))
o.default = "1"
o.rmempty = false

local o_socks = s2:option(ListValue, "node", translate("Socks Node"))
o_socks.template = m:template_path("/cbi/nodes_listvalue")
o_socks.group = { "" }
o_socks:value("default", translate("Follow Current Main Node"))
o_socks.default = "default"
o_socks.validate = function(self, value, section)
	if value == "default" and m:get("@global[0]", "node") == section then
		return nil, translate("This Socks instance is currently selected as the global outbound node and cannot be set to Follow Current Main Node.")
	end
	return value
end


o = s2:option(Value, "port", translate("Listen Port"))
o.datatype = "range(1,65535)"
o.width = "7.5em"
o.rmempty = false

o = s2:option(DummyValue, "port_status", translate("Port Status"))
o.rawhtml = true
o.cfgvalue = function(t, n)
	local socks_port = m:get(n, "port") or "0"
	local http_port = tonumber(m:get(n, "http_port") or 0) or 0
	local bind_addr = (m:get(n, "bind_local") == "1") and "127.0.0.1" or "0.0.0.0"
	local is_active = (m:get("@global[0]", "socks_enabled") == "1" and m:get(n, "enabled") == "1") and "1" or "0"
	local has_log = (m:get(n, "log") == "1") and "1" or "0"
	local cfg_nid = m:get(n, "node") or ""
	local cfg_nsec = (cfg_nid ~= "") and m:get(cfg_nid) or nil
	local ntype = cfg_nsec and tostring(cfg_nsec.type or ""):lower() or ""
	local core_supports_mixed = (ntype == "sing-box" or ((ntype == "socks" or ntype == "") and has_singbox))
	local is_mixed = core_supports_mixed and ((m:get(n, "mixed") or "1") ~= "0")
	local proto_lbl = is_mixed and "Mixed (SOCKS5+HTTP)" or "SOCKS5"
	local auth_user = api.trim(tostring(m:get(n, "username") or ""))
	local auth_pass = tostring(m:get(n, "password") or "")
	local has_auth = (m:get(n, "enable_auth") == "1" and auth_user ~= "" and auth_pass ~= "")
	local auth_attr = has_auth and api.pcdata(api.UrlEncode(auth_user) .. ":" .. api.UrlEncode(auth_pass)) or ""
	local is_local_only = (bind_addr == "127.0.0.1") and "1" or "0"
	local copy_tip = api.pcdata(translate("Click to copy proxy URL"))
	local lines = {
		string.format('<span class="_socks"></span> %s: <code class="pw-copy-proxy" data-scheme="socks5" data-port="%s" data-local="%s" data-auth="%s" title="%s" onclick="window.pwCopyProxyAddr && window.pwCopyProxyAddr(this)">%s:%s</code>',
			proto_lbl, api.pcdata(socks_port), is_local_only, auth_attr, copy_tip, api.pcdata(bind_addr), api.pcdata(socks_port))
	}
	if http_port > 0 then
		lines[#lines + 1] = string.format('<span class="_http"></span> HTTP: <code class="pw-copy-proxy" data-scheme="http" data-port="%d" data-local="%s" data-auth="%s" title="%s" onclick="window.pwCopyProxyAddr && window.pwCopyProxyAddr(this)">%s:%d</code>',
			http_port, is_local_only, auth_attr, copy_tip, api.pcdata(bind_addr), http_port)
	end
	if has_auth then
		lines[#lines + 1] = string.format(
			'<span class="pw-pill pw-pill-green" style="margin-top:2px;">%s: %s</span>',
			api.pcdata(translate("Auth")), api.pcdata(auth_user))
	end
	local cfg_node = m:get(n, "node") or ""
	local run_node = api.get_cache_var(n)
	if cfg_node == "default" then
		local eff_lbl = ""
		if api.get_cache_var("ENABLED_DEFAULT_ACL") == "1" then
			local g_run = api.get_cache_var("ACL_GLOBAL_node") or m:get("@global[0]", "node") or ""
			if g_run == "socks_failover" or (api.get_cache_var("FAILOVER_ACTIVE") == "1" and api.get_cache_var("FAILOVER_TARGET") == "global") then
				local fo_act = api.get_cache_var("socks_failover") or api.get_cache_var("FAILOVER_MAIN_NODE") or ""
				local fo_sec = (fo_act ~= "") and m:get(fo_act) or nil
				local fo_rmk = (fo_sec and (fo_sec.remarks or api.get_node_remarks(fo_sec))) or fo_act
				eff_lbl = translate("Smart Optimal") .. (fo_rmk ~= "" and (" → " .. fo_rmk) or "")
			elseif g_run ~= "" then
				local g_sec = m:get(g_run)
				if g_sec and g_sec.protocol == "_shunt" then
					local eff_def = g_sec.default_node or ""
					if api.get_cache_var("FAILOVER_ACTIVE") == "1" and api.get_cache_var("FAILOVER_SHUNT_NODE") == g_run then
						eff_def = api.get_cache_var("socks_failover") or eff_def
					end
					if eff_def == "" then
						eff_def = require("luci.kwall.util_simple_shunt").get_effective_default_node(g_sec) or ""
					end
					local sub_lbl = ""
					if eff_def == "_direct" then
						sub_lbl = translate("Direct Connection")
					elseif eff_def == "_blackhole" then
						sub_lbl = translate("Blackhole (Block)")
					elseif eff_def ~= "" then
						local d_sec = m:get(eff_def)
						sub_lbl = (d_sec and (d_sec.remarks or api.get_node_remarks(d_sec))) or eff_def
					end
					eff_lbl = translate("Simple Shunt") .. (sub_lbl ~= "" and (" → " .. sub_lbl) or "")
				elseif g_sec then
					eff_lbl = g_sec.remarks or api.get_node_remarks(g_sec) or g_run
				end
			end
		else
			local fb_id = (run_node and run_node ~= "" and run_node ~= "default") and run_node or (m:get("@global[0]", "node") or "")
			local fb_sec = (fb_id ~= "" and fb_id ~= "default") and m:get(fb_id) or nil
			if fb_sec then
				eff_lbl = (fb_sec.protocol == "_shunt") and translate("Simple Shunt") or (fb_sec.remarks or api.get_node_remarks(fb_sec) or fb_id)
			end
		end
		if eff_lbl ~= "" then
			lines[#lines + 1] = string.format(
				'<span class="pw-pill pw-pill-blue" style="margin-top:2px;">%s: %s</span>',
				api.pcdata(translate("Current Node")), api.pcdata(eff_lbl))
		end
	elseif is_active == "1" and run_node and run_node ~= "" and run_node ~= cfg_node then
		local rn_sec = m:get(run_node)
		if rn_sec then
			local rmk = rn_sec.remarks or api.get_node_remarks(rn_sec) or run_node
			lines[#lines + 1] = string.format(
				'<span class="pw-pill pw-pill-blue" style="margin-top:2px;">%s: %s</span>',
				api.pcdata(translate("Current Node")), api.pcdata(rmk))
		end
	end
	lines[#lines + 1] = string.format(
		'<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:4px 0 0 0 !important;padding:1px 8px;font-size:11.5px;" data-sid="%s" onclick="window.pwOpenLanSocksShare && window.pwOpenLanSocksShare(this.getAttribute(\'data-sid\'))">📡 %s</button>',
		api.pcdata(n), api.pcdata(translate("LAN Share")))
	return string.format('<div class="_socks_status" socks_id="%s" data-active="%s" data-has-log="%s">%s</div>',
		api.pcdata(n), is_active, has_log, table.concat(lines, "<br />"))
end

for _, v in pairs(nodes_table) do
	local allow_when_empty = (v.protocol == "_shunt")
	if #normal_list > 0 or #iface_list > 0 or allow_when_empty then
		if v.type == "Socks" then
			if has_singbox then
				o_socks:value(v.id, v["remark"])
				o_socks.group[#o_socks.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
			end
		else
			o_socks:value(v.id, v["remark"])
			o_socks.group[#o_socks.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
		end
	end
end

m:appendTemplate("/global/footer", {
	total_ram_mb = total_ram_mb,
	active_socks_count = active_socks_count,
})
m:appendTemplate("/cbi/sortable", {sectiontype = s2.sectiontype})

do
	local sh_dv = s_global:taboption("Socks", DummyValue, "_pw_lan_share_modal_host", "")
	sh_dv.template = m:template_path("/cbi/fullwidth_html")
	sh_dv.rawhtml = true
	sh_dv.cfgvalue = function()
		local sk_instances = {}
		m:foreach("socks", function(sk)
			local sid = sk[".name"]
			if sid and sid ~= "" then
				local hp = tonumber(sk.http_port or 0) or 0
				sk_instances[#sk_instances + 1] = {
					id = sid,
					enabled = (sk.enabled ~= "0") and "1" or "0",
					node = (sk.node and sk.node ~= "") and sk.node or "default",
					port = tonumber(sk.port) or 1081,
					mixed = (sk.mixed == "0") and "0" or "1",
					http_port = (hp > 0) and hp or 0,
					bind_local = (sk.bind_local == "1") and "1" or "0",
					enable_auth = (sk.enable_auth == "1") and "1" or "0",
					username = api.trim(tostring(sk.username or "")),
					password = tostring(sk.password or ""),
					log = (sk.log == "1") and "1" or "0",
					has_log_file = fs.access(api.TMP_PATH .. "/" .. sid .. ".log") and true or false,
				}
			end
		end)

		local drawer_nodes = {}
		for _, v in ipairs(nodes_table) do
			local allow_when_empty = (v.protocol == "_shunt")
			if #normal_list > 0 or #iface_list > 0 or allow_when_empty then
				if v.type ~= "Socks" or has_singbox then
					drawer_nodes[#drawer_nodes + 1] = {
						id = v.id,
						label = v["remark"] or v.id,
						group = (v.group and v.group ~= "") and v.group or translate("default"),
					}
				end
			end
		end

		local cfg_j = (api.jsonc.stringify({
			api_url = api.url("lan_socks_share_info"),
			qr_js = "/luci-static/resources/view/" .. api.appname .. "/qrcode.min.js",
			title = translate("LAN Proxy Sharing Hub"),
			local_warn = translate("This instance has 'Bind Local (127.0.0.1)' enabled — LAN devices cannot connect until you disable Bind Local in instance settings."),
			no_auth_tip = translate("Listening on 0.0.0.0 without password (safe on trusted home LAN; enable Authentication if ports are forwarded to WAN)."),
			auth_ok = translate("Password authentication enabled"),
			stopped_tip = translate("Instance is currently stopped; start Socks service for LAN devices to connect."),
			http_lbl = translate("HTTP / HTTPS Proxy"),
			socks_lbl = translate("SOCKS5 Proxy"),
			shell_lbl = translate("Terminal Environment (macOS / Linux)"),
			tg_lbl = translate("Telegram 1-Click Proxy"),
			copy_btn = translate("Copy"),
			copied = translate("Copied to clipboard"),
			close_btn = translate("Close"),
		}) or "{}"):gsub("</", "<\\/")

		local sd_j = (api.jsonc.stringify({
			save_url = api.url("save_socks_quick"),
			log_url = api.url("get_socks_log"),
			has_singbox = has_singbox and true or false,
			socks_enabled = (m:get("@global[0]", "socks_enabled") == "1"),
			global_node = tostring(m:get("@global[0]", "node") or ""),
			instances = sk_instances,
			nodes = drawer_nodes,
			i18n = {
				new_title = translate("New Local Socks Instance"),
				edit_title = translate("Edit Local Socks Instance"),
				follow_main = translate("Follow Current Main Node"),
				lan_access = translate("LAN Accessible"),
				local_only = translate("Localhost Only"),
				auth_tag = translate("Auth"),
				lan_share = translate("LAN Share"),
				view_log = translate("View Log"),
				port_range_err = translate("Port must be between 1 and 65535."),
				port_dup_tpl = translate("Listen Port %d is already occupied by another Local Socks instance."),
				http_dup_tpl = translate("HTTP Listen Port %d is already occupied by another Local Socks instance."),
				http_same_err = translate("Separate HTTP port cannot be identical to Listen Port; enable Mixed Port above to share one port."),
				cycle_err = translate("This Socks instance is currently selected as the global outbound node and cannot be set to Follow Current Main Node."),
				user_empty_err = translate("Username cannot be empty when authentication is enabled."),
				user_char_err = translate("Username cannot contain spaces, colons (:), or control characters."),
				pass_empty_err = translate("Password cannot be empty when authentication is enabled."),
				pass_char_err = translate("Password cannot contain control characters."),
				saving = translate("Saving..."),
				created_ok = translate("Local Socks instance created."),
				saved_ok = translate("Local Socks instance saved."),
				applied_ok = translate("Local Socks instance saved and applied."),
				net_err = translate("Network Error"),
				req_tip = translate("Required field"),
			},
		}) or "{}"):gsub("</", "<\\/")

		local html_markup = string.format([===[
		<div id="pw_lan_share_modal" class="pw-modal-mask" onclick="if(event.target===this)this.classList.remove('is-open');">
			<div class="cbi-section pw-modal-card" role="dialog" aria-modal="true" style="width:min(520px,95vw);">
				<h3 id="pw_lan_share_title">📡 LAN Share</h3>
				<div class="cbi-section-node pw-pad-node" id="pw_lan_share_body" style="display:flex;flex-direction:column;gap:9px;font-size:12.5px;"></div>
			</div>
		</div>
		<div id="pw_socks_drawer_mask" class="pw-side-drawer-mask" onclick="if(event.target===this)window.pwCloseSocksDrawer()">
			<div class="pw-side-drawer" role="dialog" aria-modal="true" aria-labelledby="pw_skd_title">
				<div class="pw-sd-head">
					<h4 class="pw-sd-title" id="pw_skd_title">%s</h4>
					<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:2px 9px;" onclick="window.pwCloseSocksDrawer()">✕</button>
				</div>
				<div class="pw-sd-body">
					<input type="hidden" id="pw_skd_id" value="" />
					<div id="pw_skd_pill_bar" style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:6px;"></div>

					<div style="display:flex;flex-direction:column;gap:8px;padding:10px 12px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.22));background:var(--pw-sub-surface,rgba(127,127,127,0.04));">
						<div style="display:flex;align-items:center;gap:7px;">
							<span class="cbi-checkbox">
								<input id="pw_skd_enabled" type="checkbox" class="cbi-input-checkbox" checked="checked" onchange="window.pwSyncSocksDrawerUi()" />
								<label for="pw_skd_enabled"></label>
							</span>
							<label for="pw_skd_enabled" style="font-size:13px;font-weight:600;cursor:pointer;user-select:none;">%s</label>
						</div>
						<div id="pw_skd_auto_main_wrap" style="display:none;flex-direction:column;gap:4px;padding:8px 10px;border-radius:7px;border:1px solid rgba(245,158,11,0.38);background:rgba(245,158,11,0.09);">
							<div style="display:flex;align-items:center;gap:7px;">
								<span class="cbi-checkbox">
									<input id="pw_skd_auto_main" type="checkbox" class="cbi-input-checkbox" checked="checked" />
									<label for="pw_skd_auto_main"></label>
								</span>
								<label for="pw_skd_auto_main" style="font-size:12.5px;font-weight:600;cursor:pointer;user-select:none;">%s</label>
							</div>
							<div style="font-size:11.5px;line-height:1.45;opacity:0.84;padding-left:22px;">%s</div>
						</div>
					</div>

					<div class="pw-sd-field">
						<label for="pw_skd_node">%s</label>
						<select id="pw_skd_node" class="cbi-input-select" onchange="window.pwSyncSocksDrawerUi()"></select>
						<div style="font-size:11.5px;line-height:1.42;opacity:0.74;">%s</div>
					</div>

					<div class="pw-sd-grid2" style="align-items:start;">
						<div class="pw-sd-field">
							<label for="pw_skd_port">%s</label>
							<input id="pw_skd_port" type="number" min="1" max="65535" class="cbi-input-text" oninput="window.pwOnSocksPortInput()" />
						</div>
						<div class="pw-sd-field" id="pw_skd_http_port_wrap" style="display:none;">
							<label for="pw_skd_http_port">%s</label>
							<input id="pw_skd_http_port" type="number" min="1" max="65535" class="cbi-input-text" oninput="window._pwSkdHttpTouched=true;window.pwSyncSocksDrawerUi()" />
						</div>
					</div>

					<div style="display:flex;flex-direction:column;gap:9px;padding:10px 12px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.22));background:var(--pw-sub-surface,rgba(127,127,127,0.04));">
						<div id="pw_skd_mixed_row" style="display:flex;flex-direction:column;gap:2px;">
							<div style="display:flex;align-items:center;gap:7px;">
								<span class="cbi-checkbox">
									<input id="pw_skd_mixed" type="checkbox" class="cbi-input-checkbox" checked="checked" onchange="window.pwSyncSocksDrawerUi()" />
									<label for="pw_skd_mixed"></label>
								</span>
								<label for="pw_skd_mixed" style="font-size:12.5px;font-weight:600;cursor:pointer;user-select:none;">%s</label>
							</div>
							<div style="font-size:11.5px;line-height:1.4;opacity:0.75;padding-left:22px;">%s</div>
						</div>

						<div id="pw_skd_sep_http_row" style="display:flex;flex-direction:column;gap:2px;">
							<div style="display:flex;align-items:center;gap:7px;">
								<span class="cbi-checkbox">
									<input id="pw_skd_enable_http" type="checkbox" class="cbi-input-checkbox" onchange="window.pwOnSocksSepHttpToggle()" />
									<label for="pw_skd_enable_http"></label>
								</span>
								<label for="pw_skd_enable_http" style="font-size:12.5px;font-weight:600;cursor:pointer;user-select:none;">%s</label>
							</div>
							<div style="font-size:11.5px;line-height:1.4;opacity:0.75;padding-left:22px;">%s</div>
						</div>

						<div style="display:flex;flex-direction:column;gap:2px;">
							<div style="display:flex;align-items:center;gap:7px;">
								<span class="cbi-checkbox">
									<input id="pw_skd_bind_local" type="checkbox" class="cbi-input-checkbox" onchange="window.pwSyncSocksDrawerUi()" />
									<label for="pw_skd_bind_local"></label>
								</span>
								<label for="pw_skd_bind_local" style="font-size:12.5px;font-weight:600;cursor:pointer;user-select:none;">%s</label>
							</div>
							<div style="font-size:11.5px;line-height:1.4;opacity:0.75;padding-left:22px;">%s</div>
						</div>
					</div>

					<div style="display:flex;flex-direction:column;gap:9px;padding:10px 12px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.22));background:var(--pw-sub-surface,rgba(127,127,127,0.04));">
						<div style="display:flex;flex-direction:column;gap:2px;">
							<div style="display:flex;align-items:center;gap:7px;">
								<span class="cbi-checkbox">
									<input id="pw_skd_enable_auth" type="checkbox" class="cbi-input-checkbox" onchange="window.pwSyncSocksDrawerUi()" />
									<label for="pw_skd_enable_auth"></label>
								</span>
								<label for="pw_skd_enable_auth" style="font-size:12.5px;font-weight:600;cursor:pointer;user-select:none;">%s</label>
							</div>
							<div style="font-size:11.5px;line-height:1.4;opacity:0.75;padding-left:22px;">%s</div>
						</div>
						<div class="pw-sd-grid2" id="pw_skd_auth_wrap" style="display:none;padding-top:2px;">
							<div class="pw-sd-field">
								<label for="pw_skd_user">%s</label>
								<input id="pw_skd_user" type="text" class="cbi-input-text" autocomplete="off" spellcheck="false" oninput="window.pwSyncSocksDrawerUi()" />
							</div>
							<div class="pw-sd-field">
								<label for="pw_skd_pass">%s</label>
								<div style="display:flex;align-items:center;gap:6px;">
									<input id="pw_skd_pass" type="password" class="cbi-input-text" style="flex:1 1 auto;min-width:0;" autocomplete="new-password" spellcheck="false" />
									<button type="button" id="pw_skd_pass_eye" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:0 9px;flex-shrink:0;" onclick="window.pwToggleSocksPassEye()" title="%s">👁</button>
								</div>
							</div>
						</div>
					</div>

					<div style="display:flex;align-items:center;justify-content:space-between;flex-wrap:wrap;gap:8px;padding:8px 12px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.22));background:var(--pw-sub-surface,rgba(127,127,127,0.04));">
						<div style="display:flex;align-items:center;gap:7px;">
							<span class="cbi-checkbox">
								<input id="pw_skd_log" type="checkbox" class="cbi-input-checkbox" onchange="window.pwSyncSocksDrawerUi()" />
								<label for="pw_skd_log"></label>
							</span>
							<label for="pw_skd_log" style="font-size:12.5px;font-weight:600;cursor:pointer;user-select:none;">%s</label>
						</div>
						<button type="button" id="pw_skd_view_log_btn" class="btn cbi-button cbi-button-neutral" style="display:none;margin:0 !important;padding:1px 9px;font-size:11.5px;" onclick="window.pwOpenSocksDrawerLog()">📄 %s</button>
					</div>

					<div id="pw_skd_err" style="display:none;padding:8px 10px;border-radius:7px;border:1px solid rgba(220,38,38,0.38);background:rgba(220,38,38,0.09);color:#dc2626;font-size:12px;font-weight:600;line-height:1.45;"></div>
				</div>
				<div class="pw-sd-foot">
					<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;" onclick="window.pwCloseSocksDrawer()">%s</button>
					<div style="display:flex;align-items:center;gap:8px;flex-wrap:wrap;">
						<button type="button" id="pw_skd_btn_save" class="btn cbi-button cbi-button-save" style="margin:0 !important;" onclick="window.pwSaveSocksDrawer(false)">%s</button>
						<button type="button" id="pw_skd_btn_apply" class="btn cbi-button cbi-button-apply" style="margin:0 !important;" onclick="window.pwSaveSocksDrawer(true)">%s</button>
					</div>
				</div>
			</div>
		</div>]===],
		api.pcdata(translate("New Local Socks Instance")),
		api.pcdata(translate("Enable")),
		api.pcdata(translate("Also Enable Socks Main Switch")),
		api.pcdata(translate("Socks main switch is currently off. Keep checked so this local proxy port starts immediately upon Save & Apply.")),
		api.pcdata(translate("Node")),
		api.pcdata(translate("Tip: Select any Sing-Box URLTest / Fallback virtual node group for zero-overhead native multi-node failover.")),
		api.pcdata(translate("Listen Port")),
		api.pcdata("HTTP " .. translate("Listen Port")),
		api.pcdata(translate("Mixed Port (SOCKS5 + HTTP)")),
		api.pcdata(translate("Accept both SOCKS5 (with UDP) and HTTP/HTTPS requests on the single listen port above (automatically active on Sing-Box nodes).")),
		api.pcdata(translate("Separate HTTP Port")),
		api.pcdata(translate("Optional. Expose an additional standalone HTTP port when Mixed Port is disabled.")),
		api.pcdata(translate("Bind Local")),
		api.pcdata(translate("Listen on 0.0.0.0 by default so LAN devices can connect; enable to restrict to 127.0.0.1 (router localhost only).")),
		api.pcdata(translate("Enable Authentication")),
		api.pcdata(translate("Require username and password on this instance (shared across Mixed, SOCKS5, and HTTP ports; recommended on shared LANs or remote access).")),
		api.pcdata(translate("Username")),
		api.pcdata(translate("Password")),
		api.pcdata(translate("Show / Hide")),
		api.pcdata(translate("Enable") .. " " .. translate("Log")),
		api.pcdata(translate("View Log")),
		api.pcdata(translate("Cancel")),
		api.pcdata(translate("Save")),
		api.pcdata(translate("Save & Apply")))

		return html_markup .. [===[
		<script type="text/javascript">
		(function() {
			var LC = ]===] .. cfg_j .. [===[;
			var SD = ]===] .. sd_j .. [===[;
			var esc = function(s) { return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) { return ({"&":"&amp;","<":"&lt;",">": "&gt;",'"':"&quot;","'":"&#39;"})[c]; }); };
			var instMap = Object.create(null);
			if (Array.isArray(SD.instances)) {
				for (var ii = 0; ii < SD.instances.length; ii++) {
					var it = SD.instances[ii];
					if (it && it.id) instMap[it.id] = it;
				}
			}

			function ensureQrLib(cb) {
				if (typeof window.QRCode === "function") { cb(); return; }
				var sc = document.createElement("script");
				sc.src = LC.qr_js;
				sc.onload = cb;
				sc.onerror = cb;
				document.head.appendChild(sc);
			}

			window.pwCopyLanShareStr = function(btn) {
				var v = btn && btn.getAttribute("data-copy");
				if (!v) return;
				if (window.pwCopyTextFallback) {
					window.pwCopyTextFallback(v, function(ok) {
						if (ok && window.pwToast) window.pwToast("✓ " + LC.copied, "ok");
					});
				}
			};

			window.pwOpenLanSocksShare = function(sid) {
				var modal = document.getElementById("pw_lan_share_modal");
				var ttl = document.getElementById("pw_lan_share_title");
				var body = document.getElementById("pw_lan_share_body");
				if (!modal || !body) return;
				if (modal.parentNode !== document.body) document.body.appendChild(modal);
				if (typeof window.pwSyncNativeTheme === "function") window.pwSyncNativeTheme();
				if (ttl) ttl.textContent = "📡 " + LC.title;
				body.innerHTML = '<div style="opacity:0.75;padding:10px 0;">⏳ Loading...</div>';
				modal.classList.add("is-open");

				fetch(LC.api_url, { credentials: "same-origin" })
					.then(function(r) { return r.json(); })
					.then(function(res) {
						if (!res || !res.ok || !Array.isArray(res.instances)) return;
						var inst = null;
						for (var i = 0; i < res.instances.length; i++) {
							if (res.instances[i].id === sid) { inst = res.instances[i]; break; }
						}
						if (!inst) inst = res.instances[0];
						if (!inst) return;
						var host = inst.bind_local ? "127.0.0.1" : (res.lan_ip || window.location.hostname || "192.168.1.1");
						var authPfx = inst.has_auth ? (encodeURIComponent(inst.username) + ":" + encodeURIComponent(inst.password) + "@") : "";
						var socksUrl = "socks5h://" + authPfx + host + ":" + inst.port;
						var httpPort = inst.is_mixed ? inst.port : (inst.http_port > 0 ? inst.http_port : 0);
						var httpUrl = httpPort > 0 ? ("http://" + authPfx + host + ":" + httpPort) : "";
						var shellCmd = httpUrl
							? ("export http_proxy=" + httpUrl + " https_proxy=" + httpUrl + " all_proxy=" + socksUrl)
							: ("export all_proxy=" + socksUrl);
						var tgUrl = "tg://socks?server=" + encodeURIComponent(host) + "&port=" + inst.port
							+ (inst.has_auth ? ("&user=" + encodeURIComponent(inst.username) + "&pass=" + encodeURIComponent(inst.password)) : "");

						var html = '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;">'
							+ '<span class="pw-pill pw-pill-blue">:' + inst.port + ' · ' + esc(inst.node_label) + '</span>'
							+ (inst.has_auth ? '<span class="pw-pill pw-pill-green">🔒 ' + esc(LC.auth_ok) + '</span>' : '')
							+ '</div>';
						if (!inst.enabled) {
							html += '<div style="padding:6px 10px;border-radius:7px;border:1px solid rgba(245,158,11,0.38);background:rgba(245,158,11,0.09);font-size:11.5px;">⚠ ' + esc(LC.stopped_tip) + '</div>';
						}
						if (inst.bind_local) {
							html += '<div style="padding:7px 10px;border-radius:7px;border:1px solid rgba(220,38,38,0.36);background:rgba(220,38,38,0.08);font-size:11.5px;">🚫 ' + esc(LC.local_warn) + '</div>';
						} else if (!inst.has_auth) {
							html += '<div style="padding:6px 10px;border-radius:7px;border:1px solid rgba(59,130,246,0.28);background:rgba(59,130,246,0.06);font-size:11.5px;">🛡 ' + esc(LC.no_auth_tip) + '</div>';
						}

						function mkRow(lbl, val, extraHtml) {
							return '<div style="display:flex;flex-direction:column;gap:3px;">'
								+ '<span style="font-size:11.5px;font-weight:600;opacity:0.82;">' + esc(lbl) + '</span>'
								+ '<div style="display:flex;align-items:center;gap:6px;">'
								+ '<input type="text" class="cbi-input-text" readonly="readonly" value="' + esc(val) + '" style="flex:1;margin:0 !important;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:11.5px;" />'
								+ '<button type="button" class="btn cbi-button cbi-button-action" style="margin:0 !important;padding:2px 9px;font-size:11.5px;" data-copy="' + esc(val) + '" onclick="window.pwCopyLanShareStr(this)">' + esc(LC.copy_btn) + '</button>'
								+ (extraHtml || "")
								+ '</div></div>';
						}

						if (httpUrl) html += mkRow(LC.http_lbl, httpUrl);
						html += mkRow(LC.socks_lbl, socksUrl);
						html += mkRow(LC.shell_lbl, shellCmd);
						if (!inst.bind_local) {
							html += mkRow(LC.tg_lbl, tgUrl, '<a class="btn cbi-button cbi-button-apply" href="' + esc(tgUrl) + '" style="margin:0 !important;padding:2px 9px;font-size:11.5px;text-decoration:none;">↗</a>');
							html += '<div style="display:flex;justify-content:center;padding-top:4px;"><div id="pw_lan_share_qr" style="padding:10px;background:#ffffff;border-radius:8px;box-shadow:0 2px 8px rgba(0,0,0,0.10);"></div></div>';
						}
						html += '<div class="pw-modal-footer"><input class="btn cbi-button cbi-button-neutral" type="button" onclick="document.getElementById(\'pw_lan_share_modal\').classList.remove(\'is-open\')" value="' + esc(LC.close_btn) + '" /></div>';
						body.innerHTML = html;

						if (!inst.bind_local) {
							ensureQrLib(function() {
								var qEl = document.getElementById("pw_lan_share_qr");
								if (qEl && typeof window.QRCode === "function") {
									var rawB64 = window.btoa((inst.has_auth ? (inst.username + ":" + inst.password + "@") : "") + host + ":" + inst.port);
									new window.QRCode(qEl, { text: "socks://" + rawB64 + "#KWall-LAN", width: 156, height: 156 });
								}
							});
						}
					});
			};

			/* ================================================================
			 * Zero-Residue Unified Local Socks Create & Edit Side Drawer
			 * ================================================================ */
			var nodeSelectBuilt = false;
			function ensureNodeSelectPopulated() {
				var sel = document.getElementById("pw_skd_node");
				if (!sel || nodeSelectBuilt) return;
				nodeSelectBuilt = true;
				var html = '<option value="default">' + esc(SD.i18n.follow_main) + '</option>';
				var groups = [];
				var byGrp = Object.create(null);
				var list = Array.isArray(SD.nodes) ? SD.nodes : [];
				for (var i = 0; i < list.length; i++) {
					var nd = list[i];
					if (!nd || !nd.id) continue;
					var g = nd.group || "default";
					if (!byGrp[g]) {
						byGrp[g] = [];
						groups.push(g);
					}
					byGrp[g].push(nd);
				}
				for (var gi = 0; gi < groups.length; gi++) {
					var gn = groups[gi];
					html += '<optgroup label="' + esc(gn) + '">';
					var arr = byGrp[gn];
					for (var ni = 0; ni < arr.length; ni++) {
						html += '<option value="' + esc(arr[ni].id) + '">' + esc(arr[ni].label) + '</option>';
					}
					html += '</optgroup>';
				}
				sel.innerHTML = html;
			}

			function collectOccupiedPorts(excludeSid) {
				var used = Object.create(null);
				Object.keys(instMap).forEach(function(k) {
					if (k === excludeSid) return;
					var it = instMap[k];
					if (!it) return;
					var p = parseInt(it.port, 10);
					var rowPortInp = document.getElementById("cbid.kwall." + k + ".port");
					if (rowPortInp && rowPortInp.value) {
						var rp = parseInt(rowPortInp.value, 10);
						if (rp >= 1 && rp <= 65535) p = rp;
					}
					if (p >= 1 && p <= 65535) used[p] = true;
					var hp = parseInt(it.http_port, 10) || 0;
					if (hp >= 1 && hp <= 65535) used[hp] = true;
				});
				return used;
			}

			function nextFreeSocksPort(excludeSid) {
				var used = collectOccupiedPorts(excludeSid);
				var cand = 1081;
				while (used[cand] && cand < 65535) cand++;
				return cand;
			}

			function suggestHttpPort(sp, excludeSid) {
				var used = collectOccupiedPorts(excludeSid);
				var base = (sp + 1000 <= 65535) ? (sp + 1000) : 8080;
				while ((used[base] || base === sp) && base < 65535) base++;
				return base;
			}

			function isMainSocksSwitchOn() {
				var chk = document.querySelector('input[type="checkbox"][name$=".socks_enabled"]');
				if (chk) return !!chk.checked;
				return !!SD.socks_enabled;
			}

			function showDrawerError(msg) {
				var el = document.getElementById("pw_skd_err");
				if (!el) return;
				if (!msg) {
					el.style.display = "none";
					el.textContent = "";
					return;
				}
				el.textContent = "⚠ " + msg;
				el.style.display = "block";
			}

			window.pwToggleSocksPassEye = function(forceMask) {
				var inp = document.getElementById("pw_skd_pass");
				var btn = document.getElementById("pw_skd_pass_eye");
				if (!inp) return;
				if (forceMask === true) {
					inp.type = "password";
					if (btn) btn.textContent = "👁";
					return;
				}
				var show = (inp.type === "password");
				inp.type = show ? "text" : "password";
				if (btn) btn.textContent = show ? "🙈" : "👁";
			};

			window.pwOnSocksPortInput = function() {
				var sp = parseInt((document.getElementById("pw_skd_port") || {}).value, 10);
				var sepChk = document.getElementById("pw_skd_enable_http");
				var hpInp = document.getElementById("pw_skd_http_port");
				var sid = (document.getElementById("pw_skd_id") || {}).value || "";
				if (sepChk && sepChk.checked && hpInp && !window._pwSkdHttpTouched && sp >= 1 && sp <= 65535) {
					hpInp.value = String(suggestHttpPort(sp, sid));
				}
				window.pwSyncSocksDrawerUi();
			};

			window.pwOnSocksSepHttpToggle = function() {
				var sepChk = document.getElementById("pw_skd_enable_http");
				var hpInp = document.getElementById("pw_skd_http_port");
				var sp = parseInt((document.getElementById("pw_skd_port") || {}).value, 10) || 1081;
				var sid = (document.getElementById("pw_skd_id") || {}).value || "";
				if (sepChk && sepChk.checked && hpInp && (!hpInp.value || parseInt(hpInp.value, 10) <= 0)) {
					hpInp.value = String(suggestHttpPort(sp, sid));
					window._pwSkdHttpTouched = false;
				}
				window.pwSyncSocksDrawerUi();
			};

			window.pwOpenSocksDrawerLog = function() {
				var sid = (document.getElementById("pw_skd_id") || {}).value || "";
				if (!sid) return;
				window.open(SD.log_url + "?name=" + encodeURIComponent(sid), "_blank");
			};

			window.pwSyncSocksDrawerUi = function() {
				showDrawerError("");
				var sid = (document.getElementById("pw_skd_id") || {}).value || "";
				var enChk = document.getElementById("pw_skd_enabled");
				var autoWrap = document.getElementById("pw_skd_auto_main_wrap");
				var mixedRow = document.getElementById("pw_skd_mixed_row");
				var sepRow = document.getElementById("pw_skd_sep_http_row");
				var mixedChk = document.getElementById("pw_skd_mixed");
				var sepChk = document.getElementById("pw_skd_enable_http");
				var hpWrap = document.getElementById("pw_skd_http_port_wrap");
				var bindChk = document.getElementById("pw_skd_bind_local");
				var authChk = document.getElementById("pw_skd_enable_auth");
				var authWrap = document.getElementById("pw_skd_auth_wrap");
				var logChk = document.getElementById("pw_skd_log");
				var logBtn = document.getElementById("pw_skd_view_log_btn");
				var pillBar = document.getElementById("pw_skd_pill_bar");

				var isEn = !!(enChk && enChk.checked);
				if (autoWrap) {
					autoWrap.style.display = (isEn && !isMainSocksSwitchOn()) ? "flex" : "none";
				}
				if (mixedRow) mixedRow.style.display = SD.has_singbox ? "flex" : "none";
				if (sepRow) sepRow.style.display = SD.has_singbox ? "flex" : "none";
				var sepOn = !!(SD.has_singbox && sepChk && sepChk.checked);
				if (hpWrap) hpWrap.style.display = sepOn ? "" : "none";
				var authOn = !!(authChk && authChk.checked);
				if (authWrap) authWrap.style.display = authOn ? "" : "none";
				if (window.pwSetReqStar) {
					window.pwSetReqStar("pw_skd_port", true, SD.i18n.req_tip);
					window.pwSetReqStar("pw_skd_http_port", sepOn, SD.i18n.req_tip);
					window.pwSetReqStar("pw_skd_user", authOn, SD.i18n.req_tip);
					window.pwSetReqStar("pw_skd_pass", authOn, SD.i18n.req_tip);
				}

				var inst = sid ? instMap[sid] : null;
				if (logBtn) {
					logBtn.style.display = (sid && ((inst && inst.has_log_file) || (logChk && logChk.checked && inst && inst.log === "1"))) ? "" : "none";
				}

				if (pillBar) {
					var pVal = (document.getElementById("pw_skd_port") || {}).value || "1081";
					var hpVal = (document.getElementById("pw_skd_http_port") || {}).value || "";
					var isMix = !!(SD.has_singbox && mixedChk && mixedChk.checked);
					var isLoc = !!(bindChk && bindChk.checked);
					var bindHost = isLoc ? "127.0.0.1" : "0.0.0.0";
					var protoTxt = isMix ? "Mixed (SOCKS5 + HTTP)" : "SOCKS5";
					var leftPills = '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;">'
						+ '<span class="pw-pill pw-pill-blue">' + esc(protoTxt + " · " + bindHost + ":" + pVal) + '</span>'
						+ '<span class="pw-pill ' + (isLoc ? 'pw-pill-slate' : 'pw-pill-green') + '">' + esc(isLoc ? SD.i18n.local_only : SD.i18n.lan_access) + '</span>';
					if (sepOn && hpVal) {
						leftPills += '<span class="pw-pill pw-pill-blue">' + esc("HTTP :" + hpVal) + '</span>';
					}
					if (authOn) {
						var uTxt = ((document.getElementById("pw_skd_user") || {}).value || "").trim();
						leftPills += '<span class="pw-pill pw-pill-green">🔒 ' + esc(uTxt ? (SD.i18n.auth_tag + ": " + uTxt) : SD.i18n.auth_tag) + '</span>';
					}
					leftPills += '</div>';
					var rightAct = "";
					if (sid && instMap[sid]) {
						rightAct = '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:1px 8px;font-size:11.5px;" onclick="window.pwOpenLanSocksShare(\'' + esc(sid) + '\')">📡 ' + esc(SD.i18n.lan_share) + '</button>';
					}
					pillBar.innerHTML = leftPills + rightAct;
				}
			};

			var skdEscBound = false;
			function bindSocksDrawerKeysOnce() {
				if (skdEscBound) return;
				skdEscBound = true;
				document.addEventListener("keydown", function(ev) {
					var mask = document.getElementById("pw_socks_drawer_mask");
					if (!mask || !mask.classList.contains("is-open")) return;
					if (ev.key === "Escape") {
						var shareM = document.getElementById("pw_lan_share_modal");
						if (shareM && shareM.classList.contains("is-open")) return;
						ev.preventDefault();
						ev.stopPropagation();
						window.pwCloseSocksDrawer();
					} else if (ev.key === "Enter" && ev.target && ev.target.tagName === "INPUT" && ev.target.type !== "checkbox" && ev.target.type !== "button") {
						ev.preventDefault();
						window.pwSaveSocksDrawer(false);
					}
				}, true);
			}

			window.pwOpenSocksDrawer = function(rawSid) {
				var sid = String(rawSid || "").trim();
				var mask = document.getElementById("pw_socks_drawer_mask");
				if (!mask) return;
				if (mask.parentNode !== document.body) document.body.appendChild(mask);
				if (typeof window.pwSyncNativeTheme === "function") window.pwSyncNativeTheme();
				ensureNodeSelectPopulated();
				bindSocksDrawerKeysOnce();

				var isEdit = (sid !== "" && !!instMap[sid]);
				var inst = isEdit ? instMap[sid] : null;
				document.getElementById("pw_skd_id").value = isEdit ? sid : "";
				var ttl = document.getElementById("pw_skd_title");
				if (ttl) ttl.textContent = isEdit ? SD.i18n.edit_title : SD.i18n.new_title;

				var enVal = isEdit ? (inst.enabled !== "0") : true;
				var nodeVal = isEdit ? (inst.node || "default") : "default";
				var portVal = isEdit ? (inst.port || 1081) : nextFreeSocksPort("");
				if (isEdit) {
					var domEn = document.getElementById("cbid.kwall." + sid + ".enabled");
					if (domEn && domEn.type === "checkbox") enVal = !!domEn.checked;
					var domPort = document.getElementById("cbid.kwall." + sid + ".port");
					if (domPort && domPort.value) {
						var dp = parseInt(domPort.value, 10);
						if (dp >= 1 && dp <= 65535) portVal = dp;
					}
					var domNode = document.getElementById("cbid.kwall." + sid + ".node");
					if (domNode && domNode.options && domNode.options[0] && domNode.options[0].value) {
						nodeVal = domNode.options[0].value;
					} else if (domNode && domNode.value) {
						nodeVal = domNode.value;
					}
				}

				document.getElementById("pw_skd_enabled").checked = enVal;
				var autoMain = document.getElementById("pw_skd_auto_main");
				if (autoMain) autoMain.checked = true;

				var nodeSel = document.getElementById("pw_skd_node");
				if (nodeSel) {
					var hasOpt = false;
					for (var oi = 0; oi < nodeSel.options.length; oi++) {
						if (nodeSel.options[oi].value === nodeVal) { hasOpt = true; break; }
					}
					if (!hasOpt && nodeVal && nodeVal !== "default") {
						var dynOpt = document.createElement("option");
						dynOpt.value = nodeVal;
						dynOpt.textContent = nodeVal;
						nodeSel.appendChild(dynOpt);
					}
					nodeSel.value = nodeVal || "default";
				}

				document.getElementById("pw_skd_port").value = String(portVal);
				var mixedChk = document.getElementById("pw_skd_mixed");
				if (mixedChk) mixedChk.checked = isEdit ? (inst.mixed !== "0") : true;

				var savedHp = isEdit ? (parseInt(inst.http_port, 10) || 0) : 0;
				var sepChk = document.getElementById("pw_skd_enable_http");
				var hpInp = document.getElementById("pw_skd_http_port");
				if (sepChk) sepChk.checked = (savedHp > 0);
				if (hpInp) hpInp.value = String(savedHp > 0 ? savedHp : suggestHttpPort(portVal, isEdit ? sid : ""));
				window._pwSkdHttpTouched = (savedHp > 0);

				document.getElementById("pw_skd_bind_local").checked = isEdit ? (inst.bind_local === "1") : false;
				document.getElementById("pw_skd_enable_auth").checked = isEdit ? (inst.enable_auth === "1") : false;
				document.getElementById("pw_skd_user").value = isEdit ? (inst.username || "") : "";
				document.getElementById("pw_skd_pass").value = isEdit ? (inst.password || "") : "";
				window.pwToggleSocksPassEye(true);
				document.getElementById("pw_skd_log").checked = isEdit ? (inst.log === "1") : false;
				if (window.pwClearScopeErrors) window.pwClearScopeErrors(mask, "pw_skd_err");

				window.pwSyncSocksDrawerUi();
				mask.classList.add("is-open");
				setTimeout(function() {
					var pInp = document.getElementById("pw_skd_port");
					if (pInp && !isEdit) pInp.focus();
				}, 40);
			};

			window.pwCloseSocksDrawer = function() {
				var mask = document.getElementById("pw_socks_drawer_mask");
				if (mask) mask.classList.remove("is-open");
				showDrawerError("");
			};

			window.pwSaveSocksDrawer = function(applyNow) {
				var mask = document.getElementById("pw_socks_drawer_mask");
				if (window.pwClearScopeErrors) window.pwClearScopeErrors(mask, "pw_skd_err");
				else showDrawerError("");
				var failSkd = function(id, msg) {
					if (id && window.pwFocusFieldError) window.pwFocusFieldError(id, msg, { bannerId: "pw_skd_err" });
					else showDrawerError(msg);
				};
				var sid = (document.getElementById("pw_skd_id") || {}).value || "";
				var isEn = !!document.getElementById("pw_skd_enabled").checked;
				var autoWrap = document.getElementById("pw_skd_auto_main_wrap");
				var autoMain = !!(autoWrap && autoWrap.style.display !== "none" && document.getElementById("pw_skd_auto_main").checked);
				var nodeVal = (document.getElementById("pw_skd_node") || {}).value || "default";
				var pInp = document.getElementById("pw_skd_port");
				var rawPort = window.pwNormNetStr ? window.pwNormNetStr(pInp ? pInp.value : "", "port") : ((pInp && pInp.value) || "").trim();
				if (pInp && pInp.value !== rawPort) pInp.value = rawPort;
				var p = Number(rawPort);
				if (!rawPort || !Number.isInteger(p) || p < 1 || p > 65535) {
					failSkd("pw_skd_port", SD.i18n.port_range_err);
					return;
				}
				var used = collectOccupiedPorts(sid);
				if (used[p]) {
					failSkd("pw_skd_port", SD.i18n.port_dup_tpl.replace("%d", String(p)));
					return;
				}
				if (sid && nodeVal === "default" && SD.global_node === sid) {
					failSkd("pw_skd_node", SD.i18n.cycle_err);
					return;
				}

				var isMix = !(SD.has_singbox && !document.getElementById("pw_skd_mixed").checked);
				var sepOn = !!(SD.has_singbox && document.getElementById("pw_skd_enable_http").checked);
				var hp = 0;
				if (sepOn) {
					var hpInp = document.getElementById("pw_skd_http_port");
					var rawHp = window.pwNormNetStr ? window.pwNormNetStr(hpInp ? hpInp.value : "", "port") : ((hpInp && hpInp.value) || "").trim();
					if (hpInp && hpInp.value !== rawHp) hpInp.value = rawHp;
					hp = Number(rawHp);
					if (!rawHp || !Number.isInteger(hp) || hp < 1 || hp > 65535) {
						failSkd("pw_skd_http_port", SD.i18n.port_range_err);
						return;
					}
					if (hp === p) {
						failSkd("pw_skd_http_port", SD.i18n.http_same_err);
						return;
					}
					if (used[hp]) {
						failSkd("pw_skd_http_port", SD.i18n.http_dup_tpl.replace("%d", String(hp)));
						return;
					}
				}

				var bindLoc = !!document.getElementById("pw_skd_bind_local").checked;
				var authOn = !!document.getElementById("pw_skd_enable_auth").checked;
				var uVal = ((document.getElementById("pw_skd_user") || {}).value || "").trim();
				var pwVal = String((document.getElementById("pw_skd_pass") || {}).value || "");
				if (authOn) {
					if (!uVal) {
						failSkd("pw_skd_user", SD.i18n.user_empty_err);
						return;
					}
					if (uVal.indexOf(":") !== -1 || /[\x00-\x1f\x7f\s]/.test(uVal)) {
						failSkd("pw_skd_user", SD.i18n.user_char_err);
						return;
					}
					if (!pwVal.trim()) {
						failSkd("pw_skd_pass", SD.i18n.pass_empty_err);
						return;
					}
					if (/[\x00-\x1f\x7f]/.test(pwVal)) {
						failSkd("pw_skd_pass", SD.i18n.pass_char_err);
						return;
					}
				}
				var logOn = !!document.getElementById("pw_skd_log").checked;

				showDrawerError("");
				var bSave = document.getElementById("pw_skd_btn_save");
				var bApply = document.getElementById("pw_skd_btn_apply");
				var origSaveTxt = bSave ? bSave.textContent : "";
				var origApplyTxt = bApply ? bApply.textContent : "";
				if (bSave) bSave.disabled = true;
				if (bApply) bApply.disabled = true;
				if (applyNow && bApply) bApply.textContent = "⏳ " + SD.i18n.saving;
				else if (bSave) bSave.textContent = "⏳ " + SD.i18n.saving;

				var fd = new FormData();
				fd.append("id", sid);
				fd.append("enabled", isEn ? "1" : "0");
				fd.append("auto_enable_main", autoMain ? "1" : "0");
				fd.append("node", nodeVal);
				fd.append("port", String(p));
				fd.append("mixed", isMix ? "1" : "0");
				fd.append("enable_http", sepOn ? "1" : "0");
				if (sepOn) fd.append("http_port", String(hp));
				fd.append("bind_local", bindLoc ? "1" : "0");
				fd.append("enable_auth", authOn ? "1" : "0");
				if (authOn) {
					fd.append("username", uVal);
					fd.append("password", pwVal);
				}
				fd.append("log", logOn ? "1" : "0");
				fd.append("apply", applyNow ? "1" : "0");

				fetch(SD.save_url, { method: "POST", body: fd, credentials: "same-origin" })
					.then(function(r) { return r.json(); })
					.then(function(res) {
						if (!res || !res.ok) {
							showDrawerError((res && res.message) || SD.i18n.net_err);
							if (bSave) { bSave.disabled = false; bSave.textContent = origSaveTxt; }
							if (bApply) { bApply.disabled = false; bApply.textContent = origApplyTxt; }
							return;
						}
						window.pwCloseSocksDrawer();
						if (window.pwToast) {
							var okMsg = applyNow ? SD.i18n.applied_ok : (res.created ? SD.i18n.created_ok : SD.i18n.saved_ok);
							window.pwToast("✓ " + okMsg, "ok");
						}
						try { sessionStorage.setItem("kwl_global_active_tab", "Socks"); } catch (e) {}
						if (typeof window.pwClearFormDirty === "function") window.pwClearFormDirty();
						setTimeout(function() {
							var targetSearch = "?tab=Socks";
							if (window.location.search === targetSearch) {
								window.location.reload();
							} else {
								window.location.href = window.location.pathname + targetSearch;
							}
						}, 180);
					})
					.catch(function() {
						showDrawerError(SD.i18n.net_err);
						if (bSave) { bSave.disabled = false; bSave.textContent = origSaveTxt; }
						if (bApply) { bApply.disabled = false; bApply.textContent = origApplyTxt; }
					});
			};
		})();
		</script>]===]
	end
end
m:appendTemplate("/include/port_scene_chips")

return api.return_map(m)
