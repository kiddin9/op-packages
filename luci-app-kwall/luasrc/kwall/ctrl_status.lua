-- Copyright (C) 2018-2020 L-WRT Team
-- Copyright (C) 2021-2025 xiaorouji
-- Copyright (C) 2026 Openwrt-Passwall Organization
-- Copyright (C) 2026 kiddin9

local api = require "luci.kwall.api"
local appname = api.appname
local c_config = api.c_config
local uci, uci_get, uci_set, uci_foreach = api.uci, api.uci_get_c, api.uci_set_c, api.uci_foreach_c
local fs = api.fs
local http = require "luci.http"
local util = require "luci.util"
local i18n = require "luci.i18n"
local jsonc = require "luci.jsonc"
local jsonParse = jsonc.parse
local luci = luci or {}; luci.sys = luci.sys or require("luci.sys")
local nixio = nixio or require("nixio")

local _C = require "luci.kwall.ctrl_common"
local http_write_json, http_write_json_ok, http_write_json_error, get_node_short_remark, detect_runtime_fault, persist_uci_without_procd_reload, trigger_background_service_reload, clash_api_request, clean_org_label = _C.http_write_json, _C.http_write_json_ok, _C.http_write_json_error, _C.get_node_short_remark, _C.detect_runtime_fault, _C.persist_uci_without_procd_reload, _C.trigger_background_service_reload, _C.clash_api_request, _C.clean_org_label

local M = {}

local function flush_menu_cache()
	api.flush_luci_menu_cache()
	http_write_json({
		ok = true,
		server_menu_visible = api.is_server_menu_visible(),
	})
end

local function resolve_leaf_active_node(raw_id, fo_active)
	if not raw_id or raw_id == "" or raw_id == "nil" then return nil, nil end
	if raw_id == "socks_failover" or (fo_active and api.get_cache_var("FAILOVER_TARGET") == "global") then
		local fn = (fo_active and (api.get_cache_var("socks_failover") or api.get_cache_var("FAILOVER_MAIN_NODE")))
			or select(1, api.resolve_failover_main_node())
		if fn and fn ~= "" and not fn:find("^_") and uci_get(fn) then
			return fn, "failover"
		end
	end
	local sec = uci_get(raw_id)
	if type(sec) ~= "table" then return nil, nil end
	if sec.protocol == "_shunt" then
		if fo_active and api.get_cache_var("FAILOVER_SHUNT_NODE") == raw_id then
			local sfn = api.get_cache_var("socks_failover") or api.get_cache_var("FAILOVER_MAIN_NODE")
			if sfn and sfn ~= "" and not sfn:find("^_") and uci_get(sfn) then
				return sfn, "shunt_failover"
			end
		end
		local ok_su, simple_util = pcall(require, "luci.kwall.util_simple_shunt")
		local eff = (ok_su and simple_util and simple_util.get_effective_default_node)
			and simple_util.get_effective_default_node(sec)
			or sec.default_node
		if eff and eff ~= "" and not eff:find("^_") and uci_get(eff) then
			return eff, "shunt_default"
		end
		return nil, "shunt_virtual"
	end
	return raw_id, "global"
end

local function get_now_use_node()
	local e = {}
	local node = api.get_cache_var("ACL_GLOBAL_node")
	local fo_active = (api.get_cache_var("FAILOVER_ACTIVE") == "1")
	if node == "socks_failover" or (fo_active and api.get_cache_var("FAILOVER_TARGET") == "global") then
		node = api.get_cache_var("socks_failover") or api.get_cache_var("FAILOVER_MAIN_NODE") or node
	end
	if node then
		e["global"] = node
		local leaf, src = resolve_leaf_active_node(node, fo_active)
		if leaf then
			e["active_node"] = leaf
			e["active_source"] = src
			e["is_running"] = true
		end
	else
		local cfg_node = uci_get("@global[0]", "node")
		local leaf, src = resolve_leaf_active_node(cfg_node, false)
		if leaf then
			e["configured_node"] = leaf
			e["active_source"] = src
			e["is_running"] = false
		end
	end
	if fo_active then
		e["failover"] = api.get_cache_var("socks_failover")
	end
	http_write_json(e)
end

