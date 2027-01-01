-- Copyright (C) 2026 kiddin9
-- Lazy-loaded KWall API extension module (transparently mounted into luci.kwall.api)
local _M = require "luci.kwall.api"
local com = _M._com
local is_placeholder_node_addr = _M._is_placeholder_node_addr
setfenv(1, _M)
local HOT_RELOAD_SNAP_FILE = TMP_PATH .. "/hot_reload_snap.json"
local LAST_RELOAD_FILE = CACHE_PATH .. "/last_reload.json"

local FW_SECTION_TYPES = {
	global = true,
	global_forwarding = true,
	global_other = true,
	global_app = true,
	lan_acl = true,
	socks = true,
}

local NODE_META_TOPO_SKIP_KEYS = {
	user_edited = true,
	sub_orig = true,
	add_mode = true,
	add_from = true,
}

local CRON_OPT_KEYS = {
	auto_update = true,
	week_update = true,
	time_update = true,
	update_week_mode = true,
	update_time_mode = true,
	update_interval_mode = true,
}

local GLOBAL_FW_SKIP_KEYS = {
	node = true,
	flush_set = true,
	log_node = true,
	loglevel = true,
	log_chinadns_ng = true,
	use_direct_list = true,
	use_proxy_list = true,
	use_block_list = true,
}

local GLOBAL_TOPO_SKIP_KEYS = {
	node = true,
	flush_set = true,
	log_node = true,
	loglevel = true,
	log_chinadns_ng = true,
	lan_access_mode = true,
	lan_ifaces = true,
	local_bypass_svcs = true,
	use_direct_list = true,
	use_proxy_list = true,
	use_block_list = true,
}

local SUB_META_SKIP_KEYS = {
	last_update = true,
	last_status = true,
	rem_traffic = true,
	used_traffic = true,
	total_traffic = true,
	used_pct = true,
	expired_date = true,
	expire_ts = true,
	singbox_flag = true,
	info_url = true,
	custom_headers = true,
	homepage_url = true,
}

