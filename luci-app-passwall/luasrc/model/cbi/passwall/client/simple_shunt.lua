local api = require "luci.passwall.api"
local simple_util = require "luci.passwall.util_simple_shunt"
local http = require "luci.http"
local xml = require "luci.xml"

api.set_default_cbi()

local has_singbox = api.finded_com("sing-box")
local has_xray = api.finded_com("xray")

if not has_singbox and not has_xray then
	m = Map()
	local s_empty = m:section(NamedSection, "@global[0]", "global", translate("Simple Shunt"))
	s_empty.addremove = false
	local o_warn = s_empty:option(DummyValue, "_no_shunt_core", "")
	o_warn.template = m:template_path("/cbi/fullwidth_html")
	o_warn.rawhtml = true
	o_warn.cfgvalue = function()
		return string.format([[
			<div class="alert-message warning pw-inline-alert">
				<div class="pw-alert-body">
					<div style="font-weight:700;font-size:14px;margin-bottom:2px;">%s</div>
					<div style="font-size:13px;opacity:0.9;">%s</div>
				</div>
			</div>
		]],
		xml.pcdata(translate("No Shunt Core Detected")),
		xml.pcdata(translate("Simple Shunt requires Sing-Box or Xray. Install either core component first to enable rule-based traffic and DNS shunting.")))
	end
	return api.return_map(m)
end

-- Auto-ensure & consolidate Global Singleton 'simpleshunt' before loading CBI Map
local current_node_id = simple_util.ensure_singleton_shunt()

m = Map()
m:appendTemplate("/cbi/nodes_listvalue_com")

local current_node = m:get(current_node_id) or {}
local global_node = m:get("@global[0]", "node") or ""
local global_enabled = m:get("@global[0]", "enabled") == "1"

local normal_count = 0
m:foreach("nodes", function(n)
	if not (n.protocol and n.protocol:find("^_")) and n.address and n.address ~= "" then
		normal_count = normal_count + 1
	end
end)

local total_rules, enabled_rules = 0, 0
m:foreach("simple_shunt_rule", function(r)
	total_rules = total_rules + 1
	if r.enabled ~= "0" and r.node and r.node ~= "" then
		enabled_rules = enabled_rules + 1
	end
end)

local function sync_global_dns_for_shunt(map_obj, core_type)
	local new_dns_mode = (core_type == "Xray") and "xray" or "sing-box"
	if map_obj:get("@global[0]", "dns_mode") ~= new_dns_mode then
		map_obj:set("@global[0]", "dns_mode", new_dns_mode)
		local cur_dm = map_obj:get("@global[0]", "v2ray_dns_mode")
		if not cur_dm or cur_dm == "" or (new_dns_mode == "xray" and cur_dm == "http3") then
			map_obj:set("@global[0]", "v2ray_dns_mode", "doh")
		elseif new_dns_mode == "xray" and (cur_dm == "tls" or cur_dm == "quic") then
			map_obj:set("@global[0]", "v2ray_dns_mode", "tcp")
		end
		if not map_obj:get("@global[0]", "remote_dns_doh") then
			map_obj:set("@global[0]", "remote_dns_doh", api.is_returnhome_mode() and "https://223.5.5.5/dns-query" or "https://1.1.1.1/dns-query")
		end
	end
end