local function failover_status()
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
	local fo_fav_first = (uci_get("@global[0]", "failover_fav_first") == "1")
	e.fav_first = fo_fav_first
	local b_list, valid_map = api.get_failover_pool_nodes(main_id)
	local rtt_map = api.read_smart_rtt_map("socks_failover")
	local score_map = api.read_smart_score_map("socks_failover")
	local loc_map = api.read_node_loc_cache()
	local hist_map = (api.read_delay_history_summary_map and api.read_delay_history_summary_map()) or {}
	e.backup_count = #b_list

	local entries = {}
	for idx, nid in ipairs(b_list) do
		local item = valid_map[nid]
		local rec = rtt_map[nid]
		local srec = score_map[nid]
		local rmk = (item and (item.remarks or item.remark)) or get_node_short_remark(nid) or nid
		local eff_cc, is_ver, is_mis = api.get_node_effective_region(nid, rmk, loc_map)
		local rtt_val = (rec and rec.rtt) or (srec and srec.rtt) or 0
		local stg_val = (rec and rec.stage) or ((rtt_val > 0) and "http" or "")
		local s_loss = (srec and tonumber(srec.loss_pct)) or 0
		local use_srec = srec and srec.score and srec.score > 0 and stg_val ~= "tcp"
		local sc_val
		if stg_val == "fail" then
			sc_val = 0
		elseif srec and (srec.degraded or s_loss >= 100 or (srec.score ~= nil and srec.score <= 0 and s_loss > 0)) then
			sc_val = (s_loss >= 100 or not srec.score or srec.score <= 0) and 0 or srec.score
		else
			sc_val = use_srec and srec.score or api.compute_fallback_smart_score(rtt_val, stg_val)
			if srec and srec.score and srec.score > 0 and s_loss > 0 and sc_val > srec.score then
				sc_val = srec.score
			end
		end
		entries[#entries + 1] = {
			id = nid,
			orig_idx = idx,
			remark = (item and item.remark) or get_node_short_remark(nid) or nid,
			rtt = rtt_val,
			rtt_stage = stg_val,
			ema_rtt = (use_srec and srec.ema_rtt and srec.ema_rtt > 0) and srec.ema_rtt or rtt_val,
			loss_pct = (srec and srec.loss_pct) or 0,
			degraded = (srec and srec.degraded) and true or false,
			biz_fails = (srec and srec.biz_fails) or 0,
			score = sc_val,
			loc_cc = (is_ver and eff_cc) or nil,
			loc_mismatch = is_mis and true or false,
			is_fav = (item and item.is_fav == "1") and true or false,
			hist_samples = (hist_map[nid] and hist_map[nid].total) or 0,
			hist_swing = (hist_map[nid] and hist_map[nid].swing_ms) or 0,
			hist_avail = (hist_map[nid] and hist_map[nid].availability_pct) or nil,
		}
	end
	-- Sort by composite Smart Score DESC (verified HTTP ahead of TCP-only on ties, then latency ASC) in optimal mode
	if fo_strategy == "optimal" or fo_mode ~= "manual" then
		table.sort(entries, function(a, b)
			local a_ok = (a.rtt > 0 and a.rtt_stage ~= "fail" and a.score > 0)
			local b_ok = (b.rtt > 0 and b.rtt_stage ~= "fail" and b.score > 0)
			if a_ok and b_ok then
				if fo_fav_first and a.is_fav ~= b.is_fav then return a.is_fav end
				local a_http = (a.rtt_stage ~= "tcp")
				local b_http = (b.rtt_stage ~= "tcp")
				if a.score ~= b.score then return a.score > b.score end
				if a_http ~= b_http then return a_http end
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
			ema_rtt = ent.ema_rtt,
			loss_pct = ent.loss_pct,
			degraded = ent.degraded,
			biz_fails = ent.biz_fails,
			score = ent.score,
			loc_cc = ent.loc_cc,
			loc_mismatch = ent.loc_mismatch,
			is_fav = ent.is_fav,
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
				e.wan_offline = (st == "2")
				local ms = tonumber(rtt_s) or 0
				if ms <= 0 and act_id and rtt_map[act_id] then
					ms = tonumber(rtt_map[act_id].rtt) or 0
				end
				e.active_rtt = ms
			end
		elseif act_id and rtt_map[act_id] then
			e.active_rtt = tonumber(rtt_map[act_id].rtt) or 0
		end
		if act_id then
			local asrec = score_map[act_id]
			e.active_score = (asrec and asrec.score and asrec.score > 0) and asrec.score or api.compute_fallback_smart_score(e.active_rtt, e.last_result == "1" and "fail" or "http")
			e.active_ema = (asrec and asrec.ema_rtt and asrec.ema_rtt > 0) and asrec.ema_rtt or (e.active_rtt or 0)
			e.active_degraded = (asrec and asrec.degraded) and true or false
			e.active_biz_fails = (asrec and asrec.biz_fails) or 0
		end
		local top_ent = entries[1]
		if e.wan_offline then
			e.decision_basis = i18n.translate("Physical WAN offline: penalty scoring and node switching are temporarily frozen.")
		elseif fo_strategy ~= "optimal" then
			if e.is_switched then
				e.decision_basis = i18n.translate("Primary node failed probes; highest-ranked healthy backup is actively guarding traffic.")
			else
				e.decision_basis = i18n.translate("Primary node is online and healthy; standby pool remains on hot guard.")
			end
		else
			local act_ms = tonumber(e.active_rtt) or 0
			if top_ent and top_ent.id == act_id then
				e.decision_basis = i18n.translate("Current node holds the #1 composite Smart Score in the pool.")
			elseif act_ms > 0 and act_ms <= comfort_rtt and not e.active_degraded then
				e.decision_basis = string.format(i18n.translate("Current RTT (%d ms) is within Comfort Threshold (<=%d ms); held steady to avoid unnecessary switching."), act_ms, comfort_rtt)
			elseif top_ent and act_ms > 0 and top_ent.rtt > 0 and (act_ms - top_ent.rtt) < min_diff and not e.active_degraded then
				e.decision_basis = string.format(i18n.translate("Top candidate is %d ms faster (below %d ms switch margin); held by anti-jitter hysteresis."), math.max(0, act_ms - top_ent.rtt), min_diff)
			elseif top_ent and top_ent.id ~= act_id then
				e.decision_basis = string.format(i18n.translate("Candidate '%s' leads by score; awaiting next optimization cycle confirmation."), tostring(top_ent.remark or top_ent.id))
			else
				e.decision_basis = i18n.translate("Evaluating candidate pool health and latency baseline.")
			end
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
				e.main_node_hint_url = api.url("simple_shunt") .. "?tab=rules"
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

	local log_path = "/tmp/log/kwall.log"
	if fs.access(log_path) then
		local last_line = api.trim(luci.sys.exec("grep -E '智能优选|故障转移|socks_failover' /tmp/log/kwall.log 2>/dev/null | tail -n 1") or "")
		if last_line ~= "" then
			e.last_log = last_line
		end
	end

	http_write_json(e)
end

local function failover_action()
	local act = http.formvalue("act") or ""
	if act == "log" then
		local out = ""
		if fs.access("/tmp/log/kwall.log") then
			out = luci.sys.exec("grep -E '智能优选|故障转移|socks_failover' /tmp/log/kwall.log 2>/dev/null | tail -n 80") or ""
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
				"( . /usr/share/kwall/utils.sh; echolog %s; NO_REC_PROCESS=1 /usr/share/kwall/app.sh socks_node_switch flag=socks_failover new_node=%s manual=1 && echolog %s ) </dev/null >/dev/null 2>&1 &",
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


local function get_socks_log()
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


local function clear_log()
	local ltype = http.formvalue("type") or "main"
	local target = "/tmp/log/kwall.log"
	if ltype == "node" then
		target = api.TMP_PATH .. "/acl/default/global.log"
		local fo_log = api.TMP_PATH .. "/socks_failover.log"
		if fs.access(fo_log) then
			fs.writefile(fo_log, "")
		end
	elseif ltype == "dns" then
		target = api.TMP_PATH .. "/acl/default/chinadns_ng.log"
	elseif ltype == "failover" then
		if fs.access(target) then
			luci.sys.call("grep -v -E '智能优选|故障转移|socks_failover' /tmp/log/kwall.log > /tmp/log/kwall.log.tmp 2>/dev/null; mv -f /tmp/log/kwall.log.tmp /tmp/log/kwall.log")
		end
		http_write_json({ code = 1 })
		return
	end
	if fs.access(target) then
		fs.writefile(target, "")
	end
	http_write_json({ code = 1 })
end

local function log_center_data()
	local ltype = http.formvalue("type") or "main"
	local node_on = (uci_get("@global[0]", "log_node") ~= "0")
	local dns_on = (uci_get("@global[0]", "log_chinadns_ng") == "1")
	local loglevel = uci_get("@global[0]", "loglevel") or "warn"
	local target = "/tmp/log/kwall.log"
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
	elseif ltype == "node" then
		local fo_log = api.TMP_PATH .. "/socks_failover.log"
		local has_fo = fs.access(fo_log) and ((fs.stat(fo_log, "size") or 0) > 0)
		local has_gl = fs.access(target) and ((fs.stat(target, "size") or 0) > 0)
		if has_fo and not has_gl then
			target = fo_log
			content = luci.sys.exec("tail -n 3000 " .. util.shellquote(fo_log)) or ""
		elseif has_fo and has_gl then
			local gl_txt = luci.sys.exec("tail -n 1500 " .. util.shellquote(target)) or ""
			local fo_txt = luci.sys.exec("tail -n 1500 " .. util.shellquote(fo_log)) or ""
			content = "=== [socks_failover.log] ===\n" .. fo_txt .. "\n=== [global.log] ===\n" .. gl_txt
		elseif fs.access(target) then
			content = luci.sys.exec("tail -n 3000 " .. util.shellquote(target)) or ""
		end
	elseif fs.access(target) then
		content = luci.sys.exec("tail -n 3000 " .. util.shellquote(target)) or ""
	end
	local trace_st = api.read_trace_session and api.read_trace_session() or { active = false }
	if trace_st.active and ltype == "node" then
		enabled = true
		node_on = true
		loglevel = "debug"
	end
	if content ~= "" then
		content = content:gsub("\27%[[%d;?]*[A-Za-z]", "")
	end
	local raw_req = (http.formvalue("raw") == "1")
	if not raw_req and content ~= "" and type(api.mask_log_credentials) == "function" then
		content = api.mask_log_credentials(content)
	end
	local node_map = {}
	uci_foreach("nodes", function(s)
		local sid = s[".name"]
		if sid and s.remarks and s.remarks ~= "" then
			node_map[sid] = s.remarks
		end
	end)
	http_write_json({
		type = ltype,
		path = target,
		enabled = enabled,
		node_enabled = node_on,
		dns_enabled = dns_on,
		simple_dns_takeover = (api.get_cache_var("GLOBAL_DNS_BACKEND") == "passthrough"),
		loglevel = loglevel,
		trace_session = trace_st,
		masked = (not raw_req),
		node_map = node_map,
		content = content
	})
end


local AST_REDACT_KEYS = {
	server = true, uuid = true, password = true, username = true, user = true,
	auth = true, auth_str = true, private_key = true, public_key = true,
	pre_shared_key = true, short_id = true, secret = true, token = true,
	license = true, psk = true, key = true, certificate = true,
	auth_key = true, control_url = true,
}

local function redact_ast_node(val, parent_key)
	if type(val) ~= "table" then
		return val
	end
	local is_arr = (#val > 0)
	if not is_arr then
		for k, _ in pairs(val) do
			if type(k) ~= "number" then is_arr = false; break end
		end
	end
	if is_arr then
		local out = {}
		for i = 1, #val do
			if (parent_key == "short_id" or parent_key == "users" or parent_key == "certificate" or parent_key == "key") and type(val[i]) == "string" then
				out[i] = "***"
			else
				out[i] = redact_ast_node(val[i], parent_key)
			end
		end
		return out
	end
	local out = {}
	for k, v in pairs(val) do
		local kl = tostring(k):lower()
		if AST_REDACT_KEYS[kl] then
			if kl == "server" and parent_key == "dns_servers" then
				-- Keep well-known public DNS resolvers readable while redacting custom private hosts
				local sv = tostring(v or "")
				if sv == "223.5.5.5" or sv == "119.29.29.29" or sv == "1.1.1.1" or sv == "8.8.8.8"
					or sv == "dns.alidns.com" or sv == "doh.pub" or sv == "cloudflare-dns.com" or sv == "dns.google" then
					out[k] = v
				else
					out[k] = "***"
				end
			elseif type(v) == "string" then
				out[k] = (v ~= "") and "***" or ""
			elseif type(v) == "table" then
				out[k] = redact_ast_node(v, kl)
			else
				out[k] = "***"
			end
		elseif kl == "servers" and parent_key == "dns" and type(v) == "table" then
			local ds_arr = {}
			for i = 1, #v do ds_arr[i] = redact_ast_node(v[i], "dns_servers") end
			out[k] = ds_arr
		else
			out[k] = redact_ast_node(v, kl)
		end
	end
	return out
end

local TOP_KEY_PRIO = {
	log = 1, dns = 2, ntp = 3, inbounds = 4, outbounds = 5,
	endpoints = 6, route = 7, services = 8, experimental = 9,
}

local SUB_KEY_PRIO = {
	tag = 1, type = 2, listen = 3, listen_port = 4, server = 5,
	server_port = 6, server_ports = 7, action = 8, outbound = 9,
}

local function pretty_encode_json(val, indent, is_root)
	indent = indent or 0
	local pad = string.rep("  ", indent)
	local pad_in = string.rep("  ", indent + 1)
	local vt = type(val)
	if vt == "nil" then
		return "null"
	elseif vt == "boolean" or vt == "number" then
		return tostring(val)
	elseif vt == "string" then
		return api.jsonc.stringify(val) or ('"' .. val:gsub('\\', '\\\\'):gsub('"', '\\"') .. '"')
	elseif vt == "table" then
		local n = #val
		local is_arr = (n > 0)
		if not is_arr then
			local has_any = false
			for k, _ in pairs(val) do
				has_any = true
				break
			end
			if not has_any then return "{}" end
		else
			for k, _ in pairs(val) do
				if type(k) ~= "number" or k < 1 or k > n or math.floor(k) ~= k then
					is_arr = false
					break
				end
			end
		end
		if is_arr then
			local all_prim = (n <= 8)
			if all_prim then
				for i = 1, n do
					if type(val[i]) == "table" or (type(val[i]) == "string" and #val[i] > 48) then
						all_prim = false
						break
					end
				end
			end
			if all_prim then
				local items = {}
				for i = 1, n do items[i] = pretty_encode_json(val[i], 0, false) end
				return "[ " .. table.concat(items, ", ") .. " ]"
			end
			local items = {}
			for i = 1, n do
				items[i] = pad_in .. pretty_encode_json(val[i], indent + 1, false)
			end
			return "[\n" .. table.concat(items, ",\n") .. "\n" .. pad .. "]"
		end
		local ks = {}
		for k, _ in pairs(val) do ks[#ks + 1] = tostring(k) end
		table.sort(ks, function(a, b)
			local pa = is_root and (TOP_KEY_PRIO[a] or 99) or (SUB_KEY_PRIO[a] or 99)
			local pb = is_root and (TOP_KEY_PRIO[b] or 99) or (SUB_KEY_PRIO[b] or 99)
			if pa ~= pb then return pa < pb end
			return a < b
		end)
		local parts = {}
		for _, k in ipairs(ks) do
			local kv = val[k]
			if kv == nil then kv = val[tonumber(k)] end
			local k_str = api.jsonc.stringify(k) or ('"' .. k .. '"')
			parts[#parts + 1] = pad_in .. k_str .. ": " .. pretty_encode_json(kv, indent + 1, false)
		end
		return "{\n" .. table.concat(parts, ",\n") .. "\n" .. pad .. "}"
	end
	return "null"
end

local function runtime_config_data()
	local redact = (http.formvalue("redact") ~= "0")
	local sec_filter = api.trim(http.formvalue("section") or "all")
	local cfg_path = api.TMP_PATH .. "/acl/default/global.json"
	if not fs.access(cfg_path) then
		http_write_json({
			ok = true,
			running = false,
			path = cfg_path,
			redacted = redact,
			section = sec_filter,
			size = 0,
			counts = {},
			content = "",
		})
		return
	end
	local raw = fs.readfile(cfg_path) or ""
	local sz = #raw
	local mtime = fs.stat(cfg_path, "mtime") or 0
	local parsed = jsonParse(raw)
	if type(parsed) ~= "table" then
		http_write_json({
			ok = false,
			running = true,
			path = cfg_path,
			message = "Failed to parse runtime JSON",
		})
		return
	end
	local counts = {
		inbounds = type(parsed.inbounds) == "table" and #parsed.inbounds or 0,
		outbounds = type(parsed.outbounds) == "table" and #parsed.outbounds or 0,
		endpoints = type(parsed.endpoints) == "table" and #parsed.endpoints or 0,
		dns_servers = (type(parsed.dns) == "table" and type(parsed.dns.servers) == "table") and #parsed.dns.servers or 0,
		dns_rules = (type(parsed.dns) == "table" and type(parsed.dns.rules) == "table") and #parsed.dns.rules or 0,
		route_rules = (type(parsed.route) == "table" and type(parsed.route.rules) == "table") and #parsed.route.rules or 0,
		rule_sets = (type(parsed.route) == "table" and type(parsed.route.rule_set) == "table") and #parsed.route.rule_set or 0,
	}
	local view_obj = parsed
	if sec_filter ~= "" and sec_filter ~= "all" then
		view_obj = { [sec_filter] = parsed[sec_filter] or {} }
	end
	if redact then
		view_obj = redact_ast_node(view_obj, nil)
	end
	local function build_dual_layer_compiled_rules(ast)
		local list = {}
		local node_rmk_map = {}
		uci_foreach("nodes", function(s)
			if s[".name"] and s.remarks then node_rmk_map[s[".name"]] = s.remarks end
		end)
		local shunt_rmk_map = {}
		uci_foreach("simple_shunt_rule", function(r)
			if r[".name"] and r.remarks then shunt_rmk_map[r[".name"]] = r.remarks end
		end)

		-- Layer 0: Linux Kernel nftables Pre-Bypass & Fast-Reject Rules (#000)
		local bypass_devs = {}
		if tostring(uci_get("@global[0]", "client_proxy") or "1") == "0" then
			bypass_devs[#bypass_devs + 1] = "All LAN Clients (client_proxy=0)"
		end
		uci_foreach("lan_acl", function(a)
			if a.enabled ~= "0" and (a.policy == "bypass" or a.policy == "direct") then
				local lbl = (a.remarks and a.remarks ~= "") and (a.remarks .. " (" .. tostring(a.source or "") .. ")") or tostring(a.source or a[".name"])
				bypass_devs[#bypass_devs + 1] = lbl
			end
		end)
		uci_foreach("acl_rule", function(a)
			if a.enabled ~= "0" and (a.tcp_redir_ports == "disable" or a.interface == "direct" or a.client_proxy == "0" or a.proxy_mode == "direct") then
				bypass_devs[#bypass_devs + 1] = tostring(a.remarks or a.sources or a[".name"])
			end
		end)
		if #bypass_devs > 0 then
			list[#list + 1] = {
				seq = "#000-A",
				layer = "kernel",
				category = "bypass",
				matcher = "nftables KWL_MANGLE · LAN Device Direct (" .. tostring(#bypass_devs) .. ")",
				detail = table.concat(bypass_devs, ", "):sub(1, 96),
				target = i18n.translate("Kernel Direct Bypass"),
				source_label = i18n.translate("LAN Devices"),
				jump_url = api.url("simple_shunt") .. "?tab=devices",
			}
		end

		local tcp_noredir = api.trim(tostring(uci_get("@global_forwarding[0]", "tcp_no_redir_ports") or "disable"))
		local tcp_redir = api.trim(tostring(uci_get("@global_forwarding[0]", "tcp_redir_ports") or "80,443"))
		if (tcp_noredir ~= "" and tcp_noredir ~= "disable") or (tcp_redir ~= "" and tcp_redir ~= "1:65535") then
			local p_desc = {}
			if tcp_noredir ~= "" and tcp_noredir ~= "disable" then p_desc[#p_desc + 1] = "No-Redir: " .. tcp_noredir end
			if tcp_redir ~= "" and tcp_redir ~= "1:65535" then p_desc[#p_desc + 1] = "Hijack Only: " .. tcp_redir end
			list[#list + 1] = {
				seq = "#000-B",
				layer = "kernel",
				category = "bypass",
				matcher = "nftables Port Filter",
				detail = table.concat(p_desc, " · "),
				target = i18n.translate("Kernel Direct Bypass"),
				source_label = i18n.translate("Forwarding"),
				jump_url = api.url("other") .. "?tab=forwarding",
			}
		end

		local udp_drop = api.trim(tostring(uci_get("@global_forwarding[0]", "udp_proxy_drop_ports") or "443"))
		if udp_drop ~= "" and udp_drop ~= "disable" and udp_drop ~= "0" then
			local dp = (udp_drop == "1") and "443" or udp_drop
			list[#list + 1] = {
				seq = "#000-C",
				layer = "kernel",
				category = "block",
				matcher = "nftables UDP :" .. dp .. " Fast-Reject",
				detail = "QUIC HTTP/3 -> TCP :443 Fallback",
				target = i18n.translate("Reject UDP"),
				source_label = i18n.translate("Forwarding"),
				jump_url = api.url("other") .. "?tab=forwarding",
			}
		end

		local chn_m = tostring(uci_get("@global[0]", "chn_list") or "direct")
		local kb_on = (api.get_cache_var("SIMPLE_KERNEL_BYPASS") == "1") or (chn_m == "direct" and not api.is_returnhome_mode())
		if kb_on then
			list[#list + 1] = {
				seq = "#000-D",
				layer = "kernel",
				category = "bypass",
				matcher = "nftables Set @kwall_chnroute / @kwall_chnroute6",
				detail = i18n.translate("Mainland China Destination IP Hardware Offload"),
				target = i18n.translate("Kernel Direct Bypass"),
				source_label = i18n.translate("Overview & Basic"),
				jump_url = api.url("settings"),
			}
		end

		-- Layer 1: Sing-Box Compiled route.rules (#001..#N)
		local function resolve_ob_display(tag)
			local t = tostring(tag or "")
			if t == "" then return "-", "protocol" end
			if t == "direct" then return i18n.translate("Direct"), "direct" end
			if t == "block" or t == "reject" then return i18n.translate("Block"), "block" end
			if t == "dns-out" then return "DNS Router", "protocol" end
			local stripped = t:gsub("^kwl%-live%-", ""):gsub("^spl%-", ""):gsub("^urltest%-", ""):gsub("^fallback%-", ""):gsub("^ut%-auto%-", "")
			if node_rmk_map[stripped] then
				return node_rmk_map[stripped] .. " [" .. t .. "]", "proxy"
			end
			local r_id = t:match("^kwl%-rule%-(.+)$")
			if r_id and shunt_rmk_map[r_id] then
				return shunt_rmk_map[r_id], "proxy"
			end
			if t == "kwl-spl-def" or t == "kwl-live" or t == "default" then
				return i18n.translate("Default Proxy Outbound") .. " [" .. t .. "]", "proxy"
			end
			return t, "proxy"
		end

		local function summarize_rule_matchers(r)
			local parts = {}
			local function add_arr(lbl, v)
				if type(v) == "table" and #v > 0 then
					local head = tostring(v[1])
					if #v > 1 then head = head .. " (+" .. tostring(#v - 1) .. ")" end
					parts[#parts + 1] = lbl .. "=" .. head
				elseif type(v) == "string" and v ~= "" then
					parts[#parts + 1] = lbl .. "=" .. v
				end
			end
			if r.inbound then add_arr("in", r.inbound) end
			if r.protocol then add_arr("proto", r.protocol) end
			if r.network then add_arr("net", r.network) end
			if r.port then add_arr("port", r.port) end
			if r.port_range then add_arr("ports", r.port_range) end
			if r.source_ip_cidr then add_arr("src", r.source_ip_cidr) end
			if r.ip_is_private then parts[#parts + 1] = "ip_is_private=true" end
			if r.rule_set then add_arr("rule_set", r.rule_set) end
			if r.domain then add_arr("domain", r.domain) end
			if r.domain_suffix then add_arr("suffix", r.domain_suffix) end
			if r.domain_keyword then add_arr("kw", r.domain_keyword) end
			if r.domain_regex then add_arr("regex", r.domain_regex) end
			if r.ip_cidr then add_arr("cidr", r.ip_cidr) end
			if #parts == 0 then
				parts[#parts + 1] = r.action and ("action=" .. tostring(r.action)) or "match-all"
			end
			return table.concat(parts, " · ")
		end

		local rrules = (type(ast.route) == "table" and type(ast.route.rules) == "table") and ast.route.rules or {}
		local max_rows = 64
		for idx, rr in ipairs(rrules) do
			if idx > max_rows then break end
			local act = tostring(rr.action or "route")
			local tgt_lbl, cat = "-", "proxy"
			if act == "sniff" then
				tgt_lbl, cat = "TLS / HTTP Sniff", "protocol"
			elseif act == "hijack-dns" then
				tgt_lbl, cat = "Sing-Box DNS Router", "protocol"
			elseif act == "reject" then
				tgt_lbl, cat = i18n.translate("Reject / Drop"), "block"
			elseif act == "resolve" then
				tgt_lbl, cat = "DNS Pre-Resolve (" .. tostring(rr.strategy or "default") .. ")", "protocol"
			else
				tgt_lbl, cat = resolve_ob_display(rr.outbound)
			end
			local m_summary = summarize_rule_matchers(rr)
			local src_lbl = "Sing-Box Route"
			local j_url = api.url("simple_shunt") .. "?tab=rules"
			if act == "sniff" or act == "hijack-dns" then
				src_lbl = i18n.translate("Core Pipeline")
				j_url = api.url("other") .. "?tab=core"
			elseif m_summary:find("spl_pin_", 1, true) or m_summary:find("direct_host", 1, true) or m_summary:find("proxy_host", 1, true) then
				src_lbl = i18n.translate("Custom Pin List")
			elseif m_summary:find("geosite_cn", 1, true) or m_summary:find("chnroute", 1, true) or rr.ip_is_private then
				src_lbl = i18n.translate("Domestic & LAN Base")
				j_url = api.url("settings")
			end
			list[#list + 1] = {
				seq = string.format("#%03d", idx),
				layer = "singbox",
				category = cat,
				matcher = m_summary,
				detail = (act ~= "route") and ("action: " .. act) or "",
				target = tgt_lbl,
				source_label = src_lbl,
				jump_url = j_url,
			}
		end

		if type(ast.route) == "table" and ast.route.final then
			local flbl, fcat = resolve_ob_display(ast.route.final)
			list[#list + 1] = {
				seq = "#FIN",
				layer = "singbox",
				category = fcat,
				matcher = "route.final (" .. i18n.translate("Unmatched Fallback") .. ")",
				detail = "",
				target = flbl,
				source_label = i18n.translate("Overview & Basic"),
				jump_url = api.url("settings"),
			}
		end
		return list
	end

	local compiled_rules = build_dual_layer_compiled_rules(parsed)
	local formatted = pretty_encode_json(view_obj, 0, true)
	http_write_json({
		ok = true,
		running = true,
		path = cfg_path,
		redacted = redact,
		section = sec_filter,
		size = sz,
		mtime = mtime,
		counts = counts,
		compiled_rules = compiled_rules,
		total_route_rules = counts.route_rules,
		content = formatted,
	})
end

local function log_center_toggle()
	local ltype = http.formvalue("type") or ""
	local enable = (http.formvalue("enable") == "1") and "1" or "0"
	local loglevel = http.formvalue("loglevel") or ""
	local prev_node_log = tostring(uci_get("@global[0]", "log_node") or "1")
	local valid_lv = (loglevel == "debug" or loglevel == "info" or loglevel == "warn" or loglevel == "error")
	if ltype == "node" then
		uci_set("@global[0]", "log_node", enable)
		if valid_lv then
			uci_set("@global[0]", "loglevel", loglevel)
		end
	elseif ltype == "dns" then
		uci_set("@global[0]", "log_chinadns_ng", enable)
	else
		http_write_json_error()
		return
	end
	persist_uci_without_procd_reload()
	if uci_get("@global[0]", "enabled") == "1" then
		if ltype == "node" and prev_node_log == "1" and enable == "1" and valid_lv and api.apply_runtime_core_loglevel then
			local lres = api.apply_runtime_core_loglevel(loglevel, false)
			if lres and lres.mode == "clash_api" then
				pcall(api.record_reload_telemetry, "hot_switch")
				http_write_json({ ok = true, apply_mode = "clash_api" })
				return
			end
		end
		trigger_background_service_reload()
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

local function get_country_name(countryCode)
    return countryCode and COUNTRY_NAMES[string.upper(countryCode)] or nil
end

local function parse_cf_trace_text(raw)
	if type(raw) ~= "string" or raw == "" then return nil, nil end
	local ip = raw:match("\nip=([^\r\n]+)") or raw:match("^ip=([^\r\n]+)")
	local loc = raw:match("\nloc=([A-Za-z][A-Za-z])") or raw:match("^loc=([A-Za-z][A-Za-z])")
	ip = ip and api.trim(ip) or ""
	loc = loc and api.trim(loc):upper() or nil
	if ip ~= "" and (api.datatypes.ip4addr(ip) or api.datatypes.ip6addr(ip)) then
		return ip, loc
	end
	return nil, nil
end

local function probe_single_stack_geo(fam_flag, proxy_socks, use_direct_gid, pref_provider)
	pref_provider = tostring(pref_provider or "auto"):lower()
	local f_arg = (fam_flag == "-6") and "-6 " or "-4 "
	local p_arg = (proxy_socks and proxy_socks ~= "") and ("-x " .. util.shellquote("socks5h://" .. proxy_socks) .. " ") or ""
	local function run_curl(url)
		if use_direct_gid and type(nixio) == "table" and type(nixio.setgid) == "function" then
			pcall(nixio.setgid, api.DIRECT_GID or 3004)
		end
		return luci.sys.exec('/usr/bin/curl ' .. f_arg .. '--connect-timeout 1.5 -m 2.2 -LfsA "Mozilla/5.0" ' .. p_arg .. util.shellquote(url) .. ' 2>/dev/null') or ""
	end

	local order = { "ipsb", "cf", "ipwho", "ipapi" }
	if pref_provider == "cf" then order = { "cf", "ipsb", "ipwho" }
	elseif pref_provider == "ipwho" then order = { "ipwho", "ipsb", "cf" }
	elseif pref_provider == "ipapi" then order = { "ipapi", "ipsb", "cf" }
	elseif pref_provider == "ipsb" then order = { "ipsb", "cf", "ipwho" }
	end

	for _, prov in ipairs(order) do
		if prov == "ipsb" then
			local u = (fam_flag == "-6") and "https://api-ipv6.ip.sb/geoip" or "https://api-ipv4.ip.sb/geoip"
			local raw = run_curl(u)
			local obj = (raw ~= "") and jsonParse(raw) or nil
			if type(obj) == "table" and type(obj.ip) == "string" and obj.ip ~= "" then
				local cc = type(obj.country_code) == "string" and obj.country_code:upper() or ""
				return {
					ip = obj.ip,
					cc = cc,
					country = (cc ~= "" and get_country_name(cc)) or obj.country or cc,
					isp = clean_org_label(tostring(obj.isp or obj.organization or "")),
					provider = "ip.sb",
				}
			end
		elseif prov == "cf" then
			local u = (fam_flag == "-6") and "https://[2606:4700:4700::1111]/cdn-cgi/trace" or "https://1.1.1.1/cdn-cgi/trace"
			local raw = run_curl(u)
			local ip, cc = parse_cf_trace_text(raw)
			if ip then
				return {
					ip = ip,
					cc = cc or "",
					country = (cc and get_country_name(cc)) or (cc or ""),
					isp = "Cloudflare Trace",
					provider = "cloudflare",
				}
			end
		elseif prov == "ipwho" then
			local raw = run_curl("https://ipwho.is/")
			local obj = (raw ~= "") and jsonParse(raw) or nil
			if type(obj) == "table" and obj.success ~= false and type(obj.ip) == "string" and obj.ip ~= "" then
				local cc = type(obj.country_code) == "string" and obj.country_code:upper() or ""
				local conn = type(obj.connection) == "table" and obj.connection or {}
				return {
					ip = obj.ip,
					cc = cc,
					country = (cc ~= "" and get_country_name(cc)) or obj.country or cc,
					isp = clean_org_label(tostring(conn.isp or conn.org or "")),
					provider = "ipwho.is",
				}
			end
		elseif prov == "ipapi" and fam_flag ~= "-6" then
			local raw = run_curl("http://ip-api.com/json/")
			local obj = (raw ~= "") and jsonParse(raw) or nil
			if type(obj) == "table" and obj.status ~= "fail" and type(obj.query) == "string" and obj.query ~= "" then
				local cc = type(obj.countryCode) == "string" and obj.countryCode:upper() or ""
				return {
					ip = obj.query,
					cc = cc,
					country = (cc ~= "" and get_country_name(cc)) or obj.country or cc,
					isp = clean_org_label(tostring(obj.isp or obj.org or "")),
					provider = "ip-api.com",
				}
			end
		end
	end
	return { ip = "", cc = "", country = "", isp = "", provider = "" }
end

local function get_ip_geo_info(preferred_provider)
	local is_rh = api.is_returnhome_mode()
	local mo_ip = api.read_mode_override and api.read_mode_override() or nil
	local is_direct_override = (mo_ip and mo_ip.active and mo_ip.mode == "direct") and true or false
	local default_acl_on = (not is_direct_override) and (api.get_cache_var("ENABLED_DEFAULT_ACL") == "1")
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

	local provider_used = (ip_val ~= "") and "ip-api.com" or ""
	local pref_p = tostring(preferred_provider or "auto"):lower()
	if pref_p == "ipsb" or pref_p == "cf" or pref_p == "ipwho" then
		-- Honor user explicit GeoIP provider preference immediately
		ip_val = ""
	end
	-- 4-Tier Zero-429 GeoIP Failover: ip-api.com -> ipwho.is -> api.ip.sb -> Cloudflare cdn-cgi/trace
	if ip_val == "" and (http_code ~= "000" or pref_p ~= "auto") then
		local try_ipwho = (pref_p == "auto" or pref_p == "ipwho")
		local try_ipsb = (pref_p == "auto" or pref_p == "ipsb" or pref_p == "ipwho")
		local try_cf = true
		if pref_p == "ipsb" then
			local sb_raw = luci.sys.exec('/usr/bin/curl --connect-timeout 2 -m 3 -LfsA "Mozilla/5.0" ' .. proxy_arg .. util.shellquote("https://api.ip.sb/geoip" .. (cn_target_ip and ("/" .. cn_target_ip) or "")) .. ' 2>/dev/null') or ""
			local sb = (sb_raw ~= "") and jsonParse(sb_raw) or {}
			if type(sb) == "table" and type(sb.ip) == "string" and sb.ip ~= "" then
				ip_val = sb.ip
				raw_cc_str = (type(sb.country_code) == "string" and sb.country_code ~= "") and sb.country_code or raw_cc_str
				api_country = (type(sb.country) == "string" and sb.country ~= "") and sb.country or api_country
				isp_val = tostring(sb.isp or sb.organization or isp_val)
				provider_used = "ip.sb"
			end
		elseif pref_p == "cf" and not cn_target_ip then
			local cf_raw = luci.sys.exec('/usr/bin/curl --connect-timeout 2 -m 3 -LfsA "Mozilla/5.0" ' .. proxy_arg .. '"https://1.1.1.1/cdn-cgi/trace" 2>/dev/null') or ""
			local cf_ip, cf_cc = parse_cf_trace_text(cf_raw)
			if cf_ip then
				ip_val = cf_ip
				raw_cc_str = cf_cc or raw_cc_str
				provider_used = "cloudflare"
			end
		end
		if ip_val == "" and try_ipwho then
			local fb_url = "https://ipwho.is/" .. (cn_target_ip or "")
			local fb_raw = luci.sys.exec('/usr/bin/curl --connect-timeout 2 -m 3 -LfsA "Mozilla/5.0" ' .. proxy_arg .. util.shellquote(fb_url) .. ' 2>/dev/null') or ""
			local fb = jsonParse(fb_raw) or {}
			if fb.success ~= false and type(fb.ip) == "string" and fb.ip ~= "" then
				ip_val = fb.ip
				raw_cc_str = (type(fb.country_code) == "string" and fb.country_code ~= "") and fb.country_code or raw_cc_str
				api_country = (type(fb.country) == "string" and fb.country ~= "") and fb.country or api_country
				local conn = (type(fb.connection) == "table") and fb.connection or {}
				isp_val = (type(conn.isp) == "string" and conn.isp ~= "" and conn.isp)
					or (type(conn.org) == "string" and conn.org ~= "" and conn.org)
					or isp_val
				provider_used = "ipwho.is"
			end
		end
		if ip_val == "" and try_ipsb and pref_p ~= "ipsb" then
			local sb_raw = luci.sys.exec('/usr/bin/curl --connect-timeout 2 -m 3 -LfsA "Mozilla/5.0" ' .. proxy_arg .. util.shellquote("https://api.ip.sb/geoip" .. (cn_target_ip and ("/" .. cn_target_ip) or "")) .. ' 2>/dev/null') or ""
			local sb = (sb_raw ~= "") and jsonParse(sb_raw) or {}
			if type(sb) == "table" and type(sb.ip) == "string" and sb.ip ~= "" then
				ip_val = sb.ip
				raw_cc_str = (type(sb.country_code) == "string" and sb.country_code ~= "") and sb.country_code or raw_cc_str
				api_country = (type(sb.country) == "string" and sb.country ~= "") and sb.country or api_country
				isp_val = tostring(sb.isp or sb.organization or isp_val)
				provider_used = "ip.sb"
			end
		end
		if ip_val == "" and try_cf and not cn_target_ip then
			local cf_raw = luci.sys.exec('/usr/bin/curl --connect-timeout 2 -m 3 -LfsA "Mozilla/5.0" ' .. proxy_arg .. '"https://1.1.1.1/cdn-cgi/trace" 2>/dev/null') or ""
			local cf_ip, cf_cc = parse_cf_trace_text(cf_raw)
			if cf_ip then
				ip_val = cf_ip
				raw_cc_str = cf_cc or raw_cc_str
				provider_used = "cloudflare"
			end
		end
	end

	local raw_cc = raw_cc_str and raw_cc_str:match("^[A-Za-z][A-Za-z0-9_%-]*$") or nil
	local cc = raw_cc and string.upper(raw_cc) or nil
	local flag = cc and string.lower(cc) or "un"
	local has_flag = (flag ~= "un") and (fs.access("/www/luci-static/kwall/flags/" .. flag .. ".svg") and true or false) or false
	if type(isp_val) == "string" and isp_val ~= "" then
		isp_val = clean_org_label(isp_val)
	end
	if default_acl_on and cc and #cc == 2 and ip_val ~= "" then
		local measured_nid = ""
		if not is_shunt then
			measured_nid = (run_node == "socks_failover" or fo_active) and (api.get_cache_var("socks_failover") or "") or run_node
		elseif not is_rh then
			if fo_active and api.get_cache_var("FAILOVER_SHUNT_NODE") == run_node then
				measured_nid = api.get_cache_var("socks_failover") or ""
			else
				local def_n = uci_get(run_node, "default_node") or ""
				if def_n ~= "" and not def_n:find("^_") then
					measured_nid = def_n
				end
			end
		end
		if measured_nid ~= "" and not measured_nid:find("^_") then
			pcall(api.write_node_loc_cache, measured_nid, cc, ip_val, isp_val)
		end
	end
	return {
		flag = flag,
		flag_code = cc or "",
		cc = cc or "",
		has_flag = has_flag,
		country = (cc and get_country_name(cc)) or api_country or (cc or "Unknown"),
		ip = ip_val,
		isp = isp_val,
		provider = provider_used
	}
end

local function check_ip()
	local prov = api.trim(http.formvalue('provider') or 'auto')
	local info = get_ip_geo_info(prov) or {}
	if api.check_system_clock_skew then
		info.clock_skew = api.check_system_clock_skew(true)
	end
	info.block_browser_doh = (uci_get("@global[0]", "block_browser_doh") == "1")
	http_write_json(info)
end

local function read_proc_rss_and_start(pid_str)
	if not pid_str or not pid_str:match("^%d+$") then return nil, nil end
	local stat_raw = fs.readfile("/proc/" .. pid_str .. "/stat")
	if not stat_raw or stat_raw == "" then return nil, nil end
	local after_comm = stat_raw:match("%)%s*(.+)$") or ""
	local st_ticks = after_comm:match("^%S+" .. string.rep("%s+%S+", 18) .. "%s+(%d+)") or ""
	local status_raw = fs.readfile("/proc/" .. pid_str .. "/status") or ""
	local rss_kb = tonumber(status_raw:match("VmRSS:%s*(%d+)"))
	return rss_kb, st_ticks
end

local function inspect_global_core_proc(allow_pgrep_fallback)
	local sf_dir = api.TMP_PATH .. "/script_func"
	if fs.access(sf_dir) then
		local iter = fs.dir(sf_dir)
		if iter then
			for fn in iter do
				local raw = fs.readfile(sf_dir .. "/" .. fn)
				if raw and raw ~= "" then
					local pid_s, rec_st, cmd_s = raw:match("^(%d+)\n([^\n]*)\n(.*)$")
					if pid_s and cmd_s and cmd_s:find("default", 1, true) and cmd_s:find("global", 1, true) and not cmd_s:find("chinadns_ng", 1, true) then
						local rss_kb, proc_st = read_proc_rss_and_start(pid_s)
						if proc_st ~= nil and (rec_st == "" or proc_st == "" or rec_st == proc_st) then
							local inst = pid_s .. ":" .. (proc_st ~= "" and proc_st or rec_st)
							return tonumber(pid_s), inst, rss_kb
						end
					end
				end
			end
		end
	end
	if allow_pgrep_fallback then
		local p_out = api.trim(luci.sys.exec(string.format(
			"busybox pgrep -af '%s/bin/' 2>/dev/null | grep 'default' | grep 'global' | grep -v 'chinadns_ng' | head -n 1",
			api.TMP_PATH
		)) or "")
		local pid_s = p_out:match("^(%d+)")
		if pid_s then
			local rss_kb, proc_st = read_proc_rss_and_start(pid_s)
			if proc_st ~= nil then
				return tonumber(pid_s), pid_s .. ":" .. proc_st, rss_kb
			end
		end
	end
	return nil, nil, nil
end

local function fast_clash_connections_summary()
	local api_port = tonumber(api.get_cache_var("CLASH_API_PORT") or "")
	if not api_port or api_port <= 0 or not nixio or not nixio.socket then
		return nil
	end
	local ok, res = pcall(function()
		local sock = nixio.socket("inet", "stream")
		if not sock then return nil end
		sock:setblocking(false)
		sock:connect("127.0.0.1", api_port)
		local pr = nixio.poll({ { fd = sock, events = nixio.poll_flags("out", "err", "hup") } }, 220)
		if not pr or pr <= 0 then
			sock:close()
			return nil
		end
		local serr = sock:getsockopt("socket", "error")
		if serr and serr ~= 0 then
			sock:close()
			return nil
		end
		local secret_file = api.TMP_PATH .. "/clash_api.secret"
		local secret = fs.access(secret_file) and api.trim(fs.readfile(secret_file) or "") or ""
		local req = "GET /connections HTTP/1.0\r\nHost: 127.0.0.1\r\nConnection: close\r\n"
		if secret ~= "" then
			req = req .. "Authorization: Bearer " .. secret .. "\r\n"
		end
		req = req .. "\r\n"
		sock:setblocking(true)
		sock:setopt("socket", "rcvtimeo", 1)
		sock:setopt("socket", "sndtimeo", 1)
		sock:write(req)
		local chunks, total_len = {}, 0
		while total_len < 2097152 do
			local buf = sock:read(32768)
			if not buf or #buf == 0 then break end
			chunks[#chunks + 1] = buf
			total_len = total_len + #buf
		end
		sock:close()
		if #chunks == 0 then return nil end
		local raw_resp = table.concat(chunks)
		local hdr, body = raw_resp:match("^(.-)\r?\n\r?\n(.*)$")
		if not hdr or not hdr:find("200", 1, true) or not body or body == "" then
			return nil
		end
		local j = jsonParse(body)
		if type(j) ~= "table" then return nil end
		return {
			up_total = tonumber(j.uploadTotal) or 0,
			down_total = tonumber(j.downloadTotal) or 0,
			active_conns = (type(j.connections) == "table") and #j.connections or 0,
		}
	end)
	if ok and type(res) == "table" then
		return res
	end
	return nil
end

local function collect_sub_quota_capsules()
	local has_group_nodes = {}
	uci_foreach("nodes", function(nd)
		local g = api.trim(tostring(nd.group or "")):lower()
		if g ~= "" and g ~= "default" and not tostring(nd.protocol or ""):find("^_") then
			has_group_nodes[g] = true
		end
	end)
	if not next(has_group_nodes) then return nil end

	local now_ts = os.time() or 0
	local items = {}
	uci_foreach("subscribe_list", function(s)
		local rmk = api.trim(tostring(s.remark or s[".name"] or ""))
		if rmk == "" or not has_group_nodes[rmk:lower()] then return end
		local used_pct = tonumber(s.used_pct or "")
		local rem_tr = api.trim(tostring(s.rem_traffic or ""))
		local tot_tr = api.trim(tostring(s.total_traffic or ""))
		local exp_date = api.trim(tostring(s.expired_date or ""))
		local exp_ts = tonumber(s.expire_ts or "")
		local days_left = (exp_ts and exp_ts > 0 and now_ts > 0) and math.floor((exp_ts - now_ts) / 86400) or nil
		local portal = ""
		if type(s.homepage_url) == "string" and s.homepage_url:lower():match("^https?://") then
			portal = s.homepage_url
		elseif type(s.web_page_url) == "string" and s.web_page_url:lower():match("^https?://") then
			portal = s.web_page_url
		end
		if used_pct ~= nil or rem_tr ~= "" or exp_date ~= "" or portal ~= "" then
			items[#items + 1] = {
				id = s[".name"],
				remark = rmk,
				used_pct = used_pct,
				rem_traffic = rem_tr,
				total_traffic = tot_tr,
				expired_date = exp_date,
				days_left = days_left,
				portal_url = portal,
			}
		end
	end)
	if #items == 0 then return nil end
	return items
end

local function collect_sub_quota_alerts()
	local has_group_nodes = {}
	uci_foreach("nodes", function(nd)
		local g = api.trim(tostring(nd.group or "")):lower()
		if g ~= "" and g ~= "default" and not tostring(nd.protocol or ""):find("^_") then
			has_group_nodes[g] = true
		end
	end)
	if not next(has_group_nodes) then return nil end

	local now_ts = os.time() or 0
	local alerts = {}
	uci_foreach("subscribe_list", function(s)
		local rmk = api.trim(tostring(s.remark or s[".name"] or ""))
		if rmk == "" or not has_group_nodes[rmk:lower()] then return end

		local exp_ts = tonumber(s.expire_ts or "")
		local days_left = (exp_ts and exp_ts > 0 and now_ts > 0) and math.floor((exp_ts - now_ts) / 86400) or nil
		local used_pct = tonumber(s.used_pct or "")
		local rem_tr = api.trim(tostring(s.rem_traffic or ""))
		local rem_zero = (rem_tr ~= "" and rem_tr ~= "∞" and rem_tr:match("^0+%.?0*%s*[BKMGT]?i?[B]?$") ~= nil)

		local is_expired = (days_left ~= nil and days_left < 0)
		local is_expiring = (days_left ~= nil and days_left >= 0 and days_left < 7)
		local is_exhausted = (used_pct ~= nil and used_pct >= 100) or rem_zero
		local is_low_quota = (not is_exhausted) and (used_pct ~= nil and used_pct >= 90)

		if is_expired or is_expiring or is_exhausted or is_low_quota then
			local level = (is_expired or is_exhausted) and "danger" or "warn"
			local rem_pct = (used_pct ~= nil) and math.max(0, math.floor((100 - used_pct) * 10 + 0.5) / 10) or nil
			alerts[#alerts + 1] = {
				id = s[".name"],
				remark = rmk,
				level = level,
				expired = is_expired or nil,
				expiring = is_expiring or nil,
				days_left = days_left,
				expired_date = s.expired_date or "",
				exhausted = is_exhausted or nil,
				low_quota = is_low_quota or nil,
				rem_pct = rem_pct,
				rem_traffic = rem_tr,
				sig = table.concat({
					s[".name"] or rmk,
					level,
					is_expired and "exp" or (is_expiring and ("d" .. tostring(days_left)) or "ok"),
					is_exhausted and "exh" or (is_low_quota and "low" or "ok"),
				}, ":"),
			}
		end
	end)
	if #alerts == 0 then return nil end
	table.sort(alerts, function(a, b)
		if a.level ~= b.level then return a.level == "danger" end
		return tostring(a.remark) < tostring(b.remark)
	end)
	return alerts
end

local function index_status()
	local e = {}
	local up_raw = fs.readfile("/proc/uptime") or ""
	e.mono_ts = tonumber(up_raw:match("^([%d%.]+)")) or nil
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
			if fs.access("/sys/module/nft_tproxy") or fs.access("/sys/module/xt_TPROXY") then
				has_tproxy = "1"
			else
				local mods = fs.readfile("/proc/modules") or ""
				if mods:find("nft_tproxy", 1, true) or mods:find("TPROXY", 1, true) then
					has_tproxy = "1"
				else
					local urel = api.trim(fs.readfile("/proc/sys/kernel/osrelease") or "")
					local builtin = (urel ~= "") and (fs.readfile("/lib/modules/" .. urel .. "/modules.builtin") or "") or ""
					if builtin:find("nft_tproxy", 1, true) or builtin:find("xt_TPROXY", 1, true) then
						has_tproxy = "1"
					else
						has_tproxy = (luci.sys.call("nft list chain inet kwall KWL_MANGLE >/dev/null 2>&1") == 0) and "1" or "0"
					end
				end
			end
			api.set_cache_var("HAS_TPROXY", has_tproxy)
		end
		local core_pid, core_inst, core_rss = inspect_global_core_proc(true)
		if core_pid then
			e["tcp_status"] = true
			if has_tproxy == "1" then
				e["udp_status"] = true
			end
			e.core_pid = core_pid
			e.core_instance = core_inst
			e.core_rss_kb = core_rss
		else
			e["tcp_status"] = luci.sys.call("busybox pgrep -af '%s/bin/' 2>/dev/null | grep 'default' | grep -q 'global'" % api.TMP_PATH) == 0
			if has_tproxy == "1" then
				e["udp_status"] = e["tcp_status"]
			end
		end
	end

	local mo_cur = api.read_mode_override and api.read_mode_override() or nil
	local is_direct_override = (mo_cur and mo_cur.active and mo_cur.mode == "direct") and true or false
	e.global_enabled = uci_get("@global[0]", "enabled") == "1"
	if e.global_enabled and is_direct_override then
		e["tcp_status"] = true
		e["udp_status"] = true
		e.dns_mode_status = true
		e.service_running = true
	else
		e.service_running = default_acl_on and (e["tcp_status"] == true)
	end
	if e.service_running then
		local csum = fast_clash_connections_summary()
		if csum then
			e.up_total = csum.up_total
			e.down_total = csum.down_total
			e.active_conns = csum.active_conns
		end
		local tun_deg = api.get_cache_var("TUN_DEGRADED") or ""
		if tun_deg ~= "" then
			local c_eng, c_rsn = tun_deg:match("^([^|]+)|(.+)$")
			e.tun_degraded = {
				configured = c_eng or tun_deg,
				reason = c_rsn or "missing_tun",
			}
		end
	end
	if e.global_enabled and _C.detect_neighbor_proxy_conflict then
		e.conflict_alert = _C.detect_neighbor_proxy_conflict()
	end
	e.last_reload = api.get_last_reload_info()
	if type(api.read_logbook) == "function" then
		local lb = api.read_logbook()
		e.logbook_issues = (lb.warn_count or 0) + (lb.error_count or 0)
		e.logbook_errors = lb.error_count or 0
	end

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
	local PROTO_CLEAN_LABELS = {
		vless = "VLESS", vmess = "VMess", trojan = "Trojan",
		shadowsocks = "SS", ss = "SS", hysteria2 = "Hysteria2", hy2 = "Hysteria2",
		tuic = "TUIC", anytls = "AnyTLS",
		wireguard = "WireGuard", warp = "WARP", socks = "SOCKS",
		http = "HTTP", ssh = "SSH", naive = "Naive",
		shadowtls = "ShadowTLS", masque = "MASQUE", _urltest = "URLTest",
	}
	local function get_clean_node_parts(nid)
		if not nid or nid == "" then return "", "" end
		local sec = uci_get(nid)
		if not sec then return tostring(nid), "" end
		local nm = api.trim(tostring(sec.remarks or ""))
		if nm == "" then nm = tostring(nid) end
		local raw_p = api.trim(tostring(sec.protocol or "")):lower()
		if raw_p == "" then
			local raw_t = api.trim(tostring(sec.type or "")):lower()
			if raw_t ~= "sing-box" then
				raw_p = raw_t
			end
		end
		local plbl = PROTO_CLEAN_LABELS[raw_p] or (raw_p ~= "" and (#raw_p <= 5 and raw_p:upper() or (raw_p:sub(1, 1):upper() .. raw_p:sub(2))) or "")
		return nm, plbl
	end
	local function lookup_fresh_node_rtt(nid)
		if not nid or nid == "" or nid:find("^_") then return nil end
		local rmap = api.read_smart_rtt_map and api.read_smart_rtt_map("socks_failover") or nil
		local rec = rmap and rmap[nid]
		if rec and rec.stage ~= "fail" and tonumber(rec.rtt) and tonumber(rec.rtt) > 0 then
			return math.floor(tonumber(rec.rtt) + 0.5)
		end
		return nil
	end

	if e.global_enabled and is_direct_override then
		e.is_shunt = false
		e.is_simple_shunt = false
		e.is_failover = false
		e.effective_node_id = "direct_override"
		e.outbound_prefix = ""
		e.outbound_name = i18n.translate("Global Direct")
		e.outbound_proto = "DIRECT"
		e.outbound_rtt = nil
		e.node_label = "⚡ " .. i18n.translate("Global Direct")
	elseif run_node == "socks_failover" or (e.failover_active and api.get_cache_var("FAILOVER_TARGET") == "global") then
		e.is_failover = true
		local fo_act = api.get_cache_var("socks_failover") or api.get_cache_var("FAILOVER_MAIN_NODE")
		e.effective_node_id = "fo:" .. tostring(fo_act or "")
		local clean_nm, clean_pr = get_clean_node_parts(fo_act)
		local rtt_ms = e.failover_rtt or lookup_fresh_node_rtt(fo_act)
		e.outbound_prefix = i18n.translate("Smart Optimal")
		e.outbound_name = clean_nm ~= "" and clean_nm or (fo_act or "")
		e.outbound_proto = clean_pr
		e.outbound_rtt = rtt_ms
		local rtt_suffix = rtt_ms and (" (" .. rtt_ms .. "ms)") or ""
		e.node_label = e.outbound_prefix .. " → " .. e.outbound_name .. rtt_suffix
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
				eff_def = require("luci.kwall.util_simple_shunt").get_effective_default_node(nsec)
			end
			e.effective_node_id = "shunt:" .. tostring(run_node) .. ":" .. tostring(eff_def or "")
			local sub_label, sub_proto, sub_rtt = "", "", nil
			if eff_def == "_direct" then
				sub_label = i18n.translate("Direct Connection")
			elseif eff_def == "_blackhole" then
				sub_label = i18n.translate("Blackhole (Block)")
			elseif eff_def and eff_def ~= "" then
				sub_label, sub_proto = get_clean_node_parts(eff_def)
				sub_rtt = e.failover_rtt or lookup_fresh_node_rtt(eff_def)
			end
			e.outbound_prefix = s_title
			e.outbound_name = sub_label
			e.outbound_proto = sub_proto
			e.outbound_rtt = sub_rtt
			e.node_label = s_title .. (sub_label ~= "" and (" → " .. sub_label) or "")
		elseif nsec then
			e.effective_node_id = tostring(run_node)
			local clean_nm, clean_pr = get_clean_node_parts(run_node)
			e.outbound_prefix = ""
			e.outbound_name = clean_nm
			e.outbound_proto = clean_pr
			e.outbound_rtt = lookup_fresh_node_rtt(run_node)
			e.node_label = clean_nm ~= "" and clean_nm or run_node
		else
			e.effective_node_id = tostring(run_node)
		end
	else
		e.effective_node_id = ""
	end

	local is_rh = api.is_returnhome_mode()
	e.is_returnhome = is_rh
	if run_node ~= "" then
		if e.is_shunt then
			e.mode_badge = is_rh and i18n.translate("Return-to-China Scenario") or ""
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
	e.sub_quota_alerts = collect_sub_quota_alerts()
	e.sub_quotas = collect_sub_quota_capsules()
	e.warp_clean_exit = (uci_get("@global[0]", "warp_clean_exit") == "1")
		and api.is_singbox_extended()
		and ((api.get_singbox_tags() or ""):find("with_wireguard", 1, true) ~= nil)
	e.override_bypassed = fs.access(api.TMP_PATH .. "/json_override_bypassed") or false
	local deg_rs_path = "/tmp/etc/kwall_tmp/degraded_rulesets.json"
	if e.service_running and fs.access(deg_rs_path) then
		local ok_dg, dg_obj = pcall(jsonParse, fs.readfile(deg_rs_path) or "")
		if ok_dg and type(dg_obj) == "table" and type(dg_obj.items) == "table" and #dg_obj.items > 0 then
			e.degraded_rulesets = dg_obj
		end
	end
	if e.service_running and not is_direct_override and api.evaluate_active_path_health then
		e.path_health = api.evaluate_active_path_health()
	end
	if api.read_mode_override then
		local mo = api.read_mode_override()
		e.mode_override = mo
		if mo and mo.active then
			e.active_mode_key = mo.mode
			if mo.mode == "global" then
				e.mode_badge = "⚡ " .. i18n.translate("Global Proxy") .. " (" .. i18n.translate("Temp") .. ")"
			elseif mo.mode == "direct" then
				e.mode_badge = "⚡ " .. i18n.translate("Global Direct") .. " (" .. i18n.translate("Temp") .. ")"
			elseif mo.mode == "gfwlist" then
				e.mode_badge = "⚡ " .. i18n.translate("GFW List Only") .. " (" .. i18n.translate("Temp") .. ")"
			elseif mo.mode == "chnroute" then
				e.mode_badge = "⚡ " .. i18n.translate("Bypass Mainland China") .. " (" .. i18n.translate("Temp") .. ")"
			end
		else
			if e.is_shunt then
				e.active_mode_key = "shunt"
				if not e.mode_badge or e.mode_badge == "" then
					e.mode_badge = i18n.translate("Rule Shunt")
				end
			else
				local chn_m = uci_get("@global[0]", "chn_list") or (is_rh and "proxy" or "direct")
				local tcp_m = uci_get("@global[0]", "tcp_proxy_mode") or (is_rh and "disable" or "proxy")
				if chn_m == "0" and tcp_m == "disable" then e.active_mode_key = "gfwlist"
				elseif chn_m == "0" and tcp_m ~= "disable" then e.active_mode_key = "global"
				else e.active_mode_key = "chnroute" end
			end
		end
	end
	local has_shunt_node = false
	uci_foreach("nodes", function(s)
		if s.protocol == "_shunt" then
			has_shunt_node = true
			return false
		end
	end)
	e.has_shunt_node = has_shunt_node
	if api.check_system_clock_skew then
		e.clock_skew = api.check_system_clock_skew(false)
	end
	if api.read_trace_session then
		e.trace_session = api.read_trace_session()
	end
	http_write_json(e)
end

local function socks_status()
	local e = {}
	local index = http.formvalue("index")
	local id = http.formvalue("id")
	e.index = index
	local valid_id = (type(id) == "string" and id:match("^[%w_%-]+$") ~= nil)
	e.socks_status = valid_id and (luci.sys.call(string.format("busybox pgrep -af '%s/bin/' 2>/dev/null | grep -v -E 'acl/|acl_' | grep -q -E '/%s(\\.json|\\+http\\.json|_http\\.json)'", appname, id)) == 0) or false
	local use_http = valid_id and uci_get(id, "http_port") or 0
	e.use_http = 0
	e.http_status = false
	if valid_id and (tonumber(use_http) or 0) > 0 then
		e.use_http = 1
		e.http_status = luci.sys.call(string.format("busybox pgrep -af '%s/bin/' 2>/dev/null | grep -v -E 'acl/|acl_' | grep -q -E '/%s(\\+http\\.json|_http\\.json)'", appname, id)) == 0
	end
	http_write_json(e)
end

local function _build_connect_probe_spec(probe_type, url, ctx)
	if type(url) ~= "string" or not url:match("^https?://[%w%.%-_~:/%?#@!%$&'%(%)%*%+,;=%%]+$") then
		return nil
	end
	probe_type = tostring(probe_type or "")
	local is_cn_target = (probe_type == "aliyun" or probe_type == "baidu" or probe_type == "china"
		or url:find("alidns.com", 1, true) ~= nil or url:find("aliyun", 1, true) ~= nil or url:find("baidu", 1, true) ~= nil)
	local curl_args = "-A 'Mozilla/5.0' -w '%{http_code}:%{time_pretransfer}:%{time_starttransfer}' " .. util.shellquote(url)
	if ctx.socks_server ~= "" then
		local is_global_proxy = (ctx.chn_list == "0" and ctx.proxy_mode ~= "disable")
		if ctx.is_shunt then
			curl_args = "-x " .. util.shellquote("socks5h://" .. ctx.socks_server) .. " " .. curl_args
		elseif ctx.is_rh then
			if is_global_proxy or is_cn_target then
				curl_args = "-x " .. util.shellquote("socks5h://" .. ctx.socks_server) .. " " .. curl_args
			end
		elseif is_global_proxy or not is_cn_target then
			curl_args = "-x " .. util.shellquote("socks5h://" .. ctx.socks_server) .. " " .. curl_args
		end
	end
	local is_ai_api_probe = (probe_type == "chatgpt" or probe_type == "claude"
		or url:find("api.openai.com", 1, true) ~= nil
		or url:find("api.anthropic.com", 1, true) ~= nil)
	local is_light_get_probe = is_ai_api_probe
		or url:find("dns.alidns.com/resolve", 1, true) ~= nil
		or url:find("/generate_204", 1, true) ~= nil
	local body_tmp = is_ai_api_probe and ("/tmp/kwl_probe_" .. api.gen_random_char(6)) or "/dev/null"
	local method_flag = is_light_get_probe and "" or "-I "
	return {
		probe_type = probe_type,
		curl_args = curl_args,
		is_ai_api_probe = is_ai_api_probe,
		body_tmp = body_tmp,
		method_flag = method_flag,
	}
end

local function _parse_connect_probe_output(spec, raw_out)
	local e = { use_time = "" }
	local body_snip = ""
	if spec.body_tmp ~= "/dev/null" then
		local f = io.open(spec.body_tmp, "rb")
		if f then
			body_snip = (f:read(2048) or ""):lower()
			f:close()
		end
		os.remove(spec.body_tmp)
	end
	local code, pretransfer, starttransfer = tostring(raw_out or ""):match("^%s*(%d+):([%d%.]+):([%d%.]+)%s*$")
	code, pretransfer, starttransfer = tonumber(code), tonumber(pretransfer), tonumber(starttransfer)
	if code and code > 0 then e.http_code = code end
	if code and code >= 200 and code < 600 and pretransfer and pretransfer >= 0 and starttransfer and starttransfer > 0 and starttransfer >= pretransfer then
		e.use_time = string.format("%.2f", (starttransfer - pretransfer) * 1000)
		e.handshake_time = string.format("%.2f", pretransfer * 1000)
		e.ping_type = "curl"
		if spec.is_ai_api_probe and code == 403 then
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
	return e
end

local function _read_connect_probe_ctx()
	local is_rh = api.is_returnhome_mode()
	local mo_conn = api.read_mode_override and api.read_mode_override() or nil
	local default_acl_on = (not (mo_conn and mo_conn.active and mo_conn.mode == "direct")) and (api.get_cache_var("ENABLED_DEFAULT_ACL") == "1")
	local chn_list = uci_get("@global[0]", "chn_list") or (is_rh and "proxy" or "direct")
	local proxy_mode = uci_get("@global[0]", "tcp_proxy_mode") or (is_rh and "disable" or "proxy")
	if mo_conn and mo_conn.active then
		if mo_conn.mode == "global" then
			chn_list, proxy_mode = "0", "proxy"
		elseif mo_conn.mode == "chnroute" then
			chn_list, proxy_mode = "direct", "proxy"
		elseif mo_conn.mode == "gfwlist" or mo_conn.mode == "direct" then
			chn_list, proxy_mode = "0", "disable"
		end
	end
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
	return {
		is_rh = is_rh,
		chn_list = chn_list,
		proxy_mode = proxy_mode,
		is_shunt = is_shunt,
		socks_server = socks_server,
	}
end

local function connect_status()
	if http.formvalue("batch") == "1" then
		local raw_targets = http.formvalue("targets") or ""
		local list = jsonParse(raw_targets)
		if type(list) ~= "table" or #list == 0 then
			http_write_json({ batch = true, results = {} })
			return
		end
		local now_ts = os.time() or 0
		local dir_it = fs.dir("/tmp")
		if dir_it then
			for fn in dir_it do
				if fn:find("^%.kwl_bp_") or fn:find("^kwl_probe_") then
					local mt = fs.stat("/tmp/" .. fn, "mtime") or 0
					if mt > 0 and (now_ts - mt) > 120 then pcall(os.remove, "/tmp/" .. fn) end
				end
			end
		end
		local ctx = _read_connect_probe_ctx()
		local specs, out_files, sh_parts = {}, {}, {}
		local batch_id = api.gen_random_char(6)
		for idx = 1, math.min(#list, 8) do
			local item = list[idx]
			if type(item) == "table" and type(item.type) == "string" and item.type:match("^[%w_%-]+$") then
				local sp = _build_connect_probe_spec(item.type, item.url, ctx)
				if sp then
					local out_f = string.format("/tmp/.kwl_bp_%s_%d", batch_id, idx)
					specs[#specs + 1] = sp
					out_files[#out_files + 1] = out_f
					sh_parts[#sh_parts + 1] = string.format(
						'(r=$(/usr/bin/curl --connect-timeout 3 --max-time 5 -o %s %s-sk %s); [ $? -eq 0 ] && printf "%%s" "$r" > %s) &',
						util.shellquote(sp.body_tmp), sp.method_flag, sp.curl_args, util.shellquote(out_f)
					)
				end
			end
		end
		local results = {}
		if #sh_parts > 0 then
			sh_parts[#sh_parts + 1] = "wait"
			luci.sys.call(table.concat(sh_parts, " "))
			for i, sp in ipairs(specs) do
				local raw_out = fs.readfile(out_files[i]) or ""
				os.remove(out_files[i])
				results[sp.probe_type] = _parse_connect_probe_output(sp, raw_out)
			end
		end
		http_write_json({ batch = true, results = results })
		return
	end

	local ctx = _read_connect_probe_ctx()
	local sp = _build_connect_probe_spec(http.formvalue("type") or "", http.formvalue("url") or "", ctx)
	if not sp then
		http_write_json({ use_time = "" })
		return
	end
	local cmd = string.format(
		'curl_result=$(/usr/bin/curl --connect-timeout 3 --max-time 5 -o %s %s-sk %s); [ $? -eq 0 ] && printf "%%s" "$curl_result"',
		util.shellquote(sp.body_tmp), sp.method_flag, sp.curl_args
	)
	local result = luci.sys.exec(cmd)
	http_write_json(_parse_connect_probe_output(sp, result))
end

local _has_tcping_cached = nil
local function has_tcping_bin()
	if _has_tcping_cached == nil then
		_has_tcping_cached = (fs.access("/usr/bin/tcping") or fs.access("/bin/tcping") or api.is_finded("tcping")) and true or false
	end
	return _has_tcping_cached
end

-- [ping_node moved below try_live_clash_node_delay]

local function try_live_clash_node_delay(id)
	if not id or id == "" then return nil end
	if uci_get("@global[0]", "enabled") ~= "1" or api.get_cache_var("ENABLED_DEFAULT_ACL") ~= "1" then
		return nil
	end
	local api_port = api.get_cache_var("CLASH_API_PORT")
	if not api_port or api_port == "" then return nil end
	local nsec = uci_get(id)
	if type(nsec) ~= "table" or nsec[".type"] ~= "nodes" then return nil end
	local proto = tostring(nsec.protocol or "")
	if proto == "" or proto:sub(1, 1) == "_" then return nil end
	if nsec.chain_proxy == "1" or nsec.chain_proxy == "2" then return nil end

	local run_cfg = "/tmp/etc/kwall/acl/default/global.json"
	local run_mt = fs.stat(run_cfg, "mtime") or 0
	if run_mt <= 0 then return nil end
	local cfg_mt = math.max(fs.stat("/etc/config/kwall", "mtime") or 0, fs.stat("/tmp/.uci/kwall", "mtime") or 0)
	if cfg_mt > run_mt then
		return nil
	end

	local parsed = jsonParse(fs.readfile(run_cfg) or "")
	if type(parsed) ~= "table" or type(parsed.outbounds) ~= "table" then
		return nil
	end
	local cand_map = {
		["spl-" .. id] = 1,
		["kwl-fo-" .. id] = 2,
		["kwl-live-" .. id] = 3,
		["ut-" .. id] = 4,
		[id] = 5,
	}
	local matched_tag, best_prio = nil, 99
	for _, ob in ipairs(parsed.outbounds) do
		if type(ob) == "table" and type(ob.tag) == "string" and ob.type ~= "selector" and ob.type ~= "urltest" and ob.type ~= "fallback" then
			local base_tag = ob.tag:match("^([^:]+)") or ob.tag
			local p = cand_map[ob.tag] or cand_map[base_tag]
			if p and p < best_prio and (not ob.detour or ob.detour == "direct") then
				matched_tag = ob.tag
				best_prio = p
			end
		end
	end
	if not matched_tag then return nil end

	local probe_u = api.get_probe_url() or "https://www.gstatic.com/generate_204"
	if probe_u:sub(1, 7) == "http://" then
		probe_u = "https://" .. probe_u:sub(8)
	end
	local res, code, err_msg = clash_api_request(
		"GET",
		"/proxies/" .. util.urlencode(matched_tag) .. "/delay?timeout=4500&url=" .. util.urlencode(probe_u),
		nil,
		6
	)
	if code == 200 and type(res) == "table" and tonumber(res.delay) and tonumber(res.delay) > 0 then
		return { ok = true, delay = tonumber(res.delay) }
	elseif code == 502 or code == 503 or code == 504 then
		local rcode, rlbl = api.classify_delay_error(err_msg, 0, code)
		return {
			ok = false,
			timeout = (rcode == "timeout"),
			error_code = rcode,
			error_label = rlbl,
			error_raw = api.trim(tostring(err_msg or "")):sub(1, 160),
		}
	end
	return nil
end


local _curl_h3_supported = nil
local function has_curl_http3()
	if _curl_h3_supported == nil then
		local out = luci.sys.exec("curl --version 2>/dev/null") or ""
		_curl_h3_supported = (out:find("HTTP3", 1, true) ~= nil or out:find("ngtcp2", 1, true) ~= nil or out:find("quiche", 1, true) ~= nil)
	end
	return _curl_h3_supported
end

local function direct_tcp_handshake_ms(host, port_num, timeout_ms)
	timeout_ms = tonumber(timeout_ms) or 2000
	local clean_h = api.is_ipv6(host) and api.get_ipv6_only(host) or host
	if has_tcping_bin() then
		local _, res = api.exec_call_as_direct(string.format(
			"tcping -q -c 1 -i 1 -t 2 -p %d %s 2>&1 | grep -o 'time=[0-9.]*' | head -n1 | cut -d= -f2",
			port_num, util.shellquote(clean_h)
		))
		local ms = tonumber(api.trim(res or ""))
		if ms and ms >= 0 then return math.max(1, math.floor(ms + 0.5)) end
		return nil
	end
	-- Fallback when tcping binary is absent: zero-payload nixio TCP SYN/SYN-ACK handshake under DIRECT_GID (no HTTP probe leakage)
	local lua_probe = [[local ok,nx=pcall(require,"nixio");if not ok or not nx.socket then os.exit(1) end;]]
		.. [[local h,p,tmo=os.getenv("KWL_HOST") or "",os.getenv("KWL_PORT") or "",tonumber(os.getenv("KWL_TMO")) or 2000;]]
		.. [[if h=="" or p=="" then os.exit(1) end;]]
		.. [[local function up() local f=io.open("/proc/uptime","r");if not f then return 0 end;local v=tonumber((f:read("*l") or ""):match("^([0-9.]+)")) or 0;f:close();return v end;]]
		.. [[local ai=nx.getaddrinfo(h,nil,p);if not ai or not ai[1] then os.exit(1) end;]]
		.. [[local a=ai[1];local s=nx.socket(a.family,"stream");if not s then os.exit(1) end;s:setblocking(false);]]
		.. [[local t0=up();s:connect(a.address,tonumber(p));]]
		.. [[local r=nx.poll({{fd=s,events=nx.poll_flags("out","err","hup")}},tmo);]]
		.. [[local err=s:getsockopt("socket","error");local t1=up();s:close();]]
		.. [[if r and r>0 and (err==0 or err==nil) then print(math.max(1,math.floor((t1-t0)*1000+0.5)));os.exit(0) end;os.exit(1)]]
	local _, out = api.exec_call_as_direct(string.format(
		"KWL_HOST=%s KWL_PORT=%d KWL_TMO=%d lua -e %s 2>/dev/null",
		util.shellquote(clean_h), port_num, timeout_ms, util.shellquote(lua_probe)
	))
	local ms = tonumber(api.trim(out or ""))
	if ms and ms > 0 then
		return math.max(1, math.floor(ms + 0.5))
	end
	return nil
end

local function direct_icmp_ms(host)
	local clean_h = api.is_ipv6(host) and api.get_ipv6_only(host) or host
	local pflag = api.is_ipv6(host) and "-6 " or ""
	local _, res = api.exec_call_as_direct(string.format(
		"ping %s-c 1 -W 1 %s 2>&1 | grep -o 'time=[0-9.]*' | head -n1 | cut -d= -f2",
		pflag, util.shellquote(clean_h)
	))
	local ms = tonumber(res)
	if ms and ms >= 0 then return math.max(1, math.floor(ms + 0.5)) end
	return nil
end

local function first_nonempty_item(v)
	if type(v) == "table" then
		for _, x in ipairs(v) do
			x = api.trim(tostring(x or ""))
			if x ~= "" then return x end
		end
		return ""
	end
	return api.trim(tostring(v or ""))
end

local function ping_node()
	local index = http.formvalue("index")
	local id = api.trim(http.formvalue("id") or "")
	local address = api.trim(http.formvalue("address") or "")
	local port = api.trim(http.formvalue("port") or "")
	local ptype = api.trim(http.formvalue("type") or "icmp")
	local e = { index = index }

	local nsec = (id ~= "") and uci_get(id) or nil
	if type(nsec) == "table" and nsec[".type"] == "nodes" then
		if address == "" then address = api.trim(nsec.address or "") end
		if port == "" then
			local raw_p = nsec.port or nsec.hysteria2_hop or ""
			port = tostring(raw_p):match("^(%d+)") or ""
		end
	end

	if address == "" and not nsec then
		http_write_json(e)
		return
	end

	if ptype == "icmp" then
		if address ~= "" then
			local ms = direct_icmp_ms(address)
			e.ping = ms and tostring(ms) or ""
			e.probe_mode = "ICMP"
			if id ~= "" then
				api.record_detect_cache(id, { icmp = ms or -1, ts = os.time() or 0 })
			end
		end
		http_write_json(e)
		return
	end

	-- Protocol-Aware 4-Tier Handshake Probe for ptype == "tcping"
	local port_num = tonumber(port)
	local proto = nsec and tostring(nsec.protocol or ""):lower() or ""
	local ntype = nsec and tostring(nsec.type or ""):lower() or ""
	local trans = nsec and tostring(nsec.transport or ""):lower() or ""
	local tls_on = nsec and (nsec.tls == "1" or proto == "trojan" or proto == "anytls" or proto == "https" or proto == "naive") or false
	local is_reality = nsec and (nsec.reality == "1") or false
	local is_udp_only = (proto == "hysteria2" or ntype == "hysteria2"
		or proto == "tuic" or proto == "wireguard" or proto == "warp" or proto == "masque")

	-- Tier 1: If node is actively loaded in running Sing-Box core, reuse Clash API /delay for 100% native protocol probe
	if id ~= "" and nsec then
		local live_res = try_live_clash_node_delay(id)
		if live_res then
			if live_res.ok and live_res.delay and live_res.delay > 0 then
				e.ping = tostring(live_res.delay)
				e.probe_mode = is_udp_only and "QUIC" or "CORE"
				api.record_detect_cache(id, { ping = live_res.delay, mode = e.probe_mode, ok = true, ts = os.time() or 0 })
				http_write_json(e)
				return
			elseif is_udp_only then
				e.ping = ""
				e.probe_mode = "QUIC"
				e.error_label = live_res.error_label
				api.record_detect_cache(id, { ping = -1, mode = "QUIC", ok = false, err = live_res.error_label or "", ts = os.time() or 0 })
				http_write_json(e)
				return
			end
		end
	end

	-- Tier 2: Pure UDP / QUIC protocols when core is stopped or node not loaded — NEVER run false-red raw TCP tcping!
	if is_udp_only then
		local sni = nsec and api.trim(nsec.tls_serverName or "") or ""
		if sni == "" then sni = address end
		if address ~= "" and port_num and (proto == "hysteria2" or ntype == "hysteria2" or proto == "tuic" or proto == "masque") and has_curl_http3() then
			local is_ip4 = api.datatypes.ip4addr(address)
			local target_h = (is_ip4 and sni ~= "" and sni ~= address) and sni or (api.is_ipv6(address) and ("[" .. api.get_ipv6_only(address) .. "]") or address)
			local res_arg = (is_ip4 and sni ~= "" and sni ~= address) and ("--resolve " .. util.shellquote(sni .. ":" .. tostring(port_num) .. ":" .. address) .. " ") or ""
			local cmd = string.format(
				"curl --noproxy '*' --http3-only -ksI --connect-timeout 2 -m 3 -o /dev/null %s-w '%%{time_appconnect}:%%{time_connect}' %s 2>/dev/null",
				res_arg, util.shellquote("https://" .. target_h .. ":" .. tostring(port_num) .. "/")
			)
			local _, out = api.exec_call_as_direct(cmd)
			local app_s, con_s = tostring(out or ""):match("^([0-9.]+):([0-9.]+)")
			local best_s = (tonumber(app_s) and tonumber(app_s) > 0 and tonumber(app_s)) or (tonumber(con_s) and tonumber(con_s) > 0 and tonumber(con_s)) or nil
			if best_s then
				local ms = math.max(1, math.floor(best_s * 1000 + 0.5))
				e.ping = tostring(ms)
				e.probe_mode = "QUIC"
				if id ~= "" then api.record_detect_cache(id, { ping = ms, mode = "QUIC", ok = true, ts = os.time() or 0 }) end
				http_write_json(e)
				return
			end
		end
		if address ~= "" then
			local icmp_ms = direct_icmp_ms(address)
			if icmp_ms then
				e.ping = tostring(icmp_ms)
				e.probe_mode = "UDP"
				if id ~= "" then api.record_detect_cache(id, { ping = icmp_ms, mode = "UDP", ok = true, ts = os.time() or 0 }) end
				http_write_json(e)
				return
			end
		end
		-- ICMP blocked on UDP-only VPS: signal UDP protocol hint instead of false TCP timeout
		e.ping = ""
		e.probe_mode = "UDP"
		e.udp_only = true
		if id ~= "" then api.record_detect_cache(id, { ping = -2, mode = "UDP", udp_only = true, ok = true, ts = os.time() or 0 }) end
		http_write_json(e)
		return
	end

	if address == "" or not port_num then
		http_write_json(e)
		return
	end

	-- Tier 3: Modern L7 WebSocket / HTTPUpgrade / XHTTP / HTTP CDN & TLS Handshake Prober
	local function gen_ws_nonce_b64()
		local raw = nil
		local uf = io.open("/dev/urandom", "rb")
		if uf then
			raw = uf:read(16)
			uf:close()
		end
		if not raw or #raw ~= 16 then
			local t = {}
			for i = 1, 16 do t[i] = string.char(math.random(0, 255)) end
			raw = table.concat(t)
		end
		return api.base64Encode(raw) or "dGhlIHNhbXBsZSBub25jZQ=="
	end

	local function strip_ws_early_data_query(raw_p)
		local p = api.trim(tostring(raw_p or ""))
		if p == "" then return "/" end
		if p:sub(1, 1) ~= "/" then p = "/" .. p end
		local base, q = p:match("^(.-)%?(.*)$")
		if not base then return p end
		local kept = {}
		for part in (q or ""):gmatch("[^&]+") do
			local k = part:match("^([^=]+)")
			if k ~= "ed" and k ~= "eh" then
				kept[#kept + 1] = part
			end
		end
		if #kept == 0 then return (base ~= "" and base or "/") end
		return (base ~= "" and base or "/") .. "?" .. table.concat(kept, "&")
	end

	local function is_cdn_dead_origin_code(c)
		return c == 502 or c == 503 or c == 504 or (c >= 520 and c <= 530)
	end

	local sni = nsec and api.trim(nsec.tls_serverName or "") or ""
	local l7_host = ""
	if nsec then
		if trans == "ws" then
			l7_host = api.trim(nsec.ws_host or "")
		elseif trans == "httpupgrade" then
			l7_host = api.trim(nsec.httpupgrade_host or nsec.ws_host or "")
		elseif trans == "xhttp" then
			l7_host = api.trim(nsec.xhttp_host or "")
		elseif trans == "http" then
			l7_host = first_nonempty_item(nsec.http_host)
		end
	end
	local probe_host = (sni ~= "" and sni) or (l7_host ~= "" and l7_host) or address
	local is_ip4 = api.datatypes.ip4addr(address)

	if (trans == "ws" or trans == "httpupgrade") and not is_reality then
		local scheme = tls_on and "https" or "http"
		local raw_wsp = (trans == "httpupgrade")
			and (nsec and (nsec.httpupgrade_path or nsec.ws_path) or "/")
			or (nsec and (nsec.ws_path or nsec.httpupgrade_path) or "/")
		local ws_path = (trans == "ws") and strip_ws_early_data_query(raw_wsp) or (api.trim(raw_wsp or "/"))
		if ws_path == "" or ws_path:sub(1, 1) ~= "/" then ws_path = "/" .. ws_path end
		local target_h = (is_ip4 and probe_host ~= "" and probe_host ~= address and not probe_host:find(":")) and probe_host
			or (api.is_ipv6(address) and ("[" .. api.get_ipv6_only(address) .. "]") or address)
		local res_arg = (is_ip4 and target_h ~= address) and ("--resolve " .. util.shellquote(target_h .. ":" .. tostring(port_num) .. ":" .. address) .. " ") or ""
		local host_hdr = (l7_host ~= "" and l7_host ~= target_h and not l7_host:find("[\r\n]"))
			and ("-H " .. util.shellquote("Host: " .. l7_host) .. " ") or ""
		local ws_nonce = gen_ws_nonce_b64()
		local cmd = string.format(
			"curl --noproxy '*' --http1.1 -ksN --connect-timeout 2 -m 3 -o /dev/null %s%s"
			.. "-H 'Connection: Upgrade' -H 'Upgrade: websocket' "
			.. "-H %s -H 'Sec-WebSocket-Version: 13' "
			.. "-w '%%{http_code}:%%{time_connect}:%%{time_appconnect}' %s 2>/dev/null",
			res_arg, host_hdr,
			util.shellquote("Sec-WebSocket-Key: " .. ws_nonce),
			util.shellquote(scheme .. "://" .. target_h .. ":" .. tostring(port_num) .. ws_path)
		)
		local _, out = api.exec_call_as_direct(cmd)
		local hcode, t_con, t_app = tostring(out or ""):match("^(%d+):([0-9.]+):([0-9.]+)")
		local code_n = tonumber(hcode or "0") or 0
		if is_cdn_dead_origin_code(code_n) then
			e.ping = ""
			e.probe_mode = "WS"
			e.cdn_error = tostring(code_n)
			if id ~= "" then api.record_detect_cache(id, { ping = -1, mode = "WS", ok = false, err = "HTTP " .. tostring(code_n), ts = os.time() or 0 }) end
			http_write_json(e)
			return
		elseif code_n > 0 then
			local chosen = (tls_on and tonumber(t_app) and tonumber(t_app) > 0 and tonumber(t_app)) or tonumber(t_con) or 0
			if chosen > 0 then
				local ms = math.max(1, math.floor(chosen * 1000 + 0.5))
				e.ping = tostring(ms)
				e.http_code = code_n
				e.ws_upgraded = (code_n == 101)
				e.probe_mode = (code_n == 101) and "WS" or (tls_on and "TLS" or "TCP")
				if id ~= "" then api.record_detect_cache(id, { ping = ms, mode = e.probe_mode, http_code = code_n, ok = true, ts = os.time() or 0 }) end
				http_write_json(e)
				return
			end
		end
	elseif (tls_on or trans == "xhttp" or trans == "http") and not is_reality then
		local scheme = tls_on and "https" or "http"
		local req_p = "/"
		if nsec then
			if trans == "xhttp" and api.trim(nsec.xhttp_path or "") ~= "" then
				req_p = api.trim(nsec.xhttp_path)
			elseif trans == "http" and api.trim(nsec.http_path or "") ~= "" then
				req_p = api.trim(nsec.http_path)
			end
		end
		if req_p == "" or req_p:sub(1, 1) ~= "/" then req_p = "/" .. req_p end
		local target_h = (is_ip4 and probe_host ~= "" and probe_host ~= address and not probe_host:find(":")) and probe_host
			or (api.is_ipv6(address) and ("[" .. api.get_ipv6_only(address) .. "]") or address)
		local res_arg = (is_ip4 and target_h ~= address) and ("--resolve " .. util.shellquote(target_h .. ":" .. tostring(port_num) .. ":" .. address) .. " ") or ""
		local host_hdr = (l7_host ~= "" and l7_host ~= target_h and not l7_host:find("[\r\n]"))
			and ("-H " .. util.shellquote("Host: " .. l7_host) .. " ") or ""
		local cmd = string.format(
			"curl --noproxy '*' -ksI --connect-timeout 2 -m 3 -o /dev/null %s%s-w '%%{http_code}:%%{time_appconnect}:%%{time_connect}' %s 2>/dev/null",
			res_arg, host_hdr, util.shellquote(scheme .. "://" .. target_h .. ":" .. tostring(port_num) .. req_p)
		)
		local _, out = api.exec_call_as_direct(cmd)
		local hcode, t_app, t_con = tostring(out or ""):match("^(%d+):([0-9.]+):([0-9.]+)")
		local code_n = tonumber(hcode or "0") or 0
		if is_cdn_dead_origin_code(code_n) then
			e.ping = ""
			e.probe_mode = (trans == "xhttp") and "XHTTP" or (tls_on and "TLS" or "HTTP")
			e.cdn_error = tostring(code_n)
			if id ~= "" then api.record_detect_cache(id, { ping = -1, mode = e.probe_mode, ok = false, err = "HTTP " .. tostring(code_n), ts = os.time() or 0 }) end
			http_write_json(e)
			return
		end
		local best_n = (tls_on and tonumber(t_app) and tonumber(t_app) > 0 and tonumber(t_app))
			or (not tls_on and code_n > 0 and tonumber(t_con)) or nil
		if best_n and best_n > 0 then
			local ms = math.max(1, math.floor(best_n * 1000 + 0.5))
			e.ping = tostring(ms)
			e.http_code = (code_n > 0) and code_n or nil
			e.probe_mode = (trans == "xhttp" and code_n > 0) and "XHTTP" or (tls_on and "TLS" or "HTTP")
			if id ~= "" then api.record_detect_cache(id, { ping = ms, mode = e.probe_mode, http_code = e.http_code, ok = true, ts = os.time() or 0 }) end
			http_write_json(e)
			return
		end
	end

	-- Tier 4: Reality & Plain TCP Handshake under DIRECT_GID
	local tcp_ms = direct_tcp_handshake_ms(address, port_num, 2000)
	e.ping = tcp_ms and tostring(tcp_ms) or ""
	e.probe_mode = "TCP"
	if id ~= "" then
		api.record_detect_cache(id, { ping = tcp_ms or -1, mode = "TCP", ok = (tcp_ms ~= nil), ts = os.time() or 0 })
	end
	http_write_json(e)
end

local function urltest_node()
	local index = http.formvalue("index")
	local id = http.formvalue("id")
	local e = {}
	e.index = index
	local now_ts = os.time() or 0
	e.tested_at = now_ts
	if id and id ~= "" and uci_get(id, "protocol") == "_shunt" then
		local simple_util = require "luci.kwall.util_simple_shunt"
		if not simple_util.get_bootstrap_proxy_node_id(id) then
			e.no_proxy_node = true
			http_write_json(e)
			return
		end
	end
	local live_res = try_live_clash_node_delay(id)
	if live_res then
		if live_res.ok and live_res.delay then
			e.http_code = 204
			e.use_time = string.format("%.2f", live_res.delay)
			e.unified_delay = true
			pcall(api.record_delay_cache, id, {
				ms = math.floor(tonumber(live_res.delay) + 0.5),
				code = "ok",
				unified = true,
				ts = now_ts,
			})
		else
			e.error_code = live_res.error_code or "timeout"
			e.error_label = live_res.error_label or i18n.translate("Timeout")
			e.error_raw = live_res.error_raw or ""
			pcall(api.record_delay_cache, id, {
				code = e.error_code,
				label = e.error_label,
				raw = e.error_raw,
				ts = now_ts,
			})
		end
		http_write_json(e)
		return
	end
	local result = luci.sys.exec("/usr/share/kwall/test.sh url_test_node " .. util.shellquote(id or "")) or ""
	local code, pretransfer, starttransfer, curl_rc = result:match("^%s*(%d+):([%d%.]+):([%d%.]+):?(%d*)%s*$")
	code, pretransfer, starttransfer, curl_rc = tonumber(code), tonumber(pretransfer), tonumber(starttransfer), tonumber(curl_rc) or 0
	if code and code > 0 then e.http_code = code end
	if code and code >= 200 and code < 600 and pretransfer and pretransfer >= 0 and starttransfer and starttransfer > 0 and starttransfer >= pretransfer then
		-- Keep node test parsing independent from the homepage test.
		local ms_val = (starttransfer - pretransfer) * 1000
		local hs_val = pretransfer * 1000
		e.use_time = string.format("%.2f", ms_val)
		e.handshake_time = string.format("%.2f", hs_val)
		if code < 400 then
			pcall(api.record_delay_cache, id, {
				ms = math.max(1, math.floor(ms_val + 0.5)),
				hs_ms = math.floor(hs_val + 0.5),
				code = "ok",
				ts = now_ts,
			})
		else
			e.error_code = "http_" .. tostring(code)
			e.error_label = "HTTP " .. tostring(code)
			pcall(api.record_delay_cache, id, {
				code = e.error_code,
				label = e.error_label,
				ts = now_ts,
			})
		end
	else
		local rcode, rlbl = api.classify_delay_error("", curl_rc ~= 0 and curl_rc or 28, code)
		e.error_code = rcode
		e.error_label = rlbl
		if curl_rc ~= 0 then
			e.error_raw = "curl exit " .. tostring(curl_rc)
		end
		pcall(api.record_delay_cache, id, {
			code = e.error_code,
			label = e.error_label,
			raw = e.error_raw or "",
			ts = now_ts,
		})
	end
	http_write_json(e)
end

M.flush_menu_cache = flush_menu_cache
M.get_now_use_node = get_now_use_node
M.failover_status = failover_status
M.failover_action = failover_action
M.get_socks_log = get_socks_log
M.clear_log = clear_log
M.log_center_data = log_center_data
M.runtime_config_data = runtime_config_data
M.log_center_toggle = log_center_toggle
M.check_ip = check_ip
M.index_status = index_status
M.socks_status = socks_status
M.connect_status = connect_status
local function dismiss_config_rejected()
	pcall(api.remove, api.TMP_PATH .. "/config_check_rejected")
	http_write_json({ ok = true })
end

local function batch_urltest()
	local ids_raw = http.formvalue("ids") or ""
	local ids = {}
	for id in tostring(ids_raw):gmatch("[^,%s]+") do
		if id ~= "" then ids[#ids + 1] = id end
		if #ids >= 40 then break end
	end
	if #ids == 0 then
		http_write_json({ ok = false, results = {} })
		return
	end
	local res = api.run_batch_urltest(ids, { chunk_size = 20, retry_failed = true })
	http_write_json({ ok = true, results = res or {} })
end

local function udp_test_nodes()
	local ids_raw = http.formvalue("ids") or http.formvalue("id") or ""
	local ids = {}
	for id in tostring(ids_raw):gmatch("[^,%s]+") do
		if id ~= "" then ids[#ids + 1] = id end
		if #ids >= 24 then break end
	end
	if #ids == 0 then
		http_write_json({ ok = false, results = {} })
		return
	end
	local res = api.run_batch_udptest(ids, { chunk_size = 6, timeout_ms = 1500 })
	http_write_json({ ok = true, results = res or {} })
end


local function node_speed_microtest()
	local id = api.trim(http.formvalue("id") or "")
	local provider = api.trim(http.formvalue("provider") or "")
	if id == "" then
		http_write_json({ ok = false, error = i18n.translate("Invalid node ID.") })
		return
	end
	local res = api.run_single_node_speed_microtest(id, provider)
	http_write_json(res or { ok = false })
end

local function node_delay_history()
	local id = api.trim(http.formvalue("id") or "")
	local hours = tonumber(http.formvalue("hours")) or 24
	if id == "" or not id:match("^[%w_%-]+$") then
		http_write_json({ ok = false, message = i18n.translate("Invalid node ID.") })
		return
	end
	local nsec = uci_get(id)
	local remark = (nsec and (api.get_node_remarks(nsec) or nsec.remarks)) or get_node_short_remark(id) or id
	local pmap = nil
	if api.get_cache_var("ENABLED_DEFAULT_ACL") == "1" and api.get_cache_var("CLASH_API_PORT") then
		local pdata = clash_api_request("GET", "/proxies", nil, 1)
		if pdata and type(pdata.proxies) == "table" then pmap = pdata.proxies end
	end
	local rep = api.get_node_delay_history_report(id, pmap, hours)
	rep.remark = remark
	http_write_json(rep)
end

local function trace_session_action()
	local act = api.trim(http.formvalue("act") or "status")
	if act == "status" then
		http_write_json({ ok = true, trace_session = api.read_trace_session() })
		return
	elseif act == "start" then
		local dur = tonumber(http.formvalue("duration")) or 600
		local st = api.start_trace_session(dur)
		local lres = api.apply_runtime_core_loglevel and api.apply_runtime_core_loglevel("debug", true) or { mode = "idle" }
		api.log("排障录制会话：已开启 10 分钟限时 Debug 详细日志录制（Clash API 免重启热调级，仅驻留 /tmp 内存，到期自动恢复默认级别零断流）。")
		http_write_json({ ok = true, trace_session = st, apply_mode = lres.mode })
		return
	elseif act == "stop" then
		local st = api.stop_trace_session()
		local lres = { mode = "idle" }
		if st.was_active then
			lres = api.apply_runtime_core_loglevel and api.apply_runtime_core_loglevel(st.prev_level or "warn", false) or { mode = "idle" }
			api.log("排障录制会话：已手动结束限时 Debug 录制，免重启恢复默认日志级别 (" .. tostring(st.prev_level or "warn") .. ")。")
		end
		http_write_json({ ok = true, trace_session = { active = false }, apply_mode = lres.mode })
		return
	end
	http_write_json_error()
end

local function self_heal_switch()
	local target_id = api.trim(http.formvalue("target_id") or "")
	local target_sec = (target_id ~= "") and uci_get(target_id) or nil
	if not target_sec or target_sec[".type"] ~= "nodes" then
		http_write_json({ ok = false, message = i18n.translate("Target node not found.") })
		return
	end
	pcall(api.remove, api.TMP_PATH .. "/unlock_cache.json")
	pcall(api.remove, api.TMP_PATH .. "/ip_quality_cache.json")
	local rmk = target_sec.remarks or target_id
	local fo_on_now = (api.get_cache_var("FAILOVER_ACTIVE") == "1")
	local cur_cfg_n = uci_get("@global[0]", "node") or ""
	local cur_run_n = api.get_cache_var("ACL_GLOBAL_node") or cur_cfg_n
	local prev_leaf_id = resolve_leaf_active_node(cur_run_n, fo_on_now)
	if (not prev_leaf_id or prev_leaf_id == "") and cur_run_n ~= "" and uci_get(cur_run_n, "protocol") == "_shunt" then
		prev_leaf_id = uci_get(cur_run_n, "default_node") or ""
	end
	if prev_leaf_id and prev_leaf_id:find("^_") then prev_leaf_id = "" end
	local prev_rmk = (prev_leaf_id and prev_leaf_id ~= "") and (uci_get(prev_leaf_id, "remarks") or prev_leaf_id) or ""

	-- 1) If Smart Optimal failover daemon is actively guarding global/shunt, hot-switch via socks_node_switch (zero reload!)
	if fo_on_now then
		local cmd = string.format(
			"( . /usr/share/kwall/utils.sh; echolog %s; NO_REC_PROCESS=1 /usr/share/kwall/app.sh socks_node_switch flag=socks_failover new_node=%s manual=1 ) </dev/null >/dev/null 2>&1 &",
			util.shellquote("一键自愈切换：热切至最快可用节点【" .. rmk .. "】"),
			util.shellquote(target_id)
		)
		luci.sys.call(cmd)
		http_write_json({ ok = true, hot = true, failover_managed = true, target_id = target_id, remark = rmk, prev_id = prev_leaf_id or "", prev_remark = prev_rmk })
		return
	end

	-- 2) Try Clash API zero-reload hot selector switch if live selector exists (`kwl-live` or `kwl-spl-def`)
	local cfg_node = uci_get("@global[0]", "node") or ""
	local run_node = api.get_cache_var("ACL_GLOBAL_node") or cfg_node
	local nsec = (run_node ~= "") and uci_get(run_node) or nil
	local is_shunt = (nsec and nsec.protocol == "_shunt")
	local hot_ok = false
	if api.get_cache_var("ENABLED_DEFAULT_ACL") == "1" then
		local pdata = clash_api_request("GET", "/proxies")
		local pmap = pdata and pdata.proxies or nil
		if type(pmap) == "table" then
			local sel_name = is_shunt and "kwl-spl-def" or "kwl-live"
			local cand_tag = is_shunt and ("spl-" .. target_id) or ("kwl-live-" .. target_id)
			local sel_obj = pmap[sel_name]
			if type(sel_obj) == "table" and type(sel_obj.all) == "table" then
				for _, item in ipairs(sel_obj.all) do
					if item == cand_tag or item == target_id or item:sub(1, #cand_tag + 1) == (cand_tag .. ":") then
						local _, code = clash_api_request("PUT", "/proxies/" .. api.UrlEncode(sel_name), { name = item })
						if code == 204 or code == 200 then
							hot_ok = true
						end
						break
					end
				end
			end
		end
	end

	if is_shunt then
		uci_set(run_node, "default_node", target_id)
	else
		uci_set("@global[0]", "node", target_id)
	end
	persist_uci_without_procd_reload()
	if hot_ok then
		if not is_shunt then
			api.set_cache_var("ACL_GLOBAL_node", target_id)
		end
		pcall(api.sync_hot_reload_snapshot_target, is_shunt and "shunt_default" or "global", target_id, "")
	elseif uci_get("@global[0]", "enabled") == "1" then
		trigger_background_service_reload()
	end
	http_write_json({ ok = true, hot = hot_ok, target_id = target_id, remark = rmk, prev_id = prev_leaf_id or "", prev_remark = prev_rmk })
end

M.ping_node = ping_node
M.urltest_node = urltest_node
M.batch_urltest = batch_urltest
M.udp_test_nodes = udp_test_nodes
M.dismiss_config_rejected = dismiss_config_rejected
M.node_speed_microtest = node_speed_microtest
M.node_delay_history = node_delay_history

local function quick_switch_route_mode()
	local target_mode = api.trim(http.formvalue("mode") or ""):lower()
	local persist = (http.formvalue("persist") == "1")
	if target_mode == "" then
		http_write_json({ ok = false, message = "Missing mode" })
		return
	end

	if persist and target_mode ~= "direct" and target_mode ~= "restore" then
		local VALID_PERSIST_MODES = { shunt = true, global = true, gfwlist = true, chnroute = true, returnhome = true }
		if not VALID_PERSIST_MODES[target_mode] then
			http_write_json({ ok = false, message = "Invalid routing mode: " .. tostring(target_mode) })
			return
		end
		-- Persist standard routing preset to UCI cleanly when requested
		pcall(api.set_mode_override, "restore")
		local g_node = uci_get("@global[0]", "node") or ""
		local nsec = (g_node ~= "") and uci_get(g_node) or nil
		if target_mode == "shunt" then
			local shunt_id = nil
			uci_foreach("nodes", function(s)
				if s.protocol == "_shunt" and not shunt_id then shunt_id = s[".name"] end
			end)
			if not shunt_id then
				http_write_json({ ok = false, message = i18n.translate("Simple Shunt node is not configured.") })
				return
			end
			uci_set("@global[0]", "node", shunt_id)
		else
			if nsec and nsec.protocol == "_shunt" then
				local leaf = api.resolve_primary_leaf_proxy_node(g_node)
				if leaf == "" then
					http_write_json({ ok = false, message = i18n.translate("No usable proxy node available.") })
					return
				end
				uci_set("@global[0]", "node", leaf)
			end
			if target_mode == "global" then
				uci_set("@global[0]", "chn_list", "0")
				uci_set("@global[0]", "use_gfw_list", "0")
				uci_set("@global[0]", "tcp_proxy_mode", "proxy")
				uci_set("@global[0]", "udp_proxy_mode", "proxy")
			elseif target_mode == "gfwlist" then
				uci_set("@global[0]", "chn_list", "0")
				uci_set("@global[0]", "use_gfw_list", "1")
				uci_set("@global[0]", "tcp_proxy_mode", "disable")
				uci_set("@global[0]", "udp_proxy_mode", "disable")
			elseif target_mode == "returnhome" then
				uci_set("@global[0]", "chn_list", "proxy")
				uci_set("@global[0]", "use_gfw_list", "0")
				uci_set("@global[0]", "tcp_proxy_mode", "disable")
				uci_set("@global[0]", "udp_proxy_mode", "disable")
			else
				uci_set("@global[0]", "chn_list", "direct")
				uci_set("@global[0]", "use_gfw_list", "0")
				uci_set("@global[0]", "tcp_proxy_mode", "proxy")
				uci_set("@global[0]", "udp_proxy_mode", "proxy")
			end
		end
		local uci_cnt = persist_uci_without_procd_reload()
		pcall(api.remove, api.TMP_PATH .. "/unlock_cache.json")
		pcall(api.remove, api.TMP_PATH .. "/ip_quality_cache.json")
		if uci_get("@global[0]", "enabled") == "1" then
			trigger_background_service_reload()
		end
		http_write_json({ ok = true, persisted = true, mode = target_mode, uci_changes_count = uci_cnt })
		return
	end

	local res = api.set_mode_override(target_mode)
	if not res or not res.ok then
		http_write_json(res or { ok = false, message = "Failed to switch mode" })
		return
	end
	if uci_get("@global[0]", "enabled") == "1" then
		trigger_background_service_reload()
	end
	http_write_json(res)
end

local function sync_router_clock()
	local res = api.sync_system_clock_direct()
	http_write_json(res or { ok = false })
end


local function compound_node_check()
	local stage = api.trim(http.formvalue("stage") or "stall")
	if stage == "shunt_plan" then
		local simple_util = require "luci.kwall.util_simple_shunt"
		local shunt_id = api.trim(http.formvalue("shunt_id") or "")
		if shunt_id == "" or not shunt_id:match("^[%w_%-]+$") then
			shunt_id = (uci_get("simpleshunt") and "simpleshunt") or simple_util.ensure_singleton_shunt() or "simpleshunt"
		end
		local ov = jsonParse(http.formvalue("overrides") or "")
		if type(ov) ~= "table" then ov = {} end
		local ov_rules = type(ov.rules) == "table" and ov.rules or {}

		local probe_ids = {}
		local probe_seen = {}
		local nodes_meta = {}

		local function reg_probe_node(nid)
			nid = api.trim(tostring(nid or ""))
			if nid == "" or nid:sub(1, 1) == "_" then return false end
			local nsec = uci_get(nid)
			if type(nsec) ~= "table" then return false end
			local proto = tostring(nsec.protocol or "")
			if proto == "_shunt" then return false end
			if not probe_seen[nid] then
				probe_seen[nid] = true
				probe_ids[#probe_ids + 1] = nid
				nodes_meta[nid] = {
					remark = get_node_short_remark(nid) or nsec.remarks or nid,
					is_normal = (proto:sub(1, 1) ~= "_"),
				}
			end
			return true
		end

		local function expand_target(tid, fb_list, auto_kw)
			tid = api.trim(tostring(tid or ""))
			if tid == "" then
				return { kind = "closed", target = "", target_label = i18n.translate("Close (Not use)"), node_ids = {} }
			elseif tid == "_direct" then
				return { kind = "direct", target = "_direct", target_label = i18n.translate("Direct Connection"), node_ids = {} }
			elseif tid == "_blackhole" then
				return { kind = "block", target = "_blackhole", target_label = i18n.translate("Blackhole (Block)"), node_ids = {} }
			end

			local ids = {}
			local seen = {}
			local function add_id(x)
				x = api.trim(tostring(x or ""))
				if x == "" or seen[x] then return end
				local xsec = uci_get(x)
				if type(xsec) ~= "table" then return end
				local xproto = tostring(xsec.protocol or "")
				if xproto == "_urltest" then
					local members = simple_util.to_array(xsec.urltest_node)
					for i = 1, math.min(#members, 6) do
						local mid = api.trim(tostring(members[i] or ""))
						if mid ~= "" and not seen[mid] and reg_probe_node(mid) then
							seen[mid] = true
							ids[#ids + 1] = mid
						end
					end
				elseif xproto ~= "_shunt" then
					if reg_probe_node(x) then
						seen[x] = true
						ids[#ids + 1] = x
					end
				end
			end

			if api.is_dynamic_shunt_target(tid) then
				local tlbl = (tid == "_ai_sticky") and i18n.translate("AI Anti-Ban Sticky") or tid
				for _, dt in ipairs(api.DYNAMIC_SHUNT_TARGETS or {}) do
					if dt.key == tid then
						tlbl = i18n.translate(dt.label)
						break
					end
				end
				local cands = api.get_dynamic_shunt_candidates(tid, auto_kw, 6) or {}
				for _, c in ipairs(cands) do
					local cid = (type(c) == "string" and c) or (type(c) == "table" and (c.id or c[".name"])) or nil
					if cid then add_id(cid) end
				end
				return {
					kind = "pool",
					target = tid,
					target_label = tlbl,
					node_ids = ids,
					empty_pool = (#ids == 0),
				}
			end

			local nsec = uci_get(tid)
			local tlbl = (type(nsec) == "table" and (get_node_short_remark(tid) or nsec.remarks)) or tid
			add_id(tid)
			if type(fb_list) == "table" then
				for i = 1, math.min(#fb_list, 4) do
					add_id(fb_list[i])
				end
			end
			return {
				kind = "node",
				target = tid,
				target_label = tlbl,
				node_ids = ids,
			}
		end

		local shunt_sec = uci_get(shunt_id) or {}
		local ov_def = (type(ov.default_node) == "string" and api.trim(ov.default_node) ~= "") and api.trim(ov.default_node) or nil
		local eff_def = ov_def or simple_util.get_effective_default_node(shunt_sec) or "_direct"
		local def_fbs = simple_util.to_array(shunt_sec.default_fallback_nodes)
		local default_channel = expand_target(eff_def, def_fbs, nil)
		default_channel.id = "_default"
		default_channel.remarks = i18n.translate("Default Outbound")

		local channels = {}
		uci_foreach("simple_shunt_rule", function(r)
			local rid = r[".name"]
			if not rid or rid == "" then return end
			local ro = type(ov_rules[rid]) == "table" and ov_rules[rid] or nil
			local en = (ro and ro.enabled ~= nil) and tostring(ro.enabled) or tostring(r.enabled or "1")
			if en == "0" then return end
			local rnode = (ro and ro.node ~= nil) and api.trim(tostring(ro.node)) or api.trim(tostring(r.node or "_default"))
			local rfbs = simple_util.to_array(r.fallback_nodes)
			local ch
			if rnode == "_default" then
				if #rfbs > 0 then
					ch = expand_target(eff_def, rfbs, nil)
				else
					local copied_ids = {}
					for i = 1, #(default_channel.node_ids or {}) do
						copied_ids[i] = default_channel.node_ids[i]
					end
					ch = {
						kind = "follow_default",
						target = "_default",
						target_label = i18n.translate("Use default outbound node"),
						node_ids = copied_ids,
					}
				end
			else
				ch = expand_target(rnode, rfbs, r.auto_keyword)
			end
			ch.id = rid
			ch.remarks = r.remarks or rid
			channels[#channels + 1] = ch
		end)

		http_write_json({
			ok = true,
			stage = "shunt_plan",
			default_channel = default_channel,
			channels = channels,
			probe_ids = probe_ids,
			nodes_meta = nodes_meta,
		})
		return
	end

	local raw_ids = api.trim(http.formvalue("ids") or "")
	local max_n = math.min(16, math.max(1, tonumber(http.formvalue("top_k")) or 10))
	local ids = {}
	for tok in raw_ids:gmatch("[^,%s]+") do
		if tok:match("^[%w_%-]+$") then
			ids[#ids + 1] = tok
		end
	end
	if #ids == 0 then
		http_write_json({ ok = false, message = i18n.translate("No valid nodes selected.") })
		return
	end
	if stage == "urltest" then
		local rmap = api.run_batch_urltest(ids, { retry_failed = true })
		http_write_json({ ok = true, stage = "urltest", results = rmap or {} })
		return
	end
	local sres = api.run_stall_probe_batch(ids, { max_nodes = max_n })
	http_write_json({
		ok = true,
		stage = "stall",
		wan_flapped = (sres and sres.wan_flapped) or false,
		results = (sres and sres.results) or {},
	})
end

local function urltest_runtime_action()
	local act = api.trim(http.formvalue("act") or "inspect")
	local gid = api.trim(http.formvalue("id") or "")
	if gid == "" or not gid:match("^[%w_%-]+$") then
		http_write_json({ ok = false, message = i18n.translate("Invalid policy group ID.") })
		return
	end
	local gsec = uci_get(gid)
	if not gsec or gsec.protocol ~= "_urltest" then
		http_write_json({ ok = false, message = i18n.translate("Target is not an Auto-Select (_urltest) group.") })
		return
	end

	local is_fb = api.is_singbox_extended() and (gsec.urltest_group_type == "fallback")
	local outer_tag = (is_fb and "fallback-" or "urltest-") .. gid
	local inner_auto_tag = "ut-auto-" .. gid
	local pdata, pcode = clash_api_request("GET", "/proxies")
	local pmap = (pcode == 200 and type(pdata) == "table" and type(pdata.proxies) == "table") and pdata.proxies or nil

	if act == "pin" or act == "release" then
		if not pmap or not pmap[outer_tag] then
			http_write_json({ ok = false, message = i18n.translate("Service or Clash API is not running; start KWall first.") })
			return
		end
		local sel_obj = pmap[outer_tag]
		if tostring(sel_obj.type or ""):lower() ~= "selector" then
			http_write_json({ ok = false, message = i18n.translate("Fallback groups do not support manual runtime pin; switch Group Strategy to URLTest.") })
			return
		end
		local desired_tag = inner_auto_tag
		if act == "pin" then
			local target_nid = api.trim(http.formvalue("member") or "")
			local want_prefix = "ut-" .. target_nid
			local matched = nil
			for _, cand in ipairs(sel_obj.all or {}) do
				if cand == target_nid or cand == want_prefix or cand:sub(1, #want_prefix + 1) == (want_prefix .. ":") then
					matched = cand
					break
				end
			end
			if not matched then
				http_write_json({ ok = false, message = i18n.translate("Selected member is not loaded in this group.") })
				return
			end
			desired_tag = matched
		end
		local _, put_code = clash_api_request("PUT", "/proxies/" .. util.urlencode(outer_tag), { name = desired_tag }, 3)
		if put_code ~= 204 and put_code ~= 200 then
			http_write_json({ ok = false, message = "Clash API HTTP " .. tostring(put_code) })
			return
		end
		pdata = clash_api_request("GET", "/proxies")
		pmap = (type(pdata) == "table" and type(pdata.proxies) == "table") and pdata.proxies or pmap
	end

	local dcache = api.read_delays_cache()
	local scache = api.read_stall_cache and api.read_stall_cache() or {}
	local prio_rule = api.is_singbox_extended() and api.trim(tostring(gsec.urltest_priority_filter or "")) or ""
	local ut_ids = (gsec.node_add_mode == "batch") and api.get_batch_nodes(gsec) or (type(gsec.urltest_node) == "table" and gsec.urltest_node or {})

	local outer_obj = pmap and pmap[outer_tag] or nil
	local inner_obj = pmap and pmap[inner_auto_tag] or nil
	local t1_obj = pmap and pmap["ut-t1-" .. gid] or nil
	local t2_obj = pmap and pmap["ut-t2-" .. gid] or nil
	local outer_now = outer_obj and outer_obj.now or ""
	local is_pinned = (outer_obj and tostring(outer_obj.type or ""):lower() == "selector" and outer_now ~= "" and outer_now ~= inner_auto_tag) or false

	local effective_now = outer_now
	if effective_now == inner_auto_tag and inner_obj then
		effective_now = inner_obj.now or ""
	end
	if effective_now == ("ut-t1-" .. gid) and t1_obj then
		effective_now = t1_obj.now or ""
	elseif effective_now == ("ut-t2-" .. gid) and t2_obj then
		effective_now = t2_obj.now or ""
	end

	local members = {}
	for _, mid in ipairs(ut_ids or {}) do
		local msec = uci_get(mid)
		if msec then
			local rmk = msec.remarks or mid
			local pfx = "ut-" .. mid
			local live_tag = nil
			if outer_obj and type(outer_obj.all) == "table" then
				for _, cand in ipairs(outer_obj.all) do
					if cand == pfx or cand:sub(1, #pfx + 1) == (pfx .. ":") then
						live_tag = cand
						break
					end
				end
			end
			local live_ms = nil
			if live_tag and pmap and pmap[live_tag] and type(pmap[live_tag].history) == "table" then
				local h = pmap[live_tag].history
				if #h > 0 and tonumber(h[#h].delay) and tonumber(h[#h].delay) > 0 then
					live_ms = tonumber(h[#h].delay)
				end
			end
			local drec = dcache[mid]
			local srec = scache[mid]
			local ms = live_ms or (drec and drec.code == "ok" and tonumber(drec.ms)) or 0
			local state = "untested"
			if srec and srec.stalled then
				state = "stalled"
			elseif ms and ms > 0 then
				state = "ok"
			elseif drec and drec.code and drec.code ~= "ok" then
				state = "failed"
			end
			local tier = 1
			if prio_rule ~= "" and type(api.match_node_rule) == "function" then
				tier = api.match_node_rule(rmk, prio_rule) and 1 or 2
			end
			members[#members + 1] = {
				id = mid,
				remark = rmk,
				group = msec.group or "",
				tier = tier,
				state = state,
				ms = ms,
				is_active = (live_tag ~= nil and live_tag == effective_now),
				is_pinned = (is_pinned and live_tag ~= nil and live_tag == outer_now),
				can_pin = (outer_obj ~= nil and tostring(outer_obj.type or ""):lower() == "selector" and live_tag ~= nil),
			}
		end
	end

	http_write_json({
		ok = true,
		id = gid,
		remarks = gsec.remarks or gid,
		running = (pmap ~= nil and outer_obj ~= nil),
		can_pin = (outer_obj ~= nil and tostring(outer_obj.type or ""):lower() == "selector"),
		is_pinned = is_pinned,
		priority_filter = prio_rule,
		has_tiers = (t1_obj ~= nil and t2_obj ~= nil),
		active_tier = (inner_obj and inner_obj.now == ("ut-t2-" .. gid)) and 2 or 1,
		hold_basis = (function()
			if is_pinned then
				return i18n.translate("Manually pinned via Clash API; automatic URLTest switching is paused until released.")
			elseif tostring(gsec.urltest_group_type or "") == "fallback" then
				return i18n.translate("Fallback passive circuit-breaking: keeps current healthy member in order and auto-bypasses failed hops.")
			elseif t1_obj ~= nil and t2_obj ~= nil then
				if inner_obj and inner_obj.now == ("ut-t2-" .. gid) then
					return i18n.translate("Priority Tier 1 members unreachable; automatically failed over to Tier 2 backup pool.")
				end
				return string.format(i18n.translate("Priority Tier 1 active; held within %s ms tolerance margin."), tostring(gsec.urltest_tolerance or 50))
			end
			return string.format(i18n.translate("Auto-selected lowest RTT member (anti-flap tolerance: %s ms)."), tostring(gsec.urltest_tolerance or 50))
		end)(),
		members = members,
	})
end


M.trace_session_action = trace_session_action
M.self_heal_switch = self_heal_switch
M.quick_switch_route_mode = quick_switch_route_mode
M.sync_router_clock = sync_router_clock
M.compound_node_check = compound_node_check
local function logbook_action()
	local act = api.trim(http.formvalue("act") or "list")
	if act == "clear" then
		if type(api.clear_logbook) == "function" then
			api.clear_logbook()
		end
		local c_led = (type(api.read_cron_ledger) == "function") and api.read_cron_ledger() or {}
		http_write_json({ ok = true, entries = {}, warn_count = 0, error_count = 0, cron_ledger = c_led })
		return
	elseif act == "clear_cron" then
		if type(api.clear_cron_ledger) == "function" then
			api.clear_cron_ledger()
		end
		local lb0 = (type(api.read_logbook) == "function") and api.read_logbook() or { entries = {}, warn_count = 0, error_count = 0 }
		http_write_json({
			ok = true,
			entries = lb0.entries or {},
			warn_count = lb0.warn_count or 0,
			error_count = lb0.error_count or 0,
			cron_ledger = {},
			server_now = os.time() or 0,
		})
		return
	end
	local lb = (type(api.read_logbook) == "function") and api.read_logbook() or { entries = {}, warn_count = 0, error_count = 0 }
	local c_led = (type(api.read_cron_ledger) == "function") and api.read_cron_ledger() or {}
	http_write_json({
		ok = true,
		entries = lb.entries or {},
		warn_count = lb.warn_count or 0,
		error_count = lb.error_count or 0,
		cron_ledger = c_led,
		server_now = os.time() or 0,
	})
end


local normalize_clean_isp_name = clean_org_label

local function query_direct_ip_geo(target_ip)
	local clean_ip = api.trim(tostring(target_ip or ""))
	if clean_ip == "" or not (api.datatypes.ip4addr(clean_ip) or api.datatypes.ip6addr(clean_ip)) then
		return nil
	end
	local url1 = "http://ip-api.com/json/" .. clean_ip .. "?fields=status,country,countryCode,regionName,city,isp,org,as,query"
	local _, raw1 = api.exec_call_as_direct('/usr/bin/curl --connect-timeout 2 -m 3 -LsA "Mozilla/5.0" -w "\n%{http_code}" ' .. util.shellquote(url1) .. ' 2>/dev/null')
	raw1 = tostring(raw1 or "")
	local body1, hc1 = raw1:match("^(.*)\n(%d%d%d)%s*$")
	if not hc1 then body1, hc1 = raw1, "000" end
	local info = (hc1 == "200") and (jsonParse(body1 or "") or {}) or {}
	local cc_raw = (type(info.countryCode) == "string" and info.status ~= "fail") and info.countryCode or nil
	local api_country = (type(info.country) == "string" and info.country ~= "") and info.country or nil
	local region_val = (type(info.regionName) == "string") and api.trim(info.regionName) or ""
	local city_val = (type(info.city) == "string") and api.trim(info.city) or ""
	local isp_val = (type(info.isp) == "string" and info.isp ~= "") and info.isp or ((type(info.org) == "string") and info.org or "")
	local asn_val = (type(info.as) == "string") and api.trim(info.as:match("^(AS%d+)") or info.as) or ""

	if not cc_raw then
		local url2 = "https://ipwho.is/" .. clean_ip
		local _, raw2 = api.exec_call_as_direct('/usr/bin/curl --connect-timeout 2 -m 3 -LfsA "Mozilla/5.0" ' .. util.shellquote(url2) .. ' 2>/dev/null')
		local fb = jsonParse(tostring(raw2 or "")) or {}
		if fb.success ~= false and type(fb.ip) == "string" then
			cc_raw = (type(fb.country_code) == "string" and fb.country_code ~= "") and fb.country_code or nil
			api_country = (type(fb.country) == "string" and fb.country ~= "") and fb.country or api_country
			region_val = (type(fb.region) == "string") and api.trim(fb.region) or region_val
			city_val = (type(fb.city) == "string") and api.trim(fb.city) or city_val
			local conn = (type(fb.connection) == "table") and fb.connection or {}
			isp_val = (type(conn.isp) == "string" and conn.isp ~= "" and conn.isp)
				or (type(conn.org) == "string" and conn.org ~= "" and conn.org)
				or isp_val
			if conn.asn then
				asn_val = "AS" .. tostring(conn.asn):gsub("^[Aa][Ss]", "")
			end
		end
	end

	local valid_cc = cc_raw and cc_raw:match("^[A-Za-z][A-Za-z0-9_%-]*$") or nil
	local cc = valid_cc and valid_cc:upper() or ""
	local flag = (cc ~= "") and cc:lower() or "un"
	local has_flag = (flag ~= "un") and (fs.access("/www/luci-static/kwall/flags/" .. flag .. ".svg") and true or false) or false
	return {
		ip = clean_ip,
		cc = cc,
		flag = flag,
		flag_code = cc,
		has_flag = has_flag,
		country = (cc ~= "" and get_country_name(cc)) or api_country or (cc ~= "" and cc or "Unknown"),
		region = region_val,
		city = city_val,
		isp = normalize_clean_isp_name(isp_val),
		asn = asn_val,
	}
end

local function build_sub_group_chain_inheritance()
	local map = {}
	uci_foreach("subscribe_list", function(sc)
		local grmk = api.trim(tostring(sc.remark or "")):lower()
		local gcp = api.trim(tostring(sc.chain_proxy or ""))
		if grmk ~= "" and gcp ~= "" then
			map[grmk] = {
				chain_proxy = gcp,
				preproxy_node = api.trim(tostring(sc.preproxy_node or "")),
				to_node = api.trim(tostring(sc.to_node or "")),
				outbound_iface = api.trim(tostring(sc.outbound_iface or "")),
			}
		end
	end)
	return map
end

local function get_node_with_group_chain(nid, sub_chain_map)
	if not nid or nid == "" then return nil end
	local sec = uci_get(nid)
	if type(sec) ~= "table" or sec[".type"] ~= "nodes" then return nil end
	local cloned = api.clone(sec)
	if (not cloned.chain_proxy or cloned.chain_proxy == "") and not (cloned.protocol and tostring(cloned.protocol):find("^_")) then
		local gkey = api.trim(tostring(cloned.group or "")):lower()
		local gch = (gkey ~= "" and sub_chain_map) and sub_chain_map[gkey] or nil
		if gch then
			if gch.chain_proxy == "warp" then
				cloned.chain_proxy = "warp"
			elseif gch.chain_proxy == "1" and gch.preproxy_node ~= "" and gch.preproxy_node ~= nid then
				local psec = uci_get(gch.preproxy_node)
				if psec and api.trim(tostring(psec.group or "")):lower() ~= gkey then
					cloned.chain_proxy = "1"
					cloned.preproxy_node = gch.preproxy_node
				end
			elseif gch.chain_proxy == "2" and gch.to_node ~= "" and gch.to_node ~= nid then
				local tsec = uci_get(gch.to_node)
				if tsec and api.trim(tostring(tsec.group or "")):lower() ~= gkey then
					cloned.chain_proxy = "2"
					cloned.to_node = gch.to_node
				end
			elseif gch.chain_proxy == "3" and gch.outbound_iface ~= "" and (not cloned.iface or cloned.iface == "") then
				cloned.chain_proxy = "3"
				cloned.outbound_iface = gch.outbound_iface
				cloned.iface = gch.outbound_iface
			end
		end
	end
	return cloned
end

local function resolve_concrete_node_from_virtual(start_id, fo_active, clash_proxies, is_root_global)
	local visited = {}
	local cur = api.trim(tostring(start_id or ""))
	local via_labels = {}
	if is_root_global and fo_active and api.get_cache_var("FAILOVER_TARGET") == "global" and cur ~= "socks_failover" then
		local fn = api.trim(tostring(api.get_cache_var("socks_failover") or api.get_cache_var("FAILOVER_MAIN_NODE") or select(1, api.resolve_failover_main_node()) or ""))
		if fn ~= "" then
			via_labels[#via_labels + 1] = i18n.translate("Smart Optimal")
			cur = fn
		end
	end
	for _ = 1, 32 do
		if cur == "" or cur == "nil" or cur == "_direct" or cur == "_blackhole" then
			return nil, cur, via_labels
		end
		if visited[cur] then
			return nil, "cycle", via_labels
		end
		visited[cur] = true
		if cur == "socks_failover" then
			via_labels[#via_labels + 1] = i18n.translate("Smart Optimal")
			local fn = (fo_active and (api.get_cache_var("socks_failover") or api.get_cache_var("FAILOVER_MAIN_NODE")))
				or select(1, api.resolve_failover_main_node())
			cur = api.trim(tostring(fn or ""))
		else
			local sec = uci_get(cur)
			if type(sec) ~= "table" then
				return nil, "missing", via_labels
			end
			local proto = tostring(sec.protocol or "")
			if proto == "_shunt" then
				via_labels[#via_labels + 1] = i18n.translate("Simple Shunt")
				local ok_su, simple_util = pcall(require, "luci.kwall.util_simple_shunt")
				local eff = (ok_su and simple_util and simple_util.get_effective_default_node)
					and simple_util.get_effective_default_node(sec)
					or sec.default_node
				if fo_active and api.get_cache_var("FAILOVER_SHUNT_NODE") == cur then
					via_labels[#via_labels + 1] = i18n.translate("Smart Optimal")
					local sfn = api.trim(tostring(api.get_cache_var("socks_failover") or api.get_cache_var("FAILOVER_MAIN_NODE") or select(1, api.resolve_failover_main_node()) or ""))
					cur = (sfn ~= "" and sfn ~= cur) and sfn or api.trim(tostring(eff or ""))
				else
					cur = api.trim(tostring(eff or ""))
				end
			elseif proto == "_urltest" then
				local g_rmk = api.trim(tostring(sec.remarks or cur))
				via_labels[#via_labels + 1] = g_rmk
				local picked = ""
				if type(clash_proxies) == "table" then
					local p_obj = clash_proxies["urltest-" .. cur] or clash_proxies["fallback-" .. cur] or clash_proxies[cur]
					local now_tag = type(p_obj) == "table" and tostring(p_obj.now or "") or ""
					if now_tag ~= "" then
						local cand_id = now_tag:gsub("^ut%-", ""):match("^([%w_%-]+)")
						if cand_id and uci_get(cand_id) then
							picked = cand_id
						end
					end
				end
				local saw_cycle = false
				if picked == "" then
					local ut_list = (sec.node_add_mode == "batch" and api.get_batch_nodes) and api.get_batch_nodes(sec) or sec.urltest_node
					if type(ut_list) == "table" then
						for _, cid in ipairs(ut_list) do
							if cid and cid ~= "" then
								if visited[cid] then
									saw_cycle = true
								elseif uci_get(cid) then
									picked = cid
									break
								end
							end
						end
					end
				end
				if picked == "" and saw_cycle then
					return nil, "cycle", via_labels
				end
				cur = picked
			else
				return cur, "ok", via_labels
			end
		end
	end
	return nil, "depth_limit", via_labels
end

local function format_hop_summary(nid, nsec, role)
	local proto = api.trim(tostring(nsec.protocol or nsec.type or "")):lower()
	if proto == "sing-box" then proto = "" end
	local host = api.trim(tostring(nsec.address or ""))
	local port = api.trim(tostring(nsec.port or tostring(nsec.hysteria2_hop or ""):match("^(%d+)") or ""))
	if (host == "" or host == "auto") and (proto == "warp" or proto == "masque") then
		host = "engage.cloudflareclient.com"
		if port == "" then port = (proto == "warp") and "2408" or "443" end
	end
	return {
		id = nid,
		role = role,
		remarks = api.trim(tostring(nsec.remarks or nid)),
		protocol = (proto ~= "") and proto:upper() or "PROXY",
		host = host,
		port = port,
		iface = api.trim(tostring(nsec.outbound_iface or nsec.iface or "")),
	}
end

local function entry_exit_chain_info()
	local g_enabled = (uci_get("@global[0]", "enabled") == "1")
	local default_acl_on = (api.get_cache_var("ENABLED_DEFAULT_ACL") == "1")
	local fo_active = default_acl_on and (api.get_cache_var("FAILOVER_ACTIVE") == "1")
	local cfg_node = uci_get("@global[0]", "node") or ""
	local run_node = default_acl_on and (api.get_cache_var("ACL_GLOBAL_node") or cfg_node) or cfg_node

	local clash_proxies = nil
	if default_acl_on then
		local cp_res = clash_api_request("GET", "/proxies")
		if type(cp_res) == "table" and type(cp_res.proxies) == "table" then
			clash_proxies = cp_res.proxies
		end
	end

	local leaf_id, leaf_status, via_labels = resolve_concrete_node_from_virtual(run_node, fo_active, clash_proxies, true)
	local sub_chain_map = build_sub_group_chain_inheritance()
	local hops = {}

	if leaf_id then
		local leaf_sec = get_node_with_group_chain(leaf_id, sub_chain_map)
		if leaf_sec then
			local cp = tostring(leaf_sec.chain_proxy or "")
			if cp == "1" and leaf_sec.preproxy_node and leaf_sec.preproxy_node ~= "" and leaf_sec.preproxy_node ~= leaf_id then
				local pre_concrete = resolve_concrete_node_from_virtual(leaf_sec.preproxy_node, fo_active, clash_proxies)
				local pre_sec = pre_concrete and get_node_with_group_chain(pre_concrete, sub_chain_map) or nil
				if pre_sec then
					hops[#hops + 1] = format_hop_summary(pre_concrete, pre_sec, "entry")
					hops[#hops + 1] = format_hop_summary(leaf_id, leaf_sec, "landing")
				else
					hops[#hops + 1] = format_hop_summary(leaf_id, leaf_sec, "single")
				end
			elseif cp == "2" and leaf_sec.to_node and leaf_sec.to_node ~= "" and leaf_sec.to_node ~= leaf_id then
				local to_concrete = resolve_concrete_node_from_virtual(leaf_sec.to_node, fo_active, clash_proxies)
				local to_sec = to_concrete and get_node_with_group_chain(to_concrete, sub_chain_map) or nil
				hops[#hops + 1] = format_hop_summary(leaf_id, leaf_sec, to_sec and "entry" or "single")
				if to_sec then
					hops[#hops + 1] = format_hop_summary(to_concrete, to_sec, "landing")
				end
			elseif cp == "warp" then
				hops[#hops + 1] = format_hop_summary(leaf_id, leaf_sec, "entry")
				hops[#hops + 1] = {
					id = "_warp_clean_exit",
					role = "landing",
					remarks = "Cloudflare WARP " .. i18n.translate("Clean Exit"),
					protocol = "WARP",
					host = "engage.cloudflareclient.com",
					port = "2408",
					iface = "",
				}
			else
				hops[#hops + 1] = format_hop_summary(leaf_id, leaf_sec, "single")
			end
		end
	end

	local entry_hop = hops[1]
	local entry_ip = ""
	local entry_resolved_ips = {}
	local entry_dns_mode = "literal"
	if entry_hop and entry_hop.host ~= "" then
		local eh = entry_hop.host:gsub("^%[([^%]]+)%]$", "%1")
		if api.datatypes.ip4addr(eh) or api.datatypes.ip6addr(eh) then
			entry_ip = eh
			entry_resolved_ips = { eh }
			entry_dns_mode = "literal"
		else
			entry_dns_mode = "direct_dns"
			local ips = api.resolve_domain(eh)
			if type(ips) == "table" and #ips > 0 then
				entry_resolved_ips = ips
				for _, cand in ipairs(ips) do
					if api.datatypes.ip4addr(cand) then
						entry_ip = cand
						break
					end
				end
				if entry_ip == "" then entry_ip = ips[1] end
			elseif eh == "engage.cloudflareclient.com" then
				entry_ip = "162.159.192.1"
				entry_resolved_ips = { entry_ip }
			end
		end
	end

	local entry_geo = (entry_ip ~= "") and query_direct_ip_geo(entry_ip) or nil
	local exit_geo = default_acl_on and get_ip_geo_info() or nil

	local arch_mode = "direct"
	local arch_label = i18n.translate("Direct / Stopped")
	if #hops > 1 then
		arch_mode = "chain"
		arch_label = i18n.translate("Multi-Hop Chain Proxy") .. " (" .. tostring(#hops) .. " " .. i18n.translate("Hops") .. ")"
	elseif #hops == 1 then
		if exit_geo and exit_geo.ip and exit_geo.ip ~= "" and entry_ip ~= "" and entry_ip ~= exit_geo.ip then
			arch_mode = "relay"
			arch_label = i18n.translate("Dedicated Relay / Entry-Exit Split")
		else
			arch_mode = "single"
			arch_label = i18n.translate("Direct Single-Hop Node")
		end
	end

	http_write_json({
		ok = true,
		enabled = g_enabled,
		service_running = default_acl_on,
		arch_mode = arch_mode,
		arch_label = arch_label,
		via_groups = via_labels,
		leaf_status = leaf_status,
		hops = hops,
		entry = {
			node_id = entry_hop and entry_hop.id or "",
			remarks = entry_hop and entry_hop.remarks or "",
			protocol = entry_hop and entry_hop.protocol or "",
			host = entry_hop and entry_hop.host or "",
			port = entry_hop and entry_hop.port or "",
			iface = entry_hop and entry_hop.iface or "",
			dns_mode = entry_dns_mode,
			ip = entry_ip,
			resolved_ips = entry_resolved_ips,
			geo = entry_geo,
		},
		exit = exit_geo,
	})
end

M.urltest_runtime_action = urltest_runtime_action
M.logbook_action = logbook_action

local function dual_stack_exit_probe()
	local provider = api.trim(http.formvalue("provider") or "auto"):lower()
	local mo_ip = api.read_mode_override and api.read_mode_override() or nil
	local is_direct_override = (mo_ip and mo_ip.active and mo_ip.mode == "direct") and true or false
	local default_acl_on = (not is_direct_override) and (api.get_cache_var("ENABLED_DEFAULT_ACL") == "1")
	local live_socks = default_acl_on and (api.get_cache_var("GLOBAL_SOCKS_server") or "") or ""
	local fo_active = default_acl_on and (api.get_cache_var("FAILOVER_ACTIVE") == "1")
	local fo_is_clash = fo_active and (api.get_cache_var("FAILOVER_BACKEND") == "clash_api")
	local fo_port = (fo_active and not fo_is_clash) and (api.get_cache_var("FAILOVER_PORT") or "") or ""
	local dial_socks = (fo_port ~= "") and ("127.0.0.1:" .. fo_port) or live_socks

	local v6_scope_out = luci.sys.exec("ip -6 addr show scope global 2>/dev/null") or ""
	local has_global_v6 = (v6_scope_out:find("inet6 ", 1, true) ~= nil)

	local jobs = {
		{ key = "direct_v4", fam = "-4", socks = "", direct_gid = true, run = true },
		{ key = "direct_v6", fam = "-6", socks = "", direct_gid = true, run = has_global_v6 },
		{ key = "proxy_v4",  fam = "-4", socks = dial_socks, direct_gid = false, run = (default_acl_on and dial_socks ~= "") },
		{ key = "proxy_v6",  fam = "-6", socks = dial_socks, direct_gid = false, run = (default_acl_on and dial_socks ~= "") },
	}

	local results = {}
	local can_fork = (type(nixio) == "table" and type(nixio.fork) == "function" and type(nixio.pipe) == "function")
	if can_fork then
		local workers = {}
		for _, jb in ipairs(jobs) do
			if jb.run then
				local rfd, wfd = nixio.pipe()
				if rfd and wfd then
					local pid = nixio.fork()
					if pid == 0 then
						rfd:close()
						local res = probe_single_stack_geo(jb.fam, jb.socks, jb.direct_gid, provider)
						wfd:write(jsonc.stringify(res) or "{}")
						wfd:close()
						os.exit(0)
					elseif pid and pid > 0 then
						wfd:close()
						workers[#workers + 1] = { key = jb.key, pid = pid, rfd = rfd }
					else
						rfd:close(); wfd:close()
					end
				end
			else
				results[jb.key] = { ip = "", cc = "", country = "", isp = "", provider = "", skipped = true }
			end
		end
		for _, w in ipairs(workers) do
			local chunks = {}
			while true do
				local buf = w.rfd:read(2048)
				if not buf or #buf == 0 then break end
				chunks[#chunks + 1] = buf
			end
			w.rfd:close()
			if nixio.waitpid then pcall(nixio.waitpid, w.pid, 0) end
			results[w.key] = jsonParse(table.concat(chunks, "")) or { ip = "" }
		end
	else
		for _, jb in ipairs(jobs) do
			if jb.run then
				results[jb.key] = probe_single_stack_geo(jb.fam, jb.socks, jb.direct_gid, provider)
			else
				results[jb.key] = { ip = "", cc = "", country = "", isp = "", provider = "", skipped = true }
			end
		end
	end

	local function enrich_flag(rec)
		rec = type(rec) == "table" and rec or { ip = "" }
		local cc = tostring(rec.cc or ""):upper()
		local fl = (cc ~= "") and cc:lower() or "un"
		rec.flag = fl
		rec.has_flag = (fl ~= "un") and (fs.access("/www/luci-static/kwall/flags/" .. fl .. ".svg") and true or false) or false
		return rec
	end

	local dv4 = enrich_flag(results.direct_v4)
	local dv6 = enrich_flag(results.direct_v6)
	local pv4 = enrich_flag(results.proxy_v4)
	local pv6 = enrich_flag(results.proxy_v6)

	local ipv6_verdict = "no_wan_ipv6"
	if default_acl_on then
		if pv6.ip ~= "" and dv6.ip ~= "" and pv6.ip == dv6.ip then
			ipv6_verdict = "direct_bypass"
		elseif pv6.ip ~= "" then
			ipv6_verdict = "proxied"
		elseif has_global_v6 and dv6.ip ~= "" then
			ipv6_verdict = "blocked_safe"
		else
			ipv6_verdict = "no_wan_ipv6"
		end
	elseif has_global_v6 and dv6.ip ~= "" then
		ipv6_verdict = "direct_only"
	end

	http_write_json({
		ok = true,
		provider_pref = provider,
		service_running = default_acl_on,
		has_global_ipv6 = has_global_v6,
		ipv6_verdict = ipv6_verdict,
		direct_v4 = dv4,
		direct_v6 = dv6,
		proxy_v4 = pv4,
		proxy_v6 = pv6,
	})
end

local function repair_degraded_rulesets()
	local deg_path = "/tmp/etc/kwall_tmp/degraded_rulesets.json"
	local ok_su, simple_util = pcall(require, "luci.kwall.util_simple_shunt")
	local repaired = 0
	local failed = 0

	if ok_su and simple_util and type(simple_util.ensure_clash_ruleset_cached) == "function" then
		local seen_u = {}
		uci_foreach("simple_shunt_rule", function(r)
			if r.enabled ~= "0" then
				for _, u in ipairs(simple_util.to_array(r.rule_set_urls)) do
					local cu = api.trim(u)
					if cu ~= "" and not seen_u[cu] then
						seen_u[cu] = true
						local p, _, fmt = simple_util.ensure_clash_ruleset_cached(cu, cu, false, true)
						local ok_v = p and api.validate_srs_or_json_ruleset and api.validate_srs_or_json_ruleset(p, fmt)
						if ok_v then
							local sz = tonumber(fs.stat(p, "size") or 0) or 0
							local is_stub = (fmt ~= "binary" and sz <= 48 and ((fs.readfile(p) or ""):find('"rules"%s*:%s*%[%s*%]') ~= nil))
							if not is_stub then
								repaired = repaired + 1
							else
								failed = failed + 1
							end
						else
							failed = failed + 1
						end
					end
				end
			end
		end)
	end

	-- Also trigger background stock rule_update if built-in geosite/chnroute was degraded
	local need_stock_sync = false
	if fs.access(deg_path) then
		local dg = jsonParse(fs.readfile(deg_path) or "")
		if type(dg) == "table" and type(dg.items) == "table" then
			for _, it in ipairs(dg.items) do
				local nm = tostring(it.name or it.path or "")
				if nm:find("geosite", 1, true) or nm:find("chnroute", 1, true) or nm:find("geoip", 1, true) then
					need_stock_sync = true
				end
			end
		end
	end
	if need_stock_sync then
		luci.sys.call("( /usr/bin/lua /usr/share/kwall/rule_update.lua log all ) </dev/null >/dev/null 2>&1 &")
	end

	if failed == 0 and not need_stock_sync then
		pcall(api.remove, deg_path)
	end
	if uci_get("@global[0]", "enabled") == "1" then
		trigger_background_service_reload()
	end

	http_write_json({
		ok = true,
		repaired = repaired,
		remaining_failed = failed,
		stock_sync_queued = need_stock_sync,
		message = (failed == 0)
			and i18n.translate("Rule-sets refreshed and verified via active tunnel; reloading config.")
			or string.format(i18n.translate("Refreshed %d rule-set(s); %d remote feed(s) still unreachable."), repaired, failed),
	})
end

local function verify_hot_switch()
	local target_id = api.trim(http.formvalue("target_id") or "")
	local prev_id = api.trim(http.formvalue("prev_id") or "")
	if target_id == "" or prev_id == "" or target_id == prev_id then
		http_write_json({ ok = true, skipped = "no_rollback_pair" })
		return
	end
	if api.get_cache_var("ENABLED_DEFAULT_ACL") ~= "1" then
		http_write_json({ ok = true, skipped = "service_inactive" })
		return
	end
	local prev_sec = uci_get(prev_id)
	if not prev_sec or prev_sec[".type"] ~= "nodes" then
		http_write_json({ ok = true, skipped = "prev_missing" })
		return
	end

	local cfg_node = uci_get("@global[0]", "node") or ""
	local run_node = api.get_cache_var("ACL_GLOBAL_node") or cfg_node
	local is_shunt = (run_node ~= "" and uci_get(run_node, "protocol") == "_shunt")
	local fo_on = (api.get_cache_var("FAILOVER_ACTIVE") == "1")
	local cur_leaf = resolve_leaf_active_node(run_node, fo_on)
	if is_shunt and (not cur_leaf or cur_leaf == "" or cur_leaf == run_node) then
		cur_leaf = uci_get(run_node, "default_node") or ""
	end
	if cur_leaf ~= "" and cur_leaf ~= target_id then
		http_write_json({ ok = true, skipped = "external_intervention", current_id = cur_leaf })
		return
	end

	local live_socks = api.get_cache_var("GLOBAL_SOCKS_server") or ""
	if live_socks == "" then
		http_write_json({ ok = true, skipped = "no_local_socks" })
		return
	end

	local p_arg = "-x " .. util.shellquote("socks5h://" .. live_socks) .. " "
	local probe_u = api.is_returnhome_mode() and "http://connect.rom.miui.com/generate_204" or "https://www.gstatic.com/generate_204"
	local out = luci.sys.exec('/usr/bin/curl -I -sk -o /dev/null --connect-timeout 1.6 -m 2.4 ' .. p_arg .. '-w "%{http_code}:%{time_starttransfer}" ' .. util.shellquote(probe_u) .. ' 2>/dev/null') or ""
	local code_num = tonumber(out:match("^(%d+):")) or 0
	local t_sec = tonumber(out:match(":([%d%.]+)")) or 0
	if code_num <= 0 and not api.is_returnhome_mode() then
		local out2 = luci.sys.exec('/usr/bin/curl -I -sk -o /dev/null --connect-timeout 1.4 -m 2.0 ' .. p_arg .. '-w "%{http_code}:%{time_starttransfer}" "http://cp.cloudflare.com/generate_204" 2>/dev/null') or ""
		code_num = tonumber(out2:match("^(%d+):")) or 0
		t_sec = tonumber(out2:match(":([%d%.]+)")) or 0
	end

	if code_num >= 200 and code_num < 400 then
		http_write_json({
			ok = true,
			verified = true,
			rtt_ms = (t_sec > 0) and math.floor(t_sec * 1000 + 0.5) or nil,
		})
		return
	end

	-- Guard against false rollback when physical WAN itself went offline
	local wan_ip = api.is_returnhome_mode() and "1.1.1.1" or "223.5.5.5"
	if api.probe_tcp_endpoints_concurrent then
		local wres = api.probe_tcp_endpoints_concurrent({ { id = "wan", ip = wan_ip, port = 53 } }, 450)
		if not (wres and tonumber(wres.wan) and tonumber(wres.wan) > 0) then
			http_write_json({ ok = true, verified = false, skipped = "wan_offline" })
			return
		end
	end

	-- Zero-Flash Clash API Hot Rollback to prev_id!
	local rolled_back = false
	local prev_rmk = prev_sec.remarks or prev_id
	if fo_on then
		local cmd = string.format(
			"( . /usr/share/kwall/utils.sh; echolog %s; NO_REC_PROCESS=1 /usr/share/kwall/app.sh socks_node_switch flag=socks_failover new_node=%s manual=1 ) </dev/null >/dev/null 2>&1 &",
			util.shellquote("写后复测未通过，自动回退至原节点【" .. prev_rmk .. "】"),
			util.shellquote(prev_id)
		)
		luci.sys.call(cmd)
		rolled_back = true
	else
		local pdata = clash_api_request("GET", "/proxies")
		local pmap = pdata and pdata.proxies or nil
		if type(pmap) == "table" then
			local sel_name = is_shunt and "kwl-spl-def" or "kwl-live"
			local cand_tag = is_shunt and ("spl-" .. prev_id) or ("kwl-live-" .. prev_id)
			local sel_obj = pmap[sel_name]
			if type(sel_obj) == "table" and type(sel_obj.all) == "table" then
				for _, item in ipairs(sel_obj.all) do
					if item == cand_tag or item == prev_id or item:sub(1, #cand_tag + 1) == (cand_tag .. ":") then
						local _, rc_put = clash_api_request("PUT", "/proxies/" .. api.UrlEncode(sel_name), { name = item })
						if rc_put == 204 or rc_put == 200 then
							rolled_back = true
							if not is_shunt then
								api.set_cache_var("ACL_GLOBAL_node", prev_id)
							end
						end
						break
					end
				end
			end
		end
	end

	http_write_json({
		ok = true,
		verified = false,
		rolled_back = rolled_back,
		restored_id = prev_id,
		restored_remark = prev_rmk,
	})
end

local function outbound_ledger_data()
	local g_on = (uci_get("@global[0]", "enabled") == "1")
	local fo_en = (uci_get("@global[0]", "failover_enable") == "1")
	local fo_int = tonumber(uci_get("@global[0]", "failover_testing_time") or 30) or 30
	local auto_det = tostring(uci_get("@global_other[0]", "auto_detection_time") or "0")
	local rule_auto = (uci_get("@global_rules[0]", "auto_update") == "1")
	local sub_cnt, sub_auto_cnt = 0, 0
	uci_foreach("subscribe_list", function(s)
		sub_cnt = sub_cnt + 1
		if s.auto_update == "1" then sub_auto_cnt = sub_auto_cnt + 1 end
	end)
	local ut_groups = 0
	uci_foreach("nodes", function(n)
		if n.protocol == "_urltest" then ut_groups = ut_groups + 1 end
	end)

	local items = {
		{
			id = "overview_probe",
			title = i18n.translate("Overview Exit GeoIP & Site Latency"),
			trigger = i18n.translate("On Overview Open (Pausable via Manual Probe Mode)"),
			targets = "ip-api.com / ipwho.is / ip.sb / 1.1.1.1 / Baidu / Google / GitHub",
			exit_path = "proxy_and_direct",
			state = g_on and "on_open" or "idle",
			note = i18n.translate("Zero background traffic when LuCI is closed; click ⏸ on Overview to require manual click."),
			jump_url = api.url("settings"),
		},
		{
			id = "nodelist_autoping",
			title = i18n.translate("Node List Auto TCPing"),
			trigger = (auto_det == "tcping") and i18n.translate("On Node List Open (Cached 2.5m)") or i18n.translate("Manual Click Only"),
			targets = i18n.translate("Configured Proxy Entry IP:Port (DIRECT_GID)"),
			exit_path = "direct_wan",
			state = (auto_det == "tcping") and "active" or "manual",
			note = i18n.translate("Tests entry server TCP reachability directly from WAN without leaking domains."),
			jump_url = api.url("node_list"),
		},
		{
			id = "singbox_urltest",
			title = i18n.translate("Sing-Box URLTest / Fallback Group Probe"),
			trigger = (g_on and ut_groups > 0) and i18n.translate("Every 3m while Group Has Active Traffic (Idle-Paused after 30m)") or i18n.translate("Standby"),
			targets = "gstatic.com/generate_204",
			exit_path = "proxy_tunnel",
			state = (g_on and ut_groups > 0) and "active" or "off",
			note = string.format(i18n.translate("%d automatic policy group(s) configured; probes pause automatically when LAN is idle."), ut_groups),
			jump_url = api.url("node_list"),
		},
		{
			id = "smart_failover",
			title = i18n.translate("Smart Optimal / Failover Watchdog"),
			trigger = (g_on and fo_en) and string.format(i18n.translate("Every %ds Background Health Loop"), fo_int) or i18n.translate("Disabled"),
			targets = "gstatic.com/generate_204 · cloudflare.com",
			exit_path = "proxy_tunnel",
			state = (g_on and fo_en) and "active" or "off",
			note = i18n.translate("Guards primary outbound against silent tunnel blackholes and feeds 48h /tmp stability sparkline."),
			jump_url = api.url("failover"),
		},
		{
			id = "cron_rules",
			title = i18n.translate("Scheduled Rule-Set & Geo Cache Sync"),
			trigger = rule_auto and i18n.translate("Scheduled Cron (HTTP ETag 304 Conditional)") or i18n.translate("Manual Sync Only"),
			targets = "GitHub / jsDelivr / Configured Rule Feeds",
			exit_path = g_on and "proxy_tunnel" or "direct_wan",
			state = rule_auto and "active" or "manual",
			note = i18n.translate("Uses ETag/If-Modified-Since in /tmp to skip flash writes when upstream files are unchanged."),
			jump_url = api.url("rule"),
		},
		{
			id = "cron_subs",
			title = i18n.translate("Scheduled Subscription Node Sync"),
			trigger = (sub_auto_cnt > 0) and string.format(i18n.translate("Scheduled Cron (%d/%d Feeds Auto-Enabled)"), sub_auto_cnt, sub_cnt) or i18n.translate("Manual Sync Only"),
			targets = i18n.translate("User-Configured Airport Subscription URLs"),
			exit_path = "configurable",
			state = (sub_auto_cnt > 0) and "active" or "manual",
			note = i18n.translate("Each subscription feed independently selects Direct WAN or Proxy Tunnel download path."),
			jump_url = api.url("node_list") .. "?tab=overview",
		},
	}

	http_write_json({
		ok = true,
		items = items,
	})
end

M.entry_exit_chain_info = entry_exit_chain_info
M.dual_stack_exit_probe = dual_stack_exit_probe
M.repair_degraded_rulesets = repair_degraded_rulesets
M.verify_hot_switch = verify_hot_switch
M.outbound_ledger_data = outbound_ledger_data

return M
