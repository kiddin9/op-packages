local api = require "luci.passwall.api"
local xml = require "luci.xml"

api.set_default_cbi()

m = Map()

local has_active_rules = false
m:foreach("acl_rule", function(r)
	if r.enabled == "1" then
		has_active_rules = true
		return false
	end
end)

s = m:section(NamedSection, "@global[0]", "global", translate("ACLs"),
	translate("Configure per-device proxy policies by LAN hostname, MAC, or IP (direct bypass, follow global proxy, or dedicated node)."))

o = s:option(Flag, "acl_enable", translate("Main switch"))
o.rmempty = false
o.default = false
if has_active_rules and m:get("@global[0]", "acl_enable") ~= "1" then
	o.description = "<span style='color:#d97706;font-weight:600;'>"
		.. translate("Enabled device rules exist below. Turn on the Main switch and Save & Apply to activate them.")
		.. "</span>"
end

local _, lan_by_mac, lan_by_ip = api.get_lan_devices()
local global_node = m:get("@global[0]", "node") or ""

-- [[ ACLs Settings ]]--
s = m:section(TypedSection, "acl_rule")
s.template = "cbi/tblsection"
s.sortable = true
s.anonymous = true
s.addremove = true
s.extedit = api.url("acl_config", "%s")
function s.create(e, t)
	local uid = "acl_" .. api.gen_random_char(5)
	local used = {}
	m:foreach("acl_rule", function(r)
		if r.remarks and r.remarks ~= "" then
			used[r.remarks:lower()] = true
		end
	end)
	local base = translate("Device Rule")
	local idx = 1
	while used[(base .. " " .. idx):lower()] do
		idx = idx + 1
	end
	TypedSection.create(e, uid)
	m:set(uid, "enabled", "1")
	m:set(uid, "remarks", base .. " " .. idx)
	m:set(uid, "mode", "0")
	m.uci:save(m.config)
	luci.http.redirect(e.extedit:format(uid))
end
function s.remove(e, t)
	api.remove(api.CACHE_PATH .. "/dnsmasq_" .. t .. "*")
	TypedSection.remove(e, t)
end

---- Enable
o = s:option(Flag, "enabled", translate("Enable"))
o.default = 1
o.rmempty = false

---- Remarks
o = s:option(Value, "remarks", translate("Remarks"))
o.rmempty = true

---- Source Devices / Addresses
o = s:option(DummyValue, "sources", translate("Source"))
o.rawhtml = true
o.cfgvalue = function(t, n)
	local lines = {}
	local iface = m:get(n, "interface") or ""
	local raw = Value.cfgvalue(t, n) or ""
	if type(raw) == "table" then
		raw = table.concat(raw, " ")
	end
	for tok in tostring(raw):gmatch("%S+") do
		local dev = lan_by_mac[tok] or lan_by_mac[tok:upper()] or lan_by_ip[tok]
		if dev and dev.name ~= "" then
			local detail = (dev.ip ~= "" and tok:find(":")) and (dev.ip .. " | " .. dev.mac) or tok
			lines[#lines + 1] = string.format("<b>%s</b> <span style='opacity:0.78;'>(%s)</span>",
				xml.pcdata(dev.name), xml.pcdata(detail))
		elseif dev and dev.ip ~= "" and tok:find(":") then
			lines[#lines + 1] = string.format("%s <span style='opacity:0.78;'>(%s)</span>",
				xml.pcdata(dev.ip), xml.pcdata(dev.mac))
		else
			lines[#lines + 1] = xml.pcdata(tok)
		end
	end
	local html = (#lines > 0) and table.concat(lines, "<br />")
		or ("<span style='opacity:0.6;'>" .. xml.pcdata(translate("No device specified")) .. "</span>")
	if iface ~= "" then
		html = string.format("<span style='display:inline-block;padding:0 6px;margin-right:4px;border-radius:4px;background:rgba(100,116,139,0.14);font-size:11.5px;'>%s</span>",
			xml.pcdata(iface)) .. html
	end
	return html
end

---- Proxy Policy Summary Badge
o = s:option(DummyValue, "_policy", translate("Proxy Policy"))
o.rawhtml = true
o.cfgvalue = function(t, n)
	local raw_mode = m:get(n, "mode")
	local use_global = m:get(n, "use_global_config") == "1"
	local nid = m:get(n, "node") or ""
	local mode = raw_mode or ((use_global or nid ~= "") and "1" or "0")
	local tcp_no = m:get(n, "tcp_no_redir_ports") or ""
	local udp_no = m:get(n, "udp_no_redir_ports") or ""
	if mode ~= "1" or (tcp_no == "1:65535" and udp_no == "1:65535") then
		return string.format(
			"<span style='display:inline-block;padding:2px 9px;border-radius:999px;background:rgba(100,116,139,0.14);color:#64748b;font-size:12px;font-weight:600;'>%s</span>",
			xml.pcdata(translate("Direct Bypass (No Proxy)")))
	end
	if use_global or nid == "" or nid == "default" then
		return string.format(
			"<span style='display:inline-block;padding:2px 9px;border-radius:999px;background:rgba(37,99,235,0.13);color:#2563eb;font-size:12px;font-weight:600;'>%s</span>",
			xml.pcdata(translate("Follow Global Proxy")))
	end
	local nsec = m:get(nid)
	if not nsec then
		return string.format(
			"<span style='display:inline-block;padding:2px 9px;border-radius:999px;background:rgba(220,38,38,0.14);color:#dc2626;font-size:12px;font-weight:600;'>%s</span>",
			xml.pcdata(translate("Node Invalid")))
	end
	local nlabel
	if nsec[".type"] == "socks" then
		nlabel = translate("Socks Config") .. string.format(" [%s %s]", nsec.port or "", translate("Port"))
	else
		nlabel = api.get_node_remarks(nsec) or nsec.remarks or nid
	end
	local scope_tag = ""
	if nsec.protocol ~= "_shunt" then
		local chn = m:get(n, "chn_list") or "direct"
		local tpm = m:get(n, "tcp_proxy_mode") or "proxy"
		if chn == "proxy" then
			scope_tag = translate("China List")
		elseif (chn == "0" or chn == "") and tpm == "disable" then
			scope_tag = translate("GFW List")
		elseif (chn == "0" or chn == "") and tpm ~= "disable" then
			scope_tag = translate("Global Proxy")
		else
			scope_tag = translate("Not China List")
		end
	end
	local badge = string.format(
		"<span style='display:inline-block;padding:2px 9px;border-radius:999px;background:rgba(22,163,74,0.14);color:#16a34a;font-size:12px;font-weight:600;'>%s</span>",
		xml.pcdata(nlabel))
	if scope_tag ~= "" then
		badge = badge .. string.format(
			" <span style='display:inline-block;padding:1px 7px;border-radius:999px;background:rgba(100,116,139,0.13);font-size:11.5px;opacity:0.85;'>%s</span>",
			xml.pcdata(scope_tag))
	end
	return badge
end

m:appendTemplate("/cbi/sortable", {sectiontype = s.sectiontype})

return api.return_map(m)
