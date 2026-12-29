local api = require "luci.kwall.api"
api.set_default_cbi()

m = Map(api.s_config, translate("Server-Side"))

t = m:section(NamedSection, "global", "global", translate("Server-Side"),
	(api.get_singbox_version_alert_html() or "") ..
	string.format(
		'<div style="display:flex;flex-wrap:wrap;gap:8px;"><input type="button" class="btn cbi-button cbi-button-neutral" onclick="location.href=\'%s\'" value="← %s" /><input type="button" class="btn cbi-button cbi-button-neutral" onclick="location.href=\'%s\'" value="%s" /></div>',
		api.url("settings"), translate("Back to Client Settings"),
		api.url("other") .. "?tab=maintain", translate("System & Maintain")))
t.anonymous = true
t.addremove = false

local orig_srv_enable = m:get("global", "enable") or "0"
e = t:option(Flag, "enable", translate("Enable"))
e.rmempty = false
e.write = function(self, section, value)
	local nv = (tostring(value or "0") == "1") and "1" or "0"
	Flag.write(self, section, nv)
	if nv ~= orig_srv_enable then
		self.map.pw_menu_changed = true
	end
end

e = t:option(Value, "start_delay", translate("Delay Start"), translate("Units:seconds"))
e.default = "5"
e.datatype = "range(0,600)"
e.rmempty = false


s_server = m:section(TypedSection, "server", translate("Servers Manager"))
s_server.anonymous = true
s_server.addremove = true
s_server.sortable = true
s_server.template = "cbi/tblsection"
s_server.extedit = api.url("server_config", "%s")
function s_server.create(self, section)
	local uid = api.gen_random_char()
	TypedSection.create(self, uid)
	m.uci:save(m.config)
	luci.http.redirect(self.extedit:format(uid))
end
function s_server.remove(self, section)
	return TypedSection.remove(self, section)
end

e = s_server:option(Flag, "enable", translate("Enable"))
e.rmempty = false

e = s_server:option(DummyValue, "status", translate("Status"))
e.rawhtml = true
e.cfgvalue = function(t, n)
	return string.format('<span class="_servers_status pw-pill pw-pill-slate">%s</span>', translate("Collecting data..."))
end

e = s_server:option(DummyValue, "remarks", translate("Remarks"))
e.width = "15%"

e = s_server:option(DummyValue, "type", translate("Type"))
e.width = "20%"
e.cfgvalue = function(t, n)
	local str = ""
	local type = m:get(n, "type") or ""
	if type == "sing-box" then
		local protocol = m:get(n, "protocol") or ""
		local custom = m:get(n, "custom") or "0"
		if custom == "1" then
			protocol = translate("Custom Config")
		elseif protocol == "vmess" then
			protocol = "VMess"
		elseif protocol == "vless" then
			protocol = "VLESS"
		elseif protocol == "shadowsocks" then
			protocol = "SS"
		elseif protocol == "wireguard" then
			protocol = "WG"
		elseif protocol == "hysteria" then
			protocol = "HY"
		elseif protocol == "hysteria2" then
			protocol = "HY2"
		elseif protocol == "anytls" then
			protocol = "AnyTLS"
		else
			protocol = protocol:gsub("^%l", string.upper)
		end
		type = "Sing-Box " .. protocol
	end
	str = str .. translate(type)
	return str
end

e = s_server:option(DummyValue, "port", translate("Port"))

e = s_server:option(Flag, "log", translate("Log"))
e.default = "0"
e.rmempty = false

m:appendTemplate("/cbi/sortable", {sectiontype = s_server.sectiontype})

m:appendTemplate("/server/server_list_status", {sectiontype = s_server.sectiontype})

s_user = m:section(TypedSection, "user", translate("Users Manager"))
s_user.anonymous = true
s_user.addremove = true
s_user.sortable = true
s_user.template = "cbi/tblsection"
s_user.extedit = api.url("server_user_config", "%s")
s_user.create = function(e, section)
	local uid = api.gen_random_char()
	TypedSection.create(e, uid)
	m.uci:save(m.config)
	luci.http.redirect(e.extedit:format(uid))
end
s_user.remove = function(self, section)
	local sec = m:get(section) or {}
	if sec[".type"] == self.sectiontype then
		m:foreach("server", function(sv)
			if sv.user and section == sv.user then
				m:del(sv[".name"], "user")
			end
			local raw_users = sv.users
			if raw_users then
				local list = (type(raw_users) == "table") and raw_users or { raw_users }
				local remaining = {}
				local changed = false
				for _, u in ipairs(list) do
					if u == section then
						changed = true
					elseif u and u ~= "" then
						remaining[#remaining + 1] = u
					end
				end
				if changed then
					if #remaining > 0 then
						m:set(sv[".name"], "users", remaining)
					else
						m:del(sv[".name"], "users")
					end
				end
			end
		end)
		return TypedSection.remove(self, section)
	end
end

e = s_user:option(DummyValue, "username", translate("Username"))
e.width = "25%"

e = s_user:option(DummyValue, "password", translate("Password"))
e.width = "25%"
e.cfgvalue = function(self, section)
	local v = m:get(section, "password")
	return (v and v ~= "") and "••••••" or "-"
end

e = s_user:option(DummyValue, "uuid", "UUID")
e.width = "25%"

m:appendTemplate("/cbi/sortable", {sectiontype = s_user.sectiontype})

m:appendTemplate("/server/log")

return api.return_map(m)
