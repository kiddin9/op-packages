api = require "luci.kwall.api"
datatypes = api.datatypes
local fs = api.fs
has_singbox = api.finded_com("sing-box")
local has_gfwlist = fs.access("/usr/share/kwall/rules/gfwlist")
local has_chnlist = fs.access("/usr/share/kwall/rules/chnlist")
local has_chnroute = fs.access("/usr/share/kwall/rules/chnroute")

api.set_default_cbi()

m = Map()

m:appendTemplate("/cbi/workspace_tabs", { ws_domain = "overview", ws_active = "basic" })
m:appendTemplate("/cbi/nodes_listvalue_com")

local nodes_table = {}
for _, e in ipairs(api.get_valid_nodes()) do
	nodes_table[#nodes_table + 1] = e
end

local normal_list = {}
local shunt_list = {}
local iface_list = {}
for _, v in pairs(nodes_table) do
	if v.node_type == "normal" then
		normal_list[#normal_list + 1] = v
	end
	if v.protocol and v.protocol == "_shunt" then
		shunt_list[#shunt_list + 1] = v
	end
	if v.protocol and v.protocol == "_iface" then
		iface_list[#iface_list + 1] = v
	end
end

local socks_list = {}
if has_singbox then
	m:foreach("socks", function(s)
		if s.enabled == "1" and s.node and s.node ~= "default" then
			socks_list[#socks_list + 1] = {
				id = s[".name"],
				remark = translate("Socks Config") .. " " .. string.format("[%s %s]", s.port, translate("Port")),
				group = "Socks"
			}
		end
	end)
end

local function resolve_effective_dns_mode(map_obj, sec, node_id)
	if node_id and node_id ~= "" and map_obj:get(node_id, "protocol") == "_shunt" then
		return "sing-box"
	end
	local cur_dm = map_obj:get(sec, "dns_mode") or ""
	if cur_dm == "tcp" or cur_dm == "udp" then
		return cur_dm
	end
	return has_singbox and "sing-box" or "tcp"
end

local function trim_doh(u)
	return api.normalize_net_token(u or "", "nospace")
end

local doh_validate = function(self, value, t)
	if value ~= "" then
		value = trim_doh(value)
		local flag = 0
		if value:find("[;'\"`$\\&|<>()]") then
			flag = 1
		end
		local util = require "luci.util"
		if flag == 0 and api.singbox_has_sdns() and value:lower():find("^sdns://[A-Za-z0-9_%-]+") and not value:find(",", 1, true) then
			return value
		end
		local val = util.split(value, ",")
		local url = val[1]
		if not url or not url:match("^https://[^/]+") then
			flag = 1
		end
		for i = 2, #val do
			local v = val[i]
			if not v or v == "" or not datatypes.ipaddr(v) then
				flag = 1
			end
		end
		if flag == 0 then
			return value
		end
	end
	return nil, translatef("%s request address", "DoH") .. " " .. translate("Format must be:") .. " URL[,IP]"
end

local dot_doq_validate = function(self, value, t)
	if value and value ~= "" then
		value = api.normalize_net_token(value, "nospace"):gsub("^[tT][lL][sS]://", ""):gsub("^[qQ][uU][iI][cC]://", ""):gsub("/.*$", "")
		if not value:find("[;'\"`$\\&|<>()]") then
			local main_part, bind_ip = value:match("^([^,]+),(.+)$")
			if not main_part then main_part = value end
			local ip_ok = (not bind_ip) or datatypes.ipaddr(bind_ip)
			local host, port_s = main_part, nil
			if main_part:sub(1, 1) == "[" then
				host, port_s = main_part:match("^%[([^%]]+)%]:?(%d*)$")
			elseif select(2, main_part:gsub(":", "")) == 1 then
				host, port_s = main_part:match("^([^:]+):(%d+)$")
			elseif main_part:find("#") then
				host, port_s = main_part:match("^([^#]+)#(%d+)$")
			end
			local port_ok = (not port_s or port_s == "") or datatypes.port(port_s)
			local host_ok = host and (datatypes.ipaddr(host) or datatypes.hostname(host))
			if ip_ok and port_ok and host_ok then
				return value
			end
		end
	end
	return nil, translate("Format: Host[:Port][,IP] or IP[:Port] (optional IP avoids bootstrap DNS lookup)")
end

local l4_dns_validate = function(self, value, t)
	local v = api.normalize_net_token(value or "", "nospace")
	if v == "" then return "" end
	local norm = nil
	local h, p = v:match("^%[([^%]]+)%]:(%d+)$")
	if not h then h, p = v:match("^([^:]+)#(%d+)$") end
	if not h and select(2, v:gsub(":", "")) == 1 then h, p = v:match("^([^:]+):(%d+)$") end
	if h and p then
		if datatypes.ipaddr(h) and datatypes.port(p) then
			norm = datatypes.ip6addr(h) and ("[" .. h .. "]:" .. p) or (h .. ":" .. p)
		end
	elseif datatypes.ipaddr(v) then
		norm = v
	end
	if not norm then
		return nil, translate("Not valid IP or IP:Port format, please re-enter!")
	end
	if api.is_self_dns_port53_loop and api.is_self_dns_port53_loop(norm) then
		return nil, translate("DNS upstream cannot point to router port 53 (127.0.0.1 / ::1 / LAN IP), which causes an infinite dnsmasq <-> Sing-Box forwarding loop. Use an external DNS IP or a non-53 custom local port.")
	end
	return norm
end

local OVERSEAS_REMOTE_DNS = {
	["1.1.1.1"] = true, ["1.1.1.2"] = true, ["1.0.0.1"] = true, ["8.8.8.8"] = true, ["8.8.4.4"] = true,
	["9.9.9.9"] = true, ["149.112.112.112"] = true, ["208.67.220.220"] = true, ["208.67.222.222"] = true,
	["146.112.41.2"] = true, ["94.140.14.14"] = true, ["94.140.14.140"] = true, ["76.76.2.11"] = true,
}
local DOMESTIC_DNS_IPS = {
	["223.5.5.5"] = true, ["223.6.6.6"] = true, ["119.29.29.29"] = true, ["119.28.28.28"] = true,
	["114.114.114.114"] = true, ["114.114.115.115"] = true, ["180.184.1.1"] = true, ["180.184.2.2"] = true,
	["1.12.12.12"] = true, ["120.53.53.53"] = true, ["101.226.4.6"] = true,
}
local PLAIN_53_INCOMPATIBLE_CN = {
	["1.12.12.12"] = "119.29.29.29",
	["120.53.53.53"] = "119.29.29.29",
}

local function is_overseas_endpoint(u)
	u = (u or ""):lower()
	local h = u:match("^([^,:#]+)") or ""
	return OVERSEAS_REMOTE_DNS[h] == true
		or u:find("1%.1%.1%.") ~= nil or u:find("cloudflare") ~= nil or u:find("one%.one%.one") ~= nil
		or u:find("8%.8%.") ~= nil or u:find("dns%.google") ~= nil
		or u:find("9%.9%.9%.9") ~= nil or u:find("149%.112%.") ~= nil or u:find("quad9") ~= nil
		or u:find("208%.67%.") ~= nil or u:find("146%.112%.") ~= nil or u:find("opendns") ~= nil
		or u:find("94%.140%.") ~= nil or u:find("adguard") ~= nil
		or u:find("76%.76%.") ~= nil or u:find("controld") ~= nil
		or u:find("libredns") ~= nil or u:find("mullvad") ~= nil
end

local function is_domestic_endpoint(u)
	u = (u or ""):lower()
	local h = u:match("^([^,:#]+)") or ""
	return DOMESTIC_DNS_IPS[h] == true
		or u:find("223%.5%.5%.5") ~= nil or u:find("223%.6%.6%.6") ~= nil or u:find("alidns") ~= nil
		or u:find("1%.12%.12%.12") ~= nil or u:find("120%.53%.53%.53") ~= nil or u:find("doh%.pub") ~= nil or u:find("dot%.pub") ~= nil
		or u:find("119%.29%.") ~= nil or u:find("114%.114%.") ~= nil or u:find("180%.184%.") ~= nil
		or u:find("360%.cn") ~= nil or u:find("101%.226%.") ~= nil
end

local function is_overseas_doh(u)
	return u == "" or is_overseas_endpoint(u)
end

local function is_domestic_doh(u)
	return is_domestic_endpoint(u)
end

local function is_doh3_unsupported(u)
	u = (u or ""):lower()
	return u:find("9%.9%.9%.9") ~= nil or u:find("149%.112%.") ~= nil or u:find("quad9") ~= nil
		or u:find("208%.67%.") ~= nil or u:find("146%.112%.") ~= nil or u:find("opendns") ~= nil
		or u:find("libredns") ~= nil
		or u:find("1%.12%.12%.12") ~= nil or u:find("120%.53%.53%.53") ~= nil or u:find("doh%.pub") ~= nil
		or u:find("360%.cn") ~= nil or u:find("101%.226%.") ~= nil
end

local function is_dot_unsupported(u, is_rh)
	local low = (u or ""):lower()
	local h = low:match("^([^,:#]+)") or ""
	if is_rh then
		return h == "" or is_overseas_endpoint(low)
			or h == "119.29.29.29" or h == "119.28.28.28"
			or h == "114.114.114.114" or h == "114.114.115.115"
			or h == "180.184.1.1" or h == "180.184.2.2"
	else
		return h == "" or is_domestic_endpoint(low)
			or h == "208.67.222.222" or h == "208.67.220.220"
			or h == "94.140.14.14" or h == "94.140.14.140"
	end
end

local function is_doq_unsupported(u, is_rh)
	local low = (u or ""):lower()
	local h = low:match("^([^,:#]+)") or ""
	if is_rh then
		return h == "" or is_overseas_endpoint(low)
			or h == "1.12.12.12" or h == "120.53.53.53" or h == "dot.pub" or h == "doh.pub"
			or h == "dot.360.cn" or h == "doh.360.cn" or h == "101.226.4.6"
			or h == "119.29.29.29" or h == "119.28.28.28"
			or h == "114.114.114.114" or h == "114.114.115.115"
			or h == "180.184.1.1" or h == "180.184.2.2"
			or h == "223.5.5.5" or h == "223.6.6.6"
	else
		return h == "" or is_domestic_endpoint(low)
			or h:find("^1%.1%.1%.") ~= nil or h:find("^1%.0%.0%.") ~= nil or low:find("cloudflare") ~= nil or h == "one.one.one.one"
			or h:find("^8%.8%.") ~= nil or low:find("dns%.google") ~= nil
			or h == "9.9.9.9" or h:find("^149%.112%.") ~= nil or low:find("quad9") ~= nil
			or h:find("^208%.67%.") ~= nil or h:find("^146%.112%.") ~= nil or low:find("opendns") ~= nil
			or low:find("libredns") ~= nil
			or h == "94.140.14.14" or h == "94.140.14.140" or h == "76.76.2.11"
	end
end

local function dot_to_plain_ip(val, is_rh)
	val = api.trim(val or "")
	local main_p, bind_ip = val:match("^([^,]+),(.+)$")
	local cand = bind_ip or main_p or ""
	local host = (cand:match("^([^:#]+)") or ""):lower()
	if PLAIN_53_INCOMPATIBLE_CN[host] then
		return PLAIN_53_INCOMPATIBLE_CN[host]
	elseif host == "dot.pub" or host == "doh.pub" then
		return "119.29.29.29"
	elseif host == "dns.alidns.com" then
		return "223.5.5.5"
	elseif host == "dot.360.cn" or host == "doh.360.cn" then
		return "101.226.4.6"
	elseif host == "dns.adguard-dns.com" or host == "dns.adguard.com" then
		return "94.140.14.14"
	elseif host == "unfiltered.adguard-dns.com" then
		return "94.140.14.140"
	elseif host:find("controld%.com$") then
		return "76.76.2.11"
	elseif host:find("opendns%.com$") or host:find("^146%.112%.41%.") then
		return "208.67.222.222"
	elseif datatypes.ipaddr(host) then
		return host
	end
	return is_rh and "223.5.5.5" or "1.1.1.1"
end

local prev_network_mode = api.is_returnhome_mode() and "returnhome" or "outbound"

function m.on_before_save(self)
	local gsec = "@global[0]"
	local nm = self:get(gsec, "network_mode") or "outbound"
	local cur_dm = self:get(gsec, "dns_mode") or ""
	local auto_on = (self:get(gsec, "dns_mode_auto") ~= "0") and cur_dm ~= "tcp" and cur_dm ~= "udp"
	local nid = self:get(gsec, "node") or ""
	if self:get(gsec, "enabled") == "1" then
		local valid_nid = (nid ~= "" and nid ~= "nil") and (nid == "socks_failover" or self:get(nid) ~= nil)
		if not valid_nid then
			local fallback_nid = ""
			if self:get(gsec, "failover_enable") == "1" then
				fallback_nid = api.resolve_smart_seed_node("") or ""
				if fallback_nid == "" then
					local fn = api.get_first_normal_node()
					fallback_nid = fn and fn[".name"] or ""
				end
			end
			if fallback_nid == "" then
				if #normal_list > 0 then
					fallback_nid = self:get("simpleshunt") and "simpleshunt" or (normal_list[1].id or normal_list[1][".name"] or "")
				elseif #socks_list > 0 then
					fallback_nid = socks_list[1].id or ""
				elseif #iface_list > 0 then
					fallback_nid = iface_list[1].id or iface_list[1][".name"] or ""
				end
			end
			if fallback_nid ~= "" then
				nid = fallback_nid
				self:set(gsec, "node", nid)
				self:set(gsec, "flush_set", "1")
			else
				self:set(gsec, "enabled", "0")
			end
		end
	end
	local is_shunt = (nid ~= "" and self:get(nid, "protocol") == "_shunt")

	-- Synchronize DNS direction & routing defaults automatically when scenario flips
	if nm == "returnhome" then
		if not is_shunt then
			self:set(gsec, "use_direct_list", "1")
			self:set(gsec, "use_proxy_list", "1")
			self:set(gsec, "use_block_list", "1")
			self:set(gsec, "use_gfw_list", "0")
			if prev_network_mode ~= "returnhome" then
				local rhp_f = s and s.fields and s.fields["_returnhome_preset"]
				local rhp_v = rhp_f and rhp_f:formvalue(gsec) or nil
				if rhp_v == "returnhome_global" or not (has_chnlist or has_chnroute) then
					self:set(gsec, "chn_list", "0")
					self:set(gsec, "tcp_proxy_mode", "proxy")
					self:set(gsec, "udp_proxy_mode", "proxy")
				else
					self:set(gsec, "chn_list", "proxy")
					self:set(gsec, "tcp_proxy_mode", "disable")
					self:set(gsec, "udp_proxy_mode", "disable")
				end
			end
		end
		local r_dns = (self:get(gsec, "remote_dns") or "1.1.1.1"):match("^([^,:#]+)")
		if not r_dns or OVERSEAS_REMOTE_DNS[r_dns] or is_overseas_endpoint(r_dns) then
			self:set(gsec, "remote_dns", "223.5.5.5")
		elseif PLAIN_53_INCOMPATIBLE_CN[r_dns] then
			self:set(gsec, "remote_dns", PLAIN_53_INCOMPATIBLE_CN[r_dns])
		end
		local v2p = self:get(gsec, "v2ray_dns_mode") or "doh"
		local r_dot = self:get(gsec, "remote_dns_dot") or ""
		if r_dot ~= "" and ((v2p == "quic" and is_doq_unsupported(r_dot, true)) or (v2p ~= "quic" and is_dot_unsupported(r_dot, true))) then
			self:set(gsec, "remote_dns_dot", "dns.alidns.com,223.5.5.5")
		end
		local r_doh = trim_doh(self:get(gsec, "remote_dns_doh") or "")
		if is_overseas_doh(r_doh) or (v2p == "http3" and is_doh3_unsupported(r_doh)) then
			self:set(gsec, "remote_dns_doh", "https://223.5.5.5/dns-query")
		end
		local d_dns = (self:get(gsec, "direct_dns") or ""):match("^([^,:#]+)")
		if d_dns and (DOMESTIC_DNS_IPS[d_dns] or is_domestic_endpoint(d_dns)) then
			self:set(gsec, "direct_dns", "1.1.1.1")
		end
		local ddm = self:get(gsec, "direct_dns_mode") or ""
		local d_doh = trim_doh(self:get(gsec, "direct_dns_doh") or "")
		if is_domestic_doh(d_doh) or (ddm == "http3" and d_doh ~= "" and is_doh3_unsupported(d_doh)) then
			self:set(gsec, "direct_dns_doh", "https://1.1.1.1/dns-query")
		end
		if prev_network_mode ~= "returnhome" then
			pcall(function()
				require("luci.kwall.util_simple_shunt").sync_presets_for_scenario("returnhome", false)
			end)
			self:set(gsec, "flush_set", "1")
		end
	elseif prev_network_mode == "returnhome" then
		if not is_shunt then
			local obp_f = s and s.fields and s.fields["_proxy_preset"]
			local obp_v = obp_f and obp_f:formvalue(gsec) or nil
			self:set(gsec, "use_direct_list", "1")
			self:set(gsec, "use_proxy_list", "1")
			self:set(gsec, "use_block_list", "1")
			if obp_v == "gfwlist" and has_gfwlist then
				self:set(gsec, "use_gfw_list", "1")
				self:set(gsec, "chn_list", "0")
				self:set(gsec, "tcp_proxy_mode", "disable")
				self:set(gsec, "udp_proxy_mode", "disable")
			elseif obp_v == "global" or not (has_chnlist or has_chnroute) then
				self:set(gsec, "use_gfw_list", "0")
				self:set(gsec, "chn_list", "0")
				self:set(gsec, "tcp_proxy_mode", "proxy")
				self:set(gsec, "udp_proxy_mode", "proxy")
			else
				self:set(gsec, "use_gfw_list", "0")
				self:set(gsec, "chn_list", "direct")
				self:set(gsec, "tcp_proxy_mode", "proxy")
				self:set(gsec, "udp_proxy_mode", "proxy")
			end
		end
		local r_dns = (self:get(gsec, "remote_dns") or ""):match("^([^,:#]+)")
		if not r_dns or DOMESTIC_DNS_IPS[r_dns] or is_domestic_endpoint(r_dns) then
			self:set(gsec, "remote_dns", "1.1.1.1")
		end
		local v2p = self:get(gsec, "v2ray_dns_mode") or "doh"
		local r_dot = self:get(gsec, "remote_dns_dot") or ""
		if r_dot ~= "" and ((v2p == "quic" and is_doq_unsupported(r_dot, false)) or (v2p ~= "quic" and is_dot_unsupported(r_dot, false))) then
			self:set(gsec, "remote_dns_dot", (v2p == "quic") and "dns.adguard-dns.com,94.140.14.14" or "1.1.1.1")
		end
		local r_doh = trim_doh(self:get(gsec, "remote_dns_doh") or "")
		if r_doh == "" or is_domestic_doh(r_doh) or (v2p == "http3" and is_doh3_unsupported(r_doh)) then
			self:set(gsec, "remote_dns_doh", "https://1.1.1.1/dns-query")
		end
		local d_dns = (self:get(gsec, "direct_dns") or ""):match("^([^,:#]+)")
		if d_dns and (OVERSEAS_REMOTE_DNS[d_dns] or is_overseas_endpoint(d_dns)) then
			self:set(gsec, "direct_dns", "223.5.5.5")
		end
		local ddm = self:get(gsec, "direct_dns_mode") or ""
		local d_doh = trim_doh(self:get(gsec, "direct_dns_doh") or "")
		if d_doh ~= "" and (is_overseas_doh(d_doh) or (ddm == "http3" and is_doh3_unsupported(d_doh))) then
			self:set(gsec, "direct_dns_doh", "https://223.5.5.5/dns-query")
		end
		pcall(function()
			require("luci.kwall.util_simple_shunt").sync_presets_for_scenario("outbound", false)
		end)
		self:set(gsec, "flush_set", "1")
	else
		local r_dns = (self:get(gsec, "remote_dns") or ""):match("^([^,:#]+)")
		if not r_dns or DOMESTIC_DNS_IPS[r_dns] or is_domestic_endpoint(r_dns) then
			self:set(gsec, "remote_dns", "1.1.1.1")
		end
		local v2p = self:get(gsec, "v2ray_dns_mode") or "doh"
		local r_dot = self:get(gsec, "remote_dns_dot") or ""
		if r_dot ~= "" and ((v2p == "quic" and is_doq_unsupported(r_dot, false)) or (v2p ~= "quic" and is_dot_unsupported(r_dot, false))) then
			self:set(gsec, "remote_dns_dot", (v2p == "quic") and "dns.adguard-dns.com,94.140.14.14" or "1.1.1.1")
		end
		local r_doh = trim_doh(self:get(gsec, "remote_dns_doh") or "")
		if r_doh == "" or is_domestic_doh(r_doh) or (v2p == "http3" and is_doh3_unsupported(r_doh)) then
			self:set(gsec, "remote_dns_doh", "https://1.1.1.1/dns-query")
		end
		local d_dns = (self:get(gsec, "direct_dns") or ""):match("^([^,:#]+)")
		if d_dns and (OVERSEAS_REMOTE_DNS[d_dns] or is_overseas_endpoint(d_dns)) then
			self:set(gsec, "direct_dns", "223.5.5.5")
		end
		local ddm = self:get(gsec, "direct_dns_mode") or ""
		local d_doh = trim_doh(self:get(gsec, "direct_dns_doh") or "")
		if d_doh ~= "" and (is_overseas_doh(d_doh) or (ddm == "http3" and is_doh3_unsupported(d_doh))) then
			self:set(gsec, "direct_dns_doh", "https://223.5.5.5/dns-query")
		end
	end

	if auto_on or is_shunt then
		local target_dm = resolve_effective_dns_mode(self, gsec, nid)
		if cur_dm ~= target_dm then
			self:set(gsec, "dns_mode", target_dm)
		end
		if target_dm == "sing-box" then
			local v2m = self:get(gsec, "v2ray_dns_mode") or ""
			if v2m == "" then
				self:set(gsec, "v2ray_dns_mode", "doh")
			end
		end
	end
end

m:appendTemplate("/global/status")

-- [[ Single-Page Basic Settings (No Sub-Tabs, Clear Visual Grouping) ]]--
s = m:section(NamedSection, "@global[0]", "global")

local function add_divider(key, title, desc, is_first, is_raw_html)
	local d = s:option(DummyValue, key, "")
	d.template = m:template_path("/cbi/section_divider")
	d.divider_title = title
	if is_raw_html then
		d.divider_desc_html = desc or ""
	else
		d.divider_desc = desc or ""
	end
	d.is_first = is_first
	return d
end

local simple_takeover_map = {}
local simple_node_map = {}
for _, v in ipairs(shunt_list) do
	simple_node_map[v.id] = true
	if m:get(v.id, "simple_takeover") ~= "0" then
		simple_takeover_map[v.id] = true
	end
end

local function is_form_simple_takeover(sec)
	local nf = s.fields["node"]
	local nid = (nf and nf:formvalue(sec)) or m:get(sec, "node") or ""
	return simple_takeover_map[nid] == true
end

---- Group 1: Main Switch, Outbound Node & Routing Mode
add_divider("_div_proxy", translate("Proxy & Routing"), translate("Core outbound switch, active node, and traffic shunt mode"), true)

o = s:option(Flag, "enabled", translate("Main switch"))
o.rmempty = false

o = s:option(ListValue, "network_mode", translate("Running Scenario"),
	translate("Automatically adapts built-in 204 probe targets, proxy/direct DNS direction, and routing defaults across the entire plugin."))
o.default = "outbound"
o.rmempty = false
o:value("outbound", translate("Mainland Outbound (Access Overseas Network)"))
o:value("returnhome", translate("Overseas Return-to-China (Unlock Mainland Media & Services)"))
o.cfgvalue = function(self, section)
	local v = m:get(section, self.option)
	if v == "returnhome" or v == "outbound" then
		return v
	end
	return api.is_returnhome_mode() and "returnhome" or "outbound"
end

o = s:option(ListValue, "node", "<span class='pw-key-field-title'>" .. translate("Proxy Node") .. "</span>")
o.template = m:template_path("/cbi/nodes_listvalue")
o:value("", translate("Close"))
o.group = {""}
if m:get("@global[0]", "failover_enable") == "1" then
	local fo_strat = m:get("@global[0]", "failover_strategy") or "optimal"
	local fo_badge = (fo_strat == "optimal") and translate("Smart Optimal Enabled (Latency Optimal + Auto Failover)") or translate("Smart Optimal Enabled (Primary-Backup Failover)")
	o.description = string.format(
		'<span class="pw-text-ok" style="font-weight:600;">● %s</span> · <a href="%s" style="font-weight:600;text-decoration:underline;">%s →</a>',
		fo_badge, api.url("failover"), translate("View Status / Configure"))
else
	o.description = string.format(
		'<span style="opacity:0.78;">%s</span> <a href="%s" style="text-decoration:underline;">%s →</a>',
		translate("Need automatic lowest-latency node selection or outage hot-switching?"), api.url("failover"), translate("Configure Smart Optimal"))
end
o.write = function(self, section, value)
	if value and value ~= "" and m:get(value, "protocol") == "_shunt" then
		local cur_gnode = m:get(section, self.option) or ""
		local cur_def = m:get(value, "default_node")
		local need_auto_def = (not cur_def or cur_def == "")
			or (cur_def ~= "_direct" and cur_def ~= "_blackhole" and not m:get(cur_def))
			or (cur_gnode ~= value and m:get(value, "default_node_auto") == "1")
		if need_auto_def then
			local simple_util = require "luci.kwall.util_simple_shunt"
			local pref_def = simple_util.get_first_proxy_node_id(cur_gnode)
			if pref_def then
				m:set(value, "default_node", pref_def)
				m:set(value, "default_node_auto", "1")
			end
		end
	end
	return ListValue.write(self, section, value)
end

local current_node_id = m:get(s.section, "node")
local node_value = s.fields["node"]:formvalue(s.section)
if node_value then
	current_node_id = node_value
end

if has_singbox and #nodes_table > 0 and #normal_list == 0 and #iface_list == 0 then
	local tips = s:option(DummyValue, "tips", "　")
	tips.rawhtml = true
	tips.cfgvalue = function(t, n)
		return string.format('<a class="pw-text-warn" style="font-weight: 600;" href="#_pw_quickstart_box" onclick="window.pwOpenQuickSetup &amp;&amp; window.pwOpenQuickSetup(); return false;">%s</a>', translate("No proxy nodes yet - click Quick Import above to paste a subscription URL or node link."))
	end
end

-- Hidden dependency trackers (must precede dependent options)
local saved_dns_mode = m:get(s.section, "dns_mode") or ""
local saved_dns_auto = m:get(s.section, "dns_mode_auto")
local is_manual_l4_dns = (saved_dns_mode == "tcp" or saved_dns_mode == "udp")

if has_singbox then
	o = s:option(HideValue, "_node_sel_shunt", "")
	o:depends({ node = "__always__" })
end

o = s:option(HideValue, "_node_sel_simple_takeover", "")
o:depends({ node = "__always__" })

o = s:option(DummyValue, "_simple_mode_tip", translate("Proxy Routing Preset"))
o.rawhtml = true
o.cfgvalue = function()
	local xml = require "luci.xml"
	local simple_util = require "luci.kwall.util_simple_shunt"
	local spl_href = api.url("simple_shunt")
	local live_url = api.url("live_switch_outbound")
	local is_rh = api.is_returnhome_mode()
	local shunt_id = (m:get("simpleshunt") and "simpleshunt") or simple_util.ensure_singleton_shunt()
	local shunt_sec = (shunt_id and m:get(shunt_id)) or {}
	local eff_def = simple_util.get_effective_default_node(shunt_sec) or "_direct"

	local function resolve_lbl_and_tone(tid)
		if not tid or tid == "" then return translate("Close (Not use)"), "slate"
		elseif tid == "_default" then return translate("Use default outbound node"), "blue"
		elseif tid == "_direct" then return translate("Direct Connection"), "green"
		elseif tid == "_blackhole" then return translate("Blackhole (Block)"), "red"
		elseif tid == "_ai_sticky" then return translate("AI Anti-Ban Sticky"), "purple"
		end
		for _, dt in ipairs(api.DYNAMIC_SHUNT_TARGETS or {}) do
			if dt.key == tid then return translate(dt.label), "purple" end
		end
		local nsec = m:get(tid)
		if type(nsec) == "table" then
			return nsec.remarks or api.get_node_remarks(nsec) or tid, "blue"
		end
		return tid, "slate"
	end

	local picker_opts = {
		{ key = "_default", label = translate("Use default outbound node"), group = "", rule_only = true },
		{ key = "_direct", label = translate("Direct Connection"), group = "" },
		{ key = "_blackhole", label = translate("Blackhole (Block)"), group = "" },
	}
	if not is_rh then
		local dyn_grp = translate("Dynamic Auto-Optimal Pools")
		picker_opts[#picker_opts + 1] = { key = "_ai_sticky", label = translate("AI Anti-Ban Sticky"), group = dyn_grp, rule_only = true }
		for _, dt in ipairs(api.DYNAMIC_SHUNT_TARGETS or {}) do
			if dt.key ~= "_auto_keyword" then
				picker_opts[#picker_opts + 1] = { key = dt.key, label = translate(dt.label), group = dyn_grp, rule_only = true }
			end
		end
	end
	for _, v in ipairs(nodes_table) do
		if v.protocol ~= "_shunt" then
			local grp = (v.group and v.group ~= "") and v.group or translate("default")
			picker_opts[#picker_opts + 1] = {
				key = v.id,
				label = v.remark or v.remarks or v.id,
				group = grp,
			}
		end
	end

	local slots_html = {}
	local def_lbl, def_tone = resolve_lbl_and_tone(eff_def)
	slots_html[#slots_html + 1] = table.concat({
		'<button type="button" class="pw-bare-btn pw-gs-chip is-def" data-scope="shunt_default" data-rid="" data-cur="', xml.pcdata(eff_def),
		'" data-title="', xml.pcdata(translate("Default Outbound")), '" onclick="window.pwOpenGsSlotPicker(this)">',
		'<span class="pw-gs-slot-name">🛡 ', xml.pcdata(translate("Default Outbound")), '</span>',
		'<span class="pw-gs-slot-val tone-', def_tone, '">', xml.pcdata(def_lbl), ' ▾</span>',
		'</button>'
	})

	m:foreach("simple_shunt_rule", function(r)
		local rid = r[".name"] or ""
		if r.enabled ~= "0" and rid ~= "" and not rid:find("^spl_dev_") then
			local rnode = r.node or "_default"
			local rlbl, rtone = resolve_lbl_and_tone(rnode)
			local rmk = r.remarks or rid
			slots_html[#slots_html + 1] = table.concat({
				'<button type="button" class="pw-bare-btn pw-gs-chip" data-scope="shunt_rule" data-rid="', xml.pcdata(rid),
				'" data-cur="', xml.pcdata(rnode), '" data-title="', xml.pcdata(rmk), '" onclick="window.pwOpenGsSlotPicker(this)">',
				'<span class="pw-gs-slot-name">', xml.pcdata(rmk), '</span>',
				'<span class="pw-gs-slot-val tone-', rtone, '">', xml.pcdata(rlbl), ' ▾</span>',
				'</button>'
			})
		end
	end)

	local opts_json = (api.jsonc.stringify(picker_opts) or "[]"):gsub("</", "<\/")
	return table.concat({
		[[<style>
			.pw-gs-card { padding: 10px 12px; border-radius: 9px; border: 1px solid rgba(37,99,235,0.26); background: color-mix(in srgb, var(--pw-accent, #2563eb) 6%, transparent); }
			.pw-gs-head { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 6px 10px; font-size: 12.5px; line-height: 1.45; }
			.pw-gs-grid { display: flex; flex-wrap: wrap; gap: 6px; margin-top: 9px; padding-top: 8px; border-top: 1px dashed rgba(127,127,127,0.24); }
			.pw-gs-chip { display: inline-flex; align-items: center; gap: 6px; padding: 4px 9px; border-radius: 7px; border: 1px solid var(--pw-sub-border, rgba(127,127,127,0.28)); background: var(--pw-card-bg, rgba(255,255,255,0.72)); color: inherit; font-size: 12px; cursor: pointer; max-width: 100%; transition: border-color 0.14s ease; }
			html[data-darkmode="true"] .pw-gs-chip, html[data-pw-dark="1"] .pw-gs-chip { background: rgba(30,41,59,0.72); }
			.pw-gs-chip:hover { border-color: var(--pw-accent, #2563eb); }
			.pw-gs-chip.is-def { border-color: rgba(37,99,235,0.42); }
			.pw-gs-slot-name { font-weight: 700; white-space: nowrap; }
			.pw-gs-slot-val { padding: 1px 7px; border-radius: 999px; font-size: 11.5px; font-weight: 600; max-width: 190px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; background: rgba(37,99,235,0.12); color: #1d4ed8; }
			.pw-gs-slot-val.tone-green { background: rgba(22,163,74,0.13); color: #15803d; }
			.pw-gs-slot-val.tone-red { background: rgba(239,68,68,0.13); color: #dc2626; }
			.pw-gs-slot-val.tone-purple { background: rgba(147,51,234,0.13); color: #7e22ce; }
			.pw-gs-slot-val.tone-slate { background: rgba(100,116,139,0.14); color: #475569; }
			html[data-darkmode="true"] .pw-gs-slot-val, html[data-pw-dark="1"] .pw-gs-slot-val { color: #93c5fd; background: rgba(59,130,246,0.2); }
			html[data-darkmode="true"] .pw-gs-slot-val.tone-green, html[data-pw-dark="1"] .pw-gs-slot-val.tone-green { color: #4ade80; background: rgba(34,197,94,0.2); }
			html[data-darkmode="true"] .pw-gs-slot-val.tone-red, html[data-pw-dark="1"] .pw-gs-slot-val.tone-red { color: #f87171; background: rgba(239,68,68,0.22); }
			html[data-darkmode="true"] .pw-gs-slot-val.tone-purple, html[data-pw-dark="1"] .pw-gs-slot-val.tone-purple { color: #d8b4fe; background: rgba(168,85,247,0.22); }
			.pw-gs-pop { position: fixed; z-index: 2147483640; width: min(320px, 92vw); max-height: min(380px, 68vh); display: flex; flex-direction: column; border-radius: 10px; border: 1px solid rgba(127,127,127,0.32); background: var(--pw-modal-bg, #ffffff); color: var(--pw-modal-fg, #0f172a); box-shadow: 0 12px 32px rgba(0,0,0,0.24); overflow: hidden; }
			html[data-darkmode="true"] .pw-gs-pop, html[data-pw-dark="1"] .pw-gs-pop { background: #1e293b; color: #f1f5f9; border-color: rgba(148,163,184,0.28); }
			.pw-gs-pop-hdr { padding: 8px 10px; border-bottom: 1px solid rgba(127,127,127,0.2); display: flex; flex-direction: column; gap: 6px; }
			.pw-gs-pop-list { overflow-y: auto; padding: 6px; flex: 1 1 auto; font-size: 12.5px; }
			.pw-gs-pop-grp { font-size: 11px; font-weight: 700; opacity: 0.65; padding: 5px 6px 2px; }
			.pw-gs-pop-item { display: block; width: 100%; text-align: left; padding: 6px 8px; border: 0; border-radius: 6px; background: transparent; color: inherit; cursor: pointer; font-size: 12.5px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
			.pw-gs-pop-item:hover { background: rgba(37,99,235,0.12); }
			.pw-gs-pop-item.is-sel { background: #2563eb; color: #ffffff; font-weight: 700; }
		</style>]],
		'<div class="pw-gs-card">',
		'<div class="pw-gs-head"><div><b>', xml.pcdata(translate("Simple Shunt Takeover Active")), '</b>：',
		xml.pcdata(translate("Click any shunt slot below to hot-switch its outbound immediately without leaving Basic Settings.")),
		' <span id="pw_gs_live_toast" class="pw-pill pw-pill-green" style="display:none;font-size:11px;margin-left:4px;"></span></div>',
		'<a href="', spl_href, '" style="font-weight:600;text-decoration:underline;white-space:nowrap;">', xml.pcdata(translate("Open Simple Shunt")), ' →</a></div>',
		'<div class="pw-gs-grid">', table.concat(slots_html, ""), '</div>',
		'</div>',
		'<script type="text/javascript">(function(){',
		'var GS_OPTS = ', opts_json, ';',
		'var GS_URL = "', live_url, '";',
		'var activePop = null, activeBtn = null;',
		'function closePop(){ if(activePop){ activePop.remove(); activePop = null; activeBtn = null; } }',
		'function toneOf(k){ if(k==="_direct") return "green"; if(k==="_blackhole") return "red"; if(k==="_ai_sticky"||k.indexOf("_auto_")===0) return "purple"; return "blue"; }',
		'window.pwOpenGsSlotPicker = function(btn){',
		'  if(!btn) return;',
		'  if(activeBtn === btn){ closePop(); return; }',
		'  closePop(); activeBtn = btn;',
		'  var scope = btn.getAttribute("data-scope") || "shunt_rule";',
		'  var rid = btn.getAttribute("data-rid") || "";',
		'  var cur = btn.getAttribute("data-cur") || "";',
		'  var title = btn.getAttribute("data-title") || "";',
		'  var pop = document.createElement("div"); pop.className = "pw-gs-pop";',
		'  var hdr = document.createElement("div"); hdr.className = "pw-gs-pop-hdr";',
		'  var topRow = document.createElement("div"); topRow.style.cssText = "display:flex;align-items:center;justify-content:space-between;font-size:12px;font-weight:700;";',
		'  var tSpan = document.createElement("span"); tSpan.textContent = title;',
		'  var xBtn = document.createElement("button"); xBtn.type = "button"; xBtn.className = "pw-bare-btn"; xBtn.style.cssText = "cursor:pointer;opacity:0.7;padding:0 4px;"; xBtn.textContent = "✕"; xBtn.onclick = closePop;',
		'  topRow.appendChild(tSpan); topRow.appendChild(xBtn); hdr.appendChild(topRow);',
		'  var inp = document.createElement("input"); inp.type = "search"; inp.className = "cbi-input-text"; inp.style.cssText = "width:100%!important;margin:0!important;padding:4px 8px;font-size:12px;box-sizing:border-box;"; inp.placeholder = "🔍 ', xml.pcdata(translate("Filter outbound or node...")), '";',
		'  hdr.appendChild(inp); pop.appendChild(hdr);',
		'  var listEl = document.createElement("div"); listEl.className = "pw-gs-pop-list"; pop.appendChild(listEl);',
		'  function renderList(q){',
		'    listEl.innerHTML = ""; var ql = (q||"").trim().toLowerCase(); var lastGrp = null;',
		'    GS_OPTS.forEach(function(o){',
		'      if(scope === "shunt_default" && o.rule_only) return;',
		'      if(ql && (o.label + " " + (o.group||"")).toLowerCase().indexOf(ql) === -1) return;',
		'      var g = o.group || "";',
		'      if(g !== "" && g !== lastGrp){ lastGrp = g; var gd = document.createElement("div"); gd.className = "pw-gs-pop-grp"; gd.textContent = g; listEl.appendChild(gd); }',
		'      var it = document.createElement("button"); it.type = "button"; it.className = "pw-gs-pop-item" + (o.key === cur ? " is-sel" : ""); it.textContent = o.label;',
		'      it.onclick = function(){',
		'        it.disabled = true;',
		'        var fd = new FormData(); fd.append("scope", scope); fd.append("target", o.key); if(rid) fd.append("rule_id", rid);',
		'        fetch(GS_URL, { method: "POST", body: fd }).then(function(r){ return r.json(); }).then(function(res){',
		'          if(!res || !res.ok){ alert((res && res.message) || "Error"); it.disabled = false; return; }',
		'          btn.setAttribute("data-cur", o.key);',
		'          var vSpan = btn.querySelector(".pw-gs-slot-val");',
		'          if(vSpan){ vSpan.className = "pw-gs-slot-val tone-" + toneOf(o.key); vSpan.textContent = o.label + " ▾"; }',
		'          if(typeof res.uci_changes_count === "number" && window.L && L.ui && L.ui.changes && typeof L.ui.changes.setIndicator === "function"){ try{ L.ui.changes.setIndicator(res.uci_changes_count); }catch(e){} }',
		'          var tst = document.getElementById("pw_gs_live_toast");',
		'          if(tst){ tst.textContent = (res.mode === "hot" ? "⚡ " : "↻ ") + title + " → " + o.label; tst.style.display = "inline-flex"; clearTimeout(window._pwGsTst); window._pwGsTst = setTimeout(function(){ tst.style.display = "none"; }, 3200); }',
		'          closePop();',
		'        }).catch(function(){ it.disabled = false; closePop(); });',
		'      };',
		'      listEl.appendChild(it);',
		'    });',
		'  }',
		'  inp.addEventListener("input", function(){ renderList(inp.value); });',
		'  renderList("");',
		'  document.body.appendChild(pop); activePop = pop;',
		'  var rect = btn.getBoundingClientRect();',
		'  var top = rect.bottom + 6; if(top + 320 > window.innerHeight) top = Math.max(10, rect.top - Math.min(320, pop.offsetHeight || 280) - 6);',
		'  var left = Math.min(Math.max(8, rect.left), Math.max(8, window.innerWidth - 332));',
		'  pop.style.top = top + "px"; pop.style.left = left + "px";',
		'  setTimeout(function(){ try{ inp.focus(); }catch(e){} }, 20);',
		'};',
		'document.addEventListener("mousedown", function(ev){ if(activePop && !activePop.contains(ev.target) && (!activeBtn || !activeBtn.contains(ev.target))) closePop(); });',
		'document.addEventListener("keydown", function(ev){ if(ev.key === "Escape") closePop(); });',
		'})();</script>'
	})
end
o:depends("_node_sel_simple_takeover", "1")

local function detect_proxy_preset(sec)
	local chn = (has_chnlist or has_chnroute) and (m:get(sec, "chn_list") or "direct") or "0"
	local tcp_m = m:get(sec, "tcp_proxy_mode") or "proxy"
	if chn == "0" and tcp_m == "disable" and has_gfwlist then
		return "gfwlist"
	elseif chn == "0" and tcp_m ~= "disable" then
		return "global"
	end
	return (has_chnlist or has_chnroute) and "chnroute" or "global"
end

local function detect_returnhome_preset(sec)
	local chn = (has_chnlist or has_chnroute) and (m:get(sec, "chn_list") or "proxy") or "0"
	local tcp_m = m:get(sec, "tcp_proxy_mode") or "disable"
	if chn == "0" and tcp_m ~= "disable" then
		return "returnhome_global"
	end
	return (has_chnlist or has_chnroute) and "returnhome_chn" or "returnhome_global"
end

o = s:option(ListValue, "_returnhome_preset", translate("Proxy Routing Preset"),
	translate("Mainland China domains and IPs tunnel through your return node with domestic DNS, while overseas local traffic goes direct. For media-only unlock (saving home upload bandwidth), switch Proxy Node to Simple Shunt.")
	.. string.format(' <a href="%s" style="font-weight:600;text-decoration:underline;">%s →</a>', api.url("simple_shunt"), translate("Open Simple Shunt")))
o.default = (has_chnlist or has_chnroute) and "returnhome_chn" or "returnhome_global"
if has_chnlist or has_chnroute then
	o:value("returnhome_chn", translate("Mainland China Only (Recommended)"))
end
o:value("returnhome_global", translate("Global Return-to-China"))
o:depends({ _node_sel_simple_takeover = "", network_mode = "returnhome" })
o.cfgvalue = function(self, section)
	return detect_returnhome_preset(section)
end
o.write = function(self, section, value)
	if is_form_simple_takeover(section) then return end
	local nm_f = s.fields["network_mode"]
	if nm_f and nm_f:formvalue(section) ~= "returnhome" then return end
	local prev_p = self:cfgvalue(section)
	if value ~= prev_p then
		self.map.changed = true
		m:set(section, "flush_set", "1")
	end
	m:set(section, "use_direct_list", "1")
	m:set(section, "use_proxy_list", "1")
	m:set(section, "use_block_list", "1")
	m:set(section, "use_gfw_list", "0")
	if value == "returnhome_global" or not (has_chnlist or has_chnroute) then
		m:set(section, "chn_list", "0")
		m:set(section, "tcp_proxy_mode", "proxy")
		m:set(section, "udp_proxy_mode", "proxy")
	else
		m:set(section, "chn_list", "proxy")
		m:set(section, "tcp_proxy_mode", "disable")
		m:set(section, "udp_proxy_mode", "disable")
	end
end
o.remove = function() end

o = s:option(ListValue, "_proxy_preset", translate("Proxy Routing Preset"),
	translate("Custom Direct / Proxy / Block lists in Rule Manage remain active automatically in all presets.")
	.. string.format(' <a href="%s" style="font-weight:600;text-decoration:underline;">%s →</a>', api.url("rule"), translate("Rule Manage")))
o.default = (has_chnlist or has_chnroute) and "chnroute" or "global"
if has_chnlist or has_chnroute then
	o:value("chnroute", translate("Bypass Mainland China (Recommended)"))
end
if has_gfwlist then
	o:value("gfwlist", translate("GFW List Only"))
end
o:value("global", translate("Global Proxy"))
o:depends({ _node_sel_simple_takeover = "", network_mode = "outbound" })
o.cfgvalue = function(self, section)
	return detect_proxy_preset(section)
end
o.write = function(self, section, value)
	if is_form_simple_takeover(section) then return end
	local nm_f = s.fields["network_mode"]
	if nm_f and nm_f:formvalue(section) == "returnhome" then return end
	local prev_p = self:cfgvalue(section)
	if value ~= prev_p then
		self.map.changed = true
		m:set(section, "flush_set", "1")
	end
	m:set(section, "use_direct_list", "1")
	m:set(section, "use_proxy_list", "1")
	m:set(section, "use_block_list", "1")
	if value == "gfwlist" and has_gfwlist then
		m:set(section, "use_gfw_list", "1")
		m:set(section, "chn_list", "0")
		m:set(section, "tcp_proxy_mode", "disable")
		m:set(section, "udp_proxy_mode", "disable")
	elseif value == "global" or not (has_chnlist or has_chnroute) then
		m:set(section, "use_gfw_list", "0")
		m:set(section, "chn_list", "0")
		m:set(section, "tcp_proxy_mode", "proxy")
		m:set(section, "udp_proxy_mode", "proxy")
	else
		m:set(section, "use_gfw_list", "0")
		m:set(section, "chn_list", "direct")
		m:set(section, "tcp_proxy_mode", "proxy")
		m:set(section, "udp_proxy_mode", "proxy")
	end
end
o.remove = function() end

o = s:option(DummyValue, "_underlay_bar", "")
o.template = m:template_path("/global/underlay_bar")

---- Group 2: Forwarding Ports (Localhost / Client scope & port exemptions live in Advanced Settings -> Forwarding Settings)
local COMMON_TCP_PORTS = "22,25,53,80,143,443,853,873,5222,8080,8443,9418"

local function get_fwd_sec_id()
	local sid = nil
	m:foreach("global_forwarding", function(gf)
		sid = gf[".name"]
		return false
	end)
	if sid and m:get(sid) then
		return sid
	end
	if m:get("@global_forwarding[0]") then
		return "@global_forwarding[0]"
	end
	return nil
end

local function ensure_fwd_sec_id()
	local sid = get_fwd_sec_id()
	if not sid and m.uci and m.uci.add then
		sid = m.uci:add(m.config, "global_forwarding")
	end
	return sid or "@global_forwarding[0]"
end

local redir_port_validate = function(self, value, t)
	value = api.normalize_net_token(value or "", "ports")
	if value == "" then
		return self.default
	end
	if value == "disable" then
		return "disable"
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

local lan_mode_cur = m:get("@global[0]", "lan_access_mode") or "default"
local active_lan_acl_cnt = 0
m:foreach("lan_acl", function(r)
	if r.enabled ~= "0" then active_lan_acl_cnt = active_lan_acl_cnt + 1 end
end)

local fwd_adv_url = api.url("other") .. "?tab=forwarding"
local dev_acl_url = api.url("devices")
local fwd_status_parts = {
	string.format('<span style="opacity:0.68;">%s</span>', translate("TCP and UDP destination ports intercepted by transparent proxy"))
}
if not api.get_transparent_proxy_support() then
	fwd_status_parts[#fwd_status_parts + 1] = string.format(
		'<span class="pw-text-danger" style="font-weight:600;">⚠ %s</span>',
		translate("Missing TProxy Components"))
else
	local lo_on = (m:get("@global[0]", "localhost_proxy") ~= "0")
	local cl_on = (m:get("@global[0]", "client_proxy") ~= "0")
	if not lo_on and not cl_on then
		fwd_status_parts[#fwd_status_parts + 1] = string.format(
			'<a href="%s" style="color:#d97706;font-weight:600;text-decoration:underline;">%s</a>',
			fwd_adv_url, translate("Transparent Proxy Off"))
	elseif not cl_on then
		fwd_status_parts[#fwd_status_parts + 1] = string.format(
			'<a href="%s" style="color:#d97706;font-weight:600;text-decoration:underline;">%s</a>',
			fwd_adv_url, translate("Client Proxy Off"))
	elseif not lo_on then
		fwd_status_parts[#fwd_status_parts + 1] = string.format(
			'<a href="%s" style="color:#2563eb;font-weight:600;text-decoration:underline;">%s</a>',
			fwd_adv_url, translate("Localhost Proxy Off"))
	end
end
if lan_mode_cur == "whitelist" then
	fwd_status_parts[#fwd_status_parts + 1] = string.format(
		'<a href="%s" style="color:#16a34a;font-weight:600;text-decoration:underline;">🛡 %s (%d)</a>',
		dev_acl_url, translate("Whitelist Proxy Mode"), active_lan_acl_cnt)
elseif active_lan_acl_cnt > 0 then
	fwd_status_parts[#fwd_status_parts + 1] = string.format(
		'<a href="%s" style="color:#16a34a;font-weight:600;text-decoration:underline;">⚡ %s (%d)</a>',
		dev_acl_url, translate("Kernel Device Rules"), active_lan_acl_cnt)
end
fwd_status_parts[#fwd_status_parts + 1] = string.format(
	'<a href="%s" style="font-weight:600;text-decoration:underline;">%s →</a>',
	fwd_adv_url, translate("Forwarding Settings"))

add_divider("_div_forwarding", translate("Forwarding Ports"),
	table.concat(fwd_status_parts, '<span style="opacity:0.68;"> · </span>'), false, true)

o = s:option(Value, "_basic_tcp_redir_ports", translate("TCP Redir Ports"))
o.forcewrite = true
o.rmempty = false
o:value(COMMON_TCP_PORTS, translate("Common Use"))
o:value("1:65535", translate("All"))
o:value("80,443", translate("Only Web"))
o:value("disable", translate("Do Not Forward (Disable)"))
o.default = COMMON_TCP_PORTS
o.validate = redir_port_validate
o.cfgvalue = function(self)
	local fsec = get_fwd_sec_id()
	local v = fsec and m:get(fsec, "tcp_redir_ports") or nil
	return (v and v ~= "") and v or self.default
end
o.write = function(self, section, value)
	local fsec = ensure_fwd_sec_id()
	if m:get(fsec, "tcp_redir_ports") ~= value then
		self.map.changed = true
	end
	m:set(fsec, "tcp_redir_ports", value)
end
o.remove = function() end

o = s:option(Value, "_basic_udp_redir_ports", translate("UDP Redir Ports"),
	(translate("The port settings support single ports and ranges.<br>Separate multiple ports with commas (,).<br>Example: 21,80,443,1000:2000."):gsub("<br>", " ")))
o.forcewrite = true
o.rmempty = false
o:value("1:65535", translate("All"))
o:value("disable", translate("Do Not Forward (Disable)"))
o:value("53", "DNS (53)")
o.default = "1:65535"
o.validate = redir_port_validate
o.cfgvalue = function(self)
	local fsec = get_fwd_sec_id()
	local v = fsec and m:get(fsec, "udp_redir_ports") or nil
	return (v and v ~= "") and v or self.default
end
o.write = function(self, section, value)
	local fsec = ensure_fwd_sec_id()
	if m:get(fsec, "udp_redir_ports") ~= value then
		self.map.changed = true
	end
	m:set(fsec, "udp_redir_ports", value)
end
o.remove = function() end

o = s:option(Flag, "_basic_disable_proxy_quic", translate("Disable Proxy QUIC (UDP 443)"),
	translate("Block UDP 443 on proxied traffic so YouTube, Chrome, and overseas sites fall back to TCP/TLS seamlessly, avoiding evening ISP UDP QoS throttling while keeping domestic direct HTTP/3 untouched."))
o.default = "1"
o.forcewrite = true
o.rmempty = false
o.cfgvalue = function(self)
	local fsec = get_fwd_sec_id()
	local v = fsec and m:get(fsec, "udp_proxy_drop_ports") or nil
	if v == nil then return "1" end
	return (v ~= "disable" and v ~= "" and v ~= "0") and "1" or "0"
end
o.write = function(self, section, value)
	local fsec = ensure_fwd_sec_id()
	local cur = m:get(fsec, "udp_proxy_drop_ports")
	local on = (tostring(value or "0") == "1")
	local next_val
	if on then
		if cur and cur ~= "disable" and cur ~= "" and cur ~= "0" then
			next_val = cur
		else
			next_val = "443"
		end
	else
		next_val = "disable"
	end
	if cur ~= next_val then
		self.map.changed = true
		m:set(fsec, "udp_proxy_drop_ports", next_val)
	end
end
o.remove = function() end

---- Group 3: Primary DNS Resolution (DNS backend auto-follows active node; manual override in Advanced Settings)
local dns_adv_url = api.url("other") .. "?tab=adv"
local dns_engine_desc
if is_manual_l4_dns then
	dns_engine_desc = string.format(
		'<span style="opacity:0.68;">%s · </span><span class="pw-text-warn" style="font-weight:600;">%s: %s</span><span style="opacity:0.68;"> · </span><a href="%s" style="font-weight:600;text-decoration:underline;">%s →</a>',
		translate("Remote anti-pollution DNS and domestic Direct DNS"),
		translate("Filter Mode Locked"),
		translatef("Requery DNS By %s", saved_dns_mode:upper()),
		dns_adv_url, translate("Advanced DNS"))
elseif saved_dns_auto == "0" and saved_dns_mode == "sing-box" then
	dns_engine_desc = string.format(
		'<span style="opacity:0.68;">%s · </span><span class="pw-text-accent" style="font-weight:600;">%s: Sing-Box</span><span style="opacity:0.68;"> · </span><a href="%s" style="font-weight:600;text-decoration:underline;">%s →</a>',
		translate("Remote anti-pollution DNS and domestic Direct DNS"),
		translate("Filter Mode Locked"),
		dns_adv_url, translate("Advanced DNS"))
else
	dns_engine_desc = string.format(
		'<span style="opacity:0.68;">%s · </span><a href="%s" style="font-weight:600;text-decoration:underline;">%s →</a>',
		translate("Remote anti-pollution DNS and domestic Direct DNS (engine auto-matches active node)"),
		dns_adv_url, translate("Advanced DNS"))
end
add_divider("_div_dns", translate("DNS Resolution"), dns_engine_desc, false, true)

local allow_sb_ext_proto = has_singbox and true or false

local function get_active_form_scenario(sec)
	local nm_f = s.fields["network_mode"]
	local v = nm_f and nm_f:formvalue(sec)
	if v == "returnhome" or v == "outbound" then return v end
	return api.is_returnhome_mode() and "returnhome" or "outbound"
end

local function is_active_form_shunt(sec)
	local nf = s.fields["node"]
	local nid = (nf and nf:formvalue(sec)) or m:get(sec, "node") or ""
	return nid ~= "" and simple_node_map[nid] == true
end

local function get_active_remote_proto_class(sec)
	if not has_singbox then
		return "l4"
	end
	if is_manual_l4_dns and not is_active_form_shunt(sec) then
		return "l4"
	end
	local vf = s.fields["v2ray_dns_mode"]
	local vp = (vf and vf:formvalue(sec)) or m:get(sec, "v2ray_dns_mode") or "doh"
	if vp == "tcp" or vp == "udp" then
		return "l4"
	elseif vp == "tls" and allow_sb_ext_proto then
		return "tls"
	elseif vp == "quic" and allow_sb_ext_proto then
		return "quic"
	elseif vp == "http3" and allow_sb_ext_proto then
		return "http3"
	end
	return "doh"
end

local function get_active_direct_proto_class(sec)
	local df = s.fields["direct_dns_mode"]
	local dp = (df and df:formvalue(sec)) or m:get(sec, "direct_dns_mode") or ""
	if dp == "udp" or dp == "tcp" then
		return "l4"
	elseif dp == "http3" and has_singbox then
		return "http3"
	elseif (dp == "doh" or dp == "http3") and has_singbox then
		return "doh"
	end
	return ""
end

if has_singbox then
	o = s:option(ListValue, "v2ray_dns_mode", translate("Remote DNS") .. " " .. translate("Request protocol"))
	o.default = "doh"
	o:value("doh", "DoH")
	o:value("tcp", "TCP")
	o:value("udp", "UDP")
	if allow_sb_ext_proto then
		o:value("http3", "HTTP3(DoH3)")
		o:value("tls", "TLS(DoT)")
		o:value("quic", "QUIC(DoQ)")
	end
	if is_manual_l4_dns then
		o:depends("_node_sel_shunt", "1")
	end
end

local l4_locked_desc = is_manual_l4_dns and string.format('%s (<a href="%s" style="text-decoration:underline;">%s</a>)',
	translatef("Requery DNS By %s", saved_dns_mode:upper()),
	api.url("other") .. "?tab=adv",
	translate("Other Settings")) or nil

-- 1A. Outbound Remote DNS: Plain TCP / UDP (Port 53)
local function bind_remote_l4_depends(opt, nm_val)
	if has_singbox then
		if is_manual_l4_dns then
			opt:depends({ network_mode = nm_val, _node_sel_shunt = "" })
			opt:depends({ network_mode = nm_val, _node_sel_shunt = "1", v2ray_dns_mode = "tcp" })
			opt:depends({ network_mode = nm_val, _node_sel_shunt = "1", v2ray_dns_mode = "udp" })
		else
			opt:depends({ network_mode = nm_val, v2ray_dns_mode = "tcp" })
			opt:depends({ network_mode = nm_val, v2ray_dns_mode = "udp" })
		end
	else
		opt:depends({ network_mode = nm_val })
	end
end

o = s:option(Value, "_remote_dns_ob_l4", translate("Remote DNS"))
o.forcewrite = true
o.validate = l4_dns_validate
o.default = "1.1.1.1"
if l4_locked_desc then o.description = l4_locked_desc end
o:value("1.1.1.1", "1.1.1.1 (Cloudflare)")
o:value("1.1.1.2", "1.1.1.2 (Cloudflare-Security)")
o:value("8.8.8.8", "8.8.8.8 (Google)")
o:value("8.8.4.4", "8.8.4.4 (Google-Backup)")
o:value("9.9.9.9", "9.9.9.9 (Quad9)")
o:value("149.112.112.112", "149.112.112.112 (Quad9-Backup)")
o:value("208.67.222.222", "208.67.222.222 (OpenDNS)")
o:value("208.67.220.220", "208.67.220.220 (OpenDNS-Backup)")
o:value("94.140.14.14", "94.140.14.14 (AdGuard)")
bind_remote_l4_depends(o, "outbound")
o.cfgvalue = function(self, section)
	local v = api.trim(m:get(section, "remote_dns") or "")
	local h = v:match("^([^,:#]+)") or ""
	if v == "" or DOMESTIC_DNS_IPS[h] or is_domestic_endpoint(v) then
		return self.default
	end
	return v
end
o.write = function(self, section, value)
	if get_active_form_scenario(section) ~= "outbound" or get_active_remote_proto_class(section) ~= "l4" then return end
	if m:get(section, "remote_dns") ~= value then self.map.changed = true end
	m:set(section, "remote_dns", value)
end
o.remove = function() end

-- 1B. Return-to-China Remote DNS: Plain TCP / UDP (Port 53, Domestic Resolvers Only)
o = s:option(Value, "_remote_dns_rh_l4", translate("Remote DNS"))
o.forcewrite = true
o.validate = l4_dns_validate
o.default = "223.5.5.5"
if l4_locked_desc then o.description = l4_locked_desc end
o:value("223.5.5.5", "223.5.5.5 (AliDNS)")
o:value("223.6.6.6", "223.6.6.6 (AliDNS-Backup)")
o:value("119.29.29.29", "119.29.29.29 (DNSPod)")
o:value("180.184.1.1", "180.184.1.1 (Volcengine)")
o:value("114.114.114.114", "114.114.114.114 (114DNS)")
bind_remote_l4_depends(o, "returnhome")
o.cfgvalue = function(self, section)
	local v = api.trim(m:get(section, "remote_dns") or "")
	local h = v:match("^([^,:#]+)") or ""
	if v == "" or OVERSEAS_REMOTE_DNS[h] or is_overseas_endpoint(v) then
		return self.default
	elseif PLAIN_53_INCOMPATIBLE_CN[h] then
		return PLAIN_53_INCOMPATIBLE_CN[h]
	end
	return v
end
o.write = function(self, section, value)
	if get_active_form_scenario(section) ~= "returnhome" or get_active_remote_proto_class(section) ~= "l4" then return end
	if m:get(section, "remote_dns") ~= value then self.map.changed = true end
	m:set(section, "remote_dns", value)
end
o.remove = function() end

if allow_sb_ext_proto then
	-- 2A. Outbound Remote DNS: TLS / DoT (TCP Port 853)
	o = s:option(Value, "_remote_dns_ob_tls", translate("Remote DNS (DoT)"))
o.forcewrite = true
	o.description = translate("Format: Host[:Port][,IP] or IP[:Port] (optional IP avoids bootstrap DNS lookup)")
	o:value("1.1.1.1", "1.1.1.1 (Cloudflare)")
	o:value("1.1.1.2", "1.1.1.2 (Cloudflare-Security)")
	o:value("8.8.8.8", "8.8.8.8 (Google)")
	o:value("8.8.4.4", "8.8.4.4 (Google-Backup)")
	o:value("9.9.9.9", "9.9.9.9 (Quad9)")
	o:value("dns.adguard-dns.com,94.140.14.14", "dns.adguard-dns.com (AdGuard)")
	o:value("unfiltered.adguard-dns.com,94.140.14.140", "unfiltered.adguard-dns.com (AdGuard-Unfiltered)")
	o:value("dns.opendns.com,208.67.222.222", "dns.opendns.com (OpenDNS)")
	o.default = o.keylist[1]
	o.validate = dot_doq_validate
	if is_manual_l4_dns then
		o:depends({ network_mode = "outbound", _node_sel_shunt = "1", v2ray_dns_mode = "tls" })
	else
		o:depends({ network_mode = "outbound", v2ray_dns_mode = "tls" })
	end
	o.cfgvalue = function(self, section)
		local v = api.trim(m:get(section, "remote_dns_dot") or m:get(section, "remote_dns") or "")
		if is_dot_unsupported(v, false) then
			return self.default
		end
		return v
	end
	o.write = function(self, section, value)
		if get_active_form_scenario(section) ~= "outbound" or get_active_remote_proto_class(section) ~= "tls" then return end
		if m:get(section, "remote_dns_dot") ~= value then self.map.changed = true end
		m:set(section, "remote_dns_dot", value)
		m:set(section, "remote_dns", dot_to_plain_ip(value, false))
	end
	o.remove = function() end

	-- 2B. Return-to-China Remote DNS: TLS / DoT (TCP Port 853, Domestic DoT Resolvers Only)
	o = s:option(Value, "_remote_dns_rh_tls", translate("Remote DNS (DoT)"))
o.forcewrite = true
	o.description = translate("Format: Host[:Port][,IP] or IP[:Port] (optional IP avoids bootstrap DNS lookup)")
	o:value("dns.alidns.com,223.5.5.5", "dns.alidns.com (AliDNS · 223.5.5.5)")
	o:value("dns.alidns.com,223.6.6.6", "dns.alidns.com (AliDNS-Backup · 223.6.6.6)")
	o:value("dot.pub,1.12.12.12", "dot.pub (DNSPod · 1.12.12.12)")
	o:value("dot.pub,120.53.53.53", "dot.pub (DNSPod-Backup · 120.53.53.53)")
	o:value("dot.360.cn,101.226.4.6", "dot.360.cn (360DNS · 101.226.4.6)")
	o.default = o.keylist[1]
	o.validate = dot_doq_validate
	if is_manual_l4_dns then
		o:depends({ network_mode = "returnhome", _node_sel_shunt = "1", v2ray_dns_mode = "tls" })
	else
		o:depends({ network_mode = "returnhome", v2ray_dns_mode = "tls" })
	end
	o.cfgvalue = function(self, section)
		local v = api.trim(m:get(section, "remote_dns_dot") or m:get(section, "remote_dns") or "")
		if v == "223.5.5.5" then return "dns.alidns.com,223.5.5.5" end
		if v == "223.6.6.6" then return "dns.alidns.com,223.6.6.6" end
		if is_dot_unsupported(v, true) then
			return self.default
		end
		return v
	end
	o.write = function(self, section, value)
		if get_active_form_scenario(section) ~= "returnhome" or get_active_remote_proto_class(section) ~= "tls" then return end
		if m:get(section, "remote_dns_dot") ~= value then self.map.changed = true end
		m:set(section, "remote_dns_dot", value)
		m:set(section, "remote_dns", dot_to_plain_ip(value, true))
	end
	o.remove = function() end

	-- 3A. Outbound Remote DNS: QUIC / DoQ (RFC 9250 UDP Port 853 — Only Genuine DoQ Resolvers)
	o = s:option(Value, "_remote_dns_ob_quic", translate("Remote DNS (DoQ)"))
o.forcewrite = true
	o.description = translate("Format: Host[:Port][,IP] or IP[:Port] (optional IP avoids bootstrap DNS lookup)")
	o:value("dns.adguard-dns.com,94.140.14.14", "dns.adguard-dns.com (AdGuard)")
	o:value("unfiltered.adguard-dns.com,94.140.14.140", "unfiltered.adguard-dns.com (AdGuard-Unfiltered)")
	o:value("p0.freedns.controld.com,76.76.2.11", "p0.freedns.controld.com (Control D-Unfiltered)")
	o:value("p2.freedns.controld.com,76.76.2.11", "p2.freedns.controld.com (Control D-NoAds)")
	o.default = o.keylist[1]
	o.validate = dot_doq_validate
	if is_manual_l4_dns then
		o:depends({ network_mode = "outbound", _node_sel_shunt = "1", v2ray_dns_mode = "quic" })
	else
		o:depends({ network_mode = "outbound", v2ray_dns_mode = "quic" })
	end
	o.cfgvalue = function(self, section)
		local v = api.trim(m:get(section, "remote_dns_dot") or "")
		if is_doq_unsupported(v, false) then
			return self.default
		end
		return v
	end
	o.write = function(self, section, value)
		if get_active_form_scenario(section) ~= "outbound" or get_active_remote_proto_class(section) ~= "quic" then return end
		if m:get(section, "remote_dns_dot") ~= value then self.map.changed = true end
		m:set(section, "remote_dns_dot", value)
		m:set(section, "remote_dns", dot_to_plain_ip(value, false))
	end
	o.remove = function() end

	-- 3B. Return-to-China Remote DNS: QUIC / DoQ (RFC 9250 UDP Port 853 — AliDNS DoQ)
	o = s:option(Value, "_remote_dns_rh_quic", translate("Remote DNS (DoQ)"))
o.forcewrite = true
	o.description = translate("Format: Host[:Port][,IP] or IP[:Port] (optional IP avoids bootstrap DNS lookup)")
	o:value("dns.alidns.com,223.5.5.5", "dns.alidns.com (AliDNS · 223.5.5.5)")
	o:value("dns.alidns.com,223.6.6.6", "dns.alidns.com (AliDNS-Backup · 223.6.6.6)")
	o.default = o.keylist[1]
	o.validate = dot_doq_validate
	if is_manual_l4_dns then
		o:depends({ network_mode = "returnhome", _node_sel_shunt = "1", v2ray_dns_mode = "quic" })
	else
		o:depends({ network_mode = "returnhome", v2ray_dns_mode = "quic" })
	end
	o.cfgvalue = function(self, section)
		local v = api.trim(m:get(section, "remote_dns_dot") or "")
		if is_doq_unsupported(v, true) then
			return self.default
		end
		return v
	end
	o.write = function(self, section, value)
		if get_active_form_scenario(section) ~= "returnhome" or get_active_remote_proto_class(section) ~= "quic" then return end
		if m:get(section, "remote_dns_dot") ~= value then self.map.changed = true end
		m:set(section, "remote_dns_dot", value)
		m:set(section, "remote_dns", dot_to_plain_ip(value, true))
	end
	o.remove = function() end
end

if has_singbox then
	-- 4A. Outbound Remote DNS: DoH (HTTPS TCP Port 443 — Overseas Verified Endpoints Only)
	o = s:option(Value, "_remote_doh_ob", translate("Remote DNS DoH"))
o.forcewrite = true
	o.description = translate("Format: URL[,IP] (optional IP to map the domain in the URL)")
	o:value("https://cloudflare-dns.com/dns-query,1.1.1.1", "cloudflare-dns.com (Cloudflare · Domain SNI)")
	o:value("https://dns.google/dns-query,8.8.8.8", "dns.google (Google · Domain SNI)")
	o:value("https://dns.quad9.net/dns-query,9.9.9.9", "dns.quad9.net (Quad9 · Domain SNI)")
	o:value("https://1.1.1.1/dns-query", "1.1.1.1 (Cloudflare)")
	o:value("https://1.1.1.2/dns-query", "1.1.1.2 (Cloudflare-Security)")
	o:value("https://8.8.8.8/dns-query", "8.8.8.8 (Google)")
	o:value("https://8.8.4.4/dns-query", "8.8.4.4 (Google-Backup)")
	o:value("https://9.9.9.9/dns-query", "9.9.9.9 (Quad9)")
	o:value("https://dns.adguard-dns.com/dns-query,94.140.14.14", "dns.adguard-dns.com (AdGuard)")
	o:value("https://unfiltered.adguard-dns.com/dns-query,94.140.14.140", "unfiltered.adguard-dns.com (AdGuard-Unfiltered)")
	o:value("https://doh.opendns.com/dns-query,146.112.41.2", "doh.opendns.com (OpenDNS)")
	o.default = o.keylist[1]
	o.validate = doh_validate
	if is_manual_l4_dns then
		o:depends({ network_mode = "outbound", _node_sel_shunt = "1", v2ray_dns_mode = "doh" })
	else
		o:depends({ network_mode = "outbound", v2ray_dns_mode = "doh" })
	end
	o.cfgvalue = function(self, section)
		local v = trim_doh(m:get(section, "remote_dns_doh") or "")
		if v == "" or is_domestic_doh(v) then
			return self.default
		end
		return v
	end
	o.write = function(self, section, value)
		if get_active_form_scenario(section) ~= "outbound" or get_active_remote_proto_class(section) ~= "doh" then return end
		value = trim_doh(value)
		if m:get(section, "remote_dns_doh") ~= value then self.map.changed = true end
		m:set(section, "remote_dns_doh", value)
	end
	o.remove = function() end

	-- 4B. Return-to-China Remote DNS: DoH (HTTPS TCP Port 443 — Domestic Verified Endpoints Only)
	o = s:option(Value, "_remote_doh_rh", translate("Remote DNS DoH"))
o.forcewrite = true
	o.description = translate("Format: URL[,IP] (optional IP to map the domain in the URL)")
	o:value("https://223.5.5.5/dns-query", "223.5.5.5 (AliDNS)")
	o:value("https://223.6.6.6/dns-query", "223.6.6.6 (AliDNS-Backup)")
	o:value("https://1.12.12.12/dns-query", "1.12.12.12 (DNSPod)")
	o:value("https://120.53.53.53/dns-query", "120.53.53.53 (DNSPod-Backup)")
	o:value("https://doh.360.cn/dns-query,101.226.4.6", "doh.360.cn (360DNS)")
	o.default = o.keylist[1]
	o.validate = doh_validate
	if is_manual_l4_dns then
		o:depends({ network_mode = "returnhome", _node_sel_shunt = "1", v2ray_dns_mode = "doh" })
	else
		o:depends({ network_mode = "returnhome", v2ray_dns_mode = "doh" })
	end
	o.cfgvalue = function(self, section)
		local v = trim_doh(m:get(section, "remote_dns_doh") or "")
		if v == "" or is_overseas_doh(v) then
			return self.default
		end
		return v
	end
	o.write = function(self, section, value)
		if get_active_form_scenario(section) ~= "returnhome" or get_active_remote_proto_class(section) ~= "doh" then return end
		value = trim_doh(value)
		if m:get(section, "remote_dns_doh") ~= value then self.map.changed = true end
		m:set(section, "remote_dns_doh", value)
	end
	o.remove = function() end

	if allow_sb_ext_proto then
		-- 5A. Outbound Remote DNS: HTTP3 / DoH3 (QUIC UDP Port 443 — Native H3 Overseas Endpoints Only)
		o = s:option(Value, "_remote_doh3_ob", translate("Remote DNS DoH"))
o.forcewrite = true
		o.description = translate("Format: URL[,IP] (optional IP to map the domain in the URL)")
		o:value("https://cloudflare-dns.com/dns-query,1.1.1.1", "cloudflare-dns.com (Cloudflare · HTTP/3)")
		o:value("https://dns.google/dns-query,8.8.8.8", "dns.google (Google · HTTP/3)")
		o:value("https://1.1.1.1/dns-query", "1.1.1.1 (Cloudflare · HTTP/3)")
		o:value("https://1.1.1.2/dns-query", "1.1.1.2 (Cloudflare-Security · HTTP/3)")
		o:value("https://8.8.8.8/dns-query", "8.8.8.8 (Google · HTTP/3)")
		o:value("https://8.8.4.4/dns-query", "8.8.4.4 (Google-Backup · HTTP/3)")
		o:value("https://dns.adguard-dns.com/dns-query,94.140.14.14", "dns.adguard-dns.com (AdGuard · HTTP/3)")
		o:value("https://unfiltered.adguard-dns.com/dns-query,94.140.14.140", "unfiltered.adguard-dns.com (AdGuard-Unfiltered · HTTP/3)")
		o.default = o.keylist[1]
		o.validate = doh_validate
		if is_manual_l4_dns then
			o:depends({ network_mode = "outbound", _node_sel_shunt = "1", v2ray_dns_mode = "http3" })
		else
			o:depends({ network_mode = "outbound", v2ray_dns_mode = "http3" })
		end
		o.cfgvalue = function(self, section)
			local v = trim_doh(m:get(section, "remote_dns_doh") or "")
			if v == "" or is_domestic_doh(v) or is_doh3_unsupported(v) then
				return self.default
			end
			return v
		end
		o.write = function(self, section, value)
			if get_active_form_scenario(section) ~= "outbound" or get_active_remote_proto_class(section) ~= "http3" then return end
			value = trim_doh(value)
			if m:get(section, "remote_dns_doh") ~= value then self.map.changed = true end
			m:set(section, "remote_dns_doh", value)
		end
		o.remove = function() end

		-- 5B. Return-to-China Remote DNS: HTTP3 / DoH3 (QUIC UDP Port 443 — AliDNS Native H3 Only)
		o = s:option(Value, "_remote_doh3_rh", translate("Remote DNS DoH"))
o.forcewrite = true
		o.description = translate("Format: URL[,IP] (optional IP to map the domain in the URL)")
		o:value("https://223.5.5.5/dns-query", "223.5.5.5 (AliDNS · HTTP/3)")
		o:value("https://223.6.6.6/dns-query", "223.6.6.6 (AliDNS-Backup · HTTP/3)")
		o:value("https://dns.alidns.com/dns-query,223.5.5.5", "dns.alidns.com (AliDNS · HTTP/3)")
		o.default = o.keylist[1]
		o.validate = doh_validate
		if is_manual_l4_dns then
			o:depends({ network_mode = "returnhome", _node_sel_shunt = "1", v2ray_dns_mode = "http3" })
		else
			o:depends({ network_mode = "returnhome", v2ray_dns_mode = "http3" })
		end
		o.cfgvalue = function(self, section)
			local v = trim_doh(m:get(section, "remote_dns_doh") or "")
			if v == "" or is_overseas_doh(v) or is_doh3_unsupported(v) then
				return self.default
			end
			return v
		end
		o.write = function(self, section, value)
			if get_active_form_scenario(section) ~= "returnhome" or get_active_remote_proto_class(section) ~= "http3" then return end
			value = trim_doh(value)
			if m:get(section, "remote_dns_doh") ~= value then self.map.changed = true end
			m:set(section, "remote_dns_doh", value)
		end
		o.remove = function() end
	end

	if not is_manual_l4_dns then
		local fakedns_desc = translate("Use FakeDNS work in the domain that proxy.")
			.. "<br /><span style='opacity:0.76;'>"
			.. translate("Effective only under single-process native Sing-Box takeover; automatically falls back to real Remote DNS when Smart Optimal or cross-process proxy is active.")
			.. "</span>"
		o = s:option(Flag, "remote_fakedns", "FakeDNS", fakedns_desc)
		o.default = "0"
		o:depends({ _node_sel_shunt = "" })
	end
end

-- Direct DNS (Outbound -> Domestic China Direct DNS; Return-to-China -> Local Overseas Direct DNS)
o = s:option(ListValue, "direct_dns_mode", translate("Direct DNS") .. " " .. translate("Request protocol"))
o:value("", translate("Auto"))
o:value("udp", translatef("Requery DNS By %s", "UDP"))
o:value("tcp", translatef("Requery DNS By %s", "TCP"))
if has_singbox then
	o:value("doh", translatef("Requery DNS By %s", "DoH"))
end
if has_singbox then
	o:value("http3", translatef("Requery DNS By %s", "HTTP3(DoH3)"))
end

-- 6A. Outbound Direct DNS: Plain UDP / TCP (Domestic China)
o = s:option(Value, "_direct_dns_ob_l4", translate("Direct DNS"))
o.forcewrite = true
o.validate = l4_dns_validate
o.default = "223.5.5.5"
o:value("223.5.5.5", "223.5.5.5 (AliDNS)")
o:value("223.6.6.6", "223.6.6.6 (AliDNS-Backup)")
o:value("119.29.29.29", "119.29.29.29 (DNSPod)")
o:value("180.184.1.1", "180.184.1.1 (Volcengine)")
o:value("114.114.114.114", "114.114.114.114 (114DNS)")
o:depends({ network_mode = "outbound", direct_dns_mode = "udp" })
o:depends({ network_mode = "outbound", direct_dns_mode = "tcp" })
o.cfgvalue = function(self, section)
	local v = api.trim(m:get(section, "direct_dns") or "")
	local h = v:match("^([^,:#]+)") or ""
	if v == "" or OVERSEAS_REMOTE_DNS[h] or is_overseas_endpoint(v) then
		return self.default
	elseif PLAIN_53_INCOMPATIBLE_CN[h] then
		return PLAIN_53_INCOMPATIBLE_CN[h]
	end
	return v
end
o.write = function(self, section, value)
	if get_active_form_scenario(section) ~= "outbound" or get_active_direct_proto_class(section) ~= "l4" then return end
	if m:get(section, "direct_dns") ~= value then self.map.changed = true end
	m:set(section, "direct_dns", value)
end
o.remove = function() end

-- 6B. Return-to-China Direct DNS: Plain UDP / TCP (Local Overseas)
o = s:option(Value, "_direct_dns_rh_l4", translate("Direct DNS"))
o.forcewrite = true
o.validate = l4_dns_validate
o.default = "1.1.1.1"
o:value("1.1.1.1", "1.1.1.1 (Cloudflare)")
o:value("1.1.1.2", "1.1.1.2 (Cloudflare-Security)")
o:value("8.8.8.8", "8.8.8.8 (Google)")
o:value("8.8.4.4", "8.8.4.4 (Google-Backup)")
o:value("9.9.9.9", "9.9.9.9 (Quad9)")
o:value("208.67.222.222", "208.67.222.222 (OpenDNS)")
o:value("94.140.14.14", "94.140.14.14 (AdGuard)")
o:depends({ network_mode = "returnhome", direct_dns_mode = "udp" })
o:depends({ network_mode = "returnhome", direct_dns_mode = "tcp" })
o.cfgvalue = function(self, section)
	local v = api.trim(m:get(section, "direct_dns") or "")
	local h = v:match("^([^,:#]+)") or ""
	if v == "" or DOMESTIC_DNS_IPS[h] or is_domestic_endpoint(v) then
		return self.default
	end
	return v
end
o.write = function(self, section, value)
	if get_active_form_scenario(section) ~= "returnhome" or get_active_direct_proto_class(section) ~= "l4" then return end
	if m:get(section, "direct_dns") ~= value then self.map.changed = true end
	m:set(section, "direct_dns", value)
end
o.remove = function() end

if has_singbox then
	-- 7A. Outbound Direct DNS: DoH (Domestic China)
	o = s:option(Value, "_direct_doh_ob", translate("Direct DNS DoH"))
o.forcewrite = true
	o.description = translate("Format: URL[,IP] (optional IP to map the domain in the URL)")
	o:value("https://223.5.5.5/dns-query", "223.5.5.5 (AliDNS)")
	o:value("https://223.6.6.6/dns-query", "223.6.6.6 (AliDNS-Backup)")
	o:value("https://1.12.12.12/dns-query", "1.12.12.12 (DNSPod)")
	o:value("https://120.53.53.53/dns-query", "120.53.53.53 (DNSPod-Backup)")
	o:value("https://doh.360.cn/dns-query,101.226.4.6", "doh.360.cn (360DNS)")
	o.default = o.keylist[1]
	o.validate = doh_validate
	o:depends({ network_mode = "outbound", direct_dns_mode = "doh" })
	o.cfgvalue = function(self, section)
		local v = trim_doh(m:get(section, "direct_dns_doh") or "")
		if v == "" or is_overseas_doh(v) then
			return self.default
		end
		return v
	end
	o.write = function(self, section, value)
		if get_active_form_scenario(section) ~= "outbound" or get_active_direct_proto_class(section) ~= "doh" then return end
		value = trim_doh(value)
		if m:get(section, "direct_dns_doh") ~= value then self.map.changed = true end
		m:set(section, "direct_dns_doh", value)
	end
	o.remove = function() end

	-- 7B. Return-to-China Direct DNS: DoH (Local Overseas)
	o = s:option(Value, "_direct_doh_rh", translate("Direct DNS DoH"))
o.forcewrite = true
	o.description = translate("Format: URL[,IP] (optional IP to map the domain in the URL)")
	o:value("https://1.1.1.1/dns-query", "1.1.1.1 (Cloudflare)")
	o:value("https://1.1.1.2/dns-query", "1.1.1.2 (Cloudflare-Security)")
	o:value("https://8.8.8.8/dns-query", "8.8.8.8 (Google)")
	o:value("https://9.9.9.9/dns-query", "9.9.9.9 (Quad9)")
	o:value("https://dns.adguard-dns.com/dns-query,94.140.14.14", "dns.adguard-dns.com (AdGuard)")
	o:value("https://doh.opendns.com/dns-query,146.112.41.2", "doh.opendns.com (OpenDNS)")
	o.default = o.keylist[1]
	o.validate = doh_validate
	o:depends({ network_mode = "returnhome", direct_dns_mode = "doh" })
	o.cfgvalue = function(self, section)
		local v = trim_doh(m:get(section, "direct_dns_doh") or "")
		if v == "" or is_domestic_doh(v) then
			return self.default
		end
		return v
	end
	o.write = function(self, section, value)
		if get_active_form_scenario(section) ~= "returnhome" or get_active_direct_proto_class(section) ~= "doh" then return end
		value = trim_doh(value)
		if m:get(section, "direct_dns_doh") ~= value then self.map.changed = true end
		m:set(section, "direct_dns_doh", value)
	end
	o.remove = function() end
end

if has_singbox then
	-- 8A. Outbound Direct DNS: HTTP3 / DoH3 (AliDNS Native H3 Only)
	o = s:option(Value, "_direct_doh3_ob", translate("Direct DNS DoH"))
o.forcewrite = true
	o.description = translate("Format: URL[,IP] (optional IP to map the domain in the URL)")
	o:value("https://223.5.5.5/dns-query", "223.5.5.5 (AliDNS · HTTP/3)")
	o:value("https://223.6.6.6/dns-query", "223.6.6.6 (AliDNS-Backup · HTTP/3)")
	o:value("https://dns.alidns.com/dns-query,223.5.5.5", "dns.alidns.com (AliDNS · HTTP/3)")
	o.default = o.keylist[1]
	o.validate = doh_validate
	o:depends({ network_mode = "outbound", direct_dns_mode = "http3" })
	o.cfgvalue = function(self, section)
		local v = trim_doh(m:get(section, "direct_dns_doh") or "")
		if v == "" or is_overseas_doh(v) or is_doh3_unsupported(v) then
			return self.default
		end
		return v
	end
	o.write = function(self, section, value)
		if get_active_form_scenario(section) ~= "outbound" or get_active_direct_proto_class(section) ~= "http3" then return end
		value = trim_doh(value)
		if m:get(section, "direct_dns_doh") ~= value then self.map.changed = true end
		m:set(section, "direct_dns_doh", value)
	end
	o.remove = function() end

	-- 8B. Return-to-China Direct DNS: HTTP3 / DoH3 (Local Overseas Native H3 Only)
	o = s:option(Value, "_direct_doh3_rh", translate("Direct DNS DoH"))
o.forcewrite = true
	o.description = translate("Format: URL[,IP] (optional IP to map the domain in the URL)")
	o:value("https://1.1.1.1/dns-query", "1.1.1.1 (Cloudflare · HTTP/3)")
	o:value("https://1.1.1.2/dns-query", "1.1.1.2 (Cloudflare-Security · HTTP/3)")
	o:value("https://8.8.8.8/dns-query", "8.8.8.8 (Google · HTTP/3)")
	o:value("https://dns.adguard-dns.com/dns-query,94.140.14.14", "dns.adguard-dns.com (AdGuard · HTTP/3)")
	o.default = o.keylist[1]
	o.validate = doh_validate
	o:depends({ network_mode = "returnhome", direct_dns_mode = "http3" })
	o.cfgvalue = function(self, section)
		local v = trim_doh(m:get(section, "direct_dns_doh") or "")
		if v == "" or is_domestic_doh(v) or is_doh3_unsupported(v) then
			return self.default
		end
		return v
	end
	o.write = function(self, section, value)
		if get_active_form_scenario(section) ~= "returnhome" or get_active_direct_proto_class(section) ~= "http3" then return end
		value = trim_doh(value)
		if m:get(section, "direct_dns_doh") ~= value then self.map.changed = true end
		m:set(section, "direct_dns_doh", value)
	end
	o.remove = function() end
end

local o_node = s.fields["node"]
for _, v in pairs(socks_list) do
	o_node:value(v.id, v["remark"])
	o_node.group[#o_node.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
end
for _, v in pairs(nodes_table) do
	local allow_when_empty = (v.protocol == "_shunt")
	if #normal_list > 0 or #iface_list > 0 or allow_when_empty then
		if v.protocol and v.protocol == "_shunt" then
			if has_singbox then
				o_node:value(v.id, v["remark"])
				o_node.group[#o_node.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")

				if s.fields["_node_sel_shunt"] then
					s.fields["_node_sel_shunt"]:depends({ node = v.id })
				end
				if simple_takeover_map[v.id] then
					s.fields["_node_sel_simple_takeover"]:depends({ node = v.id })
				end
			end
		else
			o_node:value(v.id, v["remark"])
			o_node.group[#o_node.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
		end
	end
end

m:appendTemplate("/global/basic_footer", {
	simple_map_json = api.jsonc.stringify(simple_node_map) or "{}"
})

m:appendTemplate("/include/port_scene_chips")

return api.return_map(m)
