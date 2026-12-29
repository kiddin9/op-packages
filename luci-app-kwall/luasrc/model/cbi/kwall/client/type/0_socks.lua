local api = api or require "luci.kwall.api"
if not api.finded_com("sing-box") then
	return
end

-- [[ Socks ]]
local m, s1 = ...
local type_name = "Socks"

s1.fields["type"]:value(type_name, "Socks")

if s1.val["type"] and s1.val["type"] ~= type_name then
	return
end

local s = NamedSection(m, arg[1], "tmp_" .. s1.sectiontype)
s.parent = s1
s.type_name = type_name
s.option_prefix = "socks_"
api.set_type_cbi(s)

o = s:option(ListValue, "del_protocol", "　") --始终隐藏，用于删除 protocol
o:depends({ __hide = "1" })
o.rewrite_option = "protocol"

o = s:option(Value, "address", translate("Address (Support Domain Name)"))
o.validate = function(self, value)
	local v = api.normalize_net_token(value or "", "nospace"):gsub("^%[", ""):gsub("%]$", "")
	if v ~= "" and (api.datatypes.hostname(v) or api.datatypes.ipaddr(v)) then
		return v
	end
	return nil, translate("Not valid domain name, please re-enter!")
end

o = s:option(Value, "port", translate("Port"))
o.validate = function(self, value)
	local v = api.normalize_net_token(value or "", "nospace")
	if api.datatypes.port(v) then return v end
	return nil, translate("Invalid port number.")
end

o = s:option(Value, "username", translate("Username"))

o = s:option(Value, "password", translate("Password"))
o.password = true

api.type_cbi_section(s1, s)
