api = require "luci.kwall.api"
api.set_default_cbi()

m = Map()
m.redirect = api.url("node_list")

if not arg[1] then
	luci.http.redirect(m.redirect)
	return
end

local VALID_DRAFT_PROTOS = {
	socks = "SOCKS5", http = "HTTP", shadowsocks = "Shadowsocks", vmess = "VMess", vless = "VLESS",
	trojan = "Trojan", hysteria2 = "Hysteria2", tuic = "TUIC", anytls = "AnyTLS", wireguard = "WireGuard",
	warp = "Cloudflare WARP", masque = "Cloudflare MASQUE", ssh = "SSH", naive = "NaiveProxy",
	_urltest = "URLTest", _iface = "Interface", custom_json = "Custom JSON",
}

if not m:get(arg[1]) then
	if not api.is_ephemeral_draft_id(arg[1], "new_") then
		luci.http.redirect(m.redirect)
		return
	end
	local http = require "luci.http"
	local post_proto = api.trim(http.formvalue("cbid." .. m.config .. "." .. arg[1] .. ".singbox_protocol") or ""):lower()
	local q_proto = (VALID_DRAFT_PROTOS[post_proto] and post_proto) or api.trim(http.formvalue("pw_protocol") or http.formvalue("protocol") or ""):lower()
	if not VALID_DRAFT_PROTOS[q_proto] then q_proto = "vless" end
	local q_group = api.trim(http.formvalue("group") or "")
	if q_group:lower() == "default" then q_group = "" end
	local q_rmk = api.trim(http.formvalue("remarks") or "")
	if q_rmk == "" then
		if q_proto == "_urltest" then
			q_rmk = translate("URLTest")
		elseif q_proto == "_iface" then
			q_rmk = translate("Custom Interface")
		elseif q_proto == "custom_json" then
			q_rmk = translate("Custom Outbound JSON")
		else
			q_rmk = VALID_DRAFT_PROTOS[q_proto] or "VLESS"
		end
	end
	local draft_defs = {
		type = "sing-box",
		add_mode = "1",
		protocol = q_proto,
		remarks = q_rmk,
		group = (q_group ~= "") and q_group or nil,
	}
	if q_proto == "trojan" or q_proto == "anytls" then
		draft_defs.tls = "1"
	elseif q_proto == "masque" then
		draft_defs.masque_network = "h3"
	elseif q_proto == "_urltest" then
		draft_defs.node_add_mode = "manual"
	end
	for _, qk in ipairs({ "address", "port", "method", "tls", "tls_serverName", "tls_allowInsecure" }) do
		local qv = api.trim(http.formvalue(qk) or "")
		if qv ~= "" then draft_defs[qk] = qv end
	end
	api.prepare_ephemeral_cbi_draft(m, arg[1], "nodes", draft_defs, {
		seed_key = "kwl_seed_" .. arg[1],
	})
end

if m:get(arg[1], "protocol") == "_shunt" then
	luci.http.redirect(api.url("simple_shunt") .. "?tab=rules")
	return
end

m:appendTemplate("/node_config/header", {section = arg[1]})
m:appendTemplate("/cbi/nodes_multivalue_com")
m:appendTemplate("/cbi/nodes_listvalue_com")

groups = {}
m:foreach("nodes", function(s)
	if s[".name"] ~= arg[1] and s.protocol ~= "_shunt" then
		if s.group and s.group ~= "" then
			groups[s.group] = true
		end
	end
end)

local s = m:section(NamedSection, arg[1], "nodes", translate("Node Config"))
s.addremove = false
s.dynamic = false

local o = s:option(DummyValue, "kwall", "　")
o.rawhtml  = true
o.template = m:template_path("/node_config/link_share_man")
o.value = arg[1]

o = s:option(Value, "remarks", translate("Node Remarks"))
o.default = translate("Remarks")
o.rmempty = false
o.pw_validate_empty = true
o.validate = function(self, value)
	local v = api.trim(tostring(value or ""))
	if v == "" then
		return nil, translate("Remark cannot be empty.")
	end
	return v
end

o = s:option(Value, "group", translate("Group Name"))
o.default = ""
o:value("", translate("default"))
for k, v in pairs(groups) do
	o:value(k)
end
o.write = function(self, section, value)
	value = api.trim(value)
	local lower = value:lower()

	if lower == "" or lower == "default" then
		return m:del(section, self.option)
	end

	for _, v in ipairs(self.keylist or {}) do
		if v:lower() == lower then
			return m:set(section, self.option, v)
		end
	end
	m:set(section, self.option, value)
end

local types_dir = "/usr/lib/lua/luci/model/cbi/" .. api.appname .. "/client/type/"
s.val = m:get(arg[1]) or {}
if s.val["type"] == "Socks" then
	m:set(arg[1], "type", "sing-box")
	if not s.val["protocol"] or s.val["protocol"] == "" then
		m:set(arg[1], "protocol", "socks")
		s.val["protocol"] = "socks"
	end
end
s.val["type"] = "sing-box"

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

local _committed_before_edit = nil
if m:get(arg[1], "add_mode") == "2" then
	local fresh_cur = api.uci_lib and api.uci_lib.cursor() or require("luci.model.uci").cursor()
	_committed_before_edit = fresh_cur:get_all(m.config, arg[1])
end

function m.on_after_save(self)
	if not _committed_before_edit or tostring(_committed_before_edit.add_mode) ~= "2" then
		return
	end
	local staged = self.uci:get_all(self.config, arg[1]) or {}
	local locked = api.parse_user_edited_set(_committed_before_edit.user_edited)
	local orig = (_committed_before_edit.sub_orig and api.jsonc.parse(_committed_before_edit.sub_orig)) or {}
	if type(orig) ~= "table" then orig = {} end

	local function val_eq(a, b)
		if type(a) ~= type(b) then return tostring(a or "") == tostring(b or "") end
		if type(a) == "table" then
			if #a ~= #b then return false end
			for i = 1, #a do
				if tostring(a[i]) ~= tostring(b[i]) then return false end
			end
			return true
		end
		return tostring(a or "") == tostring(b or "")
	end

	local changed = false
	local keys_union = {}
	local skip_lock_keys = { user_edited = true, sub_orig = true, add_mode = true, add_from = true, is_fav = true }
	for k, _ in pairs(_committed_before_edit) do
		if k:sub(1, 1) ~= "." and not skip_lock_keys[k] then
			keys_union[k] = true
		end
	end
	for k, _ in pairs(staged) do
		if k:sub(1, 1) ~= "." and not skip_lock_keys[k] then
			keys_union[k] = true
		end
	end

	for k, _ in pairs(keys_union) do
		if not val_eq(_committed_before_edit[k], staged[k]) then
			if orig[k] == nil then
				orig[k] = (_committed_before_edit[k] ~= nil) and _committed_before_edit[k] or "__nil__"
			end
			locked[k] = true
			changed = true
		end
	end

	if changed then
		local locked_str = api.format_user_edited_str(locked)
		if locked_str ~= "" then
			self.uci:set(self.config, arg[1], "user_edited", locked_str)
			self.uci:set(self.config, arg[1], "sub_orig", api.jsonc.stringify(orig))
			self.uci:save(self.config)
		end
	end
end

m:appendTemplate("/node_config/footer", {section = arg[1]})

return api.return_map(m)
