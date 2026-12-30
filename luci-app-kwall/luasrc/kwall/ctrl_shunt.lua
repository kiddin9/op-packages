-- Copyright (C) 2018-2020 L-WRT Team
-- Copyright (C) 2021-2025 xiaorouji
-- Copyright (C) 2026 Openwrt-Passwall Organization
-- Copyright (C) 2026 kiddin9

local api = require "luci.kwall.api"
local appname = api.appname
local c_config = api.c_config
local uci, uci_get, uci_set, uci_del, uci_foreach, uci_save = api.uci, api.uci_get_c, api.uci_set_c, api.uci_del_c, api.uci_foreach_c, api.uci_save_c
local fs = api.fs
local http = require "luci.http"
local util = require "luci.util"
local i18n = require "luci.i18n"
local jsonc = require "luci.jsonc"
local jsonStringify = jsonc.stringify
local jsonParse = jsonc.parse
local luci = luci or {}; luci.sys = luci.sys or require("luci.sys")
local nixio = nixio or require("nixio")

local _C = require "luci.kwall.ctrl_common"
local http_write_json, http_write_json_ok, http_write_json_error, get_node_short_remark, read_tail_text, detect_runtime_fault, probe_sub_rule_lock, ensure_normal_dns_mode, persist_uci_without_procd_reload, trigger_background_service_reload, clash_api_request, build_node_remark_map, ipv4_to_u32, ipv4_in_cidr, is_ip_in_chnroute, BUILTIN_GEOSITE_HINTS, domain_matches_suffix, domain_in_list_file, match_custom_rule_lists, match_simple_rule_for_target = _C.http_write_json, _C.http_write_json_ok, _C.http_write_json_error, _C.get_node_short_remark, _C.read_tail_text, _C.detect_runtime_fault, _C.probe_sub_rule_lock, _C.ensure_normal_dns_mode, _C.persist_uci_without_procd_reload, _C.trigger_background_service_reload, _C.clash_api_request, _C.build_node_remark_map, _C.ipv4_to_u32, _C.ipv4_in_cidr, _C.is_ip_in_chnroute, _C.BUILTIN_GEOSITE_HINTS, _C.domain_matches_suffix, _C.domain_in_list_file, _C.match_custom_rule_lists, _C.match_simple_rule_for_target

local M = {}

local function copy_simple_shunt_rule()
	local src_id = api.trim(http.formvalue("id") or "")
	local from = http.formvalue("from") or ""
	local src = http.formvalue("src") or ""
	local from_q = "from=simple_shunt"
	if from == "global" then
		from_q = "from=global"
	end

	local src_sec = (src_id ~= "") and uci_get(src_id) or nil
	if not src_sec or src_sec[".type"] ~= "simple_shunt_rule" then
		http.redirect(api.url("simple_shunt"))
		return
	end

	local uid = nil
	for _ = 1, 12 do
		local r = api.gen_random_char(6)
		if r and r ~= "" and not uci_get("spl_" .. r) then
			uid = "spl_" .. r
			break
		end
	end
	if not uid then
		local seq = 1
		while uci_get(string.format("spl_%d_%d", os.time() % 100000, seq)) do
			seq = seq + 1
		end
		uid = string.format("spl_%d_%d", os.time() % 100000, seq)
	end

	local existing_remarks = {}
	uci_foreach("simple_shunt_rule", function(r)
		if r.remarks and r.remarks ~= "" then
			existing_remarks[r.remarks] = true
		end
	end)
	local copy_lbl = i18n.translate("Duplicate Copy")
	local esc_lbl = copy_lbl:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
	local base_rmk = (src_sec.remarks or src_id):gsub("%s*%(" .. esc_lbl .. "[^%)]*%)$", "")
	local new_rmk = string.format("%s (%s)", base_rmk, copy_lbl)
	local cidx = 2
	while existing_remarks[new_rmk] do
		new_rmk = string.format("%s (%s %d)", base_rmk, copy_lbl, cidx)
		cidx = cidx + 1
	end

	uci:section(c_config, "simple_shunt_rule", uid)
	for k, v in pairs(src_sec) do
		if not k:match("^%.") and k ~= "remarks" then
			uci_set(uid, k, v)
		end
	end
	uci_set(uid, "remarks", new_rmk)

	-- Place cloned rule immediately ABOVE source rule so specialized overrides match first
	if src_sec[".index"] ~= nil then
		pcall(function()
			uci:reorder(c_config, uid, tonumber(src_sec[".index"]))
		end)
	end

	uci_save(true, true)
	http.redirect(api.url("simple_shunt_rules", uid) .. "?" .. from_q)
end

