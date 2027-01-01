local api = require "luci.kwall.api"
local http = require "luci.http"
local simple_util = require "luci.kwall.util_simple_shunt"
local has_singbox = api.finded_com("sing-box")

local _req_tab = http.formvalue("tab") or ""
local _req_q = api.trim(tostring(http.formvalue("q") or ""))
if not http.formvalue("cbi.submit") and (_req_tab == "srs_view" or _req_q ~= "") then
	local dest = api.url("log") .. "?type=diag&mode=srs"
	if _req_q ~= "" then
		dest = dest .. "&target=" .. api.UrlEncode(_req_q)
	end
	http.redirect(dest)
	return
end

if simple_util then
	if has_singbox and simple_util.ensure_singleton_shunt then
		pcall(simple_util.ensure_singleton_shunt)
	elseif simple_util.ensure_user_rule_files_migrated then
		pcall(simple_util.ensure_user_rule_files_migrated, false)
	end
end

api.set_default_cbi()

local s, o
local m = Map()
m:appendTemplate("/cbi/workspace_tabs", { ws_domain = "shunt", ws_active = "rule" })

s = m:section(NamedSection, "@global_rules[0]", "global_rules")

local cur_gnode_id = m:get("@global[0]", "node") or ""
local cur_gnode_sec = (cur_gnode_id ~= "") and m:get(cur_gnode_id) or nil
local is_simple_takeover_active = (cur_gnode_sec and cur_gnode_sec.protocol == "_shunt")

-- [[ Rule Library Status, Auto Update & Scheduled Sync ]] --
if is_simple_takeover_active then
	local spl_rs_url = api.url("simple_shunt") .. "?tab=params"
	local o_ru_tip = s:option(DummyValue, "_rule_update_simple_tip", "")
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
		translate("Sing-Box Simple Shunt automatically downloads and refreshes .srs rule sets on demand according to Shunt Parameters; the GFW/China domain & IP libraries below serve single-node routing presets and kernel Mainland IP Acceleration."),
		spl_rs_url,
		translate("Shunt Parameters"))
	end
end

o = s:option(DummyValue, "_rule_version_panel")
o.template = m:template_path("/rule/rule_version")
o.parse = function(self, section, novld)
	if novld or self.map:formvalue("pw_rule_flags_present") ~= "1" then
		return
	end
	for _, k in ipairs({ "gfwlist", "chnroute", "chnroute6", "chnlist" }) do
		local opt = k .. "_update"
		local def_chk = "1"
		local fval = (self.map:formvalue("cbid." .. self.config .. "." .. section .. "." .. opt) == "1") and "1" or "0"
		local cur = tostring(self.map:get(section, opt) or def_chk)
		if fval ~= cur then
			self.map:set(section, opt, fval)
			self.section.changed = true
			self.map.changed = true
		end
	end
end

o = s:option(ListValue, "update_week_mode", translate("Auto Update Mode"),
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

o = s:option(Value, "update_time_mode", translate("Update Time"),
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

o = s:option(ListValue, "update_interval_mode", translate("Update Interval"))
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
