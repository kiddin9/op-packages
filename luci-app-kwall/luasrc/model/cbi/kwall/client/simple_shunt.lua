local m
local api = require "luci.kwall.api"
local simple_util = require "luci.kwall.util_simple_shunt"
local http = require "luci.http"

api.set_default_cbi()

local has_singbox = api.finded_com("sing-box")

if not has_singbox then
	m = Map()
	m:appendTemplate("/cbi/workspace_tabs", { ws_domain = "shunt", ws_active = "pipeline" })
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
		api.pcdata(translate("No Shunt Core Detected")),
		api.pcdata(translate("Simple Shunt requires Sing-Box (>= 1.14.0). Install Sing-Box first to enable rule-based traffic and DNS shunting.")))
	end
	return api.return_map(m)
end

-- Auto-ensure & consolidate Global Singleton 'simpleshunt' before loading CBI Map
local current_node_id = simple_util.ensure_singleton_shunt()

m = Map()
m:appendTemplate("/cbi/workspace_tabs", { ws_domain = "shunt", ws_active = "pipeline" })
m:appendTemplate("/cbi/nodes_listvalue_com")

local current_node = m:get(current_node_id) or {}
local global_node = m:get("@global[0]", "node") or ""
local global_enabled = m:get("@global[0]", "enabled") == "1"

local normal_count = 0
m:foreach("nodes", function(n)
	if api.has_valid_node_endpoint(n) then
		normal_count = normal_count + 1
	end
end)

local total_rules, enabled_rules, device_rules = 0, 0, 0
m:foreach("simple_shunt_rule", function(r)
	total_rules = total_rules + 1
	if r.enabled ~= "0" and r.node and r.node ~= "" then
		enabled_rules = enabled_rules + 1
		if #(simple_util.to_array(r.sources)) > 0 then
			device_rules = device_rules + 1
		end
	end
end)

