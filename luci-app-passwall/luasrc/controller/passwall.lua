-- Copyright (C) 2018-2020 L-WRT Team
-- Copyright (C) 2021-2025 xiaorouji
-- Copyright (C) 2026 Openwrt-Passwall Organization

module("luci.controller.passwall", package.seeall)
local api = require "luci.passwall.api"
local appname = api.appname		-- not available
local c_config = api.c_config	-- not available
local uci, uci_get, uci_set, uci_del, uci_foreach, uci_save = api.uci, api.uci_get_c, api.uci_set_c, api.uci_del_c, api.uci_foreach_c, api.uci_save_c
local fs = api.fs
local http = require "luci.http"
local util = require "luci.util"
local i18n = require "luci.i18n"
local jsonStringify = luci.jsonc.stringify
local jsonParse = luci.jsonc.parse
local probe_sub_rule_lock

function index()
	if not nixio.fs.access("/etc/config/passwall") then
		if nixio.fs.access("/usr/share/passwall/0_default_config") then
			luci.sys.call('cp -f /usr/share/passwall/0_default_config /etc/config/passwall')
		else return end
	end
	luci.sys.call("mkdir -p /etc/passwall/rules")
	local api = require "luci.passwall.api"
	local appname = api.appname		-- global definitions not available
	local fs = api.fs
	entry({"admin", "services", appname}).dependent = true
	entry({"admin", "services", appname, "show"}, call("show_menu")).leaf = true
	entry({"admin", "services", appname, "hide"}, call("hide_menu")).leaf = true
	entry({"admin", "services", appname, "flush_menu_cache"}, call("flush_menu_cache")).leaf = true
	entry({"admin", "services", appname, "ip"}, call('check_ip')).leaf = true
	local e
	if not api.is_main_menu_hidden() then
		e = entry({"admin", "services", appname}, alias("admin", "services", appname, "settings"), _("Pass Wall"), -1)
	else
		e = entry({"admin", "services", appname}, alias("admin", "services", appname, "settings"), nil, -1)
	end
	e.dependent = true
	e.acl_depends = { "luci-app-passwall" }
	--[[ Client (Converged 5-Domain Workspace Architecture; all legacy leaf routes preserved) ]]
	entry({"admin", "services", appname, "settings"}, cbi(appname .. "/client/global"), _("Overview & Basic"), 1).dependent = true
	entry({"admin", "services", appname, "node_list"}, cbi(appname .. "/client/node_list"), _("Nodes & Subscriptions"), 2).dependent = true
	entry({"admin", "services", appname, "node_subscribe"}, call("redirect_to_node_subscribe")).leaf = true
	if api.finded_com("sing-box") or api.finded_com("xray") then
		entry({"admin", "services", appname, "simple_shunt"}, cbi(appname .. "/client/simple_shunt"), _("Shunt & Devices"), 3).dependent = true
	else
		entry({"admin", "services", appname, "rule"}, cbi(appname .. "/client/rule"), _("Shunt & Devices"), 3).leaf = true
	end
	entry({"admin", "services", appname, "other"}, cbi(appname .. "/client/other"), _("System & Advanced"), 4).leaf = true
	entry({"admin", "services", appname, "log"}, template(appname .. "/log/log"), _("Connections & Diagnostics"), 5).leaf = true
	entry({"admin", "services", appname, "failover"}, cbi(appname .. "/client/failover")).leaf = true
	if api.finded_com("sing-box") or api.finded_com("xray") then
		entry({"admin", "services", appname, "rule"}, cbi(appname .. "/client/rule")).leaf = true
	end
	entry({"admin", "services", appname, "acl"}, call("redirect_to_acl")).leaf = true
	entry({"admin", "services", appname, "app_update"}, call("redirect_to_maintain")).leaf = true
	entry({"admin", "services", appname, "rule_list"}, call("redirect_to_rule")).leaf = true
	entry({"admin", "services", appname, "node_subscribe_config"}, cbi(appname .. "/client/node_subscribe_config")).leaf = true
	entry({"admin", "services", appname, "node_config"}, cbi(appname .. "/client/node_config")).leaf = true
	entry({"admin", "services", appname, "simple_shunt_rules"}, cbi(appname .. "/client/simple_shunt_rules")).leaf = true
	entry({"admin", "services", appname, "socks_config"}, cbi(appname .. "/client/socks_config")).leaf = true
	entry({"admin", "services", appname, "acl_config"}, cbi(appname .. "/client/acl_config")).leaf = true

	--[[ Server (auto-consolidated unless enabled or pinned) ]]
	if api.is_server_menu_visible() then
		entry({"admin", "services", appname, "server"}, cbi(appname .. "/server/index"), _("Server-Side"), 6).leaf = true
	else
		entry({"admin", "services", appname, "server"}, cbi(appname .. "/server/index")).leaf = true
	end
	entry({"admin", "services", appname, "server_config"}, cbi(appname .. "/server/server_config")).leaf = true
	entry({"admin", "services", appname, "server_user_config"}, cbi(appname .. "/server/user_config")).leaf = true

	--[[ API ]]
	entry({"admin", "services", appname, "server_update_config"}, call("server_update_config")).leaf = true
	entry({"admin", "services", appname, "server_status"}, call("server_status")).leaf = true
	entry({"admin", "services", appname, "server_log"}, call("server_log")).leaf = true
	entry({"admin", "services", appname, "server_get_log"}, call("server_get_log")).leaf = true
	entry({"admin", "services", appname, "server_clear_log"}, call("server_clear_log")).leaf = true
	entry({"admin", "services", appname, "link_add_node"}, call("link_add_node")).leaf = true
	entry({"admin", "services", appname, "failover_status"}, call("failover_status")).leaf = true
	entry({"admin", "services", appname, "failover_action"}, call("failover_action")).leaf = true
	entry({"admin", "services", appname, "gen_client_config"}, call("gen_client_config")).leaf = true
	entry({"admin", "services", appname, "get_now_use_node"}, call("get_now_use_node")).leaf = true
	entry({"admin", "services", appname, "get_redir_log"}, call("get_redir_log")).leaf = true
	entry({"admin", "services", appname, "get_socks_log"}, call("get_socks_log")).leaf = true
	entry({"admin", "services", appname, "get_chinadns_log"}, call("get_chinadns_log")).leaf = true
	entry({"admin", "services", appname, "get_log"}, call("get_log")).leaf = true
	entry({"admin", "services", appname, "clear_log"}, call("clear_log")).leaf = true
	entry({"admin", "services", appname, "index_status"}, call("index_status")).leaf = true
	entry({"admin", "services", appname, "socks_status"}, call("socks_status")).leaf = true
	entry({"admin", "services", appname, "connect_status"}, call("connect_status")).leaf = true
	entry({"admin", "services", appname, "ping_node"}, call("ping_node")).leaf = true
	entry({"admin", "services", appname, "urltest_node"}, call("urltest_node")).leaf = true
	entry({"admin", "services", appname, "update_config"}, call("update_config")).leaf = true
	entry({"admin", "services", appname, "add_node"}, call("add_node")).leaf = true
	entry({"admin", "services", appname, "set_node"}, call("set_node")).leaf = true
	entry({"admin", "services", appname, "copy_node"}, call("copy_node")).leaf = true
	entry({"admin", "services", appname, "clear_all_nodes"}, call("clear_all_nodes")).leaf = true
	entry({"admin", "services", appname, "delete_select_nodes"}, call("delete_select_nodes")).leaf = true
	entry({"admin", "services", appname, "reassign_group"}, call("reassign_group")).leaf = true
	entry({"admin", "services", appname, "get_node"}, call("get_node")).leaf = true
	entry({"admin", "services", appname, "update_rules"}, call("update_rules")).leaf = true
	entry({"admin", "services", appname, "rollback_rules"}, call("rollback_rules")).leaf = true
	entry({"admin", "services", appname, "subscribe_del_node"}, call("subscribe_del_node")).leaf = true
	entry({"admin", "services", appname, "subscribe_del_all"}, call("subscribe_del_all")).leaf = true
	entry({"admin", "services", appname, "subscribe_manual"}, call("subscribe_manual")).leaf = true
	entry({"admin", "services", appname, "subscribe_manual_all"}, call("subscribe_manual_all")).leaf = true
	entry({"admin", "services", appname, "subscribe_status"}, call("subscribe_status")).leaf = true
	entry({"admin", "services", appname, "flush_set"}, call("flush_set")).leaf = true
	entry({"admin", "services", appname, "init_simple_shunt_presets"}, call("init_simple_shunt_presets")).leaf = true
	entry({"admin", "services", appname, "activate_simple_shunt"}, call("activate_simple_shunt")).leaf = true
	entry({"admin", "services", appname, "copy_simple_shunt_rule"}, call("copy_simple_shunt_rule")).leaf = true
	entry({"admin", "services", appname, "quick_toggle"}, call("quick_toggle")).leaf = true
	entry({"admin", "services", appname, "quick_setup"}, call("quick_setup")).leaf = true

	entry({"admin", "services", appname, "rule_update_status"}, call("rule_update_status")).leaf = true
	entry({"admin", "services", appname, "log_center_data"}, call("log_center_data")).leaf = true
	entry({"admin", "services", appname, "log_center_toggle"}, call("log_center_toggle")).leaf = true
	entry({"admin", "services", appname, "connections_data"}, call("connections_data")).leaf = true
	entry({"admin", "services", appname, "connections_close"}, call("connections_close")).leaf = true
	entry({"admin", "services", appname, "diag_domain"}, call("diag_domain")).leaf = true
	entry({"admin", "services", appname, "live_switch_data"}, call("live_switch_data")).leaf = true
	entry({"admin", "services", appname, "live_switch_outbound"}, call("live_switch_outbound")).leaf = true
	entry({"admin", "services", appname, "lan_devices_list"}, call("lan_devices_list")).leaf = true
	entry({"admin", "services", appname, "shunt_rule_detail"}, call("shunt_rule_detail")).leaf = true
	entry({"admin", "services", appname, "shunt_rule_save"}, call("shunt_rule_save")).leaf = true
	entry({"admin", "services", appname, "shunt_rule_delete"}, call("shunt_rule_delete")).leaf = true
	entry({"admin", "services", appname, "shunt_rule_reorder"}, call("shunt_rule_reorder")).leaf = true
	entry({"admin", "services", appname, "quick_pin_rule"}, call("quick_pin_rule")).leaf = true
	entry({"admin", "services", appname, "undo_quick_pin"}, call("undo_quick_pin")).leaf = true
	entry({"admin", "services", appname, "shunt_dryrun"}, call("shunt_dryrun")).leaf = true
	entry({"admin", "services", appname, "export_diagnostics"}, call("export_diagnostics")).leaf = true
	entry({"admin", "services", appname, "find_dup_nodes"}, call("find_dup_nodes")).leaf = true
	entry({"admin", "services", appname, "delete_dup_nodes"}, call("delete_dup_nodes")).leaf = true
	entry({"admin", "services", appname, "unlock_probe"}, call("unlock_probe")).leaf = true
	entry({"admin", "services", appname, "fault_selfcheck"}, call("fault_selfcheck")).leaf = true
	entry({"admin", "services", appname, "node_overview_data"}, call("node_overview_data")).leaf = true
	entry({"admin", "services", appname, "preview_node_outbound"}, call("preview_node_outbound")).leaf = true
	entry({"admin", "services", appname, "smart_import"}, call("smart_import")).leaf = true
	entry({"admin", "services", appname, "save_subscribe_quick"}, call("save_subscribe_quick")).leaf = true
	entry({"admin", "services", appname, "delete_subscribe_quick"}, call("delete_subscribe_quick")).leaf = true
	entry({"admin", "services", appname, "save_node_quick"}, call("save_node_quick")).leaf = true
	entry({"admin", "services", appname, "test_chain_proxy"}, call("test_chain_proxy")).leaf = true
	entry({"admin", "services", appname, "inspect_backup"}, call("inspect_backup")).leaf = true
	entry({"admin", "services", appname, "snapshot_action"}, call("snapshot_action")).leaf = true
	entry({"admin", "services", appname, "add_overlay_direct"}, call("add_overlay_direct")).leaf = true

	--[[Components update]]
	local coms = require "luci.passwall.com"
	local com
	for _, com in ipairs(coms.order) do
		entry({"admin", "services", appname, "check_" .. com}, call("com_check", com)).leaf = true
		entry({"admin", "services", appname, "update_" .. com}, call("com_update", com)).leaf = true
		entry({"admin", "services", appname, "version_" .. com}, call("com_version", com)).leaf = true
	end

	--[[Backup]]
	entry({"admin", "services", appname, "create_backup"}, call("create_backup")).leaf = true
	entry({"admin", "services", appname, "restore_backup"}, call("restore_backup")).leaf = true
	entry({"admin", "services", appname, "reset_config"}, call("reset_config")).leaf = true

	entry({"admin", "services", appname, "fetch_certsha256"}, call("fetch_certsha256")).leaf = true
	entry({"admin", "services", appname, "gen_wireguard_key"}, call("gen_wireguard_key")).leaf = true
end

local function http_write_json(content)
	http.prepare_content("application/json")
	http.write(jsonStringify(content or {code = 1}))
end

local function http_write_json_ok(data)
	http.prepare_content("application/json")
	http.write(jsonStringify({code = 1, data = data}))
end

local function http_write_json_error(data)
	http.prepare_content("application/json")
	http.write(jsonStringify({code = 0, data = data}))
end

function show_menu()
	api.sh_uci_del(c_config, "@global[0]", "hide_from_luci", true)
	api.flush_luci_menu_cache()
	http.redirect(api.url())
end

function hide_menu()
	api.sh_uci_set(c_config, "@global[0]", "hide_from_luci", "1", true)
	api.flush_luci_menu_cache()
	http.redirect(luci.dispatcher.build_url("admin", "status", "overview"))
end

function flush_menu_cache()
	api.flush_luci_menu_cache()
	http_write_json({
		ok = true,
		server_menu_visible = api.is_server_menu_visible(),
	})
end

function link_add_node()
	-- 分片接收以突破uhttpd的限制
	local tmp_file = "/tmp/links.conf"
	local chunk = http.formvalue("chunk")
	local chunk_index = tonumber(http.formvalue("chunk_index"))
	local total_chunks = tonumber(http.formvalue("total_chunks"))
	local group = http.formvalue("group") or "default"

	if chunk and chunk_index ~= nil and total_chunks ~= nil then
		-- 按顺序拼接到文件
		local mode = "a"
		if chunk_index == 0 then
			mode = "w"
		end
		local f = io.open(tmp_file, mode)
		if f then
			f:write(chunk)
			f:close()
		end
		-- 如果是最后一片，才执行
		if chunk_index + 1 == total_chunks then
			luci.sys.call("lua /usr/share/passwall/subscribe.lua add " .. util.shellquote(group))
		end
	end
end


function gen_client_config()
	local id = http.formvalue("id") or ""
	if not id:match("^[%w_%-]+$") then
		http.redirect(api.url("node_list"))
		return
	end
	local config_file = api.TMP_PATH .. "/config_" .. id
	luci.sys.call(string.format("/usr/share/passwall/app.sh run_socks flag=config_%s node=%s bind=127.0.0.1 socks_port=1080 config_file=%s no_run=1", id, id, config_file))
	if nixio.fs.access(config_file) then
		http.prepare_content("application/json")
		http.write(fs.readfile(config_file) or "")
		api.remove(config_file)
	else
		http.redirect(api.url("node_list"))
	end
end

function get_now_use_node()
	local e = {}
	local node = api.get_cache_var("ACL_GLOBAL_node")
	local fo_active = (api.get_cache_var("FAILOVER_ACTIVE") == "1")
	if node == "socks_failover" or (fo_active and api.get_cache_var("FAILOVER_TARGET") == "global") then
		node = api.get_cache_var("socks_failover") or api.get_cache_var("FAILOVER_MAIN_NODE") or node
	end
	if node then
		e["global"] = node
	end
	if fo_active then
		e["failover"] = api.get_cache_var("socks_failover")
	end
	http_write_json(e)
end

local function get_node_short_remark(nid)
	if not nid or nid == "" then return nil end
	local sec = uci_get(nid)
	if not sec then return nil end
	return api.get_node_remarks(sec) or sec.remarks or nid
end

