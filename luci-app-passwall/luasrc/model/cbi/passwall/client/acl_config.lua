local api = require "luci.passwall.api"
api.set_default_cbi()

m = Map()
m.redirect = api.url("other") .. "?tab=acl"

local sec_id = arg[1]
if not sec_id or not m:get(sec_id) then
	luci.http.redirect(m.redirect)
	return m
end

m:appendTemplate("/cbi/nodes_listvalue_com")

local has_singbox = api.finded_com("sing-box")
local has_xray = api.finded_com("xray")
local has_gfwlist = api.fs.access("/usr/share/passwall/rules/gfwlist")
local has_chn = api.fs.access("/usr/share/passwall/rules/chnlist") or api.fs.access("/usr/share/passwall/rules/chnroute")
local global_node = m:get("@global[0]", "node") or ""

local port_validate = function(self, value, t)
	value = api.trim(value or ""):gsub("%s+", ""):gsub("-", ":")
	if value == "" or value == "disable" then
		return value
	end
	for part in value:gmatch("[^,]+") do
		local p1, p2 = part:match("^(%d+):(%d+)$")
		if p1 and p2 then
			local n1, n2 = tonumber(p1), tonumber(p2)
			if not (n1 and n2 and n1 >= 1 and n2 <= 65535 and n1 <= n2) then
				return nil, translate("Invalid port or port range (e.g. 80,443,1000:2000)")
			end
		elseif part:match("^%d+$") then
			local n = tonumber(part)
			if not (n and n >= 1 and n <= 65535) then
				return nil, translate("Invalid port or port range (e.g. 80,443,1000:2000)")
			end
		else
			return nil, translate("Invalid port or port range (e.g. 80,443,1000:2000)")
		end
	end
	return value
end

