local api = require "luci.passwall.api"
api.set_default_cbi()

local fs = api.fs
local has_singbox = api.finded_com("sing-box")
local has_xray = api.finded_com("xray")

local port_validate = function(self, value, t)
	return value:gsub("-", ":")
end

m = Map()

local global_sec_id = "@global[0]"
m:foreach("global", function(gs)
	global_sec_id = gs[".name"]
	return false
end)

-- [[ 1. Startup & Daemon Settings (Streamlined from 11 fields to 3) ]] --
s = m:section(NamedSection, "@global_delay[0]", "global_delay", translate("Delay Settings"))

o = s:option(Flag, "start_daemon", translate("Open and close Daemon"))
o.default = 1
o.rmempty = false

o = s:option(Value, "start_delay", translate("Delay Start"), translate("Units:seconds"))
o.default = "1"
o.rmempty = true

o = s:option(ListValue, "restart_week_mode", translate("restart automatically mode"))
o:value("", translate("Disable"))
o:value(8, translate("Loop Mode"))
o:value(7, translate("Every day"))
o:value(1, translate("Every Monday"))
o:value(2, translate("Every Tuesday"))
o:value(3, translate("Every Wednesday"))
o:value(4, translate("Every Thursday"))
o:value(5, translate("Every Friday"))
o:value(6, translate("Every Saturday"))
o:value(0, translate("Every Sunday"))

o = s:option(Value, "restart_time_mode", translate("restart Time"))
for t = 0, 23 do o:value(t .. ":00") end
o.default = "4:00"
o.datatype = "timehhmm"
o:depends("restart_week_mode", "0")
o:depends("restart_week_mode", "1")
o:depends("restart_week_mode", "2")
o:depends("restart_week_mode", "3")
o:depends("restart_week_mode", "4")
o:depends("restart_week_mode", "5")
o:depends("restart_week_mode", "6")
o:depends("restart_week_mode", "7")

o = s:option(ListValue, "restart_interval_mode", translate("restart Interval(Hour)"))
for t = 1, 24 do o:value(t, t .. " " .. translate("Hour")) end
o.default = 6
o:depends("restart_week_mode", "8")

-- [[ 2. Forwarding Settings + Collapsible Main Node Local Socks ]] --
s = m:section(NamedSection, "@global_forwarding[0]", "global_forwarding", translate("Forwarding Settings"))

o = s:option(Value, "tcp_no_redir_ports", translate("TCP No Redir Ports"))
o.default = "disable"
o:value("disable", translate("No patterns are used"))
o:value("1:65535", translate("All"))
o.validate = port_validate

o = s:option(Value, "udp_no_redir_ports", translate("UDP No Redir Ports"),
	translate("Fill in the ports you don't want to be forwarded by the agent, with the highest priority."))
o.default = "disable"
o:value("disable", translate("No patterns are used"))
o:value("1:65535", translate("All"))
o.validate = port_validate

o = s:option(Value, "tcp_redir_ports", translate("TCP Redir Ports"))
o:value("1:65535", translate("All"))
o:value("22,25,53,80,143,443,465,587,853,873,993,995,5222,8080,8443,9418", translate("Common Use"))
o:value("80,443", translate("Only Web"))
o.default = o.keylist[2]
o.validate = port_validate

o = s:option(Value, "udp_redir_ports", translate("UDP Redir Ports"),
	(translate("The port settings support single ports and ranges.<br>Separate multiple ports with commas (,).<br>Example: 21,80,443,1000:2000."):gsub("<br>", " ")))
o.default = "1:65535"
o:value("1:65535", translate("All"))
o:value("53", "DNS")
o.validate = port_validate

o = s:option(Flag, "udp_proxy_drop_ports", translate("Disable Proxy QUIC (UDP 443)"),
	translate("Block UDP 443 on proxied destinations so browsers fall back to TCP/TLS, avoiding ISP UDP QoS throttling and improving domain shunt accuracy."))
o.enabled = "443"
o.disabled = "disable"
o.default = "443"
o.rmempty = false
o.cfgvalue = function(self, section)
	local val = self.map:get(section, self.option)
	if val == nil then return self.default end
	return (val ~= "disable" and val ~= "" and val ~= "0") and "443" or "disable"
end

local has_tproxy, has_ipv6_tproxy = api.get_transparent_proxy_support()
if has_tproxy and has_ipv6_tproxy then
	o = s:option(Flag, "ipv6_tproxy", translate("IPv6 TProxy"),
		translate("Experimental feature. Make sure that your node supports IPv6."))
	o.default = 0
	o.rmempty = false
