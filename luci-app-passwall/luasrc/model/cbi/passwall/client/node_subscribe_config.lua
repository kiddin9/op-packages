local api = require "luci.passwall.api"
api.set_default_cbi()

m = Map()
m.redirect = api.url("node_list") .. "?tab=subscribe"

if not arg[1] or not m:get(arg[1]) then
	luci.http.redirect(m.redirect)
	return m
end

local has_singbox = api.finded_com("sing-box")
local has_xray = api.finded_com("xray")
local has_hysteria2 = api.finded_com("hysteria")
local xray_version = api.get_app_version("xray")
local xray_has_hy2 = has_xray and api.compare_versions(xray_version, ">=", "26.1.13")
local multi_core = (has_singbox and has_xray) or ((has_singbox or has_xray) and has_hysteria2)
local has_hy2_any = has_singbox or xray_has_hy2 or has_hysteria2

local function has_nonempty_list(val)
	if type(val) == "table" then
		for _, item in ipairs(val) do
			if api.trim(tostring(item or "")) ~= "" then return true end
		end
		return false
	elseif type(val) == "string" then
		return api.trim(val) ~= ""
	end
	return false
end

local function compute_filter_mode(discard_val, keep_val)
	local has_d = has_nonempty_list(discard_val)
	local has_k = has_nonempty_list(keep_val)
	if has_d and has_k then
		return "3"
	elseif has_d then
		return "1"
	elseif has_k then
		return "2"
	end
	return "0"
end

local function detect_sub_core_pref(map_obj, sec_id)
	local pref = map_obj:get(sec_id, "default_core_type")
	if pref and pref ~= "" then return pref end
	local s_t = map_obj:get(sec_id, "ss_type") or "global"
	local v_t = map_obj:get(sec_id, "vless_type") or "global"
	if s_t ~= "global" and s_t == v_t then
		return s_t
	end
	return "global"
end

local function sync_sub_core_fields(map_obj, sec_id, core_val)
	core_val = (core_val and core_val ~= "") and core_val or "global"
	local fields = { "ss_type", "trojan_type", "vmess_type", "vless_type", "other_type" }
	for _, f in ipairs(fields) do
		map_obj:set(sec_id, f, core_val)
	end
	if core_val == "sing-box" and has_singbox then
		map_obj:set(sec_id, "hysteria2_type", "sing-box")
	elseif core_val == "xray" and xray_has_hy2 then
		map_obj:set(sec_id, "hysteria2_type", "xray")
	else
		map_obj:set(sec_id, "hysteria2_type", "global")
	end
end

m:appendTemplate("/cbi/nodes_listvalue_com")

local nodes_table = {}
for _, e in ipairs(api.get_valid_nodes()) do
	if e.node_type == "normal" then
		nodes_table[#nodes_table + 1] = {
			id = e[".name"],
			remark = e["remark"],
			type = e["type"],
			add_mode = e["add_mode"],
			chain_proxy = e["chain_proxy"],
			group = e["group"]
		}
	end
end

s = m:section(NamedSection, arg[1])
s.addremove = false
s.dynamic = false

-- [[ Primary Subscription Fields ]] --
o = s:option(Value, "remark", translate("Subscribe Remark"))
o.rmempty = false
o.validate = function(self, value, section)
	value = api.trim(value)
	if value == "" then
		return nil, translate("Remark cannot be empty.")
	end
	local duplicate = false
	m:foreach("subscribe_list", function(e)
		if e[".name"] ~= section and e["remark"] and e["remark"]:lower() == value:lower() then
			duplicate = true
			return false
		end
	end)
	if duplicate or value:lower() == "default" then
		return nil, translate("This remark already exists, please change a new remark.")
	end
	return value
end
o.write = function(self, section, value)
	local old = m:get(section, self.option) or ""
	if old ~= "" and old ~= value then
		local function rename_encoded_groups(raw)
			if not raw or raw == "" then return nil end
			local gs = ""
			local changed = false
			for g in raw:gmatch("%S+") do
				if api.UrlDecode(g):lower() == old:lower() then
					gs = gs .. " " .. api.UrlEncode(value)
					changed = true
				else
					gs = gs .. " " .. g
				end
			end
			return changed and api.trim(gs) or nil
		end
		m:foreach("nodes", function(e)
			if e["group"] and e["group"]:lower() == old:lower() then
				self.map:set(e[".name"], "group", value)
			end
			if e["protocol"] and (e["protocol"] == "_balancing" or e["protocol"] == "_urltest") and e["node_group"] then
				local gs = rename_encoded_groups(e["node_group"])
				if gs then self.map:set(e[".name"], "node_group", gs) end
			end
		end)
		local fo_ng = rename_encoded_groups(m:get("@global[0]", "failover_node_group"))
		if fo_ng then self.map:set("@global[0]", "failover_node_group", fo_ng) end
		m:foreach("socks", function(sk)
			local s_ng = rename_encoded_groups(sk["backup_node_group"])
			if s_ng then self.map:set(sk[".name"], "backup_node_group", s_ng) end
		end)
	end
	return Value.write(self, section, value)
