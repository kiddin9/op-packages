api = require "luci.passwall.api"
datatypes = api.datatypes
local fs = api.fs
has_singbox = api.finded_com("sing-box")
has_xray = api.finded_com("xray")
local has_gfwlist = fs.access("/usr/share/passwall/rules/gfwlist")
local has_chnlist = fs.access("/usr/share/passwall/rules/chnlist")
local has_chnroute = fs.access("/usr/share/passwall/rules/chnroute")

api.set_default_cbi()

m = Map()

m:appendTemplate("/cbi/nodes_listvalue_com")

local nodes_table = {}
for _, e in ipairs(api.get_valid_nodes()) do
	nodes_table[#nodes_table + 1] = e
end

local normal_list = {}
local balancing_list = {}
local urltest_list = {}
local shunt_list = {}
local iface_list = {}
for _, v in pairs(nodes_table) do
	if v.node_type == "normal" then
		normal_list[#normal_list + 1] = v
	end
	if v.protocol and v.protocol == "_balancing" then
		balancing_list[#balancing_list + 1] = v
	end
	if v.protocol and v.protocol == "_urltest" then
		urltest_list[#urltest_list + 1] = v
	end
	if v.protocol and v.protocol == "_shunt" then
		shunt_list[#shunt_list + 1] = v
	end
	if v.protocol and v.protocol == "_iface" then
		iface_list[#iface_list + 1] = v
	end
end

local socks_list = {}
if has_singbox or has_xray then
	m:foreach("socks", function(s)
		if s.enabled == "1" and s.node then
			socks_list[#socks_list + 1] = {
				id = s[".name"],
				remark = translate("Socks Config") .. " " .. string.format("[%s %s]", s.port, translate("Port")),
				group = "Socks"
			}
		end
	end)
end

local doh_validate = function(self, value, t)
	if value ~= "" then
		value = api.trim(value):gsub("%s+", "")
		local flag = 0
		if value:find("[;'\"`$\\&|<>()]") then
			flag = 1
		end
		local util = require "luci.util"
		local val = util.split(value, ",")
		local url = val[1]
		if not url or not url:match("^https://[^/]+") then
			flag = 1
		end
		val[1] = nil
		for i = 1, #val do
			local v = val[i]
			if v then
				if not datatypes.ipmask4(v) and not datatypes.ipmask6(v) then
					flag = 1
				end
			end
		end
		if flag == 0 then
			return value
		end
	end
	return nil, translatef("%s request address","DoH") .. " " .. translate("Format must be:") .. " URL,IP"
end

m:appendTemplate("/global/status")

s = m:section(NamedSection, "@global[0]", "global")

s:tab("Main", translate("Main"))

-- [[ Global Settings ]]--
o = s:taboption("Main", Flag, "enabled", translate("Main switch"))
o.rmempty = false

---- Node
o = s:taboption("Main", ListValue, "node", "<a style='color: red'>" .. translate("Proxy Node") .. "</a>")
o.template = m:template_path("/cbi/nodes_listvalue")
o:value("", translate("Close"))
o.group = {""}
o.write = function(self, section, value)
	if value and value ~= "" and m:get(value, "protocol") == "_shunt" and m:get(value, "shunt_mode") == "simple" then
		local cur_gnode = m:get(section, self.option) or ""
		local cur_def = m:get(value, "default_node")
		local need_auto_def = (not cur_def or cur_def == "")
			or (cur_def ~= "_direct" and cur_def ~= "_blackhole" and not m:get(cur_def))
			or (cur_gnode ~= value and m:get(value, "default_node_auto") == "1")
		if need_auto_def then
			local simple_util = require "luci.passwall.util_simple_shunt"
			local pref_def = simple_util.get_first_proxy_node_id(luci.http.formvalue("node_save_before"))
			if pref_def then
				m:set(value, "default_node", pref_def)
				m:set(value, "default_node_auto", "1")
			end
		end
	end
	return ListValue.write(self, section, value)
end

current_node_id = m:get(s.section, "node")
local node_value = s.fields["node"]:formvalue(s.section)
if node_value then
	current_node_id = node_value
end
current_node = current_node_id and m:get(current_node_id) or {}
if has_singbox or has_xray then
	if current_node.protocol == "_shunt" and current_node.shunt_mode == "simple" then
		s.fields["node"].description = string.format(
			'%s <a href="%s" style="font-weight:600;text-decoration:underline;">%s →</a>',
			translate("Simple Shunt mode selected."),
			api.url("simple_shunt") .. (current_node_id ~= "simpleshunt" and ("?node=" .. api.UrlEncode(current_node_id)) or ""),
			translate("Open Simple Shunt"))
	end
end

-- Shunt Start
if (has_singbox or has_xray) and #nodes_table > 0 then
	if current_node.protocol == "_shunt" and (current_node.shunt_mode == "simple" or #normal_list > 0 or #iface_list > 0) then
		local shunt_lua = loadfile("/usr/lib/lua/luci/model/cbi/passwall/client/include/shunt_options.lua")
		setfenv(shunt_lua, getfenv(1))(m, s, {
			node = current_node,
			verify_option = s.fields["node"],
			tab = "Shunt",
			tab_desc = (current_node.shunt_mode == "simple") and translate("Simple Shunt") or translate("Shunt Rule"),
		})
	end
	if #normal_list == 0 and #iface_list == 0 then
		local tips = s:taboption("Main", DummyValue, "tips", "　")
		tips.rawhtml = true
		tips.cfgvalue = function(t, n)
			return string.format('<a style="color: #d97706; font-weight: 600;" href="#_pw_quickstart_box" onclick="window.pwOpenQuickSetup &amp;&amp; window.pwOpenQuickSetup(); return false;">%s</a>', translate("No proxy nodes yet - click Quick Import above to paste a subscription URL or node link."))
		end
		tips:depends({ node = "", ['!reverse'] = true })
	end
end

local is_simple_takeover = (current_node and current_node.protocol == "_shunt" and current_node.shunt_mode == "simple" and current_node.simple_takeover ~= "0")
local function render_simple_takeover_notice()
	local spl_href = api.url("simple_shunt") .. ((current_node_id and current_node_id ~= "simpleshunt") and ("?node=" .. api.UrlEncode(current_node_id)) or "")
	return string.format([[
		<div style="padding:10px 14px;border-radius:8px;border:1px solid rgba(59,130,246,0.35);background:rgba(59,130,246,0.08);font-size:13px;line-height:1.6;">
			<b>%s</b>：%s
			<a href="%s" style="margin-left:8px;font-weight:600;text-decoration:underline;">%s →</a>
		</div>
	]],
	translate("Simple Shunt Takeover Active"),
	translate("Current node uses Simple Shunt to manage domestic/overseas traffic and China Direct DNS centrally. External GFW/China list switches are automatically bypassed."),
	spl_href,
	translate("Open Simple Shunt"))
end




o = s:taboption("Main", HideValue, "node_save_before", "")
o.value = current_node[".name"]
o.cbid = function(self, section) return "node_save_before" end

-- Node → DNS Depends Settings
o = s:taboption("Main", HideValue, "_node_sel_shunt", "")
o:depends({ node = "__always__" })

-- [[ DNS Settings ]]--
s:tab("DNS", translate("DNS"))
if is_simple_takeover then
	o = s:taboption("DNS", DummyValue, "_simple_dns_tip", "　")
	o.rawhtml = true
	o.cfgvalue = function() return render_simple_takeover_notice() end
end

o = s:taboption("DNS", ListValue, "direct_dns_mode", translate("Direct DNS") .. " " .. translate("Request protocol"))
o:value("", translate("Auto"))
o:value("udp", translatef("Requery DNS By %s", "UDP"))
o:value("tcp", translatef("Requery DNS By %s", "TCP"))
if has_singbox or has_xray then
	o:value("doh", translatef("Requery DNS By %s", "DoH"))
end
if has_singbox then
	o:value("http3", translatef("Requery DNS By %s", "HTTP3(DoH3)"))
end

o = s:taboption("DNS", Value, "direct_dns", translate("Direct DNS"))
o.datatype = "or(ipaddr,ipaddrport(1))"
o.default = "223.5.5.5"
o:value("223.5.5.5")
o:value("223.6.6.6")
o:value("180.184.1.1")
o:value("180.184.2.2")
o:value("114.114.114.114")
o:value("114.114.115.115")
o:value("119.28.28.28")
o:depends({direct_dns_mode = "udp"})
o:depends({direct_dns_mode = "tcp"})

if has_singbox or has_xray then
	o = s:taboption("DNS", Value, "direct_dns_doh", translate("Direct DNS DoH"))
	o.description = translate("Format: URL[,IP] (optional IP to map the domain in the URL)")
	o:value("https://223.5.5.5/dns-query", "223.5.5.5 (AliDNS)")
	o:value("https://223.6.6.6/dns-query", "223.6.6.6 (AliDNS)")
	o:value("https://dns.alidns.com/dns-query,223.5.5.5", "dns.alidns.com (AliDNS)")
	o:value("https://1.12.12.12/dns-query", "1.12.12.12 (DNSPod)")
	o:value("https://120.53.53.53/dns-query", "120.53.53.53 (DNSPod)")
	o:value("https://doh.pub/dns-query,1.12.12.12", "doh.pub (DNSPod)")
	o.default = o.keylist[1]
	o.validate = doh_validate
	o:depends({direct_dns_mode = "doh"})
	o:depends({direct_dns_mode = "http3"})
end

o = s:taboption("DNS", Flag, "filter_proxy_ipv6", translate("Filter Proxy Host IPv6"))
o.default = "1"

-- 分流时dns过滤模式保存逻辑
function dns_mode_save(section)
	local f = s.fields["node"]
	local id_val = f and f:formvalue(section) or ""
	if id_val == "" then
		return
	end
	for _, v in pairs(shunt_list) do
		if v.id == id_val then
			local type_val = v.type
			if type_val and (type_val == "Xray" or type_val == "sing-box") then
				local current_val = m:get(section, "dns_mode") or ""
				local new_val = (type_val == "Xray") and "xray" or "sing-box"

				if current_val ~= new_val then
					m:set(section, "dns_mode", new_val)
				end

				local dns_field = s.fields[type_val == "Xray" and "xray_dns_mode" or "singbox_dns_mode"]
				local v2ray_dns_mode = dns_field and dns_field:formvalue(section)
				if v2ray_dns_mode and m:get(section, "v2ray_dns_mode") ~= v2ray_dns_mode then
					m:set(section, "v2ray_dns_mode", v2ray_dns_mode)
				end

				break
			end
		end
	end
end

---- DNS Forward Mode
o = s:taboption("DNS", ListValue, "dns_mode", translate("Filter Mode"))
o.default = has_singbox and "sing-box" or (has_xray and "xray" or "tcp")
o:value("udp", translatef("Requery DNS By %s", "UDP"))
o:value("tcp", translatef("Requery DNS By %s", "TCP"))
if has_singbox then
	o:value("sing-box", "Sing-Box")
end
if has_xray then
	o:value("xray", "Xray")
end
o:depends({ _node_sel_shunt = "" })
o.write = function(self, section, value)
	if value ~= "sing-box" and value ~= "xray" then
		m:del(section, "v2ray_dns_mode")
	end
	return ListValue.write(self, section, value)
end
o.remove = function(self, section)
	dns_mode_save(section)
end

o = s:taboption("DNS", ListValue, "xray_dns_mode", translate("Remote DNS") .. " " .. translate("Request protocol"))
o.default = "doh"
o:value("tcp", "TCP")
o:value("udp", "UDP")
o:value("doh", "DoH")
o:depends("dns_mode", "xray")
o.cfgvalue = function(self, section)
	return m:get(section, "v2ray_dns_mode")
end
o.write = function(self, section, value)
	if s.fields["dns_mode"]:formvalue(section) == "xray" then
		return m:set(section, "v2ray_dns_mode", value)
	end
end

o = s:taboption("DNS", ListValue, "singbox_dns_mode", translate("Remote DNS") .. " " .. translate("Request protocol"))
o.default = "doh"
o:value("tcp", "TCP")
o:value("udp", "UDP")
o:value("doh", "DoH")
o:value("http3", "HTTP3(DoH3)")
o:value("tls", "TLS(DoT)")
o:value("quic", "QUIC(DoQ)")
o:depends("dns_mode", "sing-box")
o.cfgvalue = function(self, section)
	return m:get(section, "v2ray_dns_mode")
end
o.write = function(self, section, value)
	if s.fields["dns_mode"]:formvalue(section) == "sing-box" then
		return m:set(section, "v2ray_dns_mode", value)
	end
end

---- DNS Forward
o = s:taboption("DNS", Value, "remote_dns", translate("Remote DNS"))
o.datatype = "or(ipaddr,ipaddrport(1))"
o.default = "1.1.1.1"
o:value("1.1.1.1", "1.1.1.1 (CloudFlare)")
o:value("1.1.1.2", "1.1.1.2 (CloudFlare-Security)")
o:value("8.8.4.4", "8.8.4.4 (Google)")
o:value("8.8.8.8", "8.8.8.8 (Google)")
o:value("9.9.9.9", "9.9.9.9 (Quad9)")
o:value("149.112.112.112", "149.112.112.112 (Quad9)")
o:value("208.67.220.220", "208.67.220.220 (OpenDNS)")
o:value("208.67.222.222", "208.67.222.222 (OpenDNS)")
o:depends({dns_mode = "tcp"})
o:depends({dns_mode = "udp"})
o:depends({xray_dns_mode = "udp"})
o:depends({xray_dns_mode = "tcp"})
o:depends({singbox_dns_mode = "udp"})
o:depends({singbox_dns_mode = "tcp"})
o:depends({singbox_dns_mode = "tls"})
o:depends({singbox_dns_mode = "quic"})

---- DoH
o = s:taboption("DNS", Value, "remote_dns_doh", translate("Remote DNS DoH"))
o.description = translate("Format: URL[,IP] (optional IP to map the domain in the URL)")
o:value("https://1.1.1.1/dns-query", "1.1.1.1 (CloudFlare)")
o:value("https://cloudflare-dns.com/dns-query,1.1.1.1", "cloudflare-dns.com (CloudFlare)")
o:value("https://dns.google/dns-query,8.8.8.8", "dns.google (Google)")
o:value("https://1.1.1.2/dns-query", "1.1.1.2 (CloudFlare-Security)")
o:value("https://8.8.4.4/dns-query", "8.8.4.4 (Google)")
o:value("https://8.8.8.8/dns-query", "8.8.8.8 (Google)")
o:value("https://9.9.9.9/dns-query", "9.9.9.9 (Quad9)")
o:value("https://149.112.112.112/dns-query", "149.112.112.112 (Quad9)")
o:value("https://208.67.222.222/dns-query", "208.67.222.222 (OpenDNS)")
o:value("https://dns.adguard.com/dns-query,94.140.14.14", "94.140.14.14 (AdGuard)")
o:value("https://doh.libredns.gr/dns-query,116.202.176.26", "116.202.176.26 (LibreDNS)")
o:value("https://doh.libredns.gr/ads,116.202.176.26", "116.202.176.26 (LibreDNS-NoAds)")
o.default = o.keylist[1]
o.validate = doh_validate
o:depends({xray_dns_mode = "doh"})
o:depends({singbox_dns_mode = "doh"})
o:depends({singbox_dns_mode = "http3"})

local adv_dns_js = '["filter_proxy_ipv6","remote_dns_client_ip","remote_rewrite_ttl","chinadns_ng_default_tag","force_https_soa","dns_redirect","flush_set_on_reboot"]'
o = s:taboption("DNS", DummyValue, "_dns_adv_collapse", translate("Advanced Options"))
o.rawhtml = true
o.cfgvalue = function()
	return string.format([[
		<button type="button" class="pw-collapse-btn" id="pw_btn_dns_adv"
			onclick='window.pwToggleCollapsible("pw_btn_dns_adv", %s)'
			data-show-text="%s" data-hide-text="%s">%s ▾</button>
		<div class="cbi-value-description">%s</div>
		<script type="text/javascript">
			document.addEventListener("DOMContentLoaded", function() {
				if (window.pwInitCollapsibleGroup) {
					window.pwInitCollapsibleGroup("pw_btn_dns_adv", %s, true);
				}
			});
		</script>
	]],
	adv_dns_js,
	translate("Show Advanced DNS Tuning"),
	translate("Hide Advanced DNS Tuning"),
	translate("Show Advanced DNS Tuning"),
	translate("Configure IPv6 AAAA filtering, EDNS Client Subnet, DNS TTL, ChinaDNS-NG fallback policy, HTTPS SOA, and DNS redirect."),
	adv_dns_js)
end

o = s:taboption("DNS", Value, "remote_dns_client_ip", translate("EDNS Client Subnet"))
o.description = translate("Notify the DNS server when the DNS query is notified, the location of the client (cannot be a private IP address).") .. "<br />" ..
		translate("This feature requires the DNS server to support the Edns Client Subnet (RFC7871).")
o.datatype = "ipaddr"
o:depends({dns_mode = "sing-box"})
o:depends({dns_mode = "xray"})
o:depends("_node_sel_shunt", "1")

o = s:taboption("DNS", Flag, "remote_fakedns", "FakeDNS", translate("Use FakeDNS work in the domain that proxy."))
o.default = "0"
o:depends({dns_mode = "sing-box"})
o:depends({dns_mode = "xray"})
--o:depends("_node_sel_shunt", "1")
o.validate = function(self, value, t)
	if value and value == "1" then
		local _dns_mode = s.fields["dns_mode"]:formvalue(t)
		local _node = s.fields["node"]:formvalue(t)
		if _dns_mode and _node then
			if (m:get(_node, "type") or ""):lower() ~= _dns_mode and not _node:find("socks_") then
				return nil, translatef("Node must be '%s' type to use FakeDNS.", _dns_mode)
			end
		end
	end
	return value
end

o = s:taboption("DNS", Value, "remote_rewrite_ttl", translate("Remote DNS") .. " TTL")
o.datatype = "min(1)"
o.default = "30"
o:depends({dns_mode = "sing-box"})

o = s:taboption("DNS", ListValue, "chinadns_ng_default_tag", translate("Default DNS"))
o.default = "none"
o:value("gfw", translate("Remote DNS"))
o:value("chn", translate("Direct DNS"))
o:value("none", translate("Smart, Do not accept no-ip reply from Direct DNS"))
o:value("none_noip", translate("Smart, Accept no-ip reply from Direct DNS"))
local desc = "<ul>"
		.. "<li>" .. translate("When not matching any domain name list:") .. "</li>"
		.. "<li>" .. translate("Remote DNS: Can avoid more DNS leaks, but some domestic domain names maybe to proxy!") .. "</li>"
		.. "<li>" .. translate("Direct DNS: Internet experience may be better, but DNS will be leaked!") .. "</li>"
o.description = desc
		.. "<li>" .. translate("Smart: Forward to both direct and remote DNS, if the direct DNS resolution result is a mainland China IP, then use the direct result, otherwise use the remote result.") .. "</li>"
		.. "<li>" .. translate("In smart mode, no-ip reply from Direct DNS:") .. "</li>"
		.. "<li>" .. translate("Do not accept: Wait and use Remote DNS Reply.") .. "</li>"
		.. "<li>" .. translate("Accept: Trust the Reply, using this option can improve DNS resolution speeds for some mainland IPv4-only sites.") .. "</li>"
		.. "</ul>"
if is_simple_takeover then
	o:depends({ node = "__never__" })
else
	o:depends({ _proxy_preset = "chnroute" })
	o:depends({ _proxy_preset = "custom", tcp_proxy_mode = "proxy", chn_list = "direct" })
end

o = s:taboption("DNS", Flag, "force_https_soa", translate("Force HTTPS SOA"), translate("Force queries with qtype 65 to respond with an SOA record."))
o.default = "0"

o = s:taboption("DNS", Flag, "dns_redirect", translate("DNS Redirect"), translate("Force special DNS server to need proxy devices."))
o.default = "1"
o.rmempty = false

local has_nft_backend = api.is_finded("fw4") and api.is_finded("nft")
local set_title = api.i18n.translate(has_nft_backend and "Clear NFTSET on Reboot" or "Clear IPSET on Reboot")
o = s:taboption("DNS", Flag, "flush_set_on_reboot", set_title, translate("Clear IPSET/NFTSET on service reboot. This may increase reboot time."))
o.default = "0"

set_title = api.i18n.translate(has_nft_backend and "Clear NFTSET" or "Clear IPSET")
o = s:taboption("DNS", DummyValue, "clear_ipset", set_title, translate("Try this feature if the rule modification does not take effect."))
o.rawhtml = true
function o.cfgvalue(self, section)
	return string.format([[
		<button type="button" class="btn cbi-button cbi-button-remove" onclick="window.pwFlushRuleSet(this)">%s</button>
		<span id="pw_flush_set_msg" style="margin-left:8px;font-size:12.5px;color:#16a34a;display:none;">✓ %s</span>
		<script type="text/javascript">
			window.pwFlushRuleSet = function(btn) {
				btn.disabled = true;
				XHR.get('%s', { reload: '1', ajax: '1' }, function(x, data) {
					btn.disabled = false;
					var tip = document.getElementById('pw_flush_set_msg');
					if (tip && x && x.status === 200) {
						tip.style.display = 'inline';
						setTimeout(function() { tip.style.display = 'none'; }, 3500);
					}
				});
			};
		</script>
	]], set_title, translate("Rule cache cleared and service reloading in background."), api.url("flush_set"))
end

s:tab("Proxy", translate("Mode"))
if is_simple_takeover then
	o = s:taboption("Proxy", DummyValue, "_simple_mode_tip", "　")
	o.rawhtml = true
	o.cfgvalue = function() return render_simple_takeover_notice() end
else
	local function detect_proxy_preset(sec)
		local u_dir = m:get(sec, "use_direct_list") or "1"
		local u_prx = m:get(sec, "use_proxy_list") or "1"
		local u_blk = m:get(sec, "use_block_list") or "1"
		if u_dir ~= "1" or u_prx ~= "1" or u_blk ~= "1" then
			return "custom"
		end
		local gfw = has_gfwlist and (m:get(sec, "use_gfw_list") or "1") or "0"
		local chn = (has_chnlist or has_chnroute) and (m:get(sec, "chn_list") or "direct") or "0"
		local tcp_m = m:get(sec, "tcp_proxy_mode") or "proxy"
		local udp_m = m:get(sec, "udp_proxy_mode") or "proxy"
		if chn == "direct" and tcp_m == "proxy" and udp_m == "proxy" then
			return "chnroute"
		elseif gfw == "1" and chn == "0" and tcp_m == "disable" and udp_m == "disable" then
			return "gfwlist"
		elseif gfw ~= "1" and chn == "0" and tcp_m == "proxy" and udp_m == "proxy" then
			return "global"
		elseif gfw ~= "1" and chn == "proxy" and tcp_m == "disable" and udp_m == "disable" then
			return "returnhome"
		end
		return "custom"
	end

	o = s:taboption("Proxy", ListValue, "_proxy_preset", translate("Proxy Routing Preset"),
		translate("Custom Direct / Proxy / Block lists in Rule Manage remain active automatically in all standard presets."))
	o.default = "chnroute"
	if has_chnlist or has_chnroute then
		o:value("chnroute", translate("Bypass Mainland China (Recommended)"))
	end
	if has_gfwlist then
		o:value("gfwlist", translate("GFW List Only"))
	end
	o:value("global", translate("Global Proxy"))
	if has_chnlist or has_chnroute then
		o:value("returnhome", translate("Return-to-China Mode"))
	end
	o:value("custom", translate("Custom Combination (Advanced)"))
	o.cfgvalue = function(self, section)
		return detect_proxy_preset(section)
	end
	o.write = function(self, section, value)
		if value ~= self:cfgvalue(section) then
			self.map.changed = true
		end
		if value == "chnroute" then
			m:set(section, "use_direct_list", "1")
			m:set(section, "use_proxy_list", "1")
			m:set(section, "use_block_list", "1")
			if has_gfwlist then m:set(section, "use_gfw_list", "1") end
			if has_chnlist or has_chnroute then m:set(section, "chn_list", "direct") end
			m:set(section, "tcp_proxy_mode", "proxy")
			m:set(section, "udp_proxy_mode", "proxy")
		elseif value == "gfwlist" then
			m:set(section, "use_direct_list", "1")
			m:set(section, "use_proxy_list", "1")
			m:set(section, "use_block_list", "1")
			if has_gfwlist then m:set(section, "use_gfw_list", "1") end
			if has_chnlist or has_chnroute then m:set(section, "chn_list", "0") end
			m:set(section, "tcp_proxy_mode", "disable")
			m:set(section, "udp_proxy_mode", "disable")
		elseif value == "global" then
			m:set(section, "use_direct_list", "1")
			m:set(section, "use_proxy_list", "1")
			m:set(section, "use_block_list", "1")
			if has_gfwlist then m:set(section, "use_gfw_list", "0") end
			if has_chnlist or has_chnroute then m:set(section, "chn_list", "0") end
			m:set(section, "tcp_proxy_mode", "proxy")
			m:set(section, "udp_proxy_mode", "proxy")
		elseif value == "returnhome" then
			m:set(section, "use_direct_list", "1")
			m:set(section, "use_proxy_list", "1")
			m:set(section, "use_block_list", "1")
			if has_gfwlist then m:set(section, "use_gfw_list", "0") end
			if has_chnlist or has_chnroute then m:set(section, "chn_list", "proxy") end
			m:set(section, "tcp_proxy_mode", "disable")
			m:set(section, "udp_proxy_mode", "disable")
		end
	end
	o.remove = function() end

	local function preserve_unless_custom(opt_obj)
		local orig_write = opt_obj.write
		local orig_remove = opt_obj.remove
		opt_obj.write = function(self, section, value)
			local pf = s.fields["_proxy_preset"]
			if pf and pf:formvalue(section) ~= "custom" then return end
			return orig_write(self, section, value)
		end
		opt_obj.remove = function(self, section)
			local pf = s.fields["_proxy_preset"]
			if pf and pf:formvalue(section) ~= "custom" then return end
			return orig_remove(self, section)
		end
	end

	o = s:taboption("Proxy", Flag, "use_direct_list", translatef("Use %s", translate("Direct List")))
	o.default = "1"
	o.rmempty = false
	o:depends("_proxy_preset", "custom")
	preserve_unless_custom(o)

	o = s:taboption("Proxy", Flag, "use_proxy_list", translatef("Use %s", translate("Proxy List")))
	o.default = "1"
	o.rmempty = false
	o:depends("_proxy_preset", "custom")
	preserve_unless_custom(o)

	o = s:taboption("Proxy", Flag, "use_block_list", translatef("Use %s", translate("Block List")))
	o.default = "1"
	o.rmempty = false
	o:depends("_proxy_preset", "custom")
	preserve_unless_custom(o)

	if has_gfwlist then
		o = s:taboption("Proxy", Flag, "use_gfw_list", translatef("Use %s", translate("GFW List")))
		o.default = "1"
		o.rmempty = false
		o:depends("_proxy_preset", "custom")
		preserve_unless_custom(o)
	end

	if has_chnlist or has_chnroute then
		o = s:taboption("Proxy", ListValue, "chn_list", translate("China List"))
		o:value("0", translate("Close(Not use)"))
		o:value("direct", translate("Direct Connection"))
		o:value("proxy", translate("Proxy"))
		o.default = "direct"
		o:depends("_proxy_preset", "custom")
		preserve_unless_custom(o)
	end

	o = s:taboption("Proxy", ListValue, "tcp_proxy_mode", "TCP " .. translate("Default Proxy Mode"))
	o:value("disable", translate("No Proxy"))
	o:value("proxy", translate("Proxy"))
	o.default = "proxy"
	o:depends("_proxy_preset", "custom")
	preserve_unless_custom(o)

	o = s:taboption("Proxy", ListValue, "udp_proxy_mode", "UDP " .. translate("Default Proxy Mode"))
	o:value("disable", translate("No Proxy"))
	o:value("proxy", translate("Proxy"))
	o.default = "proxy"
	o:depends("_proxy_preset", "custom")
	preserve_unless_custom(o)
end

if api.get_transparent_proxy_support() then
	o = s:taboption("Proxy", Flag, "localhost_proxy", translate("Localhost Proxy"), translate("When selected, localhost can transparent proxy."))
	o.default = "1"
	o.rmempty = false

	o = s:taboption("Proxy", Flag, "client_proxy", translate("Client Proxy"), translate("When selected, devices in LAN can transparent proxy. Otherwise, it will not be proxy. But you can still use access control to allow the designated device to proxy."))
	o.default = "1"
	o.rmempty = false
else
	local html = string.format([[<div class="cbi-checkbox"><input class="cbi-input-checkbox" type="checkbox" disabled></div><div class="cbi-value-description"><font color="red">%s</font></div>]], translate("Missing components, transparent proxy is unavailable."))
	o = s:taboption("Proxy", DummyValue, "localhost_proxy", translate("Localhost Proxy"))
	o.rawhtml = true
	function o.cfgvalue(self, section)
		return html
	end

	o = s:taboption("Proxy", DummyValue, "client_proxy", translate("Client Proxy"))
	o.rawhtml = true
	function o.cfgvalue(self, section)
		return html
	end
end

o = s:taboption("Proxy", DummyValue, "_proxy_tips", "　")
o.rawhtml = true
o.cfgvalue = function(t, n)
	return string.format('<a style="color: red" href="%s">%s</a>', api.url("acl"), translate("Want different devices to use different proxy modes/ports/nodes? Please use access control."))
end

local failover_lua = loadfile("/usr/lib/lua/luci/model/cbi/passwall/client/include/failover_options.lua")
if failover_lua then
	setfenv(failover_lua, getfenv(1))(m, s, {
		node = current_node,
		nodes_table = nodes_table,
		normal_list = normal_list,
	})
end

s:tab("Socks", translate("Socks Config"))
local has_active_socks = false
m:foreach("socks", function(sk)
	if sk.enabled == "1" then
		has_active_socks = true
		return false
	end
end)
o = s:taboption("Socks", Flag, "socks_enabled", "Socks " .. translate("Main switch"),
	translate("Run independent local SOCKS5 / HTTP proxy ports on the router for browser extensions, LAN devices, or upstream chain-proxy detours."))
o.rmempty = false
if has_active_socks and m:get("@global[0]", "socks_enabled") ~= "1" then
	o.description = o.description .. "<br /><span style='color:#d97706;font-weight:600;'>"
		.. translate("Enabled Socks instances exist below. Turn on the Socks Main switch and Save & Apply to activate them.")
		.. "</span>"
end

s:tab("maintain", translate("Maintain"))
o = s:taboption("maintain", DummyValue, "")
o.template = m:template_path("/global/backup")

o = s:taboption("maintain", Flag, "log_node", translate("Enable Node Log"))
o.default = "0"
o.rmempty = false

o = s:taboption("maintain", ListValue, "loglevel", translate("Log Level"))
o.default = "warn"
o:value("debug", "Debug")
o:value("info", "Info")
o:value("warn", "Warning")
o:value("error", "Error")

o = s:taboption("maintain", DummyValue, "_node_log", translate("Log File"))
o.rawhtml = true
o.cfgvalue = function(t, n)
	local log_file = api.TMP_PATH .. "/acl/default/global.log"
	local log_url = api.url("log") .. "?type=node"
	return string.format(
		'<code>%s</code>&nbsp;&nbsp;<input class="btn cbi-button cbi-button-apply" type="button" value="%s" onclick="location.href=\'%s\'" />',
		log_file, translate("View Log"), log_url)
end
o:depends("log_node", "1")

o = s:taboption("maintain", Flag, "log_chinadns_ng", translate("Enable") .. " ChinaDNS-NG " .. translate("Log"))
o.default = "0"
o.rmempty = false

o = s:taboption("maintain", DummyValue, "_chinadns_ng_log", translate("Log File"))
o.rawhtml = true
o.cfgvalue = function(t, n)
	local log_file = api.TMP_PATH .. "/acl/default/chinadns_ng.log"
	local log_url = api.url("log") .. "?type=dns"
	return string.format(
		'<code>%s</code>&nbsp;&nbsp;<input class="btn cbi-button cbi-button-apply" type="button" value="%s" onclick="location.href=\'%s\'" />',
		log_file, translate("View Log"), log_url)
end
o:depends("log_chinadns_ng", "1")

-- [[ Consolidated Component Versions & Updates (from app_update.lua) ]] --
local com = require "luci.passwall.com"
local app_sec_id = nil
m:foreach("global_app", function(ga)
	app_sec_id = ga[".name"]
	return false
end)
local function ensure_app_sec()
	if not app_sec_id then
		app_sec_id = m.uci:add(m.config, "global_app")
	end
	return app_sec_id
end

o = s:taboption("maintain", DummyValue, "_app_version_embed")
o.template = m:template_path("/app_update/app_version")
o.com = com

o = s:taboption("maintain", Value, "app_gh_proxy_url", translate("GitHub Proxy"),
	translate("Use GitHub instead of proxy nodes for component updates."))
o.default = ""
o:value("", translate("Close(Not use)"))
o:value("https://gh-proxy.org")
o:value("https://v4.gh-proxy.org")
o:value("https://cdn.gh-proxy.org")
o:value("https://ghfast.top")
o.cfgvalue = function()
	return app_sec_id and m:get(app_sec_id, "gh_proxy_url") or ""
end
o.write = function(self, section, value)
	m:set(ensure_app_sec(), "gh_proxy_url", value)
end
o.remove = function()
	if app_sec_id then m:del(app_sec_id, "gh_proxy_url") end
end

local app_path_fields = {}
local has_custom_app_path = false
for _, k in ipairs(com.order) do
	if k ~= "chinadns-ng" then
		local opt_k = k:gsub("%-", "_") .. "_file"
		app_path_fields[#app_path_fields + 1] = opt_k
		local def_p = com[k].default_path or ("/usr/bin/" .. k)
		local cur_p = app_sec_id and m:get(app_sec_id, opt_k)
		if cur_p and cur_p ~= "" and cur_p ~= def_p then
			has_custom_app_path = true
		end
	end
end
local app_path_js = '["' .. table.concat(app_path_fields, '","') .. '"]'

o = s:taboption("maintain", DummyValue, "_app_paths_collapse", translate("Component Binary Paths"))
o.rawhtml = true
o.cfgvalue = function()
	return string.format([[
		<button type="button" class="pw-collapse-btn" id="pw_btn_app_paths"
			onclick='window.pwToggleCollapsible("pw_btn_app_paths", %s)'
			data-show-text="%s" data-hide-text="%s">%s ▾</button>
		<div class="cbi-value-description">%s</div>
		<script type="text/javascript">
			document.addEventListener("DOMContentLoaded", function() {
				if (window.pwInitCollapsibleGroup) {
					window.pwInitCollapsibleGroup("pw_btn_app_paths", %s, %s);
				}
			});
		</script>
	]],
	app_path_js,
	translate("Customize Binary Paths (e.g. /tmp RAM Run)"),
	translate("Hide Binary Paths"),
	translate("Customize Binary Paths (e.g. /tmp RAM Run)"),
	translate("if you want to run from memory, change the path, /tmp beginning then save the application and update it manually."),
	app_path_js,
	has_custom_app_path and "false" or "true")
end

for _, k in ipairs(com.order) do
	if k ~= "chinadns-ng" then
		local v = com[k]
		local opt_k = k:gsub("%-", "_") .. "_file"
		local def_p = v.default_path or ("/usr/bin/" .. k)
		o = s:taboption("maintain", Value, opt_k, translatef("%s App Path", v.name))
		o.default = def_p
		o.placeholder = def_p
		o.cfgvalue = function()
			return (app_sec_id and m:get(app_sec_id, opt_k)) or def_p
		end
		o.write = function(self, section, value)
			m:set(ensure_app_sec(), opt_k, (value and value ~= "") and value or def_p)
		end
		o.remove = function()
			m:set(ensure_app_sec(), opt_k, def_p)
		end
	end
end

m:appendTemplate("/include/node_change", { verify_option = s.fields["node"], shunt_list = api.jsonc.stringify(shunt_list) })

-- [[ Socks Server ]]--
s2 = m:section(TypedSection, "socks")
s2.template = "cbi/tblsection"
s2.sortable = true
s2.anonymous = true
s2.addremove = true
s2.extedit = api.url("socks_config", "%s")
function s2.create(e, t)
	local uid = "socks_" .. api.gen_random_char(5)
	local used_ports = {}
	m:foreach("socks", function(sk)
		local p = tonumber(sk.port)
		if p then used_ports[p] = true end
	end)
	local next_port = 1081
	while used_ports[next_port] do
		next_port = next_port + 1
	end
	TypedSection.create(e, uid)
	m:set(uid, "enabled", "1")
	m:set(uid, "port", tostring(next_port))
	m:set(uid, "http_port", "0")
	m:set(uid, "log", "0")
	local first_norm = api.get_first_normal_node()
	if first_norm then
		m:set(uid, "node", first_norm[".name"])
	end
	m.uci:save(m.config)
	luci.http.redirect(e.extedit:format(uid))
end
function s2.remove(e, t)
	local new_node = ""
	local node0 = m:get("@nodes[0]") or nil
	if node0 then
		new_node = node0[".name"]
	end
	if (m:get("@global[0]", "node") or "") == t then
		m:set('@global[0]', "node", new_node)
	end
	m:foreach("acl_rule", function(s)
		if s["node"] and s["node"] == t then
			m:set(s[".name"], "node", "default")
		end
	end)
	m:foreach("nodes", function(s)
		local list_name = s["urltest_node"] and "urltest_node" or (s["balancing_node"] and "balancing_node")
		if list_name then
			local nodes = m.uci:get_list(api.c_config, s[".name"], list_name)
			if nodes then
				local changed = false
				local new_nodes = {}
				for _, node in ipairs(nodes) do
					if node ~= t then
						table.insert(new_nodes, node)
					else
						changed = true
					end
				end
				if changed then
					api.uci_set_c(s[".name"], list_name, new_nodes)
				end
			end
		end
		if s["fallback_node"] == t then
			m:del(s[".name"], "fallback_node")
		end
		if s["ruleset_download_detour"] == t then
			m:del(s[".name"], "ruleset_download_detour")
		end
		if s["default_fallback_nodes"] then
			local dfbs = m.uci:get_list(api.c_config, s[".name"], "default_fallback_nodes") or {}
			local new_dfbs, dfb_changed = {}, false
			for _, fn in ipairs(dfbs) do
				if fn ~= t then new_dfbs[#new_dfbs + 1] = fn else dfb_changed = true end
			end
			if dfb_changed then api.uci_set_c(s[".name"], "default_fallback_nodes", new_dfbs) end
		end
		if s["default_node"] == t then
			local dfbs = m.uci:get_list(api.c_config, s[".name"], "default_fallback_nodes") or {}
			if #dfbs > 0 then
				local promoted = table.remove(dfbs, 1)
				m:set(s[".name"], "default_node", promoted)
				api.uci_set_c(s[".name"], "default_fallback_nodes", dfbs)
			elseif s["shunt_mode"] == "simple" then
				m:del(s[".name"], "default_node")
			else
				m:set(s[".name"], "default_node", "_direct")
			end
		end
	end)
	m:foreach("simple_shunt_rule", function(r)
		local rname = r[".name"]
		if r["proxy_tag"] == t then
			m:del(rname, "proxy_tag")
		end
		local fbs = m.uci:get_list(api.c_config, rname, "fallback_nodes") or {}
		local new_fbs, fb_changed = {}, false
		for _, fn in ipairs(fbs) do
			if fn ~= t then new_fbs[#new_fbs + 1] = fn else fb_changed = true end
		end
		if r["node"] == t then
			if #new_fbs > 0 then
				local promoted = table.remove(new_fbs, 1)
				m:set(rname, "node", promoted)
				fb_changed = true
			else
				m:set(rname, "node", "_default")
			end
		end
		if fb_changed then
			api.uci_set_c(rname, "fallback_nodes", new_fbs)
		end
	end)
	TypedSection.remove(e, t)
end

---- Enable
o = s2:option(Flag, "enabled", translate("Enable"))
o.default = 1
o.rmempty = false

o = s2:option(ListValue, "node", translate("Socks Node"))
o.template = m:template_path("/cbi/nodes_listvalue")
o.group = {}

o = s2:option(Value, "port", "Socks " .. translate("Listen Port"))
o.datatype = "range(1,65535)"
o.width = "7.5em"
o.rmempty = false

o = s2:option(DummyValue, "port_status", translate("Port Status"))
o.rawhtml = true
o.cfgvalue = function(t, n)
	local xml = require "luci.xml"
	local socks_port = m:get(n, "port") or "0"
	local http_port = tonumber(m:get(n, "http_port") or 0) or 0
	local bind_addr = (m:get(n, "bind_local") == "1") and "127.0.0.1" or "0.0.0.0"
	local is_active = (m:get("@global[0]", "socks_enabled") == "1" and m:get(n, "enabled") == "1") and "1" or "0"
	local has_log = (m:get(n, "log") == "1") and "1" or "0"
	local lines = {
		string.format('<span class="_socks"></span> SOCKS5: <code>%s:%s</code>', xml.pcdata(bind_addr), xml.pcdata(socks_port))
	}
	if http_port > 0 then
		lines[#lines + 1] = string.format('<span class="_http"></span> HTTP: <code>%s:%d</code>', xml.pcdata(bind_addr), http_port)
	end
	local cfg_node = m:get(n, "node") or ""
	local run_node = api.get_cache_var(n)
	if is_active == "1" and run_node and run_node ~= "" and (run_node ~= cfg_node or m:get(n, "enable_autoswitch") == "1") then
		local rn_sec = m:get(run_node)
		if rn_sec then
			local rmk = rn_sec.remarks or api.get_node_remarks(rn_sec) or run_node
			lines[#lines + 1] = string.format(
				'<span style="display:inline-block;margin-top:2px;padding:1px 7px;border-radius:999px;background:rgba(37,99,235,0.12);color:#2563eb;font-size:11.5px;font-weight:600;">%s: %s</span>',
				xml.pcdata(translate("Current Node")), xml.pcdata(rmk))
		end
	elseif m:get(n, "enable_autoswitch") == "1" then
		lines[#lines + 1] = string.format(
			'<span style="display:inline-block;margin-top:2px;padding:1px 7px;border-radius:999px;background:rgba(100,116,139,0.13);font-size:11.5px;opacity:0.85;">%s</span>',
			xml.pcdata(translate("Auto Switch")))
	end
	return string.format('<div class="_socks_status" socks_id="%s" data-active="%s" data-has-log="%s">%s</div>',
		xml.pcdata(n), is_active, has_log, table.concat(lines, "<br />"))
end

local o_node = s.fields["node"]
local o_socks = s2.fields["node"]
for k, v in pairs(socks_list) do
	o_node:value(v.id, v["remark"])
	o_node.group[#o_node.group+1] = (v.group and v.group ~= "") and v.group or translate("default")
end
for k, v in pairs(nodes_table) do
	local allow_when_empty = (v.protocol == "_shunt" and m:get(v.id, "shunt_mode") == "simple")
	if #normal_list > 0 or #iface_list > 0 or allow_when_empty then
		if v.protocol and v.protocol == "_shunt" then
			if has_singbox or has_xray then
				o_node:value(v.id, v["remark"])
				o_node.group[#o_node.group+1] = (v.group and v.group ~= "") and v.group or translate("default")

				s.fields["_node_sel_shunt"]:depends({ node = v.id })
				if m:get(v.id, "type") == "Xray" then
					s.fields["xray_dns_mode"]:depends({ node = v.id })
				else
					s.fields["singbox_dns_mode"]:depends({ node = v.id })
					s.fields["remote_rewrite_ttl"]:depends({ node = v.id })
				end
			end
		else
			o_node:value(v.id, v["remark"])
			o_node.group[#o_node.group+1] = (v.group and v.group ~= "") and v.group or translate("default")
		end
		if v.type == "Socks" then
			if has_singbox or has_xray then
				o_socks:value(v.id, v["remark"])
				o_socks.group[#o_socks.group+1] = (v.group and v.group ~= "") and v.group or translate("default")
			end
		else
			o_socks:value(v.id, v["remark"])
			o_socks.group[#o_socks.group+1] = (v.group and v.group ~= "") and v.group or translate("default")
		end
	end
end

m:appendTemplate("/global/footer")
m:appendTemplate("/global/status_bottom")
m:appendTemplate("/cbi/sortable", {sectiontype = s2.sectiontype})

return api.return_map(m)
