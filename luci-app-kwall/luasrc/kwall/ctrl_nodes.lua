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
local http_write_json, http_write_json_ok, http_write_json_error, probe_sub_rule_lock, ensure_normal_dns_mode, persist_uci_without_procd_reload, trigger_background_service_reload, clash_api_request, build_node_remark_map = _C.http_write_json, _C.http_write_json_ok, _C.http_write_json_error, _C.probe_sub_rule_lock, _C.ensure_normal_dns_mode, _C.persist_uci_without_procd_reload, _C.trigger_background_service_reload, _C.clash_api_request, _C.build_node_remark_map

local M = {}


local _csc_env_cache
local function get_csc_env()
	if not _csc_env_cache then
		local env = setmetatable({}, { __index = _G })
		local fn_csc = loadfile("/usr/share/kwall/clash_subconverter.lua")
		if fn_csc then
			setfenv(fn_csc, env)
			pcall(fn_csc)
		end
		_csc_env_cache = env
	end
	return _csc_env_cache
end

local function gen_client_config()
	local id = http.formvalue("id") or ""
	if not id:match("^[%w_%-]+$") then
		http.redirect(api.url("node_list"))
		return
	end
	local config_file = api.TMP_PATH .. "/config_" .. id
	luci.sys.call(string.format("/usr/share/kwall/app.sh run_socks flag=config_%s node=%s bind=127.0.0.1 socks_port=1080 config_file=%s no_run=1", id, id, util.shellquote(config_file)))
	if nixio.fs.access(config_file) then
		http.prepare_content("application/json")
		http.write(fs.readfile(config_file) or "")
		api.remove(config_file)
	else
		http.redirect(api.url("node_list"))
	end
end

local VALID_ADD_PROTOS = {
	socks = true, http = true, shadowsocks = true, vmess = true, vless = true,
	trojan = true, hysteria2 = true, tuic = true, anytls = true, wireguard = true,
	warp = true, masque = true, ssh = true, naive = true, _urltest = true,
	_iface = true, custom_json = true,
}

