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
	entry({"admin", "services", appname, "ip"}, call('check_ip')).leaf = true
	local e
	if api.uci_get_c("@global[0]", "hide_from_luci") ~= "1" then
		e = entry({"admin", "services", appname}, alias("admin", "services", appname, "settings"), _("Pass Wall"), -1)
	else
		e = entry({"admin", "services", appname}, alias("admin", "services", appname, "settings"), nil, -1)
	end
	e.dependent = true
	e.acl_depends = { "luci-app-passwall" }
	--[[ Client ]]
	entry({"admin", "services", appname, "settings"}, cbi(appname .. "/client/global"), _("Basic Settings"), 1).dependent = true
	entry({"admin", "services", appname, "node_list"}, cbi(appname .. "/client/node_list"), _("Node List"), 2).dependent = true
	entry({"admin", "services", appname, "node_subscribe"}, cbi(appname .. "/client/node_subscribe"), _("Node Subscribe"), 3).dependent = true
	if api.is_finded("sing-box") or api.is_finded("xray") then
		entry({"admin", "services", appname, "simple_shunt"}, cbi(appname .. "/client/simple_shunt"), _("Simple Shunt"), 4).dependent = true
	end
	entry({"admin", "services", appname, "other"}, cbi(appname .. "/client/other"), _("Other Settings"), 92).leaf = true
	if api.is_finded("haproxy") then
		entry({"admin", "services", appname, "haproxy"}, cbi(appname .. "/client/haproxy"), _("Load Balancing"), 93).leaf = true
	end
	entry({"admin", "services", appname, "app_update"}, cbi(appname .. "/client/app_update"), _("App Update"), 95).leaf = true
	entry({"admin", "services", appname, "rule"}, cbi(appname .. "/client/rule"), _("Rule Manage"), 96).leaf = true
	entry({"admin", "services", appname, "rule_list"}, cbi(appname .. "/client/rule_list", {autoapply = true}), _("Rule List"), 97).leaf = true
	entry({"admin", "services", appname, "node_subscribe_config"}, cbi(appname .. "/client/node_subscribe_config")).leaf = true
	entry({"admin", "services", appname, "node_config"}, cbi(appname .. "/client/node_config")).leaf = true
	entry({"admin", "services", appname, "shunt_rules"}, cbi(appname .. "/client/shunt_rules")).leaf = true
	entry({"admin", "services", appname, "simple_shunt_rules"}, cbi(appname .. "/client/simple_shunt_rules")).leaf = true
	entry({"admin", "services", appname, "socks_config"}, cbi(appname .. "/client/socks_config")).leaf = true
	entry({"admin", "services", appname, "acl"}, cbi(appname .. "/client/acl"), _("Access control"), 98).leaf = true
	entry({"admin", "services", appname, "acl_config"}, cbi(appname .. "/client/acl_config")).leaf = true
	entry({"admin", "services", appname, "log"}, template(appname .. "/log/log"), _("Runtime Logs"), 999).leaf = true

	--[[ Server ]]
	entry({"admin", "services", appname, "server"}, cbi(appname .. "/server/index"), _("Server-Side"), 99).leaf = true
	entry({"admin", "services", appname, "server_config"}, cbi(appname .. "/server/server_config")).leaf = true
	entry({"admin", "services", appname, "server_user_config"}, cbi(appname .. "/server/user_config")).leaf = true

	--[[ API ]]
	entry({"admin", "services", appname, "server_update_config"}, call("server_update_config")).leaf = true
	entry({"admin", "services", appname, "server_status"}, call("server_status")).leaf = true
	entry({"admin", "services", appname, "server_log"}, call("server_log")).leaf = true
	entry({"admin", "services", appname, "server_get_log"}, call("server_get_log")).leaf = true
	entry({"admin", "services", appname, "server_clear_log"}, call("server_clear_log")).leaf = true
	entry({"admin", "services", appname, "link_add_node"}, call("link_add_node")).leaf = true
	entry({"admin", "services", appname, "socks_autoswitch_add_node"}, call("socks_autoswitch_add_node")).leaf = true
	entry({"admin", "services", appname, "socks_autoswitch_remove_node"}, call("socks_autoswitch_remove_node")).leaf = true
	entry({"admin", "services", appname, "failover_status"}, call("failover_status")).leaf = true
	entry({"admin", "services", appname, "failover_action"}, call("failover_action")).leaf = true
	entry({"admin", "services", appname, "gen_client_config"}, call("gen_client_config")).leaf = true
	entry({"admin", "services", appname, "get_now_use_node"}, call("get_now_use_node")).leaf = true
	entry({"admin", "services", appname, "get_redir_log"}, call("get_redir_log")).leaf = true
	entry({"admin", "services", appname, "get_socks_log"}, call("get_socks_log")).leaf = true
	entry({"admin", "services", appname, "get_chinadns_log"}, call("get_chinadns_log")).leaf = true
	entry({"admin", "services", appname, "get_smartdns_log"}, call("get_smartdns_log")).leaf = true
	entry({"admin", "services", appname, "get_log"}, call("get_log")).leaf = true
	entry({"admin", "services", appname, "clear_log"}, call("clear_log")).leaf = true
	entry({"admin", "services", appname, "index_status"}, call("index_status")).leaf = true
	entry({"admin", "services", appname, "haproxy_status"}, call("haproxy_status")).leaf = true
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
	entry({"admin", "services", appname, "save_node_list_opt"}, call("save_node_list_opt")).leaf = true
	entry({"admin", "services", appname, "update_rules"}, call("update_rules")).leaf = true
	entry({"admin", "services", appname, "rollback_rules"}, call("rollback_rules")).leaf = true
	entry({"admin", "services", appname, "subscribe_del_node"}, call("subscribe_del_node")).leaf = true
	entry({"admin", "services", appname, "subscribe_del_all"}, call("subscribe_del_all")).leaf = true
	entry({"admin", "services", appname, "subscribe_manual"}, call("subscribe_manual")).leaf = true
	entry({"admin", "services", appname, "subscribe_manual_all"}, call("subscribe_manual_all")).leaf = true
	entry({"admin", "services", appname, "flush_set"}, call("flush_set")).leaf = true
	entry({"admin", "services", appname, "get_shunt_rules"}, call("get_shunt_rules")).leaf = true
	entry({"admin", "services", appname, "add_shunt_rule"}, call("add_shunt_rule")).leaf = true
	entry({"admin", "services", appname, "delete_select_shunt_rules"}, call("delete_select_shunt_rules")).leaf = true
	entry({"admin", "services", appname, "init_simple_shunt_presets"}, call("init_simple_shunt_presets")).leaf = true
	entry({"admin", "services", appname, "activate_simple_shunt"}, call("activate_simple_shunt")).leaf = true
	entry({"admin", "services", appname, "quick_toggle"}, call("quick_toggle")).leaf = true
	entry({"admin", "services", appname, "quick_setup"}, call("quick_setup")).leaf = true

	--[[rule_list]]
	entry({"admin", "services", appname, "read_rulelist"}, call("read_rulelist")).leaf = true

	--[[Components update]]
	entry({"admin", "services", appname, "check_" .. appname}, call("app_check")).leaf = true
	entry({"admin", "services", appname, "update_" .. appname}, call("app_update")).leaf = true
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

	--[[geoview]]
	entry({"admin", "services", appname, "geo_view"}, call("geo_view")).leaf = true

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
	api.remove("/tmp/luci-*")
	luci.sys.call("/etc/init.d/rpcd restart >/dev/null")
	http.redirect(api.url())
end

