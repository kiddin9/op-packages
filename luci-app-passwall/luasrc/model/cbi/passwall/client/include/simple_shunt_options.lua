local m, s, data, add_option = ...

if not data.node or not data.node[".name"] then
	return
end

local api = m.api
local util = require "luci.util"
local simple_util = require "luci.passwall.util_simple_shunt"
local section_id = s.section
local current_node = data.node
local current_node_id = current_node[".name"]
local node_list = data.node_list or api.get_node_list()
local node_save_before = luci.http.formvalue("node_save_before")
local load_shunt = luci.http.formvalue("load_shunt")

if not m._nodes_dynamiclist_com then
	local cbi = require "luci.cbi"
	local dl_com = cbi.Template(m:template_path("/cbi/nodes_dynamiclist_com"))
	dl_com.map = m
	table.insert(m.children, 1, dl_com)
	m._nodes_dynamiclist_com = true
end
if not m._nodes_listvalue_com and section_id == current_node_id then
	m._nodes_listvalue_com = true
end

local groups = {}
m:foreach("simple_shunt_rule", function(r)
	if r.group and r.group ~= "" then
		groups[r.group] = true
	end
end)

local o

-- 1. Primary Beginner-First Controls: Default Outbound & Fallback Nodes
local first_proxy_id = simple_util.get_first_proxy_node_id(node_save_before)
local default_node_fallback = first_proxy_id or "_direct"
local cur_global_node = m:get("@global[0]", "node") or ""
local is_this_active_shunt = (cur_global_node == current_node_id)
local saved_def_node = m:get(current_node_id, "default_node")
local has_valid_saved_def = (saved_def_node and saved_def_node ~= "")
	and (saved_def_node == "_direct" or saved_def_node == "_blackhole" or m:get(saved_def_node) ~= nil)
local use_auto_def = (not has_valid_saved_def)
	or (not is_this_active_shunt and m:get(current_node_id, "default_node_auto") == "1")

local auto_pick_hint = ""
if use_auto_def and first_proxy_id then
	local fp_sec = m:get(first_proxy_id)
	local fp_name = fp_sec and (api.get_node_remarks(fp_sec) or fp_sec.remarks) or first_proxy_id
	auto_pick_hint = "<br><span style='color:#16a34a;font-weight:600;'>" .. translate("Auto-selected primary outbound:") .. " " .. util.pcdata(fp_name) .. "</span>"
end

local def_node = add_option(ListValue, "default_node", translate("Default Outbound"),
	translate("Outbound for traffic not matched by any rule below, and target of 'Use default outbound node'.") .. auto_pick_hint)
def_node.template = m:template_path("/cbi/nodes_listvalue")
def_node.group = { "", "" }
def_node:value("_direct", translate("Direct Connection"))
def_node:value("_blackhole", translate("Blackhole (Block)"))
def_node.default = default_node_fallback
def_node.rmempty = false
def_node.forcewrite = (use_auto_def and first_proxy_id ~= nil)
def_node.cfgvalue = function(self, section)
	if not use_auto_def and has_valid_saved_def then
		return saved_def_node
	end
	return default_node_fallback
end
local orig_def_node_write = def_node.write
def_node.write = function(self, section, value)
	if (node_save_before and node_save_before ~= current_node_id) or load_shunt == "1" then
		return
	end
	if not first_proxy_id and value == "_direct" and not has_valid_saved_def then
		return
	end
	if use_auto_def then
		if value == default_node_fallback and first_proxy_id ~= nil then
			m:set(current_node_id, "default_node_auto", "1")
		else
			m:del(current_node_id, "default_node_auto")
		end
	elseif value ~= saved_def_node then
		m:del(current_node_id, "default_node_auto")
	end
	return orig_def_node_write(self, section, value)
end

local def_fb_desc = translate("Ordered backup nodes when the default outbound is a proxy node.")
if is_this_active_shunt and m:get("@global[0]", "failover_enable") == "1" then
	def_fb_desc = def_fb_desc .. string.format(
		'<br><span style="color:#2563eb;font-weight:600;">● %s</span> <a href="%s" style="font-weight:600;text-decoration:underline;">%s →</a>',
		translate("Global Smart Optimal is currently enabled and manages default-outbound latency selection and failover."),
		api.url("failover"), translate("Open Smart Optimal"))
end
local def_fb = add_option(DynamicList, "default_fallback_nodes", translate("Default Fallback Nodes"), def_fb_desc)
def_fb.template = m:template_path("/cbi/nodes_dynamiclist")
def_fb.group = {}
def_fb.rmempty = true
def_fb.cfgvalue = function(self, section)
	local val = m:get(current_node_id, self.option)
	if type(val) == "string" then
		return api.split(val, " ")
	end
	return val
