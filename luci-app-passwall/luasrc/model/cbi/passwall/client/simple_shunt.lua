local api = require "luci.passwall.api"
local simple_util = require "luci.passwall.util_simple_shunt"
local http = require "luci.http"
local util = require "luci.util"
local xml = require "luci.xml"

api.set_default_cbi()

local has_singbox = api.finded_com("sing-box")
local has_xray = api.finded_com("xray")

m = Map()
m:appendTemplate("/cbi/nodes_listvalue_com")

local simple_nodes = {}
m:foreach("nodes", function(n)
	if n.protocol == "_shunt" and n.shunt_mode == "simple" then
		simple_nodes[#simple_nodes + 1] = n
	end
end)

local global_node = m:get("@global[0]", "node") or ""
local global_enabled = m:get("@global[0]", "enabled") == "1"
local req_node = api.trim(http.formvalue("node") or "")

local current_node = nil
if req_node ~= "" then
	local cand = m:get(req_node)
	if cand and cand.protocol == "_shunt" and cand.shunt_mode == "simple" then
		current_node = cand
	end
end
if not current_node and global_node ~= "" then
	local cand = m:get(global_node)
	if cand and cand.protocol == "_shunt" and cand.shunt_mode == "simple" then
		current_node = cand
	end
end
if not current_node then
	local spl = m:get("simpleshunt")
	if spl and spl.protocol == "_shunt" and spl.shunt_mode == "simple" then
		current_node = spl
	elseif #simple_nodes > 0 then
		current_node = simple_nodes[1]
	end
end

if not current_node then
	local s_empty = m:section(NamedSection, "@global[0]", "global", translate("Simple Shunt"))
	s_empty.addremove = false
	local o_init = s_empty:option(DummyValue, "_init_simple", "")
	o_init.template = m:template_path("/cbi/fullwidth_html")
	o_init.rawhtml = true
	o_init.cfgvalue = function()
		local init_url = api.url("activate_simple_shunt") .. "?enable=0&redirect=simple_shunt"
		return string.format([[
			<div style="padding:14px 16px;border-radius:10px;border:1px solid rgba(59,130,246,0.35);background:rgba(59,130,246,0.07);line-height:1.7;">
				<div style="font-weight:700;font-size:14px;margin-bottom:6px;">%s</div>
				<div style="font-size:13px;opacity:0.85;margin-bottom:10px;">%s</div>
				<input class="btn cbi-button cbi-button-apply" type="button" value="%s" onclick="location.href='%s'" />
			</div>
		]],
		translate("Simple Shunt is not initialized yet"),
		translate("Create a default Simple Shunt node with built-in Domestic Direct, AI, Streaming, Telegram, and Overseas Proxy rules in one click."),
		translate("Initialize Simple Shunt Now"),
		init_url)
	end
	return api.return_map(m)
end

local current_node_id = current_node[".name"]
local normal_count = 0
m:foreach("nodes", function(n)
	if not (n.protocol and n.protocol:find("^_")) and n.address and n.address ~= "" then
		normal_count = normal_count + 1
	end
end)

function m.on_before_save(self)
	self:set("@global[0]", "flush_set", "1")
	if http.formvalue("pw_apply_simple_shunt") == "1" then
		self:set("@global[0]", "node", current_node_id)
		local stype = self:get(current_node_id, "type") or current_node.type or (has_singbox and "sing-box" or "Xray")
		local new_dns_mode = (stype == "Xray") and "xray" or "sing-box"
		if self:get("@global[0]", "dns_mode") ~= new_dns_mode then
			self:set("@global[0]", "dns_mode", new_dns_mode)
			local cur_dm = self:get("@global[0]", "v2ray_dns_mode")
			if not cur_dm or cur_dm == "" or (new_dns_mode == "xray" and cur_dm == "http3") then
				self:set("@global[0]", "v2ray_dns_mode", "doh")
			elseif new_dns_mode == "xray" and (cur_dm == "tls" or cur_dm == "quic") then
				self:set("@global[0]", "v2ray_dns_mode", "tcp")
			end
			if not self:get("@global[0]", "remote_dns_doh") then
				self:set("@global[0]", "remote_dns_doh", "https://1.1.1.1/dns-query")
			end
		end
		if normal_count > 0 then
			self:set("@global[0]", "enabled", "1")
		end
	end
end

function m.on_after_save(self)
	if http.formvalue("pw_apply_simple_shunt") == "1" then
		api.uci_save(self.uci, self.config, true, true)
		if self:get("@global[0]", "enabled") == "1" then
			api.sys.call("(/etc/init.d/passwall restart) </dev/null >/dev/null 2>&1 &")
		end
		self.redirect_after_save = true
	end
end

local s = m:section(NamedSection, current_node_id, "nodes")
s.addremove = false
s.dynamic = false

s:tab("rules", translate("Shunt Rules"))
s:tab("params", translate("Shunt Parameters"))

local o_banner = s:taboption("rules", DummyValue, "_simple_page_banner", "")
o_banner.template = m:template_path("/cbi/fullwidth_html")
o_banner.rawhtml = true
o_banner.write = function() end
o_banner.remove = function() end
o_banner.cfgvalue = function()
	local is_global_this = (global_node == current_node_id)
	local pill_bg, pill_fg, pill_txt, desc_txt, act_html = "", "", "", "", ""
	if is_global_this and global_enabled then
		pill_bg = "rgba(45,206,137,0.16)"
		pill_fg = "#16a34a"
		pill_txt = translate("Using Simple Shunt Mode")
		desc_txt = translate("Simple Shunt is currently active. After modifying the default outbound or channel rules below, click 'Save & Apply' at the bottom of the page.")
	elseif is_global_this and not global_enabled then
		pill_bg = "rgba(245,158,11,0.16)"
		pill_fg = "#d97706"
		pill_txt = translate("Simple Shunt Stopped")
		desc_txt = translate("Simple Shunt mode is selected, but PassWall main switch is currently off.")
		if normal_count > 0 then
			act_html = string.format(
				[[<button class="btn cbi-button cbi-button-apply" type="submit" name="cbi.apply" value="1" onclick="return window.pwSubmitSimpleShunt(this);">%s</button>]],
				translate("Save & Start PassWall"))
		end
	else
		pill_bg = "rgba(59,130,246,0.14)"
		pill_fg = "#2563eb"
		pill_txt = translate("Simple Shunt Not Enabled")
		local g_sec = (global_enabled and global_node ~= "") and m:get(global_node) or nil
		local g_name = g_sec and (api.get_node_remarks(g_sec) or g_sec.remarks) or translate("Close")
		desc_txt = translate("Currently using:") .. " <b>" .. xml.pcdata(g_name) .. "</b>. " .. translate("Adjust rules below if needed, then click the button on the right to save all settings on this page and switch to Simple Shunt mode.")
		local btn_title = (not global_enabled and normal_count > 0)
			and translate("Save & Enable Simple Shunt")
			or translate("Save & Switch to Simple Shunt")
		act_html = string.format(
			[[<button class="btn cbi-button cbi-button-apply" type="submit" name="cbi.apply" value="1" onclick="return window.pwSubmitSimpleShunt(this);">%s</button>]],
			btn_title)
	end

	if normal_count == 0 then
		act_html = act_html .. string.format([[ <input class="btn cbi-button cbi-button-add" type="button" value="%s" onclick="location.href='%s'" />]],
			translate("Subscribe / Import Nodes"), api.url("node_list") .. "?tab=subscribe")
	end

	local switcher_html = ""
	if #simple_nodes > 1 then
		local opts = {}
		for _, sn in ipairs(simple_nodes) do
			local sid = sn[".name"]
			local sel = (sid == current_node_id) and ' selected="selected"' or ""
			opts[#opts + 1] = string.format('<option value="%s"%s>%s</option>', xml.pcdata(sid), sel, xml.pcdata(sn.remarks or sid))
		end
		switcher_html = string.format(
			[[<label style="display:inline-flex;align-items:center;gap:6px;margin-left:8px;font-size:12.5px;"><span>%s:</span><select class="cbi-input-select" style="width:auto;min-width:8em;height:1.85rem;padding:0 6px;" onchange="location.href='%s?node='+encodeURIComponent(this.value)">%s</select></label>]],
			translate("Shunt Node"), api.url("simple_shunt"), table.concat(opts, ""))
	end

	return string.format([[
		<input type="hidden" id="pw_apply_simple_shunt" name="pw_apply_simple_shunt" value="0" />
		<script type="text/javascript">
			window.pwSubmitSimpleShunt = function(btn) {
				var hid = document.getElementById("pw_apply_simple_shunt");
				if (hid) hid.value = "1";
				var pageApply = document.querySelector('.cbi-page-actions .cbi-button-apply, .cbi-page-actions input[name="cbi.apply"], .cbi-page-actions button[name="cbi.apply"]');
				if (pageApply && pageApply !== btn) {
					pageApply.click();
					return false;
				}
				return true;
			};
		</script>
		<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:10px 16px;padding:12px 15px;border-radius:9px;border:1px solid rgba(128,128,128,0.22);background:rgba(128,128,128,0.05);line-height:1.6;">
			<div style="flex:1 1 320px;min-width:0;">
				<div style="display:flex;flex-wrap:wrap;align-items:center;gap:8px;margin-bottom:4px;">
					<span style="display:inline-flex;align-items:center;gap:6px;padding:2px 10px;border-radius:999px;font-size:12px;font-weight:600;background:%s;color:%s;">
						<span style="width:7px;height:7px;border-radius:50%%;background:currentColor;"></span>%s
					</span>%s
				</div>
				<div style="font-size:12.5px;opacity:0.88;">%s</div>
			</div>
			<div style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;">%s</div>
		</div>
	]], pill_bg, pill_fg, pill_txt, switcher_html, desc_txt, act_html)
end

local rules_tab_opts = {
	default_node = true,
	default_fallback_nodes = true,
}

local function add_option(class, option_name, option_title, option_desc)
	local target_tab = rules_tab_opts[option_name] and "rules" or "params"
	local a = s:taboption(target_tab, class, option_name, option_title)
	if a then
		if option_desc then
			a.description = option_desc
		end
		a.cfgvalue = function(self, section)
			return m:get(current_node_id, self.option)
		end
		a.write = function(self, section, value)
			return m:set(current_node_id, self.option, value)
		end
		a.remove = function(self, section)
			if m:get(current_node_id, self.option) ~= nil then
				m:del(current_node_id, self.option)
				return true
			end
		end
	end
	return a
end

local simple_path = "/usr/lib/lua/luci/model/cbi/passwall/client/include/simple_shunt_options.lua"
if not api.fs.access(simple_path) then
	local info = debug and debug.getinfo and debug.getinfo(1, "S")
	local src = info and info.source and info.source:match("^@(.+)/[^/]+$")
	if src then
		simple_path = src .. "/include/simple_shunt_options.lua"
	end
end

local simple_lua = loadfile(simple_path)
if simple_lua then
	setfenv(simple_lua, getfenv(1))(m, s, {
		node = current_node,
		node_list = api.get_node_list(),
		from = "simple_shunt",
		tab = "rules",
		show_core_type = (has_singbox and has_xray) and true or false,
	}, add_option)
end

return api.return_map(m)
