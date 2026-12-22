local api = require "luci.passwall.api"
local simple_util = require "luci.passwall.util_simple_shunt"
local xml = require "luci.xml"
local datatypes = api.datatypes
local fs = api.fs
api.set_default_cbi()

local has_singbox = api.finded_com("sing-box")
local has_xray = api.finded_com("xray")
local has_nft_backend = api.is_finded("fw4") and api.is_finded("nft")

local port_validate = function(self, value, t)
	value = api.trim(value or ""):gsub("%s+", ""):gsub("-", ":")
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

local function resolve_auto_dns_mode(map_obj, node_id)
	local v2m = map_obj:get("@global[0]", "v2ray_dns_mode") or ""
	local is_shunt = (node_id and node_id ~= "" and map_obj:get(node_id, "protocol") == "_shunt")
	if not is_shunt and has_singbox and (v2m == "http3" or v2m == "tls" or v2m == "quic") then
		return "sing-box"
	end
	local ref_id = node_id
	if ref_id and ref_id ~= "" then
		local ref_sec = map_obj:get(ref_id)
		if ref_sec and ref_sec[".type"] == "socks" then
			ref_id = ref_sec.node
		end
	end
	local ntype = (ref_id and ref_id ~= "") and (map_obj:get(ref_id, "type") or "") or ""
	if ntype == "Xray" and has_xray then
		return "xray"
	elseif ntype == "sing-box" and has_singbox then
		return "sing-box"
	end
	return has_singbox and "sing-box" or (has_xray and "xray" or "tcp")
end

local function detect_dns_backend_override(map_obj, sec)
	local dm = map_obj:get(sec, "dns_mode") or ""
	if dm == "tcp" or dm == "udp" then
		return dm
	end
	if map_obj:get(sec, "dns_mode_auto") == "0" then
		if dm == "sing-box" and has_singbox then
			return "sing-box"
		elseif dm == "xray" and has_xray then
			return "xray"
		end
	end
	return "auto"
end

api.ensure_singleton_sections()

m = Map()
m:appendTemplate("/cbi/nodes_listvalue_com")

local global_sec_id = "@global[0]"
m:foreach("global", function(gs)
	global_sec_id = gs[".name"]
	return false
end)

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
local active_acl_count = 0
m:foreach("acl_rule", function(r)
	if r.enabled == "1" then
		active_acl_count = active_acl_count + 1
	end
end)
local has_active_acl_rules = (active_acl_count > 0)

local active_socks_count = 0
m:foreach("socks", function(sk)
	if sk.enabled == "1" then
		active_socks_count = active_socks_count + 1
	end
end)
local has_active_socks = (active_socks_count > 0)

local acl_tab_title = translate("Access control") .. (active_acl_count > 0 and string.format(" (%d)", active_acl_count) or "")
local socks_tab_title = translate("Socks Config") .. (active_socks_count > 0 and string.format(" (%d)", active_socks_count) or "")

s_global = m:section(NamedSection, "@global[0]", "global")

-- High-frequency network & DNS tuning first; low-frequency maintenance & binary updates last
s_global:tab("adv", translate("Advanced DNS"))
s_global:tab("forwarding", translate("Forwarding Settings"))
if has_singbox or has_xray then
	s_global:tab("core", translate("Core Settings"))
end
s_global:tab("acl", acl_tab_title)
s_global:tab("Socks", socks_tab_title)
s_global:tab("maintain", translate("System & Maintain"))
s_global:tab("app_update", translate("App Update"))

-- 1. Sub-Tab: Advanced DNS (adv)

local cur_gnode_id = m:get("@global[0]", "node") or ""
local cur_gnode_sec = (cur_gnode_id ~= "") and m:get(cur_gnode_id) or nil
local is_simple_dns_takeover = (cur_gnode_sec and cur_gnode_sec.protocol == "_shunt" and cur_gnode_sec.simple_takeover ~= "0")
if is_simple_dns_takeover then
	local spl_params_url = api.url("simple_shunt") .. "?tab=params"
	o = s_global:taboption("adv", DummyValue, "_simple_dns_notice", "")
	o.template = m:template_path("/cbi/fullwidth_html")
	o.rawhtml = true
	o.cfgvalue = function()
		return string.format([[
			<div class="alert-message notice pw-inline-alert">
				<div class="pw-alert-body"><b>%s</b>：%s
				<a href="%s" style="margin-left:6px;font-weight:600;text-decoration:underline;white-space:nowrap;">%s →</a></div>
			</div>
		]],
		translate("Simple Shunt DNS Takeover Active"),
		translate("Domestic/overseas DNS shunting is currently handled directly inside the Simple Shunt core (ChinaDNS-NG Default DNS below is bypassed, while DNS Redirect, IPv6 Filter, EDNS, and TTL remain effective)."),
		spl_params_url,
		translate("Shunt Parameters"))
	end
end

