local m, s, data, add_option = ...

if not data.node or not data.node[".name"] then
	return
end

local api = m.api
local appname = api.appname
local util = require "luci.util"
local pcdata = api.pcdata
local simple_util = require "luci.kwall.util_simple_shunt"
local section_id = s.section
local current_node = data.node
local current_node_id = current_node[".name"]
local node_list = data.node_list or api.get_node_list()
local has_singbox = (data.has_singbox ~= false)

if not m._nodes_dynamiclist_com then
	local cbi = require "luci.cbi"
	local dl_com = cbi.Template(m:template_path("/cbi/nodes_dynamiclist_com"))
	dl_com.map = m
	table.insert(m.children, 1, dl_com)
	m._nodes_dynamiclist_com = true
end
if not m._nodes_listvalue_com and section_id == current_node_id then
	m._nodes_listvalue_com = true
end

local o

-- 1. Primary Controls: Mode-Adaptive Custom Direct/Proxy/Block Lists + Default Outbound, Fallback Nodes & Preproxy
local first_proxy_id = simple_util.get_first_proxy_node_id()
local default_node_fallback = first_proxy_id or "_direct"
local cur_global_node = m:get("@global[0]", "node") or ""
local is_this_active_shunt = (cur_global_node == current_node_id)
local is_service_enabled = (m:get("@global[0]", "enabled") == "1")
local is_global_running = (is_this_active_shunt and is_service_enabled)

local o_cl = s:taboption("pin_lists", DummyValue, "_custom_pin_lists_panel", "")
o_cl.template = m:template_path("/include/custom_pin_lists")
o_cl.rawhtml = true
o_cl.section_id = section_id
o_cl.is_shunt_selected = is_this_active_shunt
o_cl.is_service_enabled = is_service_enabled
o_cl.open_lists_req = (luci.http.formvalue("open_lists") == "1")
o_cl.init_editor = simple_util.inspect_pin_lists_editor(m.uci)
o_cl.write = function() end
o_cl.remove = function() end
local fo_enabled = (m:get("@global[0]", "failover_enable") == "1")
local fo_strategy = m:get("@global[0]", "failover_strategy") or "optimal"
local saved_def_node = m:get(current_node_id, "default_node")
local has_valid_saved_def = (saved_def_node and saved_def_node ~= "")
	and (saved_def_node == "_direct" or saved_def_node == "_blackhole" or m:get(saved_def_node) ~= nil)
local use_auto_def = (not has_valid_saved_def)
	or (not is_this_active_shunt and m:get(current_node_id, "default_node_auto") == "1")

local def_extra_hint = ""
if use_auto_def and first_proxy_id then
	local fp_sec = m:get(first_proxy_id)
	local fp_name = fp_sec and (api.get_node_remarks(fp_sec) or fp_sec.remarks) or first_proxy_id
	def_extra_hint = def_extra_hint .. "<br><span class='pw-text-ok' style='font-weight:600;'>" .. translate("Auto-selected primary outbound:") .. " " .. pcdata(fp_name) .. "</span>"
end
if is_this_active_shunt and fo_enabled then
	local fo_tip = (fo_strategy == "failover")
		and translate("Smart Optimal (Primary-Backup) is enabled: this node is monitored as primary, automatically failing over on outage and restoring on recovery.")
		or translate("Smart Optimal (Latency Optimal) is enabled: default outbound is automatically managed and switched to the optimal node (this selection serves as the initial baseline).")
	def_extra_hint = def_extra_hint .. string.format(
		'<br><span class="pw-text-accent" style="font-weight:600;">● %s</span> <a href="%s" style="font-weight:600;text-decoration:underline;">%s →</a>',
		pcdata(fo_tip),
		api.url("failover"),
		pcdata(translate("Open Smart Optimal")))
end

local is_returnhome = api.is_returnhome_mode()
local def_base_desc = is_returnhome
	and translate("Primary return-to-China outbound used by rules set to 'Use default outbound node' (unmatched local overseas traffic automatically goes direct).")
	or translate("Outbound for traffic not matched by any rule below, and target of 'Use default outbound node'.")
local def_node = add_option(ListValue, "default_node", translate("Default Outbound"),
	def_base_desc .. def_extra_hint)