end

o = s:option(TextValue, "url", translate("Subscribe URL"))
o.rows = 4
o.rmempty = false
o.validate = function(self, value)
	if not value or value == "" then
		return nil, translate("URL cannot be empty.")
	end
	return value:gsub("%s+", ""):gsub("%z", "")
end

o = s:option(DummyValue, "_quick_sub_now", translate("Quick Action"))
o.rawhtml = true
o.cfgvalue = function(self, section)
	local xml = require "luci.xml"
	local last_ts = tonumber(self.map:get(section, "last_update"))
	local last_st = tostring(self.map:get(section, "last_status") or "")
	local st_badge
	if last_ts and last_ts > 0 then
		local is_fail = (last_st == "fail")
		local full_t = os.date("%Y-%m-%d %H:%M:%S", last_ts)
		local st_desc = is_fail and translate("Fetch failed")
			or ((last_st == "unchanged") and translate("Nodes unchanged") or translate("Updated successfully"))
		local cls = is_fail and "pw-subcfg-last is-fail" or "pw-subcfg-last"
		st_badge = string.format('<span class="%s">%s: %s (%s)</span>',
			cls, xml.pcdata(translate("Last Update")), xml.pcdata(full_t), xml.pcdata(st_desc))
	else
		st_badge = string.format('<span class="pw-subcfg-last is-muted">%s: %s</span>',
			xml.pcdata(translate("Last Update")), xml.pcdata(translate("Never updated")))
	end
	return string.format([[
		<style>
			.pw-subcfg-last { display:inline-block; margin-left:8px; padding:2px 9px; border-radius:999px; font-size:12px; background:rgba(22,163,74,0.12); color:#15803d; vertical-align:middle; }
			.pw-subcfg-last.is-fail { background:rgba(239,68,68,0.13); color:#dc2626; font-weight:600; }
			.pw-subcfg-last.is-muted { background:rgba(100,116,139,0.13); color:#64748b; }
			html[data-darkmode="true"] .pw-subcfg-last { background:rgba(74,222,128,0.18); color:#4ade80; }
			html[data-darkmode="true"] .pw-subcfg-last.is-fail { background:rgba(248,113,113,0.22); color:#f87171; }
			html[data-darkmode="true"] .pw-subcfg-last.is-muted { background:rgba(148,163,184,0.18); color:#cbd5e1; }
		</style>
		<div style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;">
			<input type="button" class="btn cbi-button cbi-button-apply" onclick="ManualSubscribe('%s', this)" value="%s" />
			%s
		</div>
		<div style="margin-top:4px;font-size:12px;opacity:0.75;">%s</div>
	]], section, translate("Save & Subscribe Now"), st_badge, translate("Directly save Remark & URL above and fetch subscription nodes immediately."))
end

o = s:option(ListValue, "update_week_mode", translate("Auto Update Mode"))
o:value("", translate("Disable"))
o:value("7", translate("Daily (Recommended)"))
o:value("1", translate("Weekly (Every Monday)"))
o:value("8", translate("Fixed Interval"))
o.default = "7"
o.forcewrite = true
o.cfgvalue = function(self, section)
	local v = self.map:get(section, self.option)
	if v == nil then return "" end
	v = tostring(v)
	if v == "0" or v == "2" or v == "3" or v == "4" or v == "5" or v == "6" then
		return "1"
	end
	return v
end

o = s:option(Value, "update_time_mode", translate("Update Time"),
	translate("Recommended 03:00–05:30 off-peak sync; skips proxy reload automatically when nodes are unchanged."))
o:value("04:30", "04:30 (" .. translate("Recommended") .. ")")
o:value("03:30", "03:30")
o:value("05:30", "05:30")
o:value("06:30", "06:30")
o:value("07:30", "07:30")
o:value("12:30", "12:30")
o:value("23:30", "23:30")
o.default = "04:30"
o.placeholder = "04:30"
o.datatype = "timehhmm"
o.forcewrite = true
o:depends("update_week_mode", "7")
o:depends("update_week_mode", "1")
o.cfgvalue = function(self, section)
	local v = api.trim(tostring(self.map:get(section, self.option) or ""))
	if v == "" or v == "0:00" or v == "00:00" then
		return "04:30"
	end
	return v
end

o = s:option(ListValue, "update_interval_mode", translate("Update Interval"))
o:value("3", translate("Every 3 hours"))
o:value("6", translate("Every 6 hours"))
o:value("12", translate("Every 12 hours"))
o.default = "12"
o.forcewrite = true
o:depends("update_week_mode", "8")
o.cfgvalue = function(self, section)
	local n = tonumber(self.map:get(section, self.option))
	if not n then return "12" end
	if n <= 4 then return "3" end
	return (n <= 8) and "6" or "12"
end

o = s:option(Flag, "boot_update", translate("Update Once on Boot"), translate("Updates the subscription the first time PassWall runs automatically after each system boot."))
o.default = "0"
o.rmempty = false

o = s:option(ListValue, "_sub_filter_scope", translate("Keyword Filter"))
o.default = "global"
o:value("global", translate("Use global config"))
o:value("custom", translate("Custom Filter for This Subscription"))
o.cfgvalue = function(self, section)
	local fm = m:get(section, "filter_keyword_mode") or "5"
	return (fm == "5" or fm == "") and "global" or "custom"
end
o.write = function(self, section, value)
	if value ~= self:cfgvalue(section) then self.map.changed = true end
end
o.remove = function() end

o = s:option(DynamicList, "filter_discard_list", translate("Exclude Node Keywords"))
o:depends("_sub_filter_scope", "custom")

o = s:option(DynamicList, "filter_keep_list", translate("Keep Only Keywords (Whitelist)"))
o:depends("_sub_filter_scope", "custom")

if multi_core then
	o = s:option(ListValue, "default_core_type", translate("Default Core Preference"))
	o.default = "global"
	o:value("global", translate("Use global config"))
	if has_singbox then
		o:value("sing-box", "Sing-Box")
	end
	if has_xray then
		o:value("xray", "Xray")
	end
	o.cfgvalue = function(self, section)
		return detect_sub_core_pref(m, section)
	end
	o.write = function(self, section, value)
		sync_sub_core_fields(m, section, value)
		m:set(section, self.option, value)
	end
end

-- [[ Collapsible Advanced Subscription Options ]] --
local adv_fields = {
	"access_mode", "user_agent", "domain_resolver", "domain_resolver_dns",
	"domain_resolver_dns_https", "domain_strategy", "allowInsecure",
	"chain_proxy", "preproxy_node", "to_node", "outbound_iface"
}
if has_hy2_any then
	adv_fields[#adv_fields + 1] = "hysteria_up_mbps"
	adv_fields[#adv_fields + 1] = "hysteria_down_mbps"
end
local adv_fields_js = '["' .. table.concat(adv_fields, '","') .. '"]'

o = s:option(DummyValue, "_sub_adv_collapse", translate("Advanced Options"))
o.rawhtml = true
o.cfgvalue = function(self, section)
	local has_custom_adv = ((m:get(section, "chain_proxy") or "") ~= "")
		or ((m:get(section, "access_mode") or "") ~= "")
		or ((m:get(section, "domain_resolver") or "") ~= "")
		or ((m:get(section, "allowInsecure") or "0") == "1")
	return string.format([[
		<button type="button" class="pw-collapse-btn" id="pw_btn_sub_cfg_adv"
			onclick='window.pwToggleCollapsible("pw_btn_sub_cfg_adv", %s)'
			data-show-text="%s" data-hide-text="%s">%s ▾</button>
		<div class="cbi-value-description">%s</div>
		<script type="text/javascript">
			document.addEventListener("DOMContentLoaded", function() {
				if (window.pwInitCollapsibleGroup) {
					window.pwInitCollapsibleGroup("pw_btn_sub_cfg_adv", %s, %s);
				}
			});
		</script>
	]],
	adv_fields_js,
	translate("Show Advanced Connection & Chain Options"),
	translate("Hide Advanced Connection & Chain Options"),
	translate("Show Advanced Connection & Chain Options"),
	translate("Configure subscription fetch proxy/UA, node DNS resolver, TLS certificate verification, Hysteria2 bandwidth, or chain pre-proxy."),
	adv_fields_js,
	has_custom_adv and "false" or "true")
end

o = s:option(ListValue, "access_mode", translate("Subscribe URL Access Method"))
o.default = ""
o:value("", translate("Auto"))
o:value("direct", translate("Direct Connection"))
o:value("proxy", translate("Proxy"))

o = s:option(Value, "user_agent", translate("User-Agent"))
o.default = "passwall"
o:value("passwall", "PassWall")
o:value("v2rayN/9.99", "v2rayN")
o:value("clash-verge/v2.2.3", "Clash Verge")
o:value("clash.meta/v9.99.99", "Clash.Meta")
o:value("sing-box 1.14.8", "sing-box")
o:value("Shadowrocket/9999 CFNetwork/3896.100.1.2.1 Darwin/27.0.0 iPhone19,7", "Shadowrocket")
o:value("Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36 Edg/122.0.0.0", "Edge for Linux")
o:value("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36 Edg/122.0.0.0", "Edge for Windows")

o = s:option(ListValue, "domain_resolver", translate("Domain DNS Resolve"))
o.description = translate("If the node address is a domain name, this DNS will be used for resolution.") .. "<br>" ..
		translate("Supports only Xray or Sing-box node types.")
o.default = ""
o:value("disable", translate("Disable"))
o:value("", translate("Auto"))
o:value("tcp", "TCP")
o:value("udp", "UDP")
o:value("https", "DoH")

o = s:option(Value, "domain_resolver_dns", "DNS")
o.datatype = "or(ipaddr,ipaddrport)"
o:value("114.114.114.114")
o:value("223.5.5.5:53")
o.default = o.keylist[1]
o:depends({ domain_resolver = "tcp" })
o:depends({ domain_resolver = "udp" })

o = s:option(Value, "domain_resolver_dns_https", "DNS")
o:value("https://120.53.53.53/dns-query", "DNSPod")
o:value("https://223.5.5.5/dns-query", "AliDNS")
o.default = o.keylist[1]
o:depends({ domain_resolver = "https" })

o = s:option(ListValue, "domain_strategy", translate("Domain Strategy"), translate("If is domain name, The requested domain name will be resolved to IP before connect."))
o.default = ""
o:value("", translate("Auto"))
o:value("UseIPv4v6", translate("Prefer IPv4"))
o:value("UseIPv6v4", translate("Prefer IPv6"))
o:value("UseIPv4", translate("IPv4 Only"))
o:value("UseIPv6", translate("IPv6 Only"))

o = s:option(Flag, "allowInsecure", translate("allowInsecure"))
o.default = "0"
o.rmempty = false
o.description = translate("Whether unsafe connections are allowed. When checked, Certificate validation will be skipped.")

if has_hy2_any then
	o = s:option(Value, "hysteria_up_mbps", "Hy/Hy2 " .. translate("Max upload Mbps"))
	o.datatype = "uinteger"

	o = s:option(Value, "hysteria_down_mbps", "Hy/Hy2 " .. translate("Max download Mbps"))
	o.datatype = "uinteger"
end

o = s:option(ListValue, "chain_proxy", translate("Chain Proxy"))
o:value("", translate("Close(Not use)"))
o:value("1", translate("Preproxy Node"))
o:value("2", translate("Landing Node"))
o:value("3", translate("Outbound Interface"))

local descrStr = "Chained proxy works only with Xray or Sing-box nodes.<br>"
descrStr = descrStr .. "You can only use manual or imported nodes as chained nodes."
descrStr = translate(descrStr) .. "<br>" .. translate("Only support a layer of proxy.")

o1 = s:option(ListValue, "preproxy_node", translate("Preproxy Node"))
o1:depends({ ["chain_proxy"] = "1" })
o1.description = descrStr
o1.template = m:template_path("/cbi/nodes_listvalue")
o1.group = {}

o2 = s:option(ListValue, "to_node", translate("Landing Node"))
o2:depends({ ["chain_proxy"] = "2" })
o2.description = descrStr
o2.template = m:template_path("/cbi/nodes_listvalue")
o2.group = {}

o3 = s:option(Value, "outbound_iface", translate("Outbound Interface"))
o3:depends({ ["chain_proxy"] = "3" })
o3:value("", translate("All"))
local iface = api.get_network_devices()
for _, d in ipairs(iface) do
	o3:value(d.name, d.label)
end

for _, v in pairs(nodes_table) do
	if (v.type == "Xray" or v.type == "sing-box") and (not v.chain_proxy or v.chain_proxy == "") and v.add_mode ~= "2" then
		o1:value(v.id, v.remark)
		o1.group[#o1.group+1] = (v.group and v.group ~= "") and v.group or translate("default")
		o2:value(v.id, v.remark)
		o2.group[#o2.group+1] = (v.group and v.group ~= "") and v.group or translate("default")
	end
end

function m.on_before_save(self)
	self:del(arg[1], "md5")
	local scope_f = s.fields["_sub_filter_scope"]
	local scope_val = scope_f and scope_f:formvalue(arg[1]) or "global"
	if scope_val == "global" then
		self:set(arg[1], "filter_keyword_mode", "5")
	else
		local d_val = self:get(arg[1], "filter_discard_list")
		local k_val = self:get(arg[1], "filter_keep_list")
		self:set(arg[1], "filter_keyword_mode", compute_filter_mode(d_val, k_val))
	end
end

m:appendTemplate("/node_subscribe/js")

return api.return_map(m)