local set_title = api.i18n.translate(has_nft_backend and "Clear NFTSET" or "Clear IPSET")
o = s_global:taboption("adv", DummyValue, "clear_ipset", set_title, translate("Try this feature if the rule modification does not take effect."))
o.rawhtml = true
function o.cfgvalue(self, section)
	return string.format([[
		<button type="button" class="btn cbi-button cbi-button-remove" onclick="window.pwFlushRuleSet(this)">%s</button>
		<span id="pw_flush_set_msg" class="pw-pill pw-pill-green" style="margin-left:8px;display:none;">✓ %s</span>
		<script type="text/javascript">
			window.pwFlushRuleSet = function(btn) {
				btn.disabled = true;
				XHR.get('%s', { reload: '1', ajax: '1' }, function(x, data) {
					btn.disabled = false;
					var tip = document.getElementById('pw_flush_set_msg');
					if (tip && x && x.status === 200) {
						tip.style.display = 'inline-flex';
						setTimeout(function() { tip.style.display = 'none'; }, 3500);
					}
				});
			};
		</script>
	]], set_title, translate("Rule cache cleared and service reloading in background."), api.url("flush_set"))
end

o = s_global:taboption("adv", ListValue, "_dns_backend", translate("Filter Mode"),
	translate("Auto-matches the active proxy node's core (Sing-Box / Xray) by default. Override only if you need a fixed DNS engine or legacy TCP/UDP port-53 forwarding."))
o.default = "auto"
o:value("auto", translate("Auto Follow Core (Recommended)"))
if has_singbox then
	o:value("sing-box", "Sing-Box")
end
if has_xray then
	o:value("xray", "Xray")
end
o:value("tcp", translatef("Requery DNS By %s", "TCP"))
o:value("udp", translatef("Requery DNS By %s", "UDP"))
o.cfgvalue = function(self, section)
	return detect_dns_backend_override(m, section)
end
o.write = function(self, section, value)
	if value ~= self:cfgvalue(section) then
		self.map.changed = true
	end
	if value == "auto" then
		m:del(section, "dns_mode_auto")
		local auto_dm = resolve_auto_dns_mode(m, m:get(section, "node"))
		m:set(section, "dns_mode", auto_dm)
		local cur_v2 = m:get(section, "v2ray_dns_mode") or ""
		if auto_dm == "xray" then
			if cur_v2 == "" or cur_v2 == "http3" then
				m:set(section, "v2ray_dns_mode", "doh")
			elseif cur_v2 == "tls" or cur_v2 == "quic" then
				m:set(section, "v2ray_dns_mode", "tcp")
			end
		elseif auto_dm == "sing-box" and cur_v2 == "" then
			m:set(section, "v2ray_dns_mode", "doh")
		end
	else
		m:set(section, "dns_mode_auto", "0")
		m:set(section, "dns_mode", value)
		if value == "tcp" or value == "udp" then
			m:del(section, "v2ray_dns_mode")
		elseif value == "xray" then
			local cur_v2 = m:get(section, "v2ray_dns_mode") or ""
			if cur_v2 == "" or cur_v2 == "http3" then
				m:set(section, "v2ray_dns_mode", "doh")
			elseif cur_v2 == "tls" or cur_v2 == "quic" then
				m:set(section, "v2ray_dns_mode", "tcp")
			end
		elseif value == "sing-box" then
			if (m:get(section, "v2ray_dns_mode") or "") == "" then
				m:set(section, "v2ray_dns_mode", "doh")
			end
		end
	end
end
o.remove = function() end

o = s_global:taboption("adv", Flag, "filter_proxy_ipv6", translate("Filter Proxy Host IPv6"),
	translate("Filter AAAA (IPv6) records for proxied domains. Keep enabled when your proxy node has no IPv6 outbound (especially when IPv6 TProxy is on) to prevent connection blackholes."))
o.default = "1"
o.rmempty = false

o = s_global:taboption("adv", ListValue, "chinadns_ng_default_tag", translate("Default DNS"))
o.default = "none"
o:value("gfw", translate("Remote DNS"))
o:value("chn", translate("Direct DNS"))
o:value("none", translate("Smart, Do not accept no-ip reply from Direct DNS"))
o:value("none_noip", translate("Smart, Accept no-ip reply from Direct DNS"))
o.description = "<ul>"
	.. "<li>" .. translate("When not matching any domain name list:") .. "</li>"
	.. "<li>" .. translate("Remote DNS: Can avoid more DNS leaks, but some domestic domain names maybe to proxy!") .. "</li>"
	.. "<li>" .. translate("Direct DNS: Internet experience may be better, but DNS will be leaked!") .. "</li>"
	.. "<li>" .. translate("Smart: Forward to both direct and remote DNS, if the direct DNS resolution result is a mainland China IP, then use the direct result, otherwise use the remote result.") .. "</li>"
	.. "<li>" .. translate("In smart mode, no-ip reply from Direct DNS:") .. "</li>"
	.. "<li>" .. translate("Do not accept: Wait and use Remote DNS Reply.") .. "</li>"
	.. "<li>" .. translate("Accept: Trust the Reply, using this option can improve DNS resolution speeds for some mainland IPv4-only sites.") .. "</li>"
	.. "</ul>"

o = s_global:taboption("adv", Flag, "dns_redirect", translate("DNS Redirect"), translate("Force special DNS server to need proxy devices."))
o.default = "1"
o.rmempty = false

o = s_global:taboption("adv", Flag, "dns_coop_enable", translate("External DNS Co-op Mode (AdGuardHome / MosDNS)"),
	translate("Skip port-53 firewall hijacking and system Dnsmasq restarts, exposing PassWall's clean shunted DNS on a fixed local port so AdGuardHome / MosDNS can listen on port 53 and keep real LAN client IPs."))
o.default = "0"
o.rmempty = false

