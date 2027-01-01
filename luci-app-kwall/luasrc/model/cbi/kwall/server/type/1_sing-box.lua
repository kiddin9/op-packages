local api = api or require "luci.kwall.api"
local singbox_bin = api.finded_com("sing-box")

if not singbox_bin then
	return
end

-- [[ Sing-Box ]]
local m, s1 = ...
local type_name = "sing-box"
local o

s1.fields["type"]:value(type_name, "Sing-Box")
if not s1.fields["type"].default then
	s1.fields["type"].default = type_name
end

if not s1.val["type"] then
	s1.val["type"] = type_name
end

if s1.val["type"] and s1.val["type"] ~= type_name then
	return
end

local s = NamedSection(m, arg[1], "tmp_" .. s1.sectiontype)
s.parent = s1
s.type_name = type_name
s.option_prefix = "singbox_"
api.set_type_cbi(s)

local singbox_tags = api.get_singbox_tags()

local sb_ver_ok, local_version = api.check_singbox_version()
local version_ge_1_15_0 = sb_ver_ok and api.compare_versions(local_version, ">=", "1.15.0") or false
local is_sb_extended = api.is_singbox_extended(local_version)
if not sb_ver_ok then
	s1.description = api.get_singbox_version_alert_html()
end

local ss_method_list = {
	"none", "aes-128-gcm", "aes-192-gcm", "aes-256-gcm", "chacha20-ietf-poly1305", "xchacha20-ietf-poly1305",
	"2022-blake3-aes-128-gcm", "2022-blake3-aes-256-gcm", "2022-blake3-chacha20-poly1305"
}

local function b64_decoded_len(raw)
	return api.base64_decoded_byte_len(raw)
end

local function check_ss2022_psk(method, pwd)
	local m_low = tostring(method or ""):lower()
	if not m_low:find("^2022%-blake3%-") then return true end
	local need = m_low:find("aes%-128", 1) and 16 or 32
	local s_pw = api.trim(tostring(pwd or ""))
	if s_pw == "" then return false, need end
	for part in s_pw:gmatch("[^:]+") do
		if b64_decoded_len(part) ~= need then return false, need end
	end
	return true, need
end

local function get_cur_proto(section)
	local pf = s.fields["protocol"]
	local pv = pf and pf:formvalue(section)
	if not pv or pv == "" then pv = m:get(section, "protocol") or "vless" end
	return tostring(pv):lower()
end

