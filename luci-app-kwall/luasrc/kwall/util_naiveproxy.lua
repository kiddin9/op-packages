module("luci.kwall.util_naiveproxy", package.seeall)
local api = require "luci.kwall.api"
local jsonc = api.jsonc

function gen_config(var)
	local node_id = var and var["node"]
	if not node_id then
		return nil
	end
	local node = api.uci_get_c(node_id)
	if not node then return nil end
	local run_type = var["run_type"]
	local local_addr = var["local_addr"]
	local local_port = var["local_port"]
	local server_host = var["server_host"] or (node.address or ""):lower()
	local server_port = var["server_port"] or node.port

	if api.is_ipv6(server_host) then
		server_host = api.get_ipv6_full(server_host)
	end
	local server = server_host .. ":" .. server_port

	local config = {
		listen = run_type .. "://" .. local_addr .. ":" .. local_port,
		proxy = (node.protocol or "https") .. "://" .. api.UrlEncode(node.username or "") .. ":" .. api.UrlEncode(node.password or "") .. "@" .. server
	}

	return jsonc.stringify(config, 1)
end

_G.gen_config = gen_config

if type(arg) == "table" and type(arg[0]) == "string" and arg[0]:find("util_naiveproxy%.lua$") and arg[1] then
	local func =_G[arg[1]]
	if func then
		local var = nil
		if arg[2] then
			var = jsonc.parse(arg[2])
		end
		local res = func(var)
		if res and res ~= "" then
			print(res)
		else
			os.exit(1)
		end
	end
end