function failover_status()
	local i18n = require "luci.i18n"
	local e = {}
	local global_enabled = uci_get("@global[0]", "enabled") == "1"
	local fo_enabled = uci_get("@global[0]", "failover_enable") == "1"
	local fo_strategy = uci_get("@global[0]", "failover_strategy") or "optimal"
	local fo_mode = uci_get("@global[0]", "failover_mode") or "auto"
	local custom_probe = uci_get("@global[0]", "failover_custom_probe") == "1"
	local interval = tonumber(custom_probe and uci_get("@global[0]", "failover_testing_time") or nil) or 30
	local opt_interval = tonumber(uci_get("@global[0]", "failover_opt_interval")) or 600
	local comfort_rtt = tonumber(uci_get("@global[0]", "failover_comfort_rtt")) or 130
	local min_diff = tonumber(uci_get("@global[0]", "failover_min_diff")) or 60

	local mode_labels = {
		auto = i18n.translate("All Available Nodes"),
		manual = i18n.translate("Manual List"),
		batch = i18n.translate("Group & Rules"),
	}
	e.strategy = fo_strategy
	e.strategy_label = (fo_strategy == "optimal") and i18n.translate("Latency Optimal") or i18n.translate("Primary-Backup Failover")
	e.mode = fo_mode
	e.mode_label = mode_labels[fo_mode] or mode_labels.auto
	e.enabled = fo_enabled
	e.global_running = api.get_cache_var("ACL_GLOBAL_node") ~= nil
	e.interval = interval
	e.opt_interval = opt_interval
	e.comfort_rtt = comfort_rtt
	e.min_diff = min_diff

	local cfg_main, target_kind, ref_node = api.resolve_failover_main_node()
	local runtime_active = api.get_cache_var("FAILOVER_ACTIVE") == "1"
	local pid_file = api.TMP_PATH .. "/socks_auto_switch_socks_failover.pid"
	local daemon_alive = false
	if runtime_active and fs.access(pid_file) then
		local pid = api.trim(fs.readfile(pid_file) or "")
		if pid ~= "" and fs.access("/proc/" .. pid) then
			daemon_alive = true
		end
	end
	e.running = runtime_active and daemon_alive

	local main_id = e.running and (api.get_cache_var("FAILOVER_MAIN_NODE") or cfg_main) or cfg_main
	if not e.running and fo_strategy == "optimal" and main_id then
		local seeded = api.resolve_smart_seed_node(main_id)
		if seeded and seeded ~= "" then main_id = seeded end
	end
	e.main_node_id = main_id
	e.main_node_remark = get_node_short_remark(main_id)

	local is_rh_mode = api.is_returnhome_mode()
	if (e.running and api.get_cache_var("FAILOVER_TARGET") == "shunt") or target_kind == "shunt" then
		local shunt_id = (e.running and api.get_cache_var("FAILOVER_SHUNT_NODE")) or ref_node
		local shunt_sec = shunt_id and uci_get(shunt_id)
		local shunt_name = shunt_sec and shunt_sec.remarks or ""
		e.target_label = i18n.translate("Shunt Default")
			.. (shunt_name ~= "" and (" · " .. shunt_name) or "")
			.. (is_rh_mode and (" · " .. i18n.translate("Return-to-China Scenario")) or "")
	elseif main_id then
		local chn_m = uci_get("@global[0]", "chn_list") or (is_rh_mode and "proxy" or "direct")
		local tcp_m = uci_get("@global[0]", "tcp_proxy_mode") or (is_rh_mode and "disable" or "proxy")
		local preset_lbl
		if is_rh_mode then
			preset_lbl = (chn_m == "0" and tcp_m ~= "disable") and i18n.translate("Global Return-to-China") or i18n.translate("Mainland China Only")
		else
			if chn_m == "0" and tcp_m == "disable" then
				preset_lbl = i18n.translate("GFW List Only")
			elseif chn_m == "0" and tcp_m ~= "disable" then
				preset_lbl = i18n.translate("Global Proxy")
			else
				preset_lbl = i18n.translate("Bypass Mainland China")
			end
		end
		e.target_label = i18n.translate("Global Proxy Node") .. " · " .. preset_lbl
	end

	e.hot_switch = (e.running and api.get_cache_var("FAILOVER_BACKEND") == "clash_api") and true or false
	local b_list, valid_map = api.get_failover_pool_nodes(main_id)
	local rtt_map = api.read_smart_rtt_map("socks_failover")
	local loc_map = api.read_node_loc_cache()
	e.backup_count = #b_list

	local entries = {}
	for idx, nid in ipairs(b_list) do
		local item = valid_map[nid]
		local rec = rtt_map[nid]
		local rmk = (item and (item.remarks or item.remark)) or get_node_short_remark(nid) or nid
		local eff_cc, is_ver, is_mis = api.get_node_effective_region(nid, rmk, loc_map)
		entries[#entries + 1] = {
			id = nid,
			orig_idx = idx,
			remark = (item and item.remark) or get_node_short_remark(nid) or nid,
			rtt = (rec and rec.rtt) or 0,
			rtt_stage = (rec and rec.stage) or "",
			loc_cc = (is_ver and eff_cc) or nil,
			loc_mismatch = is_mis and true or false,
		}
	end
	-- Sort by measured latency in optimal mode (or auto/batch failover), preserving manual drag order in manual failover
	if fo_strategy == "optimal" or fo_mode ~= "manual" then
		table.sort(entries, function(a, b)
			local a_ok = (a.rtt > 0 and a.rtt_stage ~= "fail")
			local b_ok = (b.rtt > 0 and b.rtt_stage ~= "fail")
			if a_ok and b_ok then
				if a.rtt ~= b.rtt then return a.rtt < b.rtt end
				return a.orig_idx < b.orig_idx
			end
			if a_ok ~= b_ok then return a_ok end
			local a_fail = (a.rtt_stage == "fail")
			local b_fail = (b.rtt_stage == "fail")
			if a_fail ~= b_fail then return not a_fail end
			return a.orig_idx < b.orig_idx
		end)
	end

	local preview = {}
	for idx = 1, math.min(#entries, 80) do
		local ent = entries[idx]
		preview[#preview + 1] = {
			id = ent.id,
			remark = ent.remark,
			rtt = ent.rtt,
			rtt_stage = ent.rtt_stage,
			loc_cc = ent.loc_cc,
			loc_mismatch = ent.loc_mismatch,
		}
	end
	e.backup_preview = preview

	if e.running then
		local act_id = api.get_cache_var("socks_failover") or main_id
		e.active_node_id = act_id
		e.active_node_remark = get_node_short_remark(act_id)
		e.is_switched = (act_id ~= nil and main_id ~= nil and act_id ~= main_id)

		local state_file = api.TMP_PATH .. "/socks_auto_switch_socks_failover.state"
		if fs.access(state_file) then
			local raw = api.trim(fs.readfile(state_file) or "")
			local t, st, rtt_s = raw:match("^([^|]+)|([^|]*)|?([^|]*)")
			if t then
				e.last_check = t
				e.last_result = st
				local ms = tonumber(rtt_s) or 0
				if ms <= 0 and act_id and rtt_map[act_id] then
					ms = tonumber(rtt_map[act_id].rtt) or 0
				end
				e.active_rtt = ms
			end
		elseif act_id and rtt_map[act_id] then
			e.active_rtt = tonumber(rtt_map[act_id].rtt) or 0
		end
	else
		local insufficient_pool = (#b_list == 0) or (fo_strategy == "optimal" and #b_list == 1 and b_list[1] == cfg_main)
		if not fo_enabled then
			e.standby_reason = i18n.translate("Smart Optimal Disabled")
		elseif not global_enabled then
			e.standby_reason = i18n.translate("Standby · Main Switch Off")
		elseif target_kind == "none" then
			e.standby_reason = i18n.translate("Standby · No Proxy Node Selected")
			e.main_node_hint = i18n.translate("Select a node in Basic Settings -> Proxy Node first")
			e.main_node_hint_url = api.url("settings")
		elseif target_kind == "shunt_no_default" or target_kind == "shunt_unsupported_default" then
			e.standby_reason = i18n.translate("Standby · Shunt Default Is Not a Proxy Node")
			e.main_node_hint = i18n.translate("Set Shunt Default Node to a normal proxy node")
			if ref_node and ref_node ~= "" then
				e.main_node_hint_url = api.url("simple_shunt")
			end
		elseif target_kind == "special" or target_kind == "unsupported" then
			e.standby_reason = i18n.translate("Standby · Current Node Has Built-in Switching")
			e.main_node_hint = i18n.translate("Current node is URLTest / Balancing / Socks")
		elseif insufficient_pool then
			e.standby_reason = i18n.translate("Standby · No Backup Candidates")
		else
			e.standby_reason = i18n.translate("Pending Apply · Click Save & Apply")
		end
	end

	local log_path = "/tmp/log/passwall.log"
	if fs.access(log_path) then
		local last_line = api.trim(luci.sys.exec("grep -E '智能优选|故障转移|socks_failover' /tmp/log/passwall.log 2>/dev/null | tail -n 1") or "")
		if last_line ~= "" then
			e.last_log = last_line
		end
	end

	http_write_json(e)
end

function failover_action()
	local act = http.formvalue("act") or ""
	if act == "log" then
		local out = ""
		if fs.access("/tmp/log/passwall.log") then
			out = luci.sys.exec("grep -E '智能优选|故障转移|socks_failover' /tmp/log/passwall.log 2>/dev/null | tail -n 80") or ""
		end
		http_write_json({ code = 0, log = out })
		return
	end

	if api.get_cache_var("FAILOVER_ACTIVE") ~= "1" then
		http_write_json({ code = 1, msg = "not_running" })
		return
	end

	if act == "probe" then
		local pid_file = api.TMP_PATH .. "/socks_auto_switch_socks_failover.pid"
		if fs.access(pid_file) then
			local pid = api.trim(fs.readfile(pid_file) or "")
			if pid:match("^%d+$") then
				fs.writefile(api.TMP_PATH .. "/socks_auto_switch_socks_failover.force", "1")
				luci.sys.call("kill -USR1 " .. pid .. " >/dev/null 2>&1")
			end
		end
		http_write_json({ code = 0 })
		return
	elseif act == "restore" or act == "switch" then
		local target = (act == "restore") and api.get_cache_var("FAILOVER_MAIN_NODE") or http.formvalue("node")
		if target and target ~= "" and uci_get(target) then
			pcall(api.remove, api.TMP_PATH .. "/unlock_cache.json")
			local rmk = uci_get(target, "remarks") or target
			local ntype = uci_get(target, "type") or ""
			local label = (act == "restore") and "手动切回初始主节点" or "手动切换候选节点"
			local cmd = string.format(
				"( . /usr/share/passwall/utils.sh; echolog %s; NO_REC_PROCESS=1 /usr/share/passwall/app.sh socks_node_switch flag=socks_failover new_node=%s manual=1 && echolog %s ) </dev/null >/dev/null 2>&1 &",
				util.shellquote("智能优选检测：" .. label .. "【" .. ntype .. "：[" .. rmk .. "]】"),
				util.shellquote(target),
				util.shellquote("智能优选检测：节点切换完毕！")
			)
			luci.sys.call(cmd)
			http_write_json({ code = 0 })
			return
		end
	end
	http_write_json({ code = 1 })
end

function get_redir_log()
	local id = http.formvalue("id") or ""
	if not id:match("^[%w_%-]+$") then return end
	local path = api.TMP_PATH .. "/acl/" .. id

	local function alert(msg)
		http.prepare_content("text/html; charset=utf-8")
		http.write(string.format("<script>alert('%s');window.close();</script>", i18n.translate(msg)))
	end

	local name = "global"
	if id and id ~= "default" then
		local use_global_config = uci_get(id, "use_global_config") == "1"
		local shared_default = use_global_config or (api.get_cache_var("ACL_" .. id .. "_default") == "1")
		local global_enabled = uci_get("@global[0]", "enabled") == "1"
		if shared_default and global_enabled then
			path = api.TMP_PATH .. "/acl/default"
			if uci_get("@global[0]", "log_node") ~= "1" then
				alert("The access control node is the same as the global node. Please enable global logging.")
				return
			end
		else
			name = "node"
		end
	end

	path = path .. "/" .. name .. ".log"
	if fs.access(path) then
		http.prepare_content("text/plain; charset=utf-8")
		http.write(luci.sys.exec("tail -n 5000 " .. util.shellquote(path)))
	else
		alert("Not enabled log")
	end
end

function get_socks_log()
	local name = http.formvalue("name") or ""
	if not name:match("^[%w_%-]+$") then return end
	local path = api.TMP_PATH .. "/" .. name .. ".log"
	if fs.access(path) then
		http.prepare_content("text/plain; charset=utf-8")
		http.write(luci.sys.exec("tail -n 5000 " .. util.shellquote(path)))
	else
		http.prepare_content("text/html; charset=utf-8")
		http.write(string.format("<script>alert('%s');window.close();</script>", i18n.translate("Not enabled log")))
	end
end

function get_chinadns_log()
	local flag = http.formvalue("flag") or ""
	if not flag:match("^[%w_%-]+$") then return end
	local path = api.TMP_PATH .. "/acl/" .. flag .. "/chinadns_ng.log"
	if flag ~= "default" then
		local global_node = api.get_cache_var("ACL_GLOBAL_node") or uci_get("@global[0]", "node") or "nil"
		local acl_node = uci_get(flag, "node") or "nil"
		local use_global_config = uci_get(flag, "use_global_config") == "1"
		if (use_global_config or acl_node == global_node) and uci_get("@global[0]", "enabled") == "1" then
			path = api.TMP_PATH .. "/acl/default/chinadns_ng.log"
			if uci_get("@global[0]", "log_chinadns_ng") ~= "1" then
				http.prepare_content("text/html; charset=utf-8")
				http.write(string.format("<script>alert('%s');window.close();</script>", i18n.translate("The access control node is the same as the global node. Please enable global logging.")))
				return
			end
		end
	end
	if fs.access(path) then
		http.prepare_content("text/plain; charset=utf-8")
		http.write(luci.sys.exec("tail -n 5000 " .. util.shellquote(path)))
	else
		http.prepare_content("text/html; charset=utf-8")
		http.write(string.format("<script>alert('%s');window.close();</script>", i18n.translate("Not enabled log")))
	end
end

function redirect_to_node_subscribe()
	http.redirect(api.url("node_list") .. "?tab=subscribe")
end

function redirect_to_acl()
	http.redirect(api.url("other") .. "?tab=acl")
end

function redirect_to_maintain()
	http.redirect(api.url("other") .. "?tab=app_update")
end

function redirect_to_rule()
	http.redirect(api.url("rule"))
end

function get_log()
	http.write(luci.sys.exec("[ -f '/tmp/log/passwall.log' ] && tail -n 3000 /tmp/log/passwall.log"))
end

function clear_log()
	local ltype = http.formvalue("type") or "main"
	local target = "/tmp/log/passwall.log"
	if ltype == "node" then
		target = api.TMP_PATH .. "/acl/default/global.log"
	elseif ltype == "dns" then
		target = api.TMP_PATH .. "/acl/default/chinadns_ng.log"
	elseif ltype == "failover" then
		if fs.access(target) then
			luci.sys.call("grep -v -E '智能优选|故障转移|socks_failover' /tmp/log/passwall.log > /tmp/log/passwall.log.tmp 2>/dev/null; mv -f /tmp/log/passwall.log.tmp /tmp/log/passwall.log")
		end
		http_write_json({ code = 1 })
		return
	end
	if fs.access(target) then
		fs.writefile(target, "")
	end
	http_write_json({ code = 1 })
end

function log_center_data()
	local ltype = http.formvalue("type") or "main"
	local node_on = (uci_get("@global[0]", "log_node") == "1")
	local dns_on = (uci_get("@global[0]", "log_chinadns_ng") == "1")
	local loglevel = uci_get("@global[0]", "loglevel") or "warn"
	local target = "/tmp/log/passwall.log"
	local enabled = true
	if ltype == "node" then
		target = api.TMP_PATH .. "/acl/default/global.log"
		enabled = node_on
	elseif ltype == "dns" then
		target = api.TMP_PATH .. "/acl/default/chinadns_ng.log"
		enabled = dns_on
	end
	local content = ""
	if ltype == "failover" then
		if fs.access(target) then
			content = luci.sys.exec("grep -E '智能优选|故障转移|socks_failover' " .. util.shellquote(target) .. " 2>/dev/null | tail -n 800") or ""
		end
	elseif fs.access(target) then
		content = luci.sys.exec("tail -n 3000 " .. util.shellquote(target)) or ""
	end
	http_write_json({
		type = ltype,
		path = target,
		enabled = enabled,
		node_enabled = node_on,
		dns_enabled = dns_on,
		simple_dns_takeover = (api.get_cache_var("GLOBAL_DNS_BACKEND") == "passthrough"),
		loglevel = loglevel,
		content = content
	})
end

function log_center_toggle()
	local ltype = http.formvalue("type") or ""
	local enable = (http.formvalue("enable") == "1") and "1" or "0"
	local loglevel = http.formvalue("loglevel") or ""
	if ltype == "node" then
		uci_set("@global[0]", "log_node", enable)
		if loglevel == "debug" or loglevel == "info" or loglevel == "warn" or loglevel == "error" then
			uci_set("@global[0]", "loglevel", loglevel)
		end
	elseif ltype == "dns" then
		uci_set("@global[0]", "log_chinadns_ng", enable)
	else
		http_write_json_error()
		return
	end
	uci_save(true)
	if uci_get("@global[0]", "enabled") == "1" then
		luci.sys.call("(/etc/init.d/passwall restart) </dev/null >/dev/null 2>&1 &")
	end
	http_write_json_ok()
end

local COUNTRY_NAMES = {
    AD = "安道尔", AE = "阿联酋", AF = "阿富汗", AG = "安提瓜和巴布达", AI = "安圭拉",
    AL = "阿尔巴尼亚", AM = "亚美尼亚", AO = "安哥拉", AQ = "南极洲", AR = "阿根廷",
    AS = "美属萨摩亚", AT = "奥地利", AU = "澳大利亚", AW = "阿鲁巴", AX = "奥兰群岛",
    AZ = "阿塞拜疆", BA = "波黑", BB = "巴巴多斯", BD = "孟加拉国", BE = "比利时",
    BF = "布基纳法索", BG = "保加利亚", BH = "巴林", BI = "布隆迪", BJ = "贝宁",
    BL = "圣巴泰勒米", BM = "百慕大", BN = "文莱", BO = "玻利维亚", BQ = "荷属加勒比",
    BR = "巴西", BS = "巴哈马", BT = "不丹", BV = "布韦岛", BW = "博茨瓦纳",
    BY = "白俄罗斯", BZ = "伯利兹", CA = "加拿大", CC = "科科斯群岛", CD = "刚果(金)",
    CF = "中非", CG = "刚果(布)", CH = "瑞士", CI = "科特迪瓦", CK = "库克群岛",
    CL = "智利", CM = "喀麦隆", CN = "中国", CO = "哥伦比亚", CR = "哥斯达黎加",
    CU = "古巴", CV = "佛得角", CW = "库拉索", CX = "圣诞岛", CY = "塞浦路斯",
    CZ = "捷克", DE = "德国", DJ = "吉布提", DK = "丹麦", DM = "多米尼克",
    DO = "多米尼加", DZ = "阿尔及利亚", EC = "厄瓜多尔", EE = "爱沙尼亚", EG = "埃及",
    EH = "西撒哈拉", ER = "厄立特里亚", ES = "西班牙", ET = "埃塞俄比亚", EU = "欧盟",
    FI = "芬兰", FJ = "斐济", FK = "福克兰群岛", FM = "密克罗尼西亚", FO = "法罗群岛",
    FR = "法国", GA = "加蓬", GB = "英国", GD = "格林纳达", GE = "格鲁吉亚",
    GF = "法属圭亚那", GG = "根西岛", GH = "加纳", GI = "直布罗陀", GL = "格陵兰",
    GM = "冈比亚", GN = "几内亚", GP = "瓜德罗普", GQ = "赤道几内亚", GR = "希腊",
    GT = "危地马拉", GU = "关岛", GW = "几内亚比绍", GY = "圭亚那", HK = "香港",
    HM = "赫德岛", HN = "洪都拉斯", HR = "克罗地亚", HT = "海地", HU = "匈牙利",
    ID = "印度尼西亚", IE = "爱尔兰", IL = "以色列", IM = "马恩岛", IN = "印度",
    IO = "英属印度洋领地", IQ = "伊拉克", IR = "伊朗", IS = "冰岛", IT = "意大利",
    JE = "泽西岛", JM = "牙买加", JO = "约旦", JP = "日本", KE = "肯尼亚",
    KG = "吉尔吉斯斯坦", KH = "柬埔寨", KI = "基里巴斯", KM = "科摩罗", KN = "圣基茨和尼维斯",
    KP = "朝鲜", KR = "韩国", KW = "科威特", KY = "开曼群岛", KZ = "哈萨克斯坦",
    LA = "老挝", LB = "黎巴嫩", LC = "圣卢西亚", LI = "列支敦士登", LK = "斯里兰卡",
    LR = "利比里亚", LS = "莱索托", LT = "立陶宛", LU = "卢森堡", LV = "拉脱维亚",
    LY = "利比亚", MA = "摩洛哥", MC = "摩纳哥", MD = "摩尔多瓦", ME = "黑山",
    MF = "法属圣马丁", MG = "马达加斯加", MH = "马绍尔群岛", MK = "北马其顿", ML = "马里",
    MM = "缅甸", MN = "蒙古", MO = "澳门", MP = "北马里亚纳", MQ = "马提尼克",
    MR = "毛里塔尼亚", MS = "蒙特塞拉特", MT = "马耳他", MU = "毛里求斯", MV = "马尔代夫",
    MW = "马拉维", MX = "墨西哥", MY = "马来西亚", MZ = "莫桑比克", NA = "纳米比亚",
    NC = "新喀里多尼亚", NE = "尼日尔", NF = "诺福克岛", NG = "尼日利亚", NI = "尼加拉瓜",
    NL = "荷兰", NO = "挪威", NP = "尼泊尔", NR = "瑙鲁", NU = "纽埃",
    NZ = "新西兰", OM = "阿曼", PA = "巴拿马", PE = "秘鲁", PF = "法属波利尼西亚",
    PG = "巴布亚新几内亚", PH = "菲律宾", PK = "巴基斯坦", PL = "波兰", PM = "圣皮埃尔和密克隆",
    PR = "波多黎各", PS = "巴勒斯坦", PT = "葡萄牙", PW = "帕劳", PY = "巴拉圭",
    QA = "卡塔尔", RE = "留尼汪", RO = "罗马尼亚", RS = "塞尔维亚", RU = "俄罗斯",
    RW = "卢旺达", SA = "沙特阿拉伯", SB = "所罗门群岛", SC = "塞舌尔", SD = "苏丹",
    SE = "瑞典", SG = "新加坡", SI = "斯洛文尼亚", SJ = "斯瓦尔巴", SK = "斯洛伐克",
    SL = "塞拉利昂", SM = "圣马力诺", SN = "塞内加尔", SO = "索马里", SR = "苏里南",
    SS = "南苏丹", ST = "圣多美和普林西比", SV = "萨尔瓦多", SY = "叙利亚", SZ = "斯威士兰",
    TC = "特克斯和凯科斯", TD = "乍得", TF = "法属南部领地", TG = "多哥", TH = "泰国",
    TJ = "塔吉克斯坦", TK = "托克劳", TL = "东帝汶", TM = "土库曼斯坦", TN = "突尼斯",
    TO = "汤加", TR = "土耳其", TT = "特立尼达和多巴哥", TV = "图瓦卢", TW = "台湾",
    TZ = "坦桑尼亚", UA = "乌克兰", UG = "乌干达", US = "美国", UY = "乌拉圭",
    UZ = "乌兹别克斯坦", VA = "梵蒂冈", VC = "圣文森特和格林纳丁斯", VE = "委内瑞拉", VG = "英属维尔京群岛",
    VI = "美属维尔京群岛", VN = "越南", VU = "瓦努阿图", WF = "瓦利斯和富图纳", WS = "萨摩亚",
    XK = "科索沃", YE = "也门", YT = "马约特", ZA = "南非", ZM = "赞比亚",
    ZW = "津巴布韦"
}

function get_country_name(countryCode)
    return countryCode and COUNTRY_NAMES[string.upper(countryCode)] or nil
end

function get_ip_geo_info()
	local is_rh = api.is_returnhome_mode()
	local default_acl_on = (api.get_cache_var("ENABLED_DEFAULT_ACL") == "1")
	local live_socks = default_acl_on and (api.get_cache_var("GLOBAL_SOCKS_server") or "") or ""
	local run_node = default_acl_on and (api.get_cache_var("ACL_GLOBAL_node") or uci_get("@global[0]", "node") or "") or ""
	local is_shunt = (run_node ~= "" and uci_get(run_node, "protocol") == "_shunt")
	local fo_active = default_acl_on and (api.get_cache_var("FAILOVER_ACTIVE") == "1")
	local fo_is_clash = fo_active and (api.get_cache_var("FAILOVER_BACKEND") == "clash_api")
	local fo_port = (fo_active and not fo_is_clash) and (api.get_cache_var("FAILOVER_PORT") or "") or ""
	local proxy_arg = ""
	local cn_target_ip = nil
	local target_api_url = "http://ip-api.com/json/"

	if default_acl_on then
		if not is_shunt then
			-- On normal / Smart Optimal / Socks nodes (chnroute, gfwlist, global, returnhome_chn, returnhome_global),
			-- dial the active proxy socks port directly so the capsule always reflects the real proxy exit IP (including in GFWList-only mode).
			local dial_socks = (fo_port ~= "") and ("127.0.0.1:" .. fo_port) or live_socks
			if dial_socks ~= "" then
				proxy_arg = "-x " .. util.shellquote("socks5h://" .. dial_socks) .. " "
			end
		elseif is_rh then
			-- In Return-to-China + Simple Shunt, ip-api.com is an overseas domain so route.final sends it direct.
			-- When Smart Optimal guards Simple Shunt via external port, dial FAILOVER_PORT directly; otherwise probe 4.ipw.cn (.cn domain) through Simple Shunt to obtain the real Mainland exit IP, then resolve Geo/ISP metadata.
			if fo_port ~= "" and api.get_cache_var("FAILOVER_SHUNT_NODE") == run_node then
				proxy_arg = "-x " .. util.shellquote("socks5h://127.0.0.1:" .. fo_port) .. " "
			elseif live_socks ~= "" then
				local cn_ip = api.trim(luci.sys.exec('/usr/bin/curl --connect-timeout 2 -m 4 -LfsA "Mozilla/5.0" -x ' .. util.shellquote("socks5h://" .. live_socks) .. ' https://4.ipw.cn 2>/dev/null') or "")
				if cn_ip ~= "" and (api.datatypes.ip4addr(cn_ip) or api.datatypes.ip6addr(cn_ip)) then
					cn_target_ip = cn_ip
					target_api_url = "http://ip-api.com/json/" .. cn_ip
					proxy_arg = ""
				else
					proxy_arg = "-x " .. util.shellquote("socks5h://" .. live_socks) .. " "
				end
			end
		elseif live_socks ~= "" then
			proxy_arg = "-x " .. util.shellquote("socks5h://" .. live_socks) .. " "
		end
	end

	local raw_out = luci.sys.exec('/usr/bin/curl --connect-timeout 2 -m 4 -LsA "Mozilla/5.0" -w "\n%{http_code}" ' .. proxy_arg .. util.shellquote(target_api_url) .. ' 2>/dev/null') or ""
	local body, http_code = raw_out:match("^(.*)\n(%d%d%d)%s*$")
	if not http_code then
		body = raw_out
		http_code = "000"
	end
	local info = (http_code == "200") and (jsonParse(body or "") or {}) or {}
	local ip_val = (type(info.query) == "string" and info.status ~= "fail") and info.query or ""
	local raw_cc_str = (type(info.countryCode) == "string") and info.countryCode or nil
	local api_country = (type(info.country) == "string" and info.country ~= "") and info.country or nil
	local isp_val = (type(info.isp) == "string") and info.isp or ""

	-- If tunnel/WAN is reachable (http_code ~= "000") but ip-api.com rate-limited (HTTP 429) or failed over plain HTTP, seamlessly fall back to HTTPS ipwho.is
	if ip_val == "" and http_code ~= "000" then
		local fb_url = "https://ipwho.is/" .. (cn_target_ip or "")
		local fb_raw = luci.sys.exec('/usr/bin/curl --connect-timeout 2 -m 4 -LfsA "Mozilla/5.0" ' .. proxy_arg .. util.shellquote(fb_url) .. ' 2>/dev/null') or ""
		local fb = jsonParse(fb_raw) or {}
		if fb.success ~= false and type(fb.ip) == "string" and fb.ip ~= "" then
			ip_val = fb.ip
			raw_cc_str = (type(fb.country_code) == "string" and fb.country_code ~= "") and fb.country_code or raw_cc_str
			api_country = (type(fb.country) == "string" and fb.country ~= "") and fb.country or api_country
			local conn = (type(fb.connection) == "table") and fb.connection or {}
			isp_val = (type(conn.isp) == "string" and conn.isp ~= "" and conn.isp)
				or (type(conn.org) == "string" and conn.org ~= "" and conn.org)
				or isp_val
		end
	end

	local raw_cc = raw_cc_str and raw_cc_str:match("^[A-Za-z][A-Za-z0-9_%-]*$") or nil
	local cc = raw_cc and string.upper(raw_cc) or nil
	local flag = cc and string.lower(cc) or "un"
	local has_flag = (flag ~= "un") and (fs.access("/www/luci-static/passwall/flags/" .. flag .. ".svg") and true or false) or false
	if type(isp_val) == "string" and isp_val ~= "" then
		for _, pat in ipairs({
			"[,%.]?%s+[Ii][Nn][Cc]%.?$", "[,%.]?%s+[Ll][Ll][Cc]%.?$", "[,%.]?%s+[Ll][Tt][Dd]%.?$",
			"[,%.]?%s+[Ll][Ii][Mm][Ii][Tt][Ee][Dd]%.?$", "[,%.]?%s+[Cc][Oo][Rr][Pp][Oo][Rr][Aa][Tt][Ii][Oo][Nn]%.?$",
			"[,%.]?%s+[Cc][Oo][Rr][Pp]%.?$", "[,%.]?%s+[Gg][Mm][Bb][Hh]%.?$", "[,%.]?%s+[Pp][Tt][Ee]%.?$",
			"[,%.]?%s+[Pp][Ll][Cc]%.?$", "[,%.]?%s+[Cc][Oo]%.?$"
		}) do
			isp_val = isp_val:gsub(pat, "")
		end
		isp_val = api.trim(isp_val:gsub("[,%.%s]+$", ""))
	end
	return {
		flag = flag,
		flag_code = cc or "",
		has_flag = has_flag,
		country = (cc and get_country_name(cc)) or api_country or (cc or "Unknown"),
		ip = ip_val,
		isp = isp_val
	}
end

function check_ip()
	http_write_json(get_ip_geo_info())
end


local function read_tail_text(filepath, max_bytes)
	if not filepath or not fs.access(filepath) then return "" end
	local f = io.open(filepath, "rb")
	if not f then return "" end
	local sz = f:seek("end") or 0
	local limit = max_bytes or 8192
	if sz > limit then
		f:seek("set", sz - limit)
	else
		f:seek("set", 0)
	end
	local txt = f:read("*a") or ""
	f:close()
	return txt
end

function detect_runtime_fault()
	if uci_get("@global[0]", "enabled") ~= "1" then
		return nil
	end
	-- Do not report transient states while app.sh is actively starting/reloading
	if luci.sys.call("busybox pgrep -f '/usr/share/passwall/app.sh' >/dev/null 2>&1") == 0 then
		return nil
	end
	if luci.sys.call("busybox pgrep -af '%s/bin/' 2>/dev/null | grep 'default' | grep -q 'global'" % api.TMP_PATH) == 0 then
		return nil
	end

	local g_node = uci_get("@global[0]", "node") or ""
	if g_node == "" or (g_node ~= "socks_failover" and not uci_get(g_node)) then
		return {
			code = "PW-NODE-001",
			title = i18n.translate("No Valid Outbound Node Selected"),
			advice = i18n.translate("Select an available proxy node or import a subscription in 'Nodes & Subscriptions'."),
		}
	end

	local nsec = uci_get(g_node) or {}
	local ctype = tostring(nsec.type or ""):lower()
	if ctype == "sing-box" and not api.finded_com("sing-box") then
		return {
			code = "PW-CORE-001",
			title = i18n.translate("Sing-Box Core Binary Missing"),
			advice = i18n.translate("Install sing-box or check Component Binary Paths in 'System & Advanced -> App Update'."),
		}
	elseif ctype == "xray" and not api.finded_com("xray") then
		return {
			code = "PW-CORE-001",
			title = i18n.translate("Xray Core Binary Missing"),
			advice = i18n.translate("Install xray-core or switch node type to Sing-Box."),
		}
	end

	local proxy_engine = uci_get("@global_forwarding[0]", "proxy_engine") or "standard"
	if (proxy_engine == "tun_hybrid" or proxy_engine == "tun_full") and not fs.access("/dev/net/tun") then
		return {
			code = "PW-TUN-001",
			title = i18n.translate("TUN Kernel Module (/dev/net/tun) Missing"),
			advice = i18n.translate("Install kmod-tun or switch Transparent Proxy Engine back to Standard Mode in 'Forwarding Settings'."),
		}
	end

	local log_blob = (read_tail_text("/tmp/etc/passwall/acl/default/global.log", 6144) .. "\n" .. read_tail_text("/tmp/log/passwall.log", 6144)):lower()
	if log_blob:find("address already in use", 1, true) or log_blob:find("bind: address", 1, true) then
		return {
			code = "PW-NET-001",
			title = i18n.translate("Local Proxy or DNS Port Conflict"),
			advice = i18n.translate("Another service is occupying the listening port. Check External DNS Co-op Mode or local Socks/Mixed port settings."),
		}
	end
	if log_blob:find("decode config", 1, true) or log_blob:find("unknown field", 1, true) or log_blob:find("failed to start", 1, true) or log_blob:find("fatal", 1, true) then
		return {
			code = "PW-CONF-001",
			title = i18n.translate("Core Rejected Generated Configuration"),
			advice = i18n.translate("Check whether the selected node has invalid TLS/transport parameters or upgrade Sing-Box / Xray to the recommended version."),
		}
	end

	local has_tproxy = api.get_cache_var("HAS_TPROXY")
	if proxy_engine == "standard" and has_tproxy == "0" and (uci_get("@global[0]", "udp_node") or "tcp") ~= "nil" then
		return {
			code = "PW-FW-001",
			title = i18n.translate("TProxy Kernel Module Not Detected"),
			advice = i18n.translate("Install kmod-nft-tproxy / iptables-mod-tproxy if transparent UDP forwarding fails."),
		}
	end

	return {
		code = "PW-CORE-002",
		title = i18n.translate("Proxy Core Process Not Running"),
		advice = i18n.translate("Click 'Restart Service' or run 'One-Click Fault Attribution' in Connections & Diagnostics to inspect the cause."),
	}
end

function index_status()
	local e = {}
	local default_acl_on = api.get_cache_var("ENABLED_DEFAULT_ACL") == "1"
	local dns_mode_backend = default_acl_on and (api.get_cache_var("GLOBAL_DNS_BACKEND") or "chinadns-ng") or "chinadns-ng"
	if not default_acl_on then
		e.dns_mode_status = false
	elseif dns_mode_backend == "chinadns-ng" then
		e.dns_mode_status = luci.sys.call("busybox pgrep -af '%s/bin/' 2>/dev/null | grep 'default' | grep -q 'chinadns_ng'" % api.TMP_PATH) == 0
	else
		local dnsmasq_pid_file = api.TMP_PATH .. "/acl/default/dnsmasq.pid"
		if fs.access(dnsmasq_pid_file) then
			local dpid = api.trim(fs.readfile(dnsmasq_pid_file) or "")
			e.dns_mode_status = (dpid ~= "" and fs.access("/proc/" .. dpid))
		else
			local g_conf = api.get_cache_var("GLOBAL_DNSMASQ_CONF")
			e.dns_mode_status = (g_conf and fs.access(g_conf) and luci.sys.call("/bin/busybox pgrep dnsmasq >/dev/null 2>&1") == 0) or false
		end
	end

	if default_acl_on then
		local has_tproxy = api.get_cache_var("HAS_TPROXY")
		if not has_tproxy then
			local handle = io.popen("lsmod")
			local mods = handle and handle:read("*a") or ""
			if handle then handle:close() end
			has_tproxy = (mods:find("TPROXY") or mods:find("nft_tproxy")) and "1" or "0"
			api.set_cache_var("HAS_TPROXY", has_tproxy)
		end
		e["tcp_status"] = luci.sys.call("busybox pgrep -af '%s/bin/' 2>/dev/null | grep 'default' | grep -q 'global'" % api.TMP_PATH) == 0
		if has_tproxy == "1" then
			e["udp_status"] = luci.sys.call("busybox pgrep -af '%s/bin/' 2>/dev/null | grep -v 'naive' | grep 'default' | grep -q 'global'" % api.TMP_PATH) == 0
		end
	end

	e.global_enabled = uci_get("@global[0]", "enabled") == "1"
	e.service_running = default_acl_on and (e["tcp_status"] == true)

	local cfg_node = uci_get("@global[0]", "node") or ""
	local run_node = default_acl_on and (api.get_cache_var("ACL_GLOBAL_node") or cfg_node) or cfg_node
	e.run_node_id = run_node
	e.failover_active = (default_acl_on and api.get_cache_var("FAILOVER_ACTIVE") == "1") and true or false
	if e.failover_active then
		local st_file = api.TMP_PATH .. "/socks_auto_switch_socks_failover.state"
		if fs.access(st_file) then
			local raw_st = api.trim(fs.readfile(st_file) or "")
			local _, st_code, st_ms = raw_st:match("^([^|]+)|([^|]*)|?([^|]*)")
			local ms_num = (st_code == "0") and tonumber(st_ms) or 0
			if ms_num and ms_num > 0 then e.failover_rtt = ms_num end
		end
	end
	if run_node == "socks_failover" or (e.failover_active and api.get_cache_var("FAILOVER_TARGET") == "global") then
		e.is_failover = true
		local fo_act = api.get_cache_var("socks_failover") or api.get_cache_var("FAILOVER_MAIN_NODE")
		local rtt_suffix = e.failover_rtt and (" (" .. e.failover_rtt .. "ms)") or ""
		e.node_label = i18n.translate("Smart Optimal") .. " → " .. (get_node_short_remark(fo_act) or fo_act or "") .. rtt_suffix
	elseif run_node ~= "" then
		local nsec = uci_get(run_node)
		e.is_shunt = (nsec and nsec.protocol == "_shunt") and true or false
		e.is_simple_shunt = e.is_shunt
		if nsec and nsec.protocol == "_shunt" then
			local s_title = i18n.translate("Simple Shunt")
			local eff_def = nsec.default_node
			if default_acl_on and api.get_cache_var("FAILOVER_ACTIVE") == "1" and api.get_cache_var("FAILOVER_SHUNT_NODE") == run_node then
				eff_def = api.get_cache_var("socks_failover") or eff_def
			end
			if not eff_def or eff_def == "" then
				eff_def = require("luci.passwall.util_simple_shunt").get_effective_default_node(nsec)
			end
			local sub_label = ""
			if eff_def == "_direct" then
				sub_label = i18n.translate("Direct Connection")
			elseif eff_def == "_blackhole" then
				sub_label = i18n.translate("Blackhole (Block)")
			elseif eff_def and eff_def ~= "" then
				sub_label = get_node_short_remark(eff_def) or eff_def
			end
			e.node_label = s_title .. (sub_label ~= "" and (" → " .. sub_label) or "")
		elseif nsec then
			e.node_label = get_node_short_remark(run_node) or run_node
		end
	end

	local is_rh = api.is_returnhome_mode()
	e.is_returnhome = is_rh
	if run_node ~= "" then
		if e.is_shunt then
			local nsec = uci_get(run_node)
			if is_rh then
				e.mode_badge = i18n.translate("Return-to-China Scenario")
			elseif nsec and nsec.simple_takeover == "0" then
				e.mode_badge = i18n.translate("Hybrid Shunt")
			else
				e.mode_badge = ""
			end
		else
			local chn_m = uci_get("@global[0]", "chn_list") or (is_rh and "proxy" or "direct")
			local tcp_m = uci_get("@global[0]", "tcp_proxy_mode") or (is_rh and "disable" or "proxy")
			if is_rh then
				e.mode_badge = (chn_m == "0" and tcp_m ~= "disable") and i18n.translate("Global Return-to-China") or i18n.translate("Mainland China Only")
			else
				if chn_m == "0" and tcp_m == "disable" then
					e.mode_badge = i18n.translate("GFW List Only")
				elseif chn_m == "0" and tcp_m ~= "disable" then
					e.mode_badge = i18n.translate("Global Proxy")
				else
					e.mode_badge = i18n.translate("Bypass Mainland China")
				end
			end
		end
	end
	if e.global_enabled and not e.service_running then
		e.fault_alert = detect_runtime_fault()
	end
	http_write_json(e)
end

function socks_status()
	local e = {}
	local index = http.formvalue("index")
	local id = http.formvalue("id")
	e.index = index
	local valid_id = (type(id) == "string" and id:match("^[%w_%-]+$") ~= nil)
	e.socks_status = valid_id and (luci.sys.call(string.format("busybox pgrep -af '%s/bin/' 2>/dev/null | grep -v -E 'acl/|acl_' | grep -q '/%s'", appname, id)) == 0) or false
	local use_http = valid_id and uci_get(id, "http_port") or 0
	e.use_http = 0
	e.http_status = false
	if valid_id and (tonumber(use_http) or 0) > 0 then
		e.use_http = 1
		e.http_status = luci.sys.call(string.format("busybox pgrep -af '%s/bin/' 2>/dev/null | grep -v -E 'acl/|acl_' | grep '/%s' | grep -q -E '\\+http|_http'", appname, id)) == 0
	end
	http_write_json(e)
end

function connect_status()
	local e = {}
	e.use_time = ""
	local url = http.formvalue("url") or ""
	if not url:match("^https?://[%w%.%-_~:/%?#@!%$&'%(%)%*%+,;=%%]+$") then
		http_write_json(e)
		return
	end
	local probe_type = http.formvalue("type") or ""
	local is_cn_target = (probe_type == "aliyun" or probe_type == "baidu" or probe_type == "china"
		or url:find("alidns.com", 1, true) ~= nil or url:find("aliyun", 1, true) ~= nil or url:find("baidu", 1, true) ~= nil)
	local is_rh = api.is_returnhome_mode()
	local default_acl_on = (api.get_cache_var("ENABLED_DEFAULT_ACL") == "1")
	local chn_list = uci_get("@global[0]", "chn_list") or (is_rh and "proxy" or "direct")
	local proxy_mode = uci_get("@global[0]", "tcp_proxy_mode") or (is_rh and "disable" or "proxy")
	local localhost_proxy = uci_get("@global[0]", "localhost_proxy") or "1"
	local run_node = default_acl_on and (api.get_cache_var("ACL_GLOBAL_node") or uci_get("@global[0]", "node") or "") or ""
	local is_shunt = (run_node ~= "" and uci_get(run_node, "protocol") == "_shunt")
	local socks_server = ""
	if default_acl_on and localhost_proxy == "0" then
		local live_socks = api.get_cache_var("GLOBAL_SOCKS_server") or ""
		if is_shunt then
			socks_server = live_socks
		else
			local fo_active = (api.get_cache_var("FAILOVER_ACTIVE") == "1")
			local fo_is_clash = fo_active and (api.get_cache_var("FAILOVER_BACKEND") == "clash_api")
			local fo_port = (fo_active and not fo_is_clash) and (api.get_cache_var("FAILOVER_PORT") or "") or ""
			socks_server = (fo_port ~= "") and ("127.0.0.1:" .. fo_port) or live_socks
		end
	end
	local curl_args = "-A 'Mozilla/5.0' -w '%{http_code}:%{time_pretransfer}:%{time_starttransfer}' " .. util.shellquote(url)
	if socks_server ~= "" then
		local is_global_proxy = (chn_list == "0" and proxy_mode ~= "disable")
		if is_shunt then
			-- Simple Shunt's local socks-in executes the full shunt rule engine (both direct and proxied rules)
			curl_args = "-x " .. util.shellquote("socks5h://" .. socks_server) .. " " .. curl_args
		elseif is_rh then
			if is_global_proxy or is_cn_target then
				curl_args = "-x " .. util.shellquote("socks5h://" .. socks_server) .. " " .. curl_args
			end
		elseif is_global_proxy or not is_cn_target then
			curl_args = "-x " .. util.shellquote("socks5h://" .. socks_server) .. " " .. curl_args
		end
	end
	local is_ai_api_probe = (probe_type == "chatgpt" or probe_type == "claude"
		or url:find("api.openai.com", 1, true) ~= nil
		or url:find("api.anthropic.com", 1, true) ~= nil)
	local is_light_get_probe = is_ai_api_probe
		or url:find("dns.alidns.com/resolve", 1, true) ~= nil
		or url:find("/generate_204", 1, true) ~= nil
	local body_tmp = is_ai_api_probe and ("/tmp/pw_probe_" .. api.gen_random_char(6)) or "/dev/null"
	local method_flag = is_light_get_probe and "" or "-I "
	local cmd = string.format(
		'curl_result=$(/usr/bin/curl --connect-timeout 3 --max-time 5 -o %s %s-sk %s); [ $? -eq 0 ] && printf "%%s" "$curl_result"',
		util.shellquote(body_tmp), method_flag, curl_args
	)
	local result = luci.sys.exec(cmd)
	local body_snip = ""
	if body_tmp ~= "/dev/null" then
		local f = io.open(body_tmp, "rb")
		if f then
			body_snip = (f:read(2048) or ""):lower()
			f:close()
		end
		os.remove(body_tmp)
	end
	local code, pretransfer, starttransfer = result:match("^%s*(%d+):([%d%.]+):([%d%.]+)%s*$")
	code, pretransfer, starttransfer = tonumber(code), tonumber(pretransfer), tonumber(starttransfer)
	if code and code > 0 then e.http_code = code end
	-- A completed HTTP response, including 4xx/5xx, confirms connectivity.
	if code and code >= 200 and code < 600 and pretransfer and pretransfer >= 0 and starttransfer and starttransfer > 0 and starttransfer >= pretransfer then
		-- HTTP request latency excludes connection and TLS handshakes.
		e.use_time = string.format("%.2f", (starttransfer - pretransfer) * 1000)
		e.handshake_time = string.format("%.2f", pretransfer * 1000)
		e.ping_type = "curl"
		if is_ai_api_probe and code == 403 then
			if body_snip:find("unsupported_country", 1, true)
				or body_snip:find("not supported", 1, true)
				or body_snip:find("unavailable_region", 1, true)
				or body_snip:find("unavailable-in-region", 1, true)
				or body_snip:find("country", 1, true)
				or body_snip:find("region", 1, true) then
				e.region_blocked = true
			else
				e.access_denied = true
			end
		end
	end
	http_write_json(e)
end

function ping_node()
	local index = http.formvalue("index")
	local address = http.formvalue("address")
	local port = http.formvalue("port")
	local type = http.formvalue("type") or "icmp"
	local e = {}
	e.index = index
	if address and address ~= "" then
		if type == "tcping" and tonumber(port) and luci.sys.exec("echo -n $(command -v tcping)") ~= "" then
			if api.is_ipv6(address) then
				address = api.get_ipv6_only(address)
			end
			e.ping = luci.sys.exec(string.format("echo -n $(tcping -q -c 1 -i 1 -t 2 -p %d %s 2>&1 | grep -o 'time=[0-9]*' | awk -F '=' '{print $2}') 2>/dev/null", tonumber(port), util.shellquote(address)))
		else
			e.ping = luci.sys.exec("echo -n $(ping -c 1 -W 1 %s 2>&1 | grep -o 'time=[0-9]*' | awk -F '=' '{print $2}') 2>/dev/null" % util.shellquote(address))
		end
	end
	http_write_json(e)
end

function urltest_node()
	local index = http.formvalue("index")
	local id = http.formvalue("id")
	local e = {}
	e.index = index
	if id and id ~= "" and uci_get(id, "protocol") == "_shunt" then
		local simple_util = require "luci.passwall.util_simple_shunt"
		if not simple_util.get_bootstrap_proxy_node_id(id) then
			e.no_proxy_node = true
			http_write_json(e)
			return
		end
	end
	local result = luci.sys.exec("/usr/share/passwall/test.sh url_test_node " .. util.shellquote(id or ""))
	local code, pretransfer, starttransfer = result:match("^%s*(%d+):([%d%.]+):([%d%.]+)%s*$")
	code, pretransfer, starttransfer = tonumber(code), tonumber(pretransfer), tonumber(starttransfer)
	if code and code > 0 then e.http_code = code end
	if code and code >= 200 and code < 600 and pretransfer and pretransfer >= 0 and starttransfer and starttransfer > 0 and starttransfer >= pretransfer then
		-- Keep node test parsing independent from the homepage test.
		e.use_time = string.format("%.2f", (starttransfer - pretransfer) * 1000)
		e.handshake_time = string.format("%.2f", pretransfer * 1000)
	end
	http_write_json(e)
end

function update_config()
	local id = http.formvalue("id") -- Node id
	local data = http.formvalue("data") -- json new Data
	if id and data then
		local data_t = jsonParse(data) or {}
		if next(data_t) then
			for k, v in pairs(data_t) do
				uci_set(id, k, v)
			end
			if data_t.type and uci_get("@global[0]", "node") == id and uci_get(id, "protocol") == "_shunt" then
				local new_dns_mode = (data_t.type == "Xray") and "xray" or "sing-box"
				if uci_get("@global[0]", "dns_mode") ~= new_dns_mode then
					uci_set("@global[0]", "dns_mode", new_dns_mode)
					local cur_dm = uci_get("@global[0]", "v2ray_dns_mode")
					if not cur_dm or cur_dm == "" or (new_dns_mode == "xray" and cur_dm == "http3") then
						uci_set("@global[0]", "v2ray_dns_mode", "doh")
					elseif new_dns_mode == "xray" and (cur_dm == "tls" or cur_dm == "quic") then
						uci_set("@global[0]", "v2ray_dns_mode", "tcp")
					end
					if not uci_get("@global[0]", "remote_dns_doh") then
						uci_set("@global[0]", "remote_dns_doh", api.is_returnhome_mode() and "https://223.5.5.5/dns-query" or "https://1.1.1.1/dns-query")
					end
				end
			end
			uci_set("@global[0]", "flush_set", "1")
			uci_save()
			http_write_json_ok()
			return
		end
	end
	http_write_json_error()
end

function add_node()
	local redirect = http.formvalue("redirect")

	local uid = api.gen_random_char()
	uci:section(c_config, "nodes", uid)

	local group = http.formvalue("group")
	if group and group ~= "default" then
		uci_set(uid, "group", group)
	end

	if api.finded_com("sing-box") then
		uci_set(uid, "type", "sing-box")
	elseif api.finded_com("xray") then
		uci_set(uid, "type", "Xray")
	elseif api.is_finded("ssr-local") then
		uci_set(uid, "type", "SSR")
	elseif api.finded_com("hysteria") then
		uci_set(uid, "type", "Hysteria2")
	elseif api.is_finded("naive") then
		uci_set(uid, "type", "Naiveproxy")
	end

	if redirect == "1" then
		uci_save()
		http.redirect(api.url("node_config", uid))
	else
		uci_save(true, true)
		http_write_json({result = uid})
	end
end

function set_node()
	local type = http.formvalue("type")
	local config = http.formvalue("config")
	local section = http.formvalue("section")
	local enable_global = http.formvalue("enable_global")
	if type == "@global[0]" then
		local node_protocol = uci_get(section, "protocol")
		if node_protocol == "_shunt" then
			local simple_util = require "luci.passwall.util_simple_shunt"
			local cur_gnode = uci_get("@global[0]", "node") or ""
			local cur_def = uci_get(section, "default_node")
			local need_auto_def = (not cur_def or cur_def == "")
				or (cur_def ~= "_direct" and cur_def ~= "_blackhole" and not uci_get(cur_def))
				or (cur_gnode ~= section and uci_get(section, "default_node_auto") == "1")
			if need_auto_def then
				local pref_def = simple_util.get_first_proxy_node_id()
				if pref_def then
					uci_set(section, "default_node", pref_def)
					uci_set(section, "default_node_auto", "1")
				end
			end
			local node_type = uci_get(section, "type")
			local dns_mode = uci_get(type, "dns_mode")
			local new_dns_mode = (node_type == "Xray") and "xray" or "sing-box"
			if dns_mode ~= new_dns_mode then
				uci_set(type, "dns_mode", new_dns_mode)
				local cur_dm = uci_get(type, "v2ray_dns_mode")
				if not cur_dm or cur_dm == "" or (new_dns_mode == "xray" and cur_dm == "http3") then
					uci_set(type, "v2ray_dns_mode", "doh")
				elseif new_dns_mode == "xray" and (cur_dm == "tls" or cur_dm == "quic") then
					uci_set(type, "v2ray_dns_mode", "tcp")
				end
				if not uci_get(type, "remote_dns_doh") then
					uci_set(type, "remote_dns_doh", api.is_returnhome_mode() and "https://223.5.5.5/dns-query" or "https://1.1.1.1/dns-query")
				end
			end
		elseif uci_get(type, "dns_mode_auto") ~= "0" then
			local cur_dns_mode = uci_get(type, "dns_mode") or ""
			if cur_dns_mode ~= "tcp" and cur_dns_mode ~= "udp" then
				local has_sb = api.finded_com("sing-box")
				local has_xr = api.finded_com("xray")
				local node_type = uci_get(section, "type") or ""
				local new_dns_mode = (node_type == "Xray" and has_xr) and "xray"
					or ((node_type == "sing-box" and has_sb) and "sing-box"
					or (has_sb and "sing-box" or (has_xr and "xray" or "tcp")))
				if cur_dns_mode ~= new_dns_mode then
					uci_set(type, "dns_mode", new_dns_mode)
					local cur_dm = uci_get(type, "v2ray_dns_mode")
					if new_dns_mode == "xray" then
						if not cur_dm or cur_dm == "" or cur_dm == "http3" then
							uci_set(type, "v2ray_dns_mode", "doh")
						elseif cur_dm == "tls" or cur_dm == "quic" then
							uci_set(type, "v2ray_dns_mode", "tcp")
						end
					elseif new_dns_mode == "sing-box" and (not cur_dm or cur_dm == "") then
						uci_set(type, "v2ray_dns_mode", "doh")
					end
				end
			end
		end
	else
		if config == "default_node" then
			uci_del(type, "default_node_auto")
		end
		uci_set("@global[0]", "flush_set", "1")
	end
	if enable_global == "1" then
		uci_set("@global[0]", "enabled", "1")
	end
	uci_set(type, config, section)
	uci_save(true, true)
	local ref = http.getenv("HTTP_REFERER") or ""
	local ref_path = ref:match("^https?://[^/]+(/.*)$") or ref
	if ref_path ~= "" and ref_path:find("/" .. appname, 1, true) and not ref_path:find("/" .. appname .. "/log", 1, true) then
		http.redirect(ref_path)
	else
		http.redirect(api.url("node_list"))
	end
end

function copy_node()
	local section = http.formvalue("section")
	local sec = section and uci_get(section)
	if not sec or sec.protocol == "_shunt" then
		http.redirect(api.url("node_list"))
		return
	end
	local uid = api.gen_random_char()
	uci:section(c_config, "nodes", uid)
	for k, v in pairs(sec) do
		if not k:match("^%.") and k ~= "group" then
			if k == "remarks" then v = (v or "") .. "(1)" end
			uci_set(uid, k, v)
		end
	end
	uci_set(uid, "add_mode", 1)
	uci_save()
	http.redirect(api.url("node_config", uid))
end

local save_auto_snapshot

function clear_all_nodes()
	pcall(save_auto_snapshot, "pre_clear_nodes", false)
	uci_set('@global[0]', "enabled", "0")
	uci_set('@global[0]', "socks_enabled", "0")
	uci_del('@global[0]', "node")
	uci_del('@global[0]', "failover_backup_nodes")
	uci_foreach("socks", function(t)
		uci_del(t[".name"])
	end)
	uci_foreach("acl_rule", function(t)
		uci_del(t[".name"], "node")
	end)
	uci_foreach("nodes", function(node)
		if node.protocol ~= "_shunt" then
			uci_del(node['.name'])
		else
			uci_del(node['.name'], "default_fallback_nodes")
			uci_del(node['.name'], "default_proxy_tag")
			uci_del(node['.name'], "ruleset_download_detour")
			if node.default_node and not node.default_node:find("^_") then
				uci_del(node['.name'], "default_node")
			end
		end
	end)
	uci_foreach("simple_shunt_rule", function(r)
		uci_del(r[".name"], "fallback_nodes")
		uci_del(r[".name"], "proxy_tag")
		if r.node and r.node ~= "" and not r.node:find("^_") then
			uci_set(r[".name"], "node", "_default")
		end
	end)
	uci_foreach("subscribe_list", function(t)
		uci_del(t[".name"], "md5")
		if t.chain_proxy == "1" or t.chain_proxy == "2" then
			uci_del(t[".name"], "chain_proxy")
		end
		uci_del(t[".name"], "preproxy_node")
		uci_del(t[".name"], "to_node")
	end)

	uci_save(true, true)
end

local function purge_nodes_and_cleanup_refs(selected)
	if type(selected) ~= "table" or not next(selected) then
		return 0
	end

	local function filter_list_values(values)
		if not values then return nil, false end
		if type(values) ~= "table" then values = { values } end
		local remaining = {}
		for _, id in ipairs(values) do
			if not selected[id] then
				remaining[#remaining + 1] = id
			end
		end
		return remaining, (#remaining < #values)
	end

	local function remove_selected_from_list(t, option, target_sec)
		local remaining, changed = filter_list_values(t[option])
		if changed then
			uci_set(target_sec or t[".name"], option, remaining)
		end
	end

	local function clear_chain_proxy(t)
		local preproxy_removed = selected[t.preproxy_node]
		local to_node_removed = selected[t.to_node]
		if preproxy_removed then
			uci_del(t[".name"], "preproxy_node")
		end
		if to_node_removed then
			uci_del(t[".name"], "to_node")
		end
		if preproxy_removed or to_node_removed then
			uci_del(t[".name"], "chain_proxy")
		end
	end

	local nodes_to_delete = {}
	local surviving_nodes = {}
	local subscription_groups = {}
	uci_foreach("nodes", function(t)
		local id = t[".name"]
		if selected[id] then
			if t.protocol == "_shunt" then
				selected[id] = nil
			else
				nodes_to_delete[#nodes_to_delete + 1] = id
				if t.add_mode == "2" and t.group and t.group ~= "" then
					subscription_groups[t.group] = true
				end
				return
			end
		end
		surviving_nodes[#surviving_nodes + 1] = t
	end)

	if #nodes_to_delete == 0 then
		return 0
	end

	for _, t in ipairs(surviving_nodes) do
		local id = t[".name"]
		clear_chain_proxy(t)
		remove_selected_from_list(t, "urltest_node")
		remove_selected_from_list(t, "balancing_node")
		if selected[t.fallback_node] then
			uci_del(id, "fallback_node")
		end
		if selected[t.ruleset_download_detour] then
			uci_del(id, "ruleset_download_detour")
		end
		if selected[t.default_proxy_tag] then
			uci_del(id, "default_proxy_tag")
		end
		local new_dfbs, dfb_changed = filter_list_values(t.default_fallback_nodes)
		new_dfbs = new_dfbs or {}
		if selected[t.default_node] then
			if #new_dfbs > 0 then
				local promoted = table.remove(new_dfbs, 1)
				uci_set(id, "default_node", promoted)
				dfb_changed = true
			else
				uci_del(id, "default_node")
			end
		end
		if dfb_changed then
			uci_set(id, "default_fallback_nodes", new_dfbs)
		end
	end

	local global_sec = uci_get("@global[0]") or {}
	if selected[global_sec.node] then
		uci_del("@global[0]", "node")
	end
	remove_selected_from_list(global_sec, "failover_backup_nodes", "@global[0]")

	local replacement_node
	uci_foreach("socks", function(t)
		local id = t[".name"]
		remove_selected_from_list(t, "autoswitch_backup_node")
		if selected[t.node] then
			if replacement_node == nil then
				local node = api.get_random_normal_node(nodes_to_delete)
				replacement_node = node and node[".name"] or false
			end
			if replacement_node then
				uci_set(id, "node", replacement_node)
			else
				uci_set(id, "enabled", "0")
			end
		end
	end)

	uci_foreach("acl_rule", function(t)
		if selected[t.node] then
			uci_del(t[".name"], "node")
		end
	end)

	uci_foreach("simple_shunt_rule", function(r)
		local rname = r[".name"]
		if selected[r.proxy_tag] then
			uci_del(rname, "proxy_tag")
		end
		local new_fbs, fb_changed = filter_list_values(r.fallback_nodes)
		new_fbs = new_fbs or {}
		if selected[r.node] then
			if #new_fbs > 0 then
				local promoted = table.remove(new_fbs, 1)
				uci_set(rname, "node", promoted)
				fb_changed = true
			else
				uci_set(rname, "node", "_default")
			end
		end
		if fb_changed then
			uci_set(rname, "fallback_nodes", new_fbs)
		end
	end)

	uci_foreach("subscribe_list", function(t)
		clear_chain_proxy(t)
		if subscription_groups[t.remark] then
			uci_del(t[".name"], "md5")
		end
	end)

	for _, id in ipairs(nodes_to_delete) do
		uci_del(id)
	end
	return #nodes_to_delete
end

function delete_select_nodes()
	local ids = http.formvalue("ids") or ""
	local redirect = http.formvalue("redirect")
	local selected = {}
	for id in ids:gmatch("[^,]+") do
		if id ~= "" then
			selected[id] = true
		end
	end
	local deleted_cnt = purge_nodes_and_cleanup_refs(selected)
	if deleted_cnt == 0 then
		if redirect == "1" then
			http.redirect(api.url("node_list"))
		end
		return
	end
	if redirect == "1" then
		uci_save()
		http.redirect(api.url("node_list"))
	else
		uci_save(true, true)
	end
end

function get_node()
	local id = http.formvalue("id")
	local result = {}

	local function add_is_ipv6_key(o)
		if o and o.address and o.address:find(":", 1, true) then
			local f = api.get_ipv6_full(o.address)
			if f ~= "" then
				o.ipv6 = true
				o.full_address = f
			end
		end
	end

	if id then
		result = uci_get(id)
		add_is_ipv6_key(result)
	else
		local default_nodes = {}
		local other_nodes = {}
		uci_foreach("nodes", function(t)
			if t.protocol == "_shunt" then return end
			add_is_ipv6_key(t)
			if not t.group or t.group == "" then
				default_nodes[#default_nodes + 1] = t
			else
				other_nodes[#other_nodes + 1] = t
			end
		end)
		for i = 1, #default_nodes do result[#result + 1] = default_nodes[i] end
		for i = 1, #other_nodes do result[#result + 1] = other_nodes[i] end
	end
	http_write_json(result)
end

function reassign_group()
	local ids = http.formvalue("ids") or ""
	local group = http.formvalue("group") or "default"
	for id in ids:gmatch("([^,]+)") do
		if group ~="" and group ~= "default" then
			api.sh_uci_set(c_config, id, "group", group)
		else
			api.sh_uci_del(c_config, id, "group")
		end
	end
	api.sh_uci_commit(c_config)
	http_write_json({ status = "ok" })
end

function update_rules()
	local update = http.formvalue("update") or ""
	if update == "" then
		http_write_json_error({ message = "missing update target" })
		return
	end
	local rule_log_file = api.CACHE_PATH .. "/rule_manual.log"
	local rule_state_file = api.CACHE_PATH .. "/rule_manual.state"
	fs.mkdirr(api.CACHE_PATH)
	local is_locked, holder = probe_sub_rule_lock()
	if is_locked then
		if holder == "r" and fs.access(rule_log_file) then
			if not fs.access(rule_state_file) then
				fs.writefile(rule_state_file, "running|" .. tostring(os.time()))
			end
			http_write_json_ok()
			return
		end
		fs.writefile(rule_log_file, os.date("%Y-%m-%d %H:%M:%S: ") .. "节点订阅正在后台运行，本次规则更新跳过，请稍候再试。\n")
		fs.writefile(rule_state_file, "error|" .. tostring(os.time()))
		http_write_json_ok()
		return
	end
	fs.writefile(rule_log_file, os.date("%Y-%m-%d %H:%M:%S: ") .. "正在启动规则更新任务 (" .. update .. ")...\n")
	fs.writefile(rule_state_file, "starting|" .. tostring(os.time()))
	luci.sys.call("(lua /usr/share/passwall/rule_update.lua log " .. util.shellquote(update) .. " manual) </dev/null >/dev/null 2>&1 &")
	http_write_json_ok()
end

function rule_update_status()
	local rule_log_file = api.CACHE_PATH .. "/rule_manual.log"
	local rule_state_file = api.CACHE_PATH .. "/rule_manual.state"
	local raw_state = fs.readfile(rule_state_file) or ""
	local state, ts = raw_state:match("^([%a_]+)|(%d+)")
	ts = tonumber(ts) or 0
	local is_locked = probe_sub_rule_lock()
	local running = false
	if state == "ok" or state == "warn" or state == "error" then
		running = false
	elseif state == "running" then
		if is_locked then
			running = true
		else
			local recheck = (fs.readfile(rule_state_file) or ""):match("^([%a_]+)|")
			if recheck == "ok" or recheck == "warn" or recheck == "error" then
				state = recheck
				running = false
			else
				state = "error"
				running = false
			end
		end
	elseif state == "starting" then
		if is_locked then
			state = "running"
			running = true
		elseif (os.time() - ts) <= 5 then
			running = true
		else
			local recheck = (fs.readfile(rule_state_file) or ""):match("^([%a_]+)|")
			if recheck and recheck ~= "starting" then
				state = recheck
				running = (recheck == "running" and is_locked) or false
			else
				state = "error"
				running = false
			end
		end
	else
		state = "idle"
		running = false
	end
	local log_txt = fs.readfile(rule_log_file) or ""
	http_write_json({ running = running, status = state, log = log_txt })
end

function rollback_rules()
	local arg_type = http.formvalue("type")
	if arg_type ~= "geoip" and arg_type ~= "geosite" then
		http_write_json_error()
		return
	end
	local bak_dir = "/tmp/bak_v2ray/"
	local geo_dir = (uci_get("@global_rules[0]", "v2ray_location_asset") or "/usr/share/v2ray/"):gsub("/+$", "") .. "/"
	fs.move(bak_dir .. arg_type .. ".dat", geo_dir .. arg_type .. ".dat")
	fs.rmdir(bak_dir)
	uci_set("@global[0]", "flush_set", "1")
	uci_save(true)
	http_write_json_ok()
end

function server_update_config()
	local id = http.formvalue("id") -- Node id
	local data = http.formvalue("data") -- json new Data
	if id and data then
		local data_t = jsonParse(data) or {}
		if next(data_t) then
			for k, v in pairs(data_t) do
				api.uci_set_s(id, k, v)
			end
			api.uci_save_s()
			http_write_json_ok()
			return
		end
	end
	http_write_json_error()
end

function server_status()
	local e = {}
	local id = http.formvalue("id") or ""
	e.index = http.formvalue("index")
	e.status = id:match("^[%w_%-]+$") ~= nil and luci.sys.call(string.format("busybox pgrep -af '%s/bin/' 2>/dev/null | grep -q -Fi %s", appname .. "_server", util.shellquote(id))) == 0
	http_write_json(e)
end

function server_log()
	local id = http.formvalue("id") or ""
	if not id:match("^[%w_%-]+$") then return end
	local f_file = api.S_TMP_PATH .. "/" .. id .. ".log"
	http.prepare_content("text/html; charset=utf-8")
	if nixio.fs.access(f_file) then
		local xml = require "luci.xml"
		local content = fs.readfile(f_file) or ""
		content = xml.pcdata(content):gsub("\n", "<br />")
		http.write(content)
	else
		http.write(string.format("<script>alert('%s');window.close();</script>", i18n.translate("Not enabled log")))
	end
end

function server_get_log()
	http.write(luci.sys.exec("[ -f '/tmp/log/passwall_server.log' ] && cat /tmp/log/passwall_server.log"))
end

function server_clear_log()
	luci.sys.call("echo '' > /tmp/log/passwall_server.log")
end

function com_check(comname)
	local json = api.to_check("",comname)
	http_write_json(json)
end

function com_update(comname)
	local json = nil
	local task = http.formvalue("task")
	if task == "progress" then
		json = api.to_download_progress(comname, http.formvalue("id"), http.formvalue("total_size"))
	elseif task == "extract" then
		json = api.to_extract(comname, http.formvalue("file"), http.formvalue("subfix"))
	elseif task == "move" then
		json = api.to_move(comname, http.formvalue("file"))
	else
		json = api.to_download(comname, http.formvalue("url"), http.formvalue("size"), http.formvalue("id"))
	end

	http_write_json(json)
end

function com_version(comname)
	local version = api.get_app_version(comname)
	http_write_json_ok(version)
end



local backup_files = {
	"/etc/config/passwall",
	"/etc/config/passwall_server",
	"/etc/passwall/rules/block_host",
	"/etc/passwall/rules/block_ip",
	"/etc/passwall/rules/direct_host",
	"/etc/passwall/rules/direct_ip",
	"/etc/passwall/rules/proxy_host",
	"/etc/passwall/rules/proxy_ip",
	"/etc/passwall/rules/domains_excluded"
}

local SNAPSHOT_DIR = "/etc/passwall/snapshots"
local SNAPSHOT_MAX_KEEP = 5

local function has_meaningful_config()
	local has_any = false
	uci:foreach(c_config, "nodes", function(n)
		if n.protocol ~= "_shunt" and ((n.address and n.address ~= "") or n.hysteria2_realms == "1") then
			has_any = true
			return false
		end
	end)
	if has_any then return true end
	uci:foreach(c_config, "subscribe_list", function(s)
		if s.url and s.url ~= "" then
			has_any = true
			return false
		end
	end)
	if has_any then return true end
	uci:foreach(c_config, "simple_shunt_rule", function()
		has_any = true
		return false
	end)
	return has_any
end

local function list_local_snapshots()
	local out = {}
	if not fs.access(SNAPSHOT_DIR) then return out end
	local iter = fs.dir(SNAPSHOT_DIR)
	if not iter then return out end
	for fname in iter do
		if fname:match("^snap_%d+_[%w_%-]+%.tar%.gz$") then
			local full = SNAPSHOT_DIR .. "/" .. fname
			local ts_str, reason = fname:match("^snap_(%d+)_([%w_%-]+)%.tar%.gz$")
			local ts = tonumber(ts_str) or (fs.stat(full, "mtime") or 0)
			local sz = fs.stat(full, "size") or 0
			out[#out + 1] = {
				name = fname,
				time = ts,
				date_str = os.date("%Y-%m-%d %H:%M:%S", ts),
				size = sz,
				reason = reason or "manual",
			}
		end
	end
	table.sort(out, function(a, b) return a.time > b.time end)
	return out
end

save_auto_snapshot = function(reason, force_even_empty)
	if not force_even_empty and not has_meaningful_config() then
		return nil
	end
	fs.mkdirr(SNAPSHOT_DIR)
	local safe_reason = tostring(reason or "auto"):gsub("[^%w_%-]", "_"):sub(1, 20)
	local ts = os.time()
	local snap_name = string.format("snap_%d_%s.tar.gz", ts, safe_reason)
	local snap_path = SNAPSHOT_DIR .. "/" .. snap_name
	local existing_files = {}
	for _, bf in ipairs(backup_files) do
		if fs.access(bf) then
			existing_files[#existing_files + 1] = util.shellquote(bf)
		end
	end
	if #existing_files == 0 then return nil end
	local version_file = "/tmp/passwall-version"
	local version = (api.get_version() or ""):match("^([^-]+)") or ""
	fs.writefile(version_file, version .. "\n")
	local rc = luci.sys.call("tar -czf " .. util.shellquote(snap_path) .. " " .. table.concat(existing_files, " ") .. " -C /tmp passwall-version >/dev/null 2>&1")
	api.remove(version_file)
	if rc ~= 0 or not fs.access(snap_path) then
		api.remove(snap_path)
		return nil
	end
	local snaps = list_local_snapshots()
	for i = SNAPSHOT_MAX_KEEP + 1, #snaps do
		api.remove(SNAPSHOT_DIR .. "/" .. snaps[i].name)
	end
	return snap_name
end

local function parse_uci_blocks(content)
	local blocks = {}
	local cur = nil
	for raw_line in tostring(content or ""):gsub("\r\n", "\n"):gmatch("[^\n]*") do
		local stype = raw_line:match("^%s*config%s+([%w_]+)")
		if stype then
			if cur then blocks[#blocks + 1] = cur end
			local sname = raw_line:match("^%s*config%s+[%w_]+%s+['\"]([^'\"]+)['\"]")
				or raw_line:match("^%s*config%s+[%w_]+%s+([%w_%-]+)")
			local is_shunt_singleton = false
			cur = { stype = stype, sname = sname or "", lines = { raw_line }, is_shunt_singleton = false }
		elseif cur then
			cur.lines[#cur.lines + 1] = raw_line
			if cur.stype == "nodes" and raw_line:match("option%s+protocol%s+['\"]_shunt['\"]") and raw_line:find("_shunt", 1, true) then
				cur.is_shunt_singleton = true
			end
			if cur.stype == "nodes" and raw_line:match("option%s+shunt_mode%s+['\"]simple['\"]") then
				cur.is_shunt_singleton = true
			end
		end
	end
	if cur then blocks[#blocks + 1] = cur end
	return blocks
end

local function classify_uci_block(b)
	if b.stype == "subscribe_list" then
		return "nodes_subs"
	elseif b.stype == "nodes" then
		if b.is_shunt_singleton or b.sname == "simpleshunt" then
			return "shunt_rules"
		end
		return "nodes_subs"
	elseif b.stype == "simple_shunt_rule" or b.stype == "shunt_rules" or b.stype == "acl_rule" then
		return "shunt_rules"
	else
		-- global, global_forwarding, global_subscribe, global_rules, global_delay, global_singbox, global_xray, global_other, global_app, socks
		return "dns_system"
	end
end

local function serialize_uci_blocks(blocks)
	local parts = {}
	for _, b in ipairs(blocks) do
		parts[#parts + 1] = table.concat(b.lines, "\n")
	end
	return table.concat(parts, "\n") .. "\n"
end

local function parse_mods_set(mods_str)
	if not mods_str or mods_str == "" or mods_str == "all" then
		return { nodes_subs = true, shunt_rules = true, dns_system = true, server = true }, true
	end
	local m = {}
	for tok in tostring(mods_str):gmatch("[^,%s]+") do
		m[tok] = true
	end
	local is_all = (m.nodes_subs and m.shunt_rules and m.dns_system and m.server) and true or false
	return m, is_all
end

local function build_backup_archive(mods_str)
	local mods, is_all = parse_mods_set(mods_str)
	local date = os.date("%y%m%d%H%M")
	local stage_root = "/tmp/pw_bk_build_" .. api.gen_random_char(6)
	local tar_file = "/tmp/passwall-" .. date .. "-backup.tar.gz"
	api.remove(tar_file)
	fs.mkdirr(stage_root .. "/etc/config")
	fs.mkdirr(stage_root .. "/etc/passwall/rules")

	local version = (api.get_version() or ""):match("^([^-]+)") or ""
	fs.writefile(stage_root .. "/passwall-version", version .. "\n")

	local items_to_tar = { "passwall-version" }

	if fs.access("/etc/config/passwall") and (mods.nodes_subs or mods.shunt_rules or mods.dns_system) then
		if mods.nodes_subs and mods.shunt_rules and mods.dns_system then
			luci.sys.call("cp -f /etc/config/passwall " .. util.shellquote(stage_root .. "/etc/config/passwall"))
		else
			local raw_pw = fs.readfile("/etc/config/passwall") or ""
			local kept = {}
			for _, b in ipairs(parse_uci_blocks(raw_pw)) do
				if mods[classify_uci_block(b)] then
					kept[#kept + 1] = b
				end
			end
			fs.writefile(stage_root .. "/etc/config/passwall", serialize_uci_blocks(kept))
		end
		items_to_tar[#items_to_tar + 1] = "etc/config/passwall"
	end

	if mods.server and fs.access("/etc/config/passwall_server") then
		luci.sys.call("cp -f /etc/config/passwall_server " .. util.shellquote(stage_root .. "/etc/config/passwall_server"))
		items_to_tar[#items_to_tar + 1] = "etc/config/passwall_server"
	end

	if mods.shunt_rules then
		for _, bf in ipairs(backup_files) do
			if bf:find("^/etc/passwall/rules/") and fs.access(bf) then
				local rel = bf:sub(2)
				luci.sys.call("cp -f " .. util.shellquote(bf) .. " " .. util.shellquote(stage_root .. "/" .. rel))
				items_to_tar[#items_to_tar + 1] = rel
			end
		end
	end

	luci.sys.call("tar -czf " .. util.shellquote(tar_file) .. " -C " .. util.shellquote(stage_root) .. " " .. table.concat(items_to_tar, " ") .. " >/dev/null 2>&1")
	api.remove(stage_root)

	local dl_name = "passwall-" .. date .. "-backup.tar.gz"
	return tar_file, dl_name, nil
end

local function inspect_extracted_dir(temp_dir)
	local summary = {
		version = "",
		nodes_count = 0,
		subs_count = 0,
		shunt_rules_count = 0,
		acl_count = 0,
		has_dns_system = false,
		has_rule_files = false,
		has_server = false,
	}
	if fs.access(temp_dir .. "/passwall-version") then
		summary.version = api.trim(fs.readfile(temp_dir .. "/passwall-version") or "")
	end
	local pw_cfg = temp_dir .. "/etc/config/passwall"
	if fs.access(pw_cfg) then
		local blocks = parse_uci_blocks(fs.readfile(pw_cfg) or "")
		for _, b in ipairs(blocks) do
			local cat = classify_uci_block(b)
			if b.stype == "nodes" and cat == "nodes_subs" then
				summary.nodes_count = summary.nodes_count + 1
			elseif b.stype == "subscribe_list" then
				summary.subs_count = summary.subs_count + 1
			elseif b.stype == "simple_shunt_rule" or b.stype == "shunt_rules" then
				summary.shunt_rules_count = summary.shunt_rules_count + 1
			elseif b.stype == "acl_rule" then
				summary.acl_count = summary.acl_count + 1
			elseif cat == "dns_system" then
				summary.has_dns_system = true
			end
		end
	end
	for _, bf in ipairs(backup_files) do
		if bf:find("^/etc/passwall/rules/") and fs.access(temp_dir .. bf) then
			summary.has_rule_files = true
			break
		end
	end
	if fs.access(temp_dir .. "/etc/config/passwall_server") then
		summary.has_server = true
	end
	return summary
end

local function apply_extracted_backup(temp_dir, legacy_type, mods_str, node_mode)
	save_auto_snapshot("pre_restore", false)
	uci:revert(c_config)
	uci:revert(api.s_config)

	local mods, is_all
	if legacy_type == "client" then
		mods = { nodes_subs = true, shunt_rules = true, dns_system = true, server = false }
		is_all = false
	elseif legacy_type == "server" then
		mods = { nodes_subs = false, shunt_rules = false, dns_system = false, server = true }
		is_all = false
	else
		mods, is_all = parse_mods_set(mods_str)
	end
	node_mode = (node_mode == "merge") and "merge" or "replace"

	local touched_client = false
	local touched_server = false
	local src_pw = temp_dir .. "/etc/config/passwall"

	if fs.access(src_pw) and (mods.nodes_subs or mods.shunt_rules or mods.dns_system) then
		if mods.nodes_subs and mods.shunt_rules and mods.dns_system and node_mode == "replace" then
			luci.sys.call("cp -f " .. util.shellquote(src_pw) .. " /etc/config/passwall")
			touched_client = true
		else
			local cur_blocks = parse_uci_blocks(fs.readfile("/etc/config/passwall") or "")
			local inc_blocks = parse_uci_blocks(fs.readfile(src_pw) or "")
			local out_blocks = {}
			local existing_names = {}

			-- 1. Keep untouched categories (and existing nodes/subs when merging)
			for _, cb in ipairs(cur_blocks) do
				local cat = classify_uci_block(cb)
				if not mods[cat] then
					out_blocks[#out_blocks + 1] = cb
					if cb.sname ~= "" then existing_names[cb.sname] = true end
				elseif cat == "nodes_subs" and node_mode == "merge" then
					out_blocks[#out_blocks + 1] = cb
					if cb.sname ~= "" then existing_names[cb.sname] = true end
				end
			end

			-- 2. Inject selected incoming categories
			for _, ib in ipairs(inc_blocks) do
				local cat = classify_uci_block(ib)
				if mods[cat] then
					if cat == "nodes_subs" and node_mode == "merge" then
						if ib.sname == "" or not existing_names[ib.sname] then
							out_blocks[#out_blocks + 1] = ib
							if ib.sname ~= "" then existing_names[ib.sname] = true end
						end
					else
						out_blocks[#out_blocks + 1] = ib
					end
				end
			end

			-- Ensure global node pointer remains valid if nodes_subs wasn't restored or active node disappeared
			fs.writefile("/etc/config/passwall", serialize_uci_blocks(out_blocks))
			touched_client = true
		end
	end

	if mods.shunt_rules then
		fs.mkdirr("/etc/passwall/rules")
		for _, bf in ipairs(backup_files) do
			if bf:find("^/etc/passwall/rules/") and fs.access(temp_dir .. bf) then
				luci.sys.call("cp -f " .. util.shellquote(temp_dir .. bf) .. " " .. util.shellquote(bf))
				touched_client = true
			end
		end
	end

	if mods.server and fs.access(temp_dir .. "/etc/config/passwall_server") then
		luci.sys.call("cp -f " .. util.shellquote(temp_dir .. "/etc/config/passwall_server") .. " /etc/config/passwall_server")
		touched_server = true
	end

	if touched_client then
		api.log(" * PassWall 备份还原成功…")
		api.log(" * 重启 PassWall 服务中…\n")
		api.sh_uci_set(c_config, "@global[0]", "flush_set", "1", true)
		luci.sys.call('(/etc/init.d/passwall restart) </dev/null >/dev/null 2>&1 &')
	end
	if touched_server then
		luci.sys.call('(/etc/init.d/passwall_server restart) </dev/null >/dev/null 2>&1 &')
	end
	return touched_client or touched_server
end

function create_backup()
	local mods_str = http.formvalue("mods") or "all"
	local out_file, dl_name, err = build_backup_archive(mods_str)
	if not out_file then
		http.status(400, "Bad Request")
		http_write_json({ ok = false, message = err or "Backup failed" })
		return
	end
	http.header("Content-Disposition", "attachment; filename=" .. dl_name)
	http.header("X-Backup-Filename", dl_name)
	http.prepare_content("application/octet-stream")
	http.write(fs.readfile(out_file) or "")
	api.remove(out_file)
end

function inspect_backup()
	local result = { status = "error", message = "unknown error" }
	local ok, err = pcall(function()
		local stage_token = api.trim(http.formvalue("stage_token") or "")
		local file_path

		if stage_token ~= "" and stage_token:match("^pw_stage_[%w]+$") then
			file_path = "/tmp/" .. stage_token
			if not fs.access(file_path) then
				result = { status = "error", message = i18n.translate("Staged backup file expired, please select the file again.") }
				return
			end
		else
			local filename = http.formvalue("filename")
			local chunk = http.formvalue("chunk")
			local chunk_index = tonumber(http.formvalue("chunk_index") or "-1")
			local total_chunks = tonumber(http.formvalue("total_chunks") or "-1")
			if not filename or not chunk then
				result = { status = "error", message = "Missing upload chunk" }
				return
			end
			local token = http.formvalue("upload_id") or ""
			if not token:match("^pw_stage_[%w]+$") then
				token = "pw_stage_" .. api.gen_random_char(10)
			end
			file_path = "/tmp/" .. token
			local decoded = nixio.bin.b64decode(chunk)
			if not decoded then
				result = { status = "error", message = "Base64 decode failed" }
				return
			end
			local fp = io.open(file_path, (chunk_index == 0) and "wb" or "ab")
			if not fp then
				result = { status = "error", message = "Failed to stage upload" }
				return
			end
			fp:write(decoded)
			fp:close()
			if chunk_index + 1 < total_chunks then
				result = { status = "chunk", stage_token = token }
				return
			end
			stage_token = token
		end

		local temp_dir = "/tmp/pw_inspect_" .. api.gen_random_char(6)
		fs.mkdirr(temp_dir)
		local rc = luci.sys.call("tar -xzf " .. util.shellquote(file_path) .. " -C " .. util.shellquote(temp_dir) .. " >/dev/null 2>&1")
		if rc ~= 0 then
			api.remove(temp_dir)
			api.remove(file_path)
			result = { status = "error", message = i18n.translate("Invalid or corrupted PassWall backup archive.") }
			return
		end

		local summary = inspect_extracted_dir(temp_dir)
		api.remove(temp_dir)
		result = {
			status = "ready",
			stage_token = stage_token,
			summary = summary,
		}
	end)
	if not ok then
		result = { status = "error", message = tostring(err) }
	end
	http_write_json(result)
end

function restore_backup()
	local legacy_type = http.formvalue("type")
	local mods_str = http.formvalue("mods") or ""
	local node_mode = http.formvalue("node_mode") or "replace"
	local stage_token = api.trim(http.formvalue("stage_token") or "")
	local result = { status = "error", message = "unknown error" }

	local ok, err = pcall(function()
		local file_path
		if stage_token ~= "" and stage_token:match("^pw_stage_[%w]+$") then
			file_path = "/tmp/" .. stage_token
			if not fs.access(file_path) then
				result = { status = "error", message = i18n.translate("Staged backup file expired, please upload again.") }
				return
			end
		else
			local filename = http.formvalue("filename")
			local chunk = http.formvalue("chunk")
			local chunk_index = tonumber(http.formvalue("chunk_index") or "-1")
			local total_chunks = tonumber(http.formvalue("total_chunks") or "-1")
			if not filename then
				result = { status = "error", message = "Missing filename" }
				return
			end
			if not chunk then
				result = { status = "error", message = "Missing chunk data" }
				return
			end
			filename = filename:match("[^/\\]+$")
			if not filename or filename == "" or filename == "." or filename == ".." then
				result = { status = "error", message = "Invalid filename" }
				return
			end
			file_path = "/tmp/" .. filename
			local decoded = nixio.bin.b64decode(chunk)
			if not decoded then
				result = { status = "error", message = "Base64 decode failed" }
				return
			end
			local fp = io.open(file_path, (chunk_index == 0) and "wb" or "ab")
			if not fp then
				result = { status = "error", message = "Failed to open file: " .. file_path }
				return
			end
			fp:write(decoded)
			fp:close()
			if chunk_index + 1 < total_chunks then
				result = { status = "success", message = "Chunk received" }
				return
			end
		end

		luci.sys.call("echo '' > /tmp/log/passwall.log")
		api.log(" * PassWall 备份文件校验通过…")
		local temp_dir = "/tmp/passwall_bak_" .. api.gen_random_char(5)
		fs.mkdirr(temp_dir)
		if luci.sys.call("tar -xzf " .. util.shellquote(file_path) .. " -C " .. util.shellquote(temp_dir) .. " >/dev/null 2>&1") == 0 then
			if fs.access(temp_dir .. "/passwall-version") then
				local ver = api.trim(fs.readfile(temp_dir .. "/passwall-version") or "")
				if ver ~= "" then
					api.log(" * 备份文件由 PassWall " .. ver .. " 生成。")
				end
			end
			apply_extracted_backup(temp_dir, (mods_str == "") and legacy_type or nil, mods_str, node_mode)
			result = { status = "success", message = "Upload completed" }
		else
			api.log(" * PassWall 备份文件解压失败，请重试！")
			result = { status = "error", message = "Decompression failed" }
		end
		api.remove(temp_dir)
		api.remove(file_path)
	end)
	if not ok then
		result = { status = "error", message = tostring(err) }
	end
	http_write_json(result)
end

function snapshot_action()
	local act = api.trim(http.formvalue("act") or "list")
	if act == "list" then
		http_write_json({ ok = true, list = list_local_snapshots() })
		return
	elseif act == "create" then
		local name = save_auto_snapshot("manual", true)
		if not name then
			http_write_json({ ok = false, message = i18n.translate("Failed to create snapshot.") })
			return
		end
		http_write_json({ ok = true, name = name, list = list_local_snapshots() })
		return
	elseif act == "delete" then
		local name = api.trim(http.formvalue("name") or "")
		if name == "all" then
			for _, s in ipairs(list_local_snapshots()) do
				api.remove(SNAPSHOT_DIR .. "/" .. s.name)
			end
		elseif name:match("^snap_%d+_[%w_%-]+%.tar%.gz$") then
			api.remove(SNAPSHOT_DIR .. "/" .. name)
		end
		http_write_json({ ok = true, list = list_local_snapshots() })
		return
	elseif act == "stage" then
		-- Stage a local snapshot into /tmp/pw_stage_* so user can selectively pick modules to restore!
		local name = api.trim(http.formvalue("name") or "")
		local full = SNAPSHOT_DIR .. "/" .. name
		if not name:match("^snap_%d+_[%w_%-]+%.tar%.gz$") or not fs.access(full) then
			http_write_json({ ok = false, message = i18n.translate("Snapshot not found.") })
			return
		end
		local token = "pw_stage_" .. api.gen_random_char(10)
		local stage_p = "/tmp/" .. token
		luci.sys.call("cp -f " .. util.shellquote(full) .. " " .. util.shellquote(stage_p))
		local temp_dir = "/tmp/pw_snap_ins_" .. api.gen_random_char(5)
		fs.mkdirr(temp_dir)
		luci.sys.call("tar -xzf " .. util.shellquote(stage_p) .. " -C " .. util.shellquote(temp_dir) .. " >/dev/null 2>&1")
		local summary = inspect_extracted_dir(temp_dir)
		api.remove(temp_dir)
		http_write_json({ ok = true, status = "ready", stage_token = token, summary = summary })
		return
	end
	http_write_json({ ok = false, message = "Unknown action" })
end

function reset_config()
	local type = http.formvalue("type")
	save_auto_snapshot("pre_reset_" .. tostring(type or "all"), false)
	if type == "client" then
		uci:revert(c_config)
		luci.sys.call("echo '' > /tmp/log/passwall.log")
		luci.sys.call('/etc/init.d/passwall stop')
		if luci.sys.call('[ -s "/usr/share/passwall/0_default_config" ]') == 0 then
			luci.sys.call('cp -f /usr/share/passwall/0_default_config /etc/config/passwall')
			local files = {
				"direct_host", "direct_ip", "proxy_host", "proxy_ip", "block_host", "block_ip",
				"domains_excluded"
			}
			for _, f in ipairs(files) do
				luci.sys.call("cp -f /usr/share/passwall/rules/" .. f .. " /etc/passwall/rules/" .. f)
			end
			api.log(" * 恢复默认配置成功。")
		else
			api.log(" * 找不到默认配置文件，重置失败！")
		end
	elseif type == "server" then
		uci:revert(api.s_config)
		luci.sys.call("echo '' > /tmp/log/passwall_server.log")
		luci.sys.call('/etc/init.d/passwall_server stop')
		luci.sys.call("echo \"config global 'global'\" > /etc/config/passwall_server")
	end
end

function subscribe_del_node()
	local remark = http.formvalue("remark")
	if remark and remark ~= "" then
		luci.sys.call("lua /usr/share/" .. appname .. "/subscribe.lua truncate " .. luci.util.shellquote(remark) .. " > /dev/null 2>&1")
	end
	http.status(200, "OK")
end

function subscribe_del_all()
	luci.sys.call("lua /usr/share/" .. appname .. "/subscribe.lua truncate > /dev/null 2>&1")
	http.status(200, "OK")
end

local function sync_renamed_sub_group(old_remark, new_remark)
	if not old_remark or old_remark == "" or old_remark == new_remark then return end
	local function rename_encoded(raw)
		if not raw or raw == "" then return nil end
		local gs, changed = "", false
		for g in raw:gmatch("%S+") do
			if api.UrlDecode(g):lower() == old_remark:lower() then
				gs = gs .. " " .. api.UrlEncode(new_remark)
				changed = true
			else
				gs = gs .. " " .. g
			end
		end
		return changed and api.trim(gs) or nil
	end
	uci_foreach("nodes", function(e)
		if e.group and e.group:lower() == old_remark:lower() then
			uci_set(e[".name"], "group", new_remark)
		end
		if (e.protocol == "_balancing" or e.protocol == "_urltest") and e.node_group then
			local gs = rename_encoded(e.node_group)
			if gs then uci_set(e[".name"], "node_group", gs) end
		end
	end)
	local fo_ng = rename_encoded(uci_get("@global[0]", "failover_node_group"))
	if fo_ng then uci_set("@global[0]", "failover_node_group", fo_ng) end
	uci_foreach("socks", function(sk)
		local s_ng = rename_encoded(sk.backup_node_group)
		if s_ng then uci_set(sk[".name"], "backup_node_group", s_ng) end
	end)
end

local function upsert_subscribe_item(section, remark, current_url)
	current_url = (current_url or ""):gsub("%s+", ""):gsub("%z", "")
	if not section:match("^[%w_%-]+$") or current_url == "" then
		return false, i18n.translate("Subscribe URL cannot be empty.")
	end
	local existing = uci_get(section)
	remark = api.trim(remark or (existing and existing.remark) or "")
	if remark == "" then
		return false, i18n.translate("Remark cannot be empty.")
	end
	if remark:lower() == "default" then
		return false, i18n.translate("This remark already exists, please change a new remark.")
	end
	local dup = false
	uci_foreach("subscribe_list", function(e)
		if e[".name"] ~= section and e.remark and e.remark:lower() == remark:lower() then
			dup = true
			return false
		end
	end)
	if dup then
		return false, i18n.translate("This remark already exists, please change a new remark.")
	end
	if not existing then
		uci:section(c_config, "subscribe_list", section)
		uci_set(section, "update_week_mode", "7")
		uci_set(section, "update_time_mode", "04:30")
	elseif existing.remark and existing.remark ~= remark then
		sync_renamed_sub_group(existing.remark, remark)
	end
	if not existing or existing.remark ~= remark or existing.url ~= current_url then
		uci_set(section, "remark", remark)
		uci_set(section, "url", current_url)
		uci_del(section, "md5")
	end
	return true
end

probe_sub_rule_lock = function()
	local lock_fd = api.nixio.open(api.LOCK_PREFIX .. "_sub_rule.lock", api.nixio.open_flags("rdwr", "creat"))
	local is_locked, holder = false, ""
	if lock_fd then
		if lock_fd:lock("tlock") then
			lock_fd:lock("ulock")
		else
			is_locked = true
			holder = lock_fd:read(1) or ""
		end
		lock_fd:close()
	end
	return is_locked, holder
end

local function start_manual_subscribe(cmd_args)
	local sub_log_file = api.CACHE_PATH .. "/sub_manual.log"
	local sub_state_file = api.CACHE_PATH .. "/sub_manual.state"
	fs.mkdirr(api.CACHE_PATH)
	local is_locked, holder = probe_sub_rule_lock()
	if is_locked then
		if holder == "s" and fs.access(sub_log_file) then
			if not fs.access(sub_state_file) then
				fs.writefile(sub_state_file, "running|" .. tostring(os.time()))
			end
			return
		end
		fs.writefile(sub_log_file, os.date("%Y-%m-%d %H:%M:%S ") .. "规则更新正在后台运行，本次订阅请求跳过，请稍候再试。\n")
		fs.writefile(sub_state_file, "error|" .. tostring(os.time()))
		return
	end
	fs.writefile(sub_log_file, os.date("%Y-%m-%d %H:%M:%S ") .. "正在启动订阅任务...\n")
	fs.writefile(sub_state_file, "starting|" .. tostring(os.time()))
	luci.sys.call("(lua /usr/share/" .. appname .. "/subscribe.lua " .. cmd_args .. ") </dev/null >/dev/null 2>&1 &")
end

function subscribe_status()
	local sub_log_file = api.CACHE_PATH .. "/sub_manual.log"
	local sub_state_file = api.CACHE_PATH .. "/sub_manual.state"
	local raw_state = fs.readfile(sub_state_file) or ""
	local state, ts = raw_state:match("^([%a_]+)|(%d+)")
	ts = tonumber(ts) or 0
	local is_locked = probe_sub_rule_lock()
	local running = false
	if state == "ok" or state == "warn" or state == "error" then
		running = false
	elseif state == "running" then
		if is_locked then
			running = true
		else
			local recheck = (fs.readfile(sub_state_file) or ""):match("^([%a_]+)|")
			if recheck == "ok" or recheck == "warn" or recheck == "error" then
				state = recheck
				running = false
			else
				state = "error"
				running = false
			end
		end
	elseif state == "starting" then
		if is_locked then
			state = "running"
			running = true
		elseif (os.time() - ts) <= 5 then
			running = true
		else
			local recheck = (fs.readfile(sub_state_file) or ""):match("^([%a_]+)|")
			if recheck and recheck ~= "starting" then
				state = recheck
				running = (recheck == "running" and is_locked) or false
			else
				state = "error"
				running = false
			end
		end
	else
		state = "idle"
		running = false
	end
	local log_txt = fs.readfile(sub_log_file) or ""
	http_write_json({ running = running, status = state, log = log_txt })
end

function subscribe_manual()
	local section = http.formvalue("section") or ""
	local current_url = http.formvalue("url") or ""
	local remark = http.formvalue("remark")
	local access_mode = http.formvalue("access_mode")
	local user_agent = http.formvalue("user_agent")
	local ok, err = upsert_subscribe_item(section, remark, current_url)
	if not ok then
		http_write_json({ success = false, msg = err })
		return
	end
	if access_mode ~= nil then
		if access_mode == "" then uci_del(section, "access_mode") else uci_set(section, "access_mode", access_mode) end
	end
	if user_agent ~= nil then
		user_agent = api.trim(user_agent)
		if user_agent == "" then
			uci_del(section, "user_agent")
		else
			uci_set(section, "user_agent", user_agent)
		end
	end
	uci_save(true, true)
	start_manual_subscribe("start " .. util.shellquote(section) .. " manual")
	http_write_json({ success = true, msg = "Subscribe triggered." })
end

function subscribe_manual_all()
	local sections = http.formvalue("sections") or ""
	local urls = http.formvalue("urls") or ""
	local remarks_json = http.formvalue("remarks_json") or ""
	if sections == "" or urls == "" then
		http_write_json({ success = false, msg = "Missing section or URL, skip." })
		return
	end
	local section_list = util.split(sections, ",")
	local url_list = (remarks_json ~= "" and jsonParse(http.formvalue("urls_json") or "")) or util.split(urls, ",")
	local remark_list = (remarks_json ~= "" and jsonParse(remarks_json)) or {}
	for i, section in ipairs(section_list) do
		local ok, err = upsert_subscribe_item(section, remark_list[i], url_list[i] or "")
		if not ok then
			http_write_json({ success = false, msg = err })
			return
		end
	end
	uci_save(true, true)
	start_manual_subscribe("start all manual")
	http_write_json({ success = true, msg = "Subscribe triggered." })
end

function flush_set()
	local redirect = http.formvalue("redirect") or "0"
	local reload = http.formvalue("reload") or "0"
	local ajax = http.formvalue("ajax") or "0"
	if ajax == "1" then
		uci_set('@global[0]', "flush_set", "1")
		uci_save(true)
		if reload == "1" and (uci_get("@global[0]", "enabled") == "1" or uci_get("@global[0]", "acl_enable") == "1") then
			luci.sys.call("(/etc/init.d/passwall restart) </dev/null >/dev/null 2>&1 &")
		end
		http_write_json_ok()
		return
	end
	if reload == "1" then
		uci_set('@global[0]', "flush_set", "1")
		uci_save(true, true)
	else
		api.sh_uci_set(c_config, "@global[0]", "flush_set", "1", true)
	end
	if redirect == "1" then
		local ref = http.getenv("HTTP_REFERER") or ""
		local ref_path = ref:match("^https?://[^/]+(/.*)$") or ref
		if ref_path ~= "" and ref_path:find("/" .. appname, 1, true) and not ref_path:find("/" .. appname .. "/log", 1, true) then
			http.redirect(ref_path)
		else
			http.redirect(api.url("settings"))
		end
	end
end

function fetch_certsha256()
	local id = http.formvalue("id") or ""
	local address = (id ~= "") and uci_get(id, "address") or ""
	local port = tonumber((id ~= "") and uci_get(id, "port") or "") or 0
	local sni = (id ~= "") and uci_get(id, "tls_serverName") or ""
	sni = (sni ~= "") and sni or address
	local ntype = (id ~= "") and uci_get(id, "type") or ""
	local protocol = (id ~= "") and uci_get(id, "protocol") or ""
	local h3, timeout = false, 10
	if protocol == "hysteria2" or ntype == "Hysteria2" or protocol == "hysteria" or protocol == "tuic" or protocol == "masque" then
		h3 = true
		timeout = 60
		if port == 0 then
			local hop = uci_get(id, "hysteria2_hop") or uci_get(id, "hysteria_hop") or "0"
			port = tonumber(hop:match("^%s*(%d+)")) or 0
		end
	end
	if address == "" or not port or port == 0 then
		http_write_json_error()
		return
	end
	local data = api.fetch_cert_sha256(address, port, sni, timeout, h3)
	http_write_json(data ~= "" and { code = 1, data = data } or { code = 0 })
end

function copy_simple_shunt_rule()
	local src_id = api.trim(http.formvalue("id") or "")
	local from = http.formvalue("from") or ""
	local src = http.formvalue("src") or ""
	local from_q = "from=simple_shunt"
	if from == "global" then
		from_q = "from=global"
	elseif from == "acl" and src ~= "" then
		from_q = "from=acl&src=" .. api.UrlEncode(src)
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

	uci_set("@global[0]", "flush_set", "1")
	uci_save(true, true)
	http.redirect(api.url("simple_shunt_rules", uid) .. "?" .. from_q)
end

function init_simple_shunt_presets()
	local simple_util = require "luci.passwall.util_simple_shunt"
	local mode = http.formvalue("mode") or ""
	local from = http.formvalue("from") or ""
	local src = http.formvalue("src") or ""

	if mode == "replace_scenario" then
		simple_util.sync_presets_for_scenario(api.is_returnhome_mode() and "returnhome" or "outbound", true)
	else
		local presets = (mode == "missing") and simple_util.get_missing_default_presets() or simple_util.get_active_scenario_presets()
		local existing_remarks = {}
		uci_foreach("simple_shunt_rule", function(r)
			if r.remarks and r.remarks ~= "" then
				existing_remarks[r.remarks] = true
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

		for _, p in ipairs(presets) do
			if not existing_remarks[p.remarks] then
				local uid = alloc_uid(p.id)
				simple_util.write_preset_rule(uci, c_config, uid, p)
				existing_remarks[p.remarks] = true
			end
		end
	end
	uci_set("@global[0]", "flush_set", "1")
	uci_save(true, true)

	if from == "acl" and src ~= "" then
		http.redirect(api.url("acl_config", src))
	elseif from == "global" then
		http.redirect(api.url("settings"))
	else
		http.redirect(api.url("simple_shunt"))
	end
end

function activate_simple_shunt()
	local simple_util = require "luci.passwall.util_simple_shunt"
	local enable = http.formvalue("enable")
	local redir = http.formvalue("redirect") or "simple_shunt"
	local has_sb = api.finded_com("sing-box")
	local has_xr = api.finded_com("xray")

	local target = simple_util.ensure_singleton_shunt()
	local stype = uci_get(target, "type") or (has_sb and "sing-box" or "Xray")

	local cur_gnode = uci_get("@global[0]", "node") or ""
	local cur_def = uci_get(target, "default_node")
	local need_auto_def = (not cur_def or cur_def == "")
		or (cur_def ~= "_direct" and cur_def ~= "_blackhole" and not uci_get(cur_def))
		or (cur_gnode ~= target and uci_get(target, "default_node_auto") == "1")
	if need_auto_def then
		local pref_def = simple_util.get_first_proxy_node_id()
		if pref_def then
			uci_set(target, "default_node", pref_def)
			uci_set(target, "default_node_auto", "1")
		end
	end

	local should_switch_global = (enable ~= "0") or (cur_gnode == "") or (not uci_get(cur_gnode))
	uci_set("@global[0]", "flush_set", "1")
	if should_switch_global then
		uci_set("@global[0]", "node", target)
		local new_dns_mode = (stype == "Xray") and "xray" or "sing-box"
		if uci_get("@global[0]", "dns_mode") ~= new_dns_mode then
			uci_set("@global[0]", "dns_mode", new_dns_mode)
			local cur_dm = uci_get("@global[0]", "v2ray_dns_mode")
			if not cur_dm or cur_dm == "" or (new_dns_mode == "xray" and cur_dm == "http3") then
				uci_set("@global[0]", "v2ray_dns_mode", "doh")
			elseif new_dns_mode == "xray" and (cur_dm == "tls" or cur_dm == "quic") then
				uci_set("@global[0]", "v2ray_dns_mode", "tcp")
			end
			if not uci_get("@global[0]", "remote_dns_doh") then
				uci_set("@global[0]", "remote_dns_doh", api.is_returnhome_mode() and "https://223.5.5.5/dns-query" or "https://1.1.1.1/dns-query")
			end
		end
	end
	if enable == "1" then
		uci_set("@global[0]", "enabled", "1")
	end
	uci_save(true, true)
	local is_on = (uci_get("@global[0]", "enabled") == "1")
	if is_on and enable ~= "0" then
		luci.sys.call("(/etc/init.d/passwall restart) </dev/null >/dev/null 2>&1 &")
	end

	if redir == "log" then
		http.redirect(api.url("log"))
	elseif redir == "settings" then
		http.redirect(api.url("settings"))
	else
		http.redirect(api.url("simple_shunt"))
	end
end

function gen_wireguard_key()
	local key = api.gen_wireguard_key()
	if key then
		http_write_json_ok(key)
	else
		http_write_json_error()
	end
end

local function ensure_normal_dns_mode()
	local has_sb = api.finded_com("sing-box")
	local has_xr = api.finded_com("xray")
	local cur_mode = uci_get("@global[0]", "dns_mode") or ""
	if uci_get("@global[0]", "dns_mode_auto") ~= "0" and cur_mode ~= "tcp" and cur_mode ~= "udp" then
		local gnode = uci_get("@global[0]", "node") or ""
		local is_shunt = (gnode ~= "" and uci_get(gnode, "protocol") == "_shunt")
		local v2m = uci_get("@global[0]", "v2ray_dns_mode") or ""
		local ntype = (gnode ~= "") and (uci_get(gnode, "type") or "") or ""
		local target
		if not is_shunt and has_sb and (v2m == "http3" or v2m == "tls" or v2m == "quic") then
			target = "sing-box"
		else
			target = (ntype == "Xray" and has_xr) and "xray"
				or ((ntype == "sing-box" and has_sb) and "sing-box"
				or (has_sb and "sing-box" or (has_xr and "xray" or "tcp")))
		end
		if cur_mode ~= target then
			uci_set("@global[0]", "dns_mode", target)
		end
	elseif cur_mode == "sing-box" and not has_sb then
		uci_set("@global[0]", "dns_mode", has_xr and "xray" or "tcp")
	elseif cur_mode == "xray" and not has_xr then
		uci_set("@global[0]", "dns_mode", has_sb and "sing-box" or "tcp")
	end
end

local function ensure_default_global_node()
	local cur = uci_get("@global[0]", "node") or ""
	if cur ~= "" and uci_get(cur) then
		return cur
	end
	local first_norm = api.get_first_normal_node()
	if first_norm then
		uci_set("@global[0]", "node", first_norm[".name"])
		ensure_normal_dns_mode()
		return first_norm[".name"]
	end
	return ""
end

local function select_first_usable_global_node()
	local first_norm = api.get_first_normal_node()
	if first_norm then
		if uci_get("@global[0]", "node") ~= first_norm[".name"] then
			uci_set("@global[0]", "node", first_norm[".name"])
			uci_set("@global[0]", "flush_set", "1")
		end
		ensure_normal_dns_mode()
		return first_norm
	end
	return nil
end

function quick_toggle()
	local act = http.formvalue("act") or ""
	if act == "start" then
		local normal_count = 0
		uci_foreach("nodes", function(n)
			if not (n.protocol and n.protocol:find("^_")) and ((n.address and n.address ~= "") or n.hysteria2_realms == "1") then
				normal_count = normal_count + 1
			end
		end)
		if normal_count == 0 then
			http_write_json_error({ message = i18n.translate("There are no available nodes, please add or subscribe nodes first.") })
			return
		end
		local nid = ensure_default_global_node()
		if nid == "" then
			http_write_json_error({ message = i18n.translate("There are no available nodes, please add or subscribe nodes first.") })
			return
		end
		uci_set("@global[0]", "enabled", "1")
		uci_save(true, true)
		luci.sys.call("(/etc/init.d/passwall restart) </dev/null >/dev/null 2>&1 &")
		http_write_json_ok()
		return
	elseif act == "stop" then
		uci_set("@global[0]", "enabled", "0")
		uci_save(true, true)
		luci.sys.call("(/etc/init.d/passwall stop) </dev/null >/dev/null 2>&1 &")
		http_write_json_ok()
		return
	elseif act == "restart" then
		luci.sys.call("(/etc/init.d/passwall restart) </dev/null >/dev/null 2>&1 &")
		http_write_json_ok()
		return
	end
	http_write_json_error()
end

local function gen_unique_sub_remark(preferred)
	local existing = {}
	uci_foreach("subscribe_list", function(s)
		if s.remark and s.remark ~= "" then
			existing[s.remark:lower()] = true
		end
	end)
	preferred = api.trim(preferred or "")
	if preferred ~= "" and preferred:lower() ~= "default" and not existing[preferred:lower()] then
		return preferred
	end
	local base = (preferred ~= "" and preferred:lower() ~= "default") and preferred or "订阅"
	local idx = 1
	while existing[(base .. idx):lower()] do
		idx = idx + 1
	end
	return base .. idx
end

function quick_setup()
	local tmp_file = "/tmp/pw_quick_setup.tmp"
	local chunk = http.formvalue("chunk")
	local chunk_index = tonumber(http.formvalue("chunk_index"))
	local total_chunks = tonumber(http.formvalue("total_chunks"))
	local group = api.trim(http.formvalue("group") or "")
	local auto_start = http.formvalue("auto_start") == "1"

	if not chunk or chunk_index == nil or total_chunks == nil then
		http_write_json_error({ message = "Invalid request" })
		return
	end

	local fp = io.open(tmp_file, (chunk_index == 0) and "wb" or "ab")
	if not fp then
		http_write_json_error({ message = "Failed to write temporary buffer" })
		return
	end
	fp:write(chunk)
	fp:close()

	if chunk_index + 1 < total_chunks then
		http_write_json_ok({ status = "chunk" })
		return
	end

	local raw = fs.readfile(tmp_file) or ""
	api.remove(tmp_file)
	raw = raw:gsub("\r\n", "\n"):gsub("\r", "\n")
	local csc_env = setmetatable({}, { __index = _G })
	local fn_csc = loadfile("/usr/share/passwall/clash_subconverter.lua")
	if fn_csc then
		setfenv(fn_csc, csc_env)
		pcall(fn_csc)
	end

	local lines, sub_urls, sub_names, all_sub = {}, {}, {}, true
	for line in raw:gmatch("[^\n]+") do
		local s = api.trim(line)
		if s ~= "" and s:sub(1, 1) ~= "#" then
			lines[#lines + 1] = s
			local sub_u, sub_n = nil, nil
			if csc_env.unwrap_import_url then
				local uw = csc_env.unwrap_import_url(s)
				if uw and uw.url and uw.url:match("^https?://[^/%s@]+/.+$") then
					sub_u = uw.url
					sub_n = uw.name
				end
			end
			if not sub_u and s:match("^https?://[^/%s@]+/.+$") then
				sub_u = s
			end
			if sub_u then
				sub_urls[#sub_urls + 1] = sub_u
				sub_names[#sub_urls] = sub_n
			else
				all_sub = false
			end
		end
	end

	if #lines == 0 then
		http_write_json_error({ message = i18n.translate("Please enter the correct link.") })
		return
	end

	if all_sub and #sub_urls > 0 then
		local sids, seen_u = {}, {}
		for idx, u in ipairs(sub_urls) do
			if not seen_u[u] then
				seen_u[u] = true
				local matched_sid = nil
				uci_foreach("subscribe_list", function(s)
					if s.url == u then
						matched_sid = s[".name"]
						return false
					end
				end)
				if matched_sid then
					uci_del(matched_sid, "md5")
					sids[#sids + 1] = matched_sid
				else
					local sid = "sub_" .. api.gen_random_char(5)
					local hint = (#sub_urls == 1) and (group ~= "" and group or (sub_names[idx] or ""))
						or (group ~= "" and (group .. idx) or (sub_names[idx] or ""))
					local rmk = gen_unique_sub_remark(hint)
					uci:section(c_config, "subscribe_list", sid)
					uci_set(sid, "remark", rmk)
					uci_set(sid, "url", u)
					uci_set(sid, "sub_auto_dns", "1")
					uci_set(sid, "update_week_mode", "7")
					uci_set(sid, "update_time_mode", "04:30")
					sids[#sids + 1] = sid
				end
			end
		end
		-- Commit subscribe_list without prematurely enabling or reloading PassWall;
		-- subscribe.lua (quickstart) enables and starts PassWall only after subscription succeeds.
		uci_save(true, false)
		luci.sys.call("(/usr/share/passwall/app.sh start_crontab) </dev/null >/dev/null 2>&1 &")
		local sid_arg = util.shellquote(table.concat(sids, ","))
		local qs_arg = auto_start and " quickstart" or ""
		start_manual_subscribe("start " .. sid_arg .. " manual" .. qs_arg)
		local target_redir = auto_start and api.url("settings") or api.url("node_list")
		http_write_json_ok({ mode = "subscribe", redirect = target_redir })
		return
	end

	local before_count = 0
	uci_foreach("nodes", function(n)
		if not (n.protocol and n.protocol:find("^_")) and ((n.address and n.address ~= "") or n.hysteria2_realms == "1") then
			before_count = before_count + 1
		end
	end)
	local link_file = "/tmp/links.conf"
	fs.writefile(link_file, raw)
	local grp = (group ~= "" and group:lower() ~= "default") and group or "default"
	luci.sys.call("lua /usr/share/passwall/subscribe.lua add " .. util.shellquote(grp))
	uci:load(c_config)
	local after_count = 0
	uci_foreach("nodes", function(n)
		if not (n.protocol and n.protocol:find("^_")) and ((n.address and n.address ~= "") or n.hysteria2_realms == "1") then
			after_count = after_count + 1
		end
	end)
	if after_count <= before_count then
		http_write_json_error({ message = i18n.translate("No valid nodes were parsed from the input. Please check the link format.") })
		return
	end
	if auto_start then
		local first_norm = select_first_usable_global_node()
		if not first_norm then
			http_write_json_error({ message = i18n.translate("No valid nodes were parsed from the input. Please check the link format.") })
			return
		end
		uci_set("@global[0]", "enabled", "1")
		uci_save(true, true)
		luci.sys.call("(/etc/init.d/passwall restart) </dev/null >/dev/null 2>&1 &")
		http_write_json_ok({ mode = "links", redirect = api.url("settings") })
	else
		uci_save(true, true)
		local list_url = api.url("node_list") .. (grp ~= "default" and ("?group=" .. api.UrlEncode(grp)) or "")
		http_write_json_ok({ mode = "links", redirect = list_url })
	end
end


-- [[ Real-Time Connection Stream Viewer & Domain Shunt Diagnostic Engine ]] --

local function ipv4_to_u32(ip)
	local a, b, c, d = tostring(ip or ""):match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
	a, b, c, d = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
	if not (a and b and c and d and a <= 255 and b <= 255 and c <= 255 and d <= 255) then
		return nil
	end
	return ((a * 256 + b) * 256 + c) * 256 + d
end

local function ipv4_in_cidr(ip_u32, cidr_str)
	if not ip_u32 or not cidr_str then return false end
	local net_ip, pfx = tostring(cidr_str):match("^([%d%.]+)/(%d+)$")
	if not net_ip then
		local single = ipv4_to_u32(cidr_str)
		return single ~= nil and single == ip_u32
	end
	local net_u32 = ipv4_to_u32(net_ip)
	local bits = tonumber(pfx)
	if not net_u32 or not bits or bits < 0 or bits > 32 then return false end
	if bits == 0 then return true end
	local div = 2 ^ (32 - bits)
	return math.floor(ip_u32 / div) == math.floor(net_u32 / div)
end

local function is_ip_in_chnroute(ip_or_u32)
	local u32 = (type(ip_or_u32) == "number") and ip_or_u32 or ipv4_to_u32(ip_or_u32)
	if not u32 then return false end
	local chn_file = "/usr/share/passwall/rules/chnroute"
	if not fs.access(chn_file) then return false end
	for line in io.lines(chn_file) do
		local c = api.trim((line or ""):gsub("#.*$", ""))
		if c ~= "" and ipv4_in_cidr(u32, c) then
			return true
		end
	end
	return false
end

local function build_node_remark_map()
	local map = {
		direct = i18n.translate("Direct Connection"),
		block = i18n.translate("Blackhole (Block)"),
		blackhole = i18n.translate("Blackhole (Block)"),
		["psw-smart"] = i18n.translate("Smart Optimal"),
		["psw-live"] = i18n.translate("Global Proxy Node"),
		["psw-spl-def"] = i18n.translate("Default Outbound"),
		["spl-ai-sticky"] = i18n.translate("AI Anti-Ban Sticky"),
		["spl-auto-hk"] = i18n.translate("Auto Optimal: Hong Kong Pool"),
		["spl-auto-tw"] = i18n.translate("Auto Optimal: Taiwan Pool"),
		["spl-auto-sg"] = i18n.translate("Auto Optimal: Singapore Pool"),
		["spl-auto-jp"] = i18n.translate("Auto Optimal: Japan Pool"),
		["spl-auto-us"] = i18n.translate("Auto Optimal: United States Pool"),
		["spl-auto-kr"] = i18n.translate("Auto Optimal: South Korea Pool"),
	}
	uci_foreach("nodes", function(n)
		local nid = n[".name"]
		local rmk = n.remarks or nid
		if nid and rmk then
			map[nid] = rmk
			map["psw-fo-" .. nid] = rmk
			map["psw-live-" .. nid] = rmk
			map["spl-" .. nid] = rmk
			map["ut-" .. nid] = rmk
		end
	end)
	uci_foreach("simple_shunt_rule", function(r)
		local rid = r[".name"]
		if rid then
			map["psw-rule-" .. rid] = r.remarks or rid
		end
	end)
	local fo_cur = api.get_cache_var("socks_failover")
	if fo_cur and map[fo_cur] then
		map["psw-smart-ext"] = map[fo_cur]
	end
	return map
end

local function build_shunt_step_meta_map()
	local meta = {}
	uci_foreach("simple_shunt_rule", function(r)
		local rid = r[".name"]
		if rid then
			local has_src = r.sources and ((type(r.sources) == "table" and #r.sources > 0) or tostring(r.sources):match("%S") ~= nil)
			meta[rid] = {
				label = r.remarks or rid,
				kind = has_src and "device" or "rule",
			}
		end
	end)
	return meta
end

local function resolve_connection_step(c, chains, step_meta_map, rule_txt)
	if type(chains) == "table" then
		for i = #chains, 1, -1 do
			local hop = tostring(chains[i] or "")
			local rid = hop:match("^psw%-step:rule:(.+)$") or hop:match("^psw%-rule%-(.+)$")
			if rid and step_meta_map[rid] then
				return step_meta_map[rid].label, step_meta_map[rid].kind
			end
			if hop == "psw-step:scene:webrtc" then
				return i18n.translate("WebRTC Leak Protection"), "scene"
			end
		end
	end
	local rp = tostring(c.rulePayload or ""):lower()
	local rlow = tostring(rule_txt or ""):lower()
	if rp:find("geosite/cn", 1, true) or rp:find("geolocation-cn", 1, true) or rp:find("geoip/cn", 1, true)
		or rlow:find("geosite/cn", 1, true) or rlow:find("geoip/cn", 1, true) or rlow:find("ip_is_private", 1, true) then
		if rlow:find("ip_is_private", 1, true) then
			return i18n.translate("LAN & Private Network"), "scene"
		end
		return i18n.translate("Mainland China Domestic Fallback"), "scene"
	end
	if rlow == "" or rlow == "final" then
		return i18n.translate("Default Outbound"), "final"
	end
	return rule_txt, "rule"
end

local function humanize_chain(chains, node_map)
	if type(chains) ~= "table" or #chains == 0 then
		return "-", ""
	end
	local filtered = {}
	for _, h in ipairs(chains) do
		local hs = tostring(h or "")
		if hs ~= "" and not hs:find("^psw%-step:") then
			filtered[#filtered + 1] = hs
		end
	end
	if #filtered == 0 then
		filtered[1] = tostring(chains[1] or "")
	end
	-- Sing-Box/Clash filtered[1] is the final leaf outbound, filtered[#filtered] is the top group/selector
	local leaf_raw = tostring(filtered[1] or "")
	local top_raw = (#filtered > 1) and tostring(filtered[#filtered] or "") or ""
	local function resolve_tag(t)
		if t == "direct" then return i18n.translate("Direct Connection") end
		if node_map[t] then return node_map[t] end
		local base = t:match("^splp%-[^%-]+%-(.+)$") or t:match("^spl%-(.+)$") or t:match("^psw%-fo%-(.+)$") or t:match("^psw%-live%-(.+)$") or t:match("^ut%-(.+)$")
		if base and node_map[base] then return node_map[base] end
		local pre = t:match("^.+ %-> ([^:]+)")
		if pre and node_map[pre] then return node_map[pre] end
		return t
	end
	local leaf_lbl = resolve_tag(leaf_raw)
	local top_lbl = (top_raw ~= "" and top_raw ~= leaf_raw and not top_raw:find("^psw%-rule%-") and top_raw ~= "psw-spl-def" and top_raw ~= "psw-live") and resolve_tag(top_raw) or ""
	if top_lbl ~= "" and top_lbl ~= leaf_lbl then
		return top_lbl .. " → " .. leaf_lbl, leaf_raw
	end
	return leaf_lbl, leaf_raw
end

local function format_host_port(host, dport)
	host = tostring(host or "")
	dport = tostring(dport or "")
	if host == "" or dport == "" then return host end
	if host:find(":", 1, true) and host:sub(1, 1) ~= "[" then
		return "[" .. host .. "]:" .. dport
	end
	return host .. ":" .. dport
end

function connections_data(test_opts)
	local g_enabled = (uci_get("@global[0]", "enabled") == "1")
	if not g_enabled then
		http_write_json({ ok = true, backend = "stopped", active_count = 0, upload_total = 0, download_total = 0, connections = {} })
		return
	end

	local _, _, lan_by_ip = api.get_lan_devices()
	if test_opts and test_opts.lan_by_ip then lan_by_ip = test_opts.lan_by_ip end
	local node_map = build_node_remark_map()
	local step_meta_map = build_shunt_step_meta_map()
	local api_port = (test_opts and test_opts.clash_api_port) or api.get_cache_var("CLASH_API_PORT")
	if api_port and api_port ~= "" then
		local raw = test_opts and test_opts.mock_clash_json or nil
		if not raw then
			local secret_file = api.TMP_PATH .. "/clash_api.secret"
			local secret = fs.access(secret_file) and api.trim(fs.readfile(secret_file) or "") or ""
			local hdr = (secret ~= "") and ("-H " .. util.shellquote("Authorization: Bearer " .. secret) .. " ") or ""
			raw = luci.sys.exec("/usr/bin/curl -fsS --connect-timeout 1 --max-time 2 " .. hdr .. util.shellquote("http://127.0.0.1:" .. tostring(api_port) .. "/connections") .. " 2>/dev/null")
		end
		local parsed = (raw and raw ~= "") and jsonParse(raw) or nil
		if parsed and type(parsed.connections) == "table" then
			local list = {}
			local active_up_sum, active_down_sum = 0, 0
			local skipped_direct_up, skipped_direct_down = 0, 0
			for _, c in ipairs(parsed.connections) do
				local out_lbl, leaf_raw = humanize_chain(c.chains, node_map)
				local up = tonumber(c.upload) or 0
				local down = tonumber(c.download) or 0
				if leaf_raw == "direct" or leaf_raw == "block" or leaf_raw == "dns-out" then
					skipped_direct_up = skipped_direct_up + up
					skipped_direct_down = skipped_direct_down + down
				else
					local md = type(c.metadata) == "table" and c.metadata or {}
					local sip = tostring(md.sourceIP or "")
					local dip = tostring(md.destinationIP or "")
					local dport = tostring(md.destinationPort or "")
					local dev = (sip ~= "" and lan_by_ip and lan_by_ip[sip]) or nil
					local host = tostring(md.host ~= "" and md.host or (md.sniffHost ~= "" and md.sniffHost or dip))
					local dst = format_host_port(host, dport)
					local net = tostring(md.network or "tcp"):upper()
					local rule_txt = tostring(c.rule or "")
					if c.rulePayload and tostring(c.rulePayload) ~= "" then
						rule_txt = rule_txt .. "(" .. tostring(c.rulePayload) .. ")"
					end
					local step_lbl, step_kind = resolve_connection_step(c, c.chains, step_meta_map, (rule_txt ~= "") and rule_txt or "final")
					active_up_sum = active_up_sum + up
					active_down_sum = active_down_sum + down
					list[#list + 1] = {
						id = tostring(c.id or ""),
						src_ip = sip,
						src_mac = (dev and dev.mac and dev.mac ~= "") and dev.mac or "",
						src_name = (dev and dev.name and dev.name ~= "") and dev.name or "",
						host = host,
						dst = dst,
						dip = dip,
						proto = net,
						rule = (rule_txt ~= "") and rule_txt or "final",
						step_label = step_lbl,
						step_kind = step_kind,
						outbound = out_lbl,
						upload = up,
						download = down,
						start = tostring(c.start or ""),
					}
				end
			end
			table.sort(list, function(a, b)
				return (a.download + a.upload) > (b.download + b.upload)
			end)
			local total_cnt = #list
			if total_cnt > 250 then
				local trimmed = {}
				for i = 1, 250 do trimmed[i] = list[i] end
				list = trimmed
			end
			local tot_up = math.max(active_up_sum, (tonumber(parsed.uploadTotal) or 0) - skipped_direct_up)
			local tot_down = math.max(active_down_sum, (tonumber(parsed.downloadTotal) or 0) - skipped_direct_down)
			http_write_json({
				ok = true,
				backend = "clash_api",
				can_close = true,
				active_count = total_cnt,
				upload_total = tot_up,
				download_total = tot_down,
				connections = list,
			})
			return
		end
	end

	http_write_json({ ok = true, backend = "unavailable", can_close = false, active_count = 0, upload_total = 0, download_total = 0, connections = {} })
end

function connections_close()
	local cid = api.trim(http.formvalue("id") or "")
	local api_port = api.get_cache_var("CLASH_API_PORT")
	if not api_port or api_port == "" then
		http_write_json({ ok = false })
		return
	end
	if cid ~= "all" and not cid:match("^[%w%-_]+$") then
		http_write_json({ ok = false })
		return
	end
	local secret_file = api.TMP_PATH .. "/clash_api.secret"
	local secret = fs.access(secret_file) and api.trim(fs.readfile(secret_file) or "") or ""
	local hdr = (secret ~= "") and ("-H " .. util.shellquote("Authorization: Bearer " .. secret) .. " ") or ""
	local url = "http://127.0.0.1:" .. tostring(api_port) .. "/connections" .. ((cid ~= "all") and ("/" .. cid) or "")
	luci.sys.call("/usr/bin/curl -fsS --connect-timeout 1 --max-time 2 -X DELETE " .. hdr .. util.shellquote(url) .. " >/dev/null 2>&1")
	http_write_json({ ok = true })
end

local BUILTIN_GEOSITE_HINTS = {
	["geosite/openai"] = { "openai.com", "chatgpt.com", "oaistatic.com", "oaiusercontent.com", "sora.com" },
	["geosite/anthropic"] = { "anthropic.com", "claude.ai", "claudeusercontent.com" },
	["geosite/apple-intelligence"] = { "apple-relay.cloudflare.com", "apple-relay.fastly-edge.com", "cp4.cloudflare.com" },
	["geosite/category-ai-!cn"] = { "openai.com", "chatgpt.com", "claude.ai", "anthropic.com", "gemini.google.com", "perplexity.ai", "grok.com", "x.ai", "poe.com", "copilot.microsoft.com", "huggingface.co", "midjourney.com", "cursor.sh", "cursor.com", "githubcopilot.com" },
	["geosite/youtube"] = { "youtube.com", "youtu.be", "googlevideo.com", "ytimg.com", "ggpht.com" },
	["geosite/netflix"] = { "netflix.com", "nflxvideo.net", "nflximg.net", "nflxso.net", "nflxext.com", "fast.com" },
	["geosite/disney"] = { "disneyplus.com", "disney-plus.net", "dssott.com", "bamgrid.com", "disney.com" },
	["geosite/spotify"] = { "spotify.com", "scdn.co", "spotifycdn.com", "pscdn.co" },
	["geosite/tiktok"] = { "tiktok.com", "tiktokv.com", "tiktokcdn.com", "byteoversea.com", "musical.ly" },
	["geosite/telegram"] = { "telegram.org", "t.me", "tdesktop.com", "telegra.ph", "telesco.pe", "telegram.me" },
	["geosite/google"] = { "google.com", "googleapis.com", "gstatic.com", "googleusercontent.com", "1e100.net", "gmail.com" },
	["geosite/github"] = { "github.com", "githubusercontent.com", "githubassets.com", "ghcr.io", "github.io" },
}

local function domain_matches_suffix(host, sfx)
	host = host:lower()
	sfx = sfx:lower():gsub("^%.+", "")
	return host == sfx or (host:sub(-(#sfx + 1)) == ("." .. sfx))
end

local function domain_in_list_file(host, filepath)
	if not host or host == "" or not fs.access(filepath) then return false end
	local hlow = host:lower()
	for raw in io.lines(filepath) do
		local line = api.trim((raw or ""):gsub("#.*$", "")):lower()
		if line ~= "" and not line:find("^geosite") then
			if line:find("^full:") then
				if hlow == api.trim(line:sub(6)) then return true end
			else
				line = line:gsub("^domain:", "")
				local std = api.get_std_domain(line)
				if std ~= "" and domain_matches_suffix(hlow, std) then
					return true
				end
			end
		end
	end
	return false
end

local function match_simple_rule_for_target(r, host, ip_u32)
	local function to_arr(v)
		if type(v) == "table" then return v end
		if type(v) == "string" and v ~= "" then return api.split(v, " ") end
		return {}
	end
	if host and host ~= "" then
		local hlow = host:lower()
		for _, d in ipairs(to_arr(r.domains)) do
			local line = api.trim((d or ""):gsub("#.*$", ""))
			if line ~= "" then
				if line:find("^full:") then
					if hlow == api.trim(line:sub(6)):lower() then return true, "domain: " .. line end
				elseif line:find("^keyword:") then
					local kw = api.trim(line:sub(9)):lower()
					if kw ~= "" and hlow:find(kw, 1, true) then return true, "keyword: " .. kw end
				elseif line:find("^regexp:") then
					local re_pat = api.trim(line:sub(8))
					local ok, m = pcall(function() return hlow:find(re_pat) ~= nil end)
					if ok and m then return true, "regexp: " .. re_pat end
				elseif not line:find("^geosite") and not line:find("^rule%-set:") then
					local std = api.get_std_domain(line:gsub("^domain:", ""))
					if std ~= "" and domain_matches_suffix(hlow, std) then
						return true, "domain: " .. std
					end
				end
			end
		end
		for _, rs in ipairs(to_arr(r.rule_sets)) do
			local hints = BUILTIN_GEOSITE_HINTS[rs]
			if hints then
				for _, sfx in ipairs(hints) do
					if domain_matches_suffix(hlow, sfx) then
						return true, rs
					end
				end
			end
			if rs == "geosite/cn" or rs == "geosite/geolocation-cn" then
				if hlow:match("%.cn$") or domain_in_list_file(hlow, "/usr/share/passwall/rules/chnlist") then
					return true, rs
				end
			elseif rs == "geosite/gfw" or rs == "geosite/geolocation-!cn" then
				if domain_in_list_file(hlow, "/usr/share/passwall/rules/gfwlist") then
					return true, rs
				end
			end
		end
	end
	if ip_u32 then
		for _, c in ipairs(to_arr(r.ip_cidrs)) do
			local line = api.trim((c or ""):gsub("#.*$", ""))
			if line ~= "" and not line:find("^geoip") and not line:find("^rule%-set:") then
				if ipv4_in_cidr(ip_u32, line) then
					return true, "ip: " .. line
				end
			end
		end
		for _, rs in ipairs(to_arr(r.rule_sets)) do
			if rs == "geoip/cn" and is_ip_in_chnroute(ip_u32) then
				return true, "geoip/cn"
			end
		end
	end
	return false, nil
end

function diag_domain()
	local raw_q = api.trim(http.formvalue("target") or "")
	if raw_q == "" then
		http_write_json({ ok = false, message = i18n.translate("Please enter a domain name, URL, or IP address.") })
		return
	end

	local stripped = raw_q:gsub("^%a[%w%+%-%.]*://", ""):gsub("[/%?#].*$", "")
	stripped = stripped:gsub("^[^@]+@", "")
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

	local node_map = build_node_remark_map()
	local g_enabled = (uci_get("@global[0]", "enabled") == "1")
	local is_rh = api.is_returnhome_mode()
	local g_node = uci_get("@global[0]", "node") or ""
	local is_shunt = (g_node ~= "" and uci_get(g_node, "protocol") == "_shunt")
	local kb_active = (api.get_cache_var("SIMPLE_KERNEL_BYPASS") == "1")

	-- 1. Live DNS Resolution via PassWall active DNS port (if running)
	local dns_port = api.get_cache_var("DNS_COOP_ACTIVE_PORT") or api.get_cache_var("ACL_default_dns_port") or "53"
	local resolved_ips = {}
	if is_ip_target then
		resolved_ips[1] = clean_target
	elseif g_enabled then
		local ns_cmd = "nslookup " .. util.shellquote(clean_target) .. " 127.0.0.1:" .. tostring(tonumber(dns_port) or 53)
		if tonumber(dns_port) == 53 then
			ns_cmd = "nslookup " .. util.shellquote(clean_target) .. " 127.0.0.1"
		end
		local ns_out = luci.sys.exec("timeout 3 " .. ns_cmd .. " 2>/dev/null") or ""
		local after_name = false
		for line in ns_out:gmatch("[^\r\n]+") do
			if line:find("^Name:") then after_name = true end
			if after_name then
				local ip4 = line:match("(%d+%.%d+%.%d+%.%d+)")
				if ip4 and ip4 ~= "127.0.0.1" then
					resolved_ips[#resolved_ips + 1] = ip4
				else
					local ip6 = line:match("Address[^:]*:%s*([%x:]+:[%x:]+)")
					if ip6 and ip6 ~= "::1" then
						resolved_ips[#resolved_ips + 1] = ip6
					end
				end
			end
		end
	end

	local first_v4 = nil
	for _, rip in ipairs(resolved_ips) do
		if ipv4_to_u32(rip) then first_v4 = rip; break end
	end
	local first_u32 = first_v4 and ipv4_to_u32(first_v4) or (is_ip_target and ipv4_to_u32(clean_target) or nil)
	local is_fakeip = (first_v4 ~= nil and first_v4:find("^198%.18%.") ~= nil)
	local is_chn_ip = (not is_fakeip) and ((first_v4 and is_ip_in_chnroute(first_v4)) or (is_ip_target and is_ip_in_chnroute(clean_target))) or false

	-- 2. Static Rule Deduction
	local matched_rule = ""
	local matched_detail = ""
	local verdict = "proxy"
	local dns_channel = ""
	local outbound_label = ""

	local function resolve_target_display(nid, auto_kw, eff_def)
		if not nid or nid == "" or nid == "_default" then nid = eff_def end
		if nid == "_direct" then return i18n.translate("Direct Connection"), "direct" end
		if nid == "_blackhole" then return i18n.translate("Blackhole (Block)"), "block" end
		if api.is_dynamic_shunt_target(nid) then
			local cands = api.get_dynamic_shunt_candidates(nid, auto_kw, 3)
			local grp_name = (nid == "_ai_sticky") and i18n.translate("AI Anti-Ban Sticky") or (node_map["spl-" .. nid:gsub("^_", ""):gsub("_", "-")] or nid)
			if cands and #cands > 0 then
				return grp_name .. " → " .. (node_map[cands[1]] or cands[1]), "proxy"
			end
			local fb_lbl, fb_v = resolve_target_display(eff_def, nil, "_direct")
			return grp_name .. " (" .. i18n.translate("No match · Fallback Default") .. ": " .. fb_lbl .. ")", fb_v
		end
		if uci_get("@global[0]", "failover_enable") == "1" and nid == eff_def then
			local fo_cur = api.get_cache_var("socks_failover") or nid
			return i18n.translate("Smart Optimal") .. " → " .. (node_map[fo_cur] or fo_cur), "proxy"
		end
		return node_map[nid] or nid, "proxy"
	end

	if is_shunt then
		local simple_util = require "luci.passwall.util_simple_shunt"
		local snode = uci_get(g_node) or {}
		local eff_def = simple_util.get_effective_default_node(snode)
		local global_fake = (snode.fakedns == "1")
		if snode.simple_takeover == "0" and not is_ip_target then
			if domain_in_list_file(clean_target, "/etc/passwall/rules/block_host") then
				matched_rule = "block_host"
				verdict = "block"
				outbound_label = i18n.translate("Blackhole (Block)")
				dns_channel = "NOERROR"
			elseif domain_in_list_file(clean_target, "/etc/passwall/rules/direct_host") then
				matched_rule = "direct_host"
				verdict = "direct"
				outbound_label = i18n.translate("Direct Connection")
				dns_channel = i18n.translate("Direct DNS")
			elseif domain_in_list_file(clean_target, "/etc/passwall/rules/proxy_host") then
				matched_rule = "proxy_host"
				verdict = "proxy"
				outbound_label, _ = resolve_target_display(eff_def, nil, "_direct")
				dns_channel = i18n.translate("Remote DNS")
			end
		end
		uci_foreach("simple_shunt_rule", function(r)
			if matched_rule ~= "" or r.enabled == "0" or not r.node or r.node == "" then return end
			local ok, why = match_simple_rule_for_target(r, not is_ip_target and clean_target or nil, first_u32)
			if ok then
				matched_rule = r.remarks or r[".name"]
				matched_detail = why or ""
				outbound_label, verdict = resolve_target_display(r.node, r.auto_keyword, eff_def)
				if verdict == "direct" then
					dns_channel = i18n.translate("Direct DNS")
				elseif verdict == "block" then
					dns_channel = "NOERROR (" .. i18n.translate("Blackhole (Block)") .. ")"
				elseif global_fake and r.fakedns == "1" then
					dns_channel = "FakeDNS (198.18.0.0/16)"
				else
					dns_channel = i18n.translate("Remote DNS")
				end
			end
		end)
		if matched_rule == "" then
			local kb_ok = simple_util.check_kernel_bypass_safety(snode)
			local cn_dns_fb = simple_util.is_cn_dns_fallback_enabled(snode)
			local is_cn_dom = (not is_ip_target) and cn_dns_fb
				and (clean_target:match("%.cn$") or domain_in_list_file(clean_target, "/usr/share/passwall/rules/chnlist"))
			if not is_rh and kb_ok and (is_chn_ip or is_cn_dom) then
				matched_rule = i18n.translate("Mainland China Domestic Fallback")
				matched_detail = is_chn_ip and "chnroute" or "geosite/cn"
				outbound_label = i18n.translate("Direct Connection")
				verdict = "direct"
				dns_channel = i18n.translate("Direct DNS")
			elseif is_rh then
				matched_rule = "Final (" .. i18n.translate("Return-to-China Scenario") .. ")"
				outbound_label = i18n.translate("Direct Connection")
				verdict = "direct"
				dns_channel = i18n.translate("Direct DNS")
			else
				matched_rule = "Final (" .. i18n.translate("Default Outbound") .. ")"
				outbound_label, verdict = resolve_target_display(eff_def, nil, "_direct")
				dns_channel = (verdict == "direct" or is_cn_dom) and i18n.translate("Direct DNS") or (global_fake and "FakeDNS (198.18.0.0/16)" or i18n.translate("Remote DNS"))
			end
		end
	else
		local chn_m = uci_get("@global[0]", "chn_list") or (is_rh and "proxy" or "direct")
		local gfw_m = uci_get("@global[0]", "use_gfw_list") or "0"
		local tcp_m = uci_get("@global[0]", "tcp_proxy_mode") or "proxy"
		local fake_on = (uci_get("@global[0]", "remote_fakedns") == "1")
		local def_lbl, _ = resolve_target_display(g_node, nil, g_node)

		if not is_ip_target and domain_in_list_file(clean_target, "/etc/passwall/rules/block_host") then
			matched_rule = "block_host"
			verdict = "block"
			outbound_label = i18n.translate("Blackhole (Block)")
			dns_channel = "NOERROR"
		elseif not is_ip_target and domain_in_list_file(clean_target, "/etc/passwall/rules/direct_host") then
			matched_rule = "direct_host"
			verdict = "direct"
			outbound_label = i18n.translate("Direct Connection")
			dns_channel = i18n.translate("Direct DNS")
		elseif not is_ip_target and domain_in_list_file(clean_target, "/etc/passwall/rules/proxy_host") then
			matched_rule = "proxy_host"
			verdict = "proxy"
			outbound_label = def_lbl
			dns_channel = fake_on and "FakeDNS (198.18.0.0/16)" or i18n.translate("Remote DNS")
		elseif gfw_m == "1" and not is_ip_target and domain_in_list_file(clean_target, "/usr/share/passwall/rules/gfwlist") then
			matched_rule = "gfwlist"
			verdict = "proxy"
			outbound_label = def_lbl
			dns_channel = fake_on and "FakeDNS (198.18.0.0/16)" or i18n.translate("Remote DNS")
		elseif chn_m ~= "0" and ((not is_ip_target and (clean_target:match("%.cn$") or domain_in_list_file(clean_target, "/usr/share/passwall/rules/chnlist"))) or is_chn_ip) then
			matched_rule = is_chn_ip and "chnroute" or "chnlist"
			verdict = (chn_m == "proxy") and "proxy" or "direct"
			outbound_label = (verdict == "proxy") and def_lbl or i18n.translate("Direct Connection")
			dns_channel = (verdict == "proxy") and i18n.translate("Remote DNS") or i18n.translate("Direct DNS")
		else
			matched_rule = "Final"
			verdict = (tcp_m ~= "disable") and "proxy" or "direct"
			outbound_label = (verdict == "proxy") and def_lbl or i18n.translate("Direct Connection")
			dns_channel = (verdict == "proxy") and (fake_on and "FakeDNS (198.18.0.0/16)" or i18n.translate("Remote DNS")) or i18n.translate("Direct DNS")
		end
	end

	local kernel_fastpath = (kb_active and is_chn_ip and not is_fakeip and verdict == "direct")
	local ip_tag = is_fakeip and "FakeIP (198.18.0.0/16)"
		or (is_chn_ip and i18n.translate("Mainland China IP (chnroute)") or ((#resolved_ips > 0) and i18n.translate("Overseas / Non-CN IP") or i18n.translate("Not resolved")))

	-- 3. Live End-to-End HTTP Handshake Probe
	local http_code, handshake_ms = nil, nil
	if g_enabled and verdict ~= "block" then
		local probe_u = "https://" .. clean_target
		local proxy_arg = ""
		local g_socks = api.get_cache_var("GLOBAL_SOCKS_server")
		if verdict == "proxy" and g_socks and g_socks ~= "" then
			proxy_arg = "-x " .. util.shellquote("socks5h://" .. g_socks) .. " "
		end
		local res = luci.sys.exec("/usr/bin/curl -I -sk -o /dev/null --connect-timeout 2 --max-time 4 -A 'Mozilla/5.0' "
			.. proxy_arg .. "-w '%{http_code}:%{time_appconnect}:%{time_connect}' " .. util.shellquote(probe_u) .. " 2>/dev/null") or ""
		local c_str, t_tls, t_tcp = res:match("^(%d+):([%d%.]+):([%d%.]+)")
		local c_num = tonumber(c_str)
		if c_num and c_num > 0 then
			http_code = c_num
			local t_best = (tonumber(t_tls) and tonumber(t_tls) > 0) and tonumber(t_tls) or tonumber(t_tcp)
			if t_best and t_best > 0 then
				handshake_ms = math.floor(t_best * 1000 + 0.5)
			end
		end
	end

	local shunt_channels = {}
	if is_shunt then
		uci_foreach("simple_shunt_rule", function(r)
			if r.enabled ~= "0" then
				shunt_channels[#shunt_channels + 1] = {
					id = r[".name"],
					remarks = r.remarks or r[".name"],
				}
			end
		end)
	end

	http_write_json({
		ok = true,
		running = g_enabled,
		is_shunt = is_shunt,
		is_ip = is_ip_target,
		shunt_rules = shunt_channels,
		target = clean_target,
		matched_rule = matched_rule,
		matched_detail = matched_detail,
		verdict = verdict,
		dns_channel = dns_channel,
		dns_port = tostring(dns_port),
		resolved_ips = resolved_ips,
		ip_tag = ip_tag,
		kernel_fastpath = kernel_fastpath,
		outbound = outbound_label,
		http_code = http_code,
		handshake_ms = handshake_ms,
	})
end


-- [[ Zero-Reload Live Switchboard, Inline Shunt Pipeline, 1-Click Pinning & Node Overview RPCs ]] --

local function persist_uci_without_procd_reload()
	uci:save(c_config)
	uci_save(true, false)
	return api.count_uci_changes(uci)
end

local function get_shunt_rule_anchor_indices(exclude_rid)
	local first_rule_idx = nil
	local after_device_idx = nil
	uci_foreach("simple_shunt_rule", function(r)
		local idx = tonumber(r[".index"])
		if idx and r[".name"] ~= exclude_rid then
			if not first_rule_idx or idx < first_rule_idx then
				first_rule_idx = idx
			end
			if r.sources and ((type(r.sources) == "table" and #r.sources > 0) or (type(r.sources) == "string" and r.sources ~= "")) then
				if not after_device_idx or (idx + 1) > after_device_idx then
					after_device_idx = idx + 1
				end
			end
		end
	end)
	return first_rule_idx, (after_device_idx or first_rule_idx)
end

local function trigger_background_service_reload()
	if uci_get("@global[0]", "enabled") == "1" or uci_get("@global[0]", "acl_enable") == "1" then
		luci.sys.call("(/etc/init.d/passwall restart) </dev/null >/dev/null 2>&1 &")
		return true
	end
	return false
end

local function clash_api_request(method, path, body_tbl)
	local api_port = api.get_cache_var("CLASH_API_PORT")
	if not api_port or api_port == "" then return nil, 0 end
	local secret_file = api.TMP_PATH .. "/clash_api.secret"
	local secret = fs.access(secret_file) and api.trim(fs.readfile(secret_file) or "") or ""
	local args = { "/usr/bin/curl -sS --connect-timeout 1 --max-time 2" }
	if method and method ~= "GET" then
		args[#args + 1] = "-X " .. method
	end
	if secret ~= "" then
		args[#args + 1] = "-H " .. util.shellquote("Authorization: Bearer " .. secret)
	end
	if body_tbl then
		args[#args + 1] = "-H 'Content-Type: application/json'"
		args[#args + 1] = "-d " .. util.shellquote(jsonStringify(body_tbl))
	end
	local url = "http://127.0.0.1:" .. tostring(api_port) .. path
	if method == "PUT" then
		local code_s = luci.sys.exec(table.concat(args, " ") .. " -o /dev/null -w '%{http_code}' " .. util.shellquote(url) .. " 2>/dev/null") or ""
		return nil, tonumber(code_s) or 0
	end
	local raw = luci.sys.exec(table.concat(args, " ") .. " " .. util.shellquote(url) .. " 2>/dev/null") or ""
	return (raw ~= "" and jsonParse(raw) or nil), (raw ~= "" and 200 or 0)
end

local function ensure_vps_firewall_bypass(nid)
	if not nid or nid == "" or nid:find("^_") then return end
	local use_tables = api.get_cache_var("USE_TABLES")
	if not use_tables or (use_tables ~= "nftables" and use_tables ~= "iptables") then return end
	local nhost = uci_get(nid, "address") or ""
	local ndhost = uci_get(nid, "download_address") or ""
	if nhost ~= "" or ndhost ~= "" then
		local cmd = string.format(
			"(/usr/share/passwall/%s.sh filter_vps_addr %s %s) </dev/null >/dev/null 2>&1 &",
			use_tables,
			nhost ~= "" and util.shellquote(nhost) or "",
			ndhost ~= "" and util.shellquote(ndhost) or ""
		)
		luci.sys.call(cmd)
	end
end

function live_switch_data()
	local simple_util = require "luci.passwall.util_simple_shunt"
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

	local rules = {}
	uci_foreach("simple_shunt_rule", function(r)
		if r.enabled ~= "0" then
			local rid = r[".name"]
			local sel_p = proxies_map and proxies_map["psw-rule-" .. rid] or nil
			rules[#rules + 1] = {
				id = rid,
				remarks = r.remarks or rid,
				node = r.node or "_default",
				auto_keyword = r.auto_keyword or "",
				summary = simple_util.summarize_rule(r),
				hot_ready = (sel_p ~= nil),
				live_now = sel_p and sel_p.now or nil,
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
		pools = pools,
		rules = rules,
		nodes = nodes,
	})
end

local function resolve_clash_target_tag(scope, target)
	if not target or target == "" then return nil end
	if scope == "global" then
		if target:find("^_") then return nil end
		return "psw-live-" .. target
	end
	if target == "_default" then
		return "psw-spl-def"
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
		local simple_util = require "luci.passwall.util_simple_shunt"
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

function live_switch_outbound()
	pcall(api.remove, api.TMP_PATH .. "/unlock_cache.json")
	local scope = api.trim(http.formvalue("scope") or "global")
	local target = api.trim(http.formvalue("target") or "")
	local rule_id = api.trim(http.formvalue("rule_id") or "")

	if target == "" then
		http_write_json({ ok = false, message = "Missing target" })
		return
	end

	local simple_util = require "luci.passwall.util_simple_shunt"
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

	local g_enabled = (uci_get("@global[0]", "enabled") == "1")
	local default_acl_on = (api.get_cache_var("ENABLED_DEFAULT_ACL") == "1")
	local prev_val = ""
	local selector_tag = nil
	local shunt_id = simple_util.ensure_singleton_shunt()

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
			local stype = uci_get(target, "type") or "sing-box"
			local new_dns_mode = (stype == "Xray") and "xray" or "sing-box"
			if uci_get("@global[0]", "dns_mode") ~= new_dns_mode then
				uci_set("@global[0]", "dns_mode", new_dns_mode)
			end
			uci_set("@global[0]", "node", target)
		else
			uci_set("@global[0]", "node", target)
			ensure_normal_dns_mode()
		end
		local prev_is_shunt = (prev_val ~= "" and uci_get(prev_val, "protocol") == "_shunt")
		if not prev_is_shunt and t_proto ~= "_shunt" then
			selector_tag = "psw-live"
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
			selector_tag = "psw-spl-def"
		end
	elseif scope == "shunt_rule" then
		local rsec = (rule_id ~= "" and rule_id:match("^[%w_%-]+$")) and uci_get(rule_id) or nil
		if not rsec or rsec[".type"] ~= "simple_shunt_rule" then
			http_write_json({ ok = false, message = "Rule not found" })
			return
		end
		prev_val = rsec.node or "_default"
		uci_set(rule_id, "node", target)
		if prev_val ~= "_direct" and prev_val ~= "_blackhole" and target ~= "_direct" and target ~= "_blackhole" then
			selector_tag = "psw-rule-" .. rule_id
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
				"( NO_REC_PROCESS=1 /usr/share/passwall/app.sh socks_node_switch flag=socks_failover new_node=%s manual=1 ) </dev/null >/dev/null 2>&1 &",
				util.shellquote(target)
			)
			luci.sys.call(cmd)
			local lbl, is_sh = format_active_status_label()
			http_write_json({
				ok = true,
				mode = "hot",
				target = target,
				target_remark = get_node_short_remark(target) or target,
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
					local rem_changes = persist_uci_without_procd_reload()
					pcall(api.sync_hot_reload_snapshot_target, scope, target, rule_id)
					if scope == "global" then
						api.set_cache_var("ACL_GLOBAL_node", target)
					end
					local cdata = clash_api_request("GET", "/connections")
					if cdata and type(cdata.connections) == "table" then
						for _, conn in ipairs(cdata.connections) do
							if conn.id and type(conn.chains) == "table" then
								for _, ch in ipairs(conn.chains) do
									if ch == selector_tag then
										clash_api_request("DELETE", "/connections/" .. tostring(conn.id))
										break
									end
								end
							end
						end
					end
					local lbl, is_sh = format_active_status_label()
					http_write_json({
						ok = true,
						mode = "hot",
						target = target,
						target_remark = get_node_short_remark(target) or target,
						node_label = lbl,
						is_shunt = is_sh,
						uci_changes_count = rem_changes,
					})
					return
				end
			end
		end
	end

	-- Fallback: topology changed or non-Clash-API core -> commit & async background reload
	uci_set("@global[0]", "flush_set", "1")
	local rem_changes = persist_uci_without_procd_reload()
	local reloaded = trigger_background_service_reload()
	local lbl, is_sh = format_active_status_label()
	http_write_json({
		ok = true,
		mode = reloaded and "reload" or "saved",
		target = target,
		target_remark = get_node_short_remark(target) or target,
		node_label = lbl,
		is_shunt = is_sh,
		uci_changes_count = rem_changes,
	})
end

function lan_devices_list()
	local list = api.get_lan_devices() or {}
	local acl_items = {}
	uci_foreach("acl_rule", function(a)
		acl_items[#acl_items + 1] = {
			id = a[".name"],
			enabled = (a.enabled == "1"),
			remarks = a.remarks or a[".name"],
			sources = a.sources or "",
			node = a.node or "default",
		}
	end)
	http_write_json({
		ok = true,
		acl_enabled = (uci_get("@global[0]", "acl_enable") == "1"),
		devices = list,
		acl_rules = acl_items,
	})
end

function shunt_rule_detail()
	local simple_util = require "luci.passwall.util_simple_shunt"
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
				fakedns = "0",
				invert = "0",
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
	http_write_json({
		ok = true,
		is_new = false,
		rule = {
			id = rid,
			enabled = (r.enabled ~= "0") and "1" or "0",
			remarks = r.remarks or rid,
			node = r.node or "_default",
			auto_keyword = r.auto_keyword or "",
			fakedns = (r.fakedns == "1") and "1" or "0",
			invert = (r.invert == "1") and "1" or "0",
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

function shunt_rule_save()
	local simple_util = require "luci.passwall.util_simple_shunt"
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
		if not rid:match("^[%w_%-]+$") or not uci_get(rid) then
			http_write_json({ ok = false, message = "Rule not found" })
			return
		end
	end

	-- Validate domains, IPs, and sources
	local dom_lines = {}
	for _, line in ipairs(split_clean_lines(payload.domains)) do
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
	for _, line in ipairs(split_clean_lines(payload.ip_cidrs)) do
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

	uci_set(rid, "enabled", (tostring(payload.enabled) == "0") and "0" or "1")
	uci_set(rid, "remarks", remarks)
	uci_set(rid, "node", api.trim(tostring(payload.node or "_default")))
	local akw = api.trim(tostring(payload.auto_keyword or ""))
	if akw ~= "" and payload.node == "_auto_keyword" then
		uci_set(rid, "auto_keyword", akw)
	else
		uci_del(rid, "auto_keyword")
	end
	if tostring(payload.fakedns) == "1" then uci_set(rid, "fakedns", "1") else uci_del(rid, "fakedns") end
	if tostring(payload.invert) == "1" then uci_set(rid, "invert", "1") else uci_del(rid, "invert") end
	if #rs_arr > 0 then uci_set(rid, "rule_sets", rs_arr) else uci_del(rid, "rule_sets") end
	if #rsu_arr > 0 then uci_set(rid, "rule_set_urls", rsu_arr) else uci_del(rid, "rule_set_urls") end
	if #dom_lines > 0 then uci_set(rid, "domains", dom_lines) else uci_del(rid, "domains") end
	if #ip_lines > 0 then uci_set(rid, "ip_cidrs", ip_lines) else uci_del(rid, "ip_cidrs") end
	if #src_lines > 0 then uci_set(rid, "sources", src_lines) else uci_del(rid, "sources") end

	local port_v = api.trim(tostring(payload.port or ""))
	if port_v ~= "" then uci_set(rid, "port", port_v) else uci_del(rid, "port") end
	local net_v = api.trim(tostring(payload.network or ""))
	if net_v ~= "" and net_v ~= "tcp,udp" then uci_set(rid, "network", net_v) else uci_del(rid, "network") end

	uci_set("@global[0]", "flush_set", "1")
	local rem_changes = persist_uci_without_procd_reload()
	if is_new and payload.place_top and first_rule_idx then
		api.sh_uci_reorder(c_config, rid, first_rule_idx, true)
	end
	local reloaded = false
	if payload.apply then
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
		uci_changes_count = rem_changes,
	})
end

function shunt_rule_delete()
	local rid = api.trim(http.formvalue("id") or "")
	if not rid:match("^[%w_%-]+$") or not uci_get(rid) then
		http_write_json({ ok = false })
		return
	end
	uci_del(rid)
	uci_set("@global[0]", "flush_set", "1")
	local rem_changes = persist_uci_without_procd_reload()
	if http.formvalue("apply") == "1" then
		trigger_background_service_reload()
	end
	http_write_json({ ok = true, uci_changes_count = rem_changes })
end

function shunt_rule_reorder()
	local order_str = api.trim(http.formvalue("order") or "")
	if order_str == "" then
		http_write_json({ ok = false })
		return
	end
	local first_rule_idx = get_shunt_rule_anchor_indices(nil) or 0
	uci_set("@global[0]", "flush_set", "1")
	local rem_changes = persist_uci_without_procd_reload()
	local idx = first_rule_idx
	local moved = false
	for rid in order_str:gmatch("[^,%s]+") do
		if rid:match("^[%w_%-]+$") and uci_get(rid) then
			api.sh_uci_reorder(c_config, rid, idx, false)
			idx = idx + 1
			moved = true
		end
	end
	if moved then
		api.sh_uci_commit(c_config)
	end
	if http.formvalue("apply") == "1" then
		trigger_background_service_reload()
	end
	http_write_json({ ok = true, uci_changes_count = rem_changes })
end

local function modify_rule_list_file(filepath, entry, should_add)
	entry = api.trim(tostring(entry or "")):lower()
	if entry == "" then return end
	fs.mkdirr("/etc/passwall/rules")
	local raw = fs.readfile(filepath) or ""
	local lines = {}
	local found = false
	for line in raw:gsub("\r\n", "\n"):gmatch("[^\n]*") do
		local clean = api.trim(line:gsub("#.*$", "")):lower()
		local norm = clean:gsub("^domain:", ""):gsub("^full:", "")
		if clean ~= "" and (clean == entry or norm == entry) then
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
	if fs.access("/etc/config/passwall") then
		luci.sys.call("cp -f /etc/config/passwall " .. util.shellquote(UNDO_PIN_UCI_BAK) .. " 2>/dev/null")
	end
	local rule_files = {}
	for _, fn in ipairs({ "direct_host", "proxy_host", "block_host", "direct_ip", "proxy_ip", "block_ip" }) do
		local fp = "/etc/passwall/rules/" .. fn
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

function undo_quick_pin()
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
	luci.sys.call("cp -f " .. util.shellquote(UNDO_PIN_UCI_BAK) .. " /etc/config/passwall 2>/dev/null")
	if type(meta.rule_files) == "table" then
		fs.mkdirr("/etc/passwall/rules")
		for fn, content in pairs(meta.rule_files) do
			local fp = "/etc/passwall/rules/" .. fn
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
	local rel = trigger_background_service_reload()
	http_write_json({
		ok = true,
		reloaded = rel,
		uci_changes_count = api.count_uci_changes(uci),
		message = i18n.translate("Reverted the previous quick rule change."),
	})
end

function quick_pin_rule()
	local simple_util = require "luci.passwall.util_simple_shunt"
	local kind = api.trim(http.formvalue("kind") or "domain")
	local raw_val = api.trim(http.formvalue("value") or "")
	local policy = api.trim(http.formvalue("policy") or "proxy")
	local dev_name = api.trim(http.formvalue("device_name") or "")
	local match_mode = api.trim(http.formvalue("match_mode") or "suffix")

	if raw_val == "" then
		http_write_json({ ok = false, message = "Empty target" })
		return
	end
	local undo_token = save_quick_pin_undo_snapshot()

	local g_node = uci_get("@global[0]", "node") or ""
	local is_shunt = (g_node ~= "" and uci_get(g_node, "protocol") == "_shunt")

	if kind == "device" then
		local tok = raw_val
		if not (api.datatypes.macaddr(tok) or api.datatypes.ip4addr(tok) or api.datatypes.ip6addr(tok) or api.datatypes.hostname(tok)) then
			http_write_json({ ok = false, message = i18n.translate("Not true format, please re-enter!") })
			return
		end
		local shunt_id = simple_util.ensure_singleton_shunt()
		local clean_tok = tok:gsub("[^%w]", ""):lower()
		local dev_sfx = (#clean_tok <= 16 and clean_tok ~= "") and clean_tok
			or (clean_tok:sub(1, 10) .. "_" .. (api.md5_string(tok:lower()) or ""):sub(1, 6))
		local function resolve_dev_sec_id(pfx)
			local full_id = pfx .. dev_sfx
			if uci_get(full_id) then return full_id end
			local legacy_id = pfx .. clean_tok:sub(1, 10)
			if legacy_id ~= full_id and uci_get(legacy_id) then
				local ex_src = uci_get(legacy_id, "sources")
				if type(ex_src) == "string" and ex_src:lower() == tok:lower() then
					return legacy_id
				elseif type(ex_src) == "table" and #ex_src == 1 and tostring(ex_src[1]):lower() == tok:lower() then
					return legacy_id
				end
			end
			return full_id
		end
		if not is_shunt and (api.finded_com("sing-box") or api.finded_com("xray")) then
			if policy == "direct" then
				local aid = resolve_dev_sec_id("acl_")
				if not uci_get(aid) then
					uci:section(c_config, "acl_rule", aid)
				end
				uci_set(aid, "enabled", "1")
				uci_set(aid, "remarks", (dev_name ~= "" and dev_name or tok) .. " (" .. i18n.translate("Direct Connection") .. ")")
				uci_set(aid, "sources", tok)
				uci_set(aid, "tcp_no_redir_ports", "1:65535")
				uci_set(aid, "udp_no_redir_ports", "1:65535")
				uci_set("@global[0]", "acl_enable", "1")
				uci_set("@global[0]", "flush_set", "1")
				local rem_changes = persist_uci_without_procd_reload()
				local rel = trigger_background_service_reload()
				http_write_json({ ok = true, undo_token = undo_token, reloaded = rel, uci_changes_count = rem_changes, summary = (dev_name ~= "" and dev_name or tok) .. " → " .. i18n.translate("Direct Connection") })
				return
			end
		end
		local target_out = "_default"
		if policy == "direct" then
			target_out = "_direct"
		elseif policy == "block" then
			target_out = "_blackhole"
		elseif policy:find("^node:") then
			target_out = policy:sub(6)
		end
		local rid = resolve_dev_sec_id("spl_dev_")
		local r_rmk = i18n.translate("Device Policy") .. ": " .. (dev_name ~= "" and dev_name or tok)
		local first_rule_idx = get_shunt_rule_anchor_indices(rid)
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
			local stype = uci_get(shunt_id, "type") or "sing-box"
			local new_dns_mode = (stype == "Xray") and "xray" or "sing-box"
			if uci_get("@global[0]", "dns_mode") ~= new_dns_mode then
				uci_set("@global[0]", "dns_mode", new_dns_mode)
			end
			uci_set("@global[0]", "node", shunt_id)
		end
		uci_set("@global[0]", "flush_set", "1")
		local rem_changes = persist_uci_without_procd_reload()
		if first_rule_idx then
			api.sh_uci_reorder(c_config, rid, first_rule_idx, true)
		end
		local rel = trigger_background_service_reload()
		http_write_json({ ok = true, undo_token = undo_token, reloaded = rel, uci_changes_count = rem_changes, summary = r_rmk })
		return
	end

	-- Domain or IP target (preserve bare IPv6 and strip [IPv6]:port or host:port safely)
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
			http_write_json({ ok = false, message = i18n.translate("Not valid domain name, please re-enter!") })
			return
		end
		pin_entry = (match_mode == "full") and ("full:" .. clean_v) or clean_v
	end

	if is_shunt or policy:find("^rule:") then
		local field = is_ip and "ip_cidrs" or "domains"
		for _, prid in ipairs({ "spl_pin_direct", "spl_pin_proxy", "spl_pin_block" }) do
			if uci_get(prid) then
				local cur = simple_util.to_array(uci_get(prid, field))
				local kept, changed = {}, false
				for _, item in ipairs(cur) do
					local ilow = item:lower()
					if ilow == pin_entry:lower() or ilow == clean_v:lower() or ilow == ("full:" .. clean_v:lower()) then
						changed = true
					else
						kept[#kept + 1] = item
					end
				end
				if changed then
					if #kept > 0 then uci_set(prid, field, kept) else uci_del(prid, field) end
				end
			end
		end

		local target_rid, target_rmk
		if policy:find("^rule:") then
			target_rid = policy:sub(6)
			local rsec = uci_get(target_rid)
			if not rsec or rsec[".type"] ~= "simple_shunt_rule" then
				http_write_json({ ok = false, message = "Target rule not found" })
				return
			end
			target_rmk = rsec.remarks or target_rid
		end
		local created_pin = false
		local pin_anchor_idx = nil
		if policy:find("^rule:") then
			-- target_rid & target_rmk already resolved above
		else
			local p_node = "_default"
			if policy == "direct" then
				target_rid = "spl_pin_direct"
				target_rmk = i18n.translate("Pinned Direct")
				p_node = "_direct"
			elseif policy == "block" then
				target_rid = "spl_pin_block"
				target_rmk = i18n.translate("Pinned Block")
				p_node = "_blackhole"
			else
				target_rid = "spl_pin_proxy"
				target_rmk = i18n.translate("Pinned Proxy")
				p_node = policy:find("^node:") and policy:sub(6) or "_default"
			end
			if not uci_get(target_rid) then
				created_pin = true
				local _, after_dev_idx = get_shunt_rule_anchor_indices(target_rid)
				pin_anchor_idx = after_dev_idx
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
		local exists = false
		for _, x in ipairs(arr) do
			if x:lower() == pin_entry:lower() then exists = true; break end
		end
		if not exists then
			arr[#arr + 1] = pin_entry
			uci_set(target_rid, field, arr)
		end
		uci_set("@global[0]", "flush_set", "1")
		local rem_changes = persist_uci_without_procd_reload()
		if created_pin and pin_anchor_idx then
			api.sh_uci_reorder(c_config, target_rid, pin_anchor_idx, true)
		end
		local rel = trigger_background_service_reload()
		http_write_json({ ok = true, undo_token = undo_token, reloaded = rel, uci_changes_count = rem_changes, summary = pin_entry .. " → " .. target_rmk })
		return
	end

	-- Non-shunt mode: write directly to /etc/passwall/rules/{direct,proxy,block}_{host,ip}
	local sfx = is_ip and "_ip" or "_host"
	local f_direct = "/etc/passwall/rules/direct" .. sfx
	local f_proxy = "/etc/passwall/rules/proxy" .. sfx
	local f_block = "/etc/passwall/rules/block" .. sfx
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
	uci_set("@global[0]", "flush_set", "1")
	local rem_changes = persist_uci_without_procd_reload()
	local rel = trigger_background_service_reload()
	local pol_lbl = (policy == "direct") and i18n.translate("Direct List")
		or ((policy == "block") and i18n.translate("Block List") or i18n.translate("Proxy List"))
	http_write_json({ ok = true, undo_token = undo_token, reloaded = rel, uci_changes_count = rem_changes, summary = pin_entry .. " → " .. pol_lbl })
end

function node_overview_data()
	local rtt_map = api.read_smart_rtt_map("socks_failover")
	local loc_map = api.read_node_loc_cache()
	local default_acl_on = (api.get_cache_var("ENABLED_DEFAULT_ACL") == "1")
	local proxies_data = default_acl_on and clash_api_request("GET", "/proxies") or nil
	local proxies_map = (proxies_data and type(proxies_data.proxies) == "table") and proxies_data.proxies or nil

	local skipped_map = {}
	if fs.access("/etc/passwall/sub_skipped.json") then
		local sk_raw = fs.readfile("/etc/passwall/sub_skipped.json")
		local sk_tbl = (sk_raw and sk_raw ~= "") and jsonParse(sk_raw) or nil
		if type(sk_tbl) == "table" then skipped_map = sk_tbl end
	end

	local group_stats = {}
	local proto_counts = {}
	local total_normal = 0
	local total_tested_ok = 0

	uci_foreach("nodes", function(nd)
		local proto = nd.protocol or ""
		if not proto:find("^_") and ((nd.address and nd.address ~= "") or nd.hysteria2_realms == "1") then
			total_normal = total_normal + 1
			local grp = (nd.group and nd.group ~= "") and nd.group:lower() or "default"
			local gs = group_stats[grp]
			if not gs then
				gs = { total = 0, tested_ok = 0, failed = 0, best_rtt = 0, best_remark = "" }
				group_stats[grp] = gs
			end
			gs.total = gs.total + 1
			local rec = rtt_map[nd[".name"]]
			if rec then
				if rec.stage == "fail" then
					gs.failed = gs.failed + 1
				elseif tonumber(rec.rtt) and tonumber(rec.rtt) > 0 then
					local ms = tonumber(rec.rtt)
					gs.tested_ok = gs.tested_ok + 1
					total_tested_ok = total_tested_ok + 1
					if gs.best_rtt == 0 or ms < gs.best_rtt then
						gs.best_rtt = ms
						gs.best_remark = nd.remarks or nd[".name"]
					end
				end
			end
			local p_lbl = (proto ~= "" and proto:upper()) or (nd.type or "OTHER"):upper()
			proto_counts[p_lbl] = (proto_counts[p_lbl] or 0) + 1
		end
	end)

	local subs = {}
	uci_foreach("subscribe_list", function(s)
		local sid = s[".name"]
		local rmk = s.remark or sid
		local gs = group_stats[rmk:lower()] or { total = 0, tested_ok = 0, failed = 0, best_rtt = 0, best_remark = "" }
		local uhost = tostring(s.url or ""):match("^https?://([^/%?:]+)") or ""
		local exp_ts = tonumber(s.expire_ts or "")
		local days_left = (exp_ts and exp_ts > 0) and math.floor((exp_ts - os.time()) / 86400) or nil
		subs[#subs + 1] = {
			id = sid,
			remark = rmk,
			url = s.url or "",
			host = uhost,
			node_count = gs.total,
			tested_ok = gs.tested_ok,
			failed = gs.failed,
			best_rtt = gs.best_rtt,
			best_remark = gs.best_remark,
			rem_traffic = s.rem_traffic or "",
			used_traffic = s.used_traffic or "",
			total_traffic = s.total_traffic or "",
			used_pct = tonumber(s.used_pct or "") or nil,
			expired_date = s.expired_date or "",
			days_left = days_left,
			sub_dns = (s.sub_auto_dns ~= "0" and s.sub_dns) or "",
			sub_auto_dns = (s.sub_auto_dns == "0") and "0" or "1",
			user_agent = s.user_agent or "",
			update_week_mode = s.update_week_mode or "",
			update_time_mode = s.update_time_mode or "04:30",
			update_interval_mode = s.update_interval_mode or "12",
			filter_discard_list = type(s.filter_discard_list) == "table" and s.filter_discard_list or (s.filter_discard_list and { s.filter_discard_list } or {}),
			filter_keep_list = type(s.filter_keep_list) == "table" and s.filter_keep_list or (s.filter_keep_list and { s.filter_keep_list } or {}),
			skipped = skipped_map[sid] or nil,
		}
	end)

	local node_map = build_node_remark_map()
	local pools = {}
	local function push_pool_card(key, label, ptag, cands)
		local best_id = cands[1]
		local live_raw = proxies_map and proxies_map[ptag] and proxies_map[ptag].now or nil
		local active_id = nil
		if live_raw then
			active_id = live_raw:match("^spl%-(.+)$") or live_raw:match("^psw%-fo%-(.+)$") or live_raw:match("^psw%-live%-(.+)$") or live_raw
		end
		local chosen_id = (active_id and uci_get(active_id)) and active_id or best_id
		local rec = chosen_id and rtt_map[chosen_id] or nil
		local rmk = chosen_id and (node_map[chosen_id] or chosen_id) or ""
		local eff_cc = nil
		if chosen_id then
			local cc, is_ver = api.get_node_effective_region(chosen_id, rmk, loc_map)
			if is_ver then eff_cc = cc end
		end
		pools[#pools + 1] = {
			key = key,
			label = label,
			tag = ptag,
			count = #cands,
			active_id = chosen_id or "",
			active_remark = rmk,
			is_live = (live_raw ~= nil),
			rtt = (rec and rec.stage ~= "fail" and tonumber(rec.rtt)) or 0,
			verified_cc = eff_cc,
		}
	end

	if not api.is_returnhome_mode() then
		push_pool_card("_ai_sticky", i18n.translate("AI Anti-Ban Sticky"), "spl-ai-sticky", api.get_ai_sticky_candidates(12))
		for _, dt in ipairs(api.DYNAMIC_SHUNT_TARGETS or {}) do
			if dt.key ~= "_auto_keyword" then
				local ptag = "spl-" .. dt.key:gsub("^_", ""):gsub("_", "-")
				push_pool_card(dt.key, i18n.translate(dt.label), ptag, api.get_dynamic_shunt_candidates(dt.key, nil, 16))
			end
		end
	end

	http_write_json({
		ok = true,
		total_nodes = total_normal,
		tested_ok = total_tested_ok,
		subscriptions = subs,
		pools = pools,
		protocols = proto_counts,
	})
end

function preview_node_outbound()
	local id = api.trim(http.formvalue("id") or "")
	local draft_raw = http.formvalue("draft") or ""
	local node_tbl = {}
	if id ~= "" and id:match("^[%w_%-]+$") and uci_get(id) then
		for k, v in pairs(uci_get(id)) do
			node_tbl[k] = v
		end
	end
	if draft_raw ~= "" then
		local draft = jsonParse(draft_raw)
		if type(draft) == "table" then
			for k, v in pairs(draft) do
				if type(k) == "string" and not k:find("^%.") then
					if v == "" then
						node_tbl[k] = nil
					else
						node_tbl[k] = v
					end
				end
			end
		end
	end
	if not node_tbl[".name"] then
		node_tbl[".name"] = (id ~= "") and id or "preview_node"
	end
	node_tbl[".type"] = "nodes"
	local core_type = tostring(node_tbl.type or "sing-box")

	local ok, res = pcall(function()
		if core_type == "Xray" then
			local util_xray = require "luci.passwall.util_xray"
			local ob = util_xray.gen_outbound(nil, node_tbl, node_tbl.remarks or "preview", nil, true)
			return ob
		elseif core_type == "Hysteria2" then
			local util_hy2 = require "luci.passwall.util_hysteria2"
			return util_hy2.gen_config_from_node(node_tbl, { local_socks_address = "127.0.0.1", local_socks_port = "1080" })
		else
			local util_sb = require "luci.passwall.util_sing-box"
			local ob = util_sb.gen_outbound(nil, node_tbl, node_tbl.remarks or "preview", nil, true)
			if type(ob) == "table" then
				for k, _ in pairs(ob) do
					if type(k) == "string" and k:sub(1, 1) == "_" then
						ob[k] = nil
					end
				end
			end
			return ob
		end
	end)

	if not ok or not res then
		http_write_json({
			ok = false,
			core = core_type,
			message = not ok and tostring(res) or i18n.translate("Incomplete node parameters for outbound generation."),
		})
		return
	end
	http_write_json({
		ok = true,
		core = core_type,
		json = jsonStringify(res, true),
	})
end


-- [[ NextBox-Inspired Zero-Complexity Enhancements: Static Dry-Run, Safe Dedupe, Redacted Diagnostics, Unlock Matrix & 6-Dim Fault Attribution ]] --

function shunt_dryrun()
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

	local simple_util = require "luci.passwall.util_simple_shunt"
	local shunt_id = simple_util.ensure_singleton_shunt()
	local snode = uci_get(shunt_id) or {}
	local eff_def = simple_util.get_effective_default_node(snode)
	local node_map = build_node_remark_map()
	local is_rh = api.is_returnhome_mode()
	local ip_u32 = is_ip_target and ipv4_to_u32(clean_target) or nil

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

	local matched_rule_id = ""
	local matched_rule = ""
	local matched_detail = ""
	local stage = 3
	local verdict = "proxy"
	local outbound_lbl = ""

	if snode.simple_takeover == "0" and not is_ip_target then
		if domain_in_list_file(clean_target, "/etc/passwall/rules/block_host") then
			stage = 2; matched_rule = "block_host"; matched_detail = "Pre-Match List"; verdict = "block"; outbound_lbl = i18n.translate("Blackhole (Block)")
		elseif domain_in_list_file(clean_target, "/etc/passwall/rules/direct_host") then
			stage = 2; matched_rule = "direct_host"; matched_detail = "Pre-Match List"; verdict = "direct"; outbound_lbl = i18n.translate("Direct Connection")
		elseif domain_in_list_file(clean_target, "/etc/passwall/rules/proxy_host") then
			stage = 2; matched_rule = "proxy_host"; matched_detail = "Pre-Match List"; outbound_lbl, verdict = resolve_disp(eff_def, nil)
		end
	end

	local rule_pos = 0
	uci_foreach("simple_shunt_rule", function(r)
		if r.enabled == "0" or not r.node or r.node == "" then return end
		rule_pos = rule_pos + 1
		if matched_rule ~= "" then return end
		local ok, why = match_simple_rule_for_target(r, not is_ip_target and clean_target or nil, ip_u32)
		if ok then
			matched_rule_id = r[".name"]
			matched_rule = string.format("#%d %s", rule_pos, r.remarks or r[".name"])
			matched_detail = why or ""
			local has_src = r.sources and ((type(r.sources) == "table" and #r.sources > 0) or tostring(r.sources):match("%S") ~= nil)
			stage = has_src and 1 or 3
			outbound_lbl, verdict = resolve_disp(r.node, r.auto_keyword)
		end
	end)

	if matched_rule == "" then
		stage = 4
		local is_chn_ip = is_ip_target and is_ip_in_chnroute(clean_target) or false
		local is_cn_dom = (not is_ip_target) and simple_util.is_cn_dns_fallback_enabled(snode)
			and (clean_target:match("%.cn$") or domain_in_list_file(clean_target, "/usr/share/passwall/rules/chnlist"))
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

	http_write_json({
		ok = true,
		target = clean_target,
		stage = stage,
		matched_rule_id = matched_rule_id,
		matched_rule = matched_rule,
		matched_detail = matched_detail,
		verdict = verdict,
		outbound = outbound_lbl,
	})
end

local DUP_IGNORE_KEYS = {
	[".name"] = true, [".type"] = true, [".index"] = true, [".anonymous"] = true,
	remarks = true, group = true, add_mode = true, add_from = true,
	ping = true, tcping = true, urltest = true,
}

local function calc_node_conn_fingerprint(n)
	if type(n) ~= "table" then return nil end
	local proto = tostring(n.protocol or "")
	if proto == "" or proto:sub(1, 1) == "_" then return nil end
	if n.chain_proxy and n.chain_proxy ~= "" and n.chain_proxy ~= "0" then return nil end
	local addr = api.trim(tostring(n.address or "")):lower()
	local port = api.trim(tostring(n.port or n.hysteria2_hop or n.hysteria_hop or ""))
	if addr == "" and n.hysteria2_realms ~= "1" then return nil end

	local keys = {}
	for k, v in pairs(n) do
		if type(k) == "string" and not DUP_IGNORE_KEYS[k] and k:sub(1, 1) ~= "." then
			keys[#keys + 1] = k
		end
	end
	table.sort(keys)
	local parts = {}
	for _, k in ipairs(keys) do
		local v = n[k]
		local vs
		if type(v) == "table" then
			local cp = {}
			for i, item in ipairs(v) do cp[i] = tostring(item) end
			vs = table.concat(cp, ",")
		else
			vs = tostring(v or "")
		end
		if k == "address" or k == "tls_serverName" then
			vs = api.trim(vs):lower()
		else
			vs = api.trim(vs)
		end
		if vs ~= "" and vs ~= "0" then
			parts[#parts + 1] = k .. "=" .. vs
		end
	end
	return api.md5_string(table.concat(parts, "\001"))
end

local function collect_referenced_node_ids()
	local refs = {}
	local function mark(id)
		if type(id) == "string" and id ~= "" and not id:find("^_") then
			refs[id] = true
		end
	end
	mark(uci_get("@global[0]", "node"))
	mark(uci_get("@global[0]", "udp_node"))
	mark(api.get_cache_var("ACL_GLOBAL_node"))
	mark(api.get_cache_var("socks_failover"))
	uci_foreach("nodes", function(n)
		if n.protocol == "_shunt" then
			mark(n.default_node)
			mark(n.default_proxy_tag)
			if type(n.default_fallback_nodes) == "table" then
				for _, x in ipairs(n.default_fallback_nodes) do mark(x) end
			end
		elseif n.protocol == "_urltest" or n.protocol == "_balancing" then
			if type(n.urltest_node) == "table" then
				for _, x in ipairs(n.urltest_node) do mark(x) end
			end
			if type(n.balancing_node) == "table" then
				for _, x in ipairs(n.balancing_node) do mark(x) end
			end
		end
		mark(n.preproxy_node)
		mark(n.to_node)
	end)
	uci_foreach("simple_shunt_rule", function(r)
		mark(r.node)
		mark(r.proxy_tag)
		if type(r.fallback_nodes) == "table" then
			for _, x in ipairs(r.fallback_nodes) do mark(x) end
		end
	end)
	uci_foreach("socks", function(s) mark(s.node) end)
	uci_foreach("acl_rule", function(a) mark(a.node); mark(a.tcp_node); mark(a.udp_node) end)
	return refs
end

local function scan_duplicate_node_sets()
	local refs = collect_referenced_node_ids()
	local buckets = {}
	local order_keys = {}
	uci_foreach("nodes", function(n)
		local fp = calc_node_conn_fingerprint(n)
		if fp then
			if not buckets[fp] then
				buckets[fp] = {}
				order_keys[#order_keys + 1] = fp
			end
			buckets[fp][#buckets[fp] + 1] = n
		end
	end)

	local function rank_node(n)
		local nid = n[".name"]
		if refs[nid] then return 0 end
		if tostring(n.add_mode or "0") ~= "2" then return 1 end
		return 2
	end

	local sets = {}
	local total_drop = 0
	for _, fp in ipairs(order_keys) do
		local list = buckets[fp]
		if #list >= 2 then
			local best_i = 1
			for i = 2, #list do
				if rank_node(list[i]) < rank_node(list[best_i]) then
					best_i = i
				end
			end
			local keep_n = list[best_i]
			local drops = {}
			for i, item in ipairs(list) do
				if i ~= best_i then
					drops[#drops + 1] = {
						id = item[".name"],
						remarks = item.remarks or item[".name"],
						group = (item.group and item.group ~= "") and item.group or i18n.translate("default"),
						protocol = item.type or item.protocol or "",
					}
					total_drop = total_drop + 1
				end
			end
			sets[#sets + 1] = {
				keep = {
					id = keep_n[".name"],
					remarks = keep_n.remarks or keep_n[".name"],
					group = (keep_n.group and keep_n.group ~= "") and keep_n.group or i18n.translate("default"),
					protocol = keep_n.type or keep_n.protocol or "",
					in_use = refs[keep_n[".name"]] == true,
				},
				drop = drops,
			}
		end
	end
	return sets, total_drop
end

function find_dup_nodes()
	local sets, total_drop = scan_duplicate_node_sets()
	http_write_json({
		ok = true,
		set_count = #sets,
		drop_count = total_drop,
		sets = sets,
	})
end

function delete_dup_nodes()
	local sets, total_drop = scan_duplicate_node_sets()
	if total_drop == 0 then
		http_write_json({ ok = true, removed = 0 })
		return
	end
	local remap = {}
	for _, s in ipairs(sets) do
		for _, d in ipairs(s.drop) do
			remap[d.id] = s.keep.id
		end
	end

	local function rebind_scalar(sec, opt)
		local v = uci_get(sec, opt)
		if type(v) == "string" and remap[v] then
			uci_set(sec, opt, remap[v])
		end
	end
	local function rebind_list(sec, opt)
		local v = uci_get(sec, opt)
		if type(v) ~= "table" then return end
		local out, seen, changed = {}, {}, false
		for _, item in ipairs(v) do
			local target = remap[item] or item
			if target ~= item then changed = true end
			if not seen[target] then
				seen[target] = true
				out[#out + 1] = target
			else
				changed = true
			end
		end
		if changed then
			uci_set(sec, opt, out)
		end
	end

	rebind_scalar("@global[0]", "node")
	rebind_scalar("@global[0]", "udp_node")
	rebind_list("@global[0]", "failover_backup_nodes")
	uci_foreach("nodes", function(n)
		local nid = n[".name"]
		if not remap[nid] then
			if n.protocol == "_shunt" then
				rebind_scalar(nid, "default_node")
				rebind_scalar(nid, "default_proxy_tag")
				rebind_scalar(nid, "ruleset_download_detour")
				rebind_list(nid, "default_fallback_nodes")
			elseif n.protocol == "_urltest" or n.protocol == "_balancing" then
				rebind_list(nid, "urltest_node")
				rebind_list(nid, "balancing_node")
				rebind_scalar(nid, "fallback_node")
			end
			rebind_scalar(nid, "preproxy_node")
			rebind_scalar(nid, "to_node")
		end
	end)
	uci_foreach("subscribe_list", function(sub)
		local sid = sub[".name"]
		rebind_scalar(sid, "preproxy_node")
		rebind_scalar(sid, "to_node")
	end)
	uci_foreach("simple_shunt_rule", function(r)
		local rid = r[".name"]
		rebind_scalar(rid, "node")
		rebind_scalar(rid, "proxy_tag")
		rebind_list(rid, "fallback_nodes")
	end)
	uci_foreach("socks", function(sk)
		rebind_scalar(sk[".name"], "node")
		rebind_list(sk[".name"], "autoswitch_backup_node")
	end)
	uci_foreach("acl_rule", function(ac)
		local aid = ac[".name"]
		rebind_scalar(aid, "node")
		rebind_scalar(aid, "tcp_node")
		rebind_scalar(aid, "udp_node")
	end)

	local removed = 0
	for drop_id, _ in pairs(remap) do
		if uci_get(drop_id) then
			uci_del(drop_id)
			removed = removed + 1
		end
	end

	uci_set("@global[0]", "flush_set", "1")
	local rem_changes = persist_uci_without_procd_reload()
	local reloaded = trigger_background_service_reload()
	http_write_json({
		ok = true,
		removed = removed,
		reloaded = reloaded,
		uci_changes_count = rem_changes,
	})
end

-- Two-Pass Semantic Redactor for Diagnostics Export (NextBox internal/diag parity)
local PUBLIC_TECH_WORDS = {
	["sing-box"] = true, ["xray"] = true, ["vless"] = true, ["vmess"] = true, ["trojan"] = true,
	["shadowsocks"] = true, ["hysteria2"] = true, ["hysteria"] = true, ["tuic"] = true,
	["anytls"] = true, ["wireguard"] = true, ["masque"] = true, ["naive"] = true, ["socks"] = true,
	["http"] = true, ["https"] = true, ["direct"] = true, ["block"] = true, ["default"] = true,
	["reality"] = true, ["chrome"] = true, ["firefox"] = true, ["safari"] = true, ["ios"] = true,
	["android"] = true, ["random"] = true, ["randomized"] = true, ["xtls-rprx-vision"] = true,
	["none"] = true, ["auto"] = true, ["aes-128-gcm"] = true, ["aes-256-gcm"] = true,
	["chacha20-ietf-poly1305"] = true, ["2022-blake3-aes-128-gcm"] = true, ["2022-blake3-aes-256-gcm"] = true,
	["httpupgrade"] = true, ["xhttp"] = true, ["grpc"] = true, ["quic"] = true, ["packet-up"] = true,
	["stream-up"] = true, ["stream-one"] = true, ["simpleshunt"] = true, ["简洁分流"] = true,
}

local KEPT_PUBLIC_IPS = {
	["1.1.1.1"] = true, ["1.0.0.1"] = true, ["8.8.8.8"] = true, ["8.8.4.4"] = true,
	["9.9.9.9"] = true, ["149.112.112.112"] = true, ["223.5.5.5"] = true, ["223.6.6.6"] = true,
	["119.29.29.29"] = true, ["119.28.28.28"] = true, ["114.114.114.114"] = true, ["180.76.76.76"] = true,
	["0.0.0.0"] = true, ["255.255.255.255"] = true,
}

local function is_kept_ipv4(ip)
	if KEPT_PUBLIC_IPS[ip] then return true end
	local a, b = ip:match("^(%d+)%.(%d+)%.%d+%.%d+$")
	a, b = tonumber(a), tonumber(b)
	if not a or not b or a > 255 or b > 255 then return true end
	if a == 10 or a == 127 or a == 0 or a >= 224 then return true end
	if a == 192 and b == 168 then return true end
	if a == 172 and b >= 16 and b <= 31 then return true end
	if a == 100 and b >= 64 and b <= 127 then return true end
	if a == 169 and b == 254 then return true end
	if a == 198 and (b == 18 or b == 19) then return true end
	return false
end

local function build_two_pass_redactor()
	local secrets = {}
	local counts = {}
	local function add_secret(kind, val)
		if type(val) ~= "string" then return end
		val = api.trim(val)
		if #val < 5 or PUBLIC_TECH_WORDS[val:lower()] or KEPT_PUBLIC_IPS[val] then return end
		if api.is_ip(val) and not val:find(":", 1, true) and is_kept_ipv4(val) then return end
		if secrets[val] then return end
		counts[kind] = (counts[kind] or 0) + 1
		secrets[val] = string.format("<%s-%d>", kind, counts[kind])
	end

	uci_foreach("subscribe_list", function(s)
		add_secret("sub-url", s.url)
		if s.url then
			local h = tostring(s.url):match("^https?://([^/%?:]+)")
			if h then add_secret("sub-host", h) end
		end
		if s.remark and s.remark ~= "default" then add_secret("group", s.remark) end
		add_secret("sub-dns", s.sub_dns)
	end)

	local NODE_SECRET_FIELDS = {
		"address", "download_address", "remarks", "uuid", "password", "username",
		"tls_serverName", "reality_publicKey", "reality_shortId", "ws_host", "ws_path",
		"http_host", "http_path", "h2_host", "h2_path", "grpc_serviceName",
		"xhttp_host", "xhttp_path", "wireguard_public_key", "wireguard_private_key",
		"wireguard_preSharedKey", "hy2_obfs", "hysteria_obfs", "hysteria_auth_string",
		"masque_headers", "snell_psk", "domain_resolver_dns", "domain_resolver_dns_https",
		"ssh_priv_key", "ssh_priv_key_pp",
	}
	uci_foreach("nodes", function(n)
		if n.protocol == "_shunt" then return end
		if n.group and n.group ~= "default" then add_secret("group", n.group) end
		for _, fk in ipairs(NODE_SECRET_FIELDS) do
			local fv = n[fk]
			if type(fv) == "table" then
				for _, item in ipairs(fv) do add_secret("node", item) end
			elseif type(fv) == "string" then
				add_secret("node", fv)
			end
		end
	end)

	if fs.access("/etc/config/passwall_server") then
		uci:foreach("passwall_server", "user", function(u)
			for _, fk in ipairs({ "remarks", "uuid", "password", "username", "tls_certificateFile", "tls_keyFile" }) do
				if type(u[fk]) == "string" then add_secret("srv", u[fk]) end
			end
		end)
	end

	local ordered = {}
	for k, _ in pairs(secrets) do
		ordered[#ordered + 1] = k
	end
	table.sort(ordered, function(a, b)
		if #a ~= #b then return #a > #b end
		return a < b
	end)

	local function escape_lua_pat(s)
		return (s:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1"))
	end
	local compiled = {}
	for i, k in ipairs(ordered) do
		compiled[i] = { pat = escape_lua_pat(k), rep = secrets[k]:gsub("%%", "%%%%") }
	end

	return function(text)
		if type(text) ~= "string" or text == "" then return "" end
		local s = text
		for _, item in ipairs(compiled) do
			s = s:gsub(item.pat, item.rep)
		end
		-- Pass 2: Scrub URL credentials, query tokens, UUIDs, and public IPs
		s = s:gsub("(%a[%w%+%-%.]*://)[^%s/@\"']+%@", "%1<credentials>@")
		s = s:gsub("(https?://[^%s\"'%?#]+)%?[^%s\"']*", "%1?<query>")
		s = s:gsub("%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x", "<uuid>")
		s = s:gsub("(%d+%.%d+%.%d+%.%d+)", function(ip)
			local o1, o2, o3, o4 = ip:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
			if not o1 or tonumber(o1) > 255 or tonumber(o2) > 255 or tonumber(o3) > 255 or tonumber(o4) > 255 then
				return ip
			end
			if is_kept_ipv4(ip) then return ip end
			return o1 .. "." .. o2 .. ".x.x"
		end)
		return s
	end
end

function export_diagnostics()
	local redact = build_two_pass_redactor()
	local date_tag = os.date("%Y%m%d-%H%M%S")
	local work_dir = "/tmp/pw_diag_" .. api.gen_random_char(6)
	local tar_file = "/tmp/passwall-diagnostics-" .. date_tag .. ".tar.gz"
	fs.mkdirr(work_dir .. "/runtime_configs")

	local simple_util = require "luci.passwall.util_simple_shunt"
	local fault = detect_runtime_fault()
	local ow_rel = fs.access("/etc/openwrt_release") and (fs.readfile("/etc/openwrt_release") or "") or ""
	local uname_s = api.trim(luci.sys.exec("uname -a 2>/dev/null") or "")
	local sb_ver = api.get_app_version("sing-box")
	local xr_ver = api.get_app_version("xray")
	local mem_s = api.trim(luci.sys.exec("free -m 2>/dev/null") or "")

	local sum_lines = {
		"PassWall Redacted Diagnostics Report",
		"Generated: " .. os.date("%Y-%m-%dT%H:%M:%S%z"),
		"PassWall Version: " .. tostring(api.get_version()),
		"Sing-Box Version: " .. tostring(sb_ver ~= "" and sb_ver or "not installed"),
		"Xray Version: " .. tostring(xr_ver ~= "" and xr_ver or "not installed"),
		"Kernel: " .. uname_s,
		"Firewall Backend: " .. tostring(api.get_cache_var("USE_TABLES") or (fs.access("/sbin/fw4") and "nftables" or "iptables")),
		"Proxy Engine: " .. tostring(uci_get("@global_forwarding[0]", "proxy_engine") or "standard"),
		"DNS Co-op Mode: " .. tostring(uci_get("@global[0]", "dns_coop_enable") or "0"),
		"Kernel Bypass Active: " .. tostring(api.get_cache_var("SIMPLE_KERNEL_BYPASS") or "0"),
		"Detected Fault Alert: " .. (fault and (fault.code .. " - " .. fault.title) or "none"),
		"",
		"=== Memory (MB) ===",
		mem_s,
		"",
		"=== OpenWrt Release ===",
		ow_rel,
		"",
		"=== Derived DNS Query Path ===",
	}
	for i, st in ipairs(simple_util.build_dns_query_path() or {}) do
		sum_lines[#sum_lines + 1] = string.format("%d. [%s] %s -> %s (%s)", i, tostring(st.badge), tostring(st.scope), redact(tostring(st.server)), tostring(st.note))
	end
	fs.writefile(work_dir .. "/summary.txt", table.concat(sum_lines, "\n") .. "\n")

	-- Redacted UCI configuration
	local uci_raw = luci.sys.exec("uci show passwall 2>/dev/null") or ""
	fs.writefile(work_dir .. "/uci_redacted.txt", redact(uci_raw))

	-- Redacted runtime JSON configs (/var/etc/passwall)
	local cfg_files = luci.sys.exec("find /var/etc/passwall /tmp/etc/passwall -maxdepth 3 -name '*.json' 2>/dev/null") or ""
	local seen_cfgs = {}
	for fp in cfg_files:gmatch("[^\r\n]+") do
		local real_k = fp:gsub("^/var/", "/tmp/")
		if not seen_cfgs[real_k] and fs.access(fp) then
			seen_cfgs[real_k] = true
			local safe_name = fp:gsub("^/+", ""):gsub("/", "__")
			fs.writefile(work_dir .. "/runtime_configs/" .. safe_name, redact(read_tail_text(fp, 65536)))
		end
	end

	-- Firewall & routing summary
	local fw_out = luci.sys.exec("(ip rule show; echo '--- table 105 ---'; ip route show table 105 2>/dev/null; echo '--- firewall ---'; nft list table inet passwall 2>/dev/null | head -n 260; iptables-save 2>/dev/null | grep -i passwall | head -n 200) 2>/dev/null") or ""
	fs.writefile(work_dir .. "/firewall_summary.txt", redact(fw_out))

	-- Redacted logs
	local log_parts = {
		"=== /tmp/log/passwall.log ===",
		redact(read_tail_text("/tmp/log/passwall.log", 32768)),
		"",
		"=== /tmp/etc/passwall/acl/default/global.log ===",
		redact(read_tail_text("/tmp/etc/passwall/acl/default/global.log", 32768)),
	}
	fs.writefile(work_dir .. "/logs_redacted.txt", table.concat(log_parts, "\n") .. "\n")

	luci.sys.call("tar -czf " .. util.shellquote(tar_file) .. " -C " .. util.shellquote(work_dir) .. " . 2>/dev/null")
	local blob = fs.access(tar_file) and fs.readfile(tar_file) or ""
	luci.sys.call("rm -rf " .. util.shellquote(work_dir) .. " " .. util.shellquote(tar_file) .. " 2>/dev/null")

	local dl_name = "passwall-diagnostics-" .. date_tag .. ".tar.gz"
	http.header("Content-Disposition", "attachment; filename=" .. dl_name)
	http.header("X-Backup-Filename", dl_name)
	http.prepare_content("application/octet-stream")
	http.write(blob)
end

-- ISO-3166-1 alpha-3 -> alpha-2 table for Google Gemini WIZ_global_data region codes
local GEMINI_ISO3_TO_ISO2 = {
	USA = "US", JPN = "JP", SGP = "SG", HKG = "HK", MAC = "MO", TWN = "TW", KOR = "KR", GBR = "GB",
	DEU = "DE", FRA = "FR", NLD = "NL", CAN = "CA", AUS = "AU", IND = "IN", MYS = "MY",
	THA = "TH", VNM = "VN", PHL = "PH", IDN = "ID", TUR = "TR", ARG = "AR", BRA = "BR",
	CHE = "CH", SWE = "SE", FIN = "FI", NOR = "NO", DNK = "DK", IRL = "IE", ITA = "IT",
	ESP = "ES", PRT = "PT", POL = "PL", AUT = "AT", BEL = "BE", LUX = "LU", NZL = "NZ",
	ISR = "IL", ARE = "AE", SAU = "SA", ZAF = "ZA", MEX = "MX", CHL = "CL", COL = "CO",
	PER = "PE", CZE = "CZ", HUN = "HU", ROU = "RO", BGR = "BG", GRC = "GR", UKR = "UA",
	KAZ = "KZ", PAK = "PK", BGD = "BD", NPL = "NP", LKA = "LK", KHM = "KH", MMR = "MM",
	MNG = "MN", LAO = "LA", BRN = "BN", GUM = "GU", PRI = "PR", ISL = "IS", EST = "EE",
	LVA = "LV", LTU = "LT", SVK = "SK", SVN = "SI", HRV = "HR", SRB = "RS", BIH = "BA",
	MKD = "MK", ALB = "AL", MDA = "MD", MNE = "ME", CYP = "CY", MLT = "MT", MCO = "MC",
	GEO = "GE", ARM = "AM", AZE = "AZ", UZB = "UZ", KGZ = "KG", TJK = "TJ", QAT = "QA",
	KWT = "KW", OMN = "OM", BHR = "BH", JOR = "JO", LBN = "LB", IRQ = "IQ", NGA = "NG",
	KEN = "KE", EGY = "EG", MAR = "MA", TUN = "TN", DZA = "DZ", PAN = "PA", CRI = "CR",
	URY = "UY", PRY = "PY", ECU = "EC", VEN = "VE", DOM = "DO",
	CHN = "CN", RUS = "RU", BLR = "BY", IRN = "IR", PRK = "KP", CUB = "CU", SYR = "SY",
}

local function build_unlock_cache_sig(g_node, dial_socks)
	local parts = { "r449", tostring(g_node or "default"), tostring(dial_socks or "") }
	if g_node and g_node ~= "" and uci_get(g_node, "protocol") == "_shunt" then
		parts[#parts + 1] = tostring(uci_get(g_node, "default_node") or "")
		uci_foreach("simple_shunt_rule", function(r)
			if r.enabled ~= "0" then
				parts[#parts + 1] = tostring(r[".name"] or "") .. "=" .. tostring(r.node or "")
			end
		end)
	end
	return table.concat(parts, "|")
end

-- On-Demand 7-Platform Streaming & AI Unlock Matrix + HTTP Latency Probe
function unlock_probe()
	local force = (http.formvalue("force") == "1")
	local g_enabled = (uci_get("@global[0]", "enabled") == "1")
	if not g_enabled then
		http_write_json({ ok = false, message = i18n.translate("PassWall is currently stopped. Start the service first to test unlock status.") })
		return
	end

	local g_node = api.get_cache_var("ACL_GLOBAL_node") or uci_get("@global[0]", "node") or "default"
	local g_socks = api.get_cache_var("GLOBAL_SOCKS_server") or ""
	local fo_active = (api.get_cache_var("FAILOVER_ACTIVE") == "1")
	local fo_is_clash = fo_active and (api.get_cache_var("FAILOVER_BACKEND") == "clash_api")
	local fo_port = (fo_active and not fo_is_clash) and (api.get_cache_var("FAILOVER_PORT") or "") or ""
	local is_shunt = (g_node ~= "" and uci_get(g_node, "protocol") == "_shunt")
	local dial_socks = (not is_shunt and fo_port ~= "") and ("127.0.0.1:" .. fo_port) or g_socks
	local cache_sig = build_unlock_cache_sig(g_node, dial_socks)

	local cache_path = api.TMP_PATH .. "/unlock_cache.json"
	if not force and fs.access(cache_path) then
		local c_tbl = jsonParse(fs.readfile(cache_path) or "")
		if type(c_tbl) == "table" and c_tbl.node == cache_sig and type(c_tbl.items) == "table" then
			local ttl = c_tbl.has_failed and 15 or 600
			if (os.time() - (tonumber(c_tbl.ts) or 0)) < ttl then
				http_write_json({ ok = true, cached = true, ts = c_tbl.ts, items = c_tbl.items })
				return
			end
		end
	end

	local proxy_flag = (dial_socks ~= "") and ("-x " .. util.shellquote("socks5h://" .. dial_socks)) or ""
	local ua = util.shellquote(os.getenv("PW_UNLOCK_TEST_UA") or "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36")
	local tmp_dir = "/tmp/pw_ul_" .. api.gen_random_char(6)
	fs.mkdirr(tmp_dir)

	local sh_cmd = string.format([==[
		P=%s
		U=%s
		D=%s
		curl -V 2>/dev/null | grep -qw libz && C="--compressed" || C=""
		(curl -s -r 0-0 -o /dev/null $P -A "$U" --connect-timeout 4 --max-time 6 -w "%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}" "https://www.netflix.com/robots.txt" 2>/dev/null > "$D/nf_rtt"; curl $C -sL $P -A "$U" --connect-timeout 4 --max-time 10 -w "\n__PW_META__:%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}:%%{time_redirect}:%%{url_effective}\n" "https://www.netflix.com/title/81280792" 2>/dev/null | grep -oE 'Not Available|og:video|"id":"[A-Z]{2}"|"country":"[A-Z]{2}"|__PW_META__:[0-9]+:[^[:space:]]+' > "$D/nf_full") &
		(curl $C -sL $P -A "$U" --connect-timeout 4 --max-time 10 -w "\n__PW_META__:%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}:%%{time_redirect}:%%{url_effective}\n" "https://www.netflix.com/title/80018499" 2>/dev/null | grep -oE 'Not Available|og:video|"id":"[A-Z]{2}"|"country":"[A-Z]{2}"|__PW_META__:[0-9]+:[^[:space:]]+' > "$D/nf_orig") &
		(curl -s -r 0-0 -o /dev/null $P -A "$U" --connect-timeout 4 --max-time 6 -w "%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}" "https://www.disneyplus.com/robots.txt" 2>/dev/null > "$D/ds_rtt"; curl $C -sL -r 0-2047 -D "$D/disney_hdr" -o /dev/null $P -A "$U" -H "Accept: text/html,application/xhtml+xml,*/*;q=0.8" -H "Accept-Language: en-US,en;q=0.9" --connect-timeout 4 --max-time 10 -w "__PW_META__:%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}:%%{time_redirect}:%%{url_effective}\n" "https://www.disneyplus.com/" 2>/dev/null > "$D/disney") &
		(curl $C -sL $P -A "$U" -H "Accept-Language: en-US,en;q=0.9" --connect-timeout 4 --max-time 10 -w "\n__PW_META__:%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}:%%{time_redirect}:%%{url_effective}\n" "https://www.youtube.com/premium" 2>/dev/null | grep -oE '"countryCode":"[A-Z]{2}"|"INNERTUBE_CONTEXT_GL":"[A-Z]{2}"|Premium is not available|www\.google\.cn|__PW_META__:[0-9]+:[^[:space:]]+' > "$D/ytb") &
		(curl -s $P -A "$U" --connect-timeout 4 --max-time 8 -w "\n__PW_META__:%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}\n" "https://chatgpt.com/cdn-cgi/trace" 2>/dev/null > "$D/gpt_tr"; curl -s -o /dev/null -w "%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}" $P -A "$U" --connect-timeout 4 --max-time 8 "https://ios.chat.openai.com/public-api/mobile/server_status/v1" 2>/dev/null > "$D/gpt_st") &
		(curl -s $P -A "$U" --connect-timeout 4 --max-time 8 -w "\n__PW_META__:%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}\n" "https://claude.ai/cdn-cgi/trace" 2>/dev/null > "$D/cld_tr"; curl -s -o /dev/null -w "%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}" $P -A "$U" --connect-timeout 4 --max-time 8 "https://api.anthropic.com/v1/models" 2>/dev/null > "$D/cld_st") &
		(curl $C -sL $P -A "$U" -H "Accept-Language: en-US,en;q=0.9" --connect-timeout 4 --max-time 10 -w "\n__PW_META__:%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}:%%{time_redirect}:%%{url_effective}\n" "https://gemini.google.com/app" 2>/dev/null | grep -oE ',2,1,200,"[A-Z]{3}"|WIZ_global_data|unsupported_country|not available in your country|__PW_META__:[0-9]+:[^[:space:]]+' > "$D/gemini") &
		(curl -s $P -A "$U" --connect-timeout 4 --max-time 8 -X POST -w "\n__PW_META__:%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}\n" "https://www.tiktok.com/passport/web/store_region/" 2>/dev/null > "$D/tk_api"; curl -sL -r 0-1023 -o /dev/null $P -A "$U" --connect-timeout 4 --max-time 8 -w "__PW_META__:%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}:%%{time_redirect}:%%{url_effective}\n" "https://www.tiktok.com/" 2>/dev/null > "$D/tk_web") &
		wait
	]==], proxy_flag, ua, util.shellquote(tmp_dir))
	luci.sys.call(sh_cmd)

	local function rf(name) return fs.readfile(tmp_dir .. "/" .. name) or "" end
	local function calc_rtt_ms(pre_s, start_s, redir_s)
		local pre = tonumber(pre_s)
		local st = tonumber(start_s)
		local rd = tonumber(redir_s) or 0
		if not pre or not st or st <= 0 or pre < 0 then return nil end
		local diff = st - pre
		if rd > 0 and diff > rd and (diff - rd) >= 0.001 then
			diff = diff - rd
		end
		if diff <= 0 then diff = st end
		local ms = math.floor(diff * 1000 + 0.5)
		if ms < 1 then ms = 1 end
		if ms > 15000 then return nil end
		return ms
	end
	local function parse_meta_url(blob)
		local c, pre, st, rd, u = blob:match("__PW_META__:(%d+):([%d%.]+):([%d%.]+):([%d%.]+):([^\r\n]*)")
		if c then
			local cn = tonumber(c) or 0
			return cn, u or "", (cn > 0 and calc_rtt_ms(pre, st, rd) or nil)
		end
		local c2, u2 = blob:match("__PW_META__:(%d+):([^\r\n]*)")
		return tonumber(c2) or 0, u2 or "", nil
	end
	local function parse_meta_simple(blob)
		local c, pre, st = blob:match("__PW_META__:(%d+):([%d%.]+):([%d%.]+)")
		if c then
			local cn = tonumber(c) or 0
			return cn, (cn > 0 and calc_rtt_ms(pre, st, 0) or nil)
		end
		local c2 = tonumber(blob:match("__PW_META__:(%d+)")) or 0
		return c2, nil
	end
	local function parse_code_rtt(blob)
		local c, pre, st = blob:match("^%s*(%d+):([%d%.]+):([%d%.]+)")
		if c then
			local cn = tonumber(c) or 0
			return cn, (cn > 0 and calc_rtt_ms(pre, st, 0) or nil)
		end
		local c2 = tonumber(api.trim(blob)) or 0
		return c2, nil
	end

	local items = {}
	local function push_item(it, ms)
		if it.state ~= "failed" and ms and ms > 0 then
			it.ms = ms
		end
		items[#items + 1] = it
	end

	-- 1. Netflix
	local _, nf_edge_ms = parse_code_rtt(rf("nf_rtt"))
	local nf_full = rf("nf_full")
	local nf_orig = rf("nf_orig")
	local nf_fc, nf_fu, nf_fms = parse_meta_url(nf_full)
	local nf_oc, nf_ou, nf_oms = parse_meta_url(nf_orig)
	local nf_ms = nf_edge_ms or nf_fms or nf_oms
	local nf_reg = (nf_fu or ""):match("netflix%.com/([a-z][a-z])[%-/]")
		or (nf_ou or ""):match("netflix%.com/([a-z][a-z])[%-/]")
		or nf_full:match('"id":"([A-Z][A-Z])"')
		or nf_orig:match('"id":"([A-Z][A-Z])"')
		or nf_full:match('"country":"([A-Z][A-Z])"')
		or nf_orig:match('"country":"([A-Z][A-Z])"')
	nf_reg = nf_reg and nf_reg:upper() or ""
	if nf_fc == 200 and not nf_full:find("Not Available", 1, true) then
		push_item({ id = "netflix", name = "Netflix", state = "yes", label = (nf_reg ~= "" and nf_reg or i18n.translate("Unlocked")) }, nf_ms)
	elseif nf_oc == 200 and not nf_orig:find("Not Available", 1, true) then
		local orig_lbl = (nf_reg ~= "") and (nf_reg .. " · " .. i18n.translate("Originals Only")) or i18n.translate("Originals Only")
		push_item({ id = "netflix", name = "Netflix", state = "partial", label = orig_lbl }, nf_ms)
	elseif nf_fc > 0 or nf_oc > 0 then
		push_item({ id = "netflix", name = "Netflix", state = "no", label = i18n.translate("Blocked") }, nf_ms)
	else
		push_item({ id = "netflix", name = "Netflix", state = "failed", label = i18n.translate("Timeout") }, nil)
	end

	-- 2. Disney+
	local _, ds_edge_ms = parse_code_rtt(rf("ds_rtt"))
	local ds_meta = rf("disney")
	local ds_hdr = rf("disney_hdr")
	local ds_c, ds_u, ds_hms = parse_meta_url(ds_meta)
	local ds_ms = ds_edge_ms or ds_hms
	local ds_reg = nil
	for line in ds_hdr:gmatch("[^\r\n]+") do
		local k, v = line:match("^([%w%-_]+):%s*(.-)%s*$")
		if k then
			local kl = k:lower()
			if (kl == "region" or kl == "physical-location" or kl == "x-disney-region") and v:match("^[A-Za-z][A-Za-z]$") then
				ds_reg = v:upper()
			end
		end
	end
	if not ds_reg and ds_u then
		local u_cc = ds_u:match("disneyplus%.com/[a-z][a-z]%-([a-z][a-z])") or ds_u:match("disneyplus%.com/([a-z][a-z])/")
		if u_cc and u_cc ~= "en" and u_cc ~= "zh" and u_cc ~= "ja" and u_cc ~= "ko" then
			ds_reg = u_cc:upper()
		end
	end
	local ds_u_low = tostring(ds_u or ""):lower()
	local ds_hdr_low = ds_hdr:lower()
	local ds_unavail = ds_u_low:find("unavailable", 1, true)
		or ds_u_low:find("not-available", 1, true)
		or ds_u_low:find("preview", 1, true)
		or ds_hdr_low:find("pathname: /unavailable", 1, true)
	if ds_c == 0 then
		push_item({ id = "disney", name = "Disney+", state = "failed", label = i18n.translate("Timeout") }, nil)
	elseif ds_c == 403 or ds_unavail then
		local dlbl = ds_reg and (ds_reg .. " · " .. i18n.translate("Unavailable")) or i18n.translate("Unavailable")
		push_item({ id = "disney", name = "Disney+", state = "no", label = dlbl }, ds_ms)
	elseif ds_c >= 200 and ds_c < 400 then
		push_item({ id = "disney", name = "Disney+", state = "yes", label = ds_reg or i18n.translate("Unlocked") }, ds_ms)
	else
		push_item({ id = "disney", name = "Disney+", state = "no", label = "HTTP " .. tostring(ds_c) }, ds_ms)
	end

	-- 3. YouTube
	local ytb = rf("ytb")
	local yt_c, yt_u, yt_ms = parse_meta_url(ytb)
	local yt_u_low = tostring(yt_u or ""):lower()
	local yt_is_sorry = yt_u_low:find("google.com/sorry", 1, true) ~= nil or yt_u_low:find("/sorry/", 1, true) ~= nil or yt_c == 429
	local ycc_offer = ytb:match('"countryCode":"([A-Z][A-Z])"')
	local ycc_gl = ytb:match('"INNERTUBE_CONTEXT_GL":"([A-Z][A-Z])"')
	local ycc = ycc_offer or ycc_gl
	if yt_c == 0 and not ycc then
		push_item({ id = "youtube", name = "YouTube", state = "failed", label = i18n.translate("Timeout") }, nil)
	elseif yt_is_sorry then
		push_item({
			id = "youtube",
			name = "YouTube",
			state = "partial",
			label = (ycc and (ycc .. " · ") or "") .. i18n.translate("CAPTCHA"),
			tip = i18n.translate("Shared exit IP triggered Google human verification; signed-in browser sessions are usually unaffected."),
		}, yt_ms)
	elseif ytb:find("www.google.cn", 1, true) or ycc == "CN" then
		push_item({ id = "youtube", name = "YouTube", state = "no", label = "CN (" .. i18n.translate("Restricted") .. ")" }, yt_ms)
	elseif not ycc_offer and ytb:find("Premium is not available", 1, true) then
		push_item({ id = "youtube", name = "YouTube", state = "no", label = (ycc and (ycc .. " · ") or "") .. i18n.translate("Unavailable") }, yt_ms)
	elseif ycc then
		push_item({ id = "youtube", name = "YouTube", state = "yes", label = ycc }, yt_ms)
	elseif yt_c >= 200 and yt_c < 400 then
		push_item({ id = "youtube", name = "YouTube", state = "yes", label = i18n.translate("Unlocked") }, yt_ms)
	else
		push_item({ id = "youtube", name = "YouTube", state = "no", label = "HTTP " .. tostring(yt_c) }, yt_ms)
	end

	-- 4. ChatGPT
	local gpt_tr = rf("gpt_tr")
	local gpt_tc, gpt_tms = parse_meta_simple(gpt_tr)
	local gpt_st, gpt_sms = parse_code_rtt(rf("gpt_st"))
	local gpt_ms = gpt_tms or gpt_sms
	local gpt_loc = gpt_tr:match("loc=([A-Z][A-Z])")
	local gpt_blocked = { CN = true, HK = true, MO = true, RU = true, IR = true, KP = true, CU = true, SY = true, BY = true }
	if gpt_loc then
		if gpt_blocked[gpt_loc] or gpt_st == 403 then
			push_item({ id = "chatgpt", name = "ChatGPT", state = "no", label = gpt_loc .. " (" .. i18n.translate("Restricted") .. ")" }, gpt_ms)
		else
			push_item({ id = "chatgpt", name = "ChatGPT", state = "yes", label = gpt_loc }, gpt_ms)
		end
	elseif gpt_tc > 0 or gpt_st > 0 then
		if gpt_st == 403 or gpt_tc == 403 then
			push_item({ id = "chatgpt", name = "ChatGPT", state = "no", label = i18n.translate("Restricted") }, gpt_ms)
		elseif gpt_st == 200 or (gpt_tc >= 200 and gpt_tc < 400) then
			push_item({ id = "chatgpt", name = "ChatGPT", state = "yes", label = i18n.translate("Unlocked") }, gpt_ms)
		else
			push_item({ id = "chatgpt", name = "ChatGPT", state = "no", label = "HTTP " .. tostring(gpt_st > 0 and gpt_st or gpt_tc) }, gpt_ms)
		end
	else
		push_item({ id = "chatgpt", name = "ChatGPT", state = "failed", label = i18n.translate("Timeout") }, nil)
	end

	-- 5. Claude (Anthropic Supported Regions Policy excludes CN, HK, MO, RU, BY, IR, KP, CU, SY, etc.)
	local cld_tr = rf("cld_tr")
	local cld_tc, cld_tms = parse_meta_simple(cld_tr)
	local cld_st, cld_sms = parse_code_rtt(rf("cld_st"))
	local cld_ms = cld_tms or cld_sms
	local cld_loc = cld_tr:match("loc=([A-Z][A-Z])")
	local cld_blocked = {
		CN = true, HK = true, MO = true, RU = true, BY = true, IR = true, KP = true, CU = true, SY = true,
		AF = true, MM = true, VE = true, YE = true, SD = true, SS = true, LY = true, SO = true, CF = true,
		CD = true, ML = true, NI = true, ZW = true,
	}
	if cld_loc then
		if cld_blocked[cld_loc] or cld_st == 403 or cld_tc == 403 then
			push_item({ id = "claude", name = "Claude", state = "no", label = cld_loc .. " (" .. i18n.translate("Restricted") .. ")" }, cld_ms)
		elseif cld_st == 429 or cld_tc == 429 then
			push_item({ id = "claude", name = "Claude", state = "partial", label = cld_loc .. " · " .. i18n.translate("CAPTCHA") }, cld_ms)
		else
			push_item({ id = "claude", name = "Claude", state = "yes", label = cld_loc }, cld_ms)
		end
	elseif cld_tc > 0 or cld_st > 0 then
		if cld_st == 403 or cld_tc == 403 then
			push_item({ id = "claude", name = "Claude", state = "no", label = i18n.translate("Restricted") }, cld_ms)
		elseif cld_st == 401 or cld_st == 200 or (cld_tc >= 200 and cld_tc < 400) then
			push_item({ id = "claude", name = "Claude", state = "yes", label = i18n.translate("Unlocked") }, cld_ms)
		else
			push_item({ id = "claude", name = "Claude", state = "no", label = "HTTP " .. tostring(cld_st > 0 and cld_st or cld_tc) }, cld_ms)
		end
	else
		push_item({ id = "claude", name = "Claude", state = "failed", label = i18n.translate("Timeout") }, nil)
	end

	-- 6. Gemini
	-- Google officially supports Hong Kong (HK) & Macau (MO) on Gemini Web/App
	-- (https://support.google.com/gemini/answer/13575153; only developer AI Studio / API excludes HK).
	local gem = rf("gemini")
	local gem_c, gem_u, gem_ms = parse_meta_url(gem)
	local gem_iso3 = gem:match(',2,1,200,"([A-Z][A-Z][A-Z])"')
	local gem_cc = gem_iso3 and (GEMINI_ISO3_TO_ISO2[gem_iso3] or gem_iso3) or nil
	if not gem_cc and gem_u then
		local gl_q = tostring(gem_u):match("[?&]gl=([A-Za-z][A-Za-z])")
		if gl_q then gem_cc = gl_q:upper() end
	end
	local gem_u_low = tostring(gem_u or ""):lower()
	local gem_is_sorry = gem_u_low:find("google.com/sorry", 1, true) ~= nil or gem_u_low:find("/sorry/", 1, true) ~= nil or gem_c == 429
	local gem_is_unavail = gem_u_low:find("/faq", 1, true) ~= nil
		or gem_u_low:find("unsupported", 1, true) ~= nil
		or gem_u_low:find("support.google.com", 1, true) ~= nil
		or gem:find("unsupported_country", 1, true) ~= nil
		or gem:find("not available in your country", 1, true) ~= nil
	local gem_hard_blocked = { RU = true, BY = true, IR = true, KP = true, CU = true, SY = true }
	if gem_c == 0 then
		push_item({ id = "gemini", name = "Gemini", state = "failed", label = i18n.translate("Timeout") }, nil)
	elseif gem_is_sorry then
		push_item({
			id = "gemini",
			name = "Gemini",
			state = "partial",
			label = (gem_cc and (gem_cc .. " · ") or "") .. i18n.translate("CAPTCHA"),
			tip = i18n.translate("Shared exit IP triggered Google human verification; signed-in browser sessions are usually unaffected."),
		}, gem_ms)
	elseif gem_cc == "CN" and gem_c >= 200 and gem_c < 400 then
		push_item({
			id = "gemini",
			name = "Gemini",
			state = "partial",
			label = "CN · " .. i18n.translate("CN GeoIP"),
			tip = i18n.translate("Exit IP is tagged as Mainland China in Google GeoIP: Gemini works when signed into a supported-region Google Account, while anonymous access is restricted."),
		}, gem_ms)
	elseif gem_c == 403 or gem_c == 451 or gem_is_unavail or (gem_cc and gem_hard_blocked[gem_cc]) then
		local glbl = gem_cc and (gem_cc .. " (" .. i18n.translate("Restricted") .. ")") or i18n.translate("Restricted")
		push_item({ id = "gemini", name = "Gemini", state = "no", label = glbl }, gem_ms)
	elseif gem_c >= 200 and gem_c < 400 then
		push_item({ id = "gemini", name = "Gemini", state = "yes", label = gem_cc or i18n.translate("Unlocked") }, gem_ms)
	else
		push_item({ id = "gemini", name = "Gemini", state = "no", label = "HTTP " .. tostring(gem_c) }, gem_ms)
	end

	-- 7. TikTok
	local tk_api = rf("tk_api")
	local tk_web = rf("tk_web")
	local tk_ac, tk_ams = parse_meta_simple(tk_api)
	local tk_reg = tk_api:match('"store_region"%s*:%s*"([A-Za-z][A-Za-z])"')
	tk_reg = tk_reg and tk_reg:upper() or nil
	local tk_wc, tk_wu, tk_wms = parse_meta_url(tk_web)
	if tk_wc == 0 then
		local c_old, u_old = tk_web:match("^(%d+):(.*)$")
		if c_old then tk_wc, tk_wu = tonumber(c_old) or 0, u_old end
	end
	local tk_ms = tk_ams or tk_wms
	local tk_wu_low = tostring(tk_wu or ""):lower()
	local tk_ban_url = tk_wu_low:find("/notfound", 1, true) ~= nil
	if tk_reg then
		local tk_ban = (tk_reg == "CN" or tk_reg == "HK" or tk_reg == "IN") or tk_ban_url
		push_item({
			id = "tiktok",
			name = "TikTok",
			state = tk_ban and "no" or "yes",
			label = tk_ban and (tk_reg .. " (" .. i18n.translate("Restricted") .. ")") or tk_reg,
		}, tk_ms)
	elseif tk_ac > 0 or tk_wc > 0 then
		if tk_ac == 403 or tk_wc == 403 or tk_ban_url then
			push_item({ id = "tiktok", name = "TikTok", state = "no", label = i18n.translate("Blocked") }, tk_ms)
		elseif tk_wc >= 200 and tk_wc < 400 then
			push_item({ id = "tiktok", name = "TikTok", state = "yes", label = i18n.translate("Unlocked") }, tk_ms)
		else
			push_item({ id = "tiktok", name = "TikTok", state = "no", label = "HTTP " .. tostring(tk_wc > 0 and tk_wc or tk_ac) }, tk_ms)
		end
	else
		push_item({ id = "tiktok", name = "TikTok", state = "failed", label = i18n.translate("Timeout") }, nil)
	end

	luci.sys.call("rm -rf " .. util.shellquote(tmp_dir) .. " 2>/dev/null")
	local has_failed = false
	for _, it in ipairs(items) do
		if it.state == "failed" then has_failed = true; break end
	end
	local now_ts = os.time()
	fs.mkdirr(api.TMP_PATH)
	fs.writefile(cache_path, jsonStringify({ node = cache_sig, ts = now_ts, has_failed = has_failed, items = items }))
	http_write_json({ ok = true, cached = false, ts = now_ts, items = items })
end

-- On-Demand 6-Dimension Parallel Fault Attribution Self-Check (NextBox internal/stall verdict tree adapted for OpenWrt)
function fault_selfcheck()
	local g_enabled = (uci_get("@global[0]", "enabled") == "1")
	if not g_enabled then
		http_write_json({
			ok = true,
			verdict = "stopped",
			headline = i18n.translate("PassWall Main Switch Is Off"),
			advice = i18n.translate("Enable PassWall on 'Overview & Basic' before running live fault attribution."),
			checks = {},
		})
		return
	end

	local g_node = api.get_cache_var("ACL_GLOBAL_node") or uci_get("@global[0]", "node") or ""
	local simple_util = require "luci.passwall.util_simple_shunt"
	local nsec = (g_node ~= "" and uci_get(g_node)) or {}
	local target_nid = g_node
	if nsec.protocol == "_shunt" then
		target_nid = simple_util.get_effective_default_node(nsec) or ""
	end
	local tsec = (target_nid ~= "" and not target_nid:find("^_") and uci_get(target_nid)) or nil
	local node_addr = tsec and (tsec.address or "") or ""
	local node_port = tsec and tonumber(tsec.port or tostring(tsec.hysteria2_hop or ""):match("^(%d+)")) or nil

	local core_alive = (luci.sys.call("busybox pgrep -af '%s/bin/' 2>/dev/null | grep 'default' | grep -q 'global'" % api.TMP_PATH) == 0)
	local dns_port = tonumber(api.get_cache_var("DNS_COOP_ACTIVE_PORT") or api.get_cache_var("ACL_default_dns_port") or "53") or 53
	local g_socks = api.get_cache_var("GLOBAL_SOCKS_server") or ""
	local proxy_engine = uci_get("@global_forwarding[0]", "proxy_engine") or "standard"
	local use_tables = api.get_cache_var("USE_TABLES") or (fs.access("/sbin/fw4") and "nftables" or "iptables")

	local tmp_dir = "/tmp/pw_fc_" .. api.gen_random_char(6)
	fs.mkdirr(tmp_dir)
	local ns_target = (dns_port == 53) and "127.0.0.1" or ("127.0.0.1:" .. tostring(dns_port))
	local socks_cmd = (g_socks ~= "")
		and ("curl -s -o /dev/null -w '%{http_code}' -x " .. util.shellquote("socks5h://" .. g_socks) .. " --connect-timeout 3 --max-time 4 'https://www.google.com/generate_204' 2>/dev/null")
		or "printf 'skip'"
	local node_cmd = "printf 'skip'"
	if node_addr ~= "" and node_port then
		if luci.sys.exec("command -v tcping 2>/dev/null") ~= "" then
			node_cmd = string.format("tcping -q -c 1 -i 1 -t 2 -p %d %s >/dev/null 2>&1 && printf 'ok' || printf 'udp_or_down'", node_port, util.shellquote(node_addr))
		else
			node_cmd = string.format("ping -c 1 -W 2 %s >/dev/null 2>&1 && printf 'ok' || printf 'icmp_blocked'", util.shellquote(node_addr))
		end
	end

	local sh = string.format([==[
		D=%s
		(curl -s -o /dev/null -w "%%{http_code}" --noproxy "*" --connect-timeout 2 --max-time 3 "https://connectivitycheck.platform.hicloud.com/generate_204" 2>/dev/null > "$D/wan") &
		(timeout 3 nslookup www.baidu.com %s 2>/dev/null | grep -qE '([0-9]{1,3}\.){3}[0-9]{1,3}' && printf "ok" > "$D/dns" || printf "fail" > "$D/dns") &
		(%s > "$D/socks") &
		(%s > "$D/node") &
		wait
	]==], util.shellquote(tmp_dir), util.shellquote(ns_target), socks_cmd, node_cmd)
	luci.sys.call(sh)

	local wan_c = tonumber(api.trim(fs.readfile(tmp_dir .. "/wan") or "")) or 0
	local dns_s = api.trim(fs.readfile(tmp_dir .. "/dns") or "")
	local socks_c = api.trim(fs.readfile(tmp_dir .. "/socks") or "")
	local node_s = api.trim(fs.readfile(tmp_dir .. "/node") or "")
	luci.sys.call("rm -rf " .. util.shellquote(tmp_dir) .. " 2>/dev/null")

	local wan_ok = (wan_c >= 200 and wan_c < 500)
	local dns_ok = (dns_s == "ok")
	local socks_num = tonumber(socks_c) or 0
	local socks_ok = (socks_c == "skip") or (socks_num >= 200 and socks_num < 500)

	local fw_ok = true
	local fw_detail = use_tables
	if use_tables == "nftables" then
		fw_ok = (luci.sys.call("nft list table inet passwall >/dev/null 2>&1") == 0)
	else
		fw_ok = (luci.sys.call("iptables -t nat -L PSW >/dev/null 2>&1 || iptables -t mangle -L PSW >/dev/null 2>&1") == 0)
	end
	if fw_ok and (proxy_engine == "tun_hybrid" or proxy_engine == "tun_full") then
		local tun_up = (luci.sys.call("ip link show psw-tun >/dev/null 2>&1") == 0)
		if not tun_up then
			fw_ok = false
			fw_detail = "psw-tun missing"
		else
			fw_detail = use_tables .. " + psw-tun"
		end
	end

	local has_sfe = fs.access("/sys/module/shortcut_fe") or fs.access("/sys/module/shortcut_fe_cm") or fs.access("/sys/module/fast_classifier")
	local has_ecm = fs.access("/sys/module/ecm")
	local fw4_offload = (luci.sys.exec("uci -q get firewall.@defaults[0].flow_offloading 2>/dev/null"):find("1") ~= nil)
	local accel_warn = nil
	if fw_ok then
		if (has_sfe or has_ecm) and proxy_engine == "standard" then
			accel_warn = has_sfe and "SFE" or "NSS-ECM"
			fw_detail = fw_detail .. " (! " .. accel_warn .. ")"
		elseif fw4_offload and use_tables == "nftables" then
			fw_detail = fw_detail .. " (FlowBypass)"
		end
	end

	local checks = {
		{ id = "wan", label = i18n.translate("WAN Direct Internet"), state = wan_ok and "ok" or "err", detail = wan_ok and ("HTTP " .. wan_c) or i18n.translate("Unreachable") },
		{ id = "core", label = i18n.translate("Proxy Core Process"), state = core_alive and "ok" or "err", detail = core_alive and i18n.translate("Running") or i18n.translate("Stopped") },
		{ id = "dns", label = i18n.translate("Local Shunt DNS"), state = dns_ok and "ok" or "err", detail = "127.0.0.1:" .. tostring(dns_port) },
		{ id = "fw", label = i18n.translate("Transparent Firewall / TUN"), state = (not fw_ok) and "err" or (accel_warn and "warn" or "ok"), detail = fw_detail },
		{ id = "node", label = i18n.translate("Node Server Reachability"), state = (node_s == "ok") and "ok" or ((node_s == "skip") and "warn" or "warn"), detail = (node_s == "ok") and i18n.translate("Reachable") or ((node_s == "skip") and i18n.translate("Dynamic Pool") or i18n.translate("UDP/Filtered")) },
		{ id = "proxy", label = i18n.translate("End-to-End Overseas Proxy"), state = (socks_c == "skip") and "warn" or (socks_ok and "ok" or "err"), detail = (socks_c == "skip") and "-" or (socks_ok and ("HTTP " .. socks_num) or i18n.translate("Timeout")) },
	}

	local verdict, headline, advice
	if not wan_ok then
		verdict = "net"
		headline = i18n.translate("Upstream WAN / Broadband Disconnected")
		advice = i18n.translate("Router direct internet test failed. Check PPPoE/WAN gateway, optical modem, or upstream router connectivity first.")
	elseif not core_alive then
		local ft = detect_runtime_fault()
		verdict = "core"
		headline = ft and ("[" .. ft.code .. "] " .. ft.title) or i18n.translate("Proxy Core Is Not Running")
		advice = ft and ft.advice or i18n.translate("Check Core logs or restart PassWall.")
	elseif not dns_ok then
		verdict = "dns"
		headline = i18n.translate("Local Shunt DNS Failed to Answer")
		advice = i18n.translate("Check 'Advanced DNS' settings, ChinaDNS-NG / Dnsmasq status, or External DNS Co-op port conflicts.")
	elseif not socks_ok then
		verdict = "node"
		headline = i18n.translate("Current Outbound Node Cannot Reach Overseas Targets")
		advice = i18n.translate("WAN and Core are alive, but traffic through the current node timed out. Switch nodes via Quick Switch or run subscription update.")
	elseif not fw_ok then
		verdict = "tun"
		headline = i18n.translate("Local Proxy Works, But Transparent Firewall / TUN Table Is Incomplete")
		advice = i18n.translate("Click 'Restart Service' to rebuild firewall / psw-tun rules, or check kmod-tun / TProxy modules.")
	elseif accel_warn then
		verdict = "warn"
		headline = "[PW-ACCEL-001] " .. i18n.translate("Third-Party Kernel Accelerator Detected Alongside Standard TProxy")
		advice = i18n.translate("Basic connectivity is up, but SFE / NSS-ECM hooks below fw4 can hijack long-lived UDP/TProxy conntracks. If games or voice calls drop intermittently, switch Transparent Proxy Engine to 'TUN Hybrid' in Forwarding Settings.")
	else
		verdict = "healthy"
		headline = i18n.translate("All 6 Data-Plane & Control-Plane Checks Passed")
		advice = i18n.translate("WAN, Core, DNS, Transparent Firewall, and Overseas Outbound are working normally. If only one specific website fails, test that domain above and pin its rule.")
	end

	http_write_json({
		ok = true,
		verdict = verdict,
		headline = headline,
		advice = advice,
		checks = checks,
	})
end


-- =============================================================================
-- P0-1: Unified Smart Omnibox Import (Subscription URL / One-Click Protocol /
--       Share URIs / Base64 / Clash YAML / Sing-Box JSON)
-- =============================================================================
function smart_import()
	local mode = api.trim(http.formvalue("mode") or "preview")
	local text = api.trim((http.formvalue("content") or ""):gsub("^\239\187\191", ""))
	local group = api.trim(http.formvalue("group") or "default")
	local custom_name = api.trim(http.formvalue("remark") or "")

	if text == "" then
		http_write_json({ ok = false, kind = "none", message = i18n.translate("Paste a subscription URL, node share links, or Clash / Sing-Box config first.") })
		return
	end

	-- Load clash_subconverter helpers in an isolated environment
	local csc_env = setmetatable({}, { __index = _G })
	local fn_csc = loadfile("/usr/share/passwall/clash_subconverter.lua")
	if fn_csc then
		setfenv(fn_csc, csc_env)
		pcall(fn_csc)
	end

	-- 1. Single-line Subscription URL or One-Click Protocol URL (clash://, sing-box://, mihomo://, hiddify://, sub://)
	if not text:find("[\r\n]") and csc_env.unwrap_import_url then
		local uw = csc_env.unwrap_import_url(text)
		if uw and uw.url then
			local likely_http_proxy = (uw.url:match("^https?://[^/]+@[^/:]+:%d+/?$") ~= nil)
			if mode == "preview" then
				http_write_json({
					ok = true,
					kind = "subscription",
					url = uw.url,
					name = (custom_name ~= "") and custom_name or uw.name,
					named = uw.named,
					unwrapped = uw.unwrapped,
					likely_proxy = likely_http_proxy,
				})
				return
			elseif mode == "apply" then
				local final_remark = (custom_name ~= "") and custom_name or (uw.name ~= "" and uw.name or "Subscription")
				-- Ensure unique subscription remark
				local existing_sid = nil
				local remark_taken = {}
				uci:foreach(c_config, "subscribe_list", function(s)
					if s.url == uw.url then existing_sid = s[".name"] end
					if s.remark and s.remark ~= "" then remark_taken[s.remark:lower()] = true end
				end)
				local sid = existing_sid
				if not sid then
					if remark_taken[final_remark:lower()] then
						local idx = 2
						while remark_taken[(final_remark .. "_" .. idx):lower()] do idx = idx + 1 end
						final_remark = final_remark .. "_" .. idx
					end
					sid = uci:add(c_config, "subscribe_list")
					uci_set(sid, "remark", final_remark)
					uci_set(sid, "url", uw.url)
					uci_set(sid, "sub_auto_dns", "1")
					uci_save()
				else
					final_remark = uci_get(sid, "remark") or final_remark
				end
				http_write_json({
					ok = true,
					kind = "subscription",
					sub_id = sid,
					remark = final_remark,
					existed = (existing_sid ~= nil),
				})
				return
			end
		end
	end

	-- 2. Otherwise try parsing as Clash YAML, Sing-Box JSON, Base64 share list, or multi-line share URIs
	local format_label = "URI"
	local converted_links = ""
	local skipped = {}

	if text:sub(1, 1) == "{" then
		format_label = "Sing-Box JSON"
	elseif text:find("proxies:%s*[\r\n]") or text:find("^proxies:") or text:find("proxy%-providers:") then
		format_label = "Clash YAML"
	end

	if csc_env.parseClashNode and (format_label ~= "URI") then
		local function preview_fetch_prov(p_url)
			if mode == "preview" then return nil, "preview_deferred" end
			local p_tmp = "/tmp/pw_imp_prov_" .. api.gen_random_char(6)
			local rc = api.curl_auto(p_url, p_tmp, { "-skfL", "--connect-timeout 4", "--max-time 10" })
			local body = (rc == 0 and fs.access(p_tmp)) and fs.readfile(p_tmp) or nil
			api.remove(p_tmp)
			return body, (not body) and "fetch_failed" or nil
		end
		local c_out, _, c_skip = csc_env.parseClashNode(text, group, false, preview_fetch_prov)
		if c_out and c_out ~= "" and c_out ~= text then
			converted_links = c_out
		end
		skipped = c_skip or {}
	end

	-- Count proxy-providers in YAML preview mode when external fetch is deferred
	local provider_cnt = 0
	if format_label == "Clash YAML" then
		for _ in text:gmatch("[\r\n]%s+url:%s*['\"]?https?://") do
			provider_cnt = provider_cnt + 1
		end
	end

	if converted_links == "" then
		local candidate = text
		if not candidate:find("://") then
			local ok_b, dec = pcall(api.base64Decode, candidate)
			if ok_b and dec and dec:find("://") then
				candidate = dec
				format_label = "Base64 URI"
			end
		end
		local uri_lines = {}
		for ln in candidate:gmatch("[^\r\n]+") do
			local cl = api.trim(ln)
			if cl:match("^[%w%+%-]+://.+") then
				uri_lines[#uri_lines + 1] = cl
			end
		end
		if #uri_lines > 0 then
			converted_links = table.concat(uri_lines, "\n")
		end
	end

	local link_count = 0
	local sample_names = {}
	for ln in tostring(converted_links):gmatch("[^\r\n]+") do
		if api.trim(ln) ~= "" then
			link_count = link_count + 1
			if #sample_names < 5 then
				local nm = api.UrlDecode(ln:match("#(.*)$") or "")
				if nm == "" and ln:lower():find("^vmess://") then
					local ok_v, vj = pcall(jsonParse, api.base64Decode(ln:sub(9)) or "")
					if ok_v and type(vj) == "table" and vj.ps then nm = tostring(vj.ps) end
				end
				sample_names[#sample_names + 1] = (nm ~= "") and nm or (ln:match("^([%w%+%-]+)://") or "node")
			end
		end
	end

	if link_count == 0 and provider_cnt == 0 then
		http_write_json({
			ok = false,
			kind = "none",
			message = i18n.translate("No recognizable subscription URL, proxy share links, Clash YAML, or Sing-Box outbounds found."),
		})
		return
	end

	if mode == "preview" then
		http_write_json({
			ok = true,
			kind = "nodes",
			format = format_label,
			count = link_count,
			provider_count = provider_cnt,
			skipped_count = #skipped,
			samples = sample_names,
		})
		return
	end

	-- Apply batch node import via subscribe.lua add <group>
	if group == "" then group = "default" end
	fs.writefile("/tmp/links.conf", (format_label == "Clash YAML" and provider_cnt > 0) and text or converted_links)
	local rc = luci.sys.call("lua /usr/share/" .. appname .. "/subscribe.lua add " .. util.shellquote(group) .. " >/dev/null 2>&1")
	api.remove("/tmp/links.conf")
	http_write_json({
		ok = (rc == 0),
		kind = "nodes",
		format = format_label,
		count = link_count,
		group = group,
	})
end

-- =============================================================================
-- P1-6: Chain Proxy Pre-Save End-to-End Live Test (Latency + Landing IP / ASN)
-- =============================================================================
function test_chain_proxy()
	local id = api.trim(http.formvalue("id") or "")
	local draft_raw = http.formvalue("draft") or ""
	local node_tbl = {}
	if id ~= "" and id:match("^[%w_%-]+$") and uci_get(id) then
		for k, v in pairs(uci_get(id)) do node_tbl[k] = v end
	end
	if draft_raw ~= "" then
		local ok_d, draft = pcall(jsonParse, draft_raw)
		if ok_d and type(draft) == "table" then
			for k, v in pairs(draft) do
				if type(k) == "string" and not k:find("^%.") then
					node_tbl[k] = (v == "") and nil or v
				end
			end
		end
	end
	node_tbl[".name"] = (id ~= "") and id or "draft_node"
	node_tbl[".type"] = "nodes"

	local core_type = tostring(node_tbl.type or "sing-box")
	if core_type ~= "sing-box" and core_type ~= "Xray" then
		http_write_json({ ok = false, message = i18n.translate("Pre-save live chain testing supports Sing-Box and Xray nodes.") })
		return
	end

	-- Validate chain references if enabled
	local cp = tostring(node_tbl.chain_proxy or "")
	local hop_node = nil
	local chain_desc = node_tbl.remarks or node_tbl.address or node_tbl[".name"]
	if cp == "1" then
		local pre_id = api.trim(tostring(node_tbl.preproxy_node or ""))
		if pre_id == "" or pre_id == "nil" then
			http_write_json({ ok = false, message = i18n.translate("Select a Preproxy Node first.") })
			return
		end
		if pre_id == node_tbl[".name"] then
			http_write_json({ ok = false, message = i18n.translate("Preproxy Node cannot point to itself.") })
			return
		end
		hop_node = uci_get(pre_id)
		if not hop_node then
			http_write_json({ ok = false, message = i18n.translate("Referenced Preproxy Node no longer exists (deleted by subscription update).") })
			return
		end
		chain_desc = (hop_node.remarks or pre_id) .. " → " .. chain_desc
	elseif cp == "2" then
		local to_id = api.trim(tostring(node_tbl.to_node or ""))
		if to_id == "" or to_id == "nil" then
			http_write_json({ ok = false, message = i18n.translate("Select a Landing Node first.") })
			return
		end
		if to_id == node_tbl[".name"] then
			http_write_json({ ok = false, message = i18n.translate("Landing Node cannot point to itself.") })
			return
		end
		hop_node = uci_get(to_id)
		if not hop_node then
			http_write_json({ ok = false, message = i18n.translate("Referenced Landing Node no longer exists (deleted by subscription update).") })
			return
		end
		chain_desc = chain_desc .. " → " .. (hop_node.remarks or to_id)
	end

	-- Allocate ephemeral local SOCKS port
	local tmp_port = tonumber(api.trim(luci.sys.exec('. /usr/share/passwall/utils.sh; get_new_port 49520 tcp 2>/dev/null') or "")) or (49520 + (os.time() % 300))
	local test_id = "chain_probe_" .. api.gen_random_char(6)
	fs.mkdirr("/tmp/etc/passwall_tmp")
	local cfg_file = "/tmp/etc/passwall_tmp/" .. test_id .. ".json"
	local bin_path = api.finded_com(core_type == "Xray" and "xray" or "sing-box")
	if not bin_path or bin_path == "" then
		http_write_json({ ok = false, message = core_type .. " binary not found." })
		return
	end

	local ok_gen, cfg_json = pcall(function()
		if core_type == "sing-box" then
			local util_sb = require "luci.passwall.util_sing-box"
			local outbounds, endpoints = {}, {}
			local main_tag = "target_out"
			local function push_sb_ob(ntbl, tag_name, detour_tag)
				local c_copy = {}
				for k, v in pairs(ntbl) do c_copy[k] = v end
				c_copy.chain_proxy = nil
				c_copy.preproxy_node = nil
				c_copy.to_node = nil
				local ob = util_sb.gen_outbound(nil, c_copy, tag_name, nil, true)
				if not ob then error(i18n.translate("Incomplete node parameters for outbound generation.")) end
				for k, _ in pairs(ob) do
					if type(k) == "string" and k:sub(1, 1) == "_" then ob[k] = nil end
				end
				if detour_tag then ob.detour = detour_tag end
				if ob.type == "wireguard" then
					endpoints[#endpoints + 1] = {
						type = "wireguard",
						tag = ob.tag,
						mtu = ob.mtu,
						address = ob.local_address,
						private_key = ob.private_key,
						detour = ob.detour,
						domain_resolver = (not api.is_ip(ob.server or "")) and "dns_direct" or nil,
						peers = {{
							address = ob.server,
							port = ob.server_port,
							public_key = ob.peer_public_key,
							pre_shared_key = ob.pre_shared_key,
							allowed_ips = { "0.0.0.0/0", "::/0" },
							persistent_keepalive_interval = ob.persistent_keepalive_interval,
							reserved = ob.reserved,
						}},
					}
				else
					if ob.server and not api.is_ip(ob.server) and not ob.detour then
						ob.domain_resolver = "dns_direct"
					end
					outbounds[#outbounds + 1] = ob
				end
			end

			if cp == "1" and hop_node then
				push_sb_ob(hop_node, "hop_pre", nil)
				push_sb_ob(node_tbl, main_tag, "hop_pre")
			elseif cp == "2" and hop_node then
				push_sb_ob(node_tbl, "hop_entry", nil)
				push_sb_ob(hop_node, main_tag, "hop_entry")
			else
				push_sb_ob(node_tbl, main_tag, nil)
			end
			outbounds[#outbounds + 1] = { type = "direct", tag = "direct" }

			local dir_dns = (uci_get("@global[0]", "direct_dns") or "223.5.5.5"):match("^([^:%s,]+)") or "223.5.5.5"
			local full_cfg = {
				log = { level = "error" },
				dns = {
					servers = {
						{ tag = "dns_direct", type = "udp", server = dir_dns, server_port = 53 },
					},
					final = "dns_direct",
				},
				inbounds = {
					{ type = "mixed", tag = "in_socks", listen = "127.0.0.1", listen_port = tmp_port },
				},
				outbounds = outbounds,
				endpoints = (#endpoints > 0) and endpoints or nil,
				route = { final = main_tag },
			}
			return jsonStringify(full_cfg)
		else
			local util_xr = require "luci.passwall.util_xray"
			local outbounds = {}
			local main_tag = "target_out"
			local function push_xr_ob(ntbl, tag_name, dialer_tag)
				local c_copy = {}
				for k, v in pairs(ntbl) do c_copy[k] = v end
				c_copy.chain_proxy = nil
				c_copy.preproxy_node = nil
				c_copy.to_node = nil
				local ob = util_xr.gen_outbound(nil, c_copy, tag_name, dialer_tag and { proxy = "1", tag = dialer_tag } or nil, true)
				if not ob then error(i18n.translate("Incomplete node parameters for outbound generation.")) end
				if dialer_tag then
					ob.streamSettings = ob.streamSettings or {}
					ob.streamSettings.sockopt = ob.streamSettings.sockopt or {}
					ob.streamSettings.sockopt.dialerProxy = dialer_tag
				end
				outbounds[#outbounds + 1] = ob
			end

			if cp == "1" and hop_node then
				push_xr_ob(hop_node, "hop_pre", nil)
				push_xr_ob(node_tbl, main_tag, "hop_pre")
			elseif cp == "2" and hop_node then
				push_xr_ob(node_tbl, "hop_entry", nil)
				push_xr_ob(hop_node, main_tag, "hop_entry")
			else
				push_xr_ob(node_tbl, main_tag, nil)
			end
			outbounds[#outbounds + 1] = { protocol = "freedom", tag = "direct" }
			local full_cfg = {
				log = { loglevel = "error" },
				inbounds = {
					{ protocol = "socks", tag = "in_socks", listen = "127.0.0.1", port = tmp_port, settings = { udp = true } },
				},
				outbounds = outbounds,
				routing = {
					rules = {
						{ type = "field", inboundTag = { "in_socks" }, outboundTag = main_tag },
					},
				},
			}
			return jsonStringify(full_cfg)
		end
	end)

	if not ok_gen or not cfg_json or cfg_json == "" then
		http_write_json({ ok = false, message = tostring(cfg_json or "Config generation failed") })
		return
	end

	fs.writefile(cfg_file, cfg_json)
	local run_arg = (core_type == "Xray") and ("run -c " .. util.shellquote(cfg_file)) or ("run -c " .. util.shellquote(cfg_file))
	luci.sys.call(string.format("(%s %s) </dev/null >/dev/null 2>&1 &", util.shellquote(bin_path), run_arg))

	-- Wait up to 2.4s for ephemeral SOCKS port to listen
	local ready = false
	for _ = 1, 12 do
		local listening = tonumber(api.trim(luci.sys.exec('. /usr/share/passwall/utils.sh; check_port_exists ' .. tostring(tmp_port) .. ' tcp 2>/dev/null') or "")) or 0
		if listening > 0 then
			ready = true
			break
		end
		luci.sys.call("sleep 0.2 2>/dev/null || sleep 1")
	end

	local probe_url = api.get_probe_url()
	local rtt_ms, http_code, exit_ip, country, isp = nil, 0, "", "", ""
	if ready then
		local socks_u = util.shellquote("socks5h://127.0.0.1:" .. tostring(tmp_port))
		local t_out = luci.sys.exec('/usr/bin/curl --connect-timeout 4 --max-time 7 -o /dev/null -I -sk -A "Mozilla/5.0" -w "%{http_code}:%{time_pretransfer}:%{time_starttransfer}" -x ' .. socks_u .. ' ' .. util.shellquote(probe_url) .. ' 2>/dev/null') or ""
		local c_s, pre_s, st_s = t_out:match("^%s*(%d+):([%d%.]+):([%d%.]+)%s*$")
		http_code = tonumber(c_s) or 0
		local pre, st = tonumber(pre_s), tonumber(st_s)
		if http_code >= 200 and http_code < 600 and pre and st and st >= pre then
			rtt_ms = math.max(1, math.floor((st - pre) * 1000 + 0.5))
		end

		if rtt_ms then
			local geo_raw = luci.sys.exec('/usr/bin/curl --connect-timeout 3 --max-time 5 -skL -A "Mozilla/5.0" -x ' .. socks_u .. ' "http://ip-api.com/json/?fields=status,query,countryCode,country,isp,as" 2>/dev/null') or ""
			local ok_g, g = pcall(jsonParse, geo_raw)
			if ok_g and type(g) == "table" and g.status == "success" then
				exit_ip = tostring(g.query or "")
				country = tostring(g.countryCode or g.country or "")
				isp = tostring(g.isp or g.as or ""):gsub("^AS%d+%s+", "")
			else
				local w_raw = luci.sys.exec('/usr/bin/curl --connect-timeout 3 --max-time 5 -skL -A "Mozilla/5.0" -x ' .. socks_u .. ' "https://ipwho.is/" 2>/dev/null') or ""
				local ok_w, w = pcall(jsonParse, w_raw)
				if ok_w and type(w) == "table" and w.success ~= false then
					exit_ip = tostring(w.ip or "")
					country = tostring(w.country_code or w.country or "")
					isp = tostring((w.connection and (w.connection.isp or w.connection.org)) or "")
				end
			end
		end
	end

	-- Cleanup ephemeral core process & config file unconditionally
	luci.sys.call("busybox pgrep -af " .. util.shellquote(test_id) .. " | awk '{print $1}' | xargs -r kill -9 >/dev/null 2>&1")
	api.remove(cfg_file)

	if not ready then
		http_write_json({ ok = false, chain = chain_desc, message = i18n.translate("Temporary core failed to start; check TLS / protocol / port fields.") })
		return
	end
	if not rtt_ms then
		http_write_json({
			ok = false,
			chain = chain_desc,
			http_code = http_code,
			message = (http_code > 0) and ("HTTP " .. tostring(http_code)) or i18n.translate("Handshake timed out through this chain."),
		})
		return
	end

	http_write_json({
		ok = true,
		chain = chain_desc,
		rtt_ms = rtt_ms,
		ip = exit_ip,
		country = country,
		isp = isp,
	})
end

-- =============================================================================
-- P2-10: One-Click Add Unexempted Virtual Overlay Subnet to Direct Bypass List
-- =============================================================================
function add_overlay_direct()
	local cidr = api.trim(http.formvalue("cidr") or "")
	local ip, mask = cidr:match("^([%d%.]+)/(%d+)$")
	local mnum = tonumber(mask)
	if not ip or not api.datatypes.ip4addr(ip) or not mnum or mnum < 8 or mnum > 32 then
		http_write_json({ ok = false, message = i18n.translate("Invalid IPv4 CIDR subnet.") })
		return
	end
	local lan_file = "/etc/passwall/rules/lanlist_ipv4"
	if not fs.access(lan_file) and fs.access("/usr/share/passwall/rules/lanlist_ipv4") then
		fs.mkdirr("/etc/passwall/rules")
		luci.sys.call("cp -f /usr/share/passwall/rules/lanlist_ipv4 " .. util.shellquote(lan_file))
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
	uci_set("@global[0]", "flush_set", "1")
	uci_save()
	http_write_json({ ok = true, cidr = cidr })
end

-- =============================================================================
-- r444: Subscription 2-in-1 Drawer & Node Quick-Edit Drawer Endpoints
-- =============================================================================
local function rename_subscription_group_refs(old_rmk, new_rmk)
	if not old_rmk or old_rmk == "" or not new_rmk or new_rmk == "" or old_rmk == new_rmk then
		return
	end
	local function rename_encoded_groups(raw)
		if not raw or raw == "" then return nil end
		local gs = ""
		local changed = false
		for g in tostring(raw):gmatch("%S+") do
			if api.UrlDecode(g):lower() == old_rmk:lower() then
				gs = gs .. " " .. api.UrlEncode(new_rmk)
				changed = true
			else
				gs = gs .. " " .. g
			end
		end
		return changed and api.trim(gs) or nil
	end
	uci_foreach("nodes", function(e)
		if e.group and e.group:lower() == old_rmk:lower() then
			uci_set(e[".name"], "group", new_rmk)
		end
		if e.protocol and (e.protocol == "_balancing" or e.protocol == "_urltest") and e.node_group then
			local gs = rename_encoded_groups(e.node_group)
			if gs then uci_set(e[".name"], "node_group", gs) end
		end
	end)
	local fo_ng = rename_encoded_groups(uci_get("@global[0]", "failover_node_group"))
	if fo_ng then uci_set("@global[0]", "failover_node_group", fo_ng) end
	uci_foreach("socks", function(sk)
		local s_ng = rename_encoded_groups(sk.backup_node_group)
		if s_ng then uci_set(sk[".name"], "backup_node_group", s_ng) end
	end)
end

function save_subscribe_quick()
	local id = api.trim(http.formvalue("id") or "")
	local remark = api.trim(http.formvalue("remark") or "")
	local raw_url = api.trim(http.formvalue("url") or "")
	local raw_ua_param = http.formvalue("user_agent")
	local user_agent = raw_ua_param and api.trim(raw_ua_param) or nil
	local week_mode = api.trim(http.formvalue("update_week_mode") or "")
	local time_mode = api.trim(http.formvalue("update_time_mode") or "04:30")
	local iv_mode = api.trim(http.formvalue("update_interval_mode") or "12")
	local sub_auto_dns = (http.formvalue("sub_auto_dns") == "0") and "0" or "1"
	local discard_raw = http.formvalue("filter_discard_list") or ""
	local keep_raw = http.formvalue("filter_keep_list") or ""

	if raw_url == "" then
		http_write_json({ ok = false, message = i18n.translate("Subscribe URL cannot be empty.") })
		return
	end

	-- Auto-unwrap clash:// / sing-box:// / sub:// protocol links
	local csc_env = setmetatable({}, { __index = _G })
	local fn_csc = loadfile("/usr/share/passwall/clash_subconverter.lua")
	if fn_csc then
		setfenv(fn_csc, csc_env)
		pcall(fn_csc)
	end
	if csc_env.unwrap_import_url and not fs.access(raw_url) then
		local uw = csc_env.unwrap_import_url(raw_url)
		if uw and uw.url and uw.url ~= "" then
			raw_url = uw.url
			if remark == "" and uw.name and uw.name ~= "" then
				remark = uw.name
			end
		end
	end

	if not raw_url:lower():find("^https?://") and not fs.access(raw_url) then
		http_write_json({ ok = false, message = i18n.translate("Must be a valid HTTP(S) URL.") })
		return
	end

	if remark == "" then
		remark = raw_url:match("^https?://([^/:?#]+)") or "Subscribe"
	end
	if remark:lower() == "default" then
		http_write_json({ ok = false, message = i18n.translate("This remark already exists, please change a new remark.") })
		return
	end

	local is_new = (id == "" or id == "__new__")
	if not is_new then
		local sec = uci_get(id)
		if not sec or sec[".type"] ~= "subscribe_list" then
			http_write_json({ ok = false, message = i18n.translate("Invalid subscription section.") })
			return
		end
	end

	local dup = false
	uci_foreach("subscribe_list", function(e)
		if e[".name"] ~= id and e.remark and e.remark:lower() == remark:lower() then
			dup = true
			return false
		end
	end)
	if dup then
		http_write_json({ ok = false, message = i18n.translate("This remark already exists, please change a new remark.") })
		return
	end

	local sid = id
	if is_new then
		sid = "sub_" .. api.gen_random_char(6)
		uci:section(c_config, "subscribe_list", sid)
	else
		local old_rmk = uci_get(sid, "remark") or ""
		if old_rmk ~= "" and old_rmk ~= remark then
			rename_subscription_group_refs(old_rmk, remark)
		end
	end

	uci_set(sid, "remark", remark)
	uci_set(sid, "url", raw_url)
	if user_agent ~= nil then
		if user_agent == "" then
			uci:delete(c_config, sid, "user_agent")
		else
			uci_set(sid, "user_agent", user_agent)
		end
	end
	uci_set(sid, "sub_auto_dns", sub_auto_dns)
	if week_mode == "" then
		uci:delete(c_config, sid, "update_week_mode")
	else
		uci_set(sid, "update_week_mode", week_mode)
	end
	if not time_mode:match("^%d%d?:%d%d$") then time_mode = "04:30" end
	uci_set(sid, "update_time_mode", time_mode)
	uci_set(sid, "update_interval_mode", (iv_mode == "3" or iv_mode == "6" or iv_mode == "12") and iv_mode or "12")

	local d_list, k_list = {}, {}
	for ln in tostring(discard_raw):gmatch("[^\r\n]+") do
		local t = api.trim(ln)
		if t ~= "" then d_list[#d_list + 1] = t end
	end
	for ln in tostring(keep_raw):gmatch("[^\r\n]+") do
		local t = api.trim(ln)
		if t ~= "" then k_list[#k_list + 1] = t end
	end
	if #d_list > 0 then uci_set(sid, "filter_discard_list", d_list) else uci:delete(c_config, sid, "filter_discard_list") end
	if #k_list > 0 then uci_set(sid, "filter_keep_list", k_list) else uci:delete(c_config, sid, "filter_keep_list") end

	local fmode = "0"
	if #d_list > 0 and #k_list > 0 then fmode = "4"
	elseif #d_list > 0 then fmode = "1"
	elseif #k_list > 0 then fmode = "2"
	else
		-- Inherit global filter mode when per-subscription lists are empty
		fmode = "5"
	end
	uci_set(sid, "filter_keyword_mode", fmode)
	uci:delete(c_config, sid, "md5")

	local changes_cnt = persist_uci_without_procd_reload()
	luci.sys.call("(/usr/share/passwall/app.sh start_crontab) </dev/null >/dev/null 2>&1 &")
	http_write_json({
		ok = true,
		id = sid,
		remark = remark,
		url = raw_url,
		uci_changes_count = changes_cnt,
	})
end

function delete_subscribe_quick()
	local id = api.trim(http.formvalue("id") or "")
	local del_nodes = (http.formvalue("delete_nodes") == "1")
	local sec = (id ~= "") and uci_get(id) or nil
	if not sec or sec[".type"] ~= "subscribe_list" then
		http_write_json({ ok = false, message = i18n.translate("Invalid subscription section.") })
		return
	end
	local rmk = sec.remark or ""
	uci:delete(c_config, id)
	local removed_nodes = 0
	if del_nodes and rmk ~= "" then
		local to_del_map = {}
		uci_foreach("nodes", function(nd)
			if nd.group and nd.group:lower() == rmk:lower() then
				to_del_map[nd[".name"]] = true
			end
		end)
		if next(to_del_map) then
			removed_nodes = purge_nodes_and_cleanup_refs(to_del_map)
		end
	end
	local changes_cnt = persist_uci_without_procd_reload()
	luci.sys.call("(/usr/share/passwall/app.sh start_crontab) </dev/null >/dev/null 2>&1 &")
	http_write_json({
		ok = true,
		removed_nodes = removed_nodes,
		uci_changes_count = changes_cnt,
	})
end

function save_node_quick()
	local id = api.trim(http.formvalue("id") or "")
	local sec = (id ~= "" and id:match("^[%w_%-]+$")) and uci_get(id) or nil
	if not sec or sec[".type"] ~= "nodes" then
		http_write_json({ ok = false, message = i18n.translate("Node does not exist.") })
		return
	end
	local remarks = api.trim(http.formvalue("remarks") or "")
	if remarks == "" then
		http_write_json({ ok = false, message = i18n.translate("Remark cannot be empty.") })
		return
	end
	local group = api.trim(http.formvalue("group") or "")
	if group:lower() == "default" then group = "" end

	local proto = tostring(sec.protocol or "")
	local is_virtual = (proto:find("^_") ~= nil)
	local old_addr = tostring(sec.address or "")
	local old_port = tostring(sec.port or "")
	local old_cp = tostring(sec.chain_proxy or "")
	local old_pre = tostring(sec.preproxy_node or "")
	local old_to = tostring(sec.to_node or "")

	uci_set(id, "remarks", remarks)
	if group ~= "" then
		uci_set(id, "group", group)
	else
		uci:delete(c_config, id, "group")
	end

	if not is_virtual then
		local addr = api.trim(http.formvalue("address") or "")
		local port = api.trim(http.formvalue("port") or "")
		if addr ~= "" then
			uci_set(id, "address", addr)
		end
		if port ~= "" then
			if not port:match("^%d+$") or tonumber(port) < 1 or tonumber(port) > 65535 then
				http_write_json({ ok = false, message = i18n.translate("Invalid port number.") })
				return
			end
			uci_set(id, "port", port)
		end

		local cp = api.trim(http.formvalue("chain_proxy") or "")
		local pre_id = api.trim(http.formvalue("preproxy_node") or "")
		local to_id = api.trim(http.formvalue("to_node") or "")
		if cp == "1" then
			if pre_id == "" or pre_id == id then
				http_write_json({ ok = false, message = i18n.translate("Select a valid Preproxy Node (cannot point to itself).") })
				return
			end
			uci_set(id, "chain_proxy", "1")
			uci_set(id, "preproxy_node", pre_id)
			uci:delete(c_config, id, "to_node")
		elseif cp == "2" then
			if to_id == "" or to_id == id then
				http_write_json({ ok = false, message = i18n.translate("Select a valid Landing Node (cannot point to itself).") })
				return
			end
			uci_set(id, "chain_proxy", "2")
			uci_set(id, "to_node", to_id)
			uci:delete(c_config, id, "preproxy_node")
		elseif cp == "3" then
			uci_set(id, "chain_proxy", "3")
			uci:delete(c_config, id, "preproxy_node")
			uci:delete(c_config, id, "to_node")
		else
			uci:delete(c_config, id, "chain_proxy")
			uci:delete(c_config, id, "preproxy_node")
			uci:delete(c_config, id, "to_node")
		end
	end

	local new_sec = uci_get(id) or {}
	local conn_changed = (not is_virtual) and (
		tostring(new_sec.address or "") ~= old_addr
		or tostring(new_sec.port or "") ~= old_port
		or tostring(new_sec.chain_proxy or "") ~= old_cp
		or tostring(new_sec.preproxy_node or "") ~= old_pre
		or tostring(new_sec.to_node or "") ~= old_to
	)

	local changes_cnt = persist_uci_without_procd_reload()

	-- Reload active service only when connection parameters actually changed on an active node
	local in_use = false
	if conn_changed and uci_get("@global[0]", "enabled") == "1" then
		local g_nid = uci_get("@global[0]", "node") or ""
		if g_nid == id or api.get_cache_var("ACL_GLOBAL_node") == id or api.get_cache_var("socks_failover") == id then
			in_use = true
		end
		if not in_use and g_nid ~= "" then
			local g_sec = uci_get(g_nid)
			if g_sec and g_sec.protocol == "_shunt" and g_sec.default_node == id then
				in_use = true
			end
		end
		if not in_use then
			uci_foreach("simple_shunt_rule", function(r)
				if r.enabled ~= "0" and r.node == id then in_use = true end
			end)
		end
		if not in_use then
			uci_foreach("nodes", function(n)
				if n.preproxy_node == id or n.to_node == id then in_use = true; return false end
				if type(n.urltest_node) == "table" then
					for _, u in ipairs(n.urltest_node) do
						if u == id then in_use = true; return false end
					end
				end
			end)
		end
	end
	if in_use then
		luci.sys.call("(/etc/init.d/passwall restart) </dev/null >/dev/null 2>&1 &")
	end

	http_write_json({
		ok = true,
		id = id,
		remarks = remarks,
		group = (group ~= "") and group or "default",
		reloading = in_use,
		uci_changes_count = changes_cnt,
	})
end
