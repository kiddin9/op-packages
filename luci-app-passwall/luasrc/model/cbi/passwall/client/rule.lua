local api = require "luci.passwall.api"
local fs = api.fs
local datatypes = api.datatypes
local has_xray = api.finded_com("xray")
local has_singbox = api.finded_com("sing-box")
local rule_dir = string.format("/etc/%s/rules/", api.appname)

api.set_default_cbi()

m = Map()

local function clean_text(text)
	if not text then return "" end
	local nbsp = string.char(0xC2, 0xA0)
	local fullwidth_space = string.char(0xE3, 0x80, 0x80)
	return text
		:gsub("\t", " ")
		:gsub(nbsp, " ")
		:gsub(fullwidth_space, " ")
		:gsub("^%s+", "")
		:gsub("%s+$", "\n")
		:gsub("\r\n", "\n")
		:gsub("[ \t]*\n[ \t]*", "\n")
end

local function validate_domain_lines(self, value)
	local hosts = {}
	value = clean_text(value)
	string.gsub(value, "[^\r\n]+", function(w) table.insert(hosts, api.trim(w)) end)
	for _, host in ipairs(hosts) do
		if host ~= "" and not host:find("^#") and not host:find("^geosite:") and not host:find("^regexp:") and not host:find("^domain:") and not host:find("^full:") and not host:find("^keyword:") then
			if not datatypes.hostname(host) then
				return nil, host .. " " .. translate("Not valid domain name, please re-enter!")
			end
		end
	end
	return value
end

local function validate_ip_lines(self, value)
	local ipmasks = {}
	value = clean_text(value)
	string.gsub(value, "[^\r\n]+", function(w) table.insert(ipmasks, api.trim(w)) end)
	for _, ipmask in ipairs(ipmasks) do
		if ipmask ~= "" and not ipmask:find("^#") and not ipmask:find("^geoip:") then
			if not (datatypes.ipmask4(ipmask) or datatypes.ipmask6(ipmask)) then
				return nil, ipmask .. " " .. translate("Not valid IP format, please re-enter!")
			end
		end
	end
	return value
end

local function add_rule_file_option(sec, tab, opt_name, file_name, title, desc, rows, validator, placeholder)
	local fpath = rule_dir .. file_name
	local o = sec:taboption(tab, TextValue, opt_name, title, desc)
	o.rows = rows or 7
	o.wrap = "off"
	if placeholder then
		o.placeholder = placeholder
	end
	local function touch_rule_delta(map_obj)
		map_obj.changed = true
		map_obj:set("@global[0]", "flush_set", "1")
		map_obj:set(sec.section, "last_mod", tostring(os.time()))
	end
	o.cfgvalue = function()
		return fs.readfile(fpath) or ""
	end
	o.write = function(self, section, value)
		local normalized = (value or ""):gsub("\r\n", "\n")
		local prev = fs.readfile(fpath) or ""
		if normalized ~= prev then
			fs.writefile(fpath, normalized)
			touch_rule_delta(self.map)
		end
	end
	o.remove = function(self)
		local prev = fs.readfile(fpath) or ""
		if prev ~= "" then
			fs.writefile(fpath, "")
			touch_rule_delta(self.map)
		end
	end
	if validator then
		o.validate = validator
	end
	return o
end

local has_std_shunt = false
m.uci:foreach(m.config, "nodes", function(n)
	if n.protocol == "_shunt" and n.shunt_mode ~= "simple" then
		has_std_shunt = true
		return false
	end
end)
local show_std_shunt_tab = (has_xray or has_singbox) and has_std_shunt

s = m:section(NamedSection, "@global_rules[0]", "global_rules")

s:tab("custom_list", translate("Custom Rule Lists"))
s:tab("lan_list", translate("LAN Direct Subnets"))
s:tab("rule_update", translate("Rule Library & Update"))
s:tab("rule_sources", translate("Rule Source URLs"))
if show_std_shunt_tab then
	s:tab("shunt_rules", translate("Shunt Rule"))
end

