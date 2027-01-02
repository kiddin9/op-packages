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
local http_write_json, http_write_json_error, get_node_short_remark, read_tail_text, detect_runtime_fault, ensure_normal_dns_mode, persist_uci_without_procd_reload, trigger_background_service_reload, clash_api_request, build_node_remark_map, clean_org_label, ipv4_to_u32, is_ip_in_chnroute, domain_in_list_file, match_custom_rule_lists, match_simple_rule_for_target = _C.http_write_json, _C.http_write_json_error, _C.get_node_short_remark, _C.read_tail_text, _C.detect_runtime_fault, _C.ensure_normal_dns_mode, _C.persist_uci_without_procd_reload, _C.trigger_background_service_reload, _C.clash_api_request, _C.build_node_remark_map, _C.clean_org_label, _C.ipv4_to_u32, _C.is_ip_in_chnroute, _C.domain_in_list_file, _C.match_custom_rule_lists, _C.match_simple_rule_for_target

local M = {}
local fast_poll_clash_connections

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
			local rid = hop:match("^kwl%-step:rule:(.+)$") or hop:match("^kwl%-rule%-(.+)$")
			if rid and step_meta_map[rid] then
				return step_meta_map[rid].label, step_meta_map[rid].kind
			end
			if hop == "kwl-step:scene:webrtc" then
				return i18n.translate("WebRTC Leak Protection"), "scene"
			elseif hop == "kwl-step:scene:direct_list" then
				return i18n.translate("Direct List"), "scene"
			elseif hop == "kwl-step:scene:proxy_list" then
				return i18n.translate("Proxy List"), "scene"
			elseif hop == "kwl-step:scene:chn_direct" then
				return i18n.translate("Bypass Mainland China"), "scene"
			elseif hop == "kwl-step:scene:chn_fallback" then
				return i18n.translate("Mainland China Domestic Fallback"), "scene"
			end
		end
	end
	local rp = tostring(c.rulePayload or ""):lower()
	local rlow = tostring(rule_txt or ""):lower()
	if rp:find("geosite/cn", 1, true) or rp:find("geolocation-cn", 1, true) or rp:find("geoip/cn", 1, true) or rp:find("kwl_chnroute_rs", 1, true) or rp:find("kwl_geosite_cn", 1, true)
		or rlow:find("geosite/cn", 1, true) or rlow:find("geoip/cn", 1, true) or rlow:find("kwl_chnroute_rs", 1, true) or rlow:find("kwl_geosite_cn", 1, true) or rlow:find("ip_is_private", 1, true) then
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


-- [[ r53 Top 2: Zero-Subprocess (<0.5ms) In-Memory IPv4/IPv6 Binary Search over chnroute + Rule-Payload Region Extractor ]]
local function _ipv4_to_uint32_fast(ip)
	if type(ip) ~= "string" then return nil end
	local a, b, c, d = ip:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
	if not a then return nil end
	a, b, c, d = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
	if not (a and b and c and d) or a > 255 or b > 255 or c > 255 or d > 255 then return nil end
	return ((a * 256 + b) * 256 + c) * 256 + d, a, b
end

local _WELL_KNOWN_ANYCAST_IPS = {
	["1.1.1.1"] = "Anycast", ["1.0.0.1"] = "Anycast",
	["8.8.8.8"] = "US", ["8.8.4.4"] = "US",
	["9.9.9.9"] = "CH", ["208.67.222.222"] = "US",
	["223.5.5.5"] = "CN", ["223.6.6.6"] = "CN",
	["119.29.29.29"] = "CN", ["114.114.114.114"] = "CN",
}

local function classify_target_ip_region_fast(dip, rule_txt, host_str)
	-- 1. Extract explicit ISO region if rule matched geoip/geosite country code (e.g. geoip(US), geosite:jp, geoip-hk)
	if type(rule_txt) == "string" and rule_txt ~= "" then
		local cc = rule_txt:lower():match("geoip[%(:%-_/]([a-z][a-z])[%)%s,$]")
			or rule_txt:lower():match("geoip[%(:%-_/]([a-z][a-z])$")
			or rule_txt:lower():match("geosite[%(:%-_/](cn)[%)%s,$]")
		if cc and cc ~= "private" then
			return cc:upper()
		end
	end
	if type(host_str) == "string" and host_str:lower():match("%.cn$") then
		return "CN"
	end
	if type(dip) ~= "string" or dip == "" then return "" end
	if _WELL_KNOWN_ANYCAST_IPS[dip] then return _WELL_KNOWN_ANYCAST_IPS[dip] end

	-- IPv6 fast classification (recognizes KWall 2001:2::/48 FakeIP6 and searches chnroute6)
	if dip:find(":", 1, true) then
		local dl = dip:lower()
		if dl:find("^2001:2:") or dl:find("^fc00:") then return "FakeIP" end
		if dl == "::1" or dl:find("^fe80:") or dl:find("^fd") then
			return "LAN"
		end
		return is_ip_in_chnroute(dl) and "CN" or "Global"
	end

	local u, o1, o2 = _ipv4_to_uint32_fast(dip)
	if not u then return "" end
	-- FakeIP 198.18.0.0/15
	if o1 == 198 and (o2 == 18 or o2 == 19) then return "FakeIP" end
	-- Private / Loopback / CGNAT / Link-Local
	if o1 == 10 or o1 == 127 or (o1 == 192 and o2 == 168) or (o1 == 172 and o2 >= 16 and o2 <= 31) or (o1 == 100 and o2 >= 64 and o2 <= 127) or (o1 == 169 and o2 == 254) then
		return "LAN"
	end
	return is_ip_in_chnroute(u) and "CN" or "Global"
end

