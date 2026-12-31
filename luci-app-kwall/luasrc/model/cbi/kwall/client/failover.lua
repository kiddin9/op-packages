local api = require "luci.kwall.api"
api.set_default_cbi()

local m = Map()
m:appendTemplate("/cbi/workspace_tabs", { ws_domain = "overview", ws_active = "failover" })

local nodes_table = {}
local normal_list = {}
for _, e in ipairs(api.get_valid_nodes()) do
	nodes_table[#nodes_table + 1] = e
	if e.node_type == "normal" then
		normal_list[#normal_list + 1] = e
	end
end

function m.on_before_save(self)
	if luci.http.formvalue("pw_apply_smart_optimal") == "1" then
		self:set("@global[0]", "failover_enable", "1")
		self:set("@global[0]", "enabled", "1")
		self:set("@global[0]", "flush_set", "1")
	end
	if self:get("@global[0]", "failover_enable") == "1" then
		local gnode = self:get("@global[0]", "node") or ""
		if gnode == "" or gnode == "nil" or not self:get(gnode) then
			local seed = api.resolve_smart_seed_node("")
			if not seed or seed == "" then
				local first_n = api.get_first_normal_node()
				seed = first_n and first_n[".name"] or ""
			end
			if seed ~= "" then
				self:set("@global[0]", "node", seed)
				self:set("@global[0]", "flush_set", "1")
			end
		end
	end
end

local current_node_id = m:get("@global[0]", "node")
local current_node = (current_node_id and current_node_id ~= "") and m:get(current_node_id) or {}

local s = m:section(NamedSection, "@global[0]", "global")

local failover_path = "/usr/lib/lua/luci/model/cbi/kwall/client/include/failover_options.lua"
if not api.fs.access(failover_path) then
	local info = debug and debug.getinfo and debug.getinfo(1, "S")
	local src = info and info.source and info.source:match("^@(.+)/[^/]+$")
	if src then
		failover_path = src .. "/include/failover_options.lua"
	end
end

local failover_lua = loadfile(failover_path)
if failover_lua then
	setfenv(failover_lua, getfenv(1))(m, s, {
		no_tab = true,
		node = current_node,
		nodes_table = nodes_table,
		normal_list = normal_list,
	})
end

return api.return_map(m)