def_node.template = m:template_path("/cbi/nodes_listvalue")
def_node.group = { "", "" }
def_node:value("_direct", translate("Direct Connection"))
def_node:value("_blackhole", translate("Blackhole (Block)"))
def_node.default = default_node_fallback
def_node.rmempty = false
def_node.forcewrite = (use_auto_def and first_proxy_id ~= nil)
def_node.cfgvalue = function(self, section)
	if not use_auto_def and has_valid_saved_def then
		return saved_def_node
	end
	return default_node_fallback
end
local orig_def_node_write = def_node.write
def_node.write = function(self, section, value)
	if not first_proxy_id and value == "_direct" and not has_valid_saved_def then
		return
	end
	if use_auto_def then
		if value == default_node_fallback and first_proxy_id ~= nil then
			m:set(current_node_id, "default_node_auto", "1")
		else
			m:del(current_node_id, "default_node_auto")
		end
	elseif value ~= saved_def_node then
		m:del(current_node_id, "default_node_auto")
	end
	return orig_def_node_write(self, section, value)
end

local fo_override_note = ""
if is_this_active_shunt and fo_enabled then
	fo_override_note = "<br><span class='pw-text-warn' style='font-size:12px;'>" .. pcdata(translate("Superseded while Global Smart Optimal manages the default outbound; per-rule fallback nodes and preproxy below remain unaffected.")) .. "</span>"
end

local def_fb = add_option(DynamicList, "default_fallback_nodes", translate("Default Fallback Nodes"),
	translate("Ordered backup nodes when the default outbound is a proxy node.") .. fo_override_note)
def_fb.template = m:template_path("/cbi/nodes_dynamiclist")
def_fb.group = {}
def_fb.rmempty = true
def_fb.cfgvalue = function(self, section)
	local val = m:get(current_node_id, self.option)
	if type(val) == "string" then
		return api.split(val, " ")
	end
	return val