local active_coop_p = api.get_cache_var("DNS_COOP_ACTIVE_PORT") or m:get("@global[0]", "dns_coop_port") or "1153"
o = s_global:taboption("adv", Value, "dns_coop_port", translate("Fixed Shunt DNS Port"),
	translate("Set this local address as the sole upstream DNS in AdGuardHome / MosDNS:") .. string.format(
		[[ <code style="padding:2px 6px;border-radius:4px;cursor:pointer;font-weight:600;" title="%s" onclick="navigator.clipboard&&navigator.clipboard.writeText('127.0.0.1:%s');this.textContent='✓ 127.0.0.1:%s';">127.0.0.1:%s</code>]],
		xml.pcdata(translate("Click to copy")), xml.pcdata(active_coop_p), xml.pcdata(active_coop_p), xml.pcdata(active_coop_p)))
o.datatype = "port"
o.default = "1153"
o.placeholder = "1153"

if has_singbox or has_xray then
	o = s_global:taboption("adv", Value, "remote_dns_client_ip", translate("EDNS Client Subnet"))
	o.description = translate("Notify the DNS server when the DNS query is notified, the location of the client (cannot be a private IP address).") .. "<br />" ..
		translate("This feature requires the DNS server to support the Edns Client Subnet (RFC7871).")
	o.datatype = "ipaddr"
end

if has_singbox then
	o = s_global:taboption("adv", Value, "remote_rewrite_ttl", translate("Remote DNS") .. " TTL")
	o.datatype = "min(1)"
	o.default = "30"
end

o = s_global:taboption("adv", Flag, "force_https_soa", translate("Force HTTPS SOA"), translate("Force queries with qtype 65 to respond with an SOA record."))
o.default = "0"

local reboot_set_title = api.i18n.translate(has_nft_backend and "Clear NFTSET on Reboot" or "Clear IPSET on Reboot")
o = s_global:taboption("adv", Flag, "flush_set_on_reboot", reboot_set_title, translate("Clear IPSET/NFTSET on service reboot. This may increase reboot time."))
o.default = "0"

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
	xml.pcdata(translate("Configure Per-Domain DNS / Static Hosts")),
	xml.pcdata(translate("Hide Per-Domain DNS Overrides")),
	xml.pcdata(translate("Configure Per-Domain DNS / Static Hosts")),
	xml.pcdata(translate("Route specific domains to a dedicated streaming-unlock DNS, enterprise split-DNS, or static LAN IP ahead of FakeIP (optional).")),
	has_ov and "false" or "true")
end

o = s_global:taboption("adv", TextValue, "dns_overrides", translate("DNS Override Rules"),
	translate("One rule per line: <code>domain target [direct|proxy]</code>. Matches ahead of FakeIP and persists across subscription switches.<br />Examples: <code>netflix.com,nflxvideo.net 154.12.x.x direct</code> (Unlock DNS) · <code>nas.home.arpa 192.168.1.10</code> (Static IP) · <code>telemetry.example.com rcode://nxdomain</code>"))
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
		local step_target = "_dns_backend"
		local b_raw = tostring(st.badge or "")
		if st.kind == "coop" then
			step_target = "dns_coop_enable"
		elseif b_raw == translate("DNS Override") or b_raw == "DNS Override" then
			step_target = "dns_overrides"
		elseif b_raw:find("Fake") or st.kind == "fakeip" then
			step_target = "@shunt"
		elseif b_raw == "Final" then
			step_target = "chinadns_ng_default_tag"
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
		xml.pcdata(step_target),
		xml.pcdata(translate("Click to locate related DNS setting")),
		idx,
		pcls,
		xml.pcdata(st.badge or ""),
		xml.pcdata(st.scope or ""),
		xml.pcdata(st.server or ""),
		xml.pcdata(st.note or ""))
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
	xml.pcdata(translate("Live DNS Query Path")),
	xml.pcdata(translate("Derived automatically in actual matching order from your active configuration (click any step to locate setting)")),
	table.concat(rows_html, ""),
	api.url("simple_shunt") .. "?tab=params")
end

-- 2. Sub-Tab: Port Forwarding & Transparent Proxy Scope (forwarding)

local o_fwd_div1 = s_global:taboption("forwarding", DummyValue, "_div_fwd_scope", "")
o_fwd_div1.template = m:template_path("/cbi/section_divider")
o_fwd_div1.divider_title = translate("Transparent Proxy Scope")
o_fwd_div1.divider_desc = translate("Control whether the router itself and LAN client devices use transparent proxy")
o_fwd_div1.is_first = true

local fwd_acl_tip_html
if m:get("@global[0]", "acl_enable") == "1" and active_acl_count > 0 then
	fwd_acl_tip_html = string.format(
		'<span class="pw-text-ok" style="font-weight:600;">● %s (%d)</span> · <a style="font-weight:600;text-decoration:underline;" href="%s">%s →</a>',
		translate("Access Control Active"), active_acl_count, api.url("other") .. "?tab=acl", translate("Manage Device Policies"))
else
	fwd_acl_tip_html = string.format('<a style="font-weight:600;text-decoration:underline;" href="%s">%s →</a>',
		api.url("other") .. "?tab=acl", translate("Want different devices to use different proxy modes/ports/nodes? Please use access control."))
end

