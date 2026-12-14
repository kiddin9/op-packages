local api = require "luci.passwall.api"
api.set_default_cbi()

m = Map()
m.redirect = api.url("other") .. "?tab=Socks"

local sec_id = arg[1]
if not sec_id or not m:get(sec_id) then
	luci.http.redirect(m.redirect)
	return m
end

m:appendTemplate("/cbi/nodes_dynamiclist_com")
m:appendTemplate("/cbi/nodes_listvalue_com")

local has_singbox = api.finded_com("sing-box")
local has_xray = api.finded_com("xray")

local nodes_table = {}
for _, e in ipairs(api.get_valid_nodes()) do
	nodes_table[#nodes_table + 1] = e
end

local function next_free_socks_port(current_sid)
	local used = {}
	m:foreach("socks", function(sk)
		if sk[".name"] ~= current_sid then
			local p = tonumber(sk.port)
			if p then used[p] = true end
		end
	end)
	local candidate = 1081
	while used[candidate] do
		candidate = candidate + 1
	end
	return candidate
end

local function has_saved_manual_backups(section)
	local list = m:get(section, "autoswitch_backup_node")
	if type(list) == "table" then
		return #list > 0
	elseif type(list) == "string" then
		return api.trim(list) ~= ""
	end
	return false
end

local function has_custom_probe_overrides(section)
	local interval = m:get(section, "autoswitch_testing_time")
	local timeout = m:get(section, "autoswitch_connect_timeout")
	local retry = m:get(section, "autoswitch_retry_num")
	if interval and tostring(interval) ~= "30" then return true end
	if timeout and tostring(timeout) ~= "3" then return true end
	if retry and tostring(retry) ~= "1" then return true end
	return false
end

s = m:section(NamedSection, sec_id, "socks", translate("Socks Config"))
s.addremove = false
s.dynamic = false

---- 1. Enable & Primary Node
o = s:option(Flag, "enabled", translate("Enable"))
o.default = "1"
o.rmempty = false

if m:get("@global[0]", "socks_enabled") ~= "1" then
	local auto_socks_main = s:option(Flag, "_auto_enable_socks_main", translate("Also Enable Socks Main Switch"),
		translate("Socks main switch is currently off. Keep checked so this local proxy port starts immediately upon Save & Apply."))
	auto_socks_main.default = "1"
	auto_socks_main.rmempty = false
	auto_socks_main:depends("enabled", true)
	auto_socks_main.cfgvalue = function() return "1" end
	auto_socks_main.write = function(self)
		m:set("@global[0]", "socks_enabled", "1")
		self.map.changed = true
	end
	auto_socks_main.remove = function() end
end

local auto_switch_tip
local current_node = api.get_cache_var(sec_id)
if current_node and tonumber(m:get(sec_id, "enable_autoswitch") or 0) == 1 then
	local n = m:get(current_node)
	if n then
		local remarks = api.get_node_remarks(n)
		local url = api.url("node_config", n[".name"])
		auto_switch_tip = translatef("Current node: %s", string.format('<a href="%s">%s</a>', url, remarks))
	end
end

local socks_node = s:option(ListValue, "node", translate("Node"))
if auto_switch_tip then
	socks_node.description = auto_switch_tip
end
socks_node.template = m:template_path("/cbi/nodes_listvalue")
socks_node.group = { "" }
socks_node:value("default", translate("Follow Current Main Node"))
socks_node.default = "default"
socks_node.validate = function(self, value, section)
	if value == "default" and m:get("@global[0]", "node") == section then
		return nil, translate("This Socks instance is currently selected as the global outbound node and cannot be set to Follow Current Main Node.")
	end
	return value
end

---- 2. Listen Ports, Mixed Protocol, Bind Scope & Optional Authentication
local def_socks_port = next_free_socks_port(sec_id)
local o_port = s:option(Value, "port", translate("Listen Port"))
o_port.default = tostring(def_socks_port)
o_port.datatype = "range(1,65535)"
o_port.rmempty = false

if has_singbox or has_xray then
	local o_mixed = s:option(Flag, "mixed", translate("Mixed Port (SOCKS5 + HTTP)"),
		translate("Accept both SOCKS5 (with UDP) and HTTP/HTTPS requests on the single listen port above (automatically active on Sing-Box & Xray nodes)."))
	o_mixed.default = "1"
	o_mixed.rmempty = false
	o_mixed.forcewrite = true
	o_mixed.cfgvalue = function(self, section)
		local v = m:get(section, "mixed")
		return (v == nil) and "1" or v
	end
end

local enable_http
if has_singbox or has_xray then
	local saved_http = tonumber(m:get(sec_id, "http_port") or 0) or 0
	enable_http = s:option(Flag, "_enable_http", translate("Separate HTTP Port"),
		translate("Optional. Expose an additional standalone HTTP port (only needed when Mixed Port is disabled or when using a standalone non-Mixed core such as native Hysteria2)."))
	enable_http.default = "0"
	enable_http.rmempty = false
	enable_http.cfgvalue = function(self, section)
		local hp = tonumber(m:get(section, "http_port") or 0) or 0
		return (hp > 0) and "1" or "0"
	end
	enable_http.write = function(self, section, value)
		if value ~= self:cfgvalue(section) then self.map.changed = true end
		if value ~= "1" then m:set(section, "http_port", "0") end
	end
	enable_http.remove = function(self, section)
		if self:cfgvalue(section) ~= "0" then self.map.changed = true end
		m:set(section, "http_port", "0")
	end

	local cur_sp = tonumber(m:get(sec_id, "port")) or def_socks_port
	local rec_http = (cur_sp + 1000 <= 65535) and (cur_sp + 1000) or 8080
	o = s:option(Value, "http_port", "HTTP " .. translate("Listen Port"))
	o.datatype = "range(1,65535)"
	o.default = tostring(saved_http > 0 and saved_http or rec_http)
	o:depends("_enable_http", true)
	o.cfgvalue = function(self, section)
		local hp = tonumber(m:get(section, "http_port") or 0) or 0
		if hp > 0 then
			return tostring(hp)
		end
		local sp = tonumber(m:get(section, "port")) or def_socks_port
		return tostring((sp + 1000 <= 65535) and (sp + 1000) or 8080)
	end
	o.validate = function(self, value, section)
		local hp = tonumber(value)
		if not hp or hp < 1 or hp > 65535 then
			return nil, translate("Port must be between 1 and 65535.")
		end
		local sp = tonumber(o_port:formvalue(section) or m:get(section, "port"))
		if sp and hp == sp then
			return nil, translate("Separate HTTP port cannot be identical to Listen Port; enable Mixed Port above to share one port.")
		end
		return tostring(hp)
	end
	o.write = function(self, section, value)
		if enable_http and enable_http:formvalue(section) ~= "1" then
			return m:set(section, "http_port", "0")
		end
		return Value.write(self, section, value)
	end
	o.remove = function() end
end

o = s:option(Flag, "bind_local", translate("Bind Local"),
	translate("Listen on 0.0.0.0 by default so LAN devices can connect; enable to restrict to 127.0.0.1 (router localhost only)."))
o.default = "0"
o.rmempty = false

local o_auth = s:option(Flag, "enable_auth", translate("Enable Authentication"),
	translate("Require username and password on this instance (shared across Mixed, SOCKS5, and HTTP ports; recommended on shared LANs or remote access)."))
o_auth.default = "0"
o_auth.rmempty = false

local o_user = s:option(Value, "username", translate("Username"))
o_user:depends("enable_auth", true)
o_user.rmempty = false
o_user.validate = function(self, value)
	local u = api.trim(tostring(value or ""))
	if u == "" then
		return nil, translate("Username cannot be empty when authentication is enabled.")
	end
	if u:find(":", 1, true) or u:find("[%c%s]") then
		return nil, translate("Username cannot contain spaces, colons (:), or control characters.")
	end
	return u
end

local o_pass = s:option(Value, "password", translate("Password"))
o_pass.password = true
o_pass:depends("enable_auth", true)
o_pass.rmempty = false
o_pass.validate = function(self, value)
	local p = tostring(value or "")
	if api.trim(p) == "" then
		return nil, translate("Password cannot be empty when authentication is enabled.")
	end
	if p:find("%c") then
		return nil, translate("Password cannot contain control characters.")
	end
	return p
end

---- 3. Modernized Auto Switch (Aligned with Global Failover UX)
local o_as = s:option(Flag, "enable_autoswitch", translate("Auto Switch"))
o_as.default = "0"
o_as.rmempty = false

local o_mode = s:option(ListValue, "backup_node_add_mode", translate("Backup Node Source"),
	translate("Choose how candidate backup nodes are selected and ordered when the primary node fails."))
o_mode:depends("enable_autoswitch", true)
o_mode.default = "auto"
o_mode:value("auto", translate("All Available Nodes"))
o_mode:value("manual", translate("Manual Selection & Order"))
o_mode:value("batch", translate("Group & Keyword Rules"))
o_mode.cfgvalue = function(self, section)
	local v = m:get(section, self.option)
	if v and v ~= "" then return v end
	return has_saved_manual_backups(section) and "manual" or "auto"
end

o = s:option(Flag, "autoswitch_exclude_info", translate("Exclude Info & Quota Nodes"),
	translate("Automatically skip non-proxy informational entries such as remaining traffic, expiration date, website, or maintenance notices."))
o.default = "1"
o.rmempty = false
o:depends({ enable_autoswitch = true, backup_node_add_mode = "auto" })
o:depends({ enable_autoswitch = true, backup_node_add_mode = "batch" })

o = s:option(Flag, "autoswitch_exclude_mult", translate("Exclude High-Multiplier Nodes"),
	translate("Automatically skip nodes marked with 2x, 3x, or high-multiplier tags so background probing and switching never burn premium quota."))
o.default = "1"
o.rmempty = false
o:depends({ enable_autoswitch = true, backup_node_add_mode = "auto" })
o:depends({ enable_autoswitch = true, backup_node_add_mode = "batch" })

local dl = s:option(DynamicList, "autoswitch_backup_node", translate("List of backup nodes"),
	translate("Ordered failover nodes (drag to reorder priority). Automatically used in sequence when the primary node fails health checks."))
dl:depends({ enable_autoswitch = true, backup_node_add_mode = "manual" })
dl.template = m:template_path("/cbi/nodes_dynamiclist")
dl.group = {}
dl.write = function(self, section, value)
	local primary = socks_node:formvalue(section)
	local v = type(value) == "table" and value or { value }
	local t, seen = {}, {}
	for _, x in ipairs(v) do
		if x and x ~= "" and x ~= primary and not seen[x] then
			seen[x] = true
			t[#t + 1] = x
		end
	end
	return DynamicList.write(self, section, t)
end

for _, v in ipairs(nodes_table) do
	if v.protocol ~= "_shunt" then
		if v.node_type == "normal" then
			dl:value(v.id, v.remark)
			dl.group[#dl.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
		end
		o_as:depends({ node = v.id })
	end
	socks_node:value(v.id, v.remark)
	socks_node.group[#socks_node.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
end

o = s:option(DummyValue, "_socks_manual_btns", "　")
o.rawhtml = true
o:depends({ enable_autoswitch = true, backup_node_add_mode = "manual" })
o.cfgvalue = function(self, section)
	local dl_cbid = dl:cbid(section)
	return string.format([[
		<div style="display:flex;flex-wrap:wrap;gap:6px;">
			<input class="btn cbi-button cbi-button-add" type="button" onclick="window.pwFailoverBatchKey &amp;&amp; window.pwFailoverBatchKey('%s', 'add')" value="%s" />
			<input class="btn cbi-button cbi-button-remove" type="button" onclick="window.pwFailoverBatchKey &amp;&amp; window.pwFailoverBatchKey('%s', 'remove')" value="%s" />
			<input class="btn cbi-button cbi-button-reset" type="button" onclick="window.pwFailoverBatchKey &amp;&amp; window.pwFailoverBatchKey('%s', 'clear')" value="%s" />
		</div>
	]],
	dl_cbid, translate("Add by Keyword"),
	dl_cbid, translate("Remove by Keyword"),
	dl_cbid, translate("Clear List"))
end

o = s:option(MultiValue, "backup_node_group", translate("Select Group"),
	translate("Leave all unchecked to match across all groups."))
o:depends({ enable_autoswitch = true, backup_node_add_mode = "batch" })
o.widget = "checkbox"
o:value("default", translate("default"))
local groups = {}
m:foreach("nodes", function(nd)
	if nd.group and nd.group ~= "" then
		groups[nd.group] = true
	end
end)
for k in pairs(groups) do
	o:value(api.UrlEncode(k), k)
end

o = s:option(Value, "backup_node_match_rule", translate("Node Matching Rules"))
o:depends({ enable_autoswitch = true, backup_node_add_mode = "batch" })
local descrStr = "Example: <code>^A && B && !C && D$</code><br>"
	.. "This means the node remark must start with A (^), include B, exclude C (!), and end with D ($).<br>"
	.. "Conditions are joined by <code>&&</code> (AND), and their order does not affect the result.<br>"
	.. "Multiple groups can be separated by <code>||</code> (OR), matching succeeds if any group matches.<br>"
	.. "Example: <code>A && B || C && D</code> means (A AND B) OR (C AND D)."
o.description = translate(descrStr)

o = s:option(Flag, "autoswitch_restore_switch", translate("Auto Switch Back to Primary"),
	translate("Immediately switch back to the main node when it becomes available."))
o.default = "1"
o.rmempty = false
o:depends("enable_autoswitch", true)

local custom_probe = s:option(Flag, "_custom_probe", translate("Custom Health Check Settings"),
	translate("Use built-in balanced probe parameters by default (automatic 204 check every 30s matched to Outbound / Return-to-China scenario, 3s timeout, 1 retry). Enable to customize."))
custom_probe.default = "0"
custom_probe.rmempty = false
custom_probe:depends("enable_autoswitch", true)
custom_probe.cfgvalue = function(self, section)
	return has_custom_probe_overrides(section) and "1" or "0"
end
custom_probe.write = function(self, section, value)
	if value ~= self:cfgvalue(section) then self.map.changed = true end
end
custom_probe.remove = function(self, section)
	if self:cfgvalue(section) ~= "0" then self.map.changed = true end
end

o = s:option(Value, "autoswitch_testing_time", translate("How often to test"), translate("Units:seconds"))
o.datatype = "min(10)"
o.default = "30"
o.placeholder = "30"
o:depends({ enable_autoswitch = true, _custom_probe = true })

o = s:option(Value, "autoswitch_connect_timeout", translate("Timeout seconds"), translate("Units:seconds"))
o.datatype = "range(2,10)"
o.default = "3"
o.placeholder = "3"
o:depends({ enable_autoswitch = true, _custom_probe = true })

o = s:option(Value, "autoswitch_retry_num", translate("Timeout retry num"))
o.datatype = "range(1,5)"
o.default = "1"
o.placeholder = "1"
o:depends({ enable_autoswitch = true, _custom_probe = true })

---- 4. Optional Instance Log (Disabled by Default to Save /tmp RAM)
o = s:option(Flag, "log", translate("Enable") .. " " .. translate("Log"))
o.default = "0"
o.rmempty = false

o = s:option(DummyValue, "_log", translate("Log File"))
o.rawhtml = true
o.cfgvalue = function()
	local log_path = api.TMP_PATH .. "/" .. sec_id .. ".log"
	local log_url = api.url("get_socks_log") .. "?name=" .. sec_id
	local html = "<code>" .. log_path .. "</code>"
	if api.fs.access(log_path) then
		html = html .. string.format(
			[[&nbsp;&nbsp;<input class="btn cbi-button cbi-button-apply" type="button" value="%s" onclick="window.open('%s', '_blank')" />]],
			translate("View Log"), log_url)
	end
	return html
end
o:depends("log", true)

function m.on_before_save(self)
	if socks_node:formvalue(sec_id) == "default" then
		self:set(sec_id, "enable_autoswitch", "0")
	end
	if enable_http and enable_http:formvalue(sec_id) ~= "1" then
		self:set(sec_id, "http_port", "0")
	end
	self:del(sec_id, "autoswitch_probe_url")
	if o_as:formvalue(sec_id) == "1" and custom_probe:formvalue(sec_id) ~= "1" then
		self:del(sec_id, "autoswitch_testing_time")
		self:del(sec_id, "autoswitch_connect_timeout")
		self:del(sec_id, "autoswitch_retry_num")
	end
end

return api.return_map(m)