end

o = s:option(DummyValue, "_node_socks_collapse", translate("Internal Node Socks"))
o.rawhtml = true
o.cfgvalue = function()
	local cur_p = m:get(global_sec_id, "node_socks_port") or "1070"
	local cur_b = (m:get(global_sec_id, "node_socks_bind_local") ~= "0") and "127.0.0.1" or "0.0.0.0"
	return string.format([[
		<button type="button" class="pw-collapse-btn" id="pw_btn_node_socks"
			onclick="window.pwToggleCollapsible('pw_btn_node_socks', ['node_socks_port','node_socks_bind_local'])"
			data-show-text="%s" data-hide-text="%s">%s ▾</button>
		<span style="margin-left:8px;font-size:12px;opacity:0.78;">%s:%s</span>
		<script type="text/javascript">
			document.addEventListener("DOMContentLoaded", function() {
				if (window.pwInitCollapsibleGroup) {
					window.pwInitCollapsibleGroup("pw_btn_node_socks", ["node_socks_port", "node_socks_bind_local"], true);
				}
			});
		</script>
	]],
	translate("Customize Main Node Local Socks Port"),
	translate("Hide Main Node Local Socks Port"),
	translate("Customize Main Node Local Socks Port"),
	cur_b, cur_p)
end

o = s:option(Value, "node_socks_port", translate("Node") .. " Socks " .. translate("Listen Port"))
o.default = "1070"
o.placeholder = "1070"
o.datatype = "range(1,65535)"
o.cfgvalue = function()
	return m:get(global_sec_id, "node_socks_port") or "1070"
end
o.write = function(self, section, value)
	m:set(global_sec_id, "node_socks_port", value)
end
o.remove = function() end

o = s:option(Flag, "node_socks_bind_local", translate("Node") .. " Socks " .. translate("Bind Local"),
	translate("When selected, it can only be accessed localhost."))
o.default = "1"
o.rmempty = false
o.cfgvalue = function()
	return m:get(global_sec_id, "node_socks_bind_local") or "1"
end
o.write = function(self, section, value)
	m:set(global_sec_id, "node_socks_bind_local", value)
end

-- [[ 3. Sing-Box Settings ]] --
if has_singbox then
	local singbox_version = (api.get_app_version("sing-box") or ""):match("[^v]+") or ""
	local sb_ge_1_14 = api.compare_versions(singbox_version, ">=", "1.14.0")

	s = m:section(NamedSection, "@global_singbox[0]", "global_singbox", "Sing-Box " .. translate("Settings"))

	o = s:option(Flag, "record_fragment", "TLS Record " .. translate("Fragment"),
		translate("Split handshake data into multiple TLS records for better censorship evasion. Low overhead. Recommended to enable first."))
	o.default = 0

	o = s:option(Flag, "fragment", "TLS TCP " .. translate("Fragment"),
		translate("Split handshake into multiple TCP segments. Enhances obfuscation. May increase delay. Use only if needed."))
	o.default = 0

	if sb_ge_1_14 then
		o = s:option(Value, "tls_spoof", translate("TLS SNI Spoof"),
			translate("Inject a forged ClientHello carrying a whitelisted SNI domain before the real TLS handshake (e.g. www.bing.com). Automatically uses the optimal wrong-sequence method and skips REALITY, QUIC, IP-only, or chained proxy nodes. Leave empty to disable."))
		o.datatype = "hostname"
		o.placeholder = "www.bing.com"
	end
end

