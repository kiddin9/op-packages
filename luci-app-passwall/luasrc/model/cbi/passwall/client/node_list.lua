local api = require "luci.passwall.api"
api.set_default_cbi()

local has_singbox = api.finded_com("sing-box")
local has_xray = api.finded_com("xray")
local has_hysteria2 = api.finded_com("hysteria")
local xray_version = api.get_app_version("xray")
local xray_has_hy2 = has_xray and api.compare_versions(xray_version, ">=", "26.1.13")
local multi_core = (has_singbox and has_xray) or ((has_singbox or has_xray) and has_hysteria2)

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

local function detect_global_core_pref(map_obj, sec_id)
	local pref = map_obj:get(sec_id, "default_core_type")
	if pref and pref ~= "" then return pref end
	local s_t = map_obj:get(sec_id, "ss_type") or ""
	local v_t = map_obj:get(sec_id, "vless_type") or ""
	if s_t ~= "" and s_t == v_t then
		return s_t
	end
	return ""
end

local function sync_global_core_fields(map_obj, sec_id, core_val)
	core_val = core_val or ""
	local fields = { "ss_type", "trojan_type", "vmess_type", "vless_type", "other_type" }
	for _, f in ipairs(fields) do
		if core_val == "" then
			map_obj:del(sec_id, f)
		else
			map_obj:set(sec_id, f, core_val)
		end
	end
	if core_val == "sing-box" and has_singbox then
		map_obj:set(sec_id, "hysteria2_type", "sing-box")
	elseif core_val == "xray" and xray_has_hy2 then
		map_obj:set(sec_id, "hysteria2_type", "xray")
	else
		map_obj:del(sec_id, "hysteria2_type")
	end
end

m = Map()

local gsub_sec_id = "@global_subscribe[0]"
m:foreach("global_subscribe", function(gs)
	gsub_sec_id = gs[".name"]
	return false
end)
local function serialize_opt(v)
	if type(v) == "table" then return table.concat(v, "\n") end
	return tostring(v or "")
end
local orig_gsub_sig = table.concat({
	serialize_opt(m:get(gsub_sec_id, "filter_discard_list")),
	serialize_opt(m:get(gsub_sec_id, "filter_keep_list")),
	detect_global_core_pref(m, gsub_sec_id),
}, "||")

local normal_node_count = 0
m:foreach("nodes", function(nd)
	local np = nd.protocol or ""
	if not np:find("^_") and nd.address and nd.address ~= "" then
		normal_node_count = normal_node_count + 1
	end
end)

local sub_count = 0
m:foreach("subscribe_list", function()
	sub_count = sub_count + 1
end)

local req_tab = luci.http.formvalue("tab") or luci.http.formvalue("pw_nm_active_tab") or ""
if req_tab ~= "subscribe" and req_tab ~= "prefs" then
	local cts = luci.http.formvaluetable("cbi.cts." .. m.config .. ".subscribe_list")
	local rts = luci.http.formvaluetable("cbi.rts." .. m.config .. ".subscribe_list")
	if (cts and next(cts)) or (rts and next(rts)) then
		req_tab = "subscribe"
	end
end
local init_tab = (req_tab == "subscribe" or req_tab == "prefs") and req_tab or "list"

