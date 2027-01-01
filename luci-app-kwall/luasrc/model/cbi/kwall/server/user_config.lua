local api = require "luci.kwall.api"
api.set_default_cbi()

local m = Map(api.s_config)
m.redirect = api.url("server")

if not arg[1] then
	luci.http.redirect(m.redirect)
	return
end

if not m:get(arg[1]) then
	if not api.is_ephemeral_draft_id(arg[1], "usr_new_") then
		luci.http.redirect(m.redirect)
		return
	end
	api.prepare_ephemeral_cbi_draft(m, arg[1], "user", {})
end

local s = m:section(NamedSection, arg[1], "user", translate("User Config"))
s.addremove = false
s.dynamic = false

local o = s:option(Value, "username", translate("Username"))
o.datatype = "maxlength(64)"
o.rmempty = false
function o.validate(self, value, section)
	local u = api.trim(tostring(value or ""))
	if u == "" or u:find("[%c%s:]") then
		return nil, translate("Username cannot be empty or contain spaces, colons (:), or control characters.")
	end
	local exists = false
	m.uci:foreach("kwall_server", "user", function(s)
		if s[".name"] ~= section and s.username == u then
			exists = true
			return false
		end
	end)
	if exists then
		return nil, translate("This username already exists.")
	end
	return u
end

o = s:option(Value, "password", translate("Password"))
o.password = true
o.rmempty = true

o = s:option(Value, "uuid", "UUID")
o.datatype = "uuid"
o.default = api.gen_uuid()
o.rmempty = false
o.forcewrite = true

o = s:option(Value, "wireguard_public_key", "Wireguard " .. translate("Public Key"))
o.datatype = "base64"

o = s:option(Value, "wireguard_private_key", "Wireguard " .. translate("Private Key"))
o.password = true
o.datatype = "base64"

o = s:option(Value, "wireguard_pre_shared_key", "Wireguard " .. translate("Pre shared key"))
o.password = true
o.datatype = "base64"

o = s:option(DynamicList, "allowed_ips", "Wireguard " .. translate("Allowed IPs"))

m:appendTemplate("/include/crypto_gen_helper")

return api.return_map(m)