local lan_mode_cur = m:get("@global[0]", "lan_access_mode") or "default"
local kernel_dev_count = 0
local try_dev_opts = { string.format('<option value="">🌐 %s</option>', api.pcdata(translate("Any LAN Device"))) }
local try_dev_seen = {}
local try_kpol_map = {}
m:foreach("lan_acl", function(a)
	if a.enabled ~= "0" and a.source and a.source ~= "" then
		kernel_dev_count = kernel_dev_count + 1
		try_kpol_map[a.source:lower()] = a
	end
end)
for _, ld in ipairs(api.get_lan_devices() or {}) do
	local key = ((ld.mac and ld.mac ~= "" and ld.mac:upper()) or ld.ip or "")
	if key ~= "" and not try_dev_seen[key:lower()] then
		try_dev_seen[key:lower()] = true
		if ld.ip and ld.ip ~= "" then try_dev_seen[ld.ip:lower()] = true end
		local kr = try_kpol_map[key:lower()] or (ld.ip and try_kpol_map[ld.ip:lower()])
		local pfx = "🖥 "
		if lan_mode_cur == "whitelist" then
			if kr and (kr.policy == "port_exempt" or kr.policy == "game_mode" or kr.game_mode == "1") then
				pfx = "🎮 "
			elseif kr and kr.policy == "whitelist" then
				pfx = "✓ "
			else
				pfx = "⚡ "
			end
		elseif kr and kr.policy == "bypass" then
			pfx = "⚡ "
		elseif kr and (kr.policy == "port_exempt" or kr.policy == "game_mode" or kr.game_mode == "1") then
			pfx = "🎮 "
		end
		local lbl = (ld.name and ld.name ~= "") and (ld.name .. " (" .. (ld.ip or key) .. ")") or (ld.ip or key)
		try_dev_opts[#try_dev_opts + 1] = string.format('<option value="%s">%s%s</option>', api.pcdata(key), pfx, api.pcdata(lbl))
	end
end
m:foreach("lan_acl", function(a)
	if a.enabled ~= "0" and a.source and a.source ~= "" and not try_dev_seen[a.source:lower()] then
		try_dev_seen[a.source:lower()] = true
		local pfx = (a.policy == "bypass") and "⚡ " or (((a.policy == "port_exempt" or a.policy == "game_mode" or a.game_mode == "1")) and "🎮 " or "✓ ")
		local lbl = (a.remarks and a.remarks ~= "") and (a.remarks .. " (" .. a.source .. ")") or a.source
		try_dev_opts[#try_dev_opts + 1] = string.format('<option value="%s">%s%s</option>', api.pcdata(a.source), pfx, api.pcdata(lbl))
	end
end)
local try_dev_opts_html = table.concat(try_dev_opts, "")

local function sync_global_dns_for_shunt(map_obj)
	if map_obj:get("@global[0]", "dns_mode") ~= "sing-box" then
		map_obj:set("@global[0]", "dns_mode", "sing-box")
		local cur_dm = map_obj:get("@global[0]", "v2ray_dns_mode")
		if not cur_dm or cur_dm == "" then
			map_obj:set("@global[0]", "v2ray_dns_mode", "doh")
		end
		if not map_obj:get("@global[0]", "remote_dns_doh") then
			map_obj:set("@global[0]", "remote_dns_doh", api.is_returnhome_mode() and "https://223.5.5.5/dns-query" or "https://cloudflare-dns.com/dns-query,1.1.1.1")
		end
	end
end

function m.on_before_save(self)
	if http.formvalue("pw_pin_lists_dirty") == "1" then
		local raw_cl = http.formvalue("pw_pin_lists_payload") or ""
		local parsed_cl = (raw_cl ~= "") and api.jsonc.parse(raw_cl) or nil
		if type(parsed_cl) == "table" and simple_util.apply_pin_lists_to_uci then
			parsed_cl.allow_skip_invalid = true
			simple_util.apply_pin_lists_to_uci(self.uci, parsed_cl)
		end
	end
	if self:get(current_node_id, "protocol") ~= "_shunt" then
		self:set(current_node_id, "protocol", "_shunt")
	end
	if self:get(current_node_id, "shunt_mode") ~= "simple" then
		self:set(current_node_id, "shunt_mode", "simple")
	end
	local cur_rmk = api.trim(tostring(self:get(current_node_id, "remarks") or ""))
	if cur_rmk == "" then
		self:set(current_node_id, "remarks", translate("Simple Shunt"))
	end

	local apply_now = (http.formvalue("pw_apply_simple_shunt") == "1")
	if apply_now then
		if api.set_mode_override then pcall(api.set_mode_override, "restore") end
		self:set("@global[0]", "node", current_node_id)
		if normal_count > 0 then
			self:set("@global[0]", "enabled", "1")
		end
	end

	if (self:get("@global[0]", "node") or "") == current_node_id then
		sync_global_dns_for_shunt(self)
	end

	-- Tier-1 Clash API hot-switch and Tier-2 Fast Core Reload automatically evaluate topology/firewall digests
end

function m.on_after_save(self)
	if http.formvalue("pw_apply_simple_shunt") == "1" then
		local is_cbi_apply = self.is_js_luci and (http.formvalue("cbi.apply") == "1")
		api.uci_save(self.uci, self.config, true, false)
		if not is_cbi_apply and self:get("@global[0]", "enabled") == "1" then
			api.sys.call("(/etc/init.d/kwall restart) </dev/null >/dev/null 2>&1 &")
		end
		self.redirect_after_save = true
	end
end

local s = m:section(NamedSection, current_node_id, "nodes")
s.addremove = false
s.dynamic = false
s.description = api.get_singbox_version_alert_html()

s:tab("rules", translate("Simple Shunt"))
s:tab("pin_lists", translate("Custom Shunt Lists"))
s:tab("topology", translate("Shunt Topology"))
s:tab("params", translate("Shunt Parameters"))
local _req_spl_tab = http.formvalue("tab") or ""
local _open_lists_req = (http.formvalue("open_lists") == "1")
if _req_spl_tab == "params" then
	s.selected_tab = "params"
elseif _req_spl_tab == "topology" then
	s.selected_tab = "topology"
elseif _req_spl_tab == "pin_lists" or _open_lists_req then
	s.selected_tab = "pin_lists"
else
	s.selected_tab = "rules"
end

local o_topo = s:taboption("topology", DummyValue, "_shunt_topology_canvas", "")
o_topo.template = m:template_path("/include/shunt_topology")
o_topo.rawhtml = true
o_topo.write = function() end
o_topo.remove = function() end

local function detect_unexempted_overlay_nics()
	local function ip4_to_u32(ip)
		local a, b, c, d = tostring(ip or ""):match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
		a, b, c, d = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
		if not a or a > 255 or b > 255 or c > 255 or d > 255 then return nil end
		return ((a * 256 + b) * 256 + c) * 256 + d
	end
	local function cidr_range(cidr)
		local ip, m = tostring(cidr or ""):match("^([%d%.]+)/(%d+)$")
		local u = ip4_to_u32(ip)
		m = tonumber(m)
		if not u or not m or m < 0 or m > 32 then return nil end
		if m == 0 then return 0, 4294967295 end
		local span = 2 ^ (32 - m)
		local base = math.floor(u / span) * span
		return base, base + span - 1
	end
	local function u32_to_ip4(u)
		local d = u % 256; u = math.floor(u / 256)
		local c = u % 256; u = math.floor(u / 256)
		local b = u % 256; local a = math.floor(u / 256)
		return string.format("%d.%d.%d.%d", a, b, c, d)
	end

	local exempted = {}
	local lan_f = api.fs.access("/etc/kwall/rules/lanlist_ipv4") and "/etc/kwall/rules/lanlist_ipv4" or "/usr/share/kwall/rules/lanlist_ipv4"
	for ln in tostring(api.fs.readfile(lan_f) or ""):gmatch("[^\r\n]+") do
		local lo, hi = cidr_range(api.trim(ln))
		if lo and hi then exempted[#exempted + 1] = { lo = lo, hi = hi } end
	end

	local found = {}
	local raw_if = luci.sys.exec("ip -4 -o addr show 2>/dev/null") or ""
	for ifname, ip, mask in raw_if:gmatch("%d+:%s+([%w_%-%.]+)%s+inet%s+([%d%.]+)/(%d+)") do
		local il = ifname:lower()
		if il:find("^zt") or il:find("^tailscale") or il:find("^ts%d") or il:find("^wg")
			or il:find("^nebula") or il:find("^netbird") or il:find("^easytier") or il:find("^vnt") then
			local mnum = tonumber(mask) or 24
			if mnum == 32 then mnum = 24 end
			local lo, hi = cidr_range(ip .. "/" .. tostring(mnum))
			if lo and hi then
				local covered = false
				for _, ex in ipairs(exempted) do
					if lo >= ex.lo and hi <= ex.hi then
						covered = true
						break
					end
				end
				if not covered then
					local norm_cidr = u32_to_ip4(lo) .. "/" .. tostring(mnum)
					found[#found + 1] = { ifname = ifname, cidr = norm_cidr }
				end
			end
		end
	end
	return found
end

local o_banner = s:taboption("rules", DummyValue, "_simple_page_banner", "")
o_banner.template = m:template_path("/cbi/fullwidth_html")
o_banner.rawhtml = true
o_banner.write = function() end
o_banner.remove = function() end
o_banner.cfgvalue = function()
	local zero_guide = ""
	local page_action_sw_script = ""
	if normal_count == 0 then
		zero_guide = string.format([[
			<div id="pw_zero_node_guide" class="alert-message warning pw-inline-alert" style="margin-bottom:10px;">
				<div class="pw-alert-body"><b>%s</b>：%s</div>
				<div class="pw-alert-actions"><a class="btn cbi-button cbi-button-add" href="%s">%s →</a></div>
			</div>
		]],
		api.pcdata(translate("No proxy nodes imported yet")),
		api.pcdata(translate("Import a subscription or proxy link first so Simple Shunt rules have working outbound nodes.")),
		api.url("node_list") .. "?tab=list&open_import=1",
		api.pcdata(translate("Smart Import")))
	end
	-- Detect disappeared pinned nodes on channels or default outbound (Linker gone.go safety net)
	local gone_items = {}
	local raw_def_n = current_node.default_node or ""
	if raw_def_n ~= "" and not raw_def_n:find("^_") and not api.is_dynamic_shunt_target(raw_def_n) and not m:get(raw_def_n) then
		gone_items[#gone_items + 1] = translate("Default Outbound") .. " (" .. raw_def_n .. ")"
	end
	m:foreach("simple_shunt_rule", function(r)
		if r.enabled ~= "0" and r.node and r.node ~= "" and not r.node:find("^_") and not api.is_dynamic_shunt_target(r.node) and not m:get(r.node) then
			gone_items[#gone_items + 1] = (r.remarks or r[".name"]) .. " (" .. r.node .. ")"
		end
	end)
	if #gone_items > 0 then
		zero_guide = zero_guide .. string.format([[
			<div class="alert-message warning pw-inline-alert" style="margin-bottom:10px;">
				<div class="pw-alert-body"><b>%s</b>：%s <code>%s</code></div>
			</div>
		]],
		api.pcdata(translate("Pinned Outbound Node Disappeared")),
		api.pcdata(translate("The following shunt channel(s) reference a node removed by subscription update and have temporarily fallen back to default; please reselect a target node:")),
		api.pcdata(table.concat(gone_items, " · ")))
	end

	local is_global_this = (global_node == current_node_id)
	local is_rh = api.is_returnhome_mode()
	local pill_cls, pill_txt, desc_txt, act_html = "pw-pill-blue", "", "", ""
	if is_global_this and global_enabled then
		pill_cls = "pw-pill-green"
		pill_txt = translate("Using Simple Shunt Mode")
		desc_txt = translate("Simple Shunt is currently active. After modifying outbound nodes, rule switches, or rule order below, click 'Save & Apply' at the bottom to take effect.")
		act_html = string.format(
			[[<a class="btn cbi-button cbi-button-action" href="%s" style="margin:0 !important;">🧭 %s</a>]],
			api.url("log") .. "?type=diag&autorun=matrix",
			api.pcdata(translate("Shunt Matrix Check")))
	elseif is_global_this and not global_enabled then
		pill_cls = "pw-pill-amber"
		pill_txt = translate("Simple Shunt Stopped")
		desc_txt = translate("Simple Shunt mode is selected, but KWall main switch is currently off.")
		if normal_count > 0 then
			act_html = string.format(
				[[<button class="btn cbi-button cbi-button-apply" type="submit" name="cbi.apply" value="1" onclick="return window.pwSubmitSimpleShunt(this);">%s</button>]],
				api.pcdata(translate("Save & Start KWall")))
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
		local is_single_node_active = (global_enabled and g_sec and g_sec.protocol ~= "_shunt")
		if is_single_node_active then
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
			desc_txt = translate("Currently using:") .. " <b>" .. api.pcdata(g_name) .. "</b>. " .. translate("Click 'Save & Switch to Simple Shunt' at the bottom right to activate Simple Shunt.")
		else
			desc_txt = translate("Currently using:") .. " <b>" .. api.pcdata(g_name) .. "</b>. " .. translate("Adjust rules below if needed, then click the button at the bottom right to save all settings on this page and switch to Simple Shunt mode.")
		end
		local btn_title = (not global_enabled and normal_count > 0)
			and translate("Save & Enable Simple Shunt")
			or translate("Save & Switch to Simple Shunt")
		local sw_btn_json = api.jsonc.stringify(btn_title) or '"Save & Switch to Simple Shunt"'
		page_action_sw_script = string.format([[
			<script type="text/javascript">
				(function() {
					var BTN_LABEL = %s;
					function pwMountSwitchSimpleShuntBtn() {
						if (document.getElementById("pw_switch_simple_shunt_btn")) return;
						var pa = document.querySelector('form[name="cbi"] .cbi-page-actions') || document.querySelector('.cbi-page-actions');
						if (!pa) return;
						var pageApply = pa.querySelector('input.cbi-button-apply:not([data-pw-extra-apply]), button.cbi-button-apply:not([data-pw-extra-apply]), input[name="cbi.apply"]:not([data-pw-extra-apply]), button[name="cbi.apply"]:not([data-pw-extra-apply])');
						var isInput = !pageApply || pageApply.tagName === "INPUT";
						var btn = document.createElement(isInput ? "input" : "button");
						btn.id = "pw_switch_simple_shunt_btn";
						btn.className = "btn cbi-button cbi-button-apply";
						btn.style.whiteSpace = "nowrap";
						btn.type = "button";
						btn.setAttribute("data-pw-extra-apply", "1");
						if (isInput) {
							btn.value = BTN_LABEL;
						} else {
							btn.textContent = BTN_LABEL;
						}
						if (pageApply && pageApply.disabled) {
							btn.disabled = true;
						}
						btn.onclick = function() { return window.pwSubmitSimpleShunt(this); };
						if (pageApply && pageApply.parentNode) {
							pageApply.addEventListener("click", function() {
								if (!window._pwSwitchingSimpleShunt) {
									var hid = document.getElementById("pw_apply_simple_shunt");
									if (hid) hid.value = "0";
								}
							}, true);
							var paStyle = window.getComputedStyle ? window.getComputedStyle(pa) : null;
							var appStyle = window.getComputedStyle ? window.getComputedStyle(pageApply) : null;
							var isReversed = (paStyle && paStyle.flexDirection === "row-reverse") || (appStyle && appStyle.cssFloat === "right");
							if (isReversed) {
								pageApply.parentNode.insertBefore(btn, pageApply);
								pageApply.parentNode.insertBefore(document.createTextNode(" "), pageApply);
							} else {
								var next = pageApply.nextSibling;
								pageApply.parentNode.insertBefore(document.createTextNode(" "), next);
								pageApply.parentNode.insertBefore(btn, next);
							}
						} else {
							pa.appendChild(document.createTextNode(" "));
							pa.appendChild(btn);
						}
					}
					if (document.readyState === "loading") {
						document.addEventListener("DOMContentLoaded", pwMountSwitchSimpleShuntBtn);
					} else {
						pwMountSwitchSimpleShuntBtn();
					}
					document.addEventListener("luci-loaded", pwMountSwitchSimpleShuntBtn);
				})();
			</script>
		]], sw_btn_json)
	end

	local core_lbl = "Sing-Box"
	local core_badge = string.format(
		[[<a class="pw-pill pw-pill-slate" href="javascript:void(0)" onclick="window.pwOpenShuntParamsTab && window.pwOpenShuntParamsTab();return false;" title="%s">%s</a>]],
		api.pcdata(translate("Shunt Parameters")),
		api.pcdata(core_lbl))
	if is_rh then
		core_badge = core_badge .. " " .. string.format(
			[[<a class="pw-pill pw-pill-purple" href="%s">%s</a>]],
			api.url("settings"),
			api.pcdata(translate("Return-to-China Scenario")))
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
			api.pcdata(translate("Smart Optimal")),
			api.pcdata(def_label))
	elseif def_label ~= "" then
		out_badge = string.format(
			[[<span class="pw-pill pw-pill-slate" style="font-weight:500;">%s: <b style="margin-left:3px;">%s</b></span>]],
			api.pcdata(translate("Default Outbound")),
			api.pcdata(def_label))
	end

	local rule_badge = string.format(
		[[<span class="pw-pill pw-pill-slate" style="font-weight:500;">%s</span>]],
		api.pcdata(string.format(translate("%d / %d rules enabled"), enabled_rules, total_rules)))

	local kb_ok, kb_reason = false, ""
	if not is_rh then
		kb_ok, kb_reason = simple_util.check_kernel_bypass_safety(current_node)
		if kb_ok then
			rule_badge = rule_badge .. " " .. string.format(
				[[<span class="pw-pill pw-pill-green" style="font-weight:500;" title="%s">%s</span>]],
				api.pcdata(translate("Mainland China IPs bypass the proxy core in firewall for direct kernel forwarding and Flowtable / HWNAT / NSS acceleration")),
				api.pcdata(translate("Mainland IP Accel")))
		elseif (current_node.simple_kernel_bypass or "auto") == "auto" and tostring(kb_reason or ""):find("^l7_rule:") then
			rule_badge = rule_badge .. " " .. string.format(
				[[<span class="pw-pill pw-pill-amber" style="font-weight:500;" title="%s">%s</span>]],
				api.pcdata(translate("Auto-paused kernel bypass to keep L7 protocol inspection active:") .. " " .. tostring(kb_reason):sub(9)),
				api.pcdata(translate("Full Core Inspection")))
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
				api.pcdata(translate("AI traffic is pinned to clean non-HK/MO/CN outbounds without cross-region IP hopping")),
				api.pcdata(translate("AI Anti-Ban Sticky")))
		end
	end

	local drawer_btns = string.format(
		[[<button class="btn cbi-button cbi-button-add" type="button" onclick="window.pwOpenShuntDrawer && window.pwOpenShuntDrawer('__new__', false)">+ %s</button>]],
		api.pcdata(translate("Quick New Rule")))

	local urltest_btn = string.format(
		[[<button class="btn cbi-button cbi-button-edit" type="button" onclick="window.pwUrlTestShuntNode && window.pwUrlTestShuntNode(this)" title="%s">⚡ %s</button>]],
		api.pcdata(translate("2-Stage Funnel Check: Batch RealPing first, then 32KB silent stall check on top fastest survivors")),
		api.pcdata(translate("URL Test")))
	act_html = drawer_btns .. " " .. urltest_btn .. (act_html ~= "" and (" " .. act_html) or "")

	if normal_count == 0 then
		act_html = act_html .. string.format([[ <input class="btn cbi-button cbi-button-add" type="button" value="%s" onclick="location.href='%s'" />]],
			api.pcdata(translate("Subscribe / Import Nodes")), api.url("node_list") .. "?tab=overview")
	end

	-- 3-Stage Pipeline summary texts
	local st1_sub = (lan_mode_cur == "whitelist")
		and string.format(translate("Whitelist (%d) · %d shunt rules"), kernel_dev_count, device_rules)
		or string.format(translate("%d kernel bypass · %d shunt rules"), kernel_dev_count, device_rules)
	local st3_title = translate("Custom & Scenario Shunt Rules")
	local st3_sub = string.format(translate("%d / %d channels · Top-down match"), enabled_rules, total_rules)
	local st4_sub
	if is_rh then
		st4_sub = translate("Overseas Direct · Final") .. " → " .. (def_label ~= "" and def_label or translate("Default"))
	elseif kb_ok then
		st4_sub = translate("CN Kernel Fast-Path · Final") .. " → " .. (def_label ~= "" and def_label or translate("Default"))
	else
		st4_sub = translate("Core China Direct · Final") .. " → " .. (def_label ~= "" and def_label or translate("Default"))
	end

	local overlay_html = ""
	local unex_nics = detect_unexempted_overlay_nics()
	if #unex_nics > 0 then
		local pills = {}
		for _, nic in ipairs(unex_nics) do
			pills[#pills + 1] = string.format(
				[[<button type="button" class="btn cbi-button cbi-button-apply" style="margin:0 !important;padding:2px 10px;font-size:12px;" data-cidr="%s" onclick="window.pwAddOverlayDirect(this)">+ %s (%s) → %s</button>]],
				api.pcdata(nic.cidr),
				api.pcdata(nic.ifname),
				api.pcdata(nic.cidr),
				api.pcdata(translate("Exempt from Proxy/TUN")))
		end
		overlay_html = string.format([[
			<div id="pw_overlay_nic_tip" style="margin-bottom:8px;padding:8px 12px;border-radius:8px;border:1px solid rgba(217,119,6,0.35);background:rgba(245,158,11,0.08);display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px;font-size:12.5px;">
				<span>🔗 <b>%s</b>：%s</span>
				<span style="display:inline-flex;flex-wrap:wrap;gap:6px;">%s</span>
			</div>
			<script type="text/javascript">
				window.pwAddOverlayDirect = function(btn) {
					var cidr = btn && btn.getAttribute("data-cidr");
					if (!cidr) return;
					btn.disabled = true;
					var fd = new FormData();
					fd.append("cidr", cidr);
					fetch('%s', { method: "POST", body: fd })
						.then(function(r) { return r.json(); })
						.then(function(res) {
							if (res && res.ok) {
								btn.textContent = "✓ " + cidr + " " + %q;
								btn.className = "btn cbi-button cbi-button-neutral";
							} else {
								btn.disabled = false;
								alert((res && res.message) || "Error");
							}
						})
						.catch(function() { btn.disabled = false; });
				};
			</script>
		]],
		api.pcdata(translate("Overlay / VPN Subnet Detected")),
		api.pcdata(translate("Custom virtual NIC subnet is not yet in LAN Direct Bypass list; add it so TUN / Transparent Proxy never hijacks peer traffic")),
		table.concat(pills, " "),
		api.url("add_overlay_direct"),
		translate("Added to Direct Bypass"))
	end

	local sri_jump_prefix = string.format('<script type="text/javascript">window._pwSriBaseUrl=%s;window._pwSriJumpLbl=%s;</script>', api.jsonc.stringify(api.url("rule")) or '""', api.jsonc.stringify(translate("Rule-Set Inspector")) or '"Rule-Set Inspector"')
	local shunt_probe_cfg_json = (api.jsonc.stringify({
		shunt_id = current_node_id,
		compound_url = api.url("compound_node_check"),
		batch_url = api.url("batch_urltest"),
		t_stop = translate("Stop Test"),
		t_check = translate("Check..."),
		t_timeout = translate("Timeout"),
		t_error = translate("Error"),
		t_stalled = translate("Stalled"),
		t_healthy = translate("Healthy"),
		t_no_proxy = translate("No proxy node"),
		t_empty_pool = translate("No match · Fallback Default"),
		t_def_out = translate("Default Outbound"),
		t_wan_flap = translate("Physical WAN link flapped during probe; skipped marking nodes Stalled to prevent false positives."),
	}) or "{}"):gsub("</", "<\\/")
	local shunt_probe_script = [[<script type="text/javascript">
	(function() {
		var CFG = ]] .. shunt_probe_cfg_json .. [[;
		var _probeState = null;

		function escHtml(s) {
			return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) {
				return ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c];
			});
		}

		function readSelectVal(el) {
			if (!el) return "";
			if (el.tagName === "SELECT" && el.options && el.options.length === 1 && el.style.display === "none") {
				return String(el.options[0].value || el.value || "").trim();
			}
			return String(el.value || "").trim();
		}

		function collectLiveOverrides() {
			var ov = { rules: {} };
			var defEl = document.querySelector('select[name$=".default_node"], input[name$=".default_node"]');
			if (defEl) {
				var dv = readSelectVal(defEl);
				if (dv) ov.default_node = dv;
			}
			var tbl = document.getElementById("cbi-kwall-simple_shunt_rule");
			if (tbl) {
				tbl.querySelectorAll('tr.cbi-section-table-row[id^="cbi-kwall-"]').forEach(function(tr) {
					var rid = tr.id.replace(/^cbi-kwall-/, "");
					if (!rid) return;
					var item = {};
					var enChk = tr.querySelector('input[type="checkbox"][name$=".enabled"]');
					if (enChk) item.enabled = enChk.checked ? "1" : "0";
					var nSel = tr.querySelector('select[name$=".node"], input[name$=".node"]');
					if (nSel) item.node = readSelectVal(nSel);
					ov.rules[rid] = item;
				});
			}
			return ov;
		}

		function evaluateChannel(ch, delayMap, stallMap, nodesMeta, defEval) {
			if (!ch) return { status: "skip" };
			if (ch.kind === "direct" || ch.kind === "block" || ch.kind === "closed") {
				return { status: "skip", kind: ch.kind };
			}
			if (ch.kind === "follow_default") {
				if (!defEval || defEval.status === "skip") return { status: "skip", kind: "follow_default" };
				return {
					status: defEval.status,
					kind: "follow_default",
					bestMs: defEval.bestMs,
					pillCls: defEval.pillCls,
					rowBadge: defEval.status === "ok" ? ("✓ " + defEval.bestMs + " ms") : defEval.rowBadge,
					cardBadge: defEval.status === "ok" ? (defEval.bestMs + " ms ✓") : defEval.cardBadge,
					tip: (ch.target_label || "") + (defEval.tip ? (" → " + defEval.tip) : "")
				};
			}
			if (ch.kind === "pool" && ch.empty_pool) {
				var fbOk = defEval && defEval.status === "ok";
				return {
					status: fbOk ? "fallback" : ((defEval && defEval.status !== "skip") ? defEval.status : "warn"),
					kind: "pool",
					bestMs: defEval ? defEval.bestMs : 0,
					pillCls: fbOk ? "pw-pill-amber" : "pw-pill-red",
					rowBadge: "↪ " + CFG.t_empty_pool + (fbOk ? (" (" + defEval.bestMs + " ms)") : ""),
					cardBadge: "↪ " + CFG.t_empty_pool,
					tip: (ch.target_label || "") + ": " + CFG.t_empty_pool
				};
			}
			var ids = Array.isArray(ch.node_ids) ? ch.node_ids : [];
			if (!ids.length) {
				return {
					status: "fail",
					kind: ch.kind,
					pillCls: "pw-pill-red",
					rowBadge: "✕ " + CFG.t_no_proxy,
					cardBadge: "✕ " + CFG.t_no_proxy,
					tip: CFG.t_no_proxy
				};
			}
			var healthy = [], stalled = [], failed = [], tipLines = [];
			ids.forEach(function(nid) {
				var rmk = (nodesMeta && nodesMeta[nid] && nodesMeta[nid].remark) || nid;
				var rec = delayMap[nid];
				var ms = (rec && rec.use_time != null && String(rec.use_time).trim() !== "") ? Math.max(1, Math.round(parseFloat(rec.use_time))) : 0;
				var isStall = !!(stallMap[nid] && stallMap[nid].stalled);
				if (ms > 0 && !isStall) {
					healthy.push({ id: nid, remark: rmk, ms: ms });
					tipLines.push("✓ " + rmk + ": " + ms + " ms (32KB OK)");
				} else if (ms > 0 && isStall) {
					stalled.push({ id: nid, remark: rmk, ms: ms });
					tipLines.push("⚠ " + rmk + ": " + ms + " ms (" + CFG.t_stalled + ")");
				} else {
					var errTxt = (rec && (rec.error_label || (rec.http_code >= 400 ? ("HTTP " + rec.http_code) : ""))) || CFG.t_timeout;
					failed.push({ id: nid, remark: rmk, err: errTxt });
					tipLines.push("✕ " + rmk + ": " + errTxt);
				}
			});
			healthy.sort(function(a, b) { return a.ms - b.ms; });
			stalled.sort(function(a, b) { return a.ms - b.ms; });
			var isMulti = (ch.kind === "pool" || ids.length > 1);
			if (healthy.length > 0) {
				var best = healthy[0];
				var cntNote = isMulti ? (" (" + healthy.length + "/" + ids.length + ")") : "";
				return {
					status: "ok",
					kind: ch.kind,
					bestMs: best.ms,
					bestRemark: best.remark,
					pillCls: "pw-pill-green",
					rowBadge: "✓ " + best.ms + " ms · 32KB" + cntNote,
					cardBadge: (ch.id === "_default" ? (best.remark + " · ") : "") + best.ms + " ms · 32KB ✓" + cntNote,
					tip: tipLines.join("\n")
				};
			}
			if (stalled.length > 0) {
				var sb = stalled[0];
				return {
					status: "stalled",
					kind: ch.kind,
					bestMs: sb.ms,
					pillCls: "pw-pill-amber",
					rowBadge: "⚠ " + sb.ms + " ms · " + CFG.t_stalled,
					cardBadge: "⚠ " + sb.ms + " ms · " + CFG.t_stalled,
					tip: tipLines.join("\n")
				};
			}
			var ferr = (failed[0] && failed[0].err) || CFG.t_timeout;
			return {
				status: "fail",
				kind: ch.kind,
				pillCls: "pw-pill-red",
				rowBadge: "✕ " + ferr,
				cardBadge: "✕ " + ferr,
				tip: tipLines.join("\n")
			};
		}

		function upsertInlinePill(container, text, pillCls, tip) {
			if (!container) return;
			var pill = container.querySelector(".pw-spl-probe-pill");
			if (!text) {
				if (pill && pill.parentNode) pill.parentNode.removeChild(pill);
				return;
			}
			if (!pill) {
				pill = document.createElement("span");
				container.appendChild(pill);
			}
			pill.className = "pw-pill " + (pillCls || "pw-pill-slate") + " pw-spl-probe-pill";
			pill.style.cssText = "font-size:11px;padding:1px 7px;font-variant-numeric:tabular-nums;";
			pill.textContent = text;
			pill.title = tip || "";
		}

		function renderChannelResults(plan, delayMap, stallMap, wanFlapped) {
			var defEval = evaluateChannel(plan.default_channel, delayMap, stallMap, plan.nodes_meta, null);
			var defField = document.querySelector('#cbi-kwall-' + CFG.shunt_id + '-default_node .cbi-value-field')
				|| (document.querySelector('[name$=".default_node"]') && document.querySelector('[name$=".default_node"]').closest(".cbi-value-field"));
			if (defField) {
				upsertInlinePill(defField, defEval.status !== "skip" ? defEval.rowBadge : "", defEval.pillCls, defEval.tip);
			}

			document.querySelectorAll("#cbi-kwall-simple_shunt_rule .pw-spl-probe-pill").forEach(function(el) {
				if (el.parentNode) el.parentNode.removeChild(el);
			});

			var okCh = 0, badCh = 0, totalProxyCh = 0;
			var cardChips = [];
			if (defEval.status !== "skip") {
				totalProxyCh++;
				if (defEval.status === "ok" || defEval.status === "fallback") okCh++; else badCh++;
				cardChips.push(
					'<button type="button" class="pw-bare-btn pw-pill ' + defEval.pillCls + '" style="font-size:11.5px;cursor:pointer;font-variant-numeric:tabular-nums;" title="' + escHtml(defEval.tip || "") + '" onclick="window.pwScrollToDefaultOutbound && window.pwScrollToDefaultOutbound()">'
					+ '🛡 <b>' + escHtml(CFG.t_def_out) + '</b>: ' + escHtml(defEval.cardBadge) + '</button>'
				);
			}

			(plan.channels || []).forEach(function(ch) {
				var ev = evaluateChannel(ch, delayMap, stallMap, plan.nodes_meta, defEval);
				if (ev.status === "skip") return;
				totalProxyCh++;
				if (ev.status === "ok" || ev.status === "fallback") okCh++; else badCh++;

				var link = document.querySelector('#cbi-kwall-simple_shunt_rule a.pw-shunt-rule-link[data-rid="' + ch.id + '"]');
				if (link && link.parentNode) {
					upsertInlinePill(link.parentNode, ev.rowBadge, ev.pillCls, ev.tip);
				}
				cardChips.push(
					'<button type="button" class="pw-bare-btn pw-pill ' + ev.pillCls + '" style="font-size:11.5px;cursor:pointer;font-variant-numeric:tabular-nums;" title="' + escHtml(ev.tip || "") + '" data-rid="' + escHtml(ch.id) + '" onclick="var r=document.getElementById(\'cbi-kwall-\'+this.getAttribute(\'data-rid\'));if(r)r.scrollIntoView({behavior:\'smooth\',block:\'center\'});">'
					+ '<b>' + escHtml(ch.remarks) + '</b>: ' + escHtml(ev.cardBadge) + '</button>'
				);
			});

			var panel = document.getElementById("pw_shunt_probe_panel");
			if (panel) {
				if (cardChips.length > 0) {
					var flapNote = wanFlapped ? ('<span class="pw-pill pw-pill-amber" style="font-size:11px;">🛡 ' + escHtml(CFG.t_wan_flap) + '</span>') : '';
					panel.innerHTML = '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;flex:1 1 260px;">'
						+ cardChips.join("") + flapNote + '</div>'
						+ '<a href="javascript:void(0)" style="font-size:12px;opacity:0.65;text-decoration:none;padding:0 4px;" onclick="this.parentNode.style.display=\'none\'">✕</a>';
					panel.style.display = "flex";
				} else {
					panel.style.display = "none";
				}
			}
			return { total: totalProxyCh, ok: okCh, bad: badCh };
		}

		window.pwUrlTestShuntNode = function(btn) {
			if (!btn) return;
			if (_probeState && _probeState.running) {
				_probeState.stop = true;
				return;
			}
			if (!btn.dataset.origText) btn.dataset.origText = btn.textContent;
			var origTxt = btn.dataset.origText;
			var state = { running: true, stop: false };
			_probeState = state;
			btn.style.color = "";
			btn.textContent = CFG.t_check;

			var finish = function(suffix, color) {
				state.running = false;
				btn.textContent = suffix ? (origTxt + " · " + suffix) : origTxt;
				btn.style.color = color || "";
			};

			var fdPlan = new FormData();
			fdPlan.append("stage", "shunt_plan");
			fdPlan.append("shunt_id", CFG.shunt_id || "simpleshunt");
			try { fdPlan.append("overrides", JSON.stringify(collectLiveOverrides())); } catch (e) {}

			fetch(CFG.compound_url, { method: "POST", body: fdPlan })
				.then(function(r) { return r.json(); })
				.then(function(plan) {
					if (state.stop) { finish("", ""); return; }
					if (!plan || !plan.ok) { finish(CFG.t_error, "#dc2626"); return; }
					var ids = Array.isArray(plan.probe_ids) ? plan.probe_ids : [];
					if (ids.length === 0) {
						renderChannelResults(plan, {}, {}, false);
						finish(CFG.t_no_proxy, "#d97706");
						return;
					}
					var delayMap = {};
					var stallMap = {};
					var cursor = 0;
					var CHUNK = 18;

					var runStage2 = function() {
						if (state.stop) { finish("", ""); return; }
						var survivors = [];
						ids.forEach(function(nid) {
							var meta = plan.nodes_meta && plan.nodes_meta[nid];
							var isNorm = !meta || meta.is_normal !== false;
							var rec = delayMap[nid];
							var ms = (rec && rec.use_time != null && String(rec.use_time).trim() !== "") ? parseInt(rec.use_time, 10) : 0;
							if (isNorm && ms > 0) survivors.push({ id: nid, ms: ms });
						});
						if (!survivors.length) {
							var sum0 = renderChannelResults(plan, delayMap, stallMap, false);
							finish("✕ 0/" + sum0.total, "#dc2626");
							return;
						}
						survivors.sort(function(a, b) { return a.ms - b.ms; });
						var topTargets = survivors.slice(0, 12);
						btn.textContent = CFG.t_stop + " · 32KB (" + topTargets.length + ")...";
						var fdStall = new FormData();
						fdStall.append("stage", "stall");
						fdStall.append("top_k", String(topTargets.length));
						fdStall.append("ids", topTargets.map(function(s) { return s.id; }).join(","));
						fetch(CFG.compound_url, { method: "POST", body: fdStall })
							.then(function(r) { return r.json(); })
							.then(function(sres) {
								if (state.stop) { finish("", ""); return; }
								var flapped = !!(sres && sres.wan_flapped);
								if (!flapped && sres && sres.results) {
									stallMap = sres.results;
								}
								var sum = renderChannelResults(plan, delayMap, stallMap, flapped);
								if (sum.bad === 0 && sum.ok > 0) {
									finish("✓ " + sum.ok + "/" + sum.total, "#16a34a");
								} else if (sum.ok > 0) {
									finish("⚠ " + sum.ok + "/" + sum.total, "#d97706");
								} else {
									finish("✕ 0/" + sum.total, "#dc2626");
								}
							})
							.catch(function() {
								var sum = renderChannelResults(plan, delayMap, {}, false);
								finish((sum.bad === 0 ? "✓ " : "⚠ ") + sum.ok + "/" + sum.total, sum.bad === 0 ? "#16a34a" : "#d97706");
							});
					};

					var runNextChunk = function() {
						if (state.stop) { finish("", ""); return; }
						if (cursor >= ids.length) { runStage2(); return; }
						var chunk = ids.slice(cursor, cursor + CHUNK);
						cursor += chunk.length;
						btn.textContent = CFG.t_stop + " (" + Math.min(cursor, ids.length) + "/" + ids.length + ")";
						var fd1 = new FormData();
						fd1.append("ids", chunk.join(","));
						fetch(CFG.batch_url, { method: "POST", body: fd1 })
							.then(function(r) { return r.json(); })
							.then(function(res) {
								var rmap = (res && res.results) || {};
								Object.keys(rmap).forEach(function(k) { delayMap[k] = rmap[k]; });
								runNextChunk();
							})
							.catch(function() { runNextChunk(); });
					};
					runNextChunk();
				})
				.catch(function() { finish(CFG.t_error, "#dc2626"); });
		};
	})();
	</script>]]
	local try_trace_i18n_script = string.format(
		'<script type="text/javascript">window._pwTryTraceI18n=%s;</script>',
		(api.jsonc.stringify({
			dns_ip = translate("DNS→IP"),
			dns_ip_tip = translate("Resolve domain via local DNS to also verify 2nd-stage IP/CIDR & GeoIP-CN rules"),
			trace_btn = translate("Rule Waterfall"),
			ip_sniff_hint = translate("Bare IP target: domain/GeoSite rules only trigger at runtime when TLS SNI / HTTP Host sniffing identifies a domain."),
			resolved_lbl = translate("Resolved IP"),
			fakeip_lbl = translate("FakeIP mode active (domain rules match directly before remote DNS)"),
			indet_warn = translate("device policy rule(s) could intercept earlier depending on LAN source device (pick a device above to verify)."),
			st_matched = translate("Matched"),
			st_indet = translate("Device Needed"),
			st_miss = translate("No Match"),
			st_skip = translate("Skipped"),
		}) or "{}"):gsub("</", "<\\/")
	)
	return zero_guide .. overlay_html .. page_action_sw_script .. sri_jump_prefix .. shunt_probe_script .. try_trace_i18n_script .. string.format([[
		<input type="hidden" id="pw_apply_simple_shunt" name="pw_apply_simple_shunt" value="0" />
		<script type="text/javascript">
			window.pwSubmitSimpleShunt = function(btn) {
				var hid = document.getElementById("pw_apply_simple_shunt");
				if (hid) hid.value = "1";
				if (typeof window.pwMarkServiceReloading === "function") {
					window.pwMarkServiceReloading(6);
				}
				if (typeof window.pwClearFormDirty === "function") {
					window.pwClearFormDirty();
				}
				var pageApply = document.querySelector('.cbi-page-actions .cbi-button-apply:not([data-pw-extra-apply]), .cbi-page-actions input[name="cbi.apply"]:not([data-pw-extra-apply]), .cbi-page-actions button[name="cbi.apply"]:not([data-pw-extra-apply])');
				if (pageApply && pageApply !== btn) {
					window._pwSwitchingSimpleShunt = true;
					try { pageApply.click(); } finally { window._pwSwitchingSimpleShunt = false; }
					return false;
				}
				if (typeof cbi_submit === "function") {
					cbi_submit(btn, "cbi.apply");
					return false;
				}
				return true;
			};
			window.pwOpenShuntParamsTab = function() {
				var tabLink = document.querySelector('li[data-tab="params"] > a, #tab\\.kwall\\.%s\\.params > a');
				if (tabLink) {
					tabLink.click();
				}
			};
			window.pwScrollToShuntTable = function() {
				var tbl = document.getElementById("cbi-kwall-simple_shunt_rule");
				if (tbl) tbl.scrollIntoView({ behavior: "smooth", block: "start" });
			};
			window.pwRunShuntTry = function() {
				var inp = document.getElementById("pw_spl_try_inp");
				var box = document.getElementById("pw_spl_try_res");
				if (!inp || !box) return;
				var q = (inp.value || "").trim();
				if (!q) { inp.focus(); return; }
				document.querySelectorAll("tr.pw-try-hit-row").forEach(function(r) {
					r.classList.remove("pw-try-hit-row");
					r.style.outline = "";
				});
				var devSel = document.getElementById("pw_spl_try_dev");
				var srcVal = devSel ? (devSel.value || "") : "";
				var protoSel = document.getElementById("pw_spl_try_proto");
				var pParts = ((protoSel && protoSel.value) || "tcp:443").split(":");
				var resChk = document.getElementById("pw_spl_try_resolve");
				var wantDetail = "1";
				XHR.get('%s', {
					target: q,
					source: srcVal,
					network: pParts[0] || "tcp",
					port: pParts[1] || "443",
					detail: wantDetail,
					resolve: (resChk && resChk.checked) ? "1" : "0"
				}, function(x, res) {
					box.style.display = "inline-flex";
					var esc = function(s) { return String(s || "").replace(/[&<>"']/g, function(c) { return ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"})[c]; }); };
					if (!x || x.status !== 200 || !res || !res.ok) {
						box.innerHTML = '<span class="pw-pill pw-pill-red">' + esc((res && res.message) ? res.message : "Error") + '</span>';
						return;
					}
					var cls = res.verdict === "direct" ? "pw-pill-green" : (res.verdict === "block" ? "pw-pill-red" : "pw-pill-blue");
					var detailTxt = res.matched_detail ? (" (" + esc(res.matched_detail) + ")") : "";
					var extraLink = "";
					if (res.stage === 0) {
						extraLink = '<a href="' + esc('%s') + '" style="font-size:12px;text-decoration:underline;white-space:nowrap;">' + esc('%s') + ' →</a>';
					} else if (res.stage === 2) {
						extraLink = '<a href="' + esc('%s') + '" style="font-size:12px;text-decoration:underline;white-space:nowrap;">' + esc('%s') + ' →</a>';
					} else {
						var diagHref = '%s?type=diag&target=' + encodeURIComponent(res.target || q);
						extraLink = '<a href="' + esc(diagHref) + '" style="font-size:12px;text-decoration:underline;white-space:nowrap;">%s →</a>';
					}
					var tClean = res.target || q;
					var pinBtns = '<span style="display:inline-flex;align-items:center;gap:4px;flex-wrap:wrap;">';
					if (res.verdict !== "direct") {
						pinBtns += '<button type="button" class="pw-bare-btn pw-pill pw-pill-slate" style="cursor:pointer;font-size:11.5px;" data-t="' + esc(tClean) + '" onclick="window.pwQuickPinFromTry(this.getAttribute(\'data-t\'), \'direct\')">→ ' + esc(%s) + '</button>';
					}
					if (res.verdict !== "proxy") {
						pinBtns += '<button type="button" class="pw-bare-btn pw-pill pw-pill-slate" style="cursor:pointer;font-size:11.5px;" data-t="' + esc(tClean) + '" onclick="window.pwQuickPinFromTry(this.getAttribute(\'data-t\'), \'proxy\')">→ ' + esc(%s) + '</button>';
					}
					if (res.verdict !== "block") {
						pinBtns += '<button type="button" class="pw-bare-btn pw-pill pw-pill-slate" style="cursor:pointer;font-size:11.5px;" data-t="' + esc(tClean) + '" onclick="window.pwQuickPinFromTry(this.getAttribute(\'data-t\'), \'block\')">🚫 ' + esc(%s) + '</button>';
					}
					if (window._pwLastTryUndoToken) {
						pinBtns += '<button type="button" class="pw-bare-btn pw-pill pw-pill-amber" style="cursor:pointer;font-size:11.5px;" onclick="window.pwUndoQuickPinFromTry()">↩ ' + esc(%s) + '</button>';
					}
					pinBtns += '</span>';
					var sriLink = window._pwSriBaseUrl ? (' <a href="' + esc(window._pwSriBaseUrl + "?tab=srs_view&q=" + encodeURIComponent(tClean)) + '" style="font-size:12px;text-decoration:underline;white-space:nowrap;">📦 ' + esc(window._pwSriJumpLbl || "Rule-Set Inspector") + ' →</a>') : "";
					var TI = window._pwTryTraceI18n || {};
					var chainStr = (Array.isArray(res.outbound_chain) && res.outbound_chain.length > 0) ? res.outbound_chain.join(" ➔ ") : res.outbound;
					var sniffTag = res.sniff_protocol ? ("[" + esc(res.sniff_protocol) + "] ") : "";
					var resIpPill = "";
					if (res.resolved_ip) {
						resIpPill = ' <span class="pw-pill pw-pill-slate" style="font-size:11px;">DNS→IP: <code>' + esc(res.resolved_ip) + '</code></span>';
					} else if (res.resolved_fakeip) {
						resIpPill = ' <span class="pw-pill pw-pill-purple" style="font-size:11px;">FakeIP</span>';
					}
					var traceBtnHtml = (Array.isArray(res.rule_trace) && res.rule_trace.length > 0)
						? (' <button type="button" class="pw-bare-btn pw-pill ' + (window._pwTryTraceOpen ? 'pw-pill-blue' : 'pw-pill-slate') + '" style="cursor:pointer;font-size:11.5px;" onclick="window.pwToggleShuntTryTrace()">📋 ' + esc(TI.trace_btn || "Rule Waterfall") + ' (' + res.rule_trace.length + ')</button>')
						: "";
					box.innerHTML = '<span class="pw-pill ' + cls + '">' + sniffTag + esc(res.matched_rule) + detailTxt + ' → <b>' + esc(chainStr) + '</b></span>' + resIpPill + traceBtnHtml + pinBtns + extraLink + sriLink;
					window._pwLastTryRes = res;
					if (typeof window.pwRenderShuntTryTrace === "function") window.pwRenderShuntTryTrace();
					if (res.matched_rule_id) {
						var hitRow = document.getElementById("cbi-kwall-" + res.matched_rule_id);
						if (hitRow) {
							hitRow.classList.add("pw-try-hit-row");
							hitRow.style.outline = "2px solid var(--pw-probed-accent, #3b82f6)";
							hitRow.scrollIntoView({ behavior: "smooth", block: "center" });
							setTimeout(function() { hitRow.style.outline = ""; }, 3600);
						}
					}
				});
			};
			window._pwTryTraceOpen = false;
			window._pwLastTryRes = null;
			window.pwToggleShuntTryTrace = function() {
				window._pwTryTraceOpen = !window._pwTryTraceOpen;
				window.pwRenderShuntTryTrace();
				if (window._pwLastTryRes) {
					var inp = document.getElementById("pw_spl_try_inp");
					if (inp && inp.value && !Array.isArray(window._pwLastTryRes.rule_trace)) window.pwRunShuntTry();
				}
			};
			window.pwRenderShuntTryTrace = function() {
				var tbox = document.getElementById("pw_spl_try_trace_box");
				var res = window._pwLastTryRes;
				if (!tbox) return;
				if (!res || (!window._pwTryTraceOpen && !res.ip_only_sniff_hint && !res.indeterminate_count)) {
					tbox.style.display = "none";
					tbox.innerHTML = "";
					return;
				}
				var TI = window._pwTryTraceI18n || {};
				var esc = function(s) { return String(s || "").replace(/[&<>"']/g, function(c) { return ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"})[c]; }); };
				var notes = [];
				if (res.ip_only_sniff_hint) {
					notes.push('<div style="font-size:11.5px;padding:4px 8px;border-radius:6px;background:rgba(59,130,246,0.08);border:1px solid rgba(59,130,246,0.24);">💡 ' + esc(TI.ip_sniff_hint || "Bare IP target") + '</div>');
				}
				if (res.indeterminate_count && res.indeterminate_count > 0) {
					notes.push('<div style="font-size:11.5px;padding:4px 8px;border-radius:6px;background:rgba(245,158,11,0.10);border:1px solid rgba(245,158,11,0.32);">⚠ <b>' + res.indeterminate_count + '</b> ' + esc(TI.indet_warn || "device policy rule(s) could intercept earlier.") + '</div>');
				}
				var rowsHtml = "";
				if (window._pwTryTraceOpen && Array.isArray(res.rule_trace) && res.rule_trace.length > 0) {
					rowsHtml = '<div style="display:flex;flex-direction:column;gap:3px;max-height:210px;overflow-y:auto;padding-top:2px;">' + res.rule_trace.map(function(tr) {
						var stPill = "";
						if (tr.status === "matched") stPill = '<span class="pw-pill pw-pill-green" style="font-size:10.5px;">✓ ' + esc(TI.st_matched || "Matched") + '</span>';
						else if (tr.status === "indeterminate") stPill = '<span class="pw-pill pw-pill-amber" style="font-size:10.5px;">⚠ ' + esc(TI.st_indet || "Device Needed") + '</span>';
						else if (tr.status === "skipped") stPill = '<span class="pw-pill pw-pill-slate" style="font-size:10.5px;opacity:0.65;">· ' + esc(TI.st_skip || "Skipped") + '</span>';
						else stPill = '<span class="pw-pill pw-pill-slate" style="font-size:10.5px;">– ' + esc(TI.st_miss || "No Match") + '</span>';
						var rowStyle = (tr.status === "matched") ? "background:rgba(22,163,74,0.08);border:1px solid rgba(22,163,74,0.28);" : ((tr.status === "indeterminate") ? "background:rgba(245,158,11,0.07);border:1px solid rgba(245,158,11,0.24);" : "border:1px solid rgba(127,127,127,0.14);");
						return '<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:6px 10px;padding:4px 8px;border-radius:6px;font-size:11.5px;' + rowStyle + '">'
							+ '<div style="display:inline-flex;align-items:center;gap:6px;min-width:0;">' + stPill + '<b>' + esc(tr.title) + '</b> <span style="opacity:0.74;">→ ' + esc(tr.outbound) + '</span></div>'
							+ '<span style="opacity:0.78;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:11px;">' + esc(tr.reason) + '</span>'
							+ '</div>';
					}).join("") + '</div>';
				}
				if (!notes.length && !rowsHtml) {
					tbox.style.display = "none";
					tbox.innerHTML = "";
					return;
				}
				tbox.innerHTML = notes.join("") + rowsHtml;
				tbox.style.display = "flex";
			};
			window.pwQuickPinFromTry = function(targetVal, policy) {
				if (!targetVal || !policy) return;
				var fd = new FormData();
				fd.append("kind", "domain");
				fd.append("value", targetVal);
				fd.append("policy", policy);
				fetch('%s', { method: "POST", body: fd })
					.then(function(r) { return r.json(); })
					.then(function(res) {
						if (!res || !res.ok) {
							if (window.pwToast) window.pwToast((res && res.message) || "Error", "warn");
							return;
						}
						window._pwLastTryUndoToken = res.undo_token || "";
						if (typeof res.uci_changes_count === "number" && window.L && L.ui && L.ui.changes && typeof L.ui.changes.setIndicator === "function") {
							try { L.ui.changes.setIndicator(res.uci_changes_count); } catch (e) {}
						}
						var fastTag = (res.reload_mode === "fast_core" || res.reload_mode === "hot_switch" || res.reload_mode === "hot_kernel") ? (" · ⚡ " + %s) : "";
						if (window.pwToast) window.pwToast("✓ " + (res.summary || targetVal) + fastTag, "ok");
						if (window.pwReloadCustomListsFromServer) window.pwReloadCustomListsFromServer();
						window.pwRunShuntTry();
					});
			};
			window.pwUndoQuickPinFromTry = function() {
				var tok = window._pwLastTryUndoToken;
				if (!tok) return;
				var fd = new FormData();
				fd.append("token", tok);
				fetch('%s', { method: "POST", body: fd })
					.then(function(r) { return r.json(); })
					.then(function(res) {
						if (!res || !res.ok) {
							if (window.pwToast) window.pwToast((res && res.message) || "Error", "warn");
							return;
						}
						window._pwLastTryUndoToken = "";
						if (typeof res.uci_changes_count === "number" && window.L && L.ui && L.ui.changes && typeof L.ui.changes.setIndicator === "function") {
							try { L.ui.changes.setIndicator(res.uci_changes_count); } catch (e) {}
						}
						if (window.pwToast) window.pwToast("↩ " + (res.message || "Undone"), "ok");
						if (window.pwReloadCustomListsFromServer) window.pwReloadCustomListsFromServer();
						window.pwRunShuntTry();
					});
			};
			window.pwScrollToDefaultOutbound = function() {
				var el = document.getElementById("cbi-kwall-%s-default_node") || document.querySelector('[id$="default_node.main"]');
				if (el) el.scrollIntoView({ behavior: "smooth", block: "center" });
			};
		</script>
		<style>
			.pw-shunt-stage-grid {
				display: grid;
				grid-template-columns: repeat(3, minmax(0, 1fr));
				gap: 8px;
				padding-top: 10px;
				border-top: 1px dashed rgba(127, 127, 127, 0.24);
			}
			@media screen and (max-width: 960px) {
				.pw-shunt-stage-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
			}
			@media screen and (max-width: 560px) {
				.pw-shunt-stage-grid { grid-template-columns: 1fr; }
				.pw-spl-try-bar > select.cbi-input-select {
					flex: 1 1 calc(50%% - 6px) !important;
					min-width: 120px !important;
					max-width: 100%% !important;
				}
				.pw-spl-try-inp-grp {
					flex: 1 1 100%% !important;
					width: 100%% !important;
				}
			}
		</style>
		<div style="display:flex;flex-direction:column;gap:10px;padding:12px 15px;border-radius:9px;border:1px solid var(--pw-sub-border,rgba(128,128,128,0.22));background:var(--pw-sub-surface,rgba(128,128,128,0.05));line-height:1.55;">
			<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:10px 16px;">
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
			<div id="pw_shunt_probe_panel" style="display:none;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:6px 8px;padding-top:8px;border-top:1px dashed rgba(127,127,127,0.22);font-size:12px;"></div>
			<div class="pw-shunt-stage-grid">
				<button type="button" class="pw-bare-btn" onclick="location.href='%s'" style="text-align:left;padding:7px 10px;border-radius:7px;border:1px solid rgba(127,127,127,0.22);background:rgba(127,127,127,0.05);cursor:pointer;color:inherit;min-width:0;">
					<div style="font-size:11.5px;font-weight:700;opacity:0.75;">1. %s →</div>
					<div style="font-size:12.5px;font-weight:600;margin-top:2px;">%s</div>
				</button>
				<button type="button" class="pw-bare-btn" onclick="window.pwScrollToShuntTable && window.pwScrollToShuntTable()" style="text-align:left;padding:7px 10px;border-radius:7px;border:1px solid rgba(127,127,127,0.22);background:rgba(127,127,127,0.05);cursor:pointer;color:inherit;min-width:0;">
					<div style="font-size:11.5px;font-weight:700;opacity:0.75;">2. %s →</div>
					<div style="font-size:12.5px;font-weight:600;margin-top:2px;">%s</div>
				</button>
				<button type="button" class="pw-bare-btn" onclick="window.pwScrollToDefaultOutbound && window.pwScrollToDefaultOutbound()" title="%s" style="text-align:left;padding:7px 10px;border-radius:7px;border:1px solid rgba(127,127,127,0.22);background:rgba(127,127,127,0.05);cursor:pointer;color:inherit;min-width:0;">
					<div style="font-size:11.5px;font-weight:700;opacity:0.75;">3. %s →</div>
					<div style="font-size:12.5px;font-weight:600;margin-top:2px;display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow:hidden;white-space:normal;line-height:1.35;word-break:break-word;">%s</div>
				</button>
			</div>
			<div class="pw-spl-try-bar" style="display:flex;flex-wrap:wrap;align-items:center;gap:8px;padding-top:8px;border-top:1px dashed rgba(127,127,127,0.22);font-size:12.5px;">
				<span style="font-weight:700;white-space:nowrap;">🔎 %s:</span>
				<select id="pw_spl_try_dev" class="cbi-input-select" style="width:auto !important;max-width:205px;margin:0 !important;height:32px !important;min-height:32px !important;padding-top:2px !important;padding-bottom:2px !important;padding-left:9px !important;line-height:1.4 !important;font-size:12px;" onchange="if(document.getElementById('pw_spl_try_inp')?.value) window.pwRunShuntTry();">%s</select>
				<select id="pw_spl_try_proto" class="cbi-input-select" style="width:auto !important;max-width:165px;margin:0 !important;height:32px !important;min-height:32px !important;padding-top:2px !important;padding-bottom:2px !important;padding-left:8px !important;line-height:1.4 !important;font-size:12px;" onchange="if(document.getElementById('pw_spl_try_inp')?.value) window.pwRunShuntTry();">
					<option value="tcp:443">TCP:443 (TLS)</option>
					<option value="udp:443">UDP:443 (QUIC)</option>
					<option value="tcp:80">TCP:80 (HTTP)</option>
					<option value="udp:53">UDP:53 (DNS)</option>
					<option value="udp:3478">UDP:3478 (STUN)</option>
				</select>
				<div class="pw-spl-try-inp-grp" style="display:flex;align-items:center;gap:6px;flex:1 1 260px;min-width:0;">
					<input id="pw_spl_try_inp" class="cbi-input-text" type="text" style="flex:1 1 160px;min-width:0;max-width:390px;width:auto !important;margin:0 !important;height:32px !important;min-height:32px !important;padding:2px 10px !important;font-size:12.5px;box-sizing:border-box;" placeholder="%s" onkeydown="if(event.key==='Enter'){event.preventDefault();window.pwRunShuntTry();}" />
					<label style="display:inline-flex;align-items:center;gap:4px;font-size:11.5px;cursor:pointer;white-space:nowrap;opacity:0.88;flex-shrink:0;" id="pw_spl_try_res_lbl">
						<input type="checkbox" id="pw_spl_try_resolve" class="cbi-input-checkbox" style="margin:0;" onchange="if(document.getElementById('pw_spl_try_inp')?.value) window.pwRunShuntTry();" />
						<span id="pw_spl_try_res_txt">DNS→IP</span>
					</label>
					<button type="button" class="btn cbi-button cbi-button-action" style="margin:0 !important;height:32px !important;min-height:32px !important;padding:0 12px !important;font-size:12px;border-radius:7px !important;display:inline-flex;align-items:center;justify-content:center;white-space:nowrap;flex-shrink:0;" onclick="window.pwRunShuntTry()">%s</button>
				</div>
				<span id="pw_spl_try_res" style="display:none;align-items:center;flex-wrap:wrap;gap:6px;"></span>
			</div>
			<div id="pw_spl_try_trace_box" style="display:none;flex-direction:column;gap:5px;margin-top:7px;padding-top:7px;border-top:1px dotted rgba(127,127,127,0.22);"></div>
			<script type="text/javascript">(function(){var t=window._pwTryTraceI18n||{};var l=document.getElementById("pw_spl_try_res_lbl");var s=document.getElementById("pw_spl_try_res_txt");if(l&&t.dns_ip_tip)l.title=t.dns_ip_tip;if(s&&t.dns_ip)s.textContent=t.dns_ip;})();</script>
		</div>
	]],
	api.pcdata(current_node_id),
	api.url("shunt_dryrun"),
	api.url("devices"),
	api.pcdata(translate("Device Access Control")),
	api.url("simple_shunt") .. "?tab=pin_lists",
	api.pcdata(translate("Custom Shunt Lists")),
	api.url("log"),
	api.pcdata(translate("Live Test")),
	api.jsonc.stringify(translate("Pin Direct")) or '"Pin Direct"',
	api.jsonc.stringify(translate("Pin Proxy")) or '"Pin Proxy"',
	api.jsonc.stringify(translate("Pin Block")) or '"Pin Block"',
	api.jsonc.stringify(translate("Undo")) or '"Undo"',
	api.url("quick_pin_rule"),
	api.jsonc.stringify(translate("Fast Hot-Reloaded")) or '"Fast Hot-Reloaded"',
	api.url("undo_quick_pin"),
	api.pcdata(current_node_id),
	pill_cls, api.pcdata(pill_txt),
	core_badge, out_badge, rule_badge,
	desc_txt, act_html,
	api.url("devices"), api.pcdata(translate("Device Access Control")), api.pcdata(st1_sub),
	api.pcdata(st3_title), api.pcdata(st3_sub),
	api.pcdata(st4_sub), api.pcdata(translate("Domestic Direct & Final Fallback")), api.pcdata(st4_sub),
	api.pcdata(translate("Try a Domain / IP")),
	try_dev_opts_html,
	api.pcdata(translate("e.g. api.openai.com or bilibili.com (zero network packets)")),
	api.pcdata(translate("Check Match")))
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
		if class == Flag then
			a.cfgvalue = function(self, section)
				local v = m:get(current_node_id, self.option)
				if v ~= nil then
					return v
				end
				return self.default
			end
		else
			a.cfgvalue = function(self, section)
				return m:get(current_node_id, self.option)
			end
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

local simple_path = "/usr/lib/lua/luci/model/cbi/kwall/client/include/simple_shunt_options.lua"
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
		show_core_type = false,
	}, add_option)
end

return api.return_map(m)