local function init_simple_shunt_presets()
	local simple_util = require "luci.kwall.util_simple_shunt"
	local mode = http.formvalue("mode") or ""
	local from = http.formvalue("from") or ""
	local src = http.formvalue("src") or ""

	if mode == "add_gaming_split" then
		simple_util.ensure_singleton_shunt()
		local existing_by_rmk = {}
		local order_ids = {}
		uci_foreach("simple_shunt_rule", function(r)
			order_ids[#order_ids + 1] = r[".name"]
			if r.remarks and r.remarks ~= "" then
				existing_by_rmk[r.remarks] = r[".name"]
			end
		end)
		local created_ids = {}
		for _, p in ipairs(simple_util.GAMING_SPLIT_PRESETS or {}) do
			local uid = (uci_get(p.id) and uci_get(p.id)[".type"] == "simple_shunt_rule" and p.id) or existing_by_rmk[p.remarks]
			if not uid then
				uid = (not uci_get(p.id)) and p.id or ("spl_" .. api.gen_random_char(6))
				uci:section(c_config, "simple_shunt_rule", uid)
				created_ids[#created_ids + 1] = uid
			end
			uci_set(uid, "enabled", "1")
			uci_set(uid, "remarks", p.remarks)
			uci_set(uid, "node", p.node or "_default")
			if p.rule_sets then uci_set(uid, "rule_sets", p.rule_sets) end
			if p.domains then uci_set(uid, "domains", p.domains) end
			if p.ip_cidrs then uci_set(uid, "ip_cidrs", p.ip_cidrs) end
		end
		-- Ensure spl_game_dl is positioned immediately after spl_direct (and strictly above spl_game_proxy & spl_proxy)
		if #created_ids > 0 then
			local new_order = {}
			local inserted = false
			local skip = {}
			for _, p in ipairs(simple_util.GAMING_SPLIT_PRESETS or {}) do
				local id = (uci_get(p.id) and p.id) or existing_by_rmk[p.remarks]
				if id then skip[id] = true end
			end
			local dl_id = (uci_get("spl_game_dl") and "spl_game_dl") or existing_by_rmk["游戏下载 CDN 直连"]
			local px_id = (uci_get("spl_game_proxy") and "spl_game_proxy") or existing_by_rmk["游戏商店与联机"]
			for _, oid in ipairs(order_ids) do
				if not skip[oid] then
					if not inserted and oid == "spl_proxy" then
						if dl_id then new_order[#new_order + 1] = dl_id end
						if px_id then new_order[#new_order + 1] = px_id end
						inserted = true
					end
					new_order[#new_order + 1] = oid
					if not inserted and oid == "spl_direct" then
						if dl_id then new_order[#new_order + 1] = dl_id end
						if px_id then new_order[#new_order + 1] = px_id end
						inserted = true
					end
				end
			end
			if not inserted then
				if dl_id then new_order[#new_order + 1] = dl_id end
				if px_id then new_order[#new_order + 1] = px_id end
			end
			local base_idx = nil
			uci_foreach("simple_shunt_rule", function(r)
				local ri = tonumber(r[".index"])
				if ri and (not base_idx or ri < base_idx) then base_idx = ri end
			end)
			base_idx = base_idx or 0
			for idx, oid in ipairs(new_order) do
				pcall(function() uci:reorder(c_config, oid, base_idx + idx - 1) end)
			end
		end
	elseif mode == "replace_scenario" then
		simple_util.sync_presets_for_scenario(api.is_returnhome_mode() and "returnhome" or "outbound", true)
	else
		local active_presets = simple_util.get_active_scenario_presets()
		local presets = (mode == "missing") and simple_util.get_missing_default_presets() or active_presets
		local existing_remarks = {}
		local pre_order = {}
		local pre_has_source = {}
		local existing_preset_sid = {}
		local preset_by_id, preset_by_rmk, preset_rank = {}, {}, {}
		for idx, p in ipairs(active_presets) do
			preset_rank[p.id] = idx
			preset_by_id[p.id] = p.id
			preset_by_rmk[p.remarks] = p.id
			if type(p.alt_remarks) == "table" then
				for _, ar in ipairs(p.alt_remarks) do preset_by_rmk[ar] = p.id end
			end
		end
		local base_idx = nil
		uci_foreach("simple_shunt_rule", function(r)
			local sid = r[".name"]
			local ri = tonumber(r[".index"])
			if ri and (not base_idx or ri < base_idx) then base_idx = ri end
			pre_order[#pre_order + 1] = sid
			if r.sources and ((type(r.sources) == "table" and #r.sources > 0) or tostring(r.sources):match("%S") ~= nil) then
				pre_has_source[sid] = true
			end
			if r.remarks and r.remarks ~= "" then
				existing_remarks[r.remarks] = true
			end
			local pid = preset_by_id[sid] or (r.remarks and preset_by_rmk[r.remarks]) or nil
			if pid and not existing_preset_sid[pid] then
				existing_preset_sid[pid] = sid
			end
		end)

		local _seq = 0
		local function alloc_uid(pref_id)
			if pref_id and pref_id ~= "" and not uci_get(pref_id) then
				return pref_id
			end
			for _ = 1, 12 do
				local r = api.gen_random_char(6)
				if r and r ~= "" and not uci_get("spl_" .. r) then
					return "spl_" .. r
				end
			end
			while true do
				_seq = _seq + 1
				local cand = string.format("spl_%d_%d", os.time() % 100000, _seq)
				if not uci_get(cand) then return cand end
			end
		end

		local added_list = {}
		for _, p in ipairs(presets) do
			local has_alt = false
			if type(p.alt_remarks) == "table" then
				for _, ar in ipairs(p.alt_remarks) do
					if existing_remarks[ar] then has_alt = true; break end
				end
			end
			if not existing_remarks[p.remarks] and not has_alt then
				local uid = alloc_uid(p.id)
				simple_util.write_preset_rule(uci, c_config, uid, p)
				existing_remarks[p.remarks] = true
				added_list[#added_list + 1] = { pid = p.id, uid = uid, rank = preset_rank[p.id] or 999 }
			end
		end

		-- Slot newly completed built-in presets into canonical priority order so rules like spl_adblock stay above spl_direct/spl_proxy
		if mode == "missing" and #pre_order > 0 and #added_list > 0 then
			local cur_order = {}
			for _, sid in ipairs(pre_order) do cur_order[#cur_order + 1] = sid end
			local sid_to_rank = {}
			for pid, sid in pairs(existing_preset_sid) do
				sid_to_rank[sid] = preset_rank[pid]
			end
			for _, item in ipairs(added_list) do
				local insert_pos = nil
				for idx, sid in ipairs(cur_order) do
					local rk = sid_to_rank[sid]
					if rk and rk > item.rank then
						insert_pos = idx
						break
					end
				end
				if not insert_pos then
					if item.pid == "spl_adblock" or item.pid == "spl_rh_lan" then
						insert_pos = 1
						while insert_pos <= #cur_order and pre_has_source[cur_order[insert_pos]] do
							insert_pos = insert_pos + 1
						end
					else
						insert_pos = #cur_order + 1
					end
				end
				table.insert(cur_order, insert_pos, item.uid)
				sid_to_rank[item.uid] = item.rank
			end
			base_idx = base_idx or 0
			for idx, oid in ipairs(cur_order) do
				pcall(function() uci:reorder(c_config, oid, base_idx + idx - 1) end)
			end
		end
	end
	uci_save(true, true)

	if from == "global" then
		http.redirect(api.url("settings"))
	else
		http.redirect(api.url("simple_shunt"))
	end
end


local function has_nonempty_uci_val(v)
	if type(v) == "table" then return #v > 0 end
	if type(v) == "string" then return v:match("%S") ~= nil end
	return false
end

local function get_shunt_rule_anchor_indices(exclude_rid)
	local first_rule_idx = nil
	local after_device_idx = nil
	local after_devdom_idx = nil
	uci_foreach("simple_shunt_rule", function(r)
		local idx = tonumber(r[".index"])
		if idx and r[".name"] ~= exclude_rid then
			if not first_rule_idx or idx < first_rule_idx then
				first_rule_idx = idx
			end
			if has_nonempty_uci_val(r.sources) then
				if not after_device_idx or (idx + 1) > after_device_idx then
					after_device_idx = idx + 1
				end
				local has_dst = has_nonempty_uci_val(r.domains) or has_nonempty_uci_val(r.ip_cidrs) or has_nonempty_uci_val(r.rule_sets)
				if has_dst and (not after_devdom_idx or (idx + 1) > after_devdom_idx) then
					after_devdom_idx = idx + 1
				end
			end
		end
	end)
	return first_rule_idx, (after_device_idx or first_rule_idx), (after_devdom_idx or first_rule_idx)
end

local function ensure_vps_firewall_bypass(nid)
	if not nid or nid == "" or nid:find("^_") then return end
	if api.get_cache_var("NFT_READY") ~= "1" then return end
	local nhost = uci_get(nid, "address") or ""
	local ndhost = uci_get(nid, "download_address") or ""
	if nhost ~= "" or ndhost ~= "" then
		local cmd = string.format(
			"(/usr/share/kwall/nftables.sh filter_vps_addr %s %s) </dev/null >/dev/null 2>&1 &",
			nhost ~= "" and util.shellquote(nhost) or "",
			ndhost ~= "" and util.shellquote(ndhost) or ""
		)
		luci.sys.call(cmd)
	end
end

local function live_switch_data()
	local simple_util = require "luci.kwall.util_simple_shunt"
	local g_enabled = (uci_get("@global[0]", "enabled") == "1")
	local default_acl_on = (api.get_cache_var("ENABLED_DEFAULT_ACL") == "1")
	local fo_active = default_acl_on and (api.get_cache_var("FAILOVER_ACTIVE") == "1")
	local fo_target = fo_active and (api.get_cache_var("FAILOVER_TARGET") or "") or ""
	local cfg_node = uci_get("@global[0]", "node") or ""
	local run_node = default_acl_on and (api.get_cache_var("ACL_GLOBAL_node") or cfg_node) or cfg_node
	if run_node == "socks_failover" or (fo_active and fo_target == "global") then
		run_node = api.get_cache_var("socks_failover") or api.get_cache_var("FAILOVER_MAIN_NODE") or cfg_node
	end
	local shunt_id = simple_util.ensure_singleton_shunt()
	local shunt_sec = (shunt_id and uci_get(shunt_id)) or {}
	local is_shunt = (cfg_node ~= "" and uci_get(cfg_node, "protocol") == "_shunt")
	local is_rh = api.is_returnhome_mode()
	local rtt_map = api.read_smart_rtt_map("socks_failover")

	local clash_port = default_acl_on and api.get_cache_var("CLASH_API_PORT") or nil
	local proxies_data = (g_enabled and clash_port and clash_port ~= "") and clash_api_request("GET", "/proxies") or nil
	local proxies_map = (proxies_data and type(proxies_data.proxies) == "table") and proxies_data.proxies or nil

	local nodes = {}
	for _, v in ipairs(api.get_valid_nodes()) do
		if v.node_type == "normal" then
			local rec = rtt_map[v.id]
			nodes[#nodes + 1] = {
				id = v.id,
				remark = v.remarks or v.remark or v.id,
				full_remark = v.remark or v.remarks or v.id,
				group = (v.group and v.group ~= "") and v.group or i18n.translate("default"),
				type = v.type or "",
				protocol = v.protocol or "",
				rtt = (rec and rec.stage ~= "fail" and tonumber(rec.rtt)) or 0,
				timed_out = (rec and rec.stage == "fail") and true or false,
			}
		end
	end

	local pools = {}
	if not is_rh then
		local ai_cands = api.get_ai_sticky_candidates(8)
		local ai_now = proxies_map and proxies_map["spl-ai-sticky"] and proxies_map["spl-ai-sticky"].now or nil
		pools[#pools + 1] = {
			key = "_ai_sticky",
			label = i18n.translate("AI Anti-Ban Sticky"),
			count = #ai_cands,
			now = ai_now,
		}
		for _, dt in ipairs(api.DYNAMIC_SHUNT_TARGETS or {}) do
			if dt.key ~= "_auto_keyword" then
				local cands = api.get_dynamic_shunt_candidates(dt.key, nil, 12)
				local ptag = "spl-" .. dt.key:gsub("^_", ""):gsub("_", "-")
				pools[#pools + 1] = {
					key = dt.key,
					label = i18n.translate(dt.label),
					count = #cands,
					now = proxies_map and proxies_map[ptag] and proxies_map[ptag].now or nil,
				}
			end
		end
	end

	local urltest_groups = {}
	uci_foreach("nodes", function(nd)
		if nd.protocol == "_urltest" then
			local gid = nd[".name"]
			local is_fb = api.is_singbox_extended() and (nd.urltest_group_type == "fallback")
			local otag = (is_fb and "fallback-" or "urltest-") .. gid
			local pobj = proxies_map and proxies_map[otag] or nil
			local in_obj = proxies_map and proxies_map["ut-auto-" .. gid] or nil
			local now_txt = pobj and pobj.now or ""
			local pinned = (pobj and tostring(pobj.type or ""):lower() == "selector" and now_txt ~= "" and now_txt ~= ("ut-auto-" .. gid)) or false
			if now_txt == ("ut-auto-" .. gid) and in_obj then now_txt = in_obj.now or now_txt end
			local raw_members = (nd.node_add_mode == "batch" and api.get_batch_nodes) and api.get_batch_nodes(nd)
				or (type(nd.urltest_node) == "table" and nd.urltest_node or {})
			local member_cnt = (type(raw_members) == "table" and #raw_members > 0) and #raw_members
				or ((in_obj and type(in_obj.all) == "table") and #in_obj.all or 0)
			local now_id = now_txt
			if type(now_id) == "string" and now_id ~= "" then
				now_id = now_id:match("^ut%-[^-]+%-(.+)$") or now_id:match("^spl%-(.+)$") or now_id:match("^kwl%-live%-(.+)$") or now_id
			end
			local act_rmk = (now_id and now_id ~= "") and (get_node_short_remark(now_id) or now_id) or "-"
			urltest_groups[#urltest_groups + 1] = {
				id = gid,
				remarks = nd.remarks or gid,
				strategy = is_fb and "fallback" or "urltest",
				priority_filter = nd.urltest_priority_filter or "",
				pinned = pinned,
				is_pinned = pinned,
				count = member_cnt,
				now = now_txt,
				active_id = now_id or "",
				active_remark = act_rmk,
			}
		end
	end)

	local function classify_shunt_append_compat(r)
		if tostring(r.invert or "0") == "1" then
			return false, i18n.translate("Inverted rule")
		end
		if #simple_util.to_array(r.sources) > 0 then
			return false, i18n.translate("Device-scoped")
		end
		if api.trim(tostring(r.port or "")) ~= "" then
			return false, i18n.translate("Port-restricted")
		end
		if #simple_util.to_array(r.protocol) > 0 then
			return false, i18n.translate("Protocol-restricted")
		end
		return true, ""
	end

	local rules = {}
	uci_foreach("simple_shunt_rule", function(r)
		if r.enabled ~= "0" then
			local rid = r[".name"]
			local sel_p = proxies_map and proxies_map["kwl-rule-" .. rid] or nil
			local app_ok, incomp_why = classify_shunt_append_compat(r)
			rules[#rules + 1] = {
				id = rid,
				priority_idx = #rules + 1,
				remarks = r.remarks or rid,
				node = r.node or "_default",
				auto_keyword = r.auto_keyword or "",
				warp_exit = (r.warp_exit == "1"),
				summary = simple_util.summarize_rule(r),
				hot_ready = (sel_p ~= nil),
				live_now = sel_p and sel_p.now or nil,
				append_ok = app_ok,
				incompatible_reason = incomp_why,
			}
		end
	end)

	local eff_def = simple_util.get_effective_default_node(shunt_sec)
	if is_shunt and fo_active and (fo_target == "shunt" or api.get_cache_var("FAILOVER_SHUNT_NODE") == shunt_id) then
		eff_def = api.get_cache_var("socks_failover") or eff_def
	end
	http_write_json({
		ok = true,
		enabled = g_enabled,
		running = default_acl_on,
		is_returnhome = is_rh,
		global_node = cfg_node,
		run_node = run_node,
		shunt_id = shunt_id,
		is_shunt = is_shunt,
		shunt_default_node = eff_def,
		failover_enable = (uci_get("@global[0]", "failover_enable") == "1"),
		failover_active = fo_active,
		clash_api_ready = (proxies_map ~= nil),
		warp_clean_exit = (uci_get("@global[0]", "warp_clean_exit") == "1"),
		warp_supported = api.is_singbox_extended() and ((api.get_singbox_tags() or ""):find("with_wireguard", 1, true) ~= nil),
		urltest_groups = urltest_groups,
		pools = pools,
		rules = rules,
		nodes = nodes,
	})
end

local function resolve_clash_target_tag(scope, target)
	if not target or target == "" then return nil end
	if scope == "global" then
		if target:find("^_") then return nil end
		return "kwl-live-" .. target
	end
	if target == "_default" then
		return "kwl-spl-def"
	elseif target == "_ai_sticky" then
		return "spl-ai-sticky"
	elseif target:find("^_auto_") and target ~= "_auto_keyword" then
		return "spl-" .. target:gsub("^_", ""):gsub("_", "-")
	elseif not target:find("^_") then
		return "spl-" .. target
	end
	return nil
end

local function format_active_status_label()
	local default_acl_on = (api.get_cache_var("ENABLED_DEFAULT_ACL") == "1")
	local fo_active = default_acl_on and (api.get_cache_var("FAILOVER_ACTIVE") == "1")
	local fo_target = fo_active and (api.get_cache_var("FAILOVER_TARGET") or "") or ""
	local g_node = uci_get("@global[0]", "node") or ""
	if g_node == "" then return i18n.translate("Not Set"), false end
	local nsec = uci_get(g_node)
	if not nsec then return g_node, false end
	if nsec.protocol == "_shunt" then
		local simple_util = require "luci.kwall.util_simple_shunt"
		local eff_def = simple_util.get_effective_default_node(nsec)
		if fo_active and (fo_target == "shunt" or api.get_cache_var("FAILOVER_SHUNT_NODE") == g_node) then
			eff_def = api.get_cache_var("socks_failover") or eff_def
		end
		local sub_lbl = ""
		if eff_def == "_direct" then
			sub_lbl = i18n.translate("Direct Connection")
		elseif eff_def == "_blackhole" then
			sub_lbl = i18n.translate("Blackhole (Block)")
		elseif eff_def and eff_def ~= "" then
			sub_lbl = get_node_short_remark(eff_def) or eff_def
		end
		return i18n.translate("Simple Shunt") .. (sub_lbl ~= "" and (" → " .. sub_lbl) or ""), true
	end
	if fo_active and fo_target == "global" then
		local fo_act = api.get_cache_var("socks_failover") or g_node
		return i18n.translate("Smart Optimal") .. " → " .. (get_node_short_remark(fo_act) or fo_act), false
	end
	return get_node_short_remark(g_node) or g_node, false
end

local function sync_runtime_singbox_selector_default(selector_tag, desired_tag)
	if not selector_tag or selector_tag == "" or not desired_tag or desired_tag == "" then
		return false
	end
	local cfg_path = api.TMP_PATH .. "/acl/default/global.json"
	if not fs.access(cfg_path) then
		return false
	end
	local raw = fs.readfile(cfg_path)
	if not raw or raw == "" then
		return false
	end
	local parsed = jsonParse(raw)
	if type(parsed) ~= "table" or type(parsed.outbounds) ~= "table" then
		return false
	end
	local updated = false
	for _, ob in ipairs(parsed.outbounds) do
		if type(ob) == "table" and ob.type == "selector" and ob.tag == selector_tag then
			if ob.default ~= desired_tag then
				ob.default = desired_tag
				updated = true
			end
			break
		end
	end
	if updated then
		local serialized = api.json_stringify(parsed, 1)
		if serialized and serialized ~= "" then
			local tmp_cfg = cfg_path .. ".tmp." .. tostring(nixio.getpid and nixio.getpid() or os.time())
			fs.writefile(tmp_cfg, serialized)
			os.rename(tmp_cfg, cfg_path)
		end
	end
	return updated
end

local function format_special_target_remark(target)
	if target == "" then
		return i18n.translate("Close (Not use)")
	elseif target == "_direct" then
		return i18n.translate("Direct Connection")
	elseif target == "_blackhole" then
		return i18n.translate("Blackhole (Block)")
	elseif target == "_default" then
		return i18n.translate("Use default outbound node")
	elseif target == "_ai_sticky" then
		return i18n.translate("AI Anti-Ban Sticky")
	end
	for _, dt in ipairs(api.DYNAMIC_SHUNT_TARGETS or {}) do
		if dt.key == target then
			return i18n.translate(dt.label)
		end
	end
	return get_node_short_remark(target) or target
end

local function live_switch_outbound()
	pcall(api.remove, api.TMP_PATH .. "/unlock_cache.json")
	local scope = api.trim(http.formvalue("scope") or "global")
	if scope == "default" then scope = "shunt_default"
	elseif scope == "rule" then scope = "shunt_rule" end
	local target = api.trim(http.formvalue("target") or "")
	local rule_id = api.trim(http.formvalue("rule_id") or "")

	if target == "" then
		http_write_json({ ok = false, message = "Missing target" })
		return
	end

	local allowed_special = {
		_direct = true,
		_blackhole = true,
		_default = true,
		_ai_sticky = true,
		_auto_hk = true,
		_auto_tw = true,
		_auto_sg = true,
		_auto_jp = true,
		_auto_us = true,
		_auto_kr = true,
		_auto_keyword = true,
	}
	if not allowed_special[target] and not uci_get(target) then
		http_write_json({ ok = false, message = "Invalid target outbound" })
		return
	end

	local simple_util = require "luci.kwall.util_simple_shunt"
	local g_enabled = (uci_get("@global[0]", "enabled") == "1")
	local default_acl_on = (api.get_cache_var("ENABLED_DEFAULT_ACL") == "1")
	local shunt_id = simple_util.ensure_singleton_shunt()
	local prev_val = ""
	local selector_tag = nil

	if scope == "global" then
		if allowed_special[target] then
			http_write_json({ ok = false, message = "Global node requires a concrete node or Simple Shunt" })
			return
		end
		prev_val = uci_get("@global[0]", "node") or ""
		local t_proto = uci_get(target, "protocol") or ""
		if t_proto == "_shunt" then
			local cur_def = uci_get(target, "default_node")
			if not cur_def or cur_def == "" or (cur_def ~= "_direct" and cur_def ~= "_blackhole" and not uci_get(cur_def)) then
				local pref_def = simple_util.get_first_proxy_node_id()
				if pref_def then
					uci_set(target, "default_node", pref_def)
					uci_set(target, "default_node_auto", "1")
				end
			end
			if uci_get("@global[0]", "dns_mode") ~= "sing-box" then
				uci_set("@global[0]", "dns_mode", "sing-box")
			end
			uci_set("@global[0]", "node", target)
		else
			uci_set("@global[0]", "node", target)
			ensure_normal_dns_mode()
		end
		local prev_is_shunt = (prev_val ~= "" and uci_get(prev_val, "protocol") == "_shunt")
		if not prev_is_shunt and t_proto ~= "_shunt" then
			selector_tag = "kwl-live"
		end
	elseif scope == "shunt_default" then
		if target == "_default" or target:find("^_auto_") or target == "_ai_sticky" then
			http_write_json({ ok = false, message = "Default outbound requires a concrete proxy node, Direct, or Block" })
			return
		end
		prev_val = simple_util.get_effective_default_node(uci_get(shunt_id) or {})
		uci_set(shunt_id, "default_node", target)
		uci_del(shunt_id, "default_node_auto")
		if prev_val ~= "_direct" and prev_val ~= "_blackhole" and target ~= "_direct" and target ~= "_blackhole" then
			selector_tag = "kwl-spl-def"
		end
	elseif scope == "shunt_rule" then
		local rsec = (rule_id ~= "" and rule_id:match("^[%w_%-]+$")) and uci_get(rule_id) or nil
		if not rsec or rsec[".type"] ~= "simple_shunt_rule" then
			http_write_json({ ok = false, message = "Rule not found" })
			return
		end
		prev_val = rsec.node or ""
		uci_set(rule_id, "node", target)
		if rsec.enabled ~= "0"
			and prev_val ~= "" and prev_val ~= "_direct" and prev_val ~= "_blackhole"
			and target ~= "_direct" and target ~= "_blackhole" then
			selector_tag = "kwl-rule-" .. rule_id
		end
	else
		http_write_json({ ok = false, message = "Invalid scope" })
		return
	end

	-- Smart Optimal integration when switching global or shunt_default
	local fo_active = default_acl_on and (api.get_cache_var("FAILOVER_ACTIVE") == "1")
	local fo_target = fo_active and (api.get_cache_var("FAILOVER_TARGET") or "") or ""
	if g_enabled and default_acl_on and fo_active and not target:find("^_") and uci_get(target, "protocol") ~= "_shunt" then
		if (scope == "global" and fo_target == "global") or (scope == "shunt_default" and fo_target == "shunt") then
			local rem_changes = persist_uci_without_procd_reload()
			pcall(api.sync_hot_reload_snapshot_target, scope, target, rule_id)
			api.set_cache_var("socks_failover", target)
			api.set_cache_var("FAILOVER_MAIN_NODE", target)
			if scope == "global" and api.get_cache_var("ACL_GLOBAL_node") ~= "socks_failover" then
				api.set_cache_var("ACL_GLOBAL_node", target)
			end
			ensure_vps_firewall_bypass(target)
			local cmd = string.format(
				"( NO_REC_PROCESS=1 /usr/share/kwall/app.sh socks_node_switch flag=socks_failover new_node=%s manual=1 ) </dev/null >/dev/null 2>&1 &",
				util.shellquote(target)
			)
			luci.sys.call(cmd)
			local lbl, is_sh = format_active_status_label()
			http_write_json({
				ok = true,
				mode = "hot",
				target = target,
				target_remark = format_special_target_remark(target),
				node_label = lbl,
				is_shunt = is_sh,
				uci_changes_count = rem_changes,
			})
			return
		end
	end

	-- Attempt zero-reload Clash API hot-switch
	if g_enabled and default_acl_on and selector_tag then
		local desired_tag = resolve_clash_target_tag(scope, target)
		if desired_tag then
			local pinfo = clash_api_request("GET", "/proxies/" .. selector_tag)
			local has_cand = false
			if pinfo and type(pinfo.all) == "table" then
				for _, item in ipairs(pinfo.all) do
					if item == desired_tag or item:sub(1, #desired_tag + 1) == (desired_tag .. ":") then
						desired_tag = item
						has_cand = true
						break
					end
				end
			end
			if has_cand then
				ensure_vps_firewall_bypass(target)
				local _, put_code = clash_api_request("PUT", "/proxies/" .. selector_tag, { name = desired_tag })
				if put_code == 200 or put_code == 204 then
					pcall(clash_api_request, "POST", "/cache/dns/flush")
					pcall(clash_api_request, "POST", "/cache/fakeip/flush")
					local rem_changes = persist_uci_without_procd_reload()
					pcall(api.sync_hot_reload_snapshot_target, scope, target, rule_id)
					pcall(api.record_reload_telemetry, "hot_switch")
					pcall(sync_runtime_singbox_selector_default, selector_tag, desired_tag)
					if scope == "global" then
						api.set_cache_var("ACL_GLOBAL_node", target)
					end
					local want_drain = (api.trim(http.formvalue("drain") or "1") ~= "0")
					local drained_cnt = 0
					if want_drain then
						local cdata = clash_api_request("GET", "/connections")
						if cdata and type(cdata.connections) == "table" then
							local matched_ids = {}
							for _, conn in ipairs(cdata.connections) do
								if conn.id and type(conn.chains) == "table" then
									for _, ch in ipairs(conn.chains) do
										if ch == selector_tag then
											matched_ids[#matched_ids + 1] = tostring(conn.id)
											break
										end
									end
								end
							end
							if #matched_ids > 0 and type(api.clash_api_batch_delete_connections) == "function" then
								drained_cnt = api.clash_api_batch_delete_connections(matched_ids)
							end
						end
					end
					local lbl, is_sh = format_active_status_label()
					http_write_json({
						ok = true,
						mode = "hot",
						target = target,
						target_remark = format_special_target_remark(target),
						node_label = lbl,
						is_shunt = is_sh,
						uci_changes_count = rem_changes,
						drained_connections = drained_cnt,
					})
					return
				end
			end
		end
	end

	-- Fallback: topology changed or non-Clash-API core -> commit & async background reload (Tier 2 fast_core or Tier 3 full_reload)
	local rem_changes = persist_uci_without_procd_reload()
	local reload_mode = api.classify_pending_reload_mode(uci)
	local reloaded = trigger_background_service_reload()
	local lbl, is_sh = format_active_status_label()
	http_write_json({
		ok = true,
		mode = (reloaded and reload_mode == "fast_core") and "fast_core" or (reloaded and "reload" or "saved"),
		reload_mode = reloaded and reload_mode or "saved",
		target = target,
		target_remark = format_special_target_remark(target),
		node_label = lbl,
		is_shunt = is_sh,
		uci_changes_count = rem_changes,
	})
end

local function normalize_lan_source_token(raw)
	local s = api.normalize_net_token(raw, "nospace")
	if s == "" then return nil end
	-- Also tolerate hyphen-separated MACs (AA-BB-CC-DD-EE-FF -> AA:BB:CC:DD:EE:FF)
	if s:match("^%x%x%-%x%x%-%x%x%-%x%x%-%x%x%-%x%x$") then
		s = s:gsub("%-", ":")
	end
	if api.datatypes.macaddr(s) then
		return s:upper(), "mac"
	elseif api.datatypes.ip4addr(s) or api.datatypes.ipmask4(s) or api.iprange(s) then
		return s, "ip4"
	elseif api.datatypes.ip6addr(s) or api.datatypes.ipmask6(s) then
		return s:lower(), "ip6"
	end
	return nil
end

local function make_dev_sec_suffix(tok)
	local clean_tok = tostring(tok or ""):gsub("[^%w]", ""):lower()
	if #clean_tok <= 16 and clean_tok ~= "" then
		return clean_tok
	end
	return clean_tok:sub(1, 10) .. "_" .. (api.md5_string(tostring(tok):lower()) or ""):sub(1, 6)
end

local function clean_port_list_spec(raw, fallback)
	local v = api.normalize_net_token(raw, "ports")
	if v == "" or v == "disable" then return "disable" end
	for part in v:gmatch("[^,]+") do
		local p1, p2 = part:match("^(%d+):(%d+)$")
		if p1 and p2 then
			local n1, n2 = tonumber(p1), tonumber(p2)
			if not (n1 and n2 and n1 >= 1 and n2 <= 65535 and n1 <= n2) then return fallback or "80,443" end
		elseif part:match("^%d+$") then
			local n = tonumber(part)
			if not (n and n >= 1 and n <= 65535) then return fallback or "80,443" end
		else
			return fallback or "80,443"
		end
	end
	return v
end

local function hot_reload_kernel_lan_acl(only_kernel)
	if api.get_cache_var("ENABLED_DEFAULT_ACL") == "1" and api.get_cache_var("NFT_READY") == "1" then
		local rc = luci.sys.call("/usr/share/kwall/nftables.sh reload_lan_acl >/dev/null 2>&1")
		if rc == 0 then
			pcall(api.sync_hot_reload_firewall_snapshot, only_kernel ~= false)
		end
		return (rc == 0)
	end
	return false
end

local function reconcile_kernel_acl_for_shunt_sources(src_tokens, dev_hint_map)
	local lan_mode = uci_get("@global[0]", "lan_access_mode") or "default"
	local changed = false
	for _, raw_tok in ipairs(src_tokens or {}) do
		local norm = normalize_lan_source_token(raw_tok)
		local cands = {}
		if norm then cands[#cands + 1] = norm end
		local d = dev_hint_map and (dev_hint_map[raw_tok:lower()] or dev_hint_map[raw_tok:upper()])
		if d then
			if d.mac and d.mac ~= "" then cands[#cands + 1] = d.mac:upper() end
			if d.ip and d.ip ~= "" then cands[#cands + 1] = d.ip end
		end
		local matched_wl = false
		uci_foreach("lan_acl", function(a)
			local asrc = tostring(a.source or "")
			for _, c in ipairs(cands) do
				if asrc:lower() == c:lower() then
					if a.policy == "bypass" and a.enabled ~= "0" then
						uci_del(a[".name"])
						changed = true
					elseif (a.policy == "whitelist" or a.policy == "port_exempt" or a.policy == "game_mode" or a.game_mode == "1") and a.enabled ~= "0" then
						matched_wl = true
					end
				end
			end
		end)
		if lan_mode == "whitelist" and not matched_wl then
			local bind_src = (d and d.mac and d.mac ~= "" and d.mac:upper()) or norm
			if bind_src then
				local kid = "lacl_" .. make_dev_sec_suffix(bind_src)
				if not uci_get(kid) then uci:section(c_config, "lan_acl", kid) end
				uci_set(kid, "enabled", "1")
				uci_set(kid, "source", bind_src)
				uci_set(kid, "policy", "whitelist")
				if d and d.name and d.name ~= "" then uci_set(kid, "remarks", d.name) end
				changed = true
			end
		end
	end
	return changed
end

local function lan_devices_list()
	local simple_util = require "luci.kwall.util_simple_shunt"
	local live_list, by_mac, by_ip = api.get_lan_devices()
	live_list = live_list or {}
	by_mac = by_mac or {}
	by_ip = by_ip or {}

	local lan_mode = uci_get("@global[0]", "lan_access_mode") or "default"
	local has_shunt_core = api.finded_com("sing-box") and true or false
	local g_node = uci_get("@global[0]", "node") or ""
	local global_enabled = (uci_get("@global[0]", "enabled") == "1")
	local is_shunt_active = global_enabled and (g_node ~= "" and uci_get(g_node, "protocol") == "_shunt")
	local is_rh = api.is_returnhome_mode()

	local node_label_map = {
		_default = i18n.translate("Use default outbound node"),
		_direct = i18n.translate("Direct Connection"),
		_blackhole = i18n.translate("Blackhole (Block)"),
		_ai_sticky = i18n.translate("AI Clean Sticky (Auto Non-HK / Anti-Ban)"),
	}
	for _, dt in ipairs(api.DYNAMIC_SHUNT_TARGETS or {}) do
		node_label_map[dt.key] = i18n.translate(dt.label)
	end

	local node_options = {
		{ key = "_direct", label = i18n.translate("Direct Connection"), group = "" },
		{ key = "_blackhole", label = i18n.translate("Blackhole (Block)"), group = "" },
	}
	if not is_rh then
		local dyn_grp = i18n.translate("Dynamic Auto-Optimal Pools")
		node_options[#node_options + 1] = { key = "_ai_sticky", label = node_label_map._ai_sticky, group = dyn_grp }
		for _, dt in ipairs(api.DYNAMIC_SHUNT_TARGETS or {}) do
			node_options[#node_options + 1] = { key = dt.key, label = i18n.translate(dt.label), group = dyn_grp }
		end
	end
	if http.formvalue("full") == "1" and has_shunt_core then
		for _, v in ipairs(api.get_valid_nodes() or {}) do
			if v.protocol ~= "_shunt" then
				local grp = (v.group and v.group ~= "") and v.group or i18n.translate("default")
				local rmk = v.remark or v.remarks or v.id
				node_label_map[v.id] = rmk
				node_options[#node_options + 1] = { key = v.id, label = rmk, group = grp }
			end
		end
	else
		uci_foreach("nodes", function(n)
			if n.protocol ~= "_shunt" then
				node_label_map[n[".name"]] = api.get_node_remarks(n) or n.remarks or n[".name"]
			end
		end)
	end

	local fakedns_enabled = api.is_fakedns_enabled(g_node ~= "" and uci_get(g_node) or nil)
	local udp_mode_global = uci_get("@global[0]", "udp_proxy_mode") or "proxy"
	local nsec_global = (g_node ~= "") and uci_get(g_node) or nil
	local udp_core_disabled = (udp_mode_global == "disable") or (nsec_global and tostring(nsec_global.type or ""):lower() == "naiveproxy") or false
	local kernel_by_src = {}
	uci_foreach("lan_acl", function(a)
		if a.enabled ~= "0" and a.source and a.source ~= "" then
			local apol = a.policy or "bypass"
			local is_gm = (apol == "game_mode" or a.game_mode == "1")
			local is_nf = is_gm and (a.no_fakeip ~= "0") or (a.no_fakeip == "1")
			kernel_by_src[a.source:lower()] = {
				id = a[".name"],
				source = a.source,
				remarks = a.remarks or "",
				policy = apol,
				game_mode = is_gm,
				tcp_ports = a.tcp_ports or "80,443",
				udp_ports = a.udp_ports or "disable",
				no_fakeip = is_nf,
			}
		end
	end)

	local dev_shunt_by_src = {}
	local multi_shunt_by_src = {}
	uci_foreach("simple_shunt_rule", function(r)
		if r.enabled == "0" then return end
		local srcs = simple_util.to_array(r.sources)
		if #srcs == 0 then return end
		local is_pure_dev = (r[".name"]:find("^spl_dev_") ~= nil)
			and (#srcs == 1)
			and (#simple_util.to_array(r.rule_sets) == 0)
			and (#simple_util.to_array(r.rule_set_urls) == 0)
			and (#simple_util.to_array(r.domains) == 0)
			and (#simple_util.to_array(r.ip_cidrs) == 0)
			and ((r.port or "") == "")
		for _, raw_line in ipairs(srcs) do
			for tok in tostring(raw_line):gmatch("%S+") do
				local k = tok:lower()
				if is_pure_dev then
					dev_shunt_by_src[k] = {
						id = r[".name"],
						node = r.node or "_default",
						remarks = r.remarks or "",
					}
				else
					multi_shunt_by_src[k] = multi_shunt_by_src[k] or {}
					multi_shunt_by_src[k][#multi_shunt_by_src[k] + 1] = r.remarks or r[".name"]
				end
			end
		end
	end)

	local static_macs, static_ips = {}, {}
	pcall(function()
		uci:foreach("dhcp", "host", function(s)
			if s.ip and s.ip ~= "" then static_ips[tostring(s.ip):lower()] = true end
			local macs = s.mac
			if type(macs) == "table" then
				for _, m in ipairs(macs) do
					for tok in tostring(m):gmatch("[^%s,]+") do static_macs[tok:lower()] = true end
				end
			elseif type(macs) == "string" then
				for tok in macs:gmatch("[^%s,]+") do static_macs[tok:lower()] = true end
			end
		end)
	end)

	local out_devices = {}
	local consumed_keys = {}

	local function attach_device_entry(mac, ip, name, raw_source, is_online)
		local primary_src = (mac and mac ~= "" and mac:upper()) or (ip and ip ~= "" and ip) or raw_source
		local keys = {}
		if mac and mac ~= "" then keys[#keys + 1] = mac:lower() end
		if ip and ip ~= "" then keys[#keys + 1] = ip:lower() end
		if name and name ~= "" then keys[#keys + 1] = name:lower() end
		if raw_source and raw_source ~= "" then keys[#keys + 1] = raw_source:lower() end

		local krule, srule = nil, nil
		local other_rules, oseen = {}, {}
		for _, k in ipairs(keys) do
			consumed_keys[k] = true
			if not krule and kernel_by_src[k] then krule = kernel_by_src[k] end
			if not srule and dev_shunt_by_src[k] then srule = dev_shunt_by_src[k] end
			if multi_shunt_by_src[k] then
				for _, rn in ipairs(multi_shunt_by_src[k]) do
					if not oseen[rn] then oseen[rn] = true; other_rules[#other_rules + 1] = rn end
				end
			end
		end

		local kpol = krule and krule.policy or "none"
		local kgm = (krule and krule.game_mode) and true or false
		local blocked = false
		if lan_mode == "whitelist" then
			blocked = (kpol ~= "whitelist" and kpol ~= "port_exempt" and kpol ~= "game_mode" and not kgm)
		else
			blocked = (kpol == "bypass")
		end

		local snode = srule and srule.node or nil
		local slabel = snode and (node_label_map[snode] or snode) or nil
		local disp_name = (name and name ~= "" and name) or (krule and krule.remarks ~= "" and krule.remarks) or ""

		local is_static = (mac and mac ~= "" and static_macs[mac:lower()]) or (ip and ip ~= "" and static_ips[ip:lower()]) or false
		local rule_src_str = (krule and krule.source) or (srule and ip and dev_shunt_by_src[ip:lower()] and ip) or ""
		local is_bare_v4 = (rule_src_str ~= "" and api.datatypes.ip4addr(rule_src_str)) and true or false
		local dynamic_ip_warn = (is_bare_v4 and not is_static and (kpol ~= "none" or snode ~= nil)) and true or false

		out_devices[#out_devices + 1] = {
			online = is_online,
			source = (krule and krule.source) or primary_src,
			mac = mac or "",
			ip = ip or "",
			name = disp_name,
			label = (disp_name ~= "" and ip and ip ~= "") and string.format("%s (%s | %s)", disp_name, ip, mac or primary_src)
				or ((disp_name ~= "") and string.format("%s (%s)", disp_name, primary_src) or primary_src),
			kernel_id = krule and krule.id or nil,
			kernel_policy = kpol,
			game_mode = kgm,
			tcp_ports = krule and krule.tcp_ports or "80,443",
			udp_ports = krule and krule.udp_ports or "disable",
			no_fakeip = (krule and krule.no_fakeip) and true or false,
			shunt_dev_id = srule and srule.id or nil,
			shunt_node = snode,
			shunt_node_label = slabel,
			other_shunt_rules = other_rules,
			effective_kernel_blocked = blocked,
			is_static_lease = is_static,
			rule_by_dynamic_ip = dynamic_ip_warn,
		}
	end

	for _, d in ipairs(live_list) do
		attach_device_entry(d.mac, d.ip, d.name, d.mac ~= "" and d.mac or d.ip, true)
	end

	for k, kr in pairs(kernel_by_src) do
		if not consumed_keys[k] then
			local mac = api.datatypes.macaddr(kr.source) and kr.source:upper() or ""
			local ip = (api.datatypes.ip4addr(kr.source) or api.datatypes.ip6addr(kr.source)) and kr.source or ""
			attach_device_entry(mac, ip, kr.remarks, kr.source, false)
		end
	end

	for k, sr in pairs(dev_shunt_by_src) do
		if not consumed_keys[k] then
			local clean_rmk = (sr.remarks or ""):gsub("^.-:%s*", "")
			local mac = api.datatypes.macaddr(k) and k:upper() or ""
			local ip = (api.datatypes.ip4addr(k) or api.datatypes.ip6addr(k)) and k or ""
			attach_device_entry(mac, ip, clean_rmk, mac ~= "" and mac or k, false)
		end
	end

	local raw_lif = uci_get("@global[0]", "lan_ifaces") or ""
	local sel_ifaces = {}
	if type(raw_lif) == "table" then
		for _, v in ipairs(raw_lif) do
			v = api.trim(tostring(v or ""))
			if v ~= "" then sel_ifaces[#sel_ifaces + 1] = v end
		end
	else
		for tok in tostring(raw_lif):gmatch("[^%s,;]+") do
			if tok ~= "" then sel_ifaces[#sel_ifaces + 1] = tok end
		end
	end

	http_write_json({
		ok = true,
		lan_access_mode = lan_mode,
		lan_ifaces = sel_ifaces,
		avail_lan_ifaces = api.get_lan_candidate_interfaces and api.get_lan_candidate_interfaces() or {},
		has_shunt_core = has_shunt_core,
		is_shunt_active = is_shunt_active,
		global_enabled = global_enabled,
		fakedns_enabled = fakedns_enabled,
		udp_core_disabled = udp_core_disabled,
		devices = out_devices,
		node_options = node_options,
	})
end

local function hot_reload_kernel_local_bypass()
	if api.get_cache_var("ENABLED_DEFAULT_ACL") == "1" and api.get_cache_var("NFT_READY") == "1" then
		local rc = luci.sys.call("/usr/share/kwall/nftables.sh reload_local_bypass >/dev/null 2>&1")
		if rc == 0 then
			pcall(api.sync_hot_reload_firewall_snapshot, true)
		end
		return (rc == 0)
	end
	return false
end

local function local_bypass_save()
	local raw = api.trim(http.formvalue("svcs") or "")
	local clean = (raw == "" or raw == "none") and {} or api.get_effective_local_bypass_svcs(raw)
	local store_val = (#clean == 0) and "none" or table.concat(clean, " ")
	uci_set("@global[0]", "local_bypass_svcs", store_val)
	local rem = persist_uci_without_procd_reload()
	local hot = hot_reload_kernel_local_bypass()
	local msg = (#clean == 0)
		and i18n.translate("Cleared optional local service exemptions (core DNS/NTP guards remain active).")
		or i18n.translatef("Updated router local direct-bypass services: [%s].", table.concat(clean, ", "))
	http_write_json({
		ok = true,
		svcs = clean,
		stored = store_val,
		hot = hot,
		uci_changes_count = rem,
		message = msg,
	})
end

local function lan_ifaces_save()
	local raw = api.trim(http.formvalue("ifaces") or "")
	local clean, seen = {}, {}
	for tok in raw:gmatch("[^%s,;]+") do
		if #tok <= 15 and tok:match("^[A-Za-z0-9_.:@-]+$") and tok ~= "lo" and not seen[tok] then
			seen[tok] = true
			clean[#clean + 1] = tok
		end
	end
	if #clean == 0 then
		uci_del("@global[0]", "lan_ifaces")
	else
		uci_set("@global[0]", "lan_ifaces", table.concat(clean, " "))
	end
	local rem = persist_uci_without_procd_reload()
	local hot = hot_reload_kernel_lan_acl()
	local msg = (#clean == 0)
		and i18n.translate("Takeover scope restored to all LAN interfaces.")
		or i18n.translatef("Scoped transparent proxy strictly to [%s] (other bridges/VLANs bypass in kernel).", table.concat(clean, ", "))
	http_write_json({
		ok = true,
		lan_ifaces = clean,
		hot = hot,
		uci_changes_count = rem,
		message = msg,
	})
end

local function lan_access_mode_save()
	local mode = (http.formvalue("mode") == "whitelist") and "whitelist" or "default"
	uci_set("@global[0]", "lan_access_mode", mode)
	local rem = persist_uci_without_procd_reload()
	local hot = hot_reload_kernel_lan_acl()
	local msg = (mode == "whitelist")
		and i18n.translate("Switched to Whitelist Proxy Mode (unwhitelisted LAN devices stay 100% direct in kernel).")
		or i18n.translate("Switched to Default Takeover + Blacklist Kernel Bypass Mode.")
	http_write_json({
		ok = true,
		mode = mode,
		hot = hot,
		uci_changes_count = rem,
		message = msg,
	})
end

local function lan_device_save()
	local simple_util = require "luci.kwall.util_simple_shunt"
	local raw_src = api.trim(http.formvalue("source") or "")
	local remarks = api.trim(http.formvalue("remarks") or "")
	local policy = api.trim(http.formvalue("policy") or "default")
	local norm_src = normalize_lan_source_token(raw_src)
	if not norm_src then
		http_write_json({ ok = false, message = i18n.translate("Not true format, please re-enter!") })
		return
	end

	local lan_mode = uci_get("@global[0]", "lan_access_mode") or "default"
	local sfx = make_dev_sec_suffix(norm_src)
	local kid = "lacl_" .. sfx
	local rid = "spl_dev_" .. sfx

	-- Also match any existing lan_acl or spl_dev_* bound to the same live device's IP/MAC
	local _, by_mac, by_ip = api.get_lan_devices()
	local live_dev = (by_mac and by_mac[norm_src:upper()]) or (by_ip and by_ip[norm_src])
	local alias_low = { [norm_src:lower()] = true }
	if live_dev then
		if live_dev.mac and live_dev.mac ~= "" then alias_low[live_dev.mac:lower()] = true end
		if live_dev.ip and live_dev.ip ~= "" then alias_low[live_dev.ip:lower()] = true end
		if remarks == "" and live_dev.name and live_dev.name ~= "" then remarks = live_dev.name end
	end

	local prev_no_fakeip = nil
	local prev_game_mode = false
	local prev_kpol = nil
	local prev_tp, prev_up = "80,443", "disable"
	uci_foreach("lan_acl", function(a)
		if a.source and alias_low[a.source:lower()] and a.enabled ~= "0" then
			if a.policy == "game_mode" or a.game_mode == "1" then
				prev_game_mode = true
				if a.no_fakeip ~= "0" then prev_no_fakeip = true else prev_no_fakeip = false end
			elseif a.no_fakeip == "1" then
				prev_no_fakeip = true
			elseif a.no_fakeip == "0" then
				prev_no_fakeip = false
			end
			if a.policy and a.policy ~= "" and a.policy ~= "none" then
				prev_kpol = a.policy
				prev_tp = a.tcp_ports or prev_tp
				prev_up = a.udp_ports or prev_up
			end
		end
	end)

	local function clear_existing_kernel_entries()
		local removed = false
		uci_foreach("lan_acl", function(a)
			if a.source and alias_low[a.source:lower()] then
				uci_del(a[".name"])
				removed = true
			end
		end)
		return removed
	end

	local function apply_preserved_nofake(target_pol)
		if target_pol == "bypass" then return end
		if target_pol == "game_mode" then
			uci_set(kid, "no_fakeip", (prev_no_fakeip == false) and "0" or "1")
			return
		end
		if prev_no_fakeip ~= true then return end
		if not uci_get(kid) then
			uci:section(c_config, "lan_acl", kid)
			uci_set(kid, "enabled", "1")
			uci_set(kid, "source", norm_src)
			uci_set(kid, "policy", "none")
			if remarks ~= "" then uci_set(kid, "remarks", remarks) end
		end
		uci_set(kid, "no_fakeip", "1")
	end

	local function clear_existing_shunt_dev_entries()
		local removed = false
		uci_foreach("simple_shunt_rule", function(r)
			if r[".name"]:find("^spl_dev_") then
				local srcs = simple_util.to_array(r.sources)
				if #srcs == 1 and alias_low[api.trim(srcs[1]):lower()] then
					uci_del(r[".name"])
					removed = true
				end
			end
		end)
		return removed
	end

	local shunt_changed = false
	local summary = ""
	local disp = (remarks ~= "" and remarks) or norm_src

	local req_action = api.trim(http.formvalue("action") or "")
	if req_action == "toggle_nofakeip" then
		local want_nf = (http.formvalue("no_fakeip") == "1")
		clear_existing_kernel_entries()
		local eff_pol = prev_kpol or "none"
		local is_gm = (eff_pol == "game_mode" or prev_game_mode)
		if eff_pol ~= "none" or is_gm or want_nf then
			uci:section(c_config, "lan_acl", kid)
			uci_set(kid, "enabled", "1")
			uci_set(kid, "source", norm_src)
			uci_set(kid, "policy", is_gm and "game_mode" or eff_pol)
			if eff_pol == "port_exempt" and not is_gm then
				uci_set(kid, "tcp_ports", prev_tp)
				uci_set(kid, "udp_ports", prev_up)
			end
			if eff_pol ~= "bypass" then
				if want_nf then
					uci_set(kid, "no_fakeip", "1")
				elseif is_gm then
					uci_set(kid, "no_fakeip", "0")
				end
			end
			if remarks ~= "" then uci_set(kid, "remarks", remarks) end
		end
		local rem = persist_uci_without_procd_reload()
		local hot_k = hot_reload_kernel_lan_acl(true)
		http_write_json({
			ok = true,
			hot = hot_k,
			reloaded = false,
			reload_mode = hot_k and "hot_kernel" or "saved",
			uci_changes_count = rem,
			summary = disp .. " → " .. (want_nf and i18n.translate("FakeIP Disabled (Force Real DNS)") or i18n.translate("FakeIP Restored")),
		})
		return
	elseif req_action == "toggle_gamemode" then
		local want_gm = (http.formvalue("game_mode") == "1")
		clear_existing_kernel_entries()
		if want_gm then
			uci:section(c_config, "lan_acl", kid)
			uci_set(kid, "enabled", "1")
			uci_set(kid, "source", norm_src)
			uci_set(kid, "policy", "game_mode")
			uci_set(kid, "no_fakeip", (prev_no_fakeip == false) and "0" or "1")
			if remarks ~= "" then uci_set(kid, "remarks", remarks) end
		else
			local fb_pol = (lan_mode == "whitelist") and "whitelist" or "none"
			if fb_pol ~= "none" or prev_no_fakeip == true then
				uci:section(c_config, "lan_acl", kid)
				uci_set(kid, "enabled", "1")
				uci_set(kid, "source", norm_src)
				uci_set(kid, "policy", fb_pol)
				if prev_no_fakeip == true then uci_set(kid, "no_fakeip", "1") end
				if remarks ~= "" then uci_set(kid, "remarks", remarks) end
			end
		end
		local rem = persist_uci_without_procd_reload()
		local hot_k = hot_reload_kernel_lan_acl(true)
		http_write_json({
			ok = true,
			hot = hot_k,
			reloaded = false,
			reload_mode = hot_k and "hot_kernel" or "saved",
			uci_changes_count = rem,
			summary = disp .. " → " .. (want_gm and i18n.translate("Game Console Full-Port Acceleration Enabled") or i18n.translate("Game Console Full-Port Acceleration Disabled")),
		})
		return
	end

	if policy == "default" then
		if http.formvalue("clear_all") == "1" then prev_no_fakeip = false end
		clear_existing_kernel_entries()
		if lan_mode ~= "whitelist" then apply_preserved_nofake("none") end
		shunt_changed = clear_existing_shunt_dev_entries()
		summary = disp .. " → " .. ((lan_mode == "whitelist") and i18n.translate("Removed from Whitelist (Kernel Direct)") or i18n.translate("Follow Global / Default Shunt"))
	elseif policy == "kernel_bypass" then
		clear_existing_kernel_entries()
		shunt_changed = clear_existing_shunt_dev_entries()
		uci:section(c_config, "lan_acl", kid)
		uci_set(kid, "enabled", "1")
		uci_set(kid, "source", norm_src)
		uci_set(kid, "policy", "bypass")
		if remarks ~= "" then uci_set(kid, "remarks", remarks) end
		summary = disp .. " → " .. i18n.translate("Kernel Direct Bypass")
	elseif policy == "kernel_whitelist" then
		clear_existing_kernel_entries()
		shunt_changed = clear_existing_shunt_dev_entries()
		uci:section(c_config, "lan_acl", kid)
		uci_set(kid, "enabled", "1")
		uci_set(kid, "source", norm_src)
		uci_set(kid, "policy", "whitelist")
		if remarks ~= "" then uci_set(kid, "remarks", remarks) end
		apply_preserved_nofake("whitelist")
		summary = disp .. " → " .. i18n.translate("Whitelisted (Follow Default Shunt)")
	elseif policy == "kernel_game_mode" then
		clear_existing_kernel_entries()
		shunt_changed = clear_existing_shunt_dev_entries()
		uci:section(c_config, "lan_acl", kid)
		uci_set(kid, "enabled", "1")
		uci_set(kid, "source", norm_src)
		uci_set(kid, "policy", "game_mode")
		uci_set(kid, "no_fakeip", (prev_no_fakeip == false) and "0" or "1")
		if remarks ~= "" then uci_set(kid, "remarks", remarks) end
		summary = disp .. " → " .. i18n.translate("Game Console Acceleration (Full-Port 1:65535 + Real DNS)")
	elseif policy == "kernel_port_exempt" then
		local tp = clean_port_list_spec(http.formvalue("tcp_ports"), "80,443")
		local up = clean_port_list_spec(http.formvalue("udp_ports"), "disable")
		clear_existing_kernel_entries()
		uci:section(c_config, "lan_acl", kid)
		uci_set(kid, "enabled", "1")
		uci_set(kid, "source", norm_src)
		uci_set(kid, "policy", "port_exempt")
		uci_set(kid, "tcp_ports", tp)
		uci_set(kid, "udp_ports", up)
		if remarks ~= "" then uci_set(kid, "remarks", remarks) end
		apply_preserved_nofake("port_exempt")
		summary = string.format("%s → %s (TCP:%s / UDP:%s)", disp, i18n.translate("Gaming Port Bypass"), tp, up)
	elseif policy:find("^shunt:") then
		local target_node = policy:sub(7)
		simple_util.ensure_singleton_shunt()
		-- Keep game_mode or port_exempt if user already configured it; otherwise clear bypass (or add whitelist in whitelist mode)
		local keep_port_exempt = nil
		local keep_game_mode = false
		uci_foreach("lan_acl", function(a)
			if a.source and alias_low[a.source:lower()] and a.enabled ~= "0" then
				if a.policy == "game_mode" or a.game_mode == "1" then
					keep_game_mode = true
				elseif a.policy == "port_exempt" then
					keep_port_exempt = { tp = a.tcp_ports or "80,443", up = a.udp_ports or "disable" }
				end
			end
		end)
		clear_existing_kernel_entries()
		if keep_game_mode then
			uci:section(c_config, "lan_acl", kid)
			uci_set(kid, "enabled", "1")
			uci_set(kid, "source", norm_src)
			uci_set(kid, "policy", "game_mode")
			if remarks ~= "" then uci_set(kid, "remarks", remarks) end
		elseif keep_port_exempt then
			uci:section(c_config, "lan_acl", kid)
			uci_set(kid, "enabled", "1")
			uci_set(kid, "source", norm_src)
			uci_set(kid, "policy", "port_exempt")
			uci_set(kid, "tcp_ports", keep_port_exempt.tp)
			uci_set(kid, "udp_ports", keep_port_exempt.up)
			if remarks ~= "" then uci_set(kid, "remarks", remarks) end
		elseif lan_mode == "whitelist" then
			uci:section(c_config, "lan_acl", kid)
			uci_set(kid, "enabled", "1")
			uci_set(kid, "source", norm_src)
			uci_set(kid, "policy", "whitelist")
			if remarks ~= "" then uci_set(kid, "remarks", remarks) end
		end

		apply_preserved_nofake(keep_game_mode and "game_mode" or (keep_port_exempt and "port_exempt" or (lan_mode == "whitelist" and "whitelist" or "none")))
		local existed_rid = (uci_get(rid) ~= nil)
		clear_existing_shunt_dev_entries()
		local first_rule_idx, _, after_devdom_idx = get_shunt_rule_anchor_indices(rid)
		first_rule_idx = after_devdom_idx or first_rule_idx
		uci:section(c_config, "simple_shunt_rule", rid)
		uci_set(rid, "enabled", "1")
		uci_set(rid, "remarks", i18n.translate("Device Policy") .. ": " .. disp)
		uci_set(rid, "sources", { norm_src })
		uci_set(rid, "node", target_node)
		shunt_changed = true

		local target_label = target_node
		if target_node == "_direct" then
			target_label = i18n.translate("Direct Connection")
		elseif target_node == "_blackhole" then
			target_label = i18n.translate("Blackhole (Block)")
		elseif target_node == "_ai_sticky" then
			target_label = i18n.translate("AI Clean Sticky (Auto Non-HK / Anti-Ban)")
		else
			for _, dt in ipairs(api.DYNAMIC_SHUNT_TARGETS or {}) do
				if dt.key == target_node then target_label = i18n.translate(dt.label); break end
			end
			if target_label == target_node then
				local nsec = uci_get(target_node)
				if type(nsec) == "table" then
					target_label = api.get_node_remarks(nsec) or nsec.remarks or target_node
				end
			end
		end

		local rem = persist_uci_without_procd_reload()
		if not existed_rid and first_rule_idx then
			api.sh_uci_reorder(c_config, rid, first_rule_idx, true)
			pcall(function() uci:load(c_config) end)
		end
		hot_reload_kernel_lan_acl(false)
		local hot_ok = existed_rid and api.try_hot_reload() or false
		local rel = false
		local reload_mode = hot_ok and "hot_switch" or "saved"
		if not hot_ok then
			reload_mode = api.classify_pending_reload_mode(uci)
			rel = trigger_background_service_reload()
		end
		http_write_json({
			ok = true,
			hot = hot_ok,
			reloaded = rel,
			reload_mode = (hot_ok or rel) and reload_mode or "saved",
			uci_changes_count = rem,
			summary = disp .. " → 🔀 " .. target_label,
		})
		return
	else
		http_write_json({ ok = false, message = "Unknown policy" })
		return
	end

	local rem = persist_uci_without_procd_reload()
	local hot_k = hot_reload_kernel_lan_acl(not shunt_changed)
	local rel = false
	local reload_mode = hot_k and "hot_kernel" or "saved"
	if shunt_changed then
		reload_mode = api.classify_pending_reload_mode(uci)
		rel = trigger_background_service_reload()
	end
	http_write_json({
		ok = true,
		hot = hot_k and not shunt_changed,
		reloaded = rel,
		reload_mode = reload_mode,
		uci_changes_count = rem,
		summary = summary,
	})
end

local function shunt_rule_detail()
	local simple_util = require "luci.kwall.util_simple_shunt"
	local rid = api.trim(http.formvalue("id") or "")
	local rule_sets_catalog = {}
	for _, item in ipairs(simple_util.SIMPLE_RULE_SETS or {}) do
		rule_sets_catalog[#rule_sets_catalog + 1] = {
			key = item.key,
			label = item.label,
			group = i18n.translate(item.group),
		}
	end
	if rid == "" or rid == "__new__" then
		http_write_json({
			ok = true,
			is_new = true,
			rule = {
				id = "",
				enabled = "1",
				remarks = "",
				node = "_default",
				auto_keyword = "",
				fallback_nodes = {},
				fakedns = "0",
				invert = "0",
				warp_exit = "0",
				rule_sets = {},
				rule_set_urls = {},
				domains = "",
				ip_cidrs = "",
				sources = "",
				port = "",
				network = "tcp,udp",
			},
			catalog = rule_sets_catalog,
		})
		return
	end
	local r = rid:match("^[%w_%-]+$") and uci_get(rid) or nil
	if not r or r[".type"] ~= "simple_shunt_rule" then
		http_write_json({ ok = false, message = "Rule not found" })
		return
	end
	local function join_lines(v)
		if type(v) == "table" then return table.concat(v, "\n") end
		return tostring(v or "")
	end
	local rev_sig = api.md5_string(table.concat({
		tostring(r.enabled ~= "0" and "1" or "0"),
		tostring(r.remarks or ""),
		tostring(r.node or "_default"),
		tostring(r.auto_keyword or ""),
		table.concat(simple_util.to_array(r.fallback_nodes), ","),
		tostring(r.invert == "1" and "1" or "0"),
		tostring(r.warp_exit == "1" and "1" or "0"),
		table.concat(simple_util.to_array(r.rule_sets), ","),
		table.concat(simple_util.to_array(r.rule_set_urls), ","),
		join_lines(r.domains),
		join_lines(r.ip_cidrs),
		join_lines(r.sources),
		tostring(r.port or ""),
		tostring(r.network or "tcp,udp"),
	}, "\31"))
	http_write_json({
		ok = true,
		is_new = false,
		rule = {
			id = rid,
			rev = rev_sig,
			enabled = (r.enabled ~= "0") and "1" or "0",
			remarks = r.remarks or rid,
			node = r.node or "_default",
			auto_keyword = r.auto_keyword or "",
			fallback_nodes = simple_util.to_array(r.fallback_nodes),
			fakedns = (r.fakedns == "1") and "1" or "0",
			invert = (r.invert == "1") and "1" or "0",
			warp_exit = (r.warp_exit == "1") and "1" or "0",
			rule_sets = simple_util.to_array(r.rule_sets),
			rule_set_urls = simple_util.to_array(r.rule_set_urls),
			domains = join_lines(r.domains),
			ip_cidrs = join_lines(r.ip_cidrs),
			sources = join_lines(r.sources),
			port = r.port or "",
			network = r.network or "tcp,udp",
		},
		catalog = rule_sets_catalog,
	})
end

local function split_clean_lines(raw)
	local out, seen = {}, {}
	raw = tostring(raw or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
	for line in raw:gmatch("[^\n]+") do
		local s = api.trim(line)
		if s ~= "" and not seen[s] then
			seen[s] = true
			out[#out + 1] = s
		end
	end
	return out
end

local function shunt_rule_save()
	local simple_util = require "luci.kwall.util_simple_shunt"
	local payload = jsonParse(http.formvalue("data") or "")
	if type(payload) ~= "table" then
		http_write_json({ ok = false, message = "Invalid payload" })
		return
	end
	local rid = api.trim(tostring(payload.id or ""))
	local remarks = api.trim(tostring(payload.remarks or ""))
	if remarks == "" then
		http_write_json({ ok = false, message = i18n.translate("Remark cannot be empty.") })
		return
	end

	local dup = false
	uci_foreach("simple_shunt_rule", function(r)
		if r[".name"] ~= rid and r.remarks == remarks then
			dup = true
			return false
		end
	end)
	if dup then
		http_write_json({ ok = false, message = i18n.translate("This remark already exists, please change a new remark.") })
		return
	end

	local first_rule_idx = get_shunt_rule_anchor_indices(rid)
	local req_before_rid = api.trim(tostring(payload.insert_before_rid or ""))
	local insert_before_idx = nil
	local catchall_rule_idx = nil
	uci_foreach("simple_shunt_rule", function(r)
		local sname = r[".name"]
		local idx = tonumber(r[".index"])
		if req_before_rid ~= "" and sname == req_before_rid and sname ~= rid and idx then
			insert_before_idx = idx
		end
		if sname ~= rid and (sname == "spl_proxy" or sname == "spl_rh_cn") then
			if idx and (not catchall_rule_idx or idx < catchall_rule_idx) then
				catchall_rule_idx = idx
			end
		end
	end)
	local is_new = false
	if rid == "" then
		is_new = true
		for _ = 1, 12 do
			local cand = "spl_" .. api.gen_random_char(6)
			if not uci_get(cand) then
				rid = cand
				break
			end
		end
		if rid == "" then
			rid = string.format("spl_%d", os.time() % 1000000)
		end
		uci:section(c_config, "simple_shunt_rule", rid)
	else
		local cur_r = rid:match("^[%w_%-]+$") and uci_get(rid) or nil
		if not cur_r then
			http_write_json({ ok = false, message = "Rule not found" })
			return
		end
		local exp_rev = api.trim(tostring(payload.expected_rev or ""))
		if exp_rev ~= "" then
			local function j_ln(v) return type(v) == "table" and table.concat(v, "\n") or tostring(v or "") end
			local now_rev = api.md5_string(table.concat({
				tostring(cur_r.enabled ~= "0" and "1" or "0"),
				tostring(cur_r.remarks or ""),
				tostring(cur_r.node or "_default"),
				tostring(cur_r.auto_keyword or ""),
				table.concat(simple_util.to_array(cur_r.fallback_nodes), ","),
				tostring(cur_r.invert == "1" and "1" or "0"),
				tostring(cur_r.warp_exit == "1" and "1" or "0"),
				table.concat(simple_util.to_array(cur_r.rule_sets), ","),
				table.concat(simple_util.to_array(cur_r.rule_set_urls), ","),
				j_ln(cur_r.domains),
				j_ln(cur_r.ip_cidrs),
				j_ln(cur_r.sources),
				tostring(cur_r.port or ""),
				tostring(cur_r.network or "tcp,udp"),
			}, "\31"))
			if now_rev ~= exp_rev then
				http_write_json({
					ok = false,
					code = "cas_conflict",
					message = i18n.translate("This shunt rule was modified in another tab or via Quick Pin while the drawer was open. Close and reopen the drawer to load the latest content."),
				})
				return
			end
		end
	end

	-- Validate domains, IPs, and sources
	local dom_lines = {}
	for _, raw_line in ipairs(split_clean_lines(payload.domains)) do
		local line = (api.canonicalize_quick_rule_line and select(1, api.canonicalize_quick_rule_line(raw_line, "domain"))) or raw_line
		if line:sub(1, 1) == "#" then
			dom_lines[#dom_lines + 1] = line
		else
			local clean_d = api.sanitize_domain_entry(line)
			if clean_d ~= "" then
				dom_lines[#dom_lines + 1] = clean_d
			end
		end
	end

	local ip_lines = {}
	for _, raw_line in ipairs(split_clean_lines(payload.ip_cidrs)) do
		local line = (api.canonicalize_quick_rule_line and select(1, api.canonicalize_quick_rule_line(raw_line, "ip"))) or raw_line
		if line:sub(1, 1) == "#" or line:find("^geoip[/:]") or line:find("^rule%-set:") or line:find("^rs:") then
			ip_lines[#ip_lines + 1] = line
		elseif api.datatypes.ipmask4(line) or api.datatypes.ipmask6(line) or api.datatypes.ip4addr(line) or api.datatypes.ip6addr(line) then
			ip_lines[#ip_lines + 1] = line
		else
			http_write_json({ ok = false, message = line .. " " .. i18n.translate("Not valid IP format, please re-enter!") })
			return
		end
	end

	local src_lines = {}
	for _, line in ipairs(split_clean_lines(payload.sources)) do
		if line:sub(1, 1) == "#" then
			src_lines[#src_lines + 1] = line
		else
			local valid_toks = {}
			for tok in line:gmatch("%S+") do
				if tok == "geoip:private" or tok == "geoip/private"
					or api.datatypes.macaddr(tok)
					or api.datatypes.ipmask4(tok) or api.datatypes.ipmask6(tok)
					or api.datatypes.ip4addr(tok) or api.datatypes.ip6addr(tok)
					or api.datatypes.hostname(tok) then
					valid_toks[#valid_toks + 1] = tok
				else
					http_write_json({ ok = false, message = tok .. " " .. i18n.translate("Not true format, please re-enter!") })
					return
				end
			end
			if #valid_toks > 0 then
				src_lines[#src_lines + 1] = table.concat(valid_toks, " ")
			end
		end
	end

	local rs_arr = {}
	if type(payload.rule_sets) == "table" then
		local rseen = {}
		for _, k in ipairs(payload.rule_sets) do
			k = api.trim(tostring(k or ""))
			if k ~= "" and not rseen[k] then
				rseen[k] = true
				rs_arr[#rs_arr + 1] = k
			end
		end
	end

	local rsu_arr = split_clean_lines(type(payload.rule_set_urls) == "table" and table.concat(payload.rule_set_urls, "\n") or payload.rule_set_urls)

	local saved_node = api.trim(tostring(payload.node or "_default"))
	uci_set(rid, "enabled", (tostring(payload.enabled) == "0") and "0" or "1")
	uci_set(rid, "remarks", remarks)
	uci_set(rid, "node", saved_node)
	local akw = api.trim(tostring(payload.auto_keyword or ""))
	if akw ~= "" and saved_node == "_auto_keyword" then
		uci_set(rid, "auto_keyword", akw)
	else
		uci_del(rid, "auto_keyword")
	end
	if payload.fallback_nodes ~= nil then
		local is_special_out = (saved_node == "" or saved_node == "_default" or saved_node == "_direct" or saved_node == "_blackhole" or saved_node == "_ai_sticky" or saved_node:find("^_auto_") ~= nil)
		if is_special_out then
			uci_del(rid, "fallback_nodes")
		else
			local fb_clean, fb_seen = {}, {}
			local raw_fbs = type(payload.fallback_nodes) == "table" and payload.fallback_nodes or split_clean_lines(payload.fallback_nodes)
			for _, fbid in ipairs(raw_fbs) do
				local fbt = api.trim(tostring(fbid or ""))
				if fbt ~= "" and fbt ~= saved_node and not fbt:find("^_") and not fb_seen[fbt] and uci_get(fbt) then
					fb_seen[fbt] = true
					fb_clean[#fb_clean + 1] = fbt
				end
			end
			if #fb_clean > 0 then
				uci_set(rid, "fallback_nodes", fb_clean)
			else
				uci_del(rid, "fallback_nodes")
			end
		end
	end
	uci_del(rid, "fakedns")
	if tostring(payload.invert) == "1" then uci_set(rid, "invert", "1") else uci_del(rid, "invert") end
	uci_del(rid, "muted")
	if payload.warp_exit ~= nil then
		if tostring(payload.warp_exit) == "1" or payload.warp_exit == true then uci_set(rid, "warp_exit", "1") else uci_del(rid, "warp_exit") end
	end
	if #rs_arr > 0 then uci_set(rid, "rule_sets", rs_arr) else uci_del(rid, "rule_sets") end
	if #rsu_arr > 0 then uci_set(rid, "rule_set_urls", rsu_arr) else uci_del(rid, "rule_set_urls") end
	if #dom_lines > 0 then uci_set(rid, "domains", dom_lines) else uci_del(rid, "domains") end
	if #ip_lines > 0 then uci_set(rid, "ip_cidrs", ip_lines) else uci_del(rid, "ip_cidrs") end
	local kernel_reconciled = false
	if #src_lines > 0 then
		uci_set(rid, "sources", src_lines)
		if payload.auto_unblock_kernel and tostring(payload.enabled) ~= "0" then
			local flat_toks = {}
			for _, sl in ipairs(src_lines) do
				for tk in tostring(sl):gmatch("%S+") do flat_toks[#flat_toks + 1] = tk end
			end
			local live_devs = api.get_lan_devices() or {}
			local hint_map = {}
			for _, ld in ipairs(live_devs) do
				if ld.mac and ld.mac ~= "" then hint_map[ld.mac:lower()] = ld; hint_map[ld.mac:upper()] = ld end
				if ld.ip and ld.ip ~= "" then hint_map[ld.ip:lower()] = ld end
				if ld.name and ld.name ~= "" then hint_map[ld.name:lower()] = ld end
			end
			kernel_reconciled = reconcile_kernel_acl_for_shunt_sources(flat_toks, hint_map)
		end
	else
		uci_del(rid, "sources")
	end

	local port_v = api.trim(tostring(payload.port or ""))
	if port_v ~= "" then uci_set(rid, "port", port_v) else uci_del(rid, "port") end
	local net_v = api.trim(tostring(payload.network or ""))
	if net_v ~= "" and net_v ~= "tcp,udp" then uci_set(rid, "network", net_v) else uci_del(rid, "network") end

	local rem_changes = persist_uci_without_procd_reload()
	if is_new then
		local target_idx = insert_before_idx or (payload.place_top and first_rule_idx) or ((not payload.place_top) and catchall_rule_idx) or nil
		if target_idx then
			api.sh_uci_reorder(c_config, rid, target_idx, true)
			pcall(function() uci:load(c_config) end)
		end
	end
	if kernel_reconciled then
		hot_reload_kernel_lan_acl(not payload.apply)
	end
	local reloaded = false
	local reload_mode = "saved"
	if payload.apply then
		reload_mode = api.classify_pending_reload_mode(uci)
		reloaded = trigger_background_service_reload()
	end
	local updated = uci_get(rid) or {}
	http_write_json({
		ok = true,
		is_new = is_new,
		id = rid,
		remarks = remarks,
		summary = simple_util.summarize_rule(updated),
		reloaded = reloaded,
		reload_mode = reloaded and reload_mode or "saved",
		uci_changes_count = rem_changes,
	})
end

local function shunt_rule_delete()
	local rid = api.trim(http.formvalue("id") or "")
	if not rid:match("^[%w_%-]+$") or not uci_get(rid) then
		http_write_json({ ok = false })
		return
	end
	uci_del(rid)
	local rem_changes = persist_uci_without_procd_reload()
	local reloaded = false
	local reload_mode = "saved"
	if http.formvalue("apply") == "1" then
		reload_mode = api.classify_pending_reload_mode(uci)
		reloaded = trigger_background_service_reload()
	end
	http_write_json({
		ok = true,
		reloaded = reloaded,
		reload_mode = reloaded and reload_mode or "saved",
		uci_changes_count = rem_changes,
	})
end


local function modify_rule_list_file(filepath, entry, should_add)
	entry = api.trim(tostring(entry or "")):lower()
	if entry == "" then return end
	local entry_norm = entry:gsub("^domain:", ""):gsub("^full:", ""):gsub("^%*%.", "")
	fs.mkdirr("/etc/kwall/rules")
	local raw = fs.readfile(filepath) or ""
	local lines = {}
	local found = false
	for line in raw:gsub("\r\n", "\n"):gmatch("[^\n]*") do
		local clean = api.trim(line:gsub("#.*$", "")):lower()
		local norm = clean:gsub("^domain:", ""):gsub("^full:", ""):gsub("^%*%.", "")
		if clean ~= "" and (clean == entry or norm == entry_norm) then
			found = true
			if should_add then
				lines[#lines + 1] = line
			end
		else
			lines[#lines + 1] = line
		end
	end
	while #lines > 0 and lines[#lines] == "" do
		table.remove(lines)
	end
	if should_add and not found then
		lines[#lines + 1] = entry
	end
	fs.writefile(filepath, (#lines > 0) and (table.concat(lines, "\n") .. "\n") or "")
end

local UNDO_PIN_META = api.TMP_PATH .. "/undo_pin_meta.json"

local UNDO_PIN_UCI_BAK = api.TMP_PATH .. "/undo_pin_uci.bak"

local function save_quick_pin_undo_snapshot()
	fs.mkdirr(api.TMP_PATH)
	local token = api.gen_random_char(12)
	if fs.access("/etc/config/kwall") then
		luci.sys.call("cp -f /etc/config/kwall " .. util.shellquote(UNDO_PIN_UCI_BAK) .. " 2>/dev/null")
	end
	local rule_files = {}
	for _, fn in ipairs({ "direct_host", "proxy_host", "block_host", "direct_ip", "proxy_ip", "block_ip" }) do
		local fp = "/etc/kwall/rules/" .. fn
		rule_files[fn] = fs.access(fp) and (fs.readfile(fp) or "") or false
	end
	fs.writefile(UNDO_PIN_META, jsonStringify({
		token = token,
		ts = os.time(),
		had_unsaved_uci = (api.count_uci_changes(uci) > 0),
		rule_files = rule_files,
	}))
	return token
end

local function undo_quick_pin()
	local req_tok = api.trim(http.formvalue("token") or "")
	if req_tok == "" or not fs.access(UNDO_PIN_META) or not fs.access(UNDO_PIN_UCI_BAK) then
		http_write_json({ ok = false, message = i18n.translate("Undo snapshot expired or unavailable.") })
		return
	end
	local meta = jsonParse(fs.readfile(UNDO_PIN_META) or "")
	if type(meta) ~= "table" or meta.token ~= req_tok or (os.time() - (tonumber(meta.ts) or 0)) > 600 then
		http_write_json({ ok = false, message = i18n.translate("Undo snapshot expired or unavailable.") })
		return
	end
	if not meta.had_unsaved_uci then
		pcall(function() uci:revert(c_config) end)
	end
	luci.sys.call("cp -f " .. util.shellquote(UNDO_PIN_UCI_BAK) .. " /etc/config/kwall 2>/dev/null")
	if type(meta.rule_files) == "table" then
		fs.mkdirr("/etc/kwall/rules")
		for fn, content in pairs(meta.rule_files) do
			local fp = "/etc/kwall/rules/" .. fn
			if content == false then
				api.remove(fp)
			elseif type(content) == "string" then
				fs.writefile(fp, content)
			end
		end
	end
	api.remove(UNDO_PIN_META)
	api.remove(UNDO_PIN_UCI_BAK)
	pcall(function() uci:load(c_config) end)
	local reload_mode = api.classify_pending_reload_mode(uci)
	local rel = trigger_background_service_reload()
	http_write_json({
		ok = true,
		reloaded = rel,
		reload_mode = rel and reload_mode or "saved",
		uci_changes_count = api.count_uci_changes(uci),
		message = i18n.translate("Reverted the previous quick rule change."),
	})
end

local PROTECTED_PUBLIC_SUFFIXES = {
	["com.cn"] = true, ["org.cn"] = true, ["gov.cn"] = true, ["edu.cn"] = true, ["net.cn"] = true, ["ac.cn"] = true,
	["com.hk"] = true, ["org.hk"] = true, ["gov.hk"] = true, ["edu.hk"] = true, ["net.hk"] = true,
	["com.tw"] = true, ["org.tw"] = true, ["net.tw"] = true, ["edu.tw"] = true, ["gov.tw"] = true,
	["co.jp"] = true, ["ne.jp"] = true, ["or.jp"] = true, ["ac.jp"] = true, ["go.jp"] = true,
	["co.kr"] = true, ["or.kr"] = true, ["ne.kr"] = true, ["go.kr"] = true,
	["co.uk"] = true, ["org.uk"] = true, ["me.uk"] = true, ["ac.uk"] = true, ["gov.uk"] = true,
	["com.sg"] = true, ["edu.sg"] = true, ["gov.sg"] = true, ["com.au"] = true, ["net.au"] = true, ["org.au"] = true,
	["com.my"] = true, ["co.th"] = true, ["com.vn"] = true, ["com.ph"] = true, ["co.id"] = true, ["com.br"] = true, ["com.tr"] = true,
	["github.io"] = true, ["githubusercontent.com"] = true, ["pages.dev"] = true, ["workers.dev"] = true, ["r2.dev"] = true,
	["vercel.app"] = true, ["netlify.app"] = true, ["cloudfront.net"] = true, ["herokuapp.com"] = true, ["appspot.com"] = true,
	["azurewebsites.net"] = true, ["web.app"] = true, ["firebaseapp.com"] = true, ["fly.dev"] = true, ["onrender.com"] = true,
	["railway.app"] = true, ["supabase.co"] = true, ["myqcloud.com"] = true, ["aliyuncs.com"] = true, ["duckdns.org"] = true,
	["synology.me"] = true, ["ddns.net"] = true, ["eu.org"] = true,
}

local function apply_single_quick_pin_item(item, simple_util, reorder_queue)
	local kind = api.trim(tostring(item.kind or "domain"))
	local raw_val = api.trim(tostring(item.value or ""))
	local policy = api.trim(tostring(item.policy or "proxy"))
	local dev_name = api.trim(tostring(item.device_name or ""))
	local dev_token = api.trim(tostring(item.device_token or ""))
	local match_mode = api.trim(tostring(item.match_mode or "suffix"))

	if raw_val == "" then
		return false, "Empty target"
	end

	local g_node = uci_get("@global[0]", "node") or ""
	local is_shunt = (g_node ~= "" and uci_get(g_node, "protocol") == "_shunt")

	if kind == "device" then
		local tok = raw_val
		if not (api.datatypes.macaddr(tok) or api.datatypes.ip4addr(tok) or api.datatypes.ip6addr(tok) or api.datatypes.hostname(tok)) then
			return false, i18n.translate("Not true format, please re-enter!")
		end
		local dev_sfx = make_dev_sec_suffix(tok)
		local norm_k = normalize_lan_source_token(tok)
		if policy == "kernel_bypass" or (not is_shunt and policy == "direct" and norm_k) then
			local bsrc = norm_k or tok
			local kid = "lacl_" .. make_dev_sec_suffix(bsrc)
			if not uci_get(kid) then uci:section(c_config, "lan_acl", kid) end
			uci_set(kid, "enabled", "1")
			uci_set(kid, "source", bsrc)
			uci_set(kid, "policy", "bypass")
			if dev_name ~= "" then uci_set(kid, "remarks", dev_name) end
			return true, {
				kernel_only = true,
				need_kernel_acl = true,
				summary = (dev_name ~= "" and dev_name or bsrc) .. " → ⚡ " .. i18n.translate("Kernel Direct Bypass"),
			}
		end
		local shunt_id = simple_util.ensure_singleton_shunt()
		reconcile_kernel_acl_for_shunt_sources({ tok }, nil)
		local target_out = "_default"
		if policy == "direct" then
			target_out = "_direct"
		elseif policy == "block" then
			target_out = "_blackhole"
		elseif policy:find("^node:") then
			target_out = policy:sub(6)
		end
		local rid = "spl_dev_" .. dev_sfx
		local r_rmk = i18n.translate("Device Policy") .. ": " .. (dev_name ~= "" and dev_name or tok)
		local first_rule_idx, _, after_devdom_idx = get_shunt_rule_anchor_indices(rid)
		first_rule_idx = after_devdom_idx or first_rule_idx
		if not uci_get(rid) then
			uci:section(c_config, "simple_shunt_rule", rid)
		end
		uci_set(rid, "enabled", "1")
		uci_set(rid, "remarks", r_rmk)
		uci_set(rid, "sources", { tok })
		uci_set(rid, "node", target_out)
		if not is_shunt then
			local cur_def = uci_get(shunt_id, "default_node")
			if not cur_def or cur_def == "" or (cur_def ~= "_direct" and cur_def ~= "_blackhole" and not uci_get(cur_def)) then
				local seed_def = (g_node ~= "" and uci_get(g_node) and not (uci_get(g_node, "protocol") or ""):find("^_")) and g_node or simple_util.get_first_proxy_node_id()
				if seed_def then
					uci_set(shunt_id, "default_node", seed_def)
				end
			end
			if uci_get("@global[0]", "dns_mode") ~= "sing-box" then
				uci_set("@global[0]", "dns_mode", "sing-box")
			end
			uci_set("@global[0]", "node", shunt_id)
		end
		if first_rule_idx and reorder_queue then
			reorder_queue[#reorder_queue + 1] = { rid = rid, anchor = first_rule_idx }
		end
		return true, {
			kernel_only = false,
			need_kernel_acl = true,
			need_service_reload = true,
			summary = r_rmk,
		}
	end

	if kind == "device_domain" then
		if dev_token == "" or not (api.datatypes.macaddr(dev_token) or api.datatypes.ip4addr(dev_token) or api.datatypes.ip6addr(dev_token) or api.datatypes.hostname(dev_token)) then
			return false, i18n.translate("Not true format, please re-enter!")
		end
		local norm_src = normalize_lan_source_token(dev_token) or dev_token
		local clean_t = raw_val:lower():gsub("^%*%.", ""):gsub("^%.+", ""):gsub("%.+$", "")
		if clean_t:sub(1, 1) == "[" then
			clean_t = clean_t:match("^%[([^%]]+)%]") or clean_t
		end
		local is_ip_t = false
		local pin_val = ""
		local ip_base, ip_mask = clean_t:match("^([^/]+)/(%d+)$")
		if ip_base and (api.datatypes.ip4addr(ip_base) or api.datatypes.ip6addr(ip_base)) then
			is_ip_t = true
			pin_val = ip_base .. "/" .. ip_mask
		elseif api.datatypes.ip4addr(clean_t) then
			is_ip_t = true
			pin_val = clean_t .. "/32"
		elseif api.datatypes.ip6addr(clean_t) then
			is_ip_t = true
			pin_val = clean_t .. "/128"
		else
			local bare_d = clean_t:gsub("^full:", ""):gsub("^domain:", "")
			if not api.datatypes.hostname(bare_d) then
				return false, i18n.translate("Not true format, please re-enter!")
			end
			if match_mode == "full" or PROTECTED_PUBLIC_SUFFIXES[bare_d] or not bare_d:find("%.", 1, true) then
				pin_val = "full:" .. bare_d
			else
				pin_val = bare_d
			end
		end
		local shunt_id = simple_util.ensure_singleton_shunt()
		reconcile_kernel_acl_for_shunt_sources({ norm_src }, nil)
		if not is_shunt then
			local cur_def = uci_get(shunt_id, "default_node")
			if not cur_def or cur_def == "" or (cur_def ~= "_direct" and cur_def ~= "_blackhole" and not uci_get(cur_def)) then
				local seed_def = (g_node ~= "" and uci_get(g_node) and not (uci_get(g_node, "protocol") or ""):find("^_")) and g_node or simple_util.get_first_proxy_node_id()
				if seed_def then
					uci_set(shunt_id, "default_node", seed_def)
				end
			end
			if uci_get("@global[0]", "dns_mode") ~= "sing-box" then
				uci_set("@global[0]", "dns_mode", "sing-box")
			end
			uci_set("@global[0]", "node", shunt_id)
		end
		local pol_key, target_out, pol_lbl = "prx", "_default", i18n.translate("Proxy")
		if policy == "direct" then
			pol_key, target_out, pol_lbl = "dir", "_direct", i18n.translate("Direct")
		elseif policy == "block" then
			pol_key, target_out, pol_lbl = "blk", "_blackhole", i18n.translate("Block")
		end
		local dev_sfx = make_dev_sec_suffix(norm_src):sub(1, 16)
		local target_rid = "spl_dd_" .. dev_sfx .. "_" .. pol_key
		local list_opt = is_ip_t and "ip_cidrs" or "domains"
		for _, sib_k in ipairs({ "dir", "prx", "blk" }) do
			if sib_k ~= pol_key then
				local sib_rid = "spl_dd_" .. dev_sfx .. "_" .. sib_k
				local sib_sec = uci_get(sib_rid)
				if sib_sec then
					local cur_lst = simple_util.to_array(sib_sec[list_opt])
					local kept = {}
					for _, v in ipairs(cur_lst) do
						if tostring(v):lower() ~= pin_val:lower() then kept[#kept + 1] = v end
					end
					if #kept ~= #cur_lst then
						if #kept > 0 then
							uci_set(sib_rid, list_opt, kept)
						else
							pcall(function() uci:delete(c_config, sib_rid, list_opt) end)
							local other_opt = is_ip_t and "domains" or "ip_cidrs"
							if #simple_util.to_array(uci_get(sib_rid, other_opt)) == 0 then
								pcall(function() uci:delete(c_config, sib_rid) end)
							end
						end
					end
				end
			end
		end
		local existed_dd = (uci_get(target_rid) ~= nil)
		local first_rule_idx = get_shunt_rule_anchor_indices(target_rid)
		if not existed_dd then
			uci:section(c_config, "simple_shunt_rule", target_rid)
		end
		local disp_dev = (dev_name ~= "" and dev_name) or norm_src
		uci_set(target_rid, "enabled", "1")
		uci_set(target_rid, "remarks", i18n.translate("Device Target Rule") .. ": " .. disp_dev .. " [" .. pol_lbl .. "]")
		uci_set(target_rid, "sources", { norm_src })
		uci_set(target_rid, "node", target_out)
		local cur_arr = simple_util.to_array(uci_get(target_rid, list_opt))
		local has_it = false
		for _, v in ipairs(cur_arr) do
			if tostring(v):lower() == pin_val:lower() then has_it = true; break end
		end
		if not has_it then
			cur_arr[#cur_arr + 1] = pin_val
			uci_set(target_rid, list_opt, cur_arr)
		end
		if not existed_dd and first_rule_idx and type(reorder_queue) == "table" then
			reorder_queue[#reorder_queue + 1] = { rid = target_rid, anchor = first_rule_idx }
		end
		return true, {
			kernel_only = false,
			need_kernel_acl = true,
			need_service_reload = true,
			summary = disp_dev .. " + " .. pin_val .. " → " .. pol_lbl,
		}
	end

	local clean_v = raw_val:gsub("^%a[%w%+%-%.]*://", ""):gsub("[/%?#].*$", "")
	if clean_v:sub(1, 1) == "[" then
		clean_v = clean_v:match("^%[([^%]]+)%]") or clean_v
	elseif select(2, clean_v:gsub(":", "")) == 1 then
		clean_v = clean_v:gsub(":%d+$", "")
	end
	clean_v = api.trim(clean_v)
	local is_ip = api.is_ip(clean_v)
	local pin_entry = clean_v
	if not is_ip then
		clean_v = api.get_std_domain(clean_v):lower()
		if clean_v == "" or not api.datatypes.hostname(clean_v) then
			return false, i18n.translate("Not valid domain name, please re-enter!")
		end
		pin_entry = (match_mode == "full" or PROTECTED_PUBLIC_SUFFIXES[clean_v] or not clean_v:find("%.", 1, true)) and ("full:" .. clean_v) or clean_v
	end

	simple_util.ensure_singleton_shunt()
	if true then
		local field = is_ip and "ip_cidrs" or "domains"
		local target_rid, target_rmk
		if policy:find("^rule:") then
			target_rid = policy:sub(6)
			local rsec = uci_get(target_rid)
			if not rsec or rsec[".type"] ~= "simple_shunt_rule" then
				return false, "Target rule not found"
			end
			if item.force_incompatible ~= "1" then
				local incomp = nil
				if tostring(rsec.invert or "0") == "1" then
					incomp = i18n.translate("Inverted rule")
				elseif #simple_util.to_array(rsec.sources) > 0 then
					incomp = i18n.translate("Device-scoped")
				elseif api.trim(tostring(rsec.port or "")) ~= "" then
					incomp = i18n.translate("Port-restricted")
				elseif #simple_util.to_array(rsec.protocol) > 0 then
					incomp = i18n.translate("Protocol-restricted")
				end
				if incomp then
					return false, i18n.translate("Cannot append a general destination to a constrained shunt rule") .. " (" .. incomp .. ")"
				end
			end
			target_rmk = rsec.remarks or target_rid
		elseif policy == "direct" then
			target_rid = "spl_pin_direct"
			target_rmk = i18n.translate("Pinned Direct")
		elseif policy == "block" then
			target_rid = "spl_pin_block"
			target_rmk = i18n.translate("Pinned Block")
		else
			target_rid = "spl_pin_proxy"
			target_rmk = i18n.translate("Pinned Proxy")
		end

		local scrub_ids = {}
		uci_foreach("simple_shunt_rule", function(r)
			local rid = r[".name"] or ""
			if rid ~= "" and rid ~= target_rid and not rid:find("^spl_dev_") then
				scrub_ids[#scrub_ids + 1] = { id = rid, rmk = r.remarks or rid }
			end
		end)
		local migrated_from = {}
		local pin_low = pin_entry:lower()
		local clean_low = clean_v:lower()
		local full_low = "full:" .. clean_low
		local domain_low = "domain:" .. clean_low
		for si = 1, #scrub_ids do
			local prid = scrub_ids[si].id
			local cur = simple_util.to_array(uci_get(prid, field))
			if #cur > 0 then
				local kept, changed = {}, false
				for ci = 1, #cur do
					local x_item = cur[ci]
					local ilow = api.trim(tostring(x_item or "")):lower()
					if ilow == pin_low or ilow == clean_low or ilow == full_low or (not is_ip and ilow == domain_low) then
						changed = true
					else
						kept[#kept + 1] = x_item
					end
				end
				if changed then
					migrated_from[#migrated_from + 1] = scrub_ids[si].rmk
					if #kept > 0 then uci_set(prid, field, kept) else uci_del(prid, field) end
				end
			end
		end

		if not policy:find("^rule:") then
			local p_node = "_default"
			if policy == "direct" then
				p_node = "_direct"
			elseif policy == "block" then
				p_node = "_blackhole"
			else
				p_node = policy:find("^node:") and policy:sub(6) or "_default"
			end
			if not uci_get(target_rid) then
				local _, after_dev_idx = get_shunt_rule_anchor_indices(target_rid)
				if after_dev_idx and reorder_queue then
					reorder_queue[#reorder_queue + 1] = { rid = target_rid, anchor = after_dev_idx }
				end
				uci:section(c_config, "simple_shunt_rule", target_rid)
				uci_set(target_rid, "enabled", "1")
				uci_set(target_rid, "remarks", target_rmk)
				uci_set(target_rid, "node", p_node)
			else
				uci_set(target_rid, "enabled", "1")
				if policy:find("^node:") then
					uci_set(target_rid, "node", p_node)
				end
			end
		end

		local arr = simple_util.to_array(uci_get(target_rid, field))
		local kept_target = {}
		local exists_exact = false
		for ti = 1, #arr do
			local x = arr[ti]
			local xlow = api.trim(tostring(x or "")):lower()
			if xlow == pin_low then
				if not exists_exact then
					exists_exact = true
					kept_target[#kept_target + 1] = pin_entry
				end
			elseif xlow == clean_low or xlow == full_low or (not is_ip and xlow == domain_low) then
			else
				kept_target[#kept_target + 1] = x
			end
		end
		if not exists_exact then
			kept_target[#kept_target + 1] = pin_entry
		end
		uci_set(target_rid, field, kept_target)

		-- Preceding-Rule Shadowing Pre-Check: detect if an earlier global-scope enabled rule intercepts clean_v before target_rid
		local shadowed_by = nil
		if policy:find("^rule:") and match_simple_rule_for_target then
			local target_node = tostring(uci_get(target_rid, "node") or "_default")
			local sug_pol = (target_node == "_direct") and "direct" or ((target_node == "_blackhole") and "block" or "proxy")
			local test_host = (not is_ip) and clean_v or ""
			local test_u32 = (is_ip and ipv4_to_u32) and ipv4_to_u32(clean_v) or nil
			local test_raw_ip = is_ip and clean_v or nil
			local prio_counter = 0
			uci_foreach("simple_shunt_rule", function(pr)
				local prid = pr[".name"] or ""
				if prid == target_rid then
					return false
				end
				if pr.enabled ~= "0" then
					prio_counter = prio_counter + 1
					local has_constraint = (tostring(pr.invert or "0") == "1")
						or (#simple_util.to_array(pr.sources) > 0)
						or (api.trim(tostring(pr.port or "")) ~= "")
						or (#simple_util.to_array(pr.protocol) > 0)
					if not has_constraint then
						local m_ok, m_why = match_simple_rule_for_target(pr, test_host, test_u32, test_raw_ip, false)
						if m_ok then
							shadowed_by = {
								id = prid,
								priority_idx = prio_counter,
								remarks = pr.remarks or prid,
								node = pr.node or "_default",
								reason = m_why or "",
								suggested_top_policy = sug_pol,
							}
							return false
						end
					end
				end
			end)
		end

		local sum_txt = pin_entry .. " → " .. target_rmk
		if #migrated_from > 0 then
			sum_txt = sum_txt .. string.format(" (%s: %s)", i18n.translate("Migrated from"), table.concat(migrated_from, ", "))
		end
		return true, {
			need_service_reload = true,
			migrated_from = migrated_from,
			shadowed_by = shadowed_by,
			summary = sum_txt,
		}
	end

	local sfx = is_ip and "_ip" or "_host"
	local f_direct = "/etc/kwall/rules/direct" .. sfx
	local f_proxy = "/etc/kwall/rules/proxy" .. sfx
	local f_block = "/etc/kwall/rules/block" .. sfx
	modify_rule_list_file(f_direct, pin_entry, policy == "direct")
	modify_rule_list_file(f_block, pin_entry, policy == "block")
	modify_rule_list_file(f_proxy, pin_entry, policy ~= "direct" and policy ~= "block")
	if policy == "direct" then
		uci_set("@global[0]", "use_direct_list", "1")
	elseif policy == "block" then
		uci_set("@global[0]", "use_block_list", "1")
	else
		uci_set("@global[0]", "use_proxy_list", "1")
	end
	local pol_lbl = (policy == "direct") and i18n.translate("Direct List")
		or ((policy == "block") and i18n.translate("Block List") or i18n.translate("Proxy List"))
	return true, {
		need_service_reload = true,
		summary = pin_entry .. " → " .. pol_lbl,
	}
end

local function finalize_quick_pin_commit(reorder_queue, any_kernel_acl, only_kernel_acl)
	local rem_changes = persist_uci_without_procd_reload()
	if type(reorder_queue) == "table" and #reorder_queue > 0 then
		local seen_r = {}
		for _, rq in ipairs(reorder_queue) do
			if rq.rid and rq.anchor and not seen_r[rq.rid] then
				seen_r[rq.rid] = true
				api.sh_uci_reorder(c_config, rq.rid, rq.anchor, true)
			end
		end
		pcall(function() uci:load(c_config) end)
	end
	if only_kernel_acl then
		local hot_ok = hot_reload_kernel_lan_acl(true)
		return rem_changes, (not hot_ok), (hot_ok and "hot_kernel" or "full_reload")
	end
	if any_kernel_acl then
		hot_reload_kernel_lan_acl(false)
	end
	local reload_mode = api.classify_pending_reload_mode(uci)
	local rel = trigger_background_service_reload()
	return rem_changes, rel, (rel and reload_mode or "saved")
end

local function quick_pin_rule()
	local simple_util = require "luci.kwall.util_simple_shunt"
	local item = {
		kind = http.formvalue("kind") or "domain",
		value = http.formvalue("value") or "",
		policy = http.formvalue("policy") or "proxy",
		device_name = http.formvalue("device_name") or "",
		device_token = http.formvalue("device_token") or "",
		match_mode = http.formvalue("match_mode") or "suffix",
	}
	if api.trim(item.value) == "" then
		http_write_json({ ok = false, message = "Empty target" })
		return
	end
	local undo_token = save_quick_pin_undo_snapshot()
	local reorder_queue = {}
	local ok_p, info = apply_single_quick_pin_item(item, simple_util, reorder_queue)
	if not ok_p then
		http_write_json({ ok = false, message = tostring(info) })
		return
	end
	local rem_changes, rel, rmode = finalize_quick_pin_commit(reorder_queue, info.need_kernel_acl, info.kernel_only)
	http_write_json({
		ok = true,
		undo_token = undo_token,
		reloaded = rel,
		reload_mode = rmode,
		uci_changes_count = rem_changes,
		migrated_from = info.migrated_from,
		shadowed_by = info.shadowed_by,
		summary = info.summary,
	})
end

local function batch_quick_pin_rules()
	local simple_util = require "luci.kwall.util_simple_shunt"
	local raw_items = http.formvalue("items") or ""
	local parsed = jsonParse(raw_items)
	if type(parsed) ~= "table" or #parsed == 0 then
		http_write_json({ ok = false, message = i18n.translate("Staged rule queue is empty.") })
		return
	end
	if #parsed > 50 then
		http_write_json({ ok = false, message = i18n.translate("Batch limit exceeded (max 50 rules per apply).") })
		return
	end
	local undo_token = save_quick_pin_undo_snapshot()
	local reorder_queue = {}
	local summaries = {}
	local any_kernel = false
	local any_service = false
	for _, it in ipairs(parsed) do
		if type(it) == "table" then
			local ok_p, info = apply_single_quick_pin_item(it, simple_util, reorder_queue)
			if not ok_p then
				http_write_json({ ok = false, message = tostring(info) })
				return
			end
			if info.need_kernel_acl then any_kernel = true end
			if not info.kernel_only then any_service = true end
			summaries[#summaries + 1] = info.summary
		end
	end
	if #summaries == 0 then
		http_write_json({ ok = false, message = i18n.translate("Staged rule queue is empty.") })
		return
	end
	local rem_changes, rel, rmode = finalize_quick_pin_commit(reorder_queue, any_kernel, (any_kernel and not any_service))
	local sum_head = string.format(i18n.translate("Applied %d staged shunt rules"), #summaries)
	http_write_json({
		ok = true,
		count = #summaries,
		undo_token = undo_token,
		reloaded = rel,
		reload_mode = rmode,
		uci_changes_count = rem_changes,
		summaries = summaries,
		summary = sum_head,
	})
end

local function shunt_dryrun()
	local raw_q = api.trim(http.formvalue("target") or "")
	if raw_q == "" then
		http_write_json({ ok = false, message = i18n.translate("Please enter a domain name, URL, or IP address.") })
		return
	end
	local stripped = raw_q:gsub("^%a[%w%+%-%.]*://", ""):gsub("[/%?#].*$", ""):gsub("^[^@]+@", "")
	if stripped:sub(1, 1) == "[" then
		stripped = stripped:match("^%[([^%]]+)%]") or stripped
	elseif select(2, stripped:gsub(":", "")) == 1 then
		stripped = stripped:gsub(":%d+$", "")
	end
	stripped = api.trim(stripped)

	local is_ip_target = false
	local clean_target = ""
	if api.is_ip(stripped) then
		is_ip_target = true
		clean_target = stripped
	else
		clean_target = api.get_std_domain(stripped):lower()
		if clean_target == "" or not api.datatypes.hostname(clean_target) then
			http_write_json({ ok = false, message = i18n.translate("Not valid domain name, please re-enter!") })
			return
		end
	end

	local simple_util = require "luci.kwall.util_simple_shunt"
	local shunt_id = simple_util.ensure_singleton_shunt()
	local snode = uci_get(shunt_id) or {}
	local eff_def = simple_util.get_effective_default_node(snode)
	local node_map = build_node_remark_map()
	local is_rh = api.is_returnhome_mode()
	local want_detail = (http.formvalue("detail") == "1")
	local want_resolve = (http.formvalue("resolve") == "1")
	local resolved_ip = nil
	local resolved_fakeip = false
	if want_resolve and not is_ip_target then
		-- Manual on-demand DNS lookup bounded to 1.5s via local resolver (never auto-fired)
		local nsl_cmd = "nslookup " .. util.shellquote(clean_target) .. " 127.0.0.1 2>/dev/null"
		local nsl_out = luci.sys.exec("timeout 2 " .. nsl_cmd .. " 2>/dev/null || " .. nsl_cmd) or ""
		local seen_127 = false
		for line in nsl_out:gmatch("[^\r\n]+") do
			if line:find("127%.0%.0%.1") then
				seen_127 = true
			elseif seen_127 then
				local cand_ip = line:match("Address[^:]*:%s*([%d%.]+)")
				if cand_ip and api.datatypes.ip4addr(cand_ip) and cand_ip ~= "127.0.0.1" and cand_ip ~= "0.0.0.0" then
					if cand_ip:find("^198%.1[89]%.") then
						resolved_fakeip = true
					else
						resolved_ip = cand_ip
						break
					end
				end
			end
		end
	end
	local ip_u32 = (is_ip_target and ipv4_to_u32(clean_target)) or (resolved_ip and ipv4_to_u32(resolved_ip)) or nil
	local rule_trace = want_detail and {} or nil
	local indeterminate_count = 0

	local function resolve_disp(nid, auto_kw)
		if not nid or nid == "" or nid == "_default" then nid = eff_def end
		if nid == "_direct" then return i18n.translate("Direct Connection"), "direct" end
		if nid == "_blackhole" then return i18n.translate("Blackhole (Block)"), "block" end
		if api.is_dynamic_shunt_target(nid) then
			local cands = api.get_dynamic_shunt_candidates(nid, auto_kw, 2)
			local grp_name = (nid == "_ai_sticky") and i18n.translate("AI Anti-Ban Sticky") or (node_map["spl-" .. nid:gsub("^_", ""):gsub("_", "-")] or nid)
			if cands and #cands > 0 then
				return grp_name .. " → " .. (node_map[cands[1]] or cands[1]), "proxy"
			end
			return grp_name, "proxy"
		end
		return node_map[nid] or nid, "proxy"
	end

	local raw_src_dev = api.trim(http.formvalue("source") or "")
	local src_aliases = {}
	local src_ip_u32 = nil
	local port_exempt_note = nil
	if raw_src_dev ~= "" then
		src_aliases[raw_src_dev:lower()] = true
		local _, by_mac, by_ip = api.get_lan_devices()
		local ldev = (by_mac and by_mac[raw_src_dev:upper()]) or (by_ip and by_ip[raw_src_dev])
		if ldev then
			if ldev.mac and ldev.mac ~= "" then src_aliases[ldev.mac:lower()] = true end
			if ldev.ip and ldev.ip ~= "" then
				src_aliases[ldev.ip:lower()] = true
				src_ip_u32 = ipv4_to_u32(ldev.ip)
			end
			if ldev.name and ldev.name ~= "" then src_aliases[ldev.name:lower()] = true end
		elseif api.datatypes.ip4addr(raw_src_dev) then
			src_ip_u32 = ipv4_to_u32(raw_src_dev)
		end

		local lan_mode = uci_get("@global[0]", "lan_access_mode") or "default"
		local hit_krule = nil
		uci_foreach("lan_acl", function(a)
			if hit_krule or a.enabled == "0" or not a.source or a.source == "" then return end
			local asrc = a.source:lower()
			if src_aliases[asrc] or (src_ip_u32 and asrc:find("/") and ipv4_in_cidr(src_ip_u32, asrc)) then
				hit_krule = a
			end
		end)
		local kpol = hit_krule and hit_krule.policy or "none"
		if kpol == "bypass" then
			http_write_json({
				ok = true,
				target = clean_target,
				stage = 0,
				matched_rule_id = "",
				matched_rule = "⚡ " .. i18n.translate("Kernel Direct Bypass"),
				matched_detail = "nftables O(1)",
				verdict = "direct",
				outbound = i18n.translate("Kernel Direct Bypass (FlowOffload / NAT1)"),
			})
			return
		elseif lan_mode == "whitelist" and kpol ~= "whitelist" and kpol ~= "port_exempt" then
			http_write_json({
				ok = true,
				target = clean_target,
				stage = 0,
				matched_rule_id = "",
				matched_rule = "🛡 " .. i18n.translate("Whitelist Proxy Mode"),
				matched_detail = i18n.translate("Not Whitelisted (Kernel Direct)"),
				verdict = "direct",
				outbound = i18n.translate("Kernel Direct (Unwhitelisted)"),
			})
			return
		elseif kpol == "port_exempt" then
			port_exempt_note = string.format("TCP %s", hit_krule.tcp_ports or "80,443")
		end
	end

	local matched_rule_id = ""
	local matched_rule = ""
	local matched_detail = ""
	local stage = 3
	local verdict = "proxy"
	local outbound_lbl = ""

	local takeover = ((snode.simple_takeover or "1") ~= "0")
	local def_lbl_dry, def_v_dry = resolve_disp(eff_def, nil)
	local function apply_dry_cl(cl_hit)
		if not cl_hit then return false end
		if cl_hit.verdict == "proxy" and def_v_dry ~= "proxy" and takeover then
			return false
		end
		stage = 2
		matched_rule = cl_hit.rule
		matched_detail = cl_hit.detail or "Pre-Match List"
		if cl_hit.verdict == "block" then
			verdict = "block"
			outbound_lbl = i18n.translate("Blackhole (Block)")
		elseif cl_hit.verdict == "direct" then
			verdict = "direct"
			outbound_lbl = i18n.translate("Direct Connection")
		else
			verdict = def_v_dry
			outbound_lbl = def_lbl_dry
		end
		return true
	end

	-- 1) Block list always has top priority
	apply_dry_cl(match_custom_rule_lists(clean_target, is_ip_target, nil, {
		is_returnhome = is_rh,
		phase = "block",
		use_block = takeover or (uci_get("@global[0]", "use_block_list") ~= "0"),
	}))

	-- 2) Request network/port & WebRTC STUN guard (UDP 3478/5349 ahead of device/direct rules)
	local req_net = api.trim(http.formvalue("network") or "tcp"):lower()
	if req_net ~= "udp" then req_net = "tcp" end
	local req_port = tonumber(http.formvalue("port")) or 443
	if req_port < 1 or req_port > 65535 then req_port = 443 end
	local sniff_proto = (req_net == "udp" and req_port == 443 and "quic")
		or (req_port == 53 and "dns")
		or (req_net == "udp" and (req_port == 3478 or req_port == 5349 or req_port == 19302) and "stun")
		or (req_net == "tcp" and req_port == 443 and "tls")
		or (req_net == "tcp" and req_port == 80 and "http") or ""
	local udp_drop = tostring(uci_get("@global_singbox[0]", "udp_proxy_drop_ports") or uci_get("@global_forwarding[0]", "udp_proxy_drop_ports") or "443")
	local quic_drop_enabled = (udp_drop:find("443", 1, true) ~= nil) or (snode.block_quic == "1")

	if matched_rule == "" and not is_rh and req_net == "udp" and (req_port == 3478 or req_port == 5349)
		and uci_get("@global_forwarding[0]", "webrtc_leak_guard") ~= "0" and def_v_dry == "proxy" then
		matched_rule = "🛡 " .. i18n.translate("WebRTC Real-IP Leak Protection")
		matched_detail = "UDP:" .. tostring(req_port) .. " (STUN)"
		stage = 1
		verdict = def_v_dry
		outbound_lbl = def_lbl_dry
	end

	local matched_node_id = eff_def
	local matched_warp_exit = (snode.default_warp_exit == "1")
	local indexed_rules = {}
	local deferred_geoip_rules = {}
	local r_seq = 0
	uci_foreach("simple_shunt_rule", function(r)
		if r.enabled == "0" or not r.node or r.node == "" then return end
		r_seq = r_seq + 1
		local r_srcs = simple_util.to_array(r.sources)
		local r_doms = simple_util.to_array(r.domains)
		local r_rs = simple_util.to_array(r.rule_sets)
		local has_dom_or_geosite = (#r_doms > 0)
		local has_geoip = false
		for _, rs in ipairs(r_rs) do
			local rl = tostring(rs or ""):lower()
			if rl:find("^geoip") then has_geoip = true else has_dom_or_geosite = true end
		end
		local defer_geoip = (r.invert ~= "1") and has_dom_or_geosite and has_geoip and (#r_srcs == 0)
		local entry = { r = r, pos = r_seq, r_srcs = r_srcs, has_src = (#r_srcs > 0), defer_geoip = defer_geoip }
		indexed_rules[#indexed_rules + 1] = entry
		if defer_geoip then deferred_geoip_rules[#deferred_geoip_rules + 1] = entry end
	end)

	local eff_ip_str = is_ip_target and clean_target or resolved_ip
	local trace_seen = {}
	local function push_trace(pos, rid, title, status, reason, out_txt)
		if not rule_trace or #rule_trace >= 30 then return end
		local key = tostring(rid or pos) .. ":" .. tostring(status)
		if status ~= "matched" and trace_seen[rid] then return end
		trace_seen[rid] = status
		rule_trace[#rule_trace + 1] = {
			pos = pos,
			id = rid,
			title = title,
			status = status,
			reason = reason or "",
			outbound = out_txt or "",
		}
	end

	local function eval_rule_group(want_src, deferred_only)
		local list = deferred_only and deferred_geoip_rules or indexed_rules
		for _, item in ipairs(list) do
			local r = item.r
			local rid = r[".name"] or ("#" .. item.pos)
			local r_title = string.format("#%d %s", item.pos, r.remarks or rid)
			local r_out_lbl = select(1, resolve_disp(r.node, r.auto_keyword))
			if matched_rule ~= "" then
				if rule_trace and not deferred_only and item.has_src == want_src then
					push_trace(item.pos, rid, r_title, "skipped", i18n.translate("Skipped (earlier rule already matched)"), r_out_lbl)
				end
			elseif deferred_only or item.has_src == want_src then
				local src_hit_tok = nil
				if item.has_src then
					if raw_src_dev ~= "" then
						for _, sl in ipairs(item.r_srcs) do
							for tk in tostring(sl):gmatch("%S+") do
								local tl = tk:lower()
								if src_aliases[tl] or (src_ip_u32 and tl:find("/") and ipv4_in_cidr(src_ip_u32, tl)) then
									src_hit_tok = tk
									break
								end
							end
							if src_hit_tok then break end
						end
					elseif rule_trace then
						-- Check if destination/port/proto would otherwise match this device rule -> indeterminate!
						local has_dest_c = (#simple_util.to_array(r.rule_sets) > 0)
							or (#simple_util.to_array(r.rule_set_urls) > 0)
							or (#simple_util.to_array(r.domains) > 0)
							or (#simple_util.to_array(r.ip_cidrs) > 0)
						local pot_ok = (not has_dest_c) or select(1, match_simple_rule_for_target(
							r,
							not is_ip_target and clean_target or nil,
							ip_u32,
							eff_ip_str,
							false
						))
						if pot_ok then
							indeterminate_count = indeterminate_count + 1
							push_trace(item.pos, rid, r_title, "indeterminate", i18n.translate("Missing source device input (select a LAN device to verify if this device policy intercepts first)"), r_out_lbl)
						else
							push_trace(item.pos, rid, r_title, "not_matched", i18n.translate("Target condition not matched"), r_out_lbl)
						end
					end
				end
				if item.has_src and raw_src_dev ~= "" and not src_hit_tok and rule_trace then
					push_trace(item.pos, rid, r_title, "not_matched", i18n.translate("Source device does not match"), r_out_lbl)
				end
				if (not item.has_src) or src_hit_tok then
					local has_dest_cond = (#simple_util.to_array(r.rule_sets) > 0)
						or (#simple_util.to_array(r.rule_set_urls) > 0)
						or (#simple_util.to_array(r.domains) > 0)
						or (#simple_util.to_array(r.ip_cidrs) > 0)
					local ok, why = false, nil
					local fail_why = nil
					if deferred_only then
						if eff_ip_str and is_ip_in_chnroute(ip_u32 or eff_ip_str) then
							ok, why = true, "geoip/cn (deferred)"
						end
					elseif item.has_src and not has_dest_cond then
						ok = true
						why = "device: " .. src_hit_tok
					else
						ok, why = match_simple_rule_for_target(
							r,
							not is_ip_target and clean_target or nil,
							ip_u32,
							eff_ip_str,
							item.defer_geoip
						)
						if ok and src_hit_tok then
							why = "device: " .. src_hit_tok .. " + " .. (why or "")
						end
					end
					if ok and r.network and r.network ~= "" and r.network ~= "tcp,udp" and r.network:lower() ~= req_net then
						ok = false
						fail_why = string.format(i18n.translate("Protocol mismatch (requires %s)"), tostring(r.network):upper())
					end
					if ok and r.port and api.trim(tostring(r.port)) ~= "" then
						local p_hit = false
						for ptok in tostring(r.port):gmatch("[^,%s]+") do
							local p1, p2 = ptok:match("^(%d+)[:%-](%d+)$")
							if p1 and p2 then
								if req_port >= tonumber(p1) and req_port <= tonumber(p2) then p_hit = true; break end
							elseif tonumber(ptok) == req_port then
								p_hit = true; break
							end
						end
						if not p_hit then
							ok = false
							fail_why = string.format(i18n.translate("Port mismatch (requires %s)"), tostring(r.port))
						end
					end
					if ok then
						matched_rule_id = r[".name"]
						matched_rule = r_title
						matched_detail = why or ""
						stage = item.has_src and 1 or 3
						matched_node_id = (r.node and r.node ~= "_default") and r.node or eff_def
						matched_warp_exit = (r.warp_exit == "1")
						outbound_lbl, verdict = resolve_disp(r.node, r.auto_keyword)
						if rule_trace then
							trace_seen[rid] = nil
							push_trace(item.pos, rid, r_title, "matched", matched_detail ~= "" and matched_detail or i18n.translate("Matched"), outbound_lbl)
						end
					elseif rule_trace and not deferred_only then
						local miss_note = fail_why or ((not eff_ip_str and (#simple_util.to_array(r.ip_cidrs) > 0 or item.defer_geoip)) and i18n.translate("Domain not matched (enable DNS Resolve mode to test IP/GeoIP rules)") or i18n.translate("Not matched"))
						push_trace(item.pos, rid, r_title, "not_matched", miss_note, r_out_lbl)
					end
				end
			end
		end
	end

	if matched_rule == "" and takeover then
		eval_rule_group(true, false)
	end

	-- 3) Pre-Match direct_host/ip & user proxy_host/ip (or all custom lists in Hybrid Mode)
	if matched_rule == "" then
		local pre_opts = takeover and { is_returnhome = is_rh, phase = "pre_shunt" } or {
			is_returnhome = is_rh,
			phase = "all",
			use_block = (uci_get("@global[0]", "use_block_list") ~= "0"),
			use_direct = (uci_get("@global[0]", "use_direct_list") ~= "0"),
			use_proxy = (uci_get("@global[0]", "use_proxy_list") ~= "0"),
		}
		apply_dry_cl(match_custom_rule_lists(clean_target, is_ip_target, nil, pre_opts))
	end

	-- 4) General scenario shunt channels (+ device rules in Hybrid Mode)
	if matched_rule == "" then
		if not takeover then eval_rule_group(true, false) end
		eval_rule_group(false, false)
	end

	-- 5) Stock proxy_host/ip fallback in Full Takeover
	if matched_rule == "" and takeover then
		apply_dry_cl(match_custom_rule_lists(clean_target, is_ip_target, nil, { is_returnhome = is_rh, phase = "post_shunt" }))
	end

	-- 6) Deferred GeoIP rules (evaluated after all domain & stock proxy rules, matching Sing-Box Phase 8)
	if matched_rule == "" and #deferred_geoip_rules > 0 then
		eval_rule_group(false, true)
	end

	if matched_rule == "" then
		stage = 4
		local is_chn_ip = (eff_ip_str ~= nil) and is_ip_in_chnroute(ip_u32 or eff_ip_str) or false
		local is_cn_dom = (not is_ip_target) and simple_util.is_cn_dns_fallback_enabled(snode)
			and (clean_target:match("%.cn$") or domain_in_list_file(clean_target, "/usr/share/kwall/rules/chnlist"))
		if not is_rh and (is_chn_ip or is_cn_dom) then
			matched_rule = i18n.translate("Mainland China Domestic Fallback")
			matched_detail = is_chn_ip and "chnroute" or "geosite/cn"
			verdict = "direct"
			outbound_lbl = i18n.translate("Direct Connection")
		elseif is_rh then
			matched_rule = "Final (" .. i18n.translate("Return-to-China Scenario") .. ")"
			verdict = "direct"
			outbound_lbl = i18n.translate("Direct Connection")
		else
			matched_rule = "Final (" .. i18n.translate("Default Outbound") .. ")"
			outbound_lbl, verdict = resolve_disp(eff_def, nil)
		end
	end

	-- 7) Apply QUIC UDP 443 reject ONLY when traffic is proxy-bound (domestic Direct HTTP/3 QUIC stays untouched!)
	if req_net == "udp" and req_port == 443 and quic_drop_enabled and verdict == "proxy" then
		http_write_json({
			ok = true,
			target = clean_target,
			network = req_net,
			port = req_port,
			sniff_protocol = "QUIC",
			stage = stage,
			matched_rule_id = matched_rule_id,
			matched_rule = "🛡 " .. i18n.translate("QUIC Anti-Censorship Reject (UDP 443 -> HTTPS TCP Fallback)"),
			matched_detail = matched_rule ~= "" and (matched_rule .. " · UDP:443") or "UDP:443 (Sniff: QUIC)",
			verdict = "block",
			outbound = i18n.translate("Reject UDP 443 (Browser Auto-Fallbacks to TCP 443)"),
			outbound_chain = { "UDP:443 (QUIC)", i18n.translate("Reject -> Force TCP/TLS") },
		})
		return
	end

	local hop_chain = {}
	if verdict == "proxy" then
		local leaf_sec = (matched_node_id and not matched_node_id:find("^_")) and uci_get(matched_node_id) or nil
		if leaf_sec then
			local cp = tostring(leaf_sec.chain_proxy or "")
			if cp == "1" and leaf_sec.preproxy_node and leaf_sec.preproxy_node ~= "" then
				hop_chain[#hop_chain + 1] = node_map[leaf_sec.preproxy_node] or leaf_sec.preproxy_node
				hop_chain[#hop_chain + 1] = outbound_lbl
			elseif cp == "2" and leaf_sec.to_node and leaf_sec.to_node ~= "" then
				hop_chain[#hop_chain + 1] = outbound_lbl
				hop_chain[#hop_chain + 1] = node_map[leaf_sec.to_node] or leaf_sec.to_node
			elseif cp == "warp" then
				hop_chain[#hop_chain + 1] = outbound_lbl
				hop_chain[#hop_chain + 1] = "Cloudflare WARP"
			else
				hop_chain[#hop_chain + 1] = outbound_lbl
			end
		else
			hop_chain[#hop_chain + 1] = outbound_lbl
		end
		if (matched_warp_exit or uci_get("@global[0]", "warp_clean_exit") == "1") and hop_chain[#hop_chain] ~= "Cloudflare WARP" then
			hop_chain[#hop_chain + 1] = "Cloudflare WARP"
			outbound_lbl = outbound_lbl .. " → WARP"
		end
	else
		hop_chain[1] = outbound_lbl
	end
	if port_exempt_note then
		matched_detail = (matched_detail ~= "" and (matched_detail .. " · ") or "") .. "🎮 " .. port_exempt_note
	end
	http_write_json({
		ok = true,
		target = clean_target,
		is_ip_target = is_ip_target,
		ip_only_sniff_hint = is_ip_target and true or nil,
		resolved_ip = resolved_ip,
		resolved_fakeip = resolved_fakeip or nil,
		indeterminate_count = (want_detail and indeterminate_count > 0) and indeterminate_count or nil,
		rule_trace = rule_trace,
		network = req_net,
		port = req_port,
		sniff_protocol = sniff_proto:upper(),
		stage = stage,
		matched_rule_id = matched_rule_id,
		matched_rule = matched_rule,
		matched_detail = matched_detail,
		verdict = verdict,
		outbound = outbound_lbl,
		outbound_chain = hop_chain,
	})
end

local function add_overlay_direct()
	local cidr = api.trim(http.formvalue("cidr") or "")
	local ip, mask = cidr:match("^([%d%.]+)/(%d+)$")
	local mnum = tonumber(mask)
	if not ip or not api.datatypes.ip4addr(ip) or not mnum or mnum < 8 or mnum > 32 then
		http_write_json({ ok = false, message = i18n.translate("Invalid IPv4 CIDR subnet.") })
		return
	end
	local lan_file = "/etc/kwall/rules/lanlist_ipv4"
	if not fs.access(lan_file) and fs.access("/usr/share/kwall/rules/lanlist_ipv4") then
		fs.mkdirr("/etc/kwall/rules")
		luci.sys.call("cp -f /usr/share/kwall/rules/lanlist_ipv4 " .. util.shellquote(lan_file))
	end
	local cur = fs.readfile(lan_file) or ""
	for ln in cur:gmatch("[^\r\n]+") do
		if api.trim(ln) == cidr then
			http_write_json({ ok = true, existed = true, cidr = cidr })
			return
		end
	end
	local sep = (cur == "" or cur:sub(-1) == "\n") and "" or "\n"
	fs.writefile(lan_file, cur .. sep .. cidr .. "\n")
	local hot = false
	if api.get_cache_var("ENABLED_DEFAULT_ACL") == "1" then
		hot = (luci.sys.call(string.format("nft add element inet %s kwl_lan { %s } >/dev/null 2>&1", appname, cidr)) == 0)
	end
	if api.sync_hot_reload_firewall_snapshot then
		pcall(api.sync_hot_reload_firewall_snapshot, true)
	end
	http_write_json({ ok = true, cidr = cidr, hot = hot })
end

-- =============================================================================
-- r444: Subscription 2-in-1 Drawer & Node Quick-Edit Drawer Endpoints
-- =============================================================================

M.copy_simple_shunt_rule = copy_simple_shunt_rule
M.init_simple_shunt_presets = init_simple_shunt_presets

local function topology_data()
	local i18n = require "luci.i18n"
	local simple_util = require "luci.kwall.util_simple_shunt"
	local g_enabled = (uci_get("@global[0]", "enabled") == "1")
	local default_acl_on = (api.get_cache_var("ENABLED_DEFAULT_ACL") == "1")
	local fo_enable = (uci_get("@global[0]", "failover_enable") == "1")
	local fo_active = default_acl_on and (api.get_cache_var("FAILOVER_ACTIVE") == "1")
	local fo_target = fo_active and (api.get_cache_var("FAILOVER_TARGET") or "") or ""
	local cfg_node = uci_get("@global[0]", "node") or ""
	local shunt_id = simple_util.ensure_singleton_shunt()
	local shunt_sec = (shunt_id and uci_get(shunt_id)) or {}
	local is_shunt = (cfg_node ~= "" and uci_get(cfg_node, "protocol") == "_shunt")
	local is_rh = api.is_returnhome_mode()
	local rtt_map = api.read_smart_rtt_map("socks_failover")
	local score_map = api.read_smart_score_map and api.read_smart_score_map("socks_failover") or {}

	local clash_port = default_acl_on and api.get_cache_var("CLASH_API_PORT") or nil
	local proxies_data = (g_enabled and clash_port and clash_port ~= "") and clash_api_request("GET", "/proxies") or nil
	local proxies_map = (proxies_data and type(proxies_data.proxies) == "table") and proxies_data.proxies or nil
	local conns_data = (g_enabled and clash_port and clash_port ~= "") and clash_api_request("GET", "/connections") or nil
	local live_conns = (conns_data and type(conns_data.connections) == "table") and conns_data.connections or nil

	local valid_nodes_map = {}
	local nodes_list = {}
	for _, v in ipairs(api.get_valid_nodes()) do
		if v.node_type == "normal" then
			local rec = rtt_map[v.id]
			local srec = score_map[v.id]
			local ms = (rec and rec.stage ~= "fail" and tonumber(rec.rtt)) or (srec and tonumber(srec.rtt)) or 0
			local sc = (srec and srec.score and srec.score > 0) and srec.score or api.compute_fallback_smart_score(ms, (rec and rec.stage) or "http")
			local nobj = {
				id = v.id,
				remark = v.remarks or v.remark or v.id,
				full_remark = v.remark or v.remarks or v.id,
				group = (v.group and v.group ~= "") and v.group or i18n.translate("default"),
				type = v.type or "",
				protocol = (v.protocol and v.protocol ~= "") and v.protocol:upper() or (v.type or "PROXY"),
				rtt = ms,
				score = sc,
				degraded = (srec and srec.degraded) and true or false,
			}
			valid_nodes_map[v.id] = nobj
			nodes_list[#nodes_list + 1] = nobj
		end
	end

	-- Helper: walk Clash API selector/urltest chain down to actual physical node ID
	local function extract_node_id_from_tag(tag)
		if not tag or tag == "" then return nil end
		if tag == "direct" or tag == "direct-out" then return "_direct" end
		if tag == "block" or tag == "block-out" then return "_blackhole" end
		local stripped = tag:match("^kwl%-fo%-(.+)$")
			or tag:match("^kwl%-live%-(.+)$")
			or tag:match("^spl%-(.+)$")
		if stripped and valid_nodes_map[stripped] then return stripped end
		if valid_nodes_map[tag] then return tag end
		return nil
	end

	local function resolve_clash_chain_to_node_id(start_tag)
		if not proxies_map or not start_tag or not proxies_map[start_tag] then return nil end
		local cur = start_tag
		local seen = {}
		for _ = 1, 8 do
			if seen[cur] then break end
			seen[cur] = true
			local nid = extract_node_id_from_tag(cur)
			if nid then return nid end
			local p = proxies_map[cur]
			if not p or not p.now or p.now == "" or p.now == cur then break end
			cur = p.now
		end
		return extract_node_id_from_tag(cur)
	end

	local pools = {}
	local pool_label_map = {}
	local pool_first_cand = {}
	if not is_rh then
		local ai_cands = api.get_ai_sticky_candidates(8)
		pool_first_cand["_ai_sticky"] = ai_cands[1]
		pool_label_map["_ai_sticky"] = i18n.translate("AI Anti-Ban Sticky")
		pools[#pools + 1] = {
			key = "_ai_sticky",
			label = pool_label_map["_ai_sticky"],
			count = #ai_cands,
			now = resolve_clash_chain_to_node_id("spl-ai-sticky") or ai_cands[1],
		}
		for _, dt in ipairs(api.DYNAMIC_SHUNT_TARGETS or {}) do
			if dt.key ~= "_auto_keyword" then
				local cands = api.get_dynamic_shunt_candidates(dt.key, nil, 12)
				local ptag = "spl-" .. dt.key:gsub("^_", ""):gsub("_", "-")
				pool_first_cand[dt.key] = cands[1]
				pool_label_map[dt.key] = i18n.translate(dt.label)
				pools[#pools + 1] = {
					key = dt.key,
					label = pool_label_map[dt.key],
					count = #cands,
					now = resolve_clash_chain_to_node_id(ptag) or cands[1],
				}
			end
		end
	end

	-- Effective default outbound resolution
	local eff_def = simple_util.get_effective_default_node(shunt_sec)
	local def_is_fo = is_shunt and (fo_active or fo_enable) and (fo_target == "shunt" or api.get_cache_var("FAILOVER_SHUNT_NODE") == shunt_id or fo_enable)
	if is_shunt and fo_active and (fo_target == "shunt" or api.get_cache_var("FAILOVER_SHUNT_NODE") == shunt_id) then
		eff_def = api.get_cache_var("socks_failover") or eff_def
	end
	local live_def = resolve_clash_chain_to_node_id("kwl-spl-def") or eff_def
	if not live_def or live_def == "" then
		live_def = nodes_list[1] and nodes_list[1].id or "_direct"
	end

	-- 1) Build Direct & Block Summary Lanes
	local cl_ui = simple_util.inspect_custom_rule_lists_ui and simple_util.inspect_custom_rule_lists_ui() or { counts = {}, builtin_counts = {} }
	local u_cnt = cl_ui.counts or {}
	local b_cnt = cl_ui.builtin_counts or {}
	local bypass_dev_cnt = 0
	uci_foreach("lan_acl", function(a)
		if a.enabled ~= "0" and a.policy == "bypass" then bypass_dev_cnt = bypass_dev_cnt + 1 end
	end)

	local direct_lanes = {
		{
			id = "dir_lan",
			title = i18n.translate("LAN & Private Subnets"),
			expr = "ip_is_private · lanlist" .. (bypass_dev_cnt > 0 and string.format(" · %d %s", bypass_dev_cnt, i18n.translate("Bypass Devices")) or ""),
			target = "direct",
		},
	}
	local dir_dom_tot = (u_cnt.direct_host or 0) + (not is_rh and (b_cnt.direct_host or 0) or 0)
	local dir_ip_tot = (u_cnt.direct_ip or 0) + (not is_rh and (b_cnt.direct_ip or 0) or 0)
	if dir_dom_tot > 0 or dir_ip_tot > 0 then
		direct_lanes[#direct_lanes + 1] = {
			id = "dir_custom",
			title = i18n.translate("Direct Baseline & User Whitelist"),
			expr = string.format("direct_host (%d) · direct_ip (%d)", dir_dom_tot, dir_ip_tot),
			target = "direct",
		}
	end

	local blk_tot = (u_cnt.block_host or 0) + (u_cnt.block_ip or 0)
	if blk_tot > 0 then
		direct_lanes[#direct_lanes + 1] = {
			id = "blk_custom",
			title = i18n.translate("Custom Block List"),
			expr = string.format("block_host (%d) · block_ip (%d)", u_cnt.block_host or 0, u_cnt.block_ip or 0),
			target = "block",
		}
	end

	-- 2) Build Proxy (and Shunt-Direct / Shunt-Block) Lanes
	local proxy_lanes = {}
	local leaf_order = {}
	local leaf_counts = {}
	local function touch_leaf(lid)
		if not lid or lid == "" then lid = "_direct" end
		if not leaf_counts[lid] then
			leaf_counts[lid] = 0
			leaf_order[#leaf_order + 1] = lid
		end
		leaf_counts[lid] = leaf_counts[lid] + 1
		return lid
	end

	if is_shunt then
		-- User Custom Proxy Lists (matched ahead of scenario channels)
		local u_prx_tot = (u_cnt.proxy_host or 0) + (u_cnt.proxy_ip or 0)
		if u_prx_tot > 0 then
			local lid = touch_leaf(live_def)
			proxy_lanes[#proxy_lanes + 1] = {
				id = "lane_user_proxy",
				rule_title = i18n.translate("User Force-Proxy Lists"),
				rule_expr = string.format("proxy_host (%d) · proxy_ip (%d)", u_cnt.proxy_host or 0, u_cnt.proxy_ip or 0),
				group_title = i18n.translate("Default Outbound"),
				badge = def_is_fo and i18n.translate("Smart Optimal") or i18n.translate("Follow Default"),
				badge_tone = def_is_fo and "amber" or "slate",
				scope = "default",
				rule_id = "",
				raw_target = shunt_sec.default_node or "",
				can_switch = true,
				leaf_id = lid,
			}
		end

		uci_foreach("simple_shunt_rule", function(r)
			if r.enabled == "0" then return end
			local rid = r[".name"] or ""
			if rid == "" then return end
			local rnode = r.node or "_default"
			local summary = simple_util.summarize_rule(r)
			if rnode == "_direct" then
				direct_lanes[#direct_lanes + 1] = {
					id = "dir_rule_" .. rid,
					title = r.remarks or rid,
					expr = summary,
					target = "direct",
				}
				return
			elseif rnode == "_blackhole" then
				direct_lanes[#direct_lanes + 1] = {
					id = "blk_rule_" .. rid,
					title = r.remarks or rid,
					expr = summary,
					target = "block",
				}
				return
			end

			local resolved_leaf = resolve_clash_chain_to_node_id("kwl-rule-" .. rid)
			local badge_txt = i18n.translate("Manual")
			local badge_tone = "blue"
			local grp_sub = ""
			if rnode == "_default" then
				resolved_leaf = resolved_leaf or live_def
				badge_txt = def_is_fo and i18n.translate("Smart Optimal") or i18n.translate("Follow Default")
				badge_tone = def_is_fo and "amber" or "slate"
				grp_sub = i18n.translate("Default Outbound")
			elseif rnode == "_ai_sticky" then
				resolved_leaf = resolved_leaf or resolve_clash_chain_to_node_id("spl-ai-sticky") or pool_first_cand["_ai_sticky"] or live_def
				badge_txt = i18n.translate("AI Sticky")
				badge_tone = "green"
				grp_sub = pool_label_map["_ai_sticky"] or "AI Sticky"
			elseif rnode == "_auto_keyword" then
				local kw_cands = api.get_dynamic_shunt_candidates("_auto_keyword", r.auto_keyword, 6)
				resolved_leaf = resolved_leaf or kw_cands[1] or live_def
				badge_txt = "URLTest"
				badge_tone = "amber"
				grp_sub = (r.auto_keyword and r.auto_keyword ~= "") and ("🔎 " .. r.auto_keyword) or "URLTest"
			elseif rnode:find("^_auto_") then
				local ptag = "spl-" .. rnode:gsub("^_", ""):gsub("_", "-")
				resolved_leaf = resolved_leaf or resolve_clash_chain_to_node_id(ptag) or pool_first_cand[rnode] or live_def
				badge_txt = "URLTest"
				badge_tone = "amber"
				grp_sub = pool_label_map[rnode] or rnode
			else
				resolved_leaf = resolved_leaf or (valid_nodes_map[rnode] and rnode) or live_def
				local nobj = valid_nodes_map[resolved_leaf]
				grp_sub = nobj and nobj.remark or resolved_leaf
			end

			local lid = touch_leaf(resolved_leaf)
			proxy_lanes[#proxy_lanes + 1] = {
				id = "lane_" .. rid,
				rule_title = r.remarks or rid,
				rule_expr = summary,
				group_title = r.remarks or rid,
				group_sub = grp_sub,
				badge = badge_txt,
				badge_tone = badge_tone,
				scope = "rule",
				rule_id = rid,
				raw_target = rnode,
				can_switch = true,
				leaf_id = lid,
			}
		end)

		if not is_rh then
			local kb_ok = simple_util.check_kernel_bypass_safety(shunt_sec)
			direct_lanes[#direct_lanes + 1] = {
				id = "dir_cn",
				title = i18n.translate("Mainland China Domestic Traffic"),
				expr = "chnlist · chnroute" .. (kb_ok and (" · ⚡ " .. i18n.translate("Mainland IP Accel")) or ""),
				target = "direct",
			}
		end

		-- Final Fallback Lane
		local final_lid = touch_leaf(live_def)
		proxy_lanes[#proxy_lanes + 1] = {
			id = "lane_final",
			rule_title = i18n.translate("Final Fallback"),
			rule_expr = i18n.translate("Unmatched traffic") .. (not is_rh and (" + " .. i18n.translate("Built-in Proxy Baseline")) or ""),
			group_title = i18n.translate("Default Outbound"),
			group_sub = def_is_fo and i18n.translate("Smart Optimal Pool") or ((valid_nodes_map[final_lid] and valid_nodes_map[final_lid].remark) or final_lid),
			badge = def_is_fo and i18n.translate("Smart Optimal") or i18n.translate("Selector"),
			badge_tone = def_is_fo and "amber" or "blue",
			scope = "default",
			rule_id = "",
			raw_target = shunt_sec.default_node or "",
			can_switch = true,
			is_final = true,
			leaf_id = final_lid,
		}
	else
		-- Single-Node / Global Smart Optimal Mode
		local act_global = cfg_node
		if fo_active and fo_target == "global" then
			act_global = api.get_cache_var("socks_failover") or api.get_cache_var("FAILOVER_MAIN_NODE") or cfg_node
		end
		act_global = resolve_clash_chain_to_node_id("kwl-smart") or resolve_clash_chain_to_node_id("kwl-live") or act_global
		if not is_rh and (uci_get("@global[0]", "chn_list") or "direct") == "direct" then
			direct_lanes[#direct_lanes + 1] = {
				id = "dir_cn_single",
				title = i18n.translate("Mainland China Domestic Traffic"),
				expr = "chnlist · chnroute",
				target = "direct",
			}
		end
		local lid = touch_leaf((act_global ~= "" and act_global) or "_direct")
		local u_prx_tot = (u_cnt.proxy_host or 0) + (u_cnt.proxy_ip or 0)
		if u_prx_tot > 0 then
			proxy_lanes[#proxy_lanes + 1] = {
				id = "lane_user_proxy_single",
				rule_title = i18n.translate("User Force-Proxy Lists"),
				rule_expr = string.format("proxy_host (%d) · proxy_ip (%d)", u_cnt.proxy_host or 0, u_cnt.proxy_ip or 0),
				group_title = (fo_enable or fo_active) and i18n.translate("Smart Optimal") or i18n.translate("Global Outbound"),
				group_sub = (valid_nodes_map[lid] and valid_nodes_map[lid].remark) or lid,
				badge = (fo_enable or fo_active) and i18n.translate("Smart Optimal") or i18n.translate("Manual"),
				badge_tone = (fo_enable or fo_active) and "amber" or "blue",
				scope = "global",
				rule_id = "",
				raw_target = cfg_node,
				can_switch = true,
				leaf_id = lid,
			}
		end
		proxy_lanes[#proxy_lanes + 1] = {
			id = "lane_global_single",
			rule_title = i18n.translate("Global Proxy Traffic"),
			rule_expr = is_rh and i18n.translate("Return-to-China Scenario") or i18n.translate("Proxied TCP / UDP Traffic"),
			group_title = (fo_enable or fo_active) and i18n.translate("Smart Optimal") or i18n.translate("Global Outbound"),
			group_sub = (valid_nodes_map[lid] and valid_nodes_map[lid].remark) or lid,
			badge = (fo_enable or fo_active) and i18n.translate("Smart Optimal") or i18n.translate("Manual"),
			badge_tone = (fo_enable or fo_active) and "amber" or "blue",
			scope = "global",
			rule_id = "",
			raw_target = cfg_node,
			can_switch = true,
			is_final = true,
			leaf_id = lid,
		}
	end

	local leaves = {}
	for _, lid in ipairs(leaf_order) do
		if lid == "_direct" then
			leaves[#leaves + 1] = {
				id = "_direct",
				kind = "direct",
				group = "",
				remark = i18n.translate("Direct Connection"),
				protocol = "DIRECT",
				rtt = 0,
				score = 0,
				lane_count = leaf_counts[lid] or 1,
			}
		elseif lid == "_blackhole" then
			leaves[#leaves + 1] = {
				id = "_blackhole",
				kind = "block",
				group = "",
				remark = i18n.translate("Blackhole (Block)"),
				protocol = "BLOCK",
				rtt = 0,
				score = 0,
				lane_count = leaf_counts[lid] or 1,
			}
		else
			local nobj = valid_nodes_map[lid]
			leaves[#leaves + 1] = {
				id = lid,
				kind = "proxy",
				group = nobj and nobj.group or "",
				remark = nobj and nobj.remark or (get_node_short_remark(lid) or lid),
				protocol = nobj and nobj.protocol or "PROXY",
				rtt = nobj and nobj.rtt or 0,
				score = nobj and nobj.score or 0,
				degraded = nobj and nobj.degraded or false,
				lane_count = leaf_counts[lid] or 1,
			}
		end
	end

	local total_active_conns = 0
	local client_cards = {}
	if live_conns then
		local proxy_lane_set = {}
		for _, pl in ipairs(proxy_lanes) do proxy_lane_set[pl.id] = true end
		local lan_by_ip = {}
		if type(api.get_lan_devices) == "function" then
			local ok_ld, ldevs = pcall(api.get_lan_devices)
			if ok_ld and type(ldevs) == "table" then
				for _, d in ipairs(ldevs) do
					if d.ip and d.ip ~= "" then lan_by_ip[d.ip] = d end
				end
			end
		end
		local lane_hits = {}
		local leaf_hits = {}
		local client_map = {}
		local function bump_hit(map_tbl, k, bytes)
			if not k or k == "" then return end
			local h = map_tbl[k]
			if not h then h = { conns = 0, bytes = 0 }; map_tbl[k] = h end
			h.conns = h.conns + 1
			h.bytes = h.bytes + bytes
		end
		for _, c in ipairs(live_conns) do
			if type(c) == "table" then
				total_active_conns = total_active_conns + 1
				local b = (tonumber(c.upload) or 0) + (tonumber(c.download) or 0)
				local chains = type(c.chains) == "table" and c.chains or {}
				local matched_lane_id = nil
				local matched_leaf_id = nil
				for ci = 1, #chains do
					local tag = tostring(chains[ci] or "")
					if not matched_leaf_id then
						matched_leaf_id = extract_node_id_from_tag(tag)
					end
					local rid = tag:match("^kwl%-rule%-(.+)$")
					if rid then
						matched_lane_id = "lane_" .. rid
					end
				end
				local rule_s = tostring(c.rule or ""):lower()
				local payload_s = tostring(c.rulePayload or ""):lower()
				if not matched_lane_id then
					if matched_leaf_id == "_direct" then
						if payload_s:find("chn") or payload_s:find("geoip/cn") or payload_s:find("geosite/cn") then
							matched_lane_id = is_shunt and "dir_cn" or "dir_cn_single"
						elseif payload_s:find("private") or rule_s:find("ip_is_private") then
							matched_lane_id = "dir_lan"
						else
							matched_lane_id = "dir_custom"
						end
					elseif matched_leaf_id == "_blackhole" then
						matched_lane_id = "blk_custom"
					elseif is_shunt then
						if payload_s:find("proxy_host") or payload_s:find("proxy_ip") then
							matched_lane_id = "lane_user_proxy"
						else
							matched_lane_id = "lane_final"
						end
					else
						matched_lane_id = "lane_global_single"
					end
				end
				bump_hit(lane_hits, matched_lane_id, b)
				if matched_leaf_id then
					bump_hit(leaf_hits, matched_leaf_id, b)
				end
				local md = type(c.metadata) == "table" and c.metadata or {}
				local sip = api.trim(tostring(md.sourceIP or ""))
				if sip ~= "" and sip ~= "127.0.0.1" and sip ~= "::1" and matched_lane_id and proxy_lane_set[matched_lane_id] then
					local cobj = client_map[sip]
					if not cobj then
						local dev = lan_by_ip[sip]
						local dname = (dev and dev.name and dev.name ~= "") and dev.name or sip
						cobj = { ip = sip, name = dname, conns = 0, bytes = 0, lanes = {} }
						client_map[sip] = cobj
					end
					cobj.conns = cobj.conns + 1
					cobj.bytes = cobj.bytes + b
					cobj.lanes[matched_lane_id] = (cobj.lanes[matched_lane_id] or 0) + 1
				end
			end
		end
		local sorted_clients = {}
		for _, cobj in pairs(client_map) do
			sorted_clients[#sorted_clients + 1] = cobj
		end
		table.sort(sorted_clients, function(a, b)
			if a.bytes ~= b.bytes then return a.bytes > b.bytes end
			if a.conns ~= b.conns then return a.conns > b.conns end
			return a.ip < b.ip
		end)
		local TOP_N = 6
		local others_conns, others_bytes, others_lanes, others_cnt = 0, 0, {}, 0
		for idx, cobj in ipairs(sorted_clients) do
			if idx <= TOP_N then
				local lids = {}
				for lid, _ in pairs(cobj.lanes) do lids[#lids + 1] = lid end
				table.sort(lids)
				client_cards[#client_cards + 1] = {
					id = "cli_" .. tostring(idx),
					title = cobj.name,
					sub = (cobj.name ~= cobj.ip) and cobj.ip or ("LAN · " .. tostring(#lids) .. " ch"),
					active_conns = cobj.conns,
					active_bytes = cobj.bytes,
					lane_ids = lids,
					filter_kw = cobj.ip,
				}
			else
				others_cnt = others_cnt + 1
				others_conns = others_conns + cobj.conns
				others_bytes = others_bytes + cobj.bytes
				for lid, _ in pairs(cobj.lanes) do others_lanes[lid] = true end
			end
		end
		if others_cnt > 0 then
			local olids = {}
			for lid, _ in pairs(others_lanes) do olids[#olids + 1] = lid end
			table.sort(olids)
			client_cards[#client_cards + 1] = {
				id = "cli_others",
				is_others = true,
				title = string.format("+%d %s", others_cnt, i18n.translate("other active devices")),
				sub = "LAN",
				active_conns = others_conns,
				active_bytes = others_bytes,
				lane_ids = olids,
				filter_kw = "",
			}
		end
		for _, dl in ipairs(direct_lanes) do
			local h = lane_hits[dl.id] or (dl.id:find("^dir_rule_") and lane_hits["lane_" .. dl.id:sub(10)]) or (dl.id:find("^blk_rule_") and lane_hits["lane_" .. dl.id:sub(10)]) or nil
			dl.active_conns = h and h.conns or 0
			dl.active_bytes = h and h.bytes or 0
			dl.filter_kw = dl.title
		end
		for _, pl in ipairs(proxy_lanes) do
			local h = lane_hits[pl.id]
			pl.active_conns = h and h.conns or 0
			pl.active_bytes = h and h.bytes or 0
			pl.filter_kw = (pl.rule_id and pl.rule_id ~= "") and pl.rule_title or (pl.is_final and "Final" or pl.group_title)
		end
		for _, lf in ipairs(leaves) do
			local h = leaf_hits[lf.id]
			lf.active_conns = h and h.conns or 0
			lf.active_bytes = h and h.bytes or 0
			lf.filter_kw = lf.remark
		end
	end

	http_write_json({
		ok = true,
		enabled = g_enabled,
		running = default_acl_on,
		is_shunt = is_shunt,
		is_returnhome = is_rh,
		clash_api_ready = (proxies_map ~= nil),
		total_active_conns = total_active_conns,
		clients = client_cards,
		direct_lanes = direct_lanes,
		proxy_lanes = proxy_lanes,
		leaves = leaves,
		pools = pools,
		nodes = nodes_list,
	})
end

M.topology_data = topology_data
M.live_switch_data = live_switch_data
M.live_switch_outbound = live_switch_outbound
M.lan_devices_list = lan_devices_list
M.lan_access_mode_save = lan_access_mode_save
M.lan_ifaces_save = lan_ifaces_save
M.local_bypass_save = local_bypass_save
M.lan_device_save = lan_device_save
M.shunt_rule_detail = shunt_rule_detail
M.shunt_rule_save = shunt_rule_save
M.shunt_rule_delete = shunt_rule_delete
M.undo_quick_pin = undo_quick_pin
M.quick_pin_rule = quick_pin_rule
M.batch_quick_pin_rules = batch_quick_pin_rules
M.shunt_dryrun = shunt_dryrun

local function toggle_warp_clean_exit()
	if not api.is_singbox_extended() or not (api.get_singbox_tags() or ""):find("with_wireguard", 1, true) then
		http_write_json({ ok = false, message = i18n.translate("Requires Sing-Box Extended with WireGuard/WARP support.") })
		return
	end
	local scope = api.trim(http.formvalue("scope") or "global")
	local req_en = http.formvalue("enable")
	local active_after = false
	if scope:find("^rule:") then
		local rid = scope:sub(6)
		local rsec = (rid ~= "" and rid:match("^[%w_%-]+$")) and uci_get(rid) or nil
		if not rsec or rsec[".type"] ~= "simple_shunt_rule" then
			http_write_json({ ok = false, message = i18n.translate("Shunt rule not found.") })
			return
		end
		active_after = (req_en ~= nil) and (req_en == "1") or (rsec.warp_exit ~= "1")
		if active_after then uci_set(rid, "warp_exit", "1") else uci:delete(c_config, rid, "warp_exit") end
	else
		local cur = (uci_get("@global[0]", "warp_clean_exit") == "1")
		active_after = (req_en ~= nil) and (req_en == "1") or (not cur)
		if active_after then uci_set("@global[0]", "warp_clean_exit", "1") else uci:delete(c_config, "@global[0]", "warp_clean_exit") end
	end
	local uci_cnt = persist_uci_without_procd_reload()
	local need_reload = (uci_get("@global[0]", "enabled") == "1")
	if need_reload then trigger_background_service_reload() end
	http_write_json({
		ok = true,
		scope = scope,
		warp_active = active_after,
		reload_tier = need_reload and "core" or "saved",
		uci_changes_count = uci_cnt,
	})
end

M.add_overlay_direct = add_overlay_direct
M.toggle_warp_clean_exit = toggle_warp_clean_exit

function M.pin_lists_data()
	local simple_util = require "luci.kwall.util_simple_shunt"
	simple_util.ensure_singleton_shunt()
	http_write_json({
		ok = true,
		editor = simple_util.inspect_pin_lists_editor(uci),
	})
end

function M.pin_lists_save()
	local simple_util = require "luci.kwall.util_simple_shunt"
	local raw_json = http.formvalue("data") or ""
	local payload = (raw_json ~= "") and jsonParse(raw_json) or nil
	if type(payload) ~= "table" then
		http_write_json({ ok = false, message = i18n.translate("Invalid request payload.") })
		return
	end
	simple_util.ensure_singleton_shunt()
	local ok, res = simple_util.apply_pin_lists_to_uci(uci, payload)
	if not ok then
		http_write_json({
			ok = false,
			message = (res and res.message) or i18n.translate("Validation failed."),
			invalid = res and res.invalid or {},
		})
		return
	end
	local rem_changes = persist_uci_without_procd_reload()
	if res and res.created_rids and #res.created_rids > 0 then
		-- Sync persisted section order via sh_uci_reorder for newly created top rules
		local anchor = 0
		uci_foreach("simple_shunt_rule", function(r)
			local rid = r[".name"] or ""
			if rid:find("^spl_dev_") or rid:find("^spl_dd_") then
				anchor = (tonumber(r[".index"]) or anchor) + 1
			end
		end)
		local present_pins = {}
		for _, prid in ipairs({ "spl_pin_block", "spl_pin_direct", "spl_pin_proxy" }) do
			if uci_get(prid) then present_pins[#present_pins + 1] = prid end
		end
		for idx = #present_pins, 1, -1 do
			pcall(api.sh_uci_reorder, c_config, present_pins[idx], anchor, true)
		end
		pcall(function() uci:load(c_config) end)
	end
	local reloaded = false
	local reload_mode = "saved"
	if payload.apply then
		reload_mode = api.classify_pending_reload_mode(uci)
		reloaded = trigger_background_service_reload()
	end
	local summaries = {}
	for _, prid in ipairs({ "spl_pin_block", "spl_pin_direct", "spl_pin_proxy" }) do
		local sec = uci_get(prid)
		if sec then
			summaries[prid] = simple_util.summarize_rule(sec)
		end
	end
	http_write_json({
		ok = true,
		editor = simple_util.inspect_pin_lists_editor(uci),
		summaries = summaries,
		created_rids = res and res.created_rids or {},
		deleted_rids = res and res.deleted_rids or {},
		cross_deduped = res and res.cross_deduped or {},
		reloaded = reloaded,
		reload_mode = reloaded and reload_mode or "saved",
		uci_changes_count = rem_changes,
	})
end

return M