function hide_menu()
	api.sh_uci_set(c_config, "@global[0]", "hide_from_luci", "1", true)
	api.remove("/tmp/luci-*")
	luci.sys.call("/etc/init.d/rpcd restart >/dev/null")
	http.redirect(luci.dispatcher.build_url("admin", "status", "overview"))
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

function socks_autoswitch_add_node()
	local id = http.formvalue("id")
	local key = http.formvalue("key")
	if id and id ~= "" and key and key ~= "" then
		uci_set(id, "enable_autoswitch", "1")
		local new_list = uci_get(id, "autoswitch_backup_node") or {}
		for i = #new_list, 1, -1 do
			if (uci_get(new_list[i], "remarks") or ""):find(key, 1, true) then
				table.remove(new_list, i)
			end
		end
		for k, e in ipairs(api.get_valid_nodes()) do
			if e.node_type == "normal" and e["remark"]:find(key, 1, true) then
				table.insert(new_list, e.id)
			end
		end
		uci_set(id, "autoswitch_backup_node", new_list)
		uci_save()
	end
	http.redirect(api.url("socks_config", id))
end

function socks_autoswitch_remove_node()
	local id = http.formvalue("id")
	local key = http.formvalue("key")
	if id and id ~= "" and key and key ~= "" then
		uci_set(id, "enable_autoswitch", "1")
		local new_list = uci_get(id, "autoswitch_backup_node") or {}
		for i = #new_list, 1, -1 do
			if (uci_get(new_list[i], "remarks") or ""):find(key, 1, true) then
				table.remove(new_list, i)
			end
		end
		uci_set(id, "autoswitch_backup_node", new_list)
		uci_save()
	end
	http.redirect(api.url("socks_config", id))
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
	if node == "socks_failover" then
		node = api.get_cache_var("socks_failover") or api.get_cache_var("FAILOVER_MAIN_NODE")
	end
	if node then
		e["global"] = node
	end
	if api.get_cache_var("FAILOVER_ACTIVE") == "1" then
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
	local fo_mode = uci_get("@global[0]", "failover_mode") or "auto"
	local custom_probe = uci_get("@global[0]", "failover_custom_probe") == "1"
	local interval = tonumber(custom_probe and uci_get("@global[0]", "failover_testing_time") or nil) or 30

	local mode_labels = {
		auto = i18n.translate("All Available Nodes"),
		manual = i18n.translate("Manual List"),
		batch = i18n.translate("Group & Rules"),
	}
	e.mode = fo_mode
	e.mode_label = mode_labels[fo_mode] or mode_labels.auto
	e.enabled = fo_enabled
	e.global_running = api.get_cache_var("ACL_GLOBAL_node") ~= nil
	e.interval = interval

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
	e.main_node_id = main_id
	e.main_node_remark = get_node_short_remark(main_id)

	if (e.running and api.get_cache_var("FAILOVER_TARGET") == "shunt") or target_kind == "shunt" then
		local shunt_id = (e.running and api.get_cache_var("FAILOVER_SHUNT_NODE")) or ref_node
		local shunt_sec = shunt_id and uci_get(shunt_id)
		local shunt_name = shunt_sec and shunt_sec.remarks or ""
		e.target_label = i18n.translate("Shunt Default") .. (shunt_name ~= "" and (" · " .. shunt_name) or "")
	elseif main_id then
		e.target_label = i18n.translate("Global Proxy Node")
	end

	local b_list, valid_map = api.get_failover_backup_nodes_list(main_id)
	e.backup_count = #b_list
	local preview = {}
	for idx = 1, math.min(#b_list, 60) do
		local nid = b_list[idx]
		local item = valid_map[nid]
		preview[#preview + 1] = {
			id = nid,
			remark = (item and item.remark) or get_node_short_remark(nid) or nid,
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
			local t, st = raw:match("^([^|]+)|(.*)$")
			if t then
				e.last_check = t
				e.last_result = st
			end
		end
	else
		if not fo_enabled then
			e.standby_reason = i18n.translate("Failover Disabled")
		elseif not global_enabled then
			e.standby_reason = i18n.translate("Standby · Main Switch Off")
		elseif target_kind == "none" then
			e.standby_reason = i18n.translate("Standby · No Proxy Node Selected")
			e.main_node_hint = i18n.translate("Select a node in Main -> Proxy Node first")
		elseif target_kind == "shunt_no_default" or target_kind == "shunt_unsupported_default" then
			e.standby_reason = i18n.translate("Standby · Shunt Default Is Not a Proxy Node")
			e.main_node_hint = i18n.translate("Set Shunt Default Node to a normal proxy node")
		elseif target_kind == "special" or target_kind == "unsupported" then
			e.standby_reason = i18n.translate("Standby · Current Node Has Built-in Switching")
			e.main_node_hint = i18n.translate("Current node is URLTest / Balancing / Socks")
		elseif #b_list == 0 then
			e.standby_reason = i18n.translate("Standby · No Backup Candidates")
		else
			e.standby_reason = i18n.translate("Pending Apply · Click Save & Apply")
		end
	end

	local log_path = "/tmp/log/passwall.log"
	if fs.access(log_path) then
		local last_line = api.trim(luci.sys.exec("grep -E '故障转移|socks_failover' /tmp/log/passwall.log 2>/dev/null | tail -n 1") or "")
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
			out = luci.sys.exec("grep -E '故障转移|socks_failover' /tmp/log/passwall.log 2>/dev/null | tail -n 80") or ""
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
				luci.sys.call("kill -USR1 " .. pid .. " >/dev/null 2>&1")
			end
		end
		http_write_json({ code = 0 })
		return
	elseif act == "restore" or act == "switch" then
		local target = (act == "restore") and api.get_cache_var("FAILOVER_MAIN_NODE") or http.formvalue("node")
		if target and target ~= "" and uci_get(target) then
			local rmk = uci_get(target, "remarks") or target
			local ntype = uci_get(target, "type") or ""
			local label = (act == "restore") and "手动切回主节点" or "手动切换候选节点"
			local cmd = string.format(
				"( . /usr/share/passwall/utils.sh; echolog %s; NO_REC_PROCESS=1 /usr/share/passwall/app.sh socks_node_switch flag=socks_failover new_node=%s && echolog %s ) </dev/null >/dev/null 2>&1 &",
				util.shellquote("故障转移检测：" .. label .. "【" .. ntype .. "：[" .. rmk .. "]】"),
				util.shellquote(target),
				util.shellquote("故障转移检测：节点切换完毕！")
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
		local global_node = uci_get("@global[0]", "node") or "nil"
		local acl_node = uci_get(id, "node") or "nil"
		local use_global_config = uci_get(id, "use_global_config") == "1"
		local global_enabled = uci_get("@global[0]", "enabled") == "1"
		if (use_global_config or acl_node == global_node) and global_enabled then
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
		local global_node = uci_get("@global[0]", "node") or "nil"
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

function get_smartdns_log()
	local path = api.TMP_PATH .. "/acl/default/smartdns.log"
	if fs.access(path) then
		http.prepare_content("text/plain; charset=utf-8")
		http.write(luci.sys.exec("tail -n 5000 " .. util.shellquote(path)))
	else
		http.prepare_content("text/html; charset=utf-8")
		http.write(string.format("<script>alert('%s');window.close();</script>", i18n.translate("Not enabled log")))
	end
end

function get_log()
	-- luci.sys.exec("[ -f /tmp/log/passwall.log ] && sed '1!G;h;$!d' /tmp/log/passwall.log > /tmp/log/passwall_show.log")
	http.write(luci.sys.exec("[ -f '/tmp/log/passwall.log' ] && cat /tmp/log/passwall.log"))
end

function clear_log()
	luci.sys.call("echo '' > /tmp/log/passwall.log")
end

function check_site(host, port)
    local nixio = require "nixio"
    local socket = nixio.socket("inet", "stream")
    socket:setopt("socket", "rcvtimeo", 2)
    socket:setopt("socket", "sndtimeo", 2)
    local ret = socket:connect(host, port)
    socket:close()
    return ret
end

function get_ip_geo_info()
    local result = luci.sys.exec('curl --retry 3 -m 10 -LfsA "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/86.0.4240.183 Safari/537.36" http://ip-api.com/json/')
    local json = require "luci.jsonc"
    local info = json.parse(result or "") or {}
    local cc = (type(info.countryCode) == "string" and info.countryCode ~= "") and info.countryCode or nil
    return {
        flag = cc and string.lower(cc) or "un",
        country = (cc and get_country_name(cc)) or "Unknown",
        ip = info.query or "",
        isp = info.isp or ""
    }
end

function get_country_name(countryCode)
    local country_names = {
        US = "美国", CN = "中国", JP = "日本", GB = "英国", DE = "德国",
        FR = "法国", BR = "巴西", IT = "意大利", RU = "俄罗斯", CA = "加拿大",
        KR = "韩国", ES = "西班牙", AU = "澳大利亚", MX = "墨西哥", ID = "印度尼西亚",
        NL = "荷兰", TR = "土耳其", CH = "瑞士", SA = "沙特阿拉伯", SE = "瑞典",
        PL = "波兰", BE = "比利时", AR = "阿根廷", NO = "挪威", AT = "奥地利",
        TW = "台湾", ZA = "南非", TH = "泰国", DK = "丹麦", MY = "马来西亚",
        PH = "菲律宾", SG = "新加坡", IE = "爱尔兰", HK = "香港", FI = "芬兰",
        CL = "智利", PT = "葡萄牙", GR = "希腊", IL = "以色列", NZ = "新西兰",
        CZ = "捷克", RO = "罗马尼亚", VN = "越南", UA = "乌克兰", HU = "匈牙利",
        AE = "阿联酋", CO = "哥伦比亚", IN = "印度", EG = "埃及", PE = "秘鲁", TW = "台湾"
    }
    return country_names[countryCode]
end

function check_ip()
    local e = {}
    local port = 80
    local geo_info = get_ip_geo_info(ip)
    e.ip = geo_info.ip
    e.flag = geo_info.flag
    e.country = geo_info.country
    e.isp = geo_info.isp
    e.baidu = check_site('www.baidu.com', port)
    e.taobao = check_site('www.taobao.com', port)
    e.google = check_site('www.google.com', port)
    e.youtube = check_site('www.youtube.com', port)
    luci.http.prepare_content('application/json')
    luci.http.write_json(e)
end

function index_status()
	local e = {}
	local default_acl_on = api.get_cache_var("ENABLED_DEFAULT_ACL") == "1"
	local dns_shunt = (default_acl_on and api.get_cache_var("GLOBAL_DNS_SHUNT")) or uci_get("@global[0]", "dns_shunt") or "dnsmasq"
	if dns_shunt == "smartdns" then
		local config_file = api.TMP_PATH .. "/acl/default/smartdns.conf"
		e.dns_mode_status = luci.sys.call("/bin/busybox top -bn1 | grep -v 'grep' | grep -F %s | grep 'smartdns' >/dev/null" % util.shellquote(config_file)) == 0
	elseif dns_shunt == "chinadns-ng" then
		e.dns_mode_status = luci.sys.call("/bin/busybox top -bn1 | grep -v 'grep' | grep '%s/bin/' | grep 'default' | grep 'chinadns_ng' >/dev/null" % api.TMP_PATH) == 0
	elseif default_acl_on then
		local dnsmasq_pid_file = api.TMP_PATH .. "/acl/default/dnsmasq.pid"
		if fs.access(dnsmasq_pid_file) then
			local dpid = api.trim(fs.readfile(dnsmasq_pid_file) or "")
			e.dns_mode_status = (dpid ~= "" and fs.access("/proc/" .. dpid))
		else
			local g_conf = api.get_cache_var("GLOBAL_DNSMASQ_CONF")
			e.dns_mode_status = (g_conf and fs.access(g_conf) and luci.sys.call("/bin/busybox pgrep dnsmasq >/dev/null 2>&1") == 0) or false
		end
	else
		e.dns_mode_status = false
	end

	e.haproxy_status = "-1"
	if api.is_finded("haproxy") then
		e.haproxy_status = (luci.sys.call("/bin/busybox top -bn1 | grep -v 'grep' | grep '%s/bin/' | grep haproxy >/dev/null" % appname) == 0) and "0" or "1"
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
		e["tcp_status"] = luci.sys.call("/bin/busybox top -bn1 | grep -v 'grep' | grep '%s/bin/' | grep 'default' | grep 'global' >/dev/null" % api.TMP_PATH) == 0
		if has_tproxy == "1" then
			e["udp_status"] = luci.sys.call("/bin/busybox top -bn1 | grep -v -E 'grep|naive' | grep '%s/bin/' | grep 'default' | grep 'global' >/dev/null" % api.TMP_PATH) == 0
		end
	end

	local normal_count = 0
	uci_foreach("nodes", function(n)
		if not (n.protocol and n.protocol:find("^_")) and n.address and n.address ~= "" then
			normal_count = normal_count + 1
		end
	end)
	e.normal_node_count = normal_count
	e.global_enabled = uci_get("@global[0]", "enabled") == "1"
	e.service_running = default_acl_on and (e["tcp_status"] == true)

	local cfg_node = uci_get("@global[0]", "node") or ""
	local run_node = default_acl_on and (api.get_cache_var("ACL_GLOBAL_node") or cfg_node) or cfg_node
	if run_node == "socks_failover" then
		local fo_act = api.get_cache_var("socks_failover") or api.get_cache_var("FAILOVER_MAIN_NODE")
		e.node_label = i18n.translate("Failover") .. " → " .. (get_node_short_remark(fo_act) or fo_act or "")
	elseif run_node ~= "" then
		local nsec = uci_get(run_node)
		e.is_simple_shunt = (nsec and nsec.protocol == "_shunt" and nsec.shunt_mode == "simple") and true or false
		if nsec and nsec.protocol == "_shunt" then
			local s_title = nsec.remarks or i18n.translate("Shunt")
			local eff_def = nsec.default_node
			if default_acl_on and api.get_cache_var("FAILOVER_ACTIVE") == "1" and api.get_cache_var("FAILOVER_SHUNT_NODE") == run_node then
				eff_def = api.get_cache_var("socks_failover") or eff_def
			end
			if (not eff_def or eff_def == "") and nsec.shunt_mode == "simple" then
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
	http_write_json(e)
end

function haproxy_status()
	local e = {}
	e["status"] = luci.sys.call("/bin/busybox top -bn1 | grep -v 'grep' | grep '%s/bin/' | grep haproxy >/dev/null" % appname) == 0
	http_write_json(e)
end

function socks_status()
	local e = {}
	local index = http.formvalue("index")
	local id = http.formvalue("id")
	e.index = index
	e.socks_status = luci.sys.call(string.format("/bin/busybox top -bn1 | grep -v -E 'grep|acl/|acl_' | grep '%s/bin/' | grep '/%s' > /dev/null", appname, id)) == 0
	local use_http = uci_get(id, "http_port") or 0
	e.use_http = 0
	e.http_status = false
	if tonumber(use_http) > 0 then
		e.use_http = 1
		e.http_status = luci.sys.call(string.format("/bin/busybox top -bn1 | grep -v -E 'grep|acl/|acl_' | grep '%s/bin/' | grep '/%s' | grep -E '\\+http|_http' > /dev/null", appname, id)) == 0
	end
	http_write_json(e)
end

function connect_status()
	local e = {}
	e.use_time = ""
	local url = http.formvalue("url")
	if not url or url == "" then
		http_write_json(e)
		return
	end
	local aliyun = string.find(url, "aliyun")
	local chn_list = uci_get("@global[0]", "chn_list") or "direct"
	local gfw_list = uci_get("@global[0]", "use_gfw_list") or "1"
	local proxy_mode = uci_get("@global[0]", "tcp_proxy_mode") or "proxy"
	local localhost_proxy = uci_get("@global[0]", "localhost_proxy") or "1"
	local socks_server = (localhost_proxy == "0") and api.get_cache_var("GLOBAL_SOCKS_server") or ""
	local curl_args = "-A 'Mozilla/5.0' -w '%{http_code}:%{time_pretransfer}:%{time_starttransfer}' " .. util.shellquote(url)
	if socks_server and socks_server ~= "" then
		if (chn_list == "proxy" and gfw_list == "0" and proxy_mode ~= "proxy" and aliyun ~= nil) or (chn_list == "0" and gfw_list == "0" and proxy_mode == "proxy") then
		-- 中国列表+阿里 or 全局
			curl_args = "-x " .. util.shellquote("socks5h://" .. socks_server) .. " " .. curl_args
		elseif aliyun == nil then
		-- 其他代理模式+阿里以外网站
			curl_args = "-x " .. util.shellquote("socks5h://" .. socks_server) .. " " .. curl_args
		end
	end
	local result = luci.sys.exec('curl_result=$(/usr/bin/curl --connect-timeout 3 --max-time 5 -o /dev/null -I -sk ' .. curl_args .. '); [ $? -eq 0 ] && printf "%s" "$curl_result"')
	local code, pretransfer, starttransfer = result:match("^%s*(%d+):([%d%.]+):([%d%.]+)%s*$")
	code, pretransfer, starttransfer = tonumber(code), tonumber(pretransfer), tonumber(starttransfer)
	if code and code > 0 then e.http_code = code end
	-- A completed HTTP response, including 4xx/5xx, confirms homepage connectivity.
	if code and code >= 200 and code < 600 and pretransfer and pretransfer >= 0 and starttransfer and starttransfer > 0 and starttransfer >= pretransfer then
		-- HTTP request latency excludes connection and TLS handshakes.
		e.use_time = string.format("%.2f", (starttransfer - pretransfer) * 1000)
		e.handshake_time = string.format("%.2f", pretransfer * 1000)
		e.ping_type = "curl"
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
				local dns_shunt = uci_get("@global[0]", "dns_shunt")
				local dns_key = (dns_shunt == "smartdns") and "smartdns_dns_mode" or "dns_mode"
				local new_dns_mode = (data_t.type == "Xray") and "xray" or "sing-box"
				if uci_get("@global[0]", dns_key) ~= new_dns_mode then
					uci_set("@global[0]", dns_key, new_dns_mode)
					local cur_dm = uci_get("@global[0]", "v2ray_dns_mode")
					if not cur_dm or cur_dm == "" or (new_dns_mode == "xray" and cur_dm == "http3") then
						uci_set("@global[0]", "v2ray_dns_mode", "doh")
					elseif new_dns_mode == "xray" and (cur_dm == "tls" or cur_dm == "quic") then
						uci_set("@global[0]", "v2ray_dns_mode", "tcp")
					end
					if not uci_get("@global[0]", "remote_dns_doh") then
						uci_set("@global[0]", "remote_dns_doh", "https://1.1.1.1/dns-query")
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

	if api.is_finded("ipt2socks") then
		uci_set(uid, "type", "Socks")
	elseif api.finded_com("sing-box") then
		uci_set(uid, "type", "sing-box")
	elseif api.finded_com("xray") then
		uci_set(uid, "type", "Xray")
	elseif api.is_finded("sslocal") then
		uci_set(uid, "type", "SS-Rust")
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
			if uci_get(section, "shunt_mode") == "simple" then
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
			end
			local node_type = uci_get(section, "type")
			local dns_shunt = uci_get(type, "dns_shunt")
			local dns_key = (dns_shunt == "smartdns") and "smartdns_dns_mode" or "dns_mode"
			local dns_mode = uci_get(type, dns_key)
			local new_dns_mode = (node_type == "Xray") and "xray" or "sing-box"
			if dns_mode ~= new_dns_mode then
				uci_set(type, dns_key, new_dns_mode)
				local cur_dm = uci_get(type, "v2ray_dns_mode")
				if not cur_dm or cur_dm == "" or (new_dns_mode == "xray" and cur_dm == "http3") then
					uci_set(type, "v2ray_dns_mode", "doh")
				elseif new_dns_mode == "xray" and (cur_dm == "tls" or cur_dm == "quic") then
					uci_set(type, "v2ray_dns_mode", "tcp")
				end
				if not uci_get(type, "remote_dns_doh") then
					uci_set(type, "remote_dns_doh", "https://1.1.1.1/dns-query")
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
	http.redirect(api.url("log"))
end

function copy_node()
	local section = http.formvalue("section")
	local sec = section and uci_get(section)
	if not sec then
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

function clear_all_nodes()
	uci_set('@global[0]', "enabled", "0")
	uci_set('@global[0]', "socks_enabled", "0")
	uci_set('@global_haproxy[0]', "balancing_enable", "0")
	uci_del('@global[0]', "node")
	uci_del('@global[0]', "failover_backup_nodes")
	uci_foreach("socks", function(t)
		uci_del(t[".name"])
	end)
	uci_foreach("haproxy_config", function(t)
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
			uci_foreach("shunt_rules", function(sr)
				local r_val = node[sr[".name"]]
				if r_val and not r_val:find("^_") then
					uci_del(node['.name'], sr[".name"])
				end
				uci_del(node['.name'], sr[".name"] .. "_proxy_tag")
			end)
			if node.default_node and not node.default_node:find("^_") then
				if node.shunt_mode == "simple" then
					uci_del(node['.name'], "default_node")
				else
					uci_set(node['.name'], "default_node", "_direct")
				end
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
		uci_del(t[".name"], "chain_proxy")
		uci_del(t[".name"], "preproxy_node")
		uci_del(t[".name"], "to_node")
	end)

	uci_save(true, true)
end

function delete_select_nodes()
	local ids = http.formvalue("ids") or ""
	local redirect = http.formvalue("redirect")
	local ids_t = {}
	string.gsub(ids, '[^' .. "," .. ']+', function(w)
		ids_t[#ids_t + 1] = w
		if (uci_get("@global[0]", "node") or "") == w then
			uci_del('@global[0]', "node")
		end
		local fo_list = uci_get("@global[0]", "failover_backup_nodes") or {}
		if type(fo_list) == "table" and #fo_list > 0 then
			local fo_changed = false
			for i = #fo_list, 1, -1 do
				if w == fo_list[i] then
					table.remove(fo_list, i)
					fo_changed = true
				end
			end
			if fo_changed then
				uci_set("@global[0]", "failover_backup_nodes", fo_list)
			end
		end
		uci_foreach("socks", function(t)
			local changed = false
			local auto_switch_node_list = uci_get(t[".name"], "autoswitch_backup_node") or {}
			for i = #auto_switch_node_list, 1, -1 do
				if w == auto_switch_node_list[i] then
					table.remove(auto_switch_node_list, i)
					changed = true
				end
			end
			if changed then
				uci_set(t[".name"], "autoswitch_backup_node", auto_switch_node_list)
			end
			if t["node"] == w then
				local new_node = api.get_random_normal_node(ids_t)
				if new_node then
					uci_set(t[".name"], "node", new_node[".name"])
				else
					uci_set(t[".name"], "enabled", "0")
				end
			end
		end)
		uci_foreach("haproxy_config", function(t)
			if t["lbss"] == w then
				uci_del(t[".name"])
			end
		end)
		uci_foreach("acl_rule", function(t)
			if t["node"] == w then
				uci_del(t[".name"], "node")
			end
		end)
		uci_foreach("nodes", function(t)
			if t["preproxy_node"] == w then
				uci_del(t[".name"], "preproxy_node")
				uci_del(t[".name"], "chain_proxy")
			end
			if t["to_node"] == w then
				uci_del(t[".name"], "to_node")
				uci_del(t[".name"], "chain_proxy")
			end
			local list_name = t["urltest_node"] and "urltest_node" or (t["balancing_node"] and "balancing_node")
			if list_name then
				local nodes = uci:get_list(c_config, t[".name"], list_name)
				if nodes then
					local changed = false
					local new_nodes = {}
					for _, node in ipairs(nodes) do
						if node ~= w then
							table.insert(new_nodes, node)
						else
							changed = true
						end
					end
					if changed then
						uci_set(t[".name"], list_name, new_nodes)
					end
				end
			end
			if t["fallback_node"] == w then
				uci_del(t[".name"], "fallback_node")
			end
			if t["ruleset_download_detour"] == w then
				uci_del(t[".name"], "ruleset_download_detour")
			end
			if t["default_proxy_tag"] == w then
				uci_del(t[".name"], "default_proxy_tag")
			end
			if t["protocol"] == "_shunt" then
				uci_foreach("shunt_rules", function(sr)
					if t[sr[".name"]] == w then
						uci_del(t[".name"], sr[".name"])
					end
					if t[sr[".name"] .. "_proxy_tag"] == w then
						uci_del(t[".name"], sr[".name"] .. "_proxy_tag")
					end
				end)
			end
			if t["default_fallback_nodes"] then
				local dfbs = uci:get_list(c_config, t[".name"], "default_fallback_nodes") or {}
				local new_dfbs, dfb_changed = {}, false
				for _, fn in ipairs(dfbs) do
					if fn ~= w then new_dfbs[#new_dfbs + 1] = fn else dfb_changed = true end
				end
				if dfb_changed then uci_set(t[".name"], "default_fallback_nodes", new_dfbs) end
			end
			if t["default_node"] == w then
				local dfbs = uci:get_list(c_config, t[".name"], "default_fallback_nodes") or {}
				if #dfbs > 0 then
					local promoted = table.remove(dfbs, 1)
					uci_set(t[".name"], "default_node", promoted)
					uci_set(t[".name"], "default_fallback_nodes", dfbs)
				elseif t["shunt_mode"] == "simple" then
					uci_del(t[".name"], "default_node")
				else
					uci_set(t[".name"], "default_node", "_direct")
				end
			end
		end)
		uci_foreach("simple_shunt_rule", function(r)
			local rname = r[".name"]
			if r["proxy_tag"] == w then
				uci_del(rname, "proxy_tag")
			end
			local fbs = uci:get_list(c_config, rname, "fallback_nodes") or {}
			local new_fbs, fb_changed = {}, false
			for _, fn in ipairs(fbs) do
				if fn ~= w then
					new_fbs[#new_fbs + 1] = fn
				else
					fb_changed = true
				end
			end
			if r["node"] == w then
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
			if t["preproxy_node"] == w then
				uci_del(t[".name"], "preproxy_node")
				uci_del(t[".name"], "chain_proxy")
			end
			if t["to_node"] == w then
				uci_del(t[".name"], "to_node")
				uci_del(t[".name"], "chain_proxy")
			end
		end)
		if (uci_get(w, "add_mode") or "0") == "2" then
			local group = uci_get(w, "group") or ""
			if group ~= "" then
				uci_foreach("subscribe_list", function(t)
					if t["remark"] == group then
						uci_del(t[".name"], "md5")
					end
				end)
			end
		end
		uci_del(w)
	end)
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
	local show_node_info = uci_get("@global_other[0]", "show_node_info") or "0"

	local function add_is_ipv6_key(o)
		if o and o.address and show_node_info == "1" then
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

function save_node_list_opt()
	local option = http.formvalue("option") or ""
	local value = http.formvalue("value") or ""
	if option ~= "" then
		api.sh_uci_set(c_config, "@global_other[0]", option, value, true)
	end
	http_write_json({ status = "ok" })
end

function update_rules()
	local update = http.formvalue("update") or ""
	if update == "" then
		http_write_json_error({ message = "missing update target" })
		return
	end
	luci.sys.call("lua /usr/share/passwall/rule_update.lua log " .. util.shellquote(update) .. " > /dev/null 2>&1 &")
	http_write_json()
end

function rollback_rules()
	local arg_type = http.formvalue("type")
	local rules = http.formvalue("rules") or ""
	if arg_type ~= "geoip" and arg_type ~= "geosite" then
		http_write_json_error()
		return
	end
	local bak_dir = "/tmp/bak_v2ray/"
	local geo_dir = (uci_get("@global_rules[0]", "v2ray_location_asset") or "/usr/share/v2ray/"):gsub("/+$", "") .. "/"
	local geo2rule = uci_get("@global_rules[0]", "geo2rule") or "0"
	fs.move(bak_dir .. arg_type .. ".dat", geo_dir .. arg_type .. ".dat")
	fs.rmdir(bak_dir)
	if geo2rule == "1" and rules ~= "" then
		luci.sys.call("lua /usr/share/passwall/rule_update.lua log " .. util.shellquote(rules) .. " rollback > /dev/null")
	end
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
	e.status = id:match("^[%w_%-]+$") ~= nil and luci.sys.call(string.format("/bin/busybox top -bn1 | grep -v 'grep' | grep '%s/bin/' | grep -Fi %s >/dev/null", appname .. "_server", util.shellquote(id))) == 0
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

function app_check()
	local json = api.to_check_self()
	http_write_json(json)
end

function app_update()
	local id = http.formvalue("id")
	if not id or not id:match("^[%w_-]+$") then http_write_json({code = 1}); return end
	local task = http.formvalue("task")
	local result
	if task == "progress" then
		result = api.to_download_progress(appname, id, http.formvalue("total_size"))
	elseif task == "install" then
		if not luci.dispatcher.test_post_security() then return end
		result = api.to_install_self(id, http.formvalue("force"))
	else
		local part = http.formvalue("part") == "2" and "2" or "1"
		result = api.to_download(appname, http.formvalue("url"), http.formvalue("size"), id .. part, part == "2")
	end
	http_write_json(result)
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

function read_rulelist()
	local rule_type = http.formvalue("type")
	local rule_path
	if rule_type == "gfw" then
		rule_path = "/usr/share/passwall/rules/gfwlist"
	elseif rule_type == "chn" then
		rule_path = "/usr/share/passwall/rules/chnlist"
	elseif rule_type == "chnroute" then
		rule_path = "/usr/share/passwall/rules/chnroute"
	else
		http.status(400, "Invalid rule type")
		return
	end
	if fs.access(rule_path) then
		http.prepare_content("text/plain")
		http.write(fs.readfile(rule_path))
	end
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
	"/etc/passwall/rules/lanlist_ipv4",
	"/etc/passwall/rules/lanlist_ipv6",
	"/etc/passwall/rules/domains_excluded"
}

function create_backup()
	local date = os.date("%y%m%d%H%M")
	local tar_file = "/tmp/passwall-" .. date .. "-backup.tar.gz"
	local version_file = "/tmp/passwall-version"
	local version = api.get_version():match("^([^-]+)")
	api.remove(tar_file)
	fs.writefile(version_file, version .. "\n")
	local cmd = "tar -czf " .. tar_file .. " " .. table.concat(backup_files, " ") .. " " .. "-C /tmp passwall-version"
	luci.sys.call(cmd)
	api.remove(version_file)
	http.header("Content-Disposition", "attachment; filename=passwall-" .. date .. "-backup.tar.gz")
	http.header("X-Backup-Filename", "passwall-" .. date .. "-backup.tar.gz")
	http.prepare_content("application/octet-stream")
	http.write(fs.readfile(tar_file))
	api.remove(tar_file)
end

function restore_backup()
	local type = http.formvalue("type")
	local result = { status = "error", message = "unknown error" }
	local ok, err = pcall(function()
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
		local file_path = "/tmp/" .. filename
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
		if chunk_index + 1 == total_chunks then
			uci:revert(c_config)
			uci:revert(api.s_config)
			luci.sys.call("echo '' > /tmp/log/passwall.log")
			api.log(" * PassWall 备份文件上传成功…")
			local version_file = "passwall-version"
			local quoted_path = util.shellquote(file_path)
			local version = luci.sys.exec("tar -xOf " .. quoted_path .. " " .. version_file .. " 2>/dev/null"):match("^%s*(.-)%s*$")
			if version and version ~= "" then
				api.log(" * 备份文件由 PassWall " .. version .. " 生成。")
			end
			local temp_dir = '/tmp/passwall_bak'
			luci.sys.call("mkdir -p " .. temp_dir)
			if luci.sys.call("tar -xzf " .. quoted_path .. " -C " .. temp_dir) == 0 then
				for _, backup_file in ipairs(backup_files) do
					local is_server_config = backup_file == "/etc/config/passwall_server"
					if type == "all" or (type == "client" and not is_server_config) or (type == "server" and is_server_config) then
						local temp_file = temp_dir .. backup_file
						if fs.access(temp_file) then
							luci.sys.call("cp -f " .. temp_file .. " " .. backup_file)
						end
					end
				end
				if type == "all" or type == "client" then
					api.log(" * PassWall 备份还原成功…")
					api.log(" * 重启 PassWall 服务中…\n")
					api.sh_uci_set(c_config, "@global[0]", "flush_set", "1", true)
					luci.sys.call('/etc/init.d/passwall restart > /dev/null 2>&1 &')
				end
				if type == "all" or type == "server" then
					luci.sys.call('/etc/init.d/passwall_server restart > /dev/null 2>&1 &')
				end
				result = { status = "success", message = "Upload completed", path = file_path }
			else
				api.log(" * PassWall 备份文件解压失败，请重试！")
				result = { status = "error", message = "Decompression failed" }
			end
			api.remove(temp_dir)
			api.remove(file_path)
		else
			result = { status = "success", message = "Chunk received" }
		end
	end)
	if not ok then
		result = { status = "error", message = tostring(err) }
	end
	http_write_json(result)
end

function reset_config()
	local type = http.formvalue("type")
	if type == "client" then
		uci:revert(c_config)
		luci.sys.call("echo '' > /tmp/log/passwall.log")
		luci.sys.call('/etc/init.d/passwall stop')
		if luci.sys.call('[ -s "/usr/share/passwall/0_default_config" ]') == 0 then
			luci.sys.call('cp -f /usr/share/passwall/0_default_config /etc/config/passwall')
			local files = {
				"direct_host", "direct_ip", "proxy_host", "proxy_ip", "block_host", "block_ip",
				"lanlist_ipv4", "lanlist_ipv6", "domains_excluded"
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

function geo_view()
	local action = http.formvalue("action")
	local value = http.formvalue("value")
	if not value or value == "" then
		http.prepare_content("text/plain")
		http.write(i18n.translate("Please enter query content!"))
		return
	end
	local function get_rules(str, type)
		local rules = {}
		uci_foreach("shunt_rules", function(s)
			local list
			if type == "geoip" then list = s.ip_list else list = s.domain_list end
			for line in string.gmatch((list or ""), "[^\r\n]+") do
				if line ~= "" and not line:find("#") then
					local prefix, main = line:match("^(.-):(.*)")
					if not main then main = line end
					if type == "geoip" and (api.datatypes.ipaddr(str) or api.datatypes.ip6addr(str)) then
						if main:find(str, 1, true) then
							table.insert(rules, {id = s[".name"], group = s.group or i18n.translate("default")})
						end
					else
						if main == str then
							table.insert(rules, {id = s[".name"], group = s.group or i18n.translate("default")})
						end
					end
				end
			end
		end)
		return rules
	end
	local geo_dir = (uci_get("@global_rules[0]", "v2ray_location_asset") or "/usr/share/v2ray/"):gsub("/+$", "")
	local geosite_path = geo_dir .. "/geosite.dat"
	local geoip_path = geo_dir .. "/geoip.dat"
	local geo_type, file_path, cmd
	local geo_string = ""
	local bin = api.finded_com("geoview")
	if action == "lookup" then
		if api.datatypes.ipaddr(value) or api.datatypes.ip6addr(value) then
			geo_type, file_path = "geoip", geoip_path
		else
			geo_type, file_path = "geosite", geosite_path
		end
		cmd = string.format("%q -type %q -action lookup -input %q -value %q -lowmem=true", bin, geo_type, file_path, value)
		geo_string = luci.sys.exec(cmd):lower()
		if geo_string ~= "" then
			local lines, rules, seen = {}, {}, {}
			for line in geo_string:gmatch("([^\n]+)") do
				lines[#lines + 1] = geo_type .. ":" .. line
				for _, r in ipairs(get_rules(line, geo_type) or {}) do
					if not seen[r.id] then
						seen[r.id] = true
						rules[#rules + 1] = string.format("[%s]%s", r.group, r.id)
					end
				end
			end
			for _, r in ipairs(get_rules(value, geo_type) or {}) do
				if not seen[r.id] then
					seen[r.id] = true
					rules[#rules + 1] = string.format("[%s]%s", r.group, r.id)
				end
			end
			geo_string = table.concat(lines, "\n")
			if #rules > 0 then
				geo_string = geo_string .. "\n--------------------\n"
				geo_string = geo_string .. i18n.translate("Rules containing this value:") .. "\n"
				geo_string = geo_string .. table.concat(rules, "\n")
			end
		end
	elseif action == "extract" then
		local prefix, list = value:match("^(geoip:)(.*)$")
		if not prefix then
			prefix, list = value:match("^(geosite:)(.*)$")
		end
		if prefix and list and list ~= "" then
			geo_type = prefix:sub(1, -2)
			file_path = (geo_type == "geoip") and geoip_path or geosite_path
			cmd = string.format("%q -type %q -action extract -input %q -list %q -lowmem=true", bin, geo_type, file_path, list)
			geo_string = luci.sys.exec(cmd)
		end
	end
	http.prepare_content("text/plain")
	if geo_string and geo_string ~="" then
		http.write(geo_string)
	else
		http.write(i18n.translate("No results were found!"))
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
		uci_set(section, "hysteria_up_mbps", "100")
		uci_set(section, "hysteria_down_mbps", "100")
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

function subscribe_manual()
	local section = http.formvalue("section") or ""
	local current_url = http.formvalue("url") or ""
	local remark = http.formvalue("remark")
	local ok, err = upsert_subscribe_item(section, remark, current_url)
	if not ok then
		http_write_json({ success = false, msg = err })
		return
	end
	uci_save(true, true)
	luci.sys.call("(lua /usr/share/" .. appname .. "/subscribe.lua start " .. util.shellquote(section) .. " manual) </dev/null >/dev/null 2>&1 &")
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
	luci.sys.call("(lua /usr/share/" .. appname .. "/subscribe.lua start all manual) </dev/null >/dev/null 2>&1 &")
	http_write_json({ success = true, msg = "Subscribe triggered." })
end

function flush_set()
	local redirect = http.formvalue("redirect") or "0"
	local reload = http.formvalue("reload") or "0"
	if reload == "1" then
		uci_set('@global[0]', "flush_set", "1")
		uci_save(true, true)
	else
		api.sh_uci_set(c_config, "@global[0]", "flush_set", "1", true)
	end
	if redirect == "1" then
		http.redirect(api.url("log"))
	end
end

function fetch_certsha256()
	local id = http.formvalue("id") or ""
	local address = (id ~= "") and uci_get(id, "address") or ""
	local port = (id ~= "") and uci_get(id, "port") or 0
	local sni = (id ~= "") and uci_get(id, "tls_serverName") or ""
	sni = (sni ~= "") and sni or address
	local protocol = uci_get(id, "protocol")
	local h3, timeout = false, 10
	if protocol == "hysteria2" then
		h3 = true
		timeout = 60
		if port == 0 then
			local hop = uci_get(id, "hysteria2_hop") or "0"
			port = tonumber(hop:match("^%s*(%d+)"))
		end
	end
	if address == "" or port == 0 then
		http_write_json_error()
		return
	end
	local data = api.fetch_cert_sha256(address, port, sni, timeout, h3)
	http_write_json(data ~= "" and { code = 1, data = data } or { code = 0 })
end

function get_shunt_rules()
	local id = http.formvalue("id")
	local result = {}

	if id then
		result = uci_get(id)
	else
		local default_items = {}
		local other_items = {}
		uci_foreach("shunt_rules", function(t)
			if not t.group or t.group == "" then
				default_items[#default_items + 1] = t
			else
				other_items[#other_items + 1] = t
			end
		end)
		for i = 1, #default_items do result[#result + 1] = default_items[i] end
		for i = 1, #other_items do result[#result + 1] = other_items[i] end
	end
	http_write_json(result)
end

function add_shunt_rule()
	local add_name = http.formvalue("add_name")
	local redirect = http.formvalue("redirect")

	local uid = add_name
	if add_name then
		local has = uci_get(uid)
		if has then
			http_write_json_error({ message = i18n.translate("This ID already exists.") })
			return
		end
	else
		uid = api.gen_random_char()
	end
	uci:section(c_config, "shunt_rules", uid)

	local group = http.formvalue("group")
	if group and group ~= "default" then
		uci_set(uid, "group", group)
	end

	if redirect == "1" then
		uci_save()
		http.redirect(api.url("shunt_rules", uid))
	else
		uci_save()
		http_write_json_ok({uid = uid, redirect_url = api.url("shunt_rules", uid)})
	end
end

function delete_select_shunt_rules()
	local ids = http.formvalue("ids") or ""
	local redirect = http.formvalue("redirect")
	string.gsub(ids, '[^' .. "," .. ']+', function(w)
		uci_foreach("nodes", function(s)
			if s["protocol"] and s["protocol"] == "_shunt" then
				uci_del(s[".name"], w)
			end
		end)
		uci_del(w)
	end)
	if redirect == "1" then
		uci_save()
		http.redirect(api.url("rule"))
	else
		uci_save(true, true)
	end
end

function init_simple_shunt_presets()
	local simple_util = require "luci.passwall.util_simple_shunt"
	local group = api.trim(http.formvalue("group") or "")
	if group:lower() == "default" then group = "" end
	local from = http.formvalue("from") or ""
	local src = http.formvalue("src") or ""

	for _, p in ipairs(simple_util.DEFAULT_PRESETS) do
		local uid = p.id
		if group ~= "" or uci_get(uid) then
			uid = "spl_" .. api.gen_random_char(6)
		end
		uci:section(c_config, "simple_shunt_rule", uid)
		uci_set(uid, "enabled", p.enabled or "1")
		uci_set(uid, "remarks", p.remarks)
		uci_set(uid, "rule_sets", p.rule_sets)
		uci_set(uid, "node", p.node or "_default")
		if group ~= "" then
			uci_set(uid, "group", group)
		end
	end
	uci_set("@global[0]", "flush_set", "1")
	uci_save(true, true)

	if from == "simple_shunt" then
		local extra = (src ~= "" and src ~= "simpleshunt") and ("?node=" .. api.UrlEncode(src)) or ""
		http.redirect(api.url("simple_shunt") .. extra)
	elseif from == "acl" and src ~= "" then
		http.redirect(api.url("acl_config", src))
	elseif from == "node" and src ~= "" then
		http.redirect(api.url("node_config", src))
	else
		http.redirect(api.url("settings"))
	end
end

function activate_simple_shunt()
	local simple_util = require "luci.passwall.util_simple_shunt"
	local target = api.trim(http.formvalue("node") or "")
	local enable = http.formvalue("enable")
	local redir = http.formvalue("redirect") or "simple_shunt"
	local has_sb = api.finded_com("sing-box")
	local has_xr = api.finded_com("xray")

	if target == "" or not target:match("^[%w_%-]+$") then
		target = "simpleshunt"
	end

	local sec = uci_get(target)
	if not sec or sec.protocol ~= "_shunt" or sec.shunt_mode ~= "simple" then
		target = "simpleshunt"
		sec = uci_get(target)
		if not sec then
			local core_type = has_sb and "sing-box" or "Xray"
			uci:section(c_config, "nodes", target)
			uci_set(target, "remarks", "简洁分流")
			uci_set(target, "type", core_type)
			uci_set(target, "protocol", "_shunt")
			uci_set(target, "shunt_mode", "simple")
			uci_set(target, "simple_takeover", "1")
			uci_set(target, "simple_china_dns", "1")
			uci_set(target, "health_check_url", simple_util.DEFAULT_HEALTH_URL)
			uci_set(target, "health_check_interval", simple_util.DEFAULT_HEALTH_INTERVAL)
			uci_set(target, "failback_tolerance", tostring(simple_util.DEFAULT_FAILBACK_TOLERANCE))
			uci_set(target, "ruleset_url_base", simple_util.DEFAULT_RULESET_BASE)
			uci_set(target, "ruleset_update_interval", simple_util.DEFAULT_UPDATE_INTERVAL)
			sec = uci_get(target)
		else
			uci_set(target, "protocol", "_shunt")
			uci_set(target, "shunt_mode", "simple")
		end
	end

	local rule_cnt = 0
	uci_foreach("simple_shunt_rule", function()
		rule_cnt = rule_cnt + 1
	end)
	if rule_cnt == 0 then
		for _, p in ipairs(simple_util.DEFAULT_PRESETS) do
			local uid = uci_get(p.id) and ("spl_" .. api.gen_random_char(6)) or p.id
			uci:section(c_config, "simple_shunt_rule", uid)
			uci_set(uid, "enabled", p.enabled or "1")
			uci_set(uid, "remarks", p.remarks)
			uci_set(uid, "rule_sets", p.rule_sets)
			uci_set(uid, "node", p.node or "_default")
		end
	end

	local stype = uci_get(target, "type") or (has_sb and "sing-box" or "Xray")
	if stype == "sing-box" and not has_sb and has_xr then
		stype = "Xray"
		uci_set(target, "type", "Xray")
	elseif stype == "Xray" and not has_xr and has_sb then
		stype = "sing-box"
		uci_set(target, "type", "sing-box")
	end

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
		local dns_shunt = uci_get("@global[0]", "dns_shunt")
		local dns_key = (dns_shunt == "smartdns") and "smartdns_dns_mode" or "dns_mode"
		local new_dns_mode = (stype == "Xray") and "xray" or "sing-box"
		if uci_get("@global[0]", dns_key) ~= new_dns_mode then
			uci_set("@global[0]", dns_key, new_dns_mode)
			local cur_dm = uci_get("@global[0]", "v2ray_dns_mode")
			if not cur_dm or cur_dm == "" or (new_dns_mode == "xray" and cur_dm == "http3") then
				uci_set("@global[0]", "v2ray_dns_mode", "doh")
			elseif new_dns_mode == "xray" and (cur_dm == "tls" or cur_dm == "quic") then
				uci_set("@global[0]", "v2ray_dns_mode", "tcp")
			end
			if not uci_get("@global[0]", "remote_dns_doh") then
				uci_set("@global[0]", "remote_dns_doh", "https://1.1.1.1/dns-query")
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

	if redir == "log" or (redir == "auto" and is_on) then
		http.redirect(api.url("log"))
	elseif redir == "settings" then
		http.redirect(api.url("settings"))
	else
		local extra = (target ~= "simpleshunt") and ("?node=" .. api.UrlEncode(target)) or ""
		http.redirect(api.url("simple_shunt") .. extra)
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

local function ensure_default_global_node()
	local cur = uci_get("@global[0]", "node") or ""
	if cur ~= "" and uci_get(cur) then
		return cur
	end
	local has_sb = api.finded_com("sing-box")
	local has_xr = api.finded_com("xray")
	local spl = uci_get("simpleshunt")
	if spl and spl.protocol == "_shunt" and (has_sb or has_xr) then
		local stype = spl.type
		if stype == "sing-box" and not has_sb and has_xr then
			stype = "Xray"
			uci_set("simpleshunt", "type", "Xray")
		elseif stype == "Xray" and not has_xr and has_sb then
			stype = "sing-box"
			uci_set("simpleshunt", "type", "sing-box")
		end
		uci_set("@global[0]", "node", "simpleshunt")
		local dns_shunt = uci_get("@global[0]", "dns_shunt")
		local dns_key = (dns_shunt == "smartdns") and "smartdns_dns_mode" or "dns_mode"
		local new_dns_mode = (stype == "Xray") and "xray" or "sing-box"
		if uci_get("@global[0]", dns_key) ~= new_dns_mode then
			uci_set("@global[0]", dns_key, new_dns_mode)
			local cur_dm = uci_get("@global[0]", "v2ray_dns_mode")
			if not cur_dm or cur_dm == "" or (new_dns_mode == "xray" and cur_dm == "http3") then
				uci_set("@global[0]", "v2ray_dns_mode", "doh")
			elseif new_dns_mode == "xray" and (cur_dm == "tls" or cur_dm == "quic") then
				uci_set("@global[0]", "v2ray_dns_mode", "tcp")
			end
			if not uci_get("@global[0]", "remote_dns_doh") then
				uci_set("@global[0]", "remote_dns_doh", "https://1.1.1.1/dns-query")
			end
		end
		return "simpleshunt"
	end
	local first_norm = api.get_first_normal_node()
	if first_norm then
		uci_set("@global[0]", "node", first_norm[".name"])
		return first_norm[".name"]
	end
	return ""
end

local function ensure_normal_dns_mode()
	local has_sb = api.finded_com("sing-box")
	local has_xr = api.finded_com("xray")
	local dns_shunt = uci_get("@global[0]", "dns_shunt")
	if dns_shunt == "smartdns" then
		local cur_mode = uci_get("@global[0]", "smartdns_dns_mode")
		if cur_mode == "sing-box" and not has_sb then
			uci_set("@global[0]", "smartdns_dns_mode", has_xr and "xray" or "socks")
		elseif cur_mode == "xray" and not has_xr then
			uci_set("@global[0]", "smartdns_dns_mode", has_sb and "sing-box" or "socks")
		end
	else
		local cur_mode = uci_get("@global[0]", "dns_mode")
		if cur_mode == "sing-box" and not has_sb then
			uci_set("@global[0]", "dns_mode", has_xr and "xray" or "tcp")
		elseif cur_mode == "xray" and not has_xr then
			uci_set("@global[0]", "dns_mode", has_sb and "sing-box" or "tcp")
		end
	end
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
			if not (n.protocol and n.protocol:find("^_")) and n.address and n.address ~= "" then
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
	local lines, sub_urls, all_sub = {}, {}, true
	for line in raw:gmatch("[^\n]+") do
		local s = api.trim(line)
		if s ~= "" and s:sub(1, 1) ~= "#" then
			lines[#lines + 1] = s
			if s:match("^https?://[^/%s@]+/.+$") then
				sub_urls[#sub_urls + 1] = s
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
					local rmk = gen_unique_sub_remark((#sub_urls == 1) and group or (group ~= "" and (group .. idx) or ""))
					uci:section(c_config, "subscribe_list", sid)
					uci_set(sid, "remark", rmk)
					uci_set(sid, "url", u)
					uci_set(sid, "hysteria_up_mbps", "100")
					uci_set(sid, "hysteria_down_mbps", "100")
					sids[#sids + 1] = sid
				end
			end
		end
		if auto_start then
			uci_set("@global[0]", "enabled", "1")
			local first_norm = select_first_usable_global_node()
			if not first_norm then
				local cur_id = uci_get("@global[0]", "node") or ""
				local cur_sec = cur_id ~= "" and uci_get(cur_id) or nil
				if not cur_sec or (cur_sec.protocol and cur_sec.protocol:find("^_")) then
					uci_del("@global[0]", "node")
					uci_set("@global[0]", "flush_set", "1")
				end
				ensure_normal_dns_mode()
			end
		end
		uci_save(true, true)
		local sid_arg = util.shellquote(table.concat(sids, ","))
		local qs_arg = auto_start and " quickstart" or ""
		luci.sys.call("(lua /usr/share/passwall/subscribe.lua start " .. sid_arg .. " manual" .. qs_arg .. ") </dev/null >/dev/null 2>&1 &")
		http_write_json_ok({ mode = "subscribe", redirect = api.url("log") })
		return
	end

	local before_count = 0
	uci_foreach("nodes", function(n)
		if not (n.protocol and n.protocol:find("^_")) and n.address and n.address ~= "" then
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
		if not (n.protocol and n.protocol:find("^_")) and n.address and n.address ~= "" then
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
		http_write_json_ok({ mode = "links", redirect = api.url("log") })
	else
		ensure_default_global_node()
		uci_save(true, true)
		local list_url = api.url("node_list") .. (grp ~= "default" and ("?group=" .. api.UrlEncode(grp)) or "")
		http_write_json_ok({ mode = "links", redirect = list_url })
	end
end