local has_tproxy_glob, has_ipv6_tproxy_glob = api.get_transparent_proxy_support()
if has_tproxy_glob then
	o = s_global:taboption("forwarding", Flag, "localhost_proxy", translate("Localhost Proxy"), translate("When selected, localhost can transparent proxy."))
	o.default = "1"
	o.rmempty = false

	o = s_global:taboption("forwarding", Flag, "client_proxy", translate("Client Proxy"),
		translate("When selected, devices in LAN can transparent proxy. Otherwise, it will not be proxy. But you can still use access control to allow the designated device to proxy.")
		.. "<br />" .. fwd_acl_tip_html)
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
if has_singbox or has_xray then
	o = s_global:taboption("core", DummyValue, "_core_holder", "")
	o.template = m:template_path("/cbi/tab_holder")
end

-- 4. Sub-Tab: Access Control (acl)
local o_acl_nav = s_global:taboption("acl", DummyValue, "_acl_pipeline_tip", "")
o_acl_nav.template = m:template_path("/cbi/fullwidth_html")
o_acl_nav.rawhtml = true
o_acl_nav.cfgvalue = function()
	return string.format([[
		<div class="alert-message notice pw-inline-alert" style="margin-bottom:10px;">
			<div class="pw-alert-body">
				<b>%s</b>：%s
				<a href="%s" style="margin-left:6px;font-weight:600;text-decoration:underline;white-space:nowrap;">← %s</a>
				<span style="opacity:0.5;margin:0 4px;">|</span>
				<a href="%s" style="font-weight:600;text-decoration:underline;white-space:nowrap;">%s</a>
			</div>
		</div>
	]],
	xml.pcdata(translate("Lightweight Device Shunt vs Independent ACL Instances")),
	xml.pcdata(translate("To route specific LAN devices (e.g. Apple TV, NAS, Console) to Direct or a dedicated node with zero extra RAM overhead, use Device Policies inside the Shunt Pipeline. Use ACL below only when a device requires separate port exemptions or an isolated core process.")),
	api.url("simple_shunt"),
	xml.pcdata(translate("Shunt & Device Pipeline")),
	api.url("rule"),
	xml.pcdata(translate("Custom Lists & Geo Rules")))
end

o = s_global:taboption("acl", Flag, "acl_enable", translate("Access control") .. " " .. translate("Main switch"),
	translate("Configure per-device proxy policies by LAN hostname, MAC, or IP (direct bypass, follow global proxy, or dedicated node)."))
o.rmempty = false
o.default = "0"
if has_active_acl_rules and m:get("@global[0]", "acl_enable") ~= "1" then
	o.description = (o.description or "") .. "<br /><span class='pw-text-warn' style='font-weight:600;'>"
		.. translate("Enabled device rules exist below. Turn on the Main switch and Save & Apply to activate them.")
		.. "</span>"
end

-- 5. Sub-Tab: Local Socks (Socks)
o = s_global:taboption("Socks", Flag, "socks_enabled", "Socks " .. translate("Main switch"),
	translate("Run independent local SOCKS5 / HTTP proxy ports on the router for browser extensions, LAN devices, or upstream chain-proxy detours."))
o.rmempty = false
if has_active_socks and m:get("@global[0]", "socks_enabled") ~= "1" then
	o.description = (o.description or "") .. "<br /><span class='pw-text-warn' style='font-weight:600;'>"
		.. translate("Enabled Socks instances exist below. Turn on the Socks Main switch and Save & Apply to activate them.")
		.. "</span>"
end

-- 6. Sub-Tab: System & Maintain (maintain)
o = s_global:taboption("maintain", DummyValue, "")
o.template = m:template_path("/global/backup")

-- 7. Sub-Tab: Component Updates (app_update)

local com = require "luci.passwall.com"
local app_sec_id = nil
m:foreach("global_app", function(ga)
	app_sec_id = ga[".name"]
	return false
end)
local function ensure_app_sec()
	if not app_sec_id then
		app_sec_id = m.uci:add(m.config, "global_app")
	end
	return app_sec_id
end

o = s_global:taboption("app_update", DummyValue, "_app_version_embed")
o.template = m:template_path("/app_update/app_version")
o.com = com

