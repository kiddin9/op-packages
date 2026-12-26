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

local function show_menu()
	api.sh_uci_del(c_config, "@global[0]", "hide_from_luci", true)
	api.flush_luci_menu_cache()
	http.redirect(api.url())
end

local function hide_menu()
	api.sh_uci_set(c_config, "@global[0]", "hide_from_luci", "1", true)
	api.flush_luci_menu_cache()
	http.redirect(luci.dispatcher.build_url("admin", "status", "overview"))
end

local function flush_menu_cache()
	api.flush_luci_menu_cache()
	http_write_json({
		ok = true,
		server_menu_visible = api.is_server_menu_visible(),
	})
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
	local node_on = (uci_get("@global[0]", "log_node") == "1")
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

local function log_center_toggle()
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
		luci.sys.call("(/etc/init.d/kwall restart) </dev/null >/dev/null 2>&1 &")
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

local function get_ip_geo_info()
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
	local has_flag = (flag ~= "un") and (fs.access("/www/luci-static/kwall/flags/" .. flag .. ".svg") and true or false) or false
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
		has_flag = has_flag,
		country = (cc and get_country_name(cc)) or api_country or (cc or "Unknown"),
		ip = ip_val,
		isp = isp_val
	}
end

local function check_ip()
	http_write_json(get_ip_geo_info())
end

local function index_status()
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
	e.last_reload = api.get_last_reload_info()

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
				eff_def = require("luci.kwall.util_simple_shunt").get_effective_default_node(nsec)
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

local function socks_status()
	local e = {}
	local index = http.formvalue("index")
	local id = http.formvalue("id")
	e.index = index
	local valid_id = (type(id) == "string" and id:match("^[%w_%-]+$") ~= nil)
	e.socks_status = valid_id and (luci.sys.call(string.format("busybox pgrep -af '%s/bin/' 2>/dev/null | grep -v -E 'acl/|acl_' | grep -q -E '/%s(\.json|\+http\.json|_http\.json)'", appname, id)) == 0) or false
	local use_http = valid_id and uci_get(id, "http_port") or 0
	e.use_http = 0
	e.http_status = false
	if valid_id and (tonumber(use_http) or 0) > 0 then
		e.use_http = 1
		e.http_status = luci.sys.call(string.format("busybox pgrep -af '%s/bin/' 2>/dev/null | grep -v -E 'acl/|acl_' | grep -q -E '/%s(\+http\.json|_http\.json)'", appname, id)) == 0
	end
	http_write_json(e)
end

local function connect_status()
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
	local body_tmp = is_ai_api_probe and ("/tmp/kwl_probe_" .. api.gen_random_char(6)) or "/dev/null"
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

local _has_tcping_cached = nil
local function has_tcping_bin()
	if _has_tcping_cached == nil then
		_has_tcping_cached = (fs.access("/usr/bin/tcping") or fs.access("/bin/tcping") or api.finded_com("tcping")) and true or false
	end
	return _has_tcping_cached
end

local function ping_node()
	local index = http.formvalue("index")
	local address = http.formvalue("address")
	local port = http.formvalue("port")
	local type = http.formvalue("type") or "icmp"
	local e = {}
	e.index = index
	if address and address ~= "" then
		if type == "tcping" and tonumber(port) and has_tcping_bin() then
			if api.is_ipv6(address) then
				address = api.get_ipv6_only(address)
			end
			local _, result = api.exec_call_as_direct(string.format("tcping -q -c 1 -i 1 -t 2 -p %d %s 2>&1 | grep -o 'time=[0-9]*' | awk -F '=' '{print $2}' 2>/dev/null", tonumber(port), util.shellquote(address)))
			e.ping = result
		else
			local _, result = api.exec_call_as_direct("ping -c 1 -W 1 " .. util.shellquote(address) .. " 2>&1 | grep -o 'time=[0-9]*' | awk -F '=' '{print $2}' 2>/dev/null")
			e.ping = result
		end
	end
	http_write_json(e)
end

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

M.show_menu = show_menu
M.hide_menu = hide_menu
M.flush_menu_cache = flush_menu_cache
M.get_now_use_node = get_now_use_node
M.failover_status = failover_status
M.failover_action = failover_action
M.get_socks_log = get_socks_log
M.clear_log = clear_log
M.log_center_data = log_center_data
M.log_center_toggle = log_center_toggle
M.check_ip = check_ip
M.index_status = index_status
M.socks_status = socks_status
M.connect_status = connect_status
M.ping_node = ping_node
M.urltest_node = urltest_node

return M
