-- Copyright (C) 2018-2020 L-WRT Team
-- Copyright (C) 2021-2025 xiaorouji
-- Copyright (C) 2026 Openwrt-Passwall Organization
-- Copyright (C) 2026 kiddin9

module("luci.controller.kwall", package.seeall)

function index()
	local fresh_cfg = false
	if not nixio.fs.access("/etc/config/kwall") then
		if nixio.fs.access("/usr/share/kwall/0_default_config") then
			luci.sys.call('cp -f /usr/share/kwall/0_default_config /etc/config/kwall')
			fresh_cfg = true
		else return end
	end
	if not nixio.fs.access("/etc/kwall/rules") then
		nixio.fs.mkdirr("/etc/kwall/rules")
	end
	local api = require "luci.kwall.api"
	local appname = api.appname		-- global definitions not available
	local has_singbox = api.finded_com("sing-box")
	if fresh_cfg and has_singbox then
		pcall(function()
			api.uci:unload(appname)
			require("luci.kwall.util_simple_shunt").ensure_singleton_shunt()
		end)
	end
	entry({"admin", "services", appname, "flush_menu_cache"}, call("flush_menu_cache")).leaf = true
	entry({"admin", "services", appname, "ip"}, call('check_ip')).leaf = true
	local e = entry({"admin", "services", appname}, alias("admin", "services", appname, "settings"), _("KWall"), -1)
	e.dependent = true
	e.i18n = "kwall"
	e.acl_depends = { "luci-app-kwall" }
	--[[ Client (5-Domain Workspace Architecture) ]]
	entry({"admin", "services", appname, "settings"}, cbi(appname .. "/client/global"), _("Overview & Basic"), 1).dependent = true
	entry({"admin", "services", appname, "node_list"}, cbi(appname .. "/client/node_list"), _("Nodes & Subscriptions"), 2).dependent = true
	if has_singbox then
		entry({"admin", "services", appname, "simple_shunt"}, cbi(appname .. "/client/simple_shunt"), _("Shunt & Devices"), 3).dependent = true
	else
		entry({"admin", "services", appname, "rule"}, cbi(appname .. "/client/rule"), _("Shunt & Devices"), 3).leaf = true
	end
	entry({"admin", "services", appname, "other"}, cbi(appname .. "/client/other"), _("System & Advanced"), 4).leaf = true
	entry({"admin", "services", appname, "log"}, template(appname .. "/log/log"), _("Connections & Diagnostics"), 5).leaf = true
	entry({"admin", "services", appname, "failover"}, cbi(appname .. "/client/failover")).leaf = true
	if has_singbox then
		entry({"admin", "services", appname, "rule"}, cbi(appname .. "/client/rule")).leaf = true
	end
	entry({"admin", "services", appname, "node_subscribe_config"}, cbi(appname .. "/client/node_subscribe_config")).leaf = true
	entry({"admin", "services", appname, "node_config"}, cbi(appname .. "/client/node_config")).leaf = true
	entry({"admin", "services", appname, "simple_shunt_rules"}, cbi(appname .. "/client/simple_shunt_rules")).leaf = true
	entry({"admin", "services", appname, "socks_config"}, cbi(appname .. "/client/socks_config")).leaf = true
	entry({"admin", "services", appname, "devices"}, cbi(appname .. "/client/devices")).leaf = true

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
	entry({"admin", "services", appname, "save_server_user_quick"}, call("save_server_user_quick")).leaf = true
	entry({"admin", "services", appname, "save_server_quick"}, call("save_server_quick")).leaf = true
	entry({"admin", "services", appname, "server_status"}, call("server_status")).leaf = true
	entry({"admin", "services", appname, "server_log"}, call("server_log")).leaf = true
	entry({"admin", "services", appname, "server_get_log"}, call("server_get_log")).leaf = true
	entry({"admin", "services", appname, "server_clear_log"}, call("server_clear_log")).leaf = true
	entry({"admin", "services", appname, "failover_status"}, call("failover_status")).leaf = true
	entry({"admin", "services", appname, "failover_action"}, call("failover_action")).leaf = true
	entry({"admin", "services", appname, "gen_client_config"}, call("gen_client_config")).leaf = true
	entry({"admin", "services", appname, "get_now_use_node"}, call("get_now_use_node")).leaf = true
	entry({"admin", "services", appname, "get_socks_log"}, call("get_socks_log")).leaf = true
	entry({"admin", "services", appname, "clear_log"}, call("clear_log")).leaf = true
	entry({"admin", "services", appname, "index_status"}, call("index_status")).leaf = true
	entry({"admin", "services", appname, "socks_status"}, call("socks_status")).leaf = true
	entry({"admin", "services", appname, "connect_status"}, call("connect_status")).leaf = true
	entry({"admin", "services", appname, "ping_node"}, call("ping_node")).leaf = true
	entry({"admin", "services", appname, "urltest_node"}, call("urltest_node")).leaf = true
	entry({"admin", "services", appname, "batch_urltest"}, call("batch_urltest")).leaf = true
	entry({"admin", "services", appname, "udp_test_nodes"}, call("udp_test_nodes")).leaf = true
	entry({"admin", "services", appname, "node_speed_microtest"}, call("node_speed_microtest")).leaf = true
	entry({"admin", "services", appname, "node_delay_history"}, call("node_delay_history")).leaf = true
	entry({"admin", "services", appname, "self_heal_switch"}, call("self_heal_switch")).leaf = true
	entry({"admin", "services", appname, "trace_session_action"}, call("trace_session_action")).leaf = true
	entry({"admin", "services", appname, "sub_retry_via_proxy"}, call("sub_retry_via_proxy")).leaf = true
	entry({"admin", "services", appname, "sub_retry_once_direct"}, call("sub_retry_once_direct")).leaf = true
	entry({"admin", "services", appname, "batch_assign_urltest_group"}, call("batch_assign_urltest_group")).leaf = true
	entry({"admin", "services", appname, "lan_socks_share_info"}, call("lan_socks_share_info")).leaf = true
	entry({"admin", "services", appname, "save_socks_quick"}, call("save_socks_quick")).leaf = true
	entry({"admin", "services", appname, "leak_shield_test"}, call("leak_shield_test")).leaf = true
	entry({"admin", "services", appname, "underlay_wan_check"}, call("underlay_wan_check")).leaf = true
	entry({"admin", "services", appname, "quick_enable_block_quic"}, call("quick_enable_block_quic")).leaf = true
	entry({"admin", "services", appname, "quick_switch_route_mode"}, call("quick_switch_route_mode")).leaf = true
	entry({"admin", "services", appname, "sync_router_clock"}, call("sync_router_clock")).leaf = true
	entry({"admin", "services", appname, "google_area_check"}, call("google_area_check")).leaf = true
	entry({"admin", "services", appname, "pcap_capture_action"}, call("pcap_capture_action")).leaf = true
	entry({"admin", "services", appname, "external_rulesets_action"}, call("external_rulesets_action")).leaf = true
	entry({"admin", "services", appname, "dangling_refs_action"}, call("dangling_refs_action")).leaf = true
	entry({"admin", "services", appname, "update_config"}, call("update_config")).leaf = true
	entry({"admin", "services", appname, "add_node"}, call("add_node")).leaf = true
	entry({"admin", "services", appname, "set_node"}, call("set_node")).leaf = true
	entry({"admin", "services", appname, "copy_node"}, call("copy_node")).leaf = true
	entry({"admin", "services", appname, "clear_all_nodes"}, call("clear_all_nodes")).leaf = true
	entry({"admin", "services", appname, "delete_select_nodes"}, call("delete_select_nodes")).leaf = true
	entry({"admin", "services", appname, "reassign_group"}, call("reassign_group")).leaf = true
	entry({"admin", "services", appname, "get_node"}, call("get_node")).leaf = true
	entry({"admin", "services", appname, "update_rules"}, call("update_rules")).leaf = true
	entry({"admin", "services", appname, "subscribe_del_node"}, call("subscribe_del_node")).leaf = true
	entry({"admin", "services", appname, "subscribe_del_all"}, call("subscribe_del_all")).leaf = true
	entry({"admin", "services", appname, "subscribe_manual"}, call("subscribe_manual")).leaf = true
	entry({"admin", "services", appname, "subscribe_manual_all"}, call("subscribe_manual_all")).leaf = true
	entry({"admin", "services", appname, "subscribe_status"}, call("subscribe_status")).leaf = true
	entry({"admin", "services", appname, "flush_set"}, call("flush_set")).leaf = true
	entry({"admin", "services", appname, "init_simple_shunt_presets"}, call("init_simple_shunt_presets")).leaf = true
	entry({"admin", "services", appname, "copy_simple_shunt_rule"}, call("copy_simple_shunt_rule")).leaf = true
	entry({"admin", "services", appname, "quick_toggle"}, call("quick_toggle")).leaf = true
	entry({"admin", "services", appname, "quick_setup"}, call("quick_setup")).leaf = true

	entry({"admin", "services", appname, "rule_update_status"}, call("rule_update_status")).leaf = true
	entry({"admin", "services", appname, "srs_inspector"}, call("srs_inspector")).leaf = true
	entry({"admin", "services", appname, "log_center_data"}, call("log_center_data")).leaf = true
	entry({"admin", "services", appname, "log_center_toggle"}, call("log_center_toggle")).leaf = true
	entry({"admin", "services", appname, "connections_data"}, call("connections_data")).leaf = true
	entry({"admin", "services", appname, "connections_close"}, call("connections_close")).leaf = true
	entry({"admin", "services", appname, "connections_capture"}, call("connections_capture")).leaf = true
	entry({"admin", "services", appname, "diag_domain"}, call("diag_domain")).leaf = true
	entry({"admin", "services", appname, "live_switch_data"}, call("live_switch_data")).leaf = true
	entry({"admin", "services", appname, "topology_data"}, call("topology_data")).leaf = true
	entry({"admin", "services", appname, "live_switch_outbound"}, call("live_switch_outbound")).leaf = true
	entry({"admin", "services", appname, "lan_devices_list"}, call("lan_devices_list")).leaf = true
	entry({"admin", "services", appname, "lan_access_mode_save"}, call("lan_access_mode_save")).leaf = true
	entry({"admin", "services", appname, "lan_ifaces_save"}, call("lan_ifaces_save")).leaf = true
	entry({"admin", "services", appname, "local_bypass_save"}, call("local_bypass_save")).leaf = true
	entry({"admin", "services", appname, "runtime_config_data"}, call("runtime_config_data")).leaf = true
	entry({"admin", "services", appname, "lan_device_save"}, call("lan_device_save")).leaf = true
	entry({"admin", "services", appname, "shunt_rule_detail"}, call("shunt_rule_detail")).leaf = true
	entry({"admin", "services", appname, "shunt_rule_save"}, call("shunt_rule_save")).leaf = true
	entry({"admin", "services", appname, "shunt_rule_delete"}, call("shunt_rule_delete")).leaf = true
	entry({"admin", "services", appname, "pin_lists_data"}, call("pin_lists_data")).leaf = true
	entry({"admin", "services", appname, "pin_lists_save"}, call("pin_lists_save")).leaf = true
	entry({"admin", "services", appname, "quick_pin_rule"}, call("quick_pin_rule")).leaf = true
	entry({"admin", "services", appname, "batch_quick_pin_rules"}, call("batch_quick_pin_rules")).leaf = true
	entry({"admin", "services", appname, "undo_quick_pin"}, call("undo_quick_pin")).leaf = true
	entry({"admin", "services", appname, "export_diagnostics"}, call("export_diagnostics")).leaf = true
	entry({"admin", "services", appname, "find_dup_nodes"}, call("find_dup_nodes")).leaf = true
	entry({"admin", "services", appname, "delete_dup_nodes"}, call("delete_dup_nodes")).leaf = true
	entry({"admin", "services", appname, "unlock_probe"}, call("unlock_probe")).leaf = true
	entry({"admin", "services", appname, "ip_quality_probe"}, call("ip_quality_probe")).leaf = true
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
	entry({"admin", "services", appname, "route_matrix_check"}, call("route_matrix_check")).leaf = true
	entry({"admin", "services", appname, "nat_probe"}, call("nat_probe")).leaf = true
	entry({"admin", "services", appname, "fix_dnsmasq"}, call("fix_dnsmasq")).leaf = true
	entry({"admin", "services", appname, "dns_auto_tune"}, call("dns_auto_tune")).leaf = true
	entry({"admin", "services", appname, "verify_node_region"}, call("verify_node_region")).leaf = true
	entry({"admin", "services", appname, "reset_node_overrides"}, call("reset_node_overrides")).leaf = true
	entry({"admin", "services", appname, "toggle_node_fav"}, call("toggle_node_fav")).leaf = true
	entry({"admin", "services", appname, "save_node_list_pref"}, call("save_node_list_pref")).leaf = true
	entry({"admin", "services", appname, "clean_timeout_nodes"}, call("clean_timeout_nodes")).leaf = true
	entry({"admin", "services", appname, "preview_batch_group"}, call("preview_batch_group")).leaf = true
	entry({"admin", "services", appname, "webdav_action"}, call("webdav_action")).leaf = true
	entry({"admin", "services", appname, "pkg_update_action"}, call("pkg_update_action")).leaf = true
	entry({"admin", "services", appname, "dismiss_config_rejected"}, call("dismiss_config_rejected")).leaf = true
	entry({"admin", "services", appname, "compound_node_check"}, call("compound_node_check")).leaf = true
	entry({"admin", "services", appname, "urltest_runtime_action"}, call("urltest_runtime_action")).leaf = true
	entry({"admin", "services", appname, "logbook_action"}, call("logbook_action")).leaf = true
	entry({"admin", "services", appname, "switch_group_to_fallback"}, call("switch_group_to_fallback")).leaf = true
	entry({"admin", "services", appname, "probe_warp_endpoints"}, call("probe_warp_endpoints")).leaf = true
	entry({"admin", "services", appname, "toggle_warp_clean_exit"}, call("toggle_warp_clean_exit")).leaf = true
	entry({"admin", "services", appname, "entry_exit_chain_info"}, call("entry_exit_chain_info")).leaf = true
	entry({"admin", "services", appname, "entry_route_trace"}, call("entry_route_trace")).leaf = true
	entry({"admin", "services", appname, "quick_enable_block_browser_doh"}, call("quick_enable_block_browser_doh")).leaf = true
	entry({"admin", "services", appname, "preview_subscribe_url"}, call("preview_subscribe_url")).leaf = true
	entry({"admin", "services", appname, "validate_singbox_json"}, call("validate_singbox_json")).leaf = true
	entry({"admin", "services", appname, "preview_singbox_override"}, call("preview_singbox_override")).leaf = true
	entry({"admin", "services", appname, "dual_stack_exit_probe"}, call("dual_stack_exit_probe")).leaf = true
	entry({"admin", "services", appname, "repair_degraded_rulesets"}, call("repair_degraded_rulesets")).leaf = true
	entry({"admin", "services", appname, "verify_hot_switch"}, call("verify_hot_switch")).leaf = true
	entry({"admin", "services", appname, "outbound_ledger_data"}, call("outbound_ledger_data")).leaf = true

	--[[Backup]]
	entry({"admin", "services", appname, "create_backup"}, call("create_backup")).leaf = true
	entry({"admin", "services", appname, "restore_backup"}, call("restore_backup")).leaf = true
	entry({"admin", "services", appname, "reset_config"}, call("reset_config")).leaf = true

	entry({"admin", "services", appname, "fetch_certsha256"}, call("fetch_certsha256")).leaf = true
	entry({"admin", "services", appname, "fetch_cert_info"}, call("fetch_cert_info")).leaf = true
	entry({"admin", "services", appname, "gen_crypto_key"}, call("gen_crypto_key")).leaf = true
