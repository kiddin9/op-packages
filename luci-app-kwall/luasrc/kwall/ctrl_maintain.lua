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
local luci = luci or { sys = require("luci.sys"), jsonc = jsonc, http = http, util = util, i18n = i18n }
local nixio = nixio or require("nixio")

local _C = require "luci.kwall.ctrl_common"
local http_write_json, http_write_json_ok, http_write_json_error, get_node_short_remark, read_tail_text, detect_runtime_fault, probe_sub_rule_lock, ensure_normal_dns_mode, persist_uci_without_procd_reload, trigger_background_service_reload, clash_api_request, build_node_remark_map, ipv4_to_u32, ipv4_in_cidr, is_ip_in_chnroute, BUILTIN_GEOSITE_HINTS, domain_matches_suffix, domain_in_list_file, match_simple_rule_for_target = _C.http_write_json, _C.http_write_json_ok, _C.http_write_json_error, _C.get_node_short_remark, _C.read_tail_text, _C.detect_runtime_fault, _C.probe_sub_rule_lock, _C.ensure_normal_dns_mode, _C.persist_uci_without_procd_reload, _C.trigger_background_service_reload, _C.clash_api_request, _C.build_node_remark_map, _C.ipv4_to_u32, _C.ipv4_in_cidr, _C.is_ip_in_chnroute, _C.BUILTIN_GEOSITE_HINTS, _C.domain_matches_suffix, _C.domain_in_list_file, _C.match_simple_rule_for_target

local M = {}

local function update_config()
	local id = http.formvalue("id") -- Node id
	local data = http.formvalue("data") -- json new Data
	if id and data then
		local data_t = jsonParse(data) or {}
		if next(data_t) then
			for k, v in pairs(data_t) do
				uci_set(id, k, v)
			end
			if uci_get("@global[0]", "node") == id and uci_get(id, "protocol") == "_shunt" then
				if uci_get("@global[0]", "dns_mode") ~= "sing-box" then
					uci_set("@global[0]", "dns_mode", "sing-box")
					local cur_dm = uci_get("@global[0]", "v2ray_dns_mode")
					if not cur_dm or cur_dm == "" then
						uci_set("@global[0]", "v2ray_dns_mode", "doh")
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

local function update_rules()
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
	luci.sys.call("(lua /usr/share/kwall/rule_update.lua log " .. util.shellquote(update) .. " manual) </dev/null >/dev/null 2>&1 &")
	http_write_json_ok()
end

local function rule_update_status()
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

local function rollback_rules()
	local arg_type = http.formvalue("type")
	if arg_type ~= "geosite" then
		http_write_json_error()
		return
	end
	local bak_dir = "/tmp/kwall_bak_v2ray/"
	local geo_dir = (uci_get("@global_rules[0]", "v2ray_location_asset") or "/usr/share/v2ray/"):gsub("/+$", "") .. "/"
	fs.move(bak_dir .. arg_type .. ".dat", geo_dir .. arg_type .. ".dat")
	fs.rmdir(bak_dir)
	uci_set("@global[0]", "flush_set", "1")
	uci_save(true)
	http_write_json_ok()
end

local function server_update_config()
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

local function server_status()
	local e = {}
	local id = http.formvalue("id") or ""
	e.index = http.formvalue("index")
	e.status = id:match("^[%w_%-]+$") ~= nil and luci.sys.call(string.format("busybox pgrep -af '%s/bin/' 2>/dev/null | grep -q -F %s", appname .. "_server", util.shellquote("/" .. id .. ".json"))) == 0
	http_write_json(e)
end

local function server_log()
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

local function server_get_log()
	http.write(luci.sys.exec("[ -f '/tmp/log/kwall_server.log' ] && cat /tmp/log/kwall_server.log"))
end

local function server_clear_log()
	luci.sys.call("echo '' > /tmp/log/kwall_server.log")
end

local function com_check(comname)
	local json = api.to_check("",comname)
	http_write_json(json)
end

local function com_update(comname)
	local json = nil
	local task = http.formvalue("task")
	if task == "pkg_upgrade" then
		json = api.to_pkg_update(comname, http.formvalue("force"))
	elseif task == "progress" then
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