local nodes_table = {}
for _, e in ipairs(api.get_valid_nodes()) do
	nodes_table[#nodes_table + 1] = e
end

local socks_list = {}
if has_singbox or has_xray then
	m:foreach("socks", function(sk)
		if sk.enabled == "1" and sk.node and sk.node ~= "default" then
			socks_list[#socks_list + 1] = {
				id = sk[".name"],
				remark = translate("Socks Config") .. " " .. string.format("[%s %s]", sk.port, translate("Port")),
				group = "Socks"
			}
		end
	end)
end

local function has_custom_port_overrides(section)
	for _, k in ipairs({
		"tcp_no_redir_ports",
		"udp_no_redir_ports",
		"tcp_redir_ports",
		"udp_redir_ports",
		"udp_proxy_drop_ports",
	}) do
		local v = m:get(section, k)
		if v and v ~= "" and v ~= "default" then
			return true
		end
	end
	return false
end

s = m:section(NamedSection, sec_id, "acl_rule", translate("ACLs"))
s.addremove = false
s.dynamic = false

---- 1. Enable & Remarks
o = s:option(Flag, "enabled", translate("Enable"))
o.default = 1
o.rmempty = false

local auto_acl_main = nil
if m:get("@global[0]", "acl_enable") ~= "1" then
	auto_acl_main = s:option(Flag, "_auto_enable_acl_main", translate("Also Enable Access Control Main Switch"),
		translate("Access Control main switch is currently off. Keep checked so this device rule takes effect immediately upon Save & Apply."))
	auto_acl_main.default = "1"
	auto_acl_main.rmempty = false
	auto_acl_main:depends("enabled", true)
	auto_acl_main.cfgvalue = function() return "1" end
	auto_acl_main.write = function(self)
		m:set("@global[0]", "acl_enable", "1")
		self.map.changed = true
	end
	auto_acl_main.remove = function() end
end

o = s:option(Value, "remarks", translate("Remarks"))
o.default = sec_id
o.rmempty = false

---- 2. Source LAN Devices / Addresses (with DHCP hostnames)
local lan_list = api.get_lan_devices()
local sources = s:option(DynamicList, "sources", translate("Source"),
	translate("Select LAN devices directly from the dropdown, or enter MAC, IPv4, CIDR (e.g. 192.168.1.0/24), or IP range (e.g. 192.168.1.100-192.168.1.200)."))
sources.cast = "string"
for _, dev in ipairs(lan_list) do
	sources:value(dev.mac, dev.label)
end
sources.cfgvalue = function(self, section)
	if self.tag_error[section] then
		return self:formvalue(section)
	end
	local value = self.map:get(section, self.option)
	if type(value) == "string" then
		local arr = {}
		for w in value:gmatch("%S+") do
			arr[#arr + 1] = w
		end
		return arr
	end
	return value
end
sources.validate = function(self, value, t)
	local err = {}
	for _, v in ipairs(value or {}) do
		v = api.trim(v or "")
		local ok = false
		if v:find("^ipset:.+$") then
			ok = true
		elseif api.datatypes.macaddr(v) or api.datatypes.ip4addr(v) or api.datatypes.ipmask4(v) or api.datatypes.ip6addr(v) or api.datatypes.ipmask6(v) or api.iprange(v) then
			ok = true
		end
		if not ok then
			err[#err + 1] = v
		end
	end
	if #err > 0 then
		self:add_error(t, "invalid", translate("Not true format, please re-enter!"))
		for _, v in ipairs(err) do
			self:add_error(t, "invalid", v)
		end
	end
	return value
end

---- 3. Source Interface
o = s:option(Value, "interface", translate("Source Interface"))
o:value("", translate("All"))
for _, d in ipairs(api.get_network_devices()) do
	o:value(d.name, d.label)
end
o.validate = function(self, value)
	if value == "" or value:match("^[a-zA-Z0-9][a-zA-Z0-9%.%_%-]*$") then
		return value
	end
	return nil, translate("Invalid interface name")
end

---- 4. Unified 3-Way Proxy Policy Selector
local policy = s:option(ListValue, "_policy_mode", translate("Proxy Policy"))
policy:value("direct", translate("Direct Bypass (No Proxy)"))
policy:value("global", translate("Follow Global Proxy"))
policy:value("custom", translate("Dedicated Node"))
policy.default = "direct"
policy.rmempty = false
policy.cfgvalue = function(self, section)
	local raw_mode = m:get(section, "mode")
	local ug = m:get(section, "use_global_config") == "1"
	local nid = m:get(section, "node") or ""
	local mode = raw_mode or ((ug or nid ~= "") and "1" or "0")
	local tcp_no = m:get(section, "tcp_no_redir_ports") or ""
	local udp_no = m:get(section, "udp_no_redir_ports") or ""
	if mode ~= "1" or (tcp_no == "1:65535" and udp_no == "1:65535") then
		return "direct"
	end
	if ug or nid == "" or nid == "default" then
		return "global"
	end
	return "custom"
end
policy.write = function(self, section, value)
	if value ~= self:cfgvalue(section) then self.map.changed = true end
end
policy.remove = function() end

---- 5. Dedicated Node & Proxy Scope
local o_node = s:option(ListValue, "node", translate("Proxy Node"))
o_node.group = {}
o_node:depends("_policy_mode", "custom")
o_node.template = m:template_path("/cbi/nodes_listvalue")
o_node.write = function(self, section, value)
	if (policy:formvalue(section) or "direct") ~= "custom" then
		return
	end
	if value and value ~= "" and m:get(value, "protocol") == "_shunt" then
		local cur_anode = m:get(section, self.option) or ""
		local cur_def = m:get(value, "default_node")
		local need_auto_def = (not cur_def or cur_def == "")
			or (cur_def ~= "_direct" and cur_def ~= "_blackhole" and not m:get(cur_def))
			or (cur_anode ~= value and m:get(value, "default_node_auto") == "1")
		if need_auto_def then
			local simple_util = require "luci.passwall.util_simple_shunt"
			local pref_def = simple_util.get_first_proxy_node_id()
			if pref_def then
				m:set(value, "default_node", pref_def)
				m:set(value, "default_node_auto", "1")
			end
		end
	end
	return ListValue.write(self, section, value)
end
o_node.remove = function() end

local current_node_id = m:get(sec_id, "node")
local form_node_val = o_node:formvalue(sec_id)
if form_node_val and form_node_val ~= "" then
	current_node_id = form_node_val
end
local current_node = (current_node_id and current_node_id ~= "") and (m:get(current_node_id) or {}) or {}

o = s:option(HideValue, "node_save_before", "")
o.value = current_node[".name"] or ""
o.cbid = function() return "node_save_before" end

local hide_shunt_sel = s:option(HideValue, "_node_sel_shunt", "")
hide_shunt_sel:depends({ node = "__never__" })

local is_rh_scenario = api.is_returnhome_mode()
local scope = s:option(ListValue, "_proxy_scope", translate("Proxy Scope"))
if has_chn then
	scope:value("chnroute", translate("China Mainland Whitelist (Domestic Direct / Overseas Proxy)"))
end
if has_gfwlist then
	scope:value("gfw", translate("GFW List Only (Blocked Domains Proxy / Others Direct)"))
end
scope:value("global", is_rh_scenario
	and translate("Global Return-to-China (All Traffic via Return Node, Ideal for Overseas TV Box)")
	or translate("Global Proxy (All Traffic via Node, Ideal for TV Box / Console)"))
if has_chn then
	scope:value("returnhome", translate("Mainland China Only (Overseas Device Return-to-China Unlock)"))
end
scope.default = has_chn and (is_rh_scenario and "returnhome" or "chnroute") or "global"
scope:depends({ _policy_mode = "custom", _node_sel_shunt = "" })
scope.cfgvalue = function(self, section)
	local chn = m:get(section, "chn_list") or (has_chn and "direct" or "0")
	local tpm = m:get(section, "tcp_proxy_mode") or "proxy"
	if chn == "proxy" and has_chn then
		return "returnhome"
	elseif (chn == "0" or chn == "") and tpm == "disable" and has_gfwlist then
		return "gfw"
	elseif (chn == "0" or chn == "") and tpm ~= "disable" then
		return "global"
	end
	return has_chn and "chnroute" or "global"
end
scope.write = function(self, section, value)
	if value ~= self:cfgvalue(section) then self.map.changed = true end
end
scope.remove = function() end

if has_singbox or has_xray then
	o = s:option(Flag, "remote_fakedns", "FakeDNS",
		translate("Return virtual IPs for proxied domains to reduce DNS latency and assist streaming media unlocking.")
		.. "<br /><span style='opacity:0.76;'>"
		.. translate("Effective only on native Sing-Box/Xray nodes; automatically falls back to real Remote DNS on Socks or cross-process nodes.")
		.. "</span>")
	o.default = "0"
	o.rmempty = false
	o:depends({ _policy_mode = "custom", _node_sel_shunt = "" })
end

---- 6. Populate Node Choices
local shunt_list = {}
for _, v in ipairs(socks_list) do
	o_node:value(v.id, v.remark)
	o_node.group[#o_node.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
end
for _, v in ipairs(nodes_table) do
	if v.protocol == "_shunt" then
		if (v.type == "Xray" and has_xray) or (v.type == "sing-box" and has_singbox) then
			o_node:value(v.id, v.remark)
			o_node.group[#o_node.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
			hide_shunt_sel:depends({ node = v.id })
			shunt_list[#shunt_list + 1] = v
		end
	else
		o_node:value(v.id, v.remark)
		o_node.group[#o_node.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
	end
end

---- 7. Link to Simple Shunt when a Shunt node is selected
local o_acl_shunt_tip = s:option(DummyValue, "_acl_shunt_tip", translate("Simple Shunt"))
o_acl_shunt_tip.rawhtml = true
o_acl_shunt_tip:depends({ _policy_mode = "custom", _node_sel_shunt = "1" })
o_acl_shunt_tip.cfgvalue = function()
	return string.format(
		'<span style="font-size:12.5px;">%s <a href="%s" style="font-weight:600;text-decoration:underline;">%s →</a></span>',
		translate("Simple Shunt rules and parameters are managed centrally:"),
		api.url("simple_shunt"),
		translate("Open Simple Shunt"))
end

---- 8. Optional Collapsible Per-Device Port & QUIC Overrides
local custom_ports = s:option(Flag, "_custom_ports", translate("Custom Port & QUIC Policy"),
	translate("Override global forwarded/exempted ports or QUIC blocking for this device (e.g. open all ports 1:65535 for game consoles)."))
custom_ports.default = "0"
custom_ports.rmempty = false
custom_ports:depends("_policy_mode", "global")
custom_ports:depends("_policy_mode", "custom")
custom_ports.cfgvalue = function(self, section)
	return has_custom_port_overrides(section) and "1" or "0"
end
custom_ports.write = function(self, section, value)
	if value ~= self:cfgvalue(section) then self.map.changed = true end
end
custom_ports.remove = function(self, section)
	if self:cfgvalue(section) ~= "0" then self.map.changed = true end
end

local TCP_NO_REDIR_PORTS = m:get("@global_forwarding[0]", "tcp_no_redir_ports") or "disable"
o = s:option(Value, "tcp_no_redir_ports", translate("TCP No Redir Ports"))
o:value("", translate("Use global config") .. " (" .. TCP_NO_REDIR_PORTS .. ")")
o:value("disable", translate("No patterns are used"))
o:value("1:65535", translate("All"))
o.validate = port_validate
o:depends({ _policy_mode = "global", _custom_ports = "1" })
o:depends({ _policy_mode = "custom", _custom_ports = "1" })

local UDP_NO_REDIR_PORTS = m:get("@global_forwarding[0]", "udp_no_redir_ports") or "disable"
o = s:option(Value, "udp_no_redir_ports", translate("UDP No Redir Ports"),
	translate("Fill in the ports you don't want to be forwarded by the agent, with the highest priority."))
o:value("", translate("Use global config") .. " (" .. UDP_NO_REDIR_PORTS .. ")")
o:value("disable", translate("No patterns are used"))
o:value("1:65535", translate("All"))
o.validate = port_validate
o:depends({ _policy_mode = "global", _custom_ports = "1" })
o:depends({ _policy_mode = "custom", _custom_ports = "1" })

local COMMON_TCP_PORTS = "22,25,53,80,143,443,465,587,853,873,993,995,5222,8080,8443,9418"
local function fmt_global_port_label(v)
	if not v or v == "" then return "" end
	if v == COMMON_TCP_PORTS then return translate("Common Use") end
	if v == "1:65535" then return translate("All") end
	if v == "80,443" then return translate("Only Web") end
	if v == "disable" then return translate("Do Not Forward (Disable)") end
	return v
end

local TCP_REDIR_PORTS = m:get("@global_forwarding[0]", "tcp_redir_ports") or COMMON_TCP_PORTS
o = s:option(Value, "tcp_redir_ports", translate("TCP Redir Ports"))
o:value("", translate("Use global config") .. " (" .. fmt_global_port_label(TCP_REDIR_PORTS) .. ")")
o:value("1:65535", translate("All"))
o:value(COMMON_TCP_PORTS, translate("Common Use"))
o:value("80,443", translate("Only Web"))
o:value("disable", translate("Do Not Forward (Disable)"))
o.validate = port_validate
o:depends({ _policy_mode = "global", _custom_ports = "1" })
o:depends({ _policy_mode = "custom", _custom_ports = "1" })

local UDP_REDIR_PORTS = m:get("@global_forwarding[0]", "udp_redir_ports") or "1:65535"
o = s:option(Value, "udp_redir_ports", translate("UDP Redir Ports"),
	(translate("The port settings support single ports and ranges.<br>Separate multiple ports with commas (,).<br>Example: 21,80,443,1000:2000."):gsub("<br>", " ")))
o:value("", translate("Use global config") .. " (" .. fmt_global_port_label(UDP_REDIR_PORTS) .. ")")
o:value("1:65535", translate("All"))
o:value("disable", translate("Do Not Forward (Disable)"))
o:value("53", "DNS (53)")
o.validate = port_validate
o:depends({ _policy_mode = "global", _custom_ports = "1" })
o:depends({ _policy_mode = "custom", _custom_ports = "1" })

local global_quic_drop = m:get("@global_forwarding[0]", "udp_proxy_drop_ports") or "443"
local global_quic_on = (global_quic_drop ~= "disable" and global_quic_drop ~= "" and global_quic_drop ~= "0")
o = s:option(ListValue, "udp_proxy_drop_ports", translate("Disable Proxy QUIC (UDP 443)"))
o:value("", translate("Use global config") .. " (" .. (global_quic_on and translate("Enable") or translate("Close")) .. ")")
o:value("443", translate("Enable"))
o:value("disable", translate("Close"))
o:depends({ _policy_mode = "global", _custom_ports = "1" })
o:depends({ _policy_mode = "custom", _custom_ports = "1" })

function m.on_before_save(self)
	local p_mode = policy:formvalue(sec_id) or policy:cfgvalue(sec_id) or "direct"
	local use_cports = (custom_ports:formvalue(sec_id) == "1")

	for _, obs in ipairs({
		"dns_mode",
		"v2ray_dns_mode",
		"remote_dns",
		"remote_dns_dot",
		"remote_dns_doh",
		"remote_dns_client_ip",
		"remote_rewrite_ttl",
		"chinadns_ng_default_tag",
		"force_https_soa",
		"filter_proxy_ipv6",
		"tcp_proxy_drop_ports",
		"log",
		"loglevel",
		"log_chinadns_ng",
	}) do
		self:del(sec_id, obs)
	end

	local function clear_port_overrides()
		for _, pk in ipairs({
			"tcp_no_redir_ports",
			"udp_no_redir_ports",
			"tcp_redir_ports",
			"udp_redir_ports",
			"udp_proxy_drop_ports",
		}) do
			self:del(sec_id, pk)
		end
	end

	local function clear_scope_fields()
		for _, sk in ipairs({
			"use_direct_list",
			"use_proxy_list",
			"use_block_list",
			"use_gfw_list",
			"chn_list",
			"tcp_proxy_mode",
			"udp_proxy_mode",
		}) do
			self:del(sec_id, sk)
		end
	end

	if p_mode == "direct" then
		self:set(sec_id, "mode", "0")
		self:set(sec_id, "use_global_config", "0")
		self:del(sec_id, "node")
		self:del(sec_id, "remote_fakedns")
		clear_scope_fields()
		clear_port_overrides()
	elseif p_mode == "global" then
		self:set(sec_id, "mode", "1")
		self:set(sec_id, "use_global_config", "1")
		self:del(sec_id, "node")
		self:del(sec_id, "remote_fakedns")
		clear_scope_fields()
		if not use_cports then
			clear_port_overrides()
		end
	else
		self:set(sec_id, "mode", "1")
		self:set(sec_id, "use_global_config", "0")
		local sel_node = o_node:formvalue(sec_id) or self:get(sec_id, "node") or ""
		if sel_node ~= "" then
			self:set(sec_id, "node", sel_node)
		end
		if sel_node ~= "" and self:get(sel_node, "protocol") == "_shunt" then
			self:del(sec_id, "remote_fakedns")
			clear_scope_fields()
		else
			local sc = scope:formvalue(sec_id) or (has_chn and (is_rh_scenario and "returnhome" or "chnroute") or "global")
			self:set(sec_id, "use_direct_list", "1")
			self:set(sec_id, "use_proxy_list", "1")
			self:set(sec_id, "use_block_list", "1")
			if sc == "gfw" then
				self:set(sec_id, "use_gfw_list", "1")
				self:set(sec_id, "chn_list", "0")
				self:set(sec_id, "tcp_proxy_mode", "disable")
				self:set(sec_id, "udp_proxy_mode", "disable")
			elseif sc == "global" then
				self:set(sec_id, "use_gfw_list", "0")
				self:set(sec_id, "chn_list", "0")
				self:set(sec_id, "tcp_proxy_mode", "proxy")
				self:set(sec_id, "udp_proxy_mode", "proxy")
			elseif sc == "returnhome" then
				self:set(sec_id, "use_gfw_list", "0")
				self:set(sec_id, "chn_list", "proxy")
				self:set(sec_id, "tcp_proxy_mode", "disable")
				self:set(sec_id, "udp_proxy_mode", "disable")
			else
				self:set(sec_id, "use_gfw_list", "0")
				self:set(sec_id, "chn_list", "direct")
				self:set(sec_id, "tcp_proxy_mode", "proxy")
				self:set(sec_id, "udp_proxy_mode", "proxy")
			end
		end
		if not use_cports then
			clear_port_overrides()
		end
	end
end

return api.return_map(m)
