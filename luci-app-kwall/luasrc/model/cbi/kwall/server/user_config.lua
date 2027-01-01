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

local function b64_decoded_len(raw)
	return api.base64_decoded_byte_len(raw)
end

local function inspect_user_server_refs(uid)
	local info = { pass_srv = nil, ss2022_bytes = nil, ss2022_srv = nil, wg_srv = nil }
	m.uci:foreach("kwall_server", "server", function(sv)
		if sv.custom == "1" then return end
		local ulist = sv.users
		local hit = false
		if type(ulist) == "table" then
			for _, x in ipairs(ulist) do if x == uid then hit = true; break end end
		elseif type(ulist) == "string" then
			for x in ulist:gmatch("[^,%s]+") do if x == uid then hit = true; break end end
		end
		if not hit then return end
		local rmk = tostring(sv.remarks or sv[".name"])
		local p = tostring(sv.protocol or ""):lower()
		if p == "trojan" or p == "hysteria2" or p == "anytls" or p == "naive" then
			info.pass_srv = info.pass_srv or rmk
		elseif p == "shadowsocks" and tostring(sv.method or "none") ~= "none" then
			info.pass_srv = info.pass_srv or rmk
			local ml = tostring(sv.method or ""):lower()
			if ml:find("^2022%-blake3%-") then
				info.ss2022_srv = info.ss2022_srv or rmk
				info.ss2022_bytes = ml:find("aes%-128", 1) and 16 or 32
			end
		elseif p == "wireguard" then
			info.wg_srv = info.wg_srv or rmk
		end
	end)
	return info
end

local ref_info = inspect_user_server_refs(arg[1])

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
o.pw_validate_empty = true
o.validate = function(self, value)
	local p = tostring(value or "")
	if p:find("%c") then
		return nil, translate("Password cannot contain control characters.")
	end
	local pt = api.trim(p)
	if pt == "" then
		if ref_info.pass_srv then
			return nil, translatef("Password cannot be empty because this user is authorized by server '%s'.", ref_info.pass_srv)
		end
		return ""
	end
	if ref_info.ss2022_bytes and b64_decoded_len(pt) ~= ref_info.ss2022_bytes then
		return nil, translatef("SS-2022 key must be valid Base64 of %d bytes.", ref_info.ss2022_bytes)
	end
	return p
end

o = s:option(Value, "uuid", "UUID")
o.default = api.gen_uuid()
o.rmempty = false
o.forcewrite = true
o.validate = function(self, value)
	local u = api.trim(tostring(value or ""))
	if not u:match("^[0-9a-fA-F]%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$") then
		return nil, translate("Invalid UUID format.")
	end
	return u:lower()
end

o = s:option(Value, "wireguard_public_key", "Wireguard " .. translate("Public Key"))
o.pw_validate_empty = true
o.validate = function(self, value)
	local v = api.trim(tostring(value or ""))
	if v == "" then
		if ref_info.wg_srv then
			return nil, translatef("WireGuard Public Key cannot be empty because this user is authorized by WireGuard server '%s'.", ref_info.wg_srv)
		end
		return ""
	end
	if b64_decoded_len(v) ~= 32 then
		return nil, translate("WireGuard key must be a valid 32-byte Base64 string.")
	end
	return v
end

o = s:option(Value, "wireguard_private_key", "Wireguard " .. translate("Private Key"))
o.password = true
o.validate = function(self, value)
	local v = api.trim(tostring(value or ""))
	if v == "" then return "" end
	if b64_decoded_len(v) ~= 32 then
		return nil, translate("WireGuard key must be a valid 32-byte Base64 string.")
	end
	return v
end

o = s:option(Value, "wireguard_pre_shared_key", "Wireguard " .. translate("Pre shared key"))
o.password = true
o.validate = function(self, value)
	local v = api.trim(tostring(value or ""))
	if v == "" then return "" end
	if b64_decoded_len(v) ~= 32 then
		return nil, translate("WireGuard key must be a valid 32-byte Base64 string.")
	end
	return v
end

o = s:option(DynamicList, "allowed_ips", "Wireguard " .. translate("Allowed IPs"))
o.placeholder = "10.7.0.2/32"
o.pw_validate_empty = true
o.validate = function(self, value)
	local arr = type(value) == "table" and value or { value }
	local out = {}
	for _, raw in ipairs(arr) do
		local v = api.normalize_net_token(raw or "", "nospace")
		if v ~= "" then
			if not (api.datatypes.ipmask4(v) or api.datatypes.ipmask6(v) or api.datatypes.ip4addr(v) or api.datatypes.ip6addr(v)) then
				return nil, translatef("Invalid Allowed IPs entry: %s", v)
			end
			out[#out + 1] = v
		end
	end
	if #out == 0 then
		if ref_info.wg_srv then
			return nil, translatef("WireGuard Allowed IPs cannot be empty because this user is authorized by WireGuard server '%s'.", ref_info.wg_srv)
		end
		return ""
	end
	return (type(value) == "table") and out or out[1]
end

m:appendTemplate("/server/config_footer", { section = arg[1] })

return api.return_map(m)