local app_path_fields = {}
local has_custom_app_path = false
for _, k in ipairs(com.order) do
	if k ~= "chinadns-ng" then
		local opt_k = k:gsub("%-", "_") .. "_file"
		app_path_fields[#app_path_fields + 1] = opt_k
		local def_p = com[k].default_path or ("/usr/bin/" .. k)
		local cur_p = app_sec_id and m:get(app_sec_id, opt_k)
		if cur_p and cur_p ~= "" and cur_p ~= def_p then
			has_custom_app_path = true
		end
	end
end
local app_path_js = '["' .. table.concat(app_path_fields, '","') .. '"]'

o = s_global:taboption("app_update", DummyValue, "_app_paths_collapse", translate("Component Binary Paths"))
o.rawhtml = true
o.cfgvalue = function()
	return string.format([[
		<button type="button" class="btn cbi-button cbi-button-neutral pw-collapse-btn" id="pw_btn_app_paths"
			onclick='window.pwToggleCollapsible("pw_btn_app_paths", %s)'
			data-show-text="%s" data-hide-text="%s">%s ▾</button>
		<div class="cbi-value-description">%s</div>
		<script type="text/javascript">
			document.addEventListener("DOMContentLoaded", function() {
				if (window.pwInitCollapsibleGroup) {
					window.pwInitCollapsibleGroup("pw_btn_app_paths", %s, %s);
				}
			});
		</script>
	]],
	app_path_js,
	translate("Customize Binary Paths (e.g. /tmp RAM Run)"),
	translate("Hide Binary Paths"),
	translate("Customize Binary Paths (e.g. /tmp RAM Run)"),
	translate("if you want to run from memory, change the path, /tmp beginning then save the application and update it manually."),
	app_path_js,
	has_custom_app_path and "false" or "true")
end

for _, k in ipairs(com.order) do
	if k ~= "chinadns-ng" then
		local v = com[k]
		local opt_k = k:gsub("%-", "_") .. "_file"
		local def_p = v.default_path or ("/usr/bin/" .. k)
		o = s_global:taboption("app_update", Value, opt_k, translatef("%s App Path", v.name))
		o.default = def_p
		o.placeholder = def_p
		o.cfgvalue = function()
			return (app_sec_id and m:get(app_sec_id, opt_k)) or def_p
		end
		o.write = function(self, section, value)
			m:set(ensure_app_sec(), opt_k, (value and value ~= "") and value or def_p)
		end
		o.remove = function()
			m:set(ensure_app_sec(), opt_k, def_p)
		end
	end
end

-- [[ Mounted Sections for Categorized Sub-Tabs ]] --

-- A. Mounted into `forwarding` Tab: Port Exemptions & Advanced Forwarding
s = m:section(NamedSection, "@global_forwarding[0]", "global_forwarding")

local o_fwd_div2 = s:option(DummyValue, "_div_fwd_adv", "")
o_fwd_div2.template = m:template_path("/cbi/section_divider")
o_fwd_div2.divider_title = translate("Port Exemptions & Advanced Forwarding")
o_fwd_div2.divider_desc_html = string.format(
	'<span style="opacity:0.68;">%s · </span><a href="%s" style="font-weight:600;text-decoration:underline;">%s →</a>',
	translate("Excluded destination ports and QUIC policy"),
	api.url("settings"),
	translate("Common TCP/UDP forwarding ports are configured in Basic Settings"))
o_fwd_div2.is_first = false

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
	translate("Block UDP 443 on proxied destinations so browsers fall back to TCP/TLS, avoiding ISP UDP QoS throttling and improving domain shunt accuracy."))
o.enabled = "443"
o.disabled = "disable"
o.default = "443"
o.rmempty = false
o.cfgvalue = function(self, section)
	local val = self.map:get(section, self.option)
	if val == nil then return self.default end
	return (val ~= "disable" and val ~= "" and val ~= "0") and "443" or "disable"
end

local has_tproxy, has_ipv6_tproxy = has_tproxy_glob, has_ipv6_tproxy_glob
if has_tproxy and has_ipv6_tproxy then
	o = s:option(Flag, "ipv6_tproxy", translate("IPv6 TProxy"),
		translate("Experimental feature. Ensure your proxy node supports IPv6 outbound, or keep 'Advanced DNS -> Filter Proxy Host IPv6' enabled to prevent AAAA connection timeouts."))
	o.default = 0
	o.rmempty = false
end

if not api.is_returnhome_mode() then
	o = s:option(Flag, "ipv6_leak_guard", translate("Dual-Stack Overseas IPv6 Leak Guard"),
		translate("When IPv6 TProxy is off, keep domestic IPv6 direct at full speed while rejecting unproxied overseas IPv6 so clients fall back to proxied IPv4 in <1ms without leaking your real ISP location."))
	o.default = "1"
	o.rmempty = false

	o = s:option(Flag, "webrtc_leak_guard", translate("WebRTC Real-IP Leak Protection"),
		translate("Prevent overseas web pages from discovering your real domestic WAN IP via public STUN servers, without interrupting voice or video calls."))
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



-- B. Mounted into `core` Tab: Sing-Box & Xray Settings
if has_singbox then
	s = m:section(NamedSection, "@global_singbox[0]", "global_singbox", "Sing-Box " .. translate("Settings"),
		api.get_singbox_version_alert_html())

	o = s:option(Flag, "record_fragment", "TLS Record " .. translate("Fragment"),
		translate("Split handshake data into multiple TLS records for better censorship evasion. Low overhead. Recommended to enable first."))
	o.default = 0

	o = s:option(Flag, "fragment", "TLS TCP " .. translate("Fragment"),
		translate("Split handshake into multiple TCP segments. Enhances obfuscation but adds latency; avoid enabling together with TLS Record Fragment unless debugging."))
	o.default = 0

	o = s:option(Value, "tls_spoof", translate("TLS SNI Spoof"),
		translate("Inject a forged ClientHello carrying a whitelisted SNI domain before the real TLS handshake (e.g. www.bing.com). Automatically uses the optimal wrong-sequence method and skips REALITY, QUIC, IP-only, or chained proxy nodes. Leave empty to disable."))
	o.datatype = "hostname"
	o.placeholder = "www.bing.com"
end