local function humanize_chain(chains, node_map)
	if type(chains) ~= "table" or #chains == 0 then
		return "-", ""
	end
	local filtered = {}
	for _, h in ipairs(chains) do
		local hs = tostring(h or "")
		if hs ~= "" and not hs:find("^kwl%-step:") then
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
		local base = t:match("^splp%-[^%-]+%-(.+)$") or t:match("^spl%-(.+)$") or t:match("^kwl%-fo%-(.+)$") or t:match("^kwl%-live%-(.+)$") or t:match("^ut%-(.+)$")
		if base and node_map[base] then return node_map[base] end
		local pre = t:match("^.+ %-> ([^:]+)")
		if pre and node_map[pre] then return node_map[pre] end
		return t
	end
	local full_hops = {}
	for hi = #filtered, 1, -1 do
		local hlbl = resolve_tag(tostring(filtered[hi] or ""))
		if hlbl ~= "" and full_hops[#full_hops] ~= hlbl then
			full_hops[#full_hops + 1] = hlbl
		end
	end
	local full_str = (#full_hops > 0) and table.concat(full_hops, " → ") or "-"
	local leaf_lbl = resolve_tag(leaf_raw)
	local grp_lbl = ""
	if #full_hops >= 2 then
		for hi = 1, #full_hops - 1 do
			local cand_g = full_hops[hi]
			if cand_g ~= "" and cand_g ~= leaf_lbl and not cand_g:find("^kwl%-rule%-") and cand_g ~= "kwl-spl-def" and cand_g ~= "kwl-live" then
				grp_lbl = cand_g
				break
			end
		end
	end
	local top_lbl = (top_raw ~= "" and top_raw ~= leaf_raw and not top_raw:find("^kwl%-rule%-") and top_raw ~= "kwl-spl-def" and top_raw ~= "kwl-live") and resolve_tag(top_raw) or grp_lbl
	if top_lbl ~= "" and top_lbl ~= leaf_lbl then
		return top_lbl .. " → " .. leaf_lbl, leaf_raw, full_str, top_lbl, leaf_lbl
	end
	return leaf_lbl, leaf_raw, full_str, "", leaf_lbl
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

local function parse_rfc3339_ms(s)
	if type(s) ~= "string" or s == "" then return 0 end
	local Y, M, D, h, m, sec, rest = s:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)[Tt ](%d%d):(%d%d):(%d%d)(.*)$")
	if not Y then return 0 end
	Y, M, D = tonumber(Y), tonumber(M), tonumber(D)
	h, m, sec = tonumber(h), tonumber(m), tonumber(sec)
	local ms = 0
	if rest and rest:sub(1, 1) == "." then
		local frac, after = rest:match("^%.(%d+)(.*)$")
		if frac then
			ms = tonumber((frac .. "000"):sub(1, 3)) or 0
			rest = after or ""
		end
	end
	local tz_offset_sec = 0
	if rest and rest ~= "" and rest ~= "Z" and rest ~= "z" then
		local sign, tzh, tzm = rest:match("^([%+%-])(%d%d):?(%d%d)$")
		if sign then
			tz_offset_sec = (tonumber(tzh) * 3600 + tonumber(tzm) * 60) * (sign == "-" and -1 or 1)
		end
	end
	local y = Y - (M <= 2 and 1 or 0)
	local era = math.floor((y >= 0 and y or (y - 399)) / 400)
	local yoe = y - era * 400
	local mp = M + (M > 2 and -3 or 9)
	local doy = math.floor((153 * mp + 2) / 5) + D - 1
	local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
	local days = era * 146097 + doe - 719468
	local utc_sec = days * 86400 + h * 3600 + m * 60 + sec - tz_offset_sec
	return utc_sec * 1000 + ms
end

local CAPTURE_DIRECT_TS_FILE = "/var/run/" .. appname .. "_capture_direct.ts"
local CAPTURE_DIRECT_LEASE_SEC = 60

local function get_capture_direct_state(refresh_hb, test_opts)
	local can_cap = (test_opts and test_opts.can_capture_direct ~= nil)
		and (test_opts.can_capture_direct and true or false)
		or (api.get_cache_var("CAPTURE_DIRECT_SUPPORTED") == "1")
	local already_core = (api.get_cache_var("DIRECT_ALREADY_IN_CORE") == "1")
	if not can_cap then
		return false, false, 0, already_core
	end
	local ts_path = (test_opts and test_opts.capture_ts_file) or CAPTURE_DIRECT_TS_FILE
	if fs.access(ts_path) then
		local now = os.time()
		local ts = tonumber(api.trim(fs.readfile(ts_path) or "")) or 0
		if ts > 0 and (now - ts) < CAPTURE_DIRECT_LEASE_SEC then
			if refresh_hb then
				fs.writefile(ts_path, tostring(now))
				return true, true, CAPTURE_DIRECT_LEASE_SEC, already_core
			end
			return true, true, math.max(1, CAPTURE_DIRECT_LEASE_SEC - (now - ts)), already_core
		end
	end
	return false, true, 0, already_core
end

local function connections_capture(test_opts)
	local g_enabled = (uci_get("@global[0]", "enabled") == "1")
	if not g_enabled then
		http_write_json({ ok = false, capture_direct = false, can_capture_direct = false, capture_ttl = 0 })
		return
	end
	local act = api.trim((test_opts and test_opts.act) or http.formvalue("act") or "")
	if act == "hb" then
		local cap_on, can_cap, cap_ttl, already_core = get_capture_direct_state(true, test_opts)
		http_write_json({
			ok = true,
			capture_direct = cap_on,
			can_capture_direct = can_cap,
			capture_ttl = cap_ttl,
			direct_already_in_core = already_core,
		})
		return
	end
	local enable = (((test_opts and test_opts.enable) or http.formvalue("enable") or "") == "1")
	local can_cap = (test_opts and test_opts.can_capture_direct ~= nil)
		and (test_opts.can_capture_direct and true or false)
		or (api.get_cache_var("CAPTURE_DIRECT_SUPPORTED") == "1")
	if enable then
		if not can_cap then
			http_write_json({ ok = false, capture_direct = false, can_capture_direct = false, capture_ttl = 0 })
			return
		end
		if not (test_opts and test_opts.skip_nft_exec) then
			luci.sys.call("/usr/share/kwall/nftables.sh capture_direct_on >/dev/null 2>&1")
		else
			fs.writefile((test_opts and test_opts.capture_ts_file) or CAPTURE_DIRECT_TS_FILE, tostring(os.time()))
		end
	else
		if not (test_opts and test_opts.skip_nft_exec) then
			luci.sys.call("/usr/share/kwall/nftables.sh capture_direct_off >/dev/null 2>&1")
		else
			pcall(api.remove, (test_opts and test_opts.capture_ts_file) or CAPTURE_DIRECT_TS_FILE)
		end
	end
	local cap_on, can_cap_now, cap_ttl, already_core = get_capture_direct_state(false, test_opts)
	http_write_json({
		ok = true,
		capture_direct = cap_on,
		can_capture_direct = can_cap_now,
		capture_ttl = cap_ttl,
		direct_already_in_core = already_core,
	})
end

local function get_cached_lan_by_ip()
	local cache_f = api.TMP_PATH .. "/.lan_devs_cache.json"
	local st = fs.stat(cache_f)
	local now_ts = os.time() or 0
	if st and st.mtime and (now_ts - st.mtime) <= 10 and (st.size or 0) > 2 then
		local ok, obj = pcall(jsonParse, fs.readfile(cache_f) or "")
		if ok and type(obj) == "table" then
			return obj
		end
	end
	local _, _, lan_by_ip = api.get_lan_devices()
	if type(lan_by_ip) == "table" and fs.access(api.TMP_PATH) then
		local tmp_f = cache_f .. ".tmp"
		fs.writefile(tmp_f, jsonStringify(lan_by_ip) or "{}")
		os.rename(tmp_f, cache_f)
	end
	return lan_by_ip or {}
end

local function connections_data(test_opts)
	local g_enabled = (uci_get("@global[0]", "enabled") == "1")
	if not g_enabled then
		http_write_json({ ok = true, backend = "stopped", active_count = 0, upload_total = 0, download_total = 0, connections = {} })
		return
	end
	local want_hb = (((test_opts and test_opts.capture_hb) or (not test_opts and http.formvalue("capture_hb")) or "") == "1")
	local cap_on, can_cap, cap_ttl, already_core = get_capture_direct_state(want_hb, test_opts)

	local lan_by_ip = (test_opts and test_opts.lan_by_ip) or get_cached_lan_by_ip()
	local node_map = build_node_remark_map()
	local step_meta_map = build_shunt_step_meta_map()
	local api_port = (test_opts and test_opts.clash_api_port) or api.get_cache_var("CLASH_API_PORT")
	if api_port and api_port ~= "" then
		local parsed = nil
		if test_opts and test_opts.mock_clash_json then
			parsed = jsonParse(test_opts.mock_clash_json)
		else
			local secret_file = api.TMP_PATH .. "/clash_api.secret"
			local secret = fs.access(secret_file) and api.trim(fs.readfile(secret_file) or "") or ""
			parsed = fast_poll_clash_connections(api_port, secret)
		end
		if parsed and type(parsed.connections) == "table" then
			local list = {}
			local proxy_cnt, direct_cnt, block_cnt = 0, 0, 0
			local active_up_sum, active_down_sum = 0, 0
			local skipped_direct_up, skipped_direct_down = 0, 0
			for _, c in ipairs(parsed.connections) do
				local out_lbl, leaf_raw, full_chain_lbl, out_grp_lbl, out_leaf_lbl = humanize_chain(c.chains, node_map)
				local up = tonumber(c.upload) or 0
				local down = tonumber(c.download) or 0
				if leaf_raw == "dns-out" then
					skipped_direct_up = skipped_direct_up + up
					skipped_direct_down = skipped_direct_down + down
				else
					local row_verdict = "proxy"
					if leaf_raw == "direct" then
						row_verdict = "direct"
						direct_cnt = direct_cnt + 1
						skipped_direct_up = skipped_direct_up + up
						skipped_direct_down = skipped_direct_down + down
					elseif leaf_raw == "block" then
						row_verdict = "block"
						block_cnt = block_cnt + 1
						skipped_direct_up = skipped_direct_up + up
						skipped_direct_down = skipped_direct_down + down
					else
						proxy_cnt = proxy_cnt + 1
						active_up_sum = active_up_sum + up
						active_down_sum = active_down_sum + down
					end
					local md = type(c.metadata) == "table" and c.metadata or {}
					local sip = tostring(md.sourceIP or "")
					local sport = tostring(md.sourcePort or "")
					local dip = tostring(md.destinationIP or "")
					local dport = tostring(md.destinationPort or "")
					local inb = tostring((md.inboundName and md.inboundName ~= "" and md.inboundName) or md.type or "")
					local dev = (sip ~= "" and lan_by_ip and lan_by_ip[sip]) or nil
					local host = tostring(md.host ~= "" and md.host or (md.sniffHost ~= "" and md.sniffHost or dip))
					local dst = format_host_port(host, dport)
					local net = tostring(md.network or "tcp"):upper()
					local rule_txt = tostring(c.rule or "")
					if c.rulePayload and tostring(c.rulePayload) ~= "" then
						rule_txt = rule_txt .. "(" .. tostring(c.rulePayload) .. ")"
					end
					local step_lbl, step_kind = resolve_connection_step(c, c.chains, step_meta_map, (rule_txt ~= "") and rule_txt or "final")
					local start_raw = tostring(c.start or "")
					local start_ms = parse_rfc3339_ms(start_raw)
					list[#list + 1] = {
						id = tostring(c.id or ""),
						src_ip = sip,
						sport = sport,
						src_mac = (dev and dev.mac and dev.mac ~= "") and dev.mac or "",
						src_name = (dev and dev.name and dev.name ~= "") and dev.name or "",
						host = host,
						dst = dst,
						dip = dip,
						dport = dport,
						inbound = inb,
						proto = net,
						rule = (rule_txt ~= "") and rule_txt or "final",
						step_label = step_lbl,
						step_kind = step_kind,
						verdict = row_verdict,
						outbound = out_lbl,
						outbound_group = out_grp_lbl or "",
						outbound_leaf = out_leaf_lbl or out_lbl,
						dst_region = classify_target_ip_region_fast(dip, rule_txt, host),
						chains_full = full_chain_lbl or out_lbl,
						upload = up,
						download = down,
						start = start_raw,
						start_ms = start_ms,
					}
				end
			end
			table.sort(list, function(a, b)
				if (a.start_ms or 0) ~= (b.start_ms or 0) then
					return (a.start_ms or 0) > (b.start_ms or 0)
				end
				local ta = (a.download or 0) + (a.upload or 0)
				local tb = (b.download or 0) + (b.upload or 0)
				if ta ~= tb then
					return ta > tb
				end
				return tostring(a.id or "") > tostring(b.id or "")
			end)
			local all_cnt = #list
			if all_cnt > 300 then
				local trimmed = {}
				for i = 1, 300 do trimmed[i] = list[i] end
				list = trimmed
			end
			local tot_up = math.max(active_up_sum, (tonumber(parsed.uploadTotal) or 0) - skipped_direct_up)
			local tot_down = math.max(active_down_sum, (tonumber(parsed.downloadTotal) or 0) - skipped_direct_down)
			http_write_json({
				ok = true,
				backend = "clash_api",
				can_close = true,
				active_count = proxy_cnt,
				direct_count = direct_cnt,
				block_count = block_cnt,
				total_count = all_cnt,
				core_memory = tonumber(parsed.memory) or 0,
				upload_total = tot_up,
				download_total = tot_down,
				server_now_ms = os.time() * 1000,
				capture_direct = cap_on,
				can_capture_direct = can_cap,
				capture_ttl = cap_ttl,
				direct_already_in_core = already_core,
				connections = list,
			})
			return
		end
	end

	http_write_json({ ok = true, backend = "unavailable", can_close = false, active_count = 0, upload_total = 0, download_total = 0, capture_direct = false, can_capture_direct = false, connections = {} })
end

local function connections_close()
	local batch_raw = api.trim(http.formvalue("ids") or "")
	local cid = api.trim(http.formvalue("id") or "")
	local api_port = api.get_cache_var("CLASH_API_PORT")
	if not api_port or api_port == "" then
		http_write_json({ ok = false })
		return
	end
	if batch_raw ~= "" then
		local batch_ids = {}
		for tok in batch_raw:gmatch("[^,%s;|]+") do
			if tok:match("^[%w%-_]+$") then
				batch_ids[#batch_ids + 1] = tok
				if #batch_ids >= 500 then break end
			end
		end
		if #batch_ids == 0 then
			http_write_json({ ok = false, closed = 0 })
			return
		end
		local closed_cnt = (type(api.clash_api_batch_delete_connections) == "function")
			and api.clash_api_batch_delete_connections(batch_ids) or 0
		http_write_json({ ok = true, closed = closed_cnt })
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
	local rc = luci.sys.call("/usr/bin/curl -fsS --connect-timeout 1 --max-time 2 -X DELETE " .. hdr .. util.shellquote(url) .. " >/dev/null 2>&1")
	http_write_json({ ok = (rc == 0), closed = (rc == 0) and ((cid == "all") and -1 or 1) or 0 })
end

local function fast_direct_tcp_probe_ms(host_or_ip, port_num, timeout_ms)
	local h = api.trim(tostring(host_or_ip or "")):gsub("^%[", ""):gsub("%]$", "")
	local p = tonumber(port_num)
	if h == "" or not p or p < 1 or p > 65535 then return nil end
	local tmo = tonumber(timeout_ms) or 500
	local lua_probe = [[local ok,nx=pcall(require,"nixio");if not ok or not nx.socket then os.exit(1) end;]]
		.. [[local h,p,tmo=os.getenv("KWL_HOST") or "",os.getenv("KWL_PORT") or "",tonumber(os.getenv("KWL_TMO")) or 500;]]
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
		util.shellquote(h), p, tmo, util.shellquote(lua_probe)
	))
	return tonumber(api.trim(out or ""))
end

local _DIAG_SIM = {}

function _DIAG_SIM.port_matches_spec(port_num, spec)
	local p = tonumber(port_num)
	if not p or p < 1 or p > 65535 then return false end
	local raw = api.trim(tostring(spec or "")):lower()
	if raw == "" or raw == "disable" or raw == "none" then return false end
	if raw == "all" or raw == "1:65535" or raw == "1-65535" then return true end
	if raw == "common" then
		raw = "21,22,25,53,80,110,143,443,465,587,853,993,995,8080,8443"
	end
	for tok in raw:gmatch("[^,%s]+") do
		local n = tok:match("^(%d+)$")
		if n then
			if tonumber(n) == p then return true end
		else
			local a, b = tok:match("^(%d+)[:%-](%d+)$")
			a, b = tonumber(a), tonumber(b)
			if a and b and p >= a and p <= b then return true end
		end
	end
	return false
end

function _DIAG_SIM.collect_lan_context(req_src)
	local lan_by_ip = get_cached_lan_by_ip()
	local lan_mode = uci_get("@global[0]", "lan_access_mode") or "blacklist"
	local acl_by_key = {}
	uci_foreach("lan_acl", function(r)
		if r.enabled == "0" then return end
		local src = api.trim(tostring(r.source or "")):lower()
		if src ~= "" then
			acl_by_key[src] = {
				id = r[".name"],
				source = r.source,
				remarks = api.trim(tostring(r.remarks or "")),
				policy = api.trim(tostring(r.policy or "none")),
				tcp_ports = api.trim(tostring(r.tcp_ports or "")),
				udp_ports = api.trim(tostring(r.udp_ports or "")),
				no_fakeip = (r.no_fakeip == "1"),
				game_mode = (r.game_mode == "1"),
			}
		end
	end)

	local cands, seen_ip = {}, {}
	for ip, info in pairs(lan_by_ip) do
		if ip and not ip:find(":", 1, true) and ip ~= "127.0.0.1" and not seen_ip[ip] then
			seen_ip[ip] = true
			local nm = api.trim(tostring(info.name or ""))
			local mac = api.trim(tostring(info.mac or "")):upper()
			local kr = acl_by_key[ip:lower()] or (mac ~= "" and acl_by_key[mac:lower()]) or nil
			if nm == "" and kr and kr.remarks ~= "" then nm = kr.remarks end
			cands[#cands + 1] = {
				ip = ip,
				mac = mac,
				name = nm,
				label = (nm ~= "") and (nm .. " (" .. ip .. ")") or ip,
			}
		end
	end
	for k, kr in pairs(acl_by_key) do
		if api.datatypes.ip4addr(k) and not seen_ip[k] then
			seen_ip[k] = true
			local nm = kr.remarks
			cands[#cands + 1] = {
				ip = k,
				mac = "",
				name = nm,
				label = (nm ~= "") and (nm .. " (" .. k .. ")") or k,
			}
		end
	end
	table.sort(cands, function(a, b)
		if (a.name ~= "") ~= (b.name ~= "") then return a.name ~= "" end
		return a.ip < b.ip
	end)
	if #cands > 32 then
		for i = #cands, 33, -1 do cands[i] = nil end
	end

	local sel = nil
	local q = api.trim(tostring(req_src or ""))
	if q ~= "" then
		local ql = q:lower()
		local info = lan_by_ip[q] or lan_by_ip[ql]
		local mac = (info and info.mac and info.mac:upper()) or (api.datatypes.macaddr(q) and q:upper() or "")
		local ip = (api.datatypes.ip4addr(q) or api.datatypes.ip6addr(q)) and q or ""
		if ip == "" and mac ~= "" then
			for lip, linfo in pairs(lan_by_ip) do
				if tostring(linfo.mac or ""):upper() == mac then ip = lip; info = linfo; break end
			end
		end
		local kr = (ip ~= "" and acl_by_key[ip:lower()]) or (mac ~= "" and acl_by_key[mac:lower()]) or acl_by_key[ql]
		local nm = (info and info.name and info.name ~= "" and info.name) or (kr and kr.remarks ~= "" and kr.remarks) or ""
		local kpol = kr and kr.policy or "none"
		local kgm = kr and kr.game_mode or false
		local blocked = false
		if lan_mode == "whitelist" then
			blocked = (kpol ~= "whitelist" and kpol ~= "port_exempt" and kpol ~= "game_mode" and not kgm)
		else
			blocked = (kpol == "bypass")
		end
		sel = {
			raw = q,
			ip = ip,
			mac = mac,
			name = nm,
			label = (nm ~= "" and ip ~= "") and (nm .. " (" .. ip .. ")") or (nm ~= "" and nm or q),
			lan_mode = lan_mode,
			kernel_policy = kpol,
			game_mode = kgm,
			tcp_ports = (kr and kr.tcp_ports ~= "" and kr.tcp_ports) or nil,
			udp_ports = (kr and kr.udp_ports ~= "" and kr.udp_ports) or nil,
			no_fakeip = (kr and kr.no_fakeip) or false,
			blocked = blocked,
		}
	end
	return sel, cands
end

function _DIAG_SIM.match_sources(src_dev, sources_arr)
	if not src_dev or type(sources_arr) ~= "table" or #sources_arr == 0 then return false end
	local sip = tostring(src_dev.ip or ""):lower()
	local smac = tostring(src_dev.mac or ""):lower()
	local sraw = tostring(src_dev.raw or ""):lower()
	local su32 = (sip ~= "" and ipv4_to_u32(sip)) or nil
	for _, tok in ipairs(sources_arr) do
		local t = api.trim(tostring(tok or "")):lower()
		if t ~= "" then
			if t == sip or t == smac or t == sraw then return true, tok end
			if su32 and t:find("/", 1, true) and not t:find(":", 1, true) and _C.ipv4_in_cidr and _C.ipv4_in_cidr(su32, t) then
				return true, tok
			end
		end
	end
	return false
end

function _DIAG_SIM.is_domain_fakeip_exempt(domain, simple_util, src_dev)
	if src_dev and src_dev.no_fakeip then return true, i18n.translate("LAN Device No-FakeIP") end
	if not domain or domain == "" then return false end
	local d = domain:lower()
	if simple_util then
		for _, ex in ipairs(simple_util.DEFAULT_FAKEIP_FILTER_EXACT or {}) do
			if d == ex:lower() then return true, i18n.translate("Built-in Real-IP Filter") end
		end
		for _, sfx in ipairs(simple_util.DEFAULT_FAKEIP_FILTER_SUFFIX or {}) do
			local sl = sfx:lower()
			if d == sl or d:sub(-(#sl + 1)) == ("." .. sl) then return true, string.format(i18n.translate(".%s Real-IP Suffix"), sl) end
		end
	end
	if domain_in_list_file(d, "/etc/kwall/rules/domains_excluded") or domain_in_list_file(d, "/usr/share/kwall/rules/domains_excluded") then
		return true, "domains_excluded"
	end
	return false
end

function _DIAG_SIM.rule_has_target_selectors(r, simple_util)
	local to_a = simple_util.to_array
	return (#to_a(r.domains) > 0) or (#to_a(r.ip_cidrs) > 0) or (#to_a(r.rule_sets) > 0)
end

function _DIAG_SIM.check_rule_net_port_proto(r, proto, dport, simple_util)
	local rnet = api.trim(tostring(r.network or "")):lower()
	if rnet ~= "" and rnet ~= "tcp,udp" and rnet ~= "udp,tcp" then
		local net_ok = false
		for w in rnet:gmatch("[^,%s]+") do
			if w == proto then net_ok = true; break end
		end
		if not net_ok then
			return false, string.format(i18n.translate("Skipped: %s-only rule"), rnet:upper())
		end
	end
	local rport = api.trim(tostring(r.port or ""))
	if rport ~= "" and not _DIAG_SIM.port_matches_spec(dport, rport) then
		return false, string.format(i18n.translate("Skipped: port %d not in [%s]"), dport, rport)
	end
	local rprotos = simple_util.to_array(r.protocol)
	if #rprotos > 0 then
		local inferred = nil
		if proto == "udp" and dport == 443 then inferred = "quic"
		elseif proto == "tcp" and dport == 443 then inferred = "tls"
		elseif proto == "tcp" and dport == 80 then inferred = "http"
		elseif dport == 53 then inferred = "dns"
		elseif proto == "udp" and (dport == 3478 or dport == 19302) then inferred = "stun" end
		local p_ok = false
		local p_join = {}
		for _, sp in ipairs(rprotos) do
			for w in tostring(sp):lower():gmatch("%S+") do
				p_join[#p_join + 1] = w
				if inferred and w == inferred then p_ok = true end
			end
		end
		if not p_ok then
			return false, string.format(i18n.translate("Skipped: requires sniffed protocol [%s]"), table.concat(p_join, ","))
		end
	end
	return true, nil
end

function _DIAG_SIM.is_node_no_udp(nid)
	if not nid or nid == "" or nid:find("^_") then return false end
	local sec = uci_get(nid)
	if not sec then return false end
	local p = tostring(sec.protocol or sec.type or ""):lower()
	if p == "http" then return true end
	if tostring(sec.udp_relay or "") == "0" or tostring(sec.udp or "") == "0" then return true end
	return false
end

local function diag_domain()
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

	local req_proto = api.trim(http.formvalue("proto") or "tcp"):lower()
	if req_proto ~= "udp" then req_proto = "tcp" end
	local req_port = tonumber(http.formvalue("dport") or http.formvalue("port"))
	if not req_port or req_port < 1 or req_port > 65535 then
		local url_port = raw_q:match("^%a[%w%+%-%.]*://[^/%?#]+:(%d+)") or (not raw_q:find("://") and not api.is_ip(raw_q) and raw_q:match(":(%d+)$"))
		req_port = tonumber(url_port) or 443
	end
	req_port = math.floor(req_port)
	local req_src = api.trim(http.formvalue("src") or "")
	local src_dev, lan_candidates = _DIAG_SIM.collect_lan_context(req_src)

	local node_map = build_node_remark_map()
	local g_enabled = (uci_get("@global[0]", "enabled") == "1")
	local is_rh = api.is_returnhome_mode()
	local g_node = uci_get("@global[0]", "node") or ""
	local is_shunt = (g_node ~= "" and uci_get(g_node, "protocol") == "_shunt")
	local kb_active = (api.get_cache_var("SIMPLE_KERNEL_BYPASS") == "1")
	local custom_override_active = (uci_get("@global_singbox[0]", "custom_override_enable") == "1")

	-- 0. Stage 1 WAN Baseline Connectivity Check (only when service is enabled; < 5ms pure static deduction when paused/offline)
	local wan_ms = nil
	if g_enabled then
		local wan_probe_ip = is_rh and "1.1.1.1" or "223.5.5.5"
		wan_ms = fast_direct_tcp_probe_ms(wan_probe_ip, 53, 450)
		if not wan_ms then
			wan_ms = fast_direct_tcp_probe_ms(is_rh and "8.8.8.8" or "119.29.29.29", 53, 400)
		end
	end
	local wan_ok = (wan_ms ~= nil and wan_ms > 0)

	-- 1. Live DNS Resolution: query Sing-Box in-memory DNSRouter (/dns/query) first, fallback to active DNS port
	local dns_port = api.get_cache_var("DNS_COOP_ACTIVE_PORT") or api.get_cache_var("ACL_default_dns_port") or "53"
	local resolved_ips = {}
	local dns_t0 = api.read_monotonic_ms and api.read_monotonic_ms() or 0
	local seen_rip = {}
	local function add_resolved_ip(val)
		val = api.trim(tostring(val or ""))
		if val ~= "" and val ~= "127.0.0.1" and val ~= "::1" and api.is_ip(val) and not seen_rip[val] then
			seen_rip[val] = true
			resolved_ips[#resolved_ips + 1] = val
		end
	end
	if is_ip_target then
		resolved_ips[1] = clean_target
	elseif g_enabled then
		local _has_timeout_bin = (fs.access("/usr/bin/timeout") or fs.access("/bin/timeout")) and true or false
		local function wrap_ns_timeout(sec, inner_cmd)
			if _has_timeout_bin then
				return "LC_ALL=C timeout " .. tostring(sec) .. " " .. inner_cmd
			end
			return "sh -c '( LC_ALL=C " .. inner_cmd .. " ) & _tp=$!; ( sleep " .. tostring(sec) .. "; kill -9 $_tp 2>/dev/null ) & _wp=$!; wait $_tp 2>/dev/null; _rc=$?; kill -9 $_wp 2>/dev/null; exit $_rc'"
		end
		local function query_local_nslookup()
			local pnum = tonumber(dns_port) or 53
			local ns_cmd
			if pnum == 53 then
				ns_cmd = wrap_ns_timeout(2, "busybox nslookup " .. util.shellquote(clean_target) .. " 127.0.0.1 2>/dev/null")
			else
				ns_cmd = wrap_ns_timeout(2, "busybox nslookup " .. util.shellquote(clean_target) .. " 127.0.0.1:" .. tostring(pnum) .. " 2>/dev/null")
					.. " || " .. wrap_ns_timeout(2, "busybox nslookup " .. util.shellquote(clean_target) .. " '127.0.0.1#" .. tostring(pnum) .. "' 2>/dev/null")
			end
			local _, ns_out = api.exec_call_as_direct(ns_cmd)
			local after_name = false
			for line in tostring(ns_out or ""):gmatch("[^\r\n]+") do
				if line:match("^%s*Name:") then after_name = true end
				if after_name then
					local cand = line:match("^%s*Address%s*%d*:%s*(%S+)")
					if cand then add_resolved_ip(cand) end
				end
			end
		end
		local function query_clash_dns()
			local api_port = api.get_cache_var("CLASH_API_PORT")
			if api_port and api_port ~= "" then
				for _, qtype in ipairs({ "A", "AAAA" }) do
					local dq = clash_api_request("GET", "/dns/query?name=" .. util.urlencode(clean_target) .. "&type=" .. qtype, nil, 2)
					if dq and type(dq.Answer) == "table" then
						for _, rr in ipairs(dq.Answer) do
							if type(rr) == "table" and rr.data then
								add_resolved_ip(rr.data)
							end
						end
					end
					if #resolved_ips > 0 and qtype == "A" then break end
				end
			end
		end
		if is_shunt then
			query_clash_dns()
			if #resolved_ips == 0 then query_local_nslookup() end
		else
			query_local_nslookup()
			if #resolved_ips == 0 then query_clash_dns() end
		end
	end

	local dns_t1 = api.read_monotonic_ms and api.read_monotonic_ms() or dns_t0
	local dns_ms = (not is_ip_target and g_enabled and dns_t1 >= dns_t0) and math.max(1, math.floor(dns_t1 - dns_t0 + 0.5)) or nil

	local first_v4 = nil
	for _, rip in ipairs(resolved_ips) do
		if ipv4_to_u32(rip) then first_v4 = rip; break end
	end
	local first_u32 = first_v4 and ipv4_to_u32(first_v4) or (is_ip_target and ipv4_to_u32(clean_target) or nil)
	local is_fakeip = (first_v4 ~= nil and first_v4:find("^198%.18%.") ~= nil)
	local is_chn_ip = (not is_fakeip) and ((first_v4 and is_ip_in_chnroute(first_v4)) or (is_ip_target and is_ip_in_chnroute(clean_target))) or false

	-- 2. Router Ingress Gate + Static Rule Step Deduction
	local matched_rule = ""
	local matched_detail = ""
	local verdict = "proxy"
	local dns_channel = ""
	local outbound_label = ""
	local resolved_out_nid = nil
	local rule_steps = {}
	local ingress_stage = { state = "ok", detail = req_proto:upper() .. " :" .. tostring(req_port) }
	local quic_rejected = false
	local udp_unsupported_warn = false
	local simple_util = is_shunt and require("luci.kwall.util_simple_shunt") or nil
	local fakeip_exempt, fakeip_exempt_why = _DIAG_SIM.is_domain_fakeip_exempt(not is_ip_target and clean_target or nil, simple_util, src_dev)

	local function push_step(name, st, detail, out_txt)
		if #rule_steps < 24 then
			rule_steps[#rule_steps + 1] = { rule = name, state = st, status = st, detail = detail or "", reason = detail or "", outbound = out_txt or "" }
		end
	end

	local function resolve_target_display(nid, auto_kw, eff_def)
		if not nid or nid == "" or nid == "_default" then nid = eff_def end
		if nid == "_direct" then return i18n.translate("Direct Connection"), "direct", nil end
		if nid == "_blackhole" then return i18n.translate("Blackhole (Block)"), "block", nil end
		if api.is_dynamic_shunt_target(nid) then
			local cands = api.get_dynamic_shunt_candidates(nid, auto_kw, 3)
			local grp_name = (nid == "_ai_sticky") and i18n.translate("AI Anti-Ban Sticky") or (node_map["spl-" .. nid:gsub("^_", ""):gsub("_", "-")] or nid)
			if cands and #cands > 0 then
				return grp_name .. " → " .. (node_map[cands[1]] or cands[1]), "proxy", cands[1]
			end
			local fb_lbl, fb_v, fb_id = resolve_target_display(eff_def, nil, "_direct")
			return grp_name .. " (" .. i18n.translate("No match · Fallback Default") .. ": " .. fb_lbl .. ")", fb_v, fb_id
		end
		if uci_get("@global[0]", "failover_enable") == "1" and nid == eff_def then
			local fo_cur = api.get_cache_var("socks_failover") or nid
			return i18n.translate("Smart Optimal") .. " → " .. (node_map[fo_cur] or fo_cur), "proxy", fo_cur
		end
		return node_map[nid] or nid, "proxy", nid
	end

	local function format_remote_dns_label(want_fake)
		if want_fake then
			if fakeip_exempt then
				return i18n.translate("Remote DNS") .. " (" .. i18n.translate("Bypassed FakeIP") .. ": " .. tostring(fakeip_exempt_why) .. ")"
			end
			return "FakeDNS (198.18.0.0/16)"
		end
		return i18n.translate("Remote DNS")
	end

	-- 2A. Evaluate Kernel nftables Ingress / LAN Device ACL / Port Redirection Gate
	local client_proxy_on = (uci_get("@global[0]", "client_proxy") ~= "0")
	local localhost_proxy_on = (uci_get("@global[0]", "localhost_proxy") ~= "0")
	local no_redir_spec = (req_proto == "udp")
		and (uci_get("@global_forwarding[0]", "udp_no_redir_ports") or "disable")
		or (uci_get("@global_forwarding[0]", "tcp_no_redir_ports") or "disable")
	local redir_spec = (req_proto == "udp")
		and (uci_get("@global_forwarding[0]", "udp_redir_ports") or "1:65535")
		or (uci_get("@global_forwarding[0]", "tcp_redir_ports") or "22,25,53,80,143,443,853,873,5222,8080,8443,9418")

	if src_dev and not client_proxy_on then
		matched_rule = i18n.translate("Client Proxy Disabled (LAN Direct)")
		matched_detail = src_dev.label
		verdict = "direct"
		outbound_label = i18n.translate("Direct Connection")
		dns_channel = i18n.translate("Direct DNS")
		ingress_stage = { state = "warn", detail = i18n.translate("LAN Transparent Proxy Off") }
		push_step(matched_rule, "hit", src_dev.label, outbound_label)
	elseif not src_dev and not localhost_proxy_on and not client_proxy_on then
		matched_rule = i18n.translate("All Transparent Ingresses Disabled")
		verdict = "direct"
		outbound_label = i18n.translate("Direct Connection")
		dns_channel = i18n.translate("Direct DNS")
		ingress_stage = { state = "warn", detail = i18n.translate("Explicit Socks/HTTP Only") }
		push_step(matched_rule, "hit", "client_proxy=0 & localhost_proxy=0", outbound_label)
	elseif src_dev and src_dev.blocked then
		matched_rule = i18n.translate("LAN Device ACL (Kernel Direct Bypass)")
		matched_detail = src_dev.label .. " (" .. tostring(src_dev.kernel_policy) .. ")"
		verdict = "direct"
		outbound_label = i18n.translate("Direct Connection")
		dns_channel = i18n.translate("Direct DNS")
		ingress_stage = { state = "ok", detail = src_dev.label .. " · " .. i18n.translate("Direct Bypass") }
		push_step(matched_rule, "hit", matched_detail, outbound_label)
	elseif src_dev and ((req_proto == "tcp" and src_dev.tcp_ports and not _DIAG_SIM.port_matches_spec(req_port, src_dev.tcp_ports))
		or (req_proto == "udp" and src_dev.udp_ports and not _DIAG_SIM.port_matches_spec(req_port, src_dev.udp_ports))) then
		local p_spec = (req_proto == "udp") and src_dev.udp_ports or src_dev.tcp_ports
		matched_rule = i18n.translate("LAN Device Port Exemption")
		matched_detail = string.format("%s · %s :%d ∉ [%s]", src_dev.label, req_proto:upper(), req_port, tostring(p_spec))
		verdict = "direct"
		outbound_label = i18n.translate("Direct Connection")
		dns_channel = i18n.translate("Direct DNS")
		ingress_stage = { state = "ok", detail = req_proto:upper() .. " :" .. tostring(req_port) .. " " .. i18n.translate("Exempted") }
		push_step(matched_rule, "hit", matched_detail, outbound_label)
	elseif _DIAG_SIM.port_matches_spec(req_port, no_redir_spec) then
		matched_rule = string.format("%s %s (:%d)", req_proto:upper(), i18n.translate("Excluded No-Redir Ports"), req_port)
		matched_detail = tostring(no_redir_spec)
		verdict = "direct"
		outbound_label = i18n.translate("Direct Connection")
		dns_channel = i18n.translate("Direct DNS")
		ingress_stage = { state = "ok", detail = req_proto:upper() .. " :" .. tostring(req_port) .. " · No-Redir" }
		push_step(matched_rule, "hit", matched_detail, outbound_label)
	elseif src_dev and not _DIAG_SIM.port_matches_spec(req_port, redir_spec) then
		matched_rule = string.format("%s %s (:%d)", req_proto:upper(), i18n.translate("Port Not in Redir Scope"), req_port)
		matched_detail = i18n.translate("Configured redir ports") .. ": " .. tostring(redir_spec)
		verdict = "direct"
		outbound_label = i18n.translate("Direct Connection")
		dns_channel = i18n.translate("Direct DNS")
		ingress_stage = { state = "warn", detail = req_proto:upper() .. " :" .. tostring(req_port) .. " · " .. i18n.translate("Unredirected") }
		push_step(matched_rule, "hit", matched_detail, outbound_label)
	else
		ingress_stage = {
			state = "ok",
			detail = (src_dev and (src_dev.name ~= "" and src_dev.name or src_dev.ip or src_dev.raw) .. " · " or "") .. req_proto:upper() .. " :" .. tostring(req_port),
		}
	end

	-- 2B. Core Routing Rules Evaluation (when traffic enters Sing-Box)
	if matched_rule == "" then
		if is_shunt then
			local snode = uci_get(g_node) or {}
			local eff_def = simple_util.get_effective_default_node(snode)
			local global_fake = api.is_fakedns_enabled(snode)
			local def_lbl_shunt, def_v_shunt, def_id_shunt = resolve_target_display(eff_def, nil, "_direct")
			local def_fake = global_fake and (def_v_shunt == "proxy")
			local function apply_cl_hit(cl_hit)
				if not cl_hit then return false end
				if cl_hit.verdict == "proxy" and def_v_shunt ~= "proxy" then
					return false
				end
				matched_rule = cl_hit.rule
				matched_detail = cl_hit.detail or ""
				if cl_hit.verdict == "block" then
					verdict = "block"
					outbound_label = i18n.translate("Blackhole (Block)")
					dns_channel = "NOERROR"
				elseif cl_hit.verdict == "direct" then
					verdict = "direct"
					outbound_label = i18n.translate("Direct Connection")
					dns_channel = i18n.translate("Direct DNS")
				else
					verdict = def_v_shunt
					outbound_label = def_lbl_shunt
					resolved_out_nid = def_id_shunt
					dns_channel = format_remote_dns_label(def_fake)
				end
				push_step(matched_rule, "hit", matched_detail, outbound_label)
				return true
			end
			apply_cl_hit(match_custom_rule_lists(clean_target, is_ip_target, resolved_ips, { is_returnhome = is_rh, phase = "pre_shunt" }))
			uci_foreach("simple_shunt_rule", function(r)
				if matched_rule ~= "" or r.enabled == "0" or not r.node or r.node == "" then return end
				local r_title = r.remarks or r[".name"]
				local srcs = simple_util.to_array(r.sources)
				local has_srcs = (#srcs > 0)
				local has_t_sel = _DIAG_SIM.rule_has_target_selectors(r, simple_util)
				local net_ok, net_skip_why = _DIAG_SIM.check_rule_net_port_proto(r, req_proto, req_port, simple_util)
				local t_ok, t_why = false, nil
				if has_t_sel then
					t_ok, t_why = match_simple_rule_for_target(r, not is_ip_target and clean_target or nil, first_u32, is_ip_target and clean_target or first_v4)
				else
					t_ok, t_why = true, i18n.translate("All traffic from matched source/port")
				end

				if has_srcs then
					if not src_dev then
						if t_ok and net_ok then
							push_step(r_title, "skip", i18n.translate("Device-scoped rule (pick LAN device above to match)") .. ": " .. table.concat(srcs, ", "))
						end
						return
					end
					local s_ok, s_tok = _DIAG_SIM.match_sources(src_dev, srcs)
					if not s_ok then
						if t_ok and net_ok then
							push_step(r_title, "skip", string.format(i18n.translate("Skipped: source %s not in [%s]"), tostring(src_dev.ip or src_dev.raw), table.concat(srcs, ", ")))
						end
						return
					end
					t_why = (t_why and t_why ~= "" and (t_why .. " · ") or "") .. "src: " .. tostring(s_tok)
				end

				if not net_ok then
					if t_ok then push_step(r_title, "skip", net_skip_why) end
					return
				end

				if t_ok then
					matched_rule = r_title
					matched_detail = t_why or ""
					outbound_label, verdict, resolved_out_nid = resolve_target_display(r.node, r.auto_keyword, eff_def)
					if verdict == "direct" then
						dns_channel = i18n.translate("Direct DNS")
					elseif verdict == "block" then
						dns_channel = "NOERROR (" .. i18n.translate("Blackhole (Block)") .. ")"
					else
						dns_channel = format_remote_dns_label(global_fake)
					end
					push_step(matched_rule, "hit", matched_detail, outbound_label)
				end
			end)
			if matched_rule == "" then
				apply_cl_hit(match_custom_rule_lists(clean_target, is_ip_target, resolved_ips, { is_returnhome = is_rh, phase = "post_shunt" }))
			end
			if matched_rule == "" then
				local kb_ok = simple_util.check_kernel_bypass_safety(snode)
				local cn_dns_fb = simple_util.is_cn_dns_fallback_enabled(snode)
				local is_cn_dom = (not is_ip_target) and cn_dns_fb
					and (clean_target:match("%.cn$") or domain_in_list_file(clean_target, "/usr/share/kwall/rules/chnlist"))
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
					outbound_label, verdict, resolved_out_nid = resolve_target_display(eff_def, nil, "_direct")
					dns_channel = (verdict == "direct" or is_cn_dom or (cn_dns_fb and is_chn_ip)) and i18n.translate("Direct DNS") or format_remote_dns_label(global_fake)
				end
				push_step(matched_rule, "hit", matched_detail, outbound_label)
			end
		else
			local chn_m = uci_get("@global[0]", "chn_list") or (is_rh and "proxy" or "direct")
			local gfw_m = uci_get("@global[0]", "use_gfw_list") or "0"
			local tcp_m = uci_get("@global[0]", (req_proto == "udp") and "udp_proxy_mode" or "tcp_proxy_mode") or uci_get("@global[0]", "tcp_proxy_mode") or "proxy"
			local fake_on = (uci_get("@global[0]", "remote_fakedns") == "1")
			local def_lbl, _, def_id_std = resolve_target_display(g_node, nil, g_node)
			resolved_out_nid = def_id_std

			local cl_hit = match_custom_rule_lists(clean_target, is_ip_target, resolved_ips, {
				is_returnhome = is_rh,
				phase = "all",
				use_block = (uci_get("@global[0]", "use_block_list") ~= "0"),
				use_direct = (uci_get("@global[0]", "use_direct_list") ~= "0"),
				use_proxy = (uci_get("@global[0]", "use_proxy_list") ~= "0"),
			})
			if cl_hit then
				matched_rule = cl_hit.rule
				matched_detail = cl_hit.detail or ""
				if cl_hit.verdict == "block" then
					verdict = "block"
					outbound_label = i18n.translate("Blackhole (Block)")
					dns_channel = "NOERROR"
				elseif cl_hit.verdict == "direct" then
					verdict = "direct"
					outbound_label = i18n.translate("Direct Connection")
					dns_channel = i18n.translate("Direct DNS")
				else
					verdict = "proxy"
					outbound_label = def_lbl
					dns_channel = format_remote_dns_label(fake_on)
				end
			elseif gfw_m == "1" and not is_ip_target and domain_in_list_file(clean_target, "/usr/share/kwall/rules/gfwlist") then
				matched_rule = "gfwlist"
				verdict = "proxy"
				outbound_label = def_lbl
				dns_channel = format_remote_dns_label(fake_on)
			elseif chn_m ~= "0" and ((not is_ip_target and (clean_target:match("%.cn$") or domain_in_list_file(clean_target, "/usr/share/kwall/rules/chnlist"))) or is_chn_ip) then
				matched_rule = is_chn_ip and "chnroute" or "chnlist"
				verdict = (chn_m == "proxy") and "proxy" or "direct"
				outbound_label = (verdict == "proxy") and def_lbl or i18n.translate("Direct Connection")
				dns_channel = (verdict == "proxy") and i18n.translate("Remote DNS") or i18n.translate("Direct DNS")
			else
				matched_rule = "Final"
				verdict = (tcp_m ~= "disable") and "proxy" or "direct"
				outbound_label = (verdict == "proxy") and def_lbl or i18n.translate("Direct Connection")
				dns_channel = (verdict == "proxy") and format_remote_dns_label(fake_on) or i18n.translate("Direct DNS")
			end
			push_step(matched_rule, "hit", matched_detail, outbound_label)
		end

		-- 2C. Post-Route UDP / QUIC Policy Evaluation
		if req_proto == "udp" and verdict == "proxy" then
			local udp_drop_spec = uci_get("@global_forwarding[0]", "udp_proxy_drop_ports") or "443"
			local is_udp_dropped = (udp_drop_spec ~= "disable" and udp_drop_spec ~= "0" and udp_drop_spec ~= "")
				and ((udp_drop_spec == "1" and req_port == 443) or _DIAG_SIM.port_matches_spec(req_port, udp_drop_spec))
			if is_udp_dropped then
				quic_rejected = true
				verdict = "block"
				matched_detail = (matched_detail ~= "" and (matched_detail .. " · ") or "") .. "udp_proxy_drop_ports=" .. tostring(udp_drop_spec)
				matched_rule = matched_rule .. " → " .. i18n.translate("Disable Proxy QUIC (UDP 443)")
				outbound_label = i18n.translate("QUIC Fast-Reject (Browser Auto-Fallbacks to TCP 443)")
				push_step(i18n.translate("Disable Proxy QUIC (UDP 443)"), "hit", "UDP :443 ICMP/RST fast-reject", outbound_label)
			elseif _DIAG_SIM.is_node_no_udp(resolved_out_nid) then
				udp_unsupported_warn = true
			end
		end
	end

	local kernel_fastpath = (kb_active and is_chn_ip and not is_fakeip and verdict == "direct")
	local ip_tag = is_fakeip and "FakeIP (198.18.0.0/16)"
		or (is_chn_ip and i18n.translate("Mainland China IP (chnroute)") or ((#resolved_ips > 0) and i18n.translate("Overseas / Non-CN IP") or i18n.translate("Not resolved")))

	-- 3. Live End-to-End HTTP Handshake Probe (<= 2.4s budget + custom TCP port awareness; skipped on UDP simulation)
	local http_code, handshake_ms = nil, nil
	local node_entry_ok, node_entry_ms = nil, nil
	if g_enabled and verdict ~= "block" and req_proto == "tcp" then
		local probe_scheme = (req_port == 80 or req_port == 8080) and "http://" or "https://"
		local probe_host = clean_target:find(":", 1, true) and ("[" .. clean_target .. "]") or clean_target
		local default_p = (probe_scheme == "http://") and 80 or 443
		local probe_u = probe_scheme .. probe_host .. ((req_port ~= default_p) and (":" .. tostring(req_port)) or "")
		local proxy_arg = ""
		local g_socks = api.get_cache_var("GLOBAL_SOCKS_server")
		if verdict == "proxy" and g_socks and g_socks ~= "" then
			proxy_arg = "-x " .. util.shellquote("socks5h://" .. g_socks) .. " "
		end
		local res = luci.sys.exec("/usr/bin/curl -I -sk -o /dev/null --connect-timeout 1.6 --max-time 2.4 -A 'Mozilla/5.0' "
			.. proxy_arg .. "-w '%{http_code}:%{time_appconnect}:%{time_connect}' " .. util.shellquote(probe_u) .. " 2>/dev/null") or ""
		local c_str, t_tls, t_tcp = res:match("^(%d+):([%d%.]+):([%d%.]+)")
		local c_num = tonumber(c_str)
		if c_num and c_num > 0 then
			http_code = c_num
			local t_best = (tonumber(t_tls) and tonumber(t_tls) > 0) and tonumber(t_tls) or tonumber(t_tcp)
			if t_best and t_best > 0 then
				handshake_ms = math.floor(t_best * 1000 + 0.5)
			end
		elseif verdict == "proxy" and resolved_out_nid and wan_ok then
			local nsec = uci_get(resolved_out_nid)
			if nsec and nsec.address and tonumber(nsec.port) then
				local p_low = tostring(nsec.protocol or nsec.type or ""):lower()
				local is_udp_proto = (p_low == "hysteria2" or p_low == "tuic" or p_low == "wireguard" or p_low == "warp" or p_low == "masque")
				if not is_udp_proto then
					node_entry_ms = fast_direct_tcp_probe_ms(nsec.address, tonumber(nsec.port), 450)
					node_entry_ok = (node_entry_ms ~= nil and node_entry_ms > 0)
				end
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

	-- 4. Live `/connections` Real-Traffic Trace Correlation (verifies Sniffer host, FakeIP hijack, and actual outbound chain)
	local client_probed = (http.formvalue("client_probed") == "1")
	local live_trace = nil
	if g_enabled then
		local cdata = clash_api_request("GET", "/connections")
		if cdata and type(cdata.connections) == "table" then
			local step_meta_map = build_shunt_step_meta_map()
			local rip_set = {}
			for _, rip in ipairs(resolved_ips) do rip_set[rip:lower()] = true end
			local best_conn = nil
			local match_cnt = 0
			local t_low = clean_target:lower()
			for _, c in ipairs(cdata.connections) do
				local md = type(c.metadata) == "table" and c.metadata or {}
				local chost = tostring(md.host or md.sniffHost or ""):lower()
				local cdip = tostring(md.destinationIP or ""):lower()
				local hit = false
				if is_ip_target then
					hit = (cdip == t_low)
				else
					if chost ~= "" and (chost == t_low or chost:sub(-(#t_low + 1)) == ("." .. t_low)) then
						hit = true
					elseif cdip ~= "" and rip_set[cdip] then
						hit = true
					end
				end
				if hit then
					match_cnt = match_cnt + 1
					local c_sip = tostring(md.sourceIP or "")
					local c_net = tostring(md.network or "tcp"):lower()
					local c_dp = tonumber(md.destinationPort)
					local exact_ctx = ((not src_dev or src_dev.ip == "" or c_sip == src_dev.ip) and c_net == req_proto and (not c_dp or c_dp == req_port))
					if not best_conn or exact_ctx then
						best_conn = c
					end
				end
			end
			if best_conn then
				local md = best_conn.metadata or {}
				local act_out, _ = humanize_chain(best_conn.chains, node_map)
				local act_rule, _ = resolve_connection_step(best_conn, best_conn.chains, step_meta_map, tostring(best_conn.rule or ""))
				local dip_str = tostring(md.destinationIP or "")
				local s_host = tostring(md.host or md.sniffHost or "")
				live_trace = {
					matched = true,
					count = match_cnt,
					src_ip = tostring(md.sourceIP or ""),
					sniff_host = s_host,
					dst_ip = dip_str,
					dst_port = tostring(md.destinationPort or ""),
					proto = tostring(md.network or "tcp"):upper(),
					is_fakeip = (dip_str:find("^198%.18%.") ~= nil or dip_str:find("^198%.19%.") ~= nil or dip_str:lower():find("^2001:2:") ~= nil),
					actual_rule = act_rule,
					actual_outbound = act_out,
				}
			else
				live_trace = {
					matched = false,
					client_probed = client_probed,
					hint_code = (verdict == "direct" and kernel_fastpath) and "kernel_fastpath"
						or ((client_probed and verdict == "proxy") and "doh_or_bypass" or "no_active_flow"),
				}
			end
		end
	end

	local pipeline = {
		wan = {
			state = wan_ok and "ok" or "fail",
			ms = wan_ms,
			detail = wan_ok and (wan_ms .. " ms") or i18n.translate("WAN Unreachable"),
		},
		ingress = ingress_stage,
		dns = is_ip_target and {
			state = "skip",
			detail = i18n.translate("Pure IP Target"),
		} or (not g_enabled and {
			state = "warn",
			detail = i18n.translate("Service Stopped"),
		} or ((#resolved_ips > 0 or verdict == "block") and {
			state = "ok",
			ms = dns_ms,
			detail = (is_fakeip and "FakeIP" or ((#resolved_ips > 0) and resolved_ips[1] or "NOERROR")) .. (dns_ms and (" · " .. dns_ms .. " ms") or ""),
		} or {
			state = "fail",
			ms = dns_ms,
			detail = i18n.translate("DNS Lookup Failed"),
		})),
		route = {
			state = (verdict == "block") and "warn" or "ok",
			verdict = verdict,
			detail = matched_rule,
		},
		outbound = (not g_enabled) and {
			state = "warn",
			detail = i18n.translate("Service Stopped"),
		} or (quic_rejected and {
			state = "ok",
			detail = i18n.translate("QUIC Rejected → Auto TCP 443"),
		} or ((verdict == "block") and {
			state = "skip",
			detail = i18n.translate("Blocked by Rule"),
		} or (udp_unsupported_warn and {
			state = "warn",
			detail = i18n.translate("Outbound Disables UDP Relay"),
		} or ((req_proto == "udp") and {
			state = "skip",
			detail = i18n.translate("UDP Simulation (HTTPS Probe Skipped)"),
		} or (http_code and {
			state = "ok",
			ms = handshake_ms,
			http_code = http_code,
			detail = "HTTP " .. tostring(http_code) .. (handshake_ms and (" · " .. handshake_ms .. " ms") or ""),
		} or ((node_entry_ok == false) and {
			state = "fail",
			detail = i18n.translate("Proxy Node Entry Unreachable"),
		} or ((node_entry_ok == true) and {
			state = "warn",
			ms = node_entry_ms,
			detail = i18n.translate("Node Entry OK") .. " (" .. node_entry_ms .. " ms) · " .. i18n.translate("Target HTTPS Timeout/Blocked"),
		} or {
			state = wan_ok and "warn" or "fail",
			detail = wan_ok and i18n.translate("HTTPS Handshake Timeout") or i18n.translate("WAN Offline"),
		}))))))),
	}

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
		dns_ms = dns_ms,
		resolved_ips = resolved_ips,
		ip_tag = ip_tag,
		kernel_fastpath = kernel_fastpath,
		outbound = outbound_label,
		http_code = http_code,
		handshake_ms = handshake_ms,
		live_trace = live_trace,
		pipeline = pipeline,
		rule_steps = rule_steps,
		sim_context = {
			proto = req_proto,
			dport = req_port,
			src = src_dev and (src_dev.ip ~= "" and src_dev.ip or src_dev.raw) or "",
			src_label = src_dev and src_dev.label or "",
		},
		lan_candidates = lan_candidates,
		custom_override_active = custom_override_active,
		quic_rejected = quic_rejected,
		quic_drop_blocked = quic_rejected,
		udp_unsupported_warn = udp_unsupported_warn,
		outbound_udp_unsupported = udp_unsupported_warn,
	})
end


-- [[ Zero-Reload Live Switchboard, Inline Shunt Pipeline, 1-Click Pinning & Node Overview RPCs ]] --

local PUBLIC_TECH_WORDS = {
	["sing-box"] = true, ["sing-box-extended"] = true, ["vless"] = true, ["vmess"] = true, ["trojan"] = true,
	["shadowsocks"] = true, ["hysteria2"] = true, ["tuic"] = true, ["ssh"] = true,
	["anytls"] = true, ["wireguard"] = true, ["warp"] = true, ["masque"] = true, ["fallback"] = true, ["naive"] = true, ["socks"] = true,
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
		if s.info_url and s.info_url ~= "" then
			add_secret("sub-url", s.info_url)
			local ih = tostring(s.info_url):match("^https?://([^/%?:]+)")
			if ih then add_secret("sub-host", ih) end
		end
		if s.custom_headers then
			local hdrs = type(s.custom_headers) == "table" and s.custom_headers or { s.custom_headers }
			for _, hv in ipairs(hdrs) do
				add_secret("sub-hdr", tostring(hv))
				local _, secret_v = tostring(hv):match("^%s*([^:]+):%s*(.-)%s*$")
				if secret_v and secret_v ~= "" then add_secret("sub-hdr", secret_v) end
			end
		end
		if s.remark and s.remark ~= "default" then add_secret("group", s.remark) end
		add_secret("sub-dns", s.sub_dns)
	end)
	add_secret("webdav-url", uci_get("@global[0]", "webdav_url"))
	add_secret("webdav-user", uci_get("@global[0]", "webdav_user"))
	add_secret("webdav-pass", uci_get("@global[0]", "webdav_password"))

	local clash_sec_file = api.TMP_PATH .. "/clash_api.secret"
	if fs.access(clash_sec_file) then
		add_secret("clash-secret", fs.readfile(clash_sec_file) or "")
	end

	local NODE_SECRET_FIELDS = {
		"address", "download_address", "remarks", "uuid", "password", "username",
		"tls_serverName", "reality_publicKey", "reality_shortId", "ws_host", "ws_path",
		"http_host", "http_path", "h2_host", "h2_path", "grpc_serviceName",
		"xhttp_host", "xhttp_path", "wireguard_public_key", "wireguard_private_key",
		"wireguard_preSharedKey", "hy2_obfs", "hysteria2_auth_password", "hysteria2_obfs_password",
		"shadowtls_password", "encryption", "tls_certificate_pem",
		"masque_headers", "domain_resolver_dns", "domain_resolver_dns_https",
		"ssh_priv_key", "ssh_priv_key_pp", "wireguard_secret_key",
		"warp_private_key", "warp_auth_token", "warp_license",
		"masque_private_key", "masque_auth_token", "masque_license",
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

	if fs.access("/etc/config/kwall_server") then
		uci:foreach("kwall_server", "user", function(u)
			for _, fk in ipairs({ "remarks", "uuid", "password", "username", "tls_certificateFile", "tls_keyFile", "wireguard_private_key", "wireguard_public_key", "wireguard_pre_shared_key" }) do
				if type(u[fk]) == "string" then add_secret("srv", u[fk]) end
			end
		end)
		uci:foreach("kwall_server", "server", function(sv)
			for _, fk in ipairs({ "remarks", "uuid", "password", "ss_password", "reality_private_key", "tls_certificateFile", "tls_keyFile", "tls_certificate", "tls_key", "ech_key", "wireguard_private_key", "wireguard_public_key", "outbound_node_password", "hysteria2_obfs_password" }) do
				if type(sv[fk]) == "string" then add_secret("srv", sv[fk]) end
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
		-- Pass 2: Scrub WebDAV/password/key/custom_json UCI & JSON keys (even short <5-char passwords), proxy URI query tokens, UUIDs, and public IPv4/IPv6
		s = s:gsub("(%.webdav_password=)[^\r\n]+", "%1'<redacted>'")
		s = s:gsub("(%.webdav_user=)[^\r\n]+", "%1'<redacted>'")
		s = s:gsub("(%.webdav_url=)[^\r\n]+", "%1'<redacted>'")
		s = s:gsub("(%.password=)[^\r\n]+", "%1'<redacted>'")
		s = s:gsub("(%.hysteria2_auth_password=)[^\r\n]+", "%1'<redacted>'")
		s = s:gsub("(%.hysteria2_obfs_password=)[^\r\n]+", "%1'<redacted>'")
		s = s:gsub("(%.shadowtls_password=)[^\r\n]+", "%1'<redacted>'")
		s = s:gsub("(%.ssh_priv_key_pp=)[^\r\n]+", "%1'<redacted>'")
		s = s:gsub('("secret"%s*:%s*)"[^"]*"', '%1"<redacted>"')
		s = s:gsub('("password"%s*:%s*)"[^"]*"', '%1"<redacted>"')
		s = s:gsub("(%.custom_outbound_json=)[^\r\n]+", "%1'<redacted-custom-json>'")
		s = s:gsub("(%.custom_override_json=)[^\r\n]+", "%1'<redacted-custom-json>'")
		s = s:gsub("(%.custom_headers=)[^\r\n]+", "%1'<redacted-headers>'")
		s = s:gsub("(%a[%w%+%-%.]*://)[^%s/@\"']+%@", "%1<credentials>@")
		s = s:gsub("(%a[%w%+%-%.]*://[^%s\"'%?#]+)%?[^%s\"'#]*", "%1?<query>")
		s = s:gsub("%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x", "<uuid>")
		s = s:gsub("(%d+%.%d+%.%d+%.%d+)", function(ip)
			local o1, o2, o3, o4 = ip:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
			if not o1 or tonumber(o1) > 255 or tonumber(o2) > 255 or tonumber(o3) > 255 or tonumber(o4) > 255 then
				return ip
			end
			if is_kept_ipv4(ip) then return ip end
			return o1 .. "." .. o2 .. ".x.x"
		end)
		s = s:gsub("([23]%x%x%x:[%x:]+)", function(v6)
			local low6 = v6:lower()
			if low6 == "2001:4860:4860::8888" or low6 == "2001:4860:4860::8844" or low6 == "2606:4700:4700::1111" or low6 == "2400:3200::1" then
				return v6
			end
			local h1, h2 = v6:match("^(%x+):(%x+):")
			if h1 and h2 then return h1 .. ":" .. h2 .. "::x" end
			return "<ipv6>"
		end)
		return s
	end
end

local function export_diagnostics()
	local redact = build_two_pass_redactor()
	local date_tag = os.date("%Y%m%d-%H%M%S")
	local work_dir = "/tmp/kwl_diag_" .. api.gen_random_char(6)
	local tar_file = "/tmp/kwall-diagnostics-" .. date_tag .. ".tar.gz"
	fs.mkdirr(work_dir .. "/runtime_configs")

	local simple_util = require "luci.kwall.util_simple_shunt"
	local fault = detect_runtime_fault()
	local ow_rel = fs.access("/etc/openwrt_release") and (fs.readfile("/etc/openwrt_release") or "") or ""
	local uname_s = api.trim(luci.sys.exec("uname -a 2>/dev/null") or "")
	local sb_ver = api.get_app_version("sing-box")
	local mem_s = api.trim(luci.sys.exec("free -m 2>/dev/null") or "")

	local sum_lines = {
		"KWall Redacted Diagnostics Report",
		"Maintainer: kiddin9 (Kwrt / openwrt.ai, independent project unaffiliated with official PassWall)",
		"Generated: " .. os.date("%Y-%m-%dT%H:%M:%S%z"),
		"KWall Version: " .. tostring(api.get_version()),
		"Sing-Box Version: " .. tostring(sb_ver ~= "" and sb_ver or "not installed") .. (api.is_singbox_extended(sb_ver) and " (extended)" or ""),
		"Kernel: " .. uname_s,
		"Firewall Backend: fw4 (nftables)",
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
	local uci_raw = luci.sys.exec("uci show kwall 2>/dev/null") or ""
	fs.writefile(work_dir .. "/uci_redacted.txt", redact(uci_raw))

	-- Redacted runtime JSON configs (/var/etc/kwall)
	local cfg_files = luci.sys.exec("find /var/etc/kwall /tmp/etc/kwall -maxdepth 3 -name '*.json' 2>/dev/null") or ""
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
	local fw_out = luci.sys.exec("(ip rule show; echo '--- table 106 ---'; ip route show table 106 2>/dev/null; echo '--- firewall ---'; nft list table inet kwall 2>/dev/null | head -n 260) 2>/dev/null") or ""
	fs.writefile(work_dir .. "/firewall_summary.txt", redact(fw_out))

	-- Redacted logs
	local log_parts = {
		"=== /tmp/log/kwall.log ===",
		redact(read_tail_text("/tmp/log/kwall.log", 32768)),
		"",
		"=== /tmp/etc/kwall/acl/default/global.log ===",
		redact(read_tail_text("/tmp/etc/kwall/acl/default/global.log", 32768)),
	}
	fs.writefile(work_dir .. "/logs_redacted.txt", table.concat(log_parts, "\n") .. "\n")

	luci.sys.call("tar -czf " .. util.shellquote(tar_file) .. " -C " .. util.shellquote(work_dir) .. " . 2>/dev/null")
	local blob = fs.access(tar_file) and fs.readfile(tar_file) or ""
	luci.sys.call("rm -rf " .. util.shellquote(work_dir) .. " " .. util.shellquote(tar_file) .. " 2>/dev/null")
	if api.read_trace_session and api.stop_trace_session then
		local tst = api.read_trace_session()
		if tst and tst.active then
			local st = api.stop_trace_session()
			if api.apply_runtime_core_loglevel then
				pcall(api.apply_runtime_core_loglevel, st.prev_level or "warn", false)
			end
			api.log("排障录制会话：脱敏诊断报告已导出，自动免重启结束限时 Debug 录制并恢复默认日志级别 (" .. tostring(st.prev_level or "warn") .. ")。")
		end
	end

	local dl_name = "kwall-diagnostics-" .. date_tag .. ".tar.gz"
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

local SHORT_UNLOCK_CODES = {
	netflix = "NF",
	disney = "D+",
	youtube = "YT",
	chatgpt = "GPT",
	claude = "CLD",
	gemini = "GMN",
	tiktok = "TK",
}

local function build_compact_unlock_badges(items)
	local badges = {}
	local parts = {}
	for _, it in ipairs(items or {}) do
		local code = SHORT_UNLOCK_CODES[it.id] or tostring(it.id or ""):upper():sub(1, 3)
		local cc = tostring(it.label or ""):match("^([A-Z][A-Z])%b?$?") or tostring(it.label or ""):match("^([A-Z][A-Z])[^A-Za-z]") or (tostring(it.label or ""):match("^[A-Z][A-Z]$") and it.label) or ""
		if it.state == "yes" or it.state == "partial" then
			local pill_txt = (cc ~= "") and (code .. "·" .. cc) or code
			badges[#badges + 1] = {
				id = it.id,
				key = it.id,
				code = code,
				cc = cc,
				text = pill_txt,
				state = it.state,
				detail = (it.name or code) .. ": " .. tostring(it.label or ""),
			}
		end
		parts[#parts + 1] = string.format("%s: %s%s", it.name or code, tostring(it.label or "-"), (it.ms and it.ms > 0) and (" (" .. it.ms .. "ms)") or "")
	end
	return badges, table.concat(parts, " | ")
end

local _VALID_UNLOCK_ONLY = {
	netflix = "netflix",
	disney = "disney",
	youtube = "youtube",
	chatgpt = "chatgpt",
	claude = "claude",
	gemini = "gemini",
	tiktok = "tiktok",
	google = "google_search",
	google_search = "google_search",
}

local function unlock_probe()
	local force = (http.formvalue("force") == "1")
	local raw_only = api.trim(http.formvalue("only") or ""):lower()
	local only_svc = _VALID_UNLOCK_ONLY[raw_only] or ""
	local req_node = api.trim(http.formvalue("node_id") or "")
	local per_node_sec = nil
	if req_node ~= "" then
		if not req_node:match("^[%w_%-]+$") then
			http_write_json({ ok = false, message = i18n.translate("Invalid node ID.") })
			return
		end
		per_node_sec = uci_get(req_node)
		if not per_node_sec or per_node_sec.protocol == "_shunt" then
			http_write_json({ ok = false, message = i18n.translate("Target node does not support standalone unlock probing.") })
			return
		end
	end

	local g_enabled = (uci_get("@global[0]", "enabled") == "1")
	if not per_node_sec and not g_enabled then
		http_write_json({ ok = false, message = i18n.translate("KWall is currently stopped. Start the service first to test unlock status.") })
		return
	end

	local raw_ua = os.getenv("PW_UNLOCK_TEST_UA") or "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
	local ua = util.shellquote(raw_ua)
	local cache_path = api.TMP_PATH .. "/unlock_cache.json"
	local cache_sig = ""

	if per_node_sec then
		local node_sig = api.get_node_unlock_sig and api.get_node_unlock_sig(per_node_sec) or req_node
		if not force and fs.access(api.UNLOCK_NODES_CACHE_PATH) then
			local ok_nc, nc_tbl = pcall(jsonParse, fs.readfile(api.UNLOCK_NODES_CACHE_PATH) or "")
			local hit = ok_nc and type(nc_tbl) == "table" and nc_tbl[req_node]
			local has_req_svc = true
			if only_svc ~= "" and type(hit) == "table" and type(hit.items) == "table" then
				has_req_svc = false
				for _, it in ipairs(hit.items) do
					if type(it) == "table" and it.id == only_svc and it.state ~= "failed" then has_req_svc = true; break end
				end
			end
			if has_req_svc and type(hit) == "table" and hit.sig == node_sig and type(hit.items) == "table" then
				local ttl = hit.has_failed and 20 or 1800
				if (os.time() - (tonumber(hit.ts) or 0)) < ttl then
					http_write_json({
						ok = true,
						cached = true,
						node_id = req_node,
						node_remark = api.get_node_remarks(per_node_sec) or per_node_sec.remarks or req_node,
						ts = hit.ts,
						badges = hit.badges or {},
						summary = hit.summary or "",
						items = hit.items,
					})
					return
				end
			end
		end
	else
		local g_node = api.get_cache_var("ACL_GLOBAL_node") or uci_get("@global[0]", "node") or "default"
		local g_socks = api.get_cache_var("GLOBAL_SOCKS_server") or ""
		local fo_active = (api.get_cache_var("FAILOVER_ACTIVE") == "1")
		local fo_is_clash = fo_active and (api.get_cache_var("FAILOVER_BACKEND") == "clash_api")
		local fo_port = (fo_active and not fo_is_clash) and (api.get_cache_var("FAILOVER_PORT") or "") or ""
		local is_shunt = (g_node ~= "" and uci_get(g_node, "protocol") == "_shunt")
		local dial_socks = (not is_shunt and fo_port ~= "") and ("127.0.0.1:" .. fo_port) or g_socks
		cache_sig = build_unlock_cache_sig(g_node, dial_socks)
		local prev_cache_items = nil
		if fs.access(cache_path) then
			local c_tbl = jsonParse(fs.readfile(cache_path) or "")
			if type(c_tbl) == "table" and c_tbl.node == cache_sig and type(c_tbl.items) == "table" then
				prev_cache_items = c_tbl.items
				if not force and only_svc == "" then
					local ttl = c_tbl.has_failed and 15 or 600
					if (os.time() - (tonumber(c_tbl.ts) or 0)) < ttl then
						http_write_json({ ok = true, cached = true, ts = c_tbl.ts, items = c_tbl.items })
						return
					end
				end
			end
		end
		if only_svc ~= "" and (not prev_cache_items or #prev_cache_items == 0) then
			-- Cache was invalidated or belongs to previous node; run full 8-service probe so all pills stay consistent
			only_svc = ""
		end
	end

	local tmp_dir = "/tmp/kwl_ul_" .. api.gen_random_char(6)
	fs.mkdirr(tmp_dir)

	if per_node_sec then
		local run_out = api.trim(luci.sys.exec(string.format(
			"/usr/share/kwall/test.sh unlock_test_node %s %s %s %s 2>/dev/null",
			util.shellquote(req_node),
			util.shellquote(tmp_dir),
			ua,
			util.shellquote(only_svc)
		)) or "")
		if run_out:find("^ERR:") then
			luci.sys.call("rm -rf " .. util.shellquote(tmp_dir) .. " 2>/dev/null")
			http_write_json({ ok = false, node_id = req_node, message = i18n.translate("Failed to start isolated proxy instance for this node.") .. " (" .. run_out .. ")" })
			return
		end
	else
		local g_node = api.get_cache_var("ACL_GLOBAL_node") or uci_get("@global[0]", "node") or "default"
		local g_socks = api.get_cache_var("GLOBAL_SOCKS_server") or ""
		local fo_active = (api.get_cache_var("FAILOVER_ACTIVE") == "1")
		local fo_is_clash = fo_active and (api.get_cache_var("FAILOVER_BACKEND") == "clash_api")
		local fo_port = (fo_active and not fo_is_clash) and (api.get_cache_var("FAILOVER_PORT") or "") or ""
		local is_shunt = (g_node ~= "" and uci_get(g_node, "protocol") == "_shunt")
		local dial_socks = (not is_shunt and fo_port ~= "") and ("127.0.0.1:" .. fo_port) or g_socks
		local proxy_flag = (dial_socks ~= "") and ("-x " .. util.shellquote("socks5h://" .. dial_socks)) or ""

		local sh_cmd = string.format([==[
		P=%s
		U=%s
		D=%s
		ONLY=%s
		curl -V 2>/dev/null | grep -qw libz && C="--compressed" || C=""
		if [ -z "$ONLY" ] || [ "$ONLY" = "netflix" ]; then
			(curl -s -r 0-0 -o /dev/null $P -A "$U" --connect-timeout 4 --max-time 6 -w "%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}" "https://www.netflix.com/robots.txt" 2>/dev/null > "$D/nf_rtt"; curl $C -sL $P -A "$U" --connect-timeout 4 --max-time 10 -w "\n__PW_META__:%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}:%%{time_redirect}:%%{url_effective}\n" "https://www.netflix.com/title/81280792" 2>/dev/null | grep -oE 'Not Available|og:video|"id":"[A-Z]{2}"|"country":"[A-Z]{2}"|__PW_META__:[0-9]+:[^[:space:]]+' > "$D/nf_full") &
			(curl $C -sL $P -A "$U" --connect-timeout 4 --max-time 10 -w "\n__PW_META__:%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}:%%{time_redirect}:%%{url_effective}\n" "https://www.netflix.com/title/80018499" 2>/dev/null | grep -oE 'Not Available|og:video|"id":"[A-Z]{2}"|"country":"[A-Z]{2}"|__PW_META__:[0-9]+:[^[:space:]]+' > "$D/nf_orig") &
		fi
		if [ -z "$ONLY" ] || [ "$ONLY" = "disney" ]; then
			(curl -s -r 0-0 -o /dev/null $P -A "$U" --connect-timeout 4 --max-time 6 -w "%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}" "https://www.disneyplus.com/robots.txt" 2>/dev/null > "$D/ds_rtt"; curl $C -sL -r 0-2047 -D "$D/disney_hdr" -o /dev/null $P -A "$U" -H "Accept: text/html,application/xhtml+xml,*/*;q=0.8" -H "Accept-Language: en-US,en;q=0.9" --connect-timeout 4 --max-time 10 -w "__PW_META__:%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}:%%{time_redirect}:%%{url_effective}\n" "https://www.disneyplus.com/" 2>/dev/null > "$D/disney") &
		fi
		if [ -z "$ONLY" ] || [ "$ONLY" = "youtube" ]; then
			(curl $C -sL $P -A "$U" -H "Accept-Language: en-US,en;q=0.9" --connect-timeout 4 --max-time 10 -w "\n__PW_META__:%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}:%%{time_redirect}:%%{url_effective}\n" "https://www.youtube.com/premium" 2>/dev/null | grep -oE '"countryCode":"[A-Z]{2}"|"INNERTUBE_CONTEXT_GL":"[A-Z]{2}"|Premium is not available|www\.google\.cn|__PW_META__:[0-9]+:[^[:space:]]+' > "$D/ytb") &
		fi
		if [ -z "$ONLY" ] || [ "$ONLY" = "chatgpt" ]; then
			(curl -s $P -A "$U" --connect-timeout 4 --max-time 8 -w "\n__PW_META__:%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}\n" "https://chatgpt.com/cdn-cgi/trace" 2>/dev/null > "$D/gpt_tr"; curl -s -o /dev/null -w "%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}" $P -A "$U" --connect-timeout 4 --max-time 8 "https://ios.chat.openai.com/public-api/mobile/server_status/v1" 2>/dev/null > "$D/gpt_st") &
		fi
		if [ -z "$ONLY" ] || [ "$ONLY" = "claude" ]; then
			(curl -s $P -A "$U" --connect-timeout 4 --max-time 8 -w "\n__PW_META__:%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}\n" "https://claude.ai/cdn-cgi/trace" 2>/dev/null > "$D/cld_tr"; curl -s -o /dev/null -w "%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}" $P -A "$U" --connect-timeout 4 --max-time 8 "https://api.anthropic.com/v1/models" 2>/dev/null > "$D/cld_st") &
		fi
		if [ -z "$ONLY" ] || [ "$ONLY" = "gemini" ]; then
			(curl $C -sL $P -A "$U" -H "Accept-Language: en-US,en;q=0.9" --connect-timeout 4 --max-time 10 -w "\n__PW_META__:%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}:%%{time_redirect}:%%{url_effective}\n" "https://gemini.google.com/app" 2>/dev/null | grep -oE ',2,1,200,"[A-Z]{3}"|WIZ_global_data|unsupported_country|not available in your country|__PW_META__:[0-9]+:[^[:space:]]+' > "$D/gemini") &
		fi
		if [ -z "$ONLY" ] || [ "$ONLY" = "tiktok" ]; then
			(curl -s $P -A "$U" --connect-timeout 4 --max-time 8 -X POST -w "\n__PW_META__:%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}\n" "https://www.tiktok.com/passport/web/store_region/" 2>/dev/null > "$D/tk_api"; curl -sL -r 0-1023 -o /dev/null $P -A "$U" --connect-timeout 4 --max-time 8 -w "__PW_META__:%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}:%%{time_redirect}:%%{url_effective}\n" "https://www.tiktok.com/" 2>/dev/null > "$D/tk_web") &
		fi
		if [ -z "$ONLY" ] || [ "$ONLY" = "google_search" ]; then
			(curl -s -o /dev/null -D "$D/gs_hdr" $P -A "$U" -H "Cookie: SOCS=CAI" --connect-timeout 4 --max-time 6 -w "__PW_META__:%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}\n" "https://www.google.com/search?q=weather&hl=en" 2>/dev/null > "$D/gs_meta") &
		fi
		wait
	]==], proxy_flag, ua, util.shellquote(tmp_dir), util.shellquote(only_svc))
		luci.sys.call(sh_cmd)
	end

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

	local gs_c, gs_ms = parse_meta_simple(rf("gs_meta"))
	local gs_hdr_l = (rf("gs_hdr") or ""):lower()
	if gs_c == 429 or (gs_c >= 300 and gs_c < 400 and gs_hdr_l:find("/sorry/", 1, true)) then
		push_item({ id = "google_search", name = "Google Search", state = "no", label = i18n.translate("Captcha (/sorry/)") }, gs_ms)
	elseif gs_c >= 200 and gs_c < 400 then
		push_item({ id = "google_search", name = "Google Search", state = "yes", label = i18n.translate("No Captcha") }, gs_ms)
	elseif gs_c > 0 then
		push_item({ id = "google_search", name = "Google Search", state = "no", label = "HTTP " .. tostring(gs_c) }, gs_ms)
	elseif only_svc == "google_search" then
		push_item({ id = "google_search", name = "Google Search", state = "failed", label = i18n.translate("Timeout") }, nil)
	end

	luci.sys.call("rm -rf " .. util.shellquote(tmp_dir) .. " 2>/dev/null")
	if only_svc ~= "" then
		local fresh_item = nil
		for _, it in ipairs(items) do
			if it.id == only_svc then
				fresh_item = it
				break
			end
		end
		local merged = {}
		local base_items = {}
		if per_node_sec then
			local node_sig = api.get_node_unlock_sig and api.get_node_unlock_sig(per_node_sec) or req_node
			if fs.access(api.UNLOCK_NODES_CACHE_PATH) then
				local ok_nc, nc_tbl = pcall(jsonParse, fs.readfile(api.UNLOCK_NODES_CACHE_PATH) or "")
				local hit = ok_nc and type(nc_tbl) == "table" and nc_tbl[req_node]
				if type(hit) == "table" and hit.sig == node_sig and type(hit.items) == "table" then
					base_items = hit.items
				end
			end
		else
			local prev_tbl = fs.access(cache_path) and jsonParse(fs.readfile(cache_path) or "") or nil
			base_items = (type(prev_tbl) == "table" and prev_tbl.node == cache_sig and type(prev_tbl.items) == "table") and prev_tbl.items or {}
		end
		local replaced = false
		for _, old_it in ipairs(base_items) do
			if type(old_it) == "table" and old_it.id == only_svc and fresh_item then
				merged[#merged + 1] = fresh_item
				replaced = true
			else
				merged[#merged + 1] = old_it
			end
		end
		if not replaced and fresh_item then
			merged[#merged + 1] = fresh_item
		end
		items = merged
	end
	local has_failed = false
	for _, it in ipairs(items) do
		if it.state == "failed" then has_failed = true; break end
	end
	local now_ts = os.time()
	fs.mkdirr(api.TMP_PATH)
	fs.mkdirr(api.CACHE_PATH)
	local badges, summary_txt = build_compact_unlock_badges(items)
	if per_node_sec then
		local nc_tbl = {}
		if fs.access(api.UNLOCK_NODES_CACHE_PATH) then
			local ok_nc, parsed = pcall(jsonParse, fs.readfile(api.UNLOCK_NODES_CACHE_PATH) or "")
			if ok_nc and type(parsed) == "table" then nc_tbl = parsed end
		end
		nc_tbl[req_node] = {
			sig = api.get_node_unlock_sig and api.get_node_unlock_sig(per_node_sec) or req_node,
			ts = now_ts,
			has_failed = has_failed,
			badges = badges,
			summary = summary_txt,
			items = items,
		}
		fs.writefile(api.UNLOCK_NODES_CACHE_PATH, jsonStringify(nc_tbl))
		http_write_json({
			ok = true,
			cached = false,
			node_id = req_node,
			node_remark = api.get_node_remarks(per_node_sec) or per_node_sec.remarks or req_node,
			ts = now_ts,
			badges = badges,
			summary = summary_txt,
			items = items,
		})
		return
	end
	fs.writefile(cache_path, jsonStringify({ node = cache_sig, ts = now_ts, has_failed = has_failed, items = items }))
	http_write_json({ ok = true, cached = false, single_id = (only_svc ~= "" and only_svc or nil), ts = now_ts, badges = badges, items = items })
end

-- On-Demand 6-Dimension Parallel Fault Attribution Self-Check (NextBox internal/stall verdict tree adapted for OpenWrt)

local function fault_selfcheck()
	local g_enabled = (uci_get("@global[0]", "enabled") == "1")
	if not g_enabled then
		http_write_json({
			ok = true,
			verdict = "stopped",
			headline = i18n.translate("KWall Main Switch Is Off"),
			advice = i18n.translate("Enable KWall on 'Overview & Basic' before running live fault attribution."),
			checks = {},
		})
		return
	end

	local g_node = api.get_cache_var("ACL_GLOBAL_node") or uci_get("@global[0]", "node") or ""
	local simple_util = require "luci.kwall.util_simple_shunt"
	local nsec = (g_node ~= "" and uci_get(g_node)) or {}
	local target_nid = g_node
	if nsec.protocol == "_shunt" then
		target_nid = simple_util.get_effective_default_node(nsec) or ""
	end
	local tsec = (target_nid ~= "" and not target_nid:find("^_") and uci_get(target_nid)) or nil
	local node_addr = tsec and (tsec.address or "") or ""
	local node_port = tsec and tonumber(tsec.port or tostring(tsec.hysteria2_hop or ""):match("^(%d+)")) or nil

	local core_pid = api.trim(luci.sys.exec("busybox pgrep -af '%s/bin/' 2>/dev/null | grep 'default' | grep 'global' | awk 'NR==1{print $1}'" % api.TMP_PATH) or "")
	local core_alive = (core_pid ~= "" and tonumber(core_pid) ~= nil)
	local core_mem_mb = nil
	if core_alive and fs.access("/proc/" .. core_pid .. "/status") then
		local st_txt = fs.readfile("/proc/" .. core_pid .. "/status") or ""
		local rss_kb = tonumber(st_txt:match("VmRSS:%s*(%d+)"))
		if rss_kb and rss_kb > 0 then
			core_mem_mb = string.format("%.1f MB", rss_kb / 1024)
		end
	end
	local dns_port = tonumber(api.get_cache_var("DNS_COOP_ACTIVE_PORT") or api.get_cache_var("ACL_default_dns_port") or "53") or 53
	local g_socks = api.get_cache_var("GLOBAL_SOCKS_server") or ""
	local proxy_engine = uci_get("@global_forwarding[0]", "proxy_engine") or "standard"

	local tmp_dir = "/tmp/kwl_fc_" .. api.gen_random_char(6)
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
		(_run_t3() { if command -v timeout >/dev/null 2>&1; then timeout 3 "$@"; else ( "$@" ) & _p=$!; ( sleep 3; kill -9 $_p 2>/dev/null ) & _w=$!; wait $_p 2>/dev/null; _r=$?; kill -9 $_w 2>/dev/null; return $_r; fi; }; _run_t3 nslookup www.baidu.com %s 2>/dev/null | grep -qE '([0-9]{1,3}\.){3}[0-9]{1,3}' && printf "ok" > "$D/dns" || printf "fail" > "$D/dns") &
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

	local fw_detail = "nftables"
	local fw_ok = (luci.sys.call("nft list table inet kwall >/dev/null 2>&1") == 0)
	local tun_deg = api.get_cache_var("TUN_DEGRADED") or ""
	local tun_deg_warn = false
	if fw_ok and (proxy_engine == "tun_hybrid" or proxy_engine == "tun_full") then
		if tun_deg ~= "" then
			tun_deg_warn = true
			fw_detail = "nftables (TUN -> Standard)"
		else
			local tun_up = (luci.sys.call("ip link show kwl-tun >/dev/null 2>&1") == 0)
			if not tun_up then
				fw_ok = false
				fw_detail = "kwl-tun missing"
			else
				fw_detail = "nftables + kwl-tun"
			end
		end
	end

	local nb_conflict = _C.detect_neighbor_proxy_conflict and _C.detect_neighbor_proxy_conflict(true) or nil
	if nb_conflict and nb_conflict.plugin then
		fw_detail = fw_detail .. " (! " .. nb_conflict.plugin .. ")"
	end

	local has_sfe = fs.access("/sys/module/shortcut_fe") or fs.access("/sys/module/shortcut_fe_cm") or fs.access("/sys/module/fast_classifier")
	local has_ecm = fs.access("/sys/module/ecm")
	local fw4_offload = (luci.sys.exec("uci -q get firewall.@defaults[0].flow_offloading 2>/dev/null"):find("1") ~= nil)
	local accel_warn = nil
	if fw_ok then
		if (has_sfe or has_ecm) and proxy_engine == "standard" then
			accel_warn = has_sfe and "SFE" or "NSS-ECM"
			fw_detail = fw_detail .. " (! " .. accel_warn .. ")"
		elseif fw4_offload then
			fw_detail = fw_detail .. " (FlowBypass)"
		end
	end

	local checks = {
		{ id = "wan", label = i18n.translate("WAN Direct Internet"), state = wan_ok and "ok" or "err", detail = wan_ok and ("HTTP " .. wan_c) or i18n.translate("Unreachable") },
		{ id = "core", label = i18n.translate("Proxy Core Process"), state = core_alive and "ok" or "err", detail = core_alive and (i18n.translate("Running") .. (core_mem_mb and (" · " .. core_mem_mb) or "")) or i18n.translate("Stopped") },
		{ id = "dns", label = i18n.translate("Local Shunt DNS"), state = dns_ok and "ok" or "err", detail = "127.0.0.1:" .. tostring(dns_port) },
		{ id = "fw", label = i18n.translate("Transparent Firewall / TUN"), state = (not fw_ok or nb_conflict) and "err" or ((accel_warn or tun_deg_warn) and "warn" or "ok"), detail = fw_detail },
		{ id = "node", label = i18n.translate("Node Server Reachability"), state = (node_s == "ok") and "ok" or ((node_s == "skip") and "warn" or "warn"), detail = (node_s == "ok") and i18n.translate("Reachable") or ((node_s == "skip") and i18n.translate("Dynamic Pool") or i18n.translate("UDP/Filtered")) },
		{ id = "proxy", label = i18n.translate("End-to-End Overseas Proxy"), state = (socks_c == "skip") and "warn" or (socks_ok and "ok" or "err"), detail = (socks_c == "skip") and "-" or (socks_ok and ("HTTP " .. socks_num) or i18n.translate("Timeout")) },
	}

	local verdict, headline, advice
	if not wan_ok then
		verdict = "net"
		headline = i18n.translate("Upstream WAN / Broadband Disconnected")
		advice = i18n.translate("Router direct internet test failed. Check PPPoE/WAN gateway, optical modem, or upstream router connectivity first.")
	elseif nb_conflict then
		verdict = "warn"
		headline = "[" .. nb_conflict.code .. "] " .. nb_conflict.title
		advice = nb_conflict.advice
	elseif not core_alive then
		local ft = detect_runtime_fault()
		verdict = "core"
		headline = ft and ("[" .. ft.code .. "] " .. ft.title) or i18n.translate("Proxy Core Is Not Running")
		advice = ft and ft.advice or i18n.translate("Check Core logs or restart KWall.")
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
		advice = i18n.translate("Click 'Restart Service' to rebuild firewall / kwl-tun rules, or check kmod-tun / TProxy modules.")
	elseif accel_warn then
		verdict = "warn"
		headline = "[KW-ACCEL-001] " .. i18n.translate("Third-Party Kernel Accelerator Detected Alongside Standard TProxy")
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

M.connections_data = connections_data
M.connections_close = connections_close
M.connections_capture = connections_capture
M.diag_domain = diag_domain
M.export_diagnostics = export_diagnostics
M.unlock_probe = unlock_probe
local MATRIX_SITES = {
	{ id = "baidu", name = "Baidu", host = "www.baidu.com", category = "domestic" },
	{ id = "bilibili", name = "Bilibili", host = "www.bilibili.com", category = "domestic" },
	{ id = "google", name = "Google", host = "www.google.com", category = "global" },
	{ id = "github", name = "GitHub", host = "github.com", category = "global" },
	{ id = "youtube", name = "YouTube", host = "www.youtube.com", category = "global" },
	{ id = "chatgpt", name = "ChatGPT", host = "chatgpt.com", category = "ai" },
	{ id = "claude", name = "Claude", host = "claude.ai", category = "ai" },
}

local function predict_static_route_for_host(clean_target, is_shunt, is_rh, g_node, node_map)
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
			return grp_name .. " (" .. fb_lbl .. ")", fb_v
		end
		if uci_get("@global[0]", "failover_enable") == "1" and nid == eff_def then
			local fo_cur = api.get_cache_var("socks_failover") or nid
			return i18n.translate("Smart Optimal") .. " → " .. (node_map[fo_cur] or fo_cur), "proxy"
		end
		return node_map[nid] or nid, "proxy"
	end

	local matched_rule, verdict, out_lbl = "", "proxy", ""
	if is_shunt then
		local simple_util = require "luci.kwall.util_simple_shunt"
		local snode = uci_get(g_node) or {}
		local eff_def = simple_util.get_effective_default_node(snode)
		local def_lbl_shunt, def_v_shunt = resolve_target_display(eff_def, nil, "_direct")
		local function apply_cl(cl_hit)
			if not cl_hit then return false end
			if cl_hit.verdict == "proxy" and def_v_shunt ~= "proxy" then return false end
			matched_rule = cl_hit.rule
			if cl_hit.verdict == "block" then
				verdict, out_lbl = "block", i18n.translate("Blackhole (Block)")
			elseif cl_hit.verdict == "direct" then
				verdict, out_lbl = "direct", i18n.translate("Direct Connection")
			else
				verdict, out_lbl = def_v_shunt, def_lbl_shunt
			end
			return true
		end
		apply_cl(match_custom_rule_lists(clean_target, false, {}, { is_returnhome = is_rh, phase = "pre_shunt" }))
		uci_foreach("simple_shunt_rule", function(r)
			if matched_rule ~= "" or r.enabled == "0" or not r.node or r.node == "" then return end
			if #(simple_util.to_array(r.sources)) > 0 then return end
			local ok = match_simple_rule_for_target(r, clean_target, nil)
			if ok then
				matched_rule = r.remarks or r[".name"]
				out_lbl, verdict = resolve_target_display(r.node, r.auto_keyword, eff_def)
			end
		end)
		if matched_rule == "" then
			apply_cl(match_custom_rule_lists(clean_target, false, {}, { is_returnhome = is_rh, phase = "post_shunt" }))
		end
		if matched_rule == "" then
			local kb_ok = simple_util.check_kernel_bypass_safety(snode)
			local cn_dns_fb = simple_util.is_cn_dns_fallback_enabled(snode)
			local is_cn_dom = cn_dns_fb and (clean_target:match("%.cn$") or domain_in_list_file(clean_target, "/usr/share/kwall/rules/chnlist"))
			if not is_rh and kb_ok and is_cn_dom then
				matched_rule = i18n.translate("Mainland China Domestic Fallback")
				verdict, out_lbl = "direct", i18n.translate("Direct Connection")
			elseif is_rh then
				matched_rule = i18n.translate("Default Outbound")
				verdict, out_lbl = "direct", i18n.translate("Direct Connection")
			else
				matched_rule = i18n.translate("Default Outbound")
				out_lbl, verdict = resolve_target_display(eff_def, nil, "_direct")
			end
		end
	else
		local chn_m = uci_get("@global[0]", "chn_list") or (is_rh and "proxy" or "direct")
		local gfw_m = uci_get("@global[0]", "use_gfw_list") or "0"
		local tcp_m = uci_get("@global[0]", "tcp_proxy_mode") or "proxy"
		local def_lbl = resolve_target_display(g_node, nil, g_node)
		local cl_hit = match_custom_rule_lists(clean_target, false, {}, {
			is_returnhome = is_rh,
			phase = "all",
			use_block = (uci_get("@global[0]", "use_block_list") ~= "0"),
			use_direct = (uci_get("@global[0]", "use_direct_list") ~= "0"),
			use_proxy = (uci_get("@global[0]", "use_proxy_list") ~= "0"),
		})
		if cl_hit then
			matched_rule = cl_hit.rule
			verdict = cl_hit.verdict
			out_lbl = (verdict == "direct") and i18n.translate("Direct Connection") or ((verdict == "block") and i18n.translate("Blackhole (Block)") or def_lbl)
		elseif gfw_m == "1" and domain_in_list_file(clean_target, "/usr/share/kwall/rules/gfwlist") then
			matched_rule, verdict, out_lbl = "gfwlist", "proxy", def_lbl
		elseif chn_m ~= "0" and (clean_target:match("%.cn$") or domain_in_list_file(clean_target, "/usr/share/kwall/rules/chnlist")) then
			matched_rule = "chnlist"
			verdict = (chn_m == "proxy") and "proxy" or "direct"
			out_lbl = (verdict == "proxy") and def_lbl or i18n.translate("Direct Connection")
		else
			matched_rule = "Final"
			verdict = (tcp_m ~= "disable") and "proxy" or "direct"
			out_lbl = (verdict == "proxy") and def_lbl or i18n.translate("Direct Connection")
		end
	end
	return verdict, matched_rule, out_lbl
end

fast_poll_clash_connections = function(api_port, secret)
	if not api_port or api_port == "" then return nil end
	local sock = nixio.socket("inet", "stream")
	if not sock then return nil end
	sock:setopt("socket", "rcvtimeo", 1)
	sock:setopt("socket", "sndtimeo", 1)
	local ok = sock:connect("127.0.0.1", tonumber(api_port))
	if not ok then
		sock:close()
		return nil
	end
	local req = "GET /connections HTTP/1.0\r\nHost: 127.0.0.1\r\nConnection: close\r\n"
	if secret and secret ~= "" then
		req = req .. "Authorization: Bearer " .. secret .. "\r\n"
	end
	req = req .. "\r\n"
	sock:write(req)
	local chunks = {}
	while true do
		local buf = sock:read(16384)
		if not buf or #buf == 0 then break end
		chunks[#chunks + 1] = buf
	end
	sock:close()
	local raw = table.concat(chunks)
	local body = raw:match("\r\n\r\n(.*)$")
	return (body and body ~= "") and jsonParse(body) or nil
end

local function extract_leaf_node_id(leaf_raw)
	leaf_raw = tostring(leaf_raw or "")
	if leaf_raw == "" or leaf_raw == "direct" or leaf_raw == "block" or leaf_raw == "dns-out" then
		return ""
	end
	if uci_get(leaf_raw) then return leaf_raw end
	local base = leaf_raw:match("^splp%-[^%-]+%-(.+)$")
		or leaf_raw:match("^spl%-(.+)$")
		or leaf_raw:match("^kwl%-fo%-(.+)$")
		or leaf_raw:match("^kwl%-live%-(.+)$")
		or leaf_raw:match("^ut%-(.+)$")
	if base and uci_get(base) then return base end
	return ""
end

local function parse_nslookup_first_ips(ns_out)
	local ip4, ip6 = "", ""
	local after_name = false
	for line in tostring(ns_out or ""):gmatch("[^\r\n]+") do
		if line:match("^%s*Name:") then
			after_name = true
		elseif after_name then
			local cand = api.trim(line:match("^%s*Address%s*%d*:%s*(%S+)") or "")
			if cand ~= "" and cand ~= "127.0.0.1" and cand ~= "::1" and cand ~= "0.0.0.0" then
				if ip4 == "" and api.datatypes.ip4addr(cand) then
					ip4 = cand
				elseif ip6 == "" and api.datatypes.ip6addr(cand) then
					ip6 = cand
				end
			end
		end
	end
	return ip4, ip6
end

local function route_matrix_check(test_opts)
	local g_enabled = (test_opts and test_opts.g_enabled ~= nil) and test_opts.g_enabled or (uci_get("@global[0]", "enabled") == "1")
	if not g_enabled then
		http_write_json({
			ok = false,
			message = i18n.translate("Turn on KWall main switch first before running live Shunt Matrix Check."),
		})
		return
	end

	local is_rh = (test_opts and test_opts.is_rh ~= nil) and test_opts.is_rh or api.is_returnhome_mode()
	local g_node = (test_opts and test_opts.g_node) or uci_get("@global[0]", "node") or ""
	local is_shunt = (g_node ~= "" and uci_get(g_node, "protocol") == "_shunt")
	local kb_active = (test_opts and test_opts.kb_active ~= nil) and test_opts.kb_active or (api.get_cache_var("SIMPLE_KERNEL_BYPASS") == "1")

	local g_socks = (test_opts and test_opts.g_socks) or api.get_cache_var("GLOBAL_SOCKS_server") or ""
	local fo_active = (api.get_cache_var("FAILOVER_ACTIVE") == "1")
	local fo_is_clash = fo_active and (api.get_cache_var("FAILOVER_BACKEND") == "clash_api")
	local fo_port = (fo_active and not fo_is_clash) and (api.get_cache_var("FAILOVER_PORT") or "") or ""
	local dial_socks = (not is_shunt and fo_port ~= "") and ("127.0.0.1:" .. fo_port) or g_socks

	if dial_socks == "" and not (test_opts and test_opts.mock_probes) then
		http_write_json({
			ok = false,
			message = i18n.translate("Local proxy listener is not ready yet. Wait a moment or check service status."),
		})
		return
	end

	-- Mirror exact active firewall flags from app.sh & nftables.sh
	local use_block = (uci_get("@global[0]", "use_block_list") ~= "0")
	local use_direct = (uci_get("@global[0]", "use_direct_list") ~= "0")
	local use_proxy = (uci_get("@global[0]", "use_proxy_list") ~= "0")
	local chn_m = uci_get("@global[0]", "chn_list") or (is_rh and "proxy" or "direct")
	local tcp_m = (uci_get("@global[0]", "tcp_proxy_mode") == "disable") and "disable" or "proxy"
	local use_gfw = (uci_get("@global[0]", "use_gfw_list") == "1") and not (chn_m == "direct" and tcp_m ~= "disable")
	if is_rh and not is_shunt then
		use_gfw = false
		if not (chn_m == "0" and tcp_m == "proxy") then
			chn_m = "proxy"
			tcp_m = "disable"
		end
	end
	local proxy_ipv6 = (uci_get("@global_forwarding[0]", "ipv6_tproxy") == "1")

	local node_map = build_node_remark_map()
	local step_meta_map = build_shunt_step_meta_map()
	local loc_map = api.read_node_loc_cache()
	local api_port = (test_opts and test_opts.clash_api_port) or api.get_cache_var("CLASH_API_PORT") or ""
	local secret_file = api.TMP_PATH .. "/clash_api.secret"
	local secret = (api_port ~= "" and fs.access(secret_file)) and api.trim(fs.readfile(secret_file) or "") or ""

	-- Evaluate live kernel `inet kwall` nftset decision before any packet reaches Sing-Box
	local function decide_kernel_data_plane(site_host, dns_rec)
		if not dns_rec or not dns_rec.has_nft then
			return "enter_core", nil, nil
		end
		local ip4 = tostring(dns_rec.ip4 or "")
		local ip6 = tostring(dns_rec.ip6 or "")
		if ip4 == "" and ip6 == "" then
			return "enter_core", nil, nil
		end
		if ip4 == "" and ip6 ~= "" and not proxy_ipv6 then
			return "kernel_direct", "IPv6 Direct", ip6
		end
		local eff_ip = (ip4 ~= "") and ip4 or ip6
		local is_fakeip = (ip4 ~= "" and (ip4:find("^198%.18%.") ~= nil or ip4:find("^198%.19%.") ~= nil))
			or (ip6 ~= "" and ip6:lower():find("^2001:2:") ~= nil)

		if is_shunt then
			if not kb_active then
				return "enter_core", nil, eff_ip
			end
			if dns_rec.block then return "kernel_block", "block_list", eff_ip end
			if dns_rec.white then return "kernel_direct", "direct_list", eff_ip end
			if is_fakeip or dns_rec.black or dns_rec.shunt then
				return "enter_core", nil, eff_ip
			end
			if dns_rec.chn then
				return "kernel_direct", i18n.translate("Mainland China Domestic Fallback"), eff_ip
			end
			return "enter_core", nil, eff_ip
		else
			if use_block and dns_rec.block then return "kernel_block", "block_list", eff_ip end
			if use_direct and dns_rec.white then return "kernel_direct", "direct_list", eff_ip end
			if is_fakeip then return "enter_core", nil, eff_ip end
			if use_proxy and dns_rec.black then return "enter_core", "proxy_list", eff_ip end
			if use_gfw and dns_rec.gfw then return "enter_core", "gfwlist", eff_ip end
			if chn_m ~= "0" and dns_rec.chn then
				local r_lbl = (site_host:match("%.cn$") or domain_in_list_file(site_host, "/usr/share/kwall/rules/chnlist")) and "chnlist" or "chnroute"
				if chn_m == "direct" then
					return "kernel_direct", r_lbl, eff_ip
				else
					return "enter_core", r_lbl, eff_ip
				end
			end
			if tcp_m == "disable" then
				return "kernel_direct", "Final", eff_ip
			end
			return "enter_core", nil, eff_ip
		end
	end

	local captured_by_port = {}
	local captured_by_host = {}
	local function ingest_conn_snapshot(parsed)
		if type(parsed) ~= "table" or type(parsed.connections) ~= "table" then return end
		for _, c in ipairs(parsed.connections) do
			local md = type(c.metadata) == "table" and c.metadata or {}
			local sp = tostring(md.sourcePort or "")
			local sip = tostring(md.sourceIP or "")
			local h = tostring(md.host ~= "" and md.host or (md.sniffHost or "")):lower()
			if sp ~= "" and (sip == "127.0.0.1" or sip == "::1" or sip == "") then
				captured_by_port[sp] = c
			end
			if h ~= "" and (sip == "127.0.0.1" or sip == "::1" or sip == "") then
				captured_by_host[h] = c
			end
		end
	end

	local dns_nft_records = {}
	local plane_decisions = {}
	local raw_probes = {}

	if test_opts and (test_opts.mock_probes or test_opts.mock_dns_nft) then
		dns_nft_records = test_opts.mock_dns_nft or {}
		for idx, site in ipairs(MATRIX_SITES) do
			local act, krule, kip = decide_kernel_data_plane(site.host, dns_nft_records[idx])
			plane_decisions[idx] = { action = act, rule = krule, ip = kip }
		end
		raw_probes = test_opts.mock_probes or {}
		if test_opts.mock_connections then
			ingest_conn_snapshot(test_opts.mock_connections)
		end
	else
		local tmp_dir = "/tmp/kwl_mchk_" .. tostring(nixio.getpid() or "0") .. "_" .. api.gen_random_char(4)
		fs.mkdirr(tmp_dir)

		-- Stage 1A: Parallel live LAN DNS resolution across all 7 targets (populates dynamic dnsmasq/chinadns-ng nftsets)
		local dns_port = tonumber(api.get_cache_var("DNS_COOP_ACTIVE_PORT") or api.get_cache_var("ACL_default_dns_port") or "")
		if not dns_port or dns_port <= 0 then
			dns_port = tonumber(api.uci:get("dhcp", "@dnsmasq[0]", "port") or "") or 53
		end
		local dns_parts = {
			'export PATH="/usr/sbin:/usr/bin:/sbin:/bin:$PATH";',
			'_kw_t3() { if command -v timeout >/dev/null 2>&1; then LC_ALL=C timeout 3 "$@"; else ( LC_ALL=C "$@" ) & _p=$!; ( sleep 3; kill -9 $_p 2>/dev/null ) & _w=$!; wait $_p 2>/dev/null; _r=$?; kill -9 $_w 2>/dev/null; return $_r; fi; };',
			'nft list table inet kwall >/dev/null 2>&1 && printf "1" > ' .. util.shellquote(tmp_dir .. "/has_nft") .. ' || printf "0" > ' .. util.shellquote(tmp_dir .. "/has_nft") .. ';'
		}
		for idx, site in ipairs(MATRIX_SITES) do
			local qh = util.shellquote(site.host)
			local out_ns = util.shellquote(tmp_dir .. "/ns_" .. tostring(idx))
			if dns_port == 53 then
				dns_parts[#dns_parts + 1] = "( _kw_t3 busybox nslookup " .. qh .. " 127.0.0.1 > " .. out_ns .. " 2>/dev/null ) &"
			else
				local pstr = tostring(dns_port)
				dns_parts[#dns_parts + 1] = "( _kw_t3 busybox nslookup " .. qh .. " 127.0.0.1:" .. pstr .. " > " .. out_ns .. " 2>/dev/null"
					.. " || _kw_t3 busybox nslookup " .. qh .. " '127.0.0.1#" .. pstr .. "' > " .. out_ns .. " 2>/dev/null ) &"
			end
		end
		dns_parts[#dns_parts + 1] = "wait"
		api.exec_call_as_direct(table.concat(dns_parts, " "))

		local has_nft = (api.trim(fs.readfile(tmp_dir .. "/has_nft") or "") == "1")

		-- Parse resolved IPs & Stage 1B: Query live kernel `inet kwall` set membership in one parallel shell batch
		local nft_parts = { 'export PATH="/usr/sbin:/usr/bin:/sbin:/bin:$PATH";' }
		local has_nft_queries = false
		for idx, site in ipairs(MATRIX_SITES) do
			local ip4, ip6 = parse_nslookup_first_ips(fs.readfile(tmp_dir .. "/ns_" .. tostring(idx)) or "")
			if ip4 == "" and ip6 == "" and is_takeover and api_port ~= "" then
				local dq = clash_api_request("GET", "/dns/query?name=" .. util.urlencode(site.host) .. "&type=A", nil, 2)
				if dq and type(dq.Answer) == "table" then
					for _, rr in ipairs(dq.Answer) do
						if type(rr) == "table" and rr.data and api.datatypes.ip4addr(rr.data) then
							ip4 = rr.data
							break
						end
					end
				end
			end
			dns_nft_records[idx] = { has_nft = has_nft, ip4 = ip4, ip6 = ip6 }
			local is_fake4 = (ip4 ~= "" and (ip4:find("^198%.18%.") ~= nil or ip4:find("^198%.19%.") ~= nil))
			if has_nft and ip4 ~= "" and not is_fake4 then
				has_nft_queries = true
				local qel = util.shellquote("{ " .. ip4 .. " }")
				local out_nf = util.shellquote(tmp_dir .. "/nf_" .. tostring(idx))
				nft_parts[#nft_parts + 1] = string.format(
					"( b=0; w=0; k=0; g=0; s=0; c=0;"
					.. " { nft get element inet kwall kwl_block %s >/dev/null 2>&1 || nft get element inet kwall kwl_block_static %s >/dev/null 2>&1; } && b=1;"
					.. " { nft get element inet kwall kwl_white %s >/dev/null 2>&1 || nft get element inet kwall kwl_white_static %s >/dev/null 2>&1; } && w=1;"
					.. " { nft get element inet kwall kwl_black %s >/dev/null 2>&1 || nft get element inet kwall kwl_black_static %s >/dev/null 2>&1; } && k=1;"
					.. " nft get element inet kwall kwl_gfw %s >/dev/null 2>&1 && g=1;"
					.. " { nft get element inet kwall kwl_shunt %s >/dev/null 2>&1 || nft get element inet kwall kwl_shunt_static %s >/dev/null 2>&1; } && s=1;"
					.. " { nft get element inet kwall kwl_chn %s >/dev/null 2>&1 || nft get element inet kwall kwl_chn_static %s >/dev/null 2>&1; } && c=1;"
					.. " printf '%%d:%%d:%%d:%%d:%%d:%%d' $b $w $k $g $s $c > %s ) &",
					qel, qel, qel, qel, qel, qel, qel, qel, qel, qel, qel, out_nf
				)
			elseif has_nft and ip4 == "" and ip6 ~= "" and proxy_ipv6 and not ip6:lower():find("^2001:2:") then
				has_nft_queries = true
				local qel6 = util.shellquote("{ " .. ip6 .. " }")
				local out_nf = util.shellquote(tmp_dir .. "/nf_" .. tostring(idx))
				nft_parts[#nft_parts + 1] = string.format(
					"( b=0; w=0; k=0; g=0; s=0; c=0;"
					.. " { nft get element inet kwall kwl_block6 %s >/dev/null 2>&1 || nft get element inet kwall kwl_block6_static %s >/dev/null 2>&1; } && b=1;"
					.. " { nft get element inet kwall kwl_white6 %s >/dev/null 2>&1 || nft get element inet kwall kwl_white6_static %s >/dev/null 2>&1; } && w=1;"
					.. " { nft get element inet kwall kwl_black6 %s >/dev/null 2>&1 || nft get element inet kwall kwl_black6_static %s >/dev/null 2>&1; } && k=1;"
					.. " nft get element inet kwall kwl_gfw6 %s >/dev/null 2>&1 && g=1;"
					.. " { nft get element inet kwall kwl_shunt6 %s >/dev/null 2>&1 || nft get element inet kwall kwl_shunt6_static %s >/dev/null 2>&1; } && s=1;"
					.. " { nft get element inet kwall kwl_chn6 %s >/dev/null 2>&1 || nft get element inet kwall kwl_chn6_static %s >/dev/null 2>&1; } && c=1;"
					.. " printf '%%d:%%d:%%d:%%d:%%d:%%d' $b $w $k $g $s $c > %s ) &",
					qel6, qel6, qel6, qel6, qel6, qel6, qel6, qel6, qel6, qel6, qel6, out_nf
				)
			end
		end
		if has_nft_queries then
			nft_parts[#nft_parts + 1] = "wait"
			luci.sys.call(table.concat(nft_parts, " "))
		end

		local direct_indices = {}
		local core_indices = {}
		for idx, site in ipairs(MATRIX_SITES) do
			local rec = dns_nft_records[idx]
			local nf_raw = fs.readfile(tmp_dir .. "/nf_" .. tostring(idx)) or ""
			local b, w, k, g, s, c = nf_raw:match("^(%d):(%d):(%d):(%d):(%d):(%d)")
			if b then
				rec.block = (b == "1")
				rec.white = (w == "1")
				rec.black = (k == "1")
				rec.gfw = (g == "1")
				rec.shunt = (s == "1")
				rec.chn = (c == "1")
			end
			local act, krule, kip = decide_kernel_data_plane(site.host, rec)
			plane_decisions[idx] = { action = act, rule = krule, ip = kip }
			if act == "kernel_block" then
				raw_probes[idx] = { http_code = 0, latency_ms = 0, local_port = "", curl_rc = 7 }
			elseif act == "kernel_direct" then
				direct_indices[#direct_indices + 1] = idx
			else
				core_indices[#core_indices + 1] = idx
			end
		end

		-- Stage 2A: Probe kernel-bypassed direct targets directly out WAN under DIRECT_GID (immune to router OUTPUT self-hijack)
		if #direct_indices > 0 then
			local dir_cmds = {}
			for _, idx in ipairs(direct_indices) do
				local site = MATRIX_SITES[idx]
				local pd = plane_decisions[idx]
				local out_f = tmp_dir .. "/p_" .. tostring(idx)
				local res_arg = ""
				if pd.ip and pd.ip ~= "" then
					local fmt_ip = pd.ip:find(":", 1, true) and ("[" .. pd.ip .. "]") or pd.ip
					res_arg = "--resolve " .. util.shellquote(site.host .. ":443:" .. fmt_ip) .. " "
				end
				dir_cmds[#dir_cmds + 1] = string.format(
					"( out=$(/usr/bin/curl -I -sk -o /dev/null --connect-timeout 3 --max-time 4 -A 'Mozilla/5.0' %s-w '%%{http_code}:%%{time_appconnect}:%%{time_starttransfer}:%%{local_port}' %s 2>/dev/null); rc=$?; printf '%%s:%%d' \"$out\" \"$rc\" > %s ) &",
					res_arg,
					util.shellquote("https://" .. site.host .. "/"),
					util.shellquote(out_f)
				)
			end
			dir_cmds[#dir_cmds + 1] = "wait"
			api.exec_call_as_direct(table.concat(dir_cmds, " "))
			for _, idx in ipairs(direct_indices) do
				local raw_line = fs.readfile(tmp_dir .. "/p_" .. tostring(idx)) or ""
				local hc, t_tls, t_ttf, lport, rc = raw_line:match("^(%d+):([%d%.]+):([%d%.]+):(%d+):(%d+)")
				local best_t = (tonumber(t_ttf) and tonumber(t_ttf) > 0) and tonumber(t_ttf) or tonumber(t_tls)
				raw_probes[idx] = {
					http_code = tonumber(hc) or 0,
					latency_ms = (best_t and best_t > 0) and math.max(1, math.floor(best_t * 1000 + 0.5)) or 0,
					local_port = tostring(lport or ""),
					curl_rc = tonumber(rc) or 0,
				}
			end
		end

		-- Stage 2B: Probe core-intercepted targets through Sing-Box SOCKS listener with 20ms Clash /connections polling
		local batch_size = 3
		for bstart = 1, #core_indices, batch_size do
			local bend = math.min(#core_indices, bstart + batch_size - 1)
			local cmd_parts = {}
			for bi = bstart, bend do
				local idx = core_indices[bi]
				local site = MATRIX_SITES[idx]
				local out_f = tmp_dir .. "/p_" .. tostring(idx)
				cmd_parts[#cmd_parts + 1] = string.format(
					"( out=$(/usr/bin/curl -I -sk -o /dev/null --connect-timeout 3 --max-time 4 -A 'Mozilla/5.0' -x %s -w '%%{http_code}:%%{time_appconnect}:%%{time_starttransfer}:%%{local_port}' %s 2>/dev/null); rc=$?; printf '%%s:%%d' \"$out\" \"$rc\" > %s ) &",
					util.shellquote("socks5h://" .. dial_socks),
					util.shellquote("https://" .. site.host .. "/"),
					util.shellquote(out_f)
				)
			end
			luci.sys.call(table.concat(cmd_parts, " "))
			for _ = 1, 200 do
				if api_port ~= "" then
					ingest_conn_snapshot(fast_poll_clash_connections(api_port, secret))
				end
				local all_done = true
				for bi = bstart, bend do
					local idx = core_indices[bi]
					if not fs.access(tmp_dir .. "/p_" .. tostring(idx)) then
						all_done = false
						break
					end
				end
				if all_done then break end
				pcall(function() nixio.nanosleep(0, 20000000) end)
			end
			if api_port ~= "" then
				ingest_conn_snapshot(fast_poll_clash_connections(api_port, secret))
			end
			for bi = bstart, bend do
				local idx = core_indices[bi]
				local raw_line = fs.readfile(tmp_dir .. "/p_" .. tostring(idx)) or ""
				local hc, t_tls, t_ttf, lport, rc = raw_line:match("^(%d+):([%d%.]+):([%d%.]+):(%d+):(%d+)")
				local best_t = (tonumber(t_ttf) and tonumber(t_ttf) > 0) and tonumber(t_ttf) or tonumber(t_tls)
				raw_probes[idx] = {
					http_code = tonumber(hc) or 0,
					latency_ms = (best_t and best_t > 0) and math.max(1, math.floor(best_t * 1000 + 0.5)) or 0,
					local_port = tostring(lport or ""),
					curl_rc = tonumber(rc) or 0,
				}
			end
		end
		api.remove(tmp_dir)
	end

	-- Resolve active Single-Node / Smart Optimal leaf node id for deterministic attribution
	local single_active_nid = g_node
	local single_active_lbl = node_map[g_node] or g_node
	if not is_shunt then
		if uci_get("@global[0]", "failover_enable") == "1" then
			local fo_cur = api.get_cache_var("socks_failover") or g_node
			if fo_cur ~= "" then
				single_active_nid = fo_cur
				single_active_lbl = i18n.translate("Smart Optimal") .. " → " .. (node_map[fo_cur] or fo_cur)
			end
		end
	end

	local results = {}
	local pass_cnt, warn_cnt, fail_cnt = 0, 0, 0
	local has_drift = false

	for idx, site in ipairs(MATRIX_SITES) do
		local pr = raw_probes[idx] or { http_code = 0, latency_ms = 0, local_port = "", curl_rc = 28 }
		local pd = plane_decisions[idx] or { action = "enter_core" }
		local pred_verdict, pred_rule, pred_out = predict_static_route_for_host(site.host, is_shunt, is_rh, g_node, node_map)

		local live_verdict, live_rule, live_out, leaf_nid = pred_verdict, pred_rule, pred_out, ""
		local live_captured = false

		if pd.action == "kernel_block" then
			live_captured = true
			live_verdict = "block"
			live_rule = pd.rule or "block_list"
			live_out = i18n.translate("Blackhole (Block)")
		elseif pd.action == "kernel_direct" then
			live_captured = true
			live_verdict = "direct"
			live_rule = pd.rule or "chnlist"
			live_out = i18n.translate("Direct Connection (Kernel Bypass)")
		else
			local live_c = (pr.local_port ~= "" and pr.local_port ~= "0" and captured_by_port[pr.local_port])
				or captured_by_host[site.host:lower()]
			if live_c then
				live_captured = true
				local out_lbl, leaf_raw = humanize_chain(live_c.chains, node_map)
				local rule_txt = tostring(live_c.rule or "")
				if live_c.rulePayload and tostring(live_c.rulePayload) ~= "" then
					rule_txt = rule_txt .. "(" .. tostring(live_c.rulePayload) .. ")"
				end
				local step_lbl = resolve_connection_step(live_c, live_c.chains, step_meta_map, (rule_txt ~= "") and rule_txt or "final")
				live_rule = (not is_shunt and pd.rule) or step_lbl or rule_txt
				live_out = out_lbl
				if leaf_raw == "direct" then
					live_verdict = "direct"
				elseif leaf_raw == "block" then
					live_verdict = "block"
				else
					live_verdict = "proxy"
					leaf_nid = extract_leaf_node_id(leaf_raw)
					if leaf_nid == "" and not is_shunt then
						leaf_nid = single_active_nid
					end
				end
			elseif not is_shunt and single_active_nid ~= "" then
				-- Single-Node / Smart Optimal mode entered Sing-Box core: outbound is deterministically the active proxy node
				live_captured = true
				live_verdict = "proxy"
				live_rule = pd.rule or i18n.translate("Default Outbound")
				live_out = single_active_lbl
				leaf_nid = single_active_nid
			end
		end

		local expect_verdict
		if is_rh then
			expect_verdict = (site.category == "domestic") and "proxy" or "direct"
		else
			expect_verdict = (site.category == "domestic") and "direct" or "proxy"
		end

		local reached = (pd.action ~= "kernel_block") and (pr.http_code and pr.http_code > 0 and pr.curl_rc == 0)
		local err_code, err_lbl = "", ""
		if not reached then
			if pd.action == "kernel_block" then
				err_code, err_lbl = "blocked", i18n.translate("Blocked")
			else
				err_code, err_lbl = api.classify_delay_error("", pr.curl_rc, pr.http_code)
			end
		end

		local leaf_cc = ""
		local ai_risk = false
		if site.category == "ai" and not is_rh and live_verdict == "proxy" then
			if leaf_nid ~= "" then
				local sec = uci_get(leaf_nid)
				local rmk = sec and (sec.remarks or leaf_nid) or live_out
				leaf_cc = api.get_node_effective_region(leaf_nid, rmk, loc_map) or ""
			else
				leaf_cc = api.infer_remark_country_code(live_out) or ""
			end
			if leaf_cc ~= "" and api.AI_RESTRICTED_CODES[leaf_cc] then
				ai_risk = true
			end
		end

		local status, hint, fix_action = "ok", i18n.translate("Matches expected route"), ""
		if live_captured and pred_verdict ~= live_verdict then
			status = "warn"
			has_drift = true
			hint = i18n.translate("Live path differs from static rule deduction (stale DNS / FakeIP cache)")
			fix_action = "flush_dns"
			warn_cnt = warn_cnt + 1
		elseif not reached then
			status = "fail"
			if live_verdict == "direct" and expect_verdict == "proxy" then
				hint = i18n.translate("Overseas site leaked via Direct Connection and failed") .. " (" .. err_lbl .. ")"
				fix_action = "pin_proxy"
			elseif live_verdict == "block" then
				hint = i18n.translate("Blocked by Blackhole rule")
			else
				hint = i18n.translate("Outbound unreachable") .. " · " .. err_lbl
			end
			fail_cnt = fail_cnt + 1
		elseif live_verdict ~= expect_verdict then
			status = "warn"
			if site.category == "domestic" and live_verdict == "proxy" and not is_rh then
				hint = i18n.translate("Domestic site routed via Proxy (slows speed & consumes quota)")
				fix_action = "pin_direct"
			elseif expect_verdict == "proxy" and live_verdict == "direct" then
				hint = i18n.translate("Expected Proxy but routed via Direct Connection")
				fix_action = "pin_proxy"
			else
				hint = i18n.translate("Direction differs from scenario expectation")
			end
			warn_cnt = warn_cnt + 1
		elseif ai_risk then
			status = "warn"
			if not is_shunt then
				hint = string.format(i18n.translate("Single-Node mode exit is in restricted region (%s) — enable Simple Shunt to auto-route AI via clean nodes"), leaf_cc)
				fix_action = "open_shunt"
			else
				hint = string.format(i18n.translate("AI site routed via restricted region (%s) — account ban / 403 risk"), leaf_cc)
			end
			warn_cnt = warn_cnt + 1
		else
			pass_cnt = pass_cnt + 1
		end

		results[#results + 1] = {
			id = site.id,
			name = site.name,
			host = site.host,
			category = site.category,
			expect_verdict = expect_verdict,
			reached = reached,
			http_code = pr.http_code,
			latency_ms = pr.latency_ms,
			error_code = err_code,
			error_label = err_lbl,
			live_captured = live_captured,
			live_verdict = live_verdict,
			live_rule = live_rule,
			live_outbound = live_out,
			pred_verdict = pred_verdict,
			pred_rule = pred_rule,
			pred_outbound = pred_out,
			leaf_cc = leaf_cc,
			status = status,
			hint = hint,
			fix_action = fix_action,
		}
	end

	local dns_warnings = (api.audit_dns_topology and api.audit_dns_topology()) or {}
	http_write_json({
		ok = true,
		is_shunt = is_shunt,
		is_returnhome = is_rh,
		total = #results,
		pass_count = pass_cnt,
		warn_count = warn_cnt,
		fail_count = fail_cnt,
		has_drift = has_drift,
		dns_warnings = (#dns_warnings > 0) and dns_warnings or nil,
		results = results,
	})
end


local function localize_nat_item(item)
	if type(item) ~= "table" then return item end
	local label_map = {
		open = i18n.translate("NAT0 · Open Internet"),
		nat1 = i18n.translate("NAT1 · FullCone"),
		nat2 = i18n.translate("NAT2 · Address-Restricted Cone"),
		nat3 = i18n.translate("NAT3 · Port-Restricted Cone"),
		cone = i18n.translate("Cone · Endpoint-Independent"),
		udp_reachable = i18n.translate("UDP Reachable · Mapping Unverified"),
		nat4 = i18n.translate("NAT4 · Symmetric"),
		udp_blocked = i18n.translate("UDP Blocked / Timeout"),
		inactive = i18n.translate("Proxy Not Running"),
	}
	local map_desc = {
		["Direct Mapping (No NAT)"] = i18n.translate("Direct Mapping (Public IP · No NAT)"),
		["Endpoint-Independent Mapping"] = i18n.translate("Endpoint-Independent Mapping (Cone)"),
		["Address and Port-Dependent Mapping"] = i18n.translate("Address and Port-Dependent Mapping (Symmetric)"),
		["Single-Server STUN (2nd IP Timeout)"] = i18n.translate("Single-Server STUN (2nd IP Timeout)"),
		["Unavailable"] = i18n.translate("UDP Unreachable"),
	}
	local filt_desc = {
		["Endpoint-Independent Filtering"] = i18n.translate("Endpoint-Independent Filtering (FullCone)"),
		["Address-Dependent Filtering"] = i18n.translate("Address-Dependent Filtering"),
		["Address and Port-Dependent Filtering"] = i18n.translate("Address and Port-Dependent Filtering"),
		["Unverified (Single-IP STUN)"] = i18n.translate("Single-IP STUN (Mapping Verified)"),
		["Unverified"] = i18n.translate("Unverified"),
		["Dependent / Unverified"] = i18n.translate("Restricted / Symmetric"),
		["Public IP Firewall Filtered"] = i18n.translate("Public IP Firewall Filtered"),
		["Unavailable"] = "--",
	}
	local grade_map = {
		open = i18n.translate("PS5 Type 1 / Switch NAT A · Direct P2P"),
		nat1 = i18n.translate("PS5 Type 1-2 / Switch NAT A · Optimal P2P & Voice"),
		nat2 = i18n.translate("PS5 Type 2 / Switch NAT B · Good P2P"),
		nat3 = i18n.translate("PS5 Type 2 / Switch NAT B · Standard Cone"),
		cone = i18n.translate("Cone Mapping · P2P Hole-Punch Ready"),
		udp_reachable = i18n.translate("UDP Relay Active (2nd STUN IP Needed for NAT Grade)"),
		nat4 = i18n.translate("PS5 Type 3 / Switch NAT D · P2P Restricted"),
		udp_blocked = i18n.translate("Check UDP Redir / Node UDP Relay"),
		inactive = "--",
	}
	item.label = label_map[item.nat_code] or item.short_label or "--"
	item.mapping_text = map_desc[item.mapping_behavior] or item.mapping_behavior or "--"
	item.filtering_text = filt_desc[item.filtering_behavior] or item.filtering_behavior or "--"
	item.grade_text = grade_map[item.nat_code] or item.gaming_grade or "--"
	return item
end

local function nat_probe()
	local stun = require "luci.kwall.stun_probe"
	local ok_p, res = pcall(stun.run_dual_probe, api)
	if not ok_p or type(res) ~= "table" then
		http_write_json({ ok = false, message = i18n.translate("NAT STUN probe failed.") })
		return
	end
	localize_nat_item(res.direct)
	localize_nat_item(res.proxy)
	local active_node_id = uci_get("@global[0]", "node") or ""
	res.active_node_remark = (active_node_id ~= "") and get_node_short_remark(active_node_id) or ""
	http_write_json(res)
end

M.fault_selfcheck = fault_selfcheck
M.route_matrix_check = route_matrix_check

local function fix_dnsmasq(test_opts)
	local dhcp_uci = (test_opts and test_opts.dhcp_uci) or require("luci.model.uci").cursor()
	local g_enabled = (uci_get("@global[0]", "enabled") == "1")
	local default_acl_on = (api.get_cache_var("ENABLED_DEFAULT_ACL") == "1")
	local fixed = {}
	local sec_id = nil
	pcall(function()
		dhcp_uci:foreach("dhcp", "dnsmasq", function(s)
			if not sec_id then sec_id = s[".name"] end
		end)
	end)
	if not sec_id then
		http_write_json({ ok = false, message = i18n.translate("No dhcp.@dnsmasq[0] section found in system UCI.") })
		return
	end

	-- 1. Clean orphan KWall addnmount directories pointing to non-existent /tmp paths
	local mounts = dhcp_uci:get("dhcp", sec_id, "addnmount")
	if mounts then
		local m_list = type(mounts) == "table" and mounts or { tostring(mounts) }
		local kept = {}
		local changed_m = false
		for _, mp in ipairs(m_list) do
			local s_mp = api.trim(tostring(mp or ""))
			if s_mp:find("/" .. c_config, 1, true) and (not default_acl_on or not fs.access(s_mp)) then
				changed_m = true
				fixed[#fixed + 1] = "orphan_addnmount:" .. s_mp
			elseif s_mp ~= "" then
				kept[#kept + 1] = s_mp
			end
		end
		if changed_m then
			if #kept > 0 and dhcp_uci.set_list then
				dhcp_uci:set_list("dhcp", sec_id, "addnmount", kept)
			else
				dhcp_uci:delete("dhcp", sec_id, "addnmount")
			end
		end
	end

	-- 2. When KWall is stopped, clean leftover min_cache_ttl & broken noresolv=1 without upstream servers
	if not g_enabled or not default_acl_on then
		local mttl = dhcp_uci:get("dhcp", sec_id, "min_cache_ttl")
		if mttl and tostring(mttl) ~= "" then
			dhcp_uci:delete("dhcp", sec_id, "min_cache_ttl")
			fixed[#fixed + 1] = "stale_min_cache_ttl"
		end
		local nores = tostring(dhcp_uci:get("dhcp", sec_id, "noresolv") or "0")
		local svrs = dhcp_uci:get("dhcp", sec_id, "server")
		local has_svr = (type(svrs) == "table" and #svrs > 0) or (type(svrs) == "string" and api.trim(svrs) ~= "")
		if nores == "1" and not has_svr then
			dhcp_uci:set("dhcp", sec_id, "noresolv", "0")
			fixed[#fixed + 1] = "deadlocked_noresolv"
		end
		-- Also clean any stale /tmp/dnsmasq.d/*kwall* files left from power loss
		if not (test_opts and test_opts.skip_exec) then
			luci.sys.call("rm -f /tmp/dnsmasq.d/*" .. c_config .. "* /tmp/dnsmasq.cfg*/*" .. c_config .. "* 2>/dev/null")
		end
	end

	if #fixed > 0 then
		pcall(function()
			dhcp_uci:save("dhcp")
			dhcp_uci:commit("dhcp")
		end)
	end

	local dnsmasq_alive = true
	local probe_ok = true
	if not (test_opts and test_opts.skip_exec) then
		luci.sys.call("/etc/init.d/dnsmasq restart >/dev/null 2>&1")
		dnsmasq_alive = (luci.sys.call("/bin/busybox pgrep dnsmasq >/dev/null 2>&1") == 0)
		probe_ok = (luci.sys.call("nslookup localhost 127.0.0.1 >/dev/null 2>&1 || resolveip -t 2 openwrt.org >/dev/null 2>&1") == 0) or dnsmasq_alive
	end

	local msg
	if #fixed > 0 then
		msg = i18n.translatef("Cleaned %d stale Dnsmasq item(s) and restarted local DNS service.", #fixed)
	else
		msg = i18n.translate("Dnsmasq configuration is clean; restarted local DNS service and verified daemon health.")
	end
	http_write_json({
		ok = true,
		fixed_count = #fixed,
		fixed_items = fixed,
		dnsmasq_alive = dnsmasq_alive,
		probe_ok = probe_ok,
		message = msg,
	})
end

local PUBLIC_KNOWN_DNS_HOSTS = {
	["1.1.1.1"] = true, ["1.1.1.2"] = true, ["1.0.0.1"] = true, ["cloudflare-dns.com"] = true,
	["8.8.8.8"] = true, ["8.8.4.4"] = true, ["dns.google"] = true,
	["9.9.9.9"] = true, ["149.112.112.112"] = true, ["dns.quad9.net"] = true,
	["94.140.14.14"] = true, ["94.140.14.140"] = true, ["dns.adguard-dns.com"] = true, ["unfiltered.adguard-dns.com"] = true,
	["146.112.41.2"] = true, ["208.67.222.222"] = true, ["208.67.220.220"] = true, ["doh.opendns.com"] = true, ["dns.opendns.com"] = true,
	["76.76.2.11"] = true, ["p0.freedns.controld.com"] = true, ["p2.freedns.controld.com"] = true,
	["223.5.5.5"] = true, ["223.6.6.6"] = true, ["dns.alidns.com"] = true,
	["1.12.12.12"] = true, ["120.53.53.53"] = true, ["119.29.29.29"] = true, ["doh.pub"] = true, ["dot.pub"] = true,
	["101.226.4.6"] = true, ["doh.360.cn"] = true, ["dot.360.cn"] = true,
	["180.184.1.1"] = true, ["180.184.2.2"] = true, ["114.114.114.114"] = true,
}

local function is_custom_private_doh(val)
	local s = api.trim(tostring(val or ""))
	if s == "" then return false end
	local u_part = s:match("^([^,]+)") or s
	local parsed = api.parseURL(u_part)
	local host = parsed and parsed.hostname and parsed.hostname:lower() or ""
	if host == "" then return false end
	return not PUBLIC_KNOWN_DNS_HOSTS[host]
end

local function is_valid_dns_wire_reply(raw)
	if type(raw) ~= "string" or #raw < 31 then return false end
	local b3, b4 = raw:byte(3), raw:byte(4)
	local b7, b8 = raw:byte(7), raw:byte(8)
	if not b3 or not b4 or not b7 or not b8 then return false end
	local ancount = b7 * 256 + b8
	if b3 < 128 or (b4 % 16) ~= 0 or ancount < 1 then
		return false
	end
	local n = #raw
	if raw:byte(n - 5) == 0 and raw:byte(n - 4) == 4 then
		local o1, o2 = raw:byte(n - 3), raw:byte(n - 2)
		if o1 == 0 or o1 == 127 or (o1 == 198 and (o2 == 18 or o2 == 19)) then
			return false
		end
	end
	return true
end

local DNS_WIRE_B64_CN = "AAEBAAABAAAAAAAAA3d3dwViYWlkdQNjb20AAAEAAQ"
local DNS_WIRE_B64_OV = "AAEBAAABAAAAAAAAA3d3dwZnb29nbGUDY29tAAABAAE"
local DNS_WIRE_HEX_CN = "0001010000010000000000000377777705626169647503636f6d0000010001"
local DNS_WIRE_HEX_OV = "0001010000010000000000000377777706676f6f676c6503636f6d0000010001"

local function build_udp_dns_probe_cmd(server_ip, wire_hex, out_base)
	local lua_snip = [[local ok,nx=pcall(require,"nixio");if not ok or not nx.socket then os.exit(1) end;]]
		.. [[local sip,hex,ob=os.getenv("KWL_SIP") or "",os.getenv("KWL_HEX") or "",os.getenv("KWL_OUT") or "";]]
		.. [[if sip=="" or hex=="" or ob=="" then os.exit(1) end;]]
		.. [[local function up() local f=io.open("/proc/uptime","r");if not f then return 0 end;local v=tonumber((f:read("*l") or ""):match("^([0-9.]+)")) or 0;f:close();return v end;]]
		.. [[local pkt=(hex:gsub("..",function(cc) return string.char(tonumber(cc,16)) end));]]
		.. [[local s=nx.socket(sip:find(":",1,true) and "inet6" or "inet","dgram");if not s then os.exit(1) end;s:setblocking(false);]]
		.. [[local t0=up();s:sendto(pkt,sip,53);]]
		.. [[local pr=nx.poll({{fd=s,events=nx.poll_flags("in","err","hup")}},1800);]]
		.. [[if not pr or pr<=0 then s:close();os.exit(1) end;]]
		.. [[local resp=s:recvfrom(512);local t1=up();s:close();]]
		.. [[if not resp or #resp<31 then os.exit(1) end;]]
		.. [[local f1=io.open(ob..".bin","wb");if f1 then f1:write(resp);f1:close() end;]]
		.. [[local f2=io.open(ob..".meta","wb");if f2 then f2:write(string.format("200:0:%.4f:%.4f",t1-t0,t1-t0));f2:close() end]]
	return string.format("KWL_SIP=%s KWL_HEX=%s KWL_OUT=%s lua -e %s 2>/dev/null",
		util.shellquote(server_ip),
		util.shellquote(wire_hex),
		util.shellquote(out_base),
		util.shellquote(lua_snip))
end

local function build_doh_dns_probe_cmd(endpoint, proto, wire_b64, socks_proxy, out_base)
	local url_part, ip_part = endpoint:match("^([^,]+),(.+)$")
	if not url_part then url_part = endpoint end
	local parsed = api.parseURL(url_part)
	local host = parsed and parsed.hostname or ""
	local port = (parsed and tonumber(parsed.port)) or 443
	if (not ip_part or ip_part == "") and host ~= "" and not api.is_ip(host) and api.resolve_known_dns_static_ip then
		ip_part = api.resolve_known_dns_static_ip(host)
	end
	local query_url = url_part .. (url_part:find("?", 1, true) and "&" or "?") .. "dns=" .. wire_b64
	local parts = {
		"/usr/bin/curl -s -k",
		"--connect-timeout 2 --max-time 3",
		"-H 'Accept: application/dns-message'",
	}
	if proto == "http3" then
		parts[#parts + 1] = "--http3-only"
	end
	if ip_part and ip_part ~= "" and host ~= "" and not api.is_ip(host) then
		parts[#parts + 1] = "--connect-to " .. util.shellquote(string.format("%s:%d:%s:%d", host, port, ip_part, port))
	end
	if socks_proxy and socks_proxy ~= "" and proto ~= "http3" then
		parts[#parts + 1] = "-x " .. util.shellquote("socks5h://" .. socks_proxy)
	end
	parts[#parts + 1] = "-o " .. util.shellquote(out_base .. ".bin")
	parts[#parts + 1] = "-w '%{http_code}:%{time_pretransfer}:%{time_starttransfer}:%{time_total}'"
	parts[#parts + 1] = util.shellquote(query_url)
	parts[#parts + 1] = "> " .. util.shellquote(out_base .. ".meta") .. " 2>/dev/null"
	return table.concat(parts, " ")
end

local function is_private_or_reserved_ipv4(o1, o2)
	if o1 == 0 or o1 == 10 or o1 == 127 or o1 >= 224 then return true end
	if o1 == 169 and o2 == 254 then return true end
	if o1 == 172 and o2 >= 16 and o2 <= 31 then return true end
	if o1 == 192 and o2 == 168 then return true end
	if o1 == 100 and o2 >= 64 and o2 <= 127 then return true end
	if o1 == 198 and (o2 == 18 or o2 == 19) then return true end
	return false
end

local function parse_valid_ipv4_octets(ip_str)
	local a, b, c, d = tostring(ip_str or ""):match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
	if not a then return nil end
	a, b, c, d = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
	if not a or a > 255 or b > 255 or c > 255 or d > 255 then return nil end
	return a, b, c, d
end

local function collect_wan_isp_dns_candidates(existing_cands)
	local known_udp = {}
	for _, c in ipairs(existing_cands or {}) do
		if c.proto == "udp" and c.endpoint then
			known_udp[c.endpoint] = true
		end
	end

	local first_dm_srv = nil
	local dm_srvs = api.uci_get("dhcp", "@dnsmasq[0]", "server")
	local function check_dm_entry(sv)
		local s = api.trim(tostring(sv or ""))
		if s ~= "" and not s:find("/", 1, true) and not first_dm_srv then
			first_dm_srv = s
		end
	end
	if type(dm_srvs) == "table" then
		for _, sv in ipairs(dm_srvs) do check_dm_entry(sv) end
	elseif type(dm_srvs) == "string" then
		check_dm_entry(dm_srvs)
	end

	local raw = fs.readfile("/tmp/resolv.conf.d/resolv.conf.auto") or ""
	if api.trim(raw) == "" then
		raw = fs.readfile("/tmp/resolv.conf.auto") or ""
	end

	local seen_resolv = {}
	local first_resolv_ip = nil
	local pub_ips = {}
	local first_gw_ip = nil

	for line in raw:gmatch("[^\r\n]+") do
		if not line:match("^%s*#") then
			for tok in line:gmatch("(%d+%.%d+%.%d+%.%d+)") do
				local o1, o2 = parse_valid_ipv4_octets(tok)
				if o1 and tok ~= "0.0.0.0" and o1 ~= 127 and not seen_resolv[tok] then
					seen_resolv[tok] = true
					if not first_resolv_ip then
						first_resolv_ip = tok
					end
					if is_private_or_reserved_ipv4(o1, o2) then
						if not first_gw_ip and o1 < 224 and o1 ~= 0 then
							first_gw_ip = tok
						end
					elseif not known_udp[tok] and #pub_ips < 2 then
						pub_ips[#pub_ips + 1] = tok
					end
				end
			end
		end
	end

	local auto_effective_ip = nil
	if not first_dm_srv then
		auto_effective_ip = first_resolv_ip
	elseif not first_dm_srv:find("#", 1, true) or first_dm_srv:match("#53$") then
		auto_effective_ip = first_dm_srv:gsub("#53$", "")
	end

	local isp_cands = {}
	if #pub_ips > 0 then
		for idx, ip in ipairs(pub_ips) do
			local lbl = (#pub_ips > 1) and (i18n.translate("ISP DNS") .. " " .. idx) or i18n.translate("ISP DNS")
			isp_cands[#isp_cands + 1] = {
				id = "disp" .. idx,
				name = lbl,
				proto = "udp",
				endpoint = ip,
				plain_ip = ip,
				is_isp = true,
				can_auto = (auto_effective_ip == ip),
			}
		end
	elseif first_gw_ip and not known_udp[first_gw_ip] then
		isp_cands[#isp_cands + 1] = {
			id = "dgw1",
			name = i18n.translate("Gateway DNS (Ref)"),
			proto = "udp",
			endpoint = first_gw_ip,
			plain_ip = first_gw_ip,
			is_isp = true,
			ref_only = true,
			can_auto = (auto_effective_ip == first_gw_ip),
		}
	end
	return isp_cands
end

local function dns_auto_tune()
	local act = http.formvalue("act") or "probe"
	local has_sb = api.finded_com("sing-box")

	if act == "apply" then
		local v2_mode = api.trim(http.formvalue("v2ray_dns_mode") or "")
		local r_doh = api.trim(http.formvalue("remote_dns_doh") or "")
		local r_dns = api.trim(http.formvalue("remote_dns") or "")
		local d_mode = api.trim(http.formvalue("direct_dns_mode") or "")
		local d_doh = api.trim(http.formvalue("direct_dns_doh") or "")
		local d_dns = api.trim(http.formvalue("direct_dns") or "")

		local valid_v2 = { doh = true, http3 = true, tcp = true, udp = true }
		local valid_dm = { [""] = true, udp = true, tcp = true, doh = true, http3 = true }
		if (v2_mode ~= "" and not valid_v2[v2_mode]) or not valid_dm[d_mode] then
			http_write_json({ ok = false, message = i18n.translate("Invalid DNS parameters.") })
			return
		end
		if r_doh ~= "" and not r_doh:match("^https://[%w%.%-_:%[%]]+/[^%s'\"<>]*$") then
			http_write_json({ ok = false, message = i18n.translate("Invalid Remote DoH URL.") })
			return
		end
		if d_doh ~= "" and not d_doh:match("^https://[%w%.%-_:%[%]]+/[^%s'\"<>]*$") then
			http_write_json({ ok = false, message = i18n.translate("Invalid Direct DoH URL.") })
			return
		end
		if r_dns ~= "" and not r_dns:match("^[%w%.%-_:%[%]]+$") then
			http_write_json({ ok = false, message = i18n.translate("Invalid Remote DNS IP.") })
			return
		end
		if d_dns ~= "" and not d_dns:match("^[%w%.%-_:%[%]]+$") then
			http_write_json({ ok = false, message = i18n.translate("Invalid Direct DNS IP.") })
			return
		end

		if has_sb and v2_mode ~= "" then
			uci_set("@global[0]", "v2ray_dns_mode", v2_mode)
		end
		if r_doh ~= "" then
			uci_set("@global[0]", "remote_dns_doh", r_doh)
		end
		if r_dns ~= "" then
			uci_set("@global[0]", "remote_dns", r_dns)
		end
		if d_mode == "" then
			uci_del("@global[0]", "direct_dns_mode")
		else
			uci_set("@global[0]", "direct_dns_mode", d_mode)
		end
		if d_doh ~= "" then
			uci_set("@global[0]", "direct_dns_doh", d_doh)
		end
		if d_dns ~= "" then
			uci_set("@global[0]", "direct_dns", d_dns)
		end
		ensure_normal_dns_mode()
		uci_save(true, false)
		local reloaded = trigger_background_service_reload()
		http_write_json({
			ok = true,
			reloaded = reloaded,
			message = reloaded
				and i18n.translate("Optimal DNS combination applied and hot-reloading core in background.")
				or i18n.translate("Optimal DNS combination saved."),
		})
		return
	end

	local req_scen = api.trim(http.formvalue("scenario") or "")
	local scenario = (req_scen == "returnhome" or req_scen == "outbound") and req_scen
		or (api.is_returnhome_mode() and "returnhome" or "outbound")
	local is_rh = (scenario == "returnhome")

	local curl_ver = luci.sys.exec("curl --version 2>/dev/null") or ""
	local curl_has_h3 = has_sb and (curl_ver:find("HTTP3", 1, true) ~= nil or curl_ver:find("ngtcp2", 1, true) ~= nil or curl_ver:find("quiche", 1, true) ~= nil)

	local default_acl_on = (api.get_cache_var("ENABLED_DEFAULT_ACL") == "1")
	local live_socks = ""
	if default_acl_on then
		local gs = api.get_cache_var("GLOBAL_SOCKS_server") or ""
		local fo_active = (api.get_cache_var("FAILOVER_ACTIVE") == "1")
		local fo_is_clash = fo_active and (api.get_cache_var("FAILOVER_BACKEND") == "clash_api")
		local fo_port = (fo_active and not fo_is_clash) and (api.get_cache_var("FAILOVER_PORT") or "") or ""
		local run_node = api.get_cache_var("ACL_GLOBAL_node") or uci_get("@global[0]", "node") or ""
		local is_shunt = (run_node ~= "" and uci_get(run_node, "protocol") == "_shunt")
		if is_shunt then
			live_socks = gs
		else
			live_socks = (fo_port ~= "") and ("127.0.0.1:" .. fo_port) or gs
		end
	end
	local proxy_tested = (default_acl_on and live_socks ~= "")

	local remote_cands, direct_cands = {}, {}
	if not is_rh then
		if has_sb then
			remote_cands[#remote_cands + 1] = { id = "r1", name = "Cloudflare", proto = "doh", endpoint = "https://cloudflare-dns.com/dns-query,1.1.1.1", plain_ip = "1.1.1.1" }
			remote_cands[#remote_cands + 1] = { id = "r2", name = "Google", proto = "doh", endpoint = "https://dns.google/dns-query,8.8.8.8", plain_ip = "8.8.8.8" }
			remote_cands[#remote_cands + 1] = { id = "r3", name = "Quad9", proto = "doh", endpoint = "https://dns.quad9.net/dns-query,9.9.9.9", plain_ip = "9.9.9.9" }
			remote_cands[#remote_cands + 1] = { id = "r4", name = "AdGuard", proto = "doh", endpoint = "https://dns.adguard-dns.com/dns-query,94.140.14.14", plain_ip = "94.140.14.14" }
			if curl_has_h3 and not proxy_tested then
				remote_cands[#remote_cands + 1] = { id = "r5", name = "Cloudflare", proto = "http3", endpoint = "https://cloudflare-dns.com/dns-query,1.1.1.1", plain_ip = "1.1.1.1" }
			end
		else
			remote_cands[#remote_cands + 1] = { id = "r1", name = "Cloudflare", proto = "udp", endpoint = "1.1.1.1", plain_ip = "1.1.1.1" }
			remote_cands[#remote_cands + 1] = { id = "r2", name = "Google", proto = "udp", endpoint = "8.8.8.8", plain_ip = "8.8.8.8" }
			remote_cands[#remote_cands + 1] = { id = "r3", name = "Quad9", proto = "udp", endpoint = "9.9.9.9", plain_ip = "9.9.9.9" }
		end

		direct_cands[#direct_cands + 1] = { id = "d1", name = "AliDNS", proto = "udp", endpoint = "223.5.5.5", plain_ip = "223.5.5.5" }
		direct_cands[#direct_cands + 1] = { id = "d2", name = "DNSPod", proto = "udp", endpoint = "119.29.29.29", plain_ip = "119.29.29.29" }
		direct_cands[#direct_cands + 1] = { id = "d3", name = "Volcengine", proto = "udp", endpoint = "180.184.1.1", plain_ip = "180.184.1.1" }
		if has_sb then
			direct_cands[#direct_cands + 1] = { id = "d4", name = "AliDNS", proto = "doh", endpoint = "https://223.5.5.5/dns-query", plain_ip = "223.5.5.5" }
			direct_cands[#direct_cands + 1] = { id = "d5", name = "DNSPod", proto = "doh", endpoint = "https://1.12.12.12/dns-query", plain_ip = "119.29.29.29" }
			if curl_has_h3 then
				direct_cands[#direct_cands + 1] = { id = "d6", name = "AliDNS", proto = "http3", endpoint = "https://223.5.5.5/dns-query", plain_ip = "223.5.5.5" }
			end
		end
	else
		if has_sb then
			remote_cands[#remote_cands + 1] = { id = "r1", name = "AliDNS", proto = "doh", endpoint = "https://223.5.5.5/dns-query", plain_ip = "223.5.5.5" }
			remote_cands[#remote_cands + 1] = { id = "r2", name = "DNSPod", proto = "doh", endpoint = "https://1.12.12.12/dns-query", plain_ip = "119.29.29.29" }
			remote_cands[#remote_cands + 1] = { id = "r3", name = "360DNS", proto = "doh", endpoint = "https://doh.360.cn/dns-query,101.226.4.6", plain_ip = "101.226.4.6" }
		else
			remote_cands[#remote_cands + 1] = { id = "r1", name = "AliDNS", proto = "udp", endpoint = "223.5.5.5", plain_ip = "223.5.5.5" }
			remote_cands[#remote_cands + 1] = { id = "r2", name = "DNSPod", proto = "udp", endpoint = "119.29.29.29", plain_ip = "119.29.29.29" }
		end

		direct_cands[#direct_cands + 1] = { id = "d1", name = "Cloudflare", proto = "udp", endpoint = "1.1.1.1", plain_ip = "1.1.1.1" }
		direct_cands[#direct_cands + 1] = { id = "d2", name = "Google", proto = "udp", endpoint = "8.8.8.8", plain_ip = "8.8.8.8" }
		direct_cands[#direct_cands + 1] = { id = "d3", name = "Quad9", proto = "udp", endpoint = "9.9.9.9", plain_ip = "9.9.9.9" }
		if has_sb then
			direct_cands[#direct_cands + 1] = { id = "d4", name = "Cloudflare", proto = "doh", endpoint = "https://1.1.1.1/dns-query", plain_ip = "1.1.1.1" }
			direct_cands[#direct_cands + 1] = { id = "d5", name = "Google", proto = "doh", endpoint = "https://8.8.8.8/dns-query", plain_ip = "8.8.8.8" }
		end
	end

	local isp_cands = collect_wan_isp_dns_candidates(direct_cands)
	if #isp_cands > 0 then
		local merged_direct = {}
		for _, ic in ipairs(isp_cands) do merged_direct[#merged_direct + 1] = ic end
		for _, dc in ipairs(direct_cands) do merged_direct[#merged_direct + 1] = dc end
		direct_cands = merged_direct
	end

	local tmp_dir = "/tmp/kwl_dnstune_" .. api.gen_random_char(6)
	fs.mkdirr(tmp_dir)
	local jobs = {}

	local r_b64 = is_rh and DNS_WIRE_B64_CN or DNS_WIRE_B64_OV
	local r_hex = is_rh and DNS_WIRE_HEX_CN or DNS_WIRE_HEX_OV
	local d_b64 = is_rh and DNS_WIRE_B64_OV or DNS_WIRE_B64_CN
	local d_hex = is_rh and DNS_WIRE_HEX_OV or DNS_WIRE_HEX_CN

	for _, c in ipairs(remote_cands) do
		local ob = tmp_dir .. "/" .. c.id
		if c.proto == "udp" then
			jobs[#jobs + 1] = "(" .. build_udp_dns_probe_cmd(c.endpoint, r_hex, ob) .. ") &"
		else
			jobs[#jobs + 1] = "(" .. build_doh_dns_probe_cmd(c.endpoint, c.proto, r_b64, proxy_tested and live_socks or nil, ob) .. ") &"
		end
	end
	for _, c in ipairs(direct_cands) do
		local ob = tmp_dir .. "/" .. c.id
		if c.proto == "udp" then
			jobs[#jobs + 1] = "(" .. build_udp_dns_probe_cmd(c.endpoint, d_hex, ob) .. ") &"
		else
			jobs[#jobs + 1] = "(" .. build_doh_dns_probe_cmd(c.endpoint, c.proto, d_b64, nil, ob) .. ") &"
		end
	end
	jobs[#jobs + 1] = "wait"

	api.exec_call_as_direct(table.concat(jobs, "\n"))

	local function collect_result(cand)
		local ob = tmp_dir .. "/" .. cand.id
		local meta = api.trim(fs.readfile(ob .. ".meta") or "")
		local bin = fs.readfile(ob .. ".bin") or ""
		local code_s, pre_s, st_s, tot_s = meta:match("^(%d+):([%d%.]+):([%d%.]+):([%d%.]+)$")
		local code = tonumber(code_s) or 0
		local pre = tonumber(pre_s) or 0
		local st = tonumber(st_s) or 0
		local tot = tonumber(tot_s) or 0
		if code == 200 and is_valid_dns_wire_reply(bin) then
			local ms
			if cand.proto == "udp" then
				ms = math.max(1, math.floor(tot * 1000 + 0.5))
			elseif st > 0 and pre > 0 and st >= pre then
				ms = math.max(1, math.floor((st - pre) * 1000 + 0.5))
			elseif tot > 0 then
				ms = math.max(1, math.floor(tot * 1000 + 0.5))
			end
			if ms and ms > 0 then
				cand.ok = true
				cand.ms = ms
			end
		end
		if not cand.ok then
			cand.ok = false
			cand.ms = 0
		end
	end

	for _, c in ipairs(remote_cands) do collect_result(c) end
	for _, c in ipairs(direct_cands) do collect_result(c) end
	luci.sys.call("rm -rf " .. util.shellquote(tmp_dir) .. " 2>/dev/null")

	local best_remote, best_r_score = nil, 999999
	for _, c in ipairs(remote_cands) do
		if c.ok and c.ms > 0 then
			local sc = c.ms
			if sc < best_r_score then
				best_r_score = sc
				best_remote = c
			end
		end
	end
	if best_remote then best_remote.winner = true end

	local best_direct, best_d_score = nil, 999999
	for _, c in ipairs(direct_cands) do
		if c.ok and c.ms > 0 and not c.ref_only then
			-- Prefer encrypted DoH/DoH3 when within 12ms of public UDP (15ms of ISP UDP) to resist port-53 DNS hijacking
			local penalty = (c.proto == "doh" or c.proto == "http3") and 0 or (c.is_isp and 15 or 12)
			local sc = c.ms + penalty
			if sc < best_d_score then
				best_d_score = sc
				best_direct = c
			end
		end
	end
	if not best_direct then
		for _, c in ipairs(direct_cands) do
			if c.ok and c.ms > 0 and c.ref_only then
				best_direct = c
				break
			end
		end
	end
	if best_direct then best_direct.winner = true end

	local rec = {
		scenario = scenario,
		can_apply = (best_remote ~= nil or best_direct ~= nil),
	}
	local sum_parts = {}
	if best_remote then
		rec.v2ray_dns_mode = best_remote.proto
		if best_remote.proto == "doh" or best_remote.proto == "http3" then
			rec.remote_dns_doh = best_remote.endpoint
			rec.remote_dns = best_remote.plain_ip
		else
			rec.remote_dns = best_remote.endpoint
		end
		sum_parts[#sum_parts + 1] = i18n.translate("Remote DNS") .. ": " .. best_remote.name .. " " .. best_remote.proto:upper() .. " (" .. best_remote.ms .. "ms)"
	elseif has_sb then
		local cur_rdoh = api.trim(uci_get("@global[0]", "remote_dns_doh") or "")
		rec.v2ray_dns_mode = "doh"
		rec.remote_dns_doh = (cur_rdoh ~= "") and cur_rdoh or (is_rh and "https://223.5.5.5/dns-query" or "https://cloudflare-dns.com/dns-query,1.1.1.1")
		sum_parts[#sum_parts + 1] = i18n.translate("Remote DNS") .. ": " .. (is_rh and "AliDNS DoH" or "Cloudflare DoH") .. " (" .. i18n.translate("Start KWall to benchmark proxy path") .. ")"
	end

	if best_direct then
		if best_direct.is_isp and best_direct.can_auto then
			rec.direct_dns_mode = ""
			sum_parts[#sum_parts + 1] = i18n.translate("Direct DNS") .. ": " .. i18n.translate("Auto") .. " · " .. best_direct.name .. " (" .. best_direct.endpoint .. ", " .. best_direct.ms .. "ms)"
		else
			rec.direct_dns_mode = best_direct.proto
			if best_direct.proto == "doh" or best_direct.proto == "http3" then
				rec.direct_dns_doh = best_direct.endpoint
				rec.direct_dns = best_direct.plain_ip
			else
				rec.direct_dns = best_direct.endpoint
			end
			local proto_lbl = best_direct.is_isp and (best_direct.proto:upper() .. " " .. best_direct.endpoint) or best_direct.proto:upper()
			sum_parts[#sum_parts + 1] = i18n.translate("Direct DNS") .. ": " .. best_direct.name .. " " .. proto_lbl .. " (" .. best_direct.ms .. "ms)"
		end
	end
	rec.summary = table.concat(sum_parts, "  |  ")

	local has_custom = is_custom_private_doh(uci_get("@global[0]", "remote_dns_doh"))
		or is_custom_private_doh(uci_get("@global[0]", "direct_dns_doh"))

	http_write_json({
		ok = true,
		scenario = scenario,
		proxy_tested = proxy_tested,
		has_custom_private_dns = has_custom,
		remote_candidates = remote_cands,
		direct_candidates = direct_cands,
		recommended = rec,
	})
end


-- [r48] Outbound IP Purity & Risk Assessment
local function normalize_ip_family(ip)
	if type(ip) ~= "string" then return nil end
	local s = api.trim(ip)
	if s == "" then return nil end
	if api.datatypes.ip4addr(s) then return "v4", s end
	if api.datatypes.ip6addr(s) then return "v6", s:lower() end
	return nil
end

local function parse_cf_trace_kv(blob)
	local out = {}
	if type(blob) ~= "string" or blob == "" then return out end
	for line in blob:gmatch("[^\r\n]+") do
		local k, v = line:match("^([%w_%-]+)=(.+)$")
		if k and v then
			out[k] = api.trim(v)
		end
	end
	return out
end

local HOSTING_ORG_KEYWORDS = {
	"datacenter", "data center", "cloud", "hosting", "vps", "server", "linode", "akamai",
	"digitalocean", "vultr", "choopa", "hetzner", "ovh", "contabo", "leaseweb", "amazon",
	"aws", "google cloud", "microsoft corporation", "azure", "oracle", "alibaba", "aliyun",
	"tencent", "huawei", "cloudflare", "fastly", "zenlayer", "multacom", "psychz", "quadranet",
	"colocrossing", "franTech", "buyvm", "racknerd", "dmit", "bandwagon", "it7", "misaka",
	"xtom", "kurun", "cera", "sharktech", "gcore", "kamatera", "upcloud", "scaleway"
}

local function looks_like_hosting_org(org_str)
	if type(org_str) ~= "string" or org_str == "" then return false end
	local low = org_str:lower()
	for _, kw in ipairs(HOSTING_ORG_KEYWORDS) do
		if low:find(kw:lower(), 1, true) then
			return true
		end
	end
	return false
end

local function compute_ip_quality_report(raw)
	raw = type(raw) == "table" and raw or {}
	local ipq = type(raw.ipquery) == "table" and raw.ipquery or nil
	local ipis = type(raw.ipapi_is) == "table" and raw.ipapi_is or nil
	local ipcom = (type(raw.ip_api_com) == "table" and raw.ip_api_com.status == "success") and raw.ip_api_com or nil
	local cf = type(raw.cf_trace) == "table" and raw.cf_trace or parse_cf_trace_kv(raw.cf_trace_raw)

	local primary_ip = ""
	local primary_fam = nil
	local ip_cands = {
		[1] = raw.target_ip,
		[2] = ipq and ipq.ip,
		[3] = ipis and ipis.ip,
		[4] = ipcom and ipcom.query,
		[5] = cf and cf.ip,
	}
	for ci = 1, 5 do
		local cand = ip_cands[ci]
		local fam, norm = normalize_ip_family(cand)
		if fam then
			primary_fam, primary_ip = fam, norm
			break
		end
	end
	if primary_ip == "" then
		return nil
	end

	local sources_ok = 0
	local has_type_signal = false
	local is_hosting = false
	local is_mobile = false
	local is_business = false
	local is_proxy = false
	local is_vpn = false
	local is_tor = false
	local is_abuser = false
	local is_crawler = false
	local ipq_risk_score = nil
	local asn_str = ""
	local org_str = ""
	local cc_str = ""

	if ipq and (type(ipq.risk) == "table" or type(ipq.isp) == "table") then
		sources_ok = sources_ok + 1
		local rk = type(ipq.risk) == "table" and ipq.risk or {}
		local isp = type(ipq.isp) == "table" and ipq.isp or {}
		local loc = type(ipq.location) == "table" and ipq.location or {}
		if rk.is_datacenter ~= nil or rk.is_mobile ~= nil then has_type_signal = true end
		if rk.is_datacenter == true then is_hosting = true end
		if rk.is_mobile == true then is_mobile = true end
		if rk.is_proxy == true then is_proxy = true end
		if rk.is_vpn == true then is_vpn = true end
		if rk.is_tor == true then is_tor = true end
		if type(rk.risk_score) == "number" then
			ipq_risk_score = math.max(0, math.min(100, math.floor(rk.risk_score + 0.5)))
			if ipq_risk_score >= 68 then is_abuser = true end
		end
		if asn_str == "" and type(isp.asn) == "string" and isp.asn ~= "" then
			asn_str = isp.asn:upper():find("^AS") and isp.asn:upper() or ("AS" .. isp.asn)
		end
		if org_str == "" then
			org_str = clean_org_label(isp.org or isp.isp or "")
		end
		if cc_str == "" and type(loc.country_code) == "string" then
			cc_str = loc.country_code:upper()
		end
	end

	if ipis and (ipis.is_datacenter ~= nil or type(ipis.asn) == "table" or type(ipis.company) == "table") then
		sources_ok = sources_ok + 1
		has_type_signal = true
		local asn_t = type(ipis.asn) == "table" and ipis.asn or {}
		local comp_t = type(ipis.company) == "table" and ipis.company or {}
		local loc_t = type(ipis.location) == "table" and ipis.location or {}
		local atype = tostring(asn_t.type or comp_t.type or ""):lower()
		if ipis.is_datacenter == true or atype == "hosting" then is_hosting = true end
		if ipis.is_mobile == true then is_mobile = true end
		if atype == "business" or atype == "education" or atype == "banking" or atype == "government" then
			is_business = true
		end
		if ipis.is_proxy == true then is_proxy = true end
		if ipis.is_vpn == true then is_vpn = true end
		if ipis.is_tor == true then is_tor = true end
		if ipis.is_abuser == true then is_abuser = true end
		if ipis.is_crawler == true then is_crawler = true end
		local ab_sc = tostring(comp_t.abuser_score or asn_t.abuser_score or ""):lower()
		if ab_sc:find("high", 1, true) or ab_sc:find("elevated", 1, true) then
			is_abuser = true
		end
		if asn_str == "" and asn_t.asn then
			local a_raw = tostring(asn_t.asn)
			asn_str = a_raw:upper():find("^AS") and a_raw:upper() or ("AS" .. a_raw)
		end
		if org_str == "" then
			org_str = clean_org_label(asn_t.org or comp_t.name or "")
		end
		if cc_str == "" and type(loc_t.country_code) == "string" then
			cc_str = loc_t.country_code:upper()
		end
	end

	if ipcom then
		sources_ok = sources_ok + 1
		if ipcom.hosting ~= nil or ipcom.mobile ~= nil then has_type_signal = true end
		if ipcom.hosting == true then is_hosting = true end
		if ipcom.mobile == true then is_mobile = true end
		if ipcom.proxy == true then is_proxy = true end
		if type(ipcom.as) == "string" and ipcom.as ~= "" then
			local as_num, as_org = ipcom.as:match("^(AS%d+)%s*(.*)$")
			if asn_str == "" and as_num then asn_str = as_num end
			if org_str == "" and as_org and as_org ~= "" then org_str = clean_org_label(as_org) end
		end
		if org_str == "" then
			org_str = clean_org_label(ipcom.org or ipcom.isp or "")
		end
		if cc_str == "" and type(ipcom.countryCode) == "string" then
			cc_str = ipcom.countryCode:upper()
		end
	end

	if sources_ok == 0 then
		return nil
	end

	if not is_hosting and looks_like_hosting_org(org_str) then
		is_hosting = true
	end

	local ip_type = "residential"
	if is_hosting then
		ip_type = "hosting"
	elseif is_mobile then
		ip_type = "mobile"
	elseif is_business then
		ip_type = "business"
	elseif not has_type_signal then
		ip_type = "business"
	end

	local cf_fam, cf_ip = normalize_ip_family(cf and cf.ip)
	local cf_warp = (cf and (cf.warp == "on" or cf.warp == "plus")) and true or false
	local ip_mismatch = false
	if cf_fam and primary_fam and cf_fam == primary_fam and cf_ip ~= primary_ip then
		ip_mismatch = true
	end
	-- Also detect cross-API IPv4/IPv6 same-family mismatch between risk sources
	if not ip_mismatch then
		local alt_cands = { [1] = ipq and ipq.ip, [2] = ipis and ipis.ip, [3] = ipcom and ipcom.query }
		for ai = 1, 3 do
			local alt_cand = alt_cands[ai]
			local af, an = normalize_ip_family(alt_cand)
			if af and af == primary_fam and an ~= primary_ip then
				ip_mismatch = true
				cf_ip = an
				break
			end
		end
	end

	-- Compute Purity Score (0..100, higher = cleaner & lower CAPTCHA/ban risk)
	local struct_score = 97
	if ip_type == "hosting" then
		struct_score = struct_score - 25
	elseif ip_type == "business" then
		struct_score = struct_score - 5
	end
	if is_abuser then struct_score = struct_score - 28 end
	if is_tor then struct_score = struct_score - 38 end
	if is_proxy then struct_score = struct_score - 15 end
	if is_vpn then struct_score = struct_score - 13 end
	if is_crawler then struct_score = struct_score - 10 end
	if cf_warp and not is_vpn and not is_hosting then
		struct_score = struct_score - 8
	end

	local final_score = struct_score
	if ipq_risk_score ~= nil then
		local ipq_purity = 100 - ipq_risk_score
		local lo = math.min(struct_score, ipq_purity)
		local hi = math.max(struct_score, ipq_purity)
		final_score = math.floor(lo * 0.65 + hi * 0.35 + 0.5)
	end
	if final_score < 5 then final_score = 5 end
	if final_score > 99 then final_score = 99 end

	local level = "good"
	if final_score < 55 or is_tor or (is_abuser and is_hosting) then
		level = "risky"
	elseif final_score < 80 or is_abuser then
		level = "normal"
	end

	local flags = {}
	if is_abuser then flags[#flags + 1] = "abuser" end
	if is_tor then flags[#flags + 1] = "tor" end
	if is_proxy then flags[#flags + 1] = "proxy" end
	if is_vpn then flags[#flags + 1] = "vpn" end
	if cf_warp then flags[#flags + 1] = "warp" end
	if is_hosting then flags[#flags + 1] = "hosting" end

	return {
		ip = primary_ip,
		country_code = cc_str,
		asn = asn_str,
		org = org_str,
		ip_type = ip_type,
		score = final_score,
		level = level,
		flags = flags,
		ip_mismatch = ip_mismatch,
		cf_ip = ip_mismatch and (cf_ip or "") or "",
		cf_warp = cf_warp,
		sources_ok = sources_ok,
	}
end

local function localize_ip_quality(rep)
	if type(rep) ~= "table" then return nil end
	local type_map = {
		residential = i18n.translate("Residential ISP"),
		mobile = i18n.translate("Mobile Cellular"),
		business = i18n.translate("Business Network"),
		hosting = i18n.translate("Datacenter / Hosting"),
	}
	local level_map = {
		good = i18n.translate("Clean · Low Risk"),
		normal = i18n.translate("Moderate Risk"),
		risky = i18n.translate("High Risk · Easy CAPTCHA/Ban"),
	}
	local flag_map = {
		abuser = i18n.translate("Abuse Record"),
		tor = i18n.translate("Tor Exit"),
		proxy = i18n.translate("Public Proxy"),
		vpn = i18n.translate("Shared VPN"),
		warp = "Cloudflare WARP",
		hosting = i18n.translate("Hosting ASN"),
	}
	local out = api.clone(rep)
	out.type_label = type_map[rep.ip_type] or type_map.business
	out.level_label = level_map[rep.level] or level_map.normal
	out.flag_labels = {}
	for _, fk in ipairs(rep.flags or {}) do
		out.flag_labels[#out.flag_labels + 1] = {
			key = fk,
			label = flag_map[fk] or fk,
			danger = (fk == "abuser" or fk == "tor"),
		}
	end
	return out
end

local function ip_quality_probe(test_opts)
	local force = (test_opts and test_opts.force) or (not test_opts and http.formvalue("force") == "1")
	if test_opts and test_opts.mock_sources then
		local rep = compute_ip_quality_report(test_opts.mock_sources)
		if not rep then
			return { ok = false, message = "failed" }
		end
		return { ok = true, data = localize_ip_quality(rep) }
	end

	local default_acl_on = (api.get_cache_var("ENABLED_DEFAULT_ACL") == "1")
	if not default_acl_on then
		http_write_json({
			ok = false,
			stopped = true,
			message = i18n.translate("Turn on KWall main switch first to evaluate outbound IP purity."),
		})
		return
	end

	local is_rh = api.is_returnhome_mode()
	local g_node = api.get_cache_var("ACL_GLOBAL_node") or uci_get("@global[0]", "node") or "default"
	local g_socks = api.get_cache_var("GLOBAL_SOCKS_server") or ""
	local fo_active = (api.get_cache_var("FAILOVER_ACTIVE") == "1")
	local fo_is_clash = fo_active and (api.get_cache_var("FAILOVER_BACKEND") == "clash_api")
	local fo_port = (fo_active and not fo_is_clash) and (api.get_cache_var("FAILOVER_PORT") or "") or ""
	local is_shunt = (g_node ~= "" and uci_get(g_node, "protocol") == "_shunt")
	local dial_socks = ""
	if not is_shunt then
		dial_socks = (fo_port ~= "") and ("127.0.0.1:" .. fo_port) or g_socks
	elseif is_rh and fo_port ~= "" and api.get_cache_var("FAILOVER_SHUNT_NODE") == g_node then
		dial_socks = "127.0.0.1:" .. fo_port
	else
		dial_socks = g_socks
	end

	local active_leaf = g_node
	if fo_active then
		active_leaf = api.get_cache_var("socks_failover") or active_leaf
	elseif is_shunt then
		active_leaf = (uci_get(g_node, "default_node") or "") .. "|" .. g_node
	end
	local cache_sig = table.concat({ tostring(active_leaf), tostring(dial_socks), is_rh and "rh" or "ob" }, "|")
	local cache_path = api.TMP_PATH .. "/ip_quality_cache.json"

	if not force and fs.access(cache_path) then
		local c_tbl = jsonParse(fs.readfile(cache_path) or "")
		if type(c_tbl) == "table" and c_tbl.sig == cache_sig and type(c_tbl.rep) == "table" then
			if (os.time() - (tonumber(c_tbl.ts) or 0)) < 900 then
				http_write_json({
					ok = true,
					cached = true,
					ts = c_tbl.ts,
					data = localize_ip_quality(c_tbl.rep),
				})
				return
			end
		end
	end

	local ua = util.shellquote("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36")
	local proxy_flag = (dial_socks ~= "") and ("-x " .. util.shellquote("socks5h://" .. dial_socks)) or ""
	local target_ip = ""

	-- In Return-to-China Simple Shunt mode, overseas IP quality APIs route direct unless we pin the Mainland proxy exit IP first
	if is_rh and dial_socks ~= "" then
		local cn_ip = api.trim(luci.sys.exec('/usr/bin/curl --connect-timeout 2 -m 4 -LfsA "Mozilla/5.0" ' .. proxy_flag .. ' https://4.ipw.cn 2>/dev/null') or "")
		if cn_ip ~= "" and (api.datatypes.ip4addr(cn_ip) or api.datatypes.ip6addr(cn_ip)) then
			target_ip = cn_ip
			proxy_flag = ""
		end
	end

	local url_ipq = (target_ip ~= "") and ("https://api.ipquery.io/" .. target_ip .. "?format=json") or "https://api.ipquery.io/?format=json"
	local url_ipis = (target_ip ~= "") and ("https://api.ipapi.is/?q=" .. target_ip) or "https://api.ipapi.is/"
	local url_ipcom = (target_ip ~= "")
		and ("http://ip-api.com/json/" .. target_ip .. "?fields=status,query,countryCode,isp,org,as,mobile,proxy,hosting")
		or "http://ip-api.com/json/?fields=status,query,countryCode,isp,org,as,mobile,proxy,hosting"

	local tmp_dir = "/tmp/kwl_ipq_" .. api.gen_random_char(6)
	fs.mkdirr(tmp_dir)
	local sh_cmd = string.format([==[
		P=%s
		U=%s
		D=%s
		(curl -sL $P -A "$U" --connect-timeout 3 --max-time 5 %s 2>/dev/null > "$D/ipq") &
		(curl -sL $P -A "$U" --connect-timeout 3 --max-time 5 %s 2>/dev/null > "$D/ipis") &
		(curl -sL $P -A "$U" --connect-timeout 3 --max-time 5 %s 2>/dev/null > "$D/ipcom") &
		%s
		wait
	]==],
		proxy_flag,
		ua,
		util.shellquote(tmp_dir),
		util.shellquote(url_ipq),
		util.shellquote(url_ipis),
		util.shellquote(url_ipcom),
		(not is_rh) and '(curl -sL $P -A "$U" --connect-timeout 3 --max-time 4 "https://www.cloudflare.com/cdn-cgi/trace" 2>/dev/null > "$D/cf") &' or ":"
	)
	luci.sys.call(sh_cmd)

	local raw_sources = {
		target_ip = (target_ip ~= "") and target_ip or nil,
		ipquery = jsonParse(fs.readfile(tmp_dir .. "/ipq") or ""),
		ipapi_is = jsonParse(fs.readfile(tmp_dir .. "/ipis") or ""),
		ip_api_com = jsonParse(fs.readfile(tmp_dir .. "/ipcom") or ""),
		cf_trace_raw = fs.readfile(tmp_dir .. "/cf") or "",
	}
	luci.sys.call("rm -rf " .. util.shellquote(tmp_dir) .. " 2>/dev/null")

	local rep = compute_ip_quality_report(raw_sources)
	if not rep then
		http_write_json({
			ok = false,
			message = i18n.translate("Outbound IP purity lookup timed out or proxy tunnel is unreachable."),
		})
		return
	end

	local now_ts = os.time()
	pcall(function()
		fs.mkdirr(api.TMP_PATH)
		fs.writefile(cache_path, jsonStringify({
			sig = cache_sig,
			ts = now_ts,
			rep = rep,
		}) or "{}")
	end)

	http_write_json({
		ok = true,
		cached = false,
		ts = now_ts,
		data = localize_ip_quality(rep),
	})
end



-- [[ r52 Top 3 & Top 7: Privacy Leak Shield Multi-Vector Audit & Zero-Disconnect Underlay WAN Censorship Probe ]]

local PUBLIC_ANYCAST_DNS_KEYWORDS = {
	"cloudflare", "google", "quad9", "opendns", "cisco", "nextdns", "adguard", "controld", "cleanbrowsing", "mullvad", "pch"
}
local PUBLIC_ANYCAST_DNS_ASNS = {
	["13335"] = true, ["15169"] = true, ["19281"] = true, ["42"] = true,
	["36692"] = true, ["20473"] = true, ["9009"] = true, ["396982"] = true,
}

local function parse_geo_json(raw)
	if type(raw) ~= "string" or raw == "" then return nil end
	local j = jsonParse(raw)
	if type(j) ~= "table" then return nil end
	if j.query and j.status == "success" then
		local asn_num = tostring(j.as or ""):match("AS(%d+)") or ""
		return {
			ip = tostring(j.query),
			cc = tostring(j.countryCode or ""):upper(),
			country = tostring(j.country or ""),
			isp = tostring(j.isp or j.org or ""),
			asn = asn_num,
		}
	elseif j.ip and j.success ~= false then
		local conn = type(j.connection) == "table" and j.connection or {}
		local org_str = tostring(conn.isp or conn.org or j.isp or j.org or "")
		local asn_num = tostring(conn.asn or j.asn or ""):match("(%d+)") or org_str:match("^AS(%d+)") or ""
		local isp_clean = org_str:gsub("^AS%d+%s+", "")
		local cc = tostring(j.country_code or (#tostring(j.country or "") == 2 and j.country) or ""):upper()
		return {
			ip = tostring(j.ip),
			cc = cc,
			country = tostring(j.country_name or ((#tostring(j.country or "") > 2) and j.country) or cc),
			isp = isp_clean,
			asn = asn_num,
		}
	end
	return nil
end

local function is_public_anycast_dns(geo_str, asn_str)
	if asn_str and PUBLIC_ANYCAST_DNS_ASNS[tostring(asn_str)] then return true end
	local low = tostring(geo_str or ""):lower()
	for _, kw in ipairs(PUBLIC_ANYCAST_DNS_KEYWORDS) do
		if low:find(kw, 1, true) then return true end
	end
	return false
end

local function leak_shield_test()
	local default_acl_on = (api.get_cache_var("ENABLED_DEFAULT_ACL") == "1")
	if not default_acl_on then
		http_write_json({
			ok = false,
			message = i18n.translate("Please start KWall main service first before running the Privacy Leak Shield audit."),
		})
		return
	end

	local is_rh = api.is_returnhome_mode()
	local g_node = api.get_cache_var("ACL_GLOBAL_node") or uci_get("@global[0]", "node") or "default"
	local live_socks = api.get_cache_var("GLOBAL_SOCKS_server") or ""
	if live_socks == "" then
		local gp = api.get_cache_var("GLOBAL_SOCKS_port") or ""
		if gp ~= "" then live_socks = "127.0.0.1:" .. gp end
	end
	local fo_active = (api.get_cache_var("FAILOVER_ACTIVE") == "1")
	local fo_is_clash = fo_active and (api.get_cache_var("FAILOVER_BACKEND") == "clash_api")
	local fo_port = (fo_active and not fo_is_clash) and (api.get_cache_var("FAILOVER_PORT") or "") or ""
	local is_shunt = (g_node ~= "" and uci_get(g_node, "protocol") == "_shunt")
	local proxy_socks = ""
	if not is_shunt then
		proxy_socks = (fo_port ~= "") and ("127.0.0.1:" .. fo_port) or live_socks
	elseif is_rh and fo_port ~= "" and api.get_cache_var("FAILOVER_SHUNT_NODE") == g_node then
		proxy_socks = "127.0.0.1:" .. fo_port
	else
		proxy_socks = live_socks
	end
	if proxy_socks == "" then
		http_write_json({
			ok = false,
			message = i18n.translate("Local proxy port is not ready yet; please wait a moment and retry."),
		})
		return
	end

	local audit, h_err = api.run_underlay_direct_harness(function(wan_host, wan_port, work_dir)
		local wan_px = string.format("socks5h://%s:%d", wan_host, tonumber(wan_port))
		local prx_px = "socks5h://" .. proxy_socks
		local nonce1 = string.lower(api.gen_random_char(16) .. api.gen_random_char(16)):gsub("[^a-z0-9]", "a")
		local nonce2 = string.lower(api.gen_random_char(16) .. api.gen_random_char(16)):gsub("[^a-z0-9]", "b")

		local q_wd = util.shellquote(work_dir)
		local cmds = {
			-- 1) Physical WAN Real IP/ASN via routing_mark=255 (bypasses localhost_proxy & TUN 100%)
			string.format("(/usr/bin/curl -f -ksL -x %s --connect-timeout 2 --max-time 4 'http://ip-api.com/json/?fields=status,country,countryCode,isp,org,as,query' > %s/wan1.json 2>/dev/null; grep -q '\"success\"' %s/wan1.json 2>/dev/null || /usr/bin/curl -f -ksL -x %s --connect-timeout 2 --max-time 4 'https://ipwho.is/' > %s/wan1.json 2>/dev/null; grep -q '\"country_code\"\\|\"status\"' %s/wan1.json 2>/dev/null || /usr/bin/curl -f -ksL -x %s --connect-timeout 2 --max-time 4 'https://ipinfo.io/json' > %s/wan1.json 2>/dev/null) &",
				util.shellquote(wan_px), q_wd, q_wd, util.shellquote(wan_px), q_wd, q_wd, util.shellquote(wan_px), q_wd),
			-- 2) Proxy IPv4 Exit
			string.format("(/usr/bin/curl -4 -f -ksL -x %s --connect-timeout 2 --max-time 4 'http://ip-api.com/json/?fields=status,country,countryCode,isp,org,as,query' > %s/prx4.json 2>/dev/null; grep -q '\"success\"' %s/prx4.json 2>/dev/null || /usr/bin/curl -4 -f -ksL -x %s --connect-timeout 2 --max-time 4 'https://ipwho.is/' > %s/prx4.json 2>/dev/null; grep -q '\"country_code\"\\|\"status\"' %s/prx4.json 2>/dev/null || /usr/bin/curl -4 -f -ksL -x %s --connect-timeout 2 --max-time 4 'https://ipinfo.io/json' > %s/prx4.json 2>/dev/null) &",
				util.shellquote(prx_px), q_wd, q_wd, util.shellquote(prx_px), q_wd, q_wd, util.shellquote(prx_px), q_wd),
			-- 3) Proxy IPv6 Exit (checks if IPv6 exits via proxy or is cleanly blocked)
			string.format("(/usr/bin/curl -6 -ksL -x %s --connect-timeout 2 --max-time 3 'https://api6.ipify.org?format=json' > %s/prx6.json 2>/dev/null) &",
				util.shellquote(prx_px), q_wd),
			-- 4) Physical WAN IPv6 Leak Check (checks if router has global IPv6 and whether ipv6_leak_guard shields LAN)
			string.format("(/usr/bin/curl -6 -ksL -x %s --connect-timeout 2 --max-time 3 'https://api6.ipify.org?format=json' > %s/wan6.json 2>/dev/null) &",
				util.shellquote(wan_px), q_wd),
			-- 5) Uncached Random-Subdomain Recursive DNS Exit Audit (via proxy tunnel + via router local DNS 127.0.0.1)
			string.format("(/usr/bin/curl -ksL -x %s --connect-timeout 2 --max-time 4 'http://%s.edns.ip-api.com/json' > %s/edns_prx.json 2>/dev/null) &",
				util.shellquote(prx_px), nonce1, q_wd),
			string.format("(/usr/bin/curl -ksL --noproxy '*' --connect-timeout 2 --max-time 4 'http://%s.edns.ip-api.com/json' > %s/edns_sys.json 2>/dev/null) &",
				nonce2, q_wd),
			"wait"
		}
		luci.sys.call(table.concat(cmds, " "))

		local real_wan = parse_geo_json(fs.readfile(work_dir .. "/wan1.json") or "")
		local prx_v4 = parse_geo_json(fs.readfile(work_dir .. "/prx4.json") or "")
		local prx6_j = jsonParse(fs.readfile(work_dir .. "/prx6.json") or "")
		local wan6_j = jsonParse(fs.readfile(work_dir .. "/wan6.json") or "")
		local edns_prx_j = jsonParse(fs.readfile(work_dir .. "/edns_prx.json") or "")
		local edns_sys_j = jsonParse(fs.readfile(work_dir .. "/edns_sys.json") or "")

		local prx_v6_ip = (type(prx6_j) == "table" and type(prx6_j.ip) == "string") and prx6_j.ip or ""
		local wan_v6_ip = (type(wan6_j) == "table" and type(wan6_j.ip) == "string") and wan6_j.ip or ""

		local dns_ip, dns_geo = "", ""
		if type(edns_prx_j) == "table" and type(edns_prx_j.dns) == "table" then
			dns_ip = tostring(edns_prx_j.dns.ip or "")
			dns_geo = tostring(edns_prx_j.dns.geo or "")
		elseif type(edns_sys_j) == "table" and type(edns_sys_j.dns) == "table" then
			dns_ip = tostring(edns_sys_j.dns.ip or "")
			dns_geo = tostring(edns_sys_j.dns.geo or "")
		end

		local ipv6_guard_on = (uci_get("@global_forwarding[0]", "ipv6_leak_guard") ~= "0")
		local ipv6_tproxy_on = (uci_get("@global_forwarding[0]", "ipv6_tproxy") == "1")
		local webrtc_guard_on = (uci_get("@global_forwarding[0]", "webrtc_leak_guard") ~= "0")
		local fakedns_on = (uci_get("@global[0]", "remote_fakedns") == "1")

		-- Verdict evaluation (Hiddify LeakVerdict: safe / unsure / leak)
		local v4_verdict = "safe"
		if not prx_v4 or prx_v4.ip == "" then
			v4_verdict = "unknown"
		elseif real_wan and real_wan.ip ~= "" and prx_v4.ip == real_wan.ip then
			v4_verdict = "leak"
		end

		local v6_verdict = "safe"
		local v6_detail = ""
		if wan_v6_ip == "" and prx_v6_ip == "" then
			v6_verdict = "safe"
			v6_detail = i18n.translate("ISP has no global IPv6; zero IPv6 leak surface")
		elseif prx_v6_ip ~= "" then
			if wan_v6_ip ~= "" and prx_v6_ip:sub(1, 9) == wan_v6_ip:sub(1, 9) then
				v6_verdict = "leak"
				v6_detail = i18n.translate("Proxy IPv6 prefix matches physical WAN IPv6!")
			else
				v6_verdict = "safe"
				v6_detail = i18n.translate("IPv6 routed cleanly via proxy exit") .. " (" .. prx_v6_ip .. ")"
			end
		else
			if ipv6_guard_on and not ipv6_tproxy_on then
				v6_verdict = "safe"
				v6_detail = i18n.translate("Dual-stack IPv6 Leak Guard active (overseas IPv6 blocked, domestic IPv6 direct)")
			else
				v6_verdict = "unsure"
				v6_detail = i18n.translate("WAN has global IPv6; switch IPv6 Traffic Policy to 'Block Overseas IPv6 Leaks' to prevent direct fallback")
			end
		end

		local dns_verdict = "safe"
		if dns_ip == "" then
			dns_verdict = fakedns_on and "safe" or "unknown"
		elseif real_wan and real_wan.ip ~= "" then
			local wan_isp_l = tostring(real_wan.isp or ""):lower()
			local dns_geo_l = dns_geo:lower()
			local same_prefix = (dns_ip:match("^(%d+%.%d+)%.") ~= nil) and (dns_ip:match("^(%d+%.%d+)%.") == real_wan.ip:match("^(%d+%.%d+)%."))
			if same_prefix or (wan_isp_l ~= "" and #wan_isp_l >= 4 and dns_geo_l:find(wan_isp_l:sub(1, 8), 1, true) and not is_public_anycast_dns(dns_geo)) then
				dns_verdict = "leak"
			elseif is_public_anycast_dns(dns_geo) then
				dns_verdict = "safe"
			elseif prx_v4 and prx_v4.country ~= "" and dns_geo_l:find(prx_v4.country:lower(), 1, true) then
				dns_verdict = "safe"
			else
				dns_verdict = "safe"
			end
		end

		local overall = "safe"
		for _, v in ipairs({ v4_verdict, v6_verdict, dns_verdict }) do
			if v == "leak" then overall = "leak"; break end
			if v == "unsure" and overall ~= "leak" then overall = "unsure" end
		end
		if v4_verdict == "unknown" and overall == "safe" then
			overall = "unsure"
		end

		return {
			overall = overall,
			real_wan = real_wan,
			proxy_v4 = prx_v4,
			proxy_v6 = prx_v6_ip,
			wan_v6 = wan_v6_ip,
			v4_verdict = v4_verdict,
			v6_verdict = v6_verdict,
			v6_detail = v6_detail,
			dns_verdict = dns_verdict,
			dns_ip = dns_ip,
			dns_geo = dns_geo,
			fakedns_on = fakedns_on,
			ipv6_guard_on = ipv6_guard_on,
			webrtc_guard_on = webrtc_guard_on,
		}
	end)

	if not audit then
		http_write_json({ ok = false, message = h_err or i18n.translate("Privacy Leak Shield test failed.") })
		return
	end
	http_write_json({ ok = true, data = audit })
end

local function underlay_wan_check()
	local stun = require "luci.kwall.stun_probe"
	local report, h_err = api.run_underlay_direct_harness(function(wan_host, wan_port, work_dir)
		local wan_px = string.format("socks5h://%s:%d", wan_host, tonumber(wan_port))
		local q_wd = util.shellquote(work_dir)
		local cmds = {
			-- 1) Domestic HTTPS / ISP baseline
			string.format("(/usr/bin/curl -ksI -o /dev/null -x %s --connect-timeout 2 --max-time 3 -w '%%{http_code}:%%{time_starttransfer}' 'https://dns.alidns.com/resolve?name=taobao.com&type=1' > %s/c_dom.txt 2>/dev/null; printf ':%%s' $? >> %s/c_dom.txt) &",
				util.shellquote(wan_px), q_wd, q_wd),
			-- 2) Plain HTTP reachability
			string.format("(/usr/bin/curl -ksI -o /dev/null -x %s --connect-timeout 2 --max-time 3 -w '%%{http_code}:%%{time_starttransfer}' 'http://www.msftconnecttest.com/connecttest.txt' > %s/c_http.txt 2>/dev/null; printf ':%%s' $? >> %s/c_http.txt) &",
				util.shellquote(wan_px), q_wd, q_wd),
			-- 3) Overseas Standard TLS 1.3 (TCP 443)
			string.format("(/usr/bin/curl -ksI -o /dev/null -x %s --connect-timeout 2 --max-time 3 -w '%%{http_code}:%%{time_starttransfer}' 'https://www.cloudflare.com/cdn-cgi/trace' > %s/c_tls.txt 2>/dev/null; printf ':%%s' $? >> %s/c_tls.txt) &",
				util.shellquote(wan_px), q_wd, q_wd),
			-- 4) Overseas Public DoH (1.1.1.1 HTTPS DNS)
			string.format("(/usr/bin/curl -ks -o /dev/null -H 'Accept: application/dns-json' -x %s --connect-timeout 2 --max-time 3 -w '%%{http_code}:%%{time_starttransfer}' 'https://1.1.1.1/dns-query?name=example.com&type=A' > %s/c_doh.txt 2>/dev/null; printf ':%%s' $? >> %s/c_doh.txt) &",
				util.shellquote(wan_px), q_wd, q_wd),
			"wait"
		}
		luci.sys.call(table.concat(cmds, " "))

		local function parse_probe(fn)
			local raw = fs.readfile(work_dir .. "/" .. fn) or ""
			local hc, tt, rc = raw:match("^%s*(%d+):([%d%.]+):?(%d*)%s*$")
			hc, tt, rc = tonumber(hc) or 0, tonumber(tt) or 0, tonumber(rc) or 1
			local ok = (rc == 0 and hc >= 200 and hc < 500)
			local err_code = "curl " .. tostring(rc)
			if rc == 28 then err_code = i18n.translate("Timeout")
			elseif rc == 35 or rc == 56 then err_code = "TLS RST"
			end
			return {
				ok = ok,
				ms = ok and math.max(1, math.floor(tt * 1000 + 0.5)) or nil,
				code = (hc > 0) and ("HTTP " .. tostring(hc)) or err_code,
			}
		end

		local dom_r = parse_probe("c_dom.txt")
		local http_r = parse_probe("c_http.txt")
		local tls_r = parse_probe("c_tls.txt")
		local doh_r = parse_probe("c_doh.txt")

		-- 5) Overseas STUN / General UDP (UDP 3478/19302/53)
		local stun_cands = stun.resolve_stun_candidates_fast(nixio)
		local stun_r = stun.probe_socks5_udp_fast(wan_host, wan_port, {
			nixio = nixio,
			candidates = stun_cands,
			timeout_ms = 1300,
		})

		-- 6) Overseas QUIC UDP 443 (RFC 9000 1200-byte GREASE Version Negotiation probe to 1.1.1.1:443 / 8.8.8.8:443)
		local quic_r = api.probe_socks5_quic_udp443(wan_host, wan_port, 1300)

		local fsec_drop = uci_get("@global_forwarding[0]", "udp_proxy_drop_ports")
		local block_quic_on = (fsec_drop == nil) or (fsec_drop ~= "disable" and fsec_drop ~= "" and fsec_drop ~= "0")

		local level = "ok"
		local title = i18n.translate("Physical WAN Transport Is Open (TCP/TLS & UDP/QUIC Healthy)")
		local advice = i18n.translate("Your broadband allows both overseas TCP 443 TLS and UDP 443 QUIC packets cleanly. All Sing-Box protocols (VLESS-REALITY, Hysteria2, TUIC, MASQUE, XHTTP) can operate at peak efficiency.")
		local offer_block_quic = false

		if not dom_r.ok and not http_r.ok and not tls_r.ok then
			level = "err"
			title = i18n.translate("Physical WAN Appears Offline")
			advice = i18n.translate("Direct physical WAN probes could not reach domestic or overseas endpoints. Check PPPoE / upstream router gateway connectivity first.")
		elseif tls_r.ok and not quic_r.ok then
			level = "warn"
			title = i18n.translate("ISP Throttles or Drops Overseas UDP 443 (QUIC Blocked)")
			advice = i18n.translate("Overseas TCP 443 TLS handshakes succeed, but 1200-byte QUIC UDP 443 packets are dropped by your ISP. Prefer VLESS-REALITY / XHTTP / AnyTLS over pure QUIC nodes, and keep 'Disable Proxy QUIC (UDP 443)' enabled so browsers fall back to TCP instantly.")
			offer_block_quic = (not block_quic_on)
		elseif not tls_r.ok and quic_r.ok then
			level = "warn"
			title = i18n.translate("Overseas Standard TCP 443 TLS Disrupted · UDP Reachable")
			advice = i18n.translate("Standard overseas TLS handshakes failed while UDP 443 succeeded. Prefer Hysteria2 / TUIC / MASQUE or enable TLS Fragmentation + VLESS-REALITY.")
		elseif not tls_r.ok and not quic_r.ok and (dom_r.ok or http_r.ok) then
			level = "warn"
			title = i18n.translate("Strict Overseas TCP & UDP Filtering Detected")
			advice = i18n.translate("Domestic WAN is online, but direct overseas TLS 443 and QUIC UDP 443 are blocked. Use VLESS-REALITY with whitelisted SNI, CDN-backed WebSocket/XHTTP, or a domestic Front Unblocker relay.")
		end

		return {
			level = level,
			title = title,
			advice = advice,
			block_quic_on = block_quic_on,
			offer_block_quic = offer_block_quic,
			items = {
				{ id = "domestic", label = i18n.translate("Domestic HTTPS Baseline"), ok = dom_r.ok, ms = dom_r.ms, detail = dom_r.code },
				{ id = "plain_http", label = i18n.translate("Plain HTTP Connectivity"), ok = http_r.ok, ms = http_r.ms, detail = http_r.code },
				{ id = "overseas_tls", label = i18n.translate("Overseas TLS 1.3 (TCP 443)"), ok = tls_r.ok, ms = tls_r.ms, detail = tls_r.code },
				{ id = "overseas_quic", label = i18n.translate("Overseas QUIC (UDP 443 · 1200B)"), ok = quic_r.ok, ms = quic_r.ms, detail = quic_r.ok and "QUIC VN OK" or i18n.translate("Dropped / Blocked") },
				{ id = "overseas_doh", label = i18n.translate("Public Encrypted DoH (1.1.1.1)"), ok = doh_r.ok, ms = doh_r.ms, detail = doh_r.code },
				{ id = "stun_udp", label = i18n.translate("STUN / General UDP"), ok = stun_r.ok and true or false, ms = stun_r.ms, detail = stun_r.ok and string.upper(tostring(stun_r.mode or "UDP")) or i18n.translate("Blocked") },
			},
		}
	end)

	if not report then
		http_write_json({ ok = false, message = h_err or i18n.translate("Underlay WAN check failed.") })
		return
	end
	http_write_json({ ok = true, data = report })
end

local function quick_enable_block_quic()
	local fsec = nil
	uci_foreach("global_forwarding", function(s)
		if not fsec then fsec = s[".name"] end
	end)
	if not fsec then
		fsec = uci:add(c_config, "global_forwarding")
	end
	if fsec then
		local cur = uci_get(fsec, "udp_proxy_drop_ports") or ""
		if cur == "" or cur == "disable" or cur == "0" then
			uci_set(fsec, "udp_proxy_drop_ports", "443")
		end
		persist_uci_without_procd_reload()
		local reloaded = trigger_background_service_reload()
		http_write_json({ ok = true, reloaded = reloaded, udp_proxy_drop_ports = "443" })
		return
	end
	http_write_json_error()
end

M._compute_ip_quality_report = compute_ip_quality_report
M.ip_quality_probe = ip_quality_probe
M.nat_probe = nat_probe
M.fix_dnsmasq = fix_dnsmasq
M.dns_auto_tune = dns_auto_tune
M.leak_shield_test = leak_shield_test

local function google_area_check()
	-- r53 Top 5: Surfboard `Google API Availability Check` (<16KB probe via active proxy to detect CN "送中" or restricted region marking)
	local default_acl_on = (api.get_cache_var("ENABLED_DEFAULT_ACL") == "1")
	local socks_server = ""
	if default_acl_on then
		local live_socks = api.get_cache_var("GLOBAL_SOCKS_server") or ""
		local run_node = api.get_cache_var("ACL_GLOBAL_node") or uci_get("@global[0]", "node") or ""
		local is_shunt = (run_node ~= "" and uci_get(run_node, "protocol") == "_shunt")
		if is_shunt then
			socks_server = live_socks
		else
			local fo_active = (api.get_cache_var("FAILOVER_ACTIVE") == "1")
			local fo_is_clash = fo_active and (api.get_cache_var("FAILOVER_BACKEND") == "clash_api")
			local fo_port = (fo_active and not fo_is_clash) and (api.get_cache_var("FAILOVER_PORT") or "") or ""
			socks_server = (fo_port ~= "") and ("127.0.0.1:" .. fo_port) or live_socks
		end
	end
	local proxy_arg = (socks_server ~= "") and ("-x " .. util.shellquote("socks5h://" .. socks_server)) or ""
	local t0_ms = api.read_monotonic_ms and api.read_monotonic_ms() or ((os.time() or 0) * 1000)
	-- Fetch lightweight Google 204 + YouTube/Google locale marker (<12KB cap via --max-filesize / head -c)
	local raw_204 = api.trim(luci.sys.exec(string.format(
		"curl -s -o /dev/null -w '%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}' --connect-timeout 4 --max-time 6 %s 'https://www.google.com/generate_204' 2>/dev/null",
		proxy_arg
	)) or "")
	local code_204, pre_t, start_t = raw_204:match("^(%d+):([%d%.]+):([%d%.]+)$")
	code_204 = code_204 or raw_204
	if code_204 ~= "204" and code_204 ~= "200" then
		http_write_json({
			ok = false,
			reachable = false,
			http_code = code_204,
			via_proxy = (socks_server ~= ""),
			message = i18n.translate("Cannot reach Google through current outbound; check active proxy node first."),
		})
		return
	end
	local rtt_204 = nil
	if tonumber(pre_t) and tonumber(start_t) and tonumber(start_t) >= tonumber(pre_t) and tonumber(start_t) > 0 then
		rtt_204 = math.max(1, math.floor((tonumber(start_t) - tonumber(pre_t)) * 1000 + 0.5))
	end
	-- Query Google /ncr preferences/search minimal header & country hint + YouTube red/countryCode snippet (capped at 16KB)
	local yt_snip = luci.sys.exec(string.format(
		"curl -sL --connect-timeout 4 --max-time 6 %s -H 'Accept-Language: en-US,en;q=0.9' --range 0-16383 'https://www.youtube.com/premium' 2>/dev/null | head -c 16384",
		proxy_arg
	)) or ""
	local g_hdr = luci.sys.exec(string.format(
		"curl -sI --connect-timeout 4 --max-time 5 %s 'https://www.google.com/' 2>/dev/null",
		proxy_arg
	)) or ""
	local t1_ms = api.read_monotonic_ms and api.read_monotonic_ms() or ((os.time() or 0) * 1000)
	local rtt_ms = rtt_204 or math.max(1, math.floor(t1_ms - t0_ms + 0.5))

	local region_code = yt_snip:match('"countryCode"%s*:%s*"([A-Z][A-Z])"')
		or yt_snip:match('"gl"%s*:%s*"([A-Z][A-Z])"')
		or ""
	local redir_cn = (g_hdr:lower():find("google%.com%.hk") ~= nil and region_code == "") and "HK" or ""
	if region_code == "" and redir_cn ~= "" then region_code = redir_cn end

	local is_cn_marked = (region_code == "CN")
		or (yt_snip:find("YouTube Premium is not available in your country", 1, true) ~= nil and region_code == "CN")
	local is_unavailable = is_cn_marked or (yt_snip:find("not available in your country", 1, true) ~= nil)

	local status = "ok"
	local verdict
	if is_cn_marked then
		status = "cn_marked"
		verdict = i18n.translate("Exit IP is marked as Mainland China ('送中') by Google! Google SafeSearch lock, YouTube Premium, and Gemini/Play APIs will be restricted.")
	elseif is_unavailable then
		status = "restricted"
		verdict = string.format(i18n.translate("Google reachable, but region (%s) has partial Google/YouTube service restrictions."), region_code ~= "" and region_code or "Unknown")
	else
		verdict = string.format(i18n.translate("Google APIs & YouTube region (%s) healthy — not marked as unavailable/CN area."), region_code ~= "" and region_code or "Global")
	end

	local warp_sup = api.is_singbox_extended() and ((api.get_singbox_tags() or ""):find("with_wireguard", 1, true) ~= nil)
	local warp_on = (uci_get("@global[0]", "warp_clean_exit") == "1")
	http_write_json({
		ok = true,
		reachable = true,
		status = status,
		region = (region_code ~= "") and region_code or "Global",
		cn_marked = is_cn_marked,
		rtt_ms = rtt_ms,
		via_proxy = (socks_server ~= ""),
		verdict = verdict,
		warp_supported = warp_sup,
		warp_active = warp_on,
	})
end

local function pcap_capture_action()
	local act = api.trim(http.formvalue("act") or "status")
	local f_ip = api.trim(http.formvalue("ip") or "")
	local f_port = api.trim(http.formvalue("port") or "")
	local dur = tonumber(http.formvalue("duration")) or 12

	if act == "start" then
		local res = api.start_controlled_pcap_capture(f_ip, f_port, dur)
		http_write_json(res or { ok = false })
		return
	elseif act == "stop" then
		local cap = api.stop_or_burn_pcap_capture(false)
		http_write_json({ ok = true, cap = cap })
		return
	elseif act == "burn" then
		local cap = api.stop_or_burn_pcap_capture(true)
		http_write_json({ ok = true, cap = cap })
		return
	elseif act == "preview" then
		api.stop_or_burn_pcap_capture(false)
		local prev = (type(api.preview_pcap_packets) == "function") and api.preview_pcap_packets(50) or { ok = false, message = "Preview unavailable" }
		http_write_json(prev)
		return
	elseif act == "download" then
		api.stop_or_burn_pcap_capture(false)
		local pfile = api.PCAP_OUTPUT_FILE
		if not pfile or not fs.access(pfile) or (tonumber(fs.stat(pfile, "size") or 0) or 0) < 24 then
			http.status(404, "Not Found")
			http.prepare_content("text/plain; charset=utf-8")
			http.write("No packet capture file available.")
			return
		end
		local blob = fs.readfile(pfile) or ""
		-- Auto-burn from /tmp RAM immediately after download!
		pcall(fs.remove, pfile)
		pcall(fs.remove, api.PCAP_STATE_FILE)
		local fname = string.format("kwall-capture-%s.pcap", os.date("%Y%m%d-%H%M%S"))
		http.header("Content-Disposition", string.format('attachment; filename="%s"', fname))
		http.prepare_content("application/vnd.tcpdump.pcap")
		http.write(blob)
		return
	end

	http_write_json({ ok = true, cap = api.get_pcap_capture_capabilities(f_ip, f_port) })
end

M.underlay_wan_check = underlay_wan_check
M.quick_enable_block_quic = quick_enable_block_quic

local function detect_physical_wan_default_route()
	local raw = luci.sys.exec("ip -4 route show default table main 2>/dev/null") or ""
	local best_dev, best_gw, best_metric = "", "", 999999
	for line in raw:gmatch("[^\r\n]+") do
		local dev = line:match("%sdev%s+(%S+)") or ""
		if dev ~= "" and not dev:match("^tun") and not dev:match("^kwl") and not dev:match("^utun")
			and not dev:match("^tap") and not dev:match("^wg") and not dev:match("^tailscale") and not dev:match("^zt") then
			local gw = line:match("%svia%s+([%d%.]+)") or ""
			local m = tonumber(line:match("%smetric%s+(%d+)")) or 0
			if m < best_metric then
				best_metric = m
				best_dev = dev
				best_gw = gw
			end
		end
	end
	return best_dev, best_gw
end

local function classify_trace_hop_ip(ip_str, target_ip, wan_gw)
	if not ip_str or ip_str == "" or ip_str == "*" then
		return "timeout", i18n.translate("ICMP Filtered / No Reply")
	end
	if ip_str == target_ip then
		return "target", i18n.translate("Reached Target")
	end
	if wan_gw ~= "" and ip_str == wan_gw then
		return "gateway", i18n.translate("WAN Gateway")
	end
	local a, b = ip_str:match("^(%d+)%.(%d+)%.%d+%.%d+$")
	a, b = tonumber(a), tonumber(b)
	if a == 10 or (a == 172 and b and b >= 16 and b <= 31) or (a == 192 and b == 168) then
		return "lan", i18n.translate("Private / Modem Hop")
	end
	if a == 100 and b and b >= 64 and b <= 127 then
		return "cgnat", "CGNAT (100.64/10)"
	end
	return "isp", i18n.translate("ISP / Backbone")
end

local OVERSEAS_UNDERLAY_WARN_SUFFIXES = {
	"google.com", "google.com.hk", "youtube.com", "ytimg.com", "googlevideo.com", "googleapis.com", "gstatic.com",
	"chatgpt.com", "openai.com", "claude.ai", "anthropic.com", "netflix.com", "nflxvideo.net",
	"twitter.com", "x.com", "t.co", "facebook.com", "fbcdn.net", "instagram.com",
	"telegram.org", "t.me", "github.com", "githubusercontent.com", "wikipedia.org", "reddit.com", "discord.com",
}

local function is_common_overseas_proxied_domain(host)
	local h = api.trim(tostring(host or "")):lower():gsub("%.$", "")
	if h == "" or api.datatypes.ip4addr(h) or api.datatypes.ip6addr(h) then
		return false
	end
	for _, suf in ipairs(OVERSEAS_UNDERLAY_WARN_SUFFIXES) do
		if h == suf or h:sub(-(#suf + 1)) == ("." .. suf) then
			return true
		end
	end
	return false
end

local function resolve_active_first_hop_server()
	local default_acl_on = (api.get_cache_var("ENABLED_DEFAULT_ACL") == "1")
	local fo_active = default_acl_on and (api.get_cache_var("FAILOVER_ACTIVE") == "1")
	local cfg_node = uci_get("@global[0]", "node") or ""
	local cur = api.trim(default_acl_on and (api.get_cache_var("ACL_GLOBAL_node") or cfg_node) or cfg_node)

	local clash_proxies = nil
	if default_acl_on then
		local cp_res = clash_api_request("GET", "/proxies")
		if type(cp_res) == "table" and type(cp_res.proxies) == "table" then
			clash_proxies = cp_res.proxies
		end
	end

	local function extract_uci_node_from_clash_tag(tag)
		if type(tag) ~= "string" or tag == "" then return nil end
		if tag == "direct" or tag == "direct-out" or tag == "block" or tag == "block-out" then
			return nil
		end
		local base = tag:match("^([^:]+)") or tag
		local stripped = base:match("^kwl%-fo%-(.+)$")
			or base:match("^kwl%-live%-(.+)$")
			or base:match("^spl%-(.+)$")
			or base:match("^ut%-(.+)$")
		local cand = stripped or base
		if cand ~= "" and cand:match("^[%w_%-]+$") then
			local s = uci_get(cand)
			if type(s) == "table" then return cand end
		end
		return nil
	end

	local function walk_clash_selector_to_node(start_tag)
		if type(clash_proxies) ~= "table" or not start_tag or not clash_proxies[start_tag] then
			return nil
		end
		local ctag = start_tag
		local seen_t = {}
		for _ = 1, 8 do
			if seen_t[ctag] then break end
			seen_t[ctag] = true
			local nid = extract_uci_node_from_clash_tag(ctag)
			if nid then return nid end
			local pobj = clash_proxies[ctag]
			local nxt = type(pobj) == "table" and tostring(pobj.now or "") or ""
			if nxt == "" or nxt == ctag then break end
			ctag = nxt
		end
		return extract_uci_node_from_clash_tag(ctag)
	end

	local root_sec = (cur ~= "" and cur ~= "socks_failover") and uci_get(cur) or nil
	if default_acl_on and (not root_sec or root_sec.protocol ~= "_shunt") then
		local live_global = walk_clash_selector_to_node("kwl-smart") or walk_clash_selector_to_node("kwl-live")
		if live_global and live_global ~= "" then
			cur = live_global
		elseif fo_active and api.get_cache_var("FAILOVER_TARGET") == "global" and cur ~= "socks_failover" then
			local fn = api.trim(tostring(api.get_cache_var("socks_failover") or api.get_cache_var("FAILOVER_MAIN_NODE") or select(1, api.resolve_failover_main_node()) or ""))
			if fn ~= "" then
				cur = fn
			end
		end
	end

	local visited = {}
	for _ = 1, 32 do
		if cur == "" or cur == "nil" or cur == "_direct" or cur == "_blackhole" or visited[cur] then
			return nil
		end
		visited[cur] = true
		if cur == "socks_failover" then
			cur = walk_clash_selector_to_node("kwl-smart")
				or api.trim(tostring((fo_active and (api.get_cache_var("socks_failover") or api.get_cache_var("FAILOVER_MAIN_NODE"))) or select(1, api.resolve_failover_main_node()) or ""))
		else
			local sec = uci_get(cur)
			if type(sec) ~= "table" then return nil end
			if sec.protocol == "_shunt" then
				local live_spl = walk_clash_selector_to_node("kwl-spl-def")
				if live_spl and live_spl ~= "" and live_spl ~= cur then
					cur = live_spl
				else
					local ok_su, su = pcall(require, "luci.kwall.util_simple_shunt")
					local eff = (ok_su and su and su.get_effective_default_node and su.get_effective_default_node(sec)) or sec.default_node or ""
					if fo_active and api.get_cache_var("FAILOVER_SHUNT_NODE") == cur then
						local sfn = api.trim(tostring(api.get_cache_var("socks_failover") or api.get_cache_var("FAILOVER_MAIN_NODE") or select(1, api.resolve_failover_main_node()) or ""))
						cur = (sfn ~= "" and sfn ~= cur) and sfn or api.trim(tostring(eff))
					else
						cur = api.trim(tostring(eff))
					end
			end
			elseif sec.protocol == "_urltest" then
				local picked = walk_clash_selector_to_node("urltest-" .. cur)
					or walk_clash_selector_to_node("fallback-" .. cur)
					or ""
				if picked == "" then
					local ut_l = (sec.node_add_mode == "batch" and api.get_batch_nodes) and api.get_batch_nodes(sec) or sec.urltest_node
					if type(ut_l) == "table" then
						for _, cid in ipairs(ut_l) do
							if cid and not visited[cid] and uci_get(cid) then picked = cid; break end
						end
					end
				end
				cur = picked
			else
				-- Check preproxy_node (node-level or subscription group-level chain_proxy == "1")
				local pre_id = ""
				local cp = api.trim(tostring(sec.chain_proxy or ""))
				if cp == "1" and sec.preproxy_node and sec.preproxy_node ~= "" and sec.preproxy_node ~= cur then
					pre_id = api.trim(sec.preproxy_node)
				elseif cp == "" then
					local gkey = api.trim(tostring(sec.group or "")):lower()
					if gkey ~= "" then
						uci_foreach("subscribe_list", function(sc)
							if api.trim(tostring(sc.remark or "")):lower() == gkey and tostring(sc.chain_proxy or "") == "1" then
								local cand = api.trim(tostring(sc.preproxy_node or ""))
								if cand ~= "" and cand ~= cur then pre_id = cand end
							end
						end)
					end
				end
				if pre_id ~= "" and not visited[pre_id] and uci_get(pre_id) then
					cur = pre_id
				else
					local host = api.trim(tostring(sec.address or ""))
					local proto = api.trim(tostring(sec.protocol or sec.type or "")):lower()
					if (host == "" or host == "auto") and (proto == "warp" or proto == "masque") then
						host = "162.159.192.1"
					end
					return {
						node_id = cur,
						remarks = api.trim(tostring(sec.remarks or cur)),
						host = host,
						port = api.trim(tostring(sec.port or tostring(sec.hysteria2_hop or ""):match("^(%d+)") or "")),
					}
				end
			end
		end
	end
	return nil
end

local function parse_single_hop_trace_output(ttl, raw_content, target_ip, wan_gw)
	local raw = tostring(raw_content or "")
	local u0_s, u1_s, body = raw:match("^([%d%.]+)|([%d%.]+)\n(.*)$")
	if not body then body = raw end
	local wall_ms = nil
	if u0_s and u1_s then
		local dt = (tonumber(u1_s) or 0) - (tonumber(u0_s) or 0)
		if dt >= 0 and dt < 5 then
			wall_ms = math.max(1, math.floor(dt * 1000 + 0.5))
		end
	end

	local resp_ip = nil
	local explicit_ms = nil
	local unreach_hn = false

	-- 1) Primary parser: BusyBox / Linux `traceroute -n [-I] -f <ttl> -m <ttl> -q 1 -w 1`
	for line in body:gmatch("[^\r\n]+") do
		local low = line:lower()
		if not low:find("^%s*traceroute") then
			local hno_s, rest = line:match("^%s*(%d+)%s+(.+)$")
			if hno_s and tonumber(hno_s) == ttl and rest then
				local f_ip = rest:match("^(%d+%.%d+%.%d+%.%d+)")
					or rest:match("%((%d+%.%d+%.%d+%.%d+)%)")
				if f_ip and api.datatypes.ip4addr(f_ip) then
					resp_ip = f_ip
					if rest:find("<%s*1%s*ms") then
						explicit_ms = 0.5
					else
						explicit_ms = tonumber(rest:match("([%d%.]+)%s*ms"))
					end
					if rest:find("![HN]") then
						unreach_hn = true
					end
					break
				end
			end
		end
	end

	-- 2) Fallback parser: `iputils-ping` (`From x.x.x.x ... Time to live exceeded` / `bytes from x.x.x.x`)
	if not resp_ip then
		explicit_ms = tonumber(body:match("time[=<]([%d%.]+)%s*ms"))
		for line in body:gmatch("[^\r\n]+") do
			local f_ip = line:match("[Ff]rom%s+(%d+%.%d+%.%d+%.%d+)")
			if f_ip and api.datatypes.ip4addr(f_ip) then
				local low = line:lower()
				if low:find("bytes from", 1, true) or low:find("exceeded", 1, true) or low:find("unreachable", 1, true) then
					resp_ip = f_ip
					if low:find("unreachable", 1, true) and not low:find("port unreachable", 1, true) then
						unreach_hn = true
					end
					break
				end
			end
		end
	end

	if not resp_ip then
		return {
			ttl = ttl,
			ip = "*",
			rtt_ms = nil,
			reached = false,
			kind = "timeout",
			kind_label = i18n.translate("ICMP Filtered / No Reply"),
		}
	end

	local final_ms = explicit_ms and math.max(0.1, math.floor(explicit_ms * 10 + 0.5) / 10) or wall_ms
	local reached = (resp_ip == target_ip) and (not unreach_hn)
	local kind, klbl = classify_trace_hop_ip(resp_ip, target_ip, wan_gw)
	if reached then
		kind = "target"
		klbl = i18n.translate("Reached Target")
	elseif resp_ip == target_ip and unreach_hn then
		kind = "isp"
		klbl = i18n.translate("ISP / Backbone")
	end
	return {
		ttl = ttl,
		ip = resp_ip,
		rtt_ms = final_ms,
		reached = reached,
		kind = kind,
		kind_label = klbl,
	}
end

local function entry_route_trace()
	local raw_target = api.trim(http.formvalue("target") or "entry")
	local max_hops = tonumber(http.formvalue("max_hops")) or 16
	if max_hops < 4 then max_hops = 4 elseif max_hops > 16 then max_hops = 16 end

	local target_label = ""
	local target_host = ""
	local target_mode = "custom"
	local active_entry = resolve_active_first_hop_server()

	if raw_target == "" or raw_target == "entry" then
		target_mode = "entry"
		if not active_entry or active_entry.host == "" then
			http_write_json({
				ok = false,
				message = i18n.translate("No active proxy entry server is configured or selected."),
			})
			return
		end
		target_host = active_entry.host
		target_label = active_entry.remarks .. (active_entry.port ~= "" and (" (" .. active_entry.host .. ":" .. active_entry.port .. ")") or (" (" .. active_entry.host .. ")"))
	elseif raw_target == "wan_ref" then
		target_mode = "wan_ref"
		target_host = "223.5.5.5"
		target_label = i18n.translate("Domestic ISP Reference") .. " (223.5.5.5)"
	else
		local stripped = api.trim(raw_target:gsub("^%a[%w%+%-%.]*://", ""):gsub("[/%?#].*$", ""))
		if stripped:sub(1, 1) == "[" then
			stripped = stripped:match("^%[([^%]]+)%]") or stripped
		elseif select(2, stripped:gsub(":", "")) == 1 then
			stripped = stripped:gsub(":(%d+)$", "")
		end
		stripped = api.trim(stripped)
		if api.datatypes.ip6addr(stripped) then
			http_write_json({
				ok = false,
				message = i18n.translate("Entry route snapshot currently supports IPv4 entry targets (resolved IPv6-only address)."),
			})
			return
		end
		if stripped == "" or #stripped > 253 or not stripped:match("^[A-Za-z0-9%.%-_]+$") then
			http_write_json({
				ok = false,
				message = i18n.translate("Invalid trace target hostname or IPv4 address."),
			})
			return
		end
		target_host = stripped
		target_label = stripped
	end

	local input_was_domain = false
	local target_ip = ""
	if api.datatypes.ip4addr(target_host) then
		target_ip = target_host
	elseif api.datatypes.ip6addr(target_host) then
		http_write_json({
			ok = false,
			message = i18n.translate("Entry route snapshot currently supports IPv4 entry targets (resolved IPv6-only address)."),
		})
		return
	else
		input_was_domain = true
		local ips = api.resolve_domain(target_host)
		if type(ips) == "table" then
			for _, cand in ipairs(ips) do
				if api.datatypes.ip4addr(cand) then
					target_ip = cand
					break
				end
			end
		end
		if target_ip == "" then
			http_write_json({
				ok = false,
				message = i18n.translate("Direct DNS failed to resolve target entry hostname") .. ": " .. target_host,
			})
			return
		end
	end

	local o1, o2 = target_ip:match("^(%d+)%.(%d+)%.%d+%.%d+$")
	o1, o2 = tonumber(o1), tonumber(o2)
	if o1 == 127 or (o1 == 198 and (o2 == 18 or o2 == 19)) then
		http_write_json({
			ok = false,
			message = i18n.translate("Refusing to trace loopback or FakeIP synthetic address") .. " (" .. target_ip .. ").",
		})
		return
	end

	local dns_poisoned = false
	local underlay_warning = ""
	if target_mode == "custom" and input_was_domain then
		local is_entry_same = active_entry and active_entry.host ~= "" and (active_entry.host:lower() == target_host:lower())
		local is_decoy = (api.is_gfw_sinkhole_ip and api.is_gfw_sinkhole_ip(target_ip))
			or (api.is_gfw_collateral_decoy_ip and api.is_gfw_collateral_decoy_ip(target_ip))
		if not is_entry_same and is_decoy then
			dns_poisoned = true
			underlay_warning = string.format(
				i18n.translate("Physical WAN direct DNS returned a suspected GFW-poisoned / decoy IP (%s) for %s. Entry Route Trace bypasses the proxy tunnel to inspect physical ISP hops to your proxy node's first-hop entry; click Active Node Entry to trace your proxy underlay path, or switch to Domain Shunt to test proxied routing."),
				target_ip,
				target_host
			)
		elseif not is_entry_same and is_common_overseas_proxied_domain(target_host) then
			underlay_warning = string.format(
				i18n.translate("Tracing %s directly over physical WAN (bypassing the proxy tunnel). Overseas websites may be dropped at the ISP international gateway; click Active Node Entry to trace your proxy server's ISP path, or switch to Domain Shunt to test proxied access."),
				target_host
			)
		end
	end

	local wan_dev, wan_gw = detect_physical_wan_default_route()
	local work_dir = "/tmp/kwl_rtrace_" .. api.gen_random_char(6)
	fs.mkdirr(work_dir)
	local t_begin = api.read_monotonic_ms()

	local valid_dev = (wan_dev ~= "" and wan_dev:match("^[%w%.%-_]+$"))
	local iface_tr_arg = valid_dev and ("-i " .. util.shellquote(wan_dev)) or ""
	local iface_ping_arg = valid_dev and ("-I " .. util.shellquote(wan_dev)) or ""
	local q_ip = util.shellquote(target_ip)
	local q_dir = util.shellquote(work_dir)
	local q_wgw = util.shellquote(wan_gw or "")

	local function run_ttl_batch(t_from, t_to, force_udp)
		local sh = string.format([==[
		D=%s
		TIP=%s
		WGW=%s
		FUDP=%d
		has_tr_line() {
			printf '%%s
' "$1" | awk -v t="$2" '$1 == t { f=1; exit } END { exit(f ? 0 : 1) }'
		}
		for ttl in $(seq %d %d); do
			(
				read u0 _ < /proc/uptime
				out=""
				if command -v traceroute >/dev/null 2>&1; then
					if [ "$FUDP" -eq 0 ]; then
						out=$(LC_ALL=C traceroute -n -I -f "$ttl" -m "$ttl" -q 1 -w 1 %s "$TIP" 2>&1)
						if ! has_tr_line "$out" "$ttl" && [ -n %s ]; then
							out=$(LC_ALL=C traceroute -n -I -f "$ttl" -m "$ttl" -q 1 -w 1 "$TIP" 2>&1)
						fi
					fi
					if [ "$FUDP" -eq 1 ] || ! has_tr_line "$out" "$ttl"; then
						uport=$((33434 + ttl * 4))
						out=$(LC_ALL=C traceroute -n -p "$uport" -f "$ttl" -m "$ttl" -q 1 -w 1 %s "$TIP" 2>&1)
						if ! has_tr_line "$out" "$ttl" && [ -n %s ]; then
							out=$(LC_ALL=C traceroute -n -p "$uport" -f "$ttl" -m "$ttl" -q 1 -w 1 "$TIP" 2>&1)
						fi
					fi
				else
					out=$(LC_ALL=C ping -n -c 1 -W 1 -t "$ttl" %s "$TIP" 2>&1)
					if [ -z "$out" ] || printf '%%s' "$out" | grep -qiE 'invalid option|unrecognized option|illegal option'; then
						out=$(LC_ALL=C ping -n -c 1 -W 1 -t "$ttl" "$TIP" 2>&1)
					fi
					if [ "$ttl" -eq 1 ] && [ -n "$WGW" ] && ! printf '%%s' "$out" | grep -qiE 'bytes from|exceeded|unreachable'; then
						gw_out=$(LC_ALL=C ping -n -c 1 -W 1 "$WGW" 2>&1)
						if printf '%%s' "$gw_out" | grep -qi 'bytes from'; then
							out="$gw_out"
						fi
					fi
				fi
				read u1 _ < /proc/uptime
				printf '%%s|%%s
%%s
' "$u0" "$u1" "$out" > "$D/h_$ttl"
			) &
		done
		wait
		]==],
			q_dir, q_ip, q_wgw, force_udp and 1 or 0,
			t_from, t_to,
			iface_tr_arg, util.shellquote(iface_tr_arg),
			iface_tr_arg, util.shellquote(iface_tr_arg),
			iface_ping_arg
		)
		api.exec_call_as_direct(sh)
	end

	local function parse_hop_file(ttl)
		local raw = fs.readfile(work_dir .. "/h_" .. tostring(ttl)) or ""
		return parse_single_hop_trace_output(ttl, raw, target_ip, wan_gw)
	end

	local hops = {}
	local reached_at = nil
	local used_udp = false
	local b1_end = math.min(8, max_hops)
	run_ttl_batch(1, b1_end, false)
	local b1_responders = 0
	for ttl = 1, b1_end do
		local h = parse_hop_file(ttl)
		hops[#hops + 1] = h
		if h.ip ~= "*" then b1_responders = b1_responders + 1 end
		if h.reached then
			reached_at = ttl
			break
		end
	end

	-- If local firewall / PPPoE BRAS completely drops outbound ICMP Echo probes (0 responders in hops 1..8), auto-retry via UDP traceroute
	if b1_responders == 0 and api.is_finded("traceroute") then
		used_udp = true
		hops = {}
		reached_at = nil
		run_ttl_batch(1, b1_end, true)
		for ttl = 1, b1_end do
			local h = parse_hop_file(ttl)
			hops[#hops + 1] = h
			if h.reached then
				reached_at = ttl
				break
			end
		end
	end

	if not reached_at and max_hops > 8 then
		run_ttl_batch(9, max_hops, used_udp)
		for ttl = 9, max_hops do
			local h = parse_hop_file(ttl)
			hops[#hops + 1] = h
			if h.reached then
				reached_at = ttl
				break
			end
		end
	end

	luci.sys.call("rm -rf " .. q_dir .. " 2>/dev/null")
	local elapsed_ms = math.max(1, api.read_monotonic_ms() - t_begin)

	-- Trim trailing pure-timeout tail only if there are >3 trailing timeouts after last responder, keeping visual context concise
	local last_resp_idx = 0
	for idx, h in ipairs(hops) do
		if h.ip ~= "*" then last_resp_idx = idx end
	end
	if not reached_at and last_resp_idx > 0 and (#hops - last_resp_idx) > 3 then
		local trimmed = {}
		for idx = 1, last_resp_idx + 2 do
			trimmed[#trimmed + 1] = hops[idx]
		end
		hops = trimmed
	end

	http_write_json({
		ok = true,
		target_mode = target_mode,
		target_label = target_label,
		target_host = target_host,
		target_ip = target_ip,
		wan_dev = wan_dev,
		wan_gw = wan_gw,
		reached = (reached_at ~= nil),
		reached_hop = reached_at,
		elapsed_ms = elapsed_ms,
		dns_poisoned = dns_poisoned,
		underlay_warning = underlay_warning ~= "" and underlay_warning or nil,
		hops = hops,
	})
end

M._test_parse_single_hop_trace_output = parse_single_hop_trace_output

local function quick_enable_block_browser_doh()
	uci_set("@global[0]", "block_browser_doh", "1")
	local cur_list = uci_get("@global[0]", "browser_doh_domains")
	local has_items = (type(cur_list) == "table" and #cur_list > 0) or (type(cur_list) == "string" and api.trim(cur_list) ~= "")
	if not has_items and api.DEFAULT_BROWSER_DOH_SUFFIXES then
		uci_set("@global[0]", "browser_doh_domains", api.DEFAULT_BROWSER_DOH_SUFFIXES)
	end
	local rem = persist_uci_without_procd_reload()
	local reloaded = false
	if uci_get("@global[0]", "enabled") == "1" then
		reloaded = trigger_background_service_reload()
	end
	http_write_json({
		ok = true,
		block_browser_doh = true,
		reloaded = reloaded,
		uci_changes_count = rem,
	})
end

M.google_area_check = google_area_check
M.pcap_capture_action = pcap_capture_action
M.entry_route_trace = entry_route_trace
M.quick_enable_block_browser_doh = quick_enable_block_browser_doh

return M
