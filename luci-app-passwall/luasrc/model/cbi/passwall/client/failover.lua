local api = require "luci.passwall.api"
api.set_default_cbi()

m = Map()

local nodes_table = {}
local normal_list = {}
for _, e in ipairs(api.get_valid_nodes()) do
	nodes_table[#nodes_table + 1] = e
	if e.node_type == "normal" then
		normal_list[#normal_list + 1] = e
	end
end

local current_node_id = m:get("@global[0]", "node")
local current_node = (current_node_id and current_node_id ~= "") and m:get(current_node_id) or {}

s = m:section(NamedSection, "@global[0]", "global")

local failover_path = "/usr/lib/lua/luci/model/cbi/passwall/client/include/failover_options.lua"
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