-- [[ Tab 1: Custom Direct / Proxy / Block Lists ]] --
local cur_gnode_id = m:get("@global[0]", "node") or ""
local cur_gnode_sec = (cur_gnode_id ~= "") and m:get(cur_gnode_id) or nil
local is_simple_takeover_active = (cur_gnode_sec and cur_gnode_sec.protocol == "_shunt" and cur_gnode_sec.shunt_mode == "simple" and cur_gnode_sec.simple_takeover ~= "0")

if is_simple_takeover_active then
	local spl_url = api.url("simple_shunt") .. ((cur_gnode_id ~= "simpleshunt") and ("?node=" .. api.UrlEncode(cur_gnode_id)) or "")
	local o_notice = s:taboption("custom_list", DummyValue, "_custom_list_scope_tip", "")
	o_notice.template = m:template_path("/cbi/fullwidth_html")
	o_notice.rawhtml = true
	o_notice.cfgvalue = function()
		return string.format([[
			<div style="padding:9px 13px;border-radius:8px;border:1px solid rgba(59,130,246,0.35);background:rgba(59,130,246,0.08);font-size:12.5px;line-height:1.6;">
				<b>%s</b>：%s
				<a href="%s" style="margin-left:6px;font-weight:600;text-decoration:underline;white-space:nowrap;">%s →</a>
			</div>
		]],
		translate("Simple Shunt Takeover Active"),
		translate("Global traffic and domain/IP shunting are currently managed centrally by Simple Shunt. Lists on this tab apply when using a normal proxy node (or when Simple Shunt full takeover is turned off); LAN Direct Subnets always take effect."),
		spl_url,
		translate("Open Simple Shunt"))
	end