local function extract_raw_shunt_ip_literals(ip_cidrs)
	local out = {}
	local items = type(ip_cidrs) == "table" and ip_cidrs or (ip_cidrs and { ip_cidrs } or {})
	for _, raw in ipairs(items) do
		for tok in tostring(raw or ""):gsub("#[^\r\n]*", ""):gmatch("[^%s,;]+") do
			local s = trim(tok):lower()
			if s ~= "" and not s:find("^geoip[/:]") and not s:find("^rule%-set:") and not s:find("^rs:") then
				out[#out + 1] = s
			end
		end
	end
	if #out > 1 then table.sort(out) end
	return out
end

local function shunt_rules_map_differ(a, b)
	local ma = type(a) == "table" and a or {}
	local mb = type(b) == "table" and b or {}
	for k, v in pairs(ma) do
		if mb[k] ~= v then return true end
	end
	for k, _ in pairs(mb) do
		if ma[k] == nil then return true end
	end
	return false
end

function record_reload_telemetry(mode)
	if not mode or mode == "" then return false end
	fs.mkdirr(CACHE_PATH)
	fs.writefile(LAST_RELOAD_FILE, jsonc.stringify({
		ts = os.time(),
		mode = tostring(mode),
	}))
	return true
end

function get_last_reload_info()
	local f = LAST_RELOAD_FILE
	if not fs.access(f) then
		f = TMP_PATH .. "/last_reload.json"
		if not fs.access(f) then return nil end
	end
	local d = jsonc.parse(fs.readfile(f) or "")
	if type(d) ~= "table" then return nil end
	return {
		ts = tonumber(d.ts) or 0,
		mode = tostring(d.mode or ""),
	}
end

function build_hot_reload_state(custom_uci)
	local cur_uci = custom_uci or require("luci.model.uci").cursor()
	if not custom_uci then
		pcall(function() cur_uci:load(c_config) end)
	end
	local topo_parts = {}
	local fw_parts = {}
	local g_node = ""
	local g_fo_en = "0"
	local shunt_def = ""
	local shunt_rules = {}
	local raw_rule_list = {}
	local is_shunt = false
	local global_runner_kind = "none"

	-- Iterate explicit section types deterministically across all libuci builds
	local sections = {}
	local has_fav_weighted_urltest = false
	for _, st in ipairs({
		"global", "global_forwarding", "global_singbox",
		"global_other", "global_rules", "global_app",
		"global_subscribe", "subscribe_list", "nodes", "simple_shunt_rule",
		"lan_acl", "socks"
	}) do
		cur_uci:foreach(c_config, st, function(s)
			sections[#sections + 1] = s
			if st == "nodes" and s.protocol == "_urltest" and (tonumber(s.urltest_keep_top) or 0) > 0 then
				has_fav_weighted_urltest = true
			end
		end)
	end

	for idx, s in ipairs(sections) do
		local stype = s[".type"] or ""
		local sname = s[".name"] or tostring(idx)

		if stype == "global" then
			g_node = tostring(s.node or "")
			g_fo_en = tostring(s.failover_enable or "0")
		elseif stype == "simple_shunt_rule" then
			raw_rule_list[#raw_rule_list + 1] = s
			if s.enabled ~= "0" then
				shunt_rules[sname] = tostring(s.node or "_default")
			end
		end

		-- 1) Core & DNS topology digest (excludes pure kernel lan_acl, UI preferences & volatile metadata)
		if stype ~= "lan_acl" then
			local tkeys = {}
			for k, _ in pairs(s) do
				if k:sub(1, 1) ~= "." then
					local skip = false
					if stype == "global" and GLOBAL_TOPO_SKIP_KEYS[k] then
						skip = true
					elseif stype == "global_other" and k ~= "bypass_node" then
						skip = true
					elseif stype == "nodes" then
						if NODE_META_TOPO_SKIP_KEYS[k] or (k == "is_fav" and not has_fav_weighted_urltest) then
							skip = true
						elseif s.protocol == "_shunt" and (k == "default_node" or k == "default_node_auto") then
							skip = true
						end
					elseif stype == "simple_shunt_rule" and k == "node" then
						skip = true
					elseif stype == "global_rules" and (k == "last_mod" or k:match("_url$") or k:match("_update$")) then
						skip = true
					elseif stype == "subscribe_list" and SUB_META_SKIP_KEYS[k] then
						skip = true
					end
					if not skip then
						tkeys[#tkeys + 1] = k
					end
				end
			end
			table.sort(tkeys)
			local kparts = { stype .. ":" .. sname }
			for _, k in ipairs(tkeys) do
				local v = s[k]
				if type(v) == "table" then
					kparts[#kparts + 1] = k .. "=[" .. table.concat(v, ",") .. "]"
				else
					kparts[#kparts + 1] = k .. "=" .. tostring(v)
				end
			end
			topo_parts[#topo_parts + 1] = table.concat(kparts, ";")
		end

		-- 2) Firewall / Dnsmasq / Socks / Crontab invariant digest
		if FW_SECTION_TYPES[stype] or stype == "global_rules" or stype == "subscribe_list" then
			local fkeys = {}
			for k, _ in pairs(s) do
				if k:sub(1, 1) ~= "." then
					local keep = true
					if stype == "global" and GLOBAL_FW_SKIP_KEYS[k] then
						keep = false
					elseif stype == "global_other" and k ~= "bypass_node" then
						keep = false
					elseif (stype == "global_rules" or stype == "subscribe_list") and not CRON_OPT_KEYS[k] then
						keep = false
					end
					if keep then
						fkeys[#fkeys + 1] = k
					end
				end
			end
			table.sort(fkeys)
			if #fkeys > 0 or FW_SECTION_TYPES[stype] then
				local fitem = { stype .. ":" .. sname }
				for _, k in ipairs(fkeys) do
					local v = s[k]
					if type(v) == "table" then
						fitem[#fitem + 1] = k .. "=[" .. table.concat(v, ",") .. "]"
					else
						fitem[#fitem + 1] = k .. "=" .. tostring(v)
					end
				end
				fw_parts[#fw_parts + 1] = table.concat(fitem, ";")
			end
		end
	end

	local ok_su, simple_util = pcall(require, "luci.kwall.util_simple_shunt")
	local has_sb = finded_com("sing-box") and true or false
	local gn = nil
	if g_node == "socks_failover" then
		global_runner_kind = has_sb and "sing-box" or "socks"
	elseif g_node ~= "" then
		gn = cur_uci:get_all(c_config, g_node)
		if gn then
			if gn[".type"] == "socks" then
				global_runner_kind = has_sb and "sing-box" or "socks"
			else
				local ntype = tostring(gn.type or ""):lower()
				if ntype == "sing-box" or (ntype == "socks" and has_sb) then
					global_runner_kind = "sing-box"
				elseif ntype ~= "" then
					global_runner_kind = "other:" .. ntype
				end
			end
			if gn.protocol == "_shunt" then
				is_shunt = true
				if ok_su and simple_util and simple_util.get_effective_default_node then
					shunt_def = tostring(simple_util.get_effective_default_node(gn) or "")
				else
					shunt_def = tostring(gn.default_node or "")
				end
			end
		end
	end

	fw_parts[#fw_parts + 1] = "mode:" .. (is_shunt and "shunt" or "global") .. "|runner:" .. global_runner_kind
	if g_fo_en == "1" then
		local fo_anchor = is_shunt and (g_node .. ":" .. shunt_def) or g_node
		fw_parts[#fw_parts + 1] = "fo_anchor:" .. fo_anchor .. "|" .. tostring(get_cache_var("FAILOVER_BACKEND") or "")
	end
	if is_shunt and gn then
		local tk = "1"
		local fd = is_fakedns_enabled(gn, cur_uci) and "1" or "0"
		local is_rh_cur = (tostring(cur_uci:get(c_config, "@global[0]", "network_mode") or "") == "returnhome")
		local kb_mode = tostring(gn.simple_kernel_bypass or "auto")
		local kb_bool = false
		if tk == "1" and not is_rh_cur then
			if kb_mode == "1" or kb_mode == "force" then
				kb_bool = true
			elseif kb_mode ~= "0" and kb_mode ~= "disable" then
				kb_bool = true
				for _, r in ipairs(raw_rule_list) do
					if r.enabled ~= "0" then
						local rt = tostring(r.node or "")
						if rt ~= "" and rt ~= "_direct" then
							local p_str = type(r.protocol) == "table" and table.concat(r.protocol, " ") or tostring(r.protocol or "")
							if p_str:match("%S") then
								kb_bool = false
								break
							end
							local has_s = (type(r.sources) == "table" and #r.sources > 0) or (type(r.sources) == "string" and r.sources:match("%S") ~= nil)
							if has_s and fd ~= "1" then
								kb_bool = false
								break
							end
						end
					end
				end
			end
		end
		fw_parts[#fw_parts + 1] = string.format("shunt_fw:tk=%s;fd=%s;kb=%s", tk, fd, kb_bool and "1" or "0")
	end

	-- Raw IP/CIDR literals in simple_shunt_rule affect static nftsets & RFC1918 private penetration
	for r_i, r in ipairs(raw_rule_list) do
		if r.enabled ~= "0" and tostring(r.invert or "0") ~= "1" then
			local raw_ips = extract_raw_shunt_ip_literals(r.ip_cidrs)
			if #raw_ips > 0 then
				local rt = tostring(r.node or "_default")
				local eff = (is_shunt and (rt == "_default" or rt == "")) and shunt_def or rt
				local bucket = (eff == "_direct" and "D") or (eff == "_blackhole" and "B") or "P"
				local has_src = (r.sources and ((type(r.sources) == "table" and #r.sources > 0) or tostring(r.sources) ~= "")) and "1" or "0"
				local has_l4 = ((tostring(r.port or "") ~= "") or (tostring(r.protocol or "") ~= "") or (tostring(r.inbound or "") ~= "")) and "1" or "0"
				fw_parts[#fw_parts + 1] = string.format(
					"rip:%s:%d:%s:%s:%s:%s",
					tostring(r[".name"] or r_i), r_i, bucket, has_src, has_l4, table.concat(raw_ips, ",")
				)
			end
		end
	end

	do
		local fp = "/etc/" .. c_config .. "/rules/domains_excluded"
		local raw = fs.access(fp) and (fs.readfile(fp) or "") or ""
		topo_parts[#topo_parts + 1] = "rf:domains_excluded:" .. (md5_string(raw) or tostring(#raw))
	end

	for _, lf in ipairs({ "lanlist_ipv4", "lanlist_ipv6" }) do
		local u_lf = "/etc/" .. c_config .. "/rules/" .. lf
		local s_lf = "/usr/share/" .. c_config .. "/rules/" .. lf
		local active_lf = fs.access(u_lf) and u_lf or (fs.access(s_lf) and s_lf or nil)
		local raw_lf = active_lf and (fs.readfile(active_lf) or "") or ""
		fw_parts[#fw_parts + 1] = "fw_lan:" .. lf .. ":" .. (md5_string(raw_lf) or tostring(#raw_lf))
	end

	local mo = (type(read_mode_override) == "function") and read_mode_override() or { active = false }
	local mo_sig = (mo and mo.active) and (tostring(mo.mode or "") .. ":" .. tostring(mo.leaf_node or "")) or "off"
	topo_parts[#topo_parts + 1] = "mode_override:" .. mo_sig
	fw_parts[#fw_parts + 1] = "mode_override:" .. mo_sig

	local flush_flag = tostring(cur_uci:get(c_config, "@global[0]", "flush_set") or "0")
	local g_enabled_flag = tostring(cur_uci:get(c_config, "@global[0]", "enabled") or "0")
	local normal_node_cnt = 0
	for _, s in ipairs(sections) do
		if s[".type"] == "nodes" and not tostring(s.protocol or ""):find("^_") then
			normal_node_cnt = normal_node_cnt + 1
		end
	end
	local g_proto = gn and tostring(gn.protocol or "") or ""
	local fo_eligible_target = false
	if is_shunt then
		fo_eligible_target = (shunt_def ~= "" and not shunt_def:find("^_"))
	elseif g_node == "socks_failover" or (gn and gn[".type"] == "nodes" and not g_proto:find("^_")) then
		fo_eligible_target = true
	end
	return {
		topology_hash = md5_string(table.concat(topo_parts, "\n")) or "",
		firewall_hash = md5_string(table.concat(fw_parts, "\n")) or "",
		global_runner_kind = global_runner_kind,
		global_enabled = g_enabled_flag,
		failover_enable = g_fo_en,
		failover_should_run = (not (mo and mo.active)) and (g_enabled_flag == "1" and g_fo_en == "1" and fo_eligible_target and normal_node_cnt >= 2),
		mode = is_shunt and "shunt" or "global",
		mode_override_active = (mo and mo.active == true) or false,
		mode_override_sig = mo_sig,
		global_node = g_node,
		shunt_default = shunt_def,
		shunt_rules = shunt_rules,
		flush_set = flush_flag,
	}
end

function save_hot_reload_snapshot(reload_mode)
	local ok, st = pcall(build_hot_reload_state)
	if not ok or not st or st.topology_hash == "" then return false end
	st.flush_set = nil
	fs.mkdirr(TMP_PATH)
	fs.writefile(HOT_RELOAD_SNAP_FILE, jsonc.stringify(st))
	if reload_mode and reload_mode ~= "" then
		record_reload_telemetry(reload_mode)
	end
	return true
end

function sync_hot_reload_firewall_snapshot(record_kernel)
	if not fs.access(HOT_RELOAD_SNAP_FILE) then return false end
	local snap = jsonc.parse(fs.readfile(HOT_RELOAD_SNAP_FILE) or "")
	if type(snap) ~= "table" or not snap.topology_hash then return false end
	local ok, cur = pcall(build_hot_reload_state)
	if not ok or not cur or not cur.firewall_hash then return false end
	snap.firewall_hash = cur.firewall_hash
	fs.writefile(HOT_RELOAD_SNAP_FILE, jsonc.stringify(snap))
	if record_kernel then
		record_reload_telemetry("hot_kernel")
	end
	return true
end

function sync_hot_reload_snapshot_target(scope, target, rule_id)
	if not fs.access(HOT_RELOAD_SNAP_FILE) then return false end
	local snap = jsonc.parse(fs.readfile(HOT_RELOAD_SNAP_FILE) or "")
	if type(snap) ~= "table" or not snap.topology_hash then return false end
	if scope == "global" then
		snap.global_node = tostring(target or "")
	elseif scope == "shunt_default" then
		snap.shunt_default = tostring(target or "")
	elseif scope == "shunt_rule" and rule_id and rule_id ~= "" then
		if type(snap.shunt_rules) ~= "table" then snap.shunt_rules = {} end
		snap.shunt_rules[tostring(rule_id)] = tostring(target or "_default")
	else
		return false
	end
	fs.writefile(HOT_RELOAD_SNAP_FILE, jsonc.stringify(snap))
	return true
end

local function hot_clash_req(api_port, secret, method, path, body_tbl)
	local args = { "/usr/bin/curl -sS --connect-timeout 1 --max-time 2" }
	if method and method ~= "GET" then
		args[#args + 1] = "-X " .. method
	end
	if secret and secret ~= "" then
		args[#args + 1] = "-H " .. util.shellquote("Authorization: Bearer " .. secret)
	end
	if body_tbl then
		args[#args + 1] = "-H 'Content-Type: application/json'"
		args[#args + 1] = "-d " .. util.shellquote(jsonc.stringify(body_tbl))
	end
	local url = "http://127.0.0.1:" .. tostring(api_port) .. path
	if method == "PUT" or method == "PATCH" or method == "DELETE" or (method == "POST" and not body_tbl) then
		local code_s = sys.exec(table.concat(args, " ") .. " -o /dev/null -w '%{http_code}' " .. util.shellquote(url) .. " 2>/dev/null") or ""
		return nil, tonumber(code_s) or 0
	end
	local raw = sys.exec(table.concat(args, " ") .. " -w '\n%{http_code}' " .. util.shellquote(url) .. " 2>/dev/null") or ""
	local body, code_s = raw:match("^(.*)\n(%d+)%s*$")
	local code = tonumber(code_s) or 0
	if code >= 200 and code < 300 and body and body ~= "" then
		return jsonc.parse(body), code
	end
	return nil, code
end

local function map_hot_desired_prefix(scope, target)
	if not target or target == "" or target == "_direct" or target == "_blackhole" or target == "_auto_keyword" then
		return nil
	end
	if scope == "global" then
		if target:find("^_") then return nil end
		return "kwl-live-" .. target
	end
	if target == "_default" then
		return "kwl-spl-def"
	elseif target == "_ai_sticky" then
		return "spl-ai-sticky"
	elseif target:find("^_auto_") then
		return "spl-" .. target:gsub("^_", ""):gsub("_", "-")
	elseif not target:find("^_") then
		return "spl-" .. target
	end
	return nil
end

function can_hot_reload_cursor(custom_uci)
	if not fs.access(HOT_RELOAD_SNAP_FILE) then return false end
	if get_cache_var("ENABLED_DEFAULT_ACL") ~= "1" then return false end
	local api_port = get_cache_var("CLASH_API_PORT")
	if not api_port or api_port == "" then return false end

	local snap = jsonc.parse(fs.readfile(HOT_RELOAD_SNAP_FILE) or "")
	if type(snap) ~= "table" or not snap.topology_hash then return false end

	local ok, cur = pcall(build_hot_reload_state, custom_uci)
	if not ok or not cur or cur.flush_set == "1" then return false end
	if cur.mode_override_active or snap.mode_override_active or (cur.mode_override_sig or "off") ~= (snap.mode_override_sig or "off") then
		return false
	end
	if cur.topology_hash ~= snap.topology_hash or cur.mode ~= snap.mode then
		return false
	end
	if snap.firewall_hash and snap.firewall_hash ~= "" and cur.firewall_hash ~= snap.firewall_hash then
		return false
	end

	local fo_active = (get_cache_var("FAILOVER_ACTIVE") == "1")
	if cur.mode == "global" then
		if fo_active then return false end
		if shunt_rules_map_differ(cur.shunt_rules, snap.shunt_rules) then return false end
		if cur.global_node ~= snap.global_node then
			if not map_hot_desired_prefix("global", snap.global_node) or not map_hot_desired_prefix("global", cur.global_node) then
				return false
			end
		end
	else
		if cur.global_node ~= snap.global_node then return false end
		if cur.shunt_default ~= snap.shunt_default then
			if fo_active and get_cache_var("FAILOVER_TARGET") == "shunt" then return false end
			if not map_hot_desired_prefix("shunt_default", snap.shunt_default) or not map_hot_desired_prefix("shunt_default", cur.shunt_default) then
				return false
			end
		end
		local old_rules = type(snap.shunt_rules) == "table" and snap.shunt_rules or {}
		for rid, new_t in pairs(cur.shunt_rules or {}) do
			local old_t = old_rules[rid]
			if old_t ~= new_t then
				if not map_hot_desired_prefix("shunt_rule", old_t) or not map_hot_desired_prefix("shunt_rule", new_t) then
					return false
				end
			end
		end
		for rid, _ in pairs(old_rules) do
			if not (cur.shunt_rules and cur.shunt_rules[rid]) then return false end
		end
	end
	return true
end

local function is_failover_daemon_alive()
	local pf = TMP_PATH .. "/socks_auto_switch_socks_failover.pid"
	if not fs.access(pf) then return false end
	local pid = trim(tostring(fs.readfile(pf) or ""))
	return (pid:match("^%d+$") ~= nil) and fs.access("/proc/" .. pid)
end

local function check_fast_core_reload_eligibility(snap, cur, allow_same_hash)
	if type(snap) ~= "table" or type(cur) ~= "table" then return false end
	if cur.global_enabled and cur.global_enabled ~= "1" then return false end
	if cur.mode_override_active or snap.mode_override_active or (cur.mode_override_sig or "off") ~= (snap.mode_override_sig or "off") then return false end
	if not snap.firewall_hash or snap.firewall_hash == "" then return false end
	if cur.flush_set == "1" then return false end
	if cur.mode ~= snap.mode then return false end
	local fo_alive = is_failover_daemon_alive()
	if cur.failover_should_run and not fo_alive then return false end
	if cur.failover_enable == "0" and (fo_alive or get_cache_var("FAILOVER_ACTIVE") == "1") then return false end
	if cur.global_runner_kind ~= "sing-box" then return false end
	if cur.firewall_hash ~= snap.firewall_hash then return false end
	if fs.access(TMP_PATH .. "/acl/default/DNS.json") then return false end
	if not fs.access(TMP_PATH .. "/acl/default/global_gen_args.json") then return false end
	if get_cache_var("GLOBAL_DNS_BACKEND") == "chinadns-ng" and not fs.access(TMP_PATH .. "/acl/default/chinadns_gen_args.json") then
		return false
	end
	local has_change = (cur.topology_hash ~= snap.topology_hash)
		or (cur.global_node ~= snap.global_node)
		or (cur.shunt_default ~= snap.shunt_default)
		or shunt_rules_map_differ(cur.shunt_rules, snap.shunt_rules)
	return allow_same_hash and true or has_change
end

function can_fast_core_reload_cursor(custom_uci)
	if not fs.access(HOT_RELOAD_SNAP_FILE) then return false end
	if get_cache_var("ENABLED_DEFAULT_ACL") ~= "1" then return false end
	local snap = jsonc.parse(fs.readfile(HOT_RELOAD_SNAP_FILE) or "")
	if type(snap) ~= "table" or not snap.topology_hash then return false end
	local ok, cur = pcall(build_hot_reload_state, custom_uci)
	if not ok or not cur then return false end
	return check_fast_core_reload_eligibility(snap, cur)
end

function classify_pending_reload_mode(custom_uci)
	local cur_uci = custom_uci or require("luci.model.uci").cursor()
	if not custom_uci then
		pcall(function() cur_uci:load(c_config) end)
	end
	if tostring(cur_uci:get(c_config, "@global[0]", "enabled") or "0") ~= "1" then
		return "saved"
	end
	if can_hot_reload_cursor(cur_uci) then
		return "hot_switch"
	end
	if can_fast_core_reload_cursor(cur_uci) then
		return "fast_core"
	end
	return "full_reload"
end

function prepare_fast_core_reload_files(custom_uci, opts)
	opts = opts or {}
	if not fs.access(HOT_RELOAD_SNAP_FILE) then return false end
	if get_cache_var("ENABLED_DEFAULT_ACL") ~= "1" then return false end
	local snap = jsonc.parse(fs.readfile(HOT_RELOAD_SNAP_FILE) or "")
	if type(snap) ~= "table" or not snap.topology_hash then return false end
	local cur_uci = custom_uci or require("luci.model.uci").cursor()
	if not custom_uci then
		pcall(function() cur_uci:load(c_config) end)
	end
	local ok, cur = pcall(build_hot_reload_state, cur_uci)
	if not ok or not cur or not check_fast_core_reload_eligibility(snap, cur, opts.force == true) then
		return false
	end

	local acl_dir = TMP_PATH .. "/acl/default"
	local args_file = acl_dir .. "/global_gen_args.json"
	local args = jsonc.parse(fs.readfile(args_file) or "")
	if type(args) ~= "table" then return false end

	local eff_node = cur.global_node
	if get_cache_var("FAILOVER_ACTIVE") == "1"
		and get_cache_var("FAILOVER_TARGET") == "global"
		and get_cache_var("ACL_GLOBAL_node") == "socks_failover" then
		eff_node = "socks_failover"
	end
	if eff_node == "" then return false end

	local trace_st = (type(read_trace_session) == "function") and read_trace_session() or nil
	local trace_on = (trace_st and trace_st.active == true)
	local log_on = trace_on or (tostring(cur_uci:get(c_config, "@global[0]", "log_node") or "1") == "1")
	args.node = eff_node
	args.log = log_on and "1" or "0"
	if log_on then
		args.logfile = acl_dir .. "/global.log"
	else
		args.logfile = nil
	end
	args.loglevel = tostring(cur_uci:get(c_config, "@global[0]", "loglevel") or "warn")

	local next_cfg_path = acl_dir .. "/global.json.next"
	local next_args_json = jsonc.stringify(args)
	local sb_script = "/usr/lib/lua/luci/kwall/util_sing-box.lua"
	local generated_ok = false
	if not opts.in_process and fs.access(sb_script) then
		local rc = sys.call("lua " .. util.shellquote(sb_script) .. " gen_config " .. util.shellquote(next_args_json) .. " > " .. util.shellquote(next_cfg_path) .. " 2>/dev/null")
		generated_ok = (rc == 0) and ((fs.stat(next_cfg_path, "size") or 0) > 2)
	else
		local ok_mod, sb_mod = pcall(require, "luci.kwall.util_sing-box")
		if ok_mod and sb_mod and type(sb_mod.gen_config) == "function" then
			local ok_gen, cfg_str = pcall(sb_mod.gen_config, args)
			if ok_gen and type(cfg_str) == "string" and #cfg_str > 2 then
				fs.writefile(next_cfg_path, cfg_str .. "\n")
				generated_ok = true
			end
		end
	end
	if not generated_ok then
		pcall(remove, next_cfg_path)
		return false
	end
	fs.writefile(acl_dir .. "/global_gen_args.json.next", next_args_json)

	if get_cache_var("GLOBAL_DNS_BACKEND") == "chinadns-ng" then
		local cng_args_file = acl_dir .. "/chinadns_gen_args.json"
		local cargs = jsonc.parse(fs.readfile(cng_args_file) or "")
		if type(cargs) ~= "table" then
			pcall(remove, next_cfg_path)
			pcall(remove, acl_dir .. "/global_gen_args.json.next")
			return false
		end
		local cng_log_on = (tostring(cur_uci:get(c_config, "@global[0]", "log_chinadns_ng") or "0") == "1")
		cargs.node = eff_node
		cargs.log_file = cng_log_on and (acl_dir .. "/chinadns_ng.log") or "/dev/null"
		local raw_dtag = tostring(cur_uci:get(c_config, "@global[0]", "chinadns_ng_default_tag") or cargs.default_tag or "none")
		cargs.default_tag = (raw_dtag == "smart" or raw_dtag == "") and "none" or raw_dtag
		cargs.filter_https = "0"

		pcall(remove, TMP_PATH .. "/vpslist")
		local helper_cng = "/usr/share/" .. c_config .. "/helper_chinadns_add.lua"
		local next_cng_conf = acl_dir .. "/chinadns_ng.conf.next"
		if fs.access(helper_cng) then
			local cmd = table.concat({
				"lua", util.shellquote(helper_cng),
				"-FLAG", util.shellquote(tostring(cargs.flag or "default")),
				"-LISTEN_PORT", util.shellquote(tostring(cargs.listen_port or "")),
				"-DNS_LOCAL", util.shellquote(tostring(cargs.dns_local or "")),
				"-DNS_TRUST", util.shellquote(tostring(cargs.dns_trust or "")),
				"-NO_IPV6_TRUST", util.shellquote(tostring(cargs.no_ipv6_trust or "0")),
				"-USE_DIRECT_LIST", util.shellquote(tostring(cargs.use_direct_list or "1")),
				"-USE_PROXY_LIST", util.shellquote(tostring(cargs.use_proxy_list or "1")),
				"-USE_BLOCK_LIST", util.shellquote(tostring(cargs.use_block_list or "1")),
				"-GFWLIST", util.shellquote(tostring(cargs.gfwlist or "0")),
				"-CHNLIST", util.shellquote(tostring(cargs.chnlist or "0")),
				"-DEFAULT_MODE", util.shellquote(tostring(cargs.default_mode or "proxy")),
				"-DEFAULT_TAG", util.shellquote(tostring(cargs.default_tag or "none")),
				"-NO_LOGIC_LOG", util.shellquote(tostring(cargs.no_logic_log or "0")),
				"-NODE", util.shellquote(tostring(cargs.node or "")),
				"-FILTER_HTTPS", util.shellquote(tostring(cargs.filter_https or "0")),
				"-LOG_FILE", util.shellquote(tostring(cargs.log_file or "/dev/null")),
				"-RETURNHOME", util.shellquote(tostring(cargs.returnhome or "0")),
				">", util.shellquote(next_cng_conf), "2>/dev/null"
			}, " ")
			local rc_cng = sys.call(cmd)
			if rc_cng ~= 0 or (fs.stat(next_cng_conf, "size") or 0) == 0 then
				pcall(remove, next_cfg_path)
				pcall(remove, acl_dir .. "/global_gen_args.json.next")
				pcall(remove, next_cng_conf)
				return false
			end
		elseif not opts.in_process then
			pcall(remove, next_cfg_path)
			pcall(remove, acl_dir .. "/global_gen_args.json.next")
			return false
		end
		fs.writefile(acl_dir .. "/chinadns_gen_args.json.next", jsonc.stringify(cargs))
	end

	return true
end

function try_clash_api_hot_reload()
	if not fs.access(HOT_RELOAD_SNAP_FILE) then return false end
	if get_cache_var("ENABLED_DEFAULT_ACL") ~= "1" then return false end
	local api_port = get_cache_var("CLASH_API_PORT")
	if not api_port or api_port == "" then return false end
	if sys.call(string.format("busybox pgrep -af '%s/bin/' 2>/dev/null | grep 'default' | grep -q 'global'", TMP_PATH)) ~= 0 then
		return false
	end

	local snap = jsonc.parse(fs.readfile(HOT_RELOAD_SNAP_FILE) or "")
	if type(snap) ~= "table" or not snap.topology_hash then return false end

	local ok, cur = pcall(build_hot_reload_state)
	if not ok or not cur or cur.flush_set == "1" or cur.global_enabled ~= "1" then return false end
	if cur.mode_override_active or snap.mode_override_active or (cur.mode_override_sig or "off") ~= (snap.mode_override_sig or "off") then return false end
	local fo_alive = is_failover_daemon_alive()
	if cur.failover_should_run and not fo_alive then return false end
	if cur.failover_enable == "0" and (fo_alive or get_cache_var("FAILOVER_ACTIVE") == "1") then return false end
	if cur.topology_hash ~= snap.topology_hash or cur.mode ~= snap.mode then
		return false
	end
	if snap.firewall_hash and snap.firewall_hash ~= "" and cur.firewall_hash ~= snap.firewall_hash then
		return false
	end

	local fo_active = (get_cache_var("FAILOVER_ACTIVE") == "1")
	local mutations = {}

	if cur.mode == "global" then
		if fo_active then return false end
		if cur.global_node ~= snap.global_node then
			local pfx = map_hot_desired_prefix("global", cur.global_node)
			if not pfx then return false end
			mutations[#mutations + 1] = { selector = "kwl-live", prefix = pfx, vps_id = cur.global_node, is_global = true }
		end
	else
		if cur.global_node ~= snap.global_node then return false end
		if cur.shunt_default ~= snap.shunt_default then
			if fo_active and get_cache_var("FAILOVER_TARGET") == "shunt" then return false end
			local pfx = map_hot_desired_prefix("shunt_default", cur.shunt_default)
			if not pfx then return false end
			mutations[#mutations + 1] = {
				selector = "kwl-spl-def",
				prefix = pfx,
				vps_id = (not cur.shunt_default:find("^_")) and cur.shunt_default or nil,
			}
		end
		local old_rules = type(snap.shunt_rules) == "table" and snap.shunt_rules or {}
		for rid, new_t in pairs(cur.shunt_rules or {}) do
			if old_rules[rid] ~= new_t then
				local pfx = map_hot_desired_prefix("shunt_rule", new_t)
				if not pfx then return false end
				mutations[#mutations + 1] = {
					selector = "kwl-rule-" .. rid,
					prefix = pfx,
					vps_id = (not new_t:find("^_")) and new_t or nil,
				}
			end
		end
		for rid, _ in pairs(old_rules) do
			if not (cur.shunt_rules and cur.shunt_rules[rid]) then return false end
		end
	end

	-- Zero mutations means manual "Restart Service" button was clicked -> perform full restart as expected
	if #mutations == 0 then
		return false
	end

	local secret_file = TMP_PATH .. "/clash_api.secret"
	local secret = fs.access(secret_file) and trim(fs.readfile(secret_file) or "") or ""
	local pdata = hot_clash_req(api_port, secret, "GET", "/proxies")
	local pmap = (pdata and type(pdata.proxies) == "table") and pdata.proxies or nil
	if not pmap then return false end

	for _, m in ipairs(mutations) do
		local sel_obj = pmap[m.selector]
		if not sel_obj or type(sel_obj.all) ~= "table" then return false end
		local matched = nil
		for _, cand in ipairs(sel_obj.all) do
			if cand == m.prefix or cand:sub(1, #m.prefix + 1) == (m.prefix .. ":") then
				matched = cand
				break
			end
		end
		if not matched then return false end
		m.exact_tag = matched
	end

	local nft_ready = (get_cache_var("NFT_READY") == "1")
	local cur_uci = require("luci.model.uci").cursor()
	for _, m in ipairs(mutations) do
		if m.vps_id and nft_ready then
			local nhost = cur_uci:get(c_config, m.vps_id, "address") or ""
			local ndhost = cur_uci:get(c_config, m.vps_id, "download_address") or ""
			local fargs = {}
			if nhost ~= "" then fargs[#fargs + 1] = util.shellquote(nhost) end
			if ndhost ~= "" then fargs[#fargs + 1] = util.shellquote(ndhost) end
			if #fargs > 0 then
				sys.call("/usr/share/kwall/nftables.sh filter_vps_addr " .. table.concat(fargs, " ") .. " >/dev/null 2>&1")
			end
		end
		local _, code = hot_clash_req(api_port, secret, "PUT", "/proxies/" .. m.selector, { name = m.exact_tag })
		if code ~= 200 and code ~= 204 then
			return false
		end
		if m.is_global then
			set_cache_var("ACL_GLOBAL_node", m.vps_id)
		end
	end

	-- Flush Sing-Box in-memory DNS & FakeIP caches (plus dynamic kernel DNS sets when ChinaDNS-NG is active)
	pcall(hot_clash_req, api_port, secret, "POST", "/cache/dns/flush")
	pcall(hot_clash_req, api_port, secret, "POST", "/cache/fakeip/flush")
	if get_cache_var("GLOBAL_DNS_BACKEND") == "chinadns-ng" then
		pcall(flush_dynamic_nftsets, true)
	end

	-- Selectively close active proxy connections traversing mutated selectors (leaving domestic direct connections 100% intact)
	local cdata = hot_clash_req(api_port, secret, "GET", "/connections")
	if cdata and type(cdata.connections) == "table" then
		local changed_sels = {}
		local ids_to_close = {}
		for _, m in ipairs(mutations) do changed_sels[m.selector] = true end
		for _, conn in ipairs(cdata.connections) do
			if conn.id and type(conn.chains) == "table" then
				for _, ch in ipairs(conn.chains) do
					if changed_sels[ch] then
						ids_to_close[#ids_to_close + 1] = tostring(conn.id)
						break
					end
				end
			end
		end
		if #ids_to_close > 0 then
			pcall(clash_api_batch_delete_connections, ids_to_close)
		end
	end

	cur.flush_set = nil
	pcall(remove, TMP_PATH .. "/unlock_cache.json")
	fs.writefile(HOT_RELOAD_SNAP_FILE, jsonc.stringify(cur))
	pcall(remove, TMP_PATH .. "/config_check_rejected")
	record_reload_telemetry("hot_switch")
	log(string.format("⚡ 零断流热切换完成：底层拓扑未变，已通过 Clash API 毫秒级切换 %d 项出站指向（国内直连零中断）。", #mutations))
	return true
end

function prepare_preflight_check_file(out_path, custom_uci, opts)
	opts = opts or {}
	if not out_path or out_path == "" then return 0 end
	local cur_uci = custom_uci or require("luci.model.uci").cursor()
	if not custom_uci then
		pcall(function() cur_uci:load(c_config) end)
	end
	if tostring(cur_uci:get(c_config, "@global[0]", "enabled") or "0") ~= "1" then
		return 0
	end
	local g_node = trim(tostring(cur_uci:get(c_config, "@global[0]", "node") or ""))
	if g_node == "" or g_node == "nil" then
		return 2
	end
	if g_node == "socks_failover" then
		return 0
	end
	local nsec = cur_uci:get_all(c_config, g_node)
	if type(nsec) ~= "table" then
		return 2
	end
	if tostring(nsec.type or ""):lower() ~= "sing-box" then
		return 0
	end

	local acl_dir = TMP_PATH .. "/acl/default"
	local args_file = acl_dir .. "/global_gen_args.json"
	local args = fs.access(args_file) and jsonc.parse(fs.readfile(args_file) or "") or nil
	if type(args) ~= "table" then
		args = {
			flag = "global",
			node = g_node,
			redir_port = "1041",
			dns_listen_port = "15353",
			run_in_global = "1",
		}
	end
	args.node = g_node
	args.no_run = "1"
	args.run_in_global = "1"
	args.loglevel = tostring(cur_uci:get(c_config, "@global[0]", "loglevel") or args.loglevel or "warn")
	local r_fake = tostring(cur_uci:get(c_config, "@global[0]", "remote_fakedns") or "0")
	args.remote_dns_fake = (r_fake == "1") and "1" or nil
	local r_ecs = trim(tostring(cur_uci:get(c_config, "@global[0]", "remote_dns_client_ip") or ""))
	args.remote_dns_client_ip = (r_ecs ~= "") and r_ecs or nil

	local sb_script = "/usr/lib/lua/luci/kwall/util_sing-box.lua"
	local next_args_json = jsonc.stringify(args)
	local generated_ok = false
	if not opts.in_process and fs.access(sb_script) then
		local rc = sys.call("lua " .. util.shellquote(sb_script) .. " gen_config " .. util.shellquote(next_args_json) .. " > " .. util.shellquote(out_path) .. " 2>/dev/null")
		generated_ok = (rc == 0) and ((fs.stat(out_path, "size") or 0) > 2)
	else
		local ok_mod, sb_mod = pcall(require, "luci.kwall.util_sing-box")
		if ok_mod and sb_mod and type(sb_mod.gen_config) == "function" then
			local ok_gen, cfg_str = pcall(sb_mod.gen_config, args)
			if ok_gen and type(cfg_str) == "string" and #cfg_str > 2 then
				fs.writefile(out_path, cfg_str .. "\n")
				generated_ok = true
			end
		end
	end
	if not generated_ok then
		pcall(remove, out_path)
		return 3
	end
	return 1
end

local DYNAMIC_DNS_NFTSETS = {
	"kwl_shunt", "kwl_gfw", "kwl_chn", "kwl_black", "kwl_white", "kwl_block",
	"kwl_shunt6", "kwl_gfw6", "kwl_chn6", "kwl_black6", "kwl_white6", "kwl_block6",
}

function flush_dynamic_nftsets(reload_dnsmasq)
	local cmds = {}
	for _, sname in ipairs(DYNAMIC_DNS_NFTSETS) do
		cmds[#cmds + 1] = "nft flush set inet " .. c_config .. " " .. sname .. " 2>/dev/null"
	end
	if reload_dnsmasq then
		cmds[#cmds + 1] = "killall -HUP dnsmasq 2>/dev/null"
	end
	sys.call(table.concat(cmds, "; "))
	return true
end

try_hot_reload = try_clash_api_hot_reload

-- =============================================================================
-- r30: 6-Class Delay Failure Attribution, /tmp Delay Freshness Cache,
--      Measured Exit Region Writer & Subscription Local-Edit Lock Helpers
-- =============================================================================

_hot_clash_req = hot_clash_req
