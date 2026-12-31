api = require "luci.kwall.api"
api.set_default_cbi()

m = Map(api.s_config)
m.redirect = api.url("server")

if not arg[1] or not m:get(arg[1]) then
	luci.http.redirect(m.redirect)
	return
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
