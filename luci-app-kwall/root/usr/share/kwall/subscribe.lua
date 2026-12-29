#!/usr/bin/lua

------------------------------------------------
-- @author William Chan <root@williamchan.me>
------------------------------------------------
require 'luci.util'
require 'luci.jsonc'
require 'luci.sys'
local api = require "luci.kwall.api"
local c_config = api.c_config
local datatypes = api.datatypes

loadfile("/usr/share/kwall/clash_subconverter.lua")()

local split = api.split
local base64Decode = api.base64Decode
local jsonParse, jsonStringify = api.jsonc.parse, api.jsonc.stringify
local UrlEncode, UrlDecode = api.UrlEncode, api.UrlDecode
local fs = api.fs
local uci, uci_get, uci_set, uci_del, uci_foreach, uci_save = api.uci, api.uci_get_c, api.uci_set_c, api.uci_del_c, api.uci_foreach_c, api.uci_save_c

-- these global functions are accessed all the time by the event handler
-- so caching them is worth the effort
local tinsert = table.insert
local ssub, slen, schar, sbyte, sformat, sgsub = string.sub, string.len, string.char, string.byte, string.format, string.gsub

-- [[ 逻辑锁 Start ]] --
if not arg[1] then os.exit(0) end
local is_manual_session = (arg[1] == "start" and arg[3] == "manual")
local SUB_LOG_FILE = api.CACHE_PATH .. "/sub_manual.log"
local SUB_STATE_FILE = api.CACHE_PATH .. "/sub_manual.state"

local function write_sub_state(st)
	if not is_manual_session then return end
	fs.mkdirr(api.CACHE_PATH)
	fs.writefile(SUB_STATE_FILE, st .. "|" .. tostring(os.time()))
end

local function append_sub_log(msg)
	if not is_manual_session then return end
	local clean = tostring(msg or ""):gsub("%s+$", "")
	if clean == "" then return end
	fs.mkdirr(api.CACHE_PATH)
	local f = io.open(SUB_LOG_FILE, "a")
	if f then
		f:write(os.date("%Y-%m-%d %H:%M:%S ") .. clean .. "\n")
		f:close()
	end
end

-- Both update scripts use the same lockf lock; the kernel releases it on exit.
local update_lock = api.nixio.open(api.LOCK_PREFIX .. "_sub_rule.lock", api.nixio.open_flags("rdwr", "creat"))
if not update_lock then
	api.log("无法打开订阅/规则更新锁，退出。")
	append_sub_log("无法打开订阅/规则更新锁，退出。")
	write_sub_state("error")
	os.exit(1)
end
-- Scheduled updates wait for the lock; manual requests may skip a busy lock.
if not update_lock:lock("tlock") then
	if arg[3] ~= "cron" then
		local holder = update_lock:read(1) or ""
		api.log("订阅或规则更新正在运行，本次请求跳过。")
		if holder ~= "s" then
			append_sub_log("规则更新正在后台运行，本次订阅请求跳过，请稍候再试。")
			write_sub_state("error")
		end
		os.exit(0)
	end
	local running = ({s = "订阅", r = "规则更新"})[update_lock:read(1)] or "订阅/规则更新"
	update_lock:seek(0)
	api.log("[" .. running .. "]实例正在运行，[订阅]进入队列等待...")
	if not update_lock:lock("lock") then
		api.log("无法取得更新锁，计划任务失败。")
		os.exit(1)
	end
end
-- Record the running task in the same file: s = subscription, r = rule update.
update_lock:write("s")
update_lock:seek(0)
if is_manual_session then
	fs.mkdirr(api.CACHE_PATH)
	fs.writefile(SUB_LOG_FILE, "")
	write_sub_state("running")
end
api.uci:revert(c_config)
math.randomseed(os.time() + math.floor(os.clock() * 1000))
local restart_required = false
local active_outbound_changed = false
local quick_start = arg[4] == "quickstart"
local sub_total_cnt, sub_ok_cnt, sub_fail_cnt = 0, 0, 0
-- [[ 逻辑锁 End ]] --