local function add_node()
	local redirect = http.formvalue("redirect")
	local is_ajax = (http.formvalue("ajax") == "1")

	local uid = "new_" .. api.gen_random_char()
	local qp = {}
	local proto = api.trim(http.formvalue("protocol") or ""):lower()
	if VALID_ADD_PROTOS[proto] then
		qp[#qp + 1] = "protocol=" .. api.UrlEncode(proto)
	end
	local group = api.trim(http.formvalue("group") or "")
	if group ~= "" and group:lower() ~= "default" then
		qp[#qp + 1] = "group=" .. api.UrlEncode(group)
	end
	local rmk = api.trim(http.formvalue("remarks") or "")
	if rmk ~= "" then
		qp[#qp + 1] = "remarks=" .. api.UrlEncode(rmk)
	end
	for _, dk in ipairs({ "address", "port", "method", "tls", "tls_serverName", "tls_allowInsecure" }) do
		local dv = api.trim(http.formvalue(dk) or "")
		if dv ~= "" then
			qp[#qp + 1] = dk .. "=" .. api.UrlEncode(dv)
		end
	end
	local target_url = api.url("node_config", uid) .. (#qp > 0 and ("?" .. table.concat(qp, "&")) or "")

	if redirect == "1" then
		http.redirect(target_url)
	else
		http_write_json({ ok = true, draft = true, result = uid, redirect = target_url })
	end
end

local ALLOWED_SET_NODE_OPTS = {
	node = true,
	udp_node = true,
	default_node = true,
}

local function set_node()
	local type = api.trim(http.formvalue("type") or "")
	local config = api.trim(http.formvalue("config") or "")
	local section = api.trim(http.formvalue("section") or "")
	local enable_global = http.formvalue("enable_global")
	if type == "" or not ALLOWED_SET_NODE_OPTS[config] then
		http.redirect(api.url("node_list"))
		return
	end
	if type ~= "@global[0]" then
		local tsec = uci_get(type)
		if not tsec or (tsec[".type"] ~= "nodes" and tsec[".type"] ~= "socks" and tsec[".type"] ~= "simple_shunt_rule") then
			http.redirect(api.url("node_list"))
			return
		end
	end
	if type == "@global[0]" then
		local node_protocol = uci_get(section, "protocol")
		if node_protocol == "_shunt" then
			local simple_util = require "luci.kwall.util_simple_shunt"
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
			local dns_mode = uci_get(type, "dns_mode")
			if dns_mode ~= "sing-box" then
				uci_set(type, "dns_mode", "sing-box")
				local cur_dm = uci_get(type, "v2ray_dns_mode")
				if not cur_dm or cur_dm == "" then
					uci_set(type, "v2ray_dns_mode", "doh")
				end
				if not uci_get(type, "remote_dns_doh") then
					uci_set(type, "remote_dns_doh", api.is_returnhome_mode() and "https://223.5.5.5/dns-query" or "https://cloudflare-dns.com/dns-query,1.1.1.1")
				end
			end
		else
			local has_sb = api.finded_com("sing-box")
			local new_dns_mode = has_sb and "sing-box" or "tcp"
			if (uci_get(type, "dns_mode") or "") ~= new_dns_mode then
				uci_set(type, "dns_mode", new_dns_mode)
				local cur_dm = uci_get(type, "v2ray_dns_mode")
				if new_dns_mode == "sing-box" and (not cur_dm or cur_dm == "") then
					uci_set(type, "v2ray_dns_mode", "doh")
				end
			end
		end
	else
		if config == "default_node" then
			uci_del(type, "default_node_auto")
		end
	end
	if type == "@global[0]" and config == "node" and api.set_mode_override then
		pcall(api.set_mode_override, "restore")
	end
	if enable_global == "1" then
		uci_set("@global[0]", "enabled", "1")
	end
	uci_set(type, config, section)
	uci_save(true, true)
	local ref = (http.getenv("HTTP_REFERER") or ""):gsub("[\r\n]", "")
	local ref_path = ref:match("^https?://[^/]+(/.*)$") or ref
	if ref_path ~= "" and ref_path:sub(1, 1) == "/" and ref_path:sub(2, 2) ~= "/"
		and ref_path:find("/" .. appname, 1, true) and not ref_path:find("/" .. appname .. "/log", 1, true) then
		http.redirect(ref_path)
	else
		http.redirect(api.url("node_list"))
	end
end

local function copy_node()
	local section = http.formvalue("section")
	local is_ajax = (http.formvalue("ajax") == "1")
	local sec = section and uci_get(section)
	if not sec or sec.protocol == "_shunt" then
		if is_ajax then
			http_write_json({ ok = false, message = "invalid_node" })
		else
			http.redirect(api.url("node_list"))
		end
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
	if is_ajax then
		http_write_json({
			ok = true,
			id = uid,
			redirect = api.url("node_config", uid),
		})
		return
	end
	http.redirect(api.url("node_config", uid))
end

local function clear_all_nodes()
	pcall(function()
		require("luci.kwall.ctrl_maintain").save_auto_snapshot("pre_clear_nodes", false)
	end)
	if api.set_mode_override then pcall(api.set_mode_override, "restore") end
	uci_set('@global[0]', "enabled", "0")
	uci_set('@global[0]', "socks_enabled", "0")
	uci_del('@global[0]', "node")
	uci_del('@global[0]', "udp_node")
	uci_del('@global[0]', "failover_backup_nodes")
	uci_foreach("lan_acl", function(la)
		if la.node and la.node ~= "default" then uci_del(la[".name"], "node") end
	end)
	uci_foreach("socks", function(t)
		uci_del(t[".name"])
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
		local preproxy_removed = t.preproxy_node and selected[t.preproxy_node]
		local to_node_removed = t.to_node and selected[t.to_node]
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
					subscription_groups[t.group:lower()] = true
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
	if selected[global_sec.udp_node] then
		uci_del("@global[0]", "udp_node")
	end
	remove_selected_from_list(global_sec, "failover_backup_nodes", "@global[0]")
	if api.read_mode_override and api.set_mode_override then
		local mo_p = api.read_mode_override()
		if mo_p and mo_p.active and (selected[mo_p.leaf_node] or selected[mo_p.saved_node]) then
			pcall(api.set_mode_override, "restore")
		end
	end
	uci_foreach("lan_acl", function(la)
		if selected[la.node] then
			uci_del(la[".name"], "node")
		end
	end)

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
				uci_set(id, "node", "default")
				uci_set(id, "enabled", "0")
			end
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
		if t.remark and subscription_groups[t.remark:lower()] then
			uci_del(t[".name"], "md5")
		end
	end)

	for _, id in ipairs(nodes_to_delete) do
		uci_del(id)
	end
	return #nodes_to_delete
end

local function list_contains_id(val, target_id)
	if not val or not target_id then return false end
	if type(val) == "table" then
		for _, v in ipairs(val) do
			if v == target_id then return true end
		end
		return false
	end
	for tok in tostring(val):gmatch("%S+") do
		if tok == target_id then return true end
	end
	return false
end

local function scan_selected_node_refs(selected)
	if type(selected) ~= "table" or not next(selected) then
		return {}
	end
	local roles_by_id = {}
	local order_ids = {}
	local remark_by_id = {}

	local function add_role(nid, role_str)
		if not nid or not selected[nid] then return end
		if not roles_by_id[nid] then
			roles_by_id[nid] = {}
			order_ids[#order_ids + 1] = nid
		end
		for _, ex in ipairs(roles_by_id[nid]) do
			if ex == role_str then return end
		end
		roles_by_id[nid][#roles_by_id[nid] + 1] = role_str
	end

	uci_foreach("nodes", function(t)
		local id = t[".name"]
		if selected[id] then
			if t.protocol ~= "_shunt" then
				local rmk = (t.remarks and t.remarks ~= "") and t.remarks or api.get_node_remarks(t)
				remark_by_id[id] = (rmk and rmk ~= "") and rmk or id
			end
			return
		end
		local t_name = t.remarks or id
		if t.protocol == "_shunt" then
			if selected[t.default_node] then
				add_role(t.default_node, i18n.translate("Simple Shunt Default Outbound"))
			end
			if type(t.default_fallback_nodes) == "table" or type(t.default_fallback_nodes) == "string" then
				for sid in pairs(selected) do
					if list_contains_id(t.default_fallback_nodes, sid) then
						add_role(sid, i18n.translate("Simple Shunt Fallback Pool"))
					end
				end
			end
			if selected[t.default_proxy_tag] then
				add_role(t.default_proxy_tag, i18n.translate("Simple Shunt Default Preproxy"))
			end
			if selected[t.ruleset_download_detour] then
				add_role(t.ruleset_download_detour, i18n.translate("Rule-Set Download Detour"))
			end
		else
			if t.chain_proxy == "1" and selected[t.preproxy_node] then
				add_role(t.preproxy_node, i18n.translate("Preproxy of Node") .. " [" .. t_name .. "]")
			elseif t.chain_proxy == "2" and selected[t.to_node] then
				add_role(t.to_node, i18n.translate("Landing of Node") .. " [" .. t_name .. "]")
			end
			if t.protocol == "_urltest" and t.urltest_node then
				for sid in pairs(selected) do
					if list_contains_id(t.urltest_node, sid) then
						add_role(sid, "URLTest [" .. t_name .. "]")
					end
				end
			end
		end
	end)

	local gsec = uci_get("@global[0]") or {}
	if selected[gsec.node] then
		add_role(gsec.node, i18n.translate("Global Primary Node"))
	end
	if selected[gsec.udp_node] then
		add_role(gsec.udp_node, i18n.translate("UDP Node"))
	end
	if gsec.failover_backup_nodes then
		for sid in pairs(selected) do
			if list_contains_id(gsec.failover_backup_nodes, sid) then
				add_role(sid, i18n.translate("Smart Optimal Backup Pool"))
			end
		end
	end
	if api.read_mode_override then
		local mo_r = api.read_mode_override()
		if mo_r and mo_r.active and selected[mo_r.leaf_node] then
			add_role(mo_r.leaf_node, i18n.translate("Global Active Node"))
		end
	end
	uci_foreach("lan_acl", function(la)
		if selected[la.node] then
			add_role(la.node, "LAN ACL [" .. tostring(la.remarks or la.source or la[".name"]) .. "]")
		end
	end)

	uci_foreach("simple_shunt_rule", function(r)
		local r_lbl = r.remarks or r[".name"] or ""
		if selected[r.node] then
			add_role(r.node, i18n.translate("Shunt Channel") .. " [" .. r_lbl .. "]")
		end
		if selected[r.proxy_tag] then
			add_role(r.proxy_tag, i18n.translate("Shunt Preproxy") .. " [" .. r_lbl .. "]")
		end
		if r.fallback_nodes then
			for sid in pairs(selected) do
				if list_contains_id(r.fallback_nodes, sid) then
					add_role(sid, i18n.translate("Shunt Fallback") .. " [" .. r_lbl .. "]")
				end
			end
		end
	end)

	uci_foreach("subscribe_list", function(t)
		local s_lbl = t.remark or t[".name"] or ""
		if t.chain_proxy == "1" and selected[t.preproxy_node] then
			add_role(t.preproxy_node, i18n.translate("Subscription Preproxy") .. " [" .. s_lbl .. "]")
		elseif t.chain_proxy == "2" and selected[t.to_node] then
			add_role(t.to_node, i18n.translate("Subscription Landing") .. " [" .. s_lbl .. "]")
		end
	end)

	uci_foreach("socks", function(t)
		local p_lbl = t.port or t[".name"] or ""
		if selected[t.node] then
			add_role(t.node, "Socks [:" .. p_lbl .. "]")
		end
		if t.autoswitch_backup_node then
			for sid in pairs(selected) do
				if list_contains_id(t.autoswitch_backup_node, sid) then
					add_role(sid, "Socks Failover [:" .. p_lbl .. "]")
				end
			end
		end
	end)

	local out = {}
	for _, nid in ipairs(order_ids) do
		if remark_by_id[nid] then
			out[#out + 1] = {
				id = nid,
				remark = remark_by_id[nid],
				roles = roles_by_id[nid],
			}
		end
	end
	return out
end

local function delete_select_nodes()
	local ids = http.formvalue("ids") or ""
	local redirect = http.formvalue("redirect")
	local force = (http.formvalue("force") == "1")
	local selected = {}
	for id in ids:gmatch("[^,]+") do
		if id ~= "" then
			selected[id] = true
		end
	end
	local ref_items = scan_selected_node_refs(selected)
	if redirect ~= "1" and not force and #ref_items > 0 then
		http_write_json({
			ok = true,
			need_confirm = true,
			ref_items = ref_items,
		})
		return
	end
	local deleted_cnt = purge_nodes_and_cleanup_refs(selected)
	if deleted_cnt == 0 then
		if redirect == "1" then
			http.redirect(api.url("node_list"))
		else
			http_write_json({ ok = true, deleted = 0 })
		end
		return
	end
	if redirect == "1" then
		uci_save()
		http.redirect(api.url("node_list"))
	else
		local uci_cnt = persist_uci_without_procd_reload()
		local reloaded = false
		local need_reload = (#ref_items > 0)
			or selected[api.get_cache_var("ACL_GLOBAL_node") or ""]
			or selected[api.get_cache_var("socks_failover") or ""]
			or selected[api.get_cache_var("FAILOVER_MAIN_NODE") or ""]
		if need_reload then
			reloaded = trigger_background_service_reload()
			if not reloaded and uci_get("@global[0]", "socks_enabled") == "1" then
				luci.sys.call("(/etc/init.d/kwall restart) </dev/null >/dev/null 2>&1 &")
				reloaded = true
			end
		end
		http_write_json({ ok = true, deleted = deleted_cnt, reloaded = reloaded, uci_changes_count = uci_cnt })
	end
end

local function get_node()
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

local function reassign_group()
	local ids = http.formvalue("ids") or ""
	local group = api.trim(http.formvalue("group") or "default")
	local changed = false
	for id in ids:gmatch("([^,%s]+)") do
		if id:match("^[%w_%-]+$") and uci_get(id) then
			if group ~= "" and group ~= "default" then
				uci_set(id, "group", group)
			else
				uci_del(id, "group")
			end
			changed = true
		end
	end
	if changed then
		persist_uci_without_procd_reload()
	end
	http_write_json({ status = "ok" })
end

local function subscribe_del_node()
	local remark = http.formvalue("remark")
	if remark and remark ~= "" then
		luci.sys.call("lua /usr/share/" .. appname .. "/subscribe.lua truncate " .. luci.util.shellquote(remark) .. " > /dev/null 2>&1")
	end
	http.status(200, "OK")
end

local function subscribe_del_all()
	luci.sys.call("lua /usr/share/" .. appname .. "/subscribe.lua truncate > /dev/null 2>&1")
	http.status(200, "OK")
end

local PROTO_PRETTY_MAP = {
	vless = "VLESS", vmess = "VMess", trojan = "Trojan",
	ss = "Shadowsocks", ssr = "SSR",
	hysteria2 = "Hysteria2", hy2 = "Hysteria2",
	tuic = "TUIC", anytls = "AnyTLS", wireguard = "WireGuard",
	warp = "WARP", masque = "MASQUE", socks = "SOCKS5", socks5 = "SOCKS5",
	http = "HTTP", https = "HTTPS", ssh = "SSH", naive = "NaiveProxy",
	shadowtls = "ShadowTLS",
}

local function init_new_subscribe_defaults(sid, remark, clean_url)
	uci:section(c_config, "subscribe_list", sid)
	uci_set(sid, "remark", remark)
	uci_set(sid, "url", clean_url)
	uci_set(sid, "sub_auto_dns", "1")
	uci_set(sid, "update_week_mode", "7")
	uci_set(sid, "update_time_mode", "04:30")
	uci_set(sid, "update_interval_mode", "12")
	uci_set(sid, "filter_keyword_mode", "5")
	uci_set(sid, "post_update_workflow", "global")
end

local function normalize_and_validate_sub_url(raw_url, csc_env, allow_local_file)
	local u = api.trim(tostring(raw_url or "")):gsub("%z", "")
	if u == "" then
		return nil, "", false, false, i18n.translate("Subscribe URL cannot be empty.")
	end
	if allow_local_file and fs.access(u) then
		return u, "", false, false, nil
	end
	csc_env = csc_env or get_csc_env()
	local uw_name, uw_flag, uw_named = "", false, false
	if csc_env.unwrap_import_url then
		local uw = csc_env.unwrap_import_url(u)
		if uw and uw.url and uw.url ~= "" then
			u = uw.url
			uw_name = uw.name or ""
			uw_flag = uw.unwrapped and true or false
			uw_named = uw.named and true or false
		end
	end
	if csc_env.normalize_malformed_sub_url then
		u = csc_env.normalize_malformed_sub_url(u)
	end
	if not u:lower():find("^https?://") or u:find("[\r\n%z%s]") then
		return nil, "", false, false, i18n.translate("Must be a valid HTTP(S) URL.")
	end
	if api.is_ssrf_local_or_private_url(u) then
		return nil, "", false, false, i18n.translate("Local or private LAN addresses are not permitted for subscription preview.")
	end
	return u, uw_name, uw_flag, uw_named, nil
end

local function upsert_subscribe_item(section, remark, current_url)
	if not section or not section:match("^[%w_%-]+$") then
		return false, i18n.translate("Subscribe URL cannot be empty.")
	end
	local existing = uci_get(section)
	current_url = (current_url or ""):gsub("%s+", ""):gsub("%z", "")
	if current_url == "" and existing and existing.url then
		current_url = tostring(existing.url):gsub("%s+", ""):gsub("%z", "")
	end
	local clean_u, _, _, _, u_err = normalize_and_validate_sub_url(current_url, nil, true)
	if not clean_u then
		return false, u_err
	end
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
		init_new_subscribe_defaults(section, remark, clean_u)
	else
		if existing.remark and existing.remark ~= remark then
			api.sync_renamed_sub_group(existing.remark, remark)
		end
		if existing.remark ~= remark or existing.url ~= clean_u then
			uci_set(section, "remark", remark)
			uci_set(section, "url", clean_u)
			uci_del(section, "md5")
		end
	end
	return true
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

local function subscribe_status()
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
	local qs_info = nil
	if not running and (state == "ok" or state == "warn") then
		local qs_path = api.CACHE_PATH .. "/quickstart_last.json"
		if fs.access(qs_path) then
			local ok_q, parsed_q = pcall(jsonParse, fs.readfile(qs_path) or "")
			if ok_q and type(parsed_q) == "table" and (os.time() - (tonumber(parsed_q.ts) or 0)) <= 120 then
				qs_info = parsed_q
			end
			api.remove(qs_path)
		end
	end
	local sub_remarks = nil
	if not running and state ~= "idle" then
		sub_remarks = {}
		pcall(function() uci:load(c_config) end)
		uci_foreach("subscribe_list", function(s)
			if s[".name"] and s.remark and s.remark ~= "" then
				sub_remarks[s[".name"]] = s.remark
			end
		end)
	end
	http_write_json({ running = running, status = state, log = log_txt, quickstart = qs_info, sub_remarks = sub_remarks })
end

local function subscribe_manual()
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
	uci_save(true, false)
	local once_direct = (http.formvalue("once_direct") == "1") and " once_direct" or ""
	start_manual_subscribe("start " .. util.shellquote(section) .. " manual" .. once_direct)
	http_write_json({ success = true, msg = "Subscribe triggered." })
end

local function subscribe_manual_all()
	local sections = http.formvalue("sections") or ""
	local urls = http.formvalue("urls") or ""
	local remarks_json = http.formvalue("remarks_json") or ""
	if sections == "" and urls == "" then
		local has_sub = false
		uci_foreach("subscribe_list", function(s)
			if s.url and api.trim(s.url) ~= "" then
				has_sub = true
				return false
			end
		end)
		if not has_sub then
			http_write_json({ success = false, msg = i18n.translate("Subscribe URL cannot be empty.") })
			return
		end
		local once_d = (http.formvalue("once_direct") == "1") and " once_direct" or ""
		start_manual_subscribe("start all manual" .. once_d)
		http_write_json({ success = true, msg = "Subscribe triggered." })
		return
	end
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
	uci_save(true, false)
	local once_d2 = (http.formvalue("once_direct") == "1") and " once_direct" or ""
	start_manual_subscribe("start all manual" .. once_d2)
	http_write_json({ success = true, msg = "Subscribe triggered." })
end

local function resolve_cert_probe_params()
	local id = api.trim(http.formvalue("id") or "")
	local address = api.trim(http.formvalue("address") or "")
	local port_raw = api.trim(http.formvalue("port") or "")
	local sni = api.trim(http.formvalue("sni") or "")
	local ntype = api.trim(http.formvalue("type") or "")
	local protocol = api.trim(http.formvalue("protocol") or "")

	if id ~= "" and uci_get(id) then
		if address == "" then address = api.trim(uci_get(id, "address") or "") end
		if port_raw == "" then port_raw = api.trim(uci_get(id, "port") or "") end
		if sni == "" then sni = api.trim(uci_get(id, "tls_serverName") or "") end
		if ntype == "" then ntype = api.trim(uci_get(id, "type") or "") end
		if protocol == "" then protocol = api.trim(uci_get(id, "protocol") or "") end
	end
	local port = tonumber(port_raw:match("^(%d+)") or port_raw) or 0
	sni = (sni ~= "") and sni or address
	local h3, timeout = false, 8
	if protocol == "hysteria2" or ntype == "Hysteria2" or protocol == "tuic" or protocol == "masque" then
		h3 = true
		timeout = 15
		if port == 0 and id ~= "" then
			local hop = http.formvalue("hop") or uci_get(id, "hysteria2_hop") or "0"
			port = tonumber(tostring(hop):match("^%s*(%d+)")) or 0
		end
	end
	return address, port, sni, timeout, h3
end

local function fetch_certsha256()
	local address, port, sni, timeout, h3 = resolve_cert_probe_params()
	if address == "" or not port or port == 0 then
		http_write_json({ code = 0, msg = i18n.translate("Please fill in a valid Server Address and Port first.") })
		return
	end
	local info = api.fetch_cert_details and api.fetch_cert_details(address, port, sni, timeout, h3) or nil
	local data = (info and info.cert_sha256 ~= "" and info.cert_sha256) or api.fetch_cert_sha256(address, port, sni, timeout, h3)
	http_write_json(data ~= "" and {
		code = 1,
		data = data,
		spki = info and info.spki_sha256 or "",
		cn = info and info.cn or "",
	} or { code = 0, msg = i18n.translate("Failed to retrieve TLS certificate chain from target host.") })
end

local function fetch_cert_info()
	local address, port, sni, timeout, h3 = resolve_cert_probe_params()
	if address == "" or not port or port == 0 then
		http_write_json({ ok = false, code = 0, msg = i18n.translate("Please fill in a valid Server Address and Port first.") })
		return
	end
	local info = api.fetch_cert_details and api.fetch_cert_details(address, port, sni, timeout, h3) or nil
	if not info then
		http_write_json({ ok = false, code = 0, msg = i18n.translate("Failed to retrieve TLS certificate from target host (check address, port, or HTTP/3 support).") })
		return
	end
	http_write_json({
		ok = true,
		code = 1,
		cn = info.cn or "",
		raw_cn = info.raw_cn or "",
		sans = info.sans or {},
		spki_sha256 = info.spki_sha256 or "",
		cert_sha256 = info.cert_sha256 or "",
	})
end

local function gen_crypto_key()
	local kind = api.trim(http.formvalue("kind") or "")
	local param = api.trim(http.formvalue("param") or "")
	local res = api.gen_crypto_material(kind, param)
	http_write_json(res or { ok = false, message = i18n.translate("Generation failed.") })
end

local function ensure_default_global_node()
	local cur = uci_get("@global[0]", "node") or ""
	if cur ~= "" and uci_get(cur) then
		return cur
	end
	local first_norm = api.select_optimal_quickstart_node()
	if first_norm then
		uci_set("@global[0]", "node", first_norm[".name"])
		api.arm_quickstart_calibration(first_norm[".name"])
		ensure_normal_dns_mode()
		return first_norm[".name"]
	end
	return ""
end

local function select_first_usable_global_node(prefer_groups, exclude_ids)
	local cur_nid = uci_get("@global[0]", "node") or ""
	local cur_sec = (cur_nid ~= "") and uci_get(cur_nid) or nil
	if cur_sec and (cur_sec.protocol == "_shunt" or cur_sec.protocol == "_urltest") then
		local any_norm = api.get_first_normal_node(nil, prefer_groups)
		if any_norm then
			ensure_normal_dns_mode()
			return cur_sec, nil, { total = 1, mode = "virtual" }
		end
		return nil
	end
	local best_norm, best_rtt, stats
	if type(exclude_ids) == "table" and #exclude_ids > 0 then
		best_norm, best_rtt, stats = api.select_optimal_quickstart_node(exclude_ids, prefer_groups)
	end
	if not best_norm then
		best_norm, best_rtt, stats = api.select_optimal_quickstart_node(nil, prefer_groups)
	end
	if best_norm then
		if cur_nid ~= best_norm[".name"] then
			uci_set("@global[0]", "node", best_norm[".name"])
			uci_set("@global[0]", "flush_set", "1")
		end
		api.arm_quickstart_calibration(best_norm[".name"])
		ensure_normal_dns_mode()
		return best_norm, best_rtt, stats
	end
	return nil
end

local function quick_toggle()
	local act = http.formvalue("act") or ""
	if act == "start" then
		local normal_count = 0
		uci_foreach("nodes", function(n)
			if api.has_valid_node_endpoint(n) then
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
		uci_save(true, false)
		luci.sys.call("(/etc/init.d/kwall restart) </dev/null >/dev/null 2>&1 &")
		http_write_json_ok()
		return
	elseif act == "stop" then
		if api.set_mode_override then pcall(api.set_mode_override, "restore") end
		if api.stop_trace_session then pcall(api.stop_trace_session) end
		uci_set("@global[0]", "enabled", "0")
		uci_save(true, false)
		if uci_get("@global[0]", "socks_enabled") == "1" then
			luci.sys.call("(/etc/init.d/kwall restart) </dev/null >/dev/null 2>&1 &")
		else
			luci.sys.call("(/etc/init.d/kwall stop) </dev/null >/dev/null 2>&1 &")
		end
		http_write_json_ok()
		return
	elseif act == "restart" then
		luci.sys.call("(/etc/init.d/kwall restart) </dev/null >/dev/null 2>&1 &")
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

local function is_http_proxy_share_uri(u)
	if not u or not u:lower():find("^https?://") then return false end
	local no_frag = u:gsub("#.*$", "")
	if no_frag:match("^https?://[^/%?#]+@[^/%?#]+/?$") then return true end
	if no_frag:match("^https?://[^/%?#@]+:%d+/?$") then return true end
	return false
end

-- Unified zero-network-fetch payload classifier & sampler shared by smart_import, quick_setup, and preview_subscribe_url
local function inspect_import_payload(raw_text, csc_env, opts)
	opts = type(opts) == "table" and opts or {}
	csc_env = csc_env or get_csc_env()
	local text = api.trim((tostring(raw_text or "")):gsub("^\239\187\191", ""):gsub("\r\n", "\n"):gsub("\r", "\n"))
	if text == "" then
		return { ok = false, kind = "none", message = i18n.translate("Paste a subscription URL, node share links, or Clash / Sing-Box config first.") }
	end

	if csc_env.unwrap_subscription_payload then
		local unwrapped_body = csc_env.unwrap_subscription_payload(text)
		if unwrapped_body and unwrapped_body ~= "" then
			text = unwrapped_body
		end
	end

	local is_wg_conf = (csc_env.detect_wg_quick_format and csc_env.detect_wg_quick_format(text)) and true or false
	local is_json = (text:sub(1, 1) == "{" or text:sub(1, 1) == "[")
	local is_yaml = (not is_json) and (text:find("proxies:%s*[\r\n]") or text:find("^proxies:") or text:find("proxy%-providers:")) and true or false
	local is_surge = (not is_json and not is_yaml and not is_wg_conf and csc_env.detect_surge_surfboard_format and csc_env.detect_surge_surfboard_format(text)) and true or false

	if not (is_wg_conf or is_json or is_yaml or is_surge) and api.extract_importable_links_from_messy_text then
		local extracted = api.extract_importable_links_from_messy_text(text)
		if extracted and #extracted > 0 then
			text = table.concat(extracted, "\n")
		end
	end

	-- 1. Check single or multi-line Subscription URLs (when subscription URL detection is enabled)
	if opts.allow_sub_url ~= false and not (is_wg_conf or is_json or is_yaml or is_surge) then
		local sub_items, seen_sub, all_sub, any_unwrapped, ssrf_err = {}, {}, true, false, nil
		local line_cnt = 0
		for line in text:gmatch("[^\n]+") do
			local s = api.trim(line)
			if s ~= "" and s:sub(1, 1) ~= "#" then
				line_cnt = line_cnt + 1
				local uw = csc_env.unwrap_import_url and csc_env.unwrap_import_url(s) or nil
				local cand_u = (uw and uw.url and uw.url ~= "") and uw.url or nil
				if cand_u and not uw.unwrapped and is_http_proxy_share_uri(s) then
					cand_u = nil
				end
				if cand_u then
					if csc_env.normalize_malformed_sub_url then
						cand_u = csc_env.normalize_malformed_sub_url(cand_u)
					end
					if not cand_u:lower():find("^https?://") or cand_u:find("[\r\n%z%s]") then
						all_sub = false
						break
					elseif api.is_ssrf_local_or_private_url(cand_u) then
						ssrf_err = i18n.translate("Local or private LAN addresses are not permitted for subscription preview.")
						all_sub = false
						break
					elseif not seen_sub[cand_u] then
						seen_sub[cand_u] = true
						if uw and uw.unwrapped then any_unwrapped = true end
						sub_items[#sub_items + 1] = {
							url = cand_u,
							name = (uw and uw.name) or "",
							named = (uw and uw.named) and true or false,
							unwrapped = (uw and uw.unwrapped) and true or false,
						}
					end
				else
					all_sub = false
					break
				end
			end
		end
		if ssrf_err then
			return { ok = false, kind = "none", error_code = "SSRF", message = ssrf_err }
		end
		if all_sub and line_cnt > 0 and #sub_items > 0 then
			local first = sub_items[1]
			local custom_name = api.trim(tostring(opts.custom_name or ""))
			return {
				ok = true,
				kind = "subscription",
				url = first.url,
				name = (custom_name ~= "") and custom_name or first.name,
				named = first.named,
				unwrapped = any_unwrapped,
				count = #sub_items,
				multi = (#sub_items > 1),
				items = sub_items,
			}
		end
	end

	-- 2. Structured config / WG / Surge / Base64 / share URIs (pure memory inspection, zero external curl)
	local format_label = opts.default_format_label or "URI"
	local converted_links = ""
	local skipped = {}

	if is_json then
		format_label = (csc_env.detect_structured_sub_format and csc_env.detect_structured_sub_format(text)) or "Sing-Box JSON"
	elseif is_yaml then
		format_label = "Clash YAML"
	elseif is_wg_conf then
		format_label = "WireGuard .conf"
	elseif is_surge then
		format_label = "Surge / Surfboard"
	else
		local det = csc_env.detect_structured_sub_format and csc_env.detect_structured_sub_format(text) or nil
		if det then format_label = det end
	end

	if is_wg_conf and csc_env.parse_wg_quick_to_links then
		local wg_skip = {}
		local wg_links = csc_env.parse_wg_quick_to_links(text, (opts.custom_name and opts.custom_name ~= "" and opts.custom_name or nil), function(nm, why)
			wg_skip[#wg_skip + 1] = { name = tostring(nm or ""), reason = tostring(why or "") }
		end)
		if wg_links and #wg_links > 0 then
			converted_links = table.concat(wg_links, "\n")
		end
		skipped = wg_skip
	elseif csc_env.parseClashNode and format_label ~= "URI" and format_label ~= "Base64 / URI" then
		local c_out, _, c_skip = csc_env.parseClashNode(text, opts.group or "preview", false, function() return nil, "preview_deferred" end)
		if c_out and c_out ~= "" and c_out ~= text then
			converted_links = c_out
		end
		skipped = c_skip or {}
	end

	local provider_cnt = 0
	if format_label == "Clash YAML" then
		for _ in text:gmatch("[\r\n]%s+url:%s*['\"]?https?://") do
			provider_cnt = provider_cnt + 1
		end
	end

	if converted_links == "" then
		local candidate = text
		if not candidate:find("://", 1, true) then
			local ok_b, dec = pcall(api.base64Decode, candidate)
			if ok_b and dec and dec:find("://", 1, true) then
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

	local p_mode = api.trim(tostring(opts.filter_protocol_mode or "0"))
	local p_list = opts.filter_protocol_list or ""
	local r_pfx = tostring(opts.remark_prefix or "")
	local total_nodes = 0
	local proto_counts, proto_order, samples = {}, {}, {}

	for ln in tostring(converted_links):gmatch("[^\r\n]+") do
		local cl = api.trim(ln)
		if cl ~= "" then
			local raw_p = (cl:match("^([%w%+%-]+)://") or "other"):lower()
			if p_mode == "0" or not api.passes_sub_protocol_filter or api.passes_sub_protocol_filter(raw_p, p_mode, p_list) then
				total_nodes = total_nodes + 1
				local plbl = PROTO_PRETTY_MAP[raw_p] or raw_p:upper()
				if not proto_counts[plbl] then
					proto_counts[plbl] = 0
					proto_order[#proto_order + 1] = plbl
				end
				proto_counts[plbl] = proto_counts[plbl] + 1
				if #samples < 5 then
					local nm = api.UrlDecode(cl:match("#(.*)$") or "")
					if nm == "" and raw_p == "vmess" then
						local ok_v, vj = pcall(jsonParse, api.base64Decode(cl:sub(9)) or "")
						if ok_v and type(vj) == "table" and vj.ps then nm = tostring(vj.ps) end
					end
					local base_nm = (nm ~= "") and nm or (plbl .. "-" .. tostring(total_nodes))
					if r_pfx ~= "" and api.apply_sub_remark_prefix then
						base_nm = api.apply_sub_remark_prefix(base_nm, r_pfx)
					end
					samples[#samples + 1] = base_nm
				end
			else
				skipped[#skipped + 1] = raw_p
			end
		end
	end

	local protos_list = {}
	for _, pk in ipairs(proto_order) do
		protos_list[#protos_list + 1] = pk .. " ×" .. tostring(proto_counts[pk])
	end

	if total_nodes == 0 and provider_cnt == 0 then
		return {
			ok = false,
			kind = "none",
			format = format_label,
			skipped_count = #skipped,
			message = i18n.translate("No recognizable subscription URL, proxy share links, Clash YAML, or Sing-Box outbounds found."),
		}
	end

	return {
		ok = true,
		kind = "nodes",
		format = format_label,
		is_wg_conf = is_wg_conf,
		normalized_text = text,
		converted_links = converted_links,
		count = total_nodes,
		provider_count = provider_cnt,
		skipped_count = #skipped,
		protocols = protos_list,
		samples = samples,
	}
end

local function write_unified_import_json(ok_flag, payload)
	local data = type(payload) == "table" and payload or {}
	local out = {
		ok = ok_flag and true or false,
		code = ok_flag and 1 or 0,
		data = data,
	}
	for k, v in pairs(data) do
		if out[k] == nil then out[k] = v end
	end
	http_write_json(out)
end

-- Unified chunked / direct import apply engine powering both quick_setup and smart_import(mode=apply)
local function execute_unified_import_apply(default_trigger_sub)
	local chunk = http.formvalue("chunk")
	local raw = nil
	if chunk ~= nil then
		local raw_uid = tostring(http.formvalue("upload_id") or "")
		local upload_id = raw_uid:match("^[%w_%-]+$")
		if upload_id and #upload_id > 36 then upload_id = upload_id:sub(1, 36) end
		local tmp_file = upload_id and ("/tmp/kwl_qs_" .. upload_id .. ".tmp") or "/tmp/kwl_quick_setup.tmp"
		local chunk_index = tonumber(http.formvalue("chunk_index"))
		local total_chunks = tonumber(http.formvalue("total_chunks"))
		if chunk_index == nil or total_chunks == nil or chunk_index < 0 or total_chunks < 1 or total_chunks > 512 or chunk_index >= total_chunks then
			write_unified_import_json(false, { message = "Invalid request" })
			return
		end
		if chunk_index == 0 then
			local now_ts = os.time()
			local iter = fs.dir("/tmp")
			if iter then
				for fn in iter do
					if fn:match("^kwl_qs_[%w_%-]+%.tmp$") and ("/tmp/" .. fn) ~= tmp_file then
						local mt = fs.stat("/tmp/" .. fn, "mtime") or 0
						if mt > 0 and (now_ts - mt) > 600 then pcall(fs.remove, "/tmp/" .. fn) end
					end
				end
			end
		end
		local fp = io.open(tmp_file, (chunk_index == 0) and "wb" or "ab")
		if not fp then
			write_unified_import_json(false, { message = "Failed to write temporary buffer" })
			return
		end
		fp:write(chunk)
		fp:close()
		if chunk_index + 1 < total_chunks then
			write_unified_import_json(true, { status = "chunk" })
			return
		end
		raw = fs.readfile(tmp_file) or ""
		api.remove(tmp_file)
	else
		raw = http.formvalue("content") or ""
	end

	local group = api.trim(http.formvalue("group") or "")
	local custom_name = api.trim(http.formvalue("remark") or "")
	local auto_start = (http.formvalue("auto_start") == "1")
	local trig_param = http.formvalue("trigger_fetch")
	local csc_env = get_csc_env()
	local inspected = inspect_import_payload(raw, csc_env, {
		group = group,
		custom_name = custom_name,
	})

	if not inspected.ok then
		write_unified_import_json(false, {
			kind = "none",
			error_code = inspected.error_code,
			message = (inspected.error_code == "SSRF") and inspected.message or i18n.translate("Please enter the correct link."),
		})
		return
	end

	if inspected.kind == "subscription" then
		local sids, subs_out = {}, {}
		local any_new = false
		for idx, it in ipairs(inspected.items) do
			local matched_sid = nil
			uci_foreach("subscribe_list", function(s)
				if s.url == it.url then
					matched_sid = s[".name"]
					return false
				end
			end)
			if matched_sid then
				uci_del(matched_sid, "md5")
				sids[#sids + 1] = matched_sid
				subs_out[#subs_out + 1] = {
					id = matched_sid,
					remark = uci_get(matched_sid, "remark") or it.name or matched_sid,
					url = it.url,
					existed = true,
				}
			else
				any_new = true
				local sid = nil
				for _ = 1, 12 do
					local cand = "sub_" .. api.gen_random_char(6)
					if not uci_get(cand) then sid = cand; break end
				end
				sid = sid or ("sub_" .. tostring(os.time() % 1000000))
				local base_pref = (custom_name ~= "" and custom_name)
					or (group ~= "" and group:lower() ~= "default" and group)
					or (it.name ~= "" and it.name)
					or ""
				local hint = (#inspected.items == 1) and base_pref or (base_pref ~= "" and (base_pref .. "_" .. tostring(idx)) or "")
				local rmk = gen_unique_sub_remark(hint)
				init_new_subscribe_defaults(sid, rmk, it.url)
				sids[#sids + 1] = sid
				subs_out[#subs_out + 1] = {
					id = sid,
					remark = rmk,
					url = it.url,
					existed = false,
				}
			end
		end
		local rem_changes = persist_uci_without_procd_reload()
		if any_new then
			luci.sys.call("(/usr/share/kwall/app.sh start_crontab) </dev/null >/dev/null 2>&1 &")
		end
		local should_trigger = (trig_param == "1") or (trig_param == nil and (default_trigger_sub or auto_start or #sids > 1))
		if should_trigger then
			local sid_arg = util.shellquote(table.concat(sids, ","))
			local qs_arg = auto_start and " quickstart" or ""
			start_manual_subscribe("start " .. sid_arg .. " manual" .. qs_arg)
		end
		local first_sub = subs_out[1] or {}
		local target_redir = auto_start and api.url("settings") or api.url("node_list")
		write_unified_import_json(true, {
			mode = "subscribe",
			kind = "subscription",
			redirect = target_redir,
			sub_id = first_sub.id,
			sub_ids = sids,
			subs = subs_out,
			remark = first_sub.remark,
			url = first_sub.url,
			existed = (first_sub.existed == true),
			triggered = should_trigger,
			uci_changes_count = rem_changes,
		})
		return
	end

	-- Node payload import: pass raw structured payload directly to subscribe.lua add (direct_mode = true, zero lossy URI re-encoding)
	local before_count = 0
	local pre_existing_ids = {}
	uci_foreach("nodes", function(n)
		if api.has_valid_node_endpoint(n) then
			before_count = before_count + 1
			if n[".name"] then pre_existing_ids[#pre_existing_ids + 1] = n[".name"] end
		end
	end)

	local payload_to_write = inspected.normalized_text
	if inspected.is_wg_conf and (custom_name ~= "" or (group ~= "" and group:lower() ~= "default")) and csc_env.parse_wg_quick_to_links then
		local wg_links = csc_env.parse_wg_quick_to_links(payload_to_write, (custom_name ~= "" and custom_name or group))
		if wg_links and #wg_links > 0 then
			payload_to_write = table.concat(wg_links, "\n")
		end
	end

	local link_file = "/tmp/kwall_links_" .. api.gen_random_char(6) .. ".conf"
	fs.writefile(link_file, payload_to_write)
	local grp = (group ~= "" and group:lower() ~= "default") and group or "default"
	luci.sys.call("lua /usr/share/" .. appname .. "/subscribe.lua add " .. util.shellquote(grp) .. " " .. util.shellquote(link_file) .. " >/dev/null 2>&1")
	pcall(fs.remove, link_file)
	uci:load(c_config)

	local after_count = 0
	uci_foreach("nodes", function(n)
		if api.has_valid_node_endpoint(n) then after_count = after_count + 1 end
	end)
	local added_cnt = after_count - before_count
	if added_cnt <= 0 then
		write_unified_import_json(false, {
			kind = "nodes",
			message = i18n.translate("No valid nodes were parsed from the input. Please check the link format."),
		})
		return
	end

	if auto_start then
		local pref_grps = (grp ~= "default") and { [grp:lower()] = true } or nil
		local first_norm, best_rtt, qs_stats = select_first_usable_global_node(pref_grps, pre_existing_ids)
		if not first_norm then
			write_unified_import_json(false, {
				kind = "nodes",
				message = i18n.translate("No valid nodes were parsed from the input. Please check the link format."),
			})
			return
		end
		local chosen_lbl = first_norm.remarks or first_norm.address or first_norm[".name"]
		uci_set("@global[0]", "enabled", "1")
		uci_save(true, false)
		luci.sys.call("(/etc/init.d/kwall restart) </dev/null >/dev/null 2>&1 &")
		write_unified_import_json(true, {
			mode = "links",
			kind = "nodes",
			format = inspected.format,
			redirect = api.url("settings"),
			count = added_cnt,
			imported_count = added_cnt,
			group = grp,
			selected_node = chosen_lbl,
			selected_rtt = best_rtt or 0,
			total_pool = (qs_stats and qs_stats.total) or added_cnt,
		})
	else
		local rem_changes = persist_uci_without_procd_reload()
		local list_url = api.url("node_list") .. (grp ~= "default" and ("?group=" .. api.UrlEncode(grp)) or "")
		write_unified_import_json(true, {
			mode = "links",
			kind = "nodes",
			format = inspected.format,
			redirect = list_url,
			count = added_cnt,
			imported_count = added_cnt,
			group = grp,
			uci_changes_count = rem_changes,
		})
	end
end

local function quick_setup()
	execute_unified_import_apply(true)
end


-- [[ Real-Time Connection Stream Viewer & Domain Shunt Diagnostic Engine ]] --

local function node_overview_data()
	local rtt_map = api.read_smart_rtt_map("socks_failover")
	local loc_map = api.read_node_loc_cache()
	local default_acl_on = (api.get_cache_var("ENABLED_DEFAULT_ACL") == "1")
	local proxies_data = default_acl_on and clash_api_request("GET", "/proxies") or nil
	local proxies_map = (proxies_data and type(proxies_data.proxies) == "table") and proxies_data.proxies or nil

	local skipped_map = {}
	if fs.access("/etc/kwall/sub_skipped.json") then
		local sk_raw = fs.readfile("/etc/kwall/sub_skipped.json")
		local sk_tbl = (sk_raw and sk_raw ~= "") and jsonParse(sk_raw) or nil
		if type(sk_tbl) == "table" then skipped_map = sk_tbl end
	end

	local delays_cache = api.read_delays_cache()
	local detect_cache = api.read_detect_cache and api.read_detect_cache() or {}
	local udp_cache = api.read_udp_cache and api.read_udp_cache() or {}
	local speed_cache = api.read_speed_cache and api.read_speed_cache() or {}
	local stall_cache = api.read_stall_cache and api.read_stall_cache() or {}
	local sub_diff_map = api.read_sub_diff_cache and api.read_sub_diff_cache() or {}
	local unlock_nodes_cache = {}
	if api.UNLOCK_NODES_CACHE_PATH and fs.access(api.UNLOCK_NODES_CACHE_PATH) then
		local ok_un, un_tbl = pcall(jsonParse, fs.readfile(api.UNLOCK_NODES_CACHE_PATH) or "")
		if ok_un and type(un_tbl) == "table" then unlock_nodes_cache = un_tbl end
	end
	local sub_diag_map = {}
	local sub_diag_f = (api.SUB_DIAG_FILE and fs.access(api.SUB_DIAG_FILE)) and api.SUB_DIAG_FILE or (api.TMP_PATH .. "/sub_diag.json")
	if fs.access(sub_diag_f) then
		local ok_sd, sd_tbl = pcall(jsonParse, fs.readfile(sub_diag_f) or "")
		if ok_sd and type(sd_tbl) == "table" then sub_diag_map = sd_tbl end
	end
	local loc_detail = api.read_node_loc_detail_cache()
	local locked_nodes = {}
	local security_flags = {}
	local no_udp_nodes = {}
	local group_stats = {}
	local proto_counts = {}
	local total_normal = 0
	local total_tested_ok = 0
	local total_fav_nodes = 0

	uci_foreach("nodes", function(nd)
		local proto = nd.protocol or ""
		if api.has_valid_node_endpoint(nd) then
			total_normal = total_normal + 1
			if nd.is_fav == "1" then total_fav_nodes = total_fav_nodes + 1 end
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
			if nd.add_mode == "2" and nd.user_edited and nd.user_edited ~= "" then
				locked_nodes[nd[".name"]] = nd.user_edited
			end
			if api.audit_node_security then
				local sec_res = api.audit_node_security(nd)
				if sec_res then security_flags[nd[".name"]] = sec_res end
			end
			if api.is_node_udp_unsupported and api.is_node_udp_unsupported(nd) then
				no_udp_nodes[nd[".name"]] = true
			end
			local drec = delays_cache[nd[".name"]]
			if not rec and drec then
				if drec.code == "ok" and tonumber(drec.ms) and tonumber(drec.ms) > 0 then
					local ms = tonumber(drec.ms)
					gs.tested_ok = gs.tested_ok + 1
					total_tested_ok = total_tested_ok + 1
					if gs.best_rtt == 0 or ms < gs.best_rtt then
						gs.best_rtt = ms
						gs.best_remark = nd.remarks or nd[".name"]
					end
				elseif drec.code and drec.code ~= "ok" then
					gs.failed = gs.failed + 1
				end
			end
			local p_lbl = (proto ~= "" and proto:upper()) or (nd.type or "OTHER"):upper()
			proto_counts[p_lbl] = (proto_counts[p_lbl] or 0) + 1
		end
	end)

	local global_post_wf = tostring(uci_get("@global_subscribe[0]", "post_update_workflow") or "1")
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
			post_update_workflow = s.post_update_workflow or "global",
			eff_post_update_workflow = (not s.post_update_workflow or s.post_update_workflow == "" or s.post_update_workflow == "global") and global_post_wf or tostring(s.post_update_workflow),
			filter_discard_list = type(s.filter_discard_list) == "table" and s.filter_discard_list or (s.filter_discard_list and { s.filter_discard_list } or {}),
			filter_keep_list = type(s.filter_keep_list) == "table" and s.filter_keep_list or (s.filter_keep_list and { s.filter_keep_list } or {}),
			access_mode = s.access_mode or "",
			homepage_url = (type(s.homepage_url) == "string" and s.homepage_url:lower():match("^https?://")) and s.homepage_url or "",
			web_page_url = (type(s.homepage_url) == "string" and s.homepage_url:lower():match("^https?://")) and s.homepage_url
				or ((type(s.web_page_url) == "string" and s.web_page_url:lower():match("^https?://")) and s.web_page_url or ""),
			support_url = (type(s.support_url) == "string" and s.support_url:lower():match("^https?://")) and s.support_url or "",
			suggest_interval = s.suggest_interval or "",
			panel_text = s.panel_text or "",
			panel_style = s.panel_style or "info",
			country_filter = s.country_filter or "",
			chain_proxy = s.chain_proxy or "",
			sub_diff = sub_diff_map[sid],
			fail_diag = sub_diag_map[sid] or nil,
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
			active_id = live_raw:match("^spl%-(.+)$") or live_raw:match("^kwl%-fo%-(.+)$") or live_raw:match("^kwl%-live%-(.+)$") or live_raw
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
		service_running = default_acl_on,
		total_nodes = total_normal,
		fav_count = total_fav_nodes,
		tested_ok = total_tested_ok,
		subscriptions = subs,
		global_post_update_workflow = global_post_wf,
		pools = pools,
		protocols = proto_counts,
		delays_cache = delays_cache,
		detect_cache = detect_cache,
		udp_cache = udp_cache,
		speed_cache = speed_cache,
		stall_cache = stall_cache,
		unlock_cache = unlock_nodes_cache,
		no_udp_nodes = no_udp_nodes,
		dangling_refs = api.scan_dangling_node_references and api.scan_dangling_node_references() or nil,
		security_flags = security_flags,
		loc_detail = loc_detail,
		locked_nodes = locked_nodes,
		server_now = os.time() or 0,
	})
end

local function preview_node_outbound()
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
		if core_type == "Hysteria2" then
			node_tbl.type = "sing-box"
			node_tbl.protocol = "hysteria2"
			node_tbl.tls = "1"
			core_type = "sing-box"
		elseif core_type == "Naiveproxy" then
			node_tbl.type = "sing-box"
			if node_tbl.protocol == "quic" then node_tbl.naive_quic = "1" end
			node_tbl.protocol = "naive"
			node_tbl.tls = "1"
			core_type = "sing-box"
		end
		do
			local util_sb = require "luci.kwall.util_sing-box"
			local preview_tag = (node_tbl.remarks and node_tbl.remarks ~= "") and node_tbl.remarks or (node_tbl[".name"] or "preview")
			local ob = util_sb.gen_outbound(nil, node_tbl, preview_tag, { raw_tag = true }, true)
			if type(ob) == "table" then
				if tostring(node_tbl.chain_proxy or "") == "3" and node_tbl.outbound_iface and node_tbl.outbound_iface ~= "" then
					ob.detour = nil
					ob.bind_interface = node_tbl.outbound_iface
				end
				for k, _ in pairs(ob) do
					if type(k) == "string" and k:sub(1, 1) == "_" then
						ob[k] = nil
					end
				end
				if ob.type == "wireguard" or ob.type == "warp" or ob.type == "masque-client" then
					local eps = util_sb.extract_endpoints({ ob }, {})
					if eps and eps[1] then return eps[1] end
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
	local chain_adv = nil
	local cp_mode = tostring(node_tbl.chain_proxy or "")
	if cp_mode == "1" and node_tbl.preproxy_node and node_tbl.preproxy_node ~= "" then
		local fsec = uci_get(node_tbl.preproxy_node)
		if fsec and type(api.assess_chain_protocol_compat) == "function" then
			chain_adv = api.assess_chain_protocol_compat(fsec, node_tbl)
		end
	elseif cp_mode == "2" and node_tbl.to_node and node_tbl.to_node ~= "" then
		local lsec = uci_get(node_tbl.to_node)
		if lsec and type(api.assess_chain_protocol_compat) == "function" then
			chain_adv = api.assess_chain_protocol_compat(node_tbl, lsec)
		end
	end
	http_write_json({
		ok = true,
		core = core_type,
		json = jsonStringify(res, true),
		chain_advisory = chain_adv,
	})
end


-- [[ NextBox-Inspired Zero-Complexity Enhancements: Static Dry-Run, Safe Dedupe, Redacted Diagnostics, Unlock Matrix & 6-Dim Fault Attribution ]] --

local DUP_IGNORE_KEYS = {
	[".name"] = true, [".type"] = true, [".index"] = true, [".anonymous"] = true,
	remarks = true, group = true, add_mode = true, add_from = true,
	ping = true, tcping = true, urltest = true,
	user_edited = true, sub_orig = true, is_fav = true,
}

local function calc_node_conn_fingerprint(n)
	if type(n) ~= "table" then return nil end
	local proto = tostring(n.protocol or "")
	if proto == "" or proto:sub(1, 1) == "_" then return nil end
	if n.chain_proxy and n.chain_proxy ~= "" and n.chain_proxy ~= "0" then return nil end
	local addr = api.trim(tostring(n.address or "")):lower()
	if addr == "" and not api.is_auto_endpoint_node(n) then return nil end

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
	mark(api.get_cache_var("FAILOVER_MAIN_NODE"))
	local fo_baks = uci_get("@global[0]", "failover_backup_nodes")
	if type(fo_baks) == "table" then
		for _, x in ipairs(fo_baks) do mark(x) end
	elseif type(fo_baks) == "string" then
		for x in fo_baks:gmatch("%S+") do mark(x) end
	end
	uci_foreach("nodes", function(n)
		if n.protocol == "_shunt" then
			mark(n.default_node)
			mark(n.default_proxy_tag)
			mark(n.ruleset_download_detour)
			if type(n.default_fallback_nodes) == "table" then
				for _, x in ipairs(n.default_fallback_nodes) do mark(x) end
			end
		elseif n.protocol == "_urltest" then
			if type(n.urltest_node) == "table" then
				for _, x in ipairs(n.urltest_node) do mark(x) end
			end
		end
		mark(n.preproxy_node)
		mark(n.to_node)
	end)
	uci_foreach("subscribe_list", function(sub)
		mark(sub.preproxy_node)
		mark(sub.to_node)
	end)
	uci_foreach("simple_shunt_rule", function(r)
		mark(r.node)
		mark(r.proxy_tag)
		if type(r.fallback_nodes) == "table" then
			for _, x in ipairs(r.fallback_nodes) do mark(x) end
		end
	end)
	uci_foreach("socks", function(s)
		mark(s.node)
		if type(s.autoswitch_backup_node) == "table" then
			for _, x in ipairs(s.autoswitch_backup_node) do mark(x) end
		end
	end)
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
		local is_sub = (tostring(n.add_mode or "0") == "2")
		local has_lock = (n.user_edited and n.user_edited ~= "") and true or false
		-- Prefer active subscription nodes over manual copies (Linker duplines philosophy)
		-- so provider updates continue seamlessly without re-spawning duplicates, while rebinding all refs
		if is_sub then
			if refs[nid] then return 0 end
			if has_lock then return 1 end
			return 2
		end
		if refs[nid] then return 3 end
		return 4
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

local function find_dup_nodes()
	local sets, total_drop = scan_duplicate_node_sets()
	http_write_json({
		ok = true,
		set_count = #sets,
		drop_count = total_drop,
		sets = sets,
	})
end

local function delete_dup_nodes()
	local sets, total_drop = scan_duplicate_node_sets()
	if total_drop == 0 then
		http_write_json({ ok = true, removed = 0 })
		return
	end
	pcall(function()
		require("luci.kwall.ctrl_maintain").save_auto_snapshot("pre_dedup", false)
	end)
	local remap = {}
	for _, s in ipairs(sets) do
		for _, d in ipairs(s.drop) do
			remap[d.id] = s.keep.id
			if uci_get(d.id, "is_fav") == "1" and uci_get(s.keep.id, "is_fav") ~= "1" then
				uci_set(s.keep.id, "is_fav", "1")
			end
		end
	end

	local any_ref_remapped = false
	local function rebind_scalar(sec, opt)
		local v = uci_get(sec, opt)
		if type(v) == "string" and remap[v] then
			uci_set(sec, opt, remap[v])
			any_ref_remapped = true
		end
	end
	local function rebind_list(sec, opt)
		local v = uci_get(sec, opt)
		if type(v) == "string" then
			local tmp = {}
			for tok in v:gmatch("%S+") do tmp[#tmp + 1] = tok end
			v = tmp
		elseif type(v) ~= "table" then
			return
		end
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
			any_ref_remapped = true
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
			elseif n.protocol == "_urltest" then
				rebind_list(nid, "urltest_node")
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
	uci_foreach("lan_acl", function(la)
		rebind_scalar(la[".name"], "node")
	end)
	if api.read_mode_override and api.MODE_OVERRIDE_FILE then
		local mo_d = api.read_mode_override()
		if mo_d and mo_d.active and (remap[mo_d.leaf_node] or remap[mo_d.saved_node]) then
			fs.mkdirr(api.CACHE_PATH)
			fs.writefile(api.MODE_OVERRIDE_FILE, jsonStringify({
				mode = mo_d.mode,
				leaf_node = remap[mo_d.leaf_node] or mo_d.leaf_node,
				saved_node = remap[mo_d.saved_node] or mo_d.saved_node,
				ts = mo_d.ts,
			}) or "{}")
			any_ref_remapped = true
		end
	end

	local removed = 0
	for drop_id, _ in pairs(remap) do
		if uci_get(drop_id) then
			uci_del(drop_id)
			removed = removed + 1
		end
	end

	local rem_changes = persist_uci_without_procd_reload()
	local reloaded = any_ref_remapped and trigger_background_service_reload() or false
	http_write_json({
		ok = true,
		removed = removed,
		reloaded = reloaded,
		uci_changes_count = rem_changes,
	})
end

-- Two-Pass Semantic Redactor for Diagnostics Export (NextBox internal/diag parity)

local function smart_import()
	local mode = api.trim(http.formvalue("mode") or "preview")
	if mode == "apply" then
		execute_unified_import_apply(false)
		return
	end
	local res = inspect_import_payload(http.formvalue("content") or "", get_csc_env(), {
		group = api.trim(http.formvalue("group") or "default"),
		custom_name = api.trim(http.formvalue("remark") or ""),
	})
	if res.ok and res.kind == "nodes" then
		res.normalized_text = nil
		res.converted_links = nil
	end
	http_write_json(res)
end

-- =============================================================================
-- P1-6 & r58: Chain Proxy Pre-Save End-to-End Live Test + Single-Instance
--             Alone vs. Chain Dual-Hop Matrix & Self-Target Probe URL Guard
-- =============================================================================

local DEFAULT_SAFE_CHAIN_PROBE_URL = "https://www.gstatic.com/generate_204"

local function normalize_host_for_self_check(raw_h)
	local h = api.trim(tostring(raw_h or "")):lower()
	h = h:gsub("^%[", ""):gsub("%]$", ""):gsub("%.$", "")
	return h
end

local function extract_url_host(raw_url)
	local u = api.trim(tostring(raw_url or ""))
	local authority = u:match("^https?://([^/%?#]+)")
	if not authority or authority == "" then return "" end
	authority = authority:gsub("^[^@]+@", "")
	if authority:sub(1, 1) == "[" then
		return normalize_host_for_self_check(authority:match("^%[([^%]]+)%]") or "")
	end
	return normalize_host_for_self_check(authority:match("^([^:]+)") or "")
end

-- Prevent self-target deadlock (meow-rs #1204/#1210): if probe URL points at the landing server's own IP/FQDN,
-- two-hop [front -> landing] probes would ask the landing server to DIRECT-dial itself and trigger LocalTargetGuard rejection.
-- Zero local DNS lookups are performed here to preserve strict zero-DNS-leak invariants.
local function resolve_safe_chain_probe_url(raw_probe_url, landing_node)
	local url = api.trim(tostring(raw_probe_url or ""))
	if url == "" then url = DEFAULT_SAFE_CHAIN_PROBE_URL end
	local uhost = extract_url_host(url)
	if uhost == "" or type(landing_node) ~= "table" then
		return url, false
	end
	local candidates = {
		normalize_host_for_self_check(landing_node.address),
		normalize_host_for_self_check(landing_node.tls_serverName),
	}
	for _, ch in ipairs(candidates) do
		if ch ~= "" and ch == uhost then
			return DEFAULT_SAFE_CHAIN_PROBE_URL, true
		end
	end
	return url, false
end

local function switch_group_to_fallback()
	local gid = api.trim(http.formvalue("group_id") or "")
	if gid == "" or not gid:match("^[%w_%-]+$") then
		http_write_json({ ok = false, message = i18n.translate("Invalid policy group ID.") })
		return
	end
	local gsec = uci_get(gid)
	if not gsec or gsec.protocol ~= "_urltest" then
		http_write_json({ ok = false, message = i18n.translate("Target group is not an auto-select group.") })
		return
	end
	if not api.is_singbox_extended() then
		http_write_json({ ok = false, message = i18n.translate("Fallback passive circuit-breaking requires sing-box-extended.") })
		return
	end
	api.uci:set(c_config, gid, "urltest_group_type", "fallback")
	if not gsec.fallback_blacklist_timeout or gsec.fallback_blacklist_timeout == "" then
		api.uci:set(c_config, gid, "fallback_blacklist_timeout", "60")
	end
	persist_uci_without_procd_reload()
	local running = (api.get_cache_var("ENABLED_DEFAULT_ACL") == "1")
	if running then
		trigger_background_service_reload()
	end
	http_write_json({
		ok = true,
		group_id = gid,
		reloaded = running,
		message = i18n.translate("Switched preproxy group to Fallback passive circuit-breaking (auto-bypasses port-blocked hops for 60s)."),
	})
end

local function test_chain_proxy()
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

	local function normalize_sb_node_copy(src_tbl)
		local ncopy = {}
		for k, v in pairs(src_tbl or {}) do ncopy[k] = v end
		local ct = tostring(ncopy.type or "sing-box")
		if ct == "Hysteria2" then
			ncopy.type = "sing-box"
			ncopy.protocol = "hysteria2"
			ncopy.tls = "1"
		elseif ct == "Naiveproxy" then
			ncopy.type = "sing-box"
			if ncopy.protocol == "quic" then ncopy.naive_quic = "1" end
			ncopy.protocol = "naive"
			ncopy.tls = "1"
		elseif ct == "Socks" then
			ncopy.type = "sing-box"
			ncopy.protocol = "socks"
		end
		return ncopy
	end

	node_tbl = normalize_sb_node_copy(node_tbl)
	local core_type = tostring(node_tbl.type or "sing-box")
	if core_type ~= "sing-box" or (node_tbl.protocol and tostring(node_tbl.protocol):find("^_")) then
		http_write_json({ ok = false, message = i18n.translate("Pre-save live testing currently supports standard Sing-Box and Socks nodes.") })
		return
	end

	-- Validate chain references if enabled
	local cp = tostring(node_tbl.chain_proxy or "")
	local hop_node = nil
	local hop_is_group = false
	local hop_group_id = ""
	local hop_group_is_fallback = false
	local group_candidates = {}
	local landing_ref = node_tbl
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
		if hop_node.protocol == "_urltest" then
			hop_is_group = true
			hop_group_id = pre_id
			hop_group_is_fallback = (tostring(hop_node.urltest_group_type or "") == "fallback")
			local raw_ut = (hop_node.node_add_mode == "batch") and api.get_batch_nodes(hop_node)
				or (type(hop_node.urltest_node) == "table" and hop_node.urltest_node or {})
			local dcache = api.read_delays_cache and api.read_delays_cache() or {}
			local cand_pool = {}
			local seen_cid = {}
			for _, cid in ipairs(raw_ut or {}) do
				if cid and cid ~= "" and cid ~= node_tbl[".name"] and not seen_cid[cid] then
					seen_cid[cid] = true
					local csec = uci_get(cid)
					if csec and not (csec.protocol and tostring(csec.protocol):find("^_")) and api.has_valid_node_endpoint(csec) then
						local norm_c = normalize_sb_node_copy(csec)
						if norm_c.type == "sing-box" then
							local drec = dcache[cid]
							local cached_ms = (drec and drec.code == "ok" and tonumber(drec.ms) and tonumber(drec.ms) > 0) and tonumber(drec.ms) or 999999
							cand_pool[#cand_pool + 1] = { id = cid, node = norm_c, remark = csec.remarks or cid, cached_ms = cached_ms }
						end
					end
				end
			end
			table.sort(cand_pool, function(a, b)
				if a.cached_ms ~= b.cached_ms then return a.cached_ms < b.cached_ms end
				return tostring(a.remark) < tostring(b.remark)
			end)
			for i = 1, math.min(#cand_pool, 6) do
				group_candidates[i] = cand_pool[i]
			end
			if #group_candidates == 0 then
				http_write_json({ ok = false, message = i18n.translate("Preproxy auto-select group has no testable member nodes.") })
				return
			end
		else
			hop_node = normalize_sb_node_copy(hop_node)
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
		if not hop_node or (hop_node.protocol and tostring(hop_node.protocol):find("^_")) then
			http_write_json({ ok = false, message = i18n.translate("Referenced Landing Node no longer exists or is an unsupported virtual group.") })
			return
		end
		hop_node = normalize_sb_node_copy(hop_node)
		landing_ref = hop_node
		chain_desc = chain_desc .. " → " .. (hop_node.remarks or to_id)
	elseif cp == "warp" then
		chain_desc = chain_desc .. " → Cloudflare WARP"
	end

	-- Allocate ephemeral local SOCKS port (+ Clash API port) via zero-fork nixio bind prober
	local tmp_port = api.alloc_ephemeral_tcp_port(49520)
	local has_capi = api.singbox_has_clash_api and api.singbox_has_clash_api() or false
	local api_port = (has_capi and (cp == "1" or cp == "2" or cp == "warp"))
		and api.alloc_ephemeral_tcp_port(tmp_port + 1, { [tmp_port] = true }) or nil
	local test_id = "chain_probe_" .. api.gen_random_char(6)
	local cache_db_path = "/tmp/kwl_chaintest_" .. test_id .. ".db"

	local hop_probe_specs = {}
	local ok_gen, cfg_json = pcall(function()
		local util_sb = require "luci.kwall.util_sing-box"
		local outbounds, endpoints = {}, {}
		local main_tag = "target_out"
		local function push_sb_ob(ntbl, tag_name, detour_tag)
			local orig_cp = tostring(ntbl.chain_proxy or "")
			local orig_iface = api.trim(tostring(ntbl.outbound_iface or ""))
			local c_copy = {}
			for k, v in pairs(ntbl) do c_copy[k] = v end
			c_copy.chain_proxy = nil
			c_copy.preproxy_node = nil
			c_copy.to_node = nil
			local ob = util_sb.gen_outbound(nil, c_copy, tag_name, { raw_tag = true }, true)
			if not ob then error(i18n.translate("Incomplete node parameters for outbound generation.")) end
			ob.tag = tag_name
			for k, _ in pairs(ob) do
				if type(k) == "string" and k:sub(1, 1) == "_" then ob[k] = nil end
			end
			if detour_tag then
				ob.detour = detour_tag
			elseif orig_cp == "3" and orig_iface ~= "" then
				ob.detour = nil
				ob.bind_interface = orig_iface
				ob.routing_mark = 255
			elseif not ob.detour and not ob.bind_interface and (ob.server or ob.address or ob.type == "masque" or ob.type == "warp" or ob.type == "masque-client" or ob.type == "wireguard") then
				ob.detour = "direct"
			end
			if ob.type == "masque" and api.is_singbox_extended() and ob.detour and ob.detour ~= "direct" then
				ob.profile = ob.profile or {}
				ob.profile.detour = ob.detour
			end
			if type(ob.transport) == "table" and ob.transport.type == "xhttp" and type(ob.transport.download) == "table" then
				if not ob.transport.download.detour and not ob.bind_interface then
					ob.transport.download.detour = ob.detour or "direct"
				end
			end
			if ob.server and not api.datatypes.hostname(ob.server) and ob.domain_resolver then
				ob.domain_resolver = nil
			end
			outbounds[#outbounds + 1] = ob
		end

		if cp == "1" and hop_is_group then
			local chain_tags = {}
			for idx, cand in ipairs(group_candidates) do
				local a_tag = "hop_alone_" .. idx
				local c_tag = "hop_chain_" .. idx
				push_sb_ob(cand.node, a_tag, nil)
				push_sb_ob(node_tbl, c_tag, a_tag)
				chain_tags[#chain_tags + 1] = c_tag
				hop_probe_specs[#hop_probe_specs + 1] = {
					id = cand.id,
					remark = cand.remark,
					alone_tag = a_tag,
					chain_tag = c_tag,
				}
			end
			if hop_group_is_fallback and api.is_singbox_extended() then
				outbounds[#outbounds + 1] = {
					type = "fallback",
					tag = main_tag,
					outbounds = chain_tags,
					blacklist_timeout = "1m",
				}
			else
				outbounds[#outbounds + 1] = {
					type = "urltest",
					tag = main_tag,
					outbounds = chain_tags,
					url = DEFAULT_SAFE_CHAIN_PROBE_URL,
					interval = "5m",
				}
			end
		elseif cp == "1" and hop_node then
			push_sb_ob(hop_node, "hop_pre", nil)
			push_sb_ob(node_tbl, main_tag, "hop_pre")
			hop_probe_specs[1] = {
				id = hop_node[".name"] or "pre",
				remark = hop_node.remarks or hop_node.address or "Preproxy",
				alone_tag = "hop_pre",
				chain_tag = main_tag,
			}
		elseif cp == "2" and hop_node then
			push_sb_ob(node_tbl, "hop_entry", nil)
			push_sb_ob(hop_node, main_tag, "hop_entry")
			hop_probe_specs[1] = {
				id = node_tbl[".name"] or "entry",
				remark = node_tbl.remarks or node_tbl.address or "Transit",
				alone_tag = "hop_entry",
				chain_tag = main_tag,
			}
		elseif cp == "warp" and api.is_singbox_extended() then
			push_sb_ob(node_tbl, "hop_entry", nil)
			outbounds[#outbounds + 1] = { type = "warp", tag = main_tag, detour = "hop_entry", profile = { detour = "hop_entry" } }
			hop_probe_specs[1] = {
				id = node_tbl[".name"] or "entry",
				remark = node_tbl.remarks or node_tbl.address or "Transit",
				alone_tag = "hop_entry",
				chain_tag = main_tag,
			}
		else
			push_sb_ob(node_tbl, main_tag, nil)
		end

		local dns_cfg = {
			servers = { api.build_bootstrap_direct_dns_server() },
			final = "direct",
		}
		if type(util_sb.add_ech_dns) == "function" then
			util_sb.add_ech_dns(dns_cfg, outbounds, "direct")
		end

		local need_warp_db, need_masque_db = false, false
		for _, ob in ipairs(outbounds) do
			if ob.type == "warp" then need_warp_db = true end
			if ob.type == "masque" and api.is_singbox_extended() then need_masque_db = true end
		end
		util_sb.extract_endpoints(outbounds, endpoints)
		outbounds[#outbounds + 1] = { type = "direct", tag = "direct", routing_mark = 255 }

		local exp_cfg = nil
		if need_warp_db or need_masque_db or api_port then
			exp_cfg = {}
			if need_warp_db or need_masque_db then
				exp_cfg.cache_file = {
					enabled = true,
					path = cache_db_path,
					store_warp_config = need_warp_db or nil,
					store_masque_config = need_masque_db or nil,
				}
			end
			if api_port then
				exp_cfg.clash_api = {
					external_controller = "127.0.0.1:" .. tostring(api_port),
				}
			end
		end
		local full_cfg = {
			log = { level = "error" },
			dns = dns_cfg,
			inbounds = {
				{ type = "mixed", tag = "in_socks", listen = "127.0.0.1", listen_port = tmp_port },
			},
			outbounds = outbounds,
			endpoints = (#endpoints > 0) and endpoints or nil,
			experimental = exp_cfg,
			route = {
				final = main_tag,
				default_domain_resolver = { server = "direct" },
			},
		}
		return jsonStringify(full_cfg)
	end)

	if not ok_gen or not cfg_json or cfg_json == "" then
		http_write_json({ ok = false, message = tostring(cfg_json or "Config generation failed") })
		return
	end

	local raw_probe_url = api.get_probe_url()
	local chain_probe_url, self_target_fallback = resolve_safe_chain_probe_url(raw_probe_url, landing_ref)
	local rtt_ms, http_code, exit_ip, country, isp = nil, 0, "", "", ""
	local hop_matrix = {}
	local port_audit_suspected = false

	local hres = api.run_ephemeral_singbox(cfg_json, tmp_port, {
		precheck = true,
		ready_timeout_ms = 2800,
		extra_files = { cache_db_path },
	}, function(_, listen_p, work_dir)
		if api_port and #hop_probe_specs > 0 then
			local sh_cmds = {}
			local out_dir = work_dir .. "/m"
			fs.mkdirr(out_dir)
			local enc_alone_u = util.urlencode(raw_probe_url)
			local enc_chain_u = util.urlencode(chain_probe_url)
			for idx, sp in ipairs(hop_probe_specs) do
				local a_url = string.format("http://127.0.0.1:%d/proxies/%s/delay?url=%s&timeout=3200",
					api_port, util.urlencode(sp.alone_tag), enc_alone_u)
				local c_url = string.format("http://127.0.0.1:%d/proxies/%s/delay?url=%s&timeout=4500",
					api_port, util.urlencode(sp.chain_tag), enc_chain_u)
				sh_cmds[#sh_cmds + 1] = string.format(
					"/usr/bin/curl --noproxy '*' -s --max-time 4 %s > %s 2>/dev/null &",
					util.shellquote(a_url), util.shellquote(out_dir .. "/a_" .. idx))
				sh_cmds[#sh_cmds + 1] = string.format(
					"/usr/bin/curl --noproxy '*' -s --max-time 5 %s > %s 2>/dev/null &",
					util.shellquote(c_url), util.shellquote(out_dir .. "/c_" .. idx))
			end
			sh_cmds[#sh_cmds + 1] = "wait"
			luci.sys.call(table.concat(sh_cmds, " "))

			for idx, sp in ipairs(hop_probe_specs) do
				local a_ok, a_obj = pcall(jsonParse, fs.readfile(out_dir .. "/a_" .. idx) or "")
				local c_ok, c_obj = pcall(jsonParse, fs.readfile(out_dir .. "/c_" .. idx) or "")
				local a_ms = (a_ok and type(a_obj) == "table" and tonumber(a_obj.delay) and tonumber(a_obj.delay) > 0) and math.floor(tonumber(a_obj.delay)) or nil
				local c_ms = (c_ok and type(c_obj) == "table" and tonumber(c_obj.delay) and tonumber(c_obj.delay) > 0) and math.floor(tonumber(c_obj.delay)) or nil
				local c_err = (c_ok and type(c_obj) == "table" and tostring(c_obj.message or "")) or ""
				if c_ms and (not rtt_ms or c_ms < rtt_ms) then rtt_ms = c_ms end
				local verdict = "ok"
				if not a_ms and not c_ms then
					verdict = "hop_dead"
				elseif a_ms and not c_ms then
					verdict = "chain_blocked"
					port_audit_suspected = true
				end
				hop_matrix[#hop_matrix + 1] = {
					id = sp.id,
					remark = sp.remark,
					alone_ms = a_ms,
					chain_ms = c_ms,
					verdict = verdict,
					err = (not c_ms and c_err ~= "") and c_err:sub(1, 90) or nil,
				}
			end
		end

		local socks_u = util.shellquote("socks5h://127.0.0.1:" .. tostring(listen_p))
		if not rtt_ms then
			local t_out = luci.sys.exec('/usr/bin/curl --connect-timeout 4 --max-time 7 -o /dev/null -I -sk -A "Mozilla/5.0" -w "%{http_code}:%{time_pretransfer}:%{time_starttransfer}" -x ' .. socks_u .. ' ' .. util.shellquote(chain_probe_url) .. ' 2>/dev/null') or ""
			local c_s, pre_s, st_s = t_out:match("^%s*(%d+):([%d%.]+):([%d%.]+)%s*$")
			http_code = tonumber(c_s) or 0
			local pre, st = tonumber(pre_s), tonumber(st_s)
			if http_code >= 200 and http_code < 600 and pre and st and st >= pre then
				rtt_ms = math.max(1, math.floor((st - pre) * 1000 + 0.5))
			end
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
	end)

	local can_offer_fallback = (hop_is_group and not hop_group_is_fallback and api.is_singbox_extended() and port_audit_suspected) and true or false

	if not hres or not hres.ok then
		if hres and hres.stage == "missing_bin" then
			http_write_json({ ok = false, message = core_type .. " binary not found." })
		elseif hres and hres.stage == "check" then
			http_write_json({
				ok = false,
				chain = chain_desc,
				message = i18n.translate("Parameter syntax error:") .. " " .. tostring(hres.error or "sing-box check failed"),
			})
		else
			local base_msg = i18n.translate("Temporary core failed to start; check TLS / protocol / port fields.")
			if hres and hres.error and hres.error ~= "" then
				base_msg = base_msg .. " (" .. hres.error .. ")"
			end
			http_write_json({ ok = false, chain = chain_desc, message = base_msg })
		end
		return
	end
	if not rtt_ms then
		local diag_msg = (http_code > 0) and ("HTTP " .. tostring(http_code)) or i18n.translate("Handshake timed out through this chain.")
		if #hop_matrix == 1 then
			local hm = hop_matrix[1]
			if hm.verdict == "hop_dead" then
				diag_msg = i18n.translate("Front transit hop itself is unreachable; switch or repair the front node first.")
			elseif hm.verdict == "chain_blocked" then
				diag_msg = string.format(i18n.translate("Front transit hop is online (%d ms), but failed to reach the landing server port (likely port-blocked by transit audit or landing firewall)."), hm.alone_ms or 0)
			end
		elseif #hop_matrix > 1 and port_audit_suspected then
			diag_msg = i18n.translate("Tested front hops are online alone, but none could reach the landing port (check landing port/credentials or transit port audit).")
		end
		http_write_json({
			ok = false,
			chain = chain_desc,
			http_code = http_code,
			message = diag_msg,
			hop_matrix = (#hop_matrix > 0) and hop_matrix or nil,
			hop_group_id = hop_is_group and hop_group_id or nil,
			can_switch_fallback = can_offer_fallback,
			self_target_fallback = self_target_fallback or nil,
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
		hop_matrix = (#hop_matrix > 0) and hop_matrix or nil,
		hop_group_id = hop_is_group and hop_group_id or nil,
		can_switch_fallback = can_offer_fallback,
		self_target_fallback = self_target_fallback or nil,
	})
end

-- =============================================================================
-- P2-10: One-Click Add Unexempted Virtual Overlay Subnet to Direct Bypass List
-- =============================================================================

local function save_subscribe_quick()
	local id = api.trim(http.formvalue("id") or "")
	local remark = api.trim(http.formvalue("remark") or "")
	local raw_url = api.trim(http.formvalue("url") or "")
	local raw_homepage = http.formvalue("homepage_url")
	local homepage_url = raw_homepage and api.trim(raw_homepage):gsub("[\r\n%z]+", "") or nil
	local raw_ua_param = http.formvalue("user_agent")
	local user_agent = raw_ua_param and api.trim(raw_ua_param) or nil
	local week_mode = api.trim(http.formvalue("update_week_mode") or "")
	local time_mode = api.trim(http.formvalue("update_time_mode") or "04:30")
	local iv_mode = api.trim(http.formvalue("update_interval_mode") or "12")
	local sub_auto_dns = (http.formvalue("sub_auto_dns") == "0") and "0" or "1"
	local post_wf = api.trim(http.formvalue("post_update_workflow") or "global")
	local discard_raw = http.formvalue("filter_discard_list") or ""
	local keep_raw = http.formvalue("filter_keep_list") or ""

	local csc_env = get_csc_env()
	local clean_url, uw_name, _, _, url_err = normalize_and_validate_sub_url(raw_url, csc_env, true)
	if not clean_url then
		http_write_json({ ok = false, message = url_err })
		return
	end
	raw_url = clean_url
	if remark == "" and uw_name ~= "" then
		remark = uw_name
	end
	if homepage_url and homepage_url ~= "" and not homepage_url:lower():find("^https?://%S+$") then
		http_write_json({ ok = false, message = i18n.translate("Must be a valid HTTP(S) URL.") })
		return
	end

	if week_mode == "7" or week_mode == "1" then
		local norm_tm = api.normalize_net_token(time_mode ~= "" and time_mode or "04:30", "nospace")
		local hh, mm = norm_tm:match("^(%d%d?):(%d%d)$")
		local hn, mn = tonumber(hh), tonumber(mm)
		if not hn or not mn or hn < 0 or hn > 23 or mn < 0 or mn > 59 then
			http_write_json({ ok = false, message = i18n.translate("Invalid Update Time (expected HH:MM, e.g. 04:30).") })
			return
		end
		time_mode = string.format("%02d:%02d", hn, mn)
	elseif not time_mode:match("^%d%d?:%d%d$") then
		time_mode = "04:30"
	end

	local raw_cf = http.formvalue("country_filter")
	local clean_cf = nil
	if raw_cf ~= nil then
		local norm_cf = api.normalize_net_token(raw_cf, "nospace"):upper()
		if norm_cf ~= "" then
			local cf_toks = {}
			for tok in norm_cf:gmatch("[^,%s;|]+") do
				local pfx = (tok:sub(1, 1) == "!" or tok:sub(1, 1) == "-") and "!" or ""
				local cc = (pfx ~= "") and tok:sub(2) or tok
				if not cc:match("^[A-Z][A-Z]$") then
					http_write_json({ ok = false, message = i18n.translate("Region filter must use 2-letter ISO codes separated by commas (e.g. HK,JP,!RU).") })
					return
				end
				cf_toks[#cf_toks + 1] = pfx .. cc
			end
			clean_cf = table.concat(cf_toks, ",")
		else
			clean_cf = ""
		end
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
		init_new_subscribe_defaults(sid, remark, raw_url)
	else
		local old_rmk = uci_get(sid, "remark") or ""
		if old_rmk ~= "" and old_rmk ~= remark then
			api.sync_renamed_sub_group(old_rmk, remark)
		end
	end

	uci_set(sid, "remark", remark)
	uci_set(sid, "url", raw_url)
	if homepage_url ~= nil then
		if homepage_url == "" then
			pcall(function() uci:delete(c_config, sid, "homepage_url") end)
		else
			uci_set(sid, "homepage_url", homepage_url)
		end
	end
	if user_agent ~= nil then
		if user_agent == "" then
			uci:delete(c_config, sid, "user_agent")
		else
			uci_set(sid, "user_agent", user_agent)
		end
	end
	local raw_amode = http.formvalue("access_mode")
	if raw_amode ~= nil then
		local am = api.trim(raw_amode)
		if am == "direct" or am == "proxy" then
			uci_set(sid, "access_mode", am)
		else
			pcall(function() uci:delete(c_config, sid, "access_mode") end)
		end
	end
	uci_set(sid, "sub_auto_dns", sub_auto_dns)
	if post_wf == "0" or post_wf == "1" or post_wf == "2" or post_wf == "global" then uci_set(sid, "post_update_workflow", post_wf) end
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

	local prev_fmode = (not is_new) and uci_get(sid, "filter_keyword_mode") or nil
	local fmode = "0"
	if #d_list > 0 and #k_list > 0 then fmode = "4"
	elseif #d_list > 0 then fmode = "1"
	elseif #k_list > 0 then fmode = "2"
	elseif prev_fmode == "0" then
		-- Preserve explicit "Close / No Filter" setting if previously configured on full page
		fmode = "0"
	else
		-- Inherit global filter mode when per-subscription lists are empty
		fmode = "5"
	end
	if clean_cf ~= nil then
		if clean_cf ~= "" then uci_set(sid, "country_filter", clean_cf) else uci:delete(c_config, sid, "country_filter") end
	end
	local raw_scp = http.formvalue("chain_proxy")
	if raw_scp ~= nil then
		local scp = api.trim(raw_scp)
		if scp == "warp" then
			uci_set(sid, "chain_proxy", "warp")
			uci:delete(c_config, sid, "preproxy_node")
			uci:delete(c_config, sid, "to_node")
		elseif scp == "" then
			local prev_cp = tostring(uci_get(sid, "chain_proxy") or "")
			if prev_cp == "warp" or prev_cp == "" then
				uci:delete(c_config, sid, "chain_proxy")
			end
		end
	end
	uci_set(sid, "filter_keyword_mode", fmode)
	uci:delete(c_config, sid, "md5")

	local changes_cnt = persist_uci_without_procd_reload()
	luci.sys.call("(/usr/share/kwall/app.sh start_crontab) </dev/null >/dev/null 2>&1 &")
	http_write_json({
		ok = true,
		id = sid,
		remark = remark,
		url = raw_url,
		uci_changes_count = changes_cnt,
	})
end

local function delete_subscribe_quick()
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
			local eff_grp = nd.group
			if nd.sub_orig and nd.sub_orig ~= "" then
				local ok_o, orig_o = pcall(jsonParse, nd.sub_orig)
				if ok_o and type(orig_o) == "table" and type(orig_o.group) == "string" and orig_o.group ~= "" and orig_o.group ~= "__nil__" then
					eff_grp = orig_o.group
				end
			end
			if eff_grp and eff_grp:lower() == rmk:lower() then
				to_del_map[nd[".name"]] = true
			end
		end)
		if next(to_del_map) then
			removed_nodes = purge_nodes_and_cleanup_refs(to_del_map)
		end
	end
	if api.clear_sub_diff_entry then pcall(api.clear_sub_diff_entry, id) end
	pcall(function()
		local diag_f = (api.SUB_DIAG_FILE and fs.access(api.SUB_DIAG_FILE)) and api.SUB_DIAG_FILE or (api.TMP_PATH .. "/sub_diag.json")
		if fs.access(diag_f) then
			local ok_d, dt = pcall(jsonParse, fs.readfile(diag_f) or "")
			if ok_d and type(dt) == "table" and dt[id] ~= nil then
				dt[id] = nil
				fs.writefile(diag_f, jsonStringify(dt) or "{}")
			end
		end
		if fs.access("/etc/kwall/sub_skipped.json") then
			local ok_s, st = pcall(jsonParse, fs.readfile("/etc/kwall/sub_skipped.json") or "")
			if ok_s and type(st) == "table" and st[id] ~= nil then
				st[id] = nil
				fs.writefile("/etc/kwall/sub_skipped.json", jsonStringify(st) or "{}")
			end
		end
	end)
	local changes_cnt = persist_uci_without_procd_reload()
	luci.sys.call("(/usr/share/kwall/app.sh start_crontab) </dev/null >/dev/null 2>&1 &")
	http_write_json({
		ok = true,
		removed_nodes = removed_nodes,
		uci_changes_count = changes_cnt,
	})
end

local QUICK_CREATE_PROTOS = {
	socks = true, http = true, trojan = true, hysteria2 = true,
	anytls = true, shadowsocks = true, warp = true, masque = true,
}

local function check_ss2022_key_bytes(method, pwd)
	local m = tostring(method or ""):lower()
	if not m:find("^2022%-blake3%-") then return true end
	local need = m:find("aes%-128", 1) and 16 or 32
	local s = api.trim(tostring(pwd or ""))
	if s == "" then return false, need end
	for part in s:gmatch("[^:]+") do
		if api.base64_decoded_byte_len(part) ~= need then return false, need end
	end
	return true, need
end

local function save_node_quick()
	local is_create = (http.formvalue("create") == "1")
	local id = api.trim(http.formvalue("id") or "")
	local sec, proto
	if is_create then
		proto = api.trim(http.formvalue("protocol") or ""):lower()
		if not QUICK_CREATE_PROTOS[proto] then
			http_write_json({ ok = false, message = i18n.translate("Unsupported quick-create protocol.") })
			return
		end
		sec = {}
	else
		sec = (id ~= "" and id:match("^[%w_%-]+$")) and uci_get(id) or nil
		if not sec or sec[".type"] ~= "nodes" then
			http_write_json({ ok = false, message = i18n.translate("Node does not exist.") })
			return
		end
		proto = tostring(sec.protocol or ""):lower()
	end
	local remarks = api.trim(http.formvalue("remarks") or "")
	local group = api.trim(http.formvalue("group") or "")
	if group:lower() == "default" then group = "" end

	local is_virtual = (proto:find("^_") ~= nil)
	local is_sb_ext = (api.is_singbox_extended and api.is_singbox_extended()) and true or false
	local old_rmk = tostring(sec.remarks or "")
	local old_grp = tostring(sec.group or "")
	local old_addr = tostring(sec.address or "")
	local old_port = tostring(sec.port or "")
	local old_cp = tostring(sec.chain_proxy or "")
	local old_pre = tostring(sec.preproxy_node or "")
	local old_to = tostring(sec.to_node or "")
	local old_iface = tostring(sec.outbound_iface or "")
	local old_vals = {}
	for _, ek in ipairs({ "uuid", "username", "password", "hysteria2_auth_password", "method", "tls", "tls_serverName", "tls_allowInsecure", "ws_host", "httpupgrade_host", "xhttp_host" }) do
		old_vals[ek] = tostring(sec[ek] or "")
	end
	local is_sub_node = (not is_create) and (tostring(sec.add_mode or "0") == "2")

	local addr, port, cp, pre_id, to_id, out_iface
	if not is_virtual then
		addr = api.normalize_net_token(http.formvalue("address") or "", "nospace"):gsub("^%[", ""):gsub("%]$", "")
		port = api.normalize_net_token(http.formvalue("port") or "", "port")
		local is_zero_ep = (proto == "warp") or (proto == "masque" and not is_sb_ext)
		local has_hy2_hop = (proto == "hysteria2" and not is_create and api.trim(tostring(sec.hysteria2_hop or "")) ~= "")

		if is_create then
			if proto == "warp" then
				if addr == "" then addr = "engage.cloudflareclient.com" end
				if port == "" then port = "2408" end
				if remarks == "" then remarks = "Cloudflare WARP" end
			elseif proto == "masque" then
				if addr == "" then addr = "162.159.198.1" end
				if port == "" then port = "443" end
				if remarks == "" then remarks = "Cloudflare MASQUE" end
			end
		elseif remarks == "" then
			http_write_json({ ok = false, message = i18n.translate("Remark cannot be empty.") })
			return
		end

		if addr == "" and not is_zero_ep then
			http_write_json({ ok = false, message = i18n.translate("Server address cannot be empty.") })
			return
		end
		if addr ~= "" then
			if proto == "masque" and is_sb_ext and not api.is_ip(addr) then
				http_write_json({ ok = false, message = i18n.translate("MASQUE server address must be an IPv4 or IPv6 literal.") })
				return
			elseif not (api.datatypes.hostname(addr) or api.is_ip(addr)) then
				http_write_json({ ok = false, message = i18n.translate("Not valid domain name or IP, please re-enter!") })
				return
			end
		end

		if port == "" and not (is_zero_ep or has_hy2_hop) then
			http_write_json({ ok = false, message = i18n.translate("Port is required (1-65535).") })
			return
		end
		if port ~= "" and (not port:match("^%d+$") or tonumber(port) < 1 or tonumber(port) > 65535) then
			http_write_json({ ok = false, message = i18n.translate("Invalid port number.") })
			return
		end

		local function eff_cred(k)
			local fv = http.formvalue(k)
			if fv ~= nil then return api.trim(fv) end
			return is_create and "" or api.trim(tostring(sec[k] or ""))
		end

		if proto == "vless" or proto == "vmess" then
			if eff_cred("uuid") == "" then
				http_write_json({ ok = false, message = i18n.translate("UUID cannot be empty.") })
				return
			end
		elseif proto == "tuic" then
			local u_val = eff_cred("uuid")
			if u_val == "" then
				http_write_json({ ok = false, message = i18n.translate("UUID cannot be empty.") })
				return
			end
			if not u_val:match("^[0-9a-fA-F]%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$") then
				http_write_json({ ok = false, message = i18n.translate("Invalid UUID format (expected 36-char standard UUID).") })
				return
			end
		elseif proto == "trojan" or proto == "anytls" then
			if eff_cred("password") == "" then
				http_write_json({ ok = false, message = i18n.translate("Password cannot be empty.") })
				return
			end
		elseif proto == "hysteria2" then
			if eff_cred("hysteria2_auth_password") == "" then
				http_write_json({ ok = false, message = i18n.translate("Password cannot be empty.") })
				return
			end
		elseif proto == "shadowsocks" or proto == "ss" then
			local eff_m = eff_cred("method")
			if eff_m == "" then eff_m = "2022-blake3-aes-128-gcm" end
			local eff_pw = eff_cred("password")
			if eff_m ~= "none" then
				if eff_pw == "" then
					http_write_json({ ok = false, message = i18n.translate("Password cannot be empty.") })
					return
				end
				local ok_k, need_b = check_ss2022_key_bytes(eff_m, eff_pw)
				if not ok_k then
					http_write_json({ ok = false, message = i18n.translatef("SS-2022 key must be valid Base64 of %d bytes.", need_b) })
					return
				end
			end
		elseif proto == "naive" then
			if eff_cred("username") == "" then
				http_write_json({ ok = false, message = i18n.translate("Username cannot be empty.") })
				return
			end
			if eff_cred("password") == "" then
				http_write_json({ ok = false, message = i18n.translate("Password cannot be empty.") })
				return
			end
		elseif proto == "socks" or proto == "http" then
			local u_val, p_val = eff_cred("username"), eff_cred("password")
			if (u_val ~= "") ~= (p_val ~= "") then
				http_write_json({ ok = false, message = i18n.translate("Username and Password must both be filled or both left empty.") })
				return
			end
		end

		if not is_create and tostring(sec.reality or "0") == "1" then
			local eff_sni = (http.formvalue("tls_serverName") ~= nil)
				and api.normalize_net_token(http.formvalue("tls_serverName") or "", "nospace"):gsub("^%[", ""):gsub("%]$", "")
				or api.trim(tostring(sec.tls_serverName or ""))
			if eff_sni == "" then
				http_write_json({ ok = false, message = i18n.translate("TLS Server Name (SNI) is required when REALITY is enabled.") })
				return
			end
		end

		if is_create and remarks == "" then
			remarks = (PROTO_PRETTY_MAP[proto] or proto:upper()) .. ((addr ~= "" and port ~= "") and (" · " .. addr .. ":" .. port) or "")
		end

		cp = api.trim(http.formvalue("chain_proxy") or "")
		pre_id = api.trim(http.formvalue("preproxy_node") or "")
		to_id = api.trim(http.formvalue("to_node") or "")
		out_iface = api.trim(http.formvalue("outbound_iface") or "")
		if cp == "1" then
			local ok_chain, chain_err = api.validate_chain_proxy(id, "1", pre_id)
			if not ok_chain then
				http_write_json({ ok = false, message = chain_err or i18n.translate("Select a valid Preproxy Node (cannot point to itself).") })
				return
			end
		elseif cp == "2" then
			local ok_chain, chain_err = api.validate_chain_proxy(id, "2", to_id)
			if not ok_chain then
				http_write_json({ ok = false, message = chain_err or i18n.translate("Select a valid Landing Node (cannot point to itself).") })
				return
			end
		elseif cp == "3" then
			if out_iface == "" or not out_iface:match("^[%w%.%_%-:]+$") then
				http_write_json({ ok = false, message = i18n.translate("Select or enter a valid outbound interface name.") })
				return
			end
		end
	end

	if is_create then
		if remarks == "" then remarks = (PROTO_PRETTY_MAP[proto] or proto:upper()) end
		id = api.gen_random_char()
		uci:section(c_config, "nodes", id)
		uci_set(id, "type", "sing-box")
		uci_set(id, "add_mode", "1")
		uci_set(id, "protocol", proto)
		if proto == "trojan" or proto == "anytls" then uci_set(id, "tls", "1") end
		if proto == "masque" then uci_set(id, "masque_network", "h3") end
	elseif remarks == "" then
		http_write_json({ ok = false, message = i18n.translate("Remark cannot be empty.") })
		return
	end

	uci_set(id, "remarks", remarks)
	if group ~= "" then
		uci_set(id, "group", group)
	elseif not is_create then
		uci:delete(c_config, id, "group")
	end

	if not is_virtual then
		if addr ~= "" then
			uci_set(id, "address", addr)
		elseif not is_create then
			uci:delete(c_config, id, "address")
		end
		if port ~= "" then
			uci_set(id, "port", port)
		elseif not is_create then
			uci:delete(c_config, id, "port")
		end
		if proto == "shadowsocks" and http.formvalue("method") ~= nil then
			local mval = api.trim(http.formvalue("method") or "")
			if mval ~= "" then uci_set(id, "method", mval) end
		end
		if proto == "http" and http.formvalue("tls") ~= nil then
			if http.formvalue("tls") == "1" then uci_set(id, "tls", "1") else uci:delete(c_config, id, "tls") end
		end
		for _, ck in ipairs({ "uuid", "username", "password", "hysteria2_auth_password" }) do
			local rv = http.formvalue(ck)
			if rv ~= nil then
				local cv = api.trim(rv)
				if cv ~= "" then uci_set(id, ck, cv) else uci:delete(c_config, id, ck) end
			end
		end
		local raw_sni = http.formvalue("tls_serverName")
		if raw_sni ~= nil then
			local sni = api.normalize_net_token(raw_sni, "nospace"):gsub("^%[", ""):gsub("%]$", "")
			if sni ~= "" then uci_set(id, "tls_serverName", sni) else uci:delete(c_config, id, "tls_serverName") end
			-- Preserve original domain in WS/HTTPUpgrade/XHTTP Host header when switching address to a CDN/relay IP
			if sni ~= "" and old_addr ~= "" and not api.is_ip(old_addr) and sni == old_addr and addr ~= "" and addr ~= old_addr then
				local tr = tostring(sec.transport or "")
				if tr == "ws" and api.trim(tostring(sec.ws_host or "")) == "" then
					uci_set(id, "ws_host", old_addr)
				elseif tr == "httpupgrade" and api.trim(tostring(sec.httpupgrade_host or "")) == "" then
					uci_set(id, "httpupgrade_host", old_addr)
				elseif tr == "xhttp" and api.trim(tostring(sec.xhttp_host or "")) == "" then
					uci_set(id, "xhttp_host", old_addr)
				end
			end
		end
		local raw_insec = http.formvalue("tls_allowInsecure")
		if raw_insec ~= nil and tostring(sec.reality or "0") ~= "1" then
			if raw_insec == "1" then uci_set(id, "tls_allowInsecure", "1") else uci:delete(c_config, id, "tls_allowInsecure") end
		end
		if cp == "1" then
			uci_set(id, "chain_proxy", "1")
			uci_set(id, "preproxy_node", pre_id)
			uci:delete(c_config, id, "to_node")
			uci:delete(c_config, id, "outbound_iface")
		elseif cp == "2" then
			uci_set(id, "chain_proxy", "2")
			uci_set(id, "to_node", to_id)
			uci:delete(c_config, id, "preproxy_node")
			uci:delete(c_config, id, "outbound_iface")
		elseif cp == "warp" then
			uci_set(id, "chain_proxy", "warp")
			uci:delete(c_config, id, "preproxy_node")
			uci:delete(c_config, id, "to_node")
			uci:delete(c_config, id, "outbound_iface")
		elseif cp == "3" then
			uci_set(id, "chain_proxy", "3")
			uci_set(id, "outbound_iface", out_iface)
			uci:delete(c_config, id, "preproxy_node")
			uci:delete(c_config, id, "to_node")
		else
			uci:delete(c_config, id, "chain_proxy")
			uci:delete(c_config, id, "preproxy_node")
			uci:delete(c_config, id, "to_node")
			uci:delete(c_config, id, "outbound_iface")
		end
	end

	local new_sec = uci_get(id) or {}
	local extra_changed = false
	for ek, ov in pairs(old_vals) do
		if tostring(new_sec[ek] or "") ~= ov then extra_changed = true; break end
	end
	local conn_changed = (not is_virtual) and (
		tostring(new_sec.address or "") ~= old_addr
		or tostring(new_sec.port or "") ~= old_port
		or tostring(new_sec.chain_proxy or "") ~= old_cp
		or tostring(new_sec.preproxy_node or "") ~= old_pre
		or tostring(new_sec.to_node or "") ~= old_to
		or tostring(new_sec.outbound_iface or "") ~= old_iface
		or extra_changed
	)

	local locked_str = tostring(new_sec.user_edited or "")
	if is_sub_node and not is_virtual then
		local locked = api.parse_user_edited_set(sec.user_edited)
		local orig = (sec.sub_orig and jsonParse(sec.sub_orig)) or {}
		if type(orig) ~= "table" then orig = {} end
		local lock_dirty = false
		local function check_track(field, old_v, new_v)
			if tostring(old_v or "") ~= tostring(new_v or "") then
				if orig[field] == nil then
					orig[field] = (old_v ~= nil and old_v ~= "") and old_v or "__nil__"
				end
				locked[field] = true
				lock_dirty = true
			end
		end
		check_track("remarks", old_rmk, new_sec.remarks)
		check_track("group", old_grp, new_sec.group)
		check_track("address", old_addr, new_sec.address)
		check_track("port", old_port, new_sec.port)
		check_track("chain_proxy", old_cp, new_sec.chain_proxy)
		check_track("preproxy_node", old_pre, new_sec.preproxy_node)
		check_track("to_node", old_to, new_sec.to_node)
		check_track("outbound_iface", old_iface, new_sec.outbound_iface)
		for _, ek in ipairs({ "uuid", "username", "password", "hysteria2_auth_password", "method", "tls", "tls_serverName", "tls_allowInsecure", "ws_host", "httpupgrade_host", "xhttp_host" }) do
			check_track(ek, old_vals[ek], new_sec[ek])
		end
		if lock_dirty then
			locked_str = api.format_user_edited_str(locked)
			if locked_str ~= "" then
				uci_set(id, "user_edited", locked_str)
				uci_set(id, "sub_orig", jsonStringify(orig))
			end
		end
	end

	local changes_cnt = persist_uci_without_procd_reload()

	-- Reload active service only when connection parameters actually changed on an active node
	local in_use = false
	if conn_changed and uci_get("@global[0]", "enabled") == "1" then
		local function list_has(lst, target)
			if type(lst) == "table" then
				for _, x in ipairs(lst) do if x == target then return true end end
			elseif type(lst) == "string" then
				for x in lst:gmatch("%S+") do if x == target then return true end end
			end
			return false
		end
		local g_nid = uci_get("@global[0]", "node") or ""
		local mo_q = api.read_mode_override and api.read_mode_override() or nil
		if g_nid == id or uci_get("@global[0]", "udp_node") == id
			or (mo_q and mo_q.active and mo_q.leaf_node == id)
			or api.get_cache_var("ACL_GLOBAL_node") == id
			or api.get_cache_var("socks_failover") == id
			or api.get_cache_var("FAILOVER_MAIN_NODE") == id
			or list_has(uci_get("@global[0]", "failover_backup_nodes"), id) then
			in_use = true
		end
		if not in_use and g_nid ~= "" then
			local g_sec = uci_get(g_nid)
			if g_sec and g_sec.protocol == "_shunt" and (
				g_sec.default_node == id or g_sec.default_proxy_tag == id
				or g_sec.ruleset_download_detour == id
				or list_has(g_sec.default_fallback_nodes, id)
			) then
				in_use = true
			end
		end
		if not in_use then
			uci_foreach("simple_shunt_rule", function(r)
				if r.enabled ~= "0" and (r.node == id or r.proxy_tag == id or list_has(r.fallback_nodes, id)) then
					in_use = true
					return false
				end
			end)
		end
		if not in_use then
			uci_foreach("nodes", function(n)
				if n.preproxy_node == id or n.to_node == id or list_has(n.urltest_node, id) then
					in_use = true
					return false
				end
			end)
		end
		if not in_use and uci_get("@global[0]", "socks_enabled") == "1" then
			uci_foreach("socks", function(sk)
				if sk.enabled ~= "0" and (sk.node == id or list_has(sk.autoswitch_backup_node, id)) then
					in_use = true
					return false
				end
			end)
		end
	end
	if in_use then
		luci.sys.call("(/etc/init.d/kwall restart) </dev/null >/dev/null 2>&1 &")
	end

	http_write_json({
		ok = true,
		created = is_create or nil,
		id = id,
		remarks = remarks,
		group = (group ~= "") and group or "default",
		user_edited = locked_str,
		reloading = in_use,
		uci_changes_count = changes_cnt,
	})
end

local function reset_node_overrides()
	local id = api.trim(http.formvalue("id") or "")
	local sec = (id ~= "" and id:match("^[%w_%-]+$")) and uci_get(id) or nil
	if not sec or sec[".type"] ~= "nodes" then
		http_write_json({ ok = false, message = i18n.translate("Node does not exist.") })
		return
	end
	local orig = (sec.sub_orig and jsonParse(sec.sub_orig)) or nil
	local restored_cnt = 0
	if type(orig) == "table" then
		for k, v in pairs(orig) do
			if type(k) == "string" and k ~= "" and k:sub(1, 1) ~= "." and k ~= "user_edited" and k ~= "sub_orig" and k ~= "is_fav" and k ~= "add_mode" and k ~= "add_from" then
				if v == "__nil__" then
					uci:delete(c_config, id, k)
				else
					uci_set(id, k, v)
				end
				restored_cnt = restored_cnt + 1
			end
		end
	end
	uci:delete(c_config, id, "user_edited")
	uci:delete(c_config, id, "sub_orig")
	local changes_cnt = persist_uci_without_procd_reload()
	local reloaded = trigger_background_service_reload()
	local after_sec = uci_get(id) or {}
	http_write_json({
		ok = true,
		restored = restored_cnt,
		remarks = after_sec.remarks or id,
		reloaded = reloaded,
		uci_changes_count = changes_cnt,
	})
end

local function probe_single_node_exit_geo(nid, test_opts)
	local sec = (nid ~= "" and nid:match("^[%w_%-]+$")) and uci_get(nid) or nil
	if not sec or sec[".type"] ~= "nodes" or (sec.protocol and sec.protocol:find("^_")) then
		return { ok = false, id = nid, message = i18n.translate("Node does not exist.") }
	end
	if test_opts and test_opts.mock_probe_fn then
		local mock_res = test_opts.mock_probe_fn(nid, sec)
		if mock_res and mock_res.cc then
			api.write_node_loc_cache(nid, mock_res.cc, mock_res.ip, mock_res.org)
			local det = api.read_node_loc_detail_cache()[nid] or {}
			return {
				ok = true,
				id = nid,
				remarks = sec.remarks or nid,
				cc = det.cc or mock_res.cc,
				ip = det.ip or mock_res.ip or "",
				org = det.org or mock_res.org or "",
				inferred_cc = det.inferred_cc or "",
				mismatch = det.mismatch == true,
				ai_restricted = det.ai_restricted == true,
			}
		end
		return { ok = false, id = nid, remarks = sec.remarks or nid, message = (mock_res and mock_res.message) or i18n.translate("Unreachable") }
	end

	-- Spin up isolated local socks instance on an ephemeral port to query real exit geo (3-tier fallback: ipinfo -> ip.sb -> cloudflare trace)
	local tmp_port = api.get_new_port and api.get_new_port() or tostring(49200 + (os.time() % 500))
	local flag = "geo_vfy_" .. nid .. "_" .. tostring(nixio.getpid() or "0")
	local cfg_file = flag .. ".json"
	local rc = luci.sys.call(string.format(
		"NO_REC_PROCESS=1 /usr/share/kwall/app.sh run_socks flag=%s node=%s bind=127.0.0.1 socks_port=%s config_file=%s >/dev/null 2>&1",
		util.shellquote(flag), util.shellquote(nid), util.shellquote(tostring(tmp_port)), util.shellquote(cfg_file)
	))
	local socks_u = util.shellquote("socks5h://127.0.0.1:" .. tostring(tmp_port))
	-- Wait up to ~2.2s for temporary socks listener
	local listener_ready = false
	if rc == 0 then
		for _ = 1, 11 do
			if luci.sys.call("busybox netstat -tuln 2>/dev/null | grep -q ':" .. tostring(tmp_port) .. " '") == 0 then
				listener_ready = true
				break
			end
			pcall(function() nixio.nanosleep(0, 200000000) end)
		end
	end

	local cc, ip_val, org_val = "", "", ""
	if listener_ready then
		-- Tier 1: ipinfo.io/json
		local raw1 = luci.sys.exec('/usr/bin/curl --connect-timeout 3 --max-time 5 -fsSL -A "Mozilla/5.0" -x ' .. socks_u .. ' "https://ipinfo.io/json" 2>/dev/null') or ""
		if raw1 ~= "" then
			local j1 = jsonParse(raw1)
			if type(j1) == "table" and type(j1.country) == "string" and #j1.country == 2 then
				cc = j1.country:upper()
				ip_val = tostring(j1.ip or "")
				org_val = tostring(j1.org or "")
			end
		end
		-- Tier 2: api.ip.sb/geoip
		if cc == "" then
			local raw2 = luci.sys.exec('/usr/bin/curl --connect-timeout 3 --max-time 5 -fsSL -A "Mozilla/5.0" -x ' .. socks_u .. ' "https://api.ip.sb/geoip" 2>/dev/null') or ""
			if raw2 ~= "" then
				local j2 = jsonParse(raw2)
				if type(j2) == "table" and type(j2.country_code) == "string" and #j2.country_code == 2 then
					cc = j2.country_code:upper()
					ip_val = tostring(j2.ip or "")
					org_val = tostring(j2.organization or j2.isp or "")
				end
			end
		end
		-- Tier 3: cloudflare cdn-cgi/trace
		if cc == "" then
			local raw3 = luci.sys.exec('/usr/bin/curl --connect-timeout 3 --max-time 5 -fsSL -A "Mozilla/5.0" -x ' .. socks_u .. ' "https://www.cloudflare.com/cdn-cgi/trace" 2>/dev/null') or ""
			if raw3 ~= "" then
				for ln in raw3:gmatch("[^\r\n]+") do
					local k, v = ln:match("^([%w_]+)=(.+)$")
					if k == "loc" and #v == 2 then cc = v:upper()
					elseif k == "ip" then ip_val = v end
				end
			end
		end
	end

	local q_prefix = util.shellquote(api.TMP_PATH .. "/" .. flag)
	luci.sys.call(string.format(
		"for _p in $(busybox pgrep -af %s 2>/dev/null | awk '!/ctrl_nodes/ {print $1}'); do kill -9 \"$_p\" 2>/dev/null; done; rm -f %s* 2>/dev/null",
		q_prefix, q_prefix
	))

	if rc ~= 0 or cc == "" then
		return { ok = false, id = nid, remarks = sec.remarks or nid, message = i18n.translate("Failed to measure exit region (node unreachable or timed out).") }
	end

	api.write_node_loc_cache(nid, cc, ip_val, org_val)
	local det = api.read_node_loc_detail_cache()[nid] or {}
	return {
		ok = true,
		id = nid,
		remarks = sec.remarks or nid,
		cc = cc,
		ip = ip_val,
		org = org_val,
		inferred_cc = det.inferred_cc or "",
		mismatch = det.mismatch == true,
		ai_restricted = det.ai_restricted == true,
	}
end

local function verify_node_region(test_opts)
	local scope = api.trim((test_opts and test_opts.scope) or http.formvalue("scope") or "")
	local single_id = api.trim((test_opts and test_opts.id) or http.formvalue("id") or "")
	local target_ids = {}

	if scope == "ai_pool" then
		local cands = api.get_ai_sticky_candidates(6, "sing-box")
		for _, cid in ipairs(cands or {}) do
			target_ids[#target_ids + 1] = cid
		end
	elseif single_id ~= "" then
		target_ids[1] = single_id
	end

	if #target_ids == 0 then
		http_write_json({ ok = false, message = i18n.translate("No eligible candidate nodes to verify.") })
		return
	end

	local results = {}
	local restricted_evicted = 0
	local mismatch_cnt = 0
	for _, tid in ipairs(target_ids) do
		local r = probe_single_node_exit_geo(tid, test_opts)
		results[#results + 1] = r
		if r.ok then
			if r.mismatch then mismatch_cnt = mismatch_cnt + 1 end
			if r.ai_restricted then restricted_evicted = restricted_evicted + 1 end
		end
	end

	local reloaded = false
	if restricted_evicted > 0 and uci_get("@global[0]", "enabled") == "1" and not (test_opts and test_opts.skip_reload) then
		local g_nid = uci_get("@global[0]", "node") or ""
		if g_nid ~= "" and uci_get(g_nid, "protocol") == "_shunt" then
			reloaded = trigger_background_service_reload()
		end
	end

	http_write_json({
		ok = true,
		checked_count = #results,
		mismatch_count = mismatch_cnt,
		evicted_ai_restricted = restricted_evicted,
		reloaded = reloaded,
		results = results,
	})
end

local function toggle_node_fav()
	local raw_ids = api.trim(http.formvalue("ids") or http.formvalue("id") or "")
	local req_fav = http.formvalue("fav")
	if raw_ids == "" then
		http_write_json({ ok = false, message = i18n.translate("Invalid node ID.") })
		return
	end
	local changed = {}
	local touched = false
	for nid in raw_ids:gmatch("[^,%s]+") do
		if nid:match("^[%w_%-]+$") then
			local nsec = uci_get(nid)
			if nsec and nsec[".type"] == "nodes" and not tostring(nsec.protocol or ""):find("^_") then
				local cur = (nsec.is_fav == "1")
				local target
				if req_fav == "1" then
					target = true
				elseif req_fav == "0" then
					target = false
				else
					target = not cur
				end
				if target ~= cur then
					if target then
						uci_set(nid, "is_fav", "1")
					else
						uci_del(nid, "is_fav")
					end
					touched = true
				end
				changed[nid] = target and "1" or "0"
			end
		end
	end
	local uci_cnt = 0
	if touched then
		uci_cnt = persist_uci_without_procd_reload() or 0
	end
	local fav_count = 0
	uci_foreach("nodes", function(nd)
		if nd.is_fav == "1" and not tostring(nd.protocol or ""):find("^_") then
			fav_count = fav_count + 1
		end
	end)
	http_write_json({
		ok = true,
		changed = changed,
		fav_count = fav_count,
		uci_changes_count = uci_cnt,
	})
end

M.gen_client_config = gen_client_config
M.add_node = add_node
M.set_node = set_node
M.copy_node = copy_node
M.clear_all_nodes = clear_all_nodes
M._scan_selected_node_refs = scan_selected_node_refs
M.delete_select_nodes = delete_select_nodes
M.get_node = get_node
M.reassign_group = reassign_group
M.subscribe_del_node = subscribe_del_node
M.subscribe_del_all = subscribe_del_all
M.subscribe_status = subscribe_status
M.subscribe_manual = subscribe_manual
M.subscribe_manual_all = subscribe_manual_all
M.fetch_certsha256 = fetch_certsha256
M.fetch_cert_info = fetch_cert_info
M.gen_crypto_key = gen_crypto_key
M.quick_toggle = quick_toggle
M.quick_setup = quick_setup
M.node_overview_data = node_overview_data
M.preview_node_outbound = preview_node_outbound
M.find_dup_nodes = find_dup_nodes
M.delete_dup_nodes = delete_dup_nodes
M.smart_import = smart_import
M.test_chain_proxy = test_chain_proxy
M.save_subscribe_quick = save_subscribe_quick
M.delete_subscribe_quick = delete_subscribe_quick
M.save_node_quick = save_node_quick
M.reset_node_overrides = reset_node_overrides
M.verify_node_region = verify_node_region

local function preview_batch_group()
	local id = api.trim(http.formvalue("id") or "")
	local node_group = api.trim(http.formvalue("node_group") or "")
	local rule = api.trim(http.formvalue("node_match_rule") or "")
	local ex_info = (http.formvalue("urltest_exclude_info") ~= "0") and "1" or "0"
	local ex_mult = (http.formvalue("urltest_exclude_mult") == "1") and "1" or "0"
	local safe_only = (http.formvalue("urltest_safe_only") == "1") and "1" or "0"
	local keep_top = tostring(tonumber(http.formvalue("urltest_keep_top") or "0") or 0)
	local matched_ids = api.get_batch_nodes({
		[".name"] = id,
		node_add_mode = "batch",
		node_group = node_group,
		node_match_rule = rule,
		urltest_exclude_info = ex_info,
		urltest_exclude_mult = ex_mult,
		urltest_safe_only = safe_only,
		urltest_keep_top = keep_top,
	})
	local prio_rule = api.trim(http.formvalue("urltest_priority_filter") or "")
	local samples = {}
	local t1_cnt, t2_cnt = 0, 0
	for i = 1, #matched_ids do
		local sec = uci_get(matched_ids[i])
		local rmk = (sec and sec.remarks) or matched_ids[i]
		if i <= 10 then samples[#samples + 1] = rmk end
		if prio_rule ~= "" and type(api.match_node_rule) == "function" then
			if api.match_node_rule(rmk, prio_rule) then t1_cnt = t1_cnt + 1 else t2_cnt = t2_cnt + 1 end
		end
	end
	http_write_json({
		ok = true,
		count = #matched_ids,
		samples = samples,
		tier1_count = t1_cnt,
		tier2_count = t2_cnt,
	})
end

local function clean_timeout_nodes()
	local mode = api.trim(http.formvalue("mode") or "preview")
	local group_filter = api.trim(http.formvalue("group") or "")
	local client_ids_raw = api.trim(http.formvalue("client_timeout_ids") or "")
	local client_timeout_set = {}
	for cid in client_ids_raw:gmatch("[^,%s]+") do
		if cid ~= "" then client_timeout_set[cid] = true end
	end

	local delays = api.read_delays_cache()
	local detects = api.read_detect_cache and api.read_detect_cache() or {}

	-- Gather all normal candidate timeout nodes first
	local cand_set = {}
	local protected_fav_cnt = 0
	local protected_ref_cnt = 0

	uci_foreach("nodes", function(nd)
		local nid = nd[".name"]
		local proto = tostring(nd.protocol or "")
		if not nid or proto:sub(1, 1) == "_" then return end
		if group_filter ~= "" then
			local gn = (nd.group and nd.group ~= "") and nd.group or "default"
			if gn:lower() ~= group_filter:lower() then return end
		end
		if api.is_failover_info_node(nd.remarks or "") then return end

		local drec = delays[nid]
		local trec = detects[nid]
		local is_timed_out = false
		if drec then
			if drec.code == "ok" and tonumber(drec.ms) and tonumber(drec.ms) > 0 then
				is_timed_out = false
			elseif drec.code and drec.code ~= "ok" then
				is_timed_out = true
			end
		elseif trec then
			if tonumber(trec.ping) == -1 then
				is_timed_out = true
			end
		elseif client_timeout_set[nid] then
			is_timed_out = true
		end

		if is_timed_out then
			if nd.is_fav == "1" then
				protected_fav_cnt = protected_fav_cnt + 1
			else
				cand_set[nid] = true
			end
		end
	end)

	-- Exclude any node referenced by Global, Simple Shunt, Socks, URLTest, or Chain Proxy
	local ref_items = scan_selected_node_refs(cand_set)
	for _, r in ipairs(ref_items) do
		if r.id and cand_set[r.id] then
			cand_set[r.id] = nil
			protected_ref_cnt = protected_ref_cnt + 1
		end
	end

	local final_ids = {}
	local sample_names = {}
	uci_foreach("nodes", function(nd)
		local nid = nd[".name"]
		if cand_set[nid] then
			final_ids[#final_ids + 1] = nid
			if #sample_names < 6 then
				sample_names[#sample_names + 1] = nd.remarks or nid
			end
		end
	end)

	if mode == "preview" then
		http_write_json({
			ok = true,
			count = #final_ids,
			protected_fav = protected_fav_cnt,
			protected_ref = protected_ref_cnt,
			samples = sample_names,
		})
		return
	end

	if #final_ids == 0 then
		http_write_json({ ok = true, deleted = 0 })
		return
	end
	local deleted_cnt = purge_nodes_and_cleanup_refs(cand_set)
	local uci_cnt = persist_uci_without_procd_reload()
	http_write_json({
		ok = true,
		deleted = deleted_cnt,
		uci_changes_count = uci_cnt,
	})
end


local function sub_retry_via_proxy()
	local sid = api.trim(http.formvalue("section") or http.formvalue("id") or "")
	local ssec = (sid ~= "") and uci_get(sid) or nil
	if not ssec or ssec[".type"] ~= "subscribe_list" then
		http_write_json({ ok = false, message = i18n.translate("Subscription not found.") })
		return
	end
	uci_set(sid, "access_mode", "proxy")
	persist_uci_without_procd_reload()
	start_manual_subscribe("start " .. util.shellquote(sid) .. " manual")
	http_write_json({ ok = true, section = sid, access_mode = "proxy" })
end

local function save_node_list_pref()
	local vm = api.trim(http.formvalue("view_mode") or "")
	if vm ~= "grid" and vm ~= "table" then
		http_write_json({ ok = false, message = i18n.translate("Invalid view mode.") })
		return
	end
	local gother_id = nil
	uci_foreach("global_other", function(s)
		gother_id = s[".name"]
		return false
	end)
	if not gother_id or gother_id == "" then
		gother_id = uci:add(c_config, "global_other")
	end
	uci_set(gother_id, "node_list_view", vm)
	local chg = persist_uci_without_procd_reload()
	http_write_json({ ok = true, view_mode = vm, uci_changes_count = chg })
end

M.toggle_node_fav = toggle_node_fav
M.save_node_list_pref = save_node_list_pref
M.clean_timeout_nodes = clean_timeout_nodes
M.preview_batch_group = preview_batch_group
local function dangling_refs_action()
	local act = api.trim(http.formvalue("act") or "scan")
	if act == "repair" then
		local target = api.trim(http.formvalue("target") or "")
		local res = api.repair_dangling_node_references(target)
		if res and res.ok and (tonumber(res.repaired) or 0) > 0 and uci_get("@global[0]", "enabled") == "1" then
			trigger_background_service_reload()
		end
		local fresh = api.scan_dangling_node_references()
		http_write_json({ ok = true, repaired = (res and res.repaired) or 0, scan = fresh })
		return
	end
	http_write_json({ ok = true, scan = api.scan_dangling_node_references() })
end

local function probe_warp_endpoints()
	local mode = api.trim(http.formvalue("protocol") or "warp")
	local list = api.probe_warp_clean_endpoints(mode)
	http_write_json({ ok = true, protocol = mode, endpoints = list or {} })
end

local function sub_retry_once_direct()
	local sid = api.trim(http.formvalue("section") or http.formvalue("id") or "")
	local ssec = (sid ~= "") and uci_get(sid) or nil
	if not ssec or ssec[".type"] ~= "subscribe_list" then
		http_write_json({ ok = false, message = i18n.translate("Subscription not found.") })
		return
	end
	start_manual_subscribe("start " .. util.shellquote(sid) .. " manual once_direct")
	http_write_json({ ok = true, section = sid, once_direct = true })
end

local function batch_assign_urltest_group()
	local gid = api.trim(http.formvalue("group_id") or "")
	local act = api.trim(http.formvalue("act") or "add")
	local raw_ids = http.formvalue("ids") or ""
	local gsec = (gid ~= "" and gid:match("^[%w_%-]+$")) and uci_get(gid) or nil
	if not gsec or tostring(gsec.protocol or "") ~= "_urltest" then
		http_write_json({ ok = false, message = i18n.translate("Target URLTest / Fallback policy group not found.") })
		return
	end
	if tostring(gsec.node_add_mode or "") == "batch" then
		http_write_json({
			ok = false,
			message = i18n.translate("This policy group uses automatic keyword matching mode; switch its Add Mode to Manual in group config to manage fixed members."),
		})
		return
	end

	local cur = gsec.urltest_node
	local cur_list = {}
	if type(cur) == "table" then
		for _, x in ipairs(cur) do
			local tx = api.trim(tostring(x or ""))
			if tx ~= "" then cur_list[#cur_list + 1] = tx end
		end
	elseif type(cur) == "string" and cur ~= "" then
		for tx in cur:gmatch("%S+") do cur_list[#cur_list + 1] = tx end
	end

	local cur_set = {}
	for _, x in ipairs(cur_list) do cur_set[x] = true end

	local req_ids = {}
	local req_set = {}
	for id in raw_ids:gmatch("[^,%s]+") do
		if id ~= gid and id:match("^[%w_%-]+$") and not req_set[id] then
			local nsec = uci_get(id)
			if nsec and not tostring(nsec.protocol or ""):find("^_") then
				req_set[id] = true
				req_ids[#req_ids + 1] = id
			end
		end
	end
	if #req_ids == 0 then
		http_write_json({ ok = false, message = i18n.translate("No eligible standard proxy nodes selected.") })
		return
	end

	local changed_cnt = 0
	local skipped_cycle = {}
	local next_list = {}

	if act == "remove" then
		for _, x in ipairs(cur_list) do
			if req_set[x] then
				changed_cnt = changed_cnt + 1
			else
				next_list[#next_list + 1] = x
			end
		end
	else
		for _, x in ipairs(cur_list) do next_list[#next_list + 1] = x end
		for _, id in ipairs(req_ids) do
			if not cur_set[id] then
				local trial = {}
				for _, x in ipairs(next_list) do trial[#trial + 1] = x end
				trial[#trial + 1] = id
				local has_cyc = api.has_node_cycle and api.has_node_cycle(gid, { node_add_mode = "manual", urltest_node = trial })
				local nsec = uci_get(id) or {}
				local uses_self_pre = (tostring(nsec.chain_proxy or "") == "1" and api.trim(tostring(nsec.preproxy_node or "")) == gid)
				if has_cyc or uses_self_pre then
					skipped_cycle[#skipped_cycle + 1] = nsec.remarks or id
				else
					cur_set[id] = true
					next_list[#next_list + 1] = id
					changed_cnt = changed_cnt + 1
				end
			end
		end
	end

	if #next_list > 0 then
		uci_set(gid, "urltest_node", next_list)
	else
		uci_del(gid, "urltest_node")
	end
	local rem_changes = persist_uci_without_procd_reload()
	http_write_json({
		ok = true,
		group_id = gid,
		group_remark = gsec.remarks or gid,
		act = act,
		changed_count = changed_cnt,
		total_members = #next_list,
		skipped_cycle = (#skipped_cycle > 0) and skipped_cycle or nil,
		uci_changes_count = rem_changes,
		urltest_node = next_list,
	})
end

local function lan_socks_share_info()
	local lan_ip = api.get_router_lan_ipv4()
	local socks_main_on = (uci_get("@global[0]", "socks_enabled") == "1")
	local has_sb = (api.finded_com("sing-box") ~= nil and api.finded_com("sing-box") ~= false)
	local node_map = build_node_remark_map()
	local items = {}
	uci_foreach("socks", function(sk)
		local sid = sk[".name"]
		local port = tonumber(sk.port) or 0
		if port > 0 then
			local http_port = tonumber(sk.http_port or 0) or 0
			local bind_local = (sk.bind_local == "1")
			local cfg_nid = sk.node or "default"
			local nsec = (cfg_nid ~= "default" and cfg_nid ~= "") and uci_get(cfg_nid) or nil
			local ntype = nsec and tostring(nsec.type or ""):lower() or ""
			local is_mixed = (ntype == "sing-box" or ((ntype == "socks" or ntype == "") and has_sb)) and ((sk.mixed or "1") ~= "0")
			local has_auth = (sk.enable_auth == "1" and api.trim(tostring(sk.username or "")) ~= "" and tostring(sk.password or "") ~= "")
			items[#items + 1] = {
				id = sid,
				enabled = (socks_main_on and sk.enabled == "1"),
				port = port,
				http_port = http_port,
				is_mixed = is_mixed,
				bind_local = bind_local,
				has_auth = has_auth,
				username = has_auth and api.trim(tostring(sk.username)) or "",
				password = has_auth and tostring(sk.password) or "",
				node_label = (cfg_nid == "default") and i18n.translate("Follow Current Main Node") or (node_map[cfg_nid] or cfg_nid),
			}
		end
	end)
	http_write_json({
		ok = true,
		lan_ip = lan_ip,
		socks_enabled = socks_main_on,
		instances = items,
	})
end

local function save_socks_quick()
	local raw_id = api.trim(http.formvalue("id") or "")
	local is_create = (raw_id == "")
	local sec = {}
	if not is_create then
		sec = (raw_id:match("^[%w_%-]+$")) and uci_get(raw_id) or nil
		if not sec or sec[".type"] ~= "socks" then
			http_write_json({ ok = false, message = i18n.translate("Socks instance does not exist.") })
			return
		end
	end

	local enabled = (http.formvalue("enabled") == "0") and "0" or "1"
	local auto_enable_main = (http.formvalue("auto_enable_main") == "1")
	local node = api.trim(http.formvalue("node") or "")
	if node == "" then node = "default" end

	local p = tonumber(api.trim(http.formvalue("port") or ""))
	if not p or p ~= math.floor(p) or p < 1 or p > 65535 then
		http_write_json({ ok = false, message = i18n.translate("Port must be between 1 and 65535.") })
		return
	end

	local port_conflict = false
	uci_foreach("socks", function(sk)
		if sk[".name"] ~= raw_id then
			if tonumber(sk.port) == p or (tonumber(sk.http_port or 0) or 0) == p then
				port_conflict = true
				return false
			end
		end
	end)
	if port_conflict then
		http_write_json({ ok = false, message = i18n.translatef("Listen Port %d is already occupied by another Local Socks instance.", p) })
		return
	end

	local has_sb = (api.finded_com("sing-box") ~= nil and api.finded_com("sing-box") ~= false)
	local mixed = (has_sb and http.formvalue("mixed") == "0") and "0" or "1"
	local enable_http = (has_sb and http.formvalue("enable_http") == "1")
	local hp = 0
	if enable_http then
		hp = tonumber(api.trim(http.formvalue("http_port") or ""))
		if not hp or hp ~= math.floor(hp) or hp < 1 or hp > 65535 then
			http_write_json({ ok = false, message = i18n.translate("Port must be between 1 and 65535.") })
			return
		end
		if hp == p then
			http_write_json({ ok = false, message = i18n.translate("Separate HTTP port cannot be identical to Listen Port; enable Mixed Port above to share one port.") })
			return
		end
		local hp_conflict = false
		uci_foreach("socks", function(sk)
			if sk[".name"] ~= raw_id then
				if tonumber(sk.port) == hp or (tonumber(sk.http_port or 0) or 0) == hp then
					hp_conflict = true
					return false
				end
			end
		end)
		if hp_conflict then
			http_write_json({ ok = false, message = i18n.translatef("HTTP Listen Port %d is already occupied by another Local Socks instance.", hp) })
			return
		end
	end

	if node == "default" then
		if not is_create and uci_get("@global[0]", "node") == raw_id then
			http_write_json({ ok = false, message = i18n.translate("This Socks instance is currently selected as the global outbound node and cannot be set to Follow Current Main Node.") })
			return
		end
	else
		local nsec = (node:match("^[%w_%-]+$")) and uci_get(node) or nil
		if not nsec or nsec[".type"] ~= "nodes" then
			http_write_json({ ok = false, message = i18n.translate("Node does not exist.") })
			return
		end
	end

	local bind_local = (http.formvalue("bind_local") == "1") and "1" or "0"
	local enable_auth = (http.formvalue("enable_auth") == "1") and "1" or "0"
	local auth_user = api.trim(tostring(http.formvalue("username") or ""))
	local auth_pass = tostring(http.formvalue("password") or "")
	if enable_auth == "1" then
		if auth_user == "" then
			http_write_json({ ok = false, message = i18n.translate("Username cannot be empty when authentication is enabled.") })
			return
		end
		if auth_user:find(":", 1, true) or auth_user:find("[%c%s]") then
			http_write_json({ ok = false, message = i18n.translate("Username cannot contain spaces, colons (:), or control characters.") })
			return
		end
		if api.trim(auth_pass) == "" then
			http_write_json({ ok = false, message = i18n.translate("Password cannot be empty when authentication is enabled.") })
			return
		end
		if auth_pass:find("%c") then
			http_write_json({ ok = false, message = i18n.translate("Password cannot contain control characters.") })
			return
		end
	end

	local enable_log = (http.formvalue("log") == "1") and "1" or "0"
	local apply_now = (http.formvalue("apply") == "1")
	local prev_socks_on = (uci_get("@global[0]", "socks_enabled") == "1")

	local sid = raw_id
	if is_create then
		for _ = 1, 8 do
			local cand = "socks_" .. api.gen_random_char(5)
			if not uci_get(cand) then
				sid = cand
				break
			end
		end
		if sid == "" then sid = "socks_" .. api.gen_random_char(6) end
		uci:section(c_config, "socks", sid, {
			enabled = enabled,
			node = node,
			port = tostring(p),
		})
	else
		if tostring(sec.enabled or "") ~= enabled then uci_set(sid, "enabled", enabled) end
		if tostring(sec.node or "") ~= node then uci_set(sid, "node", node) end
		if tostring(sec.port or "") ~= tostring(p) then uci_set(sid, "port", tostring(p)) end
	end

	-- Zero unmodified-default UCI bloat: persist only non-default overrides and clean up options returned to default
	if has_sb then
		if mixed == "0" then
			if tostring(sec.mixed or "") ~= "0" then uci_set(sid, "mixed", "0") end
		elseif sec.mixed ~= nil then
			uci_del(sid, "mixed")
		end

		if enable_http and hp > 0 then
			if tostring(sec.http_port or "") ~= tostring(hp) then uci_set(sid, "http_port", tostring(hp)) end
		elseif sec.http_port ~= nil then
			uci_del(sid, "http_port")
		end
	end

	if bind_local == "1" then
		if tostring(sec.bind_local or "") ~= "1" then uci_set(sid, "bind_local", "1") end
	elseif sec.bind_local ~= nil then
		uci_del(sid, "bind_local")
	end

	if enable_auth == "1" then
		if tostring(sec.enable_auth or "") ~= "1" then uci_set(sid, "enable_auth", "1") end
		if tostring(sec.username or "") ~= auth_user then uci_set(sid, "username", auth_user) end
		if tostring(sec.password or "") ~= auth_pass then uci_set(sid, "password", auth_pass) end
	elseif sec.enable_auth ~= nil then
		uci_del(sid, "enable_auth")
	end

	if enable_log == "1" then
		if tostring(sec.log or "") ~= "1" then uci_set(sid, "log", "1") end
	elseif sec.log ~= nil then
		uci_del(sid, "log")
	end

	if auto_enable_main and enabled == "1" and uci_get("@global[0]", "socks_enabled") ~= "1" then
		uci_set("@global[0]", "socks_enabled", "1")
	end

	local changes_cnt = persist_uci_without_procd_reload()
	local now_socks_on = (uci_get("@global[0]", "socks_enabled") == "1")
	local now_global_on = (uci_get("@global[0]", "enabled") == "1")
	local reloaded = false
	if apply_now and (now_socks_on or now_global_on or prev_socks_on) then
		luci.sys.call("(/etc/init.d/kwall restart) </dev/null >/dev/null 2>&1 &")
		reloaded = true
	end

	http_write_json({
		ok = true,
		created = is_create or nil,
		id = sid,
		port = p,
		http_port = (enable_http and hp > 0) and hp or nil,
		reloaded = reloaded,
		socks_enabled = now_socks_on,
		uci_changes_count = changes_cnt,
	})
end

local function preview_subscribe_url()
	local raw_url = api.trim(http.formvalue("url") or "")
	local access_mode = api.trim(http.formvalue("access_mode") or "")
	local ua = api.trim(http.formvalue("user_agent") or "")
	if ua == "" then
		ua = api.trim(uci_get("@global_subscribe[0]", "user_agent") or "")
	end
	local is_auto_ua = (ua == "")
	if is_auto_ua then
		ua = "clash.meta/v1.19.10"
	end

	local csc_env = get_csc_env()
	local clean_url, unwrapped_name, _, _, url_err = normalize_and_validate_sub_url(raw_url, csc_env, false)
	if not clean_url then
		http_write_json({ ok = false, message = url_err })
		return
	end
	raw_url = clean_url

	local socks_server = api.get_cache_var("GLOBAL_SOCKS_server")
	local proxy_avail = (socks_server and socks_server ~= "") and true or false
	local tmp_base = "/tmp/kwl_subprev_" .. api.gen_random_char(8)
	local tmp_body = tmp_base .. ".body"
	local tmp_hdr = tmp_base .. ".hdr"

	local HTTP2_RETRY_CODES = { [16] = true, [35] = true, [52] = true, [56] = true, [92] = true }
	local function run_bounded_fetch(mode_try, force_h1, try_ua)
		local args = {
			"-skL",
			"--connect-timeout 3",
			"--max-time 5",
			"--max-filesize 2097152",
			"-D " .. util.shellquote(tmp_hdr),
			"-A " .. util.shellquote(try_ua or ua),
			"-w '%{http_code}'",
		}
		if force_h1 then args[#args + 1] = "--http1.1" end
		local rc, out
		if mode_try == "proxy" then
			rc, out = api.curl_proxy(raw_url, tmp_body, args)
		elseif mode_try == "direct" then
			rc, out = api.curl_direct(raw_url, tmp_body, args)
		else
			rc, out = api.curl_logic(raw_url, tmp_body, args)
		end
		local hc = tonumber(tostring(out or ""):match("(%d%d%d)%s*$")) or 0
		if rc ~= 0 and hc == 0 and (not force_h1) and HTTP2_RETRY_CODES[tonumber(rc) or -1] then
			return run_bounded_fetch(mode_try, true, try_ua)
		end
		return tonumber(rc) or 1, hc
	end

	local function fetch_with_ua(mode_try, try_ua)
		api.remove(tmp_body)
		api.remove(tmp_hdr)
		local r, h = run_bounded_fetch(mode_try, false, try_ua)
		local b = fs.access(tmp_body) and (fs.readfile(tmp_body) or "") or ""
		local hd = fs.access(tmp_hdr) and (fs.readfile(tmp_hdr) or "") or ""
		api.remove(tmp_body)
		api.remove(tmp_hdr)
		return r, h, b, hd
	end

	local eff_mode = (access_mode == "direct" or access_mode == "proxy") and access_mode or "auto"
	local rc, hc = 1, 0
	local body_raw, hdr_raw = "", ""
	local used_fb_ua = false
	local ok_exec, exec_err = pcall(function()
		rc, hc, body_raw, hdr_raw = fetch_with_ua(eff_mode, ua)
		if is_auto_ua and ((hc >= 400) or (rc == 0 and hc == 200 and api.trim(body_raw) == "")) then
			rc, hc, body_raw, hdr_raw = fetch_with_ua(eff_mode, "v2rayN/7.10")
			used_fb_ua = true
		end
	end)
	api.remove(tmp_body)
	api.remove(tmp_hdr)

	if not ok_exec then
		http_write_json({ ok = false, message = tostring(exec_err or "Preview error") })
		return
	end

	if rc ~= 0 or hc ~= 200 or api.trim(body_raw) == "" then
		local diag = csc_env.classify_sub_download_failure
			and csc_env.classify_sub_download_failure(rc, hc, body_raw:sub(1, 512), eff_mode == "proxy" and "proxy" or "direct")
			or { title = "HTTP " .. tostring(hc) .. " (curl " .. tostring(rc) .. ")" }
		http_write_json({
			ok = false,
			http_code = hc,
			curl_rc = rc,
			error_code = diag.code or "",
			message = diag.title or i18n.translate("Subscription fetch failed."),
			advice = diag.tip or "",
			suggest_proxy = (eff_mode ~= "proxy" and proxy_avail) and true or false,
		})
		return
	end

	local inspect_opts = {
		allow_sub_url = false,
		default_format_label = "Base64 / URI",
		filter_protocol_mode = api.trim(http.formvalue("filter_protocol_mode") or "0"),
		filter_protocol_list = http.formvalue("filter_protocol_list") or "",
		remark_prefix = http.formvalue("remark_prefix") or "",
	}
	local parsed = inspect_import_payload(body_raw, csc_env, inspect_opts)
	if is_auto_ua and (not used_fb_ua) and ((not parsed.ok) or (parsed.count or 0) == 0) then
		local rc2, hc2, body2, hdr2
		local ok2 = pcall(function()
			rc2, hc2, body2, hdr2 = fetch_with_ua(eff_mode, "v2rayN/7.10")
		end)
		if ok2 and rc2 == 0 and hc2 == 200 and api.trim(body2) ~= "" then
			local parsed2 = inspect_import_payload(body2, csc_env, inspect_opts)
			if parsed2.ok and (parsed2.count or 0) > 0 then
				parsed = parsed2
				body_raw = body2
				if api.trim(hdr2) ~= "" then hdr_raw = hdr2 end
			end
		end
	end

	if not parsed.ok or (parsed.count or 0) == 0 then
		local pmsg = csc_env.extract_sub_provider_error_msg and csc_env.extract_sub_provider_error_msg(body_raw:sub(1, 512)) or nil
		http_write_json({
			ok = false,
			error_code = pmsg and "PROVIDER_MSG" or "EMPTY_NODES",
			message = pmsg and (i18n.translate("Provider returned message:") .. " " .. pmsg) or i18n.translate("Fetched HTTP 200, but 0 recognizable proxy nodes were found."),
			suggest_proxy = (eff_mode ~= "proxy" and proxy_avail) and true or false,
		})
		return
	end

	local quota_summary = ""
	if csc_env.parse_clash_sub_info and hdr_raw ~= "" then
		local qi = csc_env.parse_clash_sub_info(hdr_raw)
		if type(qi) == "table" then
			local parts = {}
			if qi.used_traffic and qi.total_traffic then
				parts[#parts + 1] = tostring(qi.used_traffic) .. " / " .. tostring(qi.total_traffic)
			end
			if qi.expired_date and qi.expired_date ~= "" then
				parts[#parts + 1] = tostring(qi.expired_date)
			end
			quota_summary = table.concat(parts, " · ")
		end
	end
	if unwrapped_name == "" and csc_env.parse_hiddify_sub_metadata then
		local hmeta = csc_env.parse_hiddify_sub_metadata(hdr_raw, body_raw:sub(1, 1024), api.base64Decode)
		if type(hmeta) == "table" and hmeta.title and hmeta.title ~= "" then
			unwrapped_name = hmeta.title
		end
	end

	http_write_json({
		ok = true,
		normalized_url = raw_url,
		suggested_name = unwrapped_name,
		format = parsed.format,
		count = parsed.count,
		skipped_count = parsed.skipped_count or 0,
		protocols = parsed.protocols or {},
		samples = parsed.samples or {},
		quota_summary = quota_summary,
		used_mode = eff_mode,
	})
end

local function validate_singbox_json()
	local kind = api.trim(http.formvalue("kind") or "outbound")
	local raw = api.trim(http.formvalue("content") or "")
	if raw == "" and api.trim(http.formvalue("steps") or "") == "" then
		http_write_json({ ok = false, message = i18n.translate("Paste a JSON object first.") })
		return
	end

	local probe_cfg = nil
	local endpoint_txt = nil
	local raw_steps = api.trim(http.formvalue("steps") or "")
	if kind == "override" then
		if raw ~= "" then
			local parsed = jsonParse(raw)
			if type(parsed) ~= "table" or (#parsed > 0) or raw:sub(1, 1) ~= "{" then
				http_write_json({ ok = false, message = i18n.translate("Custom Override JSON must be a valid JSON object ({ ... }).") })
				return
			end
		elseif raw_steps == "" then
			http_write_json({ ok = false, message = i18n.translate("Paste a JSON object or enable at least one override snippet first.") })
			return
		end
		local skeleton = {
			log = { level = "error" },
			dns = {
				servers = { { tag = "direct", type = "udp", server = "223.5.5.5" } },
				rules = {},
				final = "direct",
			},
			inbounds = {},
			outbounds = {
				{ type = "direct", tag = "direct" },
			},
			route = {
				rules = {},
				final = "direct",
			},
		}
		local ov_mode = api.trim(http.formvalue("override_mode") or "override")
		local ok_sb, sb_util = pcall(require, "luci.kwall.util_sing-box")
		if ok_sb and sb_util and sb_util.apply_singbox_override_for_probe then
			probe_cfg = sb_util.apply_singbox_override_for_probe(skeleton, raw, ov_mode, raw_steps)
		else
			probe_cfg = skeleton
		end
	else
		local ob, eps, err = api.parse_custom_outbound_json(raw, "kwl-probe-out", "", "")
		if not ob then
			local msg = i18n.translate("Invalid JSON syntax in Custom Sing-Box Outbound JSON.")
			if err == "missing_type" then
				msg = i18n.translate("Custom outbound JSON must include a valid outbound \"type\" field.")
			elseif err == "invalid_server_port" then
				msg = i18n.translate("Invalid \"server_port\": must be an integer between 1 and 65535 (not a string).")
			elseif err == "missing_server" or err == "missing_server_port" then
				msg = i18n.translate("Standard proxy outbound requires non-empty \"server\" and integer \"server_port\".")
			elseif tostring(err):find("^reserved_tag:") then
				msg = i18n.translate("Outbound \"tag\" conflicts with a reserved system tag; use {{tag}} or another name.")
			elseif tostring(err):find("^invalid_object_field:") then
				msg = i18n.translate("Outbound sub-field (tls / transport / multiplex / uot) must be a JSON object.")
			end
			http_write_json({ ok = false, message = msg })
			return
		end
		if eps and eps[1] and eps[1].server then
			endpoint_txt = tostring(eps[1].server) .. ":" .. tostring(eps[1].port or 443)
		end
		local ob_list = { { type = "direct", tag = "direct" } }
		local ep_list = nil
		if tostring(ob.type) == "wireguard" then
			ep_list = { ob }
		else
			table.insert(ob_list, 1, ob)
		end
		probe_cfg = {
			log = { level = "error" },
			inbounds = {},
			outbounds = ob_list,
			endpoints = ep_list,
			route = { final = "direct" },
		}
	end

	local sb_bin = api.finded_com("sing-box")
	if not sb_bin or sb_bin == "" then
		http_write_json({
			ok = true,
			core_checked = false,
			endpoint = endpoint_txt,
			message = i18n.translate("JSON schema check passed (Sing-Box binary not installed on host)."),
		})
		return
	end

	local tmp_cfg = "/tmp/kwl_sbchk_" .. api.gen_random_char(8) .. ".json"
	fs.writefile(tmp_cfg, api.json_stringify(probe_cfg, 1))
	local out = luci.sys.exec(util.shellquote(sb_bin) .. " check --disable-color -c " .. util.shellquote(tmp_cfg) .. " 2>&1; printf '\\n__RC=%d' $?") or ""
	api.remove(tmp_cfg)

	local rc = tonumber(out:match("__RC=(%d+)%s*$")) or 1
	local clean_msg = api.trim(out:gsub("__RC=%d+%s*$", ""):gsub("[\r\n]+", " "))
	-- Strip internal temporary path from user-facing error output
	clean_msg = clean_msg:gsub("/tmp/kwl_sbchk_[%w]+%.json:?", "")
	if rc == 0 then
		http_write_json({
			ok = true,
			core_checked = true,
			endpoint = endpoint_txt,
			message = i18n.translate("Sing-Box core check passed (0 syntax/schema errors)."),
		})
	else
		http_write_json({
			ok = false,
			core_checked = true,
			message = (clean_msg ~= "" and clean_msg or i18n.translate("Sing-Box rejected this JSON configuration.")),
		})
	end
end

M.sub_retry_via_proxy = sub_retry_via_proxy
M.sub_retry_once_direct = sub_retry_once_direct
M.batch_assign_urltest_group = batch_assign_urltest_group
M.lan_socks_share_info = lan_socks_share_info
M.save_socks_quick = save_socks_quick
M.dangling_refs_action = dangling_refs_action
M.probe_warp_endpoints = probe_warp_endpoints
M.switch_group_to_fallback = switch_group_to_fallback
M.preview_subscribe_url = preview_subscribe_url

local _DIFF_REDACT_KEYS = {
	server = true, uuid = true, password = true, username = true, user = true,
	auth = true, auth_str = true, private_key = true, public_key = true,
	pre_shared_key = true, short_id = true, secret = true, token = true,
	license = true, psk = true, key = true, certificate = true,
	auth_key = true, control_url = true,
}

local function _redact_diff_ast(val, parent_k, section_ctx)
	if type(val) ~= "table" then
		local pk = parent_k and tostring(parent_k):lower() or ""
		if pk ~= "" and _DIFF_REDACT_KEYS[pk] and type(val) == "string" and val ~= "" then
			if pk == "server" and (section_ctx == "ntp" or section_ctx == "dns_rules") then
				return val
			end
			if #val <= 6 then return "***" end
			return val:sub(1, 2) .. "***" .. val:sub(-2)
		end
		return val
	end
	local out = {}
	local is_arr = (#val > 0)
	if is_arr then
		for i = 1, #val do
			out[i] = _redact_diff_ast(val[i], nil, section_ctx)
		end
		return out
	end
	for k, v in pairs(val) do
		local kl = tostring(k):lower()
		local next_ctx = section_ctx
		if not section_ctx and (kl == "ntp" or kl == "outbounds" or kl == "endpoints" or kl == "dns") then
			next_ctx = kl
		elseif section_ctx == "dns" and kl == "rules" then
			next_ctx = "dns_rules"
		end
		out[k] = _redact_diff_ast(v, k, next_ctx)
	end
	return out
end

local function _pretty_json_sorted(val, indent)
	indent = indent or 0
	local pad = string.rep("  ", indent)
	local vt = type(val)
	if vt == "nil" then return "null"
	elseif vt == "boolean" then return val and "true" or "false"
	elseif vt == "number" then return tostring(val)
	elseif vt == "string" then return jsonStringify(val) or '""'
	elseif vt ~= "table" then return jsonStringify(tostring(val)) or '""'
	end
	local cnt, max_i, is_arr = 0, 0, true
	for k, _ in pairs(val) do
		cnt = cnt + 1
		if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then
			is_arr = false
		elseif k > max_i then
			max_i = k
		end
	end
	if cnt == 0 then return "{}" end
	if is_arr and max_i == cnt then
		local parts = {}
		for i = 1, cnt do
			parts[i] = string.rep("  ", indent + 1) .. _pretty_json_sorted(val[i], indent + 1)
		end
		return "[\n" .. table.concat(parts, ",\n") .. "\n" .. pad .. "]"
	end
	local keys = {}
	for k, _ in pairs(val) do keys[#keys + 1] = tostring(k) end
	table.sort(keys)
	local parts = {}
	for _, k in ipairs(keys) do
		local raw_v = val[k]
		if raw_v == nil then raw_v = val[tonumber(k)] end
		parts[#parts + 1] = string.rep("  ", indent + 1) .. (jsonStringify(k) or ('"' .. k .. '"')) .. ": " .. _pretty_json_sorted(raw_v, indent + 1)
	end
	return "{\n" .. table.concat(parts, ",\n") .. "\n" .. pad .. "}"
end

local function _split_lines_arr(s)
	local t = {}
	for ln in (tostring(s or "") .. "\n"):gmatch("(.-)\n") do
		t[#t + 1] = ln
	end
	return t
end

local function _compute_bounded_context_diff(before_txt, after_txt, ctx_radius, max_out_lines)
	ctx_radius = ctx_radius or 2
	max_out_lines = max_out_lines or 220
	if before_txt == after_txt then
		return {}, 0, 0, false
	end
	local a = _split_lines_arr(before_txt)
	local b = _split_lines_arr(after_txt)
	local na, nb = #a, #b
	-- Fast prefix/suffix trim + line-hash anchored Myers/windowed LCS to stay O(N) on 300KB configs
	local p = 1
	while p <= na and p <= nb and a[p] == b[p] do p = p + 1 end
	local sa, sb = na, nb
	while sa >= p and sb >= p and a[sa] == b[sb] do
		sa = sa - 1
		sb = sb - 1
	end
	local ops = {}
	for i = 1, p - 1 do ops[#ops + 1] = { " ", a[i], i, i } end
	local mid_a = sa - p + 1
	local mid_b = sb - p + 1
	local added, removed = 0, 0
	if mid_a > 0 or mid_b > 0 then
		if (mid_a * mid_b) <= 160000 then
			-- Exact DP LCS on changed window
			local dp = {}
			for i = 0, mid_a do
				dp[i] = {}
				dp[i][mid_b + 1] = 0
			end
			for j = 0, mid_b + 1 do
				dp[mid_a + 1] = dp[mid_a + 1] or {}
				dp[mid_a + 1][j] = 0
			end
			for i = mid_a, 1, -1 do
				local ai = a[p + i - 1]
				local row = dp[i]
				local next_row = dp[i + 1]
				for j = mid_b, 1, -1 do
					if ai == b[p + j - 1] then
						row[j] = 1 + (next_row[j + 1] or 0)
					else
						local d1 = next_row[j] or 0
						local d2 = row[j + 1] or 0
						row[j] = (d1 >= d2) and d1 or d2
					end
				end
			end
			local i, j = 1, 1
			while i <= mid_a and j <= mid_b do
				if a[p + i - 1] == b[p + j - 1] then
					ops[#ops + 1] = { " ", a[p + i - 1], p + i - 1, p + j - 1 }
					i = i + 1; j = j + 1
				elseif (dp[i + 1][j] or 0) >= (dp[i][j + 1] or 0) then
					ops[#ops + 1] = { "-", a[p + i - 1], p + i - 1, nil }
					removed = removed + 1
					i = i + 1
				else
					ops[#ops + 1] = { "+", b[p + j - 1], nil, p + j - 1 }
					added = added + 1
					j = j + 1
				end
			end
			while i <= mid_a do
				ops[#ops + 1] = { "-", a[p + i - 1], p + i - 1, nil }
				removed = removed + 1; i = i + 1
			end
			while j <= mid_b do
				ops[#ops + 1] = { "+", b[p + j - 1], nil, p + j - 1 }
				added = added + 1; j = j + 1
			end
		else
			-- Large window greedy lookahead sync
			local ia, ib = p, p
			while ia <= sa or ib <= sb do
				if ia <= sa and ib <= sb and a[ia] == b[ib] then
					ops[#ops + 1] = { " ", a[ia], ia, ib }
					ia = ia + 1; ib = ib + 1
				else
					local sync_a, sync_b = nil, nil
					for look = 1, 24 do
						if ia + look <= sa and ib <= sb and a[ia + look] == b[ib] then
							sync_a = ia + look; break
						end
						if ib + look <= sb and ia <= sa and a[ia] == b[ib + look] then
							sync_b = ib + look; break
						end
					end
					if sync_a then
						while ia < sync_a do
							ops[#ops + 1] = { "-", a[ia], ia, nil }; removed = removed + 1; ia = ia + 1
						end
					elseif sync_b then
						while ib < sync_b do
							ops[#ops + 1] = { "+", b[ib], nil, ib }; added = added + 1; ib = ib + 1
						end
					else
						if ia <= sa then ops[#ops + 1] = { "-", a[ia], ia, nil }; removed = removed + 1; ia = ia + 1 end
						if ib <= sb then ops[#ops + 1] = { "+", b[ib], nil, ib }; added = added + 1; ib = ib + 1 end
					end
				end
			end
		end
	end
	for k = 1, (na - sa) do
		ops[#ops + 1] = { " ", a[sa + k], sa + k, sb + k }
	end

	local keep = {}
	for idx, op in ipairs(ops) do
		if op[1] ~= " " then
			for c = math.max(1, idx - ctx_radius), math.min(#ops, idx + ctx_radius) do
				keep[c] = true
			end
		end
	end
	local hunks = {}
	local truncated = false
	local prev_kept = nil
	for idx, op in ipairs(ops) do
		if keep[idx] then
			if prev_kept and idx > prev_kept + 1 then
				hunks[#hunks + 1] = "@@ ... @@"
			end
			hunks[#hunks + 1] = op[1] .. " " .. tostring(op[2] or "")
			prev_kept = idx
			if #hunks >= max_out_lines then
				truncated = true
				break
			end
		end
	end
	return hunks, added, removed, truncated
end

local function preview_singbox_override()
	local raw_patch = api.trim(http.formvalue("content") or "")
	local raw_steps = api.trim(http.formvalue("steps") or "")
	local ov_mode = api.trim(http.formvalue("override_mode") or "override")

	if raw_patch ~= "" then
		local p_obj = jsonParse(raw_patch)
		if type(p_obj) ~= "table" or (#p_obj > 0) or raw_patch:sub(1, 1) ~= "{" then
			http_write_json({ ok = false, message = i18n.translate("Custom Override JSON must be a valid JSON object ({ ... }).") })
			return
		end
	end

	local ov_mod = require "luci.kwall.util_singbox_override"
	local parsed_steps = ov_mod.parse_steps(raw_steps)
	local enabled_steps_cnt = 0
	for idx, st in ipairs(parsed_steps) do
		if st.enabled then
			if st.json == "" or st.json:sub(1, 1) ~= "{" then
				http_write_json({ ok = false, message = string.format(i18n.translate("Snippet '%s' must be a valid JSON object ({ ... })."), tostring(st.name or idx)) })
				return
			end
			local sp = jsonParse(st.json)
			if type(sp) ~= "table" or (#sp > 0) then
				http_write_json({ ok = false, message = string.format(i18n.translate("Snippet '%s' has invalid JSON syntax."), tostring(st.name or idx)) })
				return
			end
			enabled_steps_cnt = enabled_steps_cnt + 1
		end
	end

	if raw_patch == "" and enabled_steps_cnt == 0 then
		http_write_json({ ok = false, message = i18n.translate("Enable at least one override snippet or enter a JSON object to preview.") })
		return
	end

	local sb_util = require "luci.kwall.util_sing-box"
	local base_cfg = nil
	-- Prefer live active global node dry-run AST in memory (zero disk writes, NO_RUN=true)
	local g_node = uci_get("@global[0]", "node") or ""
	if g_node ~= "" and g_node ~= "nil" and uci_get(g_node) then
		local ok_gen, gen_txt = pcall(function()
			local raw_json = sb_util.to_sing({
				flag = "preview_dryrun",
				node_id = g_node,
				no_run = true,
				local_socks_port = 1089,
			})
			return raw_json
		end)
		if ok_gen and type(gen_txt) == "string" and gen_txt ~= "" then
			base_cfg = jsonParse(gen_txt)
		end
	end
	if type(base_cfg) ~= "table" then
		-- Fallback minimal valid Sing-Box skeleton when no node is selected yet
		base_cfg = {
			log = { level = "warn" },
			dns = {
				servers = { { tag = "direct", type = "udp", server = "223.5.5.5" } },
				rules = {},
				final = "direct",
			},
			inbounds = {},
			outbounds = {
				{ type = "direct", tag = "direct" },
				{ type = "block", tag = "block" },
			},
			route = {
				rules = {},
				final = "direct",
			},
		}
	end

	local before_clone = jsonParse(jsonStringify(base_cfg) or "{}") or {}
	local merged_cfg = ov_mod.apply_pipeline(base_cfg, raw_steps, raw_patch, ov_mode)

	-- Validate merged configuration with sing-box check in /tmp (unlinked immediately)
	local core_ok = true
	local core_checked = false
	local core_msg = i18n.translate("JSON schema check passed.")
	local sb_bin = api.finded_com("sing-box")
	if sb_bin and sb_bin ~= "" then
		core_checked = true
		local tmp_cfg = "/tmp/kwl_ovdiff_" .. api.gen_random_char(8) .. ".json"
		fs.writefile(tmp_cfg, api.json_stringify(merged_cfg, 1))
		local out = luci.sys.exec(util.shellquote(sb_bin) .. " check --disable-color -c " .. util.shellquote(tmp_cfg) .. " 2>&1; printf '\n__RC=%d' $?") or ""
		api.remove(tmp_cfg)
		local rc = tonumber(out:match("__RC=(%d+)%s*$")) or 1
		local clean_m = api.trim(out:gsub("__RC=%d+%s*$", ""):gsub("[\r\n]+", " ")):gsub("/tmp/kwl_ovdiff_[%w]+%.json:?", "")
		if rc == 0 then
			core_ok = true
			core_msg = i18n.translate("Sing-Box core check passed (0 syntax/schema errors).")
		else
			core_ok = false
			core_msg = (clean_m ~= "" and clean_m or i18n.translate("Sing-Box rejected this merged JSON configuration."))
		end
	end

	local red_before = _redact_diff_ast(before_clone, nil)
	local red_after = _redact_diff_ast(merged_cfg, nil)

	local changed_sections = {}
	local top_keys = { "log", "ntp", "dns", "inbounds", "outbounds", "endpoints", "route", "experimental", "services" }
	for _, tk in ipairs(top_keys) do
		local s1 = jsonStringify(red_before[tk]) or "null"
		local s2 = jsonStringify(red_after[tk]) or "null"
		if s1 ~= s2 then
			changed_sections[#changed_sections + 1] = tk
		end
	end

	local before_pretty = _pretty_json_sorted(red_before, 0)
	local after_pretty = _pretty_json_sorted(red_after, 0)
	local diff_lines, added_cnt, removed_cnt, truncated = _compute_bounded_context_diff(before_pretty, after_pretty, 2, 240)

	http_write_json({
		ok = core_ok,
		core_checked = core_checked,
		message = core_msg,
		enabled_steps = enabled_steps_cnt,
		has_base_json = (raw_patch ~= ""),
		changed_sections = changed_sections,
		added_lines = added_cnt,
		removed_lines = removed_cnt,
		truncated = truncated,
		diff_text = table.concat(diff_lines, "\n"),
	})
end

M.validate_singbox_json = validate_singbox_json
M.preview_singbox_override = preview_singbox_override

return M