if has_xray then
	s_xray = m:section(NamedSection, "@global_xray[0]", "global_xray", "Xray " .. translate("Settings"))

	o = s_xray:option(Flag, "fragment", translate("Fragment"), translate("TCP fragments, which can deceive the censorship system in some cases, such as bypassing SNI blacklists."))
	o.default = 0

	o = s_xray:option(ListValue, "fragment_packets", translate("Fragment Packets"), translate("\"1-3\" is for segmentation at TCP layer, applying to the beginning 1 to 3 data writes by the client. \"tlshello\" is for TLS client hello packet fragmentation."))
	o.default = "tlshello"
	o:value("tlshello", "tlshello")
	o:value("1-1", "1-1")
	o:value("1-2", "1-2")
	o:value("1-3", "1-3")
	o:value("1-5", "1-5")

	o = s_xray:option(Value, "fragment_lengths", translate("Fragment Length"), translate("Fragmented packet length (byte)"))
	o.default = "3-5,6-8,10-20"

	o = s_xray:option(Value, "fragment_delays", translate("Fragment Delay"), translate("Fragmentation interval (ms)"))
	o.default = "10-20"

	o = s_xray:option(Value, "fragment_maxSplit", translate("Max Split"), translate("Limit the maximum number of splits."))
	o.datatype = "or(uinteger,portrange)"
	o.default = "3-6"

	o = s_xray:option(Flag, "noise", translate("Noise"), translate("UDP noise, Under some circumstances it can bypass some UDP based protocol restrictions."))
	o.default = 0

	o = s_xray:option(Value, "noise_packet", translate("Random Noise Length"),
		translate("Random padding byte length or range (e.g. 10-30). Applies to mKCP and XHTTP (HTTP/3) UDP connections."))
	o.datatype = "or(uinteger,portrange)"
	o.default = "10-30"

	o = s_xray:option(Value, "noise_delay", translate("Delay (ms)"))
	o.datatype = "or(uinteger,portrange)"
	o.default = "10-20"

	o = s_xray:option(Flag, "sniffing_override_dest", translate("Override the connection destination address"))
	o.default = 0
	o.description = translate("Override the connection destination address with the sniffed domain.<br />Otherwise use sniffed domain for routing only.<br />If using shunt nodes, configure the domain shunt rules correctly.")

	local domains_excluded = string.format("/etc/%s/rules/domains_excluded", m.config)
	o = s_xray:option(TextValue, "excluded_domains", translate("Excluded Domains"), translate("If the traffic sniffing result is in this list, the destination address will not be overridden."))
	o.rows = 15
	o.wrap = "off"
	o.cfgvalue = function(self, section) return fs.readfile(domains_excluded) or "" end
	o.write = function(self, section, value)
		local normalized = (value or ""):gsub("\r\n", "\n")
		if normalized ~= (fs.readfile(domains_excluded) or "") then
			fs.writefile(domains_excluded, normalized)
			self.map.changed = true
			self.map:set(section, "excluded_mod", tostring(os.time()))
		end
	end

	o = s_xray:option(Value, "buffer_size", translate("Buffer Size"), translate("Buffer size for every connection (kB)"))
	o.datatype = "uinteger"
end

-- C. Mounted into Top of `maintain` Tab: Startup/Timer & Server-Side Entry
s = m:section(NamedSection, "@global_delay[0]", "global_delay", translate("Delay Settings"))

o = s:option(Flag, "start_daemon", translate("Open and close Daemon"))
o.default = 1
o.rmempty = false

o = s:option(Value, "start_delay", translate("Delay Start"), translate("Units:seconds"))
o:value("0", "0 (" .. translate("Immediate") .. ")")
o:value("1", "1 (" .. translate("Recommended") .. ")")
o:value("5", "5")
o:value("15", "15")
o:value("30", "30")
o.datatype = "uinteger"
o.default = "1"
o.rmempty = true

o = s:option(ListValue, "restart_week_mode", translate("Auto Restart Service"))
o:value("", translate("Disable"))
o:value("7", translate("Daily"))
o:value("1", translate("Weekly (Every Monday)"))
o:value("8", translate("Fixed Interval"))
o.default = ""
o.forcewrite = true
o.cfgvalue = function(self, section)
	local v = self.map:get(section, self.option)
	return (v == "7" or v == "1" or v == "8") and v or ""
end

o = s:option(Value, "restart_time_mode", translate("Restart Time"))
o:value("04:00", "04:00 (" .. translate("Recommended") .. ")")
o:value("03:00", "03:00")
o:value("05:00", "05:00")
o:value("06:00", "06:00")
o:value("12:00", "12:00")
o:value("23:30", "23:30")
o.default = "04:00"
o.placeholder = "04:00"
o.datatype = "timehhmm"
o.forcewrite = true
o.cfgvalue = function(self, section)
	local v = api.trim(tostring(self.map:get(section, self.option) or ""))
	if v == "" then return "04:00" end
	if v:match("^%d:%d%d$") then v = "0" .. v end
	return v
end

o = s:option(ListValue, "restart_interval_mode", translate("Restart Interval"))
o:value("6", translate("Every 6 hours"))
o:value("12", translate("Every 12 hours"))
o:value("24", translate("Every 24 hours"))
o.default = "12"
o.forcewrite = true
o.cfgvalue = function(self, section)
	local v = tostring(self.map:get(section, self.option) or "")
	return (v == "6" or v == "12" or v == "24") and v or "12"
end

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

-- D. Mounted into `acl` Tab: Access Control Rules Table
local _, lan_by_mac, lan_by_ip = api.get_lan_devices()
s_acl = m:section(TypedSection, "acl_rule")
s_acl.template = "cbi/tblsection"
s_acl.sortable = true
s_acl.anonymous = true
s_acl.addremove = true
s_acl.extedit = api.url("acl_config", "%s")
function s_acl.create(e, t)
	local uid = "acl_" .. api.gen_random_char(5)
	local used = {}
	m:foreach("acl_rule", function(r)
		if r.remarks and r.remarks ~= "" then
			used[r.remarks:lower()] = true
		end
	end)
	local base = translate("Device Rule")
	local idx = 1
	while used[(base .. " " .. idx):lower()] do
		idx = idx + 1
	end
	TypedSection.create(e, uid)
	m:set(uid, "enabled", "1")
	m:set(uid, "remarks", base .. " " .. idx)
	m:set(uid, "mode", "0")
	m.uci:save(m.config)
	luci.http.redirect(e.extedit:format(uid))