else
	local disabled_lists = {}
	if (m:get("@global[0]", "use_direct_list") or "1") ~= "1" then disabled_lists[#disabled_lists + 1] = translate("Direct List") end
	if (m:get("@global[0]", "use_proxy_list") or "1") ~= "1" then disabled_lists[#disabled_lists + 1] = translate("Proxy List") end
	if (m:get("@global[0]", "use_block_list") or "1") ~= "1" then disabled_lists[#disabled_lists + 1] = translate("Block List") end
	if #disabled_lists > 0 then
		local o_warn = s:taboption("custom_list", DummyValue, "_custom_list_disabled_tip", "")
		o_warn.template = m:template_path("/cbi/fullwidth_html")
		o_warn.rawhtml = true
		o_warn.cfgvalue = function()
			return string.format([[
				<div style="padding:9px 13px;border-radius:8px;border:1px solid rgba(245,158,11,0.4);background:rgba(245,158,11,0.09);font-size:12.5px;line-height:1.6;">
					<b style="color:#d97706;">%s</b>：%s (%s)
					<a href="%s" style="margin-left:6px;font-weight:600;text-decoration:underline;white-space:nowrap;">%s →</a>
				</div>
			]],
			translate("Notice"),
			translate("The following custom lists are currently unchecked in Basic Settings:"),
			table.concat(disabled_lists, " / "),
			api.url("settings"),
			translate("Basic Settings"))
		end
	end
end

add_rule_file_option(
	s, "custom_list", "direct_host", "direct_host",
	translate("Direct Domains"),
	translate("One domain per line (supports # comments and geosite: tags). Matched traffic always connects directly."),
	6, validate_domain_lines, "example.cn\ngeosite:cn"
)

add_rule_file_option(
	s, "custom_list", "direct_ip", "direct_ip",
	translate("Direct IPs / CIDRs"),
	translate("One IPv4/IPv6 address or CIDR per line. Matched destination IPs bypass proxy."),
	5, validate_ip_lines, "223.5.5.5\n192.168.2.0/24"
)

add_rule_file_option(
	s, "custom_list", "proxy_host", "proxy_host",
	translate("Proxy Domains"),
	translate("One domain per line (supports # comments and geosite: tags). Matched traffic is routed via proxy."),
	6, validate_domain_lines, "google.com\ngeosite:openai"
)

add_rule_file_option(
	s, "custom_list", "proxy_ip", "proxy_ip",
	translate("Proxy IPs / CIDRs"),
	translate("One IPv4/IPv6 address or CIDR per line. Matched destination IPs are routed via proxy."),
	5, validate_ip_lines, "8.8.8.8\n91.108.4.0/20"
)

add_rule_file_option(
	s, "custom_list", "block_host", "block_host",
	translate("Block Domains"),
	translate("One domain per line. Matched requests are rejected immediately."),
	5, validate_domain_lines, "ads.example.com"
)

add_rule_file_option(
	s, "custom_list", "block_ip", "block_ip",
	translate("Block IPs / CIDRs"),
	translate("One IPv4/IPv6 address or CIDR per line. Matched destination IPs are dropped."),
	5, validate_ip_lines, ""
)

-- [[ Tab 2: LAN Direct Subnets ]] --
local o_lan4 = add_rule_file_option(
	s, "lan_list", "lanlist_ipv4", "lanlist_ipv4",
	"IPv4 " .. translate("Lan IP List"),
	translate("The list is the IPv4 LAN IP list, which represents the direct connection IP of the LAN. If you need the LAN IP in the proxy list, please clear it from the list. Do not modify this list by default."),
	10, function(self, value)
		local ipmasks = {}
		value = clean_text(value)
		string.gsub(value, "[^\r\n]+", function(w) table.insert(ipmasks, api.trim(w)) end)
		for _, ipmask in ipairs(ipmasks) do
			if ipmask ~= "" and not ipmask:find("^#") and not datatypes.ipmask4(ipmask) then
				return nil, ipmask .. " " .. translate("Not valid IPv4 format, please re-enter!")
			end
		end
		return value
	end
)
o_lan4.remove = function() end

local o_lan6 = add_rule_file_option(
	s, "lan_list", "lanlist_ipv6", "lanlist_ipv6",
	"IPv6 " .. translate("Lan IP List"),
	translate("The list is the IPv6 LAN IP list, which represents the direct connection IP of the LAN. If you need the LAN IP in the proxy list, please clear it from the list. Do not modify this list by default."),
	10, function(self, value)
		local ipmasks = {}
		value = clean_text(value)
		string.gsub(value, "[^\r\n]+", function(w) table.insert(ipmasks, api.trim(w)) end)
		for _, ipmask in ipairs(ipmasks) do
			if ipmask ~= "" and not ipmask:find("^#") and not datatypes.ipmask6(ipmask) then
				return nil, ipmask .. " " .. translate("Not valid IPv6 format, please re-enter!")
			end
		end
		return value
	end
)
o_lan6.remove = function() end

-- [[ Tab 3: Rule Library Status & Auto Update ]] --
local flags = { "gfwlist_update", "chnroute_update", "chnroute6_update", "chnlist_update" }
if has_xray then
	flags[#flags + 1] = "geoip_update"
	flags[#flags + 1] = "geosite_update"
end
for _, f in ipairs(flags) do
	o = s:taboption("rule_update", Flag, f)
	o.rmempty = false
end

if is_simple_takeover_active then
	local spl_rs_url = api.url("simple_shunt") .. ((cur_gnode_id ~= "simpleshunt") and ("?node=" .. api.UrlEncode(cur_gnode_id) .. "&tab=params") or "?tab=params")
	local o_ru_tip = s:taboption("rule_update", DummyValue, "_rule_update_simple_tip", "")
	o_ru_tip.template = m:template_path("/cbi/fullwidth_html")
	o_ru_tip.rawhtml = true
	o_ru_tip.cfgvalue = function()
		return string.format([[
			<div style="padding:9px 13px;border-radius:8px;border:1px solid rgba(59,130,246,0.35);background:rgba(59,130,246,0.08);font-size:12.5px;line-height:1.6;">
				<b>%s</b>：%s
				<a href="%s" style="margin-left:6px;font-weight:600;text-decoration:underline;white-space:nowrap;">%s →</a>
			</div>
		]],
		translate("Simple Shunt Rule Sets"),
		translate("Sing-Box Simple Shunt automatically downloads and refreshes .srs rule sets according to Shunt Parameters; the GFW/China lists below are used by normal node presets (and Xray GeoIP/Geosite when Xray is used)."),
		spl_rs_url,
		translate("Shunt Parameters"))
	end
end

o = s:taboption("rule_update", DummyValue, "_rule_version_panel")
o.template = m:template_path("/rule/rule_version")

o = s:taboption("rule_update", ListValue, "update_week_mode", translate("Auto Update Mode"))
o:value("", translate("Disable"))
o:value(8, translate("Loop Mode"))
o:value(7, translate("Every day"))
o:value(1, translate("Every Monday"))
o:value(2, translate("Every Tuesday"))
o:value(3, translate("Every Wednesday"))
o:value(4, translate("Every Thursday"))
o:value(5, translate("Every Friday"))
o:value(6, translate("Every Saturday"))
o:value(0, translate("Every Sunday"))

o = s:taboption("rule_update", Value, "update_time_mode", translate("Update Time"))
for t = 0, 23 do o:value(t .. ":00") end
o.default = "0:00"
o.datatype = "timehhmm"
o:depends("update_week_mode", "0")
o:depends("update_week_mode", "1")
o:depends("update_week_mode", "2")
o:depends("update_week_mode", "3")
o:depends("update_week_mode", "4")
o:depends("update_week_mode", "5")
o:depends("update_week_mode", "6")
o:depends("update_week_mode", "7")

o = s:taboption("rule_update", ListValue, "update_interval_mode", translate("Update Interval(hour)"))
for t = 1, 24 do o:value(t, t .. " " .. translate("hour")) end
o.default = 2
o:depends("update_week_mode", "8")
o.rmempty = true

o = s:taboption("rule_update", Value, "gh_proxy_url", translate("GitHub Proxy"))
o.default = ""
o:value("", translate("Close(Not use)"))
o:value("https://gh-proxy.org")
o:value("https://v4.gh-proxy.org")
o:value("https://cdn.gh-proxy.org")
o:value("https://ghfast.top")

-- [[ Tab 4: Rule Source URLs ]] --
o = s:taboption("rule_sources", DynamicList, "gfwlist_url", translate("GFW domains(gfwlist) Update URL"))
o:value("https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/gfw.txt", "Loyalsoldier/v2ray-rules-dat")
o:value("https://raw.githubusercontent.com/YW5vbnltb3Vz/domain-list-community/release/gfwlist.txt", "v2fly/domain-list-community")
o:value("https://raw.githubusercontent.com/Loukky/gfwlist-by-loukky/HEAD/gfwlist.txt", "Loukky/gfwlist-by-loukky")
o:value("https://raw.githubusercontent.com/gfwlist/gfwlist/HEAD/gfwlist.txt", "gfwlist/gfwlist")
o:value("https://raw.githubusercontent.com/pexcn/daily/gh-pages/gfwlist/gfwlist.txt", "pexcn/gfwlist")
o.default = o.keylist[1]

o = s:taboption("rule_sources", DynamicList, "chnroute_url", translate("China IPs(chnroute) Update URL"))
o:value("https://ispip.clang.cn/all_cn.txt", "Clang.CN")
o:value("https://raw.githubusercontent.com/gaoyifan/china-operator-ip/ip-lists/china.txt", "gaoyifan/china-operator-ip/china")
o:value("https://raw.githubusercontent.com/soffchen/GeoIP2-CN/release/CN-ip-cidr.txt", "soffchen/GeoIP2-CN")
o:value("https://raw.githubusercontent.com/Hackl0us/GeoIP2-CN/release/CN-ip-cidr.txt", "Hackl0us/GeoIP2-CN")
o:value("https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/ChinaMax/ChinaMax_IP_No_IPv6.txt", "ios_rule_script/ChinaMax_IP_No_IPv6")
o:value("https://raw.githubusercontent.com/pexcn/daily/gh-pages/chnroute/chnroute.txt", "pexcn/chnroute")
o.default = o.keylist[1]

o = s:taboption("rule_sources", DynamicList, "chnroute6_url", translate("China IPv6s(chnroute6) Update URL"))
o:value("https://ispip.clang.cn/all_cn_ipv6.txt", "Clang.CN.IPv6")
o:value("https://raw.githubusercontent.com/gaoyifan/china-operator-ip/ip-lists/china6.txt", "gaoyifan/china-operator-ip/china6")
o:value("https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/ChinaMax/ChinaMax_IP.txt", "ios_rule_script/ChinaMax_IP")
o:value("https://raw.githubusercontent.com/pexcn/daily/gh-pages/chnroute/chnroute6.txt", "pexcn/chnroute6")
o.default = o.keylist[1]

o = s:taboption("rule_sources", DynamicList, "chnlist_url", translate("China List(Chnlist) Update URL"))
o:value("https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/china-list.txt", "Loyalsoldier/china-list")
o:value("https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/apple-cn.txt", "Loyalsoldier/apple-cn")
o:value("https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/google-cn.txt", "Loyalsoldier/google-cn")
o:value("https://raw.githubusercontent.com/felixonmars/dnsmasq-china-list/HEAD/accelerated-domains.china.conf", "felixonmars/domains.china")
o:value("https://raw.githubusercontent.com/felixonmars/dnsmasq-china-list/HEAD/apple.china.conf", "felixonmars/apple.china")
o:value("https://raw.githubusercontent.com/felixonmars/dnsmasq-china-list/HEAD/google.china.conf", "felixonmars/google.china")
o:value("https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/ChinaMax/ChinaMax_Domain.txt", "ios_rule_script/ChinaMax_Domain")
o:value("https://raw.githubusercontent.com/pexcn/daily/gh-pages/chinalist/chinalist.txt", "pexcn/chinalist")
o.default = o.keylist[1]

if has_xray then
	o = s:taboption("rule_sources", Value, "geoip_url", translate("GeoIP Update URL"))
	o:value("https://github.com/Loyalsoldier/geoip/releases/latest/download/geoip.dat", "Loyalsoldier/geoip")
	o:value("https://github.com/MetaCubeX/meta-rules-dat/releases/latest/download/geoip.dat", "MetaCubeX/geoip")
	o.default = o.keylist[1]

	o = s:taboption("rule_sources", Value, "geosite_url", translate("Geosite Update URL"))
	o:value("https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat", "Loyalsoldier/geosite")
	o:value("https://github.com/MetaCubeX/meta-rules-dat/releases/latest/download/geosite.dat", "MetaCubeX/geosite")
	o.default = o.keylist[1]

	o = s:taboption("rule_sources", Value, "v2ray_location_asset", translate("Location of Geo rule files"), translate("This variable specifies a directory where geoip.dat and geosite.dat files are."))
	o.default = "/usr/share/v2ray/"
	o.placeholder = "/usr/share/v2ray/"
	o.rmempty = false
end

m.on_before_save = function(self)
	self:set("@global[0]", "flush_set", "1")
end

-- [[ Tab 5 (Optional): Traditional Shunt Rules Table ]] --
if show_std_shunt_tab then
	o = s:taboption("shunt_rules", DummyValue, "_shunt_rules_holder", "")
	o.template = m:template_path("/cbi/tab_holder")

	m:appendTemplate("/rule/shunt_rule_list", { mount_to_tab = "shunt_rules" })

	if luci.http.formvalue("cbi.submit") == "1" then
		local group_order = luci.http.formvaluetable("group.order")
		if group_order then
			for _, v in pairs(group_order) do
				if v and v ~= "" then
					local new_order = {}
					string.gsub(v, "[^ ]+", function(w)
						new_order[#new_order + 1] = w
					end)
					for idx, name in ipairs(new_order) do
						m.uci:reorder(m.config, name, idx - 1)
					end
				end
			end
		end
	end
end

return api.return_map(m)