local has_singbox = api.finded_com("sing-box")
local DEFAULT_ALLOWINSECURE = true
-- 展开 DynamicList 每行中的关键字，保留原有空格并忽略空项和重复项。
local function split_filter_keywords(list)
	local keywords, seen = {}, {}
	if type(list) == "string" then list = {list} end
	for _, row in ipairs(list or {}) do
		for keyword in row:gmatch("[^|]+") do
			if not seen[keyword] then
				seen[keyword] = true
				keywords[#keywords + 1] = keyword
			end
		end
	end
	return keywords
end

local function derive_keyword_mode(explicit_mode, d_list, k_list)
	if explicit_mode == "0" or explicit_mode == "1" or explicit_mode == "2" or explicit_mode == "3" or explicit_mode == "4" then
		return explicit_mode
	end
	if #d_list > 0 and #k_list > 0 then return "4"
	elseif #d_list > 0 then return "1"
	elseif #k_list > 0 then return "2"
	end
	return "0"
end

local _g_discard = split_filter_keywords(uci_get("@global_subscribe[0]", "filter_discard_list"))
local _g_keep = split_filter_keywords(uci_get("@global_subscribe[0]", "filter_keep_list"))
local DEFAULT_FILTER_KEYWORD = {
	mode = derive_keyword_mode(uci_get("@global_subscribe[0]", "filter_keyword_mode"), _g_discard, _g_keep),
	discard_list = _g_discard,
	keep_list = _g_keep
}
-- 每个订阅只准备一次过滤配置，5 / 未设置时继承全局。

local COUNTRY_KEYWORDS_MAP = {
	HK = { "HK", "HONG KONG", "HONGKONG", "香港", "港" },
	TW = { "TW", "TAIWAN", "台湾", "台灣", "台" },
	JP = { "JP", "JAPAN", "TOKYO", "OSAKA", "日本", "东京", "大阪" },
	SG = { "SG", "SINGAPORE", "新加坡", "狮城" },
	US = { "US", "USA", "UNITED STATES", "美国", "美國", "洛杉矶", "硅谷", "西雅图" },
	KR = { "KR", "KOREA", "SEOUL", "韩国", "韓國", "首尔" },
	GB = { "GB", "UK", "BRITAIN", "LONDON", "英国", "英國", "伦敦" },
	DE = { "DE", "GERMANY", "FRANKFURT", "德国", "德國", "法兰克福" },
	FR = { "FR", "FRANCE", "PARIS", "法国", "法國", "巴黎" },
	NL = { "NL", "NETHERLANDS", "AMSTERDAM", "荷兰", "荷蘭" },
	RU = { "RU", "RUSSIA", "MOSCOW", "俄罗斯", "俄羅斯", "莫斯科" },
	IN = { "IN", "INDIA", "印度" },
	AU = { "AU", "AUSTRALIA", "SYDNEY", "澳大利亚", "澳洲", "悉尼" },
	CA = { "CA", "CANADA", "TORONTO", "加拿大" },
	MY = { "MY", "MALAYSIA", "马来西亚", "大马" },
	TH = { "TH", "THAILAND", "泰国" },
	TR = { "TR", "TURKEY", "土耳其" },
	AR = { "AR", "ARGENTINA", "阿根廷" },
}

local function parse_sub_country_rules(expr)
	local s = api.trim(tostring(expr or "")):upper()
	if s == "" then return nil end
	local keep, drop = {}, {}
	local has_keep, has_drop = false, false
	for tok in s:gmatch("[^,%s;|]+") do
		local neg = false
		if tok:sub(1, 1) == "!" or tok:sub(1, 1) == "-" then
			neg = true
			tok = tok:sub(2)
		end
		if tok == "UK" then tok = "GB" end
		if tok:match("^[A-Z][A-Z]$") then
			if neg then drop[tok] = true; has_drop = true
			else keep[tok] = true; has_keep = true end
		end
	end
	if not has_keep and not has_drop then return nil end
	return { keep = keep, drop = drop, has_keep = has_keep, has_drop = has_drop }
end

local function remark_matches_cc(rmk_up, cc)
	local kws = COUNTRY_KEYWORDS_MAP[cc]
	if kws then
		for _, kw in ipairs(kws) do
			if kw:match("^[A-Z]+$") then
				if rmk_up:find("%f[%a]" .. kw .. "%f[%A]") then return true end
			else
				if rmk_up:find(kw, 1, true) then return true end
			end
		end
	else
		if rmk_up:find("%f[%a]" .. cc .. "%f[%A]") then return true end
	end
	return false
end

local function passes_country_rules(remark_str, crules)
	if not crules then return true end
	local up = tostring(remark_str or ""):upper()
	if crules.has_drop then
		for cc, _ in pairs(crules.drop) do
			if remark_matches_cc(up, cc) then return false end
		end
	end
	if crules.has_keep then
		for cc, _ in pairs(crules.keep) do
			if remark_matches_cc(up, cc) then return true end
		end
		return false
	end
	return true
end

local function prepare_keyword_filter(sub_cfg)
	local mode = sub_cfg and sub_cfg.filter_keyword_mode
	if mode == "0" or mode == "1" or mode == "2" or mode == "3" or mode == "4" then
		return {
			mode = mode,
			discard_list = split_filter_keywords(sub_cfg.filter_discard_list),
			keep_list = split_filter_keywords(sub_cfg.filter_keep_list),
			country_rules = parse_sub_country_rules(sub_cfg and sub_cfg.country_filter)
		}
	end
	local cf = parse_sub_country_rules(sub_cfg and sub_cfg.country_filter)
	if cf then
		return {
			mode = DEFAULT_FILTER_KEYWORD.mode,
			discard_list = DEFAULT_FILTER_KEYWORD.discard_list,
			keep_list = DEFAULT_FILTER_KEYWORD.keep_list,
			country_rules = cf,
		}
	end
	return DEFAULT_FILTER_KEYWORD
end

local function match_filter_keywords(value, keywords)
	for _, keyword in ipairs(keywords) do
		if value:find(keyword, 1, true) then
			return true
		end
	end
	return false
end

local function has_unexempted_discard(value, discard_list, keep_list)
	for _, dk in ipairs(discard_list) do
		if value:find(dk, 1, true) then
			local exempted = false
			for _, kk in ipairs(keep_list) do
				if value:find(kk, 1, true) and kk:find(dk, 1, true) then
					exempted = true
					break
				end
			end
			if not exempted then
				return true
			end
		end
	end
	return false
end

-- 节点解析出备注后，再按当前订阅的配置判断是否丢弃。
local function is_filter_keyword(filter, value)
	if filter and filter.country_rules and not passes_country_rules(value, filter.country_rules) then return true end
	if filter.mode == "1" then
		return match_filter_keywords(value, filter.discard_list)
	elseif filter.mode == "2" then
		return not match_filter_keywords(value, filter.keep_list)
	elseif filter.mode == "3" then
		return match_filter_keywords(value, filter.discard_list) and not match_filter_keywords(value, filter.keep_list)
	elseif filter.mode == "4" then
		if not match_filter_keywords(value, filter.keep_list) then
			return true
		end
		return has_unexempted_discard(value, filter.discard_list, filter.keep_list)
	end
	return false
end

local nodeResult = {} -- update result
local isDebug = false
local log_buffer = nil

local log = function(...)
	if log_buffer then
		local n = select("#", ...)
		tinsert(log_buffer, n == 1 and (...) or table.concat({...}, " "))
	elseif isDebug == true then
		local result = os.date("%Y-%m-%d %H:%M:%S: ") .. table.concat({...}, " ")
		print(result)
	else
		api.log(...)
		if is_manual_session then
			append_sub_log(table.concat({...}, " "))
		end
	end
end

local function flush_log_buffer()
	local buffered = log_buffer
	log_buffer = nil
	for _, msg in ipairs(buffered or {}) do
		log(msg)
	end
end

local nodes_table = {}
for k, e in ipairs(api.get_valid_nodes()) do
	if e.node_type == "normal" then
		nodes_table[#nodes_table + 1] = e
	end
end

-- 获取各项动态配置的当前服务器，可以用 get 和 set， get必须要获取到节点表
local CONFIG = {}
do
	if true then
		local szType = "@global[0]"
		local option = "node"
		local node_id = uci_get(szType, option)
		CONFIG[#CONFIG + 1] = {
			log = true,
			remarks = "全局节点",
			currentNode = (function(id)
				local section = id and uci_get(id) or nil
				if not section then return nil end
				if section[".type"] == "socks" then
					return { Socks = id }
				end
				return section
			end)(node_id),
			set = function(o, server)
				uci_set(szType, option, server)
				o.newNodeId = server
			end
		}
	end

	do
		local fo_nodes = uci_get("@global[0]", "failover_backup_nodes")
		if type(fo_nodes) == "table" and #fo_nodes > 0 then
			local flag = "故障转移备用节点列表"
			local currentNodes, newNodes = {}, {}
			for k, fn_id in ipairs(fo_nodes) do
				local sec = fn_id and uci_get(fn_id) or {}
				if sec[".type"] == "nodes" then
					currentNodes[#currentNodes + 1] = {
						log = false,
						remarks = flag .. "[" .. k .. "]",
						currentNode = sec,
						set = function(o, server)
							if server and server ~= "nil" then
								table.insert(o.newNodes, server)
							end
						end
					}
				end
			end
			CONFIG[#CONFIG + 1] = {
				remarks = flag,
				currentNodes = currentNodes,
				newNodes = newNodes,
				set = function(o, newNodes)
					if o then
						uci_set("@global[0]", "failover_backup_nodes", newNodes or o.newNodes or {})
					end
				end
			}
		end
	end

	if true then
		local i = 0
		local option = "node"
		uci_foreach("socks", function(t)
			i = i + 1
			local id = t[".name"]
			local node_id = t[option]
			CONFIG[#CONFIG + 1] = {
				log = true,
				id = id,
				remarks = "Socks节点列表[" .. i .. "]",
				currentNode = node_id and uci_get(node_id) or nil,
				set = function(o, server)
					if not server or server == "" then
						if #nodes_table > 0 then
							server = nodes_table[1][".name"]
						end
					end
					uci_set(t[".name"], option, server)
					o.newNodeId = server
				end
			}
			if t.autoswitch_backup_node and #t.autoswitch_backup_node > 0 then
				local flag = "Socks节点列表[" .. i .. "]备用节点的列表"
				local currentNodes = {}
				local newNodes = {}
				for k, asb_node_id in ipairs(t.autoswitch_backup_node) do
					if asb_node_id then
						local currentNode = uci_get(asb_node_id) or {}
						if currentNode[".type"] == "nodes" then
							currentNodes[#currentNodes + 1] = {
								log = true,
								remarks = flag .. "[" .. k .. "]",
								currentNode = currentNode,
								set = function(o, server)
									if server and server ~= "nil" then
										table.insert(o.newNodes, server)
									end
								end
							}
						end
					end
				end
				CONFIG[#CONFIG + 1] = {
					remarks = flag,
					currentNodes = currentNodes,
					newNodes = newNodes,
					set = function(o, newNodes)
						if o then
							if not newNodes then newNodes = o.newNodes end
							uci_set(id, "autoswitch_backup_node", newNodes or {})
						end
					end
				}
			end
		end)
	end

	uci_foreach("simple_shunt_rule", function(r)
		local rid = r[".name"]
		local r_label = r.remarks or rid
		if r.fallback_nodes then
			local cur_nodes, new_nodes = {}, {}
			for _, fn in pairs(r.fallback_nodes) do
				local sec = uci_get(fn) or {}
				if sec[".type"] == "nodes" or sec[".type"] == "socks" then
					cur_nodes[#cur_nodes + 1] = {
						log = false,
						node = fn,
						currentNode = sec[".type"] == "socks" and { Socks = fn } or sec,
						remarks = fn,
						set = function(o, server)
							if o and server and server ~= "nil" then
								table.insert(o.newNodes, server)
							end
						end
					}
				end
			end
			CONFIG[#CONFIG + 1] = {
				remarks = "简洁分流[" .. r_label .. "]后备节点",
				currentNodes = cur_nodes,
				newNodes = new_nodes,
				set = function(o, newNodes)
					if o then
						uci_set(rid, "fallback_nodes", newNodes or o.newNodes or {})
					end
				end
			}
		end
		for _, opt in ipairs({ { "node", "主节点" }, { "proxy_tag", "前置代理" } }) do
			local nid = r[opt[1]]
			if nid and not nid:find("^_") then
				local sec = uci_get(nid) or {}
				if sec[".type"] == "nodes" then
					CONFIG[#CONFIG + 1] = {
						log = false,
						currentNode = sec,
						remarks = "简洁分流[" .. r_label .. "]" .. opt[2],
						set = function(o, server)
							if server and server ~= "" then
								uci_set(rid, opt[1], server)
								o.newNodeId = server
							end
						end,
						delete = function(o)
							if opt[1] == "proxy_tag" then
								uci_del(rid, "proxy_tag")
							else
								local fbs = uci:get_list(c_config, rid, "fallback_nodes") or {}
								if #fbs > 0 then
									local promoted = table.remove(fbs, 1)
									uci_set(rid, "node", promoted)
									uci_set(rid, "fallback_nodes", fbs)
								else
									uci_set(rid, "node", "_default")
								end
							end
						end
					}
				end
			end
		end
	end)

	uci_foreach("nodes", function(node)
		local node_id = node[".name"]
		if node.protocol and node.protocol == '_shunt' then
			local rules = {
				{ [".name"] = "default_node", remarks = "默认" },
				{ [".name"] = "default_proxy_tag", remarks = "默认 前置代理" },
			}

			if node.default_fallback_nodes then
				local dfb_cur, dfb_new = {}, {}
				for _, fn in pairs(node.default_fallback_nodes) do
					local sec = uci_get(fn) or {}
					if sec[".type"] == "nodes" or sec[".type"] == "socks" then
						dfb_cur[#dfb_cur + 1] = {
							log = false,
							node = fn,
							currentNode = sec[".type"] == "socks" and { Socks = fn } or sec,
							remarks = fn,
							set = function(o, server)
								if o and server and server ~= "nil" then
									table.insert(o.newNodes, server)
								end
							end
						}
					end
				end
				CONFIG[#CONFIG + 1] = {
					remarks = "简洁分流默认后备节点",
					currentNodes = dfb_cur,
					newNodes = dfb_new,
					set = function(o, newNodes)
						if o then uci_set(node_id, "default_fallback_nodes", newNodes or o.newNodes or {}) end
					end
				}
			end

			for k, e in pairs(rules) do
				local _node_id = node[e[".name"]] or nil
				if _node_id and not _node_id:find("^_") then
					local section = uci_get(_node_id) or {}
					if section[".type"] == "nodes" then
						local function do_del()
							if e[".name"] == "default_node" then
								local dfbs = uci:get_list(c_config, node_id, "default_fallback_nodes") or {}
								if #dfbs > 0 then
									local promoted = table.remove(dfbs, 1)
									uci_set(node_id, "default_node", promoted)
									uci_set(node_id, "default_fallback_nodes", dfbs)
								else
									uci_del(node_id, "default_node")
								end
							else
								uci_del(node_id, e[".name"])
							end
						end
						CONFIG[#CONFIG + 1] = {
							log = false,
							currentNode = section,
							remarks = "简洁分流" .. tostring(e.remarks or e[".name"] or "") .. "节点",
							set = function(o, server)
								if not server or server == "" then
									do_del()
									return
								end
								uci_set(node_id, e[".name"], server)
								o.newNodeId = server
							end,
							delete = function(o)
								do_del()
							end
						}
					end
				end
			end
		elseif node.protocol and node.protocol == '_urltest' then
			local flag = "Sing-Box URLTest节点[" .. node_id .. "]列表"
			local currentNodes = {}
			local newNodes = {}
			if node.urltest_node then
				for k, u_node_id in pairs(node.urltest_node) do
					currentNodes[#currentNodes + 1] = {
						log = true,
						node = u_node_id,
						currentNode = (function()
							local section = uci_get(u_node_id) or {}
							if section[".type"] == "socks" then
								return { Socks = u_node_id }
							end
							return section
						end)(),
						remarks = u_node_id,
						set = function(o, server)
							if o and server and server ~= "nil" then
								table.insert(o.newNodes, server)
							end
						end
					}
				end
			end
			CONFIG[#CONFIG + 1] = {
				remarks = flag,
				currentNodes = currentNodes,
				newNodes = newNodes,
				set = function(o, newNodes)
					if o then
						if not newNodes then newNodes = o.newNodes end
						uci_set(node_id, "urltest_node", newNodes or {})
					end
				end
			}
		else
			--前置代理节点
			local currentNode = uci_get(node_id) or nil
			if currentNode and currentNode.preproxy_node then
				local section = uci_get(currentNode.preproxy_node) or {}
				if section[".type"] == "nodes" then
					CONFIG[#CONFIG + 1] = {
						log = true,
						id = node_id,
						remarks = "节点[" .. node_id .. "]前置代理节点",
						currentNode = uci_get(currentNode.preproxy_node) or nil,
						set = function(o, server)
							uci_set(node_id, "preproxy_node", server)
							o.newNodeId = server
						end,
						delete = function(o)
							uci_del(node_id, "preproxy_node")
						end
					}
				end
			end
			--落地节点
			local currentNode = uci_get(node_id) or nil
			if currentNode and currentNode.to_node then
				local section = uci_get(currentNode.to_node) or {}
				if section[".type"] == "nodes" then
					CONFIG[#CONFIG + 1] = {
						log = true,
						id = node_id,
						remarks = "节点[" .. node_id .. "]落地节点",
						currentNode = uci_get(currentNode.to_node) or nil,
						set = function(o, server)
							uci_set(node_id, "to_node", server)
							o.newNodeId = server
						end,
						delete = function(o)
							uci_del(node_id, "to_node")
						end
					}
				end
			end
		end
	end)

	for k, v in pairs(CONFIG) do
		if v.currentNodes and type(v.currentNodes) == "table" then
			for kk, vv in pairs(v.currentNodes) do
				if vv.currentNode == nil then
					CONFIG[k].currentNodes[kk] = nil
				end
			end
		else
			if v.currentNode == nil then
				if v.delete then
					v.delete()
				end
				CONFIG[k] = nil
			end
		end
	end
end

-- 取机场信息（剩余流量、到期时间）与上次拉取状态
local subscribe_info = {}
local subscribe_status = {}
local function get_subscribe_info(cfgid, value)
	if type(cfgid) ~= "string" or cfgid == "" or type(value) ~= "string" then
		return
	end
	local info = subscribe_info[cfgid]
	if info and info.expired_date and info.expired_date ~= "" and info.rem_traffic and info.rem_traffic ~= "" then
		return
	end
	value = value:gsub("%s+", "")
	local date_patterns = {"套餐到期：(.+)", "过期时间：(.+)", "有效期至：(.+)", "到期时间：(.+)", "截止日期：(.+)"}
	local expired_date
	for _, p in ipairs(date_patterns) do expired_date = value:match(p) or expired_date end
	local rem_patterns = {"剩余流量：(.+)", "流量剩余：(.+)", "可用流量：(.+)", "套餐剩余：(.+)"}
	local rem_traffic
	for _, p in ipairs(rem_patterns) do rem_traffic = value:match(p) or rem_traffic end
	subscribe_info[cfgid] = subscribe_info[cfgid] or {expired_date = "", rem_traffic = ""}
	if expired_date then
		local function formatDate(str)
			local y, m, d = str:match("(%d%d%d%d)[-/]?(%d%d?)[-/]?(%d%d?)")
			if y and m and d then
				return y .. "." .. m .. "." .. d
			end
			return str
		end
		subscribe_info[cfgid]["expired_date"] = formatDate(expired_date)
	end
	if rem_traffic then
		subscribe_info[cfgid]["rem_traffic"] = rem_traffic
	end
end

-- 设置 ss 协议实现类型
local function set_ss_implementation(result)
	if has_singbox then
		result.type = 'sing-box'
		result.protocol = 'shadowsocks'
	else
		log("跳过 SS 节点，因未检测到 Sing-Box 核心程序。")
		return nil
	end
	return result
end

-- 拆分 URI 地址和端口，支持省略端口的 IPv6 地址，并去除路径。
local function parse_host_port(host_port, default_port)
	local authority = (host_port or ""):gsub("/.*$", "")
	local address, port = authority:match("^%[([^%]]+)%]:(.*)$")
	if not address then
		address = authority:match("^%[([^%]]+)%]$")
	end
	if not address then
		local _, colons = authority:gsub(":", "")
		if colons == 1 then
			address, port = authority:match("^([^:]+):(.*)$")
		else
			address = authority
		end
	end
	return address or authority, (port and port ~= "") and port or default_port
end

local CRYPTO_PLUS_SAFE_PARAMS = {
	pbk = true, ech = true, pqv = true, pcs = true, spki = true,
	pinsha256 = true, encryption = true, extra = true, seed = true,
	key = true, ["shadow-tls"] = true, fm = true,
	publickey = true, presharedkey = true, ["obfs-password"] = true, obfs_password = true,
}

local function parse_uri_query_params(qs, lower_keys)
	local params = {}
	if type(qs) ~= "string" or qs == "" then return params end
	for pair in qs:gmatch("[^&]+") do
		local eq = pair:find("=", 1, true)
		if eq and eq > 1 then
			local raw_k = UrlDecode(pair:sub(1, eq - 1)) or ""
			local k = lower_keys and raw_k:lower() or raw_k
			local raw_v = pair:sub(eq + 1)
			if CRYPTO_PLUS_SAFE_PARAMS[raw_k:lower()] then
				raw_v = raw_v:gsub("%+", "%%2B")
			end
			params[k] = UrlDecode(raw_v)
		end
	end
	return params
end

local function split_uri_userinfo_host_query(raw_part)
	local s = tostring(raw_part or "")
	local qpos = s:find("?", 1, true)
	local main_part = (qpos and s:sub(1, qpos - 1) or s):gsub("/+$", "")
	local query_part = qpos and s:sub(qpos + 1) or ""
	-- Split at the LAST '@' in main_part so passwords containing '@' are preserved intact
	local user_part, host_part = main_part:match("^(.*)@([^@]+)$")
	return user_part, (host_part or main_part), query_part
end

local function decode_xhttp_extra_json(raw_extra)
	if type(raw_extra) ~= "string" or raw_extra == "" then return nil, nil end
	local trimmed = api.trim(raw_extra)
	if trimmed:sub(1, 1) == "{" then
		local ok, tbl = pcall(jsonParse, trimmed)
		if ok and type(tbl) == "table" then return trimmed, tbl end
	end
	local dec = base64Decode(trimmed)
	if type(dec) == "string" and dec ~= "" and api.trim(dec):sub(1, 1) == "{" then
		local ok2, tbl2 = pcall(jsonParse, dec)
		if ok2 and type(tbl2) == "table" then return dec, tbl2 end
	end
	return trimmed, nil
end

local function normalize_vless_flow(flow_val)
	if type(flow_val) ~= "string" or flow_val == "" then return nil end
	local f = api.trim(flow_val)
	if f == "xtls-rprx-vision-udp443" then
		return "xtls-rprx-vision"
	end
	return f
end

local function apply_kcp_extra_params(result, params)
	if not params then return end
	if params.kcp_mtu and tonumber(params.kcp_mtu) then result.mkcp_mtu = tostring(tonumber(params.kcp_mtu)) end
	if params.kcp_tti and tonumber(params.kcp_tti) then result.mkcp_tti = tostring(tonumber(params.kcp_tti)) end
	if params.kcp_up and tonumber(params.kcp_up) then result.mkcp_uplinkCapacity = tostring(tonumber(params.kcp_up)) end
	if params.kcp_down and tonumber(params.kcp_down) then result.mkcp_downlinkCapacity = tostring(tonumber(params.kcp_down)) end
	if params.kcp_cong == "1" or params.kcp_cong == "true" then result.mkcp_congestion = "1" end
	if params.kcp_rbuf and tonumber(params.kcp_rbuf) then result.mkcp_readBufferSize = tostring(tonumber(params.kcp_rbuf)) end
	if params.kcp_wbuf and tonumber(params.kcp_wbuf) then result.mkcp_writeBufferSize = tostring(tonumber(params.kcp_wbuf)) end
end

local function parse_raw_http_list(value)
	if not value or value == "" then return nil end
	-- v2rayN shares RAW HTTP Host and Path lists as comma-separated strings.
	local items = type(value) == "string" and split(value, ",") or value
	if type(items) ~= "table" then return nil end
	local values = {}
	for _, item in ipairs(items) do
		item = api.trim(item)
		if item ~= "" then values[#values + 1] = item end
	end
	return #values > 0 and values or nil
end

-- 处理数据
local function processData(szType, content, add_mode, group, sub_cfg)
	local sub_allowinsecure = DEFAULT_ALLOWINSECURE
	if sub_cfg then
		sub_allowinsecure = (sub_cfg.allowInsecure == "1") and true or nil
	end
	local result = {
		timeout = 60,
		add_mode = add_mode, --0为手动配置,1为导入,2为订阅
		group = group
	}
	if szType == 'vmess' then
		if has_singbox then
			result.type = 'sing-box'
		else
			log("跳过 VMess 节点，因未检测到 Sing-Box 核心程序。")
			return nil
		end
		-- Support: (1) vmess://base64(json), (2) Xray RFC-3986 vmess://uuid@host:port?type=...&security=...#remarks, (3) Shadowrocket vmess://base64?remarks=...
		local info = jsonParse(content)
		if not info and content:find("@", 1, true) then
			local raw_vm = content
			local frag_rmk = ""
			local hpos = raw_vm:find("#", 1, true)
			if hpos then
				frag_rmk = UrlDecode(raw_vm:sub(hpos + 1)) or ""
				raw_vm = raw_vm:sub(1, hpos - 1)
			end
			local u_part, hp_part, q_part = split_uri_userinfo_host_query(raw_vm)
			if u_part and u_part ~= "" and hp_part and hp_part ~= "" then
				local qp = parse_uri_query_params(q_part, false)
				local uid_str = UrlDecode(u_part:gsub("%+", "%%2B"))
				local scy_val = qp.encryption or qp.security_method or "auto"
				if uid_str:find(":", 1, true) then
					local cpos = uid_str:find(":", 1, true)
					scy_val = uid_str:sub(1, cpos - 1)
					uid_str = uid_str:sub(cpos + 1)
				end
				local v_addr, v_port = parse_host_port(hp_part, "443")
				info = {
					id = uid_str,
					add = v_addr,
					port = v_port,
					ps = (frag_rmk ~= "") and frag_rmk or (qp.remarks or qp.remark or v_addr),
					aid = qp.alterId or qp.aid or "0",
					scy = scy_val,
					net = qp.type or "tcp",
					type = qp.headerType or "none",
					host = qp.host or qp.authority,
					path = qp.serviceName or qp.path,
					seed = qp.seed,
					key = qp.key,
					mode = qp.mode,
					extra = qp.extra,
					tls = (qp.security == "tls" or qp.tls == "1" or qp.tls == "tls") and "tls" or "",
					sni = qp.sni or qp.peer,
					alpn = qp.alpn,
					fp = qp.fp,
					ech = qp.ech,
					pcs = qp.pcs,
					spki = qp.spki,
					vcn = qp.vcn,
					allowInsecure = qp.allowInsecure or qp.allowinsecure or qp.insecure,
					tfo = qp.tfo,
					fm = qp.fm,
					detour = qp.detour,
					iface = qp.iface,
					no_udp = qp.no_udp,
				}
			end
		end
		if not info then
			-- vmess://base64(auto:uuid@host:port)?tfo=1&remark=xxx&&alterId=0&obfs=websocket&path=%2F&obfsParam=host (obfs ~= ws obfsParam={})
			if content:find("?", 1, true) then
				info = {}
				local Info = split(content:gsub("/%?", "?"), "%?")
				local sp = split(base64Decode(Info[1]), "@")
				local id_info = split(sp[1], ":")
				info.security = (#id_info > 1 and id_info[1] ~= "") and id_info[1] or "auto"
				info.id = id_info[#id_info]

				info.add, info.port = parse_host_port(sp[2], "443")

				local params = {}
				for _, v in pairs(split(Info[2], '&')) do
					local s = v:find("=", 1, true)
					if s and s > 1 then
						params[v:sub(1, s - 1)] = UrlDecode(v:sub(s + 1))
					end
				end
				info.ps = params.remark or params.remarks
				info.net = (params.obfs == "websocket") and "ws" or (params.obfs or "tcp")
				info.path = params.path
				info.aid = params.alterId or "0"
				info.tls = params.tls
				info.sni = params.peer
				info.tfo = params.tfo
				local op_info = jsonParse(params.obfsParam)
				if op_info then
					if op_info.header then info.type = op_info.header end
					if op_info.Host then info.host = op_info.Host end
				else
					info.host = params.obfsParam
				end
				info.allowinsecure = params.allowInsecure
			else
				log("跳过 VMess 节点，该节点 URI 格式无法解析。")
				return nil
			end
		end

		result.alter_id = info.aid
		result.address = info.add
		result.port = info.port
		result.protocol = 'vmess'
		result.uuid = info.id
		result.remarks = info.ps
		-- result.mux = 1
		-- result.mux_concurrency = 8

		info.path = (info.path and info.path ~= "") and info.path or nil

		if not info.net then info.net = "tcp" end
		info.net = string.lower(info.net)
		if info.net == "raw" then info.net = "tcp" end
		if info.net == "splithttp" then info.net = "xhttp" end
		if info.net == "kcp" then info.net = "mkcp" end
		if info.net == "h2" then
			info.net = "http"
			result.transport = "http"
		elseif info.net == "http" and tostring(info.tls or "") ~= "tls" and tostring(info.tls or "") ~= "1" then
			info.net = "tcp"
			info.type = "http"
			result.transport = "tcp"
		else
			result.transport = info.net
		end
		if info.net == 'ws' then
			result.ws_host = info.host
			result.ws_path = info.path
		end
		if info.net == "http" then
			result.http_host = parse_raw_http_list(info.host)
			result.http_path = info.path
		end
		if info.net == 'raw' or info.net == 'tcp' then
			if info.type and info.type ~= "http" then
				info.type = "none"
			end
			result.tcp_guise = info.type
			if result.tcp_guise == "http" then
				result.tcp_guise_http_host = parse_raw_http_list(info.host)
				result.tcp_guise_http_path = parse_raw_http_list(info.path)
			end
		end
		if info.net == 'kcp' or info.net == 'mkcp' then
			info.net = "mkcp"
			result.mkcp_guise = info.type
			result.mkcp_seed = info.seed
			apply_kcp_extra_params(result, info)
		end
		if info.net == 'quic' then
			result.quic_guise = info.type
			result.quic_key = info.key
			result.quic_security = info.security or info.securty
		end
		if info.net == 'grpc' then
			result.grpc_serviceName = info.path
		end
		if info.net == 'xhttp' then
			result.xhttp_host = info.host
			result.xhttp_path = info.path
			result.xhttp_mode = info.mode or "auto"
			local raw_ex_in = type(info.extra) == "table" and jsonStringify(info.extra) or (type(info.extra) == "string" and info.extra or nil)
			local extra_str, Data = decode_xhttp_extra_json(raw_ex_in)
			if extra_str and extra_str ~= "" then
				result.use_xhttp_extra = "1"
				result.xhttp_extra = api.base64Encode(extra_str)
				if type(Data) == "table" then
					local ex = Data.extra or Data.Extra or Data
					local dl = type(ex) == "table" and (ex.download or ex.downloadSettings or ex.DownloadSettings) or nil
					local address = type(dl) == "table" and (dl.server or dl.address or dl.Address) or nil
					result.download_address = (type(address) == "string" and address ~= "") and address:gsub("^%[", ""):gsub("%]$", "") or nil
				end
			end
		end
		if info.net == 'httpupgrade' then
			result.httpupgrade_host = info.host
			result.httpupgrade_path = info.path
		end
		result.security = info.security or info.scy or "auto"
		if info.tls == "tls" or info.tls == "1" then
			result.tls = "1"
			result.alpn = info.alpn
			if info.fp and info.fp ~= "" then
				result.utls = "1"
				result.fingerprint = info.fp
			end
			result.tls_serverName = (info.sni and info.sni ~= "") and info.sni or info.host
			result.tls_pinSHA256 = info.pcs
			result.tls_pubkeySHA256 = info.spki
			result.tls_CertByName = info.vcn
			local insecure = info.allowinsecure or info.allowInsecure or info.insecure
			result.tls_allowInsecure = (insecure == "1" or insecure == "0") and insecure or (sub_allowinsecure and "1" or "0")
		else
			result.tls = "0"
		end

		if info.ech and info.ech ~= "" then
			result.ech = "1"
			result.ech_config = info.ech
		end

		result.tcp_fast_open = info.tfo

		info.fm = (info.fm and info.fm ~= "") and UrlDecode(info.fm) or nil
		result.use_finalmask = (info.fm and info.fm ~= "") and "1" or nil
		result.finalmask = (info.fm and info.fm ~= "") and api.base64Encode(info.fm) or nil
		result._preproxy_tag = (info.detour and info.detour ~= "") and info.detour or nil
		if tostring(info.no_udp or "") == "1" then result.udp_disabled = "1" end
		result._bind_iface = (info.iface and info.iface ~= "") and info.iface or nil


	elseif szType == "ss" then
		result = set_ss_implementation(result)
		if not result then return nil end

		--SS-URI = "ss://" userinfo "@" hostname ":" port [ "/" ] [ "?" plugin ] [ "#" tag ]
		--userinfo = websafe-base64-encode-utf8(method  ":" password)
		--ss://YWVzLTEyOC1nY206dGVzdA@192.168.100.1:8888#Example1
		--ss://cmM0LW1kNTpwYXNzd2Q@192.168.100.1:8888/?plugin=obfs-local%3Bobfs%3Dhttp#Example2
		--ss://2022-blake3-aes-256-gcm:YctPZ6U7xPPcU%2Bgp3u%2B0tx%2FtRizJN9K8y%2BuKlW2qjlI%3D@192.168.100.1:8888#Example3
		--ss://2022-blake3-aes-256-gcm:YctPZ6U7xPPcU%2Bgp3u%2B0tx%2FtRizJN9K8y%2BuKlW2qjlI%3D@192.168.100.1:8888/?plugin=v2ray-plugin%3Bserver#Example3
		--ss://Y2hhY2hhMjAtaWV0Zi1wb2x5MTMwNTp0ZXN0@xxxxxx.com:443?type=ws&path=%2Ftestpath&host=xxxxxx.com&security=tls&fp=&alpn=h3%2Ch2%2Chttp%2F1.1&sni=xxxxxx.com#test-1%40ss
		--ss://Y2hhY2hhMjAtaWV0Zi1wb2x5MTMwNTp4eHh4eHhAeHh4eC54eHh4eC5jb206NTYwMDE#Hong%20Kong-01

		local idx_sp = content:find("#") or 0
		local alias = ""
		if idx_sp > 0 then
			alias = content:sub(idx_sp + 1, -1)
		end
		result.remarks = UrlDecode(alias)
		local info = content:sub(1, idx_sp - 1):gsub("/%?", "?")
		local params = {}
		if info:find("?", 1, true) then
			local find_index = info:find("?", 1, true)
			params = parse_uri_query_params(info:sub(find_index + 1), false)
			if params.plugin then
				local plugin_info = params.plugin
				local idx_pn = plugin_info:find(";")
				if idx_pn then
					result.plugin = plugin_info:sub(1, idx_pn - 1)
					result.plugin_opts = plugin_info:sub(idx_pn + 1, #plugin_info)
					-- 部分订阅 ShadowTLS 采用 SIP003
					result.plugin_opts = result.plugin_opts:gsub("^password=", "passwd=")
					result.plugin_opts = result.plugin_opts:gsub(";password=", ";passwd=")
					result.plugin_opts = result.plugin_opts:gsub("^version=([123])", "v%1=1")
					result.plugin_opts = result.plugin_opts:gsub(";version=([123])", ";v%1=1")
				else
					result.plugin = plugin_info
				end
			end
			if result.plugin and result.plugin == "simple-obfs" then
				result.plugin = "obfs-local"
			end
			info = info:sub(1, find_index - 1)
		end

		local raw_ss = UrlDecode(info:gsub("%+", "%%2B"))
		if not raw_ss:find("@", 1, true) then
			raw_ss = base64Decode(raw_ss)
		end
		local hostInfo = split(raw_ss, "@")
		if hostInfo and #hostInfo > 0 then
			local host_port = hostInfo[#hostInfo]
			-- SIP002 要求显式端口，不设置缺省值。
			result.address, result.port = parse_host_port(host_port)

			local userinfo = nil
			if #hostInfo > 2 then
				userinfo = {}
				for i = 1, #hostInfo - 1 do
					tinsert(userinfo, hostInfo[i])
				end
				userinfo = table.concat(userinfo, '@')
			else
				-- Plain SIP002 (e.g. Xray SS2022 method:base64psk@host:port) already contains ':'
				userinfo = (hostInfo[1] and hostInfo[1]:find(":", 1, true)) and hostInfo[1] or base64Decode(hostInfo[1])
			end
			local method, password
			if userinfo:find(":") then
				method = userinfo:sub(1, userinfo:find(":") - 1)
				password = userinfo:sub(userinfo:find(":") + 1, #userinfo)
			else
				password = hostInfo[1]  --一些链接用明文uuid做密码
			end

			local _method = (method or "none"):lower()
			method = (_method == "chacha20-poly1305" and "chacha20-ietf-poly1305") or
				(_method == "xchacha20-poly1305" and "xchacha20-ietf-poly1305") or _method

			result.method = method
			result.password = password
			result.uot = params.uot
			result.tcp_fast_open = params.tfo
			result.use_finalmask = (params.fm and params.fm ~= "") and "1" or nil
			result.finalmask = (params.fm and params.fm ~= "") and api.base64Encode(params.fm) or nil
			result._preproxy_tag = (params.detour and params.detour ~= "") and params.detour or nil
			result._bind_iface = (params.iface and params.iface ~= "") and params.iface or nil

			if result.plugin then
				if result.type == 'sing-box' then
					if result.plugin ~= "obfs-local" and result.plugin ~= "v2ray-plugin" and result.plugin ~= "shadow-tls" then
						result.error_msg = "Sing-Box 不支持 SS " .. result.plugin .. " 插件。"
					else
						result.plugin_enabled = "1"
						-- 部分订阅 ShadowTLS 采用 SIP003
						if result.plugin == "shadow-tls" then
							for item in (result.plugin_opts or ""):gmatch("[^;]+") do
								local key, value = item:match("^([^=]+)=(.*)$")
								if key then
									if key == "host" then result.shadowtls_serverName = value end
									if key == "passwd" then result.shadowtls_password = value end
								elseif item:match("^v[123]$") then
									result.shadowtls_version = item:sub(2)
								end
							end
							result.shadowtls = "1"
							result.plugin_opts = nil
							result.plugin_enabled = nil
						end
					end
				else
					result.plugin_enabled = "1"
				end
			end

			if params.type then
				params.type = string.lower(params.type)
				if params.type == "splithttp" then params.type = "xhttp" end
				if params.type == "raw" then params.type = "tcp" end
				if params.type == "h2" or params.type == "http" then
					params.type = "http"
					result.transport = "http"
				else
					result.transport = params.type
				end
				if result.type == "sing-box" then
					if params.type == 'ws' then
						result.ws_host = params.host
						result.ws_path = params.path
					end
					if params.type == "http" then
						result.transport = "http"
						result.http_host = (params.host and params.host ~= "") and { params.host } or nil
						result.http_path = params.path
					end
					if params.type == 'raw' or params.type == 'tcp' then
						result.tcp_guise = params.headerType or "none"
						if result.tcp_guise == "http" then
							result.tcp_guise_http_host = parse_raw_http_list(params.host)
							result.tcp_guise_http_path = parse_raw_http_list(params.path)
						end
					end
					if params.type == 'kcp' or params.type == 'mkcp' then
						result.transport = "mkcp"
						result.mkcp_guise = params.headerType or "none"
						result.mkcp_seed = params.seed
						apply_kcp_extra_params(result, params)
					end
					if params.type == 'quic' then
						result.quic_guise = params.headerType or "none"
						result.quic_key = params.key
						result.quic_security = params.quicSecurity or "none"
					end
					if params.type == 'grpc' then
						if params.path then result.grpc_serviceName = params.path end
						if params.serviceName then result.grpc_serviceName = params.serviceName end
						result.grpc_mode = params.mode or "gun"
					end
					if params.type == 'xhttp' then
						result.xhttp_host = params.host
						result.xhttp_path = params.path
						result.xhttp_mode = params.mode or "auto"
						result.use_xhttp_extra = (params.extra and params.extra ~= "") and "1" or nil
						result.xhttp_extra = (params.extra and params.extra ~= "") and api.base64Encode(params.extra) or nil
						local success, Data = pcall(jsonParse, params.extra)
						if success and type(Data) == "table" then
							local ex = Data.extra or Data.Extra or Data
							local dl = type(ex) == "table" and (ex.download or ex.downloadSettings or ex.DownloadSettings) or nil
							local address = type(dl) == "table" and (dl.server or dl.address or dl.Address) or nil
							result.download_address = (type(address) == "string" and address ~= "") and address:gsub("^%[", ""):gsub("%]$", "") or nil
						end
					end
					result.tls = "0"
					if params.security == "tls" or params.security == "reality" then
						result.tls = "1"
						result.tls_serverName = (params.sni and params.sni ~= "") and params.sni or params.host
						result.alpn = params.alpn
						if params.fp and params.fp ~= "" then
							result.utls = "1"
							result.fingerprint = params.fp
						end
						if params.ech and params.ech ~= "" then
							result.ech = "1"
							result.ech_config = params.ech
						end
						result.tls_pinSHA256 = params.pcs
						result.tls_pubkeySHA256 = params.spki
						result.tls_CertByName = params.vcn
						if params.security == "reality" then
							result.reality = "1"
							result.reality_publicKey = params.pbk or nil
							result.reality_shortId = params.sid or nil
							result.reality_spiderX = params.spx or nil
							result.use_mldsa65Verify = (params.pqv and params.pqv ~= "") and "1" or nil
							result.reality_mldsa65Verify = params.pqv or nil
							if params.rpq == "0" or params.rpq == "1" then result.reality_pq = params.rpq end
						end
					end
					local insecure = params.allowinsecure or params.allowInsecure or params.insecure
					result.tls_allowInsecure = (insecure == "1" or insecure == "0") and insecure or (sub_allowinsecure and "1" or "0")
					result.uot = params.uot or params.udp
				else
					result.error_msg = "请安装 Sing-Box 以支持 SS 传输层配置。"
				end
			end

			if params["shadow-tls"] then
				if result.type ~= "sing-box" then
					result.error_msg = tostring(result.type or "当前核心") .. " 不支持 shadow-tls 插件。"
				else
					-- 解析SS Shadow-TLS 专用参数
					local function parseShadowTLSParams(b64str, out)
						local ok, data = pcall(jsonParse, base64Decode(b64str))
						if not ok or type(data) ~= "table" then return end
						if type(out) == "table" then
							for k, v in pairs(data) do out[k] = v end
						end
					end

					if result.type == "sing-box" then
						local shadowtlsOpt = {}
						parseShadowTLSParams(params["shadow-tls"], shadowtlsOpt)
						if next(shadowtlsOpt) then
							result.shadowtls = "1"
							result.shadowtls_version = shadowtlsOpt.version or "1"
							result.shadowtls_password = shadowtlsOpt.password
							result.shadowtls_serverName = shadowtlsOpt.host
							if shadowtlsOpt.fingerprint then
								result.shadowtls_utls = "1"
								result.shadowtls_fingerprint = shadowtlsOpt.fingerprint or "chrome"
							end
						end
					end
				end
			end
		end
	elseif szType == "trojan" then
		if has_singbox then
			result.type = 'sing-box'
			result.protocol = 'trojan'
		else
			log("跳过 Trojan 节点，因未检测到 Sing-Box 核心程序。")
			return nil
		end

		local alias = ""
		if content:find("#") then
			local idx_sp = content:find("#")
			alias = content:sub(idx_sp + 1, -1)
			content = content:sub(0, idx_sp - 1)
		end
		result.remarks = UrlDecode(alias)
		if content:find("@", 1, true) then
			local u_part, host_port, q_part = split_uri_userinfo_host_query(content)
			result.password = UrlDecode((u_part or ""):gsub("%+", "%%2B"))
			local port = "443"
			local params = parse_uri_query_params(q_part, false)
			result.address, port = parse_host_port(host_port, port)
			result.port = port

			params.security = params.security or "tls"
			if params.security == "tls" or params.security == "reality" then
				result.tls = '1'
				result.tls_serverName = params.peer or params.sni or ""
				result.alpn = params.alpn
				if params.fp and params.fp ~= "" then
					result.utls = "1"
					result.fingerprint = params.fp
				end
				if params.security == "reality" then
					result.reality = "1"
					result.reality_publicKey = params.pbk or nil
					result.reality_shortId = params.sid or nil
					result.reality_spiderX = params.spx or nil
					result.use_mldsa65Verify = (params.pqv and params.pqv ~= "") and "1" or nil
					result.reality_mldsa65Verify = params.pqv or nil
					if params.rpq == "0" or params.rpq == "1" then result.reality_pq = params.rpq end
				end
				if params.ech and params.ech ~= "" then
					result.ech = "1"
					result.ech_config = params.ech
				end
				result.tls_pinSHA256 = params.pcs
				result.tls_pubkeySHA256 = params.spki
				result.tls_CertByName = params.vcn
				local insecure = params.allowinsecure or params.allowInsecure or params.insecure
				result.tls_allowInsecure = (insecure == "1" or insecure == "0") and insecure or (sub_allowinsecure and "1" or "0")
			end

			if not params.type then params.type = "tcp" end
			params.type = string.lower(params.type)
			if params.type == "splithttp" then params.type = "xhttp" end
			if params.type == "raw" then params.type = "tcp" end
			if params.type == "h2" or params.type == "http" then
				params.type = "http"
				result.transport = "http"
			else
				result.transport = params.type
			end
			if params.type == 'ws' then
				result.ws_host = params.host
				result.ws_path = params.path
			end
			if params.type == "http" then
				result.transport = "http"
				result.http_host = parse_raw_http_list(params.host)
				result.http_path = params.path
			end
			if params.type == 'raw' or params.type == 'tcp' then
				result.tcp_guise = params.headerType or "none"
				if result.tcp_guise == "http" then
					result.tcp_guise_http_host = parse_raw_http_list(params.host)
					result.tcp_guise_http_path = parse_raw_http_list(params.path)
				end
			end
			if params.type == 'kcp' or params.type == 'mkcp' then
				result.transport = "mkcp"
				result.mkcp_guise = params.headerType or "none"
				result.mkcp_seed = params.seed
				apply_kcp_extra_params(result, params)
			end
			if params.type == 'quic' then
				result.quic_guise = params.headerType or "none"
				result.quic_key = params.key
				result.quic_security = params.quicSecurity or "none"
			end
			if params.type == 'grpc' then
				result.grpc_serviceName = params.serviceName or params.path
				result.grpc_mode = params.mode or "gun"
			end
			if params.type == 'xhttp' then
				result.xhttp_host = params.host
				result.xhttp_path = params.path
				result.xhttp_mode = params.mode or "auto"
				local extra_json, Data = decode_xhttp_extra_json(params.extra)
				result.use_xhttp_extra = (extra_json and extra_json ~= "") and "1" or nil
				result.xhttp_extra = (extra_json and extra_json ~= "") and api.base64Encode(extra_json) or nil
				if type(Data) == "table" then
					local ex = Data.extra or Data.Extra or Data
					local dl = type(ex) == "table" and (ex.download or ex.downloadSettings or ex.DownloadSettings) or nil
					local address = type(dl) == "table" and (dl.server or dl.address or dl.Address) or nil
					result.download_address = (type(address) == "string" and address ~= "") and address:gsub("^%[", ""):gsub("%]$", "") or nil
				end
			end
			if params.type == 'httpupgrade' then
				result.httpupgrade_host = params.host
				result.httpupgrade_path = params.path
			end

			result.tcp_fast_open = params.tfo
			result.use_finalmask = (params.fm and params.fm ~= "") and "1" or nil
			result.finalmask = (params.fm and params.fm ~= "") and api.base64Encode(params.fm) or nil
			result._preproxy_tag = (params.detour and params.detour ~= "") and params.detour or nil
			result._bind_iface = (params.iface and params.iface ~= "") and params.iface or nil


		end

	elseif szType == "ssd" then
		result = set_ss_implementation(result)
		if not result then return nil end
		result.address = content.server
		result.port = content.port
		result.password = content.password
		result.method = content.encryption
		result.plugin = content.plugin
		result.plugin_opts = content.plugin_options
		if result.plugin and result.plugin ~= "" then
			result.plugin_enabled = "1"
		end
		result.group = content.airport
		result.remarks = content.remarks
	elseif szType == "vless" then
		if has_singbox then
			result.type = 'sing-box'
		else
			log("跳过 VLESS 节点，因未检测到 Sing-Box 核心程序。")
			return nil
		end
		result.protocol = "vless"
		local alias = ""
		if content:find("#") then
			local idx_sp = content:find("#")
			alias = content:sub(idx_sp + 1, -1)
			content = content:sub(0, idx_sp - 1)
		end
		result.remarks = UrlDecode(alias)
		if content:find("@", 1, true) then
			local u_part, host_port, q_part = split_uri_userinfo_host_query(content)
			result.uuid = UrlDecode((u_part or ""):gsub("%+", "%%2B"))
			local port = "443"
			local params = parse_uri_query_params(q_part, false)
			result.address, port = parse_host_port(host_port, port)

			if not params.type then params.type = "tcp" end
			params.type = string.lower(params.type)
			if params.type == "splithttp" then params.type = "xhttp" end
			if params.type == "raw" then params.type = "tcp" end
			if params.type == "h2" or params.type == "http" then
				params.type = "http"
				result.transport = "http"
			else
				result.transport = params.type
			end
			if params.type == 'ws' then
				result.ws_host = params.host
				result.ws_path = params.path
			end
			if params.type == "http" then
				result.transport = "http"
				result.http_host = parse_raw_http_list(params.host)
				result.http_path = params.path
			end
			if params.type == 'raw' or params.type == 'tcp' then
				result.tcp_guise = params.headerType or "none"
				if result.tcp_guise == "http" then
					result.tcp_guise_http_host = parse_raw_http_list(params.host)
					result.tcp_guise_http_path = parse_raw_http_list(params.path)
				end
			end
			if params.type == 'kcp' or params.type == 'mkcp' then
				result.transport = "mkcp"
				result.mkcp_guise = params.headerType or "none"
				result.mkcp_seed = params.seed
				apply_kcp_extra_params(result, params)
			end
			if params.type == 'quic' then
				result.quic_guise = params.headerType or "none"
				result.quic_key = params.key
				result.quic_security = params.quicSecurity or "none"
			end
			if params.type == 'grpc' then
				if params.path then result.grpc_serviceName = params.path end
				if params.serviceName then result.grpc_serviceName = params.serviceName end
				result.grpc_mode = params.mode or "gun"
			end
			if params.type == 'xhttp' then
				result.xhttp_host = params.host
				result.xhttp_path = params.path
				result.xhttp_mode = params.mode or "auto"
				local extra_json, Data = decode_xhttp_extra_json(params.extra)
				result.use_xhttp_extra = (extra_json and extra_json ~= "") and "1" or nil
				result.xhttp_extra = (extra_json and extra_json ~= "") and api.base64Encode(extra_json) or nil
				if type(Data) == "table" then
					local ex = Data.extra or Data.Extra or Data
					local dl = type(ex) == "table" and (ex.download or ex.downloadSettings or ex.DownloadSettings) or nil
					local address = type(dl) == "table" and (dl.server or dl.address or dl.Address) or nil
					result.download_address = (type(address) == "string" and address ~= "") and address:gsub("^%[", ""):gsub("%]$", "") or nil
				end
			end
			if params.type == 'httpupgrade' then
				result.httpupgrade_host = params.host
				result.httpupgrade_path = params.path
			end
			result.encryption = (params.encryption and params.encryption ~= "") and params.encryption or "none"
			result.flow = normalize_vless_flow(params.flow)

			-- Only infer TLS from Vision flow when VLESS native encryption is NOT enabled
			if (not params.security or params.security == "") and result.flow and result.encryption == "none" then
				params.security = "tls"
			end

			result.tls = "0"
			if params.security == "tls" or params.security == "reality" then
				result.tls = "1"
				result.tls_serverName = (params.sni and params.sni ~= "") and params.sni or params.authority or params.host
				result.alpn = params.alpn
				if params.fp and params.fp ~= "" then
					result.utls = "1"
					result.fingerprint = params.fp
				end
				if params.ech and params.ech ~= "" then
					result.ech = "1"
					result.ech_config = params.ech
				end
				result.tls_pinSHA256 = params.pcs
				result.tls_pubkeySHA256 = params.spki
				result.tls_CertByName = params.vcn
				if params.security == "reality" then
					result.reality = "1"
					result.reality_publicKey = params.pbk or nil
					result.reality_shortId = params.sid or nil
					result.reality_spiderX = params.spx or nil
					result.use_mldsa65Verify = (params.pqv and params.pqv ~= "") and "1" or nil
					result.reality_mldsa65Verify = params.pqv or nil
					if params.rpq == "0" or params.rpq == "1" then result.reality_pq = params.rpq end
				end
				local insecure = params.allowinsecure or params.allowInsecure or params.insecure
				result.tls_allowInsecure = (insecure == "1" or insecure == "0") and insecure or (sub_allowinsecure and "1" or "0")
			end

			result.port = port
			result.tcp_fast_open = params.tfo
			result.use_finalmask = (params.fm and params.fm ~= "") and "1" or nil
			result.finalmask = (params.fm and params.fm ~= "") and api.base64Encode(params.fm) or nil
			result._preproxy_tag = (params.detour and params.detour ~= "") and params.detour or nil
			result._bind_iface = (params.iface and params.iface ~= "") and params.iface or nil


		end
	elseif szType == 'hysteria' then
		if has_singbox then
			result.type = 'sing-box'
			result.protocol = "hysteria"
		else
			log("跳过 Hysteria 节点，因未安装 Hysteria 核心程序 Sing-box。")
			return nil
		end

		local alias = ""
		if content:find("#") then
			local idx_sp = content:find("#")
			alias = content:sub(idx_sp + 1, -1)
			content = content:sub(0, idx_sp - 1)
		end
		result.remarks = UrlDecode(alias)

		local query = split(content:gsub("/%?", "?"), '%?')
		local host_port = query[1]
		local params = {}
		for _, v in pairs(split(query[2], '&')) do
			local s = v:find("=", 1, true)
			if s and s > 1 then
				params[v:sub(1, s - 1)] = UrlDecode(v:sub(s + 1))
			end
		end
		result.address, result.port = parse_host_port(host_port, "443")
		result.hysteria_obfs = params.obfsParam
		result.hysteria_auth_type = "string"
		result.hysteria_auth_password = params.auth
		result.tls_serverName = params.peer or params.sni or ""
		result.tls_pinSHA256 = params.pcs or params.pinSHA256
		local insecure = params.allowinsecure or params.allowInsecure or params.insecure
		result.tls_allowInsecure = (insecure == "1" or insecure == "0") and insecure or (sub_allowinsecure and "1" or "0")
		result.alpn = params.alpn
		result.hysteria_up_mbps = (params.upmbps and tonumber(params.upmbps) and tonumber(params.upmbps) > 0) and params.upmbps or "50"
		result.hysteria_down_mbps = (params.downmbps and tonumber(params.downmbps) and tonumber(params.downmbps) > 0) and params.downmbps or "200" 
		result.hysteria_hop = params.mport
		result.tls_CertByName = params.vcn

	elseif szType == 'hysteria2' or szType == 'hy2' then
		local alias = ""
		if content:find("#") then
			local idx_sp = content:find("#")
			alias = content:sub(idx_sp + 1, -1)
			content = content:sub(0, idx_sp - 1)
		end
		result.remarks = UrlDecode(alias)
		local u_part, host_port, q_part = split_uri_userinfo_host_query(content)
		if u_part then
			result.hysteria2_auth_password = UrlDecode(u_part:gsub("%+", "%%2B"))
		end
		local params = parse_uri_query_params(q_part, true)
		result.address, result.port = parse_host_port(host_port, "443")
		result.tls_serverName = params.sni
		result.tls_pinSHA256 = params.pcs or params.pinsha256
		result.tls_pubkeySHA256 = params.spki
		result.tls_CertByName = params.vcn
		result.hysteria2_up_mbps = (params.upmbps and tonumber(params.upmbps) and tonumber(params.upmbps) > 0) and params.upmbps or nil
		result.hysteria2_down_mbps = (params.downmbps and tonumber(params.downmbps) and tonumber(params.downmbps) > 0) and params.downmbps or nil
		result.hysteria2_hop = (params.mport and params.mport ~= "") and params.mport or ((params.ports and params.ports ~= "") and params.ports or nil)
		result.hysteria2_hop_interval = params.hopinterval or params["hop-interval"] or (result.hysteria2_hop and "30" or nil)
		result.hysteria2_bbr_profile = params.bbr_profile or params["bbr-profile"]
		if params.disable_chrome_parrot == "1" or params["disable-chrome-parrot"] == "1" then
			result.hysteria2_disable_chrome_parrot = "1"
		end
		if params.ech and params.ech ~= "" then
			result.ech = "1"
			result.ech_config = params.ech
		end
		if params["obfs-password"] or params["obfs_password"] then
			result.hysteria2_obfs_type = params.obfs or "salamander"
			result.hysteria2_obfs_password = params["obfs-password"] or params["obfs_password"]
		end
		if params.obfs == "gecko" then
			result.hysteria2_obfs_MinPacketSize = params.minpacketsize or "512"
			result.hysteria2_obfs_MaxPacketSize = params.maxpacketsize or "1200"
		end
		if has_singbox then
			result.type = 'sing-box'
			result.protocol = "hysteria2"
		else
			log("跳过 Hysteria2 节点，因未安装 Sing-Box 核心程序。")
			return nil
		end
		local insecure = params.allowinsecure or params.insecure
		result.tls_allowInsecure = (insecure == "1" or insecure == "0") and insecure or (sub_allowinsecure and "1" or "0")
	elseif szType == 'tuic' then
		if has_singbox then
			result.type = 'sing-box'
			result.protocol = "tuic"
		else
			log("跳过 Tuic 节点，因未安装 Tuic 核心程序 Sing-box。")
			return nil
		end

		local alias = ""
		if content:find("#") then
			local idx_sp = content:find("#")
			alias = content:sub(idx_sp + 1, -1)
			content = content:sub(0, idx_sp - 1)
		end
		result.remarks = UrlDecode(alias)
		local u_part, host_port, q_part = split_uri_userinfo_host_query(content)
		if u_part then
			local auth = u_part
			local idx = auth:find(":", 1, true)
			if not idx then --修正某些链接会把uuid和password之间的:进行编码
				auth = UrlDecode(auth:gsub("%+", "%%2B"))
				idx = auth:find(":", 1, true)
			end
			if idx then
				result.uuid = UrlDecode(auth:sub(1, idx - 1):gsub("%+", "%%2B"))
				result.password = UrlDecode(auth:sub(idx + 1):gsub("%+", "%%2B"))
			end
		end
		local params = parse_uri_query_params(q_part, true)
		result.address, result.port = parse_host_port(host_port, "443")
		result.tls_serverName = params.sni
		result.tls_disable_sni = params.disable_sni
		result.tls_CertByName = params.vcn
		result.tls_pinSHA256 = params.pcs or params.pinsha256
		result.tuic_alpn = params.alpn or "h3"
		result.tuic_congestion_control = params.congestion_control or "cubic"
		result.tuic_udp_relay_mode = params.udp_relay_mode or "native"
		result.tls_pubkeySHA256 = params.spki
		local insecure = params.allowinsecure or params.insecure or params.allow_insecure
		result.tls_allowInsecure = (insecure == "1" or insecure == "0") and insecure or (sub_allowinsecure and "1" or "0")
	elseif szType == "anytls" then
		if has_singbox then
			result.type = 'sing-box'
			result.protocol = "anytls"
		else
			log("跳过 AnyTLS 节点，因未安装 AnyTLS 核心程序 Sing-box 1.12。")
			return nil
		end

		local alias = ""
		if content:find("#") then
			local idx_sp = content:find("#")
			alias = content:sub(idx_sp + 1, -1)
			content = content:sub(0, idx_sp - 1)
		end
		result.remarks = UrlDecode(alias)
		if content:find("@", 1, true) then
			local u_part, host_port, q_part = split_uri_userinfo_host_query(content)
			result.password = UrlDecode((u_part or ""):gsub("%+", "%%2B"))
			local port = "443"
			local params = parse_uri_query_params(q_part, true)
			result.address, port = parse_host_port(host_port, port)
			result.tls = "0"
			if not params.security or params.security == "" then
				params.security = "tls"
			end
			if params.security == "tls" or params.security == "reality" then
				result.tls = "1"
				result.tls_serverName = params.sni or params.peer
				result.tls_pinSHA256 = params.pcs or params.pinsha256
				result.tls_CertByName = params.vcn
				result.alpn = params.alpn
				if params.fp and params.fp ~= "" then
					result.utls = "1"
					result.fingerprint = params.fp
				end
				if params.security == "reality" then
					result.reality = "1"
					result.reality_publicKey = params.pbk or nil
					result.reality_shortId = params.sid or nil
					result.reality_spiderX = params.spx or nil
					result.use_mldsa65Verify = (params.pqv and params.pqv ~= "") and "1" or nil
					result.reality_mldsa65Verify = params.pqv or nil
					if params.rpq == "0" or params.rpq == "1" then result.reality_pq = params.rpq end
				end
				result.tls_pubkeySHA256 = result.tls_pubkeySHA256 or params.spki
				if params.ech and params.ech ~= "" then
					result.ech = "1"
					result.ech_config = params.ech
				end
			end
			result.port = port
			local insecure = params.allowinsecure or params.insecure
			result.tls_allowInsecure = (insecure == "1" or insecure == "0") and insecure or (sub_allowinsecure and "1" or "0")
		end
	elseif szType == 'naive+https' or szType == 'naive+quic' then
		if has_singbox then
			result.type = 'sing-box'
			result.protocol = "naive"
		else
			log("跳过 NaïveProxy 节点，因未安装 NaïveProxy 核心程序 Sing-box。")
			return nil
		end

		local alias = ""
		if content:find("#") then
			local idx_sp = content:find("#")
			alias = content:sub(idx_sp + 1, -1)
			content = content:sub(0, idx_sp - 1)
		end
		result.remarks = UrlDecode(alias)
		local u_part, host_port, q_part = split_uri_userinfo_host_query(content)
		if u_part then
			local idx = u_part:find(":", 1, true)
			-- 先按明文冒号拆分，再分别解码；没有分隔符时整个 userinfo 是密码。
			if idx then
				result.username = UrlDecode(u_part:sub(1, idx - 1):gsub("%+", "%%2B"))
				result.password = UrlDecode(u_part:sub(idx + 1):gsub("%+", "%%2B"))
			else
				result.username = ""
				result.password = UrlDecode(u_part:gsub("%+", "%%2B"))
			end
		end
		local params = parse_uri_query_params(q_part, false)
		result.address, result.port = parse_host_port(host_port, "443")
		result.tls_serverName = params.sni
		result.uot = params.uot
		result.naive_insecure_concurrency = params["insecure-concurrency"] or "0"
		if params.ech and params.ech ~= "" then
			result.ech = "1"
			result.ech_config = params.ech
		end
		if szType == "naive+quic" then
			result.naive_quic = "1"
			result.naive_congestion_control = params.congestion_control or "bbr"
		end
	elseif szType == "snell" then
		if has_singbox then
			result.type = 'sing-box'
			result.protocol = "snell"
		else
			log("跳过 Snell 节点，因未安装 Sing-Box 核心程序 (最低要求 1.14.0+)。")
			return nil
		end

		local alias = ""
		if content:find("#") then
			local idx_sp = content:find("#")
			alias = content:sub(idx_sp + 1, -1)
			content = content:sub(0, idx_sp - 1)
		end
		result.remarks = UrlDecode(alias)
		local u_part, host_port, q_part = split_uri_userinfo_host_query(content)
		if u_part then
			result.snell_psk = UrlDecode(u_part:gsub("%+", "%%2B"))
		end
		local params = parse_uri_query_params(q_part, true)
		result.address, result.port = parse_host_port(host_port, "443")
		result.snell_psk = params.psk or result.snell_psk
		result.password = params.userkey
		result.snell_version = params.version or "4"
		if result.snell_version == "4" then
			result.snell_obfs_mode = params.obfs or "none"
			result.snell_obfs_host = params['obfs-host'] or params.obfs_host
		else
			result.snell_mode = params.mode or "default"
		end
		result.snell_reuse = (params.reuse == "1") and "1" or "0"
	elseif szType == "wireguard" then
		-- wireguard://<客户端私钥>@<服务器>:<端口>?publicKey=<服务器公钥>&address=<客户端地址>&mtu=1420&persistent-keepalive=25#节点名
		if has_singbox then
			result.type = "sing-box"
		else
			log("跳过 WireGuard 节点，因未检测到 Sing-Box 核心程序。")
			return nil
		end
		result.protocol = "wireguard"

		local alias = ""
		if content:find("#") then
			local idx_sp = content:find("#")
			alias = content:sub(idx_sp + 1, -1)
			content = content:sub(0, idx_sp - 1)
		end
		result.remarks = UrlDecode(alias)
		if not content:find("@", 1, true) then
			return nil
		end
		local u_part, host_port, q_part = split_uri_userinfo_host_query(content)
		result.wireguard_secret_key = UrlDecode((u_part or ""):gsub("%+", "%%2B"))
		local params = parse_uri_query_params(q_part, true)
		result.address, result.port = parse_host_port(host_port, "51820")
		result.wireguard_public_key = params.publickey
		result.wireguard_preSharedKey = params.presharedkey
		result.wireguard_local_address = {}
		for value in ((params.address or params.ip or "") .. "," .. (params.ipv6 or "")):gmatch("[^,%s]+") do
			result.wireguard_local_address[#result.wireguard_local_address + 1] = value
		end
		result.wireguard_reserved = params.reserved
		result.wireguard_mtu = params.mtu or "1420"
		result.wireguard_keepAlive = params["persistent-keepalive"] or params.keepalive or "0"
		if params.awg == "1" or params.jc or params.h1 or params.s1 or params.i1 then
			result.wireguard_amnezia = "1"
			for _, ak in ipairs({ "jc", "jmin", "jmax", "s1", "s2", "s3", "s4", "h1", "h2", "h3", "h4", "i1", "i2", "i3", "i4", "i5" }) do
				if params[ak] and params[ak] ~= "" then
					result["amnezia_" .. ak] = params[ak]
				end
			end
		end
		result.use_finalmask = (params.fm and params.fm ~= "") and "1" or nil
		result.finalmask = (params.fm and params.fm ~= "") and api.base64Encode(params.fm) or nil
		result._preproxy_tag = (params.detour and params.detour ~= "") and params.detour or nil
		result._bind_iface = (params.iface and params.iface ~= "") and params.iface or nil
	elseif szType == "socks" or szType == "socks5" or szType == "socks5h" or szType == "http" or szType == "https" then
		if has_singbox then
			result.type = "sing-box"
		else
			log("跳过 " .. szType .. " 节点，因未检测到 Sing-Box 核心程序。")
			return nil
		end
		result.protocol = (szType == "http" or szType == "https") and "http" or "socks"

		local alias = ""
		if content:find("#") then
			local idx_sp = content:find("#")
			alias = content:sub(idx_sp + 1, -1)
			content = content:sub(0, idx_sp - 1)
		end
		result.remarks = UrlDecode(alias)
		local query = split(content, "%?")
		local Info = query[1]
		local base64_auth = false
		if result.protocol == "socks" and not Info:find("@", 1, true) and not Info:find(":", 1, true) then
			Info = base64Decode(UrlDecode(Info:gsub("%+", "%%2B")))
			base64_auth = true
		end
		local auth, host_port = Info:match("^(.*)@(.*)$")
		host_port = host_port or Info
		auth = auth or ""
		if result.protocol == "socks" and not auth:find(":", 1, true) then
			auth = base64Decode(UrlDecode(auth:gsub("%+", "%%2B")))
			base64_auth = true
		end
		local idx = auth:find(":", 1, true)
		result.username = idx and auth:sub(1, idx - 1) or auth
		result.password = idx and auth:sub(idx + 1) or ""
		if not base64_auth then
			result.username = UrlDecode(result.username:gsub("%+", "%%2B"))
			result.password = UrlDecode(result.password:gsub("%+", "%%2B"))
		end
		local params = {}
		for _, v in pairs(split(query[2], '&')) do
			local s = v:find("=", 1, true)
			if s and s > 1 then
				params[UrlDecode(v:sub(1, s - 1)):lower()] = UrlDecode(v:sub(s + 1):gsub("%+", "%%2B"))
			end
		end
		local port = result.protocol == "socks" and "1080" or (szType == "https" and "443" or "80")
		result.address, result.port = parse_host_port(host_port, port)
		result.transport = "tcp"
		result.uot = params.uot
		result.tcp_fast_open = params.tfo
		result.tls = szType == "https" and "1" or "0"
		if result.tls == "1" then
			result.tls_serverName = params.sni
			result.alpn = params.alpn
			local insecure = params.allowinsecure or params.insecure or params.allow_insecure
			result.tls_allowInsecure = (insecure == "1" or insecure == "0") and insecure or (sub_allowinsecure and "1" or "0")
			result.tls_pinSHA256 = params.pcs
			result.tls_CertByName = params.vcn
			if params.fp and params.fp ~= "" then
				result.utls = "1"
				result.fingerprint = params.fp
			end
			if params.ech and params.ech ~= "" then
				result.ech = "1"
				result.ech_config = params.ech
			end
			result.tls_pubkeySHA256 = params.spki
		end
		result._preproxy_tag = (params.detour and params.detour ~= "") and params.detour or nil
		result._bind_iface = (params.iface and params.iface ~= "") and params.iface or nil
	elseif szType == "masque" then
		-- masque://<私钥>@<服务器>:<端口>?publickey=<公钥>&address=<地址列表>&alpn=h3&sni=<SNI>#名称
		local alias = ""
		if content:find("#") then
			local idx_sp = content:find("#")
			alias = content:sub(idx_sp + 1, -1)
			content = content:sub(0, idx_sp - 1)
		end
		result.remarks = UrlDecode(alias)
		local query = split(content, "%?")
		local auth, host_port = query[1]:match("^(.-)@(.*)$")
		host_port = host_port or query[1]
		auth = auth or ""
		local params = {}
		for _, v in pairs(split(query[2], '&')) do
			local s = v:find("=", 1, true)
			if s and s > 1 then
				params[UrlDecode(v:sub(1, s - 1)):lower()] = UrlDecode(v:sub(s + 1):gsub("%+", "%%2B"))
			end
		end
		local sb_ext = api.is_singbox_extended()
		local sb_tags_cur = has_singbox and (api.get_singbox_tags() or "") or ""
		local public_key = params.publickey or params['public-key'] or params.public_key
		local warp = (public_key and public_key ~= "") or (params.license and params.license ~= "") or host_port == "" or host_port:lower() == "auto" or host_port:lower():find("^auto:") ~= nil
		local net_mode = params.network or params.alpn or params.vhttp or "h3"
		if has_singbox and ((sb_ext and sb_tags_cur:find("with_masque", 1, true)) or (not sb_ext and not warp)) then
			result.type = "sing-box"
		else
			log("跳过 " .. szType .. " 节点，因未检测到支持该模式的 Sing-Box 核心程序。")
			return nil
		end
		result.protocol = "masque"
		if host_port == "" or host_port:lower() == "auto" or host_port:lower():find("^auto:") ~= nil then
			result.address = nil
			result.port = nil
		else
			result.address, result.port = parse_host_port(host_port, "443")
			if sb_ext and result.address and not api.is_ip(result.address) then
				if not params.sni or params.sni == "" then params.sni = result.address end
				result.address = nil
			end
		end
		local idx = auth:find(":", 1, true)
		if sb_ext then
			result.masque_network = (net_mode == "h2" or net_mode == "h3-l4proxy") and net_mode or "h3"
			if auth ~= "" and not idx then
				result.masque_private_key = UrlDecode(auth:gsub("%+", "%%2B"))
			end
			result.masque_license = params.license or params["license-key"]
			result.masque_id = params.id
			result.masque_auth_token = params.auth_token or params["auth-token"]
		else
			result.username = not warp and UrlDecode((idx and auth:sub(1, idx - 1) or auth):gsub("%+", "%%2B")) or nil
			result.password = not warp and idx and UrlDecode(auth:sub(idx + 1):gsub("%+", "%%2B")) or nil
			result.masque_path = params.path
		end

		result.tls_serverName = params.sni
		result.tls_pinSHA256 = params.pcs
		if params.ech and params.ech ~= "" then
			result.ech = "1"
			result.ech_config = params.ech
		end
		local headers = params.headers and jsonParse(params.headers) or {}
		local lines = {}
		for key, value in pairs(headers) do
			if key:lower() == "user-agent" then result.user_agent = value
			else lines[#lines + 1] = key .. ": " .. value end
		end
		result.masque_headers = table.concat(lines, "\\n")
		local insecure = params.allowinsecure or params.insecure
		result.tls_allowInsecure = (insecure == "1" or insecure == "0") and insecure or (sub_allowinsecure and "1" or "0")
		result.tls_disable_sni = params.disable_sni
	elseif szType == "warp" then
		if not (has_singbox and api.is_singbox_extended() and (api.get_singbox_tags() or ""):find("with_wireguard", 1, true)) then
			log("跳过 WARP 节点，因需要启用 with_wireguard 的 sing-box-extended 核心。")
			return nil
		end
		result.type = "sing-box"
		result.protocol = "warp"
		local alias = ""
		if content:find("#") then
			local idx_sp = content:find("#")
			alias = content:sub(idx_sp + 1, -1)
			content = content:sub(0, idx_sp - 1)
		end
		result.remarks = UrlDecode(alias)
		local query = split(content, "%?")
		local auth, host_port = (query[1] or ""):match("^(.-)@(.*)$")
		host_port = (host_port or query[1] or ""):gsub("/+$", "")
		auth = auth or ""
		local params = {}
		for _, v in pairs(split(query[2], '&')) do
			local s = v:find("=", 1, true)
			if s and s > 1 then
				params[UrlDecode(v:sub(1, s - 1)):lower()] = UrlDecode(v:sub(s + 1):gsub("%+", "%%2B"))
			end
		end
		if host_port ~= "" and host_port:lower() ~= "auto" and not host_port:lower():find("^auto:") then
			result.address, result.port = parse_host_port(host_port, "2408")
		end
		if auth ~= "" then
			result.warp_private_key = UrlDecode(auth:gsub("%+", "%%2B"))
		end
		result.warp_license = params.license or params["license-key"]
		result.warp_id = params.id
		result.warp_auth_token = params.auth_token or params["auth-token"]
		result.wireguard_keepAlive = params.keepalive or params["persistent-keepalive"]
		if params.awg == "1" or params.jc or params.i1 then
			result.warp_amnezia = "1"
			for _, ak in ipairs({ "jc", "jmin", "jmax", "i1", "i2", "i3", "i4", "i5" }) do
				if params[ak] and params[ak] ~= "" then result["amnezia_" .. ak] = params[ak] end
			end
		end
		if not result.remarks or result.remarks == "" then result.remarks = "Cloudflare WARP" end
	elseif szType == "mieru" or szType == "mierus" then
		if not (has_singbox and api.singbox_has_mieru()) then
			log("跳过 Mieru 节点，因当前核心未启用 with_mieru 编译支持。")
			return nil
		end
		result.type = "sing-box"
		result.protocol = "mieru"
		local alias = ""
		if content:find("#") then
			local idx_sp = content:find("#")
			alias = content:sub(idx_sp + 1, -1)
			content = content:sub(0, idx_sp - 1)
		end
		result.remarks = UrlDecode(alias)
		local query = split(content, "%?")
		local auth, host_port = (query[1] or ""):match("^(.-)@(.*)$")
		host_port = (host_port or query[1] or ""):gsub("/+$", "")
		auth = auth or ""
		local idx = auth:find(":", 1, true)
		if idx then
			result.username = UrlDecode(auth:sub(1, idx - 1))
			result.password = UrlDecode(auth:sub(idx + 1))
		elseif auth ~= "" then
			result.username = UrlDecode(auth)
		end
		local params = {}
		for _, v in pairs(split(query[2], '&')) do
			local s = v:find("=", 1, true)
			if s and s > 1 then
				params[UrlDecode(v:sub(1, s - 1)):lower()] = UrlDecode(v:sub(s + 1))
			end
		end
		result.address, result.port = parse_host_port(host_port, "443")
		result.mieru_transport = (params.transport or params.protocol or "TCP"):upper() == "UDP" and "UDP" or "TCP"
		result.mieru_port_range = params["port-range"] or params.port_range or params.ports
		result.mieru_multiplexing = params.multiplexing
		result.mieru_handshake_mode = params["handshake-mode"] or params.handshake_mode
		result.mieru_mtu = params.mtu
	elseif szType == "sudoku" then
		if not (has_singbox and api.is_singbox_extended() and (api.get_singbox_tags() or ""):find("with_sudoku", 1, true)) then
			log("跳过 Sudoku 节点，因当前核心未启用 with_sudoku 编译支持。")
			return nil
		end
		result.type = "sing-box"
		result.protocol = "sudoku"
		local alias = ""
		if content:find("#") then
			local idx_sp = content:find("#")
			alias = content:sub(idx_sp + 1, -1)
			content = content:sub(0, idx_sp - 1)
		end
		result.remarks = UrlDecode(alias)
		local auth, rest = "", content
		if content:find("@") then
			local s_at = content:find("@", 1, true)
			auth = content:sub(1, s_at - 1)
			rest = content:sub(s_at + 1)
		end
		local query = split(rest:gsub("/%?", "?"), "%?")
		local host_port = query[1] or ""
		local params = {}
		for _, v in pairs(split(query[2] or "", "&")) do
			local s = v:find("=", 1, true)
			if s and s > 1 then
				params[UrlDecode(v:sub(1, s - 1)):lower()] = UrlDecode(v:sub(s + 1):gsub("%+", "%%2B"))
			end
		end
		result.address, result.port = parse_host_port(host_port, "443")
		result.sudoku_key = (auth ~= "") and UrlDecode(auth:gsub("%+", "%%2B")) or params.key
		result.sudoku_aead = params.aead or params.aead_method or "chacha20-poly1305"
		result.sudoku_table_type = params.table_type or params["table-type"]
		result.sudoku_padding_min = params.padding_min
		result.sudoku_padding_max = params.padding_max
		result.sudoku_custom_table = params.custom_table
		result.sudoku_multiplex = params.multiplex
		result.sudoku_http_mask = (params.http_mask == "0" or params.http_mask == "false") and "0" or "1"
		result.sudoku_http_mask_mode = params.mode or params.http_mask_mode
		result.sudoku_http_mask_host = params.host or params.http_mask_host
		result.sudoku_path_root = params.path_root
		if params.tls == "1" or params.tls == "true" or params.security == "tls" then
			result.tls = "1"
			result.tls_serverName = params.sni or params.host
			local insecure = params.allowinsecure or params.insecure
			result.tls_allowInsecure = (insecure == "1" or insecure == "true") and "1" or "0"
		end
	elseif szType == "trusttunnel" then
		if not (has_singbox and api.is_singbox_extended() and (api.get_singbox_tags() or ""):find("with_trusttunnel", 1, true)) then
			log("跳过 TrustTunnel 节点，因当前核心未启用 with_trusttunnel 编译支持。")
			return nil
		end
		result.type = "sing-box"
		result.protocol = "trusttunnel"
		local alias = ""
		if content:find("#") then
			local idx_sp = content:find("#")
			alias = content:sub(idx_sp + 1, -1)
			content = content:sub(0, idx_sp - 1)
		end
		result.remarks = UrlDecode(alias)
		local auth, rest = "", content
		if content:find("@") then
			local s_at = content:find("@", 1, true)
			auth = content:sub(1, s_at - 1)
			rest = content:sub(s_at + 1)
		end
		local idx_c = auth:find(":", 1, true)
		if idx_c then
			result.username = UrlDecode(auth:sub(1, idx_c - 1):gsub("%+", "%%2B"))
			result.password = UrlDecode(auth:sub(idx_c + 1):gsub("%+", "%%2B"))
		elseif auth ~= "" then
			result.username = UrlDecode(auth:gsub("%+", "%%2B"))
		end
		local query = split(rest:gsub("/%?", "?"), "%?")
		local host_port = query[1] or ""
		local params = {}
		for _, v in pairs(split(query[2] or "", "&")) do
			local s = v:find("=", 1, true)
			if s and s > 1 then
				params[UrlDecode(v:sub(1, s - 1)):lower()] = UrlDecode(v:sub(s + 1):gsub("%+", "%%2B"))
			end
		end
		result.address, result.port = parse_host_port(host_port, "443")
		result.trusttunnel_quic = (params.quic == "1" or params.quic == "true") and "1" or "0"
		result.trusttunnel_health_check = (params.health_check == "0" or params.health_check == "false") and "0" or "1"
		result.trusttunnel_congestion = params.congestion or params.congestion_controller
		result.tls = "1"
		result.tls_serverName = params.sni
		result.tls_disable_sni = (params.disable_sni == "1" or params.disable_sni == "true") and "1" or "0"
		result.alpn = params.alpn
		if params.fp and params.fp ~= "" then
			result.utls = "1"
			result.fingerprint = params.fp
		end
		if params.ech and params.ech ~= "" then
			result.ech = "1"
			result.ech_config = params.ech
		end
		result.tls_pubkeySHA256 = params.spki
		local insecure = params.allowinsecure or params.insecure
		result.tls_allowInsecure = (insecure == "1" or insecure == "true") and "1" or ((insecure == "0" or insecure == "false") and "0" or (sub_allowinsecure and "1" or "0"))
	else
		log("暂时不支持 " .. szType .. " 类型的节点订阅，跳过此节点。")
		return nil
	end
	-- Universal query fallback for detour= (chain proxy) and no_udp=1 (Surfboard udp-relay=false)
	if szType ~= "vmess" and type(content) == "string" and content:find("?", 1, true) then
		local q_raw = content:match("%?([^#]*)") or ""
		if q_raw ~= "" then
			if not result._preproxy_tag then
				local d_val = q_raw:match("[%?&]detour=([^&#]+)") or q_raw:match("^detour=([^&#]+)")
				if d_val and d_val ~= "" then result._preproxy_tag = UrlDecode(d_val) end
			end
			if q_raw:find("no_udp=1", 1, true) or q_raw:find("udp=0", 1, true) or q_raw:find("udp=false", 1, true) then
				result.udp_disabled = "1"
			end
		end
	end
	if szType == "http" or szType == "https" then
		result.udp_disabled = "1"
	end
	if result.remarks and result.remarks ~= "" then
		-- Normalize non-regional rainbow flag prefix sometimes emitted by panels on Taiwan nodes
		if result.remarks:find("\240\159\143\179", 1, true) and result.remarks:find("\240\159\140\136", 1, true) then
			result.remarks = result.remarks
				:gsub("\240\159\143\179\239\184\143\226\128\141\240\159\140\136", "\240\159\135\185\240\159\135\188")
				:gsub("\240\159\143\179\226\128\141\240\159\140\136", "\240\159\135\185\240\159\135\188")
		end
	end
	if not result.remarks or result.remarks == "" then
		if result.address and result.port then
			result.remarks = result.address .. ':' .. result.port
		else
			result.remarks = "NULL"
		end
	end
	return result
end

local function build_singbox_flagged_url(raw_url)
	if not raw_url or raw_url == "" then return raw_url end
	local base, frag = raw_url:match("^([^#]*)(#.*)$")
	if not base then base, frag = raw_url, "" end
	if base:lower():find("[?&]flag=") then return raw_url end
	local sep = base:find("?", 1, true) and "&" or "?"
	return base .. sep .. "flag=singbox" .. frag
end

local FORBIDDEN_SUB_HEADERS = {
	["host"] = true,
	["content-length"] = true,
	["transfer-encoding"] = true,
}

local function sanitize_custom_headers(raw_list)
	local out = {}
	if not raw_list then return out end
	local items = (type(raw_list) == "table") and raw_list or { raw_list }
	for _, entry in ipairs(items) do
		local clean = tostring(entry or ""):gsub("[\r\n%z]+", "")
		local hname, hval = clean:match("^%s*([A-Za-z0-9%-_]+)%s*:%s*(.-)%s*$")
		if hname and hval and hval ~= "" and #hname <= 64 and #hval <= 1024 and not FORBIDDEN_SUB_HEADERS[hname:lower()] then
			out[#out + 1] = hname .. ": " .. hval
		end
	end
	return out
end

local function curl(url, file, ua, mode, extra_headers)
	if not url or url == "" then return 22, 404, "" end
	local http_code, header_str = 0, ""
	local curl_args = {
		"-fskL",
		"--retry 3",
		"--connect-timeout 3",
		"-H 'Accept: */*'",
		"-H 'Accept-Encoding: identity'",
		"--dump-header -",
		"-w '\\n%{http_code}'"
	}
	local clean_hdrs = sanitize_custom_headers(extra_headers)
	local hdr_cfg_file = nil
	if #clean_hdrs > 0 then
		local nix_fs = require "nixio.fs"
		nix_fs.mkdirr("/tmp/etc/kwall_tmp")
		hdr_cfg_file = "/tmp/etc/kwall_tmp/.sub_hdr_" .. api.gen_random_char(8) .. ".curl"
		nix_fs.writefile(hdr_cfg_file, "")
		pcall(nix_fs.chmod, hdr_cfg_file, 600)
		local cfg_lines = {}
		for _, hdr in ipairs(clean_hdrs) do
			local esc_h = tostring(hdr):gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("[\r\n%z]+", "")
			cfg_lines[#cfg_lines + 1] = 'header = "' .. esc_h .. '"'
		end
		nix_fs.writefile(hdr_cfg_file, table.concat(cfg_lines, "\n") .. "\n")
		pcall(nix_fs.chmod, hdr_cfg_file, 600)
		curl_args[#curl_args + 1] = "-K " .. api.util.shellquote(hdr_cfg_file)
	end

	local pw_v2rayn_ua = "kwall/" .. ((api.get_version() or ""):match("^([^-]+)") or "unknown") .. " v2rayN/9.99"
	if not ua or ua == "" or ua == "clash.meta" then
		ua = "clash.meta/v1.19.10"
	elseif ua == "kwall" then
		ua = pw_v2rayn_ua
	end
	curl_args[#curl_args + 1] = "--user-agent " .. api.util.shellquote(ua)

	local cookie_file = "/tmp/cookie_" .. api.gen_random_char(5)
	local q_cookie = api.util.shellquote(cookie_file)
	curl_args[#curl_args + 1] = "-c " .. q_cookie .. " -b " .. q_cookie

	local function invoke_curl_once(args_tbl)
		return pcall(function()
			if mode == "direct" then
				return api.curl_direct(url, file, args_tbl)
			elseif mode == "proxy" then
				return api.curl_proxy(url, file, args_tbl)
			else
				return api.curl_auto(url, file, args_tbl)
			end
		end)
	end

	local function extract_code_and_headers(res_str)
		local hc, hs = 0, ""
		if res_str and res_str ~= "" then
			local body, code = res_str:match("^(.-)%s*([0-9]+)$")
			if code then
				hc = tonumber(code) or 0
				hs = body
			else
				hc = tonumber(res_str:match("(%d+)%s*$")) or 0
			end
		end
		return hc, hs
	end

	local ok_call, return_code, result = invoke_curl_once(curl_args)
	if ok_call then
		http_code, header_str = extract_code_and_headers(result)
	end

	-- Automatic HTTP/2 stream/TLS reset fallback to --http1.1 (exit codes 16, 35, 52, 56, 92 when no HTTP 4xx/5xx status was received)
	local H2_RESET_CODES = { [16] = true, [35] = true, [52] = true, [56] = true, [92] = true }
	if ok_call and H2_RESET_CODES[tonumber(return_code) or -1] and http_code == 0 then
		pcall(api.remove, file)
		local h1_args = api.clone(curl_args)
		h1_args[#h1_args + 1] = "--http1.1"
		local ok_h1, rc_h1, res_h1 = invoke_curl_once(h1_args)
		if ok_h1 then
			return_code, result = rc_h1, res_h1
			http_code, header_str = extract_code_and_headers(result)
		end
	end

	if hdr_cfg_file then
		pcall(api.remove, hdr_cfg_file)
	end
	if not ok_call then
		pcall(api.remove, cookie_file)
		return 1, 0, ""
	end
	if header_str ~= "" then
		header_str = header_str:gsub("\r", "")
	end

	api.remove(cookie_file)

	return return_code, http_code, header_str
end

local function get_node_sub_group(node)
	if not node then return "" end
	if node.sub_orig and node.sub_orig ~= "" then
		local ok_o, orig_o = pcall(jsonParse, node.sub_orig)
		if ok_o and type(orig_o) == "table" and type(orig_o.group) == "string" and orig_o.group ~= "" and orig_o.group ~= "__nil__" then
			return orig_o.group
		end
	end
	return node.group or ""
end

local function truncate_nodes(group)
	for _, config in pairs(CONFIG) do
		if config.currentNodes and #config.currentNodes > 0 then
			local newNodes = {}
			local removeNodesSet = {}
			for k, v in pairs(config.currentNodes) do
				if v.currentNode and v.currentNode.add_mode == "2" then
					if (not group) or (group:lower() == get_node_sub_group(v.currentNode):lower()) then
						removeNodesSet[v.currentNode[".name"]] = true
					end
				end
			end
			for _, value in ipairs(config.currentNodes) do
				if not removeNodesSet[value.currentNode[".name"]] then
					newNodes[#newNodes + 1] = value.currentNode[".name"]
				end
			end
			if config.set then
				config.set(config, newNodes)
			end
		else
			if config.currentNode and config.currentNode.add_mode == "2" then
				if (not group) or (group:lower() == get_node_sub_group(config.currentNode):lower()) then
					if config.delete then
						config.delete(config)
					elseif config.set then
						config.set(config, "")
					end
				end
			end
		end
	end
	uci_foreach("nodes", function(node)
		if node.add_mode == "2" then
			if (not group) or (group:lower() == get_node_sub_group(node):lower()) then
				uci_del(node['.name'])
			end
		end
	end)
	uci_foreach("subscribe_list", function(o)
		if (not group) or (group:lower() == (o.remark or ""):lower()) then
			uci_del(o['.name'], "md5")
			uci_del(o['.name'], "last_update")
			uci_del(o['.name'], "last_status")
			uci_del(o['.name'], "used_traffic")
			uci_del(o['.name'], "total_traffic")
			uci_del(o['.name'], "used_pct")
			uci_del(o['.name'], "expire_ts")
		end
	end)
	uci_save(true)
end

local function is_same_node_group(old, node)
	if old.group == node.group then return true end
	local old_grp = get_node_sub_group(old)
	local new_grp = get_node_sub_group(node)
	return old_grp ~= "" and new_grp ~= "" and old_grp:lower() == new_grp:lower()
end

local function match_priority(old, node)
	if not is_same_node_group(old, node) then return end
	local same_remarks = old.remarks and old.remarks ~= "" and old.remarks == node.remarks
	if old.address and old.address ~= "" and old.address == node.address then
		if old.port and node.port and tostring(old.port) == tostring(node.port) then
			if old.type and old.type == node.type then
				-- 第一匹配：类型 + 备注 + 地址 + 端口 + 分组
				if same_remarks then return 1 end
				-- 第二匹配：类型 + 地址 + 端口 + 分组
				return 2
			end
			-- 第三匹配：地址 + 端口 + 分组
			return 3
		end
		-- 第四匹配：地址 + 分组
		return 4
	end
	-- 第五匹配：备注 + 分组
	if same_remarks then return 5 end
end

-- 节点匹配字段及权重：同级候选仅比较身份、分流和协议特征。
-- 匹配字段的权重累加，关键字段权重（5）严格大于所有辅助字段权重之和（4）。
local match_fields = {
	-- 用户及认证信息
	uuid = 5, username = 5, password = 5, hysteria_auth_password = 5, hysteria2_auth_password = 5,
	snell_psk = 5, wireguard_public_key = 5, reality_publicKey = 5,
	masque_private_key = 5, warp_private_key = 5, shadowtls_password = 5,
	sudoku_key = 5, quic_key = 5, mkcp_seed = 5,
	-- 路径及服务名称
	ws_path = 5, http_path = 5, xhttp_path = 5, httpupgrade_path = 5,
	tcp_guise_http_path = 5, grpc_serviceName = 5, masque_path = 5, sudoku_path_root = 5,
	-- 请求域名、SNI 及优选覆盖地址
	ws_host = 5, http_host = 5, xhttp_host = 5, httpupgrade_host = 5,
	tcp_guise_http_host = 5, tls_serverName = 5, shadowtls_serverName = 5,
	snell_obfs_host = 5, sudoku_http_mask_host = 5, override_address = 5,
	-- 协议及传输方式，仅作辅助
	protocol = 1, transport = 1, method = 1, flow = 1
}

local function match_score(old, node)
	local score = 0
	for key, weight in pairs(match_fields) do
		local a, b = old[key], node[key]
		-- UCI 列表按内容比较。
		if type(a) == "table" and type(b) == "table" then
			a, b = table.concat(a, "\0"), table.concat(b, "\0")
		end
		if a and a ~= "" and a == b then score = score + weight end
	end
	return score
end

local MATCH_LEVEL_CN = { "一", "二", "三", "四", "五" }

local function select_node(nodes, config, parentConfig)
	if config.currentNode then
		local server
		if parentConfig and not parentConfig.usedNodes then parentConfig.usedNodes = {} end
		local usedNodes = parentConfig and parentConfig.usedNodes or config.usedNodes
		local current_id = config.currentNode[".name"] or config.currentNode.Socks
		-- 已用于替换其他旧节点的候选节点，不再参与本列表的匹配。
		if usedNodes then
			local available_nodes = {}
			for _, node in ipairs(nodes) do
				local used_by = usedNodes[node[".name"]]
				if not used_by or used_by == current_id then
					available_nodes[#available_nodes + 1] = node
				end
			end
			nodes = available_nodes
		end
		-- 全局节点、acl节点、负载均衡、urltest中的 (Socks [端口]) 节点保持原id
		if config.currentNode["Socks"] then
			server = config.currentNode.Socks
		end
		local cfg_label = tostring(config.remarks or config.remark or config.id or "未命名项")
		-- 特别优先级 cfgid
		if config.currentNode[".name"] then
			for _, node in ipairs(nodes) do
				if node[".name"] == config.currentNode[".name"] then
					if config.log == nil or config.log == true then
						log('更新【' .. cfg_label .. '】匹配节点：' .. tostring(node.remarks or node.name or node[".name"] or ""))
					end
					server = node[".name"]
					break
				end
			end
		end
		-- 优先级越小越优先；仅同级时评分，同分保留先匹配的节点。
		if not server then
			local old = config.currentNode
			local best, priority, score
			for _, node in ipairs(nodes) do
				local level = match_priority(old, node)
				if level and (not priority or level < priority) then
					best, priority, score = node, level, nil
				elseif level and level == priority then
					score = score or match_score(old, best)
					local candidate_score = match_score(old, node)
					if candidate_score > score then
						best, score = node, candidate_score
					end
				end
			end
			if best then
				if config.log == nil or config.log == true then
					log('更新【' .. cfg_label .. '】第' .. (MATCH_LEVEL_CN[priority] or tostring(priority)) .. '匹配节点：' .. tostring(best.remarks or best.name or best[".name"] or ""))
				end
				server = best[".name"]
			end
		end
		if not parentConfig and not usedNodes then
			-- 还不行 优先挑选首个非信息提示类有效代理节点
			if not server then
				if #nodes_table > 0 then
					local pick_node = nil
					for _, cand in ipairs(nodes_table) do
						local rmk = cand.remarks or ""
						if not api.is_failover_info_node(rmk) and not api.is_local_ip(cand.address or "") then
							if not api.is_high_multiplier_node(rmk) then
								pick_node = cand
								break
							elseif not pick_node then
								pick_node = cand
							end
						end
					end
					pick_node = pick_node or nodes_table[1]
					if config.log == nil or config.log == true then
						log('【' .. cfg_label .. '】无法找到最匹配的节点，当前已更换为：' .. tostring(pick_node.remarks or pick_node.name or pick_node[".name"] or "N/A"))
					end
					server = pick_node[".name"]
				end
			end
		end
		if server then
			if usedNodes then usedNodes[server] = current_id end
			if parentConfig then
				config.set(parentConfig, server)
			else
				config.set(config, server)
			end
		elseif usedNodes and config.delete then
			-- 没有剩余匹配节点时，删除失效引用。
			config.delete(config)
		end
	else
		if not parentConfig then
			if config.delete then
				config.delete(config)
			else
				config.set(config, "")
			end
		end
	end
end

-- 账户信息只在实际变化时写回，由调用方统一提交。
local function update_subscribe_info()
	local changed = {}
	for cfgid, info in pairs(subscribe_info) do
		for key, value in pairs(info) do
			value = value and value ~= "" and value or nil
			if uci_get(cfgid, key) ~= value then
				if value then
					uci_set(cfgid, key, value)
				else
					uci_del(cfgid, key)
				end
				changed[cfgid] = true
			end
		end
	end
	return changed
end

local function calc_deterministic_sub_id(group_name, vals, seq_map)
	local auth = tostring(vals.uuid or vals.password or vals.hysteria2_auth_password or vals.hysteria_auth_password or vals.hysteria_auth_string or vals.snell_psk or vals.wireguard_secret_key or vals.warp_private_key or vals.warp_license or vals.masque_private_key or vals.masque_license or vals.masque_warp_private_key or vals.sudoku_key or vals.username or "")
	local transport = table.concat({
		tostring(vals.transport or ""),
		tostring(vals.ws_path or vals.http_path or vals.httpupgrade_path or vals.xhttp_path or vals.grpc_serviceName or vals.masque_path or ""),
		tostring(vals.tls_serverName or ""),
		tostring(vals.reality_publicKey or "")
	}, "|")
	local raw_key = table.concat({
		tostring(group_name or ""):lower(),
		tostring(vals.type or ""):lower(),
		tostring(vals.protocol or ""):lower(),
		tostring(vals.address or vals.hysteria2_realm_url or ""):lower(),
		tostring(vals.port or vals.hysteria2_hop or vals.hysteria_hop or vals.mieru_port_range or ""),
		auth,
		transport
	}, "|")
	local digest = api.md5_string(raw_key) or ""
	local base_id = "n_" .. ((digest ~= "" and digest:sub(1, 12)) or api.gen_random_char(10):lower())
	local cnt = (seq_map[base_id] or 0) + 1
	seq_map[base_id] = cnt
	return (cnt == 1) and base_id or (base_id .. "_" .. tostring(cnt))
end

local function uci_val_equal(a, b)
	if type(a) ~= type(b) then return false end
	if type(a) == "table" then
		if #a ~= #b then return false end
		for i = 1, #a do
			if tostring(a[i]) ~= tostring(b[i]) then return false end
		end
		return true
	end
	return tostring(a or "") == tostring(b or "")
end

local function collect_runtime_active_set()
	local active = {}
	local has_dynamic_pool = false
	local function mark(id)
		if id and id ~= "" and not id:find("^_") then
			active[id] = true
		end
	end
	local g_on = (uci_get("@global[0]", "enabled") == "1")
	local g_node = uci_get("@global[0]", "node") or ""
	mark(g_node)
	mark(api.get_cache_var("ACL_GLOBAL_node"))
	mark(api.get_cache_var("socks_failover"))
	mark(api.get_cache_var("FAILOVER_MAIN_NODE"))
	if g_on and uci_get("@global[0]", "failover_enable") == "1" then
		local fb_list = uci_get("@global[0]", "failover_backup_nodes")
		if type(fb_list) == "table" then
			for _, fid in ipairs(fb_list) do mark(fid) end
		end
		local fmode = uci_get("@global[0]", "failover_mode") or "auto"
		if fmode ~= "manual" then
			has_dynamic_pool = true
		end
	end
	local clash_list_path = api.TMP_PATH .. "/clash_api_nodes.list"
	if fs.access(clash_list_path) then
		for line in io.lines(clash_list_path) do
			mark(api.trim(line))
		end
	end
	if g_node == "simpleshunt" or uci_get(g_node, "protocol") == "_shunt" then
		local snode = uci_get(g_node) or {}
		mark(snode.default_node)
		mark(snode.default_proxy_tag)
		for _, fid in ipairs(type(snode.default_fallback_nodes) == "table" and snode.default_fallback_nodes or {}) do
			mark(fid)
		end
		uci_foreach("simple_shunt_rule", function(r)
			if r.enabled ~= "0" then
				local rn = r.node or ""
				if rn == "_ai_sticky" or rn:find("^_auto_") then
					has_dynamic_pool = true
				else
					mark(rn)
				end
				mark(r.proxy_tag)
				for _, fid in ipairs(type(r.fallback_nodes) == "table" and r.fallback_nodes or {}) do
					mark(fid)
				end
			end
		end)
	end
	if uci_get("@global[0]", "socks_enabled") == "1" then
		uci_foreach("socks", function(s)
			if s.enabled == "1" then
				mark(s.node)
				for _, fid in ipairs(type(s.autoswitch_backup_node) == "table" and s.autoswitch_backup_node or {}) do
					mark(fid)
				end
			end
		end)
	end
	return active, has_dynamic_pool, g_on
end

local function update_node(manual)
	if next(nodeResult) == nil then
		log("没有可用的节点信息更新。")
		return false
	end

	local group = {}
	for _, v in ipairs(nodeResult) do
		group[v["remark"]:lower()] = true
	end

	local existing_sub_nodes = {}
	local stale_sub_ids = {}
	if manual == 0 and next(group) then
		uci_foreach("nodes", function(node)
			if node.add_mode == "2" then
				local eff_grp = get_node_sub_group(node)
				if eff_grp ~= "" and group[eff_grp:lower()] == true then
					local nid = node[".name"]
					existing_sub_nodes[nid] = node
					stale_sub_ids[nid] = true
				end
			end
		end)
	end

	local active_set, has_dynamic_pool, global_running = collect_runtime_active_set()
	local added_cnt, removed_cnt, conn_mod_cnt, remark_mod_cnt = 0, 0, 0, 0
	local active_touched = false
	local seq_map = {}
	local imported_name_to_id = {}
	local pending_preproxy_links = {}
	local newly_added_by_grp_rmk = {}
	local sub_diff_acc = {}
	local grp_to_sid = {}
	uci_foreach("subscribe_list", function(sc)
		if sc.remark and sc.remark ~= "" then
			grp_to_sid[sc.remark:lower()] = sc[".name"]
		end
	end)
	local function push_sub_diff(grp_name, bucket, node_rmk)
		if manual ~= 0 or not grp_name or grp_name == "" then return end
		local sid = grp_to_sid[grp_name:lower()]
		if not sid then return end
		local d = sub_diff_acc[sid]
		if not d then
			d = { added = {}, updated = {}, removed = {}, added_count = 0, updated_count = 0, removed_count = 0 }
			sub_diff_acc[sid] = d
		end
		local ck = bucket .. "_count"
		d[ck] = (d[ck] or 0) + 1
		if #d[bucket] < 15 then
			d[bucket][#d[bucket] + 1] = tostring(node_rmk or "-")
		end
	end

	for _, v in ipairs(nodeResult) do
		local remark = v["remark"]
		local list = v["list"]
		local sub_cfg = v["sub_cfg"]
		local auto_res = sub_cfg and sub_cfg._auto_resolver or nil
		local preproxy_node_group, to_node_group, outbound_iface_group, chain_node_type = "", "", "", ""
		local function valid_chain_node(node)
			if not node then return "" end
			local cp = uci_get(node, "chain_proxy") or ""
			local am = uci_get(node, "add_mode") or "0"
			chain_node_type = (cp == "" and am ~= "2") and (uci_get(node, "type") or "") or ""
			if chain_node_type ~= "sing-box" then
				chain_node_type = ""
				return ""
			end
			return node
		end
		if sub_cfg then
			preproxy_node_group = (sub_cfg.chain_proxy == "1") and valid_chain_node(sub_cfg.preproxy_node) or ""
			to_node_group = (sub_cfg.chain_proxy == "2") and valid_chain_node(sub_cfg.to_node) or ""
			outbound_iface_group = (sub_cfg.chain_proxy == "3") and sub_cfg.outbound_iface or ""
			chain_node_type = (outbound_iface_group ~= "") and "iface" or chain_node_type
		end
		for _, vv in ipairs(list) do
			local item_preproxy_tag = vv._preproxy_tag
			local item_bind_iface = vv._bind_iface
			local values = {}
			for key, value in pairs(vv) do
				if key:sub(1, 1) ~= "_" and (key ~= "group" or value ~= "default") then
					values[key] = value
				end
			end
			local node_type = vv.type
			if node_type == "sing-box" then
				if not values.domain_resolver and auto_res and auto_res.domain_resolver then
					values.domain_resolver = auto_res.domain_resolver
					if auto_res.domain_resolver == "https" and auto_res.domain_resolver_dns_https then
						values.domain_resolver_dns_https = auto_res.domain_resolver_dns_https
					elseif (auto_res.domain_resolver == "udp" or auto_res.domain_resolver == "tcp") and auto_res.domain_resolver_dns then
						values.domain_resolver_dns = auto_res.domain_resolver_dns
					end
				end
				if chain_node_type ~= "" then
					if preproxy_node_group ~= "" then
						values.chain_proxy = "1"
						values.preproxy_node = preproxy_node_group
					elseif to_node_group ~= "" then
						values.chain_proxy = "2"
						values.to_node = to_node_group
					elseif outbound_iface_group ~= "" then
						values.chain_proxy = "3"
						values.outbound_iface = outbound_iface_group
					end
				elseif item_bind_iface and item_bind_iface ~= "" and not item_preproxy_tag then
					values.chain_proxy = "3"
					values.outbound_iface = item_bind_iface
				end
			end
			for key, value in pairs(values) do
				local vt = type(value)
				if vt == "number" then
					values[key] = tostring(value)
				elseif vt == "boolean" then
					values[key] = value and "1" or "0"
				elseif vt == "string" or vt == "table" then
					values[key] = (#value > 0) and value or nil
				else
					values[key] = nil
				end
			end

			if manual == 0 then
				local nid = calc_deterministic_sub_id(remark, values, seq_map)
				local old_sec = existing_sub_nodes[nid]
				if old_sec then
					stale_sub_ids[nid] = nil
					local has_conn_diff = false
					local has_rmk_diff = false
					local locked_set = api.parse_user_edited_set and api.parse_user_edited_set(old_sec.user_edited) or {}
					if locked_set.chain_proxy then
						locked_set.preproxy_node = true
						locked_set.to_node = true
						locked_set.outbound_iface = true
					end
					local has_locks = next(locked_set) ~= nil
					local orig_tbl = (has_locks and old_sec.sub_orig and jsonParse(old_sec.sub_orig)) or {}
					if type(orig_tbl) ~= "table" then orig_tbl = {} end
					local orig_dirty = false

					for k, new_v in pairs(values) do
						if locked_set[k] then
							if not uci_val_equal(orig_tbl[k], new_v) then
								orig_tbl[k] = new_v
								orig_dirty = true
							end
						elseif not uci_val_equal(old_sec[k], new_v) then
							uci_set(nid, k, new_v)
							if k == "remarks" then
								has_rmk_diff = true
							else
								has_conn_diff = true
							end
						end
					end
					for old_k, _ in pairs(old_sec) do
						if old_k:sub(1, 1) ~= "." and old_k ~= "user_edited" and old_k ~= "sub_orig" and old_k ~= "is_fav" and old_k ~= "override_address" and old_k ~= "override_port" and values[old_k] == nil then
							if locked_set[old_k] then
								if orig_tbl[old_k] ~= "__nil__" then
									orig_tbl[old_k] = "__nil__"
									orig_dirty = true
								end
							else
								uci_del(nid, old_k)
								if old_k == "remarks" then
									has_rmk_diff = true
								else
									has_conn_diff = true
								end
							end
						end
					end
					if has_locks and orig_dirty then
						uci_set(nid, "sub_orig", jsonStringify(orig_tbl))
					end
					if has_conn_diff then
						conn_mod_cnt = conn_mod_cnt + 1
						push_sub_diff(remark, "updated", values.remarks or old_sec.remarks or nid)
						if active_set[nid] then active_touched = true end
					elseif has_rmk_diff then
						remark_mod_cnt = remark_mod_cnt + 1
					end
				else
					uci:section(c_config, "nodes", nid, values)
					added_cnt = added_cnt + 1
					push_sub_diff(remark, "added", values.remarks or nid)
					if values.remarks and values.remarks ~= "" then
						local mig_k = tostring(values.group or ""):lower() .. "\0" .. tostring(values.remarks)
						if not newly_added_by_grp_rmk[mig_k] then
							newly_added_by_grp_rmk[mig_k] = nid
						end
					end
				end
				if values.remarks and values.remarks ~= "" then
					local gkey = tostring(remark or ""):lower()
					imported_name_to_id[gkey .. "\0" .. values.remarks] = nid
					imported_name_to_id[values.remarks] = imported_name_to_id[values.remarks] or nid
				end
				if item_preproxy_tag and item_preproxy_tag ~= "" and not values.chain_proxy then
					pending_preproxy_links[#pending_preproxy_links + 1] = { nid = nid, target = item_preproxy_tag, grp = tostring(remark or ""):lower() }
				end
			else
				local gen_nid = api.gen_random_char()
				uci:section(c_config, "nodes", gen_nid, values)
				added_cnt = added_cnt + 1
				active_touched = true
				if values.remarks and values.remarks ~= "" then
					local gkey = tostring(remark or ""):lower()
					imported_name_to_id[gkey .. "\0" .. values.remarks] = gen_nid
					imported_name_to_id[values.remarks] = imported_name_to_id[values.remarks] or gen_nid
				end
				if item_preproxy_tag and item_preproxy_tag ~= "" and not values.chain_proxy then
					pending_preproxy_links[#pending_preproxy_links + 1] = { nid = gen_nid, target = item_preproxy_tag, grp = tostring(remark or ""):lower() }
				end
			end
		end
	end

	if #pending_preproxy_links > 0 then
		local existing_by_rmk = nil
		for _, lnk in ipairs(pending_preproxy_links) do
			local front_id = imported_name_to_id[(lnk.grp or "") .. "\0" .. lnk.target] or imported_name_to_id[lnk.target]
			if not front_id then
				if not existing_by_rmk then
					existing_by_rmk = {}
					uci_foreach("nodes", function(n)
						if n.remarks and n.remarks ~= "" and n.type == "sing-box" and not stale_sub_ids[n[".name"]] then
							existing_by_rmk[n.remarks] = n[".name"]
						end
					end)
				end
				front_id = existing_by_rmk[lnk.target]
			end
			if front_id and front_id ~= lnk.nid then
				local lnk_old = existing_sub_nodes[lnk.nid]
				local lnk_locks = (lnk_old and api.parse_user_edited_set and api.parse_user_edited_set(lnk_old.user_edited)) or {}
				if not lnk_locks.chain_proxy and not lnk_locks.preproxy_node then
					uci_set(lnk.nid, "chain_proxy", "1")
					uci_set(lnk.nid, "preproxy_node", front_id)
				end
			end
		end
	end

	if manual == 0 then
		for stale_id, _ in pairs(stale_sub_ids) do
			local old_s = existing_sub_nodes[stale_id]
			if old_s and old_s.remarks and old_s.remarks ~= "" then
				local mig_k = tostring(old_s.group or ""):lower() .. "\0" .. tostring(old_s.remarks)
				local target_nid = newly_added_by_grp_rmk[mig_k]
				if target_nid then
					if old_s.is_fav == "1" then uci_set(target_nid, "is_fav", "1") end
					if old_s.override_address and old_s.override_address ~= "" then
						uci_set(target_nid, "override_address", old_s.override_address)
						if old_s.override_port and old_s.override_port ~= "" then
							uci_set(target_nid, "override_port", old_s.override_port)
						end
					end
					newly_added_by_grp_rmk[mig_k] = nil
				end
			end
			if old_s then
				push_sub_diff(old_s.group or "", "removed", old_s.remarks or stale_id)
			end
			uci_del(stale_id)
			removed_cnt = removed_cnt + 1
			if active_set[stale_id] then active_touched = true end
		end
		-- Persist bounded Reconcile Diff exclusively to /tmp RAM (zero Flash wear)
		fs.mkdirr("/tmp/etc/kwall")
		local diff_path = api.SUB_DIFF_FILE or "/tmp/etc/kwall/sub_diff.json"
		local all_diffs = (api.read_sub_diff_cache and api.read_sub_diff_cache()) or {}
		local now_d_ts = os.time()
		for grp_low, _ in pairs(group) do
			local sid = grp_to_sid[grp_low]
			if sid then
				local d = sub_diff_acc[sid] or { added = {}, updated = {}, removed = {}, added_count = 0, updated_count = 0, removed_count = 0 }
				d.ts = now_d_ts
				all_diffs[sid] = d
			end
		end
		local tmp_df = diff_path .. ".tmp"
		fs.writefile(tmp_df, jsonStringify(all_diffs) or "{}")
		os.rename(tmp_df, diff_path)
	end
	if next(CONFIG) then
		local nodes = {}
		nodes_table = {}
		uci_foreach("nodes", function(node)
			nodes[#nodes + 1] = node
			if not (node.protocol and node.protocol:find("^_")) then
				nodes_table[#nodes_table + 1] = node
			end
		end)

		for _, config in pairs(CONFIG) do
			if config.currentNodes and #config.currentNodes > 0 then
				if config.remarks and config.currentNodes[1].log ~= false then
					log('----【' .. config.remarks .. '】----')
				end
				for kk, vv in pairs(config.currentNodes) do
					select_node(nodes, vv, config)
				end
				config.set(config)
			else
				select_node(nodes, config)
			end
		end
	end

	local ref_rebound = false
	for _, config in pairs(CONFIG) do
		if config.currentNode and config.currentNode[".name"] and config.newNodeId and config.newNodeId ~= config.currentNode[".name"] then
			ref_rebound = true
		elseif config.currentNodes and config.newNodes then
			if #config.currentNodes ~= #config.newNodes then
				ref_rebound = true
			else
				for idx, cn in ipairs(config.currentNodes) do
					local old_cid = cn.currentNode and (cn.currentNode[".name"] or cn.currentNode.Socks) or ""
					if old_cid ~= (config.newNodes[idx] or "") then
						ref_rebound = true
						break
					end
				end
			end
		end
	end

	if manual == 0 then
		if active_touched or ref_rebound or (has_dynamic_pool and (added_cnt > 0 or removed_cnt > 0)) then
			active_outbound_changed = true
		end
		if not active_outbound_changed and global_running then
			log(string.format("订阅增量同步完成（新增 %d / 下线 %d / 参数变更 %d / 备注刷新 %d）：当前活跃出站未受影响，免重启零断流生效。",
				added_cnt, removed_cnt, conn_mod_cnt, remark_mod_cnt))
		end
	else
		active_outbound_changed = true
	end

	return (added_cnt + removed_cnt + conn_mod_cnt + remark_mod_cnt) > 0 or ref_rebound
end

local SUB_SKIPPED_FILE = "/etc/kwall/sub_skipped.json"
local SUB_DIAG_RAM_FILE = api.TMP_PATH .. "/sub_diag.json"

local function load_sub_diag_map()
	if not fs.access(SUB_DIAG_RAM_FILE) then return {} end
	local ok, tbl = pcall(jsonParse, fs.readfile(SUB_DIAG_RAM_FILE) or "")
	return (ok and type(tbl) == "table") and tbl or {}
end

local function save_sub_diag_entry(cfgid, diag_obj)
	if not cfgid or cfgid == "" then return end
	fs.mkdirr(api.TMP_PATH)
	local all = load_sub_diag_map()
	if not diag_obj then
		if all[cfgid] == nil then return end
		all[cfgid] = nil
	else
		diag_obj.ts = os.time()
		all[cfgid] = diag_obj
	end
	fs.writefile(SUB_DIAG_RAM_FILE, jsonStringify(all) or "{}")
end

local function load_sub_skipped_map()
	if not fs.access(SUB_SKIPPED_FILE) then return {} end
	local raw = fs.readfile(SUB_SKIPPED_FILE)
	local tbl = (raw and raw ~= "") and jsonParse(raw) or nil
	return (type(tbl) == "table") and tbl or {}
end

local function save_sub_skipped_entry(cfgid, skipped_items)
	if not cfgid or cfgid == "" then return end
	local all = load_sub_skipped_map()
	if not skipped_items or #skipped_items == 0 then
		if all[cfgid] ~= nil then
			all[cfgid] = nil
			fs.mkdirr("/etc/kwall")
			fs.writefile(SUB_SKIPPED_FILE, jsonStringify(all))
		end
		return
	end
	local reason_idx = {}
	local reasons = {}
	local capped = {}
	for _, it in ipairs(skipped_items) do
		local r = api.trim(tostring(it.reason or "未知原因"))
		if r == "" then r = "未知原因" end
		local idx = reason_idx[r]
		if idx then
			reasons[idx].count = reasons[idx].count + 1
		else
			reasons[#reasons + 1] = { reason = r, count = 1 }
			reason_idx[r] = #reasons
		end
		if #capped < 80 then
			capped[#capped + 1] = { name = tostring(it.name or ""), reason = r }
		end
	end
	table.sort(reasons, function(a, b) return a.count > b.count end)
	all[cfgid] = {
		count = #skipped_items,
		updated = os.time(),
		reasons = reasons,
		items = capped,
	}
	fs.mkdirr("/etc/kwall")
	fs.writefile(SUB_SKIPPED_FILE, jsonStringify(all))
end

local function parse_link(raw, add_mode, group, sub_cfg)
	local skipped_list = {}
	local function add_skip(name, reason)
		skipped_list[#skipped_list + 1] = { name = tostring(name or ""), reason = tostring(reason or "") }
	end
	if raw and #raw > 0 then
		local cfgid
		if sub_cfg then
			cfgid = sub_cfg[".name"]
		end
		local keyword_filter = add_mode == "2" and prepare_keyword_filter(sub_cfg)
		local nodes, szType
		local node_list = {}
		-- SSD 似乎是这种格式 ssd:// 开头的
		if raw:find('ssd://') then
			szType = 'ssd'
			local nEnd = select(2, raw:find('ssd://'))
			nodes = base64Decode(raw:sub(nEnd + 1, #raw))
			nodes = jsonParse(nodes)
			local extra = {
				airport = nodes.airport,
				port = nodes.port,
				encryption = nodes.encryption,
				password = nodes.password
			}
			local servers = {}
			-- SS里面包着 干脆直接这样
			for _, server in ipairs(nodes.servers) do
				tinsert(servers, setmetatable(server, { __index = extra }))
			end
			nodes = servers
		else
			-- ssd 外的格式
			if add_mode == "1" then
				if not raw:find("://") then
					local ok_b64, dec = pcall(base64Decode, raw)
					if ok_b64 and dec and dec:find("://") then
						raw = dec:gsub("\r\n", "\n")
					end
				end
				nodes = split(raw, "\n")
			else
				nodes = split(base64Decode(raw):gsub("\r\n", "\n"), "\n")
			end
		end

		for _, v in ipairs(nodes) do
			if v and (szType == 'ssd' or not string.match(v, "^%s*$")) then
				xpcall(function ()
					local result
					if szType == 'ssd' then
						result = processData(szType, v, add_mode, group, sub_cfg)
					elseif not szType then
						local node = api.trim(v)
						local raw_scheme, raw_rest = node:match("^([%w%+%-]+)://(.+)$")
						if raw_scheme and raw_rest then
							local scheme_l = raw_scheme:lower()
							if scheme_l == 'vmess' then
								local pre_q = raw_rest:match("^([^?#]+)") or raw_rest
								if pre_q:find("@", 1, true) then
									local link = raw_rest:gsub("&amp;", "&"):gsub("%s*#%s*", "#")
									result = processData(scheme_l, link, add_mode, group, sub_cfg)
								else
									local link = api.trim(raw_rest:gsub("#.*$", ""))
									result = processData(scheme_l, base64Decode(link), add_mode, group, sub_cfg)
								end
							else
								local link = raw_rest:gsub("&amp;", "&"):gsub("%s*#%s*", "#")
								result = processData(scheme_l, link, add_mode, group, sub_cfg)
							end
						end
					else
						log('跳过未知类型：' .. szType)
					end
					-- log(result)
					if result then
						if add_mode == "2" then
							get_subscribe_info(cfgid, result.remarks)
						end
						local is_info_card = (result.address == "127.0.0.1" or result.address == "0.0.0.0")
							or (api.is_failover_info_node and api.is_failover_info_node(result.remarks or ""))
						local res_rmk = tostring(result.remarks or result.address or "未命名节点")
						local res_typ = tostring(result.type or result.protocol or "未知")
						if result.error_msg then
							log('丢弃节点：' .. res_rmk .. " ，原因：" .. tostring(result.error_msg))
							if not is_info_card then add_skip(res_rmk, result.error_msg) end
						elseif not result.type then
							log('丢弃节点：' .. res_rmk .. " ，找不到可使用二进制。")
							if not is_info_card then add_skip(res_rmk, "未安装对应核心二进制") end
							-- 过滤无效物理网络节点（回环、全零等非网络出站卡片）
						elseif add_mode == "2" and sub_cfg and api.passes_sub_protocol_filter and not api.passes_sub_protocol_filter(result, sub_cfg.filter_protocol_mode, sub_cfg.filter_protocol_list) then
							local p_key = api.normalize_node_proto_key and api.normalize_node_proto_key(result) or res_typ
							log('丢弃协议过滤节点：' .. tostring(p_key) .. ' 节点，' .. res_rmk)
							if not is_info_card then add_skip(res_rmk, "命中协议类型过滤规则") end
						elseif add_mode == "2" and is_filter_keyword(keyword_filter, result.remarks) then
							log('丢弃过滤节点：' .. res_typ .. ' 节点，' .. res_rmk)
							if not is_info_card then add_skip(res_rmk, "命中关键词过滤规则") end
						elseif result.remarks == "NULL" or (not (api.is_auto_endpoint_node and api.is_auto_endpoint_node(result)) and (not result.address or result.address == "127.0.0.1" or result.address == "0.0.0.0" or
								(not datatypes.hostname(result.address) and not (api.is_ip(result.address))))) then
							log('丢弃过滤节点：' .. res_typ .. ' 节点，' .. res_rmk)
							if not is_info_card then add_skip(res_rmk, "服务器地址无效") end
						else
							if add_mode == "2" and sub_cfg and sub_cfg.remark_prefix and api.apply_sub_remark_prefix then
								result.remarks = api.apply_sub_remark_prefix(result.remarks, sub_cfg.remark_prefix)
							end
							tinsert(node_list, result)
						end
					end
				end, function (err)
					--log(err)
					log(v, "解析错误，跳过此节点。")
				end
			)
			end
		end
		if #node_list > 0 then
			if add_mode ~= "2" then
				nodeResult[#nodeResult + 1] = {
					remark = group,
					list = node_list,
					sub_cfg = sub_cfg
				}
			end
		end
		log('成功解析【' .. group .. '】节点数量：' .. #node_list)
		return node_list, skipped_list
	else
		if add_mode == "2" then
			log('获取到的【' .. group .. '】订阅内容为空，可能是订阅地址无效，或是网络问题，请诊断！')
		end
		return {}
	end
end

local execute = function()
	do
		local exec_t0_ms = (api.read_monotonic_uptime_ms and api.read_monotonic_uptime_ms()) or ((os.time() or 0) * 1000)
		local sub_unchanged_cnt = 0
		local total_parsed_nodes = 0
		if api.invalidate_sub_prefix_cache then api.invalidate_sub_prefix_cache() end
		local subscribe_list = {}
		local fail_list = {}
		if arg[2] ~= "all" then
			string.gsub(tostring(arg[2] or ""), '[^,]+', function(w)
				local clean_id = api.trim(w):gsub("^['\"]+", ""):gsub("['\"]+$", "")
				if clean_id ~= "" then
					local sec = uci_get(clean_id)
					if type(sec) == "table" and sec[".type"] == "subscribe_list" and sec[".name"] and sec[".name"] ~= "" then
						subscribe_list[#subscribe_list + 1] = sec
					else
						log("跳过失效或已删除的订阅任务 ID: " .. tostring(clean_id))
					end
				end
			end)
		else
			uci_foreach("subscribe_list", function(o)
				if type(o) == "table" and o[".name"] and o[".name"] ~= "" then
					subscribe_list[#subscribe_list + 1] = o
				end
			end)
		end

		local manual_sub = arg[3] == "manual"
		local once_direct_override = (arg[4] == "once_direct" or os.getenv("KWALL_SUB_ONCE_DIRECT") == "1")
		sub_total_cnt = #subscribe_list

		for index, value in ipairs(subscribe_list) do
			local cfgid = value[".name"] or ("sub_" .. tostring(index))
			local remark = value.remark or ""
			local url = value.url or ""
			if type(unwrap_import_url) == "function" and url ~= "" and not fs.access(url) then
				local uw = unwrap_import_url(url)
				if uw and uw.url and uw.url ~= "" then
					url = uw.url
					if remark == "" and uw.name and uw.name ~= "" then
						remark = uw.name
					end
				end
			end
			local tmp_file, ua, headers

			local url_is_local
			if fs.access(url) then
				-- debug, reads local files.
				log('正在订阅:【' .. remark .. '】' .. url)
				url_is_local = true
				tmp_file = url
			end
			local is_auto_ua = (not value.user_agent or value.user_agent == "")
			local access_mode = once_direct_override and "direct" or value.access_mode
			if not url_is_local then
				ua = is_auto_ua and "clash.meta/v1.19.10" or value.user_agent
				local result = once_direct_override and "单次临时直连" or ((not access_mode) and "自动" or (access_mode == "direct" and "直连" or (access_mode == "proxy" and "代理" or "自动")))
				log('正在订阅:【' .. remark .. '】' .. url .. ' [' .. result .. ']')
				if once_direct_override and value.access_mode == "proxy" then
					log('  - [应急逃生] 本次已确认绕过代理直连拉取（已保存的「通过代理更新」策略保持不变）。')
				end
				tmp_file = "/tmp/" .. cfgid
				local return_code
				local custom_hdrs = value.custom_headers
				local req_url = (value.singbox_flag == "1") and build_singbox_flagged_url(url) or url
				return_code, value.http_code, headers = curl(req_url, tmp_file, ua, access_mode, custom_hdrs)
				if req_url ~= url and (return_code ~= 0 or (tonumber(value.http_code) or 0) >= 400 or (fs.stat(tmp_file, "size") or 0) == 0) then
					log("  - 附加 ?flag=singbox 请求返回异常 (HTTP " .. tostring(value.http_code or return_code) .. ")，自动回退原始无参链接重试...")
					api.remove(tmp_file)
					return_code, value.http_code, headers = curl(url, tmp_file, ua, access_mode, custom_hdrs)
				end
				local pre_diag = (return_code ~= 0 or (tonumber(value.http_code) or 0) >= 400)
					and classify_sub_download_failure(return_code, value.http_code, "", access_mode) or nil
				if pre_diag and pre_diag.may_pass ~= false and is_auto_ua then
					api.remove(tmp_file)
					return_code, value.http_code, headers = curl(url, tmp_file, "v2rayN/7.10", access_mode, custom_hdrs)
					if return_code ~= 0 or (tonumber(value.http_code) or 0) >= 400 then
						api.remove(tmp_file)
						return_code, value.http_code, headers = curl(url, tmp_file, "kwall", access_mode, custom_hdrs)
					end
					is_auto_ua = false
				end
				if return_code ~= 0 or (tonumber(value.http_code) or 0) >= 400 then
					local bhead = fs.access(tmp_file) and (fs.readfile(tmp_file) or ""):sub(1, 2048) or ""
					value._fail_diag = classify_sub_download_failure(return_code, value.http_code, bhead, access_mode)
					save_sub_diag_entry(cfgid, value._fail_diag)
					fail_list[#fail_list + 1] = value
					if cfgid and cfgid ~= "" then
						subscribe_status[cfgid] = { last_update = tostring(os.time()), last_status = "fail" }
					end
					api.remove(tmp_file)
				end
			end
			if fs.access(tmp_file) then
				local function read_and_parse_sub_file()
					if not url_is_local then
						local qtmp = api.util.shellquote(tmp_file)
						if luci.sys.call("[ -f " .. qtmp .. " ] && sed -i -e '/^[ \t]*$/d' -e '/^[ \t]*\r$/d' " .. qtmp) ~= 0 then
							return nil, nil
						end
					end
					local f = io.open(tmp_file, "r")
					if not f then return nil, nil end
					local stdout = f:read("*all")
					f:close()
					local rdata = (type(unwrap_subscription_payload) == 'function') and unwrap_subscription_payload(stdout) or api.trim(stdout)
					local auto_dns_on = (value.sub_auto_dns ~= "0")
					local resv, c_skip
					local function fetch_provider_fn(p_url, p_name)
						local p_tmp = "/tmp/kwl_prov_" .. tostring(cfgid or "sub") .. "_" .. api.gen_random_char(6)
						local p_ua = ua or "clash.meta/v1.19.10"
						local prc, phc = curl(p_url, p_tmp, p_ua, access_mode)
						if (prc ~= 0 or (tonumber(phc) or 0) >= 400) and is_auto_ua then
							api.remove(p_tmp)
							prc, phc = curl(p_url, p_tmp, "kwall", access_mode)
						end
						local p_content = nil
						if prc == 0 and (tonumber(phc) or 200) < 400 and fs.access(p_tmp) then
							p_content = fs.readfile(p_tmp)
						end
						api.remove(p_tmp)
						if not p_content or p_content == "" then
							return nil, "HTTP " .. tostring(phc or prc)
						end
						return p_content, nil
					end
					rdata, resv, c_skip = parseClashNode(rdata, remark, auto_dns_on, fetch_provider_fn)
					log_buffer = {}
					local pnodes, l_skip = parse_link(rdata, "2", remark, value)
					local merged_skip = {}
					for _, s in ipairs(c_skip or {}) do merged_skip[#merged_skip + 1] = s end
					for _, s in ipairs(l_skip or {}) do merged_skip[#merged_skip + 1] = s end
					return pnodes, resv, merged_skip
				end

				local parsed_nodes, resolver, sub_skipped = read_and_parse_sub_file()
				if (not parsed_nodes or #parsed_nodes == 0) and not url_is_local and is_auto_ua then
					for _, fb_ua in ipairs({ "v2rayN/7.10", "kwall" }) do
						api.remove(tmp_file)
						subscribe_info[cfgid] = nil
						local rc2, hc2, hd2 = curl(url, tmp_file, fb_ua, access_mode, value.custom_headers)
						if rc2 == 0 and fs.access(tmp_file) then
							value.http_code, headers = hc2, hd2
							parsed_nodes, resolver, sub_skipped = read_and_parse_sub_file()
							if parsed_nodes and #parsed_nodes > 0 then break end
						end
					end
				end
				if parsed_nodes then
					value._auto_resolver = resolver
					if cfgid and cfgid ~= "" and (#parsed_nodes > 0 or (sub_skipped and #sub_skipped > 0)) then
						save_sub_skipped_entry(cfgid, sub_skipped)
					end
					local sub_dns_lbl = ""
					if resolver then
						if resolver.domain_resolver_dns_https then
							sub_dns_lbl = resolver.domain_resolver_dns_https
						elseif resolver.domain_resolver_dns then
							sub_dns_lbl = (resolver.domain_resolver or "udp") .. "://" .. resolver.domain_resolver_dns
						elseif resolver.nodes then
							sub_dns_lbl = "policy"
						end
					end
					value._sub_dns_lbl = sub_dns_lbl
					local raw_sub_body = fs.access(tmp_file) and (fs.readfile(tmp_file) or ""):sub(1, 16384) or ""
					local hmeta = type(parse_hiddify_sub_metadata) == "function" and parse_hiddify_sub_metadata(headers, raw_sub_body, base64Decode) or {}
					if hmeta.web_page_url or hmeta.support_url or hmeta.update_interval or hmeta.panel_notice then
						subscribe_info[cfgid] = subscribe_info[cfgid] or {}
						if hmeta.web_page_url then subscribe_info[cfgid].web_page_url = hmeta.web_page_url end
						if hmeta.support_url then subscribe_info[cfgid].support_url = hmeta.support_url end
						if hmeta.update_interval then subscribe_info[cfgid].suggest_interval = hmeta.update_interval end
						if hmeta.panel_notice then
							subscribe_info[cfgid].panel_text = hmeta.panel_notice.text
							subscribe_info[cfgid].panel_style = hmeta.panel_notice.style
						end
					end
					-- Auto-fill subscription remark from profile-title / Content-Disposition if user left default host/placeholder name
					if hmeta.title and hmeta.title ~= "" and cfgid and cfgid ~= "" then
						local uhost = tostring(url or ""):match("^https?://([^/%?:]+)") or ""
						if remark == "" or remark == cfgid or remark == "Remote Profile" or (uhost ~= "" and remark:lower() == uhost:lower()) then
							remark = hmeta.title
							value.remark = hmeta.title
							uci_set(cfgid, "remark", hmeta.title)
						end
					end
					-- 优先提取标准 Clash 订阅响应头（及正文前 10 行 #subscription-userinfo 内联注释头）中的账户用量与到期时间
					local combined_hdrs = (headers or "") .. (hmeta.inline_userinfo and ("\nsubscription-userinfo: " .. hmeta.inline_userinfo) or "")
					local parsed_quota = (combined_hdrs ~= "") and parse_clash_sub_info(combined_hdrs) or nil
					local info_u = api.trim(tostring(value.info_url or ""))
					if not parsed_quota and info_u:match("^https?://") then
						local info_tmp = "/tmp/" .. tostring(cfgid) .. "_quota"
						local irc, ihc, ihdrs = curl(info_u, info_tmp, ua or "clash.meta/v1.19.10", access_mode, value.custom_headers)
						api.remove(info_tmp)
						if irc == 0 and (tonumber(ihc) or 0) < 400 and ihdrs and ihdrs ~= "" then
							parsed_quota = parse_clash_sub_info(ihdrs)
						end
					end
					if parsed_quota then
						subscribe_info[cfgid] = subscribe_info[cfgid] or {}
						for pk, pv in pairs(parsed_quota) do subscribe_info[cfgid][pk] = pv end
					end
					if resolver and resolver.nodes then
						for _, node in ipairs(parsed_nodes) do
							local dns = resolver.nodes[node.address:lower():gsub("%.$", "")]
							if dns and node.type == "sing-box" then
								node.domain_resolver = dns.domain_resolver
								node.domain_resolver_dns = dns.domain_resolver_dns
								node.domain_resolver_dns_https = dns.domain_resolver_dns_https
							end
						end
					end
					total_parsed_nodes = total_parsed_nodes + #parsed_nodes
					local old_md5 = value.md5 or ""
					local md5_content = jsonStringify(parsed_nodes)
					if resolver and resolver.domain_resolver then
						local protocol = resolver.domain_resolver
						local dns = (protocol == "udp" or protocol == "tcp") and resolver.domain_resolver_dns or ""
						local doh = protocol == "https" and resolver.domain_resolver_dns_https or ""
						md5_content = md5_content .. jsonStringify({protocol, dns or "", doh or ""})
					end
					md5_content = md5_content .. jsonStringify({
						value.filter_protocol_mode or "0",
						value.filter_protocol_list or "",
						value.remark_prefix or "",
					})
					local new_md5 = #parsed_nodes > 0 and api.md5_string(md5_content) or ""
					if #parsed_nodes > 0 then
						save_sub_diag_entry(cfgid, nil)
					else
						local empty_bhead = fs.access(tmp_file) and (fs.readfile(tmp_file) or ""):sub(1, 2048) or ""
						value._fail_diag = classify_sub_download_failure(0, value.http_code or 200, empty_bhead, access_mode)
						save_sub_diag_entry(cfgid, value._fail_diag)
					end
					-- 节点集合和最终生效的 DNS 都未变化时，跳过节点重写与服务重启。
					if not manual_sub and new_md5 ~= "" and old_md5 == new_md5 then
						sub_ok_cnt = sub_ok_cnt + 1
						sub_unchanged_cnt = sub_unchanged_cnt + 1
						if cfgid and cfgid ~= "" then
							subscribe_status[cfgid] = { last_update = tostring(os.time()), last_status = "unchanged" }
						end
						pcall(api.record_logbook_recovery, "sub.update", remark, string.format("订阅【%s】拉取已恢复正常（节点无变动，共 %d 个）。", remark, #parsed_nodes))
						log_buffer = nil -- 无物理变动，直接丢弃暂存的丢弃与计数明细
						log('订阅:【' .. remark .. '】没有变化，无需更新。')
					else
						-- 节点发生变动时，回放前置解析期间的节点统计与丢弃日志
						flush_log_buffer()
						-- 暂存有效节点及其 MD5，完成节点更新后再一起写入配置。
						if #parsed_nodes > 0 then
							sub_ok_cnt = sub_ok_cnt + 1
							if cfgid and cfgid ~= "" then
								subscribe_status[cfgid] = { last_update = tostring(os.time()), last_status = "ok" }
							end
							pcall(api.record_logbook_event, "sub.update", "info", remark, string.format("订阅【%s】更新生效，解析有效节点 %d 个。", remark, #parsed_nodes), false)
							nodeResult[#nodeResult + 1] = {
								remark = remark,
								list = parsed_nodes,
								sub_cfg = value,
								md5 = new_md5
							}
						else
							sub_fail_cnt = sub_fail_cnt + 1
							if cfgid and cfgid ~= "" then
								subscribe_status[cfgid] = { last_update = tostring(os.time()), last_status = "fail" }
							end
							pcall(api.record_logbook_event, "sub.update", "error", remark, string.format("订阅【%s】响应未解析出任何有效节点。", remark), false)
						end
					end
				else
					fail_list[#fail_list + 1] = value
					if cfgid and cfgid ~= "" then
						subscribe_status[cfgid] = { last_update = tostring(os.time()), last_status = "fail" }
					end
				end
				if not url_is_local then
					api.remove(tmp_file)
				end
			elseif cfgid and cfgid ~= "" and not subscribe_status[cfgid] then
				fail_list[#fail_list + 1] = value
				subscribe_status[cfgid] = { last_update = tostring(os.time()), last_status = "fail" }
			end
		end
		if #fail_list > 0 then
			sub_fail_cnt = sub_fail_cnt + #fail_list
			for index, value in ipairs(fail_list) do
				local dg = value._fail_diag
				local s_rmk = tostring(value.remark or value[".name"] or "subscription")
				if dg and dg.title then
					log(string.format('【%s】订阅失败 [%s]：%s（%s）', (value.remark or ""), tostring(dg.code or value.http_code or 0), dg.title, dg.tip or dg.why or ""))
					pcall(api.record_logbook_event, "sub.update", "error", s_rmk, string.format("订阅【%s】更新失败 [%s]：%s", s_rmk, tostring(dg.code or value.http_code or 0), tostring(dg.title)), false)
				else
					log(string.format('【%s】订阅失败，可能是订阅地址无效，或是网络问题，请诊断！[%s]', (value.remark or ""), tostring(value.http_code or 0)))
					pcall(api.record_logbook_event, "sub.update", "error", s_rmk, string.format("订阅【%s】下载失败 (HTTP %s)", s_rmk, tostring(value.http_code or 0)), false)
				end
			end
		end
		local nodes_changed = update_node(0)
		local info_changed = update_subscribe_info()
		local status_changed = false
		for _, sv in ipairs(subscribe_list) do
			local cid = sv[".name"]
			if cid and cid ~= "" and sv._sub_dns_lbl ~= nil and uci_get(cid) then
				local old_sd = uci_get(cid, "sub_dns") or ""
				if sv._sub_dns_lbl ~= old_sd then
					if sv._sub_dns_lbl == "" then
						uci_del(cid, "sub_dns")
					else
						uci_set(cid, "sub_dns", sv._sub_dns_lbl)
					end
					status_changed = true
				end
			end
		end
		for cid, st in pairs(subscribe_status) do
			if cid ~= "" and uci_get(cid) then
				if st.last_update and uci_get(cid, "last_update") ~= st.last_update then
					uci_set(cid, "last_update", st.last_update)
					status_changed = true
				end
				if st.last_status and uci_get(cid, "last_status") ~= st.last_status then
					uci_set(cid, "last_status", st.last_status)
					status_changed = true
				end
			end
		end
		-- 节点、引用关系和 MD5 必须在同一次提交中保存。
		for _, result in ipairs(nodeResult) do
			uci_set(result.sub_cfg[".name"], "md5", result.md5)
		end
		if api.append_cron_ledger and #subscribe_list > 0 then
			local dur_ms = math.max(1, ((api.read_monotonic_uptime_ms and api.read_monotonic_uptime_ms()) or ((os.time() or 0) * 1000)) - exec_t0_ms)
			local tgt_lbl = (#subscribe_list == 1)
				and tostring(subscribe_list[1].remark or subscribe_list[1][".name"] or "subscription")
				or string.format("全部订阅 (%d)", #subscribe_list)
			local led_st = "ok"
			if sub_fail_cnt > 0 and sub_ok_cnt == 0 then
				led_st = "error"
			elseif sub_fail_cnt > 0 then
				led_st = "warn"
			elseif sub_unchanged_cnt > 0 and sub_unchanged_cnt == sub_ok_cnt then
				led_st = "unchanged"
			end
			local sum_parts = {}
			if #nodeResult > 0 then
				sum_parts[#sum_parts + 1] = string.format("更新 %d 个订阅（有效节点 %d 个）", #nodeResult, total_parsed_nodes)
			elseif sub_unchanged_cnt > 0 then
				sum_parts[#sum_parts + 1] = string.format("%d 个订阅无变更跳过重载（节点 %d 个）", sub_unchanged_cnt, total_parsed_nodes)
			end
			if sub_fail_cnt > 0 then
				sum_parts[#sum_parts + 1] = string.format("失败 %d 个", sub_fail_cnt)
			end
			pcall(api.append_cron_ledger, {
				ts = os.time() or 0,
				task = "sub",
				trigger = quick_start and "quickstart" or (manual_sub and "manual" or "cron"),
				target = tgt_lbl,
				duration_ms = dur_ms,
				status = led_st,
				summary = (#sum_parts > 0) and table.concat(sum_parts, " · ") or "订阅同步完成",
			})
		end
		local quick_start_ready = false
		if quick_start then
			if sub_ok_cnt > 0 then
				local imported_groups = {}
				for _, sv in ipairs(subscribe_list) do
					if sv.remark and sv.remark ~= "" then
						imported_groups[sv.remark:lower()] = true
					end
				end
				local cur_nid = uci_get("@global[0]", "node") or ""
				local cur_sec = (cur_nid ~= "") and uci_get(cur_nid) or nil
				local keep_virtual = cur_sec and cur_sec.protocol
					and (cur_sec.protocol == "_shunt" or cur_sec.protocol == "_urltest")
				local pref_grps = next(imported_groups) and imported_groups or nil
				local first_node, chosen_rtt, qs_stats
				if keep_virtual then
					first_node = api.get_first_normal_node(nil, pref_grps)
				else
					log("一键导入：正在并发测速预筛最优低延迟节点...")
					first_node, chosen_rtt, qs_stats = api.select_optimal_quickstart_node(nil, pref_grps)
				end
				if first_node then
					uci_set("@global[0]", "enabled", "1")
					if not keep_virtual then
						if cur_nid ~= first_node[".name"] then
							uci_set("@global[0]", "node", first_node[".name"])
							uci_set("@global[0]", "flush_set", "1")
						end
						api.arm_quickstart_calibration(first_node[".name"])
					end
					local cur_mode = uci_get("@global[0]", "dns_mode")
					if cur_mode == "sing-box" and not has_singbox then
						uci_set("@global[0]", "dns_mode", "tcp")
					end
					local chosen_label = keep_virtual and (cur_sec.remarks or cur_nid) or (first_node.remarks or first_node[".name"])
					local total_avail = (qs_stats and qs_stats.total) or 1
					if not keep_virtual and chosen_rtt and chosen_rtt > 0 and total_avail > 1 then
						log(string.format("一键导入智能择优：已从 %d 个可用节点中优选【%s】(%dms)，已自动开启主开关（启动后将在后台完成端到端延迟校准）。", total_avail, chosen_label, chosen_rtt))
					else
						log("一键导入：已自动开启主开关，代理节点已选中：" .. chosen_label)
					end
					api.save_quickstart_summary({
						node = chosen_label,
						rtt = chosen_rtt or 0,
						total = total_avail,
						ts = os.time() or 0,
					})
					quick_start_ready = true
				else
					sub_ok_cnt = 0
					sub_fail_cnt = sub_fail_cnt + 1
					log("一键导入：未获取到当前核心可用的代理节点，未自动启动 KWall。")
				end
			else
				log("一键导入：订阅失败，未自动启动 KWall，请检查订阅地址或网络连接。")
			end
		end
		if nodes_changed or next(info_changed) or status_changed or quick_start_ready then
			uci_save(true)
			restart_required = (nodes_changed and active_outbound_changed) or quick_start_ready
			for _, value in ipairs(subscribe_list) do
				if info_changed[value[".name"]] then
					log(string.format('刷新订阅【%s】账户用量与到期时间信息。', (value.remark or "")))
				end
			end
		end
		if not quick_start_ready and api.run_subscription_post_workflow then
			local global_wf = tonumber(uci_get("@global_subscribe[0]", "post_update_workflow") or "0") or 0
			local wf_subs = {}
			for _, value in ipairs(subscribe_list) do
				local sid = value[".name"]
				local raw_wf = value.post_update_workflow
				local eff_wf = (not raw_wf or raw_wf == "" or raw_wf == "global") and global_wf or (tonumber(raw_wf) or 0)
				if eff_wf >= 1 and value.remark and value.remark ~= "" then
					wf_subs[#wf_subs + 1] = {
						id = sid,
						remark = value.remark,
						workflow = eff_wf,
					}
				end
			end
			if #wf_subs > 0 then
				local ok_wf, wf_res = pcall(api.run_subscription_post_workflow, wf_subs, arg[3] == "cron", log)
				if ok_wf and type(wf_res) == "table" and wf_res.active_changed then
					restart_required = true
				end
			end
		end
	end
end

if arg[1] == "start" then
	local sub_had_exception = false
	log('开始订阅...')
	xpcall(execute, function(e)
		sub_had_exception = true
		flush_log_buffer()
		log(e)
		if type(debug) == "table" and type(debug.traceback) == "function" then
			log(debug.traceback())
		end
		log('订阅发生错误。')
	end)
	log('订阅完毕...\n')
	if is_manual_session then
		if sub_had_exception or (sub_ok_cnt == 0 and (sub_fail_cnt > 0 or sub_total_cnt == 0)) then
			write_sub_state("error")
		elseif sub_fail_cnt > 0 then
			write_sub_state("warn")
		else
			write_sub_state("ok")
		end
	end
elseif arg[1] == "add" then
	local link_file = (arg[3] and arg[3] ~= "") and arg[3] or "/tmp/kwall_links.conf"
	local f = assert(io.open(link_file, 'r'))
	local raw = f:read('*all')
	f:close()
	local function fetch_add_provider(p_url)
		local p_tmp = "/tmp/kwl_add_prov_" .. api.gen_random_char(6)
		local prc, phc = curl(p_url, p_tmp, "clash.meta/v1.19.10", nil)
		local p_content = (prc == 0 and (tonumber(phc) or 200) < 400 and fs.access(p_tmp)) and fs.readfile(p_tmp) or nil
		api.remove(p_tmp)
		return p_content, (not p_content) and ("HTTP " .. tostring(phc or prc)) or nil
	end
	raw = parseClashNode(raw, arg[2], false, fetch_add_provider)
	parse_link(raw, "1", arg[2])
	if update_node(1) then uci_save(true) end
	api.remove(link_file)
elseif arg[1] == "truncate" then
	truncate_nodes(arg[2])
	if arg[2] and arg[2] ~= "" then
		uci_foreach("subscribe_list", function(s)
			if s.remark == arg[2] then
				save_sub_skipped_entry(s[".name"], nil)
			end
		end)
	else
		api.remove(SUB_SKIPPED_FILE)
	end
end
update_lock:close()
if restart_required then
	local action = arg[3] == "cron" and " cron" or ""
	luci.sys.call("(/etc/init.d/kwall restart" .. action .. ") </dev/null >/dev/null 2>&1 &")
end