local function parse_selected_users(val)
	local out, seen = {}, {}
	if type(val) == "table" then
		for _, u in ipairs(val) do
			local k = api.trim(tostring(u or ""))
			if k ~= "" and not seen[k] then seen[k] = true; out[#out + 1] = k end
		end
	elseif type(val) == "string" then
		for k in val:gmatch("[^,%s]+") do
			if k ~= "" and not seen[k] then seen[k] = true; out[#out + 1] = k end
		end
	end
	return out
end

local USER_REQ_SRV_PROTOS = {
	vmess = true, vless = true, trojan = true, naive = true,
	anytls = true, tuic = true, hysteria2 = true, wireguard = true,
}

o = s:option(Flag, "custom", translate("Use Custom Config"))

o = s:option(TextValue, "custom_config", translate("Custom Config") .. " (JSON)")
o.rows = 10
o.wrap = "off"
o.rmempty = false
o:depends({ custom = true })
o.datatype = "json"
local o_validate = o.validate
o.validate = function(self, value)
	local v = o_validate(self, value)
	if v then return v end
	return nil, translate("Custom Config") .. " " .. translate("Must be JSON text!")
end
o.cfgvalue = function(self, section)
	local config_str = m:get(section, "config_str")
	if config_str then
		return api.base64Decode(config_str)
	end
end
o.write = function(self, section, value)
	m:set(section, "config_str", api.base64Encode(value) or "")
end

local has_quic_support = (singbox_tags:find("with_quic") ~= nil)
local has_upstream_masque = ((not is_sb_extended) and version_ge_1_15_0 and has_quic_support)

o = s:option(ListValue, "protocol", translate("Protocol"))
o:value("direct", translate("Direct"))
o:value("mixed", translate("Mixed (HTTP + SOCKS5)"))
o:value("socks", "Socks")
o:value("http", "HTTP")
o:value("shadowsocks", "Shadowsocks")
o:value("vmess", "Vmess")
o:value("vless", "VLESS")
o:value("trojan", "Trojan")
if has_quic_support then
	o:value("naive", "Naive")
end
o:value("anytls", "AnyTLS")
o:depends({ custom = false })

o = s:option(Value, "port", translate("Listen Port"))
o.datatype = "port"
o.rmempty = false
o:depends({ custom = false })
o.validate = function(self, value, section)
	local v = api.normalize_net_token(value or "", "port")
	if not api.datatypes.port(v) or tonumber(v) == 0 then
		return nil, translate("Listen Port is required (1-65535).")
	end
	local en_f = s1.fields["enable"]
	local is_en = (not en_f) or (tostring(en_f:formvalue(section) or "0") == "1")
	if is_en then
		local conflict_rmk = nil
		m.uci:foreach(m.config, "server", function(sv)
			if sv[".name"] ~= section and sv.enable ~= "0" and sv.custom ~= "1" and tostring(sv.port or "") == v then
				conflict_rmk = sv.remarks or sv[".name"]
				return false
			end
		end)
		if conflict_rmk then
			return nil, translatef("Listen Port %s is already used by server instance '%s'.", v, conflict_rmk)
		end
	end
	return v
end

o = s:option(MultiValue, "users", translate("User"))
o.cast = "table"
o.pw_validate_empty = true
for i, v in ipairs(user_list) do
	o:value(v[".name"], v.username)
end
o:depends({ protocol = "mixed" })
o:depends({ protocol = "socks" })
o:depends({ protocol = "http" })
o:depends({ protocol = "shadowsocks" })
o:depends({ protocol = "vmess" })
o:depends({ protocol = "vless" })
o:depends({ protocol = "trojan" })
if has_quic_support then
	o:depends({ protocol = "naive" })
end
o:depends({ protocol = "anytls" })
o.validate = function(self, value, section)
	local proto = get_cur_proto(section)
	local sel = parse_selected_users(value)
	if USER_REQ_SRV_PROTOS[proto] and #sel == 0 then
		return nil, translate("Please select at least one authorized user.")
	end
	local ss_m = ""
	if proto == "shadowsocks" then
		ss_m = (s.fields["ss_method"] and s.fields["ss_method"]:formvalue(section)) or m:get(section, "method") or "none"
	end
	for _, uid in ipairs(sel) do
		local u = m:get(uid) or {}
		local uname = tostring(u.username or uid)
		if proto == "trojan" or proto == "hysteria2" or proto == "anytls" or proto == "naive" then
			if api.trim(tostring(u.password or "")) == "" then
				return nil, translatef("Selected user '%s' has no password configured, which is required by %s.", uname, proto:upper())
			end
		elseif proto == "shadowsocks" and ss_m ~= "none" then
			local upw = api.trim(tostring(u.password or ""))
			if upw == "" then
				return nil, translatef("Selected user '%s' has no password configured, which is required by %s.", uname, "Shadowsocks")
			end
			if ss_m:find("^2022%-blake3%-") then
				local ok_u, need_b = check_ss2022_psk(ss_m, upw)
				if not ok_u then
					return nil, translatef("Selected user '%s' password must be valid Base64 of %d bytes for SS-2022.", uname, need_b)
				end
			end
		elseif proto == "wireguard" then
			if b64_decoded_len(u.wireguard_public_key) ~= 32 then
				return nil, translatef("Selected user '%s' must have a valid 32-byte Base64 WireGuard Public Key.", uname)
			end
			local aips = u.allowed_ips
			local has_aip = (type(aips) == "table" and #aips > 0) or (type(aips) == "string" and api.trim(aips) ~= "")
			if not has_aip then
				return nil, translatef("Selected user '%s' must have WireGuard Allowed IPs configured.", uname)
			end
		end
	end
	if #sel == 0 then return "" end
	return value
end

if has_quic_support then
	-- tuic
	s.fields["protocol"]:value("tuic", "TUIC")
	s.fields["users"]:depends({ protocol = "tuic" })

	o = s:option(ListValue, "tuic_congestion_control", translate("Congestion control algorithm"))
	o.default = "cubic"
	o:value("bbr", translate("BBR"))
	o:value("cubic", translate("CUBIC"))
	o:value("new_reno", translate("New Reno"))
	o:depends({ protocol = "tuic" })

	o = s:option(Flag, "tuic_zero_rtt_handshake", translate("Enable 0-RTT QUIC handshake"))
	o.default = "0"
	o:depends({ protocol = "tuic" })

	o = s:option(Value, "tuic_heartbeat", translate("Heartbeat interval(second)"))
	o.datatype = "uinteger"
	o.default = "3"
	o:depends({ protocol = "tuic" })

	o = s:option(ListValue, "tuic_alpn", translate("QUIC TLS ALPN"))
	o.default = "default"
	o:value("default", translate("Default"))
	o:value("h3")
	o:value("h2")
	o:value("h3,h2")
	o:value("http/1.1")
	o:value("h2,http/1.1")
	o:value("h3,h2,http/1.1")
	o:value("spdy/3.1")
	o:value("h3,spdy/3.1")
	o:depends({ protocol = "tuic" })

	-- hysteria2
	s.fields["protocol"]:value("hysteria2", "Hysteria2")
	s.fields["users"]:depends({ protocol = "hysteria2" })

	o = s:option(ListValue, "hysteria2_obfs_type", translate("Obfs Type"))
	o:value("", translate("Disable"))
	o:value("salamander")
	o:depends({ protocol = "hysteria2" })

	o = s:option(Value, "hysteria2_obfs_password", translate("Obfs Password"))
	o.password = true
	o.rmempty = false
	o:depends({ hysteria2_obfs_type = "salamander" })
	o.validate = function(self, value)
		local v = api.trim(tostring(value or ""))
		if v == "" then
			return nil, translate("Obfs Password cannot be empty when Salamander is enabled.")
		end
		return v
	end

	o = s:option(Flag, "hysteria2_ignore_client_bandwidth", translate("Client BBR Flow Control"), translate("Commands the client to use the BBR flow control algorithm"))
	o.default = "0"
	o:depends({ protocol = "hysteria2" })

	o = s:option(Value, "hysteria2_up_mbps", translate("Max upload Mbps"))
	o.datatype = "uinteger"
	o.placeholder = "100"
	o:depends({ protocol = "hysteria2", hysteria2_ignore_client_bandwidth = false })

	o = s:option(Value, "hysteria2_down_mbps", translate("Max download Mbps"))
	o.datatype = "uinteger"
	o.placeholder = "300"
	o:depends({ protocol = "hysteria2", hysteria2_ignore_client_bandwidth = false })

	o = s:option(ListValue, "hysteria2_bbr_profile", translate("BBR Congestion Profile"))
	o.default = ""
	o:value("", translate("Default") .. " (" .. translate("standard") .. ")")
	o:value("conservative", translate("conservative"))
	o:value("standard", translate("standard"))
	o:value("aggressive", translate("aggressive"))
	o:depends({ protocol = "hysteria2" })
end

o = s:option(ListValue, "d_protocol", translate("Destination protocol"))
o:value("tcp", "TCP")
o:value("udp", "UDP")
o:value("tcp,udp", "TCP,UDP")
o:depends({ protocol = "direct" })

o = s:option(Value, "d_address", translate("Destination address"))
o.rmempty = false
o.placeholder = "192.168.1.10 / example.com"
o:depends({ protocol = "direct" })
o.validate = function(self, value)
	local v = api.normalize_net_token(value or "", "nospace"):gsub("^%[", ""):gsub("%]$", "")
	if v == "" then
		return nil, translate("Destination address and valid port (1-65535) are required for Direct forwarding.")
	end
	if not (api.datatypes.hostname(v) or api.is_ip(v)) then
		return nil, translate("Not valid domain name or IP, please re-enter!")
	end
	return v
end

o = s:option(Value, "d_port", translate("Destination port"))
o.datatype = "port"
o.rmempty = false
o.placeholder = "8080"
o:depends({ protocol = "direct" })
o.validate = function(self, value)
	local v = api.normalize_net_token(value or "", "port")
	if not api.datatypes.port(v) or tonumber(v) == 0 then
		return nil, translate("Destination address and valid port (1-65535) are required for Direct forwarding.")
	end
	return v
end

o = s:option(Value, "decryption", translate("Encrypt Method"))
o.default = "none"
o:depends({ protocol = "vless" })

o = s:option(ListValue, "ss_method", translate("Encrypt Method"))
o.rewrite_option = "method"
for a, t in ipairs(ss_method_list) do o:value(t) end
o:depends({ protocol = "shadowsocks" })

o = s:option(Value, "ss_password", translate("Password"))
o.password = true
o.pw_validate_empty = true
o:depends({ protocol = "shadowsocks" })
o.validate = function(self, value, section)
	local meth = (s.fields["ss_method"] and s.fields["ss_method"]:formvalue(section)) or m:get(section, "method") or "none"
	local v = api.trim(tostring(value or ""))
	if meth == "none" then
		return v
	end
	local is_2022 = (meth:lower():find("^2022%-blake3%-") ~= nil)
	local sel_users = parse_selected_users(s.fields["users"] and s.fields["users"]:formvalue(section))
	if v == "" then
		if is_2022 or #sel_users == 0 then
			return nil, translate("Shadowsocks password/key cannot be empty.")
		end
		return ""
	end
	if v:find("%c") then
		return nil, translate("Password cannot contain control characters.")
	end
	if is_2022 then
		local ok_k, need_b = check_ss2022_psk(meth, v)
		if not ok_k then
			return nil, translatef("SS-2022 key must be valid Base64 of %d bytes.", need_b)
		end
	end
	return v
end

o = s:option(ListValue, "flow", translate("flow"))
o.default = ""
o:value("", translate("Disable"))
o:value("xtls-rprx-vision")
o:depends({ protocol = "vless", tls = true, transport = "tcp" })

-- [[ MASQUE ]] --
if has_upstream_masque then
	s.fields["protocol"]:value("masque", "MASQUE")
	s.fields["users"]:depends({ protocol = "masque" })

	o = s:option(Value, "masque_path", translate("MASQUE Path"))
	o:depends({ protocol = "masque" })

	o = s:option(DynamicList, "masque_address", translate("MASQUE Address"))
	o.rmempty = false
	o.placeholder = "10.0.0.1/24"
	o:depends({ protocol = "masque" })
	o.validate = function(self, value)
		local arr = type(value) == "table" and value or { value }
		local out = {}
		for _, raw in ipairs(arr) do
			local v = api.normalize_net_token(raw or "", "nospace")
			if v ~= "" then
				if not (api.datatypes.ipmask4(v) or api.datatypes.ipmask6(v)) then
					return nil, translate("Not valid IP format, please re-enter!")
				end
				out[#out + 1] = v
			end
		end
		if #out == 0 then
			return nil, translate("MASQUE Address cannot be empty.")
		end
		return (type(value) == "table") and out or out[1]
	end

	o = s:option(Value, "masque_mtu", "MTU")
	o.datatype = "uinteger"
	o.default = "1280"
	o:depends({ protocol = "masque" })
end

---- [[ TLS ]]
o = s:option(Flag, "tls", translate("TLS"))
o.default = "0"
o.validate = function(self, value, t)
	if value then
		local reality = s.fields["reality"] and s.fields["reality"]:formvalue(t) or nil
		local use_pem = s.fields["tls_use_pem"] and s.fields["tls_use_pem"]:formvalue(t) or nil
		if reality and reality == "1" then return value end
		if value == "1" and use_pem ~= "1" then
			local ca = s.fields["tls_certificateFile"] and s.fields["tls_certificateFile"]:formvalue(t) or ""
			local key = s.fields["tls_keyFile"] and s.fields["tls_keyFile"]:formvalue(t) or ""
			if ca == "" or key == "" then
				return nil, translate("Certificate and Private key path can not be empty!")
			end
		elseif value == "1" and use_pem == "1" then
			local ca = s.fields["tls_certificate"] and s.fields["tls_certificate"]:formvalue(t) or ""
			local key = s.fields["tls_key"] and s.fields["tls_key"]:formvalue(t) or ""
			if ca == "" or key == "" then
				return nil, translate("Certificate and Private key PEM can not be empty!")
			end
		end
		return value
	end
end
o:depends({ protocol = "http" })
o:depends({ protocol = "vmess" })
o:depends({ protocol = "vless" })
o:depends({ protocol = "trojan" })
o:depends({ protocol = "anytls" })

-- https://github.com/SagerNet/sing-box/commit/d2a04c4e41e6cef0937331cb6d10211f431caaab
if singbox_tags:find("with_utls") then
	-- [[ REALITY部分 ]] --
	o = s:option(Flag, "reality", translate("REALITY"))
	o.default = "0"
	o:depends({ protocol = "http", tls = true })
	o:depends({ protocol = "vmess", tls = true })
	o:depends({ protocol = "vless", tls = true })
	o:depends({ protocol = "trojan", tls = true })
	o:depends({ protocol = "anytls", tls = true })

	o = s:option(Value, "reality_private_key", translate("Private Key"))
	o.password = true
	o.rmempty = false
	o:depends({ reality = true })
	o.validate = function(self, value)
		local v = api.trim(tostring(value or ""))
		if v == "" or b64_decoded_len(v) ~= 32 then
			return nil, translate("REALITY Private Key must be a valid 32-byte Base64 key.")
		end
		return v
	end

	o = s:option(Value, "reality_shortId", translate("Short Id"))
	o.placeholder = "0123456789abcdef"
	o:depends({ reality = true })
	o.validate = function(self, value)
		local v = api.trim(tostring(value or ""))
		if v == "" then return "" end
		if #v > 16 or (#v % 2 ~= 0) or not v:match("^[0-9a-fA-F]+$") then
			return nil, translate("REALITY Short ID must be an even-length hex string (0-16 hex chars).")
		end
		return v:lower()
	end

	o = s:option(Value, "reality_handshake_server", translate("Handshake Server"))
	o.default = "google.com"
	o.rmempty = false
	o:depends({ reality = true })
	o.validate = function(self, value)
		local v = api.normalize_net_token(value or "", "nospace"):gsub("^%[", ""):gsub("%]$", "")
		if v == "" then
			return nil, translate("REALITY Handshake Server cannot be empty.")
		end
		if not (api.datatypes.hostname(v) or api.is_ip(v)) then
			return nil, translate("Not valid domain name or IP, please re-enter!")
		end
		return v
	end

	o = s:option(Value, "reality_handshake_server_port", translate("Handshake Server Port"))
	o.datatype = "port"
	o.default = "443"
	o.rmempty = false
	o:depends({ reality = true })
	o.validate = function(self, value)
		local v = api.normalize_net_token(value or "", "port")
		if not api.datatypes.port(v) or tonumber(v) == 0 then
			return nil, translate("Port is required (1-65535).")
		end
		return v
	end
end

o = s:option(ListValue, "alpn", translate("ALPN"))
o.default = "default"
o:value("default", translate("Default"))
o:value("h3")
o:value("h2")
o:value("h3,h2")
o:value("http/1.1")
o:value("h2,http/1.1")
o:value("h3,h2,http/1.1")
o:depends({ tls = true, reality = false })
if has_quic_support then
	o:depends({ protocol = "hysteria2" })
end

-- [[ TLS部分 ]] --

o = s:option(Flag, "tls_use_pem", translate("Use PEM"), translate("Use certificate and private key PEM content."))
o.default = "0"
o:depends({ tls = true, reality = false })
if has_quic_support then
	o:depends({ protocol = "naive" })
	o:depends({ protocol = "tuic" })
	o:depends({ protocol = "hysteria2" })
end
if has_upstream_masque then o:depends({ protocol = "masque" }) end

o = s:option(FileUpload, "tls_certificateFile", translate("Path to the certificate file"), translate("as:") .. "/etc/ssl/fullchain.crt")
o.rmempty = false
o.default = m:get(s.section, "tls_certificateFile") or "/etc/config/ssl/" .. arg[1] .. ".crt"
if o and o:formvalue(arg[1]) then o.default = o:formvalue(arg[1]) end
o:depends({ tls = true, reality = false, tls_use_pem = false })
if has_quic_support then
	o:depends({ protocol = "naive", tls_use_pem = false })
	o:depends({ protocol = "tuic", tls_use_pem = false })
	o:depends({ protocol = "hysteria2", tls_use_pem = false })
end
if has_upstream_masque then o:depends({ protocol = "masque", tls_use_pem = false }) end
o.validate = function(self, value, t)
	if value and value ~= "" then
		if not api.fs.access(value) then
			return nil, translate("Can't find this file!")
		end
		return value
	end
	return nil, translate("Certificate and Private key path can not be empty!")
end

o = s:option(FileUpload, "tls_keyFile", translate("Path to the private key file"), translate("as:") .. "/etc/ssl/private.key")
o.rmempty = false
o.default = m:get(s.section, "tls_keyFile") or "/etc/config/ssl/" .. arg[1] .. ".key"
if o and o:formvalue(arg[1]) then o.default = o:formvalue(arg[1]) end
o:depends({ tls = true, reality = false, tls_use_pem = false })
if has_quic_support then
	o:depends({ protocol = "naive", tls_use_pem = false })
	o:depends({ protocol = "tuic", tls_use_pem = false })
	o:depends({ protocol = "hysteria2", tls_use_pem = false })
end
if has_upstream_masque then o:depends({ protocol = "masque", tls_use_pem = false }) end
o.validate = function(self, value, t)
	if value and value ~= "" then
		if not api.fs.access(value) then
			return nil, translate("Can't find this file!")
		end
		return value
	end
	return nil, translate("Certificate and Private key path can not be empty!")
end

o = s:option(TextValue, "tls_certificate", translate("TLS Certificate (PEM)"), translate("Full certificate (chain), PEM format."))
o.default = ""
o.rmempty = false
o.rows = 5
o.wrap = "off"
o:depends({ tls_use_pem = true })
o.cfgvalue = function(self, section)
	return (m:get(section, "tls_certificate") or ""):gsub("\\n", "\n")
end
o.validate = function(self, value)
	value = api.trim(value or ""):gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("[ \t]*\n[ \t]*", "\n"):gsub("\n+", "\n")
	if value == "" then
		return nil, translate("Certificate and Private key PEM can not be empty!")
	end
	return value:gsub("\n", "\\n")
end

o = s:option(TextValue, "tls_key", translate("TLS Private Key (PEM)"), translate("Private key in PEM format."))
o.default = ""
o.rmempty = false
o.rows = 5
o.wrap = "off"
o:depends({ tls_use_pem = true })
o.cfgvalue = function(self, section)
	return (m:get(section, "tls_key") or ""):gsub("\\n", "\n")
end
o.validate = function(self, value)
	value = api.trim(value or ""):gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("[ \t]*\n[ \t]*", "\n"):gsub("\n+", "\n")
	if value == "" then
		return nil, translate("Certificate and Private key PEM can not be empty!")
	end
	return value:gsub("\n", "\\n")
end

o = s:option(Flag, "ech", translate("ECH"))
o.default = "0"
o:depends({ tls = true, flow = "", reality = false })
if has_quic_support then
	o:depends({ protocol = "naive" })
	o:depends({ protocol = "tuic" })
	o:depends({ protocol = "hysteria2" })
end
if has_upstream_masque then o:depends({ protocol = "masque" }) end

o = s:option(TextValue, "ech_key", translate("ECH Key"))
o.default = ""
o.rmempty = false
o.rows = 5
o.wrap = "off"
o:depends({ ech = true })
o.cfgvalue = function(self, section)
	return (m:get(section, "ech_key") or ""):gsub("\\n", "\n")
end
o.validate = function(self, value)
	value = api.trim(value or ""):gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("[ \t]*\n[ \t]*", "\n"):gsub("\n+", "\n")
	if value == "" then
		return nil, translate("ECH Key cannot be empty when ECH is enabled.")
	end
	return value:gsub("\n", "\\n")
end

o = s:option(ListValue, "transport", translate("Transport"))
o:value("tcp", "TCP")
if is_sb_extended then
	o:value("xhttp", "XHTTP")
end
o:value("http", "HTTP")
o:value("ws", "WebSocket")
o:value("httpupgrade", "HTTPUpgrade")
if singbox_tags:find("with_grpc") then
	o:value("grpc", "gRPC")
else
	o:value("grpc", "gRPC-lite")
end
o:depends({ protocol = "vmess" })
o:depends({ protocol = "vless" })
o:depends({ protocol = "trojan" })

-- [[ HTTP部分 ]]--

o = s:option(DynamicList, "http_host", translate("HTTP Host"))
o:depends({ transport = "http" })

o = s:option(Value, "http_path", translate("HTTP Path"))
o:depends({ transport = "http" })

-- [[ WebSocket部分 ]]--

o = s:option(Value, "ws_host", translate("WebSocket Host"))
o:depends({ transport = "ws" })

o = s:option(Value, "ws_path", translate("WebSocket Path"))
o:depends({ transport = "ws" })

o = s:option(Value, "ws_earlyDataHeaderName", translate("Early data header name"), translate("Recommended value: Sec-WebSocket-Protocol"))
o.placeholder = "Sec-WebSocket-Protocol"
o:depends({ transport = "ws" })

-- [[ HTTPUpgrade部分 ]]--

o = s:option(Value, "httpupgrade_host", translate("HTTPUpgrade Host"))
o:depends({ transport = "httpupgrade" })

o = s:option(Value, "httpupgrade_path", translate("HTTPUpgrade Path"))
o:depends({ transport = "httpupgrade" })

-- [[ gRPC部分 ]]--
o = s:option(Value, "grpc_serviceName", "ServiceName")
o:depends({ transport = "grpc" })

-- [[ XHTTP部分 (sing-box-extended) ]]--
if is_sb_extended then
	o = s:option(ListValue, "xhttp_mode", "XHTTP " .. translate("Mode"))
	o:depends({ transport = "xhttp" })
	o.default = "auto"
	o:value("auto")
	o:value("packet-up")
	o:value("stream-up")
	o:value("stream-one")

	o = s:option(Value, "xhttp_host", translate("XHTTP Host"))
	o:depends({ transport = "xhttp" })

	o = s:option(Value, "xhttp_path", translate("XHTTP Path"))
	o.placeholder = "/"
	o:depends({ transport = "xhttp" })

	o = s:option(Value, "xhttp_maxuploadsize", translate("maxUploadSize"))
	o.default = "1000000"
	o:depends({ transport = "xhttp" })

	o = s:option(Value, "xhttp_maxconcurrentuploads", translate("maxConcurrentUploads"))
	o.default = "10"
	o:depends({ transport = "xhttp" })
end

-- [[ Mux ]]--
o = s:option(Flag, "mux", translate("Multiplex") .. " (Mux)")
o.default = "0"
o.rmempty = false
o:depends({ protocol = "vmess" })
o:depends({ protocol = "vless", flow = "" })
o:depends({ protocol = "shadowsocks" })
o:depends({ protocol = "trojan" })

o = s:option(Flag, "mux_padding", translate("Padding"))
o.default = "0"
o:depends({ mux = true })

-- [[ TCP Brutal ]]--
o = s:option(Flag, "tcpbrutal", translate("TCP Brutal"))
o.default = "0"
o:depends({ mux = true })

o = s:option(Value, "tcpbrutal_up_mbps", translate("Max upload Mbps"))
o.default = "10"
o:depends({ tcpbrutal = true })

o = s:option(Value, "tcpbrutal_down_mbps", translate("Max download Mbps"))
o.default = "50"
o:depends({ tcpbrutal = true })

if singbox_tags:find("with_wireguard") then
	-- wireguard
	s.fields["protocol"]:value("wireguard", "WireGuard")
	s.fields["users"]:depends({ protocol = "wireguard" })

	o = s:option(Flag, "wireguard_system_interface", translate("System interface"))
	o.default = "0"
	o:depends({ protocol = "wireguard" })

	o = s:option(Value, "wireguard_mtu", "MTU")
	o.default = "1408"
	o:depends({ protocol = "wireguard" })

	o = s:option(DynamicList, "wireguard_local_address", translate("Local Address"))
	o.rmempty = false
	o.placeholder = "10.7.0.1/24"
	o:depends({ protocol = "wireguard" })
	o.validate = function(self, value)
		local arr = type(value) == "table" and value or { value }
		local out = {}
		for _, raw in ipairs(arr) do
			local v = api.normalize_net_token(raw or "", "nospace")
			if v ~= "" then
				if not (api.datatypes.ipmask4(v) or api.datatypes.ipmask6(v) or api.datatypes.ip4addr(v) or api.datatypes.ip6addr(v)) then
					return nil, translate("Not valid IP format, please re-enter!")
				end
				out[#out + 1] = v
			end
		end
		if #out == 0 then
			return nil, translate("WireGuard Local Address cannot be empty.")
		end
		return (type(value) == "table") and out or out[1]
	end

	o = s:option(Value, "wireguard_private_key", translate("Private Key"))
	o.password = true
	o.rmempty = false
	o:depends({ protocol = "wireguard" })
	o.validate = function(self, value)
		local v = api.trim(tostring(value or ""))
		if v == "" or b64_decoded_len(v) ~= 32 then
			return nil, translate("WireGuard Private Key must be a valid 32-byte Base64 key.")
		end
		return v
	end

	o = s:option(Value, "wireguard_public_key", translate("Public Key"))
	o:depends({ protocol = "wireguard" })
	o.validate = function(self, value)
		local v = api.trim(tostring(value or ""))
		if v == "" then return "" end
		if b64_decoded_len(v) ~= 32 then
			return nil, translate("WireGuard key must be a valid 32-byte Base64 string.")
		end
		return v
	end

	if is_sb_extended then
		o = s:option(Flag, "wireguard_amnezia", translate("AmneziaWG Obfuscation"))
		o.default = "0"
		o:depends({ protocol = "wireguard" })

		for _, ak in ipairs({ "jc", "jmin", "jmax", "s1", "s2", "s3", "s4", "h1", "h2", "h3", "h4" }) do
			o = s:option(Value, "amnezia_" .. ak, "Amnezia " .. ak:upper())
			o:depends({ protocol = "wireguard", wireguard_amnezia = true })
		end
	end
end

o = s:option(Flag, "firewall_allow", translate("Firewall Allow"))
o.default = "0"
o:depends({ custom = false })

o = s:option(Value, "firewall_allow_src", translate("Source zone"))
o.rmempty = not m.is_js_luci
o.nocreate = true
o.allowany = true
o.default = "wan"
o.template = "cbi/firewall_zonelist"
o:depends({ custom = false, firewall_allow = true })

o = s:option(Flag, "accept_lan", translate("Accept LAN Access"), translate("When selected, it can accessed lan , this will not be safe!"))
o.default = "0"
o:depends({ custom = false })

local nodes_table = {}
for k, e in ipairs(api.get_valid_nodes()) do
	if e.node_type == "normal" and e.type == type_name then
		nodes_table[#nodes_table + 1] = {
			id = e[".name"],
			remarks = e["remark"],
			group = e["group"]
		}
	end
end

o = s:option(ListValue, "outbound_node", translate("outbound node"))
o:value("", translate("Close"))
o:value("_socks", translate("Custom Socks"))
o:value("_http", translate("Custom HTTP"))
o:value("_iface", translate("Custom Interface"))
o.template = m:template_path("/cbi/nodes_listvalue")
o.group = {"","","",""}
for k, v in pairs(nodes_table) do
	o:value(v.id, v.remarks)
	o.group[#o.group+1] = (v.group and v.group ~= "") and v.group or translate("default")
end
o:depends({ custom = false })

o = s:option(Value, "outbound_node_address", translate("Address (Support Domain Name)"))
o.rmempty = false
o.placeholder = "127.0.0.1 / proxy.example.com"
o:depends({ outbound_node = "_socks" })
o:depends({ outbound_node = "_http" })
o.validate = function(self, value)
	local v = api.normalize_net_token(value or "", "nospace"):gsub("^%[", ""):gsub("%]$", "")
	if v == "" then
		return nil, translate("Server address cannot be empty.")
	end
	if not (api.datatypes.hostname(v) or api.is_ip(v)) then
		return nil, translate("Not valid domain name or IP, please re-enter!")
	end
	return v
end

o = s:option(Value, "outbound_node_port", translate("Port"))
o.datatype = "port"
o.rmempty = false
o.placeholder = "1080"
o:depends({ outbound_node = "_socks" })
o:depends({ outbound_node = "_http" })
o.validate = function(self, value)
	local v = api.normalize_net_token(value or "", "port")
	if not api.datatypes.port(v) or tonumber(v) == 0 then
		return nil, translate("Port is required (1-65535).")
	end
	return v
end

local o_ob_user = s:option(Value, "outbound_node_username", translate("Username"))
o_ob_user.pw_validate_empty = true
o_ob_user:depends({ outbound_node = "_socks" })
o_ob_user:depends({ outbound_node = "_http" })

local o_ob_pass = s:option(Value, "outbound_node_password", translate("Password"))
o_ob_pass.password = true
o_ob_pass.pw_validate_empty = true
o_ob_pass:depends({ outbound_node = "_socks" })
o_ob_pass:depends({ outbound_node = "_http" })

o_ob_user.validate = function(self, value, section)
	local u = api.trim(tostring(value or ""))
	local p = api.trim(tostring((o_ob_pass and o_ob_pass:formvalue(section)) or ""))
	if (u ~= "") ~= (p ~= "") then
		return nil, translate("Username and Password must both be filled or both left empty.")
	end
	return u
end
o_ob_pass.validate = function(self, value, section)
	local p = api.trim(tostring(value or ""))
	local u = api.trim(tostring((o_ob_user and o_ob_user:formvalue(section)) or ""))
	if (u ~= "") ~= (p ~= "") then
		return nil, translate("Username and Password must both be filled or both left empty.")
	end
	return p
end

o = s:option(Value, "outbound_node_iface", translate("Interface"))
o.rmempty = false
o:depends({ outbound_node = "_iface" })
local netdev_list = api.get_network_devices()
for _, d in ipairs(netdev_list) do
	o:value(d.name, d.label)
end
o.validate = function(self, value)
	local v = api.trim(tostring(value or ""))
	if v == "" or not v:match("^[%w%.%_%-:]+$") then
		return nil, translate("Select or enter a valid outbound interface name.")
	end
	return v
end

if is_sb_extended then
	o = s:option(Value, "limit_bandwidth", translate("Bandwidth Limit"),
		translate("Optional total bidirectional speed cap with per-IP fair queueing (e.g. 50 mbps or 100 mbps). Leave blank for unlimited."))
	o.placeholder = translate("e.g. 50 mbps")
	o:depends({ custom = false })

	o = s:option(Value, "limit_connections", translate("Max Concurrent Connections"),
		translate("Optional active connection ceiling to protect router memory against connection floods. Leave blank for unlimited."))
	o.datatype = "uinteger"
	o.placeholder = translate("e.g. 512")
	o:depends({ custom = false })
end

o = s:option(Flag, "log", translate("Log"))
o.default = "1"
o.rmempty = false

o = s:option(ListValue, "loglevel", translate("Log Level"))
o.default = "info"
o:value("debug")
o:value("info")
o:value("warn")
o:value("error")
o:depends({ log = true })

api.type_cbi_section(s1, s)