-- [[ 4. Xray Settings ]] --
if has_xray then
	s_xray = m:section(NamedSection, "@global_xray[0]", "global_xray", "Xray " .. translate("Settings"))

	o = s_xray:option(Flag, "fragment", translate("Fragment"), translate("TCP fragments, which can deceive the censorship system in some cases, such as bypassing SNI blacklists."))
	o.default = 0

	o = s_xray:option(ListValue, "fragment_packets", translate("Fragment Packets"), translate("\"1-3\" is for segmentation at TCP layer, applying to the beginning 1 to 3 data writes by the client. \"tlshello\" is for TLS client hello packet fragmentation."))
	o.default = "tlshello"
	o:value("tlshello", "tlshello")
	o:value("1-1", "1-1")
	o:value("1-2", "1-2")
	o:value("1-3", "1-3")
	o:value("1-5", "1-5")
	o:depends("fragment", true)

	o = s_xray:option(Value, "fragment_lengths", translate("Fragment Length"), translate("Fragmented packet length (byte)"))
	o.default = "3-5,6-8,10-20"
	o:depends("fragment", true)

	o = s_xray:option(Value, "fragment_delays", translate("Fragment Delay"), translate("Fragmentation interval (ms)"))
	o.default = "10-20"
	o:depends("fragment", true)

	o = s_xray:option(Value, "fragment_maxSplit", translate("Max Split"), translate("Limit the maximum number of splits."))
	o.datatype = "or(uinteger,portrange)"
	o.default = "3-6"
	o:depends("fragment", true)

	o = s_xray:option(Flag, "noise", translate("Noise"), translate("UDP noise, Under some circumstances it can bypass some UDP based protocol restrictions."))
	o.default = 0

	o = s_xray:option(Value, "noise_packet", translate("Random Noise Length"),
		translate("Random padding byte length or range (e.g. 10-30). Applies to mKCP and XHTTP (HTTP/3) UDP connections."))
	o.datatype = "or(uinteger,portrange)"
	o.default = "10-30"
	o:depends("noise", true)

	o = s_xray:option(Value, "noise_delay", translate("Delay (ms)"))
	o.datatype = "or(uinteger,portrange)"
	o.default = "10-20"
	o:depends("noise", true)

	o = s_xray:option(Flag, "sniffing_override_dest", translate("Override the connection destination address"))
	o.default = 0
	o.description = translate("Override the connection destination address with the sniffed domain.<br />Otherwise use sniffed domain for routing only.<br />If using shunt nodes, configure the domain shunt rules correctly.")

	local domains_excluded = string.format("/etc/%s/rules/domains_excluded", m.config)
	o = s_xray:option(TextValue, "excluded_domains", translate("Excluded Domains"), translate("If the traffic sniffing result is in this list, the destination address will not be overridden."))
	o.rows = 15
	o.wrap = "off"
	o.cfgvalue = function(self, section) return fs.readfile(domains_excluded) or "" end
	o.write = function(self, section, value)
		local normalized = (value or ""):gsub("\r\n", "\n")
		if normalized ~= (fs.readfile(domains_excluded) or "") then
			fs.writefile(domains_excluded, normalized)
			self.map.changed = true
			self.map:set(section, "excluded_mod", tostring(os.time()))
		end
	end
	o:depends({sniffing_override_dest = true})

	o = s_xray:option(Value, "buffer_size", translate("Buffer Size"), translate("Buffer size for every connection (kB)"))
	o.datatype = "uinteger"
end

-- [[ 5. Consolidated Server-Side Entry ]] --
s_srv = m:section(NamedSection, "@global_other[0]", "global_other", translate("Server-Side"))

o = s_srv:option(DummyValue, "_server_panel_entry", translate("Servers Manager"))
o.rawhtml = true
o.cfgvalue = function()
	local srv_on = (api.uci_get_s("global", "enable") == "1")
	local srv_cnt = 0
	api.uci_foreach_s("server", function(sv)
		if sv.enable == "1" then srv_cnt = srv_cnt + 1 end
	end)
	local badge_bg = srv_on and "rgba(45,206,137,0.16)" or "rgba(148,163,184,0.18)"
	local badge_fg = srv_on and "#16a34a" or "#64748b"
	local badge_txt = srv_on and (translate("Enabled") .. string.format(" (%d)", srv_cnt)) or translate("Disabled")
	return string.format([[
		<div style="display:flex;flex-wrap:wrap;align-items:center;gap:10px;">
			<span style="display:inline-flex;align-items:center;gap:5px;padding:2px 10px;border-radius:999px;font-size:12px;font-weight:600;background:%s;color:%s;">
				<span style="width:6px;height:6px;border-radius:50%%;background:currentColor;"></span>%s
			</span>
			<input type="button" class="btn cbi-button cbi-button-apply" onclick="location.href='%s'" value="%s →" />
		</div>
	]], badge_bg, badge_fg, badge_txt, api.url("server"), translate("Open Server-Side Panel"))
end

o = s_srv:option(Flag, "show_server_menu", translate("Pin Server-Side to Top Menu"),
	translate("Server-Side appears in the top bar automatically while enabled; check this to keep it pinned even when disabled."))
o.default = "0"
o.rmempty = false

return api.return_map(m)
