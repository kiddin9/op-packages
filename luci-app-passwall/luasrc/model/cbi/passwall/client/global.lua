api = require "luci.passwall.api"
datatypes = api.datatypes
local fs = api.fs
has_singbox = api.finded_com("sing-box")
has_xray = api.finded_com("xray")
local has_gfwlist = fs.access("/usr/share/passwall/rules/gfwlist")
local has_chnlist = fs.access("/usr/share/passwall/rules/chnlist")
local has_chnroute = fs.access("/usr/share/passwall/rules/chnroute")

api.set_default_cbi()

m = Map()

m:appendTemplate("/cbi/nodes_listvalue_com")

local nodes_table = {}
for _, e in ipairs(api.get_valid_nodes()) do
	nodes_table[#nodes_table + 1] = e
end

local normal_list = {}
local shunt_list = {}
local iface_list = {}
for _, v in pairs(nodes_table) do
	if v.node_type == "normal" then
		normal_list[#normal_list + 1] = v
	end
	if v.protocol and v.protocol == "_shunt" then
		shunt_list[#shunt_list + 1] = v
	end
	if v.protocol and v.protocol == "_iface" then
		iface_list[#iface_list + 1] = v
	end
end

local socks_list = {}
if has_singbox or has_xray then
	m:foreach("socks", function(s)
		if s.enabled == "1" and s.node then
			socks_list[#socks_list + 1] = {
				id = s[".name"],
				remark = translate("Socks Config") .. " " .. string.format("[%s %s]", s.port, translate("Port")),
				group = "Socks"
			}
		end
	end)
end

local function resolve_effective_dns_mode(map_obj, sec, node_id)
	if node_id and node_id ~= "" and map_obj:get(node_id, "protocol") == "_shunt" then
		return (map_obj:get(node_id, "type") == "Xray" and has_xray) and "xray" or (has_singbox and "sing-box" or "xray")
	end
	local cur_dm = map_obj:get(sec, "dns_mode") or ""
	if cur_dm == "tcp" or cur_dm == "udp" then
		return cur_dm
	end
	if map_obj:get(sec, "dns_mode_auto") == "0" then
		if cur_dm == "xray" and has_xray then
			return "xray"
		elseif cur_dm == "sing-box" and has_singbox then
			return "sing-box"
		end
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

local doh_validate = function(self, value, t)
	if value ~= "" then
		value = api.trim(value):gsub("%s+", "")
		local flag = 0
		if value:find("[;'\"`$\\&|<>()]") then
			flag = 1
		end
		local util = require "luci.util"
		local val = util.split(value, ",")
		local url = val[1]
		if not url or not url:match("^https://[^/]+") then
			flag = 1
		end
		val[1] = nil
		for i = 1, #val do
			local v = val[i]
			if v then
				if not datatypes.ipmask4(v) and not datatypes.ipmask6(v) then
					flag = 1
				end
			end
		end
		if flag == 0 then
			return value
		end
	end
	return nil, translatef("%s request address", "DoH") .. " " .. translate("Format must be:") .. " URL,IP"
end

local OVERSEAS_REMOTE_DNS = {
	["1.1.1.1"] = true, ["1.1.1.2"] = true, ["8.8.8.8"] = true, ["8.8.4.4"] = true,
	["9.9.9.9"] = true, ["149.112.112.112"] = true, ["208.67.220.220"] = true, ["208.67.222.222"] = true,
}
local DOMESTIC_DNS_IPS = {
	["223.5.5.5"] = true, ["223.6.6.6"] = true, ["119.29.29.29"] = true, ["119.28.28.28"] = true,
	["114.114.114.114"] = true, ["114.114.115.115"] = true, ["180.184.1.1"] = true, ["180.184.2.2"] = true,
}
local function is_overseas_doh(u)
	u = (u or ""):lower()
	return u == "" or u:find("1%.1%.1%.") ~= nil or u:find("cloudflare%-dns") ~= nil
		or u:find("8%.8%.") ~= nil or u:find("dns%.google") ~= nil
		or u:find("9%.9%.9%.9") ~= nil or u:find("149%.112%.") ~= nil
		or u:find("208%.67%.") ~= nil or u:find("adguard") ~= nil or u:find("libredns") ~= nil
end
local function is_domestic_doh(u)
	u = (u or ""):lower()
	return u:find("223%.5%.5%.5") ~= nil or u:find("223%.6%.6%.6") ~= nil or u:find("alidns") ~= nil
		or u:find("1%.12%.12%.12") ~= nil or u:find("120%.53%.53%.53") ~= nil or u:find("doh%.pub") ~= nil
end

local prev_network_mode = api.is_returnhome_mode() and "returnhome" or "outbound"

function m.on_before_save(self)
	local gsec = "@global[0]"
	local nm = self:get(gsec, "network_mode") or "outbound"
	local cur_dm = self:get(gsec, "dns_mode") or ""
	local auto_on = (self:get(gsec, "dns_mode_auto") ~= "0") and cur_dm ~= "tcp" and cur_dm ~= "udp"
	local nid = self:get(gsec, "node") or ""
	local is_shunt = (nid ~= "" and self:get(nid, "protocol") == "_shunt")

	-- Synchronize DNS direction & routing defaults automatically when scenario flips
	if nm == "returnhome" then
		if not is_shunt then
			self:set(gsec, "use_direct_list", "1")
			self:set(gsec, "use_proxy_list", "1")
			self:set(gsec, "use_block_list", "1")
			self:set(gsec, "use_gfw_list", "0")
			if prev_network_mode ~= "returnhome" then
				local rhp_f = s and s.fields and s.fields["_returnhome_preset"]
				local rhp_v = rhp_f and rhp_f:formvalue(gsec) or nil
				if rhp_v == "returnhome_global" or not (has_chnlist or has_chnroute) then
					self:set(gsec, "chn_list", "0")
					self:set(gsec, "tcp_proxy_mode", "proxy")
					self:set(gsec, "udp_proxy_mode", "proxy")
				else
					self:set(gsec, "chn_list", "proxy")
					self:set(gsec, "tcp_proxy_mode", "disable")
					self:set(gsec, "udp_proxy_mode", "disable")
				end
			end
		end
		local r_dns = (self:get(gsec, "remote_dns") or "1.1.1.1"):match("^([^:#]+)")
		if not r_dns or OVERSEAS_REMOTE_DNS[r_dns] then
			self:set(gsec, "remote_dns", "223.5.5.5")
		end
		local r_doh = self:get(gsec, "remote_dns_doh") or ""
		if is_overseas_doh(r_doh) then
			self:set(gsec, "remote_dns_doh", "https://223.5.5.5/dns-query")
		end
		local d_dns = (self:get(gsec, "direct_dns") or ""):match("^([^:#]+)")
		if d_dns and DOMESTIC_DNS_IPS[d_dns] then
			self:set(gsec, "direct_dns", "1.1.1.1")
		end
		local d_doh = self:get(gsec, "direct_dns_doh") or ""
		if is_domestic_doh(d_doh) then
			self:set(gsec, "direct_dns_doh", "https://1.1.1.1/dns-query")
		end
		if prev_network_mode ~= "returnhome" then
			pcall(function()
				require("luci.passwall.util_simple_shunt").sync_presets_for_scenario("returnhome", false)
			end)
			self:set(gsec, "flush_set", "1")
		end
	elseif prev_network_mode == "returnhome" then
		if not is_shunt then
			local obp_f = s and s.fields and s.fields["_proxy_preset"]
			local obp_v = obp_f and obp_f:formvalue(gsec) or nil
			self:set(gsec, "use_direct_list", "1")
			self:set(gsec, "use_proxy_list", "1")
			self:set(gsec, "use_block_list", "1")
			if obp_v == "gfwlist" and has_gfwlist then
				self:set(gsec, "use_gfw_list", "1")
				self:set(gsec, "chn_list", "0")
				self:set(gsec, "tcp_proxy_mode", "disable")
				self:set(gsec, "udp_proxy_mode", "disable")
			elseif obp_v == "global" or not (has_chnlist or has_chnroute) then
				self:set(gsec, "use_gfw_list", "0")
				self:set(gsec, "chn_list", "0")
				self:set(gsec, "tcp_proxy_mode", "proxy")
				self:set(gsec, "udp_proxy_mode", "proxy")
			else
				self:set(gsec, "use_gfw_list", "0")
				self:set(gsec, "chn_list", "direct")
				self:set(gsec, "tcp_proxy_mode", "proxy")
				self:set(gsec, "udp_proxy_mode", "proxy")
			end
		end
		local r_dns = (self:get(gsec, "remote_dns") or ""):match("^([^:#]+)")
		if r_dns and DOMESTIC_DNS_IPS[r_dns] then
			self:set(gsec, "remote_dns", "1.1.1.1")
		end
		local r_doh = self:get(gsec, "remote_dns_doh") or ""
		if is_domestic_doh(r_doh) then
			self:set(gsec, "remote_dns_doh", "https://1.1.1.1/dns-query")
		end
		local d_dns = (self:get(gsec, "direct_dns") or ""):match("^([^:#]+)")
		if d_dns and OVERSEAS_REMOTE_DNS[d_dns] then
			self:set(gsec, "direct_dns", "223.5.5.5")
		end
		local d_doh = self:get(gsec, "direct_dns_doh") or ""
		if d_doh ~= "" and is_overseas_doh(d_doh) then
			self:set(gsec, "direct_dns_doh", "https://223.5.5.5/dns-query")
		end
		pcall(function()
			require("luci.passwall.util_simple_shunt").sync_presets_for_scenario("outbound", false)
		end)
		self:set(gsec, "flush_set", "1")
	end

	if auto_on or is_shunt then
		local target_dm = resolve_effective_dns_mode(self, gsec, nid)
		if cur_dm ~= target_dm then
			self:set(gsec, "dns_mode", target_dm)
		end
		if target_dm == "xray" then
			local v2m = self:get(gsec, "v2ray_dns_mode") or ""
			if v2m == "" or v2m == "http3" then
				self:set(gsec, "v2ray_dns_mode", "doh")
			elseif v2m == "tls" or v2m == "quic" then
				self:set(gsec, "v2ray_dns_mode", "tcp")
			end
		elseif target_dm == "sing-box" then
			local v2m = self:get(gsec, "v2ray_dns_mode") or ""
			if v2m == "" then
				self:set(gsec, "v2ray_dns_mode", "doh")
			end
		end
	end
end

m:appendTemplate("/global/status")

-- [[ Single-Page Basic Settings (No Sub-Tabs, Clear Visual Grouping) ]]--
s = m:section(NamedSection, "@global[0]", "global")

local function add_divider(key, title, desc, is_first, is_raw_html)
	local d = s:option(DummyValue, key, "")
	d.template = m:template_path("/cbi/section_divider")
	d.divider_title = title
	if is_raw_html then
		d.divider_desc_html = desc or ""
	else
		d.divider_desc = desc or ""
	end
	d.is_first = is_first
	return d
end

local simple_takeover_map = {}
local simple_node_map = {}
for _, v in ipairs(shunt_list) do
	simple_node_map[v.id] = true
	if m:get(v.id, "simple_takeover") ~= "0" then
		simple_takeover_map[v.id] = true
	end
end

local function is_form_simple_takeover(sec)
	local nf = s.fields["node"]
	local nid = (nf and nf:formvalue(sec)) or m:get(sec, "node") or ""
	return simple_takeover_map[nid] == true
end

---- Group 1: Main Switch, Outbound Node & Routing Mode
add_divider("_div_proxy", translate("Proxy & Routing"), translate("Core outbound switch, active node, and traffic shunt mode"), true)

o = s:option(Flag, "enabled", translate("Main switch"))
o.rmempty = false

o = s:option(ListValue, "network_mode", translate("Running Scenario"),
	translate("Automatically adapts built-in 204 probe targets, proxy/direct DNS direction, and routing defaults across the entire plugin."))
o.default = "outbound"
o.rmempty = false
o:value("outbound", translate("Mainland Outbound (Access Overseas Network)"))
o:value("returnhome", translate("Overseas Return-to-China (Unlock Mainland Media & Services)"))
o.cfgvalue = function(self, section)
	local v = m:get(section, self.option)
	if v == "returnhome" or v == "outbound" then
		return v
	end
	return api.is_returnhome_mode() and "returnhome" or "outbound"
end

o = s:option(ListValue, "node", "<a style='color: red'>" .. translate("Proxy Node") .. "</a>")
o.template = m:template_path("/cbi/nodes_listvalue")
o:value("", translate("Close"))
o.group = {""}
if m:get("@global[0]", "failover_enable") == "1" then
	local fo_strat = m:get("@global[0]", "failover_strategy") or "optimal"
	local fo_badge = (fo_strat == "optimal") and translate("Smart Optimal Enabled (Latency Optimal + Auto Failover)") or translate("Smart Optimal Enabled (Primary-Backup Failover)")
	o.description = string.format(
		'<span style="color:#16a34a;font-weight:600;">● %s</span> · <a href="%s" style="font-weight:600;text-decoration:underline;">%s →</a>',
		fo_badge, api.url("failover"), translate("View Status / Configure"))
else
	o.description = string.format(
		'<span style="opacity:0.78;">%s</span> <a href="%s" style="text-decoration:underline;">%s →</a>',
		translate("Need automatic lowest-latency node selection or outage hot-switching?"), api.url("failover"), translate("Configure Smart Optimal"))
end
o.write = function(self, section, value)
	if value and value ~= "" and m:get(value, "protocol") == "_shunt" then
		local cur_gnode = m:get(section, self.option) or ""
		local cur_def = m:get(value, "default_node")
		local need_auto_def = (not cur_def or cur_def == "")
			or (cur_def ~= "_direct" and cur_def ~= "_blackhole" and not m:get(cur_def))
			or (cur_gnode ~= value and m:get(value, "default_node_auto") == "1")
		if need_auto_def then
			local simple_util = require "luci.passwall.util_simple_shunt"
			local pref_def = simple_util.get_first_proxy_node_id(cur_gnode)
			if pref_def then
				m:set(value, "default_node", pref_def)
				m:set(value, "default_node_auto", "1")
			end
		end
	end
	return ListValue.write(self, section, value)
end

local current_node_id = m:get(s.section, "node")
local node_value = s.fields["node"]:formvalue(s.section)
if node_value then
	current_node_id = node_value
end

if (has_singbox or has_xray) and #nodes_table > 0 and #normal_list == 0 and #iface_list == 0 then
	local tips = s:option(DummyValue, "tips", "　")
	tips.rawhtml = true
	tips.cfgvalue = function(t, n)
		return string.format('<a style="color: #d97706; font-weight: 600;" href="#_pw_quickstart_box" onclick="window.pwOpenQuickSetup &amp;&amp; window.pwOpenQuickSetup(); return false;">%s</a>', translate("No proxy nodes yet - click Quick Import above to paste a subscription URL or node link."))
	end
	tips:depends({ node = "", ['!reverse'] = true })
end

-- Hidden dependency trackers (must precede dependent options)
local saved_dns_mode = m:get(s.section, "dns_mode") or ""
local saved_dns_auto = m:get(s.section, "dns_mode_auto")
local is_manual_l4_dns = (saved_dns_mode == "tcp" or saved_dns_mode == "udp")
local is_locked_xray_dns = (saved_dns_auto == "0" and saved_dns_mode == "xray")

if has_singbox or has_xray then
	o = s:option(HideValue, "_node_sel_shunt", "")
	o:depends({ node = "__always__" })
end

o = s:option(HideValue, "_node_sel_simple_takeover", "")
o:depends({ node = "__always__" })

o = s:option(DummyValue, "_simple_mode_tip", translate("Proxy Routing Preset"))
o.rawhtml = true
o.cfgvalue = function()
	local spl_href = api.url("simple_shunt")
	return string.format([[
		<div style="padding:8px 12px;border-radius:8px;border:1px solid rgba(59,130,246,0.35);background:rgba(59,130,246,0.08);font-size:12.5px;line-height:1.55;">
			<b>%s</b>：%s
			<a href="%s" style="margin-left:6px;font-weight:600;text-decoration:underline;white-space:nowrap;">%s →</a>
		</div>
	]],
	translate("Simple Shunt Takeover Active"),
	translate("Current node uses Simple Shunt to manage domestic/overseas traffic and China Direct DNS centrally. External GFW/China list switches are automatically bypassed."),
	spl_href,
	translate("Open Simple Shunt"))
end
o:depends("_node_sel_simple_takeover", "1")

local function detect_proxy_preset(sec)
	local chn = (has_chnlist or has_chnroute) and (m:get(sec, "chn_list") or "direct") or "0"
	local tcp_m = m:get(sec, "tcp_proxy_mode") or "proxy"
	if chn == "0" and tcp_m == "disable" and has_gfwlist then
		return "gfwlist"
	elseif chn == "0" and tcp_m ~= "disable" then
		return "global"
	end
	return (has_chnlist or has_chnroute) and "chnroute" or "global"
end

local function detect_returnhome_preset(sec)
	local chn = (has_chnlist or has_chnroute) and (m:get(sec, "chn_list") or "proxy") or "0"
	local tcp_m = m:get(sec, "tcp_proxy_mode") or "disable"
	if chn == "0" and tcp_m ~= "disable" then
		return "returnhome_global"
	end
	return (has_chnlist or has_chnroute) and "returnhome_chn" or "returnhome_global"
end

o = s:option(ListValue, "_returnhome_preset", translate("Proxy Routing Preset"),
	translate("Mainland China domains and IPs tunnel through your return node with domestic DNS, while overseas local traffic goes direct. For media-only unlock (saving home upload bandwidth), switch Proxy Node to Simple Shunt.")
	.. string.format(' <a href="%s" style="font-weight:600;text-decoration:underline;">%s →</a>', api.url("simple_shunt"), translate("Open Simple Shunt")))
o.default = (has_chnlist or has_chnroute) and "returnhome_chn" or "returnhome_global"
if has_chnlist or has_chnroute then
	o:value("returnhome_chn", translate("Mainland China Only (Recommended)"))
end
o:value("returnhome_global", translate("Global Return-to-China"))
o:depends({ _node_sel_simple_takeover = "", network_mode = "returnhome" })
o.cfgvalue = function(self, section)
	return detect_returnhome_preset(section)
end
o.write = function(self, section, value)
	if is_form_simple_takeover(section) then return end
	local nm_f = s.fields["network_mode"]
	if nm_f and nm_f:formvalue(section) ~= "returnhome" then return end
	local prev_p = self:cfgvalue(section)
	if value ~= prev_p then
		self.map.changed = true
		m:set(section, "flush_set", "1")
	end
	m:set(section, "use_direct_list", "1")
	m:set(section, "use_proxy_list", "1")
	m:set(section, "use_block_list", "1")
	m:set(section, "use_gfw_list", "0")
	if value == "returnhome_global" or not (has_chnlist or has_chnroute) then
		m:set(section, "chn_list", "0")
		m:set(section, "tcp_proxy_mode", "proxy")
		m:set(section, "udp_proxy_mode", "proxy")
	else
		m:set(section, "chn_list", "proxy")
		m:set(section, "tcp_proxy_mode", "disable")
		m:set(section, "udp_proxy_mode", "disable")
	end
end
o.remove = function() end

o = s:option(ListValue, "_proxy_preset", translate("Proxy Routing Preset"),
	translate("Custom Direct / Proxy / Block lists in Rule Manage remain active automatically in all presets.")
	.. string.format(' <a href="%s" style="font-weight:600;text-decoration:underline;">%s →</a>', api.url("rule"), translate("Rule Manage")))
o.default = (has_chnlist or has_chnroute) and "chnroute" or "global"
if has_chnlist or has_chnroute then
	o:value("chnroute", translate("Bypass Mainland China (Recommended)"))
end
if has_gfwlist then
	o:value("gfwlist", translate("GFW List Only"))
end
o:value("global", translate("Global Proxy"))
o:depends({ _node_sel_simple_takeover = "", network_mode = "outbound" })
o.cfgvalue = function(self, section)
	return detect_proxy_preset(section)
end
o.write = function(self, section, value)
	if is_form_simple_takeover(section) then return end
	local nm_f = s.fields["network_mode"]
	if nm_f and nm_f:formvalue(section) == "returnhome" then return end
	local prev_p = self:cfgvalue(section)
	if value ~= prev_p then
		self.map.changed = true
		m:set(section, "flush_set", "1")
	end
	m:set(section, "use_direct_list", "1")
	m:set(section, "use_proxy_list", "1")
	m:set(section, "use_block_list", "1")
	if value == "gfwlist" and has_gfwlist then
		m:set(section, "use_gfw_list", "1")
		m:set(section, "chn_list", "0")
		m:set(section, "tcp_proxy_mode", "disable")
		m:set(section, "udp_proxy_mode", "disable")
	elseif value == "global" or not (has_chnlist or has_chnroute) then
		m:set(section, "use_gfw_list", "0")
		m:set(section, "chn_list", "0")
		m:set(section, "tcp_proxy_mode", "proxy")
		m:set(section, "udp_proxy_mode", "proxy")
	else
		m:set(section, "use_gfw_list", "0")
		m:set(section, "chn_list", "direct")
		m:set(section, "tcp_proxy_mode", "proxy")
		m:set(section, "udp_proxy_mode", "proxy")
	end
end
o.remove = function() end

---- Group 2: Transparent Proxy Scope
add_divider("_div_scope", translate("Transparent Proxy Scope"), translate("Control whether the router itself and LAN client devices use transparent proxy"))

local active_acl_cnt = 0
if m:get("@global[0]", "acl_enable") == "1" then
	m:foreach("acl_rule", function(r)
		if r.enabled == "1" then active_acl_cnt = active_acl_cnt + 1 end
	end)
end
local acl_tip_html
if m:get("@global[0]", "acl_enable") == "1" and active_acl_cnt > 0 then
	acl_tip_html = string.format(
		'<span style="color:#16a34a;font-weight:600;">● %s (%d)</span> · <a style="font-weight:600;text-decoration:underline;" href="%s">%s →</a>',
		translate("Access Control Active"), active_acl_cnt, api.url("other") .. "?tab=acl", translate("Manage Device Policies"))
else
	acl_tip_html = string.format('<a style="font-weight:600;text-decoration:underline;" href="%s">%s →</a>',
		api.url("other") .. "?tab=acl", translate("Want different devices to use different proxy modes/ports/nodes? Please use access control."))
end

if api.get_transparent_proxy_support() then
	o = s:option(Flag, "localhost_proxy", translate("Localhost Proxy"), translate("When selected, localhost can transparent proxy."))
	o.default = "1"
	o.rmempty = false

	o = s:option(Flag, "client_proxy", translate("Client Proxy"),
		translate("When selected, devices in LAN can transparent proxy. Otherwise, it will not be proxy. But you can still use access control to allow the designated device to proxy.")
		.. "<br />" .. acl_tip_html)
	o.default = "1"
	o.rmempty = false
else
	local html = string.format([[<div class="cbi-checkbox"><input class="cbi-input-checkbox" type="checkbox" disabled></div><div class="cbi-value-description"><font color="red">%s</font></div>]], translate("Missing components, transparent proxy is unavailable."))
	o = s:option(DummyValue, "localhost_proxy", translate("Localhost Proxy"))
	o.rawhtml = true
	function o.cfgvalue(self, section)
		return html
	end

	o = s:option(DummyValue, "client_proxy", translate("Client Proxy"), acl_tip_html)
	o.rawhtml = true
	function o.cfgvalue(self, section)
		return html
	end
end

---- Group 3: Primary DNS Resolution (DNS backend auto-follows active node; manual override in Advanced Settings)
local dns_adv_url = api.url("other") .. "?tab=adv"
local dns_engine_desc
if is_manual_l4_dns then
	dns_engine_desc = string.format(
		'<span style="opacity:0.68;">%s · </span><span style="color:#d97706;font-weight:600;">%s: %s</span><span style="opacity:0.68;"> · </span><a href="%s" style="font-weight:600;text-decoration:underline;">%s →</a>',
		translate("Remote anti-pollution DNS and domestic Direct DNS"),
		translate("Filter Mode Locked"),
		translatef("Requery DNS By %s", saved_dns_mode:upper()),
		dns_adv_url, translate("Advanced DNS"))
elseif saved_dns_auto == "0" and (saved_dns_mode == "sing-box" or saved_dns_mode == "xray") then
	dns_engine_desc = string.format(
		'<span style="opacity:0.68;">%s · </span><span style="color:#2563eb;font-weight:600;">%s: %s</span><span style="opacity:0.68;"> · </span><a href="%s" style="font-weight:600;text-decoration:underline;">%s →</a>',
		translate("Remote anti-pollution DNS and domestic Direct DNS"),
		translate("Filter Mode Locked"),
		(saved_dns_mode == "sing-box" and "Sing-Box" or "Xray"),
		dns_adv_url, translate("Advanced DNS"))
else
	dns_engine_desc = string.format(
		'<span style="opacity:0.68;">%s · </span><a href="%s" style="font-weight:600;text-decoration:underline;">%s →</a>',
		translate("Remote anti-pollution DNS and domestic Direct DNS (engine auto-matches active node)"),
		dns_adv_url, translate("Advanced DNS"))
end
add_divider("_div_dns", translate("DNS Resolution"), dns_engine_desc, false, true)

local allow_sb_ext_proto = has_singbox and not is_locked_xray_dns

if has_singbox or has_xray then
	o = s:option(ListValue, "v2ray_dns_mode", translate("Remote DNS") .. " " .. translate("Request protocol"))
	o.default = "doh"
	o:value("doh", "DoH")
	o:value("tcp", "TCP")
	o:value("udp", "UDP")
	if allow_sb_ext_proto then
		o:value("http3", "HTTP3(DoH3)")
		o:value("tls", "TLS(DoT)")
		o:value("quic", "QUIC(DoQ)")
	end
	if is_manual_l4_dns then
		o:depends("_node_sel_shunt", "1")
	end
end

o = s:option(Value, "remote_dns", translate("Remote DNS"))
o.datatype = "or(ipaddr,ipaddrport(1))"
o.default = "1.1.1.1"
o:value("1.1.1.1", "1.1.1.1 (CloudFlare)")
o:value("1.1.1.2", "1.1.1.2 (CloudFlare-Security)")
o:value("8.8.4.4", "8.8.4.4 (Google)")
o:value("8.8.8.8", "8.8.8.8 (Google)")
o:value("9.9.9.9", "9.9.9.9 (Quad9)")
o:value("149.112.112.112", "149.112.112.112 (Quad9)")
o:value("208.67.220.220", "208.67.220.220 (OpenDNS)")
o:value("208.67.222.222", "208.67.222.222 (OpenDNS)")
o:value("223.5.5.5", "223.5.5.5 (AliDNS · CN)")
o:value("119.29.29.29", "119.29.29.29 (DNSPod · CN)")
if has_singbox or has_xray then
	if is_manual_l4_dns then
		o.description = string.format('%s (<a href="%s" style="text-decoration:underline;">%s</a>)',
			translatef("Requery DNS By %s", saved_dns_mode:upper()),
			api.url("other") .. "?tab=adv",
			translate("Other Settings"))
		o:depends({ _node_sel_shunt = "" })
		o:depends({ _node_sel_shunt = "1", v2ray_dns_mode = "tcp" })
		o:depends({ _node_sel_shunt = "1", v2ray_dns_mode = "udp" })
		if allow_sb_ext_proto then
			o:depends({ _node_sel_shunt = "1", v2ray_dns_mode = "tls" })
			o:depends({ _node_sel_shunt = "1", v2ray_dns_mode = "quic" })
		end
	else
		o:depends({ v2ray_dns_mode = "tcp" })
		o:depends({ v2ray_dns_mode = "udp" })
		if allow_sb_ext_proto then
			o:depends({ v2ray_dns_mode = "tls" })
			o:depends({ v2ray_dns_mode = "quic" })
		end
	end
end

if has_singbox or has_xray then
	o = s:option(Value, "remote_dns_doh", translate("Remote DNS DoH"))
	o.description = translate("Format: URL[,IP] (optional IP to map the domain in the URL)")
	o:value("https://1.1.1.1/dns-query", "1.1.1.1 (CloudFlare)")
	o:value("https://cloudflare-dns.com/dns-query,1.1.1.1", "cloudflare-dns.com (CloudFlare)")
	o:value("https://dns.google/dns-query,8.8.8.8", "dns.google (Google)")
	o:value("https://1.1.1.2/dns-query", "1.1.1.2 (CloudFlare-Security)")
	o:value("https://8.8.4.4/dns-query", "8.8.4.4 (Google)")
	o:value("https://8.8.8.8/dns-query", "8.8.8.8 (Google)")
	o:value("https://9.9.9.9/dns-query", "9.9.9.9 (Quad9)")
	o:value("https://149.112.112.112/dns-query", "149.112.112.112 (Quad9)")
	o:value("https://208.67.222.222/dns-query", "208.67.222.222 (OpenDNS)")
	o:value("https://dns.adguard.com/dns-query,94.140.14.14", "94.140.14.14 (AdGuard)")
	o:value("https://doh.libredns.gr/dns-query,116.202.176.26", "116.202.176.26 (LibreDNS)")
	o:value("https://doh.libredns.gr/ads,116.202.176.26", "116.202.176.26 (LibreDNS-NoAds)")
	o:value("https://223.5.5.5/dns-query", "223.5.5.5 (AliDNS · CN)")
	o:value("https://1.12.12.12/dns-query", "1.12.12.12 (DNSPod · CN)")
	o.default = o.keylist[1]
	o.validate = doh_validate
	if is_manual_l4_dns then
		o:depends({ _node_sel_shunt = "1", v2ray_dns_mode = "doh" })
		if allow_sb_ext_proto then
			o:depends({ _node_sel_shunt = "1", v2ray_dns_mode = "http3" })
		end
	else
		o:depends({ v2ray_dns_mode = "doh" })
		if allow_sb_ext_proto then
			o:depends({ v2ray_dns_mode = "http3" })
		end
	end

	if not is_manual_l4_dns then
		local fakedns_desc = translate("Use FakeDNS work in the domain that proxy.")
			.. "<br /><span style='opacity:0.76;'>"
			.. translate("Effective only under single-process native Sing-Box/Xray takeover; automatically falls back to real Remote DNS when Smart Optimal or cross-process proxy is active.")
			.. "</span>"
		o = s:option(Flag, "remote_fakedns", "FakeDNS", fakedns_desc)
		o.default = "0"
		o:depends({ _node_sel_shunt = "" })
	end
end

o = s:option(ListValue, "direct_dns_mode", translate("Direct DNS") .. " " .. translate("Request protocol"))
o:value("", translate("Auto"))
o:value("udp", translatef("Requery DNS By %s", "UDP"))
o:value("tcp", translatef("Requery DNS By %s", "TCP"))
if has_singbox or has_xray then
	o:value("doh", translatef("Requery DNS By %s", "DoH"))
end
if has_singbox then
	o:value("http3", translatef("Requery DNS By %s", "HTTP3(DoH3)"))
end

o = s:option(Value, "direct_dns", translate("Direct DNS"))
o.datatype = "or(ipaddr,ipaddrport(1))"
o.default = "223.5.5.5"
o:value("223.5.5.5")
o:value("223.6.6.6")
o:value("180.184.1.1")
o:value("180.184.2.2")
o:value("114.114.114.114")
o:value("114.114.115.115")
o:value("119.28.28.28")
o:value("1.1.1.1", "1.1.1.1 (CloudFlare)")
o:value("8.8.8.8", "8.8.8.8 (Google)")
o:depends({direct_dns_mode = "udp"})
o:depends({direct_dns_mode = "tcp"})

if has_singbox or has_xray then
	o = s:option(Value, "direct_dns_doh", translate("Direct DNS DoH"))
	o.description = translate("Format: URL[,IP] (optional IP to map the domain in the URL)")
	o:value("https://223.5.5.5/dns-query", "223.5.5.5 (AliDNS)")
	o:value("https://223.6.6.6/dns-query", "223.6.6.6 (AliDNS)")
	o:value("https://dns.alidns.com/dns-query,223.5.5.5", "dns.alidns.com (AliDNS)")
	o:value("https://1.12.12.12/dns-query", "1.12.12.12 (DNSPod)")
	o:value("https://120.53.53.53/dns-query", "120.53.53.53 (DNSPod)")
	o:value("https://doh.pub/dns-query,1.12.12.12", "doh.pub (DNSPod)")
	o:value("https://1.1.1.1/dns-query", "1.1.1.1 (CloudFlare)")
	o:value("https://8.8.8.8/dns-query", "8.8.8.8 (Google)")
	o.default = o.keylist[1]
	o.validate = doh_validate
	o:depends({direct_dns_mode = "doh"})
	o:depends({direct_dns_mode = "http3"})
end

local o_node = s.fields["node"]
for _, v in pairs(socks_list) do
	o_node:value(v.id, v["remark"])
	o_node.group[#o_node.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
end
for _, v in pairs(nodes_table) do
	local allow_when_empty = (v.protocol == "_shunt")
	if #normal_list > 0 or #iface_list > 0 or allow_when_empty then
		if v.protocol and v.protocol == "_shunt" then
			if has_singbox or has_xray then
				o_node:value(v.id, v["remark"])
				o_node.group[#o_node.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")

				if s.fields["_node_sel_shunt"] then
					s.fields["_node_sel_shunt"]:depends({ node = v.id })
				end
				if simple_takeover_map[v.id] then
					s.fields["_node_sel_simple_takeover"]:depends({ node = v.id })
				end
			end
		else
			o_node:value(v.id, v["remark"])
			o_node.group[#o_node.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
		end
	end
end

m:appendTemplate("/global/basic_footer", {
	simple_map_json = api.jsonc.stringify(simple_node_map) or "{}"
})

return api.return_map(m)