local function com_version(comname)
	local version = api.get_app_version(comname)
	http_write_json_ok(version)
end

local backup_files = {
	"/etc/config/kwall",
	"/etc/config/kwall_server",
	"/etc/kwall/rules/block_host",
	"/etc/kwall/rules/block_ip",
	"/etc/kwall/rules/direct_host",
	"/etc/kwall/rules/direct_ip",
	"/etc/kwall/rules/proxy_host",
	"/etc/kwall/rules/proxy_ip",
	"/etc/kwall/rules/domains_excluded"
}

local SNAPSHOT_DIR = "/etc/kwall/snapshots"

local SNAPSHOT_MAX_KEEP = 5

local function has_meaningful_config()
	local has_any = false
	uci:foreach(c_config, "nodes", function(n)
		if n.protocol ~= "_shunt" and (api.has_valid_node_endpoint(n) or (n.protocol and n.protocol:find("^_"))) then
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

local function save_auto_snapshot(reason, force_even_empty)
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
	local version_file = "/tmp/kwall-version"
	local version = (api.get_version() or ""):match("^([^-]+)") or ""
	fs.writefile(version_file, version .. "\n")
	local rc = luci.sys.call("tar -czf " .. util.shellquote(snap_path) .. " " .. table.concat(existing_files, " ") .. " -C /tmp kwall-version >/dev/null 2>&1")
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
	elseif b.stype == "simple_shunt_rule" or b.stype == "lan_acl" then
		return "shunt_rules"
	else
		-- global, global_forwarding, global_subscribe, global_rules, global_delay, global_singbox, global_other, global_app, socks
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
	local stage_root = "/tmp/kwl_bk_build_" .. api.gen_random_char(6)
	local tar_file = "/tmp/kwall-" .. date .. "-backup.tar.gz"
	api.remove(tar_file)
	fs.mkdirr(stage_root .. "/etc/config")
	fs.mkdirr(stage_root .. "/etc/kwall/rules")

	local version = (api.get_version() or ""):match("^([^-]+)") or ""
	fs.writefile(stage_root .. "/kwall-version", version .. "\n")

	local items_to_tar = { "kwall-version" }

	if fs.access("/etc/config/kwall") and (mods.nodes_subs or mods.shunt_rules or mods.dns_system) then
		if mods.nodes_subs and mods.shunt_rules and mods.dns_system then
			luci.sys.call("cp -f /etc/config/kwall " .. util.shellquote(stage_root .. "/etc/config/kwall"))
		else
			local raw_pw = fs.readfile("/etc/config/kwall") or ""
			local kept = {}
			for _, b in ipairs(parse_uci_blocks(raw_pw)) do
				if mods[classify_uci_block(b)] then
					kept[#kept + 1] = b
				end
			end
			fs.writefile(stage_root .. "/etc/config/kwall", serialize_uci_blocks(kept))
		end
		items_to_tar[#items_to_tar + 1] = "etc/config/kwall"
	end

	if mods.server and fs.access("/etc/config/kwall_server") then
		luci.sys.call("cp -f /etc/config/kwall_server " .. util.shellquote(stage_root .. "/etc/config/kwall_server"))
		items_to_tar[#items_to_tar + 1] = "etc/config/kwall_server"
	end

	if mods.shunt_rules then
		for _, bf in ipairs(backup_files) do
			if bf:find("^/etc/kwall/rules/") and fs.access(bf) then
				local rel = bf:sub(2)
				luci.sys.call("cp -f " .. util.shellquote(bf) .. " " .. util.shellquote(stage_root .. "/" .. rel))
				items_to_tar[#items_to_tar + 1] = rel
			end
		end
	end

	luci.sys.call("tar -czf " .. util.shellquote(tar_file) .. " -C " .. util.shellquote(stage_root) .. " " .. table.concat(items_to_tar, " ") .. " >/dev/null 2>&1")
	api.remove(stage_root)

	local dl_name = "kwall-" .. date .. "-backup.tar.gz"
	return tar_file, dl_name, nil
end

local function is_safe_extracted_reg(path)
	local st = nixio.fs.lstat(path)
	return st ~= nil and st.type == "reg"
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
	if is_safe_extracted_reg(temp_dir .. "/kwall-version") then
		summary.version = api.trim(fs.readfile(temp_dir .. "/kwall-version") or "")
	end
	local pw_cfg = temp_dir .. "/etc/config/kwall"
	if is_safe_extracted_reg(pw_cfg) then
		local blocks = parse_uci_blocks(fs.readfile(pw_cfg) or "")
		for _, b in ipairs(blocks) do
			local cat = classify_uci_block(b)
			if b.stype == "nodes" and cat == "nodes_subs" then
				summary.nodes_count = summary.nodes_count + 1
			elseif b.stype == "subscribe_list" then
				summary.subs_count = summary.subs_count + 1
			elseif b.stype == "simple_shunt_rule" then
				summary.shunt_rules_count = summary.shunt_rules_count + 1
			elseif b.stype == "lan_acl" then
				summary.acl_count = summary.acl_count + 1
			elseif cat == "dns_system" then
				summary.has_dns_system = true
			end
		end
	end
	for _, bf in ipairs(backup_files) do
		if bf:find("^/etc/kwall/rules/") and is_safe_extracted_reg(temp_dir .. bf) then
			summary.has_rule_files = true
			break
		end
	end
	if is_safe_extracted_reg(temp_dir .. "/etc/config/kwall_server") then
		summary.has_server = true
	end
	return summary
end

local function apply_extracted_backup(temp_dir, mods_str, node_mode)
	save_auto_snapshot("pre_restore", false)
	uci:revert(c_config)
	uci:revert(api.s_config)

	local mods = parse_mods_set(mods_str)
	node_mode = (node_mode == "merge") and "merge" or "replace"

	local touched_client = false
	local touched_server = false
	local src_pw = temp_dir .. "/etc/config/kwall"

	if is_safe_extracted_reg(src_pw) and (mods.nodes_subs or mods.shunt_rules or mods.dns_system) then
		if mods.nodes_subs and mods.shunt_rules and mods.dns_system and node_mode == "replace" then
			luci.sys.call("cp -f " .. util.shellquote(src_pw) .. " /etc/config/kwall")
			touched_client = true
		else
			local cur_blocks = parse_uci_blocks(fs.readfile("/etc/config/kwall") or "")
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
			fs.writefile("/etc/config/kwall", serialize_uci_blocks(out_blocks))
			luci.sys.call("chmod 0600 /etc/config/kwall")
			touched_client = true
		end
	end

	if mods.shunt_rules then
		fs.mkdirr("/etc/kwall/rules")
		for _, bf in ipairs(backup_files) do
			if bf:find("^/etc/kwall/rules/") and is_safe_extracted_reg(temp_dir .. bf) then
				luci.sys.call("cp -f " .. util.shellquote(temp_dir .. bf) .. " " .. util.shellquote(bf) .. " && chmod 0644 " .. util.shellquote(bf))
				touched_client = true
			end
		end
	end

	if mods.server and is_safe_extracted_reg(temp_dir .. "/etc/config/kwall_server") then
		luci.sys.call("cp -f " .. util.shellquote(temp_dir .. "/etc/config/kwall_server") .. " /etc/config/kwall_server && chmod 0600 /etc/config/kwall_server")
		touched_server = true
	end

	if touched_client then
		api.log(" * KWall 备份还原成功…")
		api.log(" * 重启 KWall 服务中…\n")
		api.sh_uci_set(c_config, "@global[0]", "flush_set", "1", true)
		luci.sys.call('(/etc/init.d/kwall restart) </dev/null >/dev/null 2>&1 &')
	end
	if touched_server then
		luci.sys.call('(/etc/init.d/kwall_server restart) </dev/null >/dev/null 2>&1 &')
	end
	return touched_client or touched_server
end

local function create_backup()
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

local function inspect_backup()
	local result = { status = "error", message = "unknown error" }
	local ok, err = pcall(function()
		local stage_token = api.trim(http.formvalue("stage_token") or "")
		local file_path

		if stage_token ~= "" and stage_token:match("^kwl_stage_[%w]+$") then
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
			if not token:match("^kwl_stage_[%w]+$") then
				token = "kwl_stage_" .. api.gen_random_char(10)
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

		local temp_dir = "/tmp/kwl_inspect_" .. api.gen_random_char(6)
		fs.mkdirr(temp_dir)
		local rc = luci.sys.call("tar -xzf " .. util.shellquote(file_path) .. " -C " .. util.shellquote(temp_dir) .. " >/dev/null 2>&1")
		if rc ~= 0 then
			api.remove(temp_dir)
			api.remove(file_path)
			result = { status = "error", message = i18n.translate("Invalid or corrupted KWall backup archive.") }
			return
		end

		local is_kwall_archive = fs.access(temp_dir .. "/kwall-version")
			or fs.access(temp_dir .. "/etc/config/kwall")
			or fs.access(temp_dir .. "/etc/config/kwall_server")
		local summary = inspect_extracted_dir(temp_dir)
		api.remove(temp_dir)
		if not is_kwall_archive and not summary.has_rule_files then
			api.remove(file_path)
			result = { status = "error", message = i18n.translate("Invalid or corrupted KWall backup archive.") }
			return
		end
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

local function restore_backup()
	local mods_str = http.formvalue("mods") or ""
	local node_mode = http.formvalue("node_mode") or "replace"
	local stage_token = api.trim(http.formvalue("stage_token") or "")
	local result = { status = "error", message = "unknown error" }

	local ok, err = pcall(function()
		if stage_token == "" or not stage_token:match("^kwl_stage_[%w]+$") then
			result = { status = "error", message = i18n.translate("Please select a backup file first.") }
			return
		end
		local file_path = "/tmp/" .. stage_token
		if not fs.access(file_path) then
			result = { status = "error", message = i18n.translate("Staged backup file expired, please upload again.") }
			return
		end

		luci.sys.call("echo '' > /tmp/log/kwall.log")
		api.log(" * KWall 备份文件校验通过…")
		local temp_dir = "/tmp/kwall_bak_" .. api.gen_random_char(5)
		fs.mkdirr(temp_dir)
		if luci.sys.call("tar -xzf " .. util.shellquote(file_path) .. " -C " .. util.shellquote(temp_dir) .. " >/dev/null 2>&1") == 0 then
			if fs.access(temp_dir .. "/kwall-version") then
				local ver = api.trim(fs.readfile(temp_dir .. "/kwall-version") or "")
				if ver ~= "" then
					api.log(" * 备份文件由 KWall " .. ver .. " 生成。")
				end
			end
			apply_extracted_backup(temp_dir, mods_str, node_mode)
			result = { status = "success", message = "Upload completed" }
		else
			api.log(" * KWall 备份文件解压失败，请重试！")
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

local function snapshot_action()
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
		-- Stage a local snapshot into /tmp/kwl_stage_* so user can selectively pick modules to restore!
		local name = api.trim(http.formvalue("name") or "")
		local full = SNAPSHOT_DIR .. "/" .. name
		if not name:match("^snap_%d+_[%w_%-]+%.tar%.gz$") or not fs.access(full) then
			http_write_json({ ok = false, message = i18n.translate("Snapshot not found.") })
			return
		end
		local token = "kwl_stage_" .. api.gen_random_char(10)
		local stage_p = "/tmp/" .. token
		luci.sys.call("cp -f " .. util.shellquote(full) .. " " .. util.shellquote(stage_p))
		local temp_dir = "/tmp/kwl_snap_ins_" .. api.gen_random_char(5)
		fs.mkdirr(temp_dir)
		luci.sys.call("tar -xzf " .. util.shellquote(stage_p) .. " -C " .. util.shellquote(temp_dir) .. " >/dev/null 2>&1")
		local summary = inspect_extracted_dir(temp_dir)
		api.remove(temp_dir)
		http_write_json({ ok = true, status = "ready", stage_token = token, summary = summary })
		return
	end
	http_write_json({ ok = false, message = "Unknown action" })
end

local function reset_config()
	local type = http.formvalue("type")
	save_auto_snapshot("pre_reset_" .. tostring(type or "all"), false)
	if type == "client" then
		uci:revert(c_config)
		luci.sys.call("echo '' > /tmp/log/kwall.log")
		luci.sys.call('/etc/init.d/kwall stop')
		if luci.sys.call('[ -s "/usr/share/kwall/0_default_config" ]') == 0 then
			luci.sys.call('cp -f /usr/share/kwall/0_default_config /etc/config/kwall && chmod 0600 /etc/config/kwall')
			local files = {
				"direct_host", "direct_ip", "proxy_host", "proxy_ip", "block_host", "block_ip",
				"domains_excluded"
			}
			for _, f in ipairs(files) do
				luci.sys.call("cp -f /usr/share/kwall/rules/" .. f .. " /etc/kwall/rules/" .. f .. " && chmod 0644 /etc/kwall/rules/" .. f)
			end
			api.log(" * 恢复默认配置成功。")
		else
			api.log(" * 找不到默认配置文件，重置失败！")
		end
	elseif type == "server" then
		uci:revert(api.s_config)
		luci.sys.call("echo '' > /tmp/log/kwall_server.log")
		luci.sys.call('/etc/init.d/kwall_server stop')
		luci.sys.call("echo \"config global 'global'\" > /etc/config/kwall_server && chmod 0600 /etc/config/kwall_server")
	end
end

local function hot_flush_runtime_caches()
	if uci_get("@global[0]", "enabled") ~= "1" then
		return false
	end
	if api.get_cache_var("ENABLED_DEFAULT_ACL") ~= "1" then
		return false
	end
	local _, dns_code = clash_api_request("POST", "/cache/dns/flush")
	if dns_code ~= 200 and dns_code ~= 204 then
		return false
	end
	clash_api_request("POST", "/cache/fakeip/flush")
	-- Flush only dynamic DNS-populated runtime sets; preserve WAN/LAN/VPS/static chnroute & device ACL sets
	local dyn_sets = {
		"kwl_shunt", "kwl_gfw", "kwl_chn", "kwl_black", "kwl_white", "kwl_block",
		"kwl_shunt6", "kwl_gfw6", "kwl_chn6", "kwl_black6", "kwl_white6", "kwl_block6",
	}
	local nft_cmds = {}
	for _, sname in ipairs(dyn_sets) do
		nft_cmds[#nft_cmds + 1] = "nft flush set inet kwall " .. sname .. " 2>/dev/null"
	end
	luci.sys.call(table.concat(nft_cmds, "; ") .. "; killall -HUP dnsmasq 2>/dev/null")
	return true
end

local function flush_set()
	local redirect = http.formvalue("redirect") or "0"
	local reload = http.formvalue("reload") or "0"
	local ajax = http.formvalue("ajax") or "0"
	if ajax == "1" then
		if reload == "1" and hot_flush_runtime_caches() then
			http_write_json({ status = 0, ok = true, mode = "hot" })
			return
		end
		uci_set('@global[0]', "flush_set", "1")
		uci_save(true)
		if reload == "1" and uci_get("@global[0]", "enabled") == "1" then
			luci.sys.call("(/etc/init.d/kwall restart) </dev/null >/dev/null 2>&1 &")
		end
		http_write_json({ status = 0, ok = true, mode = "reload" })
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

M.update_config = update_config
M.update_rules = update_rules
M.rule_update_status = rule_update_status
M.rollback_rules = rollback_rules
M.server_update_config = server_update_config
M.server_status = server_status
M.server_log = server_log
M.server_get_log = server_get_log
M.server_clear_log = server_clear_log
M.com_check = com_check
M.com_update = com_update
M.com_version = com_version
M.create_backup = create_backup
M.inspect_backup = inspect_backup
M.restore_backup = restore_backup
M.snapshot_action = snapshot_action
M.reset_config = reset_config
M.flush_set = flush_set

return M