end

local _M = getfenv(1)
local _LAZY_ROUTES = {
	ctrl_status = { "flush_menu_cache", "get_now_use_node", "failover_status", "failover_action", "get_socks_log", "clear_log", "log_center_data", "runtime_config_data", "log_center_toggle", "check_ip", "index_status", "socks_status", "connect_status", "ping_node", "urltest_node", "batch_urltest", "udp_test_nodes", "node_speed_microtest", "node_delay_history", "self_heal_switch", "trace_session_action", "quick_switch_route_mode", "sync_router_clock", "dismiss_config_rejected", "compound_node_check", "urltest_runtime_action", "logbook_action", "entry_exit_chain_info", "dual_stack_exit_probe", "repair_degraded_rulesets", "verify_hot_switch", "outbound_ledger_data" },
	ctrl_nodes = { "gen_client_config", "add_node", "set_node", "copy_node", "clear_all_nodes", "delete_select_nodes", "get_node", "reassign_group", "subscribe_del_node", "subscribe_del_all", "subscribe_status", "subscribe_manual", "subscribe_manual_all", "fetch_certsha256", "fetch_cert_info", "gen_crypto_key", "quick_toggle", "quick_setup", "node_overview_data", "preview_node_outbound", "find_dup_nodes", "delete_dup_nodes", "smart_import", "test_chain_proxy", "save_subscribe_quick", "delete_subscribe_quick", "save_node_quick", "reset_node_overrides", "verify_node_region", "toggle_node_fav", "save_node_list_pref", "clean_timeout_nodes", "preview_batch_group", "sub_retry_via_proxy", "sub_retry_once_direct", "batch_assign_urltest_group", "lan_socks_share_info", "save_socks_quick", "dangling_refs_action", "probe_warp_endpoints", "switch_group_to_fallback", "preview_subscribe_url", "validate_singbox_json", "preview_singbox_override" },
	ctrl_shunt = { "copy_simple_shunt_rule", "init_simple_shunt_presets", "topology_data", "live_switch_data", "live_switch_outbound", "lan_devices_list", "lan_access_mode_save", "lan_ifaces_save", "local_bypass_save", "lan_device_save", "shunt_rule_detail", "shunt_rule_save", "shunt_rule_delete", "pin_lists_data", "pin_lists_save", "undo_quick_pin", "quick_pin_rule", "batch_quick_pin_rules", "add_overlay_direct", "toggle_warp_clean_exit" },
	ctrl_maintain = { "update_config", "update_rules", "rule_update_status", "srs_inspector", "external_rulesets_action", "pkg_update_action", "server_update_config", "save_server_user_quick", "save_server_quick", "server_status", "server_log", "server_get_log", "server_clear_log", "create_backup", "inspect_backup", "restore_backup", "snapshot_action", "webdav_action", "reset_config", "flush_set" },
	ctrl_diag = { "connections_data", "connections_close", "connections_capture", "diag_domain", "export_diagnostics", "unlock_probe", "ip_quality_probe", "fault_selfcheck", "route_matrix_check", "nat_probe", "fix_dnsmasq", "dns_auto_tune", "leak_shield_test", "underlay_wan_check", "quick_enable_block_quic", "google_area_check", "pcap_capture_action", "entry_route_trace", "quick_enable_block_browser_doh" },
}

for mod_name, fn_list in pairs(_LAZY_ROUTES) do
	local full_mod = "luci.kwall." .. mod_name
	for _, fn_name in ipairs(fn_list) do
		_M[fn_name] = function(...)
			return require(full_mod)[fn_name](...)
		end
	end
end
