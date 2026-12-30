local api = require "luci.kwall.api"
api.set_default_cbi()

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
}, "||")

local normal_node_count = 0
m:foreach("nodes", function(nd)
	if api.has_valid_node_endpoint(nd) then
		normal_node_count = normal_node_count + 1
	end
end)

local sub_count = 0
m:foreach("subscribe_list", function()
	sub_count = sub_count + 1
end)

local req_tab = luci.http.formvalue("tab") or luci.http.formvalue("pw_nm_active_tab") or ""
local req_grp = luci.http.formvalue("group") or ""
if req_tab == "subscribe" or req_tab == "prefs" then
	req_tab = "overview"
end
local default_nm_tab = (req_grp == "" and (sub_count > 0 or normal_node_count > 0)) and "overview" or "list"
local init_tab = (req_tab == "overview" or req_tab == "list") and req_tab or default_nm_tab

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

function m.on_before_save(self)
	apply_node_group_reorder(self)
	local vm_form = luci.http.formvalue("pw_nl_view_mode")
	if vm_form == "grid" or vm_form == "table" then
		local gother_id = "@global_other[0]"
		self:foreach("global_other", function(go)
			gother_id = go[".name"]
			return false
		end)
		self:set(gother_id, "node_list_view", vm_form)
	end
	local d_val = self:get(gsub_sec_id, "filter_discard_list")
	local k_val = self:get(gsub_sec_id, "filter_keep_list")
	self:set(gsub_sec_id, "filter_keyword_mode", compute_filter_mode(d_val, k_val))
	local new_gsub_sig = table.concat({
		serialize_opt(d_val),
		serialize_opt(k_val),
	}, "||")
	if new_gsub_sig ~= orig_gsub_sig then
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

-- [[ 2. Sub-Tab `overview`: Subscription Action Helpers & Global Keyword Filter ]] --
m:appendTemplate("/node_subscribe/js", { show_batch_bar = false })

s_gsub = m:section(NamedSection, "@global_subscribe[0]", "global_subscribe", translate("Global Subscription Keyword Filter"))
s_gsub.description = translate("Applies globally across all airport subscriptions unless overridden inside an individual subscription drawer.")

o = s_gsub:option(DynamicList, "filter_discard_list", translate("Exclude Node Keywords"),
	translate("Skip subscription nodes matching any keyword (separate multiple words with |; leave empty to disable)."))

o = s_gsub:option(DynamicList, "filter_keep_list", translate("Keep Only Keywords (Whitelist)"),
	translate("Leave empty to import all non-excluded nodes. When filled, only nodes matching these keywords are imported (overrides exclusions above)."))

o = s_gsub:option(ListValue, "post_update_workflow", translate("Post-Update Automated Workflow"),
	translate("Automatically benchmark imported nodes with single-process batch URL test and sort fastest-first after subscription updates."))
o.default = "1"
o:value("1", translate("Auto URL Test & Sort Fastest-First (Sink Timeouts Safely, Default)"))
o:value("0", translate("Update Nodes Only"))
o:value("2", translate("Auto URL Test, Clean Timed-Out Nodes (70% Outage Circuit-Breaker) & Sort"))

m:appendTemplate("/node_list/tab_footer")

return api.return_map(m)
