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
		return "4"
	elseif has_d then
		return "1"
	elseif has_k then
		return "2"
	end
	return "0"
end

local function detect_global_core_pref(map_obj, sec_id)
	return map_obj:get(sec_id, "default_core_type") or ""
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
	if not np:find("^_") and ((nd.address and nd.address ~= "") or nd.hysteria2_realms == "1") then
		normal_node_count = normal_node_count + 1
	end
end)

local sub_count = 0
m:foreach("subscribe_list", function()
	sub_count = sub_count + 1
end)

local req_tab = luci.http.formvalue("tab") or luci.http.formvalue("pw_nm_active_tab") or ""
local req_grp = luci.http.formvalue("group") or ""
if req_tab ~= "overview" and req_tab ~= "list" and req_tab ~= "subscribe" and req_tab ~= "prefs" then
	local cts = luci.http.formvaluetable("cbi.cts." .. m.config .. ".subscribe_list")
	local rts = luci.http.formvaluetable("cbi.rts." .. m.config .. ".subscribe_list")
	if (cts and next(cts)) or (rts and next(rts)) then
		req_tab = "subscribe"
	end
end
local default_nm_tab = (req_grp == "" and (sub_count > 0 or normal_node_count > 0)) and "overview" or "list"
if req_tab == "subscribe" then req_tab = "overview" end
local init_tab = (req_tab == "overview" or req_tab == "list" or req_tab == "prefs") and req_tab or default_nm_tab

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
	m:set(uid, "update_week_mode", "7")
	m:set(uid, "update_time_mode", "04:30")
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
	local used_traffic = m:get(n, "used_traffic") or ""
	local total_traffic = m:get(n, "total_traffic") or ""
	local used_pct = tonumber(m:get(n, "used_pct") or "")
	local expire_ts = tonumber(m:get(n, "expire_ts") or "")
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
		[[<a class="pw-pill pw-pill-blue" href="%s" onclick="if(window.pwSwitchNodeMgrTab){return window.pwSwitchNodeMgrTab('list','%s');}" title="%s">%s: %d</a>]],
		list_href, js_remark, translate("View nodes in this group"), translate("Node num"), num)
	if rem_traffic ~= "" then
		if used_pct and total_traffic ~= "" then
			local q_cls = (used_pct >= 95) and "pw-pill-red" or ((used_pct >= 85) and "pw-pill-amber" or "pw-pill-green")
			local bar_col = (used_pct >= 95) and "#dc2626" or ((used_pct >= 85) and "#d97706" or "#16a34a")
			local q_tip = string.format("%s: %s / %s (%d%%) · %s: %s",
				translate("Used"), used_traffic ~= "" and used_traffic or "-", total_traffic, used_pct,
				translate("Remaining"), rem_traffic)
			badges[#badges + 1] = string.format(
				'<span class="pw-pill %s" title="%s" style="display:inline-flex;align-items:center;gap:6px;">'
				.. '<span style="display:inline-block;width:38px;height:5px;border-radius:99px;background:rgba(127,127,127,0.24);overflow:hidden;flex-shrink:0;">'
				.. '<span style="display:block;width:%d%%;height:100%%;background:%s;border-radius:99px;"></span></span>'
				.. '<span>%s / %s</span></span>',
				q_cls, xml.pcdata(q_tip), used_pct, bar_col, xml.pcdata(rem_traffic), xml.pcdata(total_traffic))
		else
			badges[#badges + 1] = string.format(
				'<span class="pw-pill pw-pill-green">%s</span>',
				xml.pcdata(rem_traffic))
		end
	end
	if expired_date ~= "" then
		local e_cls = "pw-pill-slate"
		local e_txt = expired_date
		if expire_ts and expire_ts > 0 then
			local days_left = math.floor((expire_ts - os.time()) / 86400)
			if days_left < 0 then
				e_cls = "pw-pill-red"
				e_txt = expired_date .. " (" .. translate("Expired") .. ")"
			elseif days_left <= 7 then
				e_cls = "pw-pill-red"
				e_txt = expired_date .. " (" .. string.format(translate("%d days left"), days_left) .. ")"
			elseif days_left <= 15 then
				e_cls = "pw-pill-amber"
			end
		end
		badges[#badges + 1] = string.format(
			'<span class="pw-pill %s">%s</span>',
			e_cls, xml.pcdata(e_txt))
	end
	local wm = tostring(m:get(n, "update_week_mode") or "")
	local tm = api.trim(tostring(m:get(n, "update_time_mode") or ""))
	if tm == "" then tm = "04:30" end
	local raw_iv = tostring(m:get(n, "update_interval_mode") or "")
	local iv = (raw_iv == "3" or raw_iv == "6" or raw_iv == "12") and raw_iv or "12"
	local sched_txt, sched_on = "", true
	if wm == "7" then
		sched_txt = translate("Daily") .. " " .. tm
	elseif wm == "8" then
		sched_txt = translate((iv == "3" and "Every 3 hours") or (iv == "6" and "Every 6 hours") or "Every 12 hours")
	elseif wm ~= "" then
		sched_txt = translate("Every Monday") .. " " .. tm
	else
		sched_txt = translate("Manual Update")
		sched_on = false
	end
	local edit_href = api.url("node_subscribe_config", n)
	local sched_cls = sched_on and "pw-pill pw-pill-green" or "pw-pill pw-pill-slate"
	badges[#badges + 1] = string.format(
		'<a class="%s" href="%s" title="%s">%s</a>',
		sched_cls, edit_href, xml.pcdata(translate("Click to configure subscription auto-update schedule")), xml.pcdata(sched_txt))
	local last_ts = tonumber(m:get(n, "last_update"))
	local last_st = tostring(m:get(n, "last_status") or "")
	if last_ts and last_ts > 0 then
		local is_fail = (last_st == "fail")
		local short_t = os.date("%m-%d %H:%M", last_ts)
		local full_t = os.date("%Y-%m-%d %H:%M:%S", last_ts)
		local st_desc = is_fail and translate("Fetch failed")
			or ((last_st == "unchanged") and translate("Nodes unchanged") or translate("Updated successfully"))
		local pill_txt = (is_fail and translate("Update Failed") or translate("Updated")) .. " " .. short_t
		local pill_tip = string.format("%s: %s (%s)", translate("Last Update"), full_t, st_desc)
		local pill_cls = is_fail and "pw-sub-time-pill is-fail" or "pw-sub-time-pill"
		badges[#badges + 1] = string.format(
			'<span class="%s" title="%s">%s</span>',
			pill_cls, xml.pcdata(pill_tip), xml.pcdata(pill_txt))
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

-- [[ 3. Sub-Tab `prefs`: Global Subscription Filter & Core Preference ]] --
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
