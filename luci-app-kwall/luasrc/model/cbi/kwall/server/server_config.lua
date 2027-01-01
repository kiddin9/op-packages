api = require "luci.kwall.api"
api.set_default_cbi()

m = Map(api.s_config)
m.redirect = api.url("server")

if not arg[1] then
	luci.http.redirect(m.redirect)
	return
end

if not m:get(arg[1]) then
	if not api.is_ephemeral_draft_id(arg[1], "srv_new_") then
		luci.http.redirect(m.redirect)
		return
	end
	local used_rmk, used_ports = {}, {}
	m:foreach("server", function(sv)
		if sv.remarks and sv.remarks ~= "" then used_rmk[sv.remarks] = true end
		local p = tonumber(sv.port)
		if p then used_ports[p] = true end
	end)
	local r_idx = 1
	local base_lbl = translate("Server")
	local def_rmk = base_lbl .. " " .. tostring(r_idx)
	while used_rmk[def_rmk] do
		r_idx = r_idx + 1
		def_rmk = base_lbl .. " " .. tostring(r_idx)
	end
	local next_port = 10443
	while used_ports[next_port] and next_port < 65500 do
		next_port = next_port + 1
	end
	local valid_q_protos = {
		direct = true, mixed = true, socks = true, http = true, shadowsocks = true,
		vmess = true, vless = true, trojan = true, naive = true, anytls = true,
		tuic = true, hysteria2 = true, wireguard = true, masque = true,
	}
	local q_proto = api.trim(tostring(luci.http.formvalue("protocol") or "")):lower()
	local q_custom = (luci.http.formvalue("custom") == "1") and "1" or nil
	local q_rmk = api.trim(tostring(luci.http.formvalue("remarks") or ""))
	local q_port = tonumber(luci.http.formvalue("port") or "")
	local q_en = (luci.http.formvalue("enable") == "0") and "0" or "1"
	local init_draft = {
		enable = q_en,
		type = "sing-box",
		protocol = valid_q_protos[q_proto] and q_proto or "vless",
		port = (q_port and q_port == math.floor(q_port) and q_port >= 1 and q_port <= 65535) and tostring(q_port) or tostring(next_port),
		remarks = (q_rmk ~= "") and q_rmk or def_rmk,
	}
	if q_custom == "1" then
		init_draft.custom = "1"
	end
	api.prepare_ephemeral_cbi_draft(m, arg[1], "server", init_draft)
end

m:appendTemplate("/cbi/nodes_listvalue_com")

user_list = {}
m:foreach("user", function(s)
	user_list[#user_list + 1] = s
end)

local s = m:section(NamedSection, arg[1], "server", translate("Server Config"))
s.addremove = false
s.dynamic = false

local types_dir = "/usr/lib/lua/luci/model/cbi/" .. api.appname .. "/server/type/"
s.val = m:get(arg[1]) or {}
s.val["type"] = "sing-box"

local o = s:option(Flag, "enable", translate("Enable"))
o.default = "1"
o.rmempty = false

o = s:option(Value, "remarks", translate("Remarks"))
o.default = translate("Remarks")
o.rmempty = false
o.validate = function(self, value)
	local v = api.trim(tostring(value or ""))
	if v == "" then
		return nil, translate("Remark cannot be empty.")
	end
	return v
end

o = s:option(Value, "type", "")
o.template = m:template_path("/cbi/hidevalue")
o.default = "sing-box"
o.rmempty = false
o.forcewrite = true
o.cfgvalue = function()
	return "sing-box"
end
o.formvalue = function()
	return "sing-box"
end
o.write = function(self, section)
	if self.map:get(section, "type") ~= "sing-box" then
		self.map.changed = true
		self.map:set(section, "type", "sing-box")
	end
end

if not api.fs.access(types_dir) then
	local info = debug and debug.getinfo and debug.getinfo(1, "S")
	local src = info and info.source and info.source:match("^@(.+)/[^/]+$")
	if src then types_dir = src .. "/type/" end
end
local type_table = {}
local type_iter = api.fs.dir(types_dir)
if type_iter then
	for filename in type_iter do
		if filename:match("^%d+_") then
			table.insert(type_table, filename)
		end
	end
end
table.sort(type_table, function(a, b)
	return tonumber(a:match("^%d+")) < tonumber(b:match("^%d+"))
end)

for _, value in ipairs(type_table) do
	local p_func = loadfile(types_dir .. value)
	if p_func then
		setfenv(p_func, getfenv(1))(m, s)
	end
end

m:appendTemplate("/server/config_footer", {section = arg[1]})

return api.return_map(m)