function m.on_before_save(self)
	self:set("@global[0]", "flush_set", "1")
	self:set(current_node_id, "protocol", "_shunt")
	self:set(current_node_id, "shunt_mode", "simple")
	self:set(current_node_id, "remarks", "简洁分流")

	local apply_now = (http.formvalue("pw_apply_simple_shunt") == "1")
	if apply_now then
		self:set("@global[0]", "node", current_node_id)
		if normal_count > 0 then
			self:set("@global[0]", "enabled", "1")
		end
	end

	if (self:get("@global[0]", "node") or "") == current_node_id then
		local stype = self:get(current_node_id, "type") or current_node.type or (has_singbox and "sing-box" or "Xray")
		sync_global_dns_for_shunt(self, stype)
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
	local pill_cls, pill_txt, desc_txt, act_html = "pw-pill-blue", "", "", ""
	if is_global_this and global_enabled then
		pill_cls = "pw-pill-green"
		pill_txt = translate("Using Simple Shunt Mode")
		desc_txt = translate("Simple Shunt is currently active. After modifying the default outbound or channel rules below, click 'Save & Apply' at the bottom of the page.")
	elseif is_global_this and not global_enabled then
		pill_cls = "pw-pill-amber"
		pill_txt = translate("Simple Shunt Stopped")
		desc_txt = translate("Simple Shunt mode is selected, but PassWall main switch is currently off.")
		if normal_count > 0 then
			act_html = string.format(
				[[<button class="btn cbi-button cbi-button-apply" type="submit" name="cbi.apply" value="1" onclick="return window.pwSubmitSimpleShunt(this);">%s</button>]],
				xml.pcdata(translate("Save & Start PassWall")))
		end
	else
		pill_cls = "pw-pill-blue"
		pill_txt = translate("Simple Shunt Not Enabled")
		local g_sec = (global_enabled and global_node ~= "") and m:get(global_node) or nil
		local g_name = g_sec and (api.get_node_remarks(g_sec) or g_sec.remarks) or translate("Close")
		if global_enabled and (api.get_cache_var("ACL_GLOBAL_node") == "socks_failover" or (api.get_cache_var("FAILOVER_ACTIVE") == "1" and api.get_cache_var("FAILOVER_TARGET") == "global")) then
			local fo_cur = api.get_cache_var("socks_failover") or global_node
			local fo_sec = (fo_cur ~= "") and m:get(fo_cur) or g_sec
			local fo_rmk = fo_sec and (api.get_node_remarks(fo_sec) or fo_sec.remarks) or g_name
			g_name = translate("Smart Optimal") .. " → " .. fo_rmk
		end
		if global_enabled and g_sec and g_sec.protocol ~= "_shunt" then
			local is_rh = api.is_returnhome_mode()
			local chn_m = m:get("@global[0]", "chn_list") or (is_rh and "proxy" or "direct")
			local tcp_m = m:get("@global[0]", "tcp_proxy_mode") or (is_rh and "disable" or "proxy")
			local p_lbl
			if is_rh then
				p_lbl = (chn_m == "0" and tcp_m ~= "disable") and translate("Global Return-to-China") or translate("Mainland China Only")
			else
				if chn_m == "0" and tcp_m == "disable" then
					p_lbl = translate("GFW List Only")
				elseif chn_m == "0" and tcp_m ~= "disable" then
					p_lbl = translate("Global Proxy")
				else
					p_lbl = translate("Bypass Mainland China")
				end
			end
			g_name = g_name .. " (" .. p_lbl .. ")"
		end
		desc_txt = translate("Currently using:") .. " <b>" .. xml.pcdata(g_name) .. "</b>. " .. translate("Adjust rules below if needed, then click the button on the right to save all settings on this page and switch to Simple Shunt mode.")
		local btn_title = (not global_enabled and normal_count > 0)
			and translate("Save & Enable Simple Shunt")
			or translate("Save & Switch to Simple Shunt")
		act_html = string.format(
			[[<button class="btn cbi-button cbi-button-apply" type="submit" name="cbi.apply" value="1" onclick="return window.pwSubmitSimpleShunt(this);">%s</button>]],
			xml.pcdata(btn_title))
	end

	local core_lbl = (current_node.type == "Xray") and "Xray" or "Sing-Box"
	local core_badge = string.format(
		[[<a class="pw-pill pw-pill-slate" href="javascript:void(0)" onclick="window.pwOpenShuntParamsTab && window.pwOpenShuntParamsTab();return false;" title="%s">%s</a>]],
		xml.pcdata(translate("Shunt Parameters")),
		xml.pcdata(core_lbl))
	if api.is_returnhome_mode() then
		core_badge = core_badge .. " " .. string.format(
			[[<a class="pw-pill pw-pill-purple" href="%s">%s</a>]],
			api.url("settings"),
			xml.pcdata(translate("Return-to-China Scenario")))
	end

	local fo_enabled = (m:get("@global[0]", "failover_enable") == "1")
	local default_acl_on = (api.get_cache_var("ENABLED_DEFAULT_ACL") == "1")
	local fo_live_active = (is_global_this and global_enabled and default_acl_on and api.get_cache_var("FAILOVER_ACTIVE") == "1" and api.get_cache_var("FAILOVER_SHUNT_NODE") == current_node_id)
	local eff_def = current_node.default_node
	if fo_live_active then
		eff_def = api.get_cache_var("socks_failover") or eff_def
	end
	if not eff_def or eff_def == "" then
		eff_def = simple_util.get_effective_default_node(current_node)
	end
	local def_label = ""
	if eff_def == "_direct" then
		def_label = translate("Direct Connection")
	elseif eff_def == "_blackhole" then
		def_label = translate("Blackhole (Block)")
	elseif eff_def and eff_def ~= "" then
		local dsec = m:get(eff_def)
		def_label = (dsec and (dsec.remarks or api.get_node_remarks(dsec))) or eff_def
	end

	local out_badge = ""
	if is_global_this and fo_enabled and def_label ~= "" and eff_def ~= "_direct" and eff_def ~= "_blackhole" then
		out_badge = string.format(
			[[<a class="pw-pill pw-pill-blue" href="%s">%s → %s</a>]],
			api.url("failover"),
			xml.pcdata(translate("Smart Optimal")),
			xml.pcdata(def_label))
	elseif def_label ~= "" then
		out_badge = string.format(
			[[<span class="pw-pill pw-pill-slate" style="font-weight:500;">%s: <b style="margin-left:3px;">%s</b></span>]],
			xml.pcdata(translate("Default Outbound")),
			xml.pcdata(def_label))
	end

	local rule_badge = string.format(
		[[<span class="pw-pill pw-pill-slate" style="font-weight:500;">%s</span>]],
		xml.pcdata(string.format(translate("%d / %d rules enabled"), enabled_rules, total_rules)))

	if not api.is_returnhome_mode() then
		local kb_ok, kb_reason = simple_util.check_kernel_bypass_safety(current_node)
		if kb_ok then
			rule_badge = rule_badge .. " " .. string.format(
				[[<span class="pw-pill pw-pill-green" style="font-weight:500;" title="%s">%s</span>]],
				xml.pcdata(translate("Mainland China IPs bypass the proxy core in firewall for direct kernel forwarding and Flowtable / HWNAT / NSS acceleration")),
				xml.pcdata(translate("Mainland IP Accel")))
		elseif (current_node.simple_kernel_bypass or "auto") == "auto" and tostring(kb_reason or ""):find("^l7_rule:") then
			rule_badge = rule_badge .. " " .. string.format(
				[[<span class="pw-pill pw-pill-amber" style="font-weight:500;" title="%s">%s</span>]],
				xml.pcdata(translate("Auto-paused kernel bypass to keep L7 protocol inspection active:") .. " " .. tostring(kb_reason):sub(9)),
				xml.pcdata(translate("Full Core Inspection")))
		end

		local has_ai_sticky = false
		m:foreach("simple_shunt_rule", function(r)
			if r.enabled ~= "0" and r.node == "_ai_sticky" then
				has_ai_sticky = true
			end
		end)
		if has_ai_sticky then
			rule_badge = rule_badge .. " " .. string.format(
				[[<span class="pw-pill pw-pill-blue" style="font-weight:500;" title="%s">%s</span>]],
				xml.pcdata(translate("AI traffic is pinned to clean non-HK/MO/CN outbounds without cross-region IP hopping")),
				xml.pcdata(translate("AI Anti-Ban Sticky")))
		end
	end

	local urltest_btn = string.format(
		[[<button class="btn cbi-button cbi-button-edit" type="button" onclick="window.pwUrlTestShuntNode && window.pwUrlTestShuntNode(this)" title="%s">%s</button>]],
		xml.pcdata(translate("HTTP request latency, for reference only")),
		xml.pcdata(translate("URL Test")))
	act_html = urltest_btn .. (act_html ~= "" and (" " .. act_html) or "")

	if normal_count == 0 then
		act_html = act_html .. string.format([[ <input class="btn cbi-button cbi-button-add" type="button" value="%s" onclick="location.href='%s'" />]],
			xml.pcdata(translate("Subscribe / Import Nodes")), api.url("node_list") .. "?tab=subscribe")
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
			window.pwOpenShuntParamsTab = function() {
				var tabLink = document.querySelector('li[data-tab="params"] > a, #tab\\.passwall\\.%s\\.params > a');
				if (tabLink) {
					tabLink.click();
				}
			};
			window.pwUrlTestShuntNode = function(btn) {
				if (!btn || btn.dataset.busy === "1") return;
				btn.dataset.busy = "1";
				if (!btn.dataset.origText) btn.dataset.origText = btn.textContent;
				btn.style.color = "";
				btn.textContent = "%s";
				XHR.get('%s', { id: %s }, function(x, res) {
					btn.dataset.busy = "0";
					if (x && x.status === 200 && res) {
						if (res.no_proxy_node) {
							btn.textContent = btn.dataset.origText + " · %s";
							btn.style.color = "#d97706";
						} else if (res.use_time != null && String(res.use_time).trim() !== "") {
							var ms = parseInt(res.use_time, 10);
							btn.textContent = btn.dataset.origText + " · " + ms + " ms";
							btn.style.color = (ms < 1000) ? "#16a34a" : ((ms < 2000) ? "#d97706" : "#dc2626");
							if (res.handshake_time) {
								btn.title = "%s: " + res.handshake_time + " ms";
							}
						} else {
							btn.textContent = btn.dataset.origText + " · " + (res.http_code >= 400 ? ("HTTP " + res.http_code) : "%s");
							btn.style.color = "#dc2626";
						}
					} else {
						btn.textContent = btn.dataset.origText + " · %s";
						btn.style.color = "#dc2626";
					}
				});
			};
		</script>
		<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:10px 16px;padding:12px 15px;border-radius:9px;border:1px solid var(--pw-sub-border,rgba(128,128,128,0.22));background:var(--pw-sub-surface,rgba(128,128,128,0.05));line-height:1.6;">
			<div style="flex:1 1 360px;min-width:0;">
				<div style="display:flex;flex-wrap:wrap;align-items:center;gap:7px;margin-bottom:5px;">
					<span class="pw-pill %s">
						<span class="pw-pill-dot"></span>%s
					</span> %s %s %s
				</div>
				<div style="font-size:12.5px;opacity:0.88;">%s</div>
			</div>
			<div style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;">%s</div>
		</div>
	]],
	xml.pcdata(current_node_id),
	xml.pcdata(translate("Check...")),
	api.url("urltest_node"),
	api.jsonc.stringify(current_node_id) or '"simpleshunt"',
	xml.pcdata(translate("No proxy node")),
	xml.pcdata(translate("Initial handshake time")),
	xml.pcdata(translate("Timeout")),
	xml.pcdata(translate("Error")),
	pill_cls, xml.pcdata(pill_txt),
	core_badge, out_badge, rule_badge,
	desc_txt, act_html)
end

local rules_tab_opts = {
	default_node = true,
	default_fallback_nodes = true,
	default_proxy_tag = true,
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
		has_singbox = has_singbox and true or false,
		has_xray = has_xray and true or false,
		show_core_type = (has_singbox and has_xray) and true or false,
	}, add_option)
end

return api.return_map(m)