local function apply_node_group_reorder(map_obj)
	local group_order = luci.http.formvaluetable("group.order")
	if group_order then
		for _, v in pairs(group_order) do
			if v and v ~= "" then
				local new_order = {}
				string.gsub(v, "[^ ]+", function(w)
					new_order[#new_order + 1] = w
				end)
				for idx, name in ipairs(new_order) do
					map_obj.uci:reorder(map_obj.config, name, idx - 1)
				end
				map_obj.changed = true
			end
		end
	end
end

if luci.http.formvalue("cbi.submit") == "1" then
	apply_node_group_reorder(m)
end

function m.on_before_save(self)
	apply_node_group_reorder(self)
	local d_val = self:get(gsub_sec_id, "filter_discard_list")
	local k_val = self:get(gsub_sec_id, "filter_keep_list")
	self:set(gsub_sec_id, "filter_keyword_mode", compute_filter_mode(d_val, k_val))
	local new_gsub_sig = table.concat({
		serialize_opt(d_val),
		serialize_opt(k_val),
		detect_global_core_pref(self, gsub_sec_id),
	}, "||")
	if init_tab == "subscribe" or new_gsub_sig ~= orig_gsub_sig then
		self:foreach("subscribe_list", function(e)
			self:del(e[".name"], "md5")
		end)
	end
end

m:appendTemplate("/node_list/tab_header", {
	init_tab = init_tab,
	node_count = normal_node_count,
	sub_count = sub_count,
})

-- [[ 1. Sub-Tab `list`: Pure Node Toolbar & Group Table ]] --
m:appendTemplate("/node_list/node_list")

-- [[ 2. Sub-Tab `subscribe`: Subscription URL Table & Batch Operations ]] --
s_sub = m:section(TypedSection, "subscribe_list", translate("Node Subscribe"),
	translate("Click Add to insert a row in place, paste the subscription URL, and click Manual subscription to save and fetch nodes in one step."))
s_sub.addremove = true
s_sub.anonymous = true
s_sub.sortable = true
s_sub.template = "cbi/tblsection"
s_sub.extedit = api.url("node_subscribe_config", "%s")
function s_sub.create(e, t)
	local uid = "sub_" .. api.gen_random_char(5)
	local existing = {}
	m:foreach("subscribe_list", function(item)
		if item.remark and item.remark ~= "" then
			existing[item.remark:lower()] = true
		end
	end)
	local base = translate("Subscribe")
	local idx = 1
	while existing[(base .. idx):lower()] do
		idx = idx + 1
	end
	TypedSection.create(e, uid)
	m:set(uid, "remark", base .. idx)
	m:set(uid, "hysteria_up_mbps", "100")
	m:set(uid, "hysteria_down_mbps", "100")
	m.uci:save(m.config)
end

o = s_sub:option(Value, "remark", translate("Remarks"))
o.width = "16%"
o.rmempty = false
o.validate = function(self, value, section)
	value = api.trim(value)
	if value == "" then
		return nil, translate("Remark cannot be empty.")
	end
	local duplicate = false
	m:foreach(s_sub.sectiontype, function(e)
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
				m:set(e[".name"], "group", value)
			end
			if e["protocol"] and (e["protocol"] == "_balancing" or e["protocol"] == "_urltest") and e["node_group"] then
				local gs = rename_encoded_groups(e["node_group"])
				if gs then m:set(e[".name"], "node_group", gs) end
			end
		end)
		local fo_ng = rename_encoded_groups(m:get("@global[0]", "failover_node_group"))
		if fo_ng then m:set("@global[0]", "failover_node_group", fo_ng) end
		m:foreach("socks", function(sk)
			local s_ng = rename_encoded_groups(sk["backup_node_group"])
			if s_ng then m:set(sk[".name"], "backup_node_group", s_ng) end
		end)
	end
	return Value.write(self, section, value)
end

o = s_sub:option(DummyValue, "_node_count", translate("Subscribe Info"))
o.rawhtml = true
o.cfgvalue = function(t, n)
	local xml = require "luci.xml"
	local remark = m:get(n, "remark") or ""
	local rem_traffic = m:get(n, "rem_traffic") or ""
	local expired_date = m:get(n, "expired_date") or ""
	local num = 0
	m:foreach("nodes", function(nd)
		if remark ~= "" and nd["group"] and nd["group"]:lower() == remark:lower() then
			num = num + 1
		end
	end)
	local badges = {}
	local list_href = api.url("node_list") .. (remark ~= "" and ("?group=" .. api.UrlEncode(remark)) or "")
	local js_remark = xml.pcdata(remark:gsub("\\", "\\\\"):gsub("'", "\\'"))
	badges[#badges + 1] = string.format(
		[[<a href="%s" onclick="if(window.pwSwitchNodeMgrTab){return window.pwSwitchNodeMgrTab('list','%s');}" style="display:inline-block;padding:1px 8px;border-radius:999px;background:rgba(59,130,246,0.12);color:#2563eb;font-size:12px;font-weight:600;text-decoration:none;" title="%s">%s: %d</a>]],
		list_href, js_remark, translate("View nodes in this group"), translate("Node num"), num)
	if rem_traffic ~= "" then
		badges[#badges + 1] = string.format(
			'<span style="display:inline-block;padding:1px 8px;border-radius:999px;background:rgba(16,185,129,0.12);color:#059669;font-size:12px;">%s</span>',
			xml.pcdata(rem_traffic))
	end
	if expired_date ~= "" then
		badges[#badges + 1] = string.format(
			'<span style="display:inline-block;padding:1px 8px;border-radius:999px;background:rgba(245,158,11,0.14);color:#b45309;font-size:12px;">%s</span>',
			xml.pcdata(expired_date))
	end
	return '<div style="display:flex;flex-wrap:wrap;gap:4px;align-items:center;justify-content:center;">' .. table.concat(badges, "") .. '</div>'
end

o = s_sub:option(Value, "url", translate("Subscribe URL"))
o.width = "auto"
o.placeholder = "https://..."
o.rmempty = false

o = s_sub:option(DummyValue, "_update", translate("Manual subscription"))
o.rawhtml = true
o.cfgvalue = function(self, section)
	return string.format(
		[[<input type="button" class="btn cbi-button cbi-button-apply" onclick="ManualSubscribe('%s', this)" value="%s" />]],
		section, translate("Manual subscription"))
end

o = s_sub:option(DummyValue, "_remove", translate("Delete the subscribed node"))
o.rawhtml = true
function o.cfgvalue(self, section)
	local xml = require "luci.xml"
	local remark = m:get(section, "remark") or ""
	local js_remark = remark:gsub("\\", "\\\\"):gsub("'", "\\'")
	return string.format(
		[[<input type="button" class="btn cbi-button cbi-button-remove" onclick="return confirmDeleteNode('%s')" value="%s" />]],
		xml.pcdata(js_remark), translate("Delete the subscribed node"))
end

m:appendTemplate("/cbi/sortable", {sectiontype = s_sub.sectiontype})
m:appendTemplate("/node_subscribe/js", { show_batch_bar = true })

-- [[ 3. Sub-Tab `prefs`: List Display/Probe Preferences & Global Import Filter ]] --
s = m:section(NamedSection, "@global_other[0]", "global_other", translate("List Display & Probe"))

o = s:option(ListValue, "auto_detection_time", translate("Automatic detection delay"))
o.default = "0"
o.rmempty = false
o:value("0", translate("Close"))
o:value("icmp", "Ping")
o:value("tcping", "TCP Ping")

o = s:option(Flag, "show_node_info", translate("Show server address and port"))
o.default = "0"
o.rmempty = false

o = s:option(Value, "url_test_url", translate("URL Test Address"))
o:value("https://cp.cloudflare.com/", "Cloudflare")
o:value("https://www.gstatic.com/generate_204", "Gstatic")
o:value("https://www.google.com/generate_204", "Google")
o:value("https://www.youtube.com/generate_204", "YouTube")
o:value("https://connect.rom.miui.com/generate_204", "MIUI (CN)")
o:value("https://connectivitycheck.platform.hicloud.com/generate_204", "HiCloud (CN)")
o:value("https://wifi.vivo.com.cn/generate_204", "VIVO (CN)")
o.default = "https://www.gstatic.com/generate_204"

s_gsub = m:section(NamedSection, "@global_subscribe[0]", "global_subscribe", translate("Global Subscription Filter & Core"))

o = s_gsub:option(DynamicList, "filter_discard_list", translate("Exclude Node Keywords"),
	translate("Skip subscription nodes matching any keyword (separate multiple words with |; leave empty to disable)."))

o = s_gsub:option(DynamicList, "filter_keep_list", translate("Keep Only Keywords (Whitelist)"),
	translate("Leave empty to import all non-excluded nodes. When filled, only nodes matching these keywords are imported (overrides exclusions above)."))

if multi_core then
	o = s_gsub:option(ListValue, "default_core_type", translate("Default Core Preference"),
		translate("Applies to both subscriptions and manually imported share links. Auto chooses the optimal installed core per protocol."))
	o.default = ""
	o:value("", translate("Auto"))
	if has_singbox then
		o:value("sing-box", "Sing-Box")
	end
	if has_xray then
		o:value("xray", "Xray")
	end
	o.cfgvalue = function(self, section)
		return detect_global_core_pref(m, section)
	end
	o.write = function(self, section, value)
		sync_global_core_fields(m, section, value)
		if value == "" then
			m:del(section, self.option)
		else
			m:set(section, self.option, value)
		end
	end
	o.remove = function(self, section)
		sync_global_core_fields(m, section, "")
		m:del(section, self.option)
	end
end

m:appendTemplate("/node_list/tab_footer")

return api.return_map(m)
