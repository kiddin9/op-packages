local api = require "luci.kwall.api"
api.set_default_cbi()

local m = Map()
m.redirect = api.url("other") .. "?tab=Socks"

local sec_id = arg[1]
if not sec_id then
	luci.http.redirect(m.redirect)
	return m
end

local function next_free_socks_port(current_sid)
	local used = {}
	m:foreach("socks", function(sk)
		if sk[".name"] ~= current_sid then
			local p = tonumber(sk.port)
			if p then used[p] = true end
			local hp = tonumber(sk.http_port)
			if hp and hp > 0 then used[hp] = true end
		end
	end)
	local candidate = 1081
	while used[candidate] do
		candidate = candidate + 1
	end
	return candidate
end

if not m:get(sec_id) then
	if not api.is_ephemeral_draft_id(sec_id, "socks_new_") then
		luci.http.redirect(m.redirect)
		return m
	end
	api.prepare_ephemeral_cbi_draft(m, sec_id, "socks", {
		enabled = "1",
		node = "default",
		port = tostring(next_free_socks_port(sec_id)),
	})
end

m:appendTemplate("/cbi/nodes_dynamiclist_com")
m:appendTemplate("/cbi/nodes_listvalue_com")

local has_singbox = api.finded_com("sing-box")

local nodes_table = {}
for _, e in ipairs(api.get_valid_nodes()) do
	nodes_table[#nodes_table + 1] = e
end

local s = m:section(NamedSection, sec_id, "socks", translate("Socks Config"))
s.addremove = false
s.dynamic = false

---- 1. Enable & Primary Node
local o = s:option(Flag, "enabled", translate("Enable"))
o.default = "1"
o.rmempty = false

if m:get("@global[0]", "socks_enabled") ~= "1" then
	local auto_socks_main = s:option(Flag, "_auto_enable_socks_main", translate("Also Enable Socks Main Switch"),
		translate("Socks main switch is currently off. Keep checked so this local proxy port starts immediately upon Save & Apply."))
	auto_socks_main.default = "1"
	auto_socks_main.rmempty = false
	auto_socks_main.forcewrite = true
	auto_socks_main:depends("enabled", true)
	auto_socks_main.cfgvalue = function() return "1" end
	auto_socks_main.write = function(self)
		m:set("@global[0]", "socks_enabled", "1")
		self.map.changed = true
	end
	auto_socks_main.remove = function() end
end

local socks_node = s:option(ListValue, "node", translate("Node"),
	translate("Tip: Select any Sing-Box URLTest / Fallback virtual node group for zero-overhead native multi-node failover."))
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
o_port.validate = function(self, value, section)
	local norm_v = api.normalize_net_token(value or "", "port")
	local p = tonumber(norm_v)
	if not norm_v:match("^%d+$") or not p or p < 1 or p > 65535 then
		return nil, translate("Port must be between 1 and 65535.")
	end
	local conflict = false
	m:foreach("socks", function(sk)
		if sk[".name"] ~= section then
			if tonumber(sk.port) == p or (tonumber(sk.http_port or 0) or 0) == p then
				conflict = true
				return false
			end
		end
	end)
	if conflict then
		return nil, translatef("Listen Port %d is already occupied by another Local Socks instance.", p)
	end
	return tostring(p)
end

if has_singbox then
	local o_mixed = s:option(Flag, "mixed", translate("Mixed Port (SOCKS5 + HTTP)"),
		translate("Accept both SOCKS5 (with UDP) and HTTP/HTTPS requests on the single listen port above (automatically active on Sing-Box nodes)."))
	o_mixed.default = "1"
	o_mixed.rmempty = false
	o_mixed.cfgvalue = function(self, section)
		local v = m:get(section, "mixed")
		return (v == nil) and "1" or v
	end
end

local enable_http
if has_singbox then
	local saved_http = tonumber(m:get(sec_id, "http_port") or 0) or 0
	enable_http = s:option(Flag, "_enable_http", translate("Separate HTTP Port"),
		translate("Optional. Expose an additional standalone HTTP port when Mixed Port is disabled."))
	enable_http.default = "0"
	enable_http.rmempty = false
	enable_http.cfgvalue = function(self, section)
		local hp = tonumber(m:get(section, "http_port") or 0) or 0
		return (hp > 0) and "1" or "0"
	end
	enable_http.write = function(self, section, value)
		if value ~= self:cfgvalue(section) then self.map.changed = true end
		if value ~= "1" and m:get(section, "http_port") ~= nil then m:del(section, "http_port") end
	end
	enable_http.remove = function(self, section)
		if self:cfgvalue(section) ~= "0" then self.map.changed = true end
		if m:get(section, "http_port") ~= nil then m:del(section, "http_port") end
	end

	local cur_sp = tonumber(m:get(sec_id, "port")) or def_socks_port
	local rec_http = (cur_sp + 1000 <= 65535) and (cur_sp + 1000) or 8080
	o = s:option(Value, "http_port", "HTTP " .. translate("Listen Port"))
	o.datatype = "range(1,65535)"
	o.rmempty = false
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
		local norm_v = api.normalize_net_token(value or "", "port")
		local hp = tonumber(norm_v)
		if not norm_v:match("^%d+$") or not hp or hp < 1 or hp > 65535 then
			return nil, translate("Port must be between 1 and 65535.")
		end
		local sp = tonumber(o_port:formvalue(section) or m:get(section, "port"))
		if sp and hp == sp then
			return nil, translate("Separate HTTP port cannot be identical to Listen Port; enable Mixed Port above to share one port.")
		end
		local hp_conflict = false
		m:foreach("socks", function(sk)
			if sk[".name"] ~= section then
				if tonumber(sk.port) == hp or (tonumber(sk.http_port or 0) or 0) == hp then
					hp_conflict = true
					return false
				end
			end
		end)
		if hp_conflict then
			return nil, translatef("HTTP Listen Port %d is already occupied by another Local Socks instance.", hp)
		end
		return tostring(hp)
	end
	o.write = function(self, section, value)
		if enable_http and enable_http:formvalue(section) ~= "1" then
			if m:get(section, "http_port") ~= nil then m:del(section, "http_port") end
			return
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
o_user.rmempty = true
o_user.pw_validate_empty = true
api.preserve_when_hidden(o_user, "enable_auth", true)
o_user.validate = function(self, value, section)
	local u = api.trim(tostring(value or ""))
	if o_auth:formvalue(section) ~= "1" and u == "" then
		return ""
	end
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
o_pass.rmempty = true
o_pass.pw_validate_empty = true
api.preserve_when_hidden(o_pass, "enable_auth", true)
o_pass.validate = function(self, value, section)
	local p = tostring(value or "")
	if o_auth:formvalue(section) ~= "1" and api.trim(p) == "" then
		return ""
	end
	if api.trim(p) == "" then
		return nil, translate("Password cannot be empty when authentication is enabled.")
	end
	if p:find("%c") then
		return nil, translate("Password cannot contain control characters.")
	end
	return p
end

for _, v in ipairs(nodes_table) do
	socks_node:value(v.id, v.remark)
	socks_node.group[#socks_node.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
end

---- 3. Optional Instance Log (Disabled by Default to Save /tmp RAM)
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
	if enable_http and enable_http:formvalue(sec_id) ~= "1" and self:get(sec_id, "http_port") ~= nil then
		self:del(sec_id, "http_port")
	end
end

do
	local ux = s:option(DummyValue, "_pw_socks_cfg_ux", "")
	ux.template = m:template_path("/cbi/fullwidth_html")
	ux.rawhtml = true
	ux.cfgvalue = function()
		local i18n_j = (api.jsonc.stringify({
			sec = sec_id,
			req_tip = translate("Required field"),
		}) or "{}"):gsub("</", "<\\/")
		return [[<script type="text/javascript">(function(){
			var C = ]] .. i18n_j .. [[;
			function row(opt) { return document.getElementById("cbi-kwall-" + C.sec + "-" + opt); }
			function ctrl(opt) { var r = row(opt); return r ? r.querySelector('input:not([type="hidden"]):not([type="button"]):not([type="submit"]), select') : null; }
			function star(opt, on) { var r = row(opt); var t = r && r.querySelector(".cbi-value-title"); if (t && window.pwSetReqStar) window.pwSetReqStar(t, on, C.req_tip); }
			function syncStars() {
				star("port", true);
				var sepC = ctrl("_enable_http");
				star("http_port", !!(sepC && sepC.checked));
				var authC = ctrl("enable_auth");
				var authOn = !!(authC && authC.checked);
				star("username", authOn);
				star("password", authOn);
			}
			function init() {
				syncStars();
				var f = document.querySelector("form");
				if (f && f.getAttribute("data-pw-sk-vld") !== "1") {
					f.setAttribute("data-pw-sk-vld", "1");
					f.addEventListener("change", function() { setTimeout(syncStars, 20); }, true);
					document.addEventListener("dependency-update", function() { setTimeout(syncStars, 10); });
				}
			}
			if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", function() { setTimeout(init, 50); });
			else setTimeout(init, 50);
		})();</script>]]
	end
end

return api.return_map(m)
