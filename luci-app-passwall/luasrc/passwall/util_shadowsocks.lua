module("luci.passwall.util_shadowsocks", package.seeall)
local api = require "luci.passwall.api"
local jsonc = api.jsonc

function gen_config(var)
	local node_id = var and var["node"]
	if not node_id then
		return nil
	end
	local node = api.uci_get_c(node_id)
	if not node then return nil end
	local server_host = var["server_host"] or (node.address or ""):lower()
	local server_port = var["server_port"] or node.port
	local local_addr = var["local_addr"]
	local local_port = var["local_port"]

	if api.is_ipv6(server_host) then
		server_host = api.get_ipv6_only(server_host)
	end

	local config = {
		server = server_host,
		server_port = tonumber(server_port),
		local_address = local_addr,
		local_port = tonumber(local_port),
		password = node.password,
		method = node.method,
		protocol = node.protocol,
		protocol_param = node.protocol_param,
		obfs = node.obfs,
		obfs_param = node.obfs_param,
		timeout = tonumber(node.timeout),
		fast_open = (node.tcp_fast_open and node.tcp_fast_open == "1") and true or false,
		reuse_port = true,
		tcp_tproxy = var["tcp_tproxy"] and true or nil
	}

	return jsonc.stringify(config, 1)
end

_G.gen_config = gen_config

if arg[1] then
	local func = _G[arg[1]]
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
