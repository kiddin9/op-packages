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

function m.on_before_save(self)
	self:foreach("subscribe_list", function(e)
		self:del(e[".name"], "md5")
	end)
	local d_val = self:get(gsub_sec_id, "filter_discard_list")
	local k_val = self:get(gsub_sec_id, "filter_keep_list")
	self:set(gsub_sec_id, "filter_keyword_mode", compute_filter_mode(d_val, k_val))
end

-- [[ 1. Subscription List First ]] --
s = m:section(TypedSection, "subscribe_list", translate("Node Subscribe"),
	translate("Click Add to insert a row in place, paste the subscription URL, and click Manual subscription to save and fetch nodes in one step."))
s.addremove = true
s.anonymous = true
s.sortable = true
s.template = "cbi/tblsection"
s.extedit = api.url("node_subscribe_config", "%s")
function s.create(e, t)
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

o = s:option(Value, "remark", translate("Remarks"))
o.width = "16%"
o.rmempty = false
o.validate = function(self, value, section)
	value = api.trim(value)
	if value == "" then
		return nil, translate("Remark cannot be empty.")
	end
	local duplicate = false
	m:foreach(s.sectiontype, function(e)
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

o = s:option(DummyValue, "_node_count", translate("Subscribe Info"))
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
	badges[#badges + 1] = string.format(
		'<a href="%s" style="display:inline-block;padding:1px 8px;border-radius:999px;background:rgba(59,130,246,0.12);color:#2563eb;font-size:12px;font-weight:600;text-decoration:none;" title="%s">%s: %d</a>',
		list_href, translate("View nodes in this group"), translate("Node num"), num)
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

o = s:option(Value, "url", translate("Subscribe URL"))
o.width = "auto"
o.placeholder = "https://..."
o.rmempty = false

o = s:option(DummyValue, "_update", translate("Manual subscription"))
o.rawhtml = true
o.cfgvalue = function(self, section)
	return string.format(
		[[<input type="button" class="btn cbi-button cbi-button-apply" onclick="ManualSubscribe('%s', this)" value="%s" />]],
		section, translate("Manual subscription"))
end

o = s:option(DummyValue, "_remove", translate("Delete the subscribed node"))
o.rawhtml = true
function o.cfgvalue(self, section)
	local xml = require "luci.xml"
	local remark = m:get(section, "remark") or ""
	local js_remark = remark:gsub("\\", "\\\\"):gsub("'", "\\'")
	return string.format(
		[[<input type="button" class="btn cbi-button cbi-button-remove" onclick="return confirmDeleteNode('%s')" value="%s" />]],
		xml.pcdata(js_remark), translate("Delete the subscribed node"))
end

-- [[ 2. Batch Actions & Collapsible Global Filter / Core Preferences ]] --
s_global = m:section(NamedSection, "@global_subscribe[0]", "global_subscribe", translate("Global Subscription Actions & Filter"))

o = s_global:option(DummyValue, "_batch_actions", translate("Batch Operations"))
o.rawhtml = true
o.cfgvalue = function()
	return string.format([[
		<div style="display:flex;flex-wrap:wrap;align-items:center;gap:8px;">
			<input type="button" class="btn cbi-button cbi-button-apply" onclick="ManualSubscribeAll(this)" value="%s" />
			<input type="button" class="btn cbi-button cbi-button-remove" onclick="return confirmDeleteAll()" value="%s" />
		</div>
	]], translate("Manual subscription All"), translate("Delete All Subscribe Node"))
end

local adv_sub_fields = { "filter_discard_list", "filter_keep_list" }
if multi_core then
	adv_sub_fields[#adv_sub_fields + 1] = "default_core_type"
end
local adv_sub_js = '["' .. table.concat(adv_sub_fields, '","') .. '"]'

o = s_global:option(DummyValue, "_global_sub_collapse", translate("Keyword Filter & Core"))
o.rawhtml = true
o.cfgvalue = function()
	local d_cnt = 0
	local d_list = m:get(gsub_sec_id, "filter_discard_list")
	if type(d_list) == "table" then d_cnt = #d_list elseif type(d_list) == "string" and d_list ~= "" then d_cnt = 1 end
	return string.format([[
		<button type="button" class="pw-collapse-btn" id="pw_btn_global_sub_adv"
			onclick='window.pwToggleCollapsible("pw_btn_global_sub_adv", %s)'
			data-show-text="%s" data-hide-text="%s">%s ▾</button>
		<span style="margin-left:8px;font-size:12px;opacity:0.78;">%s (%d)</span>
		<script type="text/javascript">
			document.addEventListener("DOMContentLoaded", function() {
				if (window.pwInitCollapsibleGroup) {
					window.pwInitCollapsibleGroup("pw_btn_global_sub_adv", %s, true);
				}
			});
		</script>
	]],
	adv_sub_js,
	translate("Configure Keyword Filter & Core Preference"),
	translate("Hide Keyword Filter & Core Preference"),
	translate("Configure Keyword Filter & Core Preference"),
	translate("Active exclusion keyword groups"),
	d_cnt,
	adv_sub_js)
end

o = s_global:option(DynamicList, "filter_discard_list", translate("Exclude Node Keywords"),
	translate("Skip subscription nodes matching any keyword (separate multiple words with |; leave empty to disable)."))

o = s_global:option(DynamicList, "filter_keep_list", translate("Keep Only Keywords (Whitelist)"),
	translate("Leave empty to import all non-excluded nodes. When filled, only nodes matching these keywords are imported (overrides exclusions above)."))

if multi_core then
	o = s_global:option(ListValue, "default_core_type", translate("Default Core Preference"),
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

m:appendTemplate("/cbi/sortable", {sectiontype = s.sectiontype})
m:appendTemplate("/node_subscribe/js")

return api.return_map(m)