end
local orig_def_fb_write = def_fb.write
def_fb.write = function(self, section, value)
	local primary = def_node:formvalue(section) or def_node:cfgvalue(section)
	local arr = type(value) == "table" and value or { value }
	local clean, seen = {}, {}
	for _, x in ipairs(arr) do
		if x and x ~= "" and x ~= primary and not seen[x] then
			seen[x] = true
			clean[#clean + 1] = x
		end
	end
	if #clean == 0 then
		return self:remove(section)
	end
	return orig_def_fb_write(self, section, clean)
end

local def_pre = add_option(ListValue, "default_proxy_tag", translate("Default Outbound Preproxy"),
	translate("Optional pre-proxy node used to dial the default outbound node (chain proxy).") .. fo_override_note)
def_pre.template = m:template_path("/cbi/nodes_listvalue")
def_pre.group = { "" }
def_pre:value("", translate("Close (Not use)"))
local orig_def_pre_write = def_pre.write
def_pre.write = function(self, section, value)
	local primary = def_node:formvalue(section) or def_node:cfgvalue(section)
	if not value or value == "" or value == primary or primary == "_direct" or primary == "_blackhole" then
		return self:remove(section)
	end
	return orig_def_pre_write(self, section, value)
end

local function add_params_divider(key, title, desc, is_first)
	local d = s:taboption("params", DummyValue, key, "")
	d.template = m:template_path("/cbi/section_divider")
	d.divider_title = title
	d.divider_desc = desc or ""
	d.is_first = is_first
	return d
end

add_params_divider("_div_spl_core", translate("Core & Traffic Takeover"), translate("Engine selection, full traffic/DNS takeover, and mainland IP kernel acceleration"), true)

o = add_option(Flag, "simple_takeover", translate("Take over all traffic & DNS"),
	translate("Recommended. Let Sing-Box handle all traffic, DNS, and Custom Rule Lists centrally without running ChinaDNS-NG. Uncheck for Hybrid Mode (fronting Simple Shunt with ChinaDNS-NG and Basic Settings routing preset)."))
o.default = "1"
o.rmempty = false

if not is_returnhome then
	o = add_option(ListValue, "simple_kernel_bypass", translate("Mainland IP Acceleration"),
		translate("Bypass the proxy core in firewall for mainland China IPs so domestic traffic forwards directly in kernel (Flowtable / HWNAT / NSS ready) with near-zero CPU overhead, and automatically keep Direct DNS fallback for unmatched domestic domains."))
	o:value("auto", translate("Smart Enable (Recommended — Auto-detect L7 rule conflicts)"))
	o:value("1", translate("Force Enable"))
	o:value("0", translate("Disable (Route all via core)"))
	o.default = "auto"
	o.rmempty = false
	o:depends("simple_takeover", "1")
	o.remove = function() end
end

if has_singbox then
	add_params_divider("_div_spl_rs", translate("Rule Set Settings"), translate("Remote rule-set mirror source and auto-refresh interval"), false)

	o = add_option(Value, "ruleset_url_base", translate("Rule Set Source"),
		translate("Source used to resolve built-in rule set identifiers from MetaCubeX/meta-rules-dat."))
	for _, b in ipairs(simple_util.RULESET_URL_BASES) do
		o:value(b.key, translate(b.label))
	end
	o.default = simple_util.DEFAULT_RULESET_BASE
	o.rmempty = false
	o.cfgvalue = function(self, section)
		local v = api.trim(tostring(m:get(current_node_id, self.option) or ""))
		return (v ~= "") and v or simple_util.DEFAULT_RULESET_BASE
	end

	o = add_option(Value, "ruleset_update_interval", translate("Rule Set Update Interval"),
		translate("Refresh interval for remote rule sets, e.g. 1d or 12h."))
	o.default = simple_util.DEFAULT_UPDATE_INTERVAL
	o.placeholder = simple_util.DEFAULT_UPDATE_INTERVAL
	o.cfgvalue = function(self, section)
		local v = api.trim(tostring(m:get(current_node_id, self.option) or ""))
		return (v ~= "") and v or simple_util.DEFAULT_UPDATE_INTERVAL
	end

	local o_rs_stat = add_option(DummyValue, "_ruleset_cache_status", translate("Rule-Set Cache Status"))
	o_rs_stat.rawhtml = true
	o_rs_stat.cfgvalue = function()
		local st = simple_util.get_ruleset_cache_status and simple_util.get_ruleset_cache_status() or {}
		local parts = {}
		if (st.singbox_db_bytes or 0) > 0 then
			local kb = string.format("%.1f KB", st.singbox_db_bytes / 1024)
			local dt = (st.singbox_db_mtime and st.singbox_db_mtime > 0) and os.date("%Y-%m-%d %H:%M", st.singbox_db_mtime) or "-"
			parts[#parts + 1] = string.format("<span class='pw-pill pw-pill-green'>Sing-Box Cache: %s (%s)</span>", kb, dt)
		else
			parts[#parts + 1] = string.format("<span class='pw-pill pw-pill-slate'>%s</span>", translate("Sing-Box cache builds automatically on first start"))
		end
		if (st.clash_converted_count or 0) > 0 then
			parts[#parts + 1] = string.format("<span class='pw-pill pw-pill-blue'>%s: %d</span>", translate("Transpiled Clash Rule-Sets"), st.clash_converted_count)
		end
		return table.concat(parts, " ")
	end
end

add_params_divider("_div_spl_probe", translate("Engine Probe & Strategy Tuning"), translate("Configure health probe intervals and automatic failback tolerance thresholds."), false)

local spl_adv_fields = {
	"health_check_interval", "failback_tolerance"
}
local spl_adv_js = '["' .. table.concat(spl_adv_fields, '","') .. '"]'

o = add_option(DummyValue, "_spl_engine_adv_collapse", translate("Advanced Engine Parameters"))
o.rawhtml = true
o.cfgvalue = function(self, section)
	local cur_hc = api.trim(tostring(m:get(current_node_id, "health_check_interval") or ""))
	local cur_ft = api.trim(tostring(m:get(current_node_id, "failback_tolerance") or ""))
	local has_custom = (cur_hc ~= "" and cur_hc ~= simple_util.DEFAULT_HEALTH_INTERVAL)
		or (cur_ft ~= "" and cur_ft ~= tostring(simple_util.DEFAULT_FAILBACK_TOLERANCE))
	return string.format([[
		<button type="button" class="btn cbi-button cbi-button-neutral pw-collapse-btn" id="pw_btn_spl_engine_adv"
			onclick='window.pwToggleCollapsible("pw_btn_spl_engine_adv", %s)'
			data-show-text="%s" data-hide-text="%s">%s ▾</button>
		<div class="cbi-value-description">%s</div>
		<script type="text/javascript">
			document.addEventListener("DOMContentLoaded", function() {
				if (window.pwInitCollapsibleGroup) {
					window.pwInitCollapsibleGroup("pw_btn_spl_engine_adv", %s, %s);
				}
			});
		</script>
	]],
	spl_adv_js,
	translate("Show Probe & Core Strategy Options"),
	translate("Hide Probe & Core Strategy Options"),
	translate("Show Probe & Core Strategy Options"),
	translate("Configure health probe intervals and automatic failback tolerance thresholds."),
	spl_adv_js,
	has_custom and "false" or "true")
end

o = add_option(Value, "health_check_interval", translate("Probe Interval"),
	translate("Interval between health checks, e.g. 3m or 180s (minimum 10s)."))
o.default = simple_util.DEFAULT_HEALTH_INTERVAL
o.placeholder = simple_util.DEFAULT_HEALTH_INTERVAL

if has_singbox then
	o = add_option(Value, "failback_tolerance", translate("Failback Tolerance (ms)"),
		translate("Default 30000 ms keeps the current healthy node in priority order without latency flapping. Lower it (e.g. 50) to automatically switch back when a faster primary recovers."))
	o.datatype = "range(1,30000)"
	o.default = tostring(simple_util.DEFAULT_FAILBACK_TOLERANCE)
	o.placeholder = tostring(simple_util.DEFAULT_FAILBACK_TOLERANCE)
end


local drawer_node_opts = {
	{ key = "_default", label = translate("Use default outbound node"), group = "" },
	{ key = "_direct", label = translate("Direct Connection"), group = "" },
	{ key = "_blackhole", label = translate("Blackhole (Block)"), group = "" },
}
if not is_returnhome then
	local dyn_grp_lbl = translate("Dynamic Auto-Optimal Pools")
	drawer_node_opts[#drawer_node_opts + 1] = { key = "_ai_sticky", label = translate("AI Clean Sticky (Auto Non-HK / Anti-Ban)"), group = dyn_grp_lbl }
	for _, dt in ipairs(api.DYNAMIC_SHUNT_TARGETS or {}) do
		drawer_node_opts[#drawer_node_opts + 1] = { key = dt.key, label = translate(dt.label), group = dyn_grp_lbl }
	end
end

local drawer_fb_opts = {}
for _, k1 in ipairs({ "normal_list", "urltest_list", "socks_list", "iface_list" }) do
	for _, v in ipairs(node_list[k1] or {}) do
		local grp = (v.group and v.group ~= "") and v.group or translate("default")
		def_node:value(v.id, v.remark)
		def_node.group[#def_node.group + 1] = grp
		if k1 ~= "iface_list" then
			def_fb:value(v.id, v.remark)
			def_fb.group[#def_fb.group + 1] = grp
			drawer_fb_opts[#drawer_fb_opts + 1] = { key = v.id, label = v.remark, group = grp }
		end
		def_pre:value(v.id, v.remark)
		def_pre.group[#def_pre.group + 1] = grp
		drawer_node_opts[#drawer_node_opts + 1] = { key = v.id, label = v.remark, group = grp }
	end
end

-- Determine return context for rule edit page
local from_query = "from=simple_shunt"
if section_id == "@global[0]" then
	from_query = "from=global"
end

local rule_count = 0
local existing_remarks = {}
m:foreach("simple_shunt_rule", function(r)
	rule_count = rule_count + 1
	if r.remarks and r.remarks ~= "" then
		existing_remarks[r.remarks] = true
	end
end)

local missing_presets = simple_util.get_missing_default_presets()

local s2 = m:section(TypedSection, "simple_shunt_rule", translate("Simple Shunt Rules"))
s2.template = "cbi/tblsection"
s2.sortable = true
s2.anonymous = true
s2.addremove = true
s2.extedit = api.url("simple_shunt_rules", "%s") .. "?" .. from_query

local desc_html = translate("Rules are matched from top to bottom (drag ⠿ to reorder). Click a rule name, Quick Edit, or Quick Add to configure rule sets, LAN devices, domains, and IPs in place.") .. [=[
	<script type="text/javascript">//<![CDATA[
	window.pwApplyShuntPresetAjax = function(url, okText) {
		fetch(url + (url.indexOf("?") >= 0 ? "&" : "?") + "ajax=1", { method: "POST" })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (res && res.ok) {
					if (window.pwToast) window.pwToast(okText || "OK", "ok");
					if (typeof window.pwBumpStateRev === "function") window.pwBumpStateRev();
					if (res.redirect && window.location.pathname.indexOf("/simple_shunt") < 0 && window.location.pathname.indexOf("/settings") < 0) {
						window.location.href = res.redirect;
					} else {
						setTimeout(function() { window.location.reload(); }, 220);
					}
				}
			})
			.catch(function() { window.location.href = url; });
	};
	//]]></script>
]=]
if rule_count == 0 then
	local preset_url = string.format("%s?%s", api.url("init_simple_shunt_presets"), from_query)
	local load_lbl = is_returnhome and translate("Load Return-to-China Presets") or translate("Load Common Rule Presets")
	local load_lbl_js = api.jsonc.stringify(load_lbl) or '""'
	desc_html = desc_html .. string.format(
		[[&nbsp;&nbsp;<input class="btn cbi-button cbi-button-apply" type="button" value="%s" onclick='window.pwApplyShuntPresetAjax(%q,%s)' />]],
		pcdata(load_lbl),
		preset_url,
		load_lbl_js
	)
elseif #missing_presets > 0 then
	local preset_url = string.format("%s?mode=missing&%s", api.url("init_simple_shunt_presets"), from_query)
	local confirm_js = api.jsonc.stringify(translate("Restore missing built-in rule presets without overwriting your existing custom rules?")) or '""'
	local complete_lbl = translate("Complete Default Presets")
	local complete_lbl_js = api.jsonc.stringify(complete_lbl) or '""'
	local cancel_lbl_js = api.jsonc.stringify(translate("Cancel")) or '""'
	local ok_lbl_js = api.jsonc.stringify(translate("Confirm")) or '""'
	desc_html = desc_html .. string.format(
		[[&nbsp;&nbsp;<input class="btn cbi-button cbi-button-edit" type="button" value="%s" onclick='if(window.pwConfirmModal){window.pwConfirmModal({title:%s,message:%s,confirmText:%s,cancelText:%s,onConfirm:function(){window.pwApplyShuntPresetAjax(%q,%s);}});}else if(window.confirm(%s)){window.pwApplyShuntPresetAjax(%q,%s);}' />]],
		pcdata(complete_lbl),
		complete_lbl_js,
		confirm_js,
		ok_lbl_js,
		cancel_lbl_js,
		preset_url,
		complete_lbl_js,
		confirm_js,
		preset_url,
		complete_lbl_js
	)
	local replace_url = string.format("%s?mode=replace_scenario&%s", api.url("init_simple_shunt_presets"), from_query)
	local replace_lbl = is_returnhome and translate("Reset to Return-to-China Presets") or translate("Reset to Outbound Presets")
	local replace_lbl_js = api.jsonc.stringify(replace_lbl) or '""'
	local replace_confirm_js = api.jsonc.stringify(translate("Replace the entire rule list with the built-in presets for the current scenario? Existing custom rules will be removed.")) or '""'
	desc_html = desc_html .. string.format(
		[[&nbsp;<input class="btn cbi-button cbi-button-reset" type="button" value="%s" onclick='if(window.pwConfirmModal){window.pwConfirmModal({title:%s,message:%s,confirmText:%s,cancelText:%s,danger:true,onConfirm:function(){window.pwApplyShuntPresetAjax(%q,%s);}});}else if(window.confirm(%s)){window.pwApplyShuntPresetAjax(%q,%s);}' />]],
		pcdata(replace_lbl),
		replace_lbl_js,
		replace_confirm_js,
		ok_lbl_js,
		cancel_lbl_js,
		replace_url,
		replace_lbl_js,
		replace_confirm_js,
		replace_url,
		replace_lbl_js
	)
end
if not is_returnhome and not simple_util.has_gaming_split_presets() then
	local game_url = string.format("%s?mode=add_gaming_split&%s", api.url("init_simple_shunt_presets"), from_query)
	local game_lbl = "🎮 " .. translate("Add Gaming Split Preset")
	local game_lbl_js = api.jsonc.stringify(game_lbl) or '""'
	local game_msg_js = api.jsonc.stringify(translate("Add two ordered shunt rules: 'Game Download CDN Direct' (Steam/Xbox/PSN domestic download CDNs & Valve download subnets at full broadband speed) above 'Game Store & Multiplayer' (routed via proxy)?")) or '""'
	local cancel_lbl_js = api.jsonc.stringify(translate("Cancel")) or '""'
	local ok_lbl_js = api.jsonc.stringify(translate("Add Preset")) or '""'
	desc_html = desc_html .. string.format(
		[[&nbsp;&nbsp;<button class="btn cbi-button cbi-button-action" type="button" style="max-width:100%%;white-space:normal;height:auto;min-height:30px;padding:4px 11px;font-size:12px;line-height:1.35;text-align:left;" onclick='if(window.pwConfirmModal){window.pwConfirmModal({title:%s,message:%s,confirmText:%s,cancelText:%s,onConfirm:function(){if(window.pwApplyShuntPresetAjax){window.pwApplyShuntPresetAjax(%q,%s);}else{fetch(%q+"&ajax=1",{method:"POST"}).then(function(){window.location.reload();});}}});}else if(confirm(%s)){location.href=%q;}'>%s</button>]],
		game_lbl_js,
		game_msg_js,
		ok_lbl_js,
		cancel_lbl_js,
		game_url,
		game_lbl_js,
		game_url,
		game_msg_js,
		game_url,
		pcdata(game_lbl)
	)
end
s2.description = desc_html

s2.create = function(self, section)
	local uid = nil
	for _ = 1, 12 do
		local r = api.gen_random_char(6)
		if r and r ~= "" and not m:get("spl_" .. r) then
			uid = "spl_" .. r
			break
		end
	end
	if not uid then
		local seq = 1
		while m:get(string.format("spl_%d_%d", os.time() % 100000, seq)) do
			seq = seq + 1
		end
		uid = string.format("spl_%d_%d", os.time() % 100000, seq)
	end

	local base_title = translate("Custom Rule")
	local idx = 1
	local default_rmk = base_title .. " " .. tostring(idx)
	while existing_remarks[default_rmk] do
		idx = idx + 1
		default_rmk = base_title .. " " .. tostring(idx)
	end

	local catchall_idx = nil
	m:foreach("simple_shunt_rule", function(r)
		local sname = r[".name"]
		if sname == "spl_proxy" or sname == "spl_rh_cn" then
			local ri = tonumber(r[".index"])
			if ri and (not catchall_idx or ri < catchall_idx) then
				catchall_idx = ri
			end
		end
	end)
	TypedSection.create(self, uid)
	m:set(uid, "enabled", "1")
	m:set(uid, "remarks", default_rmk)
	m:set(uid, "node", "_default")
	if catchall_idx then
		pcall(function() m.uci:reorder(m.config, uid, catchall_idx) end)
	end
	m.uci:save(m.config)
	luci.http.redirect(self.extedit:format(uid))
end

s2.remove = function(self, section)
	return TypedSection.remove(self, section)
end

o = s2:option(Flag, "enabled", translate("Enable"))
o.default = "1"
o.rmempty = false

o = s2:option(DummyValue, "remarks", translate("Rule"))
o.rawhtml = true
o.cfgvalue = function(self, section)
	local r = m:get(section) or {}
	local title = pcdata(r.remarks or section)
	local summary = pcdata(simple_util.summarize_rule(r))
	local edit_href = s2.extedit:format(section)
	local badges = ""
	if section == "spl_pin_block" or section == "spl_pin_direct" or section == "spl_pin_proxy" then
		badges = badges .. string.format(
			' <button type="button" class="pw-bare-btn pw-pill pw-pill-blue" style="font-size:11px;padding:1px 6px;cursor:pointer;" onclick="if(window.pwOpenPinListsTab)window.pwOpenPinListsTab()" title="%s">📝 %s</button>',
			pcdata(translate("Synced with Custom Direct / Proxy / Block Lists above — click to batch edit")),
			pcdata(translate("Synced Custom List")))
	end
	if tostring(r.warp_exit or "0") == "1" then
		badges = badges .. string.format(
			' <button type="button" class="pw-bare-btn pw-pill pw-pill-green" style="font-size:11px;padding:1px 6px;cursor:pointer;" data-rid="%s" onclick="window.pwToggleShuntRowWarp&&window.pwToggleShuntRowWarp(this.getAttribute(\'data-rid\'),this,event)" title="%s">☁ WARP</button>',
			pcdata(section),
			pcdata(translate("Wrapped with Cloudflare WARP Clean Exit. Click to toggle off.")))
	end
	if #(simple_util.to_array(r.sources)) > 0 then
		badges = badges .. string.format(
			' <span class="pw-pill pw-pill-purple" style="font-size:11px;padding:1px 6px;">%s</span>',
			pcdata(translate("Device Policy")))
	end
	if tostring(r.invert or "0") == "1" then
		badges = badges .. string.format(
			' <span class="pw-pill pw-pill-amber" style="font-size:11px;padding:1px 6px;" title="%s">! %s</span>',
			pcdata(translate("Match traffic NOT hitting the conditions above (Sing-Box only).")),
			pcdata(translate("Invert")))
	end
	if not is_returnhome and r.enabled ~= "0" and api.is_dynamic_shunt_target(r.node) then
		local cands = api.get_dynamic_shunt_candidates(r.node, r.auto_keyword, 12)
		if not cands or #cands == 0 then
			badges = badges .. string.format(
				' <span class="pw-pill pw-pill-amber" style="font-size:11px;padding:1px 6px;" title="%s">%s</span>',
				pcdata(translate("No matching nodes in current pool; automatically falls back to Default Outbound without interrupting traffic")),
				pcdata(translate("No match · Fallback Default")))
		else
			local kw_note = (r.node == "_auto_keyword" and r.auto_keyword and r.auto_keyword ~= "") and (" · " .. pcdata(r.auto_keyword)) or ""
			badges = badges .. string.format(
				' <span class="pw-pill pw-pill-blue" style="font-size:11px;padding:1px 6px;">%s%s</span>',
				pcdata(string.format(translate("%d nodes matched"), #cands)), kw_note)
		end
	end
	return string.format(
		'<div class="pw-shunt-rule-cell"><div class="pw-shunt-rule-head"><a href="%s" class="pw-shunt-rule-link" data-rid="%s" onclick="if(window.pwOpenShuntDrawer&&!event.ctrlKey&&!event.metaKey){window.pwOpenShuntDrawer(\'%s\',false);return false;}">%s</a>%s</div><div class="pw-shunt-rule-sum">%s</div></div>',
		edit_href, pcdata(section), pcdata(section), title, badges, summary
	)
end

local r_node = s2:option(ListValue, "node", translate("Node"))
r_node.template = m:template_path("/cbi/nodes_listvalue")
r_node.group = {}
local function add_row_rnode(k, lbl, grp)
	r_node:value(k, lbl)
	r_node.group[#r_node.group + 1] = grp or ""
end
add_row_rnode("", translate("Close (Not use)"), "")
add_row_rnode("_default", translate("Use default outbound node"), "")
if not is_returnhome then
	local dyn_grp_lbl = translate("Dynamic Auto-Optimal Pools")
	add_row_rnode("_ai_sticky", translate("AI Clean Sticky (Auto Non-HK / Anti-Ban)"), dyn_grp_lbl)
	for _, dt in ipairs(api.DYNAMIC_SHUNT_TARGETS or {}) do
		add_row_rnode(dt.key, translate(dt.label), dyn_grp_lbl)
	end
end
add_row_rnode("_direct", translate("Direct Connection"), "")
add_row_rnode("_blackhole", translate("Blackhole (Block)"), "")
r_node.default = "_default"
r_node.rmempty = false

local r_fb = s2:option(DynamicList, "fallback_nodes", translate("Fallback Nodes"))
r_fb.template = m:template_path("/cbi/nodes_dynamiclist")
r_fb.group = {}
r_fb.rmempty = true
r_fb.cfgvalue = function(self, section)
	local val = m:get(section, self.option)
	if type(val) == "string" then
		return api.split(val, " ")
	end
	return val
end
r_fb.write = function(self, section, value)
	local primary = r_node:formvalue(section) or m:get(section, "node")
	local arr = type(value) == "table" and value or { value }
	local clean, seen = {}, {}
	for _, x in ipairs(arr) do
		if x and x ~= "" and x ~= primary and not seen[x] then
			seen[x] = true
			clean[#clean + 1] = x
		end
	end
	if #clean == 0 then
		return self:remove(section)
	end
	return DynamicList.write(self, section, clean)
end

for _, k1 in ipairs({ "normal_list", "urltest_list", "socks_list", "iface_list" }) do
	for _, v in ipairs(node_list[k1] or {}) do
		r_node:value(v.id, v.remark)
		r_node.group[#r_node.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
		if k1 ~= "iface_list" then
			r_fb:value(v.id, v.remark)
			r_fb.group[#r_fb.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
		end
	end
end

local rule_shadow_meta = {}
m.uci:foreach(appname, s2.sectiontype, function(sec)
	local sid = sec[".name"]
	if not sid then return end
	local function norm_tokens(val, lower_it)
		local out = {}
		for _, item in ipairs(simple_util.to_array(val)) do
			for tok in tostring(item):gmatch("[^,%s]+") do
				local t = api.trim(tok)
				if t ~= "" and t:sub(1, 1) ~= "#" then
					out[#out + 1] = lower_it and t:lower() or t
				end
			end
		end
		table.sort(out)
		return out
	end
	local rs = norm_tokens(sec.rule_sets, true)
	local rsu = norm_tokens(sec.rule_set_urls, true)
	for _, u in ipairs(rsu) do rs[#rs + 1] = "url:" .. u end
	table.sort(rs)
	local doms = norm_tokens(sec.domains, true)
	local cidrs = norm_tokens(sec.ip_cidrs, true)
	local srcs = norm_tokens(sec.sources, true)
	local inb = norm_tokens(sec.inbound, true)
	local proto = norm_tokens(sec.protocol, true)
	local net = norm_tokens(sec.network, true)
	if #net == 2 and net[1] == "tcp" and net[2] == "udp" then net = {} end
	local ports = norm_tokens(sec.port, true)
	rule_shadow_meta[sid] = {
		remarks = sec.remarks or sid,
		invert = (tostring(sec.invert or "0") == "1"),
		warp_exit = (tostring(sec.warp_exit or "0") == "1"),
		proxy_tag = api.trim(sec.proxy_tag or ""),
		sources = srcs,
		inbound = inb,
		protocol = proto,
		network = net,
		ports = ports,
		targets = (function()
			local t = {}
			for _, x in ipairs(rs) do t[#t + 1] = "rs:" .. x end
			for _, x in ipairs(doms) do t[#t + 1] = "dom:" .. x end
			for _, x in ipairs(cidrs) do t[#t + 1] = "ip:" .. x end
			return t
		end)(),
		rule_sets = rs,
	}
end)

m:appendTemplate("/cbi/sortable", { sectiontype = s2.sectiontype })
m:appendTemplate("/include/simple_shunt_options", {
	node_id = current_node_id,
	section_id = section_id,
	section_type = s2.sectiontype,
	tab_name = data.tab,
	init_core_type = "sing-box",
	copy_rule_url = api.url("copy_simple_shunt_rule"),
	extedit_base = api.url("simple_shunt_rules"),
	from_query = from_query,
	is_active_shunt = is_global_running,
	block_browser_doh = (m:get("@global[0]", "block_browser_doh") == "1"),
	is_returnhome = is_returnhome,
	drawer_node_opts = drawer_node_opts,
	drawer_fb_opts = drawer_fb_opts,
	rule_shadow_meta = rule_shadow_meta,
})