end
local orig_def_fb_write = def_fb.write
def_fb.write = function(self, section, value)
	if (node_save_before and node_save_before ~= current_node_id) or load_shunt == "1" then return end
	local primary = def_node:formvalue(section) or def_node:cfgvalue(section)
	local arr = type(value) == "table" and value or { value }
	local clean, seen = {}, {}
	for _, x in ipairs(arr) do
		if x and x ~= "" and x ~= primary and not seen[x] then
			seen[x] = true
			clean[#clean + 1] = x
		end
	end
	if #clean == 0 then
		return self:remove(section)
	end
	return orig_def_fb_write(self, section, clean)
end

-- 2. Collapsible Advanced Shunt & Rule Set Options Toggle (only needed when embedded inside node_config)
if data.from ~= "simple_shunt" then
	local adv_toggle = add_option(DummyValue, "_simple_adv_toggle", "　")
	adv_toggle.rawhtml = true
	adv_toggle.write = function() end
	adv_toggle.remove = function() end
	adv_toggle.cfgvalue = function()
		return string.format([[
			<button type="button" id="pw_simple_adv_btn" class="btn cbi-button cbi-button-edit" onclick="window.pwToggleSimpleAdv && window.pwToggleSimpleAdv(this)" data-expand="%s" data-collapse="%s">%s</button>
			<span style="margin-left:8px;font-size:12px;opacity:0.75;">%s</span>
		]],
		translate("Show Advanced Shunt Options"),
		translate("Hide Advanced Shunt Options"),
		translate("Show Advanced Shunt Options"),
		translate("DNS takeover, FakeDNS, health probe, and rule-set source settings (pre-configured for out-of-the-box use)."))
	end
end

local function add_params_divider(key, title, desc, is_first)
	if data.from ~= "simple_shunt" then return end
	local d = s:taboption("params", DummyValue, key, "")
	d.template = m:template_path("/cbi/section_divider")
	d.divider_title = title
	d.divider_desc = desc or ""
	d.is_first = is_first
end

add_params_divider("_div_spl_core", translate("Core & Traffic Takeover"), translate("Shunt engine selection, full traffic/DNS takeover, and domestic Direct DNS"), true)

if data.show_core_type then
	local core_o = add_option(ListValue, "type", translate("Shunt Core"),
		translate("Sing-Box supports automatic remote .srs rule-set caching and native fallback groups; Xray uses local GeoIP/GeoSite files."))
	core_o:value("sing-box", "Sing-Box")
	core_o:value("Xray", "Xray")
	core_o.default = current_node.type or "sing-box"
	core_o.rmempty = false
end

o = add_option(Flag, "simple_takeover", translate("Take over all traffic & DNS"),
	translate("Recommended. Bypass external China/GFW firewall pre-filtering and let the core handle all traffic and DNS strictly according to the Simple Shunt table below."))
o.default = "1"
o.rmempty = false

o = add_option(Flag, "simple_china_dns", translate("Direct DNS for domestic domains"),
	translate("Resolve unmatched mainland China domains (geosite:geolocation-cn / cn) via Direct DNS to preserve local CDN addresses. Explicit shunt rules below take precedence."))
o.default = "1"
o.rmempty = false

if current_node.type == "Xray" then
	o = add_option(ListValue, "domainStrategy", translate("Domain Strategy"))
	o:value("AsIs")
	o:value("IPIfNonMatch")
	o:value("IPOnDemand")
	o.default = "IPIfNonMatch"
	o.description = "<br /><ul><li>" .. translate("'AsIs': Only use domain for routing. Default value.")
		.. "</li><li>" .. translate("'IPIfNonMatch': When no rule matches current domain, resolves it into IP addresses (A or AAAA records) and try all rules again.")
		.. "</li><li>" .. translate("'IPOnDemand': As long as there is a IP-based rule, resolves the domain into IP immediately.")
		.. "</li></ul>"

	o = add_option(ListValue, "domainMatcher", translate("Domain matcher"))
	o:value("hybrid")
	o:value("linear")
end

add_params_divider("_div_spl_probe", translate("FakeDNS & Health Check"), translate("Virtual IP acceleration and ordered backup node probe parameters"), false)

o = add_option(Flag, "fakedns", '<a style="color:#FF8C00">FakeDNS</a>' .. " " .. translate("Main switch"),
	translate("Use FakeDNS work in the domain that proxy.") .. "<br>" ..
	translate("Suitable scenarios for let the node servers get the target domain names."))

o = add_option(Flag, "default_fakedns", translate("Default Outbound FakeDNS"),
	translate("Enable FakeDNS for unmatched traffic routed through a proxy default outbound."))

o = add_option(Value, "health_check_url", translate("Probe URL"),
	translate("Used to check node availability for ordered failover."))
o:value("https://www.gstatic.com/generate_204", "Gstatic")
o:value("https://cp.cloudflare.com/", "Cloudflare")
o:value("https://www.google.com/generate_204", "Google")
o:value("https://www.youtube.com/generate_204", "YouTube")
o:value("https://connect.rom.miui.com/generate_204", "MIUI (CN)")
o:value("https://connectivitycheck.platform.hicloud.com/generate_204", "HiCloud (CN)")
o.default = simple_util.DEFAULT_HEALTH_URL
o.placeholder = simple_util.DEFAULT_HEALTH_URL

o = add_option(Value, "health_check_interval", translate("Probe Interval"),
	translate("Interval between health checks, e.g. 3m or 180s (minimum 10s)."))
o.default = simple_util.DEFAULT_HEALTH_INTERVAL
o.placeholder = simple_util.DEFAULT_HEALTH_INTERVAL

if current_node.type ~= "Xray" then
	o = add_option(Value, "failback_tolerance", translate("Failback Tolerance (ms)"),
		translate("Default 30000 ms keeps the current healthy node in priority order without latency flapping. Lower it (e.g. 50) to automatically switch back when a faster primary recovers."))
	o.datatype = "range(1,30000)"
	o.default = tostring(simple_util.DEFAULT_FAILBACK_TOLERANCE)
	o.placeholder = tostring(simple_util.DEFAULT_FAILBACK_TOLERANCE)

	add_params_divider("_div_spl_rs", translate("Rule Set & Group"), translate("Remote rule-set mirror source, auto-refresh interval, and rule group binding"), false)

	o = add_option(Value, "ruleset_url_base", translate("Rule Set Source"),
		translate("Source used to resolve built-in rule set identifiers from MetaCubeX/meta-rules-dat."))
	for _, b in ipairs(simple_util.RULESET_URL_BASES) do
		o:value(b.key, translate(b.label))
	end
	o.default = simple_util.DEFAULT_RULESET_BASE
	o.rmempty = false

	o = add_option(Value, "ruleset_update_interval", translate("Rule Set Update Interval"),
		translate("Refresh interval for remote rule sets, e.g. 1d or 12h."))
	o.default = simple_util.DEFAULT_UPDATE_INTERVAL
	o.placeholder = simple_util.DEFAULT_UPDATE_INTERVAL
end

if current_node.type == "Xray" then
	add_params_divider("_div_spl_rs", translate("Rule Group"), translate("Bind this Simple Shunt node to a specific rule group"), false)
end
local shunt_group = add_option(Value, "shunt_group", translate("Shunt Rule Group"))
shunt_group:value("", translate("default"))
for k, _ in pairs(groups) do
	shunt_group:value(k)
end
local orig_sg_write = shunt_group.write
shunt_group.write = function(self, section, value)
	value = api.trim(value or "")
	if value == "" or value:lower() == "default" then
		return shunt_group.remove(self, section)
	end
	return orig_sg_write(self, section, value)
end

for _, k1 in ipairs({ "normal_list", "urltest_list", "balancing_list", "socks_list", "iface_list" }) do
	for _, v in ipairs(node_list[k1] or {}) do
		def_node:value(v.id, v.remark)
		def_node.group[#def_node.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
		if k1 ~= "iface_list" then
			def_fb:value(v.id, v.remark)
			def_fb.group[#def_fb.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
		end
	end
end

-- Determine return context for rule edit page
local from_query = "from=node&src=" .. api.UrlEncode(current_node_id)
if data.from == "simple_shunt" then
	from_query = "from=simple_shunt&src=" .. api.UrlEncode(current_node_id)
elseif section_id == "@global[0]" then
	from_query = "from=global"
elseif m:get(section_id, ".type") == "acl_rule" then
	from_query = "from=acl&src=" .. api.UrlEncode(section_id)
end

local raw_group_val = m:get(current_node_id, "shunt_group") or ""
local shunt_group_val = raw_group_val:lower()
if shunt_group_val == "default" then shunt_group_val = "" end

local rule_count = 0
m:foreach("simple_shunt_rule", function(r)
	local g = (r.group or ""):lower()
	if g == "default" then g = "" end
	if g == shunt_group_val then
		rule_count = rule_count + 1
	end
end)

local s2 = m:section(TypedSection, "simple_shunt_rule", translate("Simple Shunt Rules"))
s2.template = "cbi/tblsection"
s2.sortable = true
s2.anonymous = true
s2.addremove = true
s2.extedit = api.url("simple_shunt_rules", "%s") .. "?" .. from_query

local desc_html = translate("Rules are matched from top to bottom (drag ⠿ to reorder). Click a rule name or Edit to configure built-in rule sets, custom URLs, domains, IPs, and preproxy.")
if rule_count == 0 then
	local preset_url = string.format("%s?group=%s&%s", api.url("init_simple_shunt_presets"), api.UrlEncode(raw_group_val), from_query)
	desc_html = desc_html .. string.format(
		[[&nbsp;&nbsp;<input class="btn cbi-button cbi-button-apply" type="button" value="%s" onclick="location.href='%s'" />]],
		translate("Load Common Rule Presets"),
		preset_url
	)
end
s2.description = desc_html

s2.filter = function(self, section)
	local g = (self.map:get(section, "group") or ""):lower()
	if g == "default" then g = "" end
	return g == shunt_group_val
end

local orig_s2_parse = s2.parse
s2.parse = function(self, readinput)
	if (node_save_before and node_save_before ~= current_node_id) or load_shunt == "1" then
		return
	end
	if luci.http.formvalue("cbi.submit") == "1" then
		m:set("@global[0]", "flush_set", "1")
	end
	return orig_s2_parse(self, readinput)
end

s2.create = function(self, section)
	local uid = "spl_" .. api.gen_random_char(6)
	TypedSection.create(self, uid)
	m:set(uid, "enabled", "1")
	m:set(uid, "remarks", uid)
	m:set(uid, "node", "_default")
	if raw_group_val ~= "" and raw_group_val:lower() ~= "default" then
		m:set(uid, "group", raw_group_val)
	end
	m.uci:save(m.config)
	luci.http.redirect(self.extedit:format(uid))
end

s2.remove = function(self, section)
	m:set("@global[0]", "flush_set", "1")
	return TypedSection.remove(self, section)
end

o = s2:option(Flag, "enabled", translate("Enable"))
o.default = "1"
o.rmempty = false

o = s2:option(DummyValue, "remarks", translate("Rule"))
o.rawhtml = true
o.cfgvalue = function(self, section)
	local r = m:get(section) or {}
	local title = util.pcdata(r.remarks or section)
	local summary = util.pcdata(simple_util.summarize_rule(r))
	local edit_href = s2.extedit:format(section)
	return string.format(
		'<a href="%s" style="font-weight:600;">%s</a><div style="font-size:12px;opacity:0.75;margin-top:2px;white-space:normal;">%s</div>',
		edit_href, title, summary
	)
end

local r_node = s2:option(ListValue, "node", translate("Node"))
r_node.template = m:template_path("/cbi/nodes_listvalue")
r_node.group = { "", "", "", "" }
r_node:value("", translate("Close (Not use)"))
r_node:value("_default", translate("Use default outbound node"))
r_node:value("_direct", translate("Direct Connection"))
r_node:value("_blackhole", translate("Blackhole (Block)"))
r_node.default = "_default"
r_node.rmempty = false

local r_fb = s2:option(DynamicList, "fallback_nodes", translate("Fallback Nodes"))
r_fb.template = m:template_path("/cbi/nodes_dynamiclist")
r_fb.group = {}
r_fb.rmempty = true
r_fb.cfgvalue = function(self, section)
	local val = m:get(section, self.option)
	if type(val) == "string" then
		return api.split(val, " ")
	end
	return val
end
r_fb.write = function(self, section, value)
	local primary = r_node:formvalue(section) or m:get(section, "node")
	local arr = type(value) == "table" and value or { value }
	local clean, seen = {}, {}
	for _, x in ipairs(arr) do
		if x and x ~= "" and x ~= primary and not seen[x] then
			seen[x] = true
			clean[#clean + 1] = x
		end
	end
	if #clean == 0 then
		return self:remove(section)
	end
	return DynamicList.write(self, section, clean)
end

o = s2:option(Flag, "fakedns", '<span style="color:#FF8C00">FakeDNS</span>')
o.rmempty = true

for _, k1 in ipairs({ "normal_list", "urltest_list", "balancing_list", "socks_list", "iface_list" }) do
	for _, v in ipairs(node_list[k1] or {}) do
		r_node:value(v.id, v.remark)
		r_node.group[#r_node.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
		if k1 ~= "iface_list" then
			r_fb:value(v.id, v.remark)
			r_fb.group[#r_fb.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
		end
	end
end

m:appendTemplate("/cbi/sortable", { sectiontype = s2.sectiontype })
m:appendTemplate("/include/simple_shunt_options", {
	node_id = current_node_id,
	section_id = section_id,
	section_type = s2.sectiontype,
	tab_name = data.tab,
	is_dedicated_page = data.from == "simple_shunt",
})