end
function s_acl.remove(e, t)
	api.remove(api.CACHE_PATH .. "/dnsmasq_" .. t .. "*")
	TypedSection.remove(e, t)
end

o = s_acl:option(Flag, "enabled", translate("Enable"))
o.default = 1
o.rmempty = false

o = s_acl:option(Value, "remarks", translate("Remarks"))
o.rmempty = true

o = s_acl:option(DummyValue, "sources", translate("Source"))
o.rawhtml = true
o.cfgvalue = function(t, n)
	local lines = {}
	local iface = m:get(n, "interface") or ""
	local raw = Value.cfgvalue(t, n) or ""
	if type(raw) == "table" then
		raw = table.concat(raw, " ")
	end
	for tok in tostring(raw):gmatch("%S+") do
		local dev = lan_by_mac[tok] or lan_by_mac[tok:upper()] or lan_by_ip[tok]
		if dev and dev.name ~= "" then
			local detail = (dev.ip ~= "" and tok:find(":")) and (dev.ip .. " | " .. dev.mac) or tok
			lines[#lines + 1] = string.format("<b>%s</b> <span style='opacity:0.78;'>(%s)</span>",
				xml.pcdata(dev.name), xml.pcdata(detail))
		elseif dev and dev.ip ~= "" and tok:find(":") then
			lines[#lines + 1] = string.format("%s <span style='opacity:0.78;'>(%s)</span>",
				xml.pcdata(dev.ip), xml.pcdata(dev.mac))
		else
			lines[#lines + 1] = xml.pcdata(tok)
		end
	end
	local html = (#lines > 0) and table.concat(lines, "<br />")
		or ("<span style='opacity:0.6;'>" .. xml.pcdata(translate("No device specified")) .. "</span>")
	if iface ~= "" then
		html = string.format("<span style='display:inline-block;padding:0 6px;margin-right:4px;border-radius:4px;background:rgba(100,116,139,0.14);font-size:11.5px;'>%s</span>",
			xml.pcdata(iface)) .. html
	end
	return html
end

o = s_acl:option(DummyValue, "_policy", translate("Proxy Policy"))
o.rawhtml = true
o.cfgvalue = function(t, n)
	local use_global = m:get(n, "use_global_config") == "1"
	local nid = m:get(n, "node") or ""
	local mode = m:get(n, "mode") or "0"
	local tcp_no = m:get(n, "tcp_no_redir_ports") or ""
	local udp_no = m:get(n, "udp_no_redir_ports") or ""
	if mode ~= "1" or (tcp_no == "1:65535" and udp_no == "1:65535") then
		return string.format("<span class='pw-pill pw-pill-slate'>%s</span>",
			xml.pcdata(translate("Direct Bypass (No Proxy)")))
	end
	if use_global or nid == "" or nid == "default" then
		return string.format("<span class='pw-pill pw-pill-blue'>%s</span>",
			xml.pcdata(translate("Follow Global Proxy")))
	end
	local nsec = m:get(nid)
	if not nsec then
		return string.format("<span class='pw-pill pw-pill-red'>%s</span>",
			xml.pcdata(translate("Node Invalid")))
	end
	local nlabel
	if nsec[".type"] == "socks" then
		nlabel = translate("Socks Config") .. string.format(" [%s %s]", nsec.port or "", translate("Port"))
	else
		nlabel = api.get_node_remarks(nsec) or nsec.remarks or nid
	end
	local scope_tag = ""
	if nsec.protocol == "_shunt" then
		scope_tag = (nsec.simple_takeover == "0") and translate("Hybrid Shunt") or translate("Rule Shunt")
	else
		local chn = m:get(n, "chn_list") or "direct"
		local tpm = m:get(n, "tcp_proxy_mode") or "proxy"
		if chn == "proxy" then
			scope_tag = translate("Mainland China Only")
		elseif (chn == "0" or chn == "") and tpm == "disable" then
			scope_tag = translate("GFW List Only")
		elseif (chn == "0" or chn == "") and tpm ~= "disable" then
			scope_tag = api.is_returnhome_mode() and translate("Global Return-to-China") or translate("Global Proxy")
		else
			scope_tag = translate("Bypass Mainland China")
		end
	end
	local badge = string.format("<span class='pw-pill pw-pill-green'>%s</span>",
		xml.pcdata(nlabel))
	if scope_tag ~= "" then
		badge = badge .. string.format(" <span class='pw-pill pw-pill-slate' style='font-weight:500;'>%s</span>",
			xml.pcdata(scope_tag))
	end
	return badge
end

-- E. Mounted into `Socks` Tab: Socks Server Table
s2 = m:section(TypedSection, "socks")
s2.template = "cbi/tblsection"
s2.sortable = true
s2.anonymous = true
s2.addremove = true
s2.extedit = api.url("socks_config", "%s")
function s2.create(e, t)
	local uid = "socks_" .. api.gen_random_char(5)
	local used_ports = {}
	m:foreach("socks", function(sk)
		local p = tonumber(sk.port)
		if p then used_ports[p] = true end
	end)
	local next_port = 1081
	while used_ports[next_port] do
		next_port = next_port + 1
	end
	TypedSection.create(e, uid)
	m:set(uid, "enabled", "1")
	m:set(uid, "port", tostring(next_port))
	m:set(uid, "mixed", "1")
	m:set(uid, "enable_auth", "0")
	m:set(uid, "http_port", "0")
	m:set(uid, "log", "0")
	m:set(uid, "node", "default")
	m.uci:save(m.config)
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

	if map:get("@global[0]", "node") == t then
		local first_norm = api.get_first_normal_node()
		local first_node = first_norm or map:get("@nodes[0]")
		if first_node and first_node[".name"] then
			map:set("@global[0]", "node", first_node[".name"])
		else
			map:del("@global[0]", "node")
		end
	end
	map:foreach("acl_rule", function(s)
		if s.node == t then
			map:set(s[".name"], "node", "default")
		end
	end)
	map:foreach("nodes", function(s)
		local sname = s[".name"]
		remove_from_list(s, "urltest_node")
		remove_from_list(s, "balancing_node")
		if s.fallback_node == t then
			map:del(sname, "fallback_node")
		end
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
o.default = 1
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
o_socks.write = function(self, section, value)
	if value == "default" then
		m:set(section, "enable_autoswitch", "0")
	end
	return ListValue.write(self, section, value)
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
	local core_supports_mixed = (ntype == "sing-box" or ntype == "xray" or (ntype == "socks" and (has_singbox or has_xray)) or (ntype == "" and (has_singbox or has_xray)))
	local is_mixed = core_supports_mixed and ((m:get(n, "mixed") or "1") ~= "0" or ntype == "xray")
	local proto_lbl = is_mixed and "Mixed (SOCKS5+HTTP)" or "SOCKS5"
	local auth_user = api.trim(tostring(m:get(n, "username") or ""))
	local auth_pass = tostring(m:get(n, "password") or "")
	local has_auth = (m:get(n, "enable_auth") == "1" and auth_user ~= "" and auth_pass ~= "")
	local auth_attr = has_auth and xml.pcdata(api.UrlEncode(auth_user) .. ":" .. api.UrlEncode(auth_pass)) or ""
	local is_local_only = (bind_addr == "127.0.0.1") and "1" or "0"
	local copy_tip = xml.pcdata(translate("Click to copy proxy URL"))
	local lines = {
		string.format('<span class="_socks"></span> %s: <code class="pw-copy-proxy" data-scheme="socks5" data-port="%s" data-local="%s" data-auth="%s" title="%s" onclick="window.pwCopyProxyAddr && window.pwCopyProxyAddr(this)">%s:%s</code>',
			proto_lbl, xml.pcdata(socks_port), is_local_only, auth_attr, copy_tip, xml.pcdata(bind_addr), xml.pcdata(socks_port))
	}
	if http_port > 0 then
		lines[#lines + 1] = string.format('<span class="_http"></span> HTTP: <code class="pw-copy-proxy" data-scheme="http" data-port="%d" data-local="%s" data-auth="%s" title="%s" onclick="window.pwCopyProxyAddr && window.pwCopyProxyAddr(this)">%s:%d</code>',
			http_port, is_local_only, auth_attr, copy_tip, xml.pcdata(bind_addr), http_port)
	end
	if has_auth then
		lines[#lines + 1] = string.format(
			'<span class="pw-pill pw-pill-green" style="margin-top:2px;">%s: %s</span>',
			xml.pcdata(translate("Auth")), xml.pcdata(auth_user))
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
						eff_def = require("luci.passwall.util_simple_shunt").get_effective_default_node(g_sec) or ""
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
				xml.pcdata(translate("Current Node")), xml.pcdata(eff_lbl))
		end
	elseif is_active == "1" and run_node and run_node ~= "" and (run_node ~= cfg_node or m:get(n, "enable_autoswitch") == "1") then
		local rn_sec = m:get(run_node)
		if rn_sec then
			local rmk = rn_sec.remarks or api.get_node_remarks(rn_sec) or run_node
			lines[#lines + 1] = string.format(
				'<span class="pw-pill pw-pill-blue" style="margin-top:2px;">%s: %s</span>',
				xml.pcdata(translate("Current Node")), xml.pcdata(rmk))
		end
	elseif m:get(n, "enable_autoswitch") == "1" then
		lines[#lines + 1] = string.format(
			'<span class="pw-pill pw-pill-slate" style="margin-top:2px;font-weight:500;">%s</span>',
			xml.pcdata(translate("Auto Switch")))
	end
	return string.format('<div class="_socks_status" socks_id="%s" data-active="%s" data-has-log="%s">%s</div>',
		xml.pcdata(n), is_active, has_log, table.concat(lines, "<br />"))
end

for _, v in pairs(nodes_table) do
	local allow_when_empty = (v.protocol == "_shunt")
	if #normal_list > 0 or #iface_list > 0 or allow_when_empty then
		if v.type == "Socks" then
			if has_singbox or has_xray then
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
	active_acl_count = active_acl_count,
	active_socks_count = active_socks_count,
})
m:appendTemplate("/cbi/sortable", {sectiontype = s_acl.sectiontype})
m:appendTemplate("/cbi/sortable", {sectiontype = s2.sectiontype})

return api.return_map(m)
